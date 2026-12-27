# Assembly

[Reader source](abookreader/src/) · [Build guide](abookreader/#build-and-run) · [ASuite libraries](asuite/) · [Observed calls](OBSERVED.md)

The two executables share the optimized reader. Both support chapter
prefetch, deferred covers, inline illustrations and full-size previews.

| Build | Executable | Libraries |
| --- | --- | --- |
| `assembly` | `abookreader/bin/system` | Host shared libraries |
| `asuite` | `abookreader/bin/full` | ASuite static PIE |

From the repository root, run `make -j2 -C assembly/abookreader static`
for the self-contained ASuite reader. Run `make -j2 -C assembly/abookreader`
for both after installing the system libraries in the build guide.
