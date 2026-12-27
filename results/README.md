# Build times and memory

[Reading speed](../#which-build-responds-fastest) · [Detailed timings](measurements.md) · [Raw trials](run.json) · [Reproduce](../bench/)

**Build** compiles the project with dependencies ready. **Edit** rebuilds it after changing one help string. Both show the two runs in seconds, in opposite orders. Memory is idle PSS in MiB.

| Build | Demo name | Build (s) | Edit (s) | Memory | Binary MiB |
| :--- | :--- | ---: | ---: | ---: | ---: |
| Assembly · ASuite optimized | `next` | 1.25 / 1.24 | 0.31 / 0.28 | 2.97 | 0.51 |
| Assembly · ASuite | `asuite` | 1.87 / 1.14 | 0.12 / 0.09 | 2.45 | 0.50 |
| Blood · BSuite | `bsuite` | 23.84 / 23.45 | 22.02 / 18.78 | 26.48 | 3.53 |
| Blood · original | `blood` | 23.90 / 20.20 | 21.64 / 19.03 | 26.54 | 3.52 |
| Rattle · RattleSuite | `rattlesuite` | 37.77† | — | 5.78 | 1.02 |
| Rust · RSuite + shelf | `rsuite-shelf` | 16.97 / 15.96 | 16.66 / 14.07 | 8.53 | 9.68 |
| Rust · RSuite | `rsuite` | 22.38 / 15.23 | 16.51 / 17.90 | 37.25 | 54.83 |
| Assembly · system | `assembly` | 0.47 / 0.32 | 0.25 / 0.14 | 10.84 | 0.13 |
| Rattle · scalar | `scalar` | 38.15† | — | 5.78 | 1.02 |
| Rust · FrankenSuite | `frankensuite` | 19.68 / 16.35 | 16.17 / 16.28 | 38.55 | 56.89 |
| Rattle · original | `rattle` | 36.68† | — | 5.72 | 0.96 |
| Rust · original | `rust` | 19.66 / 20.29 | 17.93 / 21.71 | 49.18 | 56.50 |
| Rust · FrankenSearch | `frankensearch` | 21.42 / 15.97 | 21.87 / 18.07 | 49.18 | 56.76 |

† [Rattle builds](rattle-builds.json) include proof checking on another machine. Compare them only with each other. [Other builds](builds.json) ran on the same Core Ultra 7 258V laptop as all 13 readers. Binary sizes exclude shared libraries.

## Coverage

All builds passed the three timed tasks. [Twelve](extended.json) also passed the extra book, note, bookmark, resume, settings and error checks. [Original Rattle](historical-rattle.json) missed one SVG thumbnail.

Rattle lacks mouse input, a cover grid, live folder updates and some image formats. Storage and typography vary. [Inline image checks](kitty.json) cover three Rust builds.
