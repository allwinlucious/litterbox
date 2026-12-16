# shellcheck shell=sh
# kitty-agents shell setup, sourced from ~/.zshrc or ~/.bashrc by install.sh
# (which sets KITTY_AGENTS_DIR first).
#
# In kitty with remote control on, `claude` starts as if inside tmux, with a
# tmux stand-in that opens kitty windows, so agent-team teammates appear as
# split panes beside the lead. KITTY_AGENTS_TEAMS=0 turns this off.
# Wrap your own launchers the same way: alias c='_kitty_agents_env claude'
_kitty_agents_env() {
  if [ -n "$KITTY_WINDOW_ID" ] && [ -n "$KITTY_LISTEN_ON" ] && [ -z "$TMUX" ] &&
     [ "${KITTY_AGENTS_TEAMS:-1}" != 0 ] && [ -n "$KITTY_AGENTS_DIR" ]; then
    TMUX="/tmp/kitty-tmux-shim-${KITTY_PID},${KITTY_PID},0" TMUX_PANE="%${KITTY_WINDOW_ID}" \
      PATH="$KITTY_AGENTS_DIR/tmux-shim:$PATH" "$@"
  else
    "$@"
  fi
}
claude() { _kitty_agents_env command claude "$@"; }
