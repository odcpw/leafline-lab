# Rattle

[Reader source](rebookreader/src/) · [RattleSuite libraries](rattlesuite/) · [Build guide](rebookreader/#build-on-x86-64-linux)

Run `./leafline try rattlesuite` from the repository root. For a source build, set up the pinned Rattle compiler and prover first.

| Build | What changes |
| --- | --- |
| `rattle` | Historical reader |
| `scalar` | Adds a file picker, directory scans and SVG text |
| `rattlesuite` | Same current reader with faster JPEG decoding, SVG placement and downsampling |

Compare the last two to isolate the image optimizations. [Staging](rebookreader/stage.py) reconstructs all three source trees and checks the historical files against their original digest.
