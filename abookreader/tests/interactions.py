#!/usr/bin/env python3
"""App-level cross-book, image and desktop tests. The reader can only find our stubs."""
import json
from db import library
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile
import time
import zipfile

sys.dont_write_bytecode = True
from terminal import ROOT, run


def make_book(path):
    with zipfile.ZipFile(path, 'w') as z:
        z.writestr('mimetype', 'application/epub+zip')
        z.writestr('META-INF/container.xml', '<container><rootfiles><rootfile full-path="book.opf"/></rootfiles></container>')
        z.writestr('book.opf', '''<package><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>pg123</dc:title><dc:creator>Unknown</dc:creator></metadata><manifest>
            <item id="a" href="a.xhtml" media-type="application/xhtml+xml"/>
            <item id="n" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/>
            <item id="b" href="cover.svg" properties="cover-image" media-type="image/svg+xml"/>
            <item id="c" href="plate.svg" media-type="image/svg+xml"/>
            </manifest><spine><itemref idref="a"/></spine></package>''')
        z.writestr('nav.xhtml', '''<html xmlns:epub="http://www.idpf.org/2007/ops"><body>
            <nav epub:type="toc"><a href="a.xhtml#front">Opening</a><a href="a.xhtml#start">Harbour lights</a></nav>
            <nav epub:type="landmarks"><a epub:type="bodymatter" href="a.xhtml#start">Begin</a></nav></body></html>''')
        z.writestr('a.xhtml', '''<html><body><p id="front">Title: A Winter Voyage</p><p>Author: Lou Grey</p>
            <p id="start">Café au lait near the harbour.</p><img alt="Copper beacon" src="plate.svg"/>
            <p>The signal was a <strong>golden</strong> flash.</p></body></html>''')
        for name, w, h in [('cover', 420, 630), ('plate', 340, 112)]:
            z.writestr(name+'.svg', f'''<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}">
                <rect width="{w}" height="{h}" fill="#203852"/><text x="8" y="33" font-size="26" fill="white">Ω {name}</text></svg>''')


def dimensions(path):
    header = path.read_bytes()[:24]
    assert header.startswith(b'\x89PNG\r\n\x1a\n')
    return struct.unpack('>II', header[16:])


def exercise(app, root):
    stubdir = root / 'bin'
    stubdir.mkdir()
    env = dict(PATH=str(stubdir), LANG='C.UTF-8', TERM='xterm-256color', HOME=str(root),
               XDG_DATA_HOME=str(root/'data'), XDG_CACHE_HOME=str(root/'cache'),
               XDG_STATE_HOME=str(root/'state'), XDG_CONFIG_HOME=str(root/'config'))
    # No browser, file manager, viewer, or real clipboard, even on failure.
    for name, body in [('wl-copy', '/bin/cat > "$HOME/copied"'),
                       ('xdg-open', 'printf "%s\\n" "$1" >> "$HOME/opened"'),
                       ('gio', 'test "$1" = open && printf "%s\\n" "$2" >> "$HOME/images"')]:
        tool = stubdir / name
        tool.write_text('#!/bin/sh\n'+body+'\n')
        tool.chmod(0o700)
    pic = root / 'pg123.epub'
    make_book(pic)
    meta = json.loads(subprocess.check_output([app, '--inspect', pic], env=env, cwd=root, timeout=12))
    assert (meta['title'], meta['author']) == ('A Winter Voyage', 'Lou Grey'), meta
    assert dimensions(Path(meta['cover_path'])) == (170, 255)
    run(app, root, env, [pic], [
        (None, 'Café au lait'), ('c', 'Harbour lights'), ('g\x1b[B\r', 'Title: A Winter Voyage'),
        ('\x7fb','Bookmark saved'), ('\x1b[<2;6;9M', 'Copy selection'), ('\x1b', 'au lait'),
        ('dy', 'Copied to clipboard'), ('v', 'Opened in image viewer'), ('T','Parchment'),
        ('i', 'Opened in image viewer'), ('l', 'All books'), ('\x0bshow folder','Show in folder'), ('\ri','Location'),
    ])
    assert (root/'copied').read_text() == 'Café'
    novel = root / 'Night Fire.txt'
    novel.write_text('Night falls over a quiet lake.', encoding='utf-8')
    run(app, root, env, [novel], [
        (None, 'Night falls'), ('s', 'every book'), ('beaconbad\x15golden', 'golden flash'),
        ('\r', '1/1'), ('a', 'Selection'), ('Look for the reef\r', 'Note saved'), ('H', 'Look for the reef'),
        ('\r', 'Annotation 1/1'), ('\x0b', 'Commands'), ('remove highlight\r', 'Highlight removed'),
    ])
    books = library(root/'data/aebookreader/library.db')['books']
    assert len(books) == 2 and books[0]['title'] == 'A Winter Voyage'
    assert len(books[0]['marks']) == 1 and books[0]['marks'][0]['end'] == 0
    # An isolated terminal supporting inline protocol: cover grid + explicit preview + Enter.
    native = dict(env, TERM='xterm-kitty', TERM_PROGRAM='kitty', COLORTERM='truecolor')
    wire = run(app, root, native, [pic], [
        (None, 'golden'), ('l', 'All books'), ('\x1b', 'golden'), ('v', 'Enter  Open in image viewer'),
        ('\r', 'Opened in image viewer'), ('\x1b', 'golden'),
    ], size=(32, 114))
    ids = [int(n) for n in re.findall(rb'\x1b_Ga=t,f=100,t=d,i=(\d+),', wire)]
    assert 0x130000 in ids and 0x123457 in ids, ids
    for _ in range(100):
        if (root/'images').exists() and len((root/'images').read_text().splitlines()) == 3:
            break
        time.sleep(.01)
    assert sorted((root/'opened').read_text().splitlines()) == sorted([str(root),'https://en.wiktionary.org/wiki/Caf%C3%A9'])
    paths = [Path(p) for p in (root/'images').read_text().splitlines()]
    assert all(p.parent == root/'cache/aebookreader/covers' and p.stat().st_mode & 0o777 == 0o600 for p in paths)
    assert sorted(map(dimensions, paths)) == [(340,112), (420,630), (420,630)]


if __name__ == '__main__':
    exe = Path(sys.argv[1] if len(sys.argv) > 1 else ROOT/'bin/next').resolve()
    with tempfile.TemporaryDirectory(prefix='be-actions-') as tmp:
        exercise(exe, Path(tmp))
    print('PTY: weak EPUB metadata, TOC fragments, context menu, clipboard, lookup, reveal, viewer, cover grid and shelf search passed')
