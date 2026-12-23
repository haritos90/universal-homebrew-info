#!/usr/bin/env bash
# Writes homebrew.tsv, homebrew.icons, homebrew.sha256 and apps/ from the main UniStore, or from a store file given as $1.
# The hand-kept save places are read from saves.tsv, or from the file given as $2.
# added.tsv keeps the day each app joined the store; an app that is new gets a line in it.
set -euo pipefail

store=${1:-https://db.universal-team.net/unistore/universal-db.unistore}
here=$(cd "$(dirname "$0")" && pwd)
saves=${2:-$here/saves.tsv}
if [ ! -f "$saves" ]; then
  echo "error: the save places file $saves is missing" >&2
  exit 1
fi
if [ ! -f "$here/added.tsv" ]; then
  echo "error: the file of the days, $here/added.tsv, is missing" >&2
  exit 1
fi
table=$here/homebrew.tsv
icons=$here/homebrew.icons
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
new=$work/table
mkdir "$work/raw" "$work/apps" "$work/sheets"
: > "$work/rows"
: > "$work/icons"

if [ -f "$store" ]; then cat "$store"; else curl -fsSL --retry 3 --max-time 120 "$store"; fi > "$work/store"

# The store does not list the app that shows it; the web site's data does.
stays=
if curl -fsSL --retry 2 --retry-max-time 20 --max-time 20 -o "$work/all.json" https://db.universal-team.net/data/full.json \
  && jq --slurpfile all "$work/all.json" -f "$here/updater.jq" "$work/store" > "$work/store.whole"; then
  mv "$work/store.whole" "$work/store"
else
  echo "warning: Universal-Updater stays as it was" >&2
  stays=Universal-Updater
fi

# table.jq prints each app's row after "=", then the lines of its file; awk puts each file in raw/<n>.
# A line after "!" is a warning, which awk passes on. One after "@" says where an app's icon is.
jq -r --rawfile saves "$saves" --rawfile essential "$here/essential.txt" -f "$here/table.jq" "$work/store" \
  | awk -v dir="$work/raw" -v rows="$work/rows" -v icons="$work/icons" '
      /^!/ { print "warning: " substr($0, 2) > "/dev/stderr"; next }
      /^@/ { print substr($0, 2) > icons; next }
      /^=/ { if (out != "") close(out); out = dir "/" ++n; printf "" > out; print n "\t" substr($0, 2) > rows; next }
      { print > out }'

# A details file is named by the first 32 digits of its own SHA-256.
(cd "$work/raw" && find . -type f -exec openssl dgst -sha256 -r {} +) \
  | while read -r sum path; do
      n=${path#\*./}
      mv "$work/raw/$n" "$work/apps/${sum:0:32}.tsv"
      printf '%s\t%s\n' "$n" "${sum:0:32}"
    done > "$work/hashes"

printf 'name\tversion\treleased\tids\tfiles\tauthor\tcategories\tlicence\tstars\tdescription\tapp\tsaves\tconsoles\tai\n' > "$new"
# The app cell goes after the tenth.
awk -F '\t' -v OFS='\t' '
  NR == FNR { app[$1] = $2; next }
  { n = $1; sub(/^[^\t]*\t/, ""); $10 = $10 OFS app[n]; print }' "$work/hashes" "$work/rows" | LC_ALL=C sort -u >> "$new"

before=0
if [ -f "$table" ]; then
  before=$(($(wc -l < "$table") - 1))
  # The store leaves an app's file list out in some revisions; the list the table had stays.
  awk -F '\t' -v OFS='\t' '
    NR == FNR { if ($5 != "") had[$1] = $5; next }
    FNR > 1 && $5 == "" && ($1 in had) { $5 = had[$1] }
    { print }' "$table" "$new" > "$new.kept"
  mv "$new.kept" "$new"
  # The row that could not be made anew, its cells for the columns there are now, and its details file.
  row=$(awk -F '\t' -v name="$stays" -v columns="$(head -n 1 "$new")" '
    NR == 1 { count = split(columns, now, FS); for (i = 1; i <= NF; i++) at[$i] = i; next }
    $1 == name { for (i = 1; i <= count; i++) printf "%s%s", (now[i] in at ? $at[now[i]] : ""), (i < count ? FS : "\n") }' "$table")
  if [ -n "$row" ] && ! cut -f 1 "$new" | grep -qxF -- "$stays"; then
    cp "$here/apps/$(cut -f 11 <<< "$row").tsv" "$work/apps/"
    { head -n 1 "$new"; { tail -n +2 "$new"; printf '%s\n' "$row"; } | LC_ALL=C sort -u; } > "$new.kept"
    mv "$new.kept" "$new"
  fi
fi

# What the store does not say is found out or comes from the last table.
python3 -I "$here/facts.py" "$new" "$work/apps" "$here" "$work/added.tsv"

count=$(($(wc -l < "$new") - 1))
# An empty table, or one a tenth shorter, means the store was read wrong.
if [ "$count" -lt 1 ] || { [ "${ALLOW_SHRINK:-}" != true ] && [ $((count * 10)) -lt $((before * 9)) ]; }; then
  echo "error: the table would go from $before to $count apps" >&2
  exit 1
fi

# Each sheet of icons is kept under its number.
jq -r '.storeInfo.sheetURL? // [] | if type == "array" then .[] else . end | tostring | gsub("\\p{Cc}"; "")' "$work/store" > "$work/urls"
sheet=0
while IFS= read -r url; do
  # Few tries: a slow sheet must leave time to publish the table.
  if ! curl -fsSL --globoff --retry 2 --max-time 60 -o "$work/sheets/$sheet" --url "$url"; then
    rm -f "$work/sheets/$sheet"
    break
  fi
  sheet=$((sheet + 1))
done < "$work/urls"
if python3 -I "$here/icons.py" "$work/icons" "$work/sheets" "$work/homebrew.icons"; then
  cp "$work/homebrew.icons" "$icons"
else
  echo "warning: the icons stay as they were" >&2
fi

rm -rf "$here/apps"
mv "$work/apps" "$here/apps"
cp "$new" "$table"
cp "$work/added.tsv" "$here/added.tsv"
{
  openssl dgst -sha256 -r "$table" | cut -d ' ' -f 1
  printf 'signed\t%s\n' "${SOURCE_DATE_EPOCH:-$(date +%s)}"
  # Half the hash: KGB 0.39 and older refuse this file when it is over 128 bytes.
  if [ -f "$icons" ]; then printf 'icons\t%s\n' "$(openssl dgst -sha256 -r "$icons" | cut -c 1-32)"; fi
} > "$here/homebrew.sha256"
echo "$count apps"
