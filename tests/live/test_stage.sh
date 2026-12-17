#!/bin/bash
# Live tests for stage tabs. Run from a kitty window with remote control on.
#   bash tests/live/test_stage.sh tab     # Task 1: kpane tab / wait / stage-run
#   bash tests/live/test_stage.sh stage   # Task 2: the stage command
cd "$(dirname "$0")/../.." || exit 1
K=$PWD/bin/kpane STAGE=$PWD/bin/stage
pass=0 fail=0
ok()  { pass=$((pass+1)); echo "PASS $1"; }
bad() { fail=$((fail+1)); echo "FAIL $1: $2"; }
active_tab() { kitten @ ls | jq -c '[.[] | {os:.id, t:[.tabs[] | select(.is_active) | .id]}]'; }
win_var() { kitten @ ls | jq -r --argjson id "$1" ".[].tabs[].windows[] | select(.id==\$id) | .user_vars.$2 // empty"; }
exists() { kitten @ ls | jq -e --argjson id "$1" '[.[].tabs[].windows[] | select(.id==$id)] | length > 0' >/dev/null; }
stage_ids() { kitten @ ls | jq -r --arg me "$KITTY_WINDOW_ID" '.[].tabs[].windows[] | select(.user_vars.kpane_role=="stage" and .user_vars.helper_of==$me) | .id'; }
stages_before=" $(stage_ids | tr '\n' ' ') "    # stage tabs that were open before the tests: leave them
cleanup() { stage_ids | while read -r id; do
  case $stages_before in *" $id "*) ;; *) kitten @ close-window --match "id:$id" 2>/dev/null ;; esac; done; }
trap cleanup EXIT

tab_tests() {
  before=$(active_tab)
  id=$($K tab --stage t-pass --close-on-success -- true); $K wait "$id" --timeout 20; rc=$?
  sleep 0.5
  [ "$rc" = 0 ] && ! exists "$id" && ok pass_closes_tab || bad pass_closes_tab "rc=$rc exists=$(exists "$id" && echo yes)"
  [ "$(active_tab)" = "$before" ] && ok focus_unchanged || bad focus_unchanged "$before -> $(active_tab)"

  id=$($K tab --stage t-fail --close-on-success -- sh -c 'echo boom; exit 7'); $K wait "$id" --timeout 20; rc=$?
  sleep 0.5
  [ "$rc" = 7 ] && exists "$id" && [ "$(win_var "$id" agent_state)" = failed ] && ok fail_keeps_red_tab ||
    bad fail_keeps_red_tab "rc=$rc state=$(win_var "$id" agent_state)"
  $K read "$id" | grep -q boom && ok read_stage_tab || bad read_stage_tab "no boom"

  a=$($K tab --stage t-reuse -- sleep 30); b=$($K tab --stage t-reuse -- sleep 30)
  n=$(kitten @ ls | jq '[.[].tabs[].windows[] | select(.user_vars.kpane_stage=="t-reuse")] | length')
  $K wait "$a" --timeout 3; rc=$?
  [ "$n" = 1 ] && [ "$rc" = 125 ] && ok reuse_one_tab || bad reuse_one_tab "n=$n rc=$rc"

  $K wait "$b" --timeout 1; rc=$?
  [ "$rc" = 124 ] && ok wait_timeout_124 || bad wait_timeout_124 "rc=$rc"

  id=$($K tab --stage t-missing -- nosuchcmd-xyz); $K wait "$id" --timeout 20; rc=$?
  sleep 0.5
  [ "$rc" = 127 ] && exists "$id" && [ "$(win_var "$id" agent_state)" = failed ] && ok missing_command_127 ||
    bad missing_command_127 "rc=$rc state=$(win_var "$id" agent_state)"

  # kitty restarted: window ids start over, so results from an earlier kitty must not count
  next=$(( $(kitten @ ls | jq '[.[].tabs[].windows[].id] | max') + 1 ))
  SD=${XDG_STATE_HOME:-$HOME/.local/state}/litterbox/stages; mkdir -p "$SD"
  for i in 0 1 2 3 4 5; do echo 0 > "$SD/$((next+i)).exit"; echo "$KITTY_WINDOW_ID" > "$SD/$((next+i)).owner"; done
  id=$($K tab --stage t-stale -- sh -c 'sleep 3; exit 5'); $K wait "$id" --timeout 20; rc=$?
  for i in 0 1 2 3 4 5; do rm -f "$SD/$((next+i)).exit" "$SD/$((next+i)).owner"; done
  [ "$rc" = 5 ] && ok stale_result_ignored || bad stale_result_ignored "rc=$rc"

  h=$($K run -- sleep 5); $K wait "$h" --timeout 2; rc=$?; $K close "$h"
  [ "$rc" = 2 ] && ok wait_non_stage_2 || bad wait_non_stage_2 "rc=$rc"
}

stage_tests() {
  out=$(env -u KITTY_LISTEN_ON "$STAGE" lint -- sh -c 'echo inline-out; exit 3'); rc=$?
  [ "$rc" = 3 ] && [ "$out" = inline-out ] && ok inline_passthrough || bad inline_passthrough "rc=$rc out=$out"

  out=$(KITTY_LISTEN_ON=unix:/nonexistent "$STAGE" lint -- sh -c 'echo stale-out'); rc=$?
  [ "$rc" = 0 ] && [ "$out" = stale-out ] && ok stale_env_inline || bad stale_env_inline "rc=$rc out=$out"

  out=$("$STAGE" "unit tests" -- sh -c 'printf "\033[31mred-text\033[0m\n"; exit 4'); rc=$?
  [ "$rc" = 4 ] && echo "$out" | grep -qx 'red-text' && ok tab_exit_and_tail || bad tab_exit_and_tail "rc=$rc out=$out"
  t=$(kitten @ ls | jq -r '.[].tabs[] | select(any(.windows[]; .user_vars.kpane_stage=="unit tests")) | .title')
  [ "$t" = "unit tests · $(basename "$(git rev-parse --show-toplevel 2>/dev/null || pwd)")" ] && ok tab_title || bad tab_title "$t"

  out=$(FOO_STAGE=bar "$STAGE" envtest -- sh -c 'echo "foo=$FOO_STAGE"'); rc=$?
  [ "$rc" = 0 ] && echo "$out" | grep -qx 'foo=bar' && ok env_forwarded || bad env_forwarded "rc=$rc out=$out"

  out=$("$STAGE" progress -- sh -c 'printf "10%%\r50%%\r100%%\r\ndone\r\n"'); rc=$?
  [ "$(echo "$out" | head -2 | tr '\n' '|')" = "100%|done|" ] && ok cr_progress || bad cr_progress "$(echo "$out" | od -c | head -3)"

  ( "$STAGE" lint --timeout & p=$!; sleep 3; kill $p 2>/dev/null && exit 99; wait $p ); rc=$?
  [ "$rc" = 2 ] && ok timeout_missing_value || bad timeout_missing_value "rc=$rc (99 = hung)"

  "$STAGE" plan >/dev/null
  t=$(kitten @ ls | jq -r --argjson me "$KITTY_WINDOW_ID" '.[].tabs[] | select(any(.windows[]; .id==$me)) | .title')
  [ "${t%% ·*}" = plan ] && ok lead_stage_title || bad lead_stage_title "$t"
  "$STAGE" --done
  t=$(kitten @ ls | jq -r --argjson me "$KITTY_WINDOW_ID" '.[].tabs[] | select(any(.windows[]; .id==$me)) | .title')
  [ "${t%% ·*}" != plan ] && ok lead_stage_done || bad lead_stage_done "$t"
}

case $1 in tab) tab_tests ;; stage) stage_tests ;; *) tab_tests; stage_tests ;; esac
echo "$pass passed, $fail failed"; [ "$fail" = 0 ]
