# Blood

[Reader source](bebookreader/src/) · [BSuite libraries](bsuite/) · [Build guide](bebookreader/#build)

Run `./leafline try bsuite` from the repository root. The first build downloads the pinned Blood SDK and packages. Install the Pango and Cairo development libraries first.

| Build | What changes |
| --- | --- |
| `blood` | General Blood packages with the shared reader optimizations |
| `bsuite` | Same reader with specialized XHTML scanning, literal search and cover decoding |

The build applies [reader](bsuite/reader.patch) and [EPUB](bsuite/epub.patch) changes in a temporary copy. Both builds reuse visible illustrations when enlarged. Both cap retained full-size images at 1,048,576 pixels across the visible page.
