# Rust

[Reader source](febookreader/src/) · [RSuite libraries](rsuite/) · [Shared interface](f-suite-ui/) · [Build guide](febookreader/#build-and-run)

With rustup, a C compiler and a linker installed, run `./leafline try rsuite-shelf` from the repository root. The first build downloads the pinned dependencies.

| Build | What changes |
| --- | --- |
| `rust` | Original reader with FrankenTUI and FrankenSQLite |
| `frankensearch` | Adds [FrankenSearch](febookreader/src/frankensearch.rs) for literal search and FrankenTUI text measurement |
| `frankensuite` | Adds [FrankenManim image codecs](febookreader/src/franken_codec.rs) to the search build |
| `rsuite` | Specializes ZIP, metadata, search and image handling while keeping FrankenSQLite |
| `rsuite-shelf` | Adds [a dedicated shelf store](rsuite/shelf/) to RSuite |

The five versions share the [same application](febookreader/) and [lockfile](febookreader/Cargo.lock). The shelf store uses a separate format.
