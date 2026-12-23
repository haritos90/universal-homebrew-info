#!/usr/bin/env bash
# Builds the table from a made-up store and made-up save places, and checks the result. Needs no network.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
store=$here/store.unistore
saves=$here/saves.tsv
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
columns='name\tkeys\tverdict\tform\tpath\tfiles\tnot_save\tholds\tmakes_folder\ttrust\tsource\tcommit\n'

# check DESCRIPTION EXPECTED ACTUAL
check() {
  if [ "$2" = "$3" ]; then
    echo "ok    $1"
  else
    echo "FAIL  $1: expected [$2], got [$3]"
    failed=$((failed + 1))
  fi
}

# build NAME STORE SAVES: builds in work/NAME from copies of the scripts and keeps the status, stdout and stderr there.
build() {
  mkdir "$work/$1"
  cp "$root/build.sh" "$root/title-id.sh" "$root/table.jq" "$work/$1/"
  local status=0
  (cd "$work/$1" && ./build.sh "$2" "$3" > out 2> err) || status=$?
  echo "$status" > "$work/$1/status"
}

status() { cat "$work/$1/status"; }

# stopped NAME: stopped when the build failed
stopped() { if [ "$(status "$1")" != 0 ]; then echo stopped; else echo went on; fi; }

# cell NAME APP COLUMN: one cell of the table built in work/NAME
cell() { awk -F '\t' -v n="$2" -v c="$3" '$1 == n { print $c }' "$work/$1/homebrew.tsv"; }

# details NAME APP: the path of the details file of an app
details() { echo "$work/$1/apps/$(cell "$1" "$2" 11).tsv"; }

# save_lines NAME APP: the save lines of an app's details file, tabs shown as |
save_lines() { grep '^save' "$(details "$1" "$2")" | tr '\t' '|' || true; }

# has_error NAME TEXT: 1 when the error output holds the text
has_error() { grep -c -F -- "$2" "$work/$1/err" || true; }

# rejects NAME LINE DESCRIPTION: a hand-kept line the build must refuse
rejects() {
  { printf "$columns"; printf '%b' "$2"; } > "$work/$1.tsv"
  build "$1" "$store" "$work/$1.tsv"
  check "$3" stopped "$(stopped "$1")"
}

printf "$columns" > "$work/empty.tsv"
build with "$store" "$saves"
build without "$store" "$work/empty.tsv"

check "the build with the save places succeeds" 0 "$(status with)"
check "the build without them succeeds" 0 "$(status without)"
check "the last two columns are app and saves" "app saves" "$(head -1 "$work/with/homebrew.tsv" | cut -f 11-12 | tr '\t' ' ')"
check "the table has nine apps" 9 "$(($(wc -l < "$work/with/homebrew.tsv") - 1))"

# The words, and the empty cell of an app that was not judged.
check "a game with a save place says card" card "$(cell with "Alpha Quest" 12)"
check "a game that keeps only settings says settings-only" settings-only "$(cell with "Cobalt Run" 12)"
check "a game without a save says none" none "$(cell with "Foxtrot Racer" 12)"
check "a game nobody could read says unknown" unknown "$(cell with "Golf Tour" 12)"
check "an app that was not judged has an empty cell" "" "$(cell with "Delta Pad" 12)"
check "that row still has twelve cells" 12 "$(awk -F '\t' '$1 == "Delta Pad" { print NF }' "$work/with/homebrew.tsv")"
check "without the save places no app has a word" "" "$(tail -n +2 "$work/without/homebrew.tsv" | cut -f 12 | sort -u)"

# A match by id, by file name whatever its case, by name.
check "a line matches by id" card "$(cell with "Alpha Quest" 12)"
check "a line matches by file name, whatever its case" card "$(cell with "Brick Smash" 12)"
check "a line matches by name when the row has no id and no file" settings-only "$(cell with "Cobalt Run" 12)"
check "a line matches by name when it has no keys" card "$(cell with "Iris Duo Plus" 12)"

# The save lines.
check "one path for both forms is one line" \
  "save|any|sdmc:/3ds/AlphaQuest/|slot*.sav|config.ini|saved games|yes|source" "$(save_lines with "Alpha Quest")"
check "a game whose forms differ has a line for each" \
  "save|3dsx|./|echo?.sav|echo.cfg|progress|yes|source
save|cia|sdmc:/3ds/EchoMaze/|echo?.sav|echo.cfg|progress|yes|source" "$(save_lines with "Echo Maze")"
check "a none game has no save line" "" "$(save_lines with "Foxtrot Racer")"
check "an unknown game has no save line" "" "$(save_lines with "Golf Tour")"
check "an app that was not judged has no save line" "" "$(save_lines with "Delta Pad")"
check "the save line comes before the first script line" 1 \
  "$(awk '/^save/ { s = NR } /^script/ && !f { f = NR } END { print (s < f) }' "$(details with "Alpha Quest")")"

# A line that matches nothing is a warning, and the build goes on.
check "a line for no app is only a warning" "warning: saves.tsv line 9 (Gone Game) matches no app of the table" "$(cat "$work/with/err")"

# A line that matches two apps is an error, and nothing is written.
{ cat "$saves"; printf 'Iris Shared\tid:A0009\tcard\tany\tsdmc:/3ds/Iris/\tiris.sav\t\tprogress\tyes\tsource\t\t\n'; } > "$work/two.tsv"
build two "$store" "$work/two.tsv"
check "a line for two apps stops the build" stopped "$(stopped two)"
check "the error names the line and both apps" 1 "$(has_error two 'saves.tsv line 12 (Iris Shared) matches 2 apps: Iris Duo, Iris Duo Plus')"
check "nothing is written after that error" "" "$(ls "$work/two" | grep -E '^(homebrew|apps)' || true)"

# Lines the build cannot read are errors.
rejects form 'Alpha Quest\tid:A0001\tcard\tboth\tsdmc:/3ds/A/\ta.sav\t\t\t\tsource\t\t\n' "an unknown form is an error"
rejects path 'Alpha Quest\tid:A0001\tcard\tany\t/3ds/A/\ta.sav\t\t\t\tsource\t\t\n' "a path off the card is an error"
rejects folder 'Alpha Quest\tid:A0001\tcard\tany\tsdmc:/3ds/A\ta.sav\t\t\t\tsource\t\t\n' "a path that does not end in a slash is an error"
rejects verdict 'Alpha Quest\tid:A0001\tsaved\tany\tsdmc:/3ds/A/\ta.sav\t\t\t\tsource\t\t\n' "an unknown verdict is an error"
rejects key 'Alpha Quest\tA0001\tcard\tany\tsdmc:/3ds/A/\ta.sav\t\t\t\tsource\t\t\n' "a key without its kind is an error"
rejects cells 'Alpha Quest\tid:A0001\tcard\n' "a line with too few cells is an error"
rejects pattern 'Alpha Quest\tid:A0001\tcard\tany\tsdmc:/3ds/A/\t/a.sav\t\t\t\tsource\t\t\n' "a pattern that starts with a slash is an error"
rejects none 'Alpha Quest\tid:A0001\tnone\tany\tsdmc:/3ds/A/\ta.sav\t\t\t\tsource\t\t\n' "a none line with a save place is an error"
rejects clash 'Alpha Quest\tid:A0001\tcard\tany\tsdmc:/3ds/A/\ta.sav\t\t\t\tsource\t\t\nAlpha Quest\tid:A0001\tnone\t\t\t\t\t\t\tsource\t\t\n' "two verdicts for one app are an error"
printf 'name\tkeys\n' > "$work/short.tsv"
build short "$store" "$work/short.tsv"
check "a first line that does not name the columns is an error" stopped "$(stopped short)"
build missing "$store" "$work/not-there.tsv"
check "a missing save places file is an error" stopped "$(stopped missing)"

# Everything else in the table stays as it is.
same=$(cmp -s <(cut -f 1-10 "$work/without/homebrew.tsv") <(cut -f 1-10 "$work/with/homebrew.tsv") && echo same || echo different)
check "every cell but app and saves is the same with and without" same "$same"
check "an app with no line has the same row with and without" \
  "$(awk -F '\t' '$1 == "Delta Pad"' "$work/without/homebrew.tsv")" "$(awk -F '\t' '$1 == "Delta Pad"' "$work/with/homebrew.tsv")"
check "six apps get another details file" 6 \
  "$(paste <(cut -f 1,11 "$work/without/homebrew.tsv") <(cut -f 11 "$work/with/homebrew.tsv") | awk -F '\t' 'NR > 1 && $2 != $3' | wc -l | tr -d ' ')"
unchanged=$(for n in "Delta Pad" "Foxtrot Racer" "Golf Tour"; do cmp "$(details without "$n")" "$(details with "$n")" 2>&1; done)
check "the other apps keep their details files" "" "$unchanged"

# The hash file: the table's hash, then the time to sign.
SOURCE_DATE_EPOCH=1700000000 build timed "$store" "$saves"
check "the hash file's first line is the table's hash" \
  "$(openssl dgst -sha256 -r "$work/timed/homebrew.tsv" | cut -d ' ' -f 1)" "$(head -n 1 "$work/timed/homebrew.sha256")"
check "the hash file's second line is the time" "$(printf 'signed\t1700000000')" "$(tail -n +2 "$work/timed/homebrew.sha256")"

# The title ID of an app that the store gives none, read from its package.
zeros() { head -c "$1" /dev/zero; }

# package FILE ID: the first bytes of a package, its title ID given as \x bytes
package() {
  { printf '\x20\x20\x00\x00\x00\x00\x00\x00\x00\x0a\x00\x00\x50\x03\x00\x00'; zeros $((8256 - 16 + 2560 + 896))
    printf '\x00\x01\x00\x04'; zeros $((320 + 76 - 4)); printf '%b' "$2"; zeros 4096; } > "$1"
}

package "$work/own.cia" '\x00\x04\x00\x00\x0b\xa1\xa7\x00'
package "$work/one.cia" '\x00\x04\x00\x00\x0f\xf3\xfe\x00'
package "$work/two.cia" '\x00\x04\x00\x00\x0f\xf3\xfe\x00'
package "$work/dsi.cia" '\x00\x04\x80\x04\x4b\x57\x52\x44'
echo "not found" > "$work/page.cia"
taken=$(jq '[.storeContent[].info.title_ids[]?][0]' "$store")
printf -v taken_bytes '\\x00\\x04\\x00\\x00\\x%02x\\x%02x\\x%02x\\x00' $((taken >> 16)) $((taken >> 8 & 255)) $((taken & 255))
package "$work/taken.cia" "$taken_bytes"
packages='own taken one two dsi page gone'
# shellcheck disable=SC2016
jq --arg at "file://$work" --arg names "$packages" '.storeContent += [$names | split(" ")[] | {
  info: {title: ("Package " + .), version: "v1", console: ["3DS"], category: ["game"], last_updated: "2026-01-02 at 10:00 (UTC)"},
  "app.cia": {script: [{type: "downloadFile", file: ($at + "/" + . + ".cia"), output: "/app.cia"}]}}]' "$store" > "$work/packages.unistore"
build packages "$work/packages.unistore" "$work/empty.tsv"
check "the build with the packages succeeds" 0 "$(status packages)"
check "the packages are seven rows more" 16 "$(($(wc -l < "$work/packages/homebrew.tsv") - 1))"
check "an app without an ID gets its package's" BA1A7 "$(cell packages "Package own" 4)"
check "an ID that another app lists is not taken" "" "$(cell packages "Package taken" 4)"
check "an ID that two packages share names neither" "" "$(cell packages "Package one" 4)$(cell packages "Package two" 4)"
check "a DSi package gives no ID" "" "$(cell packages "Package dsi" 4)"
check "a file that is no package gives no ID" "" "$(cell packages "Package page" 4)"
check "a package that is gone gives no ID" "" "$(cell packages "Package gone" 4)"
check "the store's own rows stay as they are" same \
  "$(cmp -s "$work/without/homebrew.tsv" <(grep -v '^Package ' "$work/packages/homebrew.tsv") && echo same || echo different)"
rm "$work/own.cia"
(cd "$work/packages" && ./build.sh "$work/packages.unistore" "$work/empty.tsv" > out 2> err)
check "an ID read before stays when the package is gone" BA1A7 "$(cell packages "Package own" 4)"

# The file in the repository is read by the build, and is sorted.
build real "$store" "$root/saves.tsv"
check "the repository's saves.tsv is accepted by the build" 0 "$(status real)"
check "the repository's saves.tsv is sorted" 0 "$(tail -n +2 "$root/saves.tsv" | LC_ALL=C sort -c 2>/dev/null; echo $?)"

if [ "$failed" -ne 0 ]; then
  echo "$failed checks failed"
  exit 1
fi
echo "all checks passed"
