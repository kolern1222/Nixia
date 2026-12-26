from pathlib import Path
import re
root=Path(__file__).resolve().parents[1]
version=(root/'VERSION').read_text().strip()
release=(root/'RELEASE').read_text().strip()
if not re.fullmatch(r'4\.\d+\.\d+',version) or release!='0.'+version:
    raise SystemExit("This public preview only builds the 4.x line. Check VERSION and RELEASE.")
for name in ['connections.mjs','bridge.mjs','quota.mjs']:
    if "version:'"+version+"'" not in (root/name).read_text():
        raise SystemExit("Inconsistent version in "+name)
if not (root/'BUILD').read_text().strip().isdecimal():
    raise SystemExit("Invalid BUILD")
print("Public preview",release)
