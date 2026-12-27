# rsuite-shelf

This Rust crate stores a typed Leafline catalog without SQL or external dependencies. The `rsuite` feature in `febookreader` enables it through `shelf`. The reader keeps its existing book identifiers, relocation rules, chapter mapping, metadata and `progress.json` exporter. Run the full custom build through `./leafline read rsuite` to keep its profile separate from the original.

`Shelf::open` takes a directory, acquires a nonblocking exclusive lock on it and reads `library.rsu`. It never opens, imports or rewrites `library.db`. The Linux implementation uses `/proc/self/fd` to keep updates relative to the locked directory. Use a local filesystem supporting advisory locks and directory sync. A second copy using the same profile fails to open while the first holds the lock.

Each transaction copies the current catalog, applies changes, validates the encoded size, syncs a private temporary file, renames it over the snapshot and syncs the directory. Failure before rename leaves the previous snapshot in place. A directory sync failure after rename reports an error even though the new snapshot is visible. The JSON export is a separate atomic replacement. This approach rewrites the entire catalog on each change, so large shelves cost more to save.

The versioned binary format stores stable book keys, metadata, positions, timestamps, status flags, bookmarks, annotations, watched folders and numeric preferences. It accepts at most 32 MiB, 65,536 books, 262,144 combined bookmarks and notes, 4,096 folders, 1,024 preferences and 1 MiB per text field. Invalid versions, corrupted checksums and malformed snapshots fail closed. The checksum detects accidental corruption and provides no authentication.
