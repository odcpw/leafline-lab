# rattlesuite

A Rattle library for local EPUB and plain-text applications. `src/lib.rt` selects Rattle's Rust dialect for the library. The `.rs` modules compile with Rattle and produce native binaries without linking any Rust reader code. `kernels/` is a smaller Rattle crate with an AnTT specification for the first matching byte in a slice.

## Reusing the library

In a Bazel module with the [pinned Rattle toolchain](../rebookreader/README.md), copy this directory as `rattlesuite/`, add `"//rattlesuite"` and `"@rattle//library/std"` to your Rattle target's `deps` and import its modules. For example, this function takes the bytes of an EPUB and returns matching positions and snippets.

```rust
use rattlesuite::{archive::Archive, epub, find, model::Mark};

fn find_in_epub(bytes: Vec<u8>, filename: &str, query: &str) -> Result<Vec<Mark>, String> {
    let archive = Archive::parse(bytes)?;
    let book = epub::load(&archive, filename)?;
    Ok(find::search(&book, query, 500))
}
```

The caller owns file selection, size limits before reading, storage and rendering. The library works in memory. Positions refer to chapter, block and UTF-8 byte offset. Search uses simple Unicode case matching, so a single letter never consumes multiple query characters.

| Operation | Entry point | Behavior |
| --- | --- | --- |
| Read an archive | `archive::Archive::parse`, `read` | Stored or deflated members, CRC checking, no extraction to disk. Uses upstream Rattle's DEFLATE decoder. |
| Decode a book | `epub::load`, `prose::plain` | OPF metadata, navigation, ordered chapters, text blocks, artwork references and metadata fallbacks. |
| Read markup | `xml::scan`, `paths::resolve` | Bounded parser for EPUB markup and relative paths. No external URI resolution or entity loading. |
| Lay out text | `flow::layout`, `cells`, `clip` | Grapheme-aware terminal wrapping and byte-to-row positions. Unicode 17 tables carry the Unicode License in `src/flow/unicode_data.rs`. |
| Find text | `find::search` | Reading order, explicit result limit, shared byte search kernel. |
| Prepare artwork | `art::covers`, `art::plate` | Optionally generate shelf and rail PNGs in one decode or return a plate capped at 1,800 pixels per side. Accepts JPEG, PNG, first-frame GIF and a static subset of SVG. |
| Read JPEG pixels | `jpeg::decode` | 8-bit baseline and progressive Huffman JPEG, returning width, height and RGBA. No EXIF orientation or ICC management. |

The archive accepts at most 16,384 entries, 8 MiB per uncompressed member and 64 MiB total expanded content. Thumbnail decoding limits dimensions to 8,192 per axis and 16 million pixels. SVG supports embedded raster images, simple filled paths, rectangles, rounded corners, circles, ellipses, polygons and polylines. Single-line text uses built-in 5×7 glyphs for Latin letters, Greek capitals, digits and punctuation, with boxes for unsupported glyphs. Full typography, transforms, masks, strokes, gradients and general CSS are outside this renderer.

## What the experiment isolates

The pinned Rattle distribution has no complete EPUB or image codec library. Both builds share the archive parser, XML scanner, text layout, Unicode case folding, JPEG entropy decoder and inverse transform, eight-lane YCbCr conversion, SVG placement, PNG pixel reconstruction and thumbnail filters. ZIP members use the same upstream raw DEFLATE decoder. The direct reader build selects [general.rs](../rebookreader/general.rs) for three operations and the specialized build selects [backend.rs](src/backend.rs).

| Operation | General | RattleSuite |
| --- | --- | --- |
| PNG decompression | Upstream `zip::decompress` handles the zlib envelope and its checksum. | The reader checks the zlib header and exact decompressed size around raw inflate and reuses its PNG Adler-32 routine. |
| Literal search | `str::find` on the case-folded text | KMP prefix lengths prepared once per query and the verified first-byte kernel for skipping candidates |
| JPEG 4:2:0 chroma | Centered interpolation with replicated edges and alternating tie directions | Interpolate eight pairs at a time with 16-bit SIMD lanes and handle the first and last pixels separately. |

The JPEG paths use the same 3:1 filter and fixed-point rounding. Both skip repeated per-pixel sampling of the luma plane. Full-resolution 4:4:4 JPEGs already share a vectorized path. Performance differences depend on the source images and search queries.
