#!/bin/bash
#
# Copyright Derek Macias (parts of code from NUT package)
# Copyright macester (parts of code from NUT package)
# Copyright gfjardim (parts of code from NUT package)
# Copyright SimonF (parts of code from NUT package)
# Copyright Lime Technology (any and all other parts of Unraid)
#
# Copyright V'yacheslav Stetskevych (as original script author)
# Copyright desertwitch (co-author and maintainer of this file)
#
# This program is free software; you can redistribute it and/or
# modify it under the terms of the GNU General Public License 2
# as published by the Free Software Foundation.
#
# The above copyright notice and this permission notice shall be
# included in all copies or substantial portions of the Software.
#

DRIVERPATH=/usr/libexec/nut
UPSD_BIN=/usr/sbin/upsd
UPSMON_BIN=/usr/sbin/upsmon
UPSSCHED_BIN=/usr/sbin/upssched
PIDDIR=/var/run/nut
export PATH=$PATH:$DRIVERPATH

NUT_QUIET_INIT_UPSNOTIFY=true
export NUT_QUIET_INIT_UPSNOTIFY

NUT_DEBUG_PID=true
export NUT_DEBUG_PID

PLGPATH="/boot/config/plugins/nut-dw"
CONFIG=$PLGPATH/nut-dw.cfg
DOCROOT="/usr/local/emhttp/plugins/nut-dw"

# serialize service and config changes; shutdown paths (rc.6) stay lock-free.
# -o keeps the lock fd out of the daemons this script starts.
case "$1" in
    start|start_upsmon|stop|reload|restart|write_config|container_listen)
        if [ -z "$RCNUT_LOCKED" ]; then
            RCNUT_LOCKED=1 exec flock -o -w 180 /var/run/rc.nut.lock "$0" "$@"
        fi
        ;;
esac
# the guard is for this process only; it must not leak into the daemons and hooks started below
unset RCNUT_LOCKED

# read our configuration
[ -e "$CONFIG" ] && source $CONFIG

# replace line $1 of file $2 with the literal text $3 (no sed, so values are never parsed)
set_line() {
    local text="${3//$'\r'/}"
    text="${text//$'\n'/ }"
    SET_LINE_TEXT="$text" awk -v n="$1" 'NR == n { print ENVIRON["SET_LINE_TEXT"]; next } 1' "$2" > "$2.tmp" \
        && cat "$2.tmp" > "$2"
    rm -f "$2.tmp"
}

# set "KEY value" in file $1: replace every existing line starting "KEY ", or append one if there is none
# (matched by key, never by line number, so users' own lines in the file are left alone)
set_key() {
    SET_KEY="$2" SET_VAL="$3" awk '
        BEGIN { k = ENVIRON["SET_KEY"]; v = ENVIRON["SET_VAL"]; found = 0 }
        index($0, k " ") == 1 { print k " " v; found = 1; next }
        { print }
        END { if (!found) print k " " v }' "$1" > "$1.tmp" \
        && cat "$1.tmp" > "$1"
    rm -f "$1.tmp"
}

# write the integer upsmon timers; a non-integer value falls back to NUT's default
write_upsmon_timers() {
    local kv k d v
    for kv in NOCOMMWARNTIME:300 FINALDELAY:5 HOSTSYNC:15 RBWARNTIME:43200; do
        k="${kv%%:*}"; d="${kv##*:}"; v="${!k:-$d}"
        if [[ ! "$v" =~ ^[0-9]+$ ]]; then
            echo "Invalid $k value '$v', using the default $d."
            v="$d"
        fi
        set_key "$1" "$k" "$v"
    done
}

# quote a value for a NUT config file
nut_quote() {
    local v="${1//\\/\\\\}"
    v="${v//\"/\\\"}"
    printf '"%s"' "$v"
}

# write /etc/nut/upssched.conf: on-battery alert debounce (ONBATTDELAY) and EARLY_STAGE hook timers (EARLYSTAGE),
# one set of timers per MONITOR line of upsmon.conf $2; 0 disables a timer. Output file is $1.
write_upssched() {
    local d="${ONBATTDELAY:-0}" e="${EARLYSTAGE:-0}" ups
    [[ "$d" =~ ^[0-9]+$ ]] || d=0
    [[ "$e" =~ ^[0-9]+$ ]] || e=0
    {
        echo "# Written by the NUT plugin from the GUI settings (not in manual mode)."
        echo "CMDSCRIPT /usr/sbin/nut-upssched-cmd"
        echo "PIPEFN /var/run/nut/upssched.pipe"
        echo "LOCKFN /var/run/nut/upssched.lock"
        for ups in $(awk '$1 == "MONITOR" { print $2 }' "$2" 2>/dev/null); do
            if [ "$d" -gt 0 ]; then
                echo "AT ONBATT $ups START-TIMER alert:$ups $d"
                # a timer that already fired (= alert was sent) is not found, so CANCEL-TIMER runs the online command
                echo "AT ONLINE $ups CANCEL-TIMER alert:$ups online:$ups"
            fi
            if [ "$e" -gt 0 ]; then
                echo "AT ONBATT $ups START-TIMER early:$ups $e"
                echo "AT ONLINE $ups CANCEL-TIMER early:$ups"
            fi
        done
    } > "$1"
}

# scheduled battery self-test: cron file for nut-batttest, removed when the schedule is off
write_batttest_cron() {
    local f=/boot/config/plugins/dynamix/nut-batttest.cron h="${BATTTESTHOUR:-3}" wd="${BATTTESTWDAY:-0}" md="${BATTTESTMDAY:-1}" line=""
    [[ "$h" =~ ^([0-9]|1[0-9]|2[0-3])$ ]] || h=3
    [[ "$wd" =~ ^[0-6]$ ]] || wd=0
    [[ "$md" =~ ^([1-9]|1[0-9]|2[0-8])$ ]] || md=1
    case "$BATTTEST" in
        weekly)  line="0 $h * * $wd /usr/sbin/nut-batttest > /dev/null 2>&1" ;;
        monthly) line="0 $h $md * * /usr/sbin/nut-batttest > /dev/null 2>&1" ;;
    esac
    if [ -n "$line" ]; then
        # only touch the flash (and cron) when the schedule changed
        if [ "$(cat "$f" 2>/dev/null)" != "$(printf '# NUT scheduled battery self-test\n%s' "$line")" ]; then
            printf '# NUT scheduled battery self-test\n%s\n' "$line" > "$f"
            update_cron
        fi
    elif [ -f "$f" ]; then
        rm -f "$f"
        update_cron
    fi
}

# ---- this server's own NUT processes ----
# A process name is not enough to find them: pgrep, pkill and killall on the server also see the processes inside
# Docker containers, and an app such as Nutify runs an upsmon of its own there. Ours are the processes that run the
# given program file AND share the process and mount namespaces of the server (pid 1). A pid file only counts when
# its pid is such a process: after a crash the number may belong to something else.

# true if pid $1 runs program $2 (a path, or a pattern such as "$DRIVERPATH/*") on this server, not in a container
is_host_process() {
    local exe
    [[ "$1" =~ ^[0-9]+$ ]] || return 1
    exe="$(readlink "/proc/$1/exe" 2>/dev/null)" || return 1
    # shellcheck disable=SC2053 # $2 may be a pattern
    [[ "${exe% (deleted)}" == $2 ]] || return 1   # "(deleted)": a package update replaced the file while it runs
    [ "/proc/$1/ns/pid" -ef /proc/1/ns/pid ] && [ "/proc/$1/ns/mnt" -ef /proc/1/ns/mnt ]
}

# the pids of program $1 (as in is_host_process), one per line; false if there is none
host_pids() {
    local pid rc=1
    # processes come and go during the scan and kernel threads have no exe: those errors mean "not this one"
    # shellcheck disable=SC2044 # the paths are /proc/<number>, no spaces
    for pid in $(find /proc/[0-9]*/exe -maxdepth 0 \( -lname "$1" -o -lname "$1 (deleted)" \) -printf '%h\n' 2>/dev/null); do
        is_host_process "${pid#/proc/}" "$1" && { echo "${pid#/proc/}"; rc=0; }
    done
    return $rc
}

# true if pid file $1 holds the pid of the process it is named after: upsd.pid, upsmon.pid or <driver>-<ups>.pid
pidfile_is_ours() {
    local pid exe name="${1##*/}"
    pid="$(tr -d '[:space:]' < "$1")"
    case "$name" in
        upsd.pid) is_host_process "$pid" "$UPSD_BIN" ;;
        upsmon.pid) is_host_process "$pid" "$UPSMON_BIN" ;;
        *)  # by name as well: ups.conf may set another driverpath
            is_host_process "$pid" "$DRIVERPATH/*" && return 0
            is_host_process "$pid" "*" || return 1
            exe="$(readlink "/proc/$pid/exe" 2>/dev/null)"; exe="${exe% (deleted)}"; exe="${exe##*/}"
            [[ -n "$exe" && ( "$name" == "$exe"-* || "$name" == "$exe".pid ) ]] ;;
    esac
}

# NUT's own "-c reload", "upsdrvctl stop" and a starting driver signal the pid in the pid file; NUT 2.7.4 does so without
# looking whose it is (measured; 2.8.5 compares the program name). So: remove pid files that are not about our process, and write the missing one of a
# running upsd or upsmon.
check_pidfiles() {
    local f bin pid pids p parent
    for f in "$PIDDIR"/*.pid; do
        [ -e "$f" ] || continue
        pidfile_is_ours "$f" && continue
        echo "Removing the outdated pid file ${f} (process $(tr -cd '0-9' < "$f") is not this server's NUT)."
        rm -f "$f"
    done
    for bin in "$UPSD_BIN" "$UPSMON_BIN"; do
        f="$PIDDIR/${bin##*/}.pid"
        [ -e "$f" ] && continue
        pids="$(host_pids "$bin")" || continue
        # several upsmon: the first one is meant, a child of it only runs a notification. Started without -p, upsmon is
        # a root parent that waits and a child of another user that does the work: then the child is meant.
        pid=""
        for p in $pids; do
            parent="$(awk '$1 == "PPid:" { print $2 }' "/proc/$p/status" 2>/dev/null)"
            if ! grep -qxF -- "$parent" <<<"$pids"; then
                [ -n "$pid" ] || pid="$p"
            elif [ "$(stat -c %u "/proc/$p" 2>/dev/null)" != "$(stat -c %u "/proc/$parent" 2>/dev/null)" ]; then
                pid="$p"; break
            fi
        done
        [ -n "$pid" ] || continue
        mkdir -p "$PIDDIR" && echo "$pid" > "$f"
    done
}

# end every process of program $1 on this server ($2: its name for the messages): TERM, after 30 seconds KILL
stop_host_processes() {
    local pids try
    for try in $(seq 0 30); do
        pids="$(host_pids "$1")" || return 0
        # shellcheck disable=SC2086 # one pid per word
        kill $pids 2>/dev/null
        sleep 1
    done
    pids="$(host_pids "$1")" || return 0
    echo "WARNING: ${2} did not end within 30 seconds, ending it now."
    # shellcheck disable=SC2086
    kill -9 $pids 2>/dev/null
    sleep 1
    ! host_pids "$1" >/dev/null
}

# true if the driver for UPS $1 (default: the GUI-configured UPS name) is running
monitored_driver_running() {
    local ups="${1:-$NAME}" pidfile pid
    for pidfile in "$PIDDIR"/*-"$ups".pid; do
        [ -e "$pidfile" ] && pidfile_is_ours "$pidfile" && return 0
    done
    # without a pid file: upsdrvctl starts a driver as "<driver> -a <ups>"
    for pid in $(host_pids "$DRIVERPATH/*"); do
        tr '\0' '\n' < "/proc/$pid/cmdline" 2>/dev/null | grep -A1 -xF -- -a | grep -qxF -- "$ups" && return 0
    done
    return 1
}

# retry drivers that are not running yet (USB devices can be slow to appear after boot or an outage)
retry_drivers() {
    local try ups missing
    for try in 1 2 3; do
        missing=""
        for ups in $(sed -n 's/^[[:space:]]*\[\([^]]*\)\].*/\1/p' /etc/nut/ups.conf); do
            monitored_driver_running "$ups" || missing="$missing $ups"
        done
        [ -z "$missing" ] && return 0
        echo "NUT driver(s) not running:${missing}, retrying in 10 seconds (attempt ${try}/3)..."
        sleep 10
        for ups in $missing; do
            /usr/sbin/upsdrvctl -u root start "$ups"
        done
    done
    for ups in $(sed -n 's/^[[:space:]]*\[\([^]]*\)\].*/\1/p' /etc/nut/ups.conf); do
        monitored_driver_running "$ups" || return 1
    done
    return 0
}

error_at_start() {
    if [ -d $DOCROOT/misc ]; then
        touch $DOCROOT/misc/start-failed
    fi
    exit 1
}

start_driver() {
    if ! /usr/sbin/upsdrvctl -u root start && ! retry_drivers; then
        # upsdrvctl fails if any one driver fails. Only abort when no driver
        # is running at all; otherwise carry on so upsd and upsmon still
        # protect the system with the UPS devices that did come up.
        if ! host_pids "$DRIVERPATH/*" >/dev/null; then
            error_at_start
        fi
        echo "WARNING: NUT failed to start one or more UPS drivers, continuing with the drivers that did start."
        SUBJECT="NUT: UPS driver failed to start"
        DESCRIPTION="One or more UPS drivers failed to start; NUT is running with the remaining drivers. Check the SYSLOG."
        LEVEL="warning"
        # upsmon still starts (so NOCOMM alerts fire), but say loudly that shutdown protection is gone
        if [ "$MANUAL" != "enable" ] && [ "$IPADDR" == "127.0.0.1" -o "$IPADDR" == "localhost" ] && ! monitored_driver_running; then
            echo "ERROR: The driver for the monitored UPS [${NAME}] is not running, this system is NOT protected by NUT."
            SUBJECT="NUT: monitored UPS [${NAME}] driver failed to start"
            DESCRIPTION="The driver for the monitored UPS [${NAME}] is not running, so this system will NOT shut down on power loss. Check the SYSLOG."
            LEVEL="alert"
        fi
        if [ -x /usr/local/emhttp/webGui/scripts/notify ]; then
            /usr/local/emhttp/webGui/scripts/notify -e "NUT" -s "$SUBJECT" -d "$DESCRIPTION" -i "$LEVEL" >/dev/null 2>&1
        fi
    fi
}

stop_upsd() {
    stop_host_processes "$UPSD_BIN" upsd
}

start_upsd() {
    if host_pids "$UPSD_BIN" >/dev/null; then
        echo "NUT upsd is running..."
    elif ! /usr/sbin/upsd -u root; then
        # NUT 2.8 does not start at all when one LISTEN address is missing (measured: "Fatal error: some listening
        # interfaces were not available"). If the Docker bridge went away between writing upsd.conf and here, start
        # without it: this server's protection comes first, containers follow at the next docker_started event.
        if [ -n "$CONTAINER_ACTIVE" ] && grep -qxF "$CONTAINER_HEAD" /etc/nut/upsd.conf 2>/dev/null; then
            echo "WARNING: upsd did not start with the Docker bridge address ${CONTAINER_ACTIVE}; starting it without (containers cannot read the UPS until Docker starts again)."
            CONTAINER_SKIP=1
            manage_listen
            network_guard
            container_finish
            /usr/sbin/upsd -u root || error_at_start
        else
            error_at_start
        fi
    fi
}

start_upsmon() {
    if host_pids "$UPSMON_BIN" >/dev/null; then
        echo "NUT upsmon is running..."
    else
        /usr/sbin/upsmon -p || error_at_start
    fi
}

start() {
    if [ "$ORUSBPOWER" == "enable" ]; then
        echo "WARNING: NUT was user-configured to disable power management for all USB devices."
        echo "WARNING: NUT is now forcing all USB devices to permanent [on] power state as requested..."

        OVRESULT="$(echo on | tee /sys/bus/usb/devices/*/power/control)"
        if [ "$OVRESULT" != "on" ]; then
            echo "ERROR: NUT has encountered an unexpected result disabling all USB power management: ${OVRESULT}"
        fi
    fi
    check_pidfiles
    if [ "$MODE" != "slave" ]; then
        start_driver
        sleep 1
        restart_upsd_off_network
        start_upsd
    fi
    start_upsmon
}

stop() {
    local pids
    echo "Stopping the NUT services... "
    stop_host_processes "$UPSMON_BIN" upsmon

    stop_upsd

    # on-battery workers and upssched timers must not outlive the services (a stale worker can still set FSD)
    # anchored on the command line start: a bare substring would also kill e.g. an ssh or bash -c that merely mentions the path
    # --ns 1: only on this server, not in a container (the program file of these is bash, so the name has to do)
    pkill --ns 1 --nslist pid,mnt -f -- '^((/usr)?/bin/bash[[:space:]]+|bash[[:space:]]+)?/usr/sbin/nut-notify([[:space:]]|$)' 2>/dev/null
    pids="$(host_pids "$UPSSCHED_BIN")" && kill $pids 2>/dev/null
    rm -f /var/run/nut/upssched.pipe /var/run/nut/upssched.lock

    sleep 2

    # remove pid from old package
    if [ -f /var/run/upsmon.pid ]; then
        rm -f /var/run/upsmon.pid
    fi

    if [ -f /var/run/nut/upsmon.pid ]; then
        rm -f /var/run/nut/upsmon.pid
    fi

    check_pidfiles
    /usr/sbin/upsdrvctl stop
    # drivers upsdrvctl does not know: no pid file, or no longer in ups.conf
    stop_host_processes "$DRIVERPATH/*" "the UPS driver"
}

check_down() {
    local program
    for program in "$UPSD_BIN" "$UPSMON_BIN" "$DRIVERPATH/*"; do
        host_pids "$program" >/dev/null && return 1
    done
    return 0
}

backup_logs() {
    if [ "$SYSLOGBACKUP" == "enable" ]; then
        if [ "$SYSLOGMETHOD" == "file" ] || [ "$SYSLOGMETHOD" == "both" ]; then
            if [ -f /var/log/nut.log ]; then
                echo "Backing up last 200KB of NUT service logs to USB..."
                if ! tail -c 200k /var/log/nut.log > /tmp/nut.log; then
                    echo "Failed to back up last 200KB of NUT service logs to USB - tail operation failed."
                    rm -f /tmp/nut.log; rm -f /boot/logs/nut.log
                elif ! mv -f /tmp/nut.log /boot/logs/nut.log; then
                    echo "Failed to back up last 200KB of NUT service logs to USB - move operation failed."
                    rm -f /tmp/nut.log; rm -f /boot/logs/nut.log
                fi
            fi
        fi
        if [ "$SYSLOGFILTER" == "enable" ]; then
            if [ -f /var/log/nut-spam ]; then
                echo "Backing up last 200KB of NUT spam logs to USB..."
                if ! tail -c 200k /var/log/nut-spam > /tmp/nut-spam; then
                    echo "Failed to back up last 200KB of NUT spam logs to USB - tail operation failed."
                    rm -f /tmp/nut-spam; rm -f /boot/logs/nut-spam
                elif ! mv -f /tmp/nut-spam /boot/logs/nut-spam; then
                    echo "Failed to back up last 200KB of NUT spam logs to USB - move operation failed."
                    rm -f /tmp/nut-spam; rm -f /boot/logs/nut-spam
                fi
            fi
        fi
    fi
}

# --- network guard (luuvasara/unraid-nut) ---------------------------------------------------------------------------
# The plugin used to ship well-known passwords (admin/adminpass, monuser/monpass, slaveuser/slavepass) and an upsd that
# listens on 0.0.0.0. Anyone on the network could then log in, set FSD (forced shutdown) or run any UPS command.
# While any account in upsd.users still has one of those passwords, upsd is kept off the network: every LISTEN line
# that is not a loopback address is commented out with the marker below (upsd then listens on localhost only), and is
# put back as it was once no such password is left. The local upsmon keeps monitoring through 127.0.0.1 throughout.
GUARD_MARK="#NUT-DW-GUARD# "
GUARD_FLAG="/var/run/nut-dw-guard"
GUARD_DEFAULTS="adminpass monpass slavepass"

# loopback addresses: 127.0.0.0/8, ::1 (also in brackets) and localhost
is_loopback() {
    case "$1" in
        127.*|::1|"[::1]"|localhost) return 0 ;;
    esac
    return 1
}

# the accounts in upsd.users ($1) whose password is a published default, one per line
default_password_users() {
    [ -r "$1" ] || return 0
    GUARD_DEFAULTS="$GUARD_DEFAULTS" awk '
        BEGIN { n = split(ENVIRON["GUARD_DEFAULTS"], d, " "); for (i = 1; i <= n; i++) bad[d[i]] = 1 }
        /^[[:space:]]*\[[^]]*\]/ { s = $0; sub(/^[[:space:]]*\[/, "", s); sub(/\].*$/, "", s); user = s; next }
        /^[[:space:]]*password[[:space:]]*=/ {
            v = $0; sub(/^[[:space:]]*password[[:space:]]*=[[:space:]]*/, "", v); sub(/[[:space:]]+$/, "", v)
            if (v ~ /^".*"$/) v = substr(v, 2, length(v) - 2)
            if (v in bad) print user
        }' "$1"
}

# true if a MONITOR line of upsmon.conf ($1) points at a host that is not loopback
monitor_needs_network() {
    local host
    for host in $(awk '$1 == "MONITOR" { h = $2; sub(/^[^@]*@/, "", h); sub(/:[0-9]+$/, "", h); print h }' "$1" 2>/dev/null); do
        is_loopback "$host" || return 0
    done
    return 1
}

# comment out ($2 = on) or restore ($2 = off) the non-loopback LISTEN lines of upsd.conf ($1)
guard_listen_lines() {
    GUARD_MARK="$GUARD_MARK" GUARD_ON="$2" awk '
        BEGIN { m = ENVIRON["GUARD_MARK"]; on = (ENVIRON["GUARD_ON"] == "on") }
        index($0, m) == 1 { if (!on) { print substr($0, length(m) + 1); next } print; next }
        on && $1 == "LISTEN" {
            a = $2; gsub(/^\[|\]$/, "", a)
            if (a !~ /^127\./ && a != "::1" && a != "localhost") { print m $0; next }
        }
        { print }' "$1" > "$1.tmp" && cat "$1.tmp" > "$1"
    rm -f "$1.tmp"
}

# notify once per change of the guard state ($1 = subject, $2 = text, $3 = importance)
guard_notify() {
    [ -x /usr/local/emhttp/webGui/scripts/notify ] && \
        /usr/local/emhttp/webGui/scripts/notify -e "NUT" -s "$1" -d "$2" -i "$3" >/dev/null 2>&1
}

network_guard() {
    local users conf=/etc/nut/upsd.conf
    [ -f "$conf" ] || return 0
    users="$(default_password_users /etc/nut/upsd.users | tr '\n' ' ' | sed 's/ $//')"
    if [ -z "$users" ] || [ "$MODE" == "slave" ]; then
        if grep -q "^${GUARD_MARK}" "$conf"; then
            guard_listen_lines "$conf" off
            echo "No published default NUT password is left: the LISTEN addresses of upsd.conf apply again."
        fi
        if [ -f "$GUARD_FLAG" ]; then
            rm -f "$GUARD_FLAG"
            guard_notify "NUT: network access restored" "No account uses a published default password any more; upsd listens on the addresses in upsd.conf again." "normal"
        fi
        return 0
    fi
    # manual configuration whose own upsmon reaches upsd over the network: limiting upsd would cut off the shutdown
    # protection of this server, so only warn
    if [ "$MANUAL" == "enable" ] && monitor_needs_network /etc/nut/upsmon.conf; then
        echo "WARNING: NUT accounts with a published default password: ${users}. Change them in upsd.users."
        if [ "$(cat "$GUARD_FLAG" 2>/dev/null)" != "warn ${users}" ]; then
            echo "warn ${users}" > "$GUARD_FLAG"
            guard_notify "NUT: published default passwords in use" "Accounts ${users} in upsd.users use a password published with this plugin, and upsd may be reachable from the network. Change them in the NUT Configuration Editor." "alert"
        fi
        return 0
    fi
    if grep -Eq '^[[:space:]]*LISTEN[[:space:]]' "$conf" && \
       awk '$1 == "LISTEN" { a = $2; gsub(/^\[|\]$/, "", a); if (a !~ /^127\./ && a != "::1" && a != "localhost") f = 1 } END { exit !f }' "$conf"; then
        guard_listen_lines "$conf" on
    fi
    # GUI settings with a network address for the local upsd: monitor it through loopback while the guard is on
    if [ "$MANUAL" != "enable" ] && [ -n "$GUARD_MONITOR_LINE" ] && ! is_loopback "$IPADDR"; then
        set_line 1 /etc/nut/upsmon.conf "${GUARD_MONITOR_LINE/@${IPADDR} /@127.0.0.1 }"
    fi
    echo "NUT accounts with a published default password: ${users}. upsd listens on localhost only until they are changed."
    if [ "$(cat "$GUARD_FLAG" 2>/dev/null)" != "guard ${users}" ]; then
        echo "guard ${users}" > "$GUARD_FLAG"
        guard_notify "NUT: kept off the network" "Accounts ${users} use a password published with this plugin. upsd now listens on this server only, so other machines cannot log in with it. This server stays protected. Set new passwords in Settings, NUT Settings (the admin account in upsd.users) to allow network clients again." "warning"
    fi
}
# --------------------------------------------------------------------------------------------------------------------

# --- listen addresses by NUT Mode (luuvasara/unraid-nut) ------------------------------------------------------------
# "Standalone" means no other machine uses this UPS, so upsd listens on this server only: the plugin comments out
# every LISTEN line of upsd.conf with the marker below and writes its own block (127.0.0.1, and ::1 when this server
# has an IPv6 loopback; NUT 2.7.4 stops with "no listening interface available" on a ::1 it cannot open).
# "Netserver" takes the block out and puts the commented lines back as they were. "Slave" runs no upsd: untouched.
# Runs before network_guard: in Netserver mode the lines put back go through the guard in the same run, and in
# Standalone mode a line the guard has commented out is taken over with this marker, so the guard cannot put it back.
STANDALONE_MARK="#NUT-DW-STANDALONE# "
STANDALONE_HEAD="# NUT-DW-STANDALONE: NUT Mode is Standalone, so the plugin keeps upsd on this server only with the LISTEN lines below."
IF_INET6=/proc/net/if_inet6
LISTEN_MANAGED=""

# rewrite upsd.conf ($1) for standalone ($2 = standalone, $3 = 1 for ::1) or back for netserver ($2 = restore);
# $4 = the Docker bridge address to add for containers (empty: none). The container block is always taken out and
# written again at the end, so it never piles up; in Netserver mode it is left out when an active LISTEN line already
# covers that address (0.0.0.0 or the address itself: a second socket on the same port would only fail to open).
listen_lines() {
    STANDALONE_MARK="$STANDALONE_MARK" STANDALONE_HEAD="$STANDALONE_HEAD" GUARD_MARK="$GUARD_MARK" LISTEN_WAY="$2" LISTEN_V6="$3" \
    CONTAINER_HEAD="$CONTAINER_HEAD" CONTAINER_ADDR="$4" awk '
        BEGIN { m = ENVIRON["STANDALONE_MARK"]; h = ENVIRON["STANDALONE_HEAD"]; g = ENVIRON["GUARD_MARK"]; s = (ENVIRON["LISTEN_WAY"] == "standalone"); blk = 0
                ch = ENVIRON["CONTAINER_HEAD"]; ca = ENVIRON["CONTAINER_ADDR"]; cblk = 0; covered = 0 }
        # a LISTEN line that already serves containers: 0.0.0.0 or the bridge address, on the default port 3493
        # (no port, or an inline comment where the port would be, means 3493)
        function cov(a, p) { return (a == "0.0.0.0" || a == ca) && (p == "" || p == "3493" || p ~ /^#/) }
        $0 == h { blk = 1; cblk = 0; next }
        $0 == ch { cblk = 1; blk = 0; next }
        blk && ($0 == "LISTEN 127.0.0.1" || $0 == "LISTEN ::1") { next }
        cblk && ($1 == "LISTEN" || (index($0, g) == 1 && substr($0, length(g) + 1) ~ /^LISTEN[[:space:]]/)) { next }
        { blk = 0; cblk = 0 }
        !s && index($0, m) == 1 { r = substr($0, length(m) + 1); split(r, f); if (cov(f[2], f[3])) covered = 1; print r; next }
        # a line the network guard commented out: it comes back with the guard (then it covers), or stays out with it
        # (then the bridge line would be commented out too)
        !s && index($0, g) == 1 { r = substr($0, length(g) + 1); split(r, f); if (f[1] == "LISTEN" && cov(f[2], f[3])) covered = 1 }
        s && index($0, g) == 1 { r = substr($0, length(g) + 1); split(r, f); if (f[1] == "LISTEN") { print m r; next } }
        s && $1 == "LISTEN" { print m $0; next }
        !s && $1 == "LISTEN" && cov($2, $3) { covered = 1 }
        { print }
        END { if (s) { print h; print "LISTEN 127.0.0.1"; if (ENVIRON["LISTEN_V6"] == "1") print "LISTEN ::1" }
              if (ca != "" && (s || !covered)) { print ch; print "LISTEN " ca } }' "$1"
}

manage_listen() {
    local conf=/etc/nut/upsd.conf way v6=0
    LISTEN_MANAGED=""
    [ -f "$conf" ] || return 0
    case "$MODE" in
        slave) container_firewall off; return 0 ;;
        standalone)
            way=standalone
            # this server's own upsmon reaching upsd through a network address would lose it: shutdown protection first
            if monitor_needs_network /etc/nut/upsmon.conf; then
                echo "WARNING: NUT Mode is Standalone, but upsmon.conf monitors this server's UPS through a network address. upsd keeps the LISTEN lines of upsd.conf so this server stays protected; use 127.0.0.1 in the MONITOR line to keep upsd on this server only."
                way=restore
            fi ;;
        *) way=restore ;;
    esac
    awk '$1 == "00000000000000000000000000000001" { f = 1 } END { exit !f }' "$IF_INET6" 2>/dev/null && v6=1
    container_target
    if ! listen_lines "$conf" "$way" "$v6" "$CONTAINER_TARGET" > "$conf.tmp"; then
        rm -f "$conf.tmp"
        echo "ERROR: upsd.conf could not be rewritten for NUT Mode ${MODE}; it is unchanged."
        return 0
    fi
    if ! cmp -s "$conf.tmp" "$conf"; then
        # the new file replaces the old one in one rename, with its owner and mode: a failed write never leaves it cut off
        if ! chown --reference="$conf" "$conf.tmp" || ! chmod --reference="$conf" "$conf.tmp" || ! mv -f "$conf.tmp" "$conf"; then
            rm -f "$conf.tmp"
            echo "ERROR: upsd.conf could not be written for NUT Mode ${MODE}; it is unchanged."
            return 0
        fi
        if [ "$way" == "standalone" ]; then
            echo "NUT Mode is Standalone: upsd listens on this server only; LISTEN lines of your own stay in upsd.conf as comments marked ${STANDALONE_MARK% }."
        else
            echo "NUT Mode is ${MODE}: the LISTEN lines of upsd.conf apply again."
        fi
    fi
    rm -f "$conf.tmp"
    [ "$way" == "standalone" ] && LISTEN_MANAGED=standalone
    return 0
}

# the addresses a running upsd listens on that are not loopback, one per line; status 2 when they cannot be read
upsd_network_listeners() {
    local out
    command -v ss >/dev/null 2>&1 || return 2
    out="$(ss -ltnp 2>/dev/null)" || return 2
    # $1: only sockets on this port (ex. 3493), for the container checks
    awk -v want="${1:-}" 'index($0, "((\"upsd\",") {
            a = $4; p = a; sub(/^.*:/, "", p); sub(/:[^:]*$/, "", a); sub(/%.*$/, "", a); gsub(/^\[|\]$/, "", a)
            if (want != "" && p != want) next
            if (a !~ /^127\./ && a != "::1" && a !~ /^::ffff:127\./) print a
        }' <<<"$out"
}

# NUT reads LISTEN only when upsd starts ("upsd -c reload" keeps the sockets it has), and a running upsd is not
# restarted by start or Apply. upsd is stopped here, so the caller starts it again with the current file, when
# - NUT Mode is Standalone and upsd still listens on a network address from an earlier upsd.conf (the container
#   address in use, CONTAINER_ACTIVE, is the one network address that is allowed), or
# - container access is on and upsd does not listen on the container address yet (Docker started after upsd), or
# - container access is off (or the address changed) and upsd still listens on the old container address.
UPSD_STOPPED_OFF_NETWORK=""
restart_upsd_off_network() {
    local addrs on3493 rc extra="" why=""
    UPSD_STOPPED_OFF_NETWORK=""
    [ "$MODE" == "slave" ] && return 0
    [ "$LISTEN_MANAGED" == "standalone" ] || [ -n "$CONTAINER_ACTIVE" ] || [ -n "$CONTAINER_PREVIOUS" ] || return 0
    host_pids "$UPSD_BIN" >/dev/null || return 0
    addrs="$(upsd_network_listeners)"; rc=$?
    [ $rc -eq 0 ] && { on3493="$(upsd_network_listeners 3493)"; rc=$?; }
    if [ $rc -ne 0 ]; then
        echo "WARNING: could not read the addresses upsd listens on (ss); restart NUT to be sure upsd listens on the addresses of upsd.conf."
        return 0
    fi
    if [ "$LISTEN_MANAGED" == "standalone" ]; then
        extra="$(grep -vxF -- "${CONTAINER_ACTIVE:-#none#}" <<<"$addrs" | sed '/^$/d')"
        [ -n "$extra" ] && why="NUT Mode is Standalone, but upsd still listens on $(tr '\n' ' ' <<<"$extra")from an earlier configuration"
    fi
    if [ -z "$why" ] && [ -n "$CONTAINER_ACTIVE" ] && ! grep -qxF -e "$CONTAINER_ACTIVE" -e 0.0.0.0 <<<"$on3493"; then
        why="Docker containers may read the UPS, but upsd does not listen on the Docker bridge (${CONTAINER_ACTIVE}) yet"
    fi
    if [ -z "$why" ] && [ -n "$CONTAINER_PREVIOUS" ] && [ "$CONTAINER_PREVIOUS" != "$CONTAINER_ACTIVE" ] && grep -qxF -- "$CONTAINER_PREVIOUS" <<<"$on3493" \
       && ! awk -v a="$CONTAINER_PREVIOUS" '$1 == "LISTEN" && ($2 == a || $2 == "0.0.0.0") && ($3 == "" || $3 == "3493" || $3 ~ /^#/) { f = 1 } END { exit !f }' /etc/nut/upsd.conf 2>/dev/null; then
        why="upsd still listens on the Docker bridge (${CONTAINER_PREVIOUS}), which upsd.conf no longer lists"
    fi
    [ -z "$why" ] && return 0
    echo "${why}: restarting upsd so it listens on the addresses of upsd.conf..."
    stop_upsd
    UPSD_STOPPED_OFF_NETWORK=1
}
# --------------------------------------------------------------------------------------------------------------------

# --- container access (luuvasara/unraid-nut) --------------------------------------------------------------------------
# Opt-in (CONTAINERS="enable", Standalone or Netserver mode, not in manual configuration): Docker containers on the
# default bridge network (docker0) may read the UPS, for example a statistics app such as Nutify, while this server's
# NUT keeps the UPS and the shutdown. Three parts, all taken away again when the setting is off:
# - upsd also listens on the IPv4 address of docker0 (read each time: Docker may use another subnet), in a block of
#   upsd.conf marked with CONTAINER_HEAD. The line is written only while docker0 has that address: an upsd told to
#   listen on an address the server does not have logs "not listening" (NUT 2.8) or may not start at all.
#   docker0 usually appears after NUT has started (Docker starts with the array), so the docker_started event of
#   emhttpd runs "rc.nut container_listen", which adds the line and restarts upsd once.
# - a firewall rule drops port 3493 on that address for packets that do not come in on docker0. Linux accepts a
#   packet for any of its addresses on any interface, so without it a LAN machine with a route to the Docker subnet
#   through this server could still reach upsd. No rule, no listening (fail closed).
# - a read-only account in upsd.users (no actions, no instcmds, no upsmon role) with a generated password, shown on
#   the settings page. It is kept while the setting stays on; switching the setting off removes it.
CONTAINER_HEAD="# NUT-DW-CONTAINERS: Docker containers may read the UPS (NUT Settings), so upsd also listens on the Docker bridge below."
CONTAINER_USERS_HEAD="# NUT-DW-CONTAINERS: read-only account for Docker containers (NUT Settings): no actions, no instcmds, no upsmon role."
CONTAINER_USER="container"
CONTAINER_IF="docker0"
CONTAINER_STATE="/var/run/nut-dw-containers"
CONTAINER_FW_TAG="nut-dw-containers"
CONTAINER_TARGET=""
CONTAINER_ACTIVE=""
CONTAINER_PREVIOUS=""
CONTAINER_SKIP=""

container_wanted() {
    [ "$CONTAINERS" == "enable" ] && [ "$MODE" != "slave" ] && [ "$MANUAL" != "enable" ]
}

# the IPv4 address of the Docker bridge, empty when it has none (Docker not started)
docker_bridge_addr() {
    ip -4 -o addr show dev "$CONTAINER_IF" 2>/dev/null | awk '{ a = $4; sub(/\/.*/, "", a); if (a ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) { print a; exit } }'
}

# $1 = on (with $2 = address) or off: the INPUT rule that keeps port 3493 on the bridge address to docker0
container_firewall() {
    local line want
    if ! command -v iptables >/dev/null 2>&1; then
        [ "$1" == "on" ] && { echo "ERROR: iptables is missing, so upsd does not listen for Docker containers (it would be reachable from the network)."; return 1; }
        return 0
    fi
    want=(-d "$2/32" ! -i "$CONTAINER_IF" -p tcp -m tcp --dport 3493 -m comment --comment "$CONTAINER_FW_TAG" -j DROP)
    [ "$1" == "on" ] && iptables -C INPUT "${want[@]}" 2>/dev/null && return 0
    while read -r line; do
        [ -n "$line" ] || continue
        # shellcheck disable=SC2086 # a rule as printed by iptables -S: plain words, the tag has no spaces
        iptables ${line/#-A /-D }
    done < <(iptables -S INPUT 2>/dev/null | grep -F -- "--comment $CONTAINER_FW_TAG")
    [ "$1" == "on" ] || return 0
    if ! iptables -I INPUT 1 "${want[@]}"; then
        echo "ERROR: the firewall rule for Docker containers could not be set, so upsd does not listen on ${2}."
        return 1
    fi
}

# true while the running upsd still listens on the bridge address of the last run (CONTAINER_PREVIOUS): its firewall
# rule and the state file stay until upsd has restarted without it (a write_config alone does not restart upsd)
container_previous_live() {
    local out
    [ -n "$CONTAINER_PREVIOUS" ] && host_pids "$UPSD_BIN" >/dev/null || return 1
    # sockets that cannot be read (ss missing or failing) count as still listening: the rule stays
    out="$(upsd_network_listeners 3493)" || return 0
    grep -qxF -- "$CONTAINER_PREVIOUS" <<<"$out"
}

# firewall rule off, unless the running upsd still listens on the previous bridge address
container_firewall_off_when_unused() {
    if container_previous_live; then
        echo "upsd still listens on the Docker bridge (${CONTAINER_PREVIOUS}) until it restarts: its firewall rule stays until then."
        return 0
    fi
    container_firewall off
}

# after upsd was restarted or reloaded: drop the rule and state of a bridge address upsd no longer listens on
container_settle() {
    [ -n "$CONTAINER_ACTIVE" ] && return 0
    container_previous_live && return 0
    container_firewall off
    rm -f "$CONTAINER_STATE"
}

# called by manage_listen: the address to write into upsd.conf for containers (CONTAINER_TARGET), firewall first
container_target() {
    local addr
    CONTAINER_TARGET=""
    CONTAINER_PREVIOUS="$(cat "$CONTAINER_STATE" 2>/dev/null)"
    if ! container_wanted || [ -n "$CONTAINER_SKIP" ]; then
        container_firewall_off_when_unused
        return 0
    fi
    addr="$(docker_bridge_addr)"
    if [ -z "$addr" ]; then
        echo "Docker containers may read the UPS, but ${CONTAINER_IF} has no IPv4 address yet (Docker is not running): upsd listens for containers once Docker starts."
        container_firewall_off_when_unused
        return 0
    fi
    container_firewall on "$addr" || return 0
    CONTAINER_TARGET="$addr"
}

# the password of the container account in upsd.users ($1), from the plugin's block only
container_password() {
    CONTAINER_USERS_HEAD="$CONTAINER_USERS_HEAD" CONTAINER_USER="$CONTAINER_USER" awk '
        BEGIN { h = ENVIRON["CONTAINER_USERS_HEAD"]; u = "[" ENVIRON["CONTAINER_USER"] "]"; blk = 0 }
        $0 == h { blk = 1; next }
        blk && $0 == u { next }
        blk && /^password = "[A-Za-z0-9]+"$/ { v = $0; sub(/^password = "/, "", v); sub(/"$/, "", v); print v; exit }
        { blk = 0 }' "$1" 2>/dev/null
}

# add ($2 = on) or take out ($2 = off) the container account of upsd.users ($1); the password stays while it is on
container_user() {
    local f="$1" pass="" others
    [ -f "$f" ] || return 0
    if [ "$2" == "on" ]; then
        if [ "$MONUSER" == "$CONTAINER_USER" ] || [ "$SLAVEUSER" == "$CONTAINER_USER" ]; then
            echo "ERROR: the NUT Monitor or Slave Username is '${CONTAINER_USER}', the name of the container account: choose another username; no container account was added."
            set -- "$f" off
        fi
    fi
    if [ "$2" == "on" ]; then
        # an account of the same name that is not the plugin's own: leave the file alone
        others="$(CONTAINER_USERS_HEAD="$CONTAINER_USERS_HEAD" CONTAINER_USER="$CONTAINER_USER" awk '
            BEGIN { h = ENVIRON["CONTAINER_USERS_HEAD"]; u = "[" ENVIRON["CONTAINER_USER"] "]"; p = "" }
            $0 == u && p != h { n++ } { p = $0 } END { print n + 0 }' "$f")"
        if [ "$others" != "0" ]; then
            echo "ERROR: upsd.users already has an account [${CONTAINER_USER}] of its own; no container account was added."
            set -- "$f" off
        else
            pass="$(container_password "$f")"
            if [ -z "$pass" ]; then
                pass="$(tr -dc 'A-Za-z0-9' < /dev/urandom 2>/dev/null | head -c 24)"
                if [ ${#pass} -ne 24 ]; then
                    echo "ERROR: no password could be made for the container account; none was added."
                    set -- "$f" off
                fi
            fi
        fi
    fi
    CONTAINER_USERS_HEAD="$CONTAINER_USERS_HEAD" CONTAINER_USER="$CONTAINER_USER" CONTAINER_PASS="$pass" CONTAINER_ON="$2" awk '
        BEGIN { h = ENVIRON["CONTAINER_USERS_HEAD"]; u = "[" ENVIRON["CONTAINER_USER"] "]"; blk = 0 }
        $0 == h { blk = 1; next }
        blk && ($0 == u || /^password = /) { next }
        { blk = 0; print }
        END { if (ENVIRON["CONTAINER_ON"] == "on") { print h; print u; print "password = \"" ENVIRON["CONTAINER_PASS"] "\"" } }' "$f" > "$f.tmp" \
        || { rm -f "$f.tmp"; echo "ERROR: upsd.users could not be rewritten for the container account; it is unchanged."; return 0; }
    if ! cmp -s "$f.tmp" "$f"; then
        cat "$f.tmp" > "$f"
        [ "$2" == "on" ] && echo "Docker containers may read the UPS: upsd.users has the read-only account ${CONTAINER_USER} (password on the NUT Settings page)."
        [ "$2" == "off" ] && echo "Docker container access is off: the account ${CONTAINER_USER} was taken out of upsd.users."
    fi
    rm -f "$f.tmp"
}

# after manage_listen and network_guard: the account, and which bridge address upsd is meant to listen on now
# (CONTAINER_ACTIVE: the guard may have commented the line out; an active LISTEN 0.0.0.0 covers the address too)
container_finish() {
    local conf=/etc/nut/upsd.conf
    if container_wanted; then container_user /etc/nut/upsd.users on; else container_user /etc/nut/upsd.users off; fi
    CONTAINER_ACTIVE=""
    if [ -n "$CONTAINER_TARGET" ] && \
       awk -v a="$CONTAINER_TARGET" '$1 == "LISTEN" && ($2 == a || $2 == "0.0.0.0") && ($3 == "" || $3 == "3493" || $3 ~ /^#/) { f = 1 } END { exit !f }' "$conf" 2>/dev/null; then
        CONTAINER_ACTIVE="$CONTAINER_TARGET"
    elif [ -n "$CONTAINER_TARGET" ]; then
        echo "Docker containers may read the UPS, but upsd stays off ${CONTAINER_TARGET} while the network guard is on."
        container_firewall_off_when_unused
    fi
    if [ -n "$CONTAINER_ACTIVE" ]; then
        echo "$CONTAINER_ACTIVE" > "$CONTAINER_STATE"
    elif ! container_previous_live; then
        rm -f "$CONTAINER_STATE"
    fi
}
# --------------------------------------------------------------------------------------------------------------------

write_config() {
    echo "Writing NUT configuration..."

    if [ "$MANUAL" == "disable" ] || [ "$MANUAL" == "onlyups" ]; then
        if [ "$MANUAL" == "disable" ]; then
            # add the name
            set_line 1 /etc/nut/ups.conf "[${NAME}]"

            # Add the driver config
            if [ "$DRIVER" == "custom" ]; then
                    set_line 2 /etc/nut/ups.conf "driver = ${SERIAL}"
            else
                    set_line 2 /etc/nut/ups.conf "driver = ${DRIVER}"
            fi

            # add the port
            if [ -n "$PORT" ]; then
                set_line 3 /etc/nut/ups.conf "port = ${PORT}"
            else
                set_line 3 /etc/nut/ups.conf "port = auto"
            fi

            # Add SNMP-specific config
            if [ "$DRIVER" == "snmp-ups" ]; then
                [ -z "$SNMPVER" ] && SNMPVER="v2c"
                [ -z "$SNMPMIB" ] && SNMPMIB="auto"

                var10="pollfreq = ${POLL}"
                var11="community = $(nut_quote "$COMMUNITY")"
                var12="snmp_version = ${SNMPVER}"

                if [ "$SNMPMIB" == "auto" ]; then
                    var13=''
                else
                    var13="mibs = \"${SNMPMIB}\""
                fi
            else
                var10=''
                var11=''
                var12=''
                var13=''
            fi

            # UPS Driver Debug Level
            if [ "$DEBLEVEL" == "default" ]; then
                var14=''
            elif [ -n "$DEBLEVEL" ]; then
                var14="debug_min = ${DEBLEVEL}"
            else
                var14=''
            fi

            set_line 4 /etc/nut/ups.conf "$var10"
            set_line 5 /etc/nut/ups.conf "$var11"
            set_line 6 /etc/nut/ups.conf "$var12"
            set_line 7 /etc/nut/ups.conf "$var13"
            set_line 8 /etc/nut/ups.conf "$var14"
        fi

        # add mode standalone/netserver
        set_line 1 /etc/nut/nut.conf "MODE = ${MODE}"

        # Set monitor ip address, user, password and mode
        if [ "$MODE" == "slave" ]; then
            MONITOR="slave"
        else
            MONITOR="master"
        fi

        # decode monitor passwords
        MONPASS="$(echo "$MONPASS" | base64 --decode)"
        SLAVEPASS="$(echo "$SLAVEPASS" | base64 --decode)"

        var1="MONITOR ${NAME}@${IPADDR} 1 ${MONUSER} $(nut_quote "$MONPASS") ${MONITOR}"
        GUARD_MONITOR_LINE="$var1"
        set_line 1 /etc/nut/upsmon.conf "$var1"

        # Set if the ups should be turned off
        if [ "$UPSKILL" == "enable" ]; then
            var8='POWERDOWNFLAG "/etc/nut/killpower"'
            set_line 3 /etc/nut/upsmon.conf "$var8"
        else
            var9='POWERDOWNFLAG "/etc/nut/no_killpower"'
            set_line 3 /etc/nut/upsmon.conf "$var9"
        fi

        # NUT Monitor Debug Level
        if [ "$DEBLEVELMON" == "default" ]; then
            var24=''
        elif [ -n "$DEBLEVELMON" ]; then
            var24="DEBUG_MIN ${DEBLEVELMON}"
        else
            var24=''
        fi

        set_line 8 /etc/nut/upsmon.conf "$var24"

        write_upsmon_timers /etc/nut/upsmon.conf

        if [ "$MODE" != "slave" ]; then
            # Set upsd users
            var18="[${MONUSER}]"
            var19="password = $(nut_quote "$MONPASS")"
            var21="[${SLAVEUSER}]"
            var22="password = $(nut_quote "$SLAVEPASS")"
            set_line 6 /etc/nut/upsd.users "$var18"
            set_line 7 /etc/nut/upsd.users "$var19"
            set_line 9 /etc/nut/upsd.users "$var21"
            set_line 10 /etc/nut/upsd.users "$var22"
        fi
    fi

    if [ "$MANUAL" != "enable" ]; then
        write_upssched /etc/nut/upssched.conf /etc/nut/upsmon.conf
    fi

    manage_listen
    network_guard
    container_finish

    # save conf files to flash drive regardless of mode
    # also here in case someone directly modified files in /etc/nut
    # flash directory will be created if missing (shouldn't happen)

    if [ ! -d $PLGPATH/ups ]; then
        mkdir $PLGPATH/ups
    fi

    cp -rf /etc/nut/* $PLGPATH/ups/ >/dev/null 2>&1

    # re-create state directories if missing
    [ ! -d /var/state/ups ] && mkdir -p /var/state/ups
    [ ! -d /var/run/nut ] && mkdir -p /var/run/nut

    # update permissions
    if [ -d /etc/nut ]; then
        echo "Updating permissions for NUT..."
        chown root:nut /etc/nut
        chmod 750 /etc/nut
        chown root:nut /etc/nut/*
        chmod 640 /etc/nut/*
        chmod +x /etc/nut/*.sh
        chown root:nut /var/run/nut
        chmod 770 /var/run/nut
        chown root:nut /var/state/ups
        chmod 770 /var/state/ups
    fi

    # Link shutdown scripts for poweroff in rc.6
    if [ "$( grep -ic "/etc/rc.d/rc.nut restart_udev" /etc/rc.d/rc.6 )" -eq 0 ]; then
        echo "Adding UDEV lines to rc.6 for NUT..."
        awk '
        /remount,ro/ { last=NR }
        { lines[NR]=$0 }
        END {
            for (i=1; i<=NR; i++) {
                print lines[i]
                if (i==last) print "[ -x /etc/rc.d/rc.nut ] && /etc/rc.d/rc.nut restart_udev"
            }
        }' /etc/rc.d/rc.6 > /etc/rc.d/rc.6.new && cat /etc/rc.d/rc.6.new > /etc/rc.d/rc.6 && rm -f /etc/rc.d/rc.6.new
    fi

    if [ "$( grep -ic "/etc/rc.d/rc.nut shutdown" /etc/rc.d/rc.6 )" -eq 0 ]; then
        echo "Adding UPS shutdown lines to rc.6 for NUT..."
        awk '
        /# Now halt/ { last=NR }
        { lines[NR]=$0 }
        END {
            for (i=1; i<=NR; i++) {
                print lines[i]
                if (i==last) print "[ -x /etc/rc.d/rc.nut ] && /etc/rc.d/rc.nut shutdown"
            }
        }' /etc/rc.d/rc.6 > /etc/rc.d/rc.6.new && cat /etc/rc.d/rc.6.new > /etc/rc.d/rc.6 && rm -f /etc/rc.d/rc.6.new
    fi

    RESTARTSYSLOG="NO"

    # Handle backing up and restoring logs to and from the USB drive
    if [ "$SYSLOGBACKUP" == "enable" ]; then
        if [ "$( grep -ic "/etc/rc.d/rc.nut backup_logs" /etc/rc.d/rc.local_shutdown )" -eq 0 ]; then
            echo "Adding log backup line to rc.local_shutdown for NUT..."
            sed -i '/# Get time-out setting/i [ -x /etc/rc.d/rc.nut ] && /etc/rc.d/rc.nut backup_logs | logger -t "rc.nut"' /etc/rc.d/rc.local_shutdown
        fi

        # If none exist - restore any previous logs from the USB drive
        if [ "$SYSLOGMETHOD" == "file" ] || [ "$SYSLOGMETHOD" == "both" ]; then
            if [ ! -f /var/log/nut.log ] && [ -f /boot/logs/nut.log ]; then
                echo "Restoring previous NUT service logs from USB..."
                if ! mv -f /boot/logs/nut.log /var/log/nut.log; then
                    echo "Failed to restore previous NUT service logs from USB... move operation failed."
                    rm -f /boot/logs/nut.log; rm -f /var/log/nut.log
                else
                    chown root:root /var/log/nut.log
                    chmod 644 /var/log/nut.log
                fi
                RESTARTSYSLOG="YES"
            fi
        else
            [ -f /boot/logs/nut.log ] && rm -f /boot/logs/nut.log
        fi

        if [ "$SYSLOGFILTER" == "enable" ]; then
            if [ ! -f /var/log/nut-spam ] && [ -f /boot/logs/nut-spam ]; then
                echo "Restoring previous NUT spam logs from USB..."
                if ! mv -f /boot/logs/nut-spam /var/log/nut-spam; then
                    echo "Failed to restore previous NUT spam logs from USB... move operation failed."
                    rm -f /boot/logs/nut-spam; rm -f /var/log/nut-spam
                else
                    chown root:root /var/log/nut-spam
                    chmod 644 /var/log/nut-spam
                fi
                RESTARTSYSLOG="YES"
            fi
        else
            [ -f /boot/logs/nut-spam ] && rm -f /boot/logs/nut-spam
        fi

    else
        [ -f /boot/logs/nut.log ] && rm -f /boot/logs/nut.log
        [ -f /boot/logs/nut-spam ] && rm -f /boot/logs/nut-spam
    fi

    # NUT Rule-Based Repetitive Message Filtering (SYSLOG Anti-Spam Module)
    if [ "$SYSLOGFILTER" == "enable" ]; then
        if [ -f /etc/nut/xnut-nospam.conf ]; then
            if [ -f /etc/rsyslog.d/xnut-nospam.conf ] && [ ! -f /etc/rsyslog.d/98-nut-nospam.conf ]; then
                mv -f /etc/rsyslog.d/xnut-nospam.conf /etc/rsyslog.d/98-nut-nospam.conf
                chmod 644 /etc/rsyslog.d/98-nut-nospam.conf
                RESTARTSYSLOG="YES"
            fi
            if [ ! -f /etc/rsyslog.d/98-nut-nospam.conf ] || ! cmp -s /etc/nut/xnut-nospam.conf /etc/rsyslog.d/98-nut-nospam.conf; then
                echo "Adding NUT rule-based message filters to SYSLOG configuration..."
                cp -f /etc/nut/xnut-nospam.conf /etc/rsyslog.d/98-nut-nospam.conf
                chmod 644 /etc/rsyslog.d/98-nut-nospam.conf
                RESTARTSYSLOG="YES"
            fi
            if [ ! -f /etc/logrotate.d/nut-spam ] || ! cmp -s $DOCROOT/misc/nut-spam /etc/logrotate.d/nut-spam; then
                cp -f $DOCROOT/misc/nut-spam /etc/logrotate.d/nut-spam
                chmod 644 /etc/logrotate.d/nut-spam
                RESTARTSYSLOG="YES"
            fi
        fi
    else
        if [ -f /etc/rsyslog.d/98-nut-nospam.conf ]; then
            echo "Removing NUT rule-based message filters from SYSLOG configuration..."
            rm -f /etc/rsyslog.d/98-nut-nospam.conf
            RESTARTSYSLOG="YES"
        fi
        if [ -f /etc/rsyslog.d/xnut-nospam.conf ]; then
            echo "Removing NUT rule-based message filters from SYSLOG configuration..."
            rm -f /etc/rsyslog.d/xnut-nospam.conf
            RESTARTSYSLOG="YES"
        fi
        if [ -f /etc/logrotate.d/nut-spam ]; then
            rm -f /etc/logrotate.d/nut-spam
            RESTARTSYSLOG="YES"
        fi
    fi

    # Redirection for NUT Service Logs
    if [ "$SYSLOGMETHOD" == "file" ]; then
        if [ -f /etc/rsyslog.d/99-nut-to-both.conf ]; then
            rm -f /etc/rsyslog.d/99-nut-to-both.conf
            RESTARTSYSLOG="YES"
        fi
        if [ ! -f /etc/logrotate.d/nut ] || ! cmp -s $DOCROOT/misc/nut /etc/logrotate.d/nut; then
            cp -f $DOCROOT/misc/nut /etc/logrotate.d/nut
            chmod 644 /etc/logrotate.d/nut
            RESTARTSYSLOG="YES"
        fi
        if [ ! -f /etc/rsyslog.d/99-nut-to-file.conf ] || ! cmp -s $DOCROOT/misc/99-nut-to-file.conf /etc/rsyslog.d/99-nut-to-file.conf; then
            cp -f $DOCROOT/misc/99-nut-to-file.conf /etc/rsyslog.d/99-nut-to-file.conf
            chmod 644 /etc/rsyslog.d/99-nut-to-file.conf
            RESTARTSYSLOG="YES"
        fi
    elif [ "$SYSLOGMETHOD" == "both" ]; then
        if [ -f /etc/rsyslog.d/99-nut-to-file.conf ]; then
            rm -f /etc/rsyslog.d/99-nut-to-file.conf
            RESTARTSYSLOG="YES"
        fi
        if [ ! -f /etc/logrotate.d/nut ] || ! cmp -s $DOCROOT/misc/nut /etc/logrotate.d/nut; then
            cp -f $DOCROOT/misc/nut /etc/logrotate.d/nut
            chmod 644 /etc/logrotate.d/nut
            RESTARTSYSLOG="YES"
        fi
        if [ ! -f /etc/rsyslog.d/99-nut-to-both.conf ] || ! cmp -s $DOCROOT/misc/99-nut-to-both.conf /etc/rsyslog.d/99-nut-to-both.conf; then
            cp -f $DOCROOT/misc/99-nut-to-both.conf /etc/rsyslog.d/99-nut-to-both.conf
            chmod 644 /etc/rsyslog.d/99-nut-to-both.conf
            RESTARTSYSLOG="YES"
        fi
    else
        if [ -f /etc/logrotate.d/nut ]; then
            rm -f /etc/logrotate.d/nut
            RESTARTSYSLOG="YES"
        fi
        if [ -f /etc/rsyslog.d/99-nut-to-both.conf ]; then
            rm -f /etc/rsyslog.d/99-nut-to-both.conf
            RESTARTSYSLOG="YES"
        fi
        if [ -f /etc/rsyslog.d/99-nut-to-file.conf ]; then
            rm -f /etc/rsyslog.d/99-nut-to-file.conf
            RESTARTSYSLOG="YES"
        fi
    fi

    if [ "$RESTARTSYSLOG" == "YES" ]; then
        echo "Restarting SYSLOG daemon due to configurational changes for NUT..."
        sleep 1
        /etc/rc.d/rc.rsyslogd restart
        sleep 1
    fi

    write_batttest_cron

    # NUT Runtime Statistics Module
    /etc/rc.d/rc.nutstats check
}

case "$1" in
    shutdown) # shuts down the UPS driver
        if [ -f /etc/nut/killpower ]; then
            echo "NUT is shutting down the UPS inverter..."
            /usr/sbin/upsdrvctl -u root shutdown
        fi
        ;;
    start)  # starts everything (for a ups server box)
        sleep 1
        write_config
        sleep 1
        start
        container_settle
        ;;
    start_upsmon) # starts upsmon only (for a ups client box)
        sleep 1
        write_config
        sleep 1
        check_pidfiles
        start_upsmon
        ;;
    stop) # stops all UPS-related daemons
        sleep 1
        stop
        sleep 1
        write_config
        check_down
        ;;
    reload)
        sleep 1
        write_config
        sleep 1
        check_pidfiles
        if [ "$MODE" != "slave" ]; then
            start_driver
            sleep 1
            restart_upsd_off_network
            if [ -n "$UPSD_STOPPED_OFF_NETWORK" ]; then
                start_upsd
            else
                /usr/sbin/upsd -c reload
            fi
            container_settle
        fi
        /usr/sbin/upsmon -c reload
        ;;
    restart)
        sleep 1
        stop # with the old configuration: upsdrvctl stop must see the drivers that are running
        sleep 1
        write_config
        sleep 3
        start
        ;;
    restart_udev)
        if [ -f /etc/nut/killpower ]; then
            echo "Restarting udev for NUT to be able to shut the UPS inverter off..."
            /etc/rc.d/rc.udev start
            sleep 10
        fi
        ;;
    write_config)
        write_config
        ;;
    host_pids) # the pids of this server's own upsmon, upsd or drivers (not those in containers); false if none runs
        case "$2" in
            upsmon) host_pids "$UPSMON_BIN" ;;
            upsd) host_pids "$UPSD_BIN" ;;
            driver) host_pids "$DRIVERPATH/*" ;;
            *) echo "Usage: $0 host_pids {upsmon|upsd|driver}" >&2; exit 2 ;;
        esac
        ;;
    container_listen) # Docker has started (emhttpd event docker_started): upsd.conf, upsd.users and upsd only
        check_pidfiles
        manage_listen
        network_guard
        container_finish
        for f in upsd.conf upsd.users; do
            cmp -s "/etc/nut/$f" "$PLGPATH/ups/$f" || cp -f "/etc/nut/$f" "$PLGPATH/ups/$f" || echo "WARNING: $f could not be copied to the flash drive."
        done
        if [ "$MODE" != "slave" ] && host_pids "$UPSD_BIN" >/dev/null; then
            restart_upsd_off_network
            if [ -n "$UPSD_STOPPED_OFF_NETWORK" ]; then
                start_upsd
            else
                /usr/sbin/upsd -c reload
            fi
            container_settle
        fi
        ;;
    backup_logs)
        backup_logs
        ;;
    *)
    echo "Usage: $0 {start|start_upsmon|stop|shutdown|reload|restart|write_config|container_listen|host_pids}"
esac
