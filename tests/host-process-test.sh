#!/bin/bash
# tests/host-process-test.sh - runs INSIDE a throwaway PRIVILEGED container without network:
#   docker run --rm --privileged --network none -v "$PWD:/src:ro" <image with procps, psmisc, util-linux, php, jq> \
#       bash /src/tests/host-process-test.sh [NUT package file in packages/]
# NUT on the server must leave the NUT processes inside containers alone, and must not take them for its own. The
# container this runs in is "the server"; "the app" is a second pid and mount namespace in it (unshare), as a Docker
# container is on Unraid, with a REAL upsd, upsmon and dummy-ups of the same package. The real rc.nut, the real
# install and remove scripts of the .plg and the pages' PHP run; notify, at, cron, logger and removepkg are stand-ins.
# Checks marked "control" show that a probe can see what another check says is absent.
# shellcheck disable=SC2034 # variables are read inside the ok strings (eval)
set -u
fail=0
ok() { if eval "$1"; then echo "ok   $2"; else echo "FAIL $2 [server: $(own); app: $(app)]"; fail=1; fi; }
[ -f /.dockerenv ] || { echo "run this in a throwaway privileged container: it changes /etc, /usr and /var"; exit 2; }
SRC=${SRC:-/src}
PKG=${1:-nut-2.8.5.1711_g1c4ab78c6-x86_64-3_andrebrait.txz}
for c in pgrep pkill killall setsid flock unshare nsenter awk xz php jq; do
    command -v "$c" >/dev/null || { echo "cannot run here: $c is missing"; exit 2; }
done
unshare --pid --fork --mount-proc true || { echo "cannot run here: no new pid namespace (needs --privileged)"; exit 2; }
P=/usr/local/emhttp/plugins/nut-dw
BOOT=/boot/config/plugins/nut-dw
T=/tmp/host-process-test; rm -rf $T; mkdir -p $T/bin

# ---- NUT from the package, plugin files, stand-ins ---------------------------------------------------------------
tar -xJf "$SRC/packages/$PKG" -C / 2>$T/tar.err || { echo "cannot extract $PKG"; cat $T/tar.err; exit 2; }
getent group nut >/dev/null || groupadd -g 218 nut
getent passwd nut >/dev/null || useradd -u 218 -g nut -s /bin/false nut
for d in /usr/lib64 /lib64; do [ -d "$d" ] && echo "$d"; done > /etc/ld.so.conf.d/nut-test.conf && ldconfig
missing=$(ldd /usr/sbin/upsd /usr/sbin/upsmon /usr/sbin/upsdrvctl /usr/libexec/nut/dummy-ups 2>&1 | grep 'not found')
[ -z "$missing" ] || { echo "cannot run here: libraries missing: $missing"; exit 2; }
echo "== $PKG: $(/usr/sbin/upsd -V 2>&1 | head -1)"
fake() { mkdir -p "$(dirname "$1")"; cat > "$1"; chmod 755 "$1"; }
for f in /etc/rc.d/rc.nutstats /etc/rc.d/rc.rsyslogd /usr/local/emhttp/webGui/scripts/notify /usr/local/sbin/update_cron /usr/local/sbin/removepkg; do
    printf '#!/bin/bash\nexit 0\n' | fake $f
done
printf '#!/bin/bash\ncat >> %s/syslog\n' $T | fake /usr/bin/logger
printf '#!/bin/bash\necho "$*" > %s/at.args; cat > %s/at.job\n' $T $T | fake /usr/local/sbin/at
mkdir -p /usr/local/emhttp/plugins /etc/rc.d "$BOOT/ups" /etc/nut /var/state/ups /var/run/nut
cp -a "$SRC/source/nut-dw/usr/local/emhttp/plugins/nut-dw" "$P"
cp "$SRC"/source/nut-dw/usr/sbin/* /usr/sbin/; chmod 755 /usr/sbin/nut*
rcnut() { cp "$1" /etc/rc.d/rc.nut; chmod 755 /etc/rc.d/rc.nut; }
NEWRC=$SRC/source/nut-dw/etc/rc.d/rc.nut
rcnut "$NEWRC"
printf '%s\n' '/sbin/mount -o remount,ro /boot' '# Now halt' > /etc/rc.d/rc.6
printf '%s\n' '# Get time-out setting' > /etc/rc.d/rc.local_shutdown
cp "$P"/nut-defaults/* /etc/nut/
sed -i 's/^password = adminpass$/password = Adm1nOwn9/' /etc/nut/upsd.users
printf '[ups]\ndriver = dummy-ups\nport = dummy.dev\n' > /etc/nut/ups.conf
printf 'ups.status: OL\nbattery.charge: 100\n' > /etc/nut/dummy.dev
cp /etc/nut/* "$BOOT/ups/"
sed -e 's/^SERVICE=.*/SERVICE="enable"/' -e 's/^MANUAL=.*/MANUAL="onlyups"/' -e 's/^MODE=.*/MODE="standalone"/' \
    -e "s/^MONPASS=.*/MONPASS=\"$(printf %s MonOwn7x | base64)\"/" -e "s/^SLAVEPASS=.*/SLAVEPASS=\"$(printf %s SlvOwn8x | base64)\"/" \
    "$P/default.cfg" > "$BOOT/nut-dw.cfg"
rc() { /etc/rc.d/rc.nut "$@" > $T/rc.out 2>&1; }
# script number $1 (0 = before the install) of the .plg, or its remove script, with the entities resolved
plg_script() {
    php -r '$d = new DOMDocument(); $d->load($argv[1], LIBXML_NOENT); $n = 0;
      foreach ($d->getElementsByTagName("FILE") as $f) { if (!$f->getAttribute("Run")) continue;
        $rm = $f->getAttribute("Method") === "remove";
        if ($argv[2] === "remove" ? $rm : (!$rm && $n++ == $argv[2])) { echo $f->getElementsByTagName("INLINE")->item(0)->textContent; exit(0); } }
      exit(1);' "$SRC/plugin/nut-dw.plg" "$1"
}
plg_script 0 > $T/preinstall.sh && plg_script remove > $T/remove.full && grep -q 'rc.nut stop' $T/preinstall.sh $T/remove.full || { echo "cannot read the .plg scripts"; exit 2; }
# the remove script up to its first step after stopping NUT
sed '/^# the firewall rule/,$d' $T/remove.full > $T/remove.sh

# ---- the server's processes and the app's --------------------------------------------------------------------------
NS1=$(readlink /proc/1/ns/pid)
# a child of a process of the same name: NUT 2.7.4 keeps the name while a notification runs
helper() { [ "$(cat /proc/"$(awk '$1 == "PPid:" { print $2 }' /proc/$1/status 2>/dev/null)"/comm 2>/dev/null)" = "$(cat /proc/$1/comm 2>/dev/null)" ]; }
list() { # $1 own|app: "name name ..." of the NUT processes there
    local p ns out=""
    for p in $(command pgrep -x 'upsmon|upsd|dummy-ups|upssched|nut-poller'); do
        ns=$(readlink /proc/$p/ns/pid) || continue
        if [ "$1" = own ]; then [ "$ns" = "$NS1" ] && ! helper $p || continue; else [ "$ns" != "$NS1" ] || continue; fi
        out="$out $(cat /proc/$p/comm)"
    done
    tr ' ' '\n' <<<"$out" | sed '/^$/d' | sort | tr '\n' ' ' | sed 's/ $//'
}
own() { list own; }
app() { list app; }
pids() { local p; for p in $(command pgrep -x "$2"); do case "$1:$(readlink /proc/$p/ns/pid)" in own:"$NS1") helper $p || echo "$p" ;; own:*) ;; *:"$NS1") ;; app:*) echo "$p" ;; esac; done; }
mkdir -p $T/app/etc
printf 'LISTEN 127.0.0.1 3494\n' > $T/app/etc/upsd.conf
printf '[mon]\npassword = apppw\nupsmon master\n' > $T/app/etc/upsd.users
printf '[appups]\ndriver = dummy-ups\nport = dummy.dev\n' > $T/app/etc/ups.conf
printf 'ups.status: OL\n' > $T/app/etc/dummy.dev
printf 'MONITOR appups@127.0.0.1:3494 1 mon apppw master\nSHUTDOWNCMD "/bin/true"\nMINSUPPLIES 1\n' > $T/app/etc/upsmon.conf
echo 'MODE=netserver' > $T/app/etc/nut.conf
chmod 640 $T/app/etc/*; chgrp nut $T/app/etc/*
# the app's start script; with $T/app/respawn it starts upsmon and upsd again when they end, as a supervisor or a
# Docker restart policy does
cat > $T/app/run.sh <<F
mount -t tmpfs tmpfs /run && mkdir -p /run/nut && [ /var/run -ef /run ] || { mount -t tmpfs tmpfs /var/run; mkdir -p /var/run/nut; }
mount -t tmpfs tmpfs /var/state/ups
mount --bind $T/app/etc /etc/nut
up() { pgrep -x "\$1" >/dev/null && return; rm -f /var/run/nut/\$1.pid; /usr/sbin/"\$1" -u root; }
/usr/libexec/nut/dummy-ups -a appups -u root
up upsd; up upsmon
exec -a app-worker setsid bash -c 'exec -a "bash /usr/sbin/nut-notify" sleep 9999' &
cp /bin/sleep /var/run/nut-poller; /var/run/nut-poller 9999 &
while :; do sleep 0.2; [ -e $T/app/respawn ] && { up upsd; up upsmon; }; done
F
app_up() {
    rm -f $T/app/respawn
    setsid unshare --pid --fork --kill-child --mount-proc bash $T/app/run.sh > $T/app/log 2>&1 < /dev/null &
    APP=$!
    for _ in $(seq 40); do [ "$(app)" = "$APPUP" ] && return; sleep 0.5; done
    echo "the app's NUT did not start: $(app)"; tail -5 $T/app/log
}
app_down() { kill -9 $APP 2>/dev/null; wait $APP 2>/dev/null; for _ in $(seq 20); do [ -z "$(app)" ] && return; sleep 0.5; done; }
APPUP="dummy-ups nut-poller upsd upsmon upsmon"     # upsmon -u root: two processes, as in Nutify
OWNUP="dummy-ups upsd upsmon"
own_down() { local p n; for n in upsmon upsd dummy-ups upssched; do for p in $(pids own $n); do kill -9 $p; done; done; rm -f /var/run/nut/*.pid; sleep 1; }
settle() { local i; for i in $(seq 20); do [ "$(own)" = "$1" ] && return; sleep 0.5; done; }
worker() { command pgrep -f '^bash /usr/sbin/nut-notify' | wc -l; }
APP=""; trap '[ -n "$APP" ] && kill -9 $APP 2>/dev/null' EXIT

echo "---- A. the app runs, NUT on the server starts and stops"
app_up; before="$(pids app 'upsmon|upsd|dummy-ups' | sort | tr '\n' ' ')"
ok '[ "$(app)" = "$APPUP" ] && [ -z "$(own)" ]' "control: the app has its own upsd, upsmon and driver, the server has none"
ok 'command pgrep -x upsmon >/dev/null' "control: a plain pgrep on the server sees the app's upsmon"
rc start; settle "$OWNUP"
ok '[ "$(own)" = "$OWNUP" ]' "start: the server's own driver, upsd and upsmon run although the app has the same"
ok '! grep -q "is running\.\.\." $T/rc.out' "start: the app's processes are not reported as running NUT"
rc start
ok '[ "$(own)" = "$OWNUP" ] && grep -q "upsmon is running" $T/rc.out && grep -q "upsd is running" $T/rc.out' "control: a second start finds the server's own and starts no other"
rc stop; r=$?
ok '[ -z "$(own)" ] && [ $r = 0 ]' "stop: the server's own processes end (rc $r)"
ok '[ "$(pids app "upsmon|upsd|dummy-ups" | sort | tr "\n" " ")" = "$before" ]' "stop: the app's processes are the same as before"
ok '[ "$(worker)" = 1 ]' "stop: a nut-notify inside the app goes on"
app_down

echo "---- B. an app that starts its NUT again (supervisor): the server's monitor must come back at a restart"
app_up; rc start; settle "$OWNUP"; touch $T/app/respawn
own1=$(pids own upsmon)
rc restart; settle "$OWNUP"
ok '[ "$(own)" = "$OWNUP" ]' "restart: the server's own driver, upsd and upsmon run"
ok '[ -n "$(pids own upsmon)" ] && [ "$(pids own upsmon)" != "$own1" ]' "restart: upsmon is a new process"
app_down

echo "---- C. outdated pid files: the number belongs to something else now"
own_down
# sleep 9998 stands for any unrelated program of the server
sleep 9998 & S=$!
for f in upsmon upsd dummy-ups-ups; do echo $S > /var/run/nut/$f.pid; done
rc stop; r=$?
ok 'kill -0 $S' "stop: the unrelated process is not signalled"
ok '[ $r = 0 ]' "stop: nothing is reported as still running (rc $r)"
kill -0 $S 2>/dev/null || { sleep 9998 & S=$!; }
for f in upsmon upsd dummy-ups-ups; do echo $S > /var/run/nut/$f.pid; done
rc start; settle "$OWNUP"
ok 'kill -0 $S && [ "$(own)" = "$OWNUP" ]' "start: NUT starts and the unrelated process goes on"
for f in upsmon upsd; do echo $S > /var/run/nut/$f.pid; done
rc reload
ok 'kill -0 $S' "reload: the unrelated process is not signalled"
ok '[ "$(cat /var/run/nut/upsmon.pid)" = "$(pids own upsmon)" ] && [ "$(cat /var/run/nut/upsd.pid)" = "$(pids own upsd)" ]' "reload: the pid files name the running upsmon and upsd again"
kill $S 2>/dev/null; wait $S 2>/dev/null
# the app's pid seen from the server
app_up; echo "$(pids app upsd)" > /var/run/nut/upsd.pid; before=$(pids app upsd)
rc stop
ok '[ "$(pids app upsd)" = "$before" ] && [ -z "$(own)" ]' "stop: a pid file that names the app's upsd does not end it"
app_down

echo "---- D. the server's own processes without a pid file, and with a replaced program file"
rc start; settle "$OWNUP"
ok '[ "$(own)" = "$OWNUP" ]' "control: NUT runs"
rm -f /var/run/nut/*.pid
rc start
ok '[ "$(own)" = "$OWNUP" ] || [ "$(pids own upsmon | wc -l)$(pids own upsd | wc -l)" = 11 ]' "start without pid files: no second upsmon or upsd"
rm -f /var/run/nut/*.pid
rc stop
ok '[ -z "$(own)" ]' "stop without pid files: all of them end, the driver as well"
own_down; rc start; settle "$OWNUP"
for f in /usr/sbin/upsmon /usr/sbin/upsd /usr/libexec/nut/dummy-ups; do cp -a $f $f.new && mv -f $f.new $f; done
ok '[[ "$(readlink /proc/$(pids own upsmon)/exe)" == *" (deleted)" ]]' "control: the running upsmon's file is replaced"
rc start
ok '[ "$(pids own upsmon | wc -l)$(pids own upsd | wc -l)" = 11 ]' "start after a package update: no second upsmon or upsd"
rc stop
ok '[ -z "$(own)" ]' "stop after a package update: the old processes end"

own_down; rc start; settle "$OWNUP"; own1=$(pids own upsmon)
rm -f /var/run/nut/upsmon.pid; rc reload
ok '[ "$(cat /var/run/nut/upsmon.pid)" = "$own1" ] && kill -0 $own1' "reload without a pid file: it is written again and upsmon goes on"
own_down; /usr/sbin/upsd -u root; /usr/sbin/upsmon -u nut >/dev/null 2>&1; sleep 2; want=$(cat /var/run/nut/upsmon.pid)
rm -f /var/run/nut/upsmon.pid; rc reload
ok '[ -n "$want" ] && [ "$(cat /var/run/nut/upsmon.pid)" = "$want" ]' "upsmon as two processes (started by hand without -p): the pid file names the same one as NUT did"
rc stop
ok '[ -z "$(own)" ]' "stop: both of them end"

echo "---- E. update: the install script with the rc.nut of 2026.12.23a (the installed version)"
own_down; app_up; before="$(pids app 'upsmon|upsd|dummy-ups' | sort | tr '\n' ' ')"
rc start; settle "$OWNUP"
ok '[ "$(own)" = "$OWNUP" ]' "control: NUT runs"
rcnut "$SRC/tests/fixtures/rc.nut.2026.12.23a"
rm -f $T/at.*; bash $T/preinstall.sh > $T/pre.out 2>&1; r=$?
ok '[ $r = 0 ] && [ -z "$(own)" ]' "install script: the server's NUT is stopped (rc $r)"
ok '[ "$(pids app "upsmon|upsd|dummy-ups" | sort | tr "\n" " ")" = "$before" ] && [ "$(worker)" = 1 ]' "install script: the app's processes are the same as before"
ok '[ "$(app)" = "$APPUP" ]' "install script: a process named nut-poller inside the app goes on"
ok 'grep -q "10 minutes" $T/at.args && [ -s $T/at.job ]' "install script: the safety check is scheduled"
[ "$(app)" = "$APPUP" ] || { app_down; app_up; }
ok '[ -z "$(own)" ] && [ "$(app)" = "$APPUP" ]' "control: only the app's NUT runs before the safety check"
sh $T/at.job > $T/job.out 2>&1; settle "$OWNUP"
ok '[ "$(own)" = "$OWNUP" ]' "safety check, upgrade not completed (old rc.nut), the app runs: the server's own NUT starts"
own1=$(pids own upsmon); sh $T/at.job > $T/job.out 2>&1; sleep 1
ok '[ "$(own)" = "$OWNUP" ] && [ "$(pids own upsmon)" = "$own1" ]' "control: safety check with NUT running does nothing"
rcnut "$NEWRC"; rc stop
sh $T/at.job > $T/job.out 2>&1; settle "$OWNUP"
ok '[ "$(own)" = "$OWNUP" ]' "safety check with the new rc.nut: the server's own NUT starts"
rc stop; rm -f $T/at.*; bash $T/preinstall.sh > $T/pre.out 2>&1
ok '[ ! -e $T/at.job ]' "install script while only the app's NUT runs: no safety check (nothing of ours was running)"
ok '! grep -qi "error\|unbound\|not found\|syntax" $T/pre.out' "install script: no shell error ($(grep -i 'error\|not found\|syntax' $T/pre.out | head -1))"
[ "$(app)" = "$APPUP" ] || { app_down; app_up; }
sleep 9998 & S=$!; for f in upsmon upsd dummy-ups-ups; do echo $S > /var/run/nut/$f.pid; done
rcnut "$SRC/tests/fixtures/rc.nut.2026.12.23a"; bash $T/preinstall.sh > $T/pre.out 2>&1
ok 'kill -0 $S' "install script with outdated pid files: the unrelated process is not signalled"
kill $S 2>/dev/null; wait $S 2>/dev/null
rcnut "$NEWRC"

echo "---- F. removal"
[ "$(app)" = "$APPUP" ] || { app_down; app_up; }
before="$(pids app 'upsmon|upsd|dummy-ups' | sort | tr '\n' ' ')"
own_down; rc start; settle "$OWNUP"
bash $T/remove.sh > $T/rm.out 2>&1
ok '[ -z "$(own)" ]' "remove script: the server's NUT is stopped"
ok '[ "$(pids app "upsmon|upsd|dummy-ups" | sort | tr "\n" " ")" = "$before" ] && [ "$(app)" = "$APPUP" ]' "remove script: the app's processes are the same as before"

echo "---- G. what the pages, the statistics and nut-notify take for NUT"
[ "$(app)" = "$APPUP" ] || { app_down; app_up; }
running() { php -r '$_SERVER["DOCUMENT_ROOT"] = "/usr/local/emhttp"; require "'$P'/include/nut_config.php"; echo $nut_running ? "yes" : "no";' 2>/dev/null; }
cond() { php -r '$l = preg_grep("/^Cond=/", file($argv[1])); $c = substr(trim(current($l)), 6, -1); echo eval("return $c;") ? "yes" : "no";' "$P/$1"; }
mkdir -p /etc/nutstats; printf '%s\n' 'STATISTICS="enable"' 'SERVICE="enable"' 'NAME="ups"' 'IPADDR="127.0.0.1"' > /etc/nutstats/nut-dw.cfg
ok '[ "$(running)" = no ]' "pages: with only the app's NUT, NUT counts as not running ($(running))"
ok '[ "$(cond NUTcommands.page)$(cond NUTCommandsMoved.page)" = nono ]' "NUT Commands: no page while only the app's NUT runs"
ok 'nutstats 2>&1 | grep -q "not (yet) running"' "statistics: nothing is collected while only the app's NUT runs"
echo "$(pids app upsd)" > /var/run/nut/upsd.pid; echo "$(pids app upsmon | tail -1)" > /var/run/nut/upsmon.pid
ok '[ "$(running)" = no ]' "pages: a pid file that names the app's upsmon does not count"
rc start; settle "$OWNUP"
ok '[ "$(running)" = yes ]' "control: pages, NUT runs"
ok '[ "$(cond NUTcommands.page)$(cond NUTCommandsMoved.page)" = yesyes ]' "control: NUT Commands is shown"
ok 'nutstats 2>&1 | grep -q "starting to collect"' "control: statistics are collected"
rm -f /var/run/nut/upsmon.pid
ok '[ "$(running)" = yes ]' "pages: upsmon without a pid file counts"
ok '/etc/rc.d/rc.nut host_pids upsmon | grep -qx "$(pids own upsmon)" && ! /etc/rc.d/rc.nut host_pids upsmon | grep -qxF "$(pids app upsmon)"' "rc.nut host_pids upsmon prints the server's own"
bash -c 'exec -a "bash /usr/sbin/nut-notify" sleep 9997' & W=$!; sleep 0.5
ok '[ "$(worker)" = 2 ]' "control: a shutdown countdown of the server and one of the app run"
NOTIFYTYPE=ONLINE UPSNAME= timeout 20 /usr/sbin/nut-notify "UPS online" >/dev/null 2>&1 </dev/null
ok '! kill -0 $W 2>/dev/null' "nut-notify, power is back: the server's countdown is cancelled"
ok '[ "$(worker)" = 1 ]' "nut-notify, power is back: the app's goes on"
kill $W 2>/dev/null
rc stop; app_down
echo "== $PKG fail=$fail"
exit $fail
