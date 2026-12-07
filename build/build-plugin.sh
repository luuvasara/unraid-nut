#!/bin/bash
#
# Package source/nut-dw as the plugin txz (archive/nut-plugin-<VERSION>-x86_64-1.txz), write its .md5 and put the name
# and checksum into plugin/nut-dw.plg. Run on a workstation, never on a server.
#
# Usage: build/build-plugin.sh            (the version is the .plg's &version;)
#
# Adds to the package: the About tab (build/about.page.in), the release notes (kit/changes.txt, from the .plg's
# <CHANGES>), the kit's About and install-message scripts, and LICENSE. Writes CHANGELOG.md from <CHANGES>.
# Modes come from git (executable bit), never from the build umask: directories 755, files 644 or 755. The archive
# root is checked, because a Slackware package extracts ./ over /.
# installpkg runs install/doinst.sh only when the archive lists it as "install/doinst.sh" (not "./install/..."):
# the members are renamed accordingly and the listing is checked.
#
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
PLG="$ROOT/plugin/nut-dw.plg"
VERSION=$(sed -n 's/^<!ENTITY version *"\([^"]*\)">.*/\1/p' "$PLG")
[[ $VERSION =~ ^[0-9]{4}\.[0-9]{2}\.[0-9]{2}[a-z]?$ ]] || { echo "FATAL: version $VERSION is not YYYY.MM.DD[a-z]"; exit 1; }
OUT="$ROOT/archive"
PKG="nut-plugin-${VERSION}-x86_64-1.txz"
P=usr/local/emhttp/plugins/nut-dw

# every package the .plg downloads must be in packages/ with the md5 the .plg names
while read -r name md5; do
  f="$ROOT/packages/$name"
  [ -s "$f" ] || { echo "FATAL: packages/$name missing"; exit 1; }
  [ "$(md5sum "$f" | cut -d' ' -f1)" = "$md5" ] || { echo "FATAL: md5 of packages/$name differs from the .plg"; exit 1; }
done < <(php -r '
  $d = new DOMDocument(); $d->load($argv[1], LIBXML_NOENT);
  foreach ($d->getElementsByTagName("FILE") as $f) {
    $u = $f->getElementsByTagName("URL")->item(0); $m = $f->getElementsByTagName("MD5")->item(0);
    if ($u && $m && strpos($u->textContent, "/packages/") !== false) echo basename($u->textContent), " ", trim($m->textContent), "\n";
  }' "$PLG")

CHANGES=$("$ROOT/kit/bin/changes-from-plg.sh" "$PLG" | grep -E '^(###[0-9]|- )')
TOP=$(sed -n '1s/^###//p' <<<"$CHANGES")
[ "$TOP" = "$VERSION" ] || { echo "FATAL: <CHANGES> starts with $TOP, not $VERSION"; exit 1; }
if LC_ALL=C grep -nP '[^\x00-\x7F]' <<<"$CHANGES"; then echo "FATAL: <CHANGES> must be ASCII (install output)"; exit 1; fi

ST=$(mktemp -d "$ROOT/.build.XXXXXX"); trap 'rm -rf "$ST"' EXIT
chmod 755 "$ST"
UNTRACKED=$(git -C "$ROOT" ls-files --others --exclude-standard -- source)
[ -z "$UNTRACKED" ] || { echo "FATAL: untracked files under source/:"; echo "$UNTRACKED"; exit 1; }
(cd "$ROOT/source/nut-dw" && git ls-files -z --cached -- . | xargs -0 cp --parents -t "$ST/")
find "$ST" -type d -exec chmod 755 {} +
find "$ST" -type f -exec chmod 644 {} +
while read -r mode path; do
  [ "$mode" = 100755 ] && chmod 755 "$ST/${path#source/nut-dw/}"
done < <(git -C "$ROOT" ls-files -s -- source/nut-dw | awk '{print $1, $4}')
mkdir -p "$ST/$P/kit"
cp "$ROOT"/kit/runtime/{about.js,about.css,changes.php,install-notes.sh} "$ST/$P/kit/"
sed -i "s|@@TITLE@@|NUT for Unraid|g" "$ST/$P/kit/install-notes.sh"
printf '%s\n' "$CHANGES" >"$ST/$P/kit/changes.txt"
cp "$HERE/about.page.in" "$ST/$P/NUTabout.page"
cp "$ROOT/LICENSE-GPL2" "$ST/$P/LICENSE"
find "$ST/$P/kit" -type d -exec chmod 755 {} +
chmod 644 "$ST/$P/kit"/* "$ST/$P/NUTabout.page" "$ST/$P/LICENSE"
chmod 755 "$ST/$P/kit/install-notes.sh"
while IFS= read -r -d '' f; do
  case $(sed -n 1p "$f") in *bash*|*/sh*) bash -n "$f" ;; esac
done < <(find "$ST" -type f -perm -u+x -print0)
while IFS= read -r -d '' f; do
  L=$(php -d short_open_tag=1 -l "$f" 2>&1) || { echo "FATAL: php -l failed: $L"; exit 1; }
done < <(find "$ST/$P" \( -name '*.page' -o -name '*.php' \) -print0)

# archive/ keeps only the package of this version
mkdir -p "$OUT"
find "$OUT" -maxdepth 1 -name 'nut-plugin-*' ! -name "nut-plugin-${VERSION}-x86_64-1.txz*" -delete
tar -C "$ST" --owner=0 --group=0 --numeric-owner --sort=name \
    --mtime="$(tr . - <<<"${VERSION:0:10}") 00:00:00 UTC" --transform='s,^\./\(.\),\1,' -cJf "$OUT/$PKG" .
LIST=$(tar -tJvf "$OUT/$PKG")
grep -q ' install/doinst.sh$' <<<"$LIST" || { echo "FATAL: install/doinst.sh not at the archive's top"; exit 1; }
if awk '{print $NF}' <<<"$LIST" | grep -q '^\./.'; then echo "FATAL: ./-prefixed members"; exit 1; fi
ROOTENT=$(sed -n 1p <<<"$LIST")
echo "archive root entry: $ROOTENT"
case "$(awk '{print $1}' <<<"$ROOTENT")" in drwxr-xr-x) ;; *) echo "FATAL: archive root is not drwxr-xr-x"; rm -f "$OUT/$PKG"; exit 1 ;; esac
awk '$1 ~ /^d/ && $1 != "drwxr-xr-x" {bad=1; print "FATAL dir mode: " $0} END{exit bad}' <<<"$LIST"
awk '$2 != "0/0" {bad=1; print "FATAL owner: " $0} END{exit bad}' <<<"$LIST"
cd "$OUT"
md5sum "$PKG" > "$PKG.md5"
ent() { sed -i "s|^<!ENTITY $1 .*|<!ENTITY $1 \"$2\">|" "$PLG"; grep -q "^<!ENTITY $1 \"$2\">" "$PLG" || { echo "FATAL: could not write $1"; exit 1; }; }
ent plgNAME "nut-plugin-${VERSION}-x86_64-1"
ent plgMD5 "$(cut -d' ' -f1 "$PKG.md5")"
php -r '$d=new DOMDocument(); exit(@$d->load($argv[1], LIBXML_NOENT) ? 0 : 1);' "$PLG" || { echo "FATAL: $PLG is not well-formed XML"; exit 1; }
{ echo "# Changelog"; echo
  echo "Copied by the build from the <CHANGES> block of plugin/nut-dw.plg; edit the .plg, not this file."; echo
  # this fork's versions (date plus letter); the earlier ones, by the original authors, stay in the .plg
  awk '/^###/ { if ($0 !~ /^###[0-9]{4}\.[0-9]{2}\.[0-9]{2}[a-z]$/) exit } { print }' <<<"$CHANGES" \
    | sed -e 's/^###/\n## /' | sed '1{/^$/d}'
  echo; echo "Earlier versions, by the original authors: the <CHANGES> block of plugin/nut-dw.plg."
} >"$ROOT/CHANGELOG.md"
echo "Built $OUT/$PKG"
cat "$PKG.md5"
