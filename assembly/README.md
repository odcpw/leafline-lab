# Assembly

[Reader source](abookreader/src/) · [ASuite libraries](asuite/) · [Build guide](abookreader/#build-and-run)

From the repository root, run `./leafline try next`.

| Build | What changes |
| --- | --- |
| `assembly` | Original reader linked to system libraries |
| `asuite` | Same reader linked to ASuite |
| `next` | ASuite plus [changes to layout, drawing, search and cover loading](abookreader/next/) |

The two ASuite builds are self-contained. Building from source requires GCC, Make, binutils and patch. The original also needs the system libraries listed in the build guide.
