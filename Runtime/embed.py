#!/usr/bin/env python3
"""Bundle trusted, pre-verified iOS runtime files. No download or install at app run time."""
from pathlib import Path
import os
import plistlib
import shutil
import subprocess

vendor = Path(__file__).resolve().parent / 'vendor'
platform = os.environ['PLATFORM_NAME']
source = vendor / platform
app = Path(os.environ['TARGET_BUILD_DIR']) / os.environ['WRAPPER_NAME']
if not (app.suffix == '.app' and app.is_dir() and platform in ('iphoneos','iphonesimulator')
        and (source / 'Python.framework/Python').is_file()):
    raise SystemExit('Missing iOS build or runtime. Run python3 Runtime/prepare.py first.')
identity = os.environ.get('EXPANDED_CODE_SIGN_IDENTITY')
should_sign = os.environ.get('CODE_SIGNING_ALLOWED') != 'NO'
if should_sign and not identity and platform == 'iphoneos':
    raise SystemExit('Missing framework signing identity.')


def sign(fw):
    if should_sign:
        subprocess.run(['/usr/bin/codesign','--force','--sign',identity or '-','--timestamp=none',
                        '--generate-entitlement-der', fw], check=True)


frameworks = app / 'Frameworks'
frameworks.mkdir(exist_ok=True)
runtime = frameworks / 'Python.framework'
lib = app / 'python/lib/python3.14'
for old in (runtime, app / 'python'):
    if old.exists():
        shutil.rmtree(old)
shutil.copytree(source / runtime.name, runtime, ignore=shutil.ignore_patterns('Headers'))
sign(runtime)
lib.mkdir(parents=True)
shutil.copy2(vendor / 'python314.zip', lib.parent)
shutil.copytree(vendor / 'notices', app / 'python/notices')
for folder in ('lib-dynload', 'site-packages'):
    base = lib / folder
    shutil.copytree(source / folder, base)
    for so in base.rglob('*.so'):
        module = str(so.relative_to(base)).split('.')[0].replace('/', '.')
        framework = frameworks / (module + '.framework')
        if framework.exists():
            shutil.rmtree(framework)
        framework.mkdir()
        info = {
            'CFBundleExecutable': module,
            'CFBundleIdentifier': os.environ['PRODUCT_BUNDLE_IDENTIFIER']+'.'+module.replace('_', '-'),
            'CFBundleInfoDictionaryVersion':'6.0', 'CFBundlePackageType':'FMWK',
            'CFBundleShortVersionString':'1.0', 'CFBundleVersion':'1',
            'CFBundleSupportedPlatforms':['iPhoneOS' if platform=='iphoneos' else 'iPhoneSimulator'],
            'MinimumOSVersion':'13.0',
        }
        (framework / 'Info.plist').write_bytes(plistlib.dumps(info))
        binary = framework / module
        so.replace(binary)
        binary.chmod(0o755)
        marker = so.with_suffix('.fwork')
        marker.write_text(str(binary.relative_to(app))+'\n')
        (framework / (module+'.origin')).write_text(str(marker.relative_to(app))+'\n')
        sign(framework)
