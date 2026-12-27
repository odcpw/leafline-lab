# rsuite

`rsuite` is a Rust library for Leafline. The [Rust reader](../febookreader/README.md) selects it by default. It forbids unsafe code in its own modules. The text matcher uses portable SIMD on the pinned Rust nightly.

| Module | What it does |
| --- | --- |
| [text](src/text.rs) | Matches escaped literal searches with Unicode simple case folding. A 16-byte filter skips impossible starts before a scalar Knuth–Morris–Pratt scan. Results are non-overlapping UTF-8 byte ranges. Three narrow matchers detect weak IDs, filename suffixes and Gutenberg bylines. |
| [archive](src/archive.rs) | Indexes a seekable EPUB by central directory name and streams requested members. It handles stored and DEFLATE data with `flate2` and `zlib-rs`, verifying completed reads against the member size and `crc32fast` checksum. It never extracts files. |
| [codec](src/codec.rs) | Decodes EPUB percent escapes and embedded base64 images, encodes terminal PNGs and escapes the selected word for dictionary lookup. |
| [cover](src/cover.rs) | The optional `cover` feature, enabled by the reader, reuses the JPEG decoder’s RGBA pixels as the SVG canvas for native-size opaque backgrounds. |

## Optional shelf store

The separate [rsuite-shelf crate](shelf/src/lib.rs) stores a private, single-writer snapshot of the catalogue, positions, annotations, watched folders and preferences. It uses the Linux directory lock and replaces the snapshot by rename after syncing the new contents. It has no third-party dependencies. The [codec](shelf/src/codec.rs) bounds the serialized size and checks the version, checksum and record structure. Its file format is separate from the original SQLite database.

## Cover rendering

An EPUB cover can be an SVG that places vector lettering on top of a JPEG. The [canvas routine](src/canvas.rs) checks the first layer for an untransformed, visible JPEG covering the whole integer-sized page. It requires opaque output and a canvas no larger than 2,400 pixels on either axis. It uses the same `zune-jpeg` decoder as `resvg`, then asks `resvg` to draw every subsequent layer in order, in document coordinates. The reader retains its normal SVG renderer for scaling, clipping, transparency, unsupported layouts and decode failures. All paths retain the reader’s existing resource restrictions. The thumbnail algorithm and PNG writer are unchanged.

## Scope

The matcher accepts nonempty literal queries. Its Unicode 16.0 tables derive from the baseline’s `regex-syntax` 0.8.12 data. Attribution and license notices accompany the tables in [text.rs](src/text.rs). It does no locale tailoring or Unicode normalization.

The archive reader supports single-volume ZIP and standard ZIP64 records. It limits the central directory to 64 MiB and 262,144 entries. The application separately limits expanded resources to 8 MiB each and combined text to 64 MiB. Directory lookup uses exact byte names, including validated Unicode path overrides. Duplicate names resolve to the last entry. Unknown compression methods on unused resources do not prevent opening other members. Encrypted members and unsupported compression fail when requested. Reading only an image header avoids decompressing and verifying the rest of that image. Invalid or unusually structured archives can differ from the general ZIP library, including stricter length checks.

The default rsuite build retains FrankenTUI, FrankenSQLite, HTML and XML parsing, SVG parsing and general rendering, and raster decoding from the baseline. The separate `rsuite-shelf` build also replaces the database layer. This experiment measures a set of library substitutions in the full reader. It cannot isolate a language effect.

## Check locally

From this directory, run `cargo test --release --locked --all-features`. The comparisons cover every member of the bundled EPUB, CRC damage, UTF-8 offsets across SIMD boundaries, malformed escapes, base64 padding and the full-size SVG cover pixels. Their reference libraries are development dependencies. [Build both readers](../febookreader/README.md) to compare end-to-end behavior.
