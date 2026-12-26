"""Copy the allowlisted adapter only. Never copy Mac state or the Collector directory."""
from pathlib import Path
import os
import shutil
import sys

sys.dont_write_bytecode = True
root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root/'Collector'))
import setup_source

setup_source.verify(setup_source.PACKAGE)
app = Path(os.environ['TARGET_BUILD_DIR']) / os.environ['WRAPPER_NAME']
if app.suffix != '.app' or not app.is_dir():
    raise SystemExit('Missing iPhone app')
target = app / 'app'
if target.exists():
    shutil.rmtree(target)
target.mkdir()
shutil.copy2(root/'Runtime/phone_client.py',target)
shutil.copy2(root/'Collector/LICENSE.zeekr-ha-integration.txt',target)
# The developer cache is owner-only. The signed bundle must also be readable
# after installation under a different system user. Copy only verified sources.
package = target / setup_source.PACKAGE.name
package.mkdir()
for name in setup_source.HASHES:
    shutil.copyfile(setup_source.PACKAGE/name,package/name)
for item in [target, *target.rglob('*')]:
    item.chmod(0o755 if item.is_dir() else 0o644)
setup_source.verify(package)
