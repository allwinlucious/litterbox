#!/bin/bash
# Unit tests for hooks/litterbox-hook: output formats and kitten calls per agent.
. "$(dirname "$0")/lib.sh"

# session-start: rules in each agent's format
in_kitty
out=$(echo '{"cwd":"/x/proj"}' | "$HOOK" claude session-start)
echo "$out" | grep -q '^# You are running inside kitty' && echo "$out" | grep -q 'kitty window `7`' &&
  echo "$out" | grep -q "$ROOT/bin/kpane run" && echo "$out" | grep -q 'Agent-team teammates' &&
  ok claude_session_text || bad claude_session_text "$(echo "$out" | head -3)"
echo "$out" | grep -q 'shut it down' && ok claude_told_to_shut_down_done_teammates || bad claude_told_to_shut_down_done_teammates "$(echo "$out" | grep -i team)"
out=$(echo '{}' | "$HOOK" codex session-start)
echo "$out" | grep -q '^# You are running inside kitty' && ! echo "$out" | grep -q 'Agent-team' &&
  ok codex_session_text || bad codex_session_text "$(echo "$out" | head -3)"
out=$(echo '{}' | "$HOOK" cursor session-start)
echo "$out" | jq -e '.additional_context | startswith("# You are running inside kitty")' >/dev/null &&
  ok cursor_session_json || bad cursor_session_json "$out"
out=$(echo '{}' | "$HOOK" agy session-start)
echo "$out" | jq -e '.injectSteps[0].systemMessage.systemMessage | startswith("# You are running inside kitty")' >/dev/null &&
  ok agy_session_json || bad agy_session_json "$out"
grep -q 'set-user-vars --match id:7 agent_state$' "$KLOG" && ok session_clears_state || bad session_clears_state "$(cat "$KLOG")"

# outside kitty: nothing for kitty, but every agent still gets valid output
out_kitty
[ -z "$(echo '{}' | "$HOOK" claude session-start)" ] && ok claude_outside_silent || bad claude_outside_silent x
[ "$(echo '{}' | "$HOOK" cursor session-start)" = '{}' ] && ok cursor_outside_json || bad cursor_outside_json x
[ "$(echo '{}' | "$HOOK" codex stop)" = '{}' ] && ok codex_stop_json || bad codex_stop_json x
[ "$(echo '{}' | "$HOOK" cursor running)" = '{"continue":true}' ] && ok cursor_running_continue || bad cursor_running_continue x
[ "$(echo '{}' | "$HOOK" agy stop)" = '{"decision":"stop"}' ] && ok agy_stop_decision || bad agy_stop_decision x
[ ! -s "$KLOG" ] && ok outside_no_kitten || bad outside_no_kitten "$(cat "$KLOG")"

# events set the state and tab colour
in_kitty; fake_ls running
echo '{}' | "$HOOK" codex running >/dev/null
grep -q 'set-user-vars --match id:7 agent_state=running' "$KLOG" && grep -q 'active_bg=#7aa2f7' "$KLOG" &&
  ok running_blue || bad running_blue "$(cat "$KLOG")"
in_kitty; fake_ls needs
echo '{"tool_name":"Bash"}' | "$HOOK" codex needs >/dev/null
grep -q 'agent_state=needs' "$KLOG" && grep -q 'active_bg=#ff9e64' "$KLOG" && ok needs_orange || bad needs_orange "$(cat "$KLOG")"
in_kitty
echo '{"notification_type":"idle_prompt"}' | "$HOOK" claude needs >/dev/null
[ ! -s "$KLOG" ] && ok idle_prompt_ignored || bad idle_prompt_ignored "$(cat "$KLOG")"
in_kitty; fake_ls failed
out=$(echo '{"status":"error"}' | "$HOOK" cursor stop)
grep -q 'agent_state=failed' "$KLOG" && grep -q 'active_bg=#f7768e' "$KLOG" && [ "$out" = '{}' ] &&
  ok cursor_error_failed || bad cursor_error_failed "$out $(cat "$KLOG")"
in_kitty; fake_ls failed
out=$(echo '{"terminationReason":"ERROR","error":"boom"}' | "$HOOK" agy stop)
grep -q 'agent_state=failed' "$KLOG" && [ "$out" = '{"decision":"stop"}' ] && ok agy_error_failed || bad agy_error_failed "$out"
in_kitty; fake_ls ""
echo '{"last_assistant_message":"done"}' | "$HOOK" claude stop >/dev/null
grep -q 'agent_state$' "$KLOG" && grep -q 'active_bg=NONE' "$KLOG" && ok stop_clears || bad stop_clears "$(cat "$KLOG")"
# --- review fixes ---------------------------------------------------------
in_kitty; fake_ls ""
out=$(echo '{"status":"aborted"}' | "$HOOK" cursor stop)
grep -q 'agent_state$' "$KLOG" && ! grep -q 'agent_state=failed' "$KLOG" && [ "$out" = '{}' ] && ok cursor_aborted_clears || bad cursor_aborted_clears "$(cat "$KLOG")"
in_kitty; fake_ls running
out=$(echo '{"terminationReason":"NO_TOOL_CALL","fullyIdle":false}' | "$HOOK" agy stop)
grep -q 'agent_state=running' "$KLOG" && [ "$out" = '{"decision":"stop"}' ] && ok agy_not_idle_running || bad agy_not_idle_running "$(cat "$KLOG")"
out_kitty
[ "$(echo '{}' | "$HOOK" agy running)" = '{}' ] && ok agy_preinvocation_json || bad agy_preinvocation_json x
# a stalled kitty doesn't hold up the agent
in_kitty; export KSLOW=5 LITTERBOX_SYNC=0
start=$(date +%s); out=$(echo '{}' | "$HOOK" cursor running); took=$(( $(date +%s) - start ))
unset KSLOW; export LITTERBOX_SYNC=1
[ "$out" = '{"continue":true}' ] && [ "$took" -le 2 ] && ok stalled_kitty_fast || bad stalled_kitty_fast "took ${took}s out=$out"
# a checkout path with & or spaces shows up literally in the rules
W="$T/a & b"; mkdir -p "$W"; cp -R "$ROOT/." "$W/"
in_kitty; out=$(echo '{}' | "$W/hooks/litterbox-hook" codex session-start)
echo "$out" | grep -qF "$(printf '%q' "$W/bin/kpane") run" && ok rules_literal_path || bad rules_literal_path "$(echo "$out" | grep -m1 ' run ')"
# stage marks rename this window's tab, matched by window id
in_kitty; "$ROOT/bin/stage" plan >/dev/null
grep -q 'set-tab-title --match window_id:7' "$KLOG" && ok stage_title_window_match || bad stage_title_window_match "$(cat "$KLOG")"
# session start must not wipe a "running" set by a prompt that raced ahead of it
in_kitty; fake_ls running
echo '{}' | "$HOOK" cursor session-start >/dev/null
! grep -q 'set-user-vars --match id:7 agent_state$' "$KLOG" && ok session_start_keeps_running || bad session_start_keeps_running "$(cat "$KLOG")"
# kpane on PATH (installed): rules say plain `kpane`, no home path
ln -s "$ROOT/bin/kpane" "$T/bin/kpane"
in_kitty; out=$(echo '{}' | "$HOOK" codex session-start)
rm "$T/bin/kpane"
echo "$out" | grep -q '^kpane run --hold' && ! echo "$out" | grep -qF "$ROOT" && ok rules_plain_kpane || bad rules_plain_kpane "$(echo "$out" | grep -m1 ' run ')"
done_tests
