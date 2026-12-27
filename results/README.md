# Build times and memory

[Reading ranking](../README.md) · [All action timings](measurements.md) · [Raw trials](run.json) · [Builds](builds.json) · [Checks](extended.json)

Seconds for two passes in opposite order. **Build** recompiles the project with dependencies ready. **Edit** changes one help string and rebuilds. **Memory** is idle PSS after opening a cached novel. **File** is the executable alone.

| Reader | Build (s) | Edit (s) | Memory (MiB) | File (MiB) |
| --- | ---: | ---: | ---: | ---: |
| Rust · general | 14.24 / 21.31 | 12.52 / 17.97 | 9.04 | 10.36 |
| Rust · FrankenSuite | 15.38 / 14.73 | 14.84 / 15.28 | 38.32 | 56.89 |
| Rust · RSuite | 17.07 / 19.66 | 11.16 / 13.24 | 7.29 | 8.77 |
| Blood · general | 30.07 / 34.43 | 22.99 / 25.78 | 25.52 | 3.53 |
| Blood · BSuite | 26.50 / 28.17 | 25.45 / 29.09 | 25.50 | 3.53 |
| Assembly · general | 0.26 / 0.26 | 0.11 / 0.11 | 7.66 | 0.15 |
| Assembly · ASuite | 0.82 / 0.83 | 0.07 / 0.07 | 2.98 | 0.51 |
| Rattle · general † | 41.43 / 39.09 | 25.75 / 26.40 | 5.75 | 1.04 |
| Rattle · RattleSuite † | 38.60 / 40.77 | 26.11 / 26.34 | 5.74 | 1.04 |

† Both Rattle builds include proof and verdict generation on a Core i7-10700 workstation with four Bazel jobs. The laptop reached its 8.5 GiB limit while preparing the compiler. Compare Rattle compile times only with one another.

The seven other builds used an Intel Core Ultra 7 258V laptop. Cargo and Make had two jobs each. Blood used its release compiler and a fresh object cache. **All nine reading benchmarks ran on that laptop**, on a single logical CPU under Linux. These measurements describe one setup. Shared libraries, the OS file cache, power management and competing processes affect them.

The [build records](builds.json) include executable hashes for both passes. Clean staging paths can change embedded diagnostics and build IDs. The [runtime records](run.json) identify the specific files that were tested.

## Searching 100 books

One extra check per build, in milliseconds. The reader imports a watched folder, exits, opens it again and searches all books for “dirgelike”. The result must come from *Moby-Dick*. The check requires all 100 saved paths and the correct page after jumping. These single observations are outside the ranking.

| Reader | Import | Show library | Find result | Jump |
| --- | ---: | ---: | ---: | ---: |
| Rust · general | 195.0 | 0.9 | 335.3 | 12.1 |
| Blood · general | 314.8 | 0.3 | 240.8 | 17.4 |
| Rattle · general | 149.9 | 0.2 | 143.3 | 12.7 |
| Assembly · general | 277.9 | 0.2 | 282.8 | 13.0 |
| Rust · FrankenSuite | 337.7 | 2.4 | 601.3 | 110.0 |
| Rust · RSuite | 214.3 | 0.8 | 348.1 | 12.5 |
| Blood · BSuite | 312.6 | 0.4 | 226.4 | 13.7 |
| Rattle · RattleSuite | 136.4 | 0.1 | 140.8 | 11.8 |
| Assembly · ASuite | 173.5 | 0.1 | 282.5 | 9.8 |

## What tuning changed

These [development measurements](tuning.json) are separate from the ranking.

* **Rust** rendered the first page while preparing the thumbnail. The score waits for both.
* **Blood** decoded native illustrations once. Two *Jungle Book* page turns fell from 71 to 60 ms in general Blood and 78 to 65 ms in BSuite.
* **Rattle** spent 148 of 225 sampled frames in JPEG handling on *Wind*. Both builds gained a contiguous luminance path. RattleSuite adds SIMD chroma interpolation.
* **Assembly** woke the UI when the scanner had a book ready. ASuite’s 100-book import fell from 2,005 to 176 ms in three paired memory-backed runs. With disk-backed profiles, opening the path prompt during import took an extra 2 ms in ASuite and 6 ms in general assembly. This delay did not reproduce with memory-backed profiles.

## What matched

The [extended run](extended.json) checked the same book titles, progress, notes, highlights, chapter changes, settings and cross-book jumps. The two illustrated editions supplied four unscaled page images. Each reader displayed the correct source images and enlarged the second one without changing its decoded pixels.

The readers have different databases, rendering code and supported formats. The Rattle UI uses a list and keyboard, rescans folders on demand or startup, and lacks mouse, cover-grid and desktop helpers. The test observes a private terminal stream. It cannot establish full desktop equivalence or time a physical display.

[Source and library map](../LIBRARIES.md) · [Test procedure](../bench/) · [Book sources](../assets/BOOK-LICENSE.md)
