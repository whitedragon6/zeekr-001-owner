"""Bundled read-only adapter. All networking and persistent storage belong to iOS."""
import asyncio
from contextlib import asynccontextmanager
import json
import re
import sys
import time
from types import SimpleNamespace
from urllib.parse import urlsplit
import uuid

import phone_http

# The embedded client only references aiohttp's timeout and exception names.
# URLSession applies the actual timeout. No second network stack or cookie jar.
sys.modules.setdefault("aiohttp", SimpleNamespace(ClientTimeout=lambda total: total,
                                                 ClientError=ConnectionError))
import zeekr_api_2f24d0acca96 as api

_GATEWAY = "api-gw-toc.zeekrlife.com"
_TSP = "snc-tsp-api.zeekrlife.com"
_ALLOWED = {
    "sms": {("GET", _GATEWAY, api.const.PATH_LEGACY_SMS)},
    "login": {("POST", _GATEWAY, api.const.PATH_LEGACY_LOGIN),
              ("POST", _TSP, api.const.PATH_LEGACY_NEW_LOGIN),
              ("GET", _TSP, api.const.PATH_LEGACY_VEHICLE_LIST)},
    "read": {("GET", _TSP, api.const.PATH_LEGACY_STATUS),
             ("POST", _TSP, api.const.PATH_LEGACY_NEW_REFRESH)},
}
_VIN = re.compile("[A-HJ-NPR-Z0-9]{17}")
_MOBILE = re.compile("1[0-9]{10}")


class _Failure(Exception):
    pass


def _retry_after(value):
    if not isinstance(value, str) or len(value) > 64:
        return None
    value = value.strip()
    if re.fullmatch("[0-9]+", value):
        seconds = int(value)
    else:
        from email.utils import parsedate_to_datetime
        try:
            until = parsedate_to_datetime(value)
            if until.tzinfo is None:
                return None
            seconds = int(until.timestamp()) - time.time_ns() // 1_000_000_000
        except (ValueError, OverflowError, TypeError, OSError):
            return None
    return min(seconds, 86400) if seconds > 0 else None


def _unique_fields(pairs):
    obj = dict(pairs)
    if len(obj) != len(pairs):
        raise _Failure("temporary")
    return obj


class _HTTP:
    def __init__(self, op):
        self.op = op

    @asynccontextmanager
    async def request(self, method, url, *, headers, data, timeout):
        dest = urlsplit(url)
        if (dest.scheme != "https" or dest.fragment or
                (method, dest.netloc, dest.path) not in _ALLOWED[self.op]):
            raise _Failure("invalid")
        try:
            status, content, *extra = phone_http.request(method, url, dict(headers), data)
        except OSError:
            raise _Failure("network") from None
        if status in (429, 503):
            wait = _retry_after(extra[0]) if extra else None
            raise _Failure("limited" if status == 429 else "temporary", wait)
        if status not in (200, 401, 403):
            raise _Failure("temporary")

        async def text():
            if not content or len(content) > 2 * 1024 * 1024:
                raise _Failure("temporary")
            decoded = content.decode("utf-8")
            # A repeated VIN, timestamp or status must never silently win.
            obj = json.loads(decoded, object_pairs_hook=_unique_fields)
            if not isinstance(obj, dict):
                raise _Failure("temporary")
            return decoded

        yield SimpleNamespace(status=status, text=text)


def _field(section, name, lo, hi):
    value = section.get(name) if isinstance(section, dict) else None
    if isinstance(value, str) and re.fullmatch(r"-?[0-9]{1,13}(?:\.[0-9]{1,9})?", value):
        value = float(value)
    return value if type(value) in (int, float) and lo <= value <= hi else None


_SIDES = ("Driver", "Passenger", "DriverRear", "PassengerRear")


def _display_fields(data, now):
    # No passthrough: only numeric display fields, never coordinates or identifiers.
    safe = data.get("drivingSafetyStatus")
    climate = data.get("climateStatus")
    ev = data.get("electricVehicleStatus")
    fields = {}

    def take(section, key, hi, lo=0, integer=False):
        n = _field(section, key, lo, hi)
        if n is not None and (not integer or n == int(n)):
            fields[key] = n

    for side in _SIDES:
        take(climate, "winPos" + side, 100)
        take(safe, "doorOpenStatus" + side, 1, integer=True)
        take(safe, "doorLockStatus" + side, 1, integer=True)
    take(safe, "centralLockingStatus", 2, integer=True)
    take(safe, "trunkOpenStatus", 1, integer=True)
    take(data.get("basic"), "speed", 500)
    take(data.get("drivingBehaviourStatus"), "gearAutoStatus", 3, integer=True)
    take(climate, "temperatureUpdateTime", now, 10**12, integer=True)
    take(ev, "timeToFullyCharged", 2045, 1, integer=True)
    for key in ("statusOfChargerConnection", "dcDcConnectStatus", "chargerState",
                "disChargeConnectStatus"):
        take(ev, key, 255, integer=True)
    for key in ("chargeIAct", "chargeUAct", "dcChargePileIAct", "dcChargePileUAct",
                "disChargeIAct", "disChargeUAct"):
        take(ev, key, 2000)
        if isinstance(ev, dict) and ev.get(key) is not None and key not in fields:
            # A malformed electrical signal cannot corroborate a charge.
            fields.pop("chargerState", None)
    return fields


def _reading(data, vin):
    now = time.time_ns() // 1_000_000
    at = data.get("updateTime")
    if not re.fullmatch("[1-9][0-9]{12}", str(at)) or int(at) > now:
        raise _Failure("temporary")
    for part in (data, data.get("basic")):
        if isinstance(part, dict) and part.get("vin") not in (None, vin):
            raise _Failure("auth")
    ev = data.get("electricVehicleStatus")
    maint = data.get("additionalMaintenanceStatus")
    charge = _field(ev, "chargeLevel", 0, 100)
    if charge is None:
        raise _Failure("temporary")
    tyres = [_field(maint, "tyreStatus" + side, 100, 500) for side in _SIDES]
    fields = _display_fields(data, now)
    if None in tyres:
        fields.update({"tyreStatus" + side: p for side, p in zip(_SIDES, tyres) if p is not None})
    climate = data.get("climateStatus")
    cabin = _field(climate, "interiorTemp", -50, 85)
    if (isinstance(climate, dict) and climate.get("temperatureUpdateTime") is not None
            and "temperatureUpdateTime" not in fields):
        cabin = None
    result = dict(at=int(at), checked=now, battery_pct=charge,
                  range_km=_field(ev, "distanceToEmptyOnBatteryOnly", 0, 3000),
                  odometer_km=_field(maint, "odometer", 0, 9_999_999),
                  tyres_kpa=tyres if None not in tyres else None,
                  cabin_c=cabin)
    if fields:
        result["signals"] = fields
    return result


def _session(account):
    return dict(device_id=account.device.device_id, jwt_token=account.tokens.jwt_token,
                access_token=account.tokens.access_token, refresh_token=account.tokens.refresh_token)


async def _run(op, request, result):
    http = _HTTP(op)
    if op == "sms":
        number = request.get("number")
        if not isinstance(number, str) or not _MOBILE.fullmatch(number):
            raise _Failure("invalid")
        device = api.DeviceInfo(device_id=uuid.uuid4().hex.upper(), region_code="+86")
        account = api.Account(device=device, mobile=number)
        await api.LegacyZeekrClient(account, http).send_sms()
        result["pending"] = dict(number=number, device_id=device.device_id)
        return
    if op not in ("read", "login"):
        raise _Failure("invalid")
    state = request.get("pending" if op == "login" else "session")
    if (not isinstance(state, dict) or not isinstance(state.get("device_id"), str)
            or not re.fullmatch("[0-9A-F]{32}", state["device_id"])):
        raise _Failure("invalid")
    device = api.DeviceInfo(device_id=state["device_id"], region_code="+86")
    if op == "login":
        number, code = state.get("number"), request.get("code")
        if (not isinstance(number, str) or not _MOBILE.fullmatch(number)
                or not isinstance(code, str) or not re.fullmatch("[0-9]{4,8}", code)):
            raise _Failure("invalid")
        account = api.Account(device=device, mobile=number)
        rows = await api.LegacyZeekrClient(account, http).authenticate(code)
        vins = list(dict.fromkeys(row.vin for row in rows))
        if not vins:
            raise _Failure("empty")
        if (not all(_VIN.fullmatch(vin) for vin in vins)
                or len({vin[-6:] for vin in vins}) != len(vins)):
            raise _Failure("rejected")
        result.update(session=_session(account), vins=vins)
        return
    vin = request.get("vin")
    if not isinstance(vin, str) or not _VIN.fullmatch(vin):
        raise _Failure("invalid")
    values = {k: state.get(k) for k in ("jwt_token", "access_token", "refresh_token")}
    if (not all(isinstance(v, str) and len(v) <= 16384 for v in values.values())
            or not values["access_token"] or not values["jwt_token"]):
        raise _Failure("auth")
    account = api.Account(device=device, tokens=api.Tokens(**values))

    def updated():
        # A successful rotation invalidates the previous session even if the
        # following request or its validation fails.
        result["session"] = _session(account)

    data = await api.LegacyZeekrClient(account, http, on_update=updated).get_status(vin)
    updated()
    result["reading"] = _reading(data, vin)


def call(payload: str) -> str:
    """One operation per invocation. No error text or raw response crosses the bridge."""
    result = {}
    op = None
    try:
        obj = json.loads(payload)
        if not isinstance(obj, dict):
            raise _Failure("invalid")
        op = obj.get("op")
        asyncio.run(_run(op, obj, result))
        result["status"] = "ok"
    except _Failure as exc:
        result["status"] = exc.args[0]
        if len(exc.args) == 2 and exc.args[1]:
            result["retryAfter"] = exc.args[1]
    except api.errors.ZeekrAuthError:
        result["status"] = "auth" if op == "read" else "rejected"
    except api.errors.ZeekrApiError as exc:
        if exc.code in (api.const.NET_CODE_FREQUENT, api.const.NET_CODE_LIMIT):
            result["status"] = "limited"
        else:
            result["status"] = "temporary" if op == "read" else "rejected"
    except Exception:
        result["status"] = "temporary"
    return json.dumps(result, separators=(",", ":"), allow_nan=False)
