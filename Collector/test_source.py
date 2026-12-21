"""Synthetic, offline checks. No real library, account, network, or SMS needed."""
from contextlib import redirect_stdout
from dataclasses import dataclass
import hashlib
import io
from pathlib import Path
import ssl
import sys
import tempfile
from types import SimpleNamespace
from unittest import IsolatedAsyncioTestCase, TestCase, main
from unittest.mock import AsyncMock, MagicMock, patch

import setup_source as setup
import source

CAR = "TESTVEH1CLE" + "000001"
OTHER = "TESTVEH1CLE" + "000002"
STAMP = 1_800_000_000_000
MOBILE = "1" + "0" * 10


@dataclass
class Device:
    device_id: str = "test"
    region_code: str = "+86"


@dataclass
class State:
    access_token: str = "fixture"


class FakeAuthError(Exception):
    pass


def sample():
    return {
        "updateTime": str(STAMP),
        "electricVehicleStatus": {"chargeLevel": "64.5", "distanceToEmptyOnBatteryOnly": "315"},
        "additionalMaintenanceStatus": {
            "odometer": 123, "tyreStatusDriver": 240, "tyreStatusPassenger": "241.5",
            "tyreStatusDriverRear": 242, "tyreStatusPassengerRear": 243,
        },
        "climateStatus": {"interiorTemp": "-1.5", "currentTemperature": 24},
        "basic": {"position": "must-not-be-retained"},
    }


class AdapterTests(IsolatedAsyncioTestCase):
    def setUp(self):
        self.client = SimpleNamespace(send_sms=AsyncMock(), authenticate=AsyncMock(),
                                      get_status=AsyncMock(return_value=sample()))
        self.client.authenticate.return_value = [SimpleNamespace(vin=CAR), SimpleNamespace(vin=OTHER)]
        self.factory = MagicMock(return_value=self.client)
        api = SimpleNamespace(Account=lambda **args: SimpleNamespace(**{"tokens":State(), **args}),
                              DeviceInfo=Device, Tokens=State, LegacyZeekrClient=self.factory,
                              errors=SimpleNamespace(ZeekrAuthError=FakeAuthError))
        self.enterContext(patch.object(source, "load_api", return_value=api))
        self.enterContext(patch.dict(sys.modules, {"aiohttp":MagicMock()}))
        self.enterContext(patch.object(source.time, "time_ns", return_value=(STAMP+5000)*1_000_000))
        self.enterContext(patch.object(source.sys.stdin, "isatty", return_value=True))
        self.session = {"vehicle":CAR, "device":{"device_id":"test"}, "state":{"access_token":"before"}}

    async def prompt(self, confirm, choice="2"):
        self.output=io.StringIO()
        with redirect_stdout(self.output), patch.object(self.output, "isatty", return_value=True), \
             patch.object(source.getpass, "getpass", side_effect=[MOBILE, "000000"]), \
             patch("builtins.input", side_effect=[confirm, choice]):
            return await source.login()

    async def test_confirmed_login_and_choice(self):
        result=await self.prompt("SEND")
        self.client.send_sms.assert_awaited_once_with()
        self.client.authenticate.assert_awaited_once_with("000000")
        self.assertEqual(set(result), {"vehicle","device","state"})
        self.assertEqual(result["vehicle"], OTHER)
        for private in (MOBILE,CAR,OTHER,"fixture"):
            self.assertNotIn(private,self.output.getvalue())
        self.assertNotIn(MOBILE,str(result))

    async def test_no_auto_send_or_retry(self):
        with self.assertRaises(source.LoginRequired):
            await self.prompt("")
        self.client.send_sms.assert_not_awaited()
        self.client.send_sms.side_effect=OSError("sensitive")
        with self.assertRaises(source.TemporaryError) as problem:
            await self.prompt("SEND")
        self.assertNotIn("sensitive",str(problem.exception))
        self.client.send_sms.assert_awaited_once()
        self.client.authenticate.assert_not_awaited()

    async def test_no_guessing_vehicle(self):
        with self.assertRaises(source.LoginRequired):
            await self.prompt("SEND","")
        self.client.authenticate.return_value=[]
        with self.assertRaises(source.LoginRequired):
            await self.prompt("SEND")
        self.client.get_status.assert_not_awaited()

    async def test_status_whitelist_and_rotation(self):
        async def rotated(vin):
            self.factory.call_args.args[0].tokens.access_token="rotated"
            self.factory.call_args.kwargs["on_update"]()
            return sample()
        self.client.get_status.side_effect=rotated
        session,row=await source.read(self.session)
        self.assertEqual(session, self.session)
        self.assertEqual(session["state"]["access_token"],"rotated")
        self.client.get_status.assert_awaited_once_with(CAR)
        self.assertEqual(row,dict(at=STAMP,checked=STAMP+5000,battery_pct=64.5,range_km=315,
                                  odometer_km=123,tyres_kpa=[240,241.5,242,243],cabin_c=-1.5))

    async def test_rotation_survives_failed_poll(self):
        async def failed(vin):
            self.factory.call_args.args[0].tokens.access_token="rotated"
            self.factory.call_args.kwargs["on_update"]()
            raise OSError("sensitive")
        self.client.get_status.side_effect=failed
        with self.assertRaises(source.TemporaryError) as problem:
            await source.read(self.session)
        self.assertNotIn("sensitive",str(problem.exception))
        self.assertEqual(self.session["state"]["access_token"],"rotated")

    async def test_auth_and_identity(self):
        with self.assertRaises(source.LoginRequired):
            await source.read({})
        self.client.get_status.assert_not_awaited()
        self.client.get_status.return_value={**sample(),"vin":OTHER}
        with self.assertRaises(source.LoginRequired):
            await source.read(self.session)
        self.client.get_status.side_effect=FakeAuthError("sensitive")
        with self.assertRaises(source.LoginRequired) as problem:
            await source.read(self.session)
        self.assertNotIn("sensitive",str(problem.exception))

    async def test_optional_values(self):
        for value in [None,True,2.4,99.9,501,"invalid",float("nan")]:
            data=sample()
            data["additionalMaintenanceStatus"]["tyreStatusPassengerRear"]=value
            data["climateStatus"]["interiorTemp"]=86
            row=source._reading(data,CAR)
            self.assertIsNone(row["tyres_kpa"])
            self.assertIsNone(row["cabin_c"])
        for val in [-50,85]:
            data=sample()
            data["climateStatus"]["interiorTemp"]=val
            data["additionalMaintenanceStatus"].update(tyreStatusDriver=100,tyreStatusDriverRear=500)
            row=source._reading(data,CAR)
            self.assertEqual(row["tyres_kpa"],[100,241.5,500,243])
            self.assertEqual(row["cabin_c"],val)
        row=source._reading(dict(updateTime=STAMP,electricVehicleStatus={"chargeLevel":48}),CAR)
        for key in ("range_km","odometer_km","tyres_kpa","cabin_c"):
            self.assertIsNone(row[key])

    async def test_reject_bad_time_and_charge(self):
        for t in [None,STAMP+5001,STAMP/1000,True,"bad"]:
            with self.assertRaises(source.TemporaryError):
                source._reading({**sample(),"updateTime":t},CAR)
        for v in [None,True,101,-1,"1e2",float("nan"),"bad"]:
            with self.assertRaises(source.TemporaryError):
                source._reading({**sample(),"electricVehicleStatus":{"chargeLevel":v}},CAR)

    async def test_transport_policy(self):
        mock=MagicMock()
        http=source._Transport(mock)
        for url in ("http://api-gw-toc.zeekrlife.com", "https://example.invalid/",
                    "https://api-gw-toc.zeekrlife.com@example.invalid/"):
            with self.assertRaises(source.TemporaryError):
                http.request("GET",url)
        mock.request.assert_not_called()
        http.request("GET","https://api-gw-toc.zeekrlife.com")
        self.assertEqual(mock.request.call_args.kwargs,dict(ssl=True,allow_redirects=False))
        ctx=SimpleNamespace()
        await source._once(None,ctx,None)
        with self.assertRaises(source.TemporaryError):
            await source._once(None,ctx,None)


class InstallerTests(TestCase):
    def setUp(self):
        tmp=self.enterContext(tempfile.TemporaryDirectory())
        self.folder=Path(tmp)/".vendor"/"synthetic_zeekr"
        self.enterContext(patch.object(setup,"PACKAGE",self.folder))
        self.enterContext(patch.object(setup,"HASHES",{"__init__.py":hashlib.sha256(b"").hexdigest()}))
        self.conn=self.enterContext(patch.object(setup.http.client,"HTTPSConnection"))
        self.response=self.conn.return_value.getresponse.return_value
        self.response.status=200
        self.response.read.return_value=b""

    def test_verified_once_then_no_further_fetch(self):
        setup.install()
        setup.install()
        self.conn.assert_called_once()
        context=self.conn.call_args.kwargs["context"]
        self.assertTrue(context.check_hostname)
        self.assertEqual(context.verify_mode,ssl.CERT_REQUIRED)
        self.assertEqual(self.conn.call_args.args[0],"raw.githubusercontent.com")
        self.assertIn(setup.COMMIT,self.conn.return_value.request.call_args.args[1])
        (self.folder/"__init__.py").write_bytes(b"changed")
        with self.assertRaises(ValueError):
            setup.load_api()

    def test_bad_hash_or_redirect_never_activates(self):
        for status in (302,200):
            self.response.status=status
            self.response.read.return_value=b"corrupt"
            with self.assertRaises(ValueError):
                setup.install()
            self.assertFalse(self.folder.exists())


if __name__ == "__main__":
    main()
