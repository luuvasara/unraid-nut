#!/bin/bash
# tests/container-test.sh - runs INSIDE a throwaway PRIVILEGED container without network (it builds its own):
#   docker run --rm --privileged --network none -v "$PWD:/src:ro" <image with iproute2, iptables, procps, php> \
#       bash /src/tests/container-test.sh [NUT package file in packages/]
# "Allow Docker Containers to Read the UPS" against the REAL upsd, upsc, upscmd and upsrw of a NUT package of this
# repo, the real Linux network stack and real iptables. The container's own network namespace is "this server":
#   lanbr   10.77.0.1/24  the LAN side, with a LAN machine in netns "lan" (10.77.0.2)
#   docker0 172.17.0.1/16 the Docker bridge, made later (Docker starts after NUT), with a container in netns "ctr"
# The real rc.nut runs start, reload, restart and the docker_started event; the Unraid helpers (notify, rc.6, syslog,
# cron) are stand-ins, and so is upsmon (a real upsmon would run SHUTDOWNCMD on FSD). Checks marked "control" show
# that the probe can see what the check says is absent.
# shellcheck disable=SC2034 # pid1..pid4 are read inside the ok strings (eval)
set -u
fail=0
ok() { if eval "$1"; then echo "ok   $2"; else echo "FAIL $2 [last waited answer: $(cat "$T/last" 2>/dev/null); upsd sockets: $(socks)]"; fail=1; fi; }
info() { echo "     $*"; }
[ -f /.dockerenv ] || { echo "run this in a throwaway privileged container: it changes /etc, /usr, network and firewall"; exit 2; }
SRC=${SRC:-/src}
PKG=${1:-nut-2.8.5.1711_g1c4ab78c6-x86_64-3_andrebrait.txz}
for c in ip iptables ss pgrep pkill setsid flock awk xz php timeout; do
    command -v "$c" >/dev/null || { echo "cannot run here: $c is missing"; exit 2; }
done
ip netns add nut-probe-check 2>/dev/null && ip netns del nut-probe-check || { echo "cannot run here: no network namespaces (needs --privileged)"; exit 2; }
# IPTABLES=legacy: the iptables backend Unraid uses (1.8.x legacy); default: what the image has (nf_tables on Debian)
if [ "${IPTABLES:-}" = legacy ]; then
    update-alternatives --set iptables /usr/sbin/iptables-legacy >/dev/null || { echo "cannot run here: no iptables-legacy"; exit 2; }
fi
iptables -S INPUT >/dev/null 2>&1 || { echo "cannot run here: iptables does not work (needs --privileged)"; exit 2; }
echo "== $(iptables -V)"

P=/usr/local/emhttp/plugins/nut-dw
BOOT=/boot/config/plugins/nut-dw
T=/tmp/container-test; rm -rf $T; mkdir -p $T/bin

# ---- NUT from the package, plugin files, stand-ins ---------------------------------------------------------------
tar -xJf "$SRC/packages/$PKG" -C / 2>$T/tar.err || { echo "cannot extract $PKG"; cat $T/tar.err; exit 2; }
getent group nut >/dev/null || groupadd -g 218 nut
getent passwd nut >/dev/null || useradd -u 218 -g nut -s /bin/false nut 2>/dev/null
# the package's libraries are in /usr/lib64 (Slackware); this image's loader does not look there by itself
for d in /usr/lib64 /lib64; do [ -d "$d" ] && echo "$d"; done > /etc/ld.so.conf.d/nut-test.conf && ldconfig
missing=$(ldd /usr/sbin/upsd /usr/bin/upsc /usr/bin/upscmd /usr/bin/upsrw /usr/sbin/upsdrvctl 2>&1 | grep 'not found')
[ -z "$missing" ] || { echo "cannot run here: libraries missing: $missing"; exit 2; }
echo "== $PKG: $(/usr/sbin/upsd -V 2>&1 | head -1)"
fake() { mkdir -p "$(dirname "$1")"; cat > "$1"; chmod 755 "$1"; }
for f in /etc/rc.d/rc.nutstats /etc/rc.d/rc.rsyslogd /usr/local/emhttp/webGui/scripts/notify $T/bin/update_cron /usr/sbin/upsmon; do
    fake $f <<'F'
#!/bin/bash
exit 0
F
done
fake /usr/bin/logger <<F
#!/bin/bash
cat >> $T/syslog
F
mkdir -p /usr/local/emhttp/plugins /etc/rc.d /var/run "$BOOT/ups" /etc/nut /var/state/ups /var/run/nut
cp -a "$SRC/source/nut-dw/usr/local/emhttp/plugins/nut-dw" "$P"
cp "$SRC/source/nut-dw/etc/rc.d/rc.nut" /etc/rc.d/rc.nut; chmod 755 /etc/rc.d/rc.nut
printf '%s\n' '/sbin/mount -o remount,ro /boot' '# Now halt' > /etc/rc.d/rc.6
printf '%s\n' '# Get time-out setting' > /etc/rc.d/rc.local_shutdown
cp "$P"/nut-defaults/* /etc/nut/
ADMINPW=Adm1nOwn9
sed -i "s/^password = adminpass\$/password = $ADMINPW/" /etc/nut/upsd.users
# a dummy UPS (MANUAL = onlyups: the plugin leaves ups.conf alone and writes the rest)
printf '[ups]\ndriver = dummy-ups\nport = dummy.dev\n' > /etc/nut/ups.conf
printf 'ups.status: OL\nbattery.charge: 100\ndevice.mfr: Test\n' > /etc/nut/dummy.dev
cp /etc/nut/* "$BOOT/ups/"
MONPW=MonOwn7x; SLVPW=SlvOwn8x
sed -e 's/^SERVICE=.*/SERVICE="enable"/' -e 's/^MANUAL=.*/MANUAL="onlyups"/' -e 's/^MODE=.*/MODE="standalone"/' \
    -e "s/^MONPASS=.*/MONPASS=\"$(printf %s $MONPW | base64)\"/" -e "s/^SLAVEPASS=.*/SLAVEPASS=\"$(printf %s $SLVPW | base64)\"/" \
    "$P/default.cfg" > "$BOOT/nut-dw.cfg"
GUARD_MARK_T="#NUT-DW-GUARD# "   # the network guard's comment marker in upsd.conf (rc.nut GUARD_MARK)
cfg() { sed -i "s|^$1=.*|$1=\"$2\"|" "$BOOT/nut-dw.cfg"; }
rc() { local r; PATH=$T/bin:$PATH /etc/rc.d/rc.nut "$@" > $T/rc.out 2>&1; r=$?; [ $r = 0 ] || { echo "     rc.nut $* rc=$r, last lines:"; tail -5 $T/rc.out | sed 's/^/     | /'; }; return $r; }

# ---- network -------------------------------------------------------------------------------------------------------
ip link set lo up
ip link add lanbr type bridge && ip addr add 10.77.0.1/24 dev lanbr && ip link set lanbr up
ip netns add lan && ip link add vlan0 type veth peer name vlan1 && ip link set vlan1 netns lan && ip link set vlan0 master lanbr up
ip -n lan addr add 10.77.0.2/24 dev vlan1 && ip -n lan link set vlan1 up && ip -n lan link set lo up
ip netns add ctr && ip link add vctr0 type veth peer name vctr1 && ip link set vctr1 netns ctr && ip -n ctr link set lo up
# Docker starts: docker0 with address $1 (CIDR); the container gets .2 of that subnet
docker_up() {
    ip link add docker0 type bridge && ip addr add "$1" dev docker0 && ip link set docker0 up && ip link set vctr0 master docker0 up
    ip -n ctr addr flush dev vctr1; ip -n ctr addr add "${1%.*/*}.2/${1#*/}" dev vctr1; ip -n ctr link set vctr1 up
    ip -n ctr route replace default via "${1%/*}"
}
docker_down() { ip link del docker0; }
# a LAN machine that routes the Docker subnet through this server (a manual route; Linux answers for any own address)
lan_route() { ip -n lan route replace "$1" via 10.77.0.1; }
# reads ups.status from $2 in netns $1 (empty $1 = this server); prints it, or the error
upsc_in() { if [ -n "$1" ]; then ip netns exec "$1" timeout 6 upsc "ups@$2" ups.status 2>&1; else timeout 6 upsc "ups@$2" ups.status 2>&1; fi; }
reach() { [ "$(upsc_in "$1" "$2")" = "OL" ]; }
# positive checks: the driver may still be reconnecting to a just restarted upsd (seconds); last answer in $T/last
reach_wait() { local i; for i in $(seq 15); do upsc_in "$1" "$2" > $T/last; [ "$(cat $T/last)" = OL ] && return 0; sleep 1; done; return 1; }
# a plain TCP connect from netns $1 to $2:$3
tcp() { ip netns exec "$1" timeout 4 bash -c "exec 3<>/dev/tcp/$2/$3" 2>/dev/null; }
# the NUT protocol by hand from netns $1 to $2: lines of $3 in, the answers out
proto() { ip netns exec "$1" timeout 6 bash -c 'exec 3<>/dev/tcp/'"$2"'/3493 2>/dev/null || { echo "no connection"; exit 1; }; printf "%b" "$0" >&3; n=$(printf "%b" "$0" | wc -l); for i in $(seq $n); do read -r -t 4 l <&3 && echo "$l"; done' "$3"; }
socks() { ss -ltnp | awk '/"upsd"/ { print $4 }' | sort | tr '\n' ' ' | sed 's/ $//'; }
upsd_pid() { pgrep -x upsd | head -1; }
rule() { iptables -S INPUT | grep -c -- '--comment nut-dw-containers'; }
cpass() { awk '/^# NUT-DW-CONTAINERS: / { b = 1; next } b && /^password = / { v = $3; gsub(/"/, "", v); print v; exit }' /etc/nut/upsd.users; }
# a listener of another program on the bridge, for the controls: the probes can reach the address at all
ctl_listen() { php -r '$s = stream_socket_server("tcp://'"$1"':3494"); while ($c = @stream_socket_accept($s, -1)) { fclose($c); }' >/dev/null 2>&1 & echo $! > $T/ctl.pid; sleep 1; }
ctl_stop() { kill "$(cat $T/ctl.pid)" 2>/dev/null; }
event() {
    "$P/event/docker_started" docker_started; echo "     event rc=$?"
    # the event runs rc.nut in the background: wait for it (lock released, nothing of it running)
    for _ in $(seq 40); do sleep 1; pgrep -f 'rc.nut container_listen' >/dev/null || break; done
    sleep 1
}

echo "---- A. setting off (default), NUT starts before Docker"
rc start; info "start rc=$?: $(grep -iE 'docker|container|listen' $T/rc.out | tr '\n' ' ')"
ok 'reach_wait "" 127.0.0.1' "control: upsd answers on 127.0.0.1 (real upsd + dummy UPS)"
ok '! reach lan 10.77.0.1' "the LAN machine cannot read the UPS at 10.77.0.1 ($(upsc_in lan 10.77.0.1))"
docker_up 172.17.0.1/16
event
ok '! reach ctr 172.17.0.1' "setting off: the container cannot read the UPS at 172.17.0.1 ($(upsc_in ctr 172.17.0.1))"
lan_route 172.17.0.0/16
ok '! reach lan 172.17.0.1' "setting off: the LAN machine with a route cannot read it at 172.17.0.1 either"
ctl_listen 172.17.0.1
ok 'tcp ctr 172.17.0.1 3494' "control: the container reaches another program on 172.17.0.1:3494 (the probe path works)"
ok 'tcp lan 172.17.0.1 3494' "control: the LAN machine with a route reaches it too (why the firewall rule exists)"
ctl_stop
ok '! grep -q "^\[container\]" /etc/nut/upsd.users && [ "$(rule)" = 0 ] && [ ! -e /var/run/nut-dw-containers ]' "setting off: no container account, no firewall rule, no state file"
ok '[ "$(socks)" = "127.0.0.1:3493 [::1]:3493" ] || [ "$(socks)" = "127.0.0.1:3493" ]' "setting off: upsd listens on loopback only ($(socks))"

echo "---- B. setting on; NUT (re)starts while Docker is down, as at boot"
docker_down
cfg CONTAINERS enable
rc restart; info "restart rc=$?: $(grep -iE 'docker|container' $T/rc.out | tr '\n' ' ')"
ok 'grep -q "has no IPv4 address yet" $T/rc.out' "without docker0 the start says upsd listens once Docker starts"
ok '! grep -Eq "^LISTEN 172\." /etc/nut/upsd.conf' "without docker0 no bridge LISTEN line is written"
ok '[ "$(socks)" = "127.0.0.1:3493 [::1]:3493" ] || [ "$(socks)" = "127.0.0.1:3493" ]' "upsd started and listens on loopback only ($(socks))"
PW=$(cpass)
ok '[ ${#PW} = 24 ] && grep -qx "\[container\]" /etc/nut/upsd.users' "the container account exists with a 24-character password"
ok '! awk "/^\[container\]/{b=1;next} /^\[/{b=0} b && /actions|instcmds|upsmon/" /etc/nut/upsd.users | grep -q .' "the container account has no actions, instcmds or upsmon line"
ok 'cmp -s /etc/nut/upsd.users $BOOT/ups/upsd.users' "upsd.users with the account is on the flash copy"
pid1=$(upsd_pid)
docker_up 172.17.0.1/16
event
info "event log: $(grep -iE 'docker|container|restart' $T/syslog | tail -4 | tr '\n' ' ')"
ok '[ "$(cat /var/run/nut-dw-containers 2>/dev/null)" = 172.17.0.1 ]' "after docker_started the state file says 172.17.0.1"
ok 'grep -qx "LISTEN 172.17.0.1" /etc/nut/upsd.conf && cmp -s /etc/nut/upsd.conf $BOOT/ups/upsd.conf' "upsd.conf (and its flash copy) lists LISTEN 172.17.0.1"
ok '[ "$(rule)" = 1 ]' "one firewall rule: $(iptables -S INPUT | grep nut-dw)"
ok 'socks | grep -q "172.17.0.1:3493" && [ "$(upsd_pid)" != "$pid1" ]' "upsd was restarted once and listens on 172.17.0.1 ($(socks))"
ok 'reach_wait ctr 172.17.0.1' "setting on: the container reads the UPS at 172.17.0.1"
ok '! reach lan 10.77.0.1' "setting on: the LAN machine cannot read it at 10.77.0.1 ($(upsc_in lan 10.77.0.1))"
ok '! tcp lan 172.17.0.1 3493' "setting on: the LAN machine with a route cannot even connect to 172.17.0.1:3493"
# shellcheck disable=SC2046 # the rule as iptables -S prints it: plain words
iptables -D INPUT $(iptables -S INPUT | grep -- '--comment nut-dw-containers' | sed 's/^-A INPUT //')
ok 'reach_wait lan 172.17.0.1' "control: with the rule deleted by hand the routed LAN machine reads the UPS (the rule is what stops it)"
pid2=$(upsd_pid)
rc reload; info "reload rc=$?"
ok '[ "$(rule)" = 1 ] && ! tcp lan 172.17.0.1 3493' "reload puts the rule back"
ok '[ "$(upsd_pid)" = "$pid2" ]' "reload with nothing changed does not restart upsd"
ok '[ "$(cpass)" = "$PW" ]' "the password stays the same across reload"
out=$(proto ctr 172.17.0.1 "USERNAME container\nPASSWORD $PW\nLOGIN ups\nFSD ups\n" | tr '\n' '|')
ok '[ "$out" = "OK|OK|ERR ACCESS-DENIED|ERR ACCESS-DENIED|" ]' "container account: password accepted, LOGIN and FSD refused ($out)"
out=$(proto ctr 172.17.0.1 "USERNAME monuser\nPASSWORD $MONPW\nLOGIN ups\nLOGOUT\n" | tr '\n' '|')
ok '[ "${out%%|OK Goodbye*}" = "OK|OK|OK" ]' "control: the monitor account may LOGIN over the same path ($out)"
# upsd answers CMD-NOT-SUPPORTED before it checks the account, and dummy-ups has no instant commands, so INSTCMD
# cannot show the refusal here; the account has no instcmds line (checked above), and SET VAR below shows the ACL at work
info "instant commands of the dummy UPS: '$(ip netns exec ctr timeout 6 upscmd -l ups@172.17.0.1 2>&1 | sed -n '3,$p' | tr '\n' ' ')' (none: INSTCMD access not measurable with dummy-ups)"
out=$(ip netns exec ctr timeout 6 upsrw -s device.mfr=X -u container -p "$PW" ups@172.17.0.1 2>&1)
ok 'grep -qE "ACCESS-DENIED|Access denied" <<<"$out"' "container account: upsrw (SET VAR) is refused ($out)"
out=$(ip netns exec ctr timeout 6 upsrw -s device.mfr=X -u admin -p "$ADMINPW" ups@172.17.0.1 2>&1)
ok 'grep -q "^OK" <<<"$out"' "control: admin SET VAR over the same path is accepted ($(head -1 <<<"$out"))"

echo "---- C. Docker restarts (same subnet), then with another subnet"
pid3=$(upsd_pid)
docker_down; docker_up 172.17.0.1/16
ok 'reach_wait ctr 172.17.0.1' "measured: after docker0 is deleted and made again, the running upsd still answers on 172.17.0.1"
event
ok '[ "$(upsd_pid)" = "$pid3" ]' "docker_started with the same address does not restart upsd"
docker_down; docker_up 172.18.0.1/16; lan_route 172.18.0.0/16
event
info "event log: $(grep -iE 'docker|restart' $T/syslog | tail -2 | tr '\n' ' ')"
ok '[ "$(cat /var/run/nut-dw-containers)" = 172.18.0.1 ] && socks | grep -q "172.18.0.1:3493" && ! socks | grep -q 172.17.0.1' "another subnet: upsd moves to 172.18.0.1 ($(socks))"
ok 'reach_wait ctr 172.18.0.1 && ! tcp lan 172.18.0.1 3493' "another subnet: the container reads it, the routed LAN machine cannot connect"
ok '[ "$(rule)" = 1 ] && iptables -S INPUT | grep nut-dw | grep -q 172.18.0.1' "another subnet: one rule, for the new address"
docker_down; docker_up 172.17.0.1/16; lan_route 172.17.0.0/16; event

echo "---- D. network guard (a published default password) keeps containers out too"
sed -i "s/^password = $ADMINPW\$/password = adminpass/" /etc/nut/upsd.users
rc reload; info "reload rc=$?: $(grep -iE 'guard|container|docker|default' $T/rc.out | tr '\n' ' ')"
ok '! reach ctr 172.17.0.1 && ! socks | grep -q 172.17' "guard on: upsd is off the bridge ($(socks))"
ok '[ "$(rule)" = 0 ] && [ ! -e /var/run/nut-dw-containers ]' "guard on: no rule, no state file"
sed -i "s/^#NUT-DW-GUARD# //" /etc/nut/upsd.conf
sed -i "s/^password = adminpass\$/password = $ADMINPW/" /etc/nut/upsd.users
rc reload; info "reload rc=$?"
ok 'reach_wait ctr 172.17.0.1 && [ "$(rule)" = 1 ]' "guard off again: the container reads the UPS"
ok '[ "$(grep -c "^# NUT-DW-CONTAINERS" /etc/nut/upsd.conf)" = 1 ] && [ "$(grep -c "^# NUT-DW-CONTAINERS" /etc/nut/upsd.users)" = 1 ]' "one container block in each file after all of this"

echo "---- E. setting off again"
cfg CONTAINERS disable
rc reload; info "reload rc=$?: $(grep -iE 'container|docker|restart' $T/rc.out | tr '\n' ' ')"
ok '! reach ctr 172.17.0.1 && ! socks | grep -q 172.17' "off: upsd left the bridge ($(socks))"
ok '! grep -q "NUT-DW-CONTAINERS" /etc/nut/upsd.users /etc/nut/upsd.conf && [ "$(rule)" = 0 ] && [ ! -e /var/run/nut-dw-containers ]' "off: account, LISTEN block, rule and state file are gone"
ok 'reach_wait "" 127.0.0.1' "off: this server still reads its UPS"
ok '! reach lan 10.77.0.1 && ! tcp lan 172.17.0.1 3493' "off: nothing reachable from the LAN"

echo "---- F. Netserver with LISTEN 0.0.0.0 of the user: no extra line, no restart loop"
cfg MODE netserver; cfg CONTAINERS enable
rc reload; info "reload rc=$?"
ok 'grep -qx "LISTEN 0.0.0.0" /etc/nut/upsd.conf && ! grep -qx "LISTEN 172.17.0.1" /etc/nut/upsd.conf' "0.0.0.0 covers the bridge: no container LISTEN line"
ok 'reach_wait ctr 172.17.0.1' "the container reads the UPS through 0.0.0.0"
pid4=$(upsd_pid); rc reload
ok '[ "$(upsd_pid)" = "$pid4" ]' "a second reload does not restart upsd"

echo "---- F2. Netserver with LISTEN 0.0.0.0 on another port: it does not cover the bridge (CodeRabbit 2026-12-13)"
for f in /etc/nut/upsd.conf $BOOT/ups/upsd.conf; do sed -i 's/^LISTEN 0.0.0.0$/LISTEN 0.0.0.0 3495/' "$f"; done
rc restart; info "restart rc=$?"
ok 'grep -qx "LISTEN 0.0.0.0 3495" /etc/nut/upsd.conf && grep -qx "LISTEN 172.17.0.1" /etc/nut/upsd.conf' "0.0.0.0 on port 3495: the bridge line is added"
ok 'reach_wait ctr 172.17.0.1' "the container reads the UPS at 172.17.0.1, port 3493"
ok '[ "$(rule)" = 1 ] && [ "$(cat /var/run/nut-dw-containers 2>&1)" = 172.17.0.1 ]' "rule and state file for the bridge address"

echo "---- F4. Netserver, LISTEN 0.0.0.0 commented out by the network guard, passwords no longer default (CodeRabbit 2026-12-13)"
for f in /etc/nut/upsd.conf $BOOT/ups/upsd.conf; do sed -i "s/^LISTEN 0.0.0.0 3495$/${GUARD_MARK_T}LISTEN 0.0.0.0/" "$f"; done
ok 'grep -qx "${GUARD_MARK_T}LISTEN 0.0.0.0" /etc/nut/upsd.conf' "control: upsd.conf has the guard-commented 0.0.0.0 line"
rc restart; info "restart rc=$?: $(grep -iE 'WARNING|bridge|guard|password' $T/rc.out | tr '\n' ' ')"
ok 'grep -qx "LISTEN 0.0.0.0" /etc/nut/upsd.conf && ! grep -qx "LISTEN 172.17.0.1" /etc/nut/upsd.conf' "the guard puts 0.0.0.0 back and no bridge line is added next to it"
ok '! grep -q "starting it without" $T/rc.out && reach_wait ctr 172.17.0.1' "upsd starts normally and the container reads the UPS through 0.0.0.0"
ok '[ "$(rule)" = 1 ]' "the firewall rule stays"

echo "---- F5. Netserver, LISTEN 0.0.0.0 with an inline comment instead of a port (CodeRabbit 2026-12-13)"
for f in /etc/nut/upsd.conf $BOOT/ups/upsd.conf; do sed -i 's/^LISTEN 0.0.0.0$/LISTEN 0.0.0.0 # clients/' "$f"; done
rc restart; info "restart rc=$?"
ok 'grep -qx "LISTEN 0.0.0.0 # clients" /etc/nut/upsd.conf && ! grep -qx "LISTEN 172.17.0.1" /etc/nut/upsd.conf' "the commented 0.0.0.0 line covers the bridge: no bridge line"
ok '! grep -q "starting it without" $T/rc.out && socks | grep -q "0.0.0.0:3493" && reach_wait ctr 172.17.0.1' "upsd starts normally on 0.0.0.0:3493 and the container reads the UPS"
ok '[ "$(rule)" = 1 ]' "the firewall rule stays"
cfg MODE standalone; cfg CONTAINERS disable; rc reload

echo "---- F3. setting switched off with write_config alone (upsd not restarted), then reload (CodeRabbit 2026-12-13)"
cfg CONTAINERS enable; rc reload
ok 'socks | grep -q "172.17.0.1:3493" && [ "$(rule)" = 1 ]' "control: upsd listens on the bridge, with its rule"
cfg CONTAINERS disable; rc write_config; info "write_config: $(grep -iE 'bridge|firewall' $T/rc.out | tr '\n' ' ')"
ok 'socks | grep -q "172.17.0.1:3493" && [ "$(rule)" = 1 ] && [ -e /var/run/nut-dw-containers ]' "write_config alone: upsd still listens on the bridge, so its rule and state file stay"
ok '! tcp lan 172.17.0.1 3493' "the routed LAN machine still cannot connect"
printf '#!/bin/sh\nexit 1\n' > $T/bin/ss; chmod 755 $T/bin/ss
rc write_config
ok '[ "$(rule)" = 1 ] && [ -e /var/run/nut-dw-containers ]' "write_config while the sockets cannot be read (ss fails): rule and state file stay"
rm -f $T/bin/ss
rc reload
ok '! socks | grep -q 172.17 && [ "$(rule)" = 0 ] && [ ! -e /var/run/nut-dw-containers ]' "reload: upsd left the bridge, then the rule and the state file went"

echo "---- G. measured: upsd told to listen on an address this server does not have"
pkill -x upsd; sleep 1
printf 'LISTEN 127.0.0.1\nLISTEN 10.99.99.99\n' > $T/absent.conf; cp /etc/nut/upsd.conf $T/keep.conf; cp $T/absent.conf /etc/nut/upsd.conf
/usr/sbin/upsd -u root > $T/absent.out 2>&1; r=$?; sleep 1
info "upsd start rc=$r, sockets: $(socks); log: $(grep -iE 'listen|fatal|interface' $T/absent.out | tr '\n' ' ')"
pkill -x upsd; cp $T/keep.conf /etc/nut/upsd.conf

echo "---- H. the Docker bridge goes away between writing upsd.conf and starting upsd"
cfg CONTAINERS enable
rc stop
mkdir -p $T/real && cp /usr/sbin/upsd $T/real/upsd
fake /usr/sbin/upsd <<F
#!/bin/bash
# the first start after $T/drop-bridge appears: docker0 disappears just before the real upsd starts. The real one goes
# back to its path first, because rc.nut knows a running upsd by its program file.
if [ "\$*" = "-u root" ] && [ -e $T/drop-bridge ]; then rm -f $T/drop-bridge; ip link del docker0; fi
cp -p $T/real/upsd /usr/sbin/upsd.real && mv -f /usr/sbin/upsd.real /usr/sbin/upsd
exec /usr/sbin/upsd "\$@"
F
touch $T/drop-bridge
rc start; r=$?; info "start rc=$r: $(grep -iE 'WARNING|docker|bridge' $T/rc.out | tr '\n' ' ')"
ok '[ $r = 0 ] && grep -q "starting it without" $T/rc.out' "the start says it starts upsd without the bridge address"
ok 'reach_wait "" 127.0.0.1' "upsd runs and this server reads its UPS"
ok '! grep -qx "LISTEN 172.17.0.1" /etc/nut/upsd.conf && [ ! -e /var/run/nut-dw-containers ] && [ "$(rule)" = 0 ]' "no bridge line, no state file, no rule left behind"
cmp $T/real/upsd /usr/sbin/upsd || exit 2   # the stand-in is gone
docker_up 172.17.0.1/16; event
ok 'reach_wait ctr 172.17.0.1' "the next docker_started event brings the container back"

pkill -x upsd; /usr/sbin/upsdrvctl stop >/dev/null 2>&1
echo "== $PKG fail=$fail"
exit $fail
