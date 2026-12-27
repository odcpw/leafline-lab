# bebookreader

This is the Blood version of Leafline, a local reader for reflowable EPUB 2/3 and UTF-8 TXT. Both binaries use the same application sources, release compiler and locked packages. The specialized build adds [bsuite](../bsuite/README.md) modules for book search, XHTML text, thumbnail rendering and artwork decoding. Both keep the original ZIP, XML, image, SVG and terminal dependencies.

## Build

Use x86-64-v3 Linux with Bash, curl, GNU tar, coreutils, GNU patch, Git, Clang 16 or later and the linker headers and libraries for PangoCairo, Pango, GObject and Cairo. On Arch the graphics packages are `pango`, `glib2` and `cairo`. From the repository root run

```bash
./bebookreader/build.sh
./bebookreader/build.sh test
./leafline read blood --sample
./leafline read bsuite --library
```

The first build downloads the [Blood v0.0.20 SDK](https://github.com/anomalyco/blood/releases/tag/v0.0.20) to this project's ignored `.tools/` directory. The Linux archive SHA-256 is `84c56ebaf9043debfb346ecb1e1463bfe58f95ad533884f2b26b890d7d7d91c7`. The script checks the archive and two compiler binaries. [package.lock](src/package.lock) pins all eight dependencies to [anomalyco/blood commit aca318dd](https://github.com/anomalyco/blood/tree/aca318dd3399d2e5fd63f1c4ac201eb34419c615). Blood is copyright 2026 Anomaly, distributed under the [upstream MIT license](BLOOD-LICENSE). This repository contains the reader and its build instructions. The SDK and external package sources are fetched separately.

The script stages the unmodified `src/` reader for `original`. For `suite` it applies two patches without fuzz and copies the additional Blood source modules. The pinned compiler builds them together in the `reader` namespace. It requires an accepted source graph before a frozen build, so compilation includes `blood check` followed by `blood --frozen build --release`. There is no daemon. Keep `bebookreader/assets/` beside `bebookreader/bin/` when moving the binaries. The sample is copied from the shared [edition](../assets/BOOK-LICENSE.md).

## Reproduce a rebuild

The following phases can be used separately. Here `suite` can be replaced by `original`.

```bash
cd bebookreader
./build.sh prepare suite
export BLOOD_BUILD_HOME="$(mktemp -d)"
./build.sh compile suite
./build.sh test suite
```

Preparation fetches and verifies packages and refreshes the generated sources under `build/suite/`. With a populated registry it uses offline package resolution. Compilation uses only the prepared directory, SDK and package receipts. A fresh `BLOOD_BUILD_HOME` gives a new compiler store and object cache. For an edit timing, reuse that home after changing a help string in the **staged** `build/suite/main.blood`. Run `prepare` again to restore the checked-in sources. The [shared timing harness](../bench/compile.py) performs this experiment in a disposable directory.

## Use and scope

Launch through `./leafline read blood` or `./leafline read bsuite` to keep independent profiles. Direct invocations of `bin/original` and `bin/suite` share the same `$XDG_DATA_HOME/bebookreader/` profile. `library.json` holds the shelf and notes. `progress.json` is a separate export. Use a private profile and one writer at a time.

Press **?** for shortcuts, **Space** to turn a page, **/** to search, **b** to bookmark, **a** to annotate, **l** for the bookshelf and **o** to browse local files. **Ctrl+K** opens the command palette. **v** shows the cover and **i** selects an illustration. Copy, word lookup and viewer actions can invoke desktop helpers. `--inspect BOOK` emits metadata, chapter information and a cached cover path. `--preview 100x30 BOOK` emits a plain-text grid. Neither opens the library.

The reader accepts TXT files and individual EPUB resources up to 8 MiB, spine text up to 64 MiB and archives up to 128 MiB. JPEG, PNG, GIF, WebP and static SVG rendering have size and feature limits. SVG text uses system fonts through Pango/Cairo. Image rendering, line breaks, metadata heuristics and the shelf format can differ from the Rust and assembly applications.

In the specialized build, XHTML spans that require no control cleanup or internal whitespace folding can be copied in bulk. The code retains the original Unicode handling for exceptional bytes and preserves the byte offsets used for emphasis, matches and anchors. The entity reader jumps between ampersands and retains the original decoding rules for named and numeric references. The [other specializations](../bsuite/README.md) use the same public commands as the original reader.
