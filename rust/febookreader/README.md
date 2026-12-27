# Leafline in Rust

Three builds share the reader commands, view layout, book parser and library rules. [build.sh](build.sh) selects one dependency set per executable.

| Launcher name | Cargo feature and executable in `target/` | Libraries |
| --- | --- | --- |
| `rust` | `original` | [General libraries](src/backend.rs), [Crossterm adapter](../f-suite-ui/src/terminal.rs) and [rusqlite](src/store/sqlite.rs) linked to system SQLite |
| `rsuite` | `rsuite` | [RSuite](../rsuite/README.md) including the shelf store and ANSI output, with Crossterm handling terminal input. This is the Cargo default. |
| `frankensuite` | `frankensuite` | FrankenTUI, FrankenSQLite, FrankenSearch candidates, FrankenManim image codecs and the general library adapters for ZIP, exact regex verification and escaping |

`original` is the build script’s name for the optimized general-purpose Rust baseline. It replaces the upstream FrankenTUI and FrankenSQLite dependencies. Only `frankensuite` activates the FrankenSuite crates. The shared lockfile includes the optional dependencies for all three builds.

## Build and run

On Linux, install rustup, a C compiler and a linker. The generic build also needs pkg-config and the system SQLite development package. From this directory, run the following commands. Rustup reads the [nightly toolchain pin](rust-toolchain.toml). Cargo downloads the locked dependencies on the first build. A populated cache also works with `CARGO_NET_OFFLINE=true`.

```sh
./build.sh
../../leafline read rust --inspect ../../assets/the-wind-in-the-willows.epub
../../leafline read frankensuite ../../assets/peter-rabbit.epub
../../leafline read rsuite ../../assets/moby-dick.txt
```

Run `./build.sh original rsuite` to build only that pair. The script defaults to two build jobs. Set `CARGO_BUILD_JOBS` to override this. It uses nightly Cargo’s `-Zgit=shallow-deps` for a smaller download of the pinned FrankenManim Git dependency. This flag is optional for manual Cargo builds with a full checkout. For example, inspect the active dependencies with `cargo -Zgit=shallow-deps tree --locked -e normal --no-default-features --features original`.

Pass a path to open a DRM-free EPUB or UTF-8 text file, or use `--library` for the bookshelf. With no argument the first launch opens *The Wind in the Willows*. Subsequent launches resume the last book. **Use the launcher for separate profiles.** Running binaries directly uses the ordinary XDG directories, which may contain an existing reader profile.

## Search comparison

FrankenSearch runs locally without a model, a network connection or a persistent index. [The adapter](src/frankensearch.rs) builds a `frankensearch-index` in-memory vector index on the first nonempty search and reuses it while the book is open. Shelf search processes one book at a time.

Each row describes characters and adjacent character classes **missing** from a consecutive group of paragraphs. Positive query terms ask for those characters and pairs. A negative dot product rules out the group. A zero score leaves it as a candidate. Non-ASCII characters share a bucket except for the Kelvin sign and long s, which can match ASCII. This introduces extra candidates without dropping those Unicode matches. One exact scan returns all ties across at most 768 rows. A lookup table assigns character pairs to classes. The original literal matcher verifies candidates in book order to preserve byte ranges, excerpts, repeated hits and the result cap. An index error normally falls back to direct scanning. Setting `LEAFLINE_REQUIRE_INDEX=1` in the comparison harness makes a nonempty query fail on index errors so a fallback scan cannot be timed as indexed search. The first query includes indexing time, and a later query on the same book can reuse that work.

This measures exact literal search, including the cost of building the index. See the [source notices](../../NOTICE.md) for the additional OpenAI/Anthropic rider on FrankenSuite dependencies.

## FrankenManim image comparison

The [codec adapter](src/franken_codec.rs) decodes bounded JPEG and PNG resources through `fmn-codec`. All three builds can use an opaque full-page JPEG as the initial [SVG canvas](src/canvas.rs) before rendering the remaining overlays. The generic build uses `image`, RSuite requests RGBA directly from `zune-jpeg`, and FrankenSuite uses `fmn-codec`. For opaque RGBA8 input, the adapter drops the redundant alpha channel and applies the lossless PNG Up filter. FrankenManim supplies fast zlib compression and CRC checks. Nonopaque images use its RGBA encoder. The reader keeps its original path for unsupported formats, non-default EXIF orientation, 16-bit PNGs and larger images. The alternate decoder requires at most 3.2 million pixels after rounding dimensions up to multiples of 16, with an 8,192-pixel limit per axis. The PNG decoder also limits chunk count to 4,096.

JPEG decoders can differ in rounding and chroma reconstruction. Check decoded pixels as well as dimensions when comparing this variant. Even identical pixels can yield different PNG files because the encoders choose different filters and compression.

## First and repeat opens

On the first interactive open in a text-only terminal, all three builds can [prepare the shelf thumbnail](src/cover.rs) on a worker while the reader lays out the page. Closing the book waits for the worker. First text and completed thumbnail are distinct events. `--inspect` creates a missing thumbnail synchronously.

With a cached thumbnail, all builds hash and validate the current artwork, keep the compressed raster or parsed SVG tree, and defer full decoding until they need pixels. A damaged raster with a valid header may only fail when displayed. A text-only session can skip that decode entirely. The Kitty or Ghostty sidebar, **v** preview, desktop viewer export and thumbnail regeneration share one decode of the original cover. The preview never enlarges a shelf thumbnail.

Inline illustrations and enlarged previews keep the original pixel size up to 1,800 pixels on the longer side. The sidebar uses a smaller upload, bounded at 256 × 384. The terminal draws the image into its assigned grid of cells. After upload, the reader retains the placement ID and releases the encoded bytes. FrankenTUI allows a second to finish an event-driven frame so that a picture upload and the cells displaying it can appear together. It presents completed frames immediately.

## Reading

| Key | Action |
| --- | --- |
| Space, →, PgDn / ←, PgUp | Turn pages |
| j, k or ↓, ↑ | Scroll by line |
| [ / ] | Previous / next section |
| c | Jump through the book’s contents |
| v | Inspect the cover |
| i or click an illustration | Enlarge an image on the current page |
| Enter / Esc in an image preview | Open the desktop image viewer / return to the page |
| / or Ctrl+F | Search across all chapters |
| s | Search the text of all books on the shelf |
| n / N | Next / previous match after selecting a result |
| Backspace | Return after a jump |
| b / m | Toggle a bookmark / browse bookmarks |
| h / a / H | Highlight the selection / add or edit a note / browse annotations |
| y / d | Copy with wl-copy / open the selected word on Wiktionary |
| , | Adjust margins, column width, indentation, paragraph and line spacing, palette and shelf options |
| Ctrl+K / Shift+F10 | Search commands / open actions for the selection |
| l / o | Open the bookshelf / browse local files |
| f | Toggle focus mode |
| − / + | Narrow / widen the reading column |
| Ctrl+T | Switch between the live Omarchy palette, Parchment and Midnight |
| ? / q | Show all shortcuts / quit |

Click a word or drag across words in one paragraph to select text. Right-click the selection to see actions. With no selection, text actions use the first visible line. Wiktionary sends the first word to your web browser only when you choose lookup. Open **H** to jump to a note or highlight. Delete removes the selected annotation or bookmark in its list.

## Bookshelf

Press **l** to open the shelf. Use **v** to switch between covers and a list. Tab and Shift+Tab cycle through All books, Continue, Recently added, Unread and Finished. Press **/** to filter by title or author and **i** for details. Use **s** for a full-text search, then press Enter on a result to jump to it. Search shows up to 500 matches.

Click to select, double-click or press Enter to open, and use Esc to return. Ctrl-click or Space toggles a selection and Shift-click selects a range. Right-click for book actions, including marking books finished and removing them from the shelf. Removing a book preserves the file and notes. Open the original file again to restore it.

Leafline discovers EPUBs in the fannasarchive download folder by default. Turn this off in settings. To watch another folder for EPUB and TXT files, press **o**, navigate into the folder, then press **w**. Press **w** again there or select a watched folder in settings and press Delete to stop watching. Ctrl+L accepts pasted paths with spaces. Press **r** on the shelf to rescan. Discovery skips hidden files and symlinks.

Leafline keeps usable EPUB titles and authors. For missing or placeholder values, it checks the opening pages for labelled fields, a Project Gutenberg header or a byline, then tries filenames such as `Jane Austen - Persuasion.epub`. It ignores fIRC transfer numbers and common format and version tags. Filename guesses can be ambiguous. The shelf, reader and `--inspect` use the same local detection without rewriting the book.

## Files and privacy

The `rust` and `frankensuite` builds store your shelf, positions, bookmarks, notes and preferences in `$XDG_DATA_HOME/febookreader/library.db` (normally `~/.local/share/febookreader/library.db`). Leafline reads the original files in place. A content fingerprint reconnects your position and notes after a file moves. Open the moved file or rescan its new folder. Existing libraries need one scan while the old paths are still available. Two copies that still exist keep independent positions.

The `rsuite` build uses a private binary snapshot called `library.rsu`. It only allows one open writer per shelf and has a 32 MiB snapshot limit. Its storage format is independent of SQLite. Keep profiles separate. The `leafline read` launcher scopes XDG paths beneath `leafline-lab/<build>`.

Leafline atomically replaces an owner-only `progress.json` beside the store for the catalogue. It maps absolute paths of visible books to percentages. **--inspect** prints title, author, description and a local thumbnail path as JSON without opening the library. Thumbnail PNGs go in `$XDG_CACHE_HOME/febookreader/shelf`.

The reader reflows DRM-free EPUB 2 and 3 text and UTF-8 TXT. Ghostty and Kitty display native cover images in the sidebar and shelf grid. Text-only grids use initials. Click the sidebar cover, press v, or select Cover in Contents for a larger view. Enter opens the artwork in the desktop image viewer. Other terminals use the desktop viewer directly.
Ghostty and Kitty also show illustrations where they appear in the chapter, including pages that contain only an image. Press **i** for the first image on the page or click a particular one. Other terminals show the description and open the image in your desktop viewer. Leafline reads JPEG, PNG, GIF, WebP and SVG artwork embedded in the EPUB. Animated images display as stills. The reader never fetches remote images.

Publisher CSS, fixed-layout rendering, PDF and DRM are outside this version’s format support. EPUB resources are limited to 8 MiB each, with a 64 MiB total for text. The raster decoder limits each dimension to 8192 pixels and requests a 64 MiB allocation limit. TXT files are limited to 8 MiB.

## Included book

The bundled EPUB packages the source edition of *The Wind in the Willows* by Kenneth Grahame, including its colophon and rights information. [Standard Ebooks source revision](https://github.com/standardebooks/kenneth-grahame_the-wind-in-the-willows/tree/78d1d426c9a233532f50245a8b33495f78616047) · [Edition license](../../assets/BOOK-LICENSE.md)

## Local verification

Run from this directory. FrankenSuite also checks Unicode index pruning, tied matches, a JPEG background and a thumbnail decoded by two PNG decoders. The last two commands exercise RSuite’s library substitutions and its shelf store.

```sh
for features in original rsuite frankensuite; do
    cargo -Zgit=shallow-deps test --release --locked --no-default-features --features "$features" || exit 1
done
(cd ../rsuite && cargo test --release --locked --all-features)
(cd ../rsuite/shelf && cargo test --release --locked)
```
