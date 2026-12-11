#!/bin/bash
# tests/web-test.sh - runs INSIDE a throwaway container with PHP (the source mounted read-only at /src):
#   docker run --rm --network none -v "$PWD:/src:ro" <php image> bash /src/tests/web-test.sh
# The plugin's PHP is copied to its real path and its endpoints are called the way the pages call them, with
# upsc, upsrw and upscmd faked. Sections: save (two saves of one file), editor (a file that cannot be read),
# statistics (chart labels as script text), connection test (IPv6 addresses), writable variables (RANGE values;
# tests/fixtures/upsrw-range.txt is what upsrw prints), the deadline of calls that change something on the UPS, and
# the pages' own variable names.
# Every section has a control that must pass on the code before the change as well.
set -u
fail=0
ok() { if eval "$1"; then echo "ok   $2"; else echo "FAIL $2"; fail=1; fi; }
[ -f /.dockerenv ] || { echo "run this in a throwaway container: it writes to /usr/local/emhttp, /boot, /etc and /usr/bin"; exit 2; }
SRC=${SRC:-/src}
P=/usr/local/emhttp/plugins/nut-dw
BOOT=/boot/config/plugins/nut-dw
T=/tmp/web-test; rm -rf $T; mkdir -p $T
mkdir -p /usr/local/emhttp/plugins $BOOT/ups /var/run/nut /etc/nut
rm -rf "$P"; cp -a "$SRC/source/nut-dw/usr/local/emhttp/plugins/nut-dw" "$P"
echo 'version="7.2.0"' >/etc/unraid-version
cfg() { printf '%s\n' 'SERVICE="enable"' 'NAME="ups"' 'IPADDR="127.0.0.1"' 'STATISTICS="enable"' "$@" >$BOOT/nut-dw.cfg; rm -f /dev/shm/nut-dw-rows-*; }
fake() { cat > "$1"; chmod 755 "$1"; }
# php <code>: the endpoints use short open tags, as on Unraid
p() { php -d short_open_tag=1 -d display_errors=stderr -r "$1"; }
now() { date +%s.%N; }
took() { awk -v a="$1" -v b="$(now)" 'BEGIN { printf "%.1f", b - a }'; }
between() { awk -v v="$1" -v lo="$2" -v hi="$3" 'BEGIN { exit !(v >= lo && v <= hi) }'; }
cp "$(command -v sleep)" $T/upsmon; $T/upsmon 900 & echo $! >/var/run/nut/upsmon.pid

# upsc stand-in: logs its arguments; an address NUT cannot split (more than one colon outside brackets) fails
# the way upsc does (upscli_splitaddr takes what follows the first colon for the port)
fake /usr/bin/upsc <<F
#!/bin/bash
echo "\$*" >> $T/upsc.log
for a in "\$@"; do h=\${a#*@}; case "\$h" in \\[*) ;; *:*:*) echo "Error: Invalid port number" >&2; exit 1 ;; esac; done
[ "\$1" = -l ] && { echo ups; exit 0; }
[ -n "\${2:-}" ] && { echo OL; exit 0; }
cat $T/upsc.txt
F
printf '%s\n' 'battery.charge.low: 20' 'input.transfer.low: 185' 'ups.status: OL' > $T/upsc.txt

# ================= save: two saves of one file =================
save() { p '$_POST = ["editfile" => "/etc/nut/ups.conf", "editdata" => str_repeat("'"$1"'", '"$2"')]; include "'"$P"'/include/nut_save.php";'; }
echo old > /etc/nut/ups.conf; echo old > $BOOT/ups/ups.conf
R=$(save 'one\n' 3)
ok 'grep -q "\"success\":true" <<<"$R" && cmp -s /etc/nut/ups.conf $BOOT/ups/ups.conf && [ "$(cat /etc/nut/ups.conf)" = "$(printf "one\none\none")" ]' "save control: a single save writes both copies"
ok '[ -z "$(ls -A $BOOT/ups | grep -v "^ups.conf$")" ]' "save control: no temp file is left on the flash drive ($(ls -A $BOOT/ups | tr "\n" " "))"
# a save in progress holds the lock of that file; the next one has to wait for it
( flock 9; sleep 2 ) 9>/var/run/nut-dw-save-ups.conf.lock & H=$!
sleep 0.3; t=$(now); R=$(save 'two\n' 3); d=$(took "$t"); wait $H
ok 'between "$d" 1.2 30' "save: a save waits for one that is in progress on the same file (waited $d s of about 1.7)"
ok 'grep -q "\"success\":true" <<<"$R" && cmp -s /etc/nut/ups.conf $BOOT/ups/ups.conf' "save: and then writes both copies"
# a save that stays in progress: the next one gives up after 5 seconds and says it did not save
( flock 9; sleep 7 ) 9>/var/run/nut-dw-save-ups.conf.lock & H=$!
sleep 0.3; cp /etc/nut/ups.conf $T/held; t=$(now); R=$(save 'three\n' 3); d=$(took "$t"); wait $H
ok 'between "$d" 4 6.5 && grep -q "\"error\"" <<<"$R" && cmp -s /etc/nut/ups.conf $T/held' "save: a save does not wait for ever for another one: after 5 seconds it reports an error and writes nothing (waited $d s)"
# ten rounds of two saves started together, each 4 MB: both copies must end up as one of the two texts, the same one
bad=0; errs=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
    save 'aaaaaaa\n' 500000 > $T/ra & A=$!; save 'bbbbbbb\n' 500000 > $T/rb & B=$!; wait $A $B
    cmp -s /etc/nut/ups.conf $BOOT/ups/ups.conf || bad=$((bad + 1))
    [ "$(sort -u $BOOT/ups/ups.conf | wc -l)" = 1 ] && [ "$(wc -c < $BOOT/ups/ups.conf)" = 4000000 ] || bad=$((bad + 1))
    grep -q '"success":true' $T/ra && grep -q '"success":true' $T/rb || errs=$((errs + 1))
done
ok '[ $bad = 0 ]' "save: 10 rounds of two saves at once leave flash and /etc/nut with the same, whole text (bad copies: $bad)"
ok '[ $errs = 0 ]' "save: and both saves of every round succeed (rounds with a failed save: $errs)"
ok '[ -z "$(ls -A $BOOT/ups | grep -v "^ups.conf$")" ]' "save: no temp file is left on the flash drive ($(ls -A $BOOT/ups | tr "\n" " "))"
printf '%s\n' '[ups]' 'driver = usbhid-ups' > /etc/nut/ups.conf

# ================= editor: a file that cannot be read is an error, not contents =================
# asked over HTTP (PHP's own web server), because the page tells the two apart by the status of the answer
php -d short_open_tag=1 -S 127.0.0.1:8099 -t / >$T/server.log 2>&1 & SRV=$!
sleep 1
get() { php -r '$b = @file_get_contents("http://127.0.0.1:8099'"$P"'/include/nut_edit.php?editfile=" . urlencode($argv[1]), false, stream_context_create(["http" => ["ignore_errors" => true]]));
    echo explode(" ", $http_response_header[0] ?? "- none")[1], " ", $b;' "$1"; }
R=$(get /etc/nut/ups.conf); ok '[ "${R%% *}" = 200 ] && grep -q usbhid <<<"$R"' "editor control: a file in /etc/nut is answered with its contents (HTTP ${R%% *})"
R=$(get /etc/passwd); ok '[ "${R%% *}" = 404 ]' "editor: a file outside /etc/nut is answered as an error, not as contents (HTTP ${R%% *})"
R=$(get /etc/nut/gone.conf); ok '[ "${R%% *}" = 404 ]' "editor: a file that does not exist is answered as an error, not as contents (HTTP ${R%% *})"
kill $SRV 2>/dev/null

# ================= statistics: chart labels inside the page's script =================
# js_literal(): what a browser makes of a quoted JS string, or null where it would stop with a syntax error
cat > $T/js.php <<'F'
<?php
function js_literal($s) {
    $q = $s[0] ?? ''; if (($q !== '"' && $q !== "'") || strlen($s) < 2 || substr($s, -1) !== $q) return null;
    $out = ''; $n = strlen($s) - 1;
    for ($i = 1; $i < $n; $i++) {
        $c = $s[$i];
        if ($c === $q || $c === "\n") return null;
        if ($c !== '\\') { $out .= $c; continue; }
        $e = $s[++$i] ?? ''; if ($i >= $n) return null;
        if ($e === 'u') { $h = substr($s, $i + 1, 4); if (!preg_match('/^[0-9A-Fa-f]{4}$/', $h) || $i + 4 >= $n) return null; $out .= mb_convert_encoding(pack('n', hexdec($h)), 'UTF-8', 'UTF-16BE'); $i += 4; }
        elseif ($e === 'x') { $h = substr($s, $i + 1, 2); if (!preg_match('/^[0-9A-Fa-f]{2}$/', $h) || $i + 2 >= $n) return null; $out .= chr(hexdec($h)); $i += 2; }
        else { $map = ['n' => "\n", 't' => "\t", 'r' => "\r", 'b' => "\x08", 'f' => "\f", 'v' => "\v", '0' => "\0"]; $out .= $map[$e] ?? $e; }
    }
    return $out;
}
$page = stream_get_contents(STDIN);
$want = parse_ini_file('/boot/config/plugins/nut-dw/nut-dw.cfg')['STATSCHART1TXT'] ?? 'Power Draw (in W)';
preg_match('/^\s*name: (.*),$/m', $page, $n); preg_match('/^\s*NCchart1\.updateOptions\(\{title: \{ text: (.*) \}\}\)$/m', $page, $t);
$name = js_literal($n[1] ?? ''); $title = js_literal($t[1] ?? '');
$show = function ($v) { return $v === null ? 'SYNTAX ERROR' : $v; };
// the series name is set as HTML (legend), the title is drawn as plain text
echo "want=", $want, "\n";
echo "title=", $title === $want ? 'same' : $show($title), "\n";
echo "name=", ($name !== null && strpos($name, '<') === false && html_entity_decode($name, ENT_QUOTES | ENT_HTML5) === $want) ? 'same' : $show($name), "\n";
F
stats() { { echo '<?php function autov($f) { echo $f; } $display = ["theme" => "black"]; ?>'; sed '1,/^---$/d' "$P/NUTStatistics.page"; } >$T/stats.php
  php -d short_open_tag=1 $T/stats.php | php $T/js.php; }
over() { cfg 'STATSOVERRIDE="enable"' "STATSCHART1TXT=\"$1\"" 'STATSCHART1VAR="ups.realpower"' 'STATSCHART2VAR="disable"' 'STATSCHART3VAR="disable"' \
    'STATSCHART4VAR="disable"' 'STATSCHART5VAR="disable"' 'STATSCHART6VAR="disable"' 'STATSCHART7VAR="disable"'; }
cfg; S=$(stats)
ok 'grep -qx "title=same" <<<"$S" && grep -qx "name=same" <<<"$S"' "statistics control: the default label reaches the chart title and series name unchanged"
over 'Power & load <W>'; S=$(stats)
ok 'grep -qx "want=Power & load <W>" <<<"$S"' "statistics: the label is read from the settings as typed"
ok 'grep -qx "title=same" <<<"$S"' "statistics: a label with & and < is the chart title as typed ($(grep ^title= <<<"$S"))"
ok 'grep -qx "name=same" <<<"$S"' "statistics: and the series name shows the same text ($(grep ^name= <<<"$S"))"
over "Mike's UPS"; S=$(stats)
ok 'grep -qx "title=same" <<<"$S" && grep -qx "name=same" <<<"$S"' "statistics: a label with an apostrophe does not end the script's string ($(grep ^title= <<<"$S"), $(grep ^name= <<<"$S"))"
over 'Draw \up (W)'; S=$(stats)
ok 'grep -q "^want=Draw .up (W)$" <<<"$S" && grep -qF "\\" <<<"$S"' "statistics: (the settings keep the backslash of the next label)"
ok 'grep -qx "title=same" <<<"$S" && grep -qx "name=same" <<<"$S"' "statistics: a label with a backslash is not read as a script escape ($(grep ^title= <<<"$S"), $(grep ^name= <<<"$S"))"

# ================= connection test: IPv6 addresses =================
conn() { : > $T/upsc.log; p '$_GET = ["host" => "'"$1"'", "name" => "ups"]; include "'"$P"'/include/nut_testconn.php";'; }
cfg
R=$(conn '2001:db8::5')
ok 'grep -q "square brackets" <<<"$R" && grep -qF "[2001:db8::5]" <<<"$R"' "connection test: a bare IPv6 address gets the advice to put it in square brackets"
ok '[ ! -s $T/upsc.log ]' "connection test: and is not handed to upsc ($(tr "\n" ";" < $T/upsc.log))"
R=$(conn '[2001:db8::5]:3493')
ok 'grep -q "\"ok\":true" <<<"$R" && grep -qF "ups@[2001:db8::5]:3493" $T/upsc.log' "connection test control: a bracketed IPv6 address with a port is tested"
R=$(conn 'nas.example:3493')
ok 'grep -q "\"ok\":true" <<<"$R" && grep -qF "ups@nas.example:3493" $T/upsc.log' "connection test control: a hostname with a port is tested"
R=$(conn 'bad host')
ok 'grep -q "Invalid host" <<<"$R" && [ ! -s $T/upsc.log ]' "connection test control: an invalid host is refused"

# ================= writable variables: the current value of a RANGE variable =================
fake /usr/bin/upsrw <<F
#!/bin/bash
echo "\$*" >> $T/upsrw.log
case " \$* " in *" -s "*) eval "\$(cat $T/set-behaviour)" ;; *) cat "$SRC/tests/fixtures/upsrw-range.txt" ;; esac
F
echo 'echo OK' > $T/set-behaviour
rwlist() { p '$_POST = ["action" => "list", "nutups" => "ups"]; include "'"$P"'/include/nut_upsrw.php";' | php -r '$v = json_decode(stream_get_contents(STDIN), true)["success"]["vars"] ?? []; foreach ($v as $k => $x) echo $k, "=", $x["value"], "|", implode(",", $x["options"]), "\n";'; }
R=$(rwlist)
ok 'grep -qx "input.sensitivity=medium|low,medium,high" <<<"$R" && grep -qx "ups.delay.shutdown=20|" <<<"$R"' "variables control: ENUM and STRING values are read from upsrw as before"
ok 'grep -qx "battery.charge.low=20|10-50" <<<"$R"' "variables: a RANGE variable shows its current value, not its range ($(grep ^battery.charge.low <<<"$R"))"
ok 'grep -qx "input.transfer.low=185|160-170,180-190" <<<"$R"' "variables: also with two ranges ($(grep ^input.transfer.low <<<"$R"))"
ok 'grep -qx "input.transfer.high=|250-270" <<<"$R"' "variables: a RANGE value the UPS does not report stays empty ($(grep ^input.transfer.high <<<"$R"))"

# ================= calls that change something on the UPS end at a deadline =================
# the test cannot wait the real 30 seconds: timeout stand-in that turns exactly that deadline into 2 seconds
REAL=$T/timeout.real; cp /usr/bin/timeout $REAL
fake /usr/bin/timeout <<F
#!/bin/bash
if [ "\$1" = -k ] && [ "\$3" = 30 ]; then shift 3; exec $REAL -k 1 2 "\$@"; fi
exec $REAL "\$@"
F
fake /usr/bin/upscmd <<F
#!/bin/bash
echo "\$*" >> $T/upscmd.log
[ "\$1" = -l ] && { echo "Instant commands supported on UPS [ups]:"; echo; echo "test.battery.start - Start a battery test"; exit 0; }
eval "\$(cat $T/set-behaviour)"
F
rwset() { p '$_POST = ["action" => "set", "nutups" => "ups", "nutvar" => "ups.delay.shutdown", "nutvalue" => "30", "nutcmduser" => "admin", "nutcmdpass" => "pw"]; include "'"$P"'/include/nut_upsrw.php";'; }
cmd() { p '$_POST = ["nutups" => "ups", "nutcmdname" => "test.battery.start", "nutcmduser" => "admin", "nutcmdpass" => "pw"'"$1"']; include "'"$P"'/include/nut_commands.php";'; }
echo 'echo OK' > $T/set-behaviour
R=$(rwset); ok 'grep -q "\"success\":{\"response\":\"OK\"}" <<<"$R"' "deadline control: a variable that is set at once answers OK ($R)"
R=$(cmd ''); ok 'grep -q "\"success\":{\"response\":\"OK\"}" <<<"$R"' "deadline control: a command that runs at once answers OK ($R)"
R=$(cmd ', "nutcmdwait" => "1"'); ok 'grep -q "\"success\"" <<<"$R" && tail -1 $T/upscmd.log | grep -q -- " -w "' "deadline control: 'wait for the answer' still passes -w to upscmd"
echo 'echo "Unexpected response from upsd: ERR ACCESS-DENIED"; exit 1' > $T/set-behaviour
R=$(rwset); ok 'grep -q "\"error\":{\"response\":\"Unexpected response from upsd: ERR ACCESS-DENIED\"}" <<<"$R"' "deadline control: an error of upsrw is passed on as an error"
# a UPS (or upsd) that never answers: 6 seconds here
echo 'sleep 6; echo LATE' > $T/set-behaviour
t=$(now); R=$(rwset); d=$(took "$t")
ok 'between "$d" 0 4.5' "deadline: setting a variable on a UPS that does not answer ends at the deadline (took $d s, stand-in deadline 2 s, the UPS answers after 6)"
ok 'grep -q "\"error\":{\"response\":\"No answer within 30 seconds" <<<"$R"' "deadline: and says that there was no answer and the UPS may have acted (${R:0:80})"
t=$(now); R=$(cmd ''); d=$(took "$t")
ok 'between "$d" 0 4.5' "deadline: a command to a UPS that does not answer ends at the deadline (took $d s)"
ok 'grep -q "\"error\":{\"response\":\"No answer within 30 seconds" <<<"$R"' "deadline: and says the same (${R:0:80})"
# a client that ignores the first signal is killed (timeout -k): the same message
echo 'trap "" TERM; sleep 6; echo LATE' > $T/set-behaviour
t=$(now); R=$(cmd ''); d=$(took "$t")
ok 'between "$d" 0 4.5 && grep -q "No answer within 30 seconds" <<<"$R"' "deadline: a client that ignores the stop signal is killed, with the same message (took $d s)"
cp $REAL /usr/bin/timeout
kill "$(cat /var/run/nut/upsmon.pid)" 2>/dev/null

# ================= pages: the names of Unraid's tab loop are left alone =================
# Unraid runs a tab's page inside the loop that numbers the tabs, in the same scope (webgui
# DefaultPageLayout/MainContentTabbed.php: $i, and evalContent.php "evaluated in the context of the calling page"),
# so a page that uses $i for its own loop changes the numbers of the tabs after it.
R=$(p '$bad = []; $all = 0;
foreach (glob("'"$P"'/*.page") as $f) {
    $n = 0;
    foreach (token_get_all(file_get_contents($f)) as $t) {
        if (!is_array($t) || $t[0] !== T_VARIABLE) continue;
        $all++;
        if (in_array($t[1], ["\$i", "\$page", "\$pages", "\$title", "\$tabId", "\$skipIndexIncrement", "\$evalContent", "\$evalFile"], true)) $n++;
    }
    if ($n) $bad[] = basename($f) . " " . $n . "x";
}
echo $all, "|", implode(", ", $bad);')
ok '[ "${R%%|*}" -gt 200 ]' "pages control: the PHP of the pages is read (${R%%|*} variables)"
ok '[ -z "${R#*|}" ]' "pages: no page uses a name of the tab loop of Unraid for a variable of its own (${R#*|})"

[ $fail = 0 ] && echo "ALL PASSED" || echo FAILED
exit $fail
