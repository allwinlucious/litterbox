#!/bin/bash
# Unit tests for bin/stage and bin/stage-run outside kitty (no tabs).
. "$(dirname "$0")/lib.sh"
kill_tree() { # PID: kill it and its direct children; nothing else, and only a plain process number
  case $1 in ''|*[!0-9]*|0|1) return ;; esac
  local c; for c in $(ps -A -o pid=,ppid= | awk -v p="$1" '$2 == p {print $1}'); do kill -9 "$c" 2>/dev/null; done
  kill -9 "$1" 2>/dev/null
}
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
  sleep 1; kill -0 "$p" 2>/dev/null && { kill_tree "$p"; echo lingers; return; }   # TERM must end a held stage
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
os.kill(pid, signal.SIGTERM)                 # as kitty does when the tab closes; the runner tidies up
for _ in range(30):
    if os.waitpid(pid, os.WNOHANG)[0]:
        break
    time.sleep(0.1)
else:
    os.kill(pid, signal.SIGKILL); print("runner ignored TERM")
print(out.decode("utf-8", "replace"))
PEOF
)
echo "$out" | grep -q 'ignored TERM' && bad runner_ends_on_term "$out" || ok runner_ends_on_term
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
grep -qx 'tab --stage lint --panel=my log=tail -f a=b -- true' "$T/kpane.args" && ok panel_command_may_contain_equals || bad panel_command_may_contain_equals "$(cat "$T/kpane.args")"
: > "$T/kpane.args"; "$F/bin/stage" plan --panel "x=y"; "$F/bin/stage" --done
[ "$(tr '\n' '|' < "$T/kpane.args")" = "panels --panel=x=y|panels|" ] && ok own_stage_panels || bad own_stage_panels "$(cat "$T/kpane.args")"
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
# The runner: stopped promptly, owns its panels, and closes them on every way out.
"$ROOT/bin/stage-run" "$T/r3" "$T/log3" t -- sleep 30 </dev/null >/dev/null 2>&1 & p=$!; sleep 1
kill -TERM "$p"; for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$p" 2>/dev/null || break; sleep 0.3; done
if kill -0 "$p" 2>/dev/null; then kill_tree "$p"; bad runner_term_is_prompt "still running 3 s after TERM"; else wait "$p"; rc=$?; [ "$rc" = 129 ] && ok runner_term_is_prompt || bad runner_term_is_prompt "rc=$rc"; fi
run_for() { # SECONDS CMD...: run CMD, but stop it (and what it started) if it is still there after SECONDS
  local s=$1; shift; "$@" & local p=$! i=0
  while [ $i -lt $((s * 10)) ]; do kill -0 "$p" 2>/dev/null || { wait "$p"; return; }; sleep 0.1; i=$((i + 1)); done
  kill_tree "$p"; wait "$p" 2>/dev/null; return 124
}
term_right_after_result() { # RUNNER: TERM it the moment it has saved a failure; it must still end
  rm -f "$T/r7"; "$1" "$T/r7" "$T/log7" t -- sh -c 'exit 4' </dev/null >/dev/null 2>&1 & local p=$! i=0
  while [ ! -f "$T/r7" ] && [ $i -lt 200 ]; do sleep 0.01; i=$((i + 1)); done
  kill -TERM "$p"; sleep 1.5
  if kill -0 "$p" 2>/dev/null; then kill_tree "$p"; echo lingers; else echo ended; fi
}
[ "$(term_right_after_result "$ROOT/bin/stage-run")" = ended ] && ok term_between_result_and_hold || bad term_between_result_and_hold lingers
R=$T/runner; mkdir -p "$R/bin"; cp "$ROOT/bin/stage-run" "$R/bin/"; ln -s "$ROOT/lib" "$R/lib"; ln -s "$ROOT/hooks" "$R/hooks"
printf '#!/bin/sh\necho "$*" >> "%s/kpane.args"\n' "$T" > "$R/bin/kpane"; chmod +x "$R/bin/kpane"
: > "$T/kpane.args"; run_for 5 "$R/bin/stage-run" "$T/r4" "$T/log4" t --close-on-success "--panel=a=sleep 9" --panel=b=x -- sh -c 'echo ran >> "$0"' "$T/kpane.args" </dev/null >/dev/null 2>&1
[ "$(tr '\n' '|' < "$T/kpane.args")" = "panels --panel=a=sleep 9 --panel=b=x|ran|panels|" ] && ok runner_opens_then_closes_panels || bad runner_opens_then_closes_panels "$(tr '\n' '|' < "$T/kpane.args")"
: > "$T/kpane.args"; run_for 5 "$R/bin/stage-run" "$T/no/such/dir/r" "$T/log5" t --close-on-success --panel=a=x -- true </dev/null >/dev/null 2>&1
[ "$(tr '\n' '|' < "$T/kpane.args")" = "panels --panel=a=x|panels|" ] && ok panels_closed_when_result_unsaved || bad panels_closed_when_result_unsaved "$(tr '\n' '|' < "$T/kpane.args")"
: > "$T/kpane.args"; run_for 5 "$R/bin/stage-run" "$T/r6" "$T/log6" t --close-on-success -- true </dev/null >/dev/null 2>&1
[ ! -s "$T/kpane.args" ] && ok no_panels_no_kpane_calls || bad no_panels_no_kpane_calls "$(cat "$T/kpane.args")"
# Cancelled while its panels are still opening: the command never starts, the panels close.
printf '#!/bin/sh\necho "$*" >> "%s/kpane.args"\ncase "$*" in *--panel*) sleep 1; echo opened >> "%s/kpane.args" ;; esac\n' "$T" "$T" > "$R/bin/kpane"
: > "$T/kpane.args"; "$R/bin/stage-run" "$T/r8" "$T/log8" t --close-on-success --panel=a=x -- sh -c 'echo ran >> "$0"' "$T/kpane.args" </dev/null >/dev/null 2>&1 & p=$!
sleep 0.3; kill -TERM "$p"; i=0; while kill -0 "$p" 2>/dev/null && [ $i -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
if kill -0 "$p" 2>/dev/null; then kill_tree "$p"; fi; wait "$p"; rc=$?; sleep 1.2
[ "$rc" = 129 ] && ! grep -q ran "$T/kpane.args" && [ "$(tail -1 "$T/kpane.args")" = panels ] && ok term_during_setup_skips_command || bad term_during_setup_skips_command "rc=$rc $(tr '\n' '|' < "$T/kpane.args")"
# Setup stalls (kitty not answering): INT or TERM still ends the stage within seconds, closes panels, runs nothing.
printf '#!/bin/sh\necho "$*" >> "%s/kpane.args"\ncase "$*" in *--panel*) echo started > "%s/setup"; exec sleep 30 ;; esac\n' "$T" "$T" > "$R/bin/kpane"
for sig in INT TERM; do
  : > "$T/kpane.args"; rm -f "$T/setup"
  # started with default signal handling, as kitty starts it (a job started with & begins with INT ignored)
  python3 -c 'import os, signal, sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.execv(sys.argv[1], sys.argv[1:])' \
    "$R/bin/stage-run" "$T/r9" "$T/log9" t --close-on-success --panel=a=x -- sh -c 'echo ran >> "$0"' "$T/kpane.args" </dev/null >/dev/null 2>&1 & p=$!
  i=0; while [ ! -f "$T/setup" ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
  kill -"$sig" "$p"; i=0; while kill -0 "$p" 2>/dev/null && [ $i -lt 60 ]; do sleep 0.1; i=$((i + 1)); done
  if kill -0 "$p" 2>/dev/null; then kill_tree "$p"; lasted=long; else lasted=short; fi
  wait "$p" 2>/dev/null
  [ "$lasted" = short ] && ! grep -q ran "$T/kpane.args" && [ "$(tail -1 "$T/kpane.args")" = panels ] && ok "stalled_setup_$sig" || bad "stalled_setup_$sig" "$lasted $(tr '\n' '|' < "$T/kpane.args")"
done
# A panel that can't open is explained in the stage's own output; the result stays the command's.
printf '#!/bin/sh\necho "$*" >> "%s/kpane.args"\ncase "$*" in *--panel*) echo "kpane: no panel a: remote control refused" >&2 ;; esac\n' "$T" > "$R/bin/kpane"
"$R/bin/stage-run" "$T/r10" "$T/log10" t --close-on-success --panel=a=x -- sh -c 'exit 0' </dev/null >"$T/out10" 2>&1
[ "$(cat "$T/r10")" = 0 ] && grep -q 'no panel a: remote control refused' "$T/out10" && ok panel_error_shown_in_stage || bad panel_error_shown_in_stage "$(cat "$T/r10" "$T/out10")"
printf '#!/bin/sh\necho "$*" >> "%s/kpane.args"\n' "$T" > "$R/bin/kpane"
# kpane tab hands panels to the runner, and still prints the stage it started if kitty stops answering.
in_kitty; export XDG_STATE_HOME=$T/state
id=$("$ROOT/bin/kpane" tab --stage t --panel=-x=true --panel "b=c=d" -- true 2>"$T/err")
launches=$(grep -c ' launch ' "$KLOG")
[ "$id" = 9 ] && [ "$launches" = 1 ] && grep -q -- '--panel=-x=true --panel=b=c=d --' "$KLOG" && ok tab_gives_panels_to_runner || bad tab_gives_panels_to_runner "id=$id launches=$launches $(cat "$KLOG" "$T/err")"
# A stage tab opens in the background; --focus brings it to the front.
in_kitty; "$ROOT/bin/kpane" tab --stage t -- true >/dev/null 2>&1
grep ' launch ' "$KLOG" | grep -q -- '--keep-focus' && ok tab_keeps_focus || bad tab_keeps_focus "$(grep ' launch ' "$KLOG")"
in_kitty; "$ROOT/bin/kpane" tab --stage t --focus -- true >/dev/null 2>&1
grep ' launch ' "$KLOG" | grep -vq -- '--keep-focus' && ! grep -q goto_tab "$KLOG" && ok tab_focus_brings_it_forward || bad tab_focus_brings_it_forward "$(cat "$KLOG")"
"$ROOT/bin/kpane" tab --stage t --panel "=x" -- true >/dev/null 2>&1; [ $? = 2 ] && ok kpane_panel_needs_title || bad kpane_panel_needs_title x
B=$T/bin2; mkdir -p "$B"; sed 's|^\[ "\$2" = ls \] && cat "\$KLS"|[ "$2" = ls ] \&\& { n=$(cat "$T/lsn" 2>/dev/null); echo $((n+1)) > "$T/lsn"; [ "${n:-0}" -ge 1 ] \&\& exit 1; cat "$KLS"; }|' "$T/bin/kitten" > "$B/kitten"; chmod +x "$B/kitten"
grep -q lsn "$B/kitten" || bad fake_kitten_patch "sed did not apply"
printf '[{"id":1,"is_focused":true,"tabs":[{"id":1,"is_focused":true,"is_active":true,"windows":[{"id":7,"is_focused":false,"user_vars":{}}]}]}]' > "$T/ls-active.json"
export T; rm -f "$T/lsn"; id=$(KLS=$T/ls-active.json PATH="$B:$PATH" "$ROOT/bin/kpane" tab --stage t2 --panel "a=sleep 9" -- true 2>"$T/err"); rc=$?
[ "$rc" = 0 ] && [ "$id" = 9 ] && ok tab_id_survives_kitty_error || bad tab_id_survives_kitty_error "rc=$rc id=$id $(cat "$T/err")"
# Panels close by owner and role in one call, without asking for the layout first; a replaced
# stage's panels can't block the new launch.
: > "$KLOG"; "$ROOT/bin/kpane" panels 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && grep -Fqx '@ close-window --ignore-no-match --match var:helper_of=^7$ and var:kpane_role=^panel$' "$KLOG" && ! grep -q '@ ls' "$KLOG" && ok panels_close_by_match || bad panels_close_by_match "rc=$rc $(cat "$KLOG" "$T/err")"
printf '[{"id":1,"is_focused":true,"tabs":[{"id":1,"is_focused":true,"is_active":true,"windows":[{"id":7,"is_focused":false,"user_vars":{}}]},{"id":2,"is_focused":false,"windows":[{"id":8,"is_focused":false,"user_vars":{"helper_of":"7","kpane_role":"stage","kpane_stage":"t3","kpane_repo":"%s"}}]}]}]' "$PWD" > "$T/ls-old.json"
: > "$KLOG"; rm -f "$T/lsn"; id=$(KLS=$T/ls-old.json PATH="$B:$PATH" "$ROOT/bin/kpane" tab --stage t3 --cwd "$PWD" -- true 2>"$T/err"); rc=$?
[ "$rc" = 0 ] && [ "$id" = 9 ] && grep -q 'close-window --match id:8' "$KLOG" && ok replacement_launches_despite_kitty_error || bad replacement_launches_despite_kitty_error "rc=$rc id=$id $(cat "$KLOG" "$T/err")"
out_kitty
# stage: panel values are checked once, split at the first =, and passed as one argument.
in_kitty; export XDG_STATE_HOME=$T/state
for v in =x=y "x=" "=" ; do "$F/bin/stage" lint --panel "$v" -- true >/dev/null 2>&1; [ $? = 2 ] && ok "stage_rejects_panel_$v" || bad "stage_rejects_panel_$v" x; done
: > "$T/kpane.args"; "$F/bin/stage" lint --keep --panel "-x=true" -- true 2>/dev/null
grep -qx 'tab --stage lint --panel=-x=true -- true' "$T/kpane.args" && ok stage_panel_title_may_start_with_dash || bad stage_panel_title_may_start_with_dash "$(cat "$T/kpane.args")"
# The printed tail drops keyboard-mode codes and leaves the text exactly.
printf '\033[>1uhello \033[1mworld\033[0m\033[<u\n' > "$T/state/litterbox/stages/1-5.log"
out=$("$F/bin/stage" lint -- true 2>/dev/null)
[ "$out" = "hello world" ] && ok tail_strips_keyboard_mode || bad tail_strips_keyboard_mode "$(printf %s "$out" | od -c | head -3)"
rm -f "$T/state/litterbox/stages/1-5.log"
out_kitty
done_tests
