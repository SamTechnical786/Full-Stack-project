#!/usr/bin/env bash
#
# Smoke tests for health-check.sh — quick sanity checks, no root needed.
# Run from anywhere:  bash tests/smoke.sh
# Exits 0 when everything passes, 1 on the first failure.

set -u

# Find the project root (the folder above tests/), wherever we were called from.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/health-check.sh"

fail() {
    echo "FAIL: $1" >&2
    exit 1
}

pass() {
    echo "PASS: $1"
}

# 1. The script exists and is valid Bash.
[ -f "$SCRIPT" ] || fail "health-check.sh not found at $SCRIPT"
bash -n "$SCRIPT" || fail "bash -n reported a syntax error"
pass "syntax check (bash -n)"

# 2. --help prints usage and exits 0.
HELP_OUT="$(bash "$SCRIPT" --help)" || fail "--help exited non-zero"
case "$HELP_OUT" in
    *"Usage:"*) pass "--help prints usage" ;;
    *)          fail "--help output has no Usage line" ;;
esac

# 3. Normal run produces the main sections.
#    Exit 0 (healthy) and 1 (warnings) are both acceptable on a real machine.
REPORT_OUT="$(bash "$SCRIPT" --no-color)"
REPORT_CODE=$?
[ "$REPORT_CODE" -le 1 ] || fail "normal run exited with $REPORT_CODE"
for section in "Load" "Memory" "Disk" "Open ports" "Failed SSH logins" "Top processes" "Status:"; do
    case "$REPORT_OUT" in
        *"$section"*) ;;
        *) fail "report is missing section: $section" ;;
    esac
done
pass "text report has all sections (exit $REPORT_CODE)"

# 4. --no-color output contains no ANSI escape codes.
if printf '%s' "$REPORT_OUT" | grep -q "$(printf '\033')"; then
    fail "--no-color output still contains ANSI escape codes"
fi
pass "--no-color has no ANSI codes"

# 5. --json output is valid JSON with the expected top-level keys.
JSON_OUT="$(bash "$SCRIPT" --json)"
JSON_CODE=$?
[ "$JSON_CODE" -le 1 ] || fail "--json run exited with $JSON_CODE"
if command -v python3 >/dev/null 2>&1; then
    printf '%s' "$JSON_OUT" | python3 -m json.tool >/dev/null \
        || fail "--json output is not valid JSON"
    printf '%s' "$JSON_OUT" | python3 -c '
import json, sys
data = json.load(sys.stdin)
for key in ["hostname", "os", "uptime_seconds", "load", "memory", "disk",
            "open_ports", "ssh", "top_processes", "status"]:
    assert key in data, f"missing key: {key}"
assert data["status"] in ("ok", "warning", "critical")
' || fail "--json output is missing expected keys"
    pass "--json is valid and has expected keys"
else
    echo "SKIP: python3 not found, JSON validation skipped"
fi

# 6. Unknown options are a usage error (exit 2), not a crash.
bash "$SCRIPT" --definitely-not-an-option >/dev/null 2>&1
UNKNOWN_CODE=$?
[ "$UNKNOWN_CODE" -eq 2 ] || fail "unknown option exited $UNKNOWN_CODE, expected 2"
pass "unknown option exits 2"

echo "All smoke tests passed."
