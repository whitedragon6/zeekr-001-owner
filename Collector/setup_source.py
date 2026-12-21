"""Install only the pinned MIT-licensed client from its public GitHub repository."""
import hashlib
import http.client
import importlib
import os
from pathlib import Path
import ssl
import sys
import tempfile

COMMIT = "2f24d0acca96f6ed942f6542d291e03115316ac3"
REPO = "DmytroVA/zeekr-ha-integration"
PACKAGE = Path(__file__).resolve().parent / ".vendor" / ("zeekr_api_" + COMMIT[:12])
HASHES = {
    "__init__.py": "eddbef459aa007b2fce6f2daeaa8e2cc055c6d3647b551c3b67e910c3c2b6425",
    "const.py": "92160fc12f14da150db784eda1c7e2e890aa25f4175b1dc12ce253d7a62b8ebb",
    "errors.py": "fdf36d26da7d77f8cfd7230a7e8bf2ac91a0860c48b4a8d716d2392b8b5c1783",
    "legacy.py": "94c9e8d90fbabcccd52709968eddf11beaf910831ae2ca2d104261a75289c57a",
    "session.py": "9f4eaf6e26e4977b22802a398aeb0d758f5d1798f17d6e0e6948ce9daf8ac369",
    "signing.py": "4a1fff229ca11798c9fb44a6ebc0577d453ed5a17b50bf93d4fdb86fb67f60b9",
}


def verify(folder):
    if (folder.parent.is_symlink() or folder.is_symlink() or
            {p.name for p in folder.iterdir()} != set(HASHES)):
        raise ValueError("依赖目录不符合预期")
    for name, digest in HASHES.items():
        path = folder / name
        if (path.is_symlink() or not path.is_file() or path.stat().st_size > 131072
                or hashlib.sha256(path.read_bytes()).hexdigest() != digest):
            raise ValueError("依赖文件校验失败")


def install():
    vendor = PACKAGE.parent
    if vendor.is_symlink() or PACKAGE.is_symlink():
        raise ValueError("不能使用符号链接")
    vendor.mkdir(mode=0o700, exist_ok=True)
    if PACKAGE.exists():
        verify(PACKAGE)
        return
    with tempfile.TemporaryDirectory(dir=vendor) as temp:
        folder = Path(temp)
        tls = ssl.create_default_context()
        for name in HASHES:
            conn = http.client.HTTPSConnection("raw.githubusercontent.com", timeout=25, context=tls)
            try:
                conn.request("GET", f"/{REPO}/{COMMIT}/custom_components/zeekr_cloud/api/{name}")
                response = conn.getresponse()
                if response.status != 200:
                    raise ValueError("下载失败，拒绝重定向")
                (folder / name).write_bytes(response.read(131073))
            finally:
                conn.close()
        verify(folder)
        folder.rename(PACKAGE)


def load_api():
    verify(PACKAGE)
    # The private import directory contains exactly six verified sources, no bytecode.
    previous = sys.dont_write_bytecode
    sys.dont_write_bytecode = True
    sys.path.insert(0, str(PACKAGE.parent))
    try:
        api = importlib.import_module(PACKAGE.name)
        if Path(api.__file__) != PACKAGE / "__init__.py":
            raise ImportError("依赖路径不匹配")
        return api
    finally:
        sys.path.pop(0)
        sys.dont_write_bytecode = previous


if __name__ == "__main__":
    os.umask(0o077)
    try:
        install()
    except Exception:
        sys.exit("未能安装或验证只读适配器。请检查网络、证书与 .vendor 目录，未启用未经校验的代码。")
    print(f"已校验 {REPO} @ {COMMIT} 的六个 API 文件。未登录或连接车辆。")
