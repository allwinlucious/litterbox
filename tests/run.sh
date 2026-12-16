#!/bin/bash
# Run the unit tests (no kitty needed). Live tests: tests/live/test_stage.sh from a kitty window.
cd "$(dirname "$0")/.." || exit 1
status=0
for t in tests/unit/test_*.sh; do echo "== $t"; bash "$t" || status=1; done
exit $status
