# shellcheck shell=sh
# litterbox shell setup, sourced from ~/.zshrc or ~/.bashrc by install.sh
# (which sets LITTERBOX_DIR first).
#
# In kitty with remote control on, `claude` starts as if inside tmux, with a
# tmux stand-in that opens kitty windows, so agent-team teammates appear as
# split panes beside the lead. LITTERBOX_TEAMS=0 turns this off.
# Wrap your own launchers the same way: alias c='_litterbox_env claude'
_litterbox_env() {
  if [ -n "$KITTY_WINDOW_ID" ] && [ -n "$KITTY_LISTEN_ON" ] && [ -z "$TMUX" ] &&
     [ "${LITTERBOX_TEAMS:-1}" != 0 ] && [ -n "$LITTERBOX_DIR" ]; then
    TMUX="/tmp/kitty-tmux-shim-${KITTY_PID},${KITTY_PID},0" TMUX_PANE="%${KITTY_WINDOW_ID}" \
      PATH="$LITTERBOX_DIR/tmux-shim:$PATH" "$@"
  else
    "$@"
  fi
}
# Skipped if you already have a `claude` alias (eval keeps the alias from breaking
# this definition); wrap that alias with _litterbox_env instead.
alias claude >/dev/null 2>&1 || eval 'claude() { _litterbox_env command claude "$@"; }'
