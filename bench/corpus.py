"""Different inputs from the timed book. Constructed inside the test sandbox."""
import zipfile
import subprocess


def fixtures(root):
    plain = root / 'Jane Austen - Persuasion.txt'
    plain.write_text('\n\n'.join(f'Station {i:02}: the old railway.' for i in range(80)),
                     encoding='utf-8')
    weak = root / 'pg123.epub'
    make_book(weak)
    yield plain, ('Persuasion', 'Jane Austen'), False
    yield weak, ('A Winter Voyage', 'Lou Grey'), True
    for method in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED):
        path = root / f'harbour {method}.epub'
        with zipfile.ZipFile(path, 'w', compression=method) as z:
            z.writestr('mimetype', 'application/epub+zip', compress_type=zipfile.ZIP_STORED)
            z.writestr('META-INF/container.xml', '''<container><rootfiles>
                <rootfile full-path="OPS/text.opf" media-type="application/oebps-package+xml"/>
                </rootfiles></container>''')
            z.writestr('OPS/text.opf', '''<package xmlns:dc="http://purl.org/dc/elements/1.1/" version="2.0">
                <metadata><dc:title>Rivers &amp; Roads</dc:title><dc:creator>Zoë Kay</dc:creator>
                <dc:description>One trip.</dc:description></metadata><manifest>
                <item id="c" href="Text/ch%201.xhtml" media-type="application/xhtml+xml"/>
                <item id="d" href="Text/next.xhtml" media-type="application/xhtml+xml"/>
                </manifest><spine><itemref idref="c"/><itemref idref="d"/></spine></package>''')
            z.writestr('OPS/Text/ch 1.xhtml', '<html><body><p>Quiet water by the pier.</p><p>Amberquay lightship.</p><p>Another buoy.</p></body></html>')
            z.writestr('OPS/Text/next.xhtml', '<html><body><p>Second harbour.</p></body></html>')
        yield path, ('Rivers & Roads', 'Zoë Kay'), False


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


# Each key has to produce the corresponding visible output in this process.
TEXT = [('text', b'', b'Station 00'), ('page_save', b' b', b'Bookmark saved'), ('highlight', b'h', b'Highlight'),
        ('view', b'H', b'Station 14')]
REOPEN = [('restored', b'', b'Station 14'), ('unmark', b'b', b'Bookmark removed')]
CHAPTERS = [('river', b'', b'Quiet water by the pier.'), ('forward', b']', b'Second harbour.'),
            ('back', b'[', b'Quiet water by the pier.')]
PANELS = [('opening', b'', b'The Mole had been working'), ('focus', b'f', b'Leave focus'),
          ('normal', b'f', b'CONTENTS'), ('theme', b'\x14', b'Parchment'),
          ('settings', b',', b'Paragraph gap')]
SHELF = [('opening', b'', b'The Mole had been working'), ('shelf', b'l', b'All books'),
         ('continue', b'\t', b'Continue'), ('recent', b'\t', b'Recently added'),
         ('unread', b'\t', b'Unread'), ('finished', b'\t', b'Finished'), ('all', b'\t', b'All books')]


CROSS = [('opening', b'', b'The Mole had been working'), ('all_books', b's', b'Search all books'),
         ('find_elsewhere', b'\x1b[200~amberquay\x1b[201~', b'lightship'),
         ('jump', b'\r', b'Another buoy.')]


def exercise(command, raw, directory):
    from pathlib import Path
    from driver import EPUB, profile, interactive, inspect, require
    from worker import private_file, decode, unique
    import json
    results = {}
    errors = {}

    def interact(name, env, book, steps):
        case = {}
        try:
            interactive(command, env, raw, steps, case, {}, book=book)
            results[name] = list(case['stages'])
        except Exception as exc:
            errors[name] = str(exc)

    with profile() as env:
        root = Path(env['HOME'])
        for path, expected, cover in fixtures(root):
            try:
                obj = json.loads(inspect(command, env, {}, path), object_pairs_hook=unique)
                fields = obj['title'], obj['author']
                require(fields == expected, f'expected {expected}, got {fields}')
                require(bool(obj['cover_path']) == cover, 'unexpected cover presence')
                if cover:
                    decode(private_file(Path(env['XDG_CACHE_HOME']), Path(obj['cover_path'])), (170, 255))
                if path.name.startswith('harbour'):
                    require(obj['description'] == 'One trip.', 'description mismatch')
                results[path.name] = [*fields, obj['description'], cover]
            except Exception as exc:
                errors[path.name] = str(exc)
        for name, content in [('broken.epub', b'incomplete ZIP'), ('invalid.txt', b'\xffbad'),
                              ('too-big.txt', None)]:
            try:
                bad = root / name
                with bad.open('wb') as f:
                    if content is None:
                        f.truncate((8 << 20) + 1)
                    else:
                        f.write(content)
                result = subprocess.run([*command, '--inspect', bad], env=env, cwd=root,
                                        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                        stderr=subprocess.DEVNULL, timeout=10)
                require(result.returncode > 0 and not result.stdout, 'expected clean rejection')
                require(not any(Path(env['XDG_DATA_HOME']).iterdir()), 'unexpected library change')
                results[name] = 'rejected'
            except Exception as exc:
                errors[name] = str(exc)
        plain = root / 'Jane Austen - Persuasion.txt'
        interact('txt', env, plain, TEXT)
        if 'txt' not in errors:
            interact('reopen_txt', env, None, REOPEN)
            try:
                base = Path(env['XDG_DATA_HOME'])
                progress = json.loads(private_file(base, base / directory / 'progress.json'))
                results['txt_percent'] = progress[str(plain)]
                require(0 < results['txt_percent'] < 100, 'missing saved progress')
            except Exception as exc:
                errors['txt_percent'] = str(exc)
        for path in sorted(root.glob('harbour*.epub')):
            interact('read_' + path.name, env, path, CHAPTERS)
        interact('weak_metadata', env, root / 'pg123.epub', [('text', b'', 'Café au lait'.encode())])
        interact('settings', env, EPUB, PANELS)
        interact('shelf', env, EPUB, SHELF)
        interact('across_books', env, EPUB, CROSS)
    return results, errors
