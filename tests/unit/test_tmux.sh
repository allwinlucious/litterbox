#!/bin/bash
# Unit tests for the tmux stand-in (tmux-shim/tmux) with the fake kitten.
. "$(dirname "$0")/lib.sh"
in_kitty
# window 7 (the lead) plus a tab of two teammate windows in session "team"
printf '[{"id":1,"is_focused":true,"tabs":[{"id":1,"is_focused":true,"windows":[{"id":7,"is_focused":true,"user_vars":{}}]},{"id":2,"is_focused":false,"windows":[{"id":8,"is_focused":false,"user_vars":{"tmux_team_of":"7","tmux_session":"team"}},{"id":9,"is_focused":false,"user_vars":{"tmux_team_of":"7","tmux_session":"team"}}]}]}]' > "$KLS"
for cmd in kill-window kill-session; do
  : > "$KLOG"
  "$ROOT/tmux-shim/tmux" "$cmd" -a -t team: >/dev/null 2>&1; rc=$?
  [ "$rc" != 0 ] && ! grep -q close-window "$KLOG" && ok "${cmd}_all_but_refused" || bad "${cmd}_all_but_refused" "rc=$rc $(cat "$KLOG")"
done
# kpane helpers join the teammates' column instead of splitting the lead.
printf '[{"id":1,"is_focused":true,"tabs":[{"id":1,"is_focused":true,"windows":[{"id":7,"is_focused":true,"user_vars":{}},{"id":8,"is_focused":false,"user_vars":{"tmux_team_of":"7"}}]}]}]' > "$KLS"
: > "$KLOG"; "$ROOT/bin/kpane" run -- true >/dev/null 2>&1
grep 'launch' "$KLOG" | grep -q -- 'id:8' && grep 'launch' "$KLOG" | grep -q hsplit && ok helper_joins_team_column ||
  bad helper_joins_team_column "$(grep launch "$KLOG")"
grep 'launch' "$KLOG" | grep -q -- '--copy-env' && ok helper_keeps_callers_env || bad helper_keeps_callers_env "$(grep launch "$KLOG")"
done_tests
