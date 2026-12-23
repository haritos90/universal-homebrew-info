#!/usr/bin/env bash
# Builds the table from a made-up store and made-up save places, and checks the result. Needs no network.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
saves=$here/saves.tsv
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
added=13
packed=14
launcher=15
called=16
consoles=17
ai=18
width=18
days='name\tadded\tids\trepository\n'
columns='name\tkeys\tverdict\tform\tpath\tfiles\tnot_save\tholds\tmakes_folder\ttrust\tsource\tcommit\n'

# A made-up web: https://HOST/PATH is the file web/HOST/PATH, and every address asked for is noted in web.log.
# The host whole.example sends whole files, whatever part is asked for.
mkdir "$work/bin" "$work/web"
: > "$work/web.log"
cat > "$work/bin/curl" << EOF
#!/usr/bin/env bash
args=()
if [[ "\$*" == *whole.example* ]]; then set -- "\${@/#[0-9]*-[0-9]*/0-}"; fi
for arg in "\$@"; do
  case \$arg in *://*) echo "\$arg" >> "$work/web.log" ;; esac
  args+=("\${arg/#https:\/\//file://$work/web/}")
done
exec "$(command -v curl)" "\${args[@]}"
EOF
chmod +x "$work/bin/curl"
export PATH="$work/bin:$PATH"

# The data of the store's web site: an app that the store lists, and the one that it does not.
data=$work/web/db.universal-team.net/data/full.json
mkdir -p "$(dirname "$data")"
updater() {
  jq -n --arg version "$1" '[{title: "Alpha Quest", github: "sample/alpha"},
    {title: "Universal-Updater", github: "Universal-Team/Universal-Updater", author: "Universal-Team", version: $version, updated: "2026-01-03T10:00:00Z",
     description: "Shows the store", categories: ["utility"], systems: ["DS", "3DS"], llm_generation: "minor", unique_ids: [276759], stars: 5, icon_index: -1, update_notes_md: "Better",
     downloads: {"Updater.3dsx": {size: 9, size_str: "9 B", url: "https://sample.example/Updater.3dsx"},
       "Updater.cia": {size: 8, size_str: "8 B", url: "https://sample.example/Updater.cia"}, "Notes.txt": {size: 1, size_str: "1 B", url: "https://sample.example/Notes.txt"}}}]' > "$data"
}
updater v3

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
  cp "$root/build.sh" "$root/table.jq" "$root/icons.py" "$root/facts.py" "$root/updater.jq" "$work/$1/"
  printf "$days" > "$work/$1/added.tsv"
  printf 'Alpha Quest\nUniversal-Updater\n' > "$work/$1/essential.txt"
  again "$@"
}

# again NAME STORE SAVES: builds in work/NAME once more, from what is there
again() {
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

# icon NAME APP X,Y...: the size and kind of an app's icon, and its colours at those places
icon() { python3 -I "$here/icons.py" show "$work/$1/homebrew.icons" "${@:2}"; }

# sheets JSON FILE: the store with those addresses of its sheets, as FILE
sheets() { jq --argjson at "$1" '.storeInfo.sheetURL = $at' "$here/store.unistore" > "$work/$2"; }

# rejects NAME LINE DESCRIPTION: a hand-kept line the build must refuse
rejects() {
  { printf "$columns"; printf '%b' "$2"; } > "$work/$1.tsv"
  build "$1" "$store" "$work/$1.tsv"
  check "$3" stopped "$(stopped "$1")"
}

# The store's first sheet has no icon of an app.
python3 -I "$here/icons.py" sheet lz11 "$work/sheet.t3x"
: > "$work/none.t3x"
sheets "[\"file://$work/none.t3x\", \"file://$work/sheet.t3x\"]" store.unistore
store=$work/store.unistore

printf "$columns" > "$work/empty.tsv"
build with "$store" "$saves"
build without "$store" "$work/empty.tsv"

check "the build with the save places succeeds" 0 "$(status with)"
check "the build without them succeeds" 0 "$(status without)"
check "the columns after the store's own are the build's" "app saves added packed launcher called consoles ai" "$(head -1 "$work/with/homebrew.tsv" | cut -f 11- | tr '\t' ' ')"
check "the table has ten apps" 10 "$(($(wc -l < "$work/with/homebrew.tsv") - 1))"

# The words, and the empty cell of an app that was not judged.
check "a game with a save place says card" card "$(cell with "Alpha Quest" 12)"
check "a game that keeps only settings says settings-only" settings-only "$(cell with "Cobalt Run" 12)"
check "a game without a save says none" none "$(cell with "Foxtrot Racer" 12)"
check "a game nobody could read says unknown" unknown "$(cell with "Golf Tour" 12)"
check "an app that was not judged has an empty cell" "" "$(cell with "Delta Pad" 12)"
check "that row still has every cell" $width "$(awk -F '\t' '$1 == "Delta Pad" { print NF }' "$work/with/homebrew.tsv")"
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
check "the hash file's second line is the time" "$(printf 'signed\t1700000000')" "$(sed -n 2p "$work/timed/homebrew.sha256")"

# The icons: one for each app of the table that the store has one for.
third=$(sed -n 3p "$work/timed/homebrew.sha256")
check "the third line is the first half of the icons' hash" \
  "$(printf 'icons\t%s' "$(openssl dgst -sha256 -r "$work/timed/homebrew.icons" | cut -c 1-32)")" "$third"
check "there is no fourth line" 3 "$(wc -l < "$work/timed/homebrew.sha256" | tr -d ' ')"
# KGB 0.39 and older read no more.
check "the hash file is 128 bytes at most" yes "$([ "$(wc -c < "$work/timed/homebrew.sha256")" -le 128 ] && echo yes || echo no)"
check "the store's three icons of 3DS apps are there" 3 "$(python3 -I "$here/icons.py" count "$work/with/homebrew.icons")"
check "an icon of four colours has a palette, and is upright" \
  "48x48 palette 255,0,0 0,255,0 0,0,255 255,255,255" "$(icon with "Alpha Quest" 0,0 47,0 0,47 47,47)"
check "a smaller icon is centred, its see-through parts kept" \
  "48x48 palette 0,0,0,0 255,0,0,128 0,255,0 0,0,0,0" "$(icon with "Brick Smash" 7,7 8,8 39,39 40,40)"
check "an icon of many colours has them cut to 5-6-5 bits" \
  "48x48 colours 0,0,132 239,235,132" "$(icon with "Cobalt Run" 0,0 47,47)"
check "an app that has no icon in the store is left out" none "$(icon with "Delta Pad" 0,0)"
check "an app that is not in the table is left out" none "$(icon with "Zulu Quest" 0,0)"
check "the same store gives the same icons" same \
  "$(cmp -s "$work/with/homebrew.icons" "$work/without/homebrew.icons" && echo same || echo different)"
for kind in stored lz10; do
  python3 -I "$here/icons.py" sheet "$kind" "$work/$kind.t3x"
  sheets "[\"file://$work/none.t3x\", \"file://$work/$kind.t3x\"]" "$kind.unistore"
  build "$kind" "$work/$kind.unistore" "$saves"
  check "a sheet packed as $kind gives the same icons" same \
    "$(cmp -s "$work/with/homebrew.icons" "$work/$kind/homebrew.icons" && echo same || echo different)"
done

# An icon that does not read is left out alone.
jq '(.storeContent[].info | select(.title == "Alpha Quest")).icon_index = 3
  | (.storeContent[].info | select(.title == "Cobalt Run")).icon_index = 4' "$store" > "$work/odd.unistore"
build odd "$work/odd.unistore" "$saves"
check "an icon that is too large, and one past the sheet's end, are left out" 1 "$(python3 -I "$here/icons.py" count "$work/odd/homebrew.icons")"
check "each is a warning" 2 "$(has_error odd 'has no icon')"

# A sheet that does not read changes neither the icons nor their hash, and the table is made.
head -c 200 "$work/sheet.t3x" > "$work/cut.t3x"
{ head -c 53 "$work/sheet.t3x"; printf '\x11\x00\x80\x00\xff'; head -c 40000 /dev/zero | LC_ALL=C tr '\0' '\377'; } > "$work/wild.t3x"
echo "not found" > "$work/page.t3x"
sheets '"nothing"' odd-address.unistore
sheets null no-sheets.unistore
for bad in cut wild page gone; do sheets "[\"file://$work/none.t3x\", \"file://$work/$bad.t3x\"]" "$bad.unistore"; done
for bad in cut wild page gone odd-address no-sheets; do
  build "$bad" "$work/$bad.unistore" "$saves"
  check "without its icons ($bad) the first build has a table" "0 10" "$(status "$bad") $(($(wc -l < "$work/$bad/homebrew.tsv") - 1))"
  check "it has no icons and names none" "none 2" \
    "$([ -e "$work/$bad/homebrew.icons" ] && echo some || echo none) $(wc -l < "$work/$bad/homebrew.sha256" | tr -d ' ')"
  check "it says so" 1 "$(has_error "$bad" "warning: the icons stay as they were")"
  cp "$work/with/homebrew.icons" "$work/$bad/"
  again "$bad" "$work/$bad.unistore" "$saves"
  check "the next build keeps the icons there are, and names them" "same $third" \
    "$(cmp -s "$work/with/homebrew.icons" "$work/$bad/homebrew.icons" && echo same || echo different) $(sed -n 3p "$work/$bad/homebrew.sha256")"
done

# The title ID of an app that the store gives none, and its package's number, both read from its package.
# package FILE ID [NUMBER [LANGUAGE=NAME...]]: a package, its title ID as 16 hex digits
package() { python3 -I "$here/package.py" "$@"; }

package "$work/own.cia" 000400000ba1a700 3138
package "$work/one.cia" 000400000ff3fe00
package "$work/two.cia" 000400000ff3fe00 0 1=Two
package "$work/dsi.cia" 000480044b575244
echo "not found" > "$work/page.cia"
taken=$(jq '[.storeContent[].info.title_ids[]?][0]' "$store")
package "$work/taken.cia" "$(printf '00040000%06x00' "$taken")"
package "$work/listed.cia" 000400000a00f100 7
package "$work/another.cia" 000400000a00f200 8
package "$work/newer.cia" 000400000a00f100 9
latest=$work/web/github.com/sample/app/releases/latest/download
mkdir -p "$latest"
cp "$work/listed.cia" "$latest/listed.cia"
packages='own taken one two dsi page gone'
# shellcheck disable=SC2016
jq --arg at "file://$work" --arg names "$packages" '.storeContent += [$names | split(" ")[] | {
  info: {title: ("Package " + .), version: "v1", console: ["3DS"], category: ["game"], last_updated: "2026-01-02 at 10:00 (UTC)"},
  "app.cia": {script: [{type: "downloadFile", file: ($at + "/" + . + ".cia"), output: "/app.cia"}]}}]' "$store" > "$work/packages.unistore"
build packages "$work/packages.unistore" "$work/empty.tsv"
check "the build with the packages succeeds" 0 "$(status packages)"
check "the packages are seven rows more" 17 "$(($(wc -l < "$work/packages/homebrew.tsv") - 1))"
check "an app without an ID gets its package's" BA1A7 "$(cell packages "Package own" 4)"
check "an ID that another app lists is not taken" "" "$(cell packages "Package taken" 4)"
check "an ID that two packages share names neither" "" "$(cell packages "Package one" 4)$(cell packages "Package two" 4)"
check "a DSi package gives no ID" "" "$(cell packages "Package dsi" 4)"
check "a file that is no package gives no ID" "" "$(cell packages "Package page" 4)"
check "a package that is gone gives no ID" "" "$(cell packages "Package gone" 4)"
check "the store's own rows stay as they are" same \
  "$(cmp -s "$work/without/homebrew.tsv" <(grep -v '^Package ' "$work/packages/homebrew.tsv") && echo same || echo different)"
rm "$work/own.cia"
# asked FILE: 1 when the last build asked for a package, else 0
asked() { sort -u "$work/web.log" | grep -c "/$1.cia$" || true; }
: > "$work/web.log"
again packages "$work/packages.unistore" "$work/empty.tsv"
check "a package that stated no number is not asked again" "0 0" "$(asked two) $(cell packages "Package two" $packed)"
check "a package that did not read is asked again" 1 "$(asked gone)"
check "an ID read before stays when the package is gone" BA1A7 "$(cell packages "Package own" 4)"

# The number of a package.
check "an app gets its package's number" 3138 "$(cell packages "Package own" $packed)"
check "a package that states no number has a 0" 0 "$(cell packages "Package two" $packed)"
check "a file that is no package gives no number" "" "$(cell packages "Package page" $packed)"

# The 0 is for one release: another version, day or package is asked again.
changed() {
  jq "(.storeContent[] | select(.info.title == \"Package two\")) |= ($1)" "$work/packages.unistore" > "$work/changed.unistore"
  : > "$work/web.log"
  again packages "$work/changed.unistore" "$work/empty.tsv"
}
changed '.info.version = "v2"'
check "another version is asked" 1 "$(asked two)"
changed '.info.version = "v2" | .info.last_updated = "2026-01-05 at 10:00 (UTC)"'
check "another day is asked" 1 "$(asked two)"
changed '.info.version = "v2" | .info.last_updated = "2026-01-05 at 10:00 (UTC)" | ."app.cia".script[0].file |= sub("two"; "one")'
check "another package is asked" "0 1" "$(asked two) $(asked one)"

# script FILE...: the script that brings each file to the card and installs it, as JSON
script() {
  local file steps=()
  for file in "$@"; do
    steps+=("{\"type\": \"downloadFile\", \"file\": \"$file\", \"output\": \"/${file##*/}\"}" "{\"type\": \"installCia\", \"file\": \"/${file##*/}\"}")
  done
  (IFS=,; echo "[${steps[*]}]")
}

# app NAME VERSION ID SCRIPT: one app of a store, its ID as a decimal or empty
app() {
  jq -n --arg name "$1" --arg version "$2" --argjson ids "[$3]" --argjson script "$4" '{"app.cia": {script: $script},
    info: {title: $name, version: $version, title_ids: $ids, console: ["3DS"], category: ["game"], last_updated: "2026-01-02 at 10:00 (UTC)"}}'
}

# The ID of a package that is not the listed one.
package "$work/wrong.cia" 000400000a01f100 10
package "$work/double.cia" 000400000a01f200 11
cp "$work/wrong.cia" "$work/copy.cia"
# wrongs ID: the made-up apps whose packages have other IDs than the store lists, the first one's as given
wrongs() {
  { app "Wrong ID" v1 "$1" "$(script "file://$work/wrong.cia" "file://$work/copy.cia")"
    app "Has another's" v1 655602 "$(script "file://$work/listed.cia")"
    app "Its owner" v1 655601 '[]'
    app "Double one" v1 655603 "$(script "file://$work/double.cia")"
    app "Double two" v1 655604 "$(script "file://$work/double.cia")"
  } | jq -s '{storeInfo: {}, storeContent: .}' > "$work/wrongs.unistore"
}
wrongs 655600
build wrongs "$work/wrongs.unistore" "$work/empty.tsv"
check "a package's own ID follows the listed one, once" "A00F0|A01F1" "$(cell wrongs "Wrong ID" 4)"
check "its number is that package's" 10 "$(cell wrongs "Wrong ID" $packed)"
check "an ID that another app lists is not added" "A00F2 A00F1" "$(cell wrongs "Has another's" 4) $(cell wrongs "Its owner" 4)"
check "its number is not told" "" "$(cell wrongs "Has another's" $packed)"
check "an ID that two packages would add is added to neither" "A00F3 A00F4" "$(cell wrongs "Double one" 4) $(cell wrongs "Double two" 4)"
rm "$work/wrong.cia" "$work/copy.cia"
again wrongs "$work/wrongs.unistore" "$work/empty.tsv"
check "an added ID stays when the package is gone" "A00F0|A01F1" "$(cell wrongs "Wrong ID" 4)"
wrongs 655605
again wrongs "$work/wrongs.unistore" "$work/empty.tsv"
check "it goes with the listed ID it was added to" A00F5 "$(cell wrongs "Wrong ID" 4)"

# number NAME APP: an app's cell packed
number() { cell "$1" "$2" $packed; }

# store_of VERSION: the made-up apps that differ in their packages
store_of() {
  { app "Same ID" "$1" 655601 "$(script "file://$work/listed.cia")"
    app "Other ID" "$1" 655601 "$(script "file://$work/another.cia")"
    app "Second package" "$1" 655601 "$(script "file://$work/another.cia" "file://$work/listed.cia")"
    app "Two numbers" "$1" 655601 "$(script "file://$work/listed.cia" "file://$work/newer.cia")"
    app "Latest release" "$1" 655601 '[{"type": "downloadRelease", "repo": "sample/app", "file": "listed.cia", "output": "/a"}, {"type": "installCia", "file": "/a"}]'
    app "By pattern" "$1" 655601 '[{"type": "downloadRelease", "repo": "sample/app", "file": "listed.*", "output": "/a.cia"}, {"type": "installCia", "file": "/a.cia"}]'
  } | jq -s '{storeInfo: {}, storeContent: .}'
}

store_of v1 > "$work/numbers.unistore"
build numbers "$work/numbers.unistore" "$work/empty.tsv"
check "a package with the listed ID gives its number" 7 "$(number numbers "Same ID")"
check "a package with another ID gives none" "" "$(number numbers "Other ID")"
check "the package with the listed ID counts, wherever it is" 7 "$(number numbers "Second package")"
check "two packages of one ID and two numbers give none" "" "$(number numbers "Two numbers")"
check "the latest release's package gives its number" 7 "$(number numbers "Latest release")"
check "a release whose file is a pattern gives none" "" "$(number numbers "By pattern")"
mv "$work/listed.cia" "$work/kept.cia"
again numbers "$work/numbers.unistore" "$work/empty.tsv"
check "a number read before stays with its release" 7 "$(number numbers "Same ID")"
store_of v2 > "$work/later.unistore"
again numbers "$work/later.unistore" "$work/empty.tsv"
check "a new release whose package is gone has no number" "" "$(number numbers "Same ID")"
check "that stops nothing" 0 "$(status numbers)"

# The names that an app's packages show on the console.
long=$(printf 'N%.0s' {1..64})
package "$work/english.cia" 000400000a02f100 1 "0=Nihon" "1=Paddle Ball" "2=Balle"
package "$work/french.cia" 000400000a02f200 1 "1=  " "5=Pelota" "2=Balle"
package "$work/odd.cia" 000400000a02f300 1 $'1= Tab\tand\r\nbreak|bar\x01 '
package "$work/long.cia" 000400000a02f400 1 "1=$long"
package "$work/first.cia" 000400000a02f500 1 "1=First"
package "$work/second.cia" 000400000a02f500 1 "1=Second"
package "$work/twin.cia" 000400000a02f500 1 "1=First"
package "$work/stranger.cia" 000400000a02f600 1 "1=Stranger"
package "$work/nameless.cia" 000400000a02f700 1
package "$work/unmarked.cia" 000400000a02f800 1 "1=Unmarked" mark=
mkdir -p "$work/web/whole.example"
package "$work/web/whole.example/whole.cia" 000400000a02f900 1 "1=Whole"
at() { local file; for file in "$@"; do echo "file://$work/$file.cia"; done; }
# named VERSION: the made-up apps whose packages have names
named() {
  # shellcheck disable=SC2046
  { app "English" "$1" 656113 "$(script $(at english))"
    app "French" "$1" 656114 "$(script $(at french))"
    app "Odd" "$1" 656115 "$(script $(at odd))"
    app "Long" "$1" 656116 "$(script $(at long))"
    app "Three" "$1" 656117 "$(script $(at first second twin dsi stranger))"
    app "Stranger's owner" "$1" 656118 "[]"
    app "Nameless" "$1" 656119 "$(script $(at nameless))"
    app "Unmarked" "$1" 656120 "$(script $(at unmarked))"
    app "Whole" "$1" 656121 "$(script https://whole.example/whole.cia)"
  } | jq -s '{storeInfo: {}, storeContent: .}' > "$work/named.unistore"
}
name() { cell named "$1" $called; }
# widths NAME: how many cells the rows of the table built in work/NAME have
widths() { awk -F '\t' '{ print NF }' "$work/$1/homebrew.tsv" | sort -u; }
named v1
build named "$work/named.unistore" "$work/empty.tsv"
check "an app has its package's English name" "Paddle Ball" "$(name "English")"
check "without an English one it has the first there is" "Balle" "$(name "French")"
check "a name keeps to its cell and its line" "Tab and break bar" "$(name "Odd")"
check "every row is as wide as the header" $width "$(widths named)"
check "a name ends where its place does" "$long" "$(name "Long")"
check "each name is told once, in the packages' order, without another app's" "First|Second" "$(name "Three")"
check "a package without names gives none, but its number" " 1" "$(name "Nameless") $(cell named "Nameless" $packed)"
check "a name without its mark counts" "Unmarked" "$(name "Unmarked")"
check "a host that sends the whole file gives the number and no wrong name" " 1" "$(name "Whole") $(cell named "Whole" $packed)"
: > "$work/web.log"
again named "$work/named.unistore" "$work/empty.tsv"
check "an app with a name is not asked again" "0 0 0" "$(asked english) $(asked first) $(asked stranger)"
check "its name stays" "Paddle Ball First|Second" "$(name "English") $(name "Three")"
check "an app without one is asked again" "1 1" "$(asked nameless) $(asked whole)"

# A table made before there were names, and a build that has no time to ask.
forget() { cut -f 1-$launcher "$work/named/homebrew.tsv" > "$work/short.tsv"; cp "$work/short.tsv" "$work/named/homebrew.tsv"; }
forget
sed 's/^SECONDS = .*/SECONDS = 0/' "$root/facts.py" > "$work/named/facts.py"
again named "$work/named.unistore" "$work/empty.tsv"
check "an app that there is no time to ask keeps its number and has no name" "1 " "$(cell named "English" $packed) $(name "English")"
check "its row is as wide as the header all the same" $width "$(widths named)"
cp "$root/facts.py" "$work/named/"
: > "$work/web.log"
again named "$work/named.unistore" "$work/empty.tsv"
check "the next build asks it, though its number is known" "1 Paddle Ball" "$(asked english) $(name "English")"

# Names are told when all of an app's packages were read.
forget
mv "$work/second.cia" "$work/kept.cia"
again named "$work/named.unistore" "$work/empty.tsv"
check "an app with a package that did not read has no name" "" "$(name "Three")"
check "its number stays" 1 "$(cell named "Three" $packed)"
mv "$work/kept.cia" "$work/second.cia"
again named "$work/named.unistore" "$work/empty.tsv"
check "it has its names when all are read" "First|Second" "$(name "Three")"
rm "$work/english.cia"
again named "$work/named.unistore" "$work/empty.tsv"
check "a name stays with its release when the package is gone" "Paddle Ball" "$(name "English")"
named v2
again named "$work/named.unistore" "$work/empty.tsv"
check "a new release whose package is gone has no name" "0 " "$(status named) $(name "English")"

# The file that an app's script makes the homebrew launcher.
# starter NAME VERSION SCRIPT: an app that lists /boot.3dsx, as JSON
starter() { app "$1" "$2" "" "$3" | jq -c '.info.installed_files = ["/boot.3dsx"]'; }

# starters VERSION: builds "starters" from the made-up launchers
starters() {
  local take='{"type": "downloadRelease", "repo": "sample/menu", "file": "menu-.*\\.zip", "output": "/m.zip"}'
  { starter "In a ZIP" "$1" "[$take, {\"type\": \"extractFile\", \"file\": \"/m.zip\", \"input\": \"\", \"output\": \"/\"}, {\"type\": \"deleteFile\", \"file\": \"/m.zip\"}]"
    starter "In a folder" "$1" "[$take, {\"type\": \"extractFile\", \"file\": \"/m.zip\", \"input\": \"^extra/boot\", \"output\": \"/boot\"}]"
    starter "Straight" "$1" '[{"type": "downloadRelease", "repo": "sample/grid", "file": "grid.3dsx", "output": "/boot.3dsx"}]'
    starter "Moved" "$1" '[{"type": "downloadFile", "file": "https://sample.example/a.3dsx", "output": "/a"}, {"type": "move", "old": "/a", "new": "/boot.3dsx"}]'
    starter "No archive" "$1" '[{"type": "downloadFile", "file": "https://sample.example/a.3dsx", "output": "/a"}, {"type": "extractFile", "file": "/a", "input": "", "output": "/"}]'
    app "Elsewhere" "$1" "" '[{"type": "downloadFile", "file": "https://sample.example/a.3dsx", "output": "/3ds/a.3dsx"}]'
  } | jq -s '{storeInfo: {}, storeContent: .}' > "$work/starters.unistore"
}

# half FILE: the first 32 digits of a file's hash
half() { openssl dgst -sha256 -r "$1" | cut -c 1-32; }

web=$work/web/github.com/sample
mkdir -p "$work/web/api.github.com/repos/sample/menu/releases" "$web/menu/releases/download/v1" "$web/grid/releases/latest/download" "$work/web/sample.example" "$work/zip/extra"
printf 'menu' > "$work/zip/boot.3dsx"
printf 'extra' > "$work/zip/extra/boot.3dsx"
printf 'grid' > "$web/grid/releases/latest/download/grid.3dsx"
printf 'moved' > "$work/web/sample.example/a.3dsx"
(cd "$work/zip" && python3 -I -m zipfile -c "$web/menu/releases/download/v1/menu-1.0.zip" boot.3dsx extra)
jq -n --arg at "https://github.com/sample/menu/releases/download/v1/" '{assets: ["old-menu-1.0.zip", "menu-1.0.zip.sig", "menu-1.0.zip" | {name: ., browser_download_url: ($at + .)}]}' \
  > "$work/web/api.github.com/repos/sample/menu/releases/latest"
starters v1
build starters "$work/starters.unistore" "$work/empty.tsv"
check "a launcher in a release's ZIP has its hash" "$(half "$work/zip/boot.3dsx")" "$(cell starters "In a ZIP" $launcher)"
check "a pattern picks the file inside a folder of the ZIP" "$(half "$work/zip/extra/boot.3dsx")" "$(cell starters "In a folder" $launcher)"
check "a launcher that is a release's file has its hash" "$(half "$web/grid/releases/latest/download/grid.3dsx")" "$(cell starters "Straight" $launcher)"
check "a launcher that is moved to its place has its hash" "$(half "$work/web/sample.example/a.3dsx")" "$(cell starters "Moved" $launcher)"
check "a file that is no archive gives no hash" "" "$(cell starters "No archive" $launcher)"
check "an app that is no launcher has no hash" "" "$(cell starters "Elsewhere" $launcher)"
printf 'grid 2' > "$web/grid/releases/latest/download/grid.3dsx"
rm "$work/web/api.github.com/repos/sample/menu/releases/latest"
again starters "$work/starters.unistore" "$work/empty.tsv"
check "another file at the same release has its own hash" "$(half "$web/grid/releases/latest/download/grid.3dsx")" "$(cell starters "Straight" $launcher)"
check "a fetch that fails leaves the hash of the same release" "$(half "$work/zip/boot.3dsx")" "$(cell starters "In a ZIP" $launcher)"
starters v2
again starters "$work/starters.unistore" "$work/empty.tsv"
check "a fetch that fails leaves a new release without a hash" "0 " "$(status starters) $(cell starters "In a ZIP" $launcher)"

# The hand-kept list of essential apps.
check "an app of the list is essential, beside the store's categories" "game|essential" "$(cell with "Alpha Quest" 7)"
check "the other apps are not" 2 "$(cut -f 7 "$work/with/homebrew.tsv" | grep -c essential)"
printf 'Alpha\nBrick Smash\n' > "$work/without/essential.txt"
again without "$store" "$work/empty.tsv"
check "a name of the list that matches no app is a warning" "warning: essential.txt: Alpha matches no app of the table" "$(cat "$work/without/err")"
check "the others of the list are essential all the same" 1 "$(cell without "Brick Smash" 7 | grep -c essential)"
check "the repository's essential.txt is sorted, each name once" 0 "$(LC_ALL=C sort -cu "$root/essential.txt" 2> /dev/null; echo $?)"

# The app that the store leaves out of its own file.
row='Universal-Updater|v3|2026-01-03|43917|%3DSX%/Updater.3dsx|Universal-Team|utility,essential||5|Shows the store'
# updater_row NAME: the first ten cells of its row in the build NAME
updater_row() { grep '^Universal-Updater' "$work/$1/homebrew.tsv" | cut -f 1-10 | tr '|\t' ',|' || true; }
check "Universal-Updater has a row of its own" "$row" "$(updater_row with)"
check "its scripts are for the package and the program only" "script|Updater.3dsx|size|9 B
step|downloadFile|file|https://sample.example/Updater.3dsx|output|%3DSX%/Updater.3dsx
script|Updater.cia|size|8 B
step|downloadFile|file|https://sample.example/Updater.cia|output|/Updater.cia
step|installCia|file|/Updater.cia
step|deleteFile|file|/Updater.cia" "$(grep '^s[ct]' "$(details with Universal-Updater)" | tr '\t' '|')"
# said NAME APP: an app's consoles and its AI word
said() { echo "$(cell "$1" "$2" $consoles) $(cell "$1" "$2" $ai)"; }
check "its consoles and its AI word are the web site's" "3DS|DS minor" "$(said with Universal-Updater)"
updater v4
mv "$data" "$data.gone"
again with "$store" "$saves"
check "without the web site's data its row stays" "$row" "$(updater_row with)"
check "its consoles and its AI word stay" "3DS|DS minor" "$(said with Universal-Updater)"
check "its details file stays too" yes "$([ -s "$(details with Universal-Updater)" ] && echo yes || echo no)"
check "the build goes on and says so" "0 1" "$(status with) $(has_error with "warning: Universal-Updater stays as it was")"
check "the table is still sorted" 0 "$(tail -n +2 "$work/with/homebrew.tsv" | LC_ALL=C sort -c 2> /dev/null; echo $?)"
cut -f 1-$launcher "$work/with/homebrew.tsv" > "$work/short.tsv"
cp "$work/short.tsv" "$work/with/homebrew.tsv"
again with "$store" "$saves"
check "a row from a table without the newer columns has their cells empty" "$row $width" "$(updater_row with) $(widths with)"
check "that app has no word for them" " " "$(said with Universal-Updater)"
build alone "$store" "$saves"
check "the first build without that data has no such row" "0 9" "$(status alone) $(($(wc -l < "$work/alone/homebrew.tsv") - 1))"
echo '[]' > "$data"
again with "$store" "$saves"
check "data that does not list it changes nothing" "0 $row" "$(status with) $(updater_row with)"
updater v4
again with "$store" "$saves"
check "its next version is listed" v4 "$(cell with Universal-Updater 2)"
jq --argjson own "$(app Universal-Updater v5 276759 '[]')" '.storeContent += [$own]' "$store" > "$work/lists.unistore"
build lists "$work/lists.unistore" "$saves"
check "a row of the store's own is the only one" v5 "$(cell lists Universal-Updater 2)"

# The consoles and the AI word of the other apps.
# other NAME CONSOLES WORD: an app of a store with these two values, given as JSON
other() { app "$1" v1 "" "[]" | jq -c --argjson consoles "$2" --argjson word "$3" '.info += {console: $consoles, llm_generation: $word}'; }
{ other "Both" '["NDS", "3ds"]' '"yes"'
  other "Small" '["3ds"]' '"no"'
  other "Twice" '["3DS", "3ds"]' '"minor"'
  other "DS alone" '["NDS"]' '"unknown"'
  other "Another word" '["3DS"]' '"Yes|no\tminor"'
  other "No word" '["3DS"]' 'null'
  other "Odd" '["3DS", 5, "", "A|B\tC"]' '["yes"]'
} | jq -s '{storeInfo: {}, storeContent: .}' > "$work/said.unistore"
build said "$work/said.unistore" "$work/empty.tsv"
check "an app of both consoles has the 3DS first" "3DS|DS yes" "$(said said "Both")"
check "a console has one spelling" "3DS no" "$(said said "Small")"
check "a console is told once" "3DS minor" "$(said said "Twice")"
check "a DS app with a CIA is for the DS, and an unknown word is none" "DS " "$(said said "DS alone")"
check "any other word is none" "3DS  3DS " "$(said said "Another word") $(said said "No word")"
check "a console keeps to its cell, and a list is no word" "3DS|A B C " "$(said said "Odd")"
check "those rows are as wide as the header" $width "$(widths said)"

# The day an app joined the store.
# from REPOSITORY: the script that downloads a file of a repository's release, as JSON
from() { echo "[{\"type\": \"downloadFile\", \"file\": \"https://github.com/$1/releases/download/v1/a.3dsx\", \"output\": \"/3ds/a.3dsx\"}]"; }

# joined APP: the day of an app of the build "days"
joined() { cell days "$1" $added; }

# save_days EPOCH APP...: builds "days" at that time from those apps, as JSON
save_days() {
  printf '%s\n' "${@:2}" | jq -s '{storeInfo: {}, storeContent: .}' > "$work/days.unistore"
  ALLOW_SHRINK=true SOURCE_DATE_EPOCH=$1 again days "$work/days.unistore" "$work/empty.tsv"
}

mkdir "$work/days"
cp "$work/with/"*.{sh,py,jq,txt} "$work/days/"
{ printf "$days"; printf '%s\t%s\t%s\t%s\n' "By ID" 2021-02-03 A00F1 "" "By repository" 2021-02-04 "" github.com/sample/one \
  "Template one" 2021-02-05 FF3FF "" "Template two" 2021-02-06 FF3FF "" "Old friend" "" "" ""; } > "$work/days/added.tsv"
save_days 1700000000 "$(app "Newcomer" v1 "" "$(from sample/new)")" "$(app "ID renamed" v1 655601 "$(from sample/moved)")" \
  "$(app "Repository renamed" v1 "" "$(from Sample/One)")" "$(app "From a template" v1 1045503 "$(from sample/other)")" "$(app "Old friend" v1 "" "$(from sample/old)")"
check "an app never seen gets the day of the build" 2023-11-14 "$(joined "Newcomer")"
check "a renamed app is known by its ID and keeps its day" 2021-02-03 "$(joined "ID renamed")"
check "a renamed app is known by its repository and keeps its day" 2021-02-04 "$(joined "Repository renamed")"
check "an ID that came with two apps is no app's mark" 2023-11-14 "$(joined "From a template")"
check "an app whose day is not known has none" "" "$(joined "Old friend")"
save_days 1800000000 "$(app "Newcomer" v2 "" "$(from sample/new)")" "$(app "Second" v1 "" "$(from sample/new)")"
check "the next build keeps the day" 2023-11-14 "$(joined "Newcomer")"
check "an app beside another of its repository is new" 2027-01-15 "$(joined "Second")"
save_days 1800000000 "$(app "ID renamed" v1 655601 "$(from sample/moved)")"
check "an app that comes back has its day" 2021-02-03 "$(joined "ID renamed")"
check "the builds of the days succeed" 0 "$(status days)"
check "the file of the days is sorted" 0 "$(tail -n +2 "$work/days/added.tsv" | LC_ALL=C sort -c 2> /dev/null; echo $?)"
rm "$work/days/added.tsv"
save_days 1800000000 "$(app "Newcomer" v2 "" "$(from sample/new)")"
check "without the file of the days the build stops" stopped "$(stopped days)"
check "the repository's added.tsv has a day for every app" "" "$(tail -n +2 "$root/added.tsv" | awk -F '\t' '$2 !~ /^20[0-9][0-9]-[01][0-9]-[0-3][0-9]$/ || NF != 4')"
check "the repository's added.tsv is sorted" 0 "$(tail -n +2 "$root/added.tsv" | LC_ALL=C sort -c 2> /dev/null; echo $?)"

# The file in the repository is read by the build, and is sorted.
build real "$store" "$root/saves.tsv"
check "the repository's saves.tsv is accepted by the build" 0 "$(status real)"
check "the repository's saves.tsv is sorted" 0 "$(tail -n +2 "$root/saves.tsv" | LC_ALL=C sort -c 2>/dev/null; echo $?)"

if [ "$failed" -ne 0 ]; then
  echo "$failed checks failed"
  exit 1
fi
echo "all checks passed"
