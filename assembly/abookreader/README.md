# Leafline in x86-64 assembly

Both builds run the [same reader](src/). It opens EPUB and UTF-8 text,
supports inline Kitty images and saves positions, notes, highlights,
bookmarks and settings.

| Executable | Library implementation |
| --- | --- |
| `bin/system` | Dynamic host libraries and glibc |
| `bin/full` | [ASuite](../asuite/README.md) static PIE |

On ICU 78 both links use the same 28 application objects. With another
ICU major the system build recompiles `desktop.S` and `search.S` for the
host symbol suffix. See `build/*.debug.map` for both link maps.

The [system adapter](system.S) locks libzip access during concurrent
chapter prefetch, checks each stream through EOF and calls librsvg's
document renderer. ASuite can transfer ownership of a verified ZIP
member directly and reuse a reduced JPEG across two SVG renders. The
comparison includes static versus dynamic loading and differences in
library scope.

Both builds use bounded chapter prefetch, incremental painting and
deferred cover rendering. First prose can appear while the shelf
thumbnail and sidebar are still rendering. Measure the finished artwork
separately. For full-size Kitty transfers, the reader can reuse a fully
decoded, unscaled RGB(A) PNG that has no ancillary chunks. A one-entry
cache holds up to 2 MiB of encoded artwork for reopening an illustration
without decoding it again. It is released on chapter changes.

## Build and run

From the repository root on x86-64 Linux, use GCC, GNU Make
and GNU binutils. The static build needs no system library development packages.

```sh
make -j2 -C assembly/abookreader static
assembly/abookreader/bin/full --preview 124x37 --sample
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
    assembly/abookreader/bin/full --sample
```

Press Space to turn a page, `/` to search, `l` for the shelf, `?` for help
and `q` to quit. In a compatible Kitty or Ghostty terminal, use `v` for
the cover and `i` for the first visible illustration. Press `]` for the next
chapter. The build copies the shared EPUB into `assets/` next to `bin/`.
Both links retain the original CLI name and `aebookreader` XDG data and cache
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

## Optional library probe

With Python 3.11 or newer and Pillow installed, run
`make -C assembly/abookreader observe` from the repository root.
The [observed calls](../OBSERVED.md) include reproduction instructions
and scope. This target relinks the static reader separately from timing.
