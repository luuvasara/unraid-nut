#!/bin/bash
# tests/listen-test.sh - runs INSIDE a throwaway container (bash, awk, flock, pgrep/pkill, setsid; the source at $SRC):
#   docker run --rm --network none -v "$PWD:/src:ro" <image> bash /src/tests/listen-test.sh
# What NUT Mode does to the LISTEN lines of upsd.conf and to a running upsd. The real rc.nut runs write_config,
# start and reload; upsd, upsdrvctl, upsmon, ss, killall, mv (to fail one write) and the Unraid helpers are
# stand-ins. The upsd stand-in opens the addresses of the active LISTEN lines when it starts (or 127.0.0.1 and ::1
# when there is none) and keeps them on "upsd -c reload", as NUT 2.7.4 and 2.8.5 do (measured with the real
# binaries). Checks marked "control" must pass on the code before the change as well.
set -u
fail=0
ok() { if eval "$1"; then echo "ok   $2"; else echo "FAIL $2"; fail=1; fi; }
[ -f /.dockerenv ] || { echo "run this in a throwaway container: it writes to /etc, /boot, /usr/sbin and /usr/local/emhttp"; exit 2; }
SRC=${SRC:-/src}
# the stand-ins need these; without them every check of a running upsd would fail for a reason that is not the code
for c in pgrep pkill setsid flock awk; do
    command -v "$c" >/dev/null || { echo "cannot run here: $c is missing (Debian: apt-get install procps util-linux)"; exit 2; }
done
P=/usr/local/emhttp/plugins/nut-dw
BOOT=/boot/config/plugins/nut-dw
T=/tmp/listen-test; rm -rf $T; mkdir -p $T/bin $T/daemon
# the test writes over these paths: what was there before is saved and put back on exit, the rest is removed, so a
# suite run after this one in the same container does not find this test's rc.nut or stand-ins (pre-posting check 42)
OWN="/usr/sbin/upsd /usr/sbin/upsdrvctl /usr/sbin/upsmon /etc/rc.d/rc.nut /etc/rc.d/rc.nutstats /etc/rc.d/rc.rsyslogd
     /etc/rc.d/rc.6 /etc/rc.d/rc.local_shutdown /usr/local/emhttp/webGui/scripts/notify $P $BOOT /etc/nut
     /var/run/nut-dw-guard /var/run/rc.nut.lock"
SAVE=$(mktemp -d) || exit 2
for p in $OWN; do
    if [ -e "$p" ]; then mkdir -p "$SAVE$(dirname "$p")" && cp -a "$p" "$SAVE$p" || { echo "cannot save $p"; exit 2; }; fi
done
cleanup() {
    pkill -x upsd
    for p in $OWN; do
        rm -rf "${p:?}"
        if [ -e "$SAVE$p" ]; then cp -a "$SAVE$p" "$(dirname "$p")/"; fi
    done
    rm -rf "${SAVE:?}" "${T:?}"
}
trap cleanup EXIT
fake() { mkdir -p "$(dirname "$1")"; cat > "$1"; chmod 755 "$1"; }
getent group nut >/dev/null || groupadd -g 218 nut

# ---- stand-ins -------------------------------------------------------------------------------------------------------
cp "$(command -v sleep)" $T/daemon/upsd          # a running upsd: rc.nut finds it by this program file (UPSD_BIN, set below)
fake /usr/sbin/upsd <<F
#!/bin/bash
S=$T/upsd.listen
case "\$*" in
    "-c stop") pkill -x upsd; rm -f \$S; exit 0 ;;
    "-c reload") pgrep -x upsd >/dev/null && echo reload >> $T/upsd.log; exit 0 ;;   # NUT keeps its sockets on reload
esac
awk '\$1 == "LISTEN" { print \$2 " " (\$3 == "" ? 3493 : \$3); n++ } END { if (!n) { print "127.0.0.1 3493"; print "::1 3493" } }' /etc/nut/upsd.conf > \$S
setsid $T/daemon/upsd 600 >/dev/null 2>&1 < /dev/null &
echo start >> $T/upsd.log
exit 0
F
fake $T/bin/ss <<F
#!/bin/bash
# ss -ltnp: the upsd stand-in's sockets, plus one socket of another program (must never count as upsd's)
echo "State  Recv-Q Send-Q Local Address:Port Peer Address:Port Process"
echo 'LISTEN 0      4096       0.0.0.0:8080      0.0.0.0:*    users:(("otherd",pid=7,fd=3))'
pgrep -x upsd >/dev/null || exit 0
pid=\$(pgrep -x upsd | head -1)
while read -r a p; do
    case "\$a" in *:*) a="[\$a]" ;; esac
    echo "LISTEN 0      16         \$a:\$p      0.0.0.0:*    users:((\"upsd\",pid=\$pid,fd=4))"
done < $T/upsd.listen
F
fake $T/bin/killall <<'F'
#!/bin/bash
sig=""; [ "$1" = "-9" ] && { sig=-9; shift; }
pkill $sig -x "$1"
F
fake $T/bin/mv <<F
#!/bin/bash
# fails to put a new upsd.conf in place while $T/failmv exists (a full or broken file system)
[ -e $T/failmv ] && [ "\${@: -1}" = /etc/nut/upsd.conf ] && { echo "mv: cannot move (test)" >&2; exit 1; }
exec /bin/mv "\$@"
F
fake $T/bin/update_cron <<'F'
#!/bin/bash
exit 0
F
for f in /usr/sbin/upsdrvctl /usr/sbin/upsmon /etc/rc.d/rc.nutstats /etc/rc.d/rc.rsyslogd /usr/local/emhttp/webGui/scripts/notify; do
    fake $f <<'F'
#!/bin/bash
exit 0
F
done
printf '%s\n' '00000000000000000000000000000001 01 80 10 80       lo' > $T/if_inet6.v6
printf '%s\n' 'fe800000000000000000000000000001 02 40 20 80     eth0' > $T/if_inet6.nov6

# ---- an installed plugin with example settings -------------------------------------------------------------------------
# $1 mode, $2 upsd.conf source ("shipped" = this version's default, "old" = LISTEN 0.0.0.0 + 19 empty lines as shipped
# before, or a file), $3 if_inet6 variant (v6|nov6)
install() {
    pkill -x upsd; rm -f $T/upsd.listen $T/upsd.log
    rm -rf "$P" "$BOOT" /etc/nut /var/run/nut-dw-guard /var/run/rc.nut.lock
    mkdir -p /usr/local/emhttp/plugins /etc/rc.d /var/run "$BOOT/ups" /etc/nut /usr/sbin
    cp -a "$SRC/source/nut-dw/usr/local/emhttp/plugins/nut-dw" "$P"
    sed "s|^IF_INET6=.*|IF_INET6=$T/if_inet6.${3:-v6}|; s|^UPSD_BIN=.*|UPSD_BIN=$T/daemon/upsd|" "$SRC/source/nut-dw/etc/rc.d/rc.nut" > /etc/rc.d/rc.nut
    chmod 755 /etc/rc.d/rc.nut
    printf '%s\n' '/sbin/mount -o remount,ro /boot' '# Now halt' > /etc/rc.d/rc.6
    printf '%s\n' '# Get time-out setting' > /etc/rc.d/rc.local_shutdown
    cp "$P"/nut-defaults/* /etc/nut/
    sed -i 's/^password = adminpass$/password = Adm1nOwn/' /etc/nut/upsd.users
    case "$2" in
        shipped) ;;
        old) { echo 'LISTEN 0.0.0.0'; for _ in $(seq 19); do echo; done; } > /etc/nut/upsd.conf ;;
        *) cp "$2" /etc/nut/upsd.conf ;;
    esac
    cp /etc/nut/* "$BOOT/ups/"
    sed -e "s/^MODE=.*/MODE=\"$1\"/" -e "s/^SERVICE=.*/SERVICE=\"enable\"/" \
        -e "s/^MONPASS=.*/MONPASS=\"$(printf %s MonOwn7 | base64)\"/" -e "s/^SLAVEPASS=.*/SLAVEPASS=\"$(printf %s SlvOwn8 | base64)\"/" \
        "$P/default.cfg" > "$BOOT/nut-dw.cfg"
}
cfg() { sed -i "s|^$1=.*|$1=\"$2\"|" "$BOOT/nut-dw.cfg"; }
rc() { PATH=$T/bin:$PATH /etc/rc.d/rc.nut "$@" > $T/rc.out 2>&1; }
# the active LISTEN addresses of upsd.conf, sorted, one line
active() { awk '$1 == "LISTEN" { print $2 }' "${1:-/etc/nut/upsd.conf}" | sort | tr '\n' ' ' | sed 's/ $//'; }
netlisten() { awk '$1 == "LISTEN" && $2 !~ /^127\./ && $2 != "::1" { print }' "${1:-/etc/nut/upsd.conf}" | wc -l; }
# what the upsd stand-in listens on now (addresses), sorted, one line
sockets() { PATH=$T/bin:$PATH ss -ltnp | awk '/"upsd"/ { print $4 }' | sort | tr '\n' ' ' | sed 's/ $//'; }
starts() { grep -c '^start$' $T/upsd.log 2>/dev/null; }
old_expected() { { echo 'LISTEN 0.0.0.0'; for _ in $(seq 19); do echo; done; } > $T/old.expected; }
old_expected

# ================= the shipped default =================
ok '[ "$(netlisten "$SRC/source/nut-dw/usr/local/emhttp/plugins/nut-dw/nut-defaults/upsd.conf")" = 0 ] && [ "$(active "$SRC/source/nut-dw/usr/local/emhttp/plugins/nut-dw/nut-defaults/upsd.conf")" = "127.0.0.1 ::1" ]' \
   "shipped upsd.conf: loopback only (active: $(active "$SRC/source/nut-dw/usr/local/emhttp/plugins/nut-dw/nut-defaults/upsd.conf"))"

# ================= Standalone =================
install standalone shipped v6; rc write_config
ok '[ "$(active)" = "127.0.0.1 ::1" ]' "standalone, new install: upsd.conf listens on 127.0.0.1 and ::1 only (active: $(active))"

install standalone old v6; rc write_config
ok '[ "$(netlisten)" = 0 ] && [ "$(active)" = "127.0.0.1 ::1" ]' "standalone, existing LISTEN 0.0.0.0: rewritten to loopback only (active: $(active))"
ok 'grep -qx "#NUT-DW-STANDALONE# LISTEN 0.0.0.0" /etc/nut/upsd.conf' "standalone: the user's line is kept as a marked comment"
ok 'cmp -s /etc/nut/upsd.conf $BOOT/ups/upsd.conf' "standalone: the flash copy has the same upsd.conf"
ok 'grep -q "upsd listens on this server only" $T/rc.out' "standalone: the change is logged"
cp /etc/nut/upsd.conf $T/first; rc write_config
ok 'cmp -s /etc/nut/upsd.conf $T/first' "standalone: a second write_config changes nothing (no doubled block or marker)"
ok '! grep -q "upsd listens on this server only" $T/rc.out' "standalone: nothing logged when nothing changed"

printf '%s\n' '# own' '  LISTEN 192.0.2.5 3493' 'LISTEN [2001:db8::1]' 'LISTEN 127.0.0.1 3495' 'MAXAGE 15' > $T/mixed.conf
install standalone $T/mixed.conf v6; rc write_config
ok '[ "$(active)" = "127.0.0.1 ::1" ] && grep -qx "MAXAGE 15" /etc/nut/upsd.conf && grep -qx "#NUT-DW-STANDALONE#   LISTEN 192.0.2.5 3493" /etc/nut/upsd.conf' \
   "standalone: every own LISTEN line (indented, IPv6, loopback with another port) is commented, other settings stay (active: $(active))"

install standalone old nov6; rc write_config
ok '[ "$(active)" = "127.0.0.1" ]' "standalone without an IPv6 loopback: no LISTEN ::1 (NUT 2.7.4 would not start) (active: $(active))"

# ================= Netserver =================
install netserver old v6; rc write_config
ok 'cmp -s /etc/nut/upsd.conf $T/old.expected' "control: netserver, existing LISTEN 0.0.0.0: upsd.conf unchanged byte for byte"

install standalone old v6; rc write_config; cfg MODE netserver; rc write_config
ok 'cmp -s /etc/nut/upsd.conf $T/old.expected' "standalone then netserver: the user's LISTEN lines are back exactly, the plugin's block is gone"
ok 'grep -q "apply again" $T/rc.out' "netserver: the restore is logged"

install netserver shipped v6; rc write_config
ok '[ "$(active)" = "0.0.0.0" ]' "control: netserver, new install: listens on 0.0.0.0 as before, no loopback lines on the same port (active: $(active))"

# ================= Slave =================
printf '%s\n' '#NUT-DW-STANDALONE# LISTEN 0.0.0.0' 'LISTEN 127.0.0.1' > $T/slave.conf
install slave $T/slave.conf v6; rc write_config
ok 'cmp -s /etc/nut/upsd.conf $T/slave.conf' "control: slave: upsd.conf untouched byte for byte"

# ================= a running upsd from an earlier upsd.conf =================
printf '%s\n' 'LISTEN 0.0.0.0' 'LISTEN ::1' > $T/stale.conf
install standalone $T/stale.conf v6; PATH=$T/bin:$PATH /usr/sbin/upsd -u root; sleep 0.3
ok '[ "$(sockets)" = "0.0.0.0:3493 [::1]:3493" ]' "control: the upsd stand-in listens on 0.0.0.0 and ::1 (sockets: $(sockets))"
rc start
ok '[ "$(sockets)" = "127.0.0.1:3493 [::1]:3493" ]' "standalone start: an upsd still on 0.0.0.0 is restarted onto loopback (sockets: $(sockets))"
ok '[ "$(starts)" = 2 ]' "standalone start: upsd was started again once ($(starts) starts)"
rc start
ok '[ "$(starts)" = 2 ]' "standalone start: an upsd already on loopback is left running ($(starts) starts)"

install standalone $T/stale.conf v6; PATH=$T/bin:$PATH /usr/sbin/upsd -u root; sleep 0.3; rc reload
ok '[ "$(sockets)" = "127.0.0.1:3493 [::1]:3493" ]' "standalone reload: upsd restarted instead of reloaded (sockets: $(sockets))"

install netserver $T/stale.conf v6; PATH=$T/bin:$PATH /usr/sbin/upsd -u root; sleep 0.3; rc start
ok '[ "$(sockets)" = "0.0.0.0:3493 [::1]:3493" ] && [ "$(starts)" = 1 ]' "control: netserver start leaves a running upsd alone (sockets: $(sockets), $(starts) start)"

# ================= with the network guard =================
install standalone old v6; sed -i 's/^password = Adm1nOwn$/password = adminpass/' /etc/nut/upsd.users; rc write_config
ok '[ "$(netlisten)" = 0 ]' "guard on, standalone: no active network LISTEN (active: $(active))"
sed -i 's/^password = adminpass$/password = NewAdm9/' /etc/nut/upsd.users; rc write_config
ok '[ "$(netlisten)" = 0 ] && [ "$(active)" = "127.0.0.1 ::1" ]' "guard lifted, standalone: the line the guard restores is commented in the same run (active: $(active))"
cfg MODE netserver; rc write_config
ok '[ "$(active)" = "0.0.0.0" ]' "guard lifted, then netserver: LISTEN 0.0.0.0 applies again (active: $(active))"

install standalone old v6; sed -i 's/^password = Adm1nOwn$/password = adminpass/' /etc/nut/upsd.users; rc write_config; cfg MODE netserver; rc write_config
ok '[ "$(netlisten)" = 0 ] && grep -qx "#NUT-DW-GUARD# LISTEN 0.0.0.0" /etc/nut/upsd.conf' \
   "guard on, standalone then netserver: the LISTEN line put back stays behind the guard (active: $(active))"

# upsd.conf as 2026.12.11b left it with the guard on; then the passwords are changed and the plugin updated
printf '%s\n' '#NUT-DW-GUARD# LISTEN 0.0.0.0' '#NUT-DW-GUARD# MAXAGE 30' 'MAXAGE 15' > $T/guarded.conf
install standalone $T/guarded.conf v6; echo "guard admin" > /var/run/nut-dw-guard; rc write_config
ok '[ "$(active)" = "127.0.0.1 ::1" ] && grep -qx "#NUT-DW-STANDALONE# LISTEN 0.0.0.0" /etc/nut/upsd.conf && ! grep -q "^#NUT-DW-GUARD# LISTEN" /etc/nut/upsd.conf' \
   "guard lifted on update, standalone: the line the guard had commented out is taken over, not put back (active: $(active))"
ok 'grep -qx "MAXAGE 30" /etc/nut/upsd.conf && ! grep -q "#NUT-DW-STANDALONE# MAXAGE" /etc/nut/upsd.conf' "standalone: a guard-marked line that is no LISTEN line is not taken over (the guard puts it back)"
cfg MODE netserver; rc write_config
ok '[ "$(active)" = "0.0.0.0" ] && grep -qx "MAXAGE 15" /etc/nut/upsd.conf' "then netserver: LISTEN 0.0.0.0 applies again (active: $(active))"

# ================= a step that fails =================
install standalone old v6; mkdir /etc/nut/upsd.conf.tmp; rc write_config
ok 'cmp -s /etc/nut/upsd.conf $T/old.expected && grep -q "ERROR: upsd.conf could not be rewritten" $T/rc.out && ! grep -q "upsd listens on this server only" $T/rc.out' \
   "standalone, upsd.conf cannot be rewritten: unchanged, an error, no success line"
rmdir /etc/nut/upsd.conf.tmp

install standalone old v6; chown root:nut /etc/nut/upsd.conf; chmod 640 /etc/nut/upsd.conf; touch $T/failmv; rc write_config; rm -f $T/failmv
ok 'cmp -s /etc/nut/upsd.conf $T/old.expected && grep -q "ERROR: upsd.conf could not be written" $T/rc.out && ! grep -q "upsd listens on this server only" $T/rc.out && [ ! -e /etc/nut/upsd.conf.tmp ]' \
   "standalone, the new upsd.conf cannot be put in place: the old one is whole, an error, no success line, no temporary file"
rc write_config
ok '[ "$(active)" = "127.0.0.1 ::1" ] && [ "$(stat -c "%a %U:%G" /etc/nut/upsd.conf)" = "640 root:nut" ]' \
   "then the same rewrite works and keeps owner and mode ($(stat -c "%a %U:%G" /etc/nut/upsd.conf))"

# ================= this server's own upsmon over a network address =================
install standalone old v6; cfg IPADDR 192.0.2.10; rc write_config
ok '[ "$(active)" = "0.0.0.0" ] && grep -q "WARNING: NUT Mode is Standalone, but upsmon.conf" $T/rc.out' \
   "standalone, GUI address 192.0.2.10: LISTEN lines kept so this server stays protected, with a warning (active: $(active))"

install standalone old v6; rc write_config; cfg MANUAL enable; printf '%s\n' 'MONITOR ups@192.0.2.10 1 monuser pw master' 'SHUTDOWNCMD "/sbin/poweroff"' > /etc/nut/upsmon.conf; rc write_config
ok 'cmp -s /etc/nut/upsd.conf $T/old.expected' "manual mode monitoring over the network: the earlier standalone rewrite is undone"

install standalone old v6; cfg MANUAL enable; rc write_config
ok '[ "$(active)" = "127.0.0.1 ::1" ]' "manual mode monitoring 127.0.0.1, standalone: loopback only (active: $(active))"

# ================= reading ss =================
sed -n '/^# --- listen addresses by NUT Mode/,/^# ------------------------------------------------------------------------------------------------------------------/p' \
    "$SRC/source/nut-dw/etc/rc.d/rc.nut" > $T/listen.sh
cat > $T/ss.sample <<'F'
State  Recv-Q Send-Q Local Address:Port Peer Address:Port Process
LISTEN 0 16 127.0.0.1%lo:3493 0.0.0.0:* users:(("upsd",pid=1,fd=4))
LISTEN 0 16 [::1]:3493 [::]:* users:(("upsd",pid=1,fd=5))
LISTEN 0 16 [::1%lo]:3496 [::]:* users:(("upsd",pid=1,fd=11))
LISTEN 0 16 [::ffff:127.0.0.1]:3493 [::]:* users:(("upsd",pid=1,fd=6))
LISTEN 0 16 0.0.0.0:3493 0.0.0.0:* users:(("upsd",pid=1,fd=7))
LISTEN 0 16 *:3494 *:* users:(("upsd",pid=1,fd=8))
LISTEN 0 16 [::]:3495 [::]:* users:(("upsd",pid=1,fd=9))
LISTEN 0 16 192.0.2.5:3493 0.0.0.0:* users:(("upsd",pid=1,fd=10))
LISTEN 0 16 0.0.0.0:3493 0.0.0.0:* users:(("upsdx",pid=2,fd=3))
LISTEN 0 4096 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=3,fd=3))
F
got=$(bash -c ". $T/listen.sh; ss() { cat $T/ss.sample; }; upsd_network_listeners" | tr '\n' ' ')
ok '[ "$got" = "0.0.0.0 * :: 192.0.2.5 " ]' "ss: only upsd's own non-loopback sockets count (got: $got)"
got=$(bash -c ". $T/listen.sh; PATH=/nonexistent; upsd_network_listeners; echo rc=\$?" 2>&1)
ok '[ "$got" = "rc=2" ]' "ss missing: reported as unknown, not as 'no listener' (got: $got)"

# write_config sets 640 root:nut on /etc/nut afterwards; manage_listen alone must not leave a moment in which upsd.conf
# (which can hold a CERTIDENT password) is a new 644 root:root file
sed -n '/^# --- network guard/,/^# --- listen addresses by NUT Mode/p' "$SRC/source/nut-dw/etc/rc.d/rc.nut" | sed '$d' > $T/guard.sh
install standalone old v6; chown root:nut /etc/nut/upsd.conf; chmod 640 /etc/nut/upsd.conf
got=$(bash -c "umask 022; . $T/guard.sh; . $T/listen.sh; IF_INET6=$T/if_inet6.v6; MODE=standalone; manage_listen >/dev/null; stat -c '%a %U:%G' /etc/nut/upsd.conf; awk '\$1 == \"LISTEN\" { print \$2 }' /etc/nut/upsd.conf | tr '\n' ' '")
ok '[ "$got" = "640 root:nut
127.0.0.1 ::1 " ]' "manage_listen alone keeps owner and mode of upsd.conf (got: $(tr '\n' ' ' <<<"$got"))"

exit $fail
