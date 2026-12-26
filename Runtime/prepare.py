#!/usr/bin/env python3
"""Prepare the pinned arm64 CPython runtime on a Mac before the Xcode build."""
import hashlib
import shutil
import sys
import subprocess
import tarfile
import tempfile
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parent
CACHE = ROOT / 'artifacts'
BASE = 'https://pypi.anaconda.org/beeware/simple/'
PYTHON = 'https://github.com/beeware/Python-Apple-support/releases/download/3.14-b16/Python-3.14-iOS-support.b16.tar.gz'
WHEELS = {
    'iphoneos': ('e62eec90567173553046e20e05c8e190dd785e002cca300e01b8202788bee948',
                 '8476fd4acb43ac772411f251c1386f1925b2e7ee16bb7b061fe97a7fb96308e0'),
    'iphonesimulator': ('3d9650d49dfd995971d79201800e5dc46a1c0bf35391c4e7af8266efb6bf8262',
                        '751f8fc7ed04ab5ca318b50823db1e6c1f1098cc484d53289f7a429e6cef975b')
}
NOTICES = {
    'BeeWare': ('beeware/Python-Apple-support/3.14-b16/LICENSE', '3cfe3712fcd6d53d5055b49d1f2f7e6ad64434b90208bc98c1cbbda126b6dbc6'),
    'OpenSSL': ('openssl/openssl/openssl-3.5.10/LICENSE.txt', '7d5450cb2d142651b8afa315b5f238efc805dad827d91ba367d8516bc9d49e7a'),
    'libffi': ('libffi/libffi/v3.4.7/LICENSE', '67894089811f93fca47a76f85e017da6f8582d4ba0905963c6e0f1ad6df7a195'),
}


def artifact(name, url, digest):
    cache = CACHE / name
    if not cache.exists():
        with tempfile.TemporaryDirectory(dir=CACHE) as stage:
            tmp = Path(stage) / name
            subprocess.run(['curl', '-qfsSL', '--retry', '2', '--max-time', '240', '--proto', '=https',
                            '--proto-redir', '=https', url, '-o', tmp], check=True)
            if hashlib.sha256(tmp.read_bytes()).hexdigest() != digest:
                raise ValueError('SHA-256 mismatch: ' + name)
            tmp.replace(cache)
    if hashlib.sha256(cache.read_bytes()).hexdigest() != digest:
        raise ValueError('SHA-256 mismatch: ' + name)
    return cache


def prepare(stage):
    source = artifact('python.tar.gz', PYTHON, '6325ff19b7ec06d0d90b882903d24000ff6935f1e8936674a100c6115cca26f2')
    with tarfile.open(source) as package:
        for member in package:
            if member.isfile() and member.name.startswith('Python.xcframework/') and '..' not in Path(member.name).parts:
                package.extract(member, stage)
    xc = stage / 'Python.xcframework'
    notices = stage / 'notices'
    notices.mkdir()
    # Keep pinned license texts in the source archive. Preparing the runtime
    # should not need three extra network requests just to reproduce them.
    for name, (_, digest) in NOTICES.items():
        notice = ROOT / 'Licenses' / (name + '.txt')
        if hashlib.sha256(notice.read_bytes()).hexdigest() != digest:
            raise ValueError('SHA-256 mismatch: ' + notice.name)
        shutil.copyfile(notice, notices / notice.name)
    lib = xc / 'lib/python3.14'
    shutil.copyfile(lib / 'LICENSE.txt', notices / 'Python.txt')
    exclude = {'test','idlelib','ensurepip','turtledemo','tkinter','pydoc_data','unittest','venv','_pyrepl'}
    with ZipFile(stage / 'python314.zip', 'w', compression=ZIP_DEFLATED) as archive:
        for src in sorted(lib.rglob('*.py')):
            relative = src.relative_to(lib)
            if relative.parts[0] not in exclude:
                archive.write(src, str(relative))

    for platform, (crypto_hash, cffi_hash) in WHEELS.items():
        variant = 'ios-arm64' if platform == 'iphoneos' else 'ios-arm64_x86_64-simulator'
        out = stage / platform
        shutil.copytree(xc / variant / 'Python.framework', out / 'Python.framework')
        if platform == 'iphonesimulator':
            binary = out / 'Python.framework/Python'
            subprocess.run(['xcrun','lipo',binary,'-thin','arm64','-output',binary],check=True)
        dest = out / 'lib-dynload'
        dest.mkdir()
        for so in (xc / variant / 'lib-arm64/python3.14/lib-dynload').glob('*.so'):
            if not so.name.startswith(('_test','_ctypes_test','_remote_debugging','_xxtest','xx','_sqlite3','_zstd','_lzma','_bz2')):
                shutil.copy2(so, dest / so.name)
        wheels = [
            ('cryptography', 'cryptography/47.0.0/cryptography-47.0.0-cp313-abi3-', crypto_hash),
            ('cffi', 'cffi/2.0.0/cffi-2.0.0-cp314-cp314-', cffi_hash),
        ]
        for pkg, prefix, checksum in wheels:
            url = BASE + prefix + 'ios_13_0_arm64_' + platform + '.whl'
            with ZipFile(artifact(pkg+'-'+platform+'.whl', url, checksum)) as wheel:
                for path in wheel.namelist():
                    if '.dist-info/licenses/' in path:
                        (notices / (pkg+'-'+Path(path).name+'.txt')).write_bytes(wheel.read(path))
                    elif path.endswith('.so') or (pkg == 'cryptography' and path.endswith('.py')):
                        wheel.extract(path, out / 'site-packages')
        for binary in (out / 'site-packages').rglob('*.so'):
            binary.chmod(0o755)
    shutil.rmtree(xc)


if __name__ == '__main__':
    subprocess.run([sys.executable, '-B', ROOT.parent / 'Collector/setup_source.py'], check=True)
    CACHE.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT) as tmp:
        target = Path(tmp) / 'vendor'
        prepare(target)
        dest = ROOT / 'vendor'
        if dest.exists():
            dest.rename(Path(tmp) / 'old')
        target.rename(dest)
    print('Verified CPython 3.14.11 and iOS dependencies for device and simulator (arm64).')
