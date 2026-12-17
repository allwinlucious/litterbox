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
done_tests
