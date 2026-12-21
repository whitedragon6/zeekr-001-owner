"""One authorized shared vehicle, no command channel. Callers own session storage."""
from contextlib import asynccontextmanager
from dataclasses import asdict
import getpass
import re
import sys
import time
from urllib.parse import urlsplit
import uuid
import warnings

from setup_source import load_api


class LoginRequired(Exception):
    """The user must sign in interactively."""


class TemporaryError(Exception):
    """No reading should be recorded for this attempt."""


class _Transport:
    def __init__(self, http):
        self.http = http

    def request(self, method, url, **options):
        dest = urlsplit(url)
        if (method not in ("GET", "POST") or dest.scheme != "https"
                or dest.netloc not in ("api-gw-toc.zeekrlife.com", "snc-tsp-api.zeekrlife.com")):
            raise TemporaryError("已阻止非预期的服务地址。")
        return self.http.request(method, url, ssl=True, allow_redirects=False, **options)


async def _once(_http, context, _params):
    # The upstream SMS operation uses GET. Do not repeat a sent request on disconnect.
    if getattr(context, "sent", False):
        raise TemporaryError("请求连接中断，未自动重发。")
    context.sent = True


@asynccontextmanager
async def _connection():
    try:
        import aiohttp
        api = load_api()
    except Exception:
        raise TemporaryError("请先安装 Python 依赖并运行 setup_source.py。") from None
    try:
        trace = aiohttp.TraceConfig()
        trace.on_request_headers_sent.append(_once)
        async with aiohttp.ClientSession(trust_env=False, cookie_jar=aiohttp.DummyCookieJar(),
                                         trace_configs=[trace]) as http:
            yield api, _Transport(http)
    except (LoginRequired, TemporaryError):
        raise
    except api.errors.ZeekrAuthError:
        raise LoginRequired("登录已失效，请重新登录副账号。") from None
    except (EOFError, KeyboardInterrupt):
        raise LoginRequired("已取消登录。") from None
    except Exception:
        raise TemporaryError("未取得有效响应，请稍后再试。") from None


def _hidden(prompt):
    with warnings.catch_warnings():
        warnings.simplefilter("error", getpass.GetPassWarning)
        return getpass.getpass(prompt, stream=sys.stdout).strip()


def _vehicle_id(value):
    if not isinstance(value, str) or not re.fullmatch("[A-HJ-NPR-Z0-9]{17}", value):
        raise LoginRequired("车辆标识无效，请重新确认授权。")
    return value


def _choose(rows):
    vehicles = list(dict.fromkeys(_vehicle_id(row.vin) for row in rows))
    if not vehicles:
        raise LoginRequired("副账号没有已授权车辆，请先在极氪 App 核对车辆分享。")
    if len(vehicles) == 1:
        return vehicles[0]
    for n, vehicle in enumerate(vehicles, 1):
        print(f"{n}. 车架号末六位 {vehicle[-6:]}")
    if len(set(v[-6:] for v in vehicles)) != len(vehicles):
        raise LoginRequired("有车辆尾号相同，无法可靠区分，请核对授权列表。")
    choice = input("请选择要读取的车辆编号，留空取消：").strip()
    if choice not in {str(i) for i in range(1, len(vehicles) + 1)}:
        raise LoginRequired("未选择有效车辆，已取消。")
    return vehicles[int(choice) - 1]


def _session(account, vehicle):
    return {"vehicle": vehicle, "device": asdict(account.device), "state": asdict(account.tokens)}


async def login() -> dict:
    if not (sys.stdin.isatty() and sys.stdout.isatty()):
        raise LoginRequired("请在交互式终端内登录。")
    async with _connection() as (api, http):
        number = _hidden("请输入已获车辆分享授权的副账号手机号（隐藏输入，留空取消）：")
        if not re.fullmatch("1[0-9]{10}", number):
            raise LoginRequired("未输入有效的中国大陆手机号，未发送短信。")
        if input(f"号码尾号 {number[-4:]}。确认只申请一次短信请输入 SEND，其他输入取消：").strip() != "SEND":
            raise LoginRequired("已取消，未发送短信。")
        device = api.DeviceInfo(device_id=uuid.uuid4().hex.upper(), region_code="+86")
        account = api.Account(mobile=number, device=device)
        client = api.LegacyZeekrClient(account, http)
        await client.send_sms()
        code = _hidden("已申请一次短信。请输入验证码（隐藏输入，留空取消，不会自动重发）：")
        if not re.fullmatch("[0-9]{4,8}", code):
            raise LoginRequired("未输入有效验证码，已取消。")
        vehicles = await client.authenticate(code)
        return _session(account, _choose(vehicles))


def _number(section, field, low, high):
    value = section.get(field) if isinstance(section, dict) else None
    if isinstance(value, str) and re.fullmatch(r"-?[0-9]{1,13}(?:\.[0-9]{1,9})?", value):
        value = float(value)
    return value if type(value) in (int, float) and low <= value <= high else None


def _reading(data, vehicle):
    checked = time.time_ns() // 1_000_000
    stamp = data.get("updateTime")
    if not re.fullmatch("[1-9][0-9]{12}", str(stamp)) or int(stamp) > checked:
        raise TemporaryError("缺少有效的车辆上报时间。")
    for section in (data, data.get("basic")):
        if isinstance(section, dict) and section.get("vin") not in (None, vehicle):
            raise LoginRequired("车辆标识不匹配，请核对授权。")
    ev = data.get("electricVehicleStatus")
    maintenance = data.get("additionalMaintenanceStatus")
    battery = _number(ev, "chargeLevel", 0, 100)
    if battery is None:
        raise TemporaryError("本次上报缺少有效电量。")
    tyres = [_number(maintenance, "tyreStatus" + side, 100, 500)
             for side in ("Driver", "Passenger", "DriverRear", "PassengerRear")]
    return {
        "at": int(stamp), "checked": checked, "battery_pct": battery,
        "range_km": _number(ev, "distanceToEmptyOnBatteryOnly", 0, 3000),
        "odometer_km": _number(maintenance, "odometer", 0, 9_999_999),
        "tyres_kpa": tyres if None not in tyres else None,
        "cabin_c": _number(data.get("climateStatus"), "interiorTemp", -50, 85),
    }


async def read(session: dict) -> tuple[dict, dict]:
    """Persist the passed session even after a failed read if the client rotated it."""
    async with _connection() as (api, http):
        try:
            vehicle = _vehicle_id(session["vehicle"])
            account = api.Account(device=api.DeviceInfo(**session["device"]),
                                  tokens=api.Tokens(**session["state"]))
        except (KeyError, TypeError, ValueError):
            raise LoginRequired("本机会话不完整，请重新登录。") from None

        if not account.device.device_id or not account.tokens.access_token:
            raise LoginRequired("本机会话不完整，请重新登录。")

        def updated():
            session.update(_session(account, vehicle))

        client = api.LegacyZeekrClient(account, http, on_update=updated)
        data = await client.get_status(vehicle)
        return _session(account, vehicle), _reading(data, vehicle)
