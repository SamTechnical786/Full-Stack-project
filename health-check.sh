#!/usr/bin/env bash
#
# health-check.sh — a small Linux server health-check tool.
#
# Shows disk, memory, load/uptime, open ports, failed SSH logins and the
# top processes, in a readable report or as JSON (--json) for scripts and
# monitoring. Works without root: anything it cannot read is reported as
# "unavailable" instead of failing.
#
# Exit codes:
#   0  healthy (no warnings)
#   1  warnings or critical issues found (disk/memory pressure, high load)
#   2  usage error (unknown option)
#
# Author: Sameer Mohammed — MIT licensed, see LICENSE.

# -u: treat unset variables as errors (catches typos).
# We deliberately do NOT use -e: one failing check should not kill the report.
set -u

VERSION="1.0.0"

# ---------------------------------------------------------------------------
# Options
# ---------------------------------------------------------------------------
JSON=0
USE_COLOR=1

usage() {
    cat <<'EOF'
Usage: health-check.sh [OPTIONS]

A small Linux server health check: disk, memory, load/uptime, open ports,
failed SSH logins and top processes. Works without root.

Options:
  --json       Output machine-readable JSON instead of the text report
  --no-color   Disable coloured output (also honoured: NO_COLOR env var)
  -h, --help   Show this help and exit
  --version    Show version and exit

Exit codes:
  0  healthy
  1  warnings or critical issues found
  2  usage error

Examples:
  ./health-check.sh
  ./health-check.sh --no-color
  ./health-check.sh --json | jq .disk
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --json)     JSON=1 ;;
        --no-color) USE_COLOR=0 ;;
        -h|--help)  usage; exit 0 ;;
        --version)  echo "health-check.sh $VERSION"; exit 0 ;;
        *)
            echo "health-check.sh: unknown option: $1" >&2
            echo "Try './health-check.sh --help'." >&2
            exit 2
            ;;
    esac
    shift
done

# Colours only when writing to a terminal, --no-color was not given, and the
# NO_COLOR convention (https://no-color.org) is not set.
if [ "$USE_COLOR" -eq 0 ] || [ -n "${NO_COLOR:-}" ] || [ ! -t 1 ] || [ "$JSON" -eq 1 ]; then
    C_RESET="" C_BOLD="" C_GREEN="" C_YELLOW="" C_RED="" C_CYAN=""
else
    C_RESET=$'\033[0m'
    C_BOLD=$'\033[1m'
    C_GREEN=$'\033[32m'
    C_YELLOW=$'\033[33m'
    C_RED=$'\033[31m'
    C_CYAN=$'\033[36m'
fi

# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------

# Escape a string so it can sit safely inside JSON double quotes.
json_escape() {
    local s="$1"
    s=${s//\\/\\\\}        # backslash first
    s=${s//\"/\\\"}        # then double quotes
    s=${s//$'\n'/\\n}
    s=${s//$'\r'/\\r}
    s=${s//$'\t'/\\t}
    printf '%s' "$s"
}

# Print a number, or null when empty/non-numeric (for JSON fields).
json_num() {
    case "$1" in
        ''|*[!0-9.-]*) printf 'null' ;;
        *)             printf '%s' "$1" ;;
    esac
}

# Human-friendly duration from seconds, e.g. 90061 -> "1d 1h 1m".
human_uptime() {
    local total="$1" d h m
    d=$(( total / 86400 ))
    h=$(( (total % 86400) / 3600 ))
    m=$(( (total % 3600) / 60 ))
    if [ "$d" -gt 0 ]; then
        printf '%dd %dh %dm' "$d" "$h" "$m"
    elif [ "$h" -gt 0 ]; then
        printf '%dh %dm' "$h" "$m"
    else
        printf '%dm' "$m"
    fi
}

# Overall status starts healthy; checks below can raise it.
# 0 = ok, 1 = warning, 2 = critical
STATUS_LEVEL=0
raise_status() {
    if [ "$1" -gt "$STATUS_LEVEL" ]; then
        STATUS_LEVEL="$1"
    fi
}

# Colour + label for a usage percentage: green <80, yellow 80-89, red >=90.
pct_colour() {
    if [ "$1" -ge 90 ]; then
        printf '%s' "$C_RED"
    elif [ "$1" -ge 80 ]; then
        printf '%s' "$C_YELLOW"
    else
        printf '%s' "$C_GREEN"
    fi
}

# Raise overall status from a usage percentage using the same thresholds.
pct_status() {
    if [ "$1" -ge 90 ]; then
        raise_status 2
    elif [ "$1" -ge 80 ]; then
        raise_status 1
    fi
}

# ---------------------------------------------------------------------------
# Collect: system basics
# ---------------------------------------------------------------------------
HOSTNAME_VAL="$(hostname 2>/dev/null || echo unknown)"
KERNEL_VAL="$(uname -r 2>/dev/null || echo unknown)"

OS_VAL="unknown"
if [ -r /etc/os-release ]; then
    # PRETTY_NAME="Ubuntu 24.04 LTS" -> Ubuntu 24.04 LTS
    OS_VAL="$(sed -n 's/^PRETTY_NAME=//p' /etc/os-release | head -n 1 | tr -d '"')"
    [ -n "$OS_VAL" ] || OS_VAL="unknown"
fi

CPU_CORES="$(nproc 2>/dev/null || echo 1)"

UPTIME_SECONDS=0
if [ -r /proc/uptime ]; then
    # /proc/uptime: "123456.78 98765.43" — first field is uptime seconds.
    UPTIME_SECONDS="$(awk '{printf "%d", $1}' /proc/uptime)"
fi

LOAD_1="0" LOAD_5="0" LOAD_15="0"
if [ -r /proc/loadavg ]; then
    read -r LOAD_1 LOAD_5 LOAD_15 _ < /proc/loadavg
fi

# High load: 1-minute load more than twice the core count is a warning.
LOAD_WARN="$(awk -v ld="$LOAD_1" -v cores="$CPU_CORES" \
    'BEGIN { print (ld > cores * 2) ? 1 : 0 }')"
[ "$LOAD_WARN" -eq 1 ] && raise_status 1

# ---------------------------------------------------------------------------
# Collect: memory (from /proc/meminfo; no root needed)
# ---------------------------------------------------------------------------
MEM_TOTAL_KB=0 MEM_AVAILABLE_KB=0
if [ -r /proc/meminfo ]; then
    MEM_TOTAL_KB="$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)"
    MEM_AVAILABLE_KB="$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)"
fi
MEM_USED_KB=$(( MEM_TOTAL_KB - MEM_AVAILABLE_KB ))
MEM_USED_PCT=0
if [ "$MEM_TOTAL_KB" -gt 0 ]; then
    MEM_USED_PCT=$(( MEM_USED_KB * 100 / MEM_TOTAL_KB ))
fi
pct_status "$MEM_USED_PCT"

# ---------------------------------------------------------------------------
# Collect: root disk (df -P gives stable, one-line-per-filesystem output)
# ---------------------------------------------------------------------------
DISK_FS="unknown" DISK_MOUNT="/" DISK_SIZE_KB=0 DISK_USED_KB=0
DISK_AVAIL_KB=0 DISK_USED_PCT=0
DISK_LINE="$(df -P / 2>/dev/null | tail -n 1)"
if [ -n "$DISK_LINE" ]; then
    # Fields: Filesystem 1024-blocks Used Available Capacity Mounted-on
    read -r DISK_FS DISK_SIZE_KB DISK_USED_KB DISK_AVAIL_KB DISK_PCT_RAW DISK_MOUNT <<EOF
$DISK_LINE
EOF
    DISK_USED_PCT="${DISK_PCT_RAW%\%}"
    case "$DISK_USED_PCT" in ''|*[!0-9]*) DISK_USED_PCT=0 ;; esac
fi
pct_status "$DISK_USED_PCT"

# ---------------------------------------------------------------------------
# Collect: open (listening) ports via ss, falling back to netstat.
# PORTS holds one "protocol address port" triple per line, de-duplicated.
# ---------------------------------------------------------------------------
PORTS=""
PORTS_SOURCE="unavailable"
if command -v ss >/dev/null 2>&1; then
    PORTS_SOURCE="ss"
    # ss -tuln columns: Netid State Recv-Q Send-Q Local-Address:Port Peer...
    PORTS="$(ss -tuln 2>/dev/null | awk 'NR > 1 {
        addr = $5
        port = addr
        sub(/.*:/, "", port)          # keep only the part after the last :
        sub(/:[^:]*$/, "", addr)      # keep only the address part
        if (port ~ /^[0-9]+$/) print $1, addr, port
    }' | sort -u)"
elif command -v netstat >/dev/null 2>&1; then
    PORTS_SOURCE="netstat"
    # netstat -tuln columns: Proto Recv-Q Send-Q Local-Address Foreign State
    PORTS="$(netstat -tuln 2>/dev/null | awk 'NR > 2 {
        addr = $4
        port = addr
        sub(/.*:/, "", port)
        sub(/:[^:]*$/, "", addr)
        if (port ~ /^[0-9]+$/) print $1, addr, port
    }' | sort -u)"
fi
if [ -n "$PORTS" ]; then
    PORT_COUNT="$(printf '%s\n' "$PORTS" | wc -l)"
    PORT_COUNT="${PORT_COUNT//[[:space:]]/}"
else
    PORT_COUNT=0
fi

# ---------------------------------------------------------------------------
# Collect: failed SSH logins.
# Preferred: systemd journal, last 24 hours. Fallback: auth log files.
# Without permission this stays "unavailable" — that is expected, not an error.
# ---------------------------------------------------------------------------
SSH_FAILED_COUNT=""
SSH_SOURCE="unavailable"
if command -v journalctl >/dev/null 2>&1; then
    # Only trust journalctl if it actually returns data for us.
    if journalctl --no-pager -n 1 >/dev/null 2>&1; then
        SSH_FAILED_COUNT="$(journalctl --no-pager --since "24 hours ago" \
            _COMM=sshd 2>/dev/null | grep -c "Failed password" || true)"
        SSH_SOURCE="journalctl (last 24h)"
    fi
fi
if [ -z "$SSH_FAILED_COUNT" ]; then
    for logfile in /var/log/auth.log /var/log/secure; do
        if [ -r "$logfile" ]; then
            SSH_FAILED_COUNT="$(grep -c "Failed password" "$logfile" 2>/dev/null || true)"
            SSH_SOURCE="$logfile (whole file)"
            break
        fi
    done
fi
case "$SSH_FAILED_COUNT" in ''|*[!0-9]*) SSH_FAILED_COUNT="" ;; esac

# ---------------------------------------------------------------------------
# Collect: top processes by CPU.
# ps -eo gives clean columns: PID %CPU %MEM COMMAND (no arguments, no spaces).
# ---------------------------------------------------------------------------
TOP_PROCESSES=""
if command -v ps >/dev/null 2>&1; then
    TOP_PROCESSES="$(ps -eo pid,%cpu,%mem,comm --sort=-%cpu 2>/dev/null \
        | tail -n +2 | head -n 5)"
fi

# ---------------------------------------------------------------------------
# Overall status label
# ---------------------------------------------------------------------------
case "$STATUS_LEVEL" in
    2) STATUS_LABEL="critical" ;;
    1) STATUS_LABEL="warning" ;;
    *) STATUS_LABEL="ok" ;;
esac

# ---------------------------------------------------------------------------
# Output: JSON
# ---------------------------------------------------------------------------
if [ "$JSON" -eq 1 ]; then
    # Build the ports array: [{"protocol":"tcp","address":"0.0.0.0","port":22}, ...]
    PORTS_JSON=""
    if [ -n "$PORTS" ]; then
        while read -r proto addr port; do
            [ -n "$proto" ] || continue
            [ -n "$PORTS_JSON" ] && PORTS_JSON="$PORTS_JSON,"
            PORTS_JSON="$PORTS_JSON{\"protocol\":\"$(json_escape "$proto")\",\"address\":\"$(json_escape "$addr")\",\"port\":$(json_num "$port")}"
        done <<EOF
$PORTS
EOF
    fi

    # Build the top-processes array.
    PROCS_JSON=""
    if [ -n "$TOP_PROCESSES" ]; then
        while read -r pid cpu mem comm; do
            [ -n "$pid" ] || continue
            [ -n "$PROCS_JSON" ] && PROCS_JSON="$PROCS_JSON,"
            PROCS_JSON="$PROCS_JSON{\"pid\":$(json_num "$pid"),\"cpu_percent\":$(json_num "$cpu"),\"mem_percent\":$(json_num "$mem"),\"command\":\"$(json_escape "$comm")\"}"
        done <<EOF
$TOP_PROCESSES
EOF
    fi

    if [ -n "$SSH_FAILED_COUNT" ]; then
        SSH_JSON="{\"available\":true,\"failed_logins\":$SSH_FAILED_COUNT,\"source\":\"$(json_escape "$SSH_SOURCE")\"}"
    else
        SSH_JSON="{\"available\":false,\"failed_logins\":null,\"source\":\"unavailable\"}"
    fi

    cat <<EOF
{
  "hostname": "$(json_escape "$HOSTNAME_VAL")",
  "os": "$(json_escape "$OS_VAL")",
  "kernel": "$(json_escape "$KERNEL_VAL")",
  "uptime_seconds": $UPTIME_SECONDS,
  "load": {"1m": $(json_num "$LOAD_1"), "5m": $(json_num "$LOAD_5"), "15m": $(json_num "$LOAD_15"), "cpu_cores": $(json_num "$CPU_CORES")},
  "memory": {"total_kb": $MEM_TOTAL_KB, "used_kb": $MEM_USED_KB, "available_kb": $MEM_AVAILABLE_KB, "used_percent": $MEM_USED_PCT},
  "disk": {"filesystem": "$(json_escape "$DISK_FS")", "mount": "$(json_escape "$DISK_MOUNT")", "size_kb": $(json_num "$DISK_SIZE_KB"), "used_kb": $(json_num "$DISK_USED_KB"), "available_kb": $(json_num "$DISK_AVAIL_KB"), "used_percent": $DISK_USED_PCT},
  "open_ports": {"source": "$(json_escape "$PORTS_SOURCE")", "count": $PORT_COUNT, "ports": [$PORTS_JSON]},
  "ssh": $SSH_JSON,
  "top_processes": [$PROCS_JSON],
  "status": "$STATUS_LABEL"
}
EOF
    [ "$STATUS_LEVEL" -eq 0 ] && exit 0 || exit 1
fi

# ---------------------------------------------------------------------------
# Output: human-readable report
# ---------------------------------------------------------------------------
section() {
    printf '\n%s%s%s\n' "$C_CYAN$C_BOLD" "$1" "$C_RESET"
}

printf '%sServer Health Check%s — %s\n' "$C_BOLD" "$C_RESET" "$HOSTNAME_VAL"
printf 'OS: %s | Kernel: %s | Uptime: %s\n' \
    "$OS_VAL" "$KERNEL_VAL" "$(human_uptime "$UPTIME_SECONDS")"

section "Load"
printf '  Load average: %s (1m)  %s (5m)  %s (15m)  on %s CPU core(s)\n' \
    "$LOAD_1" "$LOAD_5" "$LOAD_15" "$CPU_CORES"
if [ "$LOAD_WARN" -eq 1 ]; then
    printf '  %sWarning: load is more than twice the core count.%s\n' \
        "$C_YELLOW" "$C_RESET"
fi

section "Memory"
printf '  Used: %s%d%%%s  (%d MB used of %d MB, %d MB available)\n' \
    "$(pct_colour "$MEM_USED_PCT")" "$MEM_USED_PCT" "$C_RESET" \
    $(( MEM_USED_KB / 1024 )) $(( MEM_TOTAL_KB / 1024 )) \
    $(( MEM_AVAILABLE_KB / 1024 ))

section "Disk ($DISK_MOUNT)"
printf '  Used: %s%d%%%s  (%d GB used of %d GB on %s)\n' \
    "$(pct_colour "$DISK_USED_PCT")" "$DISK_USED_PCT" "$C_RESET" \
    $(( DISK_USED_KB / 1048576 )) $(( DISK_SIZE_KB / 1048576 )) "$DISK_FS"

section "Open ports ($PORT_COUNT listening, via $PORTS_SOURCE)"
if [ -n "$PORTS" ]; then
    printf '%s\n' "$PORTS" | while read -r proto addr port; do
        printf '  %-5s %s:%s\n' "$proto" "$addr" "$port"
    done
else
    printf '  None found, or ss/netstat is not available.\n'
fi

section "Failed SSH logins"
if [ -n "$SSH_FAILED_COUNT" ]; then
    printf '  %s failed login attempt(s) [%s]\n' "$SSH_FAILED_COUNT" "$SSH_SOURCE"
else
    printf '  Unavailable (no permission to read SSH logs — try sudo, or check journal access).\n'
fi

section "Top processes (by CPU)"
if [ -n "$TOP_PROCESSES" ]; then
    printf '  %6s %6s %6s  %s\n' "PID" "%CPU" "%MEM" "COMMAND"
    printf '%s\n' "$TOP_PROCESSES" | while read -r pid cpu mem comm; do
        printf '  %6s %6s %6s  %s\n' "$pid" "$cpu" "$mem" "$comm"
    done
else
    printf '  Unavailable (ps not found).\n'
fi

printf '\n'
case "$STATUS_LEVEL" in
    2) printf '%sStatus: CRITICAL — check disk/memory above.%s\n' "$C_RED$C_BOLD" "$C_RESET" ;;
    1) printf '%sStatus: WARNING — something needs attention above.%s\n' "$C_YELLOW$C_BOLD" "$C_RESET" ;;
    *) printf '%sStatus: OK — everything looks healthy.%s\n' "$C_GREEN$C_BOLD" "$C_RESET" ;;
esac

[ "$STATUS_LEVEL" -eq 0 ] && exit 0 || exit 1
