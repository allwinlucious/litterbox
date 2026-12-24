#!/bin/bash
# Unit tests for lib/board.py (the agents board) and hooks/litterbox-statusline.
. "$(dirname "$0")/lib.sh"
BOARD=$ROOT/lib/board.py SL=$ROOT/hooks/litterbox-statusline
export HOME=$T/home XDG_STATE_HOME=$T/state; unset CODEX_HOME; mkdir -p "$HOME"
export LITTERBOX_CURSOR_API=http://127.0.0.1:9   # never the real Cursor, even where a real keychain exists
plain() { sed 's/\x1b\[[0-9;?]*[A-Za-z]//g'; }
in_kitty

# Agent processes the board can find under a window's pid: a fake codex with a model, under a shell.
mkdir -p "$T/agents"; for a in codex claude opencode; do printf '#!/bin/sh\nsleep 30\n' > "$T/agents/$a"; chmod +x "$T/agents/$a"; done
sh -c '"$1/codex" -m gpt-test exec x; :' sh "$T/agents" & tree=$!
sh -c '"$1/opencode" run -m google/gemini-test x; :' sh "$T/agents" & octree=$!
sleep 1
stages=$XDG_STATE_HOME/litterbox/stages; mkdir -p "$stages"
echo 0 > "$stages/1-14.exit"; echo 1 > "$stages/1-15.exit"
win() { # id stage owner state role pid
  printf '{"id":%s,"pid":%s,"title":"%s","user_vars":{"helper_of":"%s","kpane_role":"%s","kpane_stage":"%s"%s}}' \
    "$1" "${6:-999999}" "$2" "$3" "${5:-stage}" "$2" "${4:+,\"agent_state\":\"$4\"}"
}
printf '[{"id":1,"tabs":[{"windows":[%s,%s]},{"windows":[%s]},{"windows":[%s,%s]},{"windows":[%s]},{"windows":[%s]},{"windows":[%s]}]}]' \
  "$(win 7 "" "" running lead)" "$(win 12 plan 7 "" panel)" "$(win 11 'build·A' 7 running stage "$tree")" \
  "$(win 13 'review·A' 7 needs)" "$(win 17 'review·B' 7 running stage "$octree")" "$(win 14 grill 7)" "$(win 15 'test·A' 7)" "$(win 16 'build·B' 9 running)" > "$KLS"

# Usage: a Codex session file and what the status line saved for Claude.
mkdir -p "$HOME/.codex/sessions/2026/12/20"
future=$(( $(date +%s) + 3600 ))
printf '{"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":83.0,"window_minutes":300,"resets_at":%s},"secondary":{"used_percent":22.0,"window_minutes":10080,"resets_at":%s}}}}\n' \
  "$future" "$future" > "$HOME/.codex/sessions/2026/12/20/rollout-x.jsonl"
printf '{"rate_limits":{"five_hour":{"used_percentage":48,"resets_at":%s},"seven_day":{"used_percentage":15.4,"resets_at":%s}}}' \
  "$future" "$future" | "$SL" > "$T/sl.out"

out=$(COLUMNS=100 "$BOARD" --lead 7 --once 2>&1 | plain)
row() { grep -E "$1" <<<"$out"; }
row 'build·A +codex gpt-test +.* working' >/dev/null && ok stage_working_with_cli_and_model || bad stage_working_with_cli_and_model "$out"
row 'review·A .* needs you' >/dev/null && ok stage_needs_you || bad stage_needs_you "$out"
row 'review·B +opencode google/g' >/dev/null && ok stage_runs_opencode || bad stage_runs_opencode "$out"
row 'grill .* done' >/dev/null && ok stage_done_from_exit_file || bad stage_done_from_exit_file "$out"
row 'test·A .* failed' >/dev/null && ok stage_failed_from_exit_file || bad stage_failed_from_exit_file "$out"
! row 'build·B|plan' >/dev/null && ok only_the_leads_stages || bad only_the_leads_stages "$out"
[ "$(row 'build·A|review·A|grill|test·A' | sed -E 's/.*(build·A|review·A|grill|test·A).*/\1/' | tr '\n' ' ')" = "build·A review·A grill test·A " ] &&
  ok stages_in_order || bad stages_in_order "$out"
row 'claude .*5h .* 48%.*7d .* 15%' >/dev/null && ok claude_usage || bad claude_usage "$out"
row 'codex .*5h .* 83%.*wk .* 22%' >/dev/null && ok codex_usage || bad codex_usage "$out"
row 'cursor +—' >/dev/null && row 'agy +—' >/dev/null && ok no_usage_is_a_dash || bad no_usage_is_a_dash "$out"
grep -q $'\x1b\\[38;2;252;165;165m▰' <(COLUMNS=100 "$BOARD" --lead 7 --once) && ok over_80_is_red || bad over_80_is_red "$out"
stop_tree() { local p; for p in $(pgrep -P "$1"); do stop_tree "$p"; done; kill "$1" 2>/dev/null; }   # by pid, children first
stop_tree "$tree"; stop_tree "$octree"

# Narrow panel: nothing wider than the window.
narrow=$(COLUMNS=50 "$BOARD" --lead 7 --once | plain)
long=$(python3 -c 'import sys; print(max(len(l) for l in sys.stdin.read().split("\n")))' <<<"$narrow")
[ "$long" -le 50 ] && grep -q 'review·A' <<<"$narrow" && ok fits_narrow_panel || bad fits_narrow_panel "width $long: $narrow"

# A reset that has passed counts as 0%.
printf '{"rate_limits":{"five_hour":{"used_percentage":90,"resets_at":1000}}}' | "$SL" >/dev/null
COLUMNS=100 "$BOARD" --lead 7 --once | plain | grep -qE 'claude .*5h .*  0%' && ok passed_reset_is_zero || bad passed_reset_is_zero "$("$BOARD" --lead 7 --once | plain)"

# A second Claude account (~/.claude-NAME with a login) gets a line of its own.
mkdir -p "$HOME/.claude-2" "$HOME/.claude-old"; echo '{"oauthAccount":{}}' > "$HOME/.claude-2/.claude.json"; echo '{}' > "$HOME/.claude-old/.claude.json"
printf '{"rate_limits":{"five_hour":{"used_percentage":64}}}' | CLAUDE_CONFIG_DIR="$HOME/.claude-2" "$SL" >/dev/null
two=$(COLUMNS=100 "$BOARD" --lead 7 --once | plain)
grep -qE 'claude 2 .*5h .* 64%' <<<"$two" && grep -qE 'claude +.*5h .*  0%' <<<"$two" && ! grep -q 'claude old' <<<"$two" && ok second_claude_account || bad second_claude_account "$two"
rm -rf "$HOME/.claude-2" "$HOME/.claude-old"

printf '[{"id":1,"tabs":[{"windows":[%s]}]}]' "$(win 7 "" "" "" lead)" > "$KLS"
COLUMNS=100 "$BOARD" --lead 7 --once | plain | grep -q 'no agents yet' && ok no_stages_yet || bad no_stages_yet "$("$BOARD" --lead 7 --once | plain)"
rm -rf "$HOME/.codex" "$XDG_STATE_HOME/litterbox/usage"
COLUMNS=100 "$BOARD" --lead 7 --once | plain | grep -qE 'claude +—' && ok no_usage_files || bad no_usage_files "$("$BOARD" --lead 7 --once 2>&1 | plain)"
"$BOARD" --once >/dev/null 2>&1; [ $? = 2 ] && ok needs_lead || bad needs_lead "rc=$?"

# The status line: prints the two windows, saves them; anything else prints nothing and exits 0.
[ "$(cat "$T/sl.out")" = "5h 48% · 7d 15%" ] && ok statusline_prints || bad statusline_prints "$(cat "$T/sl.out")"
printf '{"model":{"id":"x"}}' | "$SL" > "$T/sl2"; rc=$?
[ $rc = 0 ] && [ ! -s "$T/sl2" ] && ok statusline_without_limits || bad statusline_without_limits "rc=$rc $(cat "$T/sl2")"
printf 'not json' | "$SL" > "$T/sl3"; rc=$?
[ $rc = 0 ] && [ ! -s "$T/sl3" ] && ok statusline_bad_input || bad statusline_bad_input "rc=$rc"

# kpane board opens the board beside the caller, once: a second call replaces it.
fake_ls ""; : > "$KLOG"
"$ROOT/bin/kpane" board >/dev/null 2>&1
grep -q 'launch.*kpane_role=board.*board.py --lead 7' "$KLOG" && ok kpane_board_opens || bad kpane_board_opens "$(cat "$KLOG")"

# Live, it draws on the alternate screen (no scrollback for old frames to pile up in) and leaves it on exit.
fake_ls ""
python3 - "$BOARD" > "$T/live" <<'EOF'
import os, signal, subprocess, sys, time
p = subprocess.Popen([sys.argv[1], "--lead", "7"], stdout=subprocess.PIPE)
time.sleep(1.5); p.send_signal(signal.SIGTERM)
sys.stdout.write(p.communicate(timeout=10)[0].decode("utf-8", "replace"))
EOF
live=$(cat "$T/live")
[ "${live:0:8}" = $'\x1b[?1049h' ] && grep -q $'\x1b\\[?1049l' "$T/live" && ok live_uses_alternate_screen || bad live_uses_alternate_screen "$(head -c 40 "$T/live" | od -c | head -3)"

# Cursor: the CLI's saved login (a fake keychain) and a fake Cursor server give this month's spend.
cat > "$T/bin/security" <<'EOF'
#!/bin/sh
[ "$1" = find-generic-password ] && [ "$3" = cursor-access-token ] && echo tok-123
EOF
chmod +x "$T/bin/security"
cat > "$T/cursor.py" <<'EOF'
import http.server, json, sys
R = {"GetMe": {"teamId": 5, "userId": 42},
     "GetTeamSpend": {"teamMemberSpend": [{"userId": 42, "spendCents": 115522, "effectivePerUserLimitDollars": 1250}],
                      "nextCycleStart": str((int(sys.argv[2]) + 864000) * 1000)}}
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        ok = self.headers.get("Authorization") == "Bearer tok-123"
        body = json.dumps(R.get(self.path.rsplit("/", 1)[-1], {}) if ok else {"error": "auth"}).encode()
        self.send_response(200 if ok else 401); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
EOF
python3 "$T/cursor.py" 18765 "$(date +%s)" & srv=$!; sleep 0.5
export LITTERBOX_CURSOR_API=http://127.0.0.1:18765
cur=$(COLUMNS=100 "$BOARD" --lead 7 --once | plain)
grep -qE 'cursor +mo .* 92% .*\$1155/\$1250' <<<"$cur" && ok cursor_spend || bad cursor_spend "$cur"
[ "$(stat -c %a "$XDG_STATE_HOME/litterbox/usage/cursor.json" 2>/dev/null || stat -f %Lp "$XDG_STATE_HOME/litterbox/usage/cursor.json")" = 600 ] &&
  ! grep -q tok-123 "$XDG_STATE_HOME/litterbox/usage/cursor.json" && ok cursor_cache_private || bad cursor_cache_private "$(ls -l "$XDG_STATE_HOME/litterbox/usage")"
kill "$srv"; wait "$srv" 2>/dev/null
COLUMNS=100 "$BOARD" --lead 7 --once | plain | grep -qE 'cursor +mo .* 92%' && ok cursor_cached_when_offline || bad cursor_cached_when_offline "$("$BOARD" --lead 7 --once | plain)"
rm -f "$XDG_STATE_HOME/litterbox/usage/cursor.json" "$T/bin/security"
COLUMNS=100 "$BOARD" --lead 7 --once | plain | grep -qE 'cursor +—' && ok cursor_without_login || bad cursor_without_login "$("$BOARD" --lead 7 --once | plain)"
export LITTERBOX_CURSOR_API=http://127.0.0.1:9

# Antigravity: `agy usage --json` (a fake agy) gives each model group's 5h and weekly quota left.
cat > "$T/bin/agy" <<EOF
#!/bin/sh
[ "\$1 \$2" = "usage --json" ] || exit 1
cat <<'J'
{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
 {"name":"Gemini Models","buckets":[
  {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.0018,"reset_time":"2030-12-23T23:36:06Z"},
  {"id":"gemini-5h","window":"5h","remaining_fraction":0.75,"reset_time":"2030-12-21T01:14:18Z"}]},
 {"name":"Claude and GPT models","buckets":[
  {"id":"3p-weekly","window":"weekly","remaining_fraction":0,"reset_time":"2030-12-24T19:31:46Z"},
  {"id":"3p-5h","window":"5h","disabled":true,"remaining_fraction":1}]}]}}}
J
EOF
chmod +x "$T/bin/agy"
ag=$(COLUMNS=100 "$BOARD" --lead 7 --once | plain)
grep -qE 'agy gem +wk .*100%' <<<"$ag" && ! grep -qE 'agy gem .*5h' <<<"$ag" && ok agy_full_week_hides_5h || bad agy_full_week_hides_5h "$ag"
grep -qE 'claude .*5h .*7d' <<<"$out" && ok shorter_full_window_keeps_longer || bad shorter_full_window_keeps_longer "$out"
grep -qE 'agy c\+g +wk .*100%' <<<"$ag" && ! grep -qE 'agy c\+g .*5h' <<<"$ag" && ok agy_claude_gpt_quota_without_disabled || bad agy_claude_gpt_quota_without_disabled "$ag"
printf '#!/bin/sh\nexit 1\n' > "$T/bin/agy"
COLUMNS=100 "$BOARD" --lead 7 --once | plain | grep -qE 'agy gem +wk .*100%' && ok agy_cached_when_it_fails || bad agy_cached_when_it_fails "$("$BOARD" --lead 7 --once | plain)"
rm -f "$T/bin/agy" "$XDG_STATE_HOME/litterbox/usage/agy.json"

# OpenCode: this month's spend for each signed-in provider (a fake opencode), with no gauge. Meta is "muse".
cat > "$T/bin/opencode" <<'OC'
#!/bin/sh
case "$*" in
  "auth list --format json") echo '[{"id":"google","name":"Gemini API key"},{"id":"meta","name":"Meta"}]' ;;
  stats\ --days\ *\ --json) echo '{"cost":0.04627,"models":[{"model":{"id":"gemini-4-neon","providerID":"google"},"cost":0.03},{"model":{"id":"x","providerID":"google"},"cost":0.01627}]}' ;;
  *) exit 1 ;;
esac
OC
chmod +x "$T/bin/opencode"
oc=$(COLUMNS=100 "$BOARD" --lead 7 --once | plain)
grep -qE 'oc google +mo .*[$]0[.]05' <<<"$oc" && grep -qE 'oc muse +mo .*[$]0[.]00' <<<"$oc" && ! grep -qE 'oc .*▰' <<<"$oc" &&
  ok opencode_spend_per_provider || bad opencode_spend_per_provider "$oc"
rm -f "$T/bin/opencode" "$XDG_STATE_HOME/litterbox/usage/opencode.json"
COLUMNS=100 "$BOARD" --lead 7 --once | plain | grep -qE 'opencode +—' && ok opencode_without_stats || bad opencode_without_stats "$("$BOARD" --lead 7 --once | plain)"
# Codex accounts: ~/.codex and each ~/.codex-NAME with a login, each asked through its app-server (a fake codex).
cat > "$T/bin/codex" <<'CX'
#!/usr/bin/env python3
import json, os, sys
if sys.argv[1:] != ["app-server"]:
    sys.exit(1)
home = os.environ.get("CODEX_HOME") or os.path.expanduser("~/.codex")
used = json.load(open(os.path.join(home, "limits.json")))
for line in sys.stdin:
    m = json.loads(line)
    if m.get("method") == "account/rateLimits/read":
        print(json.dumps({"id": m["id"], "result": {"rateLimits": {
            "primary": {"usedPercent": used[0], "windowDurationMins": 300, "resetsAt": 2000000000},
            "secondary": {"usedPercent": used[1], "windowDurationMins": 10080, "resetsAt": 2000000000}}}}), flush=True)
CX
chmod +x "$T/bin/codex"
mkdir -p "$HOME/.codex" "$HOME/.codex-2" "$HOME/.codex-nologin"
echo '[100, 86]' > "$HOME/.codex/limits.json"; echo '[12, 40]' > "$HOME/.codex-2/limits.json"; touch "$HOME/.codex-2/auth.json"
cx=$(COLUMNS=100 "$BOARD" --lead 7 --once | plain)
grep -qE '^│ codex +5h .*100%.*wk .*86%' <<<"$cx" && grep -qE '^│ codex 2 +5h .* 12%.*wk .* 40%' <<<"$cx" && ! grep -q 'nologin' <<<"$cx" &&
  ok codex_line_per_account || bad codex_line_per_account "$cx"
rm -rf "$T/bin/codex" "$HOME/.codex-2" "$HOME/.codex-nologin" "$HOME/.codex" "$XDG_STATE_HOME"/litterbox/usage/codex*.json
done_tests
