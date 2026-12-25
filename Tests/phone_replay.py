"""Synthetic embedded smoke test. Requires no unittest, no account or network.

Run after preparing the pinned client. No actual URLSession calls.
"""
import json
from pathlib import Path
import sys
import time
from types import SimpleNamespace
from urllib.parse import urlsplit

root = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(root / "Collector/.vendor"), str(root / "Runtime")]

VIN = "TESTVEH1CLE" + "000001"
NUMBER = "1" + "0" * 10
CODE = "098765"


def queue():
    def reply(data=None):
        return [200, {"code":"000000", "data":data}]
    return [
        reply(),
        reply(dict(jwtToken="mock-jwt")),
        reply(dict(accessToken="mock-old", refreshToken="mock-rotation")),
        reply([dict(vin=VIN)]),
        [401, {}],
        reply(dict(accessToken="mock-new", refreshToken="mock-renewed")),
        reply(dict(updateTime=int(time.time()*1000)-60000, vin=VIN,
                   electricVehicleStatus=dict(chargeLevel="64.5", distanceToEmptyOnBatteryOnly=315),
                   additionalMaintenanceStatus=dict(odometer=123, tyreStatusDriver=240,
                       tyreStatusPassenger=241.5, tyreStatusDriverRear=242, tyreStatusPassengerRear=243),
                   climateStatus=dict(interiorTemp=-1.5))),
    ]


def smoke():
    replies=queue()
    methods=[]
    def fake(method, url, headers, body):
        methods.append(method)
        assert VIN not in url and "{" not in urlsplit(url).path
        assert all(type(k)==type(v)==str for k,v in headers.items())
        assert body is None if method=="GET" else type(body)==bytes
        status,data=replies.pop(0)
        return status,json.dumps(data).encode()

    # Replace and restore any native module as well as the adapter's cached reference.
    saved=sys.modules.get("phone_http")
    transport=SimpleNamespace(request=fake)
    sys.modules["phone_http"]=transport
    import phone_client
    old=phone_client.phone_http
    phone_client.phone_http=transport
    try:
        def run(**args):
            result=json.loads(phone_client.call(json.dumps(args)))
            if result.get("status")!="ok":
                raise ValueError("Failed " + args["op"] + " step " + str(len(methods)))
            return result
        sms=run(op="sms",number=NUMBER)
        login=run(op="login",pending=sms["pending"],code=CODE)
        assert login["vins"]==[VIN]
        row=run(op="read",session=login["session"],vin=VIN)
        assert row["session"]["access_token"]=="mock-new"
        assert row["session"]["refresh_token"]=="mock-renewed"
        assert row["reading"]["battery_pct"]==64.5
        assert methods==["GET","POST","POST","GET","GET","POST","GET"] and not replies
        return "7 mock calls passed"
    finally:
        phone_client.phone_http=old if saved is None else saved
        if saved is None:
            sys.modules.pop("phone_http",None)
        else:
            sys.modules["phone_http"]=saved


if __name__=="__main__":
    print(json.dumps(queue()) if "--queue" in sys.argv else smoke())
