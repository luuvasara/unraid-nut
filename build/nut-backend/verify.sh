#!/bin/bash
# build/nut-backend/verify.sh - check that the shipped NUT backend is the build named in nut.json and contains the fixes
# it lists. Workstation only; needs curl, python3, strings, and gh (GitHub API) for the ancestry check.
# 1. the package md5 equals packages/<name>.txz.md5 and the .plg's nutNEWMD5
# 2. the binaries carry the pinned version string and libusb driver version 0.55 (NUT 2.8.5 has 0.53; the fix of
#    networkupstools/nut#3448 raised it to 0.54)
# 3. the pinned source tarball has the sha256 of nut.json and holds every fix marker of nut.json
# 4. every fix merge is an ancestor of the pinned commit and not of the v2.8.5 tag (GitHub compare API)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd)
LOCK=$HERE/nut.json
jget() { python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); exec(sys.argv[2])' "$LOCK" "$1"; }
NAME=$(jget 'p=d["package"]; print(p["name"]+"-"+p["version"]+"-x86_64-"+p["build"]+p["tag"])')
PKG=$ROOT/packages/$NAME.txz
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0; ok() { echo "ok   $*"; }; bad() { echo "FAIL $*"; fail=1; }
MD5=$(md5sum "$PKG" | cut -d' ' -f1)
if [ "$MD5" = "$(cut -d' ' -f1 "$PKG.md5")" ]; then ok "md5 $MD5 = $NAME.txz.md5"; else bad "md5 differs from $NAME.txz.md5"; fi
if grep -q "<!ENTITY nutNEWMD5 \"$MD5\">" "$ROOT/plugin/nut-dw.plg"; then ok "md5 = .plg nutNEWMD5"; else bad "md5 differs from the .plg"; fi
mkdir "$W/pkg"; tar -xJf "$PKG" -C "$W/pkg"
STR=$(strings -a "$W/pkg/usr/libexec/nut/usbhid-ups")
VF=$(jget 'print(d["nut"]["version_forced"])')
if grep -qxF "$VF" <<<"$STR"; then ok "usbhid-ups carries $VF"; else bad "usbhid-ups lacks $VF"; fi
if grep -qx '0\.55' <<<"$STR"; then ok "usbhid-ups libusb driver 0.55"; else bad "usbhid-ups libusb driver is not 0.55"; fi
python3 -I - "$LOCK" "$W" <<'PY' || fail=1
import hashlib, json, subprocess, sys, tarfile
lock = json.load(open(sys.argv[1])); w = sys.argv[2]; src = lock["inputs"][0]
f = w + "/" + src["file"]
subprocess.run(["curl", "-fsSL", "-o", f, src["url"]], check=True)
h = hashlib.sha256(open(f, "rb").read()).hexdigest()
print(("ok  " if h == src["sha256"] else "FAIL") + " source sha256 " + h)
t = tarfile.open(f); pre = t.getmembers()[0].name.split("/")[0]; bad = h != src["sha256"]
for fx in lock["fixes"]:
    text = t.extractfile(pre + "/" + fx["source"]).read().decode()
    hit = fx["marker"] in text; bad |= not hit
    print(("ok  " if hit else "FAIL") + " " + fx["id"] + ": marker in " + fx["source"])
sys.exit(1 if bad else 0)
PY
C=$(jget 'print(d["nut"]["commit"])')
for m in $(jget 'print(" ".join(x["merge"] for x in d["fixes"]))'); do
  a=$(gh api "repos/networkupstools/nut/compare/$m...$C" --jq .status)
  b=$(gh api "repos/networkupstools/nut/compare/$m...v2.8.5" --jq .status)
  if { [ "$a" = ahead ] || [ "$a" = identical ]; } && [ "$b" = behind ]; then
    ok "merge ${m:0:9}: in ${C:0:9} ($a), not in v2.8.5 ($b)"
  else
    bad "merge ${m:0:9}: ${C:0:9} $a, v2.8.5 $b"
  fi
done
exit $fail
