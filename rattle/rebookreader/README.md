# rebookreader

Three builds of the local terminal reader use the same Rattle compiler and prover. The current application owns the interface, filesystem, terminal and saved reading history. [rattlesuite](../rattlesuite/README.md) implements EPUB decoding, metadata, artwork, reflow and search.

| Build | Reader | Library |
| --- | --- | --- |
| `original` | Historical `reabookreader` with its original CLI and profile name | Original in-tree codecs and word-at-a-time Rattle standard library byte search |
| `scalar` | Current `rebookreader` | Current library with the original cover algorithms |
| `suite` | Identical current `rebookreader` | Specialized JPEG decoding, pixel accumulation and embedded JPEG placement |

The scalar and suite measurements isolate the cover changes. The historical build predates the file picker, folder indexing, terminal-size updates and additional SVG support.

## Build on x86-64 Linux

Use an AVX2 machine with 32 GiB of RAM and ample temporary storage. Install Git, Bash, GNU coreutils, GNU patch, GCC, Python 3, rustup and Bazel 9.3.1 or Bazelisk as `bazel`. Bootstrapping can take several hours. From this repository's root, choose a fresh location for the upstream toolchain.

```bash
export RATTLE_ROOT="$HOME/src/rattle-leafline"
git clone https://github.com/anthropics/rattle.git "$RATTLE_ROOT"
git -C "$RATTLE_ROOT" checkout --detach 3237c1496bb7566637d2bacf51c67d8c984d4e56
(cd "$RATTLE_ROOT/antt" && rustup target add x86_64-unknown-linux-musl)
(cd "$RATTLE_ROOT/rattle" && ./bootstrap.sh)
./rattle/rebookreader/build.sh
```

The upstream AnTT toolchain file selects nightly-2026-08-15. [Upstream bootstrap instructions](https://github.com/anthropics/rattle/tree/3237c1496bb7566637d2bacf51c67d8c984d4e56/rattle#building-from-source) explain the matching stages. If the pinned toolchain is already bootstrapped, set `RATTLE_ROOT` to that checkout and run the last command. The path must contain `antt/`, `rattle/` and `x86-model/`.

`build.sh` accepts a single build name or builds all three. Bazel resolves dependencies first. The build then disables fetching, requests O3 whole-program compilation with fallback disabled, rechecks the upstream proofs using `--define=checked=off`, compares each executable to its verdict and rejects an axioms sidecar. Use `OFFLINE=1` only with a fully populated Bazel cache. Each output directory in `rattle/rebookreader/build/bin/` contains `rebookreader` and the sample EPUB under `assets/`. The compiler itself and its trust assumptions are described in [Rattle's threat model](https://github.com/anthropics/rattle/blob/3237c1496bb7566637d2bacf51c67d8c984d4e56/rattle/docs/THREAT_MODEL.md). A successful build supplies no proof of behavioral parity or safe handling of hostile EPUBs.

To inspect the exact generated packages without a Rattle installation, use `python3 -IBS rattle/rebookreader/stage.py /path/to/new-directory`. Staging applies `original.patch` to a copy of the specialized library to make the scalar build. It rejoins the historical crate, applies `historical.patch` and checks the digest of every original source and proof file. The generated `suite/` and `scalar/` trees differ only in three codec files and their Bazel package labels.

## Run

```bash
./leafline read rattlesuite
./leafline read scalar --library
./leafline read rattle --inspect assets/the-wind-in-the-willows.epub
```

The root launcher separates profiles by build. For direct use, `REBOOKREADER_VARIANT=suite ./rattle/rebookreader/run [BOOK]` selects the current reader. Direct use shares the same profile between suite and scalar. The wrapper saves and restores terminal settings with `stty` because the pinned Linux ABI lacks `TCSETS`. Interactive measurements use a preconfigured private raw PTY and execute the binary directly. Terminal dimensions update on the next input event.

Space turns a page. Press **c** for contents, **/** for find, **s** to search the shelf, **b** to bookmark, **a** to write a note and **?** for help. Press **o** to browse, **Enter** to open a directory or book, **Backspace** to go up and **Ctrl+L** to type or paste a path. Press **w** to toggle indexing of the current folder. Watched folders are rescanned on startup or with **r** in the bookshelf. Scanning skips hidden names and symlink entries and caps work at 8,192 directory entries, 512 new book attempts and 12 levels. No folders are watched by default.

Use trusted local books and a private profile. `library.v1` is a single-writer snapshot with a separate `progress.json` export. It cannot exchange databases with the other readers. Its content identity is a non-cryptographic fingerprint and the two files are replaced individually. Scanning, cover generation and shelf search run synchronously. The interface lacks mouse interaction, live filesystem events, a cover grid, external lookup and clipboard helpers, and desktop integration. The image preview uses Kitty or Ghostty. These differences matter beyond the shared benchmark scenarios.
