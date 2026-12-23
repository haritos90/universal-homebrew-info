# Adds to the store the app that its own file leaves out: Universal-Updater, which shows itself apart.
# $all is the data of the store's web site, with every app; the entry is made of it the way the store makes the others.

def sheet_size: 400;

# The steps for one file of the release, a package or a program.
def steps($file):
  if $file | test("\\.cia$"; "i") then
    [{type: "downloadFile", file: .url, output: "/\($file)"}, {type: "installCia", file: "/\($file)"}, {type: "deleteFile", file: "/\($file)"}]
  else [{type: "downloadFile", file: .url, output: "%3DSX%/\($file)"}] end;

def entry:
  (.downloads | with_entries(select(.key | test("\\.(cia|3dsx)$"; "i")) | .key as $file | .value |= {size: .size_str, script: steps($file)})) as $scripts
  | (.icon_index // -1) as $icon
  | $scripts + {info: {
      title, author, version, description, license, stars, wiki,
      last_updated: .updated, category: .categories, console: .systems, title_ids: .unique_ids, releasenotes: .update_notes_md,
      preinstall_message, llm_generation, screenshots: (.screenshots // [] | map(select(.url | endswith(".png")))),
      installed_files: [$scripts[].script[].output | select(. != null and startswith("%3DSX%"))],
      icon_index: (if $icon < 0 then -1 else $icon % sheet_size end), sheet_index: ($icon / sheet_size | floor)}};

([$all[0][] | select(.github == "Universal-Team/Universal-Updater")] | first // error("the web site does not list it")) as $app
| if any(.storeContent[]; .info.title? == $app.title) then . else .storeContent += [$app | entry] end
