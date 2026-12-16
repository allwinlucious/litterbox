#!/bin/sh
# Install kitty-agents for the coding agents found on this machine.
#   ./install.sh [--agents claude,codex,cursor,agy] [--dry-run] [--uninstall]
#                [--no-kitty-conf] [--no-shell]
# Backs up every file before changing it. Run it again to update; --uninstall
# removes only what it added.
command -v python3 >/dev/null 2>&1 || { echo "kitty-agents needs python3" >&2; exit 1; }
exec python3 -I "$(cd "$(dirname "$0")" && pwd)/lib/install.py" "$@"
