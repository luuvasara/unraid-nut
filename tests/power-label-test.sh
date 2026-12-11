#!/bin/bash
# tests/power-label-test.sh - runs INSIDE a throwaway container with PHP (the source mounted read-only at /src):
#   docker run --rm --network none -v "$PWD:/src:ro" <php image> bash /src/tests/power-label-test.sh
# The plugin's PHP is copied to its real path, upsc and upsmon are faked, and the status table, the dashboard split,
# the footer and the Statistics page are rendered from tests/fixtures/upsc-no-realpower.txt: a UPS that reports its
# load in % and a nominal 540 W, but no ups.realpower, input.frequency, output.voltage or output.frequency.
# Checks: an estimated power draw is marked as one (≈, "(est.)", a reason), a measured one is not, and a chart of a
# value the UPS never reports says so instead of "Waiting for Data...".
set -u
fail=0
ok() { if eval "$1"; then echo "ok   $2"; else echo "FAIL $2"; fail=1; fi; }
[ -f /.dockerenv ] || { echo "run this in a throwaway container: it writes to /usr/local/emhttp, /boot and /usr/bin"; exit 2; }
SRC=${SRC:-/src}
P=/usr/local/emhttp/plugins/nut-dw
mkdir -p /usr/local/emhttp/plugins /boot/config/plugins/nut-dw /var/run/nut /etc
rm -rf "$P"; cp -a "$SRC/source/nut-dw/usr/local/emhttp/plugins/nut-dw" "$P"
echo 'version="7.2.0"' >/etc/unraid-version
FX=/tmp/upsc.txt
cat >/usr/bin/upsc <<F
#!/bin/sh
[ -e /tmp/upsc-down ] && { echo "Error: Connection failure: Connection refused" >&2; exit 1; }
cat $FX
F
chmod 755 /usr/bin/upsc
# a process named upsmon, so the pages take NUT as running
cp "$(command -v sleep)" /tmp/upsmon; /tmp/upsmon 600 & echo $! >/var/run/nut/upsmon.pid
cfg() { printf '%s\n' 'SERVICE="enable"' 'NAME="ups"' 'IPADDR="127.0.0.1"' 'STATISTICS="enable"' "$@" >/boot/config/plugins/nut-dw/nut-dw.cfg; rm -f /dev/shm/nut-dw-rows-*; }
status() { php -d short_open_tag=1 -r '$_GET = ["all" => "false"]; include "'"$P"'/include/nut_status.php";'; }
footer() { php -d short_open_tag=1 -r 'include "'"$P"'/include/nut_footer.php";'; }
# the dashboard tile splits the status row the way js/nut-dw.js does; cell 4 is the power
dash4() { php -r '$r = json_decode(stream_get_contents(STDIN), true)["success"]["response"];
  $d = explode("</span>", str_replace(["<tr>", "</tr>", "<td", "td>"], ["", "", "<span", "span>"], $r));
  echo count($d), "|", html_entity_decode(strip_tags($d[4])), "\n";'; }
stats() { { echo '<?php function autov($f) { echo $f; } $display = ["theme" => "black"]; ?>'; sed '1,/^---$/d' "$P/NUTStatistics.page"; } >/tmp/stats.php
  php -d short_open_tag=1 /tmp/stats.php; }

# ---- 1. no ups.realpower: 43 % x 540 W = 232 W is an estimate ----
cp "$SRC/tests/fixtures/upsc-no-realpower.txt" $FX; cfg
S=$(status)
ok 'grep -q "&asymp;232&thinsp;W (est.)" <<<"$S"' "status table: the estimated power reads ≈232 W (est.)"
ok 'grep -q "does not report ups.realpower (W)" <<<"$S"' "status table: the cell says why it is an estimate"
D=$(dash4 <<<"$S")
# 8 pieces, as before the change (no tag added inside the cell); &thinsp; decodes to U+2009
ok '[ "$D" = "8|≈232'$'\xe2\x80\x89''W (est.)" ]' "dashboard tile: the row splits into the same 8 pieces, the power reads ≈232 W (est.) ($D)"
F=$(footer)
ok 'grep -q "&asymp;232&thinsp;W" <<<"$F" && grep -q "Real Power: &amp;asymp;232&amp;thinsp;W (estimated from the load)" <<<"$F"' "footer: ≈232 W, tooltip says estimated from the load"
ok '! grep -q "Real Power: 232&amp;thinsp;W" <<<"$F"' "footer: no bare \"Real Power: 232 W\""

# ---- 2. control: a UPS that reports ups.realpower shows it as measured ----
{ cat "$SRC/tests/fixtures/upsc-no-realpower.txt"; echo 'ups.realpower: 250'; } >$FX; cfg
S=$(status); F=$(footer)
# the status answer is JSON ("<\/td>"): compare the decoded cell 4 (the power), as in section 1
D=$(dash4 <<<"$S")
ok '[ "$D" = "8|250'$'\xe2\x80\x89''W" ] && ! grep -q "asymp\|(est.)" <<<"$S"' "control: a reported ups.realpower is shown plain (250 W, no ≈, no est.) ($D)"
ok 'grep -q "Real Power: 250&amp;thinsp;W'"'"'" <<<"$F"' "control: footer tooltip Real Power: 250 W, not estimated"

# ---- 3. a manual nominal W (Settings, POWER=manual) is an estimate too ----
cp "$SRC/tests/fixtures/upsc-no-realpower.txt" $FX; cfg 'POWER="manual"' 'POWERW="600"' 'POWERVA="-1"'
S=$(status)
ok 'grep -q "&asymp;258&thinsp;W (est.)" <<<"$S"' "manual 600 W nominal: 43 % gives ≈258 W (est.)"

# ---- 4. Statistics: a chart of a value the UPS never reports says so ----
cp "$SRC/tests/fixtures/upsc-no-realpower.txt" $FX; cfg
H=$(stats)
for v in ups.realpower input.frequency output.voltage output.frequency; do
  ok 'grep -q "noData: {text: \"This UPS does not report $v\"}" <<<"$H"' "Statistics: the $v chart says the UPS does not report it"
done
n=$(grep -c "NCchart[0-9] = .*Waiting for Data" <<<"$H")
ok '[ "$n" = 3 ]' "Statistics: the 3 reported values still wait for their first sample ($n)"
touch /tmp/upsc-down; cfg; H=$(stats); rm -f /tmp/upsc-down
ok '[ "$(grep -c "NCchart[0-9] = .*Waiting for Data" <<<"$H")" = 7 ] && ! grep -q "does not report" <<<"$H"' "Statistics: UPS not reachable: no \"does not report\" claim, all 7 wait"
ok '! grep -qi "PHP \(Warning\|Notice\|Fatal\|Deprecated\)" <<<"$S$F$H"' "no PHP warnings"

kill "$(cat /var/run/nut/upsmon.pid)" 2>/dev/null
[ $fail = 0 ] && echo "ALL PASSED" || echo FAILED
exit $fail
