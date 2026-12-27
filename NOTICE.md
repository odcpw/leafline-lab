# Source notices

Leafline Lab packages the author's local Leafline readers and comparison tools. The Rust reader is based on [febookreader](https://github.com/odcpw/febookreader) with local changes. The assembly and Rattle readers retain their historical names in parts of the CLI, data paths and source. The assembly library subset comes from ASuite's optimized reader tree. This publication grants no new license to the original application sources.

See [Book sources and terms](assets/BOOK-LICENSE.md) for the Standard Ebooks and Project Gutenberg editions. Each complete file includes its original notices.

* [ASuite data sources](assembly/asuite/README.md) include the corresponding Unicode and utf8proc notices.
* [RSuite's Unicode tables](rust/rsuite/src/text.rs) include the regex-syntax and Unicode notices. [Rattle's layout tables](rattle/rattlesuite/src/flow/unicode_data.rs) include the Unicode License.
* [Blood SDK notice](blood/bebookreader/BLOOD-LICENSE). The SDK and locked packages are obtained separately.
* Rust dependencies are resolved by Cargo. Several projects by Jeffrey Emanuel have additional license terms including an OpenAI/Anthropic rider. See [FrankenTUI](https://github.com/Dicklesworthstone/frankentui/blob/main/LICENSE), [FrankenSQLite](https://github.com/Dicklesworthstone/frankensqlite/blob/main/LICENSE), [FrankenSearch](https://github.com/Dicklesworthstone/frankensearch/blob/main/LICENSE), [FrankenManim](https://github.com/Dicklesworthstone/franken_manim/blob/f2e7747ebc2a614697e3713390ece714f5632c2c/LICENSE) and [FrankenNumPy](https://github.com/Dicklesworthstone/franken_numpy/tree/6492ff310c45ad72abf27e4394f68b9059770193). Check the pinned dependencies' terms before use or redistribution.
* The [pinned Rattle toolchain](https://github.com/anthropics/rattle/tree/3237c1496bb7566637d2bacf51c67d8c984d4e56), its standard library and DEFLATE implementation are separate build inputs.
