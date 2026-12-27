# Reproduce the comparison

Run `./leafline rank` to recalculate the [published ranking](../README.md) from [raw trials](../results/run.json). [Build the readers](../README.md#try-it) before collecting new data.

## What a round measures

| Task | From launch through the last action |
| --- | --- |
| Open | Show the first paragraph of *The Wind in the Willows* and finish writing its cover thumbnail. |
| Find | Start with just the thumbnail cached, turn a page, open Find and locate “sixpence”. |
| Text | Open *Moby-Dick*, find “dirgelike” near the end and jump there. Find “Sagittarius” and jump back. |
| Rabbit | Open *The Tale of Peter Rabbit* with its cover visible, turn to a JPEG, then a PNG. Enlarge the PNG. |
| Jungle | Open *The Jungle Book* with its cover visible, turn to two different JPEGs and enlarge the second. |

The [ranking code](ranking.py) adds the five response times in each round, then takes the median of those totals. Each task runs once. The pictures have a big influence because they move more data. Use the individual columns for a different reading mix. Compilation, memory and the 100-book check are separate.

**vs fastest** compares each median total with the shortest median total. **vs general** compares it with the general build in the same language. Both use the unrounded times. A change of −20% means the suite took 80 ms where its baseline took 100 ms. For variation across rounds, see the [paired changes](../results/measurements.md#how-often-did-the-second-build-win) and [all four blocks](../results/measurements.md#reading-times-by-block).

## Run it locally

Use an ordinary user on x86-64 Linux with Python 3.11 or newer in `/usr/bin`, system Pillow, Bubblewrap, user namespaces and seccomp. Choose an available logical CPU for `taskset`. The published trials use CPU 3.

```sh
python3 -IBS bench/qualify.py --self-test
taskset -c 3 ./leafline compare --extended --library > extended.json
taskset -c 3 ./leafline compare --rounds 9 --block forward > forward.json
taskset -c 3 ./leafline compare --rounds 9 --block reverse > reverse.json
python3 -IBS bench/report.py forward.json --merge reverse.json > run.json
./leafline rank run.json
python3 -IBS bench/report.py run.json
```

The ranking combines two runs of 18 rounds each. To repeat it, save the two merged files as `first.json` and `second.json`, then run `python3 -IBS bench/report.py first.json --merge second.json > run.json`. Both runs use the same binaries, books and order.

Before each block, the laptop spent 15 seconds on AC power with average CPU use below 15%. The readers ran on CPU 3. We sampled the [other seven cores](../results/load.json) once a second. A block had to stay below 15% average use across those cores and below 25% over every 15-second window. All four blocks passed on the first try.

For a shorter test, choose a pair, for example `./leafline compare --rounds 4 blood bsuite > pair.json`. Exit status 0 means the requested builds passed. The JSON field `all_gates_passed` also requires all nine builds.

## Measurement limits

* The worker checks [book hashes](../assets/BOOK-LICENSE.md), launches the executables directly and isolates user data in temporary profiles. It blocks external networking. The OS file cache stays warm.
* Each build runs in every position once per block. A reverse block flips every row. Each block discards a warm-up and keeps nine measured rounds. A failed check invalidates the run.
* A 124×37 private terminal records process launch to visible output, then each key to its response. The clock excludes the driver's quiet waits, book verification, user think time and quitting. Rattle uses a preconfigured raw PTY, so its interactive shell wrapper is outside the clock.
* The [graphics check](pictures.py) reads Kitty transfers and verifies placement, image IDs, dimensions and decoded pixels. PNG pixels must match exactly. Full-size JPEGs allow mean absolute error below 6 and RMS below 16 per channel. The preview must grow and preserve the decoded picture. Reusing an existing upload is allowed. The clock stops at terminal output, before an emulator displays the pixels.
* The [extended check](corpus.py) verifies metadata, chapter changes, themes, highlights, saved state and invalid input handling. The [library check](library.py) watches the folder, requires the exact 100 paths, restarts and searches from *Wind* into *Moby-Dick*. It times one import and lookup per build. Import polls the saved state at up to 20 ms intervals.
* [Detailed timings](../results/measurements.md) also show child CPU, RSS and proportional memory (PSS) from Linux. A mapped library's file size and resident memory measure different things.

## Compile times

Prime dependencies and tools once using the language guides. Use the same release settings for both passes. The scripts create temporary trees, compile the project, then change one help string and rebuild. They check that the executable changed.

```sh
export CARGO_TARGET_DIR="$PWD/.build/cargo"
python3 -IBS bench/compile.py rust rsuite frankensuite assembly asuite blood bsuite > builds-1.json
python3 -IBS bench/compile.py bsuite blood asuite assembly frankensuite rsuite rust > builds-2.json
cd rattle/rebookreader
JOBS=4 ./build.sh timing > builds-rattle.json
JOBS=4 REVERSE=1 ./build.sh timing > builds-rattle-reversed.json
```

Use the pinned nightly Cargo on PATH for Rust and the pinned Bazel and compiler for [Rattle](../rattle/rebookreader/). Rust recompiles the local crates with third-party crates cached. Assembly rebuilds local objects. Blood uses a fresh compiler cache and staged dependencies. Rattle rebuilds staged packages with upstream tools and proofs primed. Rattle used a separate machine. [Results](../results/) give the hardware and both passes.
