# shellcheck shell=bash disable=SC2034
# Shared helpers for unit tests: a fake `kitten` that records calls.
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
pass=0 fail=0
ok()  { pass=$((pass+1)); echo "PASS $1"; }
bad() { fail=$((fail+1)); echo "FAIL $1: $2"; }
done_tests() { echo "$pass passed, $fail failed"; [ "$fail" = 0 ]; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
cat > "$T/bin/kitten" <<'KEOF'
#!/bin/bash
[ -n "$KSLOW" ] && sleep "$KSLOW"
echo "$*" >> "$KLOG"
[ "$2" = ls ] && cat "$KLS"
[ "$2" = launch ] && echo "${KLAUNCH:-9}"
exit 0
KEOF
chmod +x "$T/bin/kitten"
# a fixed PATH, so a kpane installed on this machine doesn't change what tests see
export LITTERBOX_SYNC=1 KLOG=$T/kitten.log KLS=$T/ls.json PATH="$T/bin:/usr/bin:/bin"
# one OS window, one tab, window 7 (this agent) not focused
fake_ls() { # agent_state of window 7
  printf '[{"id":1,"is_focused":false,"tabs":[{"id":1,"is_focused":true,"windows":[{"id":7,"is_focused":false,"user_vars":{%s}}]}]}]' \
    "${1:+\"agent_state\":\"$1\"}" > "$KLS"
}
fake_ls ""
in_kitty()  { export KITTY_WINDOW_ID=7 KITTY_LISTEN_ON=unix:/tmp/fake KITTY_PID=1; : > "$KLOG"; }
out_kitty() { unset KITTY_WINDOW_ID KITTY_LISTEN_ON KITTY_PID; : > "$KLOG"; }
HOOK=$ROOT/hooks/litterbox-hook
