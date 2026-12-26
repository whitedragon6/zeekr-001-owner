"""Offline native transport replay with synthetic values only."""
import asyncio
from contextlib import redirect_stdout, redirect_stderr
import io
import json
from pathlib import Path
import sys
import time
from types import SimpleNamespace
import unittest
from unittest.mock import patch, Mock

root = Path(__file__).resolve().parents[1]
vendor = root / "Collector/.vendor"
sys.path.insert(0, str(root / "Runtime"))
sys.path.insert(0, str(vendor))
request = Mock()
sys.modules["phone_http"] = SimpleNamespace(request=request)
import phone_client as client

CAR = "TESTVEH1CLE" + "000001"
OTHER = "TESTVEH1CLE" + "000002"
NUMBER = "1" + "0"*10
SESSION = dict(device_id="A"*32, jwt_token="token0", access_token="old", refresh_token="unused")
PENDING = dict(device_id="A"*32, number=NUMBER)
AT = 1_800_000_000_000
SAMPLE = dict(updateTime=str(AT), electricVehicleStatus=dict(chargeLevel="64.5",
              distanceToEmptyOnBatteryOnly=315), additionalMaintenanceStatus=dict(
              odometer="123", tyreStatusDriver="240", tyreStatusPassenger=241.5,
              tyreStatusDriverRear=242, tyreStatusPassengerRear=243),
              climateStatus=dict(interiorTemp="-1.5"),
              basic=dict(vin=CAR, location="sensitive"))
CREDENTIALS = dict(accessToken="test-a", refreshToken="test-r")


def response(data=None, code="000000"):
    return (200, json.dumps(dict(code=code, data=data, msg="sensitive")).encode())


def run(op="read", **kwargs):
    if op=="read":
        kwargs.setdefault("vin", CAR)
        kwargs.setdefault("session", SESSION)
    if op=="login":
        kwargs.setdefault("pending", PENDING)
        kwargs.setdefault("code", "098765")
    output = io.StringIO()
    with redirect_stdout(output), redirect_stderr(output):
        raw = client.call(json.dumps(dict(op=op, **kwargs)))
    assert "sensitive" not in raw and output.getvalue()==""
    return json.loads(raw)


class PhoneTest(unittest.TestCase):
    def setUp(self):
        request.reset_mock()
        request.side_effect = AssertionError("unexpected network")
        self.enterContext(patch.object(time, "time_ns", return_value=(AT + 5000) * 1_000_000))

    def test_flow(self):
        request.side_effect=[response(), response({"jwtToken":"test-j"}), response(CREDENTIALS),
                response([{"vin":CAR, "plateNo":"sensitive"},{"vin":OTHER},{"vin":CAR}]),
                response(SAMPLE)]
        sms=run("sms", number=NUMBER)
        self.assertEqual(sms["status"], "ok")
        login=run("login", pending=sms["pending"])
        self.assertEqual(login["status"],"ok")
        self.assertEqual(login["vins"], [CAR, OTHER])
        self.assertEqual(set(login["session"]),set(SESSION))
        self.assertNotIn(NUMBER, str(login))
        self.assertNotIn("098765", str(login))
        row=run(session=login["session"])
        self.assertEqual(row["status"],"ok")
        self.assertEqual(row["reading"], dict(at=AT, checked=AT+5000, battery_pct=64.5, range_km=315,
                         odometer_km=123, tyres_kpa=[240,241.5,242,243], cabin_c=-1.5))
        self.assertEqual(request.call_count,5)
        for attempt in request.call_args_list:
            method, url, headers, body=attempt.args
            self.assertIn(method,("GET","POST"))
            self.assertIsInstance(headers,dict)
            self.assertTrue(all(type(k)==str and type(v)==str for k,v in headers.items()))
            self.assertTrue(body is None or isinstance(body,bytes))

    def test_sms_no_retry_and_redacted(self):
        for value, expected in [(OSError("sensitive"),"network"),((429,b""),"limited"),
                                 ((503,b""),"temporary"),(response(code="4290101"),"limited"),
                                 ((401,b""),"rejected"),((302,b""),"temporary")]:
            request.reset_mock()
            request.side_effect=[value]
            self.assertEqual(run("sms",number=NUMBER),dict(status=expected))
            self.assertEqual(request.call_count,1)

    def test_request_retry_after_and_date(self):
        from email.utils import formatdate
        deadline=formatdate(AT / 1000 + 185, usegmt=True)
        for status, header, failure, seconds in [
            (429, "1800", "limited", 1800), (503, deadline, "temporary", 180),
            (429, "987654", "limited", 86400), (503, "0", "temporary", None),
            (429, "sensitive", "limited", None), (500, "123", "temporary", None)
        ]:
            request.reset_mock()
            request.side_effect=[(status, b"sensitive", header)]
            expected={"status":failure}
            if seconds is not None:
                expected["retryAfter"]=seconds
            self.assertEqual(run("sms",number=NUMBER), expected)
            self.assertEqual(request.call_count,1)

    def test_partial_invalid_and_oversized_bodies(self):
        good=response(SAMPLE)[1]
        for value in [(206,good), (200,b""), (200,good[:-2]), (200,b"\xff"),
                      (200,b" "*2_097_153), (200,good.replace(b'"chargeLevel":',b'"chargeLevel":1,"chargeLevel":'))]:
            request.reset_mock()
            request.side_effect=[value]
            self.assertEqual(run()["status"],"temporary")
            self.assertEqual(request.call_count,1)

    def test_backoff_after_rotation_keeps_session(self):
        for error, status in [(429,"limited"),(503,"temporary")]:
            request.side_effect=[(401,b""),response(CREDENTIALS),(error,b"sensitive","2100")]
            row=run()
            self.assertEqual(row["status"],status)
            self.assertEqual(row["retryAfter"],2100)
            self.assertEqual(row["session"]["refresh_token"],"test-r")
            self.assertNotIn("reading",row)

    def test_login_rejected(self):
        for rows, expected in [([], "empty"),([dict(vin="bad")], "rejected"),
                              ([dict(vin=CAR),dict(vin="G"+CAR[1:])],"rejected")]:
            request.side_effect=[response({"jwtToken":"test-j"}),response(CREDENTIALS), response(rows)]
            self.assertEqual(run("login"),dict(status=expected))

    def test_read_rotated_session_after_failure(self):
        for value, expected in [(OSError("sensitive"),"network"),(response(SAMPLE),"ok"),
                           (response({"updateTime":AT}),"temporary"),((401,b""),"auth")]:
            request.side_effect=[(401,b""),response(CREDENTIALS),value]
            result=run()
            self.assertEqual(result["status"],expected)
            self.assertEqual(result["session"]["refresh_token"],"test-r")
            self.assertEqual(result["session"]["access_token"],"test-a")
            self.assertEqual("reading" in result,expected=="ok")

    def test_no_refresh_token(self):
        request.side_effect=[response({"jwtToken":"test-j"}), response(dict(accessToken="test-a")),
                             response([dict(vin=CAR)]), response(SAMPLE), (401,b"")]
        login=run("login")
        self.assertEqual(login["session"]["refresh_token"], "")
        self.assertEqual(run(session=login["session"])["status"], "ok")
        self.assertEqual(run(session=login["session"])["status"], "auth")
        self.assertEqual(request.call_count,5)

    def test_validation(self):
        for bad in [dict(updateTime=AT+5001),dict(updateTime=True),dict(electricVehicleStatus=dict(chargeLevel=101)),
                    dict(electricVehicleStatus=dict(chargeLevel=False)), dict(vin=OTHER),dict(basic=dict(vin=OTHER))]:
            request.side_effect=[response({**SAMPLE,**bad})]
            result=run()
            self.assertIn(result["status"], ("temporary","auth"))
            self.assertNotIn("reading",result)
        request.side_effect=[response(dict(updateTime=AT, electricVehicleStatus=dict(chargeLevel=0)))]
        row=run()["reading"]
        self.assertEqual(row["battery_pct"],0)
        self.assertIsNone(row["tyres_kpa"])
        self.assertIsNone(row["cabin_c"])

    def test_display_fields_are_restricted_and_timestamped(self):
        ev = dict(SAMPLE["electricVehicleStatus"], statusOfChargerConnection=3,
                  dcDcConnectStatus=0, chargerState="2", chargeIAct=16, chargeUAct="220",
                  timeToFullyCharged=43, disChargeConnectStatus=0, private="sensitive")
        data = dict(SAMPLE, electricVehicleStatus=ev, basic=dict(speed=0, gps="sensitive"),
                    climateStatus=dict(winPosDriver=33, winPosDriverRear=0,
                                       temperatureUpdateTime=str(AT-1000), interiorTemp=20),
                    drivingSafetyStatus=dict(trunkOpenStatus=1, centralLockingStatus=2,
                                             doorOpenStatusDriver=0, doorLockStatusDriver=1),
                    drivingBehaviourStatus=dict(gearAutoStatus=0, route="sensitive"))
        request.side_effect=[response(data)]
        fields=run()["reading"]["signals"]
        self.assertEqual(fields, dict(speed=0, gearAutoStatus=0, winPosDriver=33, winPosDriverRear=0,
                         temperatureUpdateTime=AT-1000, trunkOpenStatus=1, centralLockingStatus=2,
                         doorOpenStatusDriver=0, doorLockStatusDriver=1, statusOfChargerConnection=3,
                         dcDcConnectStatus=0, chargerState=2, chargeIAct=16, chargeUAct=220,
                         timeToFullyCharged=43, disChargeConnectStatus=0))

    def test_display_fields_reject_bad_units_and_sentinels(self):
        for eta in (-1, 0, 1.1, 2046, 2047, True):
            ev = dict(chargeLevel=71, chargerState=2, chargeIAct="NaN", timeToFullyCharged=eta)
            data = dict(updateTime=AT, electricVehicleStatus=ev,
                        climateStatus=dict(winPosDriver=101, temperatureUpdateTime=AT+10000, interiorTemp=26),
                        basic=dict(speed=True), drivingBehaviourStatus=dict(gearAutoStatus=-1),
                        drivingSafetyStatus=dict(centralLockingStatus=1.25, trunkOpenStatus=9),
                        additionalMaintenanceStatus=dict(tyreStatusDriver="242", tyreStatusPassenger=999))
            request.side_effect=[response(data)]
            row=run()["reading"]
            self.assertIsNone(row["tyres_kpa"])
            self.assertIsNone(row["cabin_c"])
            self.assertEqual(row["signals"], {"tyreStatusDriver":242})

    def test_closed_surface(self):
        for op,args in [("sms", {"number":"invalid"}),("login",{"code":"１２３４"}),
                        ("read",{"vin":"bad"}),("locate",{}),("send",{})]:
            self.assertEqual(run(op,**args), {"status":"invalid"})
        async def challenge():
            for method,url in [("POST","https://"+client._TSP+"/control"), ("GET","http://"+client._TSP),
                                 ("GET","https://example.invalid/"+client.api.const.PATH_LEGACY_STATUS),
                                 ("GET","https://"+client._TSP+"@example.invalid"+client.api.const.PATH_LEGACY_STATUS),
                                 ("GET","https://"+client._GATEWAY+client.api.const.PATH_LEGACY_SMS)]:
                with self.assertRaises(client._Failure):
                    async with client._HTTP("read").request(method,url,data=None,headers={},timeout=1):
                        self.fail()
        asyncio.run(challenge())
        request.assert_not_called()


if __name__ == "__main__":
    unittest.main()
