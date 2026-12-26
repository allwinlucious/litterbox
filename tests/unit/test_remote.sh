#!/bin/bash
# Unit tests for `kpane remote` and the agents elsewhere on the board (lib/remote.py).
. "$(dirname "$0")/lib.sh"
BOARD=$ROOT/lib/board.py KP=$ROOT/bin/kpane
export HOME=$T/home XDG_STATE_HOME=$T/state; unset CODEX_HOME; mkdir -p "$HOME"
export LITTERBOX_CURSOR_API=http://127.0.0.1:9
printf '#!/bin/sh\nexit 0\n' > "$T/bin/security"; chmod +x "$T/bin/security"
plain() { sed $'s/\x1b\\]8;;[^\x1b]*\x1b\\\\//g; s/\x1b\\[[0-9;?]*[A-Za-z]//g'; }
in_kitty
printf '[{"id":1,"tabs":[{"windows":[{"id":7,"pid":999999,"user_vars":{}}]}]}]' > "$KLS"
board() { COLUMNS=${1:-100} "$BOARD" --lead 7 --once | plain; }
R=$XDG_STATE_HOME/litterbox/remote
set_() { local n=$1; shift; "$KP" remote set "$n" --cli claude --model opus "$@"; }
field() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get(sys.argv[2]))' "$R/$1.json" "$2"; }

today=$(board)
mkdir -p "$R"; [ "$(board)" = "$today" ] && ok empty_folder_changes_nothing || bad empty_folder_changes_nothing "$(board)"
rmdir "$R"

out_kitty
set_ a --title "Cloud ticket" --place cloud --state running --url https://claude.ai/code/session_x && ok set_works_outside_kitty || bad set_works_outside_kitty "rc=$?"
set_ b --title "PC ticket" --place pc --state review --note "round 1"
set_ c --title "Mac ticket" --place mac --state waiting
set_ d --title "Box ticket" --place "lab box" --state done
in_kitty
out=$(board)
[ "$(grep -oE '^│ +(Mac|PC|Cloud|lab box) ' <<<"$out" | tr -d '│' | tr -d ' ' | tr '\n' ' ')" = "Mac PC Cloud labbox " ] && ok grouped_by_place || bad grouped_by_place "$out"
grep -qE 'Cloud ticket +claude opus .*running' <<<"$out" && grep -qE 'PC ticket .*review' <<<"$out" && grep -q 'round 1' <<<"$out" &&
  ! grep -q 'no agents yet' <<<"$out" && ok rows_and_note || bad rows_and_note "$out"
COLUMNS=100 "$BOARD" --lead 7 --once | grep -qF $'\x1b]8;;https://claude.ai/code/session_x\x1b\\' && ok title_links_to_url || bad title_links_to_url "no link"
[ -z "$(ls -A "$R" | grep -v '\.json$')" ] && ok no_temp_files_left || bad no_temp_files_left "$(ls -A "$R")"

since=$(field a since); sleep 1; set_ a --title "Cloud ticket" --place cloud --state review
[ "$(field a since)" = "$since" ] && ok since_is_kept || bad since_is_kept "$since $(field a since)"
ended=$(field d ended); set_ d --title "Box ticket" --place "lab box" --state done
[ "$(field d ended)" = "$ended" ] && ok end_time_is_kept || bad end_time_is_kept "$ended $(field d ended)"
set_ d --title "Box ticket" --place "lab box" --state running
[ "$(field d ended)" = None ] && [ "$(field d since)" != "$(python3 -c "print($ended)")" ] && ok restart_starts_anew || bad restart_starts_anew "$(cat "$R/d.json")"

"$KP" remote rm d && "$KP" remote rm d && [ ! -e "$R/d.json" ] && ok rm_removes || bad rm_removes "$(ls "$R")"
for n in ../x .x -x "a b" a/b; do "$KP" remote set --title t --place pc --cli c --model m --state done -- "$n" 2>/dev/null; [ $? = 2 ] || { bad unsafe_name "$n"; break; }; done
[ ! -e "$R/../x.json" ] && [ "$(ls -A "$R" | wc -l | tr -d ' ')" = 3 ] && ok unsafe_names_refused || bad unsafe_names_refused "$(ls -A "$R")"
set_ e --title t --place pc --state nonsense 2>/dev/null; [ $? = 2 ] && ok unknown_state_refused || bad unknown_state_refused

printf '[{"id":1,"tabs":[{"windows":[{"id":7,"pid":999999,"user_vars":{}},{"id":8,"pid":999999,"title":"s","user_vars":{"helper_of":"7","kpane_role":"stage","kpane_stage":"python: build the whole package"}}]}]}]' > "$KLS"
for w in 60 85; do
  out=$(board $w | sed 's|…|.|g'); mac=$(grep 'python' <<<"$out"); pc=$(grep 'PC ticket' <<<"$out")
  col() { awk -v a="$2" '{ print index($0, a) }' <<<"$1"; }
  grep -q "───────── python" <<<"$mac" && grep -q "───────── PC ticket" <<<"$pc" && [ "$(col "$mac" python)" = "$(col "$pc" "PC ticket")" ] &&
    [ "$(col "$mac" working)" = "$(col "$pc" review)" ] && ok "mac_row_like_the_others_$w" || bad "mac_row_like_the_others_$w" "$out"
done

rm -f "$R"/*.json
now=$(date +%s)
entry() { # file state at [more]
  printf '{"title":"%s","place":"pc","cli":"claude","model":"opus","state":"%s","at":%s%s}' "$1" "$2" "$3" "$4" > "$R/$1.json"; }
entry old running $((now - 900)) ",\"since\":$((now - 1000))"
entry gone done $((now - 700))
entry gone2 failed "$now" ",\"ended\":$((now - 700))"
entry fresh failed "$now" ",\"ended\":$((now - 60))"
entry mine running "$now" ',"lead":7'
entry other running "$now" ',"lead":8'
printf '{"title":"half' > "$R/half.json"; printf '[1]' > "$R/list.json"; printf '\xff\xfe' > "$R/bytes.json"
entry nan running NaN; entry huge running "1$(printf '0%.0s' $(seq 400))"; entry deep running "$now" ",\"x\":$(printf '[%.0s' $(seq 5000))"
mkdir "$R/dir.json"; mkfifo "$R/fifo.json"
printf '{"title":"ev\\u001b[31mil\\u009b2J\\u202e\\n%s","place":"pc","state":"running","at":%s,"note":"\\ud800x","url":"javascript:x"}' \
  "$(printf '漢%.0s' $(seq 60))" "$now" > "$R/evil.json"
out=$(board 2>&1)
grep -q 'no news for 15 min' <<<"$out" && ok stale_is_marked || bad stale_is_marked "$out"
! grep -q 'gone' <<<"$out" && grep -q 'fresh .*failed' <<<"$out" && ok ended_leaves_after_10_min || bad ended_leaves_after_10_min "$out"
grep -q ' mine ' <<<"$out" && ! grep -q ' other ' <<<"$out" && ok only_this_leads_entries || bad only_this_leads_entries "$out"
! grep -qE 'half|nan|huge|deep|Traceback' <<<"$out" && ok bad_files_skipped || bad bad_files_skipped "$out"
raw=$(COLUMNS=100 "$BOARD" --lead 7 --once)
grep -q 'ev\[31mil2J漢' <<<"$out" && ! grep -qF $'\x1b[31m' <<<"$raw" && ! grep -qF $'\x1b]8;;javascript' <<<"$raw" &&
  ok text_is_cleaned || bad text_is_cleaned "$out"
for w in 30 50 100; do
  long=$(board $w | sed '/─ usage/,$d' | python3 -c 'import sys,unicodedata as u; print(max(sum(2 if u.east_asian_width(c) in "WF" else 1 for c in l) for l in sys.stdin.read().rstrip("\n").split("\n")))')
  [ "$long" -le $w ] || bad "fits_$w" "width $long: $(board $w)"
  [ "$long" -le $w ] && ok "fits_$w"
done
done_tests
