#!/bin/bash
# Unit tests for bin/stage and bin/stage-run outside kitty (no tabs).
. "$(dirname "$0")/lib.sh"
out_kitty
out=$("$ROOT/bin/stage" lint -- sh -c 'echo inline-out; exit 3'); rc=$?
[ "$rc" = 3 ] && [ "$out" = inline-out ] && ok stage_inline || bad stage_inline "rc=$rc out=$out"
out=$("$ROOT/bin/stage" plan); [ "$out" = "stage: plan" ] && ok stage_mark_inline || bad stage_mark_inline "$out"
"$ROOT/bin/stage" lint --timeout >/dev/null 2>&1 & p=$!; sleep 2
if kill "$p" 2>/dev/null; then bad timeout_missing_value hung; else wait "$p"; [ $? = 2 ] && ok timeout_missing_value || bad timeout_missing_value x; fi
out=$("$ROOT/bin/stage" lint --panel "a=sleep 9" --panel "b=x=y" --keep -- sh -c 'echo inline-out; exit 3'); rc=$?
[ "$rc" = 3 ] && [ "$out" = inline-out ] && ok panel_ignored_outside_kitty || bad panel_ignored_outside_kitty "rc=$rc out=$out"
out=$("$ROOT/bin/stage" plan --panel "a=sleep 9"); [ "$out" = "stage: plan" ] && ok panel_mark_inline || bad panel_mark_inline "$out"
for p in foo =foo foo= ""; do
  "$ROOT/bin/stage" lint --panel "$p" -- true >/dev/null 2>&1; [ $? = 2 ] && ok "panel_needs_title_$p" || bad "panel_needs_title_$p" x
done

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
# On a terminal: resizing reaches the command, keys reach it, and its exit code and output come back.
out=$(python3 - "$ROOT/bin/stage-run" "$T" <<'PEOF'
import fcntl, os, pty, select, signal, struct, sys, termios, time
run, t = sys.argv[1:]
pid, fd = pty.fork()
def size(cols): fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 24, cols, 0, 0))
if pid == 0:
    time.sleep(0.3)
    os.execv(run, [run, t + "/r2", t + "/log2", "t", "--close-on-success", "--", "sh", "-c", "stty size; read x; stty size; echo got=$x; exit 5"])
size(160)
out, step, end = b"", 0, time.time() + 10
while time.time() < end and not os.path.exists(t + "/r2"):
    if select.select([fd], [], [], 0.1)[0]:
        out += os.read(fd, 4096)
    if step == 0 and b"24 160" in out:
        step = 1; size(80); time.sleep(0.5); os.write(fd, b"hi\r")
os.kill(pid, signal.SIGKILL)
print(out.decode("utf-8", "replace"))
PEOF
)
echo "$out" | grep -q '24 80' && ok resize_reaches_command || bad resize_reaches_command "$out"
echo "$out" | grep -q 'got=hi' && [ "$(cat "$T/r2" 2>/dev/null)" = 5 ] && grep -q 'got=hi' "$T/log2" && ok keys_and_code || bad keys_and_code "$out $(cat "$T/r2")"
# In kitty, with a stand-in kpane that records its arguments.
F=$T/fake; mkdir -p "$F/bin"; cp "$ROOT/bin/stage" "$F/bin/stage"
printf '#!/bin/sh\necho "$*" >> "%s/kpane.args"\n[ "$1" = tab ] && { echo 5; exit 0; }\nexit "${WAITRC:-0}"\n' "$T" > "$F/bin/kpane"; chmod +x "$F/bin/kpane"
in_kitty; export XDG_STATE_HOME=$T/state; mkdir -p "$T/state/litterbox/stages"
: > "$T/kpane.args"; "$F/bin/stage" lint --keep -- true 2>/dev/null
grep -qx 'tab --stage lint -- true' "$T/kpane.args" && ok stage_keep_flag || bad stage_keep_flag "$(cat "$T/kpane.args")"
: > "$T/kpane.args"; "$F/bin/stage" lint -- true 2>/dev/null
grep -qx 'tab --stage lint --close-on-success -- true' "$T/kpane.args" && ok stage_close_flag || bad stage_close_flag "$(cat "$T/kpane.args")"
: > "$T/kpane.args"; "$F/bin/stage" lint --keep --panel "my log=tail -f a=b" -- true 2>/dev/null
grep -qx 'tab --stage lint --panel my log=tail -f a=b -- true' "$T/kpane.args" && ok panel_command_may_contain_equals || bad panel_command_may_contain_equals "$(cat "$T/kpane.args")"
: > "$T/kpane.args"; "$F/bin/stage" plan --panel "x=y"; "$F/bin/stage" --done
[ "$(tr '\n' '|' < "$T/kpane.args")" = "panels --panel x=y|panels|" ] && ok own_stage_panels || bad own_stage_panels "$(cat "$T/kpane.args")"
echo 124 > "$T/state/litterbox/stages/1-5.exit"
msg=$(WAITRC=124 "$F/bin/stage" lint -- timeout 1 sleep 5 2>&1 >/dev/null); rc=$?
[ "$rc" = 124 ] && echo "$msg" | grep -q 'failed (exit 124)' && ok stage_real_124 || bad stage_real_124 "rc=$rc $msg"
rm -f "$T/state/litterbox/stages/1-5.exit"
msg=$(WAITRC=124 "$F/bin/stage" lint --timeout 3 -- sleep 9 2>&1 >/dev/null)
echo "$msg" | grep -q 'still running' && ok stage_wait_timeout || bad stage_wait_timeout "$msg"
out_kitty
# A result left by an earlier kitty with the same pid and window id is dropped at launch.
in_kitty; export XDG_STATE_HOME=$T/state; S=$T/state/litterbox/stages; mkdir -p "$S"
echo 0 > "$S/1-9.exit"; echo old > "$S/1-9.log"; python3 -c 'import os, sys, time; [os.utime(f, (time.time() - 2 * 86400,) * 2) for f in sys.argv[1:]]' "$S/1-9.exit" "$S/1-9.log"  # two days old
"$ROOT/bin/kpane" tab --stage t -- true >/dev/null 2>"$T/err"
"$ROOT/bin/kpane" wait 9 --timeout 1 >/dev/null 2>>"$T/err"; rc=$?
[ "$rc" != 0 ] && ok stale_result_ignored || bad stale_result_ignored "rc=$rc $(ls "$S"; cat "$T/err")"
out_kitty
done_tests
