#!/bin/bash
# Unit tests for bin/stage and bin/stage-run outside kitty (no tabs).
. "$(dirname "$0")/lib.sh"
out_kitty
out=$("$ROOT/bin/stage" lint -- sh -c 'echo inline-out; exit 3'); rc=$?
[ "$rc" = 3 ] && [ "$out" = inline-out ] && ok stage_inline || bad stage_inline "rc=$rc out=$out"
out=$("$ROOT/bin/stage" plan); [ "$out" = "stage: plan" ] && ok stage_mark_inline || bad stage_mark_inline "$out"
"$ROOT/bin/stage" lint --timeout >/dev/null 2>&1 & p=$!; sleep 2
if kill "$p" 2>/dev/null; then bad timeout_missing_value hung; else wait "$p"; [ $? = 2 ] && ok timeout_missing_value || bad timeout_missing_value x; fi

run_runner() { # expected-code CMD... : runner writes the code and holds on failure
  local want=$1; shift
  "$ROOT/bin/stage-run" "$T/r" "$T/log" t --close-on-success -- "$@" </dev/null >/dev/null 2>&1 & local p=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do [ -f "$T/r" ] && break; sleep 0.3; done
  sleep 0.3; local alive=0; kill "$p" 2>/dev/null && alive=1
  [ "$(cat "$T/r" 2>/dev/null)" = "$want" ] && echo "$alive"; rm -f "$T/r"
}
[ "$(run_runner 0 true)" = 0 ] && ok runner_pass_exits || bad runner_pass_exits x
[ "$(run_runner 7 sh -c 'echo boom; exit 7')" = 1 ] && grep -q boom "$T/log" && ok runner_fail_holds || bad runner_fail_holds "$(cat "$T/log" 2>&1)"
[ "$(run_runner 127 nosuchcmd-xyz)" = 1 ] && ok runner_missing_127 || bad runner_missing_127 x
done_tests
