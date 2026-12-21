"""A single, read-only scheduled pass for one owner's Mac."""
import asyncio
import base64
from copy import deepcopy
import fcntl
import json
import os
from pathlib import Path
import secrets
import sys
import tempfile
import time

from cryptography.hazmat.primitives.ciphers.aead import AESGCM

HOME = Path.home()
ROOT = HOME / "Library/Application Support/ZeekrOwnerJournal"
DRIVE = HOME / "Library/Mobile Documents/com~apple~CloudDocs"
FEED = DRIVE / "车主手记同步/owner-feed.json"
AAD = b"zeekr-owner-journal/feed/v1"
LIMIT = 5000


class Problem(Exception):
    pass


def now_ms():
    return time.time_ns() // 1_000_000


def write(path, data):
    if path.is_symlink() or path.parent.is_symlink():
        raise Problem("同步目录不能是符号链接。")
    fd, tmp = tempfile.mkstemp(dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    finally:
        Path(tmp).unlink(missing_ok=True)


def encode(obj):
    return json.dumps(obj, separators=(",", ":"), allow_nan=False).encode()


def seal(key, payload):
    nonce = secrets.token_bytes(12)
    encrypted = AESGCM(key).encrypt(nonce, encode(payload), AAD)
    return encode(dict(v=1, nonce=base64.b64encode(nonce).decode(),
                       ciphertext=base64.b64encode(encrypted).decode()))


def existing(profile):
    if FEED.is_symlink() or FEED.parent.is_symlink():
        raise Problem("请检查同步目录。")
    if FEED.with_name("."+FEED.name+".icloud").exists():
        raise Problem("iCloud 云盘中已有快照，请先在访达将其下载到本机。")
    if not FEED.exists():
        if profile and profile.get("published"):
            raise Problem("未找到已发布的同步文件。请先检查 iCloud 云盘是否已登录、已下载。")
        return None
    if not profile or not FEED.is_file() or FEED.stat().st_size > 2 * 1024**2:
        raise Problem("发现已有的同步文件。为保护原数据，本次不会覆盖。")
    try:
        box = json.loads(FEED.read_bytes())
        if box["v"] != 1:
            raise ValueError()
        data = json.loads(AESGCM(bytes.fromhex(profile["key"])).decrypt(
            base64.b64decode(box["nonce"], validate=True),
            base64.b64decode(box["ciphertext"], validate=True), AAD))
        if data["vehicle"] != profile["id"] or not data["readings"]:
            raise ValueError()
        return data
    except Exception:
        raise Problem("已有文件与本机不匹配或尚未下载。请检查 iCloud 云盘，勿覆盖他人的文件。") from None


def measured(v, lo, hi):
    return type(v) in (int, float) and lo <= v <= hi


def batch(profile, prior, record, now):
    # Only these five fields may enter the historical series. No account, identity or location.
    row = {k: record.get(k) for k in ("at", "checked", "battery_pct", "range_km", "odometer_km")}
    at, checked = row["at"], row["checked"]
    if not (type(at) is int and type(checked) is int and 1_000_000_000_000 <= at <= checked <= now
            and measured(row["battery_pct"], 0, 100)
            and (row["range_km"] is None or measured(row["range_km"], 0, 3000))
            and (row["odometer_km"] is None or measured(row["odometer_km"], 0, 9_999_999))):
        raise Problem("没有获得可验证的车辆读数。")
    rows = prior["readings"] if prior else []
    prev = rows[-1] if rows else None
    if prev and (at < prev["at"] or checked < prev["checked"] or now < prior["issued"]):
        raise Problem("收到更早的快照，保留原数据。")
    if prev and at == prev["at"]:
        if any(row[k] is not None and prev[k] is not None and row[k] != prev[k]
               for k in ("battery_pct", "range_km", "odometer_km")):
            raise Problem("同一上报时间的数字发生冲突，保留原数据。")
        for k in ("range_km", "odometer_km"):
            if row[k] is None:
                row[k] = prev[k]
        rows = rows[:-1]
    tyres, cabin = record.get("tyres_kpa"), record.get("cabin_c")
    if type(tyres) is not list or len(tyres) != 4 or not all(measured(x, 100, 500) for x in tyres):
        tyres = None
    details = dict(tyres_kpa=tyres, cabin_c=cabin if measured(cabin, -50, 85) else None)
    return dict(v=1, vehicle=profile["id"], issued=now,
                readings=rows[-(LIMIT-1):] + [row], details=details)


def setup_folder():
    if not DRIVE.is_dir():
        raise Problem("请先在这台 Mac 上开启个人 iCloud 云盘。")
    if FEED.parent.is_symlink():
        raise Problem("同步目录不能是符号链接。")
    FEED.parent.mkdir(mode=0o700, exist_ok=True)
    with tempfile.TemporaryFile(dir=FEED.parent):
        pass


def display_code(profile):
    if not (sys.stdin.isatty() and sys.stdout.isatty()):
        raise Problem("请在 Mac 本机的终端查看配对码。")
    print("仅在自己的 iPhone 上输入下方配对码，切勿转发或截屏。")
    print(base64.urlsafe_b64encode(bytes.fromhex(profile["key"])).decode().rstrip("="))


def mark(note, delay=300, *, paused=False):
    write(ROOT / "progress", encode(dict(note=note, next=now_ms()+delay*1000, paused=paused)))


def state():
    path = ROOT / "progress"
    return json.loads(path.read_bytes()) if path.exists() else {}


def clock(stamp):
    return time.strftime("%m-%d %H:%M:%S", time.localtime(stamp/1000))


async def collect(profile, previous, source, vault):
    original = profile["session"]
    session = deepcopy(original)
    mark("正在读取上次车辆上报", 300)
    try:
        new_session, row = await asyncio.wait_for(source.read(session), timeout=50)
        if session["vehicle"] != original["vehicle"] or new_session["vehicle"] != original["vehicle"]:
            raise Problem("车辆选择变化，请重新确认。")
        session = new_session
    except source.LoginRequired:
        mark("授权失效，已停止查询。请重新运行安装或更新并配对。", paused=True)
        return False
    except (source.TemporaryError, asyncio.TimeoutError):
        mark("读取暂时失败，30 分钟后再试。", 1800)
        return False
    finally:
        if session.get("vehicle") == original["vehicle"] and session != original:
            profile["session"] = session
            vault.save(profile)
    payload = batch(profile, previous, row, now_ms())
    write(FEED, seal(bytes.fromhex(profile["key"]), payload))
    if not profile.get("published"):
        profile["published"] = True
        vault.save(profile)
    rows = payload["readings"]
    changed = len(rows) > 1 and rows[-1]["at"] > rows[-2]["at"] and (
        rows[-1]["odometer_km"] != rows[-2]["odometer_km"] or
        rows[-1]["battery_pct"] != rows[-2]["battery_pct"])
    faster = changed and row["checked"]-row["at"] < 180_000
    mark("密文已写入本机 iCloud 云盘目录", 110 if faster else 290)
    return True


async def execute(cmd, source, vault):
    status = state()
    if cmd == "poll" and (status.get("paused") or status.get("next", 0) > now_ms()):
        return
    profile = vault.load()
    if cmd == "logout":
        # Only remove the parcel if it authenticates with this owner's key.
        try:
            if profile and existing(profile):
                FEED.unlink()
        except (Problem, OSError):
            print("云盘文件无法核实，已保留，请自行检查。")
        vault.delete()
        (ROOT / "progress").unlink(missing_ok=True)
        (ROOT / "background").unlink(missing_ok=True)
        print("本机采集会话和密钥已清除。手机已接收的记录需在手机管理。")
        return
    if cmd == "status":
        print(status.get("note", "等待首次配置") if profile else "尚未配置")
        receipt = ROOT / "background"
        if profile and receipt.is_file():
            print("上次后台写入", clock(int(receipt.read_text())))
        elif profile:
            print("暂未记录后台写入。首次安装后请等约 5 分钟。")
        if profile:
            packet = existing(profile)
            if packet:
                latest = packet["readings"][-1]
                print("车辆上报", clock(latest["at"]), "  Mac 读取", clock(latest["checked"]),
                      "  缓存条数", len(packet["readings"]))
        return
    if cmd == "code" and profile:
        display_code(profile)
        return
    if cmd != "setup" and not profile:
        raise Problem("请先完成采集服务配置。")
    setup_folder()
    previous = existing(profile)
    if cmd == "rotate":
        if not previous:
            raise Problem("请先完成首次采集。")
        new = dict(profile, key=secrets.token_hex(32))
        replacement = seal(bytes.fromhex(new["key"]), previous)
        vault.save(new)
        try:
            write(FEED, replacement)
        except Exception:
            vault.save(profile)
            raise
        print("新密钥已生效。旧码仍可访问此前留存的旧文件。请断开手机同步后重新配对。")
        display_code(new)
        return
    if cmd == "setup":
        print("仅限自己获授权的车辆。社区客户端可能导致同号掉线或受限，不会发送车控指令。")
        if not profile or status.get("paused"):
            session = await source.login()
            if profile and session["vehicle"] != profile["session"]["vehicle"]:
                raise Problem("请重新选择原车。更换车辆前必须先解绑，避免混入原车记录。")
            if not profile:
                profile = dict(id=secrets.token_hex(16), key=secrets.token_hex(32))
            profile["session"] = session
            vault.save(profile)
        elif previous:
            print("已保留原会话和配对。")
            display_code(profile)
            return
    ok = await collect(profile, previous, source, vault)
    if cmd == "poll" and ok:
        write(ROOT / "background", str(now_ms()).encode())
    if cmd == "setup":
        if not ok:
            raise Problem(state()["note"])
        print("首份快照已就绪。用 iPhone 选择 iCloud 云盘中的「车主手记同步」文件夹。")
        display_code(profile)


def main():
    import source
    import vault
    os.umask(0o077)
    if len(sys.argv) != 2 or sys.argv[1] not in {"setup","status","poll","code","rotate","logout"}:
        return 2
    cmd = sys.argv[1]
    ROOT.mkdir(mode=0o700,parents=True,exist_ok=True)
    with (ROOT/"running.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            if cmd != "poll":
                print("另一个采集任务正在执行，请稍后再试。")
            return 0 if cmd=="poll" else 1
        try:
            asyncio.run(execute(cmd,source,vault))
        except (Exception,KeyboardInterrupt) as err:
            msg = str(err) if isinstance(err,Problem) else "本次未完成。请检查登录、钥匙串、iCloud 云盘权限和网络。"
            if isinstance(err,vault.VaultError):
                msg="无法访问 Mac 钥匙串。请解锁，并在终端选择「查看状态」核对权限。"
            elif isinstance(err,PermissionError):
                msg="无法访问同步目录，请核对 iCloud 云盘的文件访问授权。"
            elif isinstance(err,(source.LoginRequired,source.TemporaryError)):
                msg="登录或读取未完成。请核对分享车辆、手机验证和网络，不要连续请求验证码。"
            if cmd == "poll":
                mark(msg, 1800)
            else:
                print(msg)
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
