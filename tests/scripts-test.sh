#!/bin/bash
# tests/scripts-test.sh - runs INSIDE a throwaway container (bash, awk, sed, jq, flock; the source at /src):
#   docker run --rm --network none -v "$PWD:/src:ro" <image with bash and jq> bash /src/tests/scripts-test.sh
# The plugin's shell scripts are copied to their real paths and run against example files, with the NUT programs
# and the slow or missing system tools faked. Sections: debug (what the debug package may contain), resetconf (a
# reset that cannot write), nutscan (scanner output that is no configuration), nut-notify (which UPS starts the
# shutdown countdown, and for how long), nutstats (two runs at once), build-nut (the package version of a NUT tree).
# Every section has a control that must pass on the code before the change as well.
set -u
fail=0
ok() { if eval "$1"; then echo "ok   $2"; else echo "FAIL $2"; fail=1; fi; }
[ -f /.dockerenv ] || { echo "run this in a throwaway container: it writes to /usr/local/emhttp, /boot, /etc and /usr/bin"; exit 2; }
SRC=${SRC:-/src}
P=/usr/local/emhttp/plugins/nut-dw
BOOT=/boot/config/plugins/nut-dw
T=/tmp/scripts-test; rm -rf $T; mkdir -p $T/bin
install_plugin() {
    mkdir -p /usr/local/emhttp/plugins /boot/config/plugins /var/run /var/log /etc/rc.d /usr/sbin
    rm -rf "$P" "$BOOT" /etc/nut /etc/nutstats
    cp -a "$SRC/source/nut-dw/usr/local/emhttp/plugins/nut-dw" "$P"
    cp -a "$SRC"/source/nut-dw/usr/sbin/{nut-notify,nutstats} /usr/sbin/
    chmod 755 "$P"/scripts/* /usr/sbin/nut-notify /usr/sbin/nutstats
    mkdir -p "$BOOT/ups" /etc/nut
}
b64() { printf '%s' "$1" | base64; }
# a stand-in for a system program: fake <path> <<'F' ... F
fake() { mkdir -p "$(dirname "$1")"; cat > "$1"; chmod 755 "$1"; }

# ================= debug: user names and passwords never reach the package =================
debug_setup() { # $1 monitor password, $2 slave password, $3 monitor user
    install_plugin
    printf '%s\n' 'NAME="ups"' 'IPADDR="127.0.0.1"' "MONUSER=\"$3\"" 'SLAVEUSER="slaveuser"' \
        "MONPASS=\"$(b64 "$1")\"" "SLAVEPASS=\"$(b64 "$2")\"" 'COMMUNITY="public"' > $BOOT/nut-dw.cfg
    printf '%s\n' "MONITOR ups@127.0.0.1 1 $3 \"$1\" master" 'MONITOR other@192.0.2.7 1 otheruser Other/Secret9 slave' \
        '# MONITOR old@192.0.2.8 1 olduser OldSecret7 master' 'SHUTDOWNCMD "/sbin/poweroff"' > /etc/nut/upsmon.conf
    printf '%s\n' '[admin]' 'password = Adm1nSecret' 'actions = set' "[$3]" "password = \"$1\"" 'upsmon master' \
        '[slaveuser]' "password = $2" 'upsmon slave' > /etc/nut/upsd.users
    printf '%s\n' '[ups]' 'driver = snmp-ups' 'port = 192.0.2.50' 'user = root' 'community = Comm9Secret' 'secName = SecNam3' \
        'authPassword = "Auth/Pass&1"' '  privPassword = Priv*Pass' '# password = OldDrv7pw' 'serial = SER123456' > /etc/nut/ups.conf
    printf '%s\n' 'LISTEN 127.0.0.1 3493' 'CERTIDENT "upsd cert" "CertDb9pw"' > /etc/nut/upsd.conf
    echo 'SERIAL="SER123456"' >> $BOOT/nut-dw.cfg
    cp /etc/nut/upsmon.conf /etc/nut/upsd.users /etc/nut/ups.conf /etc/nut/upsd.conf $BOOT/ups/
    printf '%s\n' "Dec 11 10:00:00 Tower upsd[1]: User $3@127.0.0.1 logged into UPS [ups]" \
        "Dec 11 10:00:01 Tower upsmon[2]: login with $1 failed" "Dec 11 10:00:02 Tower upsmon[2]: slave $2" > /var/log/nut.log
    : > /boot/config/go
    echo '<PLUGIN/>' > /boot/config/plugins/nut-dw.plg
    # zip stand-in: the package becomes a tar file the test can list
    fake $T/bin/zip <<'F'
#!/bin/sh
[ "$1" = -r ] && shift
tar -cf "$1" .
F
}
debug_run() { rm -rf $T/pkg; mkdir -p $T/pkg; OUT=$(PATH=$T/bin:$PATH bash "$P/scripts/debug" 2>&1); Z=${OUT##*DONE:}; tar -xf "$Z" -C $T/pkg 2>/dev/null; }
leaks() { grep -rlF -- "$1" $T/pkg | sed "s|$T/pkg/||" | tr '\n' ' '; }

# control: passwords of letters and digits only (the case the old sed handled)
debug_setup 'Plain1pass' 'Plain2pass' 'monuser'; debug_run
ok '[ -f $T/pkg/RAM/upsmon.conf.txt ] && [ -f $T/pkg/PLUGIN/nut-syslog-file.txt ]' "debug control: the package is built and holds the config and log copies"
ok '[ -z "$(leaks Plain1pass)$(leaks Plain2pass)" ]' "debug control: plain passwords are not in the package ($(leaks Plain1pass)$(leaks Plain2pass))"
ok 'grep -q "MONITOR ups@127.0.0.1 1 USER-REMOVED" $T/pkg/RAM/upsmon.conf.txt' "debug control: the MONITOR line keeps its UPS and loses the user"

# passwords with characters sed reads as syntax
MP='p/a.s*s[w&1'; SP='sl\ave|2'
debug_setup "$MP" "$SP" 'monuser'; debug_run
ok '[ -z "$(leaks "$MP")" ]' "debug: a monitor password with / . * [ & is not in the package (found in: $(leaks "$MP"))"
ok '[ -z "$(leaks "$SP")" ]' "debug: a slave password with a backslash and | is not in the package (found in: $(leaks "$SP"))"
ok '[ -z "$(leaks Other/Secret9)" ]' "debug: a MONITOR password that is not in the settings (manual mode) is not in the package (found in: $(leaks Other/Secret9))"
ok '[ -z "$(leaks OldSecret7)" ]' "debug: a commented-out MONITOR line does not keep its password (found in: $(leaks OldSecret7))"
ok '[ -z "$(leaks Adm1nSecret)" ]' "debug: the admin password of upsd.users is not in the package"
ok '[ -z "$(leaks "Auth/Pass&1")$(leaks "Priv*Pass")$(leaks SecNam3)$(leaks OldDrv7pw)" ]' "debug: SNMPv3 and other driver credentials of ups.conf are not in the package (found in: $(leaks "Auth/Pass&1")$(leaks "Priv*Pass")$(leaks SecNam3)$(leaks OldDrv7pw))"
ok '[ -z "$(leaks CertDb9pw)" ]' "debug: the certificate password of upsd.conf is not in the package (found in: $(leaks CertDb9pw))"
ok '[ -z "$(leaks SER123456)" ]' "debug: the UPS serial number is removed from the settings copy too (found in: $(leaks SER123456))"
ok 'grep -q "^user = root$" $T/pkg/RAM/ups.conf.txt && grep -q "driver = snmp-ups" $T/pkg/USB/ups.conf.txt && [ -z "$(leaks Comm9Secret)" ]' "debug control: other ups.conf settings stay readable, the SNMP community is removed as before"
ok '[ ! -e $T/pkg/PLUGIN/redaction-failed.txt ]' "debug: nothing had to be left out"

# an empty user name must not stop the other replacements (sed: "no previous regular expression")
debug_setup 'Plain1pass' 'Plain2pass' ''; debug_run
ok '[ -z "$(leaks Plain1pass)$(leaks Plain2pass)" ]' "debug: an empty monitor user leaves no password behind ($(leaks Plain1pass)$(leaks Plain2pass))"

# a step that fails: the file it was working on must not be packaged as it was
debug_setup "$MP" "$SP" 'monuser'
for t in sed awk; do fake $T/bin/$t <<F
#!/bin/sh
for a in "\$@"; do case "\$a" in */RAM/upsmon.conf.txt*) echo "$t: write error" >&2; exit 4 ;; esac; done
exec $(command -v $t) "\$@"
F
done
debug_run; rm -f $T/bin/sed $T/bin/awk
ok '[ -z "$(leaks "$MP")" ]' "debug: when anonymizing a file fails, its password is still not in the package (found in: $(leaks "$MP"))"
ok 'grep -q "RAM/upsmon.conf.txt" $T/pkg/PLUGIN/redaction-failed.txt 2>/dev/null && [ ! -e $T/pkg/RAM/upsmon.conf.txt ]' "debug: the file that could not be anonymized is left out and named in redaction-failed.txt"
ok '[ -f $T/pkg/USB/upsmon.conf.txt ]' "debug: the other files are still packaged"

# ================= resetconf: a reset that cannot write keeps the current configuration =================
reset_setup() {
    install_plugin
    printf '%s\n' 'NAME="myups"' 'MANUAL="disable"' > $BOOT/nut-dw.cfg
    echo '[myups] # mine' > $BOOT/ups/ups.conf; echo '[myups] # mine' > /etc/nut/ups.conf
}
# cp stand-in: writes below the flash folder fail, as on a full or read-only flash drive
fake $T/bin/cp-fullflash <<F
#!/bin/bash
for a in "\$@"; do last=\$a; done
case "\$last" in $BOOT/*) echo "cp: error writing '\$last': No space left on device" >&2; exit 1 ;; esac
exec $(command -v cp) "\$@"
F
reset_setup; mkdir -p $T/fb; ln -sf $T/bin/cp-fullflash $T/fb/cp
OUT=$(PATH=$T/fb:$PATH bash "$P/scripts/resetconf" 2>&1); rc=$?
ok '[ $rc -ne 0 ]' "resetconf: a reset that cannot write to the flash drive ends with an error status (rc=$rc)"
ok '! grep -q "now reset to defaults" <<<"$OUT"' "resetconf: it does not say the configuration is now reset"
ok 'grep -q "# mine" /etc/nut/ups.conf 2>/dev/null && grep -q "# mine" $BOOT/ups/ups.conf 2>/dev/null && grep -q myups $BOOT/nut-dw.cfg 2>/dev/null' "resetconf: the current configuration (flash and /etc/nut) is still there"
ok '[ ! -e $BOOT/reset-new ] && [ ! -e /etc/nut.reset-new ]' "resetconf: no staging folder is left behind"

# control: a normal reset
reset_setup; touch $BOOT/migration-complete
OUT=$(bash "$P/scripts/resetconf" 2>&1); rc=$?
ok '[ $rc -eq 0 ] && grep -q "now reset to defaults" <<<"$OUT"' "resetconf control: a normal reset succeeds and says so (rc=$rc)"
ok '! grep -q "# mine" /etc/nut/ups.conf && cmp -s "$P/nut-defaults/upsd.conf" /etc/nut/upsd.conf && cmp -s "$P/nut-defaults/upsd.conf" $BOOT/ups/upsd.conf' "resetconf control: the packaged defaults are on flash and in /etc/nut"
ok '! grep -q "^password = adminpass$" $BOOT/ups/upsd.users /etc/nut/upsd.users && grep -Eq "^password = [A-Za-z0-9]{20}$" /etc/nut/upsd.users' "resetconf control: the admin password is a new random one"
ok '[ "$(grep -c "^MONPASS=\"[A-Za-z0-9+/=]\{20,\}\"$" $BOOT/nut-dw.cfg)" = 1 ] && [ "$(wc -l < $BOOT/nut-dw.cfg)" = "$(wc -l < "$P/default.cfg")" ]' "resetconf control: default settings with a random monitor password"
ok '[ ! -e $BOOT/migration-complete ] && [ ! -e $BOOT/reset-new ] && [ ! -e /etc/nut.reset-new ]' "resetconf control: migration marker and staging folders are gone"

# ================= nutscan: only a device section becomes ups.conf =================
scan_setup() { # $1 = what the fake scanner does: usage | device | usage-then-device | nothing
    install_plugin
    printf '%s\n' 'NAME="myups"' 'MANUAL="disable"' > $BOOT/nut-dw.cfg
    printf '%s\n' '[myups]' 'driver = usbhid-ups' 'port = auto' > /etc/nut/ups.conf; cp /etc/nut/ups.conf $T/ups.before
    printf '%s\n' 'IPADDR[0]="192.0.2.10"' > /boot/config/network.cfg
    echo "$1" > $T/scanmode
    fake /usr/bin/nut-scanner <<F
#!/bin/sh
# like nut-scanner: asked for an SNMP scan it cannot do, it prints its usage text and still exits 0
mode=\$(cat $T/scanmode); snmp=no
for a in "\$@"; do [ "\$a" = -S ] && snmp=yes; done
usage() { echo "nut-scanner: utility for detection of available power devices."; echo; echo "OPTIONS:"; echo "  -C, --complete_scan: Scan all available devices except serial ports (default)."; }
device() { printf '%s\n' '[nutdev-usb1]' '	driver = "usbhid-ups"' '	port = "auto"' '	vendorid = "051D"'; }
case "\$mode:\$snmp" in
    usage:*|usage-then-device:yes) usage ;;
    device:*|usage-then-device:no) device ;;
esac
exit 0
F
    fake $T/bin/fromdos <<'F'
#!/bin/sh
cat
F
}
scan_run() { OUT=$(PATH=$T/bin:$PATH bash "$P/scripts/nutscan" 2>&1); }

scan_setup usage; scan_run
ok 'cmp -s /etc/nut/ups.conf $T/ups.before' "nutscan: the scanner's usage text is not written to ups.conf"
ok 'grep -q "MANUAL=\"disable\"" $BOOT/nut-dw.cfg && grep -q "no settings were changed" <<<"$OUT"' "nutscan: the settings stay as they were and the result says so"
scan_setup usage-then-device; scan_run
ok 'grep -qx "\[myups\]" /etc/nut/ups.conf && grep -q "vendorid" /etc/nut/ups.conf && ! grep -q "OPTIONS" /etc/nut/ups.conf' "nutscan: without the SNMP scan, a USB device is still found and configured"
scan_setup nothing; scan_run
ok 'cmp -s /etc/nut/ups.conf $T/ups.before && grep -q "NO DEVICES FOUND" <<<"$OUT"' "nutscan control: no output at all is still 'no devices found'"
scan_setup device; scan_run
ok '[ "$(head -1 /etc/nut/ups.conf)" = "[myups]" ] && grep -q "vendorid" /etc/nut/ups.conf && grep -q "MANUAL=\"onlyups\"" $BOOT/nut-dw.cfg' "nutscan control: a found device is written under the configured UPS name"

# ================= nut-notify: which UPS starts the shutdown, and after how long =================
notify_setup() { # extra cfg lines as arguments
    install_plugin
    printf '%s\n' 'NAME="ups"' 'MANUAL="disable"' 'SHUTDOWN="sec_timer"' "$@" > $BOOT/nut-dw.cfg
    : > $T/fsd; : > $T/sleeps; : > $T/log
    for t in logger wall; do fake $T/bin/$t <<F
#!/bin/sh
cat >> $T/log
F
    done
    fake $T/bin/sleep <<F
#!/bin/sh
echo "\$1" >> $T/sleeps
F
    fake /usr/bin/upsc <<'F'
#!/bin/sh
echo "OB DISCHRG"
F
    fake /usr/sbin/upsmon <<F
#!/bin/sh
echo "\$*" >> $T/fsd
F
    fake /usr/local/emhttp/plugins/dynamix/scripts/notify <<'F'
#!/bin/sh
exit 0
F
}
notify_run() { ERR=$(PATH=$T/bin:$PATH NOTIFYTYPE=ONBATT UPSNAME="$1" bash /usr/sbin/nut-notify "UPS $1 on battery" 2>&1 >/dev/null); }

# the network guard moved the local monitor to 127.0.0.1 (line 1 of upsmon.conf); the settings keep the LAN address
notify_setup 'IPADDR="192.0.2.10"' 'TIMEOUT="3"'
printf '%s\n' 'MONITOR ups@127.0.0.1 1 monuser "monpass" master' 'MONITOR second@192.0.2.20 1 monuser pw slave' > /etc/nut/upsmon.conf
notify_run ups@127.0.0.1
ok 'grep -qx -- "-c fsd" $T/fsd' "nut-notify: with the guard's MONITOR line (ups@127.0.0.1, settings say 192.0.2.10) the shutdown timer still runs to FSD"
ok '[ "$(wc -l < $T/sleeps)" = 3 ]' "nut-notify: it waited the configured 3 seconds ($(wc -l < $T/sleeps))"
ok '! grep -q "not the UPS configured" $T/log' "nut-notify: the GUI UPS is not reported as another UPS"
# control: another UPS of upsmon.conf never starts the GUI shutdown
notify_setup 'IPADDR="192.0.2.10"' 'TIMEOUT="3"'
printf '%s\n' 'MONITOR ups@127.0.0.1 1 monuser "monpass" master' 'MONITOR second@192.0.2.20 1 monuser pw slave' > /etc/nut/upsmon.conf
notify_run second@192.0.2.20
ok '[ ! -s $T/fsd ] && grep -q "not the UPS configured" $T/log' "nut-notify control: an event of a second UPS does not start the shutdown"
# control: the plain case, settings and MONITOR line agree
notify_setup 'IPADDR="127.0.0.1"' 'TIMEOUT="2"'
printf '%s\n' 'MONITOR ups@127.0.0.1 1 monuser "monpass" master' > /etc/nut/upsmon.conf
notify_run ups@127.0.0.1
ok 'grep -qx -- "-c fsd" $T/fsd && [ "$(wc -l < $T/sleeps)" = 2 ]' "nut-notify control: the GUI UPS on 127.0.0.1 counts down 2 seconds, then FSD"
# a timer with a leading zero is a decimal number
notify_setup 'IPADDR="127.0.0.1"' 'TIMEOUT="08"'
printf '%s\n' 'MONITOR ups@127.0.0.1 1 monuser "monpass" master' > /etc/nut/upsmon.conf
notify_run ups@127.0.0.1
ok '[ "$(wc -l < $T/sleeps)" = 8 ] && grep -qx -- "-c fsd" $T/fsd' "nut-notify: TIMEOUT=\"08\" waits 8 seconds before FSD (waited $(wc -l < $T/sleeps))"
ok '[ -z "$ERR" ]' "nut-notify: no shell error on TIMEOUT=\"08\" (${ERR:0:90})"

# ================= nutstats: two runs at once keep the chart file =================
stats_setup() {
    install_plugin
    mkdir -p /etc/nutstats /var/run/nut
    printf '%s\n' 'NAME="ups"' 'IPADDR="127.0.0.1"' 'STATISTICS="enable"' 'SERVICE="enable"' 'STATSOVERRIDE="enable"' \
        'STATSCHART1VAR="ups.realpower"' 'STATSCHART2VAR="disable"' 'STATSCHART3VAR="disable"' 'STATSCHART4VAR="disable"' \
        'STATSCHART5VAR="disable"' 'STATSCHART6VAR="disable"' 'STATSCHART7VAR="disable"' > /etc/nutstats/nut-dw.cfg
    echo '{"data":[]}' > /etc/nutstats/ups.realpower.json
    fake /usr/bin/upsc <<'F'
#!/bin/sh
echo 250
F
    [ -x /usr/bin/jq ] || ln -sf "$(command -v jq)" /usr/bin/jq
    install -m 755 "$SRC/source/nut-dw/etc/rc.d/rc.nut" /etc/rc.d/rc.nut
    # a running /usr/sbin/upsmon, so nutstats (which asks rc.nut) takes NUT as running
    if [ -z "${UPSMON:-}" ]; then cp "$(command -v sleep)" /usr/sbin/upsmon; /usr/sbin/upsmon 600 & UPSMON=$!; fi
    # rm stand-in: pauses where the test asks for it, to place two runs exactly
    fake $T/bin/rm <<F
#!/bin/sh
[ -n "\${RM_PAUSE:-}" ] && $(command -v sleep) "\$RM_PAUSE"
exec $(command -v rm) "\$@"
F
}
points() { jq '.data | length' /etc/nutstats/ups.realpower.json 2>/dev/null; }

command -v jq >/dev/null || { echo "FAIL nutstats: jq is needed for this section"; fail=1; }
stats_setup
# run A pauses before its delete; run B starts inside that pause and pauses longer before its own delete
( RM_PAUSE=1 PATH=$T/bin:$PATH bash /usr/sbin/nutstats >$T/a.out 2>&1 ) & A=$!
sleep 0.4
( RM_PAUSE=2 PATH=$T/bin:$PATH bash /usr/sbin/nutstats >$T/b.out 2>&1 ) & B=$!
wait $A $B
ok '[ -s /etc/nutstats/ups.realpower.json ] && [ "$(points)" -ge 1 ]' "nutstats: after two runs at once the chart file is there with data (points: $(points))"
ok '[ -z "$(ls -A /etc/nutstats | grep -v "^nut-dw.cfg$\|^ups.realpower.json$")" ]' "nutstats: no temp file is left in /etc/nutstats ($(ls -A /etc/nutstats | tr "\n" " "))"
# a run that finds another one at work leaves the files alone
stats_setup
( flock 9; sleep 1.5 ) 9>/var/run/nutstats.lock & H=$!
sleep 0.3
OUT=$(bash /usr/sbin/nutstats 2>&1)
ok '[ "$(points)" = 0 ] && grep -q "another run" <<<"$OUT"' "nutstats: while another run holds the lock, a second run adds nothing and says why (points: $(points))"
wait $H
# control: a single run adds one point
stats_setup
OUT=$(bash /usr/sbin/nutstats 2>&1)
ok '[ "$(points)" = 1 ] && grep -q "Updated ups.realpower.json" <<<"$OUT"' "nutstats control: a single run adds one point (points: $(points))"
ok '[ "$(stat -c %a /etc/nutstats/ups.realpower.json)" = 644 ]' "nutstats control: the chart file stays readable for the web server (mode $(stat -c %a /etc/nutstats/ups.realpower.json))"
kill $UPSMON 2>/dev/null

# ================= build-nut: the package version of a NUT source tree =================
sed -n '/^# --- nut tree version ---$/,/^# --- end nut tree version ---$/p' "$SRC/build/build-nut.sh" > $T/ver.sh
if [ -s $T/ver.sh ]; then . $T/ver.sh; else
    # the code before the change had no function: the same two lines as build-nut.sh line 96
    nut_tree_version() { grep -m1 '^AC_INIT' configure.ac | sed 's/.*\[\([0-9][^]]*\)\].*/\1/;s/^\([0-9.]*\).*/\1/'; }
fi
tree() { rm -rf $T/tree; mkdir -p $T/tree/tools; cd $T/tree || exit 2; }
# a current tree: AC_INIT only calls the version script (configure.ac of NUT 1c4ab78c6, lines 38-39)
tree; printf '%s\n' 'AC_INIT([nut],' '    m4_esyscmd_s([NUT_VERSION_QUERY=SEMVER_ACINIT "`dirname \"$0\"`/tools/gitlog2version.sh" 2>/dev/null]),' > configure.ac
printf '%s\n' '#!/bin/sh' '[ "$NUT_VERSION_QUERY" = VER50 ] && echo 2.8.5.1711 || echo other' 'echo "SEMVER=2.8.5; ..." >&2' > tools/gitlog2version.sh
V=$(nut_tree_version 2>/dev/null); rc=$?
ok '[ "$V" = 2.8.5.1711 ]' "build-nut: a tree whose AC_INIT calls the version script gives that script's version (got '$V')"
# the same tree without a usable script: stop, never an empty version
rm -f tools/gitlog2version.sh
V=$(nut_tree_version 2>/dev/null); rc=$?
ok '[ $rc -ne 0 ] && [ -z "$V" ]' "build-nut: no version in the tree is an error, not an empty version (rc=$rc, got '$V')"
# control: an older tree with the number in AC_INIT
tree; echo 'AC_INIT([nut],[2.7.4.1],[https://github.com/networkupstools/nut/issues])' > configure.ac
V=$(nut_tree_version 2>/dev/null)
ok '[ "$V" = 2.7.4.1 ]' "build-nut control: a version written in AC_INIT is read as before (got '$V')"
cd /

# the picture on the Plugins page is made from icon.png, which the store shows, at 96x96: its text names icon.png's sha256
I=$SRC/source/nut-dw/usr/local/emhttp/plugins/nut-dw/images/nut-dw.png
if [ -s "$I" ] && grep -aqF "icon.png sha256 $(sha256sum <"$SRC/icon.png" | cut -d' ' -f1)" "$I" && [ "$(od -An -tx1 -j16 -N8 "$I" | tr -d ' \n')" = 0000006000000060 ] && grep -q '/main/icon.png<' "$SRC/plugins/nut-dw.xml"; then echo "ok   picture is the store icon, 96x96"; else echo "FAIL picture differs from the store icon"; fail=1; fi

[ $fail = 0 ] && echo "ALL PASSED" || echo FAILED
exit $fail
