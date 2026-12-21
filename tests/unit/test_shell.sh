#!/bin/bash
# Unit tests for shell/init.sh.
. "$(dirname "$0")/lib.sh"
# A user's own `claude` alias must not break loading, and stays theirs.
for sh in zsh bash; do
  command -v "$sh" >/dev/null || continue
  printf '%s\n' '[ -n "$BASH_VERSION" ] && shopt -s expand_aliases' 'alias claude="echo mine"' \
    '. "$LITTERBOX_DIR/shell/init.sh"' 'claude' > "$T/rc.sh"
  out=$(LITTERBOX_DIR=$ROOT "$sh" "$T/rc.sh" 2>&1)
  [ "$out" = mine ] && ok "${sh}_alias_kept" || bad "${sh}_alias_kept" "$out"
done
# A copy of the shell that keeps only functions not starting with "_" (as Claude Code's
# shell snapshots do) still runs `claude`; the old helper name keeps working too.
printf '#!/bin/sh\necho "real claude $*"\n' > "$T/bin/claude"; chmod +x "$T/bin/claude"
printf '%s\n' '. "$LITTERBOX_DIR/shell/init.sh"' 'for f in $(compgen -A function | grep "^_"); do unset -f "$f"; done' 'claude hi' > "$T/snap.sh"
out=$(LITTERBOX_DIR=$ROOT bash "$T/snap.sh" 2>&1)
[ "$out" = "real claude hi" ] && ok claude_works_without_underscore_functions || bad claude_works_without_underscore_functions "$out"
printf '%s\n' '. "$LITTERBOX_DIR/shell/init.sh"' '_litterbox_env claude old' > "$T/old.sh"
out=$(LITTERBOX_DIR=$ROOT bash "$T/old.sh" 2>&1)
[ "$out" = "real claude old" ] && ok old_helper_name_works || bad old_helper_name_works "$out"
done_tests
