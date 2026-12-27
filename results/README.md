# Build times and memory

[Reading ranking](../README.md) · [All action timings](measurements.md) · [Raw trials](run.json) · [Builds](builds.json) · [Checks](extended.json)

**Build** recompiles the project with dependencies ready. **Edit** rebuilds after one help string changes. Each shows two passes in opposite order. **vs general** compares their average within a language. Idle memory uses PSS.

| Reader | Build (s) | vs general | Edit (s) | vs general | Idle MiB | File MiB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Rust · general | 9.86 / 12.46 | — | 12.06 / 12.20 | — | 9.01 | 10.37 |
| Rust · FrankenSuite | 15.22 / 14.86 | +34.8% | 13.93 / 13.94 | +14.9% | 40.94 | 56.91 |
| Rust · RSuite | 13.66 / 13.26 | +20.6% | 11.30 / 10.96 | −8.2% | 7.33 | 8.77 |
| Blood · general | 27.35 / 22.61 | — | 25.47 / 20.25 | — | 27.06 | 3.53 |
| Blood · BSuite | 27.55 / 25.24 | +5.7% | 25.17 / 24.51 | +8.7% | 27.08 | 3.53 |
| Assembly · general | 0.29 / 0.33 | — | 0.09 / 0.13 | — | 11.58 | 0.15 |
| Assembly · ASuite | 0.85 / 1.05 | +204.0% | 0.08 / 0.08 | −29.9% | 2.97 | 0.51 |
| Rattle · general † | 38.66 / 39.30 | — | 26.19 / 26.41 | — | 5.75 | 1.04 |
| Rattle · RattleSuite † | 41.28 / 39.34 | +3.4% | 25.97 / 25.28 | −2.6% | 5.75 | 1.04 |

† Both Rattle builds include proof and verdict generation on a Core i7-10700 workstation with four Bazel jobs. The laptop reached its 8.5 GiB limit while preparing the compiler. Compare Rattle compile times only with one another.

The seven other builds used an Intel Core Ultra 7 258V laptop. Cargo and Make had two jobs each. Blood used its release compiler and a fresh object cache. **All nine reading benchmarks ran on that laptop**, on a single logical CPU under Linux. These measurements describe one setup. Shared libraries, the OS file cache, power management and competing processes affect them.

The laptop was on AC power. During the four reading blocks, the seven CPUs outside the benchmark averaged [between 7.2% and 8.0% utilization](load.json). Both build passes ran separately from the reading tests. See [all four blocks](measurements.md#reading-times-by-block) and the [paired results](measurements.md#how-often-did-the-second-build-win) before interpreting small gaps.

The [build records](builds.json) include executable hashes for both passes. All nine first-pass project hashes match the [reading trials](run.json).

## Extra wait by task

Each column compares median times with the fastest reader for that task.

| Reader | Open | Find | Text | Rabbit | Jungle |
| --- | ---: | ---: | ---: | ---: | ---: |
| Assembly · ASuite | **0%** | **0%** | +16% | +3% | +23% |
| Rust · RSuite | +80% | +89% | **0%** | **0%** | **0%** |
| Rust · general | +97% | +117% | +10% | +4% | <1% |
| Blood · BSuite | +1% | +419% | +40% | +58% | +64% |
| Blood · general | +61% | +459% | +64% | +59% | +64% |
| Rattle · RattleSuite | +166% | +86% | +68% | +40% | +66% |
| Rattle · general | +167% | +77% | +64% | +42% | +71% |
| Assembly · general | +180% | +201% | +58% | +97% | +156% |
| Rust · FrankenSuite | +177% | +267% | +84% | +198% | +264% |

## Searching 100 books

One extra check per build, in milliseconds. The reader imports a watched folder, exits, opens it again and searches all books for “dirgelike”. The result must come from *Moby-Dick*. The check requires all 100 saved paths and the correct page after jumping. These single observations are outside the ranking.

| Reader | Import | Show library | Find result | Jump |
| --- | ---: | ---: | ---: | ---: |
| Rust · general | 193.4 | 0.9 | 333.8 | 11.3 |
| Blood · general | 312.5 | 0.4 | 232.1 | 16.3 |
| Rattle · general | 128.5 | 0.1 | 119.7 | 10.4 |
| Assembly · general | 217.1 | 0.1 | 242.2 | 10.2 |
| Rust · FrankenSuite | 312.5 | 1.6 | 402.8 | 110.7 |
| Rust · RSuite | 173.2 | 0.3 | 334.9 | 11.1 |
| Blood · BSuite | 312.3 | 0.3 | 227.5 | 14.2 |
| Rattle · RattleSuite | 127.9 | 0.1 | 129.5 | 10.4 |
| Assembly · ASuite | 153.1 | 0.1 | 242.4 | 8.7 |

## What tuning changed

These [development measurements](tuning.json) are separate from the ranking.

* **FrankenSuite** cut median wait from 729 to 377 ms in eight paired runs against the [earlier reader](https://github.com/odcpw/leafline-lab/tree/a939867e5dee3422a9c8183287a594167347eed8). All eight displayed frames matched pixel for pixel. The delay between placing an image and drawing its cells fell from about 101 ms to under 1 ms.
* **The two illustrated books** accounted for 76% of FrankenSuite’s extra wait over general Rust when summed across the 36 rounds. In a separate 12-pair check, encoding three illustrations as PNG took 94.1 ms of CPU time with FrankenManim and 7.4 ms with Rust’s `image` library. Compression alone took 87.8 ms in FrankenManim.
* **Rust** rendered the first page while preparing the thumbnail. The score waits for both.
* **Blood** decoded native illustrations once. Two *Jungle Book* page turns fell from 71 to 60 ms in general Blood and 78 to 65 ms in BSuite.
* **Rattle** spent 148 of 225 sampled frames in JPEG handling on *Wind*. Both builds gained a contiguous luminance path. RattleSuite adds SIMD chroma interpolation.
* **Assembly** woke the UI when the scanner had a book ready. ASuite’s 100-book import fell from 2,005 to 176 ms in three paired memory-backed runs. With disk-backed profiles, opening the path prompt during import took an extra 2 ms in ASuite and 6 ms in general assembly. This delay did not reproduce with memory-backed profiles.

## What matched

The [extended run](extended.json) checked the same book titles, progress, notes, highlights, chapter changes, settings and cross-book jumps. The two illustrated editions supplied four unscaled page images. Each reader displayed the correct source images and enlarged the second one without changing its decoded pixels.

The readers have different databases, rendering code and supported formats. The Rattle UI uses a list and keyboard, rescans folders on demand or startup, and lacks mouse, cover-grid and desktop helpers. The test observes a private terminal stream. It cannot establish full desktop equivalence or time a physical display.

[Source and library map](../LIBRARIES.md) · [Test procedure](../bench/) · [Book sources](../assets/BOOK-LICENSE.md)
