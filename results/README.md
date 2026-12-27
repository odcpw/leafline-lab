# Build times and memory

[Reading ranking](../README.md) · [All action timings](measurements.md) · [Raw trials](run.json) · [Builds](builds.json) · [Checks](extended.json)

**Build** recompiles the project with dependencies ready. **Edit** rebuilds after one help string changes. Each shows two passes in opposite order. **vs general** compares their average within a language. Idle memory uses PSS.

| Reader | Build (s) | vs general | Edit (s) | vs general | Idle MiB | File MiB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Rust · general | 26.89 / 25.51 | — | 29.25 / 19.38 | — | 9.01 | 10.37 |
| Rust · FrankenSuite | 21.95 / 26.53 | −7.5% | 25.27 / 25.16 | +3.7% | 38.73 | 56.91 |
| Rust · RSuite | 26.27 / 24.15 | −3.8% | 18.33 / 21.66 | −17.8% | 7.34 | 8.77 |
| Blood · general | 55.53 / 33.21 | — | 50.54 / 35.54 | — | 25.70 | 3.53 |
| Blood · BSuite | 51.78 / 43.18 | +7.0% | 31.86 / 32.88 | −24.8% | 25.73 | 3.53 |
| Assembly · general | 0.76 / 0.39 | — | 0.44 / 0.18 | — | 11.23 | 0.15 |
| Assembly · ASuite | 2.57 / 1.44 | +247.5% | 0.18 / 0.12 | −51.4% | 2.97 | 0.51 |
| Rattle · general † | 37.77 / 40.29 | — | 27.13 / 26.31 | — | 5.74 | 1.04 |
| Rattle · RattleSuite † | 39.63 / 39.23 | +1.0% | 26.10 / 26.31 | −1.9% | 5.75 | 1.04 |

† Both Rattle builds include proof and verdict generation on a Core i7-10700 workstation with four Bazel jobs. The laptop reached its 8.5 GiB limit while preparing the compiler. Compare Rattle compile times only with one another.

The seven other builds used an Intel Core Ultra 7 258V laptop. Cargo and Make had two jobs each. Blood used its release compiler and a fresh object cache. **All nine reading benchmarks ran on that laptop**, on a single logical CPU under Linux. These measurements describe one setup. Shared libraries, the OS file cache, power management and competing processes affect them.

The laptop was on AC power with other applications running. Two passes give a rough estimate. For reading times, check [all four blocks](measurements.md#reading-times-by-block) and the [paired results](measurements.md#how-often-did-the-second-build-win) before interpreting small gaps.

The [build records](builds.json) include executable hashes for both passes. All nine first-pass project hashes match the [reading trials](run.json).

## Extra wait by task

Each column compares median times with the fastest reader for that task.

| Reader | Open | Find | Text | Rabbit | Jungle |
| --- | ---: | ---: | ---: | ---: | ---: |
| Assembly · ASuite | <1% | **0%** | **0%** | **0%** | +16% |
| Rust · general | +82% | +69% | +6% | +6% | **0%** |
| Rust · RSuite | +81% | +83% | +5% | +3% | +1% |
| Blood · BSuite | **0%** | +358% | +48% | +69% | +61% |
| Blood · general | +74% | +363% | +80% | +92% | +65% |
| Rattle · RattleSuite | +170% | +66% | +78% | +71% | +82% |
| Rattle · general | +175% | +49% | +79% | +76% | +96% |
| Assembly · general | +188% | +158% | +55% | +126% | +174% |
| Rust · FrankenSuite | +176% | +194% | +75% | +217% | +278% |

## Searching 100 books

One extra check per build, in milliseconds. The reader imports a watched folder, exits, opens it again and searches all books for “dirgelike”. The result must come from *Moby-Dick*. The check requires all 100 saved paths and the correct page after jumping. These single observations are outside the ranking.

| Reader | Import | Show library | Find result | Jump |
| --- | ---: | ---: | ---: | ---: |
| Rust · general | 357.6 | 2.2 | 423.7 | 20.3 |
| Blood · general | 636.7 | 0.4 | 235.6 | 16.5 |
| Rattle · general | 347.5 | 2.0 | 312.8 | 30.7 |
| Assembly · general | 687.8 | 2.0 | 483.4 | 30.6 |
| Rust · FrankenSuite | 830.3 | 7.6 | 702.4 | 126.6 |
| Rust · RSuite | 578.1 | 0.9 | 516.4 | 24.9 |
| Blood · BSuite | 639.2 | 0.5 | 235.0 | 26.0 |
| Rattle · RattleSuite | 207.1 | 0.4 | 205.3 | 16.6 |
| Assembly · ASuite | 255.9 | 0.2 | 322.5 | 13.2 |

## What tuning changed

These [development measurements](tuning.json) are separate from the ranking.

* **FrankenSuite** cut the median wait from 1,195 to 725 ms in a separate [lab-2](https://github.com/odcpw/leafline-lab/tree/lab-2) comparison. It won all eight pairs. Across 18 JPEG page turns the gap between placing the image and drawing its cells fell from about 100 ms to under 1 ms. All eight picture frames matched pixel for pixel. The reader still uses FrankenTUI, FrankenManim, FrankenSearch and FrankenSQLite.
* **Rust** rendered the first page while preparing the thumbnail. The score waits for both.
* **Blood** decoded native illustrations once. Two *Jungle Book* page turns fell from 71 to 60 ms in general Blood and 78 to 65 ms in BSuite.
* **Rattle** spent 148 of 225 sampled frames in JPEG handling on *Wind*. Both builds gained a contiguous luminance path. RattleSuite adds SIMD chroma interpolation.
* **Assembly** woke the UI when the scanner had a book ready. ASuite’s 100-book import fell from 2,005 to 176 ms in three paired memory-backed runs. With disk-backed profiles, opening the path prompt during import took an extra 2 ms in ASuite and 6 ms in general assembly. This delay did not reproduce with memory-backed profiles.

## What matched

The [extended run](extended.json) checked the same book titles, progress, notes, highlights, chapter changes, settings and cross-book jumps. The two illustrated editions supplied four unscaled page images. Each reader displayed the correct source images and enlarged the second one without changing its decoded pixels.

The readers have different databases, rendering code and supported formats. The Rattle UI uses a list and keyboard, rescans folders on demand or startup, and lacks mouse, cover-grid and desktop helpers. The test observes a private terminal stream. It cannot establish full desktop equivalence or time a physical display.

[Source and library map](../LIBRARIES.md) · [Test procedure](../bench/) · [Book sources](../assets/BOOK-LICENSE.md)
