#!/usr/bin/env bash
# Writes homebrew.tsv, homebrew.sha256 and apps/ from the main UniStore, or from a store file given as $1.
# The hand-kept save places are read from saves.tsv, or from the file given as $2.
set -euo pipefail

store=${1:-https://db.universal-team.net/unistore/universal-db.unistore}
here=$(cd "$(dirname "$0")" && pwd)
saves=${2:-$here/saves.tsv}
if [ ! -f "$saves" ]; then
  echo "error: the save places file $saves is missing" >&2
  exit 1
fi
table=$here/homebrew.tsv
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
new=$work/table
mkdir "$work/raw" "$work/apps"
: > "$work/rows"

# table.jq prints each app's row after "=", then the lines of its file; awk puts each file in raw/<n>.
# A line after "!" is a warning, which awk passes on.
if [ -f "$store" ]; then cat "$store"; else curl -fsSL --retry 3 --max-time 120 "$store"; fi \
  | jq -r --rawfile saves "$saves" -f "$here/table.jq" \
  | awk -v dir="$work/raw" -v rows="$work/rows" '
      /^!/ { print "warning: " substr($0, 2) > "/dev/stderr"; next }
      /^=/ { if (out != "") close(out); out = dir "/" ++n; printf "" > out; print n "\t" substr($0, 2) > rows; next }
      { print > out }'

# A details file is named by the first 32 digits of its own SHA-256.
(cd "$work/raw" && find . -type f -exec openssl dgst -sha256 -r {} +) \
  | while read -r sum path; do
      n=${path#\*./}
      mv "$work/raw/$n" "$work/apps/${sum:0:32}.tsv"
      printf '%s\t%s\n' "$n" "${sum:0:32}"
    done > "$work/hashes"

printf 'name\tversion\treleased\tids\tfiles\tauthor\tcategories\tlicence\tstars\tdescription\tapp\tsaves\n' > "$new"
# The row ends with its saves cell; the app cell goes before it.
awk -F '\t' -v OFS='\t' '
  NR == FNR { app[$1] = $2; next }
  { n = $1; sub(/^[^\t]*\t/, "")
    out = $1
    for (i = 2; i < NF; i++) out = out OFS $i
    print out, app[n], $NF }' "$work/hashes" "$work/rows" | LC_ALL=C sort -u >> "$new"

before=0
if [ -f "$table" ]; then
  before=$(($(wc -l < "$table") - 1))
  # The store leaves an app's file list out in some revisions; the list the table had stays.
  awk -F '\t' -v OFS='\t' '
    NR == FNR { if ($5 != "") had[$1] = $5; next }
    FNR > 1 && $5 == "" && ($1 in had) { $5 = had[$1] }
    { print }' "$table" "$new" > "$new.kept"
  mv "$new.kept" "$new"
  # A title ID read before stays, so each package is asked once.
  awk -F '\t' -v OFS='\t' '
    NR == FNR { if ($4 != "") had[$1] = $4; next }
    FNR > 1 && $4 == "" && ($1 in had) { $4 = had[$1] }
    { print }' "$table" "$new" > "$new.kept"
  mv "$new.kept" "$new"
fi

# The store gives some apps no title ID; their package's first bytes do.
awk -F '\t' 'FNR > 1 && $4 == "" { print $1 "\t" $11 }' "$new" | while IFS=$'\t' read -r name app; do
  url=$(awk -F '\t' '$1 == "step" && $2 == "downloadFile" && tolower($4) ~ /\.cia$/ { print $4; exit }' "$work/apps/$app.tsv")
  if [ -n "$url" ]; then printf '%s\0%s\0' "$name" "$url"; fi
done | xargs -0 -r -n 2 -P 8 "$here/title-id.sh" > "$work/ids"
# An ID that two apps share names neither.
awk -F '\t' -v OFS='\t' '
  pass == 1 { id[$1] = $2; seen[$2]++; next }
  pass == 2 { n = split($4, own, "|"); for (i = 1; i <= n; i++) seen[own[i]]++; next }
  FNR > 1 && $4 == "" && ($1 in id) && seen[id[$1]] == 1 { $4 = id[$1] }
  { print }' pass=1 "$work/ids" pass=2 "$new" pass=3 "$new" > "$new.ids"
mv "$new.ids" "$new"

count=$(($(wc -l < "$new") - 1))
# An empty table, or one a tenth shorter, means the store was read wrong.
if [ "$count" -lt 1 ] || { [ "${ALLOW_SHRINK:-}" != true ] && [ $((count * 10)) -lt $((before * 9)) ]; }; then
  echo "error: the table would go from $before to $count apps" >&2
  exit 1
fi

rm -rf "$here/apps"
mv "$work/apps" "$here/apps"
cp "$new" "$table"
{
  openssl dgst -sha256 -r "$table" | cut -d ' ' -f 1
  printf 'signed\t%s\n' "${SOURCE_DATE_EPOCH:-$(date +%s)}"
} > "$here/homebrew.sha256"
echo "$count apps"
