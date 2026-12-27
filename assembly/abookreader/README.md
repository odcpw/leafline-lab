# Leafline in x86-64 assembly

`abookreader` packages the original `aebookreader` application and the ASuite
reader components. All three outputs open EPUB and UTF-8 text, render a terminal
reader and shelf, and save progress, notes, highlights, bookmarks and settings.

| Output | Application | Linked code |
| --- | --- | --- |
| `bin/system` | Original reader in `src/` | Host libraries and glibc |
| `bin/full` | Original reader in `src/` | ASuite static PIE |
| `bin/next` | Original plus [the reader overlay](next/) | Same ASuite archives as `full` |

**Compare system with full to measure the library change.** With ICU 78 the
linker takes the same 27 application objects for both. Other ICU majors require
the host symbol suffix in `desktop.S` and `search.S` for the system link. These
measurements include static versus dynamic loading and differences in API scope.

Both static links use the ASuite **next** library revision, including its
DEFLATE fix. The older standalone build also named `full` used earlier libraries.
In this tree, comparing `full` with `next` measures the application overlay.
That overlay changes ZIP member ownership, prefetch, text layout, incremental
painting, search and cover processing. First prose can appear while artwork
is still pending. Measure the finished thumbnail separately.

## Build and run

From the repository root on x86-64 Linux, use GCC, GNU Make, GNU binutils and
GNU patch. The static builds need no system library development packages.

```sh
make -j2 -C assembly/abookreader static
assembly/abookreader/bin/next --preview 124x37 --sample
```

The system link also needs a recent glibc and development packages providing
these pkg-config modules, including librsvg 2.59 or later.

```text
glib-2.0 gobject-2.0 gio-2.0 libzip libxml-2.0 json-c gdk-pixbuf-2.0
librsvg-2.0 libwebp libpng libturbojpeg libutf8proc sqlite3 libpcre2-8 icu-uc
```

```sh
make -j2 -C assembly/abookreader
make -C assembly/abookreader check
```

The second command runs the assembly reader's Python 3 CLI and PTY suites
on each link, including folder moves, selection, notes, image uploads and
SQLite state checks. Tests use temporary homes and local stubs for desktop
actions. The clipboard test requires local Unix socket pairs and permission
to send over them. It verifies bytes passed to a stub. Inline graphics checks
verify protocol data without an emulator.

For an interactive trial that leaves your existing library alone, start in a
private profile. Choose a new directory for each variant.

```sh
profile=$(mktemp -d)
env -i PATH=/usr/bin HOME="$profile" TERM=xterm-256color LANG=C.UTF-8 \
    assembly/abookreader/bin/next --sample
```

Press Space to turn a page, `/` to search, `l` for the shelf, `?` for help
and `q` to quit. Make copies the shared EPUB into `assets/` next to `bin/`.
All links retain the original CLI name and `aebookreader` XDG data and cache
directories. Running without isolation can open an existing profile.

## Limits

Use trusted reflowable EPUB 2/3 or UTF-8 text. The reader caps EPUB archives at
128 MiB and TXT files at 8 MiB. Rendering, image support, markup recovery,
Unicode handling and progress rounding can differ across editions. Desktop
actions depend on local helpers. The static reader needs a modern Linux kernel
with `openat2` for the shelf. Use one writer and a private local data directory.
The ASuite database engine supports the reader's exact SQL and schema, without
WAL or arbitrary queries. Keep backups of valuable notes.

See the [ASuite reader scope and notices](../asuite/README.md) and the
[book notice](../../assets/BOOK-LICENSE.md).
