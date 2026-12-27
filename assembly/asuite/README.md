# ASuite reader components

This is the production source subset from ASuite's optimized `next` reader
tree. [reader.mk](reader.mk) assembles 37 private dependency archives plus
`libasuite.a` for ZIP, DEFLATE, checksums, Base64 and linker adapters. The
[reader build](../abookreader/Makefile) uses these inputs for both static
executables. The linker maps are in `assembly/abookreader/build/*.debug.map`.

The code implements the specific interfaces used by this application.
Object layouts, ownership, supported codecs, SQL strings and runtime
assumptions are private to these links. Do not use these symbols to replace
system libraries in unrelated applications.

The assembly code retains its original licensing status. This snapshot
grants no additional license to the original code. Data notices follow.

- [Unicode data used for GLib-compatible operations](deps/gunicode/UNICODE-LICENSE.txt)
- [Unicode data used for ICU-compatible operations](deps/icu/UNICODE-LICENSE.txt)
- [utf8proc property tables and Unicode data](deps/utf8proc/LICENSE-data.md)
- [VP8 tables](deps/webp/tables.inc) contain format constants from RFC 6386.

The checked-in tables contain **modified Unicode data** arranged for the
reader. `gunicode` and `icu` use Unicode 17.0 data. `deps/utf8proc/properties.inc`
uses Unicode 18.0 properties from utf8proc 2.12.0, omits private mapping
indices, and deduplicates records and pages. These tables are assembled
directly from source without running generators.
