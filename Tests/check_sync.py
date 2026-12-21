"""Offline cross-language check. No account, vehicle, Keychain or cloud calls."""
import base64
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(root / "Collector"))
import collector


def main():
    os.umask(0o077)
    with tempfile.TemporaryDirectory() as home:
        build = Path(home)
        exe = build / "owner-tests"
        subprocess.run(["swiftc", "Readings.swift", "OwnerFeed.swift", "Tests/OwnerFeedTest.swift",
                        "-o", str(exe)], check=True, cwd=root)
        subprocess.run([str(exe)], check=True)
        payloads = []
        for j in (0, 1):
            key = secrets.token_bytes(32)
            code = base64.urlsafe_b64encode(key).decode().rstrip("=")
            profile = {"id": secrets.token_hex(16)}
            series = None
            now = collector.now_ms()
            for i in range(12):
                check = now - (11-i)*180_000
                row = dict(at=check-4_000, checked=check, battery_pct=85-i-j*10,
                           odometer_km=21000+i*5, range_km=412-i*5,
                           tyres_kpa=[239,241,241,240], cabin_c=21.5)
                series = collector.batch(profile, series, row, check)
            path = build / f"example-{j}"
            collector.write(path, collector.seal(key,series))
            payloads.append((path, code))
        for path, secret in payloads:
            for _, candidate in payloads:
                p = subprocess.run([exe,"--fixture",path], input=candidate+"\n", capture_output=True, text=True)
                if candidate == secret:
                    assert p.returncode == 0 and "12 readings, tyres: true, cabin: true" in p.stdout
                else:
                    assert p.returncode == 1 and "Invalid test fixture" in p.stdout
    print("Python → Swift verified. Two independent feeds, two valid pairings, both cross-pairings rejected.")


if __name__ == "__main__":
    main()
