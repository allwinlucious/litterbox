#!/bin/bash
# Unit tests for lib/quiet-watch: a Cursor or Antigravity window whose screen stops
# changing while it is "running" turns to "needs" (they have no hook for it), and back.
. "$(dirname "$0")/lib.sh"
# A fake kitten that also serves the screen text, and fails get-text once the window is "gone".
cat > "$T/bin/kitten" <<'KEOF'
#!/bin/bash
echo "$*" >> "$KLOG"
case $2 in
  ls) cat "$KLS" ;;
  get-text) [ -f "$T/gone" ] && exit 1; cat "$T/screen" ;;
esac
exit 0
KEOF
chmod +x "$T/bin/kitten"; export T
export LITTERBOX_QUIET=2 LITTERBOX_POLL=0.3 XDG_STATE_HOME=$T/state
state() { fake_ls "$1"; }
wait_for() { # PATTERN SECONDS: until the kitten log has PATTERN
  local i=0; while [ $i -lt $(($2 * 10)) ]; do grep -q "$1" "$KLOG" && return 0; sleep 0.1; i=$((i + 1)); done; return 1
}
watcher() { cat "$T/state/litterbox/quiet/1-7.pid" 2>/dev/null; }

in_kitty; state running; echo "working |" > "$T/screen"
"$ROOT/lib/quiet-watch" agy 7 & w=$!
sleep 1; echo "working /" > "$T/screen"      # still changing: no mark
sleep 1.2; ! grep -q 'agent_state=needs' "$KLOG" && ok changing_screen_is_busy || bad changing_screen_is_busy "$(cat "$KLOG")"
wait_for 'agent_state=needs' 5 && ok quiet_screen_marks_needs || bad quiet_screen_marks_needs "$(grep -v ' ls\| get-text' "$KLOG")"
state needs; : > "$KLOG"; echo "user typed y" > "$T/screen"
wait_for 'agent_state=running' 3 && ok change_returns_to_running || bad change_returns_to_running "$(grep -v ' ls\| get-text' "$KLOG")"
state ""; sleep 1
kill -0 "$w" 2>/dev/null && { kill "$w"; bad ends_when_turn_ends "still running"; } || ok ends_when_turn_ends
[ -z "$(watcher)" ] && ok pidfile_removed || bad pidfile_removed "$(watcher)"

# A "needs" the agent itself raised (not ours) is left alone, and the watcher leaves.
state needs; : > "$KLOG"; "$ROOT/lib/quiet-watch" agy 7 & w=$!; sleep 1
kill -0 "$w" 2>/dev/null && { kill "$w"; bad leaves_others_needs "still running"; } || ok leaves_others_needs
! grep -q 'agent_state=running' "$KLOG" && ok others_needs_untouched || bad others_needs_untouched "$(cat "$KLOG")"

# One watcher per window; it ends when the window is gone.
state running; rm -f "$T/gone"; "$ROOT/lib/quiet-watch" agy 7 & w=$!; sleep 0.5
"$ROOT/lib/quiet-watch" agy 7 & w2=$!; sleep 0.5
kill -0 "$w2" 2>/dev/null && { kill "$w2"; bad one_per_window "second watcher stayed"; } || ok one_per_window
touch "$T/gone"; sleep 1
kill -0 "$w" 2>/dev/null && { kill "$w"; bad ends_when_window_gone "still running"; } || ok ends_when_window_gone
rm -f "$T/gone"

# A prompt it knows marks "needs" at once, without waiting for the screen to go quiet.
show() { printf '%s\n' "$@" > "$T/screen"; }
prompts() { # AGENT NAME WANT(needs|busy) SCREEN-LINE...
  local agent=$1 name=$2 want=$3 got=busy; shift 3
  state running; : > "$KLOG"; show "$@"; rm -rf "$T/state/litterbox/quiet"
  LITTERBOX_QUIET=60 "$ROOT/lib/quiet-watch" "$agent" 7 & w=$!
  wait_for 'agent_state=needs' 2 && got=needs; kill "$w" 2>/dev/null; wait "$w" 2>/dev/null
  [ "$got" = "$want" ] && ok "$name" || bad "$name" "got=$got"
}
prompts cursor cursor_run_command  needs "Run this command?" " -> Run (once) (y)" "    Skip (esc or n)"
prompts cursor cursor_write_file   needs "Write to this file?" "Proceed (y)" "Reject & propose changes (p)"
prompts cursor cursor_allow        needs "  Allow this tool (y)"
prompts cursor cursor_working      busy  "Reading files" "ctrl+c to stop"
prompts cursor cursor_old_text     busy  "Skip (esc or n)" 1 2 3 4 5 6 7 8 9
prompts agy    agy_permission      needs "Run rm?" "up/down Navigate - tab Amend - f full diff" "esc to cancel"
prompts agy    agy_question        needs "Which one?" "up/down Navigate - enter Select - esc Skip" "esc to cancel"
prompts agy    agy_trust           needs "Do you trust the contents of this project?" "> Yes, I trust this folder" "enter Confirm"
prompts agy    agy_slash_menu      busy  "up/down Navigate - enter Select - tab Complete" "esc to cancel"
prompts agy    agy_quotes_a_prompt busy  "Run (once) (y)" "Skip (esc or n)"

# Answering the prompt returns it to running.
state running; : > "$KLOG"; rm -rf "$T/state/litterbox/quiet"; show "Run this command?" "Skip (esc or n)"
LITTERBOX_QUIET=60 "$ROOT/lib/quiet-watch" cursor 7 & w=$!; wait_for 'agent_state=needs' 2
state needs; : > "$KLOG"; show "Running npm test" "ctrl+c to stop"
wait_for 'agent_state=running' 3 && ok answered_prompt_is_running || bad answered_prompt_is_running "$(cat "$KLOG")"
kill "$w" 2>/dev/null; wait "$w" 2>/dev/null

# The hook starts it on "running" for Cursor and Antigravity only, and only when the agent
# itself has a terminal: an agent run headless from a lead's window must not watch that window.
state running
fake_agent() { # NAME on-a-terminal(yes|no) AGENT: a process called NAME that runs the hook
  mkdir -p "$T/agents"; printf '#!/bin/bash\necho {} | "%s" %s running >/dev/null\nsleep 0.5\n' "$HOOK" "$3" > "$T/agents/$1"; chmod +x "$T/agents/$1"
  if [ "$2" = yes ]; then python3 -c '
import fcntl, os, pty, subprocess, sys, termios
m, s = pty.openpty()
def own_terminal():
    os.setsid(); fcntl.ioctl(0, termios.TIOCSCTTY, 0)
p = subprocess.Popen(sys.argv[1:], stdin=s, stdout=s, stderr=s, preexec_fn=own_terminal)
try:
    p.wait(10)
except subprocess.TimeoutExpired:
    p.kill()' "$T/agents/$1"
  else "$T/agents/$1" </dev/null >/dev/null 2>&1; fi
}
for case in "claude claude yes no" "codex codex yes no" "cursor-agent cursor yes yes" "agy agy yes yes" "agy agy no no" "cursor-agent cursor no no"; do
  set -- $case; rm -rf "$T/state/litterbox/quiet"; fake_agent "$1" "$3" "$2"; sleep 0.3
  p=$(watcher); if [ -n "$p" ]; then kill "$p" 2>/dev/null; got=yes; else got=no; fi
  [ "$got" = "$4" ] && ok "hook_watcher_$2_tty_$3" || bad "hook_watcher_$2_tty_$3" "got=$got want=$4"
done

# Any agent run headless from a lead's window leaves that window alone: no state, no alert, no rules.
for name in claude codex cursor-agent agy; do
  agent=${name%-agent}; in_kitty; fake_ls running; : > "$KLOG"
  printf '#!/bin/bash\necho {} | "%s" %s session-start\necho {} | "%s" %s running >/dev/null\necho {} | "%s" %s stop >/dev/null\n' \
    "$HOOK" "$agent" "$HOOK" "$agent" "$HOOK" "$agent" > "$T/agents/$name"; chmod +x "$T/agents/$name"
  out=$("$T/agents/$name" </dev/null 2>/dev/null)
  [ ! -s "$KLOG" ] && ! grep -q 'running inside kitty' <<<"$out" && ok "headless_${agent}_leaves_window" ||
    bad "headless_${agent}_leaves_window" "$(cat "$KLOG") $out"
done
out_kitty
done_tests
