# ASuite calls observed in the assembly reader

Use GNU binutils, Python 3.11 or newer, Pillow and the [static build
requirements](abookreader/#build-and-run). From the repository root, run

```sh
make -j2 -C assembly/abookreader observe
sed -n '/^[0-9].*distinct entry points/,$p' assembly/OBSERVED.md | diff -u - assembly/abookreader/build/observed.md
```

The [probe](abookreader/tests/observe.py) reads the normal static link map,
finds functions in selected archive members and relinks those same objects
with GNU ld wrappers. A wrapper marks one byte before jumping to the
original function. Each process reports its marks on exit. The generated
`build/symbols.txt` lists the archive and symbol for each observed entry.

Seven fresh-profile runs inspect all four books, navigate and search
*The Wind in the Willows* and add a bookmark and note, then turn pages
and open a large illustration in *Peter Rabbit* and *The Jungle Book*
through a private Kitty-protocol PTY.

Each symbol counts **once** across those runs. Wrappers observe references
resolved across object files, including calls through function pointers.
They miss local calls, private labels, startup, and the ZIP/Base64 redirect
stubs themselves. The underlying ZIP and Base64 implementations are included.
Zero means no entry observed on these paths. These counts measure neither
branch coverage nor performance. The timed binaries contain no probes.

253 distinct entry points observed in 31 of 38 archives.

| Archive | Distinct entry points observed |
| --- | ---: |
| `libadep-cairo.a` | 9 |
| `libadep-checksum.a` | 5 |
| `libadep-font.a` | 0 |
| `libadep-gcontainers.a` | 25 |
| `libadep-gcore.a` | 33 |
| `libadep-gif.a` | 0 |
| `libadep-gobject.a` | 1 |
| `libadep-gpath.a` | 8 |
| `libadep-gregex.a` | 5 |
| `libadep-gthread.a` | 7 |
| `libadep-gunicode.a` | 7 |
| `libadep-icu.a` | 1 |
| `libadep-jpeg.a` | 4 |
| `libadep-json.a` | 8 |
| `libadep-pcre.a` | 6 |
| `libadep-pixbuf.a` | 6 |
| `libadep-png.a` | 4 |
| `libadep-sqlite.a` | 13 |
| `libadep-sqlread.a` | 1 |
| `libadep-sqlwrite.a` | 1 |
| `libadep-stdalloc.a` | 4 |
| `libadep-stdformat.a` | 3 |
| `libadep-stdpath.a` | 3 |
| `libadep-stdspawn.a` | 0 |
| `libadep-stdstart.a` | 2 |
| `libadep-stdstr.a` | 23 |
| `libadep-stdsys.a` | 32 |
| `libadep-svg.a` | 3 |
| `libadep-svgpath.a` | 1 |
| `libadep-utf8proc.a` | 3 |
| `libadep-vp8output.a` | 0 |
| `libadep-vp8recon.a` | 0 |
| `libadep-webp.a` | 0 |
| `libadep-webplossless.a` | 0 |
| `libadep-xml.a` | 5 |
| `libadep-xmlops.a` | 4 |
| `libadep-xmlreader.a` | 11 |
| `libasuite.a` | 15 |
