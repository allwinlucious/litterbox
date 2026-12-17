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
# Teammates and helpers share one right-hand column, evened out together.
printf '[{"id":1,"is_focused":true,"tabs":[{"id":1,"is_focused":true,"windows":[{"id":7,"is_focused":true,"lines":60,"columns":100,"cwd":"/tmp","user_vars":{}},{"id":8,"is_focused":false,"lines":52,"user_vars":{"tmux_team_of":"7"}},{"id":9,"is_focused":false,"lines":4,"user_vars":{"helper_of":"7","kpane_role":"run"}}]}]}]' > "$KLS"
: > "$KLOG"; KLAUNCH=10 "$ROOT/bin/kpane" run -- true >/dev/null 2>&1
grep -q 'resize-window --match id:8' "$KLOG" && ok shared_column_evened || bad shared_column_evened "$(grep -v ' ls' "$KLOG")"
# Teammate panes start with the lead's environment.
: > "$KLOG"; "$ROOT/tmux-shim/tmux" split-window -d -t %7 -h -- cat >/dev/null 2>&1
grep 'launch' "$KLOG" | grep -q -- '--copy-env' && ok teammate_keeps_env || bad teammate_keeps_env "$(grep launch "$KLOG")"
done_tests
