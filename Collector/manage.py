"""Per-user installer and launchd controls for 车主手记."""
import os
import plistlib
import subprocess
import sys
import tempfile
from pathlib import Path

SOURCE = Path(__file__).resolve().parent
ROOT = Path.home() / "Library/Application Support/ZeekrOwnerJournal"
AGENTS = Path.home() / "Library/LaunchAgents"
LABEL = "local.zeekr.ownerjournal.collector"
DOMAIN = f"gui/{os.getuid()}"
FILES = ("collector.py", "source.py", "setup_source.py", "vault.py", "manage.py",
         "requirements.txt", "LICENSE.zeekr-ha-integration.txt")
MENU = {
    "1": ("install", "安装或更新并配对"),
    "2": ("status", "查看状态"),
    "3": ("code", "显示配对码"),
    "4": ("rotate", "换配对码"),
    "5": ("pause", "暂停自动同步"),
    "6": ("resume", "继续自动同步"),
    "7": ("logout", "解绑并删除同步数据"),
}


class Problem(Exception):
    pass


def write(path, data):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temp:
        try:
            temp.write(data)
            temp.close()
            os.replace(temp.name, path)
        finally:
            Path(temp.name).unlink(missing_ok=True)


def python():
    # Keep the same interpreter for interactive Keychain access and background reads.
    return [str(ROOT / ".venv/bin/python"), "-E", "-s", "-B"]


def plist():
    return plistlib.dumps({
        "Label": LABEL,
        "ProgramArguments": [*python(), str(ROOT / "collector.py"), "poll"],
        "WorkingDirectory": str(ROOT),
        "StartInterval": 60,
        "Umask": 0o077,
        "StandardOutPath": os.devnull,
        "StandardErrorPath": os.devnull,
    })


def launch(*args):
    return subprocess.run(["/bin/launchctl", *args], stdin=subprocess.DEVNULL,
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode


def loaded():
    result = launch("print", f"{DOMAIN}/{LABEL}")
    if result not in (0, 3, 113):
        raise Problem("无法确认本机同步任务，请在已登录的 Mac 桌面操作。")
    return result == 0


def agent_path():
    path = AGENTS / (LABEL + ".plist")
    if AGENTS.is_symlink() or path.is_symlink() or (path.exists() and path.read_bytes() != plist()):
        raise Problem("同名任务文件不属于当前安装，未改动。")
    return path


def pause():
    path = agent_path()
    if loaded():
        if not path.is_file() or launch("bootout", f"{DOMAIN}/{LABEL}"):
            raise Problem("无法停止当前同步任务，未继续操作。")
    path.unlink(missing_ok=True)


def resume():
    path = agent_path()
    if not (ROOT / ".configured").is_file() or not (ROOT / ".venv/bin/python").is_file():
        raise Problem("请先安装并完成配对。")
    if loaded():
        if not path.is_file():
            raise Problem("同名任务已存在，请先核对安装。")
        return
    AGENTS.mkdir(mode=0o700, parents=True, exist_ok=True)
    write(path, plist())
    if launch("bootstrap", DOMAIN, str(path)):
        path.unlink(missing_ok=True)
        raise Problem("启动同步任务失败。请检查 macOS 后台项目设置后选择「继续自动同步」。")


def collector(action):
    if action in ("setup", "code", "rotate") and not all(
            stream.isatty() for stream in (sys.stdin, sys.stdout, sys.stderr)):
        raise Problem("请在本机终端交互操作，勿重定向配对信息。")
    result = subprocess.run([*python(), str(ROOT / "collector.py"), action],
                            cwd=ROOT, stderr=None if action == "setup" else subprocess.DEVNULL)
    if result.returncode:
        raise Problem("操作未完成，请查看上方提示后重试。")


def install():
    if SOURCE == ROOT or any((SOURCE / name).is_symlink() or not (SOURCE / name).is_file() for name in FILES):
        raise Problem("请解压完整的 Collector 文件夹后双击安装。")
    ROOT.mkdir(parents=True, mode=0o700, exist_ok=True)
    ROOT.chmod(0o700)
    pause()
    (ROOT / ".configured").unlink(missing_ok=True)
    for name in FILES:
        write(ROOT / name, (SOURCE / name).read_bytes())
    print("正在准备独立的 Python 环境和下载依赖，请稍候…", flush=True)
    commands = [
        [sys.executable, "-I", "-B", "-m", "venv", "--copies", ".venv"],
        [*python(), "-m", "pip", "--isolated", "--disable-pip-version-check", "--no-input",
         "install", "--only-binary=:all:", "--no-cache-dir", "-r", "requirements.txt"],
        [*python(), "setup_source.py"],
    ]
    for command, stage in zip(commands, ["创建环境", "安装依赖", "准备数据源"]):
        if subprocess.run(command, cwd=ROOT, stdin=subprocess.DEVNULL,
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
            raise Problem(stage + "失败。请检查 Python 和网络后重新安装，自动同步尚未启动。")
    collector("setup")
    write(ROOT / ".configured", b"")
    resume()
    print("安装完成。Mac 登录期间每分钟检查一次，实际采集按同步设置执行。")


def run(action):
    if ROOT.is_symlink() or (ROOT.exists() and ROOT.stat().st_uid != os.getuid()):
        raise Problem("安装目录不属于当前用户，未改动。")
    if any((ROOT / name).is_symlink() for name in (*FILES, ".venv", ".vendor", ".configured")):
        raise Problem("安装位置包含不受支持的链接，未改动。")
    if action == "install":
        install()
        return
    if not (ROOT / "collector.py").is_file():
        raise Problem("尚未安装，请先选择「安装或更新并配对」。")
    if action == "pause":
        pause()
        print("自动同步已暂停，重启后仍会暂停。")
    elif action == "resume":
        resume()
        print("已开启自动同步。")
    elif action == "logout":
        if input("将停止同步、解绑并删除本应用的同步数据。输入「解绑」确认：").strip() != "解绑":
            print("已取消。")
            return
        pause()
        (ROOT / ".configured").unlink(missing_ok=True)
        collector("logout")
    elif action in ("status", "code", "rotate"):
        if action == "status":
            print("定时任务已注册，以下为采集状态。" if loaded() else "定时任务未注册。", flush=True)
        collector(action)
    else:
        raise Problem("未识别的操作。")


def main():
    os.umask(0o077)
    if sys.version_info < (3, 11):
        raise Problem("请使用 Python 3.11 或更高版本。")
    if sys.argv[1:]:
        run(sys.argv[1] if len(sys.argv) == 2 else "")
        return
    print("车主手记 · Mac 同步助手\n")
    for n, (_, title) in MENU.items():
        print(n, title)
    print("0 退出")
    choice = input("\n请选择编号：").strip()
    if choice != "0":
        if choice not in MENU:
            raise Problem("请按菜单编号选择操作。")
        run(MENU[choice][0])


if __name__ == "__main__":
    try:
        main()
    except Problem as error:
        sys.exit(str(error))
    except (KeyboardInterrupt, EOFError):
        sys.exit("已取消。")
    except OSError:
        sys.exit("无法操作本机文件或程序，请核对目录权限及 Python 安装。")
