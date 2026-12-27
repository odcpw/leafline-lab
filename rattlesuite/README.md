# rattlesuite

A Rattle library for local EPUB and plain-text applications. `src/lib.rt` selects Rattle's Rust dialect for the library. The `.rs` modules compile with Rattle and share no code or binary dependencies with the Rust reader. `kernels/` is a smaller Rattle crate with an AnTT specification for the first matching byte in a slice.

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
| Make a thumbnail | `art::thumbnail` | Encodes a PNG preserving aspect ratio. Accepts JPEG, PNG, first-frame GIF and a static subset of SVG. |
| Read JPEG pixels | `jpeg::decode` | 8-bit baseline and progressive Huffman JPEG, returning width, height and RGBA. No EXIF orientation or ICC management. |

The archive accepts at most 16,384 entries, 8 MiB per uncompressed member and 64 MiB total expanded content. Thumbnail decoding limits dimensions to 8,192 per axis and 16 million pixels. SVG supports embedded raster images, simple filled paths, rectangles, rounded corners, circles, ellipses, polygons and polylines. Single-line text uses built-in 5×7 glyphs for Latin letters, Greek capitals, digits and punctuation, with boxes for unsupported glyphs. Full typography, transforms, masks, strokes, gradients and general CSS are outside this renderer.

## What the experiment isolates

The historical reader already included custom EPUB parsing and image decoding. The current library separates that engine from the application. The two current applications share every source file, verification settings and API. Their library sources differ in three places.

* `jpeg/mod.rs` adds short Huffman lookups, optimized inverse transforms and an eight-pixel SIMD color path for matching planes.
* `art/mod.rs` accumulates RGBA box sums eight pixels at a time with a scalar tail.
* `art/svg/mod.rs` can transfer ownership of an opaque JPEG covering the exact SVG canvas without repainting every pixel.

The scalar control restores the original implementations of those paths. Both variants use the same XML and search kernel, upstream inflate, PNG writer and extended SVG support. A speed difference between these two measures the combined changes above on the chosen workload. Comparing the original reader with the new one also changes application features and code layout.
