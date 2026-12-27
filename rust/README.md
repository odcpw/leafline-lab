# Rust

[Reader source](febookreader/src/) · [RSuite libraries](rsuite/) · [Shared interface](f-suite-ui/) · [Build guide](febookreader/#build-and-run)

Run `./leafline try rsuite` from the repository root for a temporary reading session. Linux builds require rustup, a C compiler and a linker. For `rust` also install pkg-config and the SQLite development package.

| Launcher name | Libraries in use |
| --- | --- |
| `rust` | General-purpose ZIP, regex, encoding and image libraries, Crossterm and the system SQLite library via rusqlite |
| `rsuite` | Specialized archive, search, metadata, encoding, JPEG canvas and ANSI output routines, Crossterm input and a [dedicated shelf store](rsuite/shelf/) |
| `frankensuite` | FrankenTUI, FrankenSQLite, [FrankenSearch](febookreader/src/frankensearch.rs) and [FrankenManim image codecs](febookreader/src/franken_codec.rs) |

These builds share one [application](febookreader/) and [lockfile](febookreader/Cargo.lock). The generic build is an optimized baseline for this comparison. It replaces the upstream reader’s FrankenTUI and FrankenSQLite dependencies. All three builds share the book parser, reader commands, view layout and deferred cover handling. The [build guide](febookreader/) explains the remaining dependencies and format differences.
