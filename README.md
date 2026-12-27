# Leafline Lab

Four languages and 13 builds of the same terminal EPUB and TXT reader. Each language has a baseline and a version with libraries written for the reader. Rust also has a [FrankenSuite build](febookreader/#search-comparison) using Jeffrey Emanuel’s FrankenSearch, FrankenTUI, FrankenSQLite and FrankenManim.

* **Assembly showed text first.** `next` took 7.31 ms. Waiting for the thumbnail put it close to BSuite at 34.15 vs 34.77 ms. Each led one block. The paired result favored `next` in 16 of 26 rounds.
* **RSuite with its own shelf opened books fastest among the Rust builds.** Cached opens fell from 79.99 to 14.83 ms and idle PSS from 49.18 to 8.53 MiB. FrankenSuite also improved cached opens, but building the search index made the first literal search slower.
* **The library changes cut fresh open times.** Median paired reductions for text and thumbnail were 62% for ASuite, 42% for RattleSuite against its scalar control, and 38% for BSuite. RattleSuite had little effect on cached opens.

## Reading times

Medians in **milliseconds** over 26 rounds per build, on one CPU of an Intel Core Ultra 7 258V. Each build ran twice in every position. All 338 trials used *The Wind in the Willows* and a generated TXT file with 8,192 paragraphs plus a final search target.

**Text** ends at the first prose in a terminal. **Text + PNG** also waits for the cover thumbnail on disk. **Cached** starts a new process with just the thumbnail cached. **Page** and **Find** measure input to terminal output. **PSS** is idle memory with shared pages apportioned.

| Reader | Build | Text | Text + PNG | Cached | Page | Find | PSS MiB |
| :--- | :--- | ---: | ---: | ---: | ---: | ---: | ---: |
| Rust | `rust` | 83.50 | 83.53 | 79.99 | 1.23 | 0.81 | 49.18 |
| Rust | `frankensearch` | 83.42 | 83.46 | 79.55 | 1.42 | 6.51 | 49.18 |
| Rust | `frankensuite` | 98.92 | 98.96 | 21.15 | 1.19 | 6.18 | 38.55 |
| Rust | `rsuite` | 69.31 | 69.35 | 20.46 | 1.38 | 0.46 | 37.25 |
| Rust | `rsuite-shelf` | 62.76 | 62.80 | 14.83 | 0.41 | 0.42 | 8.53 |
| Assembly | `assembly` | 98.80 | 98.84 | 24.74 | 0.17 | 1.19 | 10.84 |
| Assembly | `asuite` | 37.72 | 37.76 | 9.58 | 0.18 | 0.68 | 2.45 |
| Assembly | `next` | 7.31 | 34.15 | 5.96 | 0.11 | 0.09 | 2.97 |
| Blood | `blood` | 55.22 | 55.26 | 34.63 | 0.28 | 1.14 | 26.54 |
| Blood | `bsuite` | 34.74 | 34.77 | 33.80 | 0.30 | 0.34 | 26.48 |
| Rattle | `rattle` | 160.42 | 160.46 | 9.57 | 0.38 | 0.87 | 5.72 |
| Rattle | `scalar` | 156.99 | 157.03 | 9.39 | 0.34 | 0.89 | 5.78 |
| Rattle | `rattlesuite` | 90.94 | 90.98 | 9.66 | 0.38 | 0.79 | 5.78 |

[Full results](results/) include both run orders, paired differences, and two searches in the same TXT session. [Inline image checks](results/kitty.json) compare the pixels sent by three Rust builds to a Kitty-compatible terminal.

## Build times and size

The two timing columns show **first pass / reverse pass** in seconds. Each pass builds a release, changes one help string and rebuilds the program. **Project** includes local libraries. Cargo starts with external crates compiled, Make starts with empty object directories and Blood includes its required source check. Downloads and toolchain setup are excluded.

**ELF** is the executable. **Shared** sums the sizes of shared objects mapped during the cached session. These are file sizes, separate from memory use.

| Reader | Build | Project s | Edit s | ELF MiB | Shared MiB |
| :--- | :--- | ---: | ---: | ---: | ---: |
| Rust | `rust` | 19.66 / 20.29 | 17.93 / 21.71 | 56.50 | 3.75 |
| Rust | `frankensearch` | 21.42 / 15.97 | 21.87 / 18.07 | 56.76 | 3.75 |
| Rust | `frankensuite` | 19.68 / 16.35 | 16.17 / 16.28 | 56.89 | 3.75 |
| Rust | `rsuite` | 22.38 / 15.23 | 16.51 / 17.90 | 54.83 | 3.75 |
| Rust | `rsuite-shelf` | 16.97 / 15.96 | 16.66 / 14.07 | 9.68 | 3.75 |
| Assembly | `assembly` | 0.47 / 0.32 | 0.25 / 0.14 | 0.13 | 78.34 |
| Assembly | `asuite` | 1.87 / 1.14 | 0.12 / 0.09 | 0.50 | 0.00 |
| Assembly | `next` | 1.25 / 1.24 | 0.31 / 0.28 | 0.51 | 0.00 |
| Blood | `blood` | 23.90 / 20.20 | 21.64 / 19.03 | 3.52 | 18.41 |
| Blood | `bsuite` | 23.84 / 23.45 | 22.02 / 18.78 | 3.53 | 18.41 |
| Rattle | `rattle` | 36.68† | — | 0.96 | 0.00 |
| Rattle | `scalar` | 38.15† | — | 1.02 | 0.00 |
| Rattle | `rattlesuite` | 37.77† | — | 1.02 | 0.00 |

† Rattle includes proof verification. Its builds used a separate workstation with four Bazel jobs and cached upstream actions. Compare Rattle times only with one another. No edit timing was recorded there. The other compiles ran on the runtime laptop with two jobs for Cargo and Make. Blood schedules its own work.

[Build measurements](results/builds.json) · [Rattle build logs](results/rattle-builds.json) · [Build procedure](bench/#compilation)

## What changed

* [Rust](febookreader/) shares one application and lockfile. The original already uses FrankenTUI and FrankenSQLite. `frankensearch` adds indexed candidate selection and FrankenTUI text measurement. `frankensuite` adds FrankenManim image codecs. [RSuite](rsuite/) specializes ZIP, metadata, literal search, data encodings and cover processing. `rsuite-shelf` also replaces FrankenSQLite with a [typed snapshot](rsuite/shelf/). RSuite and the FrankenSuite build defer full image decoding when a cached thumbnail suffices.
* [Assembly](abookreader/) links the same application objects to system libraries or [ASuite](asuite/) on ICU 78. `next` changes the application too, including deferred artwork, reflow and painting. Its first-text time excludes unfinished cover work.
* [Blood](bebookreader/) uses the same locked SDK packages in both builds. [BSuite](bsuite/) adds specialized XHTML scanning, search and image reuse.
* [Rattle](rebookreader/) already had custom codecs. Compare `scalar` with `rattlesuite` for [optimized JPEG, SVG and downsampling](rattlesuite/) in the same application. Both add SVG text, a file picker and folder indexing to the historical reader.

## Parity limits

All 13 builds passed the timed workload. The [12 current builds and controls](results/extended.json) also passed extra checks for EPUB and TXT, notes, highlights, bookmarks, resume, settings, collections, cross-book jumps and invalid files. The [historical Rattle binary](results/historical-rattle.json) missed one text-and-shapes SVG thumbnail. The timed cover contains an embedded JPEG.

The builds share the main keyboard controls. Storage formats, image codecs, font rendering and some line breaks differ. Rattle lacks mouse input, live folder updates, a cover grid, WebP and desktop helpers. The results cover these reader actions. They do not establish complete feature parity or rank languages.

## Run locally

Use x86-64-v3 Linux. Build any of the [Rust](febookreader/#build-and-run), [assembly](abookreader/#build-and-run), [Blood](bebookreader/#build) or [Rattle](rebookreader/#build-on-x86-64-linux) targets. Each guide lists the toolchain and dependencies. Use trusted, DRM-free local files. The launcher gives each build its own profile under `leafline-lab` in the XDG directories.

```sh
./febookreader/build.sh
./leafline read rsuite-shelf assets/the-wind-in-the-willows.epub
./leafline compare --extended rust rsuite rsuite-shelf frankensearch frankensuite
```

Space turns a page. **/** searches the book, **s** searches the shelf, **b** toggles a bookmark, **a** edits a note and **Ctrl+Q** exits.

[Reproduce the measurements](bench/) · [Raw trials](results/run.json) · [Book and artwork notice](assets/BOOK-LICENSE.md) · [Source notices](NOTICE.md)
