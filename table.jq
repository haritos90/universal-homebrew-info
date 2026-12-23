# For each 3DS app of a UniStore: its table row after "=", then the lines of its own file.
# A line starting with "@" is an app's name, the number of the sheet with its icon and its number there.
# A line starting with "!" is a warning for the person running the build.
# $saves is the text of the hand-kept save places, saves.tsv.
# $essential is the text of essential.txt: the names of the apps that get this category too, one on each line.

def text: if type == "string" then . else "" end;

def list: if type == "array" then . else [] end;

# A cell holds no tab, line break or |.
def cell: text | gsub("[|\\p{Cc}]+"; " ") | sub("^ +"; "") | sub(" +$"; "");

# Text on one line, white space collapsed.
def line: text | gsub("[\\p{Cc}\\s]+"; " ") | sub("^ "; "") | sub(" $"; "");

def once: reduce .[] as $item ([]; if index($item) == null then . + [$item] else . end);

def hex:
  if . == 0 then "0"
  else [recurse(if . >= 16 then (. / 16 | floor) else empty end) | . % 16]
    | reverse | map("0123456789ABCDEF"[.:. + 1]) | join("")
  end;

def is_3ds: (.info.console | list | map(text | ascii_downcase) | index("3ds")) != null;

# Download names are keys of the entry, so keys count as well as values.
def offers_3ds_file: del(.info) | [.. | (objects | keys_unsorted[]), strings] | any(test("\\.(cia|3dsx)$"; "i"));

def day: text | .[0:10] | if test("^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$") then . else "" end;

def ids: list | map(select(type == "number" and . == floor and . >= 0 and . <= 4294967295) | hex) | once | join("|");

# The cells of a list, each once, joined by |.
def joined: list | map(cell | select(length > 0)) | once | join("|");

def stars: if type == "number" and . == floor and . >= 0 then floor | tostring else "" end;

# The consoles an app is for, the 3DS first. The store writes NDS, its web site DS.
def consoles:
  list | map(cell | ascii_upcase | if . == "NDS" then "DS" else . end | select(length > 0)) | once
  | map(select(. == "3DS")) + map(select(. != "3DS")) | join("|");

# Whether an app has content that AI made; empty where that is not disclosed.
def ai: if . == "yes" or . == "no" or . == "minor" then . else "" end;

def description: text | gsub(":[a-z0-9_+-]+:"; " ") | line;

def essentials: $essential | split("\n") | map(select(. != ""));

# The store's categories, and the one of the hand-kept list.
def categories: (.title | cell) as $name | (.category | list) + (essentials | map(select(. == $name) | "essential")) | joined;

def row:
  .info
  | [(.title | cell), (.version | cell), (.last_updated | day), (.title_ids | ids), (.installed_files | joined),
     (.author | line), categories, (.license | line), (.stars | stars), (.description | description)]
  | join("\t");

def icon:
  .info
  | select([.sheet_index, .icon_index] | all(type == "number" and . == floor and . >= 0 and . < 65536))
  | "@\(.title | cell)\t\(.sheet_index | floor)\t\(.icon_index | floor)";

# A value that is not a scalar becomes compact JSON text.
def scalar: if type == "object" or type == "array" then tojson else . end;

def pairs: to_entries | map(.key, .value);

def step: if type == "object" then ["step", .type] + (del(.type) | pairs) else ["step", .] end;

# A download is a list of steps, or an object whose "script" is one; its other fields come first.
def download($name):
  if type == "array" then [., {}]
  elif type == "object" and (.script | type) == "array" then [.script, del(.script)]
  else empty end
  | ["script", $name] + (.[1] | pairs), (.[0][] | step);

# $mine are the hand-kept lines of this app; one with no path gives no line.
def lines($mine):
  (.info | ["wiki", .wiki], ["before", .preinstall_message], ["notes", .releasenotes] | select((.[1] | text) != "")),
  (.info.screenshots | list | .[] | select(type == "object") | ["shot", .url, .description]),
  ($mine[] | select(.path != "") | ["save", .form, .path, .files, .not_save, .holds, .makes_folder, .trust]),
  (to_entries[] | select(.key != "info") | .key as $name | .value | download($name));

# The hand-kept save places.

def kept_columns: ["name", "keys", "verdict", "form", "path", "files", "not_save", "holds", "makes_folder", "trust", "source", "commit"];

def verdicts: ["card", "settings-only", "none", "unknown"];

def forms: ["cia", "3dsx", "any"];

def one_of($list): . as $x | any($list[]; . == $x);

def patterns: split("|") | map(select(. != ""));

def unescape: gsub("\\\\(?<c>[tnr\\\\])"; if .c == "t" then "\t" elif .c == "n" then "\n" elif .c == "r" then "\r" else "\\" end);

# The lines of saves.tsv as objects, each with its line number.
def kept_lines:
  split("\n") | map(select(. != ""))
  | if length == 0 then []
    elif (.[0] | split("\t")) != kept_columns then error("saves.tsv: the first line must name the columns: " + (kept_columns | join(", ")))
    else .[1:] | to_entries | map(
      (.key + 2) as $n
      | (.value | split("\t") | map(unescape)) as $cells
      | if ($cells | length) != 12 then error("saves.tsv line \($n): \($cells | length) cells, not 12")
        else ([kept_columns, $cells] | transpose | map({key: .[0], value: .[1]}) | from_entries) + {line: $n} end)
    end;

def has_place: [.form, .path, .files] | any(. != "");

# What is wrong with one hand-kept line, as a stream of messages.
def problems:
  . as $k
  | (if $k.name == "" then "no name" else empty end),
    ($k.keys | patterns[] | select(test("^(id:[0-9A-Fa-f]+|file:[^/]+\\.3[dD][sS][xX])$") | not) | "key \(tojson) is not id:<hex digits> or file:<name>.3dsx"),
    (if ($k.verdict | one_of(verdicts) | not) then "verdict \($k.verdict | tojson) is not one of \(verdicts | join(", "))" else empty end),
    (if ($k.verdict | one_of(["none", "unknown"])) and ([$k.form, $k.path, $k.files, $k.not_save, $k.holds, $k.makes_folder] | any(. != "")) then "a none or unknown line has no save place" else empty end),
    (if $k.verdict == "card" or ($k.verdict == "settings-only" and ($k | has_place)) then
       (if ($k.form | one_of(forms) | not) then "form \($k.form | tojson) is not one of \(forms | join(", "))" else empty end),
       (if ($k.path | test("^(sdmc:/|\\./)(.*/)?$") | not) then "path \($k.path | tojson) is not sdmc:/ or ./ and a folder ending in /" else empty end),
       (if ($k.files | patterns | length) == 0 then "no files" else empty end)
     else empty end),
    (($k.files, $k.not_save) | patterns[] | select(test("^/|[<>:\"]")) | "pattern \(tojson) is not relative to the path");

def overlap($a; $b): ($a - ($a - $b)) | length > 0;

# The indexes of the apps one hand-kept line is for: by id, else by file name, else by name.
def matches($apps):
  . as $k
  | ($k.keys | patterns) as $keys
  | [$keys[] | select(startswith("id:")) | .[3:] | ascii_upcase] as $ids
  | [$keys[] | select(startswith("file:")) | .[5:] | ascii_downcase] as $files
  | [[$apps[] | select(overlap($ids; .ids)) | .index],
     [$apps[] | select(overlap($files; .files)) | .index],
     [$apps[] | select(.name == $k.name) | .index]]
  | map(select(length > 0)) | .[0] // [];

def own_ids: (.info.title_ids | ids) | patterns;

# The .3dsx file names of an app, lower case, as its table row lists them.
def own_files: (.info.installed_files | joined) | patterns | map(select(test("\\.3dsx$"; "i")) | split("/") | .[-1] | ascii_downcase);

([.storeContent[]
  | select(type == "object" and (.info | type) == "object")
  | select(is_3ds or offers_3ds_file)
  | {entry: ., name: (.info.title | cell), ids: own_ids, files: own_files}]
 | to_entries | map(.value + {index: .key})) as $apps
| ($saves | kept_lines) as $kept
| ($kept | map(. + {hits: matches($apps)})) as $matched
| ($apps | map(. as $app | . + {mine: [$matched[] | select(any(.hits[]; . == $app.index))]})) as $full
| ([$kept[] | . as $k | problems | "saves.tsv line \($k.line) (\($k.name)): \(.)"]
   + [$matched[] | select(.hits | length > 1) | "saves.tsv line \(.line) (\(.name)) matches \(.hits | length) apps: \([.hits[] | $apps[.].name] | join(", "))"]
   + [$full[] | select((.mine | map(.verdict) | unique | length) > 1) | "saves.tsv: the lines for \(.name) give different verdicts"]) as $errors
| if ($errors | length) > 0 then error($errors | join("\n")) else . end
| (essentials - ($apps | map(.name)) | .[] | "!essential.txt: \(.) matches no app of the table"),
  ($matched[] | select(.hits | length == 0) | "!saves.tsv line \(.line) (\(.name)) matches no app of the table"),
  ($full[] | ("=" + ([(.entry | row), .mine[0].verdict // "", (.entry.info | (.console | consoles), (.llm_generation | ai))] | join("\t"))), (.entry | icon), (. as $a | $a.entry | lines($a.mine) | map(scalar) | @tsv))
