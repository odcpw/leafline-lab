#!/usr/bin/env python3
"""Linux PTY integration test. Run: python3 tests/terminal.py [path/to/aebookreader]"""

import argparse
import errno
import fcntl
import json
from db import library
import os
from pathlib import Path
import pty
import re
import select
import struct
import subprocess
import tempfile
import termios
import time


ROOT = Path(__file__).resolve().parents[1]
SAMPLE = ROOT / "assets/the-wind-in-the-willows.epub"
CSI = re.compile(rb"\x1b\[[0-?]*[ -/]*[@-~]")
PARTIAL_CSI = re.compile(rb"\x1b(?:\[[0-?]*[ -/]*)?\Z")
TIMEOUT = 12


def controlling_tty():
    # The kernel sends SIGWINCH to the foreground group on this PTY only.
    os.setsid()
    fcntl.ioctl(0, termios.TIOCSCTTY, 0)


def resize(fd, rows, cols):
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))


def receive(fd, expected=None, respond=False):
    """Wait for newly painted text, or for the slave to close after quit."""
    deadline = time.monotonic() + TIMEOUT
    data = bytearray()
    marker = expected.encode() if expected is not None else None
    pending = visible = b""
    # Optional benchmark fixture: a 256-color terminal without RGB or
    # synchronized-output support. Answer each complete query exactly once.
    replies = {
        b"\x1bP+q524742\x1b\\": b"\x1bP0+r524742\x1b\\",
        b"\x1b[?2026$p": b"\x1b[?2026;0$y",
    } if respond else {}
    while len(data) < 12_000_000:
        remaining = deadline - time.monotonic()
        if remaining <= 0 or not select.select([fd], [], [], remaining)[0]:
            raise TimeoutError(f"waiting for {expected or 'exit'!r}; output: {data[-512:]!r}")
        try:
            chunk = os.read(fd, 65536)
        except OSError as exc:
            if exc.errno != errno.EIO:  # Linux PTY EOF
                raise
            chunk = b""
        if not chunk:
            if expected is None:
                return data
            raise AssertionError(f"reader exited before {expected!r}; output: {data[-512:]!r}")
        data.extend(chunk)
        for query in list(replies):
            if query in data:
                os.write(fd, replies.pop(query))
        if marker is not None:
            # A full-size cover can span thousands of reads. Scan the new
            # bytes once, carrying a partial CSI and any split marker.
            fragment = pending + chunk
            tail = PARTIAL_CSI.search(fragment)
            end = tail.start() if tail else len(fragment)
            pending = fragment[end:]
            visible += CSI.sub(b"", fragment[:end])
            if marker in visible:
                return data
            visible = visible[-len(marker):]
    raise AssertionError(f"excessive output while waiting for {expected!r}")


def run(exe, cwd, env, args, steps, status=0, size=(22, 80), respond=False):
    """Synchronize each input on a distinct visible change, never on a sleep."""
    master, slave = pty.openpty()
    try:
        try:
            resize(slave, *size)
            original = termios.tcgetattr(slave)
            proc = subprocess.Popen(
                [exe, *args], cwd=cwd, env=env, preexec_fn=controlling_tty,
                stdin=slave, stdout=slave, stderr=slave,
            )
        finally:
            os.close(slave)
        try:
            stream = bytearray()
            for action, expected in steps:
                if isinstance(action, tuple):
                    resize(master, *action)
                elif action:
                    os.write(master, action.encode())
                stream.extend(receive(master, expected, respond))
            os.write(master, b"q")
            final = receive(master)
            code = proc.wait(timeout=TIMEOUT)
            assert code == status, f"exit {code}, expected {status}: {final[-512:]!r}"
            assert b"\x1b[?1049l" in final and b"\x1b[?25h" in final, "terminal not restored"
            assert termios.tcgetattr(master) == original, "reader left the tty in raw mode"
            return stream + final
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait(timeout=TIMEOUT)
    finally:
        os.close(master)


def exercise(exe, root):
    # Whitelist instead of inheriting terminal, desktop, and user configuration.
    env = {"PATH": str(root), "TERM": "xterm-256color", "LANG": "C.UTF-8"}
    for key in ("HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME",
                "XDG_CONFIG_HOME", "XDG_RUNTIME_DIR", "TMPDIR"):
        directory = root / key.lower()
        directory.mkdir(mode=0o700)
        env[key] = str(directory)
    shelf = Path(env["XDG_DATA_HOME"]) / "aebookreader/library.db"
    note = "Café by the hedge"
    run(exe, root, env, [SAMPLE], [
        (None, "The Mole had been working"),
        (" ", "whitewashing"),
        ("]", "Open Road"),
        ((26, 104), "CONTENTS"),  # wide layout adds a sidebar
        ("/", "Find in book"),
        ("sixpence", "matches"),
        ("\r", "1/5   sixpence"),
        ("b", "Bookmark saved"),
        ("a", "Empty note"),
        (note + "\r", "Note saved"),
        ("\x14", "Parchment"),  # Ctrl+T
    ])
    state = library(shelf)
    assert state["palette"] == 1, state
    book, = state["books"]
    assert Path(book["path"]) == SAMPLE.resolve(), book
    # First match is in the third paragraph of Chapter I, after two front pages.
    prefix = "“Hold up!” said an elderly rabbit at the gap. “"
    anchor = {"chapter": 2, "block": 2, "offset": len(prefix.encode())}
    assert book["at"] == anchor, book
    assert sorted(m["note"] for m in book["marks"]) == ["", note], book
    assert all(m["at"] == anchor for m in book["marks"]), book

    # No argument, original terminal width: restore the match rather than page 1.
    text = root / "A book with spaces.txt"
    text.write_text("Title: Test voyage\nAuthor: Ida Hart\n\nA violet lighthouse.", encoding="utf-8")
    run(exe, root, env, [], [
        (None, "Sixpence"),
        ("H", note),
        ("\x0c", "Open path"),  # Ctrl+L, then a bracketed paste
        (f"\x1b[200~{text.name}\x1b[201~\r", "violet lighthouse"),
    ])
    state = library(shelf)
    current, previous = state["books"]
    assert current["path"] == str(text) and current["title"] == "Test voyage", current
    assert previous["at"] == anchor and previous["marks"] == book["marks"], previous
    assert state["palette"] == 1, state

    # A synthetic Ghostty environment lets us check the wire protocol, not the
    # actual pixel rendering. The active text is at zero-based column 4, row 8.
    graphics = dict(env, TERM="xterm-ghostty", TERM_PROGRAM="ghostty", COLORTERM="truecolor",
                    XDG_DATA_HOME=str(root / "graphics"))
    wire = run(exe, root, graphics, ["--sample"], [
        (None, "The Mole had been working"),
        ("\x1b[<0;10;9M\x1b[<32;16;9M\x1b[<0;16;9m", "Selected"),
        ("y", "terminal clipboard"),
        ("h", "Highlight saved"),
        ((37, 124), "CONTENTS"),
        ("v", "Esc"),
        ("x", "The Mole"),
        ("[[", "Titlepage"), ("i", "Illustration"),
        ("x", "Titlepage"),
    ])
    assert b"\x1b]52;c;TW9sZSBoYWQ=" in wire, "expected OSC 52 copy of 'Mole had'"
    ids = [int(x) for x in re.findall(rb"\x1b_Ga=t,f=100,t=d,i=(\d+),", wire)]
    assert ids[:2] == [0x123456, 0x123457] and ids[3] == 0x123457, ids
    # Switching to an image preview removes the inline placement, then restores it.
    assert 0x140000 <= ids[2] < 0x150000 and ids[4:] == [ids[2]], ids
    assert b"\x1b_Ga=p,U=1" in wire and "\U0010eeee".encode() in wire
    for image_id in set(ids):
        assert f"\x1b_Ga=d,d=I,i={image_id},".encode() in wire
    annotations = library(root / "graphics/aebookreader/library.db")
    mark, = annotations["books"][0]["marks"]
    assert mark["label"] == "Mole had" and mark["at"]["offset"] == 4 and mark["end"] == 12

    # A failed load must not turn into an empty, newly written shelf on quit.
    damaged = b'{"version":1,"books":['
    shelf.write_bytes(damaged)
    run(exe, root, env, [text], [(None, "Saving disabled")], status=1)
    assert shelf.read_bytes() == damaged, "damaged library was overwritten"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", nargs="?", type=Path, default=ROOT / "bin/full")
    binary = parser.parse_args().binary.resolve()
    with tempfile.TemporaryDirectory(prefix="aebookreader-pty-") as directory:
        exercise(binary, Path(directory).resolve())
    print("PTY: navigation, resize, search, marks, notes, palette, resume, text, highlights, graphics and shelf protection passed")
