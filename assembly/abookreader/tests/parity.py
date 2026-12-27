#!/usr/bin/env python3
"""Exercise the live bookshelf through a Linux PTY with an isolated library."""

import argparse
import json
from db import library
from pathlib import Path
import shutil
import stat
import sys
import tempfile
import zipfile

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from terminal import CSI, ROOT, run


NOTE = "Count the fishing boats"
COPY_NOTE = "A different reading"


def fixtures(root):
    folder = root / "River shelf"
    nested = folder / "North"
    nested.mkdir(parents=True)
    source = folder / "Coastal Steps.txt"
    # No title field: renaming the file changes its shelf label, not its content.
    source.write_text("\n\n".join(f"Passage {i:02}: Low tide on the river." for i in range(60)),
                      encoding="utf-8")
    companion = nested / "guide.TXT"
    companion.write_text("Title: Beacon Guide\nAuthor: Iris Vale\n\nA bright green lighthouse.",
                         encoding="utf-8")
    epub = folder / "harbour.epub"
    with zipfile.ZipFile(epub, "w") as book:
        book.writestr("mimetype", "application/epub+zip")
        book.writestr("META-INF/container.xml", """<container><rootfiles>
            <rootfile full-path="book.opf" media-type="application/oebps-package+xml"/>
            </rootfiles></container>""")
        book.writestr("book.opf", """<package><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>Otter Harbour</dc:title><dc:creator>Max Cole</dc:creator></metadata>
            <manifest><item id="c" href="c.xhtml" media-type="application/xhtml+xml"/></manifest>
            <spine><itemref idref="c"/></spine></package>""")
        book.writestr("c.xhtml", "<html><body><p>Quiet water by the pier.</p></body></html>")

    outside = root / "Elsewhere"
    outside.mkdir()
    (outside / "offsite.txt").write_text("Not in this library.", encoding="utf-8")
    (folder / "alias.txt").symlink_to(outside / "offsite.txt")
    (folder / "shortcut").symlink_to(outside, target_is_directory=True)
    (folder / ".private.txt").write_text("Secret.", encoding="utf-8")
    (nested / ".private").mkdir()
    (nested / ".private/hidden.txt").write_text("Also secret.", encoding="utf-8")
    (nested / "ignore.pdf").write_text("Unsupported format.", encoding="utf-8")
    return source, companion, epub


def read_shelf(data, paths):
    state = library(data / "library.db")
    entries = {Path(v["path"]): v for v in state["books"]}
    assert len(entries) == len(state["books"]), "duplicate shelf paths"
    assert entries.keys() == paths, (entries.keys(), paths)
    progress = data / "progress.json"
    assert stat.S_IMODE(progress.stat().st_mode) == 0o600, oct(progress.stat().st_mode)
    exported = json.loads(progress.read_bytes())
    expected = {str(path): 100 if v["finished"] else v["percent"]
                for path, v in entries.items() if not v["hidden"]}
    assert exported == expected, (exported, expected)
    return state, entries


def exercise(exe, root):
    commands = root / "bin"
    commands.mkdir(mode=0o700)
    env = {"TERM": "xterm-256color", "LANG": "C.UTF-8", "PATH": str(commands)}
    for name in ("HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME",
                 "XDG_CONFIG_HOME", "XDG_RUNTIME_DIR", "TMPDIR"):
        directory = root / name.lower()
        directory.mkdir(mode=0o700)
        env[name] = str(directory)
    data = Path(env["XDG_DATA_HOME"]) / "aebookreader"

    def reader(args, steps):
        return run(exe, root, env, args, steps, size=(32, 112))

    original, guide, epub = fixtures(root)
    paths = {original, guide, epub}
    wire = reader([original], [
        (None, "Passage 00"),
        (" b", "Bookmark saved"),  # second page, nonzero progress
        ("a", "Empty note"),
        (NOTE + "\r", "Note saved"),
        ("o", "Watch / unwatch"),
        ("w", "Watching"),
        ("\x1b", "Passage"),
        ("l", "Iris Vale"),  # auto-indexed in a subdirectory
        ("v", "Grid"),       # list now active; the toggle offers Grid
        ("i", "Location"),
        ("\x1b", "All books"),
        ("\t", "Continue"),
        ("\t", "Recently added"),
        ("\t", "Unread"),
        ("\t", "Finished"),
        ("\t", "All books"),
        ("/iRiS\r", "bright green lighthouse"),
    ])
    assert str(original).encode() in CSI.sub(b"", wire), "book details missing the path"
    state, books = read_shelf(data, paths)
    assert state["roots"] == [str(original.parent)] and not state["grid"], state
    assert state["books"][0]["path"] == str(guide), "author filter opened the wrong item"
    assert books[epub]["title"] == "Otter Harbour"
    saved = books[original]
    assert 0 < saved["percent"] < 100 and saved["at"]["block"] > 0, saved
    assert sorted(m["note"] for m in saved["marks"]) == ["", NOTE], saved
    assert all(m["at"] == saved["at"] for m in saved["marks"]), saved

    # A simultaneous copy must not steal the original's note or position.
    copy = original.with_name("Independent Copy.txt")
    shutil.copyfile(original, copy)
    paths.add(copy)
    reader([copy], [(None, "Passage 00"), ("a", "Empty note"), (COPY_NOTE + "\r", "Note saved")])
    _, books = read_shelf(data, paths)
    independent = books[copy]
    assert independent["digest"] == saved["digest"] != ""
    assert independent["at"] != saved["at"] and independent["percent"] == 0, independent
    assert [m["note"] for m in independent["marks"]] == [COPY_NOTE], independent

    moved = guide.parent / "Moonlit Orchard.txt"

    def live_move():
        # run() consumes this generator one step at a time. Wait for the startup
        # scan to finish, then rename the file without a rescan key or restart.
        yield None, "indexed"
        original.rename(moved)
        yield None, "Moonlit"

    reader(["--library"], live_move())
    paths.remove(original)
    paths.add(moved)
    _, books = read_shelf(data, paths)
    for field in ("digest", "marks", "at", "percent", "added"):
        assert books[moved][field] == saved[field], (field, books[moved])
        assert books[copy][field] == independent[field], (field, books[copy])

    # Confirm a shelf removal. Its progress disappears from the export, but the
    # saved history survives a watched-folder scan and a later explicit open.
    passage = f"Passage {saved['at']['block']:02}"
    reader([moved], [
        (None, passage), ("l", "All books"),
        ("\x1b[3~", "Remove 1 from shelf"), ("j\r", "files and notes kept"),
    ])
    _, books = read_shelf(data, paths)
    assert books[moved]["hidden"] and books[moved]["marks"] == saved["marks"]
    assert moved.read_bytes() == copy.read_bytes()
    reader(["--library"], [(None, "indexed")])
    _, books = read_shelf(data, paths)
    assert books[moved]["hidden"] and not books[copy]["hidden"]
    reader([moved], [(None, passage), ("H", NOTE)])
    _, books = read_shelf(data, paths)
    assert not books[moved]["hidden"] and books[moved]["marks"] == saved["marks"]
    assert books[copy]["marks"] == independent["marks"]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", nargs="?", type=Path, default=ROOT / "bin/next")
    binary = parser.parse_args().binary.resolve()
    with tempfile.TemporaryDirectory(prefix="be-shelf-", dir="/tmp") as directory:
        exercise(binary, Path(directory).resolve())
    print("PTY: folder discovery, shelf controls, private progress, live move, copies and removal passed")
