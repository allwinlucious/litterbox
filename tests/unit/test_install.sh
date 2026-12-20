#!/bin/bash
# Unit tests for install.sh in a throwaway HOME with fake agent CLIs.
. "$(dirname "$0")/lib.sh"
INSTALL=$ROOT/install.sh
setup_home() {
  unset CODEX_HOME; export HOME=$T/home XDG_CONFIG_HOME='' XDG_STATE_HOME='' KITTY_CONFIG_DIRECTORY='' SHELL=/bin/zsh PATH="$T/bin:/usr/bin:/bin"
  rm -rf "$HOME"; mkdir -p "$HOME/.claude" "$HOME/.config/kitty"
  for a in claude codex cursor-agent agy; do printf '#!/bin/sh\n' > "$T/bin/$a"; chmod +x "$T/bin/$a"; done
  # OpenCode: logs what it was asked; `service get disabled` answers $OC_DISABLED
  printf '#!/bin/sh\necho "$*" >> "%s/opencode.log"\n[ "$*" = "service get disabled" ] && echo "${OC_DISABLED:-false}"\nexit 0\n' "$T" > "$T/bin/opencode"
  chmod +x "$T/bin/opencode"; rm -f "$T/opencode.log"
  printf '{\n  "env": {"X": "1"},\n  "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "other-stop"}]}]}\n}\n' > "$HOME/.claude/settings.json"
  printf 'font_size 13\n' > "$HOME/.config/kitty/kitty.conf"
  printf 'export FOO=1\n' > "$HOME/.zshrc"
  cp "$HOME/.claude/settings.json" "$T/claude.orig"; cp "$HOME/.config/kitty/kitty.conf" "$T/kitty.orig"; cp "$HOME/.zshrc" "$T/zshrc.orig"
}
cmd_for() { printf '%s %s %s' "$(python3 -c 'import shlex,sys; print(shlex.quote(sys.argv[1]))' "$ROOT/hooks/litterbox-hook")" "$1" "$2"; }
snapshot() { (cd "$HOME" && find . -type f ! -name '*.bak-litterbox-*' | sort | xargs cat) | shasum; }

setup_home
"$INSTALL" >"$T/out" 2>&1; rc=$?
[ "$rc" = 0 ] && ok install_exit_0 || bad install_exit_0 "rc=$rc $(cat "$T/out")"
C=$HOME/.claude/settings.json
jq -e --arg c "$(cmd_for claude session-start)" '[.hooks.SessionStart[].hooks[].command] | index($c) != null' "$C" >/dev/null &&
  jq -e '.env.X == "1" and ([.hooks.Stop[].hooks[].command] | index("other-stop") != null)' "$C" >/dev/null &&
  jq -e --arg c "$(cmd_for claude failed)" '[.hooks.StopFailure[].hooks[].command] | index($c) != null' "$C" >/dev/null &&
  ok claude_merged || bad claude_merged "$(cat "$C")"
jq -e --arg c "$(cmd_for codex needs)" '[.hooks.PermissionRequest[].hooks[].command] | index($c) != null' "$HOME/.codex/hooks.json" >/dev/null &&
  ok codex_hooks || bad codex_hooks "$(cat "$HOME/.codex/hooks.json" 2>&1)"
jq -e --arg c "$(cmd_for cursor running)" '.version == 1 and ([.hooks.beforeSubmitPrompt[].command] | index($c) != null)' "$HOME/.cursor/hooks.json" >/dev/null &&
  ok cursor_hooks || bad cursor_hooks "$(cat "$HOME/.cursor/hooks.json" 2>&1)"
jq -e --arg c "$(cmd_for agy running)" '.["litterbox"].PreInvocation[0].command == $c and (.["litterbox"] | has("SessionStart") and has("Stop"))' "$HOME/.gemini/config/hooks.json" >/dev/null &&
  ok agy_hooks || bad agy_hooks "$(cat "$HOME/.gemini/config/hooks.json" 2>&1)"
grep -qx 'allow_remote_control socket-only' "$HOME/.config/kitty/kitty.conf" && grep -q '^listen_on unix:.*kitty-{kitty_pid}$' "$HOME/.config/kitty/kitty.conf" &&
  grep -qx 'font_size 13' "$HOME/.config/kitty/kitty.conf" && ok kitty_conf_block || bad kitty_conf_block "$(cat "$HOME/.config/kitty/kitty.conf")"
[ "$(grep -c 'shell/init.sh' "$HOME/.zshrc")" = 1 ] && ok zshrc_line || bad zshrc_line "$(cat "$HOME/.zshrc")"
[ "$(readlink "$HOME/.local/bin/kpane")" = "$ROOT/bin/kpane" ] && [ "$(readlink "$HOME/.local/bin/stage")" = "$ROOT/bin/stage" ] &&
  ok bin_links || bad bin_links "$(ls -l "$HOME/.local/bin" 2>&1)"
compgen -G "$HOME/.claude/settings.json.bak-litterbox-*" >/dev/null && ok backup_made || bad backup_made "$(ls "$HOME/.claude")"

OC=$HOME/.config/opencode/plugins/litterbox.js
grep -qF "export { default } from \"$ROOT/hooks/opencode-plugin.js\"" "$OC" && grep -qx 'service set disabled true' "$T/opencode.log" &&
  ok opencode_plugin_and_private_server || bad opencode_plugin_and_private_server "$(cat "$OC" "$T/opencode.log" 2>&1)"
before=$(snapshot); "$INSTALL" >/dev/null 2>&1
[ "$(snapshot)" = "$before" ] && ok idempotent || bad idempotent "second install changed files"
[ "$(grep -c 'service set' "$T/opencode.log")" = 1 ] && ok opencode_service_set_once || bad opencode_service_set_once "$(cat "$T/opencode.log")"

"$INSTALL" --uninstall >"$T/out" 2>&1; rc=$?
[ "$rc" = 0 ] && [ "$(jq -S . "$C")" = "$(jq -S . "$T/claude.orig")" ] && ok uninstall_claude || bad uninstall_claude "rc=$rc $(cat "$C")"
[ ! -e "$HOME/.codex/hooks.json" ] && [ ! -e "$HOME/.cursor/hooks.json" ] && [ ! -e "$HOME/.gemini/config/hooks.json" ] &&
  ok uninstall_removes_created || bad uninstall_removes_created "$(ls "$HOME/.codex" "$HOME/.cursor" "$HOME/.gemini/config" 2>&1)"
cmp -s "$HOME/.config/kitty/kitty.conf" "$T/kitty.orig" && cmp -s "$HOME/.zshrc" "$T/zshrc.orig" &&
  ok uninstall_restores_text || bad uninstall_restores_text "$(cat "$HOME/.config/kitty/kitty.conf" "$HOME/.zshrc")"
[ ! -e "$HOME/.local/bin/kpane" ] && [ ! -e "$HOME/.local/bin/stage" ] && ok uninstall_links || bad uninstall_links x
[ ! -e "$OC" ] && grep -qx 'service unset disabled' "$T/opencode.log" && ok uninstall_opencode || bad uninstall_opencode "$(ls "$(dirname "$OC")" 2>&1; cat "$T/opencode.log")"

# OpenCode: the user's own litterbox.js and their own service setting are left alone
setup_home; mkdir -p "$(dirname "$OC")"; echo 'export default {}' > "$OC"
OC_DISABLED=true "$INSTALL" >"$T/out" 2>&1; rc=$?
[ "$(cat "$OC")" = 'export default {}' ] && grep -q 'problem: OpenCode' "$T/out" && ok opencode_own_plugin_kept || bad opencode_own_plugin_kept "rc=$rc $(cat "$T/out")"
rm "$OC"; OC_DISABLED=true "$INSTALL" >/dev/null 2>&1; "$INSTALL" --uninstall >/dev/null 2>&1
! grep -q 'service set\|service unset' "$T/opencode.log" && ok opencode_own_service_setting_kept || bad opencode_own_service_setting_kept "$(cat "$T/opencode.log")"

# user already chose a different remote-control setup: leave kitty.conf alone
setup_home; printf 'allow_remote_control yes\n' >> "$HOME/.config/kitty/kitty.conf"; cp "$HOME/.config/kitty/kitty.conf" "$T/kitty.orig"
"$INSTALL" >"$T/out" 2>&1
cmp -s "$HOME/.config/kitty/kitty.conf" "$T/kitty.orig" && grep -qi 'kitty.conf' "$T/out" && ok kitty_conflict_skipped ||
  bad kitty_conflict_skipped "$(cat "$T/out")"

# --dry-run writes nothing; --agents limits the agents
setup_home; before=$(snapshot)
"$INSTALL" --dry-run >/dev/null 2>&1
[ "$(snapshot)" = "$before" ] && [ ! -e "$HOME/.local/bin/kpane" ] && ok dry_run || bad dry_run "files changed"
"$INSTALL" --agents codex >/dev/null 2>&1
[ -e "$HOME/.codex/hooks.json" ] && [ ! -e "$HOME/.cursor/hooks.json" ] && cmp -s "$C" "$T/claude.orig" &&
  ok agents_flag || bad agents_flag "$(ls "$HOME/.cursor" 2>&1)"

# an agent that isn't installed is skipped
setup_home; rm "$T/bin/agy"
"$INSTALL" >/dev/null 2>&1
[ ! -e "$HOME/.gemini/config/hooks.json" ] && ok missing_agent_skipped || bad missing_agent_skipped x
# --- review fixes ---------------------------------------------------------
# unusual shapes and look-alike user hooks survive install + uninstall
setup_home
printf '{"hooks": {"Foo": {"not": "a list"}, "Bar": [], "Stop": [{"hooks": [{"type": "command", "command": "echo litterbox-hook is great"}]}]}}\n' > "$C"
cp "$C" "$T/claude.orig"
"$INSTALL" --agents claude >/dev/null 2>&1; "$INSTALL" --uninstall >/dev/null 2>&1
[ "$(jq -S . "$C")" = "$(jq -S . "$T/claude.orig")" ] && ok unusual_shapes_preserved || bad unusual_shapes_preserved "$(cat "$C")"

# uninstall on a machine that never installed changes nothing
setup_home; mkdir -p "$HOME/.codex" "$HOME/.cursor"; echo '{}' > "$HOME/.codex/hooks.json"; echo '{"version": 1}' > "$HOME/.cursor/hooks.json"
"$INSTALL" --uninstall >/dev/null 2>&1
[ -e "$HOME/.codex/hooks.json" ] && [ -e "$HOME/.cursor/hooks.json" ] && ok uninstall_keeps_foreign_files || bad uninstall_keeps_foreign_files x

# blank lines around the user's text survive a round trip
setup_home; printf '\n\nexport A=1\n\n' > "$HOME/.zshrc"; printf '\n# mine\n\n' > "$HOME/.config/kitty/kitty.conf"
cp "$HOME/.zshrc" "$T/z"; cp "$HOME/.config/kitty/kitty.conf" "$T/k"
"$INSTALL" >/dev/null 2>&1; "$INSTALL" --uninstall >/dev/null 2>&1
cmp -s "$HOME/.zshrc" "$T/z" && cmp -s "$HOME/.config/kitty/kitty.conf" "$T/k" && ok blank_lines_roundtrip ||
  bad blank_lines_roundtrip "$(od -c "$HOME/.zshrc" | head -3)"

# a config that is a symlink (dotfile managers) stays a symlink
setup_home; mkdir -p "$HOME/dotfiles"; mv "$C" "$HOME/dotfiles/settings.json"; ln -s "$HOME/dotfiles/settings.json" "$C"
"$INSTALL" --agents claude >/dev/null 2>&1
[ -L "$C" ] && jq -e '.hooks.SessionStart' "$HOME/dotfiles/settings.json" >/dev/null && ok symlinked_config || bad symlinked_config "$(ls -l "$C")"

# a bad shape is reported, nothing crashes, the file is left alone
setup_home; mkdir -p "$HOME/.codex"; echo '{"hooks": null}' > "$HOME/.codex/hooks.json"
"$INSTALL" >"$T/out" 2>&1; rc=$?
[ "$rc" != 0 ] && ! grep -q Traceback "$T/out" && grep -qi codex "$T/out" && [ "$(cat "$HOME/.codex/hooks.json")" = '{"hooks": null}' ] &&
  ok bad_shape_reported || bad bad_shape_reported "rc=$rc $(cat "$T/out")"

# a checkout path with shell characters still works
setup_home; W="$T/we ird \$x & y's"; mkdir -p "$W"; cp -R "$ROOT/." "$W/"
"$W/install.sh" --agents cursor,claude >/dev/null 2>&1
cmd=$(jq -r '.hooks.beforeSubmitPrompt[0].command' "$HOME/.cursor/hooks.json")
[ "$(echo '{}' | sh -c "$cmd")" = '{"continue":true}' ] && ok quoted_hook_command || bad quoted_hook_command "$cmd"
"$W/install.sh" --agents cursor,claude >/dev/null 2>&1
[ "$(jq '.hooks.beforeSubmitPrompt | length' "$HOME/.cursor/hooks.json")" = 1 ] && ok quoted_path_reinstall_no_duplicates ||
  bad quoted_path_reinstall_no_duplicates "$(cat "$HOME/.cursor/hooks.json")"
( unset LITTERBOX_DIR; . "$HOME/.zshrc" 2>/dev/null; [ "$(cd "$LITTERBOX_DIR" && pwd -P)" = "$(cd "$W" && pwd -P)" ] ) && ok quoted_rc_line || bad quoted_rc_line "$(cat "$HOME/.zshrc")"

# CODEX_HOME is respected; Codex SessionEnd stays within its 3 s limit
setup_home; export CODEX_HOME=$T/codexhome
"$INSTALL" --agents codex >/dev/null 2>&1
jq -e '.hooks.SessionEnd[0].hooks[0].timeout <= 3' "$CODEX_HOME/hooks.json" >/dev/null && [ ! -e "$HOME/.codex/hooks.json" ] &&
  ok codex_home || bad codex_home "$(ls "$CODEX_HOME" "$HOME/.codex" 2>&1)"
unset CODEX_HOME

# the socket goes in a per-user place, not shared /tmp
setup_home; "$INSTALL" >/dev/null 2>&1
grep -q '^listen_on unix:' "$HOME/.config/kitty/kitty.conf" && ! grep -q '^listen_on unix:/tmp/' "$HOME/.config/kitty/kitty.conf" &&
  ok private_socket || bad private_socket "$(grep listen_on "$HOME/.config/kitty/kitty.conf")"

# settings in an included file count; a non-splits layout gets a note
setup_home; printf 'include extra.conf\nenabled_layouts tall\n' > "$HOME/.config/kitty/kitty.conf"; printf 'allow_remote_control yes\n' > "$HOME/.config/kitty/extra.conf"
cp "$HOME/.config/kitty/kitty.conf" "$T/k"
"$INSTALL" >"$T/out" 2>&1
cmp -s "$HOME/.config/kitty/kitty.conf" "$T/k" && ok include_respected || bad include_respected "$(cat "$HOME/.config/kitty/kitty.conf")"
grep -q 'splits' "$T/out" && ok layout_note || bad layout_note "$(cat "$T/out")"
# Files that existed before install survive uninstall (emptied, not deleted), symlinks included.
setup_home; mkdir -p "$HOME/.codex" "$HOME/dotfiles" "$HOME/.cursor"
printf '{}\n' > "$HOME/.codex/hooks.json"
printf '{"version": 1}\n' > "$HOME/dotfiles/cursor.json"; ln -s "$HOME/dotfiles/cursor.json" "$HOME/.cursor/hooks.json"
"$INSTALL" >/dev/null 2>&1; "$INSTALL" --uninstall >/dev/null 2>&1
[ "$(jq -c . "$HOME/.codex/hooks.json" 2>&1)" = '{}' ] && [ -L "$HOME/.cursor/hooks.json" ] &&
  [ "$(jq -c . "$HOME/dotfiles/cursor.json")" = '{"version":1}' ] && ok preexisting_files_kept ||
  bad preexisting_files_kept "$(ls -l "$HOME/.codex" "$HOME/.cursor" 2>&1; cat "$HOME/dotfiles/cursor.json")"

# Only our exact command counts as ours: a user hook that merely ends like ours stays.
setup_home
jq '.hooks.Stop += [{"hooks": [{"type": "command", "command": "echo litterbox-hook claude stop"}]}]' "$C" > "$T/s" && cp "$T/s" "$C" && cp "$C" "$T/claude.orig"
"$INSTALL" >/dev/null 2>&1; "$INSTALL" --uninstall >/dev/null 2>&1
[ "$(jq -S . "$C")" = "$(jq -S . "$T/claude.orig")" ] && ok lookalike_suffix_kept || bad lookalike_suffix_kept "$(cat "$C")"

# An Antigravity "litterbox" entry in a shape we don't know is left alone.
setup_home; mkdir -p "$HOME/.gemini/config"; G=$HOME/.gemini/config/hooks.json
printf '{"litterbox": {"Stop": {"command": "x"}}}\n' > "$G"; cp "$G" "$T/g"
"$INSTALL" --uninstall >"$T/out" 2>&1
cmp -s "$G" "$T/g" && grep -q problem "$T/out" && ok agy_unknown_shape_kept || bad agy_unknown_shape_kept "$(cat "$G" "$T/out")"

# Duplicate JSON keys would lose one of the values: leave the file alone.
setup_home; printf '{"env": {"A": "1"}, "env": {"B": "2"}}\n' > "$C"; cp "$C" "$T/d"
"$INSTALL" --agents claude >"$T/out" 2>&1
cmp -s "$C" "$T/d" && grep -qi duplicate "$T/out" && ok duplicate_keys_kept || bad duplicate_keys_kept "$(cat "$C" "$T/out")"

# A block with a missing end marker is reported, and nothing after it is touched.
setup_home; printf 'export A=1\n\n# >>> litterbox >>>\nold line\nexport KEEP=1\n' > "$HOME/.zshrc"; cp "$HOME/.zshrc" "$T/z"
"$INSTALL" >/dev/null 2>&1; "$INSTALL" --uninstall >"$T/out" 2>&1
grep -qx 'export KEEP=1' "$HOME/.zshrc" && grep -q problem "$T/out" && ok malformed_block_kept || bad malformed_block_kept "$(cat "$HOME/.zshrc" "$T/out")"

# Uninstalling one agent keeps what the others still use.
setup_home; "$INSTALL" >/dev/null 2>&1; "$INSTALL" --uninstall --agents codex >/dev/null 2>&1
[ -L "$HOME/.local/bin/kpane" ] && grep -q 'shell/init.sh' "$HOME/.zshrc" && grep -q litterbox "$HOME/.config/kitty/kitty.conf" &&
  ! grep -q litterbox-hook "$HOME/.codex/hooks.json" 2>/dev/null && ok scoped_uninstall_keeps_shared ||
  bad scoped_uninstall_keeps_shared "$(ls -l "$HOME/.local/bin" 2>&1; cat "$HOME/.zshrc")"

# Settings in a recursive globinclude are found.
setup_home; mkdir -p "$HOME/.config/kitty/kitty.d/a/b"
printf 'globinclude kitty.d/**/*.conf\n' > "$HOME/.config/kitty/kitty.conf"
printf 'allow_remote_control yes\nlisten_on unix:/tmp/k\n' > "$HOME/.config/kitty/kitty.d/a/b/rc.conf"; cp "$HOME/.config/kitty/kitty.conf" "$T/k"
"$INSTALL" >/dev/null 2>&1
cmp -s "$HOME/.config/kitty/kitty.conf" "$T/k" && ok recursive_include || bad recursive_include "$(cat "$HOME/.config/kitty/kitty.conf")"
# A hook file the user replaced after install is theirs: uninstall empties it, never deletes it.
setup_home; "$INSTALL" --agents codex >/dev/null 2>&1
rm "$HOME/.codex/hooks.json"; printf '{}\n' > "$HOME/.codex/hooks.json"
"$INSTALL" --agents codex >/dev/null 2>&1; "$INSTALL" --uninstall >/dev/null 2>&1
[ "$(jq -c . "$HOME/.codex/hooks.json" 2>&1)" = '{}' ] && ok replaced_file_kept || bad replaced_file_kept "$(ls -la "$HOME/.codex" 2>&1)"
# Claude Code gets litterbox's status line (usage for the board) unless it already has one
setup_home; "$INSTALL" --agents claude >/dev/null 2>&1
jq -e --arg c "$ROOT/hooks/litterbox-statusline" '.statusLine.command == $c and .statusLine.type == "command"' "$HOME/.claude/settings.json" >/dev/null &&
  ok statusline_added || bad statusline_added "$(cat "$HOME/.claude/settings.json")"
"$INSTALL" --uninstall >/dev/null 2>&1
jq -e 'has("statusLine") | not' "$HOME/.claude/settings.json" >/dev/null && ok statusline_removed || bad statusline_removed "$(cat "$HOME/.claude/settings.json")"
setup_home; jq '.statusLine = {"type": "command", "command": "my-line"}' "$C" > "$T/c" && cp "$T/c" "$C"
"$INSTALL" --agents claude >"$T/out" 2>&1; "$INSTALL" --uninstall >/dev/null 2>&1
jq -e '.statusLine.command == "my-line"' "$C" >/dev/null && grep -q 'status line' "$T/out" && ok own_statusline_kept || bad own_statusline_kept "$(cat "$C" "$T/out")"
done_tests
