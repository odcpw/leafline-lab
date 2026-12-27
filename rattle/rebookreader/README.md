# rebookreader

The terminal reader owns keyboard input, book selection, library state and Kitty graphics. Its two builds share every application source file. In the generated library, [general.rs](general.rs) supplies the `original` build and [backend.rs](../rattlesuite/src/backend.rs) supplies `suite`. Both use the same pinned Rattle compiler, prover and [common ebook engine](../rattlesuite/README.md). The root labels are `rattle` and `rattlesuite` respectively.

## Build on x86-64 Linux

Use an AVX2 machine with 32 GiB of RAM and ample temporary storage. Install Git, Bash, GNU coreutils, GCC, Python 3, rustup and Bazel 9.3.1 or Bazelisk as `bazel`. Bootstrapping can take several hours. From this repository's root, choose a fresh location for the upstream toolchain.

```bash
export RATTLE_ROOT="$HOME/src/rattle-leafline"
git clone https://github.com/anthropics/rattle.git "$RATTLE_ROOT"
git -C "$RATTLE_ROOT" checkout --detach 3237c1496bb7566637d2bacf51c67d8c984d4e56
(cd "$RATTLE_ROOT/antt" && rustup target add x86_64-unknown-linux-musl)
(cd "$RATTLE_ROOT/rattle" && ./bootstrap.sh)
./rattle/rebookreader/build.sh
```

The upstream AnTT toolchain file selects nightly-2026-08-15. [Upstream bootstrap instructions](https://github.com/anthropics/rattle/tree/3237c1496bb7566637d2bacf51c67d8c984d4e56/rattle#building-from-source) explain the matching stages. If the pinned toolchain is already bootstrapped, set `RATTLE_ROOT` to that checkout and run the last command. The path must contain `antt/`, `rattle/` and `x86-model/`.

`build.sh` accepts a single build name or builds both. Bazel resolves dependencies first. The build then disables fetching, requests O3 whole-program compilation with fallback disabled, rechecks the upstream proofs using `--define=checked=off`, compares each executable to its verdict and rejects an axioms sidecar. Use `OFFLINE=1` only with a fully populated Bazel cache. Each output directory in `rattle/rebookreader/build/bin/` contains `rebookreader` and the sample EPUB under `assets/`. The compiler itself and its trust assumptions are described in [Rattle's threat model](https://github.com/anthropics/rattle/blob/3237c1496bb7566637d2bacf51c67d8c984d4e56/rattle/docs/THREAT_MODEL.md). A successful build supplies no proof of behavioral parity or safe handling of hostile EPUBs.

To inspect the generated packages without a Rattle installation, run `python3 -IBS rattle/rebookreader/stage.py /path/to/new-directory`. Staging copies the same application and engine into `original/` and `suite/`, substitutes the general adapter in the former and adds its upstream zlib dependency. The Bazel labels are local to each build. Nothing in the source directories is rewritten.

## Measure builds

After building both readers once, leave the toolchain and Bazel cache in place and run the following from the repository root.

```bash
JOBS=4 ./rattle/rebookreader/build.sh timing > rattle-times.json
JOBS=4 REVERSE=1 ./rattle/rebookreader/build.sh timing > rattle-times-reversed.json
```

Both timing passes run offline. Each gives the reader, library and byte kernel a fresh Bazel package label, times the project build with upstream dependencies cached, changes one CLI diagnostic in that temporary reader and times the same target again. The elapsed times include Bazel batch startup, compilation, proof steps and verdict generation. They exclude the initial bootstrap, dependency fetch, staging, output inspection and installation. Each entry includes executable size and SHA-256. The harness checks the verdict and requires the edit to change the binary. It leaves the installed readers untouched. The second pass reverses the order. Rattle embeds package paths in diagnostics, so independent passes can have different SHA-256 values even when the code is unchanged. Compare project and edit digests within each pass. Reduce `JOBS` if necessary. A single Bazel job can still use multiple compiler and prover threads.

## Run

```bash
./leafline read rattlesuite
./leafline read rattle --library
./leafline read rattle --inspect assets/the-wind-in-the-willows.epub
```

The root launcher separates profiles by build. For direct use, `REBOOKREADER_VARIANT=suite ./rattle/rebookreader/run [BOOK]` selects the current reader. Direct invocation shares the `rebookreader` data and cache directories between both builds. Set `XDG_DATA_HOME` and `XDG_CACHE_HOME` to private locations to separate them. The wrapper saves and restores terminal settings with `stty` because the pinned Linux ABI lacks `TCSETS`. Interactive measurements use a preconfigured private raw PTY and execute the binary directly. Terminal dimensions update on the next input event.

Space turns a page. Press **c** for contents, **/** for find, **s** to search the shelf, **b** to bookmark, **a** to write a note and **?** for help. Press **o** to browse, **Enter** to open a directory or book, **Backspace** to go up and **Ctrl+L** to type or paste a path. Press **w** to toggle indexing of the current folder. Watched folders are rescanned on startup or with **r** in the bookshelf. Scanning skips hidden names and symlink entries and caps work at 8,192 directory entries, 512 new book attempts and 12 levels. No folders are watched by default.

Kitty and Ghostty can display a scaled cover in the reading sidebar and the first visible illustration in the text. Press **i** to enlarge that illustration, **v** for the cover and **Esc** to return. The reader transfers local PNG data, displays it with Kitty Unicode placeholders and reuses the uploaded plate until it changes. The longest side is capped at 1,800 pixels. Use `NO_COLOR=1` to disable graphics. Multiplexers and other terminals get text captions. After the first 256 image anchors in one chapter the reader keeps captions and explicit preview without reserving inline space.

Use trusted local books and a private profile. `library.v1` is a single-writer snapshot with a separate `progress.json` export. It cannot exchange databases with the other readers. Its content identity is a non-cryptographic fingerprint and the two files are replaced individually. Scanning, cover generation and shelf search run synchronously. The interface lacks mouse interaction, live filesystem events, a cover grid, external lookup and clipboard helpers, and desktop integration. These differences matter beyond the shared benchmark scenarios.
