# Leafline in Rust

Five builds share one reader, including its input handling, EPUB and TXT parsing, reading positions and interface. The table lists the features compiled by [build.sh](build.sh). All five use FrankenTUI and the same [f-suite-ui](../f-suite-ui) code.

| Launcher name | Executable in `target/` | Cargo features | Library choices |
| --- | --- | --- | --- |
| `rust` | `original` | `original` | Original [library adapters](src/backend.rs) and FrankenSQLite |
| `frankensearch` | `frankensearch` | `frankensuite` | Original stack with FrankenSearch candidates and FrankenTUI grapheme measurement in reflow |
| `frankensuite` | `frankensuite` | `franken-codec` | FrankenSearch build with FrankenManim JPEG and PNG handling |
| `rsuite` | `rsuite` | `rsuite,fsqlite` | [rsuite](../rsuite/README.md) and FrankenSQLite. This is the Cargo default. |
| `rsuite-shelf` | `rsuite-shelf` | `rsuite,shelf` | rsuite with the specialized shelf store |

## Build and run

On Linux, install rustup, a C compiler and a linker. From this directory, run the following commands. Rustup reads the nightly toolchain pin here. Cargo downloads the locked dependencies on the first build. A populated cache also works with `CARGO_NET_OFFLINE=true`.

```sh
./build.sh
../../leafline read rust --inspect ../../assets/the-wind-in-the-willows.epub
../../leafline read frankensuite --inspect ../../assets/the-wind-in-the-willows.epub
../../leafline read rsuite
```

Run `./build.sh frankensearch frankensuite` to build only that pair. The script uses nightly Cargo’s `-Zgit=shallow-deps` for a smaller initial download of the pinned FrankenManim Git dependency. This flag is optional for manual Cargo builds with a full checkout.

The script defaults to two build jobs. Set `CARGO_BUILD_JOBS` to override this. No installed reader or sibling checkout is needed. All variants share one dependency lockfile. The FrankenSQLite builds also align the enabled features on `asupersync`, `rustix` and `zerocopy`. To accommodate the versions accepted by the pinned FrankenSearch index, this comparison uses `arc-swap` 1.9.2, `rustix` 1.1.5 and `xattr` 1.6.1. Treat the baseline as a source build of the original behavior.

Pass a path to open a DRM-free EPUB or UTF-8 text file, or use `--library` for the bookshelf. With no argument the first launch opens *The Wind in the Willows*. Subsequent launches resume the last book. **Use the launcher for separate profiles.** Running binaries directly uses the ordinary XDG directories, which may contain an existing reader profile.

## Search comparison

FrankenSearch runs locally without a model, a network connection or a persistent index. [The adapter](src/frankensearch.rs) builds a `frankensearch-index` in-memory vector index on the first nonempty search and reuses it while the book is open. Shelf search processes one book at a time.

Each row describes characters and adjacent character classes **missing** from a consecutive group of paragraphs. Positive query terms ask for those characters and pairs. A negative dot product rules out the group. A zero score leaves it as a candidate. Non-ASCII characters share a bucket except for the Kelvin sign and long s, which can match ASCII. This introduces extra candidates without dropping those Unicode matches. A tied retrieval boundary triggers retrieval of all rows. The original literal matcher verifies candidates in book order to preserve byte ranges, excerpts, repeated hits and the result cap. An index error normally falls back to direct scanning. Setting `LEAFLINE_REQUIRE_INDEX=1` in the comparison harness makes a nonempty query fail on index errors so a fallback scan cannot be timed as indexed search. The first query includes indexing time, and a later query on the same book can reuse that work.

This tests exact reader search. It does not measure semantic relevance or hybrid search. See [FrankenSearch’s license](https://docs.rs/crate/frankensearch-index/0.4.0/source/LICENSE) for its additional OpenAI/Anthropic rider. Cargo resolves the dependency separately.

## FrankenManim image comparison

The [codec adapter](src/franken_codec.rs) decodes bounded JPEG and PNG resources through `fmn-codec`. Its SVG path uses the same [canvas and overlay logic](../rsuite/src/canvas.rs) as rsuite with a different JPEG decoder. It also encodes RGBA8 previews, thumbnails and exported images as PNG. The reader keeps its original path for unsupported formats, non-default EXIF orientation, 16-bit PNGs and larger images. The alternate decoder requires at most 3.2 million pixels after rounding dimensions up to multiples of 16, with an 8,192-pixel limit per axis. The PNG decoder also limits chunk count to 4,096.

JPEG decoders can differ in rounding and chroma reconstruction. Check decoded pixels as well as dimensions when comparing this variant. Even identical pixels can yield different PNG files because the encoders choose different filters and compression.

## Opening a book with a cached cover

All builds decode the artwork to create a missing shelf thumbnail. On later opens, `rust` and `frankensearch` still decode the full cover immediately. With a cached thumbnail, `rsuite`, `rsuite-shelf` and `frankensuite` [defer decoding](src/cover.rs) until they need pixels. They read and hash the current artwork from the EPUB, check raster headers and dimensions or parse the SVG, and keep the original bytes. A damaged raster with a valid header may only fail when displayed.

A text-only session can skip that decode entirely. A visible Kitty or Ghostty sidebar still needs pixels at startup. The sidebar, **v** preview, desktop viewer export and thumbnail regeneration share one decode of the original artwork for the open book. The reader never enlarges a shelf thumbnail for the full preview. Compare first opens, repeat opens in a text terminal and repeat opens with inline graphics separately.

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

FrankenTUI handles rendering and input. The four FrankenSQLite builds store your shelf, positions, bookmarks, notes and preferences in `$XDG_DATA_HOME/febookreader/library.db` (normally `~/.local/share/febookreader/library.db`). Leafline reads the original files in place. A content fingerprint reconnects your position and notes after a file moves. Open the moved file or rescan its new folder. Existing libraries need one scan while the old paths are still available. Two copies that still exist keep independent positions.

The `rsuite-shelf` build uses a private binary snapshot called `library.rsu`. It only allows one open writer per shelf and has a 32 MiB snapshot limit. Its storage format is independent of FrankenSQLite. Keep profiles separate. The `leafline read` launcher scopes XDG paths beneath `leafline-lab/<build>`.

Leafline atomically replaces an owner-only `progress.json` beside the store for the catalogue. It maps absolute paths of visible books to percentages. **--inspect** prints title, author, description and a local thumbnail path as JSON without opening the library. Thumbnail PNGs go in `$XDG_CACHE_HOME/febookreader/shelf`.

The reader reflows DRM-free EPUB 2 and 3 text and UTF-8 TXT. Ghostty and Kitty display native cover images in the sidebar and shelf grid. Text-only grids use initials. Click the sidebar cover, press v, or select Cover in Contents for a larger view. Enter opens the artwork in the desktop image viewer. Other terminals use the desktop viewer directly.
Ghostty and Kitty also show illustrations where they appear in the chapter, including pages that contain only an image. Press **i** for the first image on the page or click a particular one. Other terminals show the description and open the image in your desktop viewer. Leafline reads JPEG, PNG, GIF, WebP and SVG artwork embedded in the EPUB. Animated images display as stills. The reader never fetches remote images.

Publisher CSS, fixed-layout rendering, PDF and DRM are outside this version’s format support. EPUB resources are limited to 8 MiB each, with a 64 MiB total for text. The raster decoder limits each dimension to 8192 pixels and requests a 64 MiB allocation limit. TXT files are limited to 8 MiB.

## Included book

The bundled EPUB packages the source edition of *The Wind in the Willows* by Kenneth Grahame, including its colophon and rights information. [Standard Ebooks source revision](https://github.com/standardebooks/kenneth-grahame_the-wind-in-the-willows/tree/78d1d426c9a233532f50245a8b33495f78616047) · [Edition license](../../assets/BOOK-LICENSE.md)

## Local verification

Run from this directory. Each build runs the reader tests. Both FrankenSearch builds also check that the index prunes irrelevant paragraphs and preserves Unicode and tied hits. The codec variant also exercises the bundled JPEG background and validates a thumbnail with two PNG decoders. The last command checks rsuite against the original implementations.

```sh
for features in original frankensuite franken-codec rsuite,fsqlite rsuite,shelf; do
    cargo -Zgit=shallow-deps test --release --locked --no-default-features --features "$features" || exit 1
done
(cd ../rsuite && cargo test --release --locked --all-features)
```
