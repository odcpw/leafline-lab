# Reproducing the comparison

Run `./leafline rank` to calculate the [reading comparison](../README.md) from the [recorded trials](../results/run.json). Regenerate the [chart](../assets/reading-times.png) with `python3 -IBS bench/chart.py` and librsvg’s `rsvg-convert`. Use `./leafline rank run.json` to rank your own run.

The [ranking](ranking.py) counts each of these once per round.

1. **New EPUB** waits for opening prose and a complete thumbnail on disk.
2. **Page + find** opens the same EPUB with only its thumbnail cached, turns a page, opens Find and pastes “sixpence”.
3. **TXT** opens a generated 876,547-byte text file, searches for “weathercock” and “seaglass” and jumps to each result.

We add response times within each round and take the median total. Individual column medians can sum to a different value. The order depends on which tasks you repeat. It excludes reading time and the pauses between keystrokes.

The published timings use the [original code and directory layout](https://github.com/odcpw/leafline-lab/tree/c7d011e94e6bf53091c04c4388a4d9a5efa18174). That commit matches the script hashes in the data. The current version groups paths by language.

## Run new trials

Build the [readers](../README.md) first. Use an ordinary user on x86-64 Linux, Python 3.11 or later in `/usr/bin`, system Pillow, Bubblewrap, user namespaces, seccomp and readable `/proc` memory counters. Runtime checks use the supplied binaries, never a package manager. They create new homes inside a temporary filesystem, remove helper programs from PATH, omit the desktop environment and deny network access. The harness is for trusted local builds.

```sh
python3 -IBS bench/qualify.py --self-test
./leafline compare --extended rsuite-shelf frankensuite next rattlesuite bsuite > parity.json
taskset -c 3 ./leafline compare --rounds 13 --block forward > forward.json
taskset -c 3 ./leafline compare --rounds 13 --block reverse > reverse.json
python3 -IBS bench/report.py forward.json --merge reverse.json > run.json
python3 -IBS bench/report.py run.json
export CARGO_TARGET_DIR="$PWD/.build/cargo"
python3 -IBS bench/compile.py rust rsuite frankensearch frankensuite rsuite-shelf assembly asuite next blood bsuite > first-builds.json
python3 -IBS bench/compile.py bsuite blood next asuite assembly rsuite-shelf frankensuite frankensearch rsuite rust > reverse-builds.json
```

Use a CPU available on your machine. The recorded run used CPU 3. Each block runs once per build position. The merge checks the schedule, binaries, inputs, recorded environment, gates and medians. For a single run, select any subset by label and specify a multiple of twice the build count with `--rounds`. A failed check returns nonzero with details in JSON. An extended run that includes the historical Rattle binary exposes its missing thumbnail on the text-and-shapes SVG. The timed EPUB has a different SVG cover with an embedded JPEG, which all builds must decode.

## What counts as a match

* On *The Wind in the Willows*, compare the actual title, author, description and cached PNG from two inspections. Verify the spine when exported. Require no library writes during inspection. The PNG must be a readable, opaque, single-frame 170×255 image. Evaluate mean absolute and root mean square errors below 15 and 35 pooled over all RGB channel values against the pinned ASuite thumbnail in the right half of [covers.png](../assets/covers.png). This tests similarity. A reference decoder has an inherent advantage in its own error metric.
* Drive a 124×37 controlling PTY, check visible text after removing terminal control strings, turn a page, paste a Find query, jump, change chapters, bookmark, save a note, exit and reopen. Check progress across implementations, restored text, bookmark removal, note contents, launch-time terminal flags, cursor and alternate screen restoration. Check private files, library presence and PNG identity with inspection.
* Generate a large TXT with two unique hits, one near the end and one in the middle. Time two distinct searches and jumps in one process. Require both results and the destination text. The first query includes any on-demand index construction. The FrankenSearch builds fail if their index fails during these tests.
* The extended run adds filename and metadata fallbacks, UTF-8, stored and deflated EPUBs, an escaped member name, XML entities, SVG art, TXT highlights and resume, shelf collections, focus, theme, settings and a cross-book search and jump. It also checks rejection of broken ZIP, invalid UTF-8 and oversized TXT.
* The current Rattle pair must produce identical recorded PTY, thumbnail and state evidence. Builds with different terminal engines or image decoders can render differently. Marker checks exercise user actions. They cannot prove every terminal cell, word break or feature is identical.

## What the clock measures

Each timed reader is a direct ELF launch. A disposable PTY is already in raw mode for Rattle, whose compiler lacks TCSETS. The other programs set their own modes. No launcher, desktop helper, terminal emulator or screen refresh is timed. The Python driver and readers inherit the same CPU affinity. The recorded laptop used the balanced platform profile and powersave governor. Clock rates were free to change. The two blocks ran consecutively. The results include separate block medians to show variation over time.

Each trial uses a new home for on-demand inspection, repeat inspection and the cached-cover interaction. The inspection warms only the thumbnail. A second new home measures a fresh open. The generated TXT uses a third. The OS page cache stays warm. One warm-up round per block is discarded. Rotations and reversed rotations balance each build's position and pair order. Trial errors, inconsistent progress, changed inspection output or mismatched thumbnails invalidate the run.

* **First text** ends at the first read containing the opening prose. **Text + PNG** also requires the expected thumbnail file size. The driver polls up to every 0.25 ms while waiting and validates its digest after exit.
* **Page and Find** start on input and end on new output markers. Find measures a pasted query after the panel has opened. Quiet intervals used to drain output are outside these measurements. Session CPU uses wait4 user plus system time.
* **RSS and PSS** come from smaps_rollup after 100 ms of quiet on the cached book and again during Find. PSS apportions shared pages. Summing mapped shared object file lengths indicates dependency footprint. It is separate from memory usage and excludes dependencies never loaded in this session.

## Compilation

[compile.py](compile.py) uses temporary source copies and denies network access. It times release builds up to a runnable executable, then changes one user-facing string and verifies that recompilation changed the executable. The source is never edited in place. Use an absolute `CARGO_TARGET_DIR` for a dedicated Cargo cache. Otherwise Cargo leaves an edited executable under `rust/febookreader/target/release`. The named reader builds are preserved. Rust prebuilds external crates, touches every local crate and checks Cargo's rebuilt package list. Assembly starts with empty object directories. Editing `main.S` rebuilds that object in `assembly` and `asuite`. The `next` overlay restages and rebuilds all its application objects. Cargo and Make each use two jobs by default. Blood starts with an empty compiler cache, the SDK and fetched library sources. The Blood compiler handles its own scheduling. Its compulsory check is included.

The table shows both observations for each local build. Each command runs the builds serially. The recorded run used separate offline Cargo caches for the FrankenSQLite configuration and the smaller shelf configuration. Each configuration had its dependencies prebuilt before the timed work.

The compiled files from temporary copies can differ from installed artifacts, for example through embedded source paths. [Compilation](../results/builds.json) records both hashes per build. The [runtime file sizes and hashes](../results/run.json) describe the executables used in all the terminal trials.

The Rattle compiler and proof checker ran on a separate build machine. The table uses Bazel elapsed seconds with cached upstream actions, including verification. The historical build comes from the matching earlier log. No package downloads, toolchain installation or compiler bootstrap are in the table.
