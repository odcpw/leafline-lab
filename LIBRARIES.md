# What an ebook reader needs

[Results](README.md) · [Books](assets/BOOK-LICENSE.md) · [Timing by action](results/measurements.md)

Each language has one application. Its builds change the libraries behind selected jobs. Start with a row below, then look at the two implementations in the same language.

| Reader job | What the comparison checks |
| --- | --- |
| Open an EPUB | Read ZIP entries, inflate them, resolve paths, parse container XML and the package, find the cover and first chapter. |
| Read a page | Turn XHTML into text and images, resolve entities and navigation, wrap Unicode text to 124 columns and paint the terminal. |
| Show a cover | Render SVG with embedded artwork, scale a thumbnail, cache it, reopen and use the cache. |
| Show illustrations | Decode JPEG and PNG, send pixels to a Kitty-compatible terminal, turn two pages and enlarge the second image. |
| Search | Find text in an EPUB, then find and jump twice in a long UTF-8 text book. |
| Resume | Save a bookmark, note, highlight and position. Open a new process and check the saved content. |
| Manage a library | Watch a folder, check 100 saved paths, reopen the library and find a passage in another book. |

**The timing unit is a user action.** Opening an EPUB includes parsing, layout and application startup. A difference between builds can reflect several libraries working together. The tables below show where each comparison changes code.

## Rust

[Application](rust/febookreader/src/) · [Build features](rust/febookreader/Cargo.toml) · [RSuite](rust/rsuite/) · [Versions](rust/febookreader/Cargo.lock)

| Job | General | RSuite | FrankenSuite |
| --- | --- | --- | --- |
| ZIP index | `zip` | [ZIP and ZIP64 reader](rust/rsuite/src/archive.rs) | `zip` |
| DEFLATE, CRC | `flate2`, `zlib-rs`, `crc32fast` | Same | Same |
| Paths and data URLs | `percent-encoding`, `base64` | [Byte codecs](rust/rsuite/src/codec.rs) | General codecs |
| XML, XHTML and navigation | `roxmltree`, `scraper`, `ego-tree` | Same | Same |
| Metadata and text search | Unicode `regex` | [Direct parsers, SIMD filter and KMP](rust/rsuite/src/text.rs) | [FrankenSearch index](rust/febookreader/src/frankensearch.rs) and exact `regex` matches |
| JPEG, PNG and SVG | `image`, `resvg` | Same plus [direct RGBA JPEG decode](rust/rsuite/src/cover.rs) with `zune-jpeg` | [FrankenManim codecs](rust/febookreader/src/franken_codec.rs) for eligible JPEG and PNG, RGB row filtering in the adapter, shared fallbacks |
| Wrapping and display | `unicode-segmentation`, `unicode-width`, Crossterm | Same plus [ANSI writer](rust/rsuite/src/terminal.rs) | FrankenTUI with the native Linux backend |
| Catalogue and annotations | `rusqlite`, host SQLite | [Locked snapshot store](rust/rsuite/shelf/) | FrankenSQLite |

All three use [the same reader commands](rust/f-suite-ui/), `notify` for folder events, BLAKE3 for book identity and JSON for progress. The FrankenSuite build uses Jeffrey Emanuel’s projects where listed. Its first in-book query builds an in-memory index. The second can reuse it. The benchmark requires the index to succeed.

## Blood

[Application](blood/bebookreader/src/) · [BSuite](blood/bsuite/) · [Package lock](blood/bebookreader/src/package.lock)

| Job | General | BSuite |
| --- | --- | --- |
| ZIP, DEFLATE and XML | Blood `zip` and `xml` | Same packages |
| XHTML and image URLs | Reader scanner, standard strings and Base64 | [Bulk text runs](blood/bsuite/epub_runs.blood), deferred URL handling and direct Base64 decoding |
| Search | Standard folded search and Unicode matching | [Byte prefilter](blood/bsuite/search.blood), full match check and Unicode fallback |
| Images and SVG | Blood `image`, `svg`, Pango and Cairo | Same plus [reuse of reduced JPEG pixels](blood/bsuite/cover.blood) |
| Layout and display | Reader pagination, `terminal`, `ansi`, `color`, `ui.tokens` | Same |
| Catalogue and annotations | Reader JSON files, standard filesystem APIs | Same |

Both decode visible native images under a shared pixel budget and reuse an uploaded image when enlarged. The [build script](blood/bebookreader/build.sh) applies BSuite in a staging directory.

## Rattle

[Application](rattle/rebookreader/src/) · [General adapter](rattle/rebookreader/general.rs) · [Custom adapter](rattle/rattlesuite/src/backend.rs)

| Job | General | RattleSuite |
| --- | --- | --- |
| EPUB ZIP and raw DEFLATE | [Shared ZIP reader](rattle/rattlesuite/src/archive/) and upstream `inflate` | Same |
| PNG zlib stream | Upstream `zip::decompress` | Header, length and Adler checks around `inflate` |
| Search | Standard `str::find` | Byte scan and reusable KMP prefix table |
| JPEG chroma | General centered interpolation | Specialized SIMD interpolation with the same filter |
| XML, XHTML, artwork, wrapping | [Shared native modules](rattle/rattlesuite/src/) | Same |
| Terminal, scanning and storage | Reader UI, folder scan, `library.v1` and JSON progress | Same |

Rattle has no complete general-purpose EPUB and graphics stack in the pinned toolchain. Both builds need parts of RattleSuite. The comparison isolates the three substitutions above. Both compile with Rattle using its Rust dialect.

## Assembly

[Application](assembly/abookreader/src/) · [General adapter](assembly/abookreader/system.S) · [ASuite](assembly/asuite/) · [Archive inventory and call counts](assembly/OBSERVED.md)

| Job | General | ASuite |
| --- | --- | --- |
| Archive, DEFLATE and CRC | libzip and its dependencies | `azip`, `acrc32`, checksum routines |
| XML and XHTML | libxml2 and reader markup code | XML reader, tree and operations modules, same markup code |
| JPEG, PNG and SVG | libturbojpeg, libpng, GdkPixbuf, librsvg and Cairo | JPEG, PNG, pixbuf, SVG, path and canvas routines |
| Text, search and metadata | GLib, PCRE2, ICU and utf8proc | Reader-specific string, regex and Unicode implementations |
| Display and input | Shared assembly terminal renderer with host runtime | Same renderer, static runtime and `abase64` |
| Catalogue and progress | SQLite and json-c | Reader-specific SQL storage and JSON |
| Files, threads and memory | glibc, GLib, GObject and GIO | ASuite runtime, containers, paths and thread support |

The measured assembly builds share 28 application objects. The general build loads system libraries dynamically. ASuite links statically and implements the subset the reader needs.

**Did every library run?** A separate instrumented ASuite build recorded 253 distinct entry points across 31 of 38 linked archives. It saw no direct calls to the font, GIF, process-launch, WebP, lossless WebP or two VP8 archives on the four main books. The other language inventories describe source and build selection. No function-level coverage claim applies to them.
