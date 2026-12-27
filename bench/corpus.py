"""Extended compatibility checks on the same four unmodified editions."""
from pathlib import Path
import json
import subprocess
from driver import EPUB, profile, interactive, inspect, require
from large import NAME, STEPS


PETER = EPUB.with_name('peter-rabbit.epub')
JUNGLE = EPUB.with_name('jungle-book.epub')
MOBY = EPUB.with_name(NAME)
EDITIONS = [(MOBY, ('Moby Dick; Or, The Whale', 'Herman Melville'), False),
            (PETER, ('The Tale of Peter Rabbit', 'Beatrix Potter'), True),
            (JUNGLE, ('The Jungle Book', 'Rudyard Kipling'), True)]
TEXT = [STEPS[0], STEPS[4], STEPS[5], STEPS[6], ('bookmark', b'b', b'Bookmark saved'),
        ('highlight', b'h', b'Highlight'), ('view', b'H', b'Sagittarius')]
REOPEN = [('restored', b'', b'Capricornus'), ('unmark', b'b', b'Bookmark removed')]
PAGES = [('title', b'', b'Beatrix Potter'), ('publisher', b' ', b'FREDERICK WARNE'),
         ('story', b' ', b'Mopsy')]
CHAPTERS = [('title', b'', b'Rudyard Kipling'), ('contents', b']', b'Lukannon'),
            ('forward', b']', b'bushy tail crossed'), ('back', b'[', b'Lukannon')]
PANELS = [('opening', b'', b'The Mole had been working'), ('focus', b'f', b'Leave focus'),
          ('normal', b'f', b'CONTENTS'), ('theme', b'\x14', b'Parchment'),
          ('settings', b',', b'Paragraph gap')]
SHELF = [('opening', b'', b'The Mole had been working'), ('shelf', b'l', b'All books'),
         ('continue', b'\t', b'Continue'), ('recent', b'\t', b'Recently added'),
         ('unread', b'\t', b'Unread'), ('finished', b'\t', b'Finished'), ('all', b'\t', b'All books')]


CROSS = [('opening', b'', b'The Mole had been working'), ('all_books', b's', b'Search all books'),
         ('find_elsewhere', b'\x1b[200~dirgelike\x1b[201~', b'unharming sharks'),
         ('jump', b'\r', b'padlocks on their mouths')]


def exercise(command, raw, directory):
    from worker import private_file, decode, unique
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
        for path, expected, cover in EDITIONS:
            try:
                obj = json.loads(inspect(command, env, {}, path), object_pairs_hook=unique)
                fields = obj['title'], obj['author']
                require(fields == expected, f'expected {expected}, got {fields}')
                require(bool(obj['cover_path']) == cover, 'unexpected cover presence')
                if cover:
                    size = (170, 239) if path == PETER else (170, 260)
                    decode(private_file(Path(env['XDG_CACHE_HOME']), Path(obj['cover_path'])), size)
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
        plain = MOBY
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
        interact('pages', env, PETER, PAGES)
        interact('chapters', env, JUNGLE, CHAPTERS)
        interact('settings', env, EPUB, PANELS)
        interact('shelf', env, EPUB, SHELF)
        interact('across_books', env, EPUB, CROSS)
    return results, errors
