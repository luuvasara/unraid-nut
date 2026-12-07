#!/bin/bash
# tests/guard-test.sh - the network guard of rc.nut on example files, on a workstation. Exits non-zero on a failure.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
RC=$HERE/../source/nut-dw/etc/rc.d/rc.nut
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
# the guard functions only, with /etc/nut and the flag redirected into the temp dir
sed -n '/^# --- network guard/,/^# ------------------------------------------------------------------------------------------------------------------/p' "$RC" \
  | sed -e "s|/etc/nut/|$T/|g" -e "s|/var/run/nut-dw-guard|$T/guard|" > "$T/guard.sh"
set_line() { awk -v n="$1" -v t="$3" 'NR == n { print t; next } 1' "$2" > "$2.tmp" && cat "$2.tmp" > "$2"; rm -f "$2.tmp"; }
# shellcheck disable=SC1091
. "$T/guard.sh"
guard_notify() { echo "notify: $1" >> "$T/notified"; }

users() { printf '[admin]\npassword = %s\nactions = set\n[monuser]\npassword = "%s"\nupsmon master\n[slaveuser]\npassword = %s\nupsmon slave\n' "$1" "$2" "$3" > "$T/upsd.users"; }
conf() { printf '# comment\nLISTEN 0.0.0.0\nLISTEN 127.0.0.1 3493\nLISTEN ::1\nLISTEN [2001:db8::1]\nMAXAGE 15\n' > "$T/upsd.conf"; }
mon() { printf 'MONITOR ups@%s 1 monuser pw master\nSHUTDOWNCMD "/sbin/poweroff"\n' "$1" > "$T/upsmon.conf"; }

# 1. published defaults, GUI mode, netserver
users adminpass monpass slavepass; conf; mon 127.0.0.1; MODE=netserver MANUAL=disable IPADDR=127.0.0.1; GUARD_MONITOR_LINE=""
check "defaults found" '[ "$(default_password_users "$T/upsd.users" | tr "\n" " ")" = "admin monuser slaveuser " ]'
network_guard >/dev/null
check "LISTEN 0.0.0.0 commented" 'grep -qx "#NUT-DW-GUARD# LISTEN 0.0.0.0" "$T/upsd.conf"'
check "global v6 commented" 'grep -qx "#NUT-DW-GUARD# LISTEN \[2001:db8::1\]" "$T/upsd.conf"'
check "loopback kept" 'grep -qx "LISTEN 127.0.0.1 3493" "$T/upsd.conf" && grep -qx "LISTEN ::1" "$T/upsd.conf"'
check "no active non-loopback LISTEN" '! grep -E "^LISTEN" "$T/upsd.conf" | grep -vqE "^LISTEN (127\.|::1)"'
check "flag written" 'grep -qx "guard admin monuser slaveuser" "$T/guard"'
check "one notification" '[ "$(wc -l < "$T/notified")" = 1 ]'
network_guard >/dev/null
check "idempotent: still one notification" '[ "$(wc -l < "$T/notified")" = 1 ]'
check "idempotent: marker not doubled" '! grep -q "#NUT-DW-GUARD# #NUT-DW-GUARD#" "$T/upsd.conf"'

# 2. passwords changed: restored exactly
users "S3cret1" "Other2" "Third3"; network_guard >/dev/null
cp "$T/upsd.conf" "$T/restored"; conf; cp "$T/upsd.conf" "$T/expected"; cp "$T/restored" "$T/upsd.conf"
check "restored to the original" 'cmp -s "$T/upsd.conf" "$T/expected"'
check "flag removed" '[ ! -e "$T/guard" ]'
check "restore notified" '[ "$(wc -l < "$T/notified")" = 2 ]'

# 3. one default left (admin only)
users adminpass "Other2" "Third3"; conf; rm -f "$T/notified"; network_guard >/dev/null
check "admin alone triggers" 'grep -qx "guard admin" "$T/guard" && grep -q "^#NUT-DW-GUARD# LISTEN 0.0.0.0" "$T/upsd.conf"'

# 4. GUI mode with a LAN address as UPS address: local upsmon moved to loopback
users adminpass monpass slavepass; conf; rm -f "$T/guard"; mon 192.0.2.10; IPADDR=192.0.2.10
GUARD_MONITOR_LINE='MONITOR ups@192.0.2.10 1 monuser "monpass" master'; network_guard >/dev/null
check "MONITOR moved to 127.0.0.1" 'grep -qx "MONITOR ups@127.0.0.1 1 monuser \"monpass\" master" "$T/upsmon.conf"'

# 5. manual mode monitoring over the network: warn only, upsd.conf untouched
conf; cp "$T/upsd.conf" "$T/expected"; rm -f "$T/guard"; mon 192.0.2.10; MANUAL=enable; GUARD_MONITOR_LINE=""
network_guard >/dev/null
check "manual+network: upsd.conf untouched" 'cmp -s "$T/upsd.conf" "$T/expected"'
check "manual+network: warn flag" 'grep -qx "warn admin monuser slaveuser" "$T/guard"'

# 6. manual mode monitoring locally: guarded
mon localhost; rm -f "$T/guard"; network_guard >/dev/null
check "manual+local: guarded" 'grep -q "^#NUT-DW-GUARD# LISTEN 0.0.0.0" "$T/upsd.conf"'

# 7. slave mode: never guarded, earlier guard undone
MODE=slave; MANUAL=disable; network_guard >/dev/null
check "slave: restored" 'cmp -s "$T/upsd.conf" "$T/expected"'

# 8. control: the published defaults with a different case are not defaults (exact match only)
users Adminpass MONPASS slavepass1; MODE=netserver
check "control: near-misses are not defaults" '[ -z "$(default_password_users "$T/upsd.users")" ]'
exit $fail
