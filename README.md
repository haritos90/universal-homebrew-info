# universal-homebrew-info

This is a collection of 3DS homebrew available in Universal-Updater's main UniStore, with their versions, metadata, and save locations. It lets a 3DS or tool check for updates and browse, search, and sort apps without downloading the full UniStore every time.

Configured for the main UniStore only, collected from [Universal-DB](https://db.universal-team.net) (`universal-db.unistore`).

## Files

| File | Contents |
| --- | --- |
| [`homebrew.tsv`](homebrew.tsv) | One sorted line per 3DS app (header on line 1) |
| [`apps/<hash>.tsv`](apps/) | Per-app details (release notes, screenshots, save paths, install steps), named by the first 32 hex digits of its own SHA-256 |
| [`homebrew.icons`](homebrew.icons) | The apps' icons, all in one file |
| [`added.tsv`](added.tsv) | The day each app joined the store, kept by the build |
| [`essential.txt`](essential.txt) | The names of the essential apps, kept by hand |
| [`homebrew.sha256`](homebrew.sha256) | Line 1: SHA-256 of `homebrew.tsv` — if unchanged, the table hasn't changed. Line 2: `signed`, a tab, and the time the table was made, in seconds since `1970-01-01` UTC. Line 3: `icons`, a tab, and the first 32 hex digits of the SHA-256 of `homebrew.icons` |
| [`homebrew.sha256.sig`](homebrew.sha256.sig) | Ed25519 signature of `homebrew.sha256`, verified with [`table.pub`](table.pub) |

## The table

[`homebrew.tsv`](homebrew.tsv) has one line per app, sorted by name. First line names the columns. Every app of the store with a 3DS download is listed, and Universal-Updater, which the store leaves out of its own file; that row is made from [the data of the store's web site](https://db.universal-team.net/data/full.json). Find a column by its name: new ones are added at the end.

| Column | Holds |
| --- | --- |
| `name` | App title in the store |
| `version` | Latest version as listed (e.g. `v5.3.0`) |
| `released` | Release date (`YYYY-MM-DD`) |
| `ids` | Hex Title IDs joined by `\|`: those the store lists, then the ID in the app's own CIA when it is another one, unless another app has it too |
| `files` | Installed file paths joined by `\|` |
| `author` | Author as listed in the store |
| `categories` | Store categories joined by `\|`, and `essential` for the apps of [`essential.txt`](essential.txt) |
| `licence` | License as listed in the store |
| `stars` | GitHub star count (empty if none) |
| `description` | Store description with whitespace collapsed |
| `app` | Matching details filename in `apps/` (without `.tsv`) |
| `saves` | Save storage verdict for homebrew games (`card`, `settings-only`, `none`, `unknown`, or empty if not judged) |
| `added` | Day the app joined the store (`YYYY-MM-DD`), empty when unknown |
| `packed` | Version number inside the release's CIA, as a decimal: what an installed title states. `0` when the CIA states none. Empty when the number is not known: the CIA was not read, comes in an archive or has another ID than the row, or there is none |
| `launcher` | For an app that installs itself as `/boot.3dsx`: the first 32 hex digits of the SHA-256 of the file its script puts there now, which can differ from the listed version |
| `called` | Names that the release's CIAs show on the console, joined by `\|` in the order of the install steps, each once: the English short title, or that of the first language that has one. `\|` and control characters in a name are spaces. Only CIAs whose ID is in `ids` count. Empty when no name is known: not every CIA of the app was read yet, they come in archives, have other IDs than the row or hold no name, or there is none. The number in `packed` can be known all the same |
| `consoles` | Consoles the app is for as the store says, joined by `\|`, the 3DS first: `3DS`, `DS`. A DS app is in the table when it has a CIA or 3DSX to download |
| `ai` | Whether the app has content that AI made, as the store says: `yes`, `no` or `minor`. Empty when that is not disclosed; for an app last updated before 2023 the store then says `no` |

`%3DSX%`, `%NDS%`, and `%FIRM%` in `files` and `apps/` are Universal-Updater's folder tokens (`/3ds`, SD root, and `/luma/payloads` by default).

<details>
<summary><strong>Per-app details format (<code>apps/&lt;hash&gt;.tsv</code>)</strong></summary>

Each file is content-addressed by its filename hash (so it needs no separate signature). Lines are tab-separated (`\t`, `\n`, `\r`, `\\` escaped) in this order:

| Line | Holds |
| --- | --- |
| `wiki`, address | App wiki URL |
| `before`, message | Pre-install notice |
| `notes`, text | Full release notes |
| `shot`, address, caption | One line per screenshot |
| `save`, form, path, files, not_save, holds, makes_folder, trust | One line per SD save location (see Save locations below) |
| `script`, name, field, value, ... | One line per download option (e.g. `size`) |
| `step`, kind, field, value, ... | Install steps in order (`downloadFile`, `installCia`, `deleteFile`, ...) |

</details>

<details>
<summary><strong>Save locations (<code>saves.tsv</code>)</strong></summary>

Universal-DB does not track where homebrew games store SD saves, so curated entries in [`saves.tsv`](saves.tsv) are merged into `homebrew.tsv` and `apps/` during each build.

| `saves` value | Meaning |
| --- | --- |
| `card` | Game stores saves on the SD card; `save` lines in `apps/` list exact paths and patterns |
| `settings-only` | Writes settings/config only, no game progress |
| `none` | Writes no persistent save data |
| `unknown` | Save path could not be confirmed from source or docs |
| *(empty)* | Not judged (only games are audited; tools and emulators stay empty) |

Each `save` line specifies `form` (`cia`, `3dsx`, `any`), `path` (`sdmc:/.../` or `./.../`), `files` and `not_save` glob patterns (`*`, `?`, trailing `/` for folders, case-insensitive, joined by `|`), `holds`, `makes_folder` (`yes`/`no`/`unknown`), and `trust` (`source`/`documentation`/`inferred`).

</details>

<details>
<summary><strong>Joining days (<code>added.tsv</code>)</strong></summary>

The store does not say when an app joined it. The days up to December 2026 are from the history of [Universal-DB](https://github.com/Universal-Team/db); after that an app that the build never saw gets the day of the build. An app that changed its name keeps its day: it is known by its title ID or its repository, when the name that had them is gone from the store. A line stays when its app leaves the store, and a wrong day can be corrected by hand.

</details>

## The icons

[`homebrew.icons`](homebrew.icons) holds a 48x48 PNG for each app of the table that has an icon in the store: a smaller icon is centred, colours are cut to RGB565, and see-through parts stay. Numbers are little endian, 4 bytes each.

| Part | Holds |
| --- | --- |
| Start | `UHI1`, then the number of icons |
| Index, 16 bytes per icon, sorted by key | Key (the first 8 bytes of the SHA-256 of the app's `name` cell), the icon's offset from the start of the file, its length in bytes |
| Icons | The PNG files, one after the other |

When the store's icons cannot be read, the last file and its hash stay.

## Verifying updates

```sh
openssl pkeyutl -verify -pubin -inkey table.pub -rawin -in homebrew.sha256 -sigfile homebrew.sha256.sig
test "$(openssl dgst -sha256 -r homebrew.tsv | cut -d ' ' -f 1)" = "$(head -n 1 homebrew.sha256)" && echo hash ok
test "$(openssl dgst -sha256 -r homebrew.icons | cut -c 1-32)" = "$(sed -n 's/^icons\t//p' homebrew.sha256)" && echo icons ok
```

Details files in `apps/` verify directly against their own filename hash.

## Updates & credits

- [`update.yml`](.github/workflows/update.yml) rebuilds `homebrew.tsv`, `homebrew.icons`, `added.tsv` and `apps/` from [Universal-DB](https://db.universal-team.net) (`universal-db.unistore`), the title data and names in the apps' CIA files and the launchers' own files, and commits & signs updates only when data changes (public key in [`table.pub`](table.pub)).
- Data source: [Universal-DB](https://db.universal-team.net) by Universal-Team.

## License

Table and scripts are licensed under GPL-3.0 ([`LICENSE`](LICENSE)).
