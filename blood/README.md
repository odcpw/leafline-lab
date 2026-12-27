# Blood

[Reader source](bebookreader/src/) · [BSuite libraries](bsuite/) · [Build guide](bebookreader/#build)

Run `./leafline try bsuite` from the repository root. The first build downloads the pinned Blood SDK and packages. Install the Pango and Cairo development libraries first.

| Build | What changes |
| --- | --- |
| `blood` | Original reader |
| `bsuite` | Same reader with faster XHTML scanning, literal search and image reuse |

The build applies [reader](bsuite/reader.patch) and [EPUB](bsuite/epub.patch) changes in a temporary copy. The original stays intact.
