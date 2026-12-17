#!/bin/sh
# Install litterbox for the coding agents found on this machine.
#   ./install.sh [--agents claude,codex,cursor,agy] [--dry-run] [--uninstall]
#                [--no-kitty-conf] [--no-shell]
# Backs up every file before changing it. Run it again to update; --uninstall
# removes only what it added.
# kpane and the tmux stand-in run /usr/bin/python3, so that is the one to check.
/usr/bin/python3 -I -B -c 'import sys; sys.exit(sys.version_info < (3, 7))' 2>/dev/null ||
  { echo "litterbox needs Python 3.7 or later at /usr/bin/python3" >&2; exit 1; }
exec /usr/bin/python3 -I -B "$(cd "$(dirname "$0")" && pwd)/lib/install.py" "$@"
