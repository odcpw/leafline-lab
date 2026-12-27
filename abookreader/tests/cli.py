#!/usr/bin/env python3
"""Black-box tests for the noninteractive interfaces; Python 3, stdlib only."""
import json
from pathlib import Path
from subprocess import run
import sys
import tempfile


app = Path(sys.argv[1] if len(sys.argv) > 1 else 'bin/next').resolve()
with tempfile.TemporaryDirectory(prefix='aebookreader-cli-') as tmp:
    home = Path(tmp)
    env = dict(HOME=tmp, XDG_DATA_HOME=tmp+'/data', XDG_CACHE_HOME=tmp+'/cache',
               XDG_STATE_HOME=tmp+'/state', LANG='C.UTF-8', TERM='dumb')

    def reader(*args, ok=True):
        p = run([app, *args], input=b'', capture_output=True, timeout=8, cwd=home, env=env)
        assert p.returncode == (0 if ok else 1), (args, p.returncode, p.stderr)
        assert b'\x1b' not in p.stderr + p.stdout, (args, p.stderr)
        if not ok:
            assert p.stderr and not p.stdout, args
        return p.stdout.decode()

    meta = json.loads(reader('--inspect', '--sample'))
    assert meta['author'] == 'Kenneth Grahame' and meta['title'] == 'The Wind in the Willows'
    assert meta['chapters'] == 16 and meta['contents'][meta['start']] == 'I: The River Bank'
    image = Path(meta['cover_path'])
    assert image.parent == home/'cache/aebookreader/shelf'
    assert image.read_bytes().startswith(b'\x89PNG\r\n\x1a\n')
    screen = reader('--preview', '124x37')
    assert 'The Mole had been working' in screen and 'The River Bank' in screen and 'CONTENTS' in screen
    assert len(screen.splitlines()) == 37
    assert 'CONTENTS' not in reader('--preview', '80x22')
    assert 'LEAFLINE' in reader('--preview', '24x8')
    book = home/'-two words.TXT'
    content = 'Title: 星空\nAuthor: Li\n\nNightfall \x1b[31m čaj.'.encode()
    book.write_bytes(content)
    assert 'Nightfall' in reader('--preview', '64x18', '--', book.name)
    assert json.loads(reader('--inspect', '--', book.name))['title'] == '星空'
    assert book.read_bytes() == content
    (home/'invalid.epub').write_bytes(b'PK\0\0')
    (home/'invalid.txt').write_bytes(b'\xff')
    with (home/'oversized.txt').open('wb') as f:
        f.truncate(8*1024*1024 + 1)
    for path in ['unknown.pdf', 'missing.epub', 'invalid.epub', 'invalid.txt', 'oversized.txt']:
        reader('--inspect', path, ok=False)
    for args in [('--preview', '3x2'), ('--inspect',), ('--sample', 'book.txt'), ('--sample',), ('--unknown',)]:
        reader(*args, ok=False)
    assert 'Usage:' in reader('--help')
    assert 'x86-64 assembly' in reader('--version')
    assert not (home/'data').exists(), 'CLI should not touch the reading library'
print('CLI: sample metadata, artwork, layout, plain text, input limits and failures passed')
