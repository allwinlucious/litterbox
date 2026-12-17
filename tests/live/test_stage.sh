#!/bin/bash
# Live tests for stage tabs. Run from a kitty window with remote control on.
#   bash tests/live/test_stage.sh tab     # Task 1: kpane tab / wait / stage-run
#   bash tests/live/test_stage.sh stage   # Task 2: the stage command
#   bash tests/live/test_stage.sh panel   # panels in stage tabs
cd "$(dirname "$0")/../.." || exit 1
K=$PWD/bin/kpane STAGE=$PWD/bin/stage
pass=0 fail=0
ok()  { pass=$((pass+1)); echo "PASS $1"; }
bad() { fail=$((fail+1)); echo "FAIL $1: $2"; }
active_tab() { kitten @ ls | jq -c '[.[] | {os:.id, t:[.tabs[] | select(.is_active) | .id]}]'; }
win_var() { kitten @ ls | jq -r --argjson id "$1" ".[].tabs[].windows[] | select(.id==\$id) | .user_vars.$2 // empty"; }
exists() { kitten @ ls | jq -e --argjson id "$1" '[.[].tabs[].windows[] | select(.id==$id)] | length > 0' >/dev/null; }
# Every window this run opens is written down, and only those are counted or closed:
# other work in this kitty, even from the same window, is never touched.
IDS=$(mktemp)
kt() { local id; id=$("$K" tab "$@") || return; echo "$id" >> "$IDS"; echo "$id"; }   # kpane tab, remembered
st() { # stage ARGS..., remembering the tab it opened
  local err rc; err=$(mktemp); "$STAGE" "$@" 2>"$err"; rc=$?
  sed -n 's/.*running in kitty tab (window \([0-9]*\)).*/\1/p' "$err" >> "$IDS"; rm -f "$err"; return $rc
}
cleanup() {
  while read -r id; do   # the window, and any panel it left behind
    kitten @ close-window --ignore-no-match --match "id:$id or var:helper_of=^$id\$" 2>/dev/null
  done < "$IDS"; rm -f "$IDS"
}
trap cleanup EXIT

tab_tests() {
  before=$(active_tab)
  id=$(kt --stage t-pass --close-on-success -- true); $K wait "$id" --timeout 20; rc=$?
  sleep 0.5
  [ "$rc" = 0 ] && ! exists "$id" && ok pass_closes_tab || bad pass_closes_tab "rc=$rc exists=$(exists "$id" && echo yes)"
  [ "$(active_tab)" = "$before" ] && ok focus_unchanged || bad focus_unchanged "$before -> $(active_tab)"

  id=$(kt --stage t-fail --close-on-success -- sh -c 'echo boom; exit 7'); $K wait "$id" --timeout 20; rc=$?
  sleep 0.5
  [ "$rc" = 7 ] && exists "$id" && [ "$(win_var "$id" agent_state)" = failed ] && ok fail_keeps_red_tab ||
    bad fail_keeps_red_tab "rc=$rc state=$(win_var "$id" agent_state)"
  $K read "$id" | grep -q boom && ok read_stage_tab || bad read_stage_tab "no boom"

  a=$(kt --stage t-reuse -- sleep 30); b=$(kt --stage t-reuse -- sleep 30)
  n=$(kitten @ ls | jq '[.[].tabs[].windows[] | select(.user_vars.kpane_stage=="t-reuse")] | length')
  $K wait "$a" --timeout 3; rc=$?
  [ "$n" = 1 ] && [ "$rc" = 125 ] && ok reuse_one_tab || bad reuse_one_tab "n=$n rc=$rc"

  $K wait "$b" --timeout 1; rc=$?
  [ "$rc" = 124 ] && ok wait_timeout_124 || bad wait_timeout_124 "rc=$rc"

  id=$(kt --stage t-missing -- nosuchcmd-xyz); $K wait "$id" --timeout 20; rc=$?
  sleep 0.5
  [ "$rc" = 127 ] && exists "$id" && [ "$(win_var "$id" agent_state)" = failed ] && ok missing_command_127 ||
    bad missing_command_127 "rc=$rc state=$(win_var "$id" agent_state)"

  # kitty restarted: window ids start over, so results from an earlier kitty must not count
  next=$(( $(kitten @ ls | jq '[.[].tabs[].windows[].id] | max') + 1 ))
  SD=${XDG_STATE_HOME:-$HOME/.local/state}/litterbox/stages; mkdir -p "$SD"
  for i in 0 1 2 3 4 5; do echo 0 > "$SD/$((next+i)).exit"; echo "$KITTY_WINDOW_ID" > "$SD/$((next+i)).owner"; done
  id=$(kt --stage t-stale -- sh -c 'sleep 3; exit 5'); $K wait "$id" --timeout 20; rc=$?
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

  out=$(st "unit tests" -- sh -c 'printf "\033[31mred-text\033[0m\n"; exit 4'); rc=$?
  [ "$rc" = 4 ] && echo "$out" | grep -qx 'red-text' && ok tab_exit_and_tail || bad tab_exit_and_tail "rc=$rc out=$out"
  t=$(kitten @ ls | jq -r '.[].tabs[] | select(any(.windows[]; .user_vars.kpane_stage=="unit tests")) | .title')
  [ "$t" = "unit tests · $(basename "$(git rev-parse --show-toplevel 2>/dev/null || pwd)")" ] && ok tab_title || bad tab_title "$t"

  out=$(FOO_STAGE=bar st envtest -- sh -c 'echo "foo=$FOO_STAGE"'); rc=$?
  [ "$rc" = 0 ] && echo "$out" | grep -qx 'foo=bar' && ok env_forwarded || bad env_forwarded "rc=$rc out=$out"

  out=$(st progress -- sh -c 'printf "10%%\r50%%\r100%%\r\ndone\r\n"'); rc=$?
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

# Panels are counted by the stage windows this run opened, even after those windows are gone.
panels_of() { # WINDOW_ID...: titles of the panels beside them
  kitten @ ls | jq -r --arg ids " $* " '.[].tabs[].windows[] | select(.user_vars.kpane_role=="panel" and (.user_vars.helper_of as $h | $ids | contains(" " + $h + " "))) | .title' | sort | tr '\n' ' '; }
# shellcheck disable=SC2046  # one window id per line: splitting is the point
our_panels() { panels_of $(cat "$IDS") | wc -w | tr -d ' '; }
last() { tail -1 "$IDS"; }
panel_tests() {
  before=$(active_tab)
  st p-open-$$ --timeout 3 --panel "one=sleep 60" --panel "two=echo x=y; sleep 60" -- sleep 60 >/dev/null
  first=$(last)
  [ "$(panels_of "$first")" = "one two " ] && ok panels_open_in_stage_tab || bad panels_open_in_stage_tab "$(panels_of "$first")"
  [ "$(active_tab)" = "$before" ] && ok focus_unchanged_with_panels || bad focus_unchanged_with_panels "$(active_tab)"
  st p-open-$$ --timeout 2 --panel "three=sleep 60" -- sleep 60 >/dev/null; sleep 1
  [ "$(panels_of "$(last)")" = "three " ] && [ "$(panels_of "$first")" = "" ] && [ "$(our_panels)" = 1 ] && ok panels_replaced_with_stage || bad panels_replaced_with_stage "$(panels_of "$(last)") / old: $(panels_of "$first")"
  kitten @ close-window --match "id:$(last)"; sleep 2
  [ "$(our_panels)" = 0 ] && ok panels_close_with_stage_window || bad panels_close_with_stage_window "$(our_panels) left"

  st p-pass-$$ --panel "one=sleep 60" -- sleep 2 >/dev/null; rc=$?; sleep 1.5
  [ "$rc" = 0 ] && [ "$(our_panels)" = 0 ] && ok panels_close_on_success || bad panels_close_on_success "rc=$rc $(our_panels) left"
  st p-fast-$$ --panel "one=sleep 60" --panel "two=sleep 60" -- true >/dev/null; rc=$?; sleep 1.5
  [ "$rc" = 0 ] && [ "$(our_panels)" = 0 ] && ok fast_stage_leaves_no_panels || bad fast_stage_leaves_no_panels "rc=$rc $(our_panels) left"
  st p-fail-$$ --panel "one=sleep 60" --panel "ended=echo bye" -- sh -c 'sleep 1; exit 6' >/dev/null; rc=$?; sleep 1
  [ "$rc" = 6 ] && [ "$(panels_of "$(last)")" = "ended one " ] && ok panels_stay_on_failure || bad panels_stay_on_failure "rc=$rc $(panels_of "$(last)")"
  st p-broken-$$ --panel "bad=nosuchcmd-xyz" -- sh -c 'sleep 1; exit 5' >/dev/null; rc=$?
  [ "$rc" = 5 ] && ok broken_panel_keeps_exit_code || bad broken_panel_keeps_exit_code "rc=$rc"

  # A stage an agent does itself, in a throwaway window, so the caller's own panels and title stay.
  h=$("$K" run --title own-panels -- bash -c "\"$STAGE\" p-own-$$ --panel 'mine=sleep 60'; sleep 4; \"$STAGE\" p-own2-$$ --panel 'mine2=sleep 60'; sleep 4; \"$STAGE\" --done; sleep 30")
  echo "$h" >> "$IDS"
  sleep 2; a=$(panels_of "$h"); sleep 4; b=$(panels_of "$h"); sleep 4; c=$(panels_of "$h")
  [ "$a|$b|$c" = "mine |mine2 |" ] && ok own_stage_panels_close_on_done || bad own_stage_panels_close_on_done "$a|$b|$c"
}

case $1 in panel) panel_tests ;; tab) tab_tests ;; stage) stage_tests ;; *) tab_tests; stage_tests; panel_tests ;; esac
echo "$pass passed, $fail failed"; [ "$fail" = 0 ]
