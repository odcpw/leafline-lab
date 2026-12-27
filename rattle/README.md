# Rattle

[Reader source](rebookreader/src/) · [RattleSuite library](rattlesuite/) · [Build and timing guide](rebookreader/#build-on-x86-64-linux)

Both builds run the current reader with the same application, book formats, terminal graphics, profile format, limits and compiler flags.

| Root label | Library choices |
| --- | --- |
| `rattle` | Upstream zlib wrapper, standard string search and a centered JPEG chroma filter |
| `rattlesuite` | Reader-specific zlib validation, byte search with a reusable prefix table and SIMD chroma interpolation |

The pinned upstream tree supplies a standard library and compression examples. It lacks complete EPUB, XML and image libraries. Both readers therefore share the native book engine, JPEG decoder, SVG renderer and thumbnail code, including their optimized paths. This comparison measures the [library substitutions](rebookreader/stage.py) within that engine. It cannot establish a speed difference between unrelated Rattle software stacks.
