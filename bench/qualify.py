"""Offline, opt-in qualification of Linux x86-64 reader executables. JSON on stdout."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import resource
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
if __name__ == '__main__':
    sys.path.insert(0, str(ROOT))
from builds import READERS

NAMES = tuple(READERS)
BOOK = 'the-wind-in-the-willows.epub'
BOOK_HASH = '6def0cad37d1437ed38423957b51f0c513ca98b564454b17057c6d815186671a'
REFERENCE_HASH = '2a1342559f01ac102caee091bc44c1e2775290404cc71cc7c0ed4886f6207db1'


def digest(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def inputs(args, parser):
    files = {}
    if args.book:
        book = args.book.resolve(strict=True)
        if (book.name != BOOK or not book.is_file() or book.stat().st_size != 845785
                or digest(book) != BOOK_HASH):
            parser.error('expected the unmodified bundled ' + BOOK)
        ref = args.reference or ROOT.parent / 'assets/covers.png'
        ref = ref.resolve(strict=True)
        if ref.name != 'covers.png' or not ref.is_file() or digest(ref) != REFERENCE_HASH:
            parser.error('expected assets/covers.png')
        files[f'/books/{BOOK}'] = book
        files['/reference.png'] = ref
        from pictures import BOOKS
        from large import NAME, SHA256
        text = book.with_name(NAME)
        if digest(text) != SHA256:
            parser.error(f'unexpected {NAME}')
        files[f'/books/{NAME}'] = text
        for label, (checksum, _) in BOOKS.items():
            illustrated = book.with_name(label + '.epub')
            if digest(illustrated) != checksum:
                parser.error(f'unexpected {illustrated.name}')
            files[f'/books/{illustrated.name}'] = illustrated
        if args.library:
            directory = book.parent / 'library'
            catalogue = json.loads((directory / 'editions.json').read_bytes())
            if len(catalogue) != 96:
                parser.error('expected 96 companion titles')
            for name, meta in catalogue.items():
                if Path(name).name != name or not name.endswith('.txt') or digest(directory/name) != meta['sha256']:
                    parser.error(f'unexpected companion title {name}')
                files[f'/books/library/{name}'] = directory / name
    elif args.reference or not args.self_test:
        parser.error('--book is required')
    apps = {}
    for name in NAMES:
        binary = getattr(args, name)
        if binary is None:
            continue
        if args.self_test:
            parser.error('--self-test never accepts reader executables')
        binary = binary.resolve(strict=True)
        if not binary.is_file() or not os.access(binary, os.X_OK):
            parser.error(f'{name}: need an executable file')
        with binary.open('rb') as f:
            header = f.read(20)
        if not header.startswith(b'\x7fELF\x02\x01') or header[18:] != b'\x3e\0':
            parser.error(f'{name}: need an x86-64 ELF, not a launcher or shell wrapper')
        apps[name] = digest(binary)
        files['/bundle/bin/' + name] = binary
    if not apps and not args.self_test:
        parser.error('supply at least one explicit reader executable')
    if args.rounds and len(apps) < 2:
        parser.error('timed comparisons require two or more readers')
    return files, apps


def main():
    os.umask(0o077)
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--book', type=Path, help='path to assets/' + BOOK)
    p.add_argument('--reference', type=Path, help='pinned assets/covers.png '
                   '(default: from this repository)')
    for name in NAMES:
        p.add_argument('--' + name, dest=name, type=Path, metavar='ELF')
    p.add_argument('--rounds', type=int, default=0,
                   help='optional paired trials after gates pass; default qualification only')
    p.add_argument('--self-test', action='store_true', help='synthetic tests only, no readers')
    p.add_argument('--extended', action='store_true', help='add multi-book compatibility checks')
    p.add_argument('--library', action='store_true', help='import and search 100 books')
    p.add_argument('--block', choices=['forward', 'reverse'])
    args = p.parse_args()
    if not 0 <= args.rounds <= 100:
        p.error('--rounds must be 0..100')
    if os.geteuid() == 0:
        p.error('refusing elevated execution')
    from isolate import guard
    guard()  # Inherited by bwrap, Python worker and all its children. No fallback.
    try:
        files, apps = inputs(args, p)
    except OSError as e:
        p.error(str(e))
    if args.block:
        if args.rounds != len(apps) or len(apps) < 3:
            p.error('a single block needs at least three readers and exactly one round per reader')
    elif args.rounds and args.rounds % (2 * len(apps)):
        p.error('use a multiple of twice the number of readers for balanced order')
    if len(set(apps.values())) != len(apps):
        print(json.dumps({'eligible': False, 'error': 'byte-identical reader executables',
                          'sha256': apps}, indent=2))
        return 1
    for name in ['qualify.py', 'builds.py', 'isolate.py', 'worker.py', 'driver.py', 'corpus.py', 'library.py', 'large.py', 'pictures.py'] + (
            ['selftest.py'] if args.self_test else []):
        files['/checks/' + name] = ROOT / name
    cmd = ['/usr/bin/bwrap', '--unshare-user', '--unshare-pid', '--unshare-ipc',
           '--unshare-uts', '--die-with-parent', '--new-session',
           '--ro-bind', '/usr', '/usr', '--symlink', 'usr/lib', '/lib',
           '--symlink', 'usr/lib', '/lib64', '--symlink', 'usr/bin', '/bin',
           '--proc', '/proc', '--dev', '/dev', '--tmpfs', '/tmp',
           '--perms', '0700', '--dir', '/tmp/.work']
    for dest, src in files.items():
        cmd.extend(['--ro-bind', str(src), dest])
    cmd.extend(['--chdir', '/tmp/.work', '/usr/bin/python3', '-IBS', '/checks/worker.py',
                json.dumps(apps), str(args.rounds), str(int(args.extended)), args.block or 'full', str(int(args.library))])
    env = dict(HOME='/tmp/.work', TMPDIR='/tmp/.work', LC_ALL='C.UTF-8', TZ='UTC', PATH='/usr/bin')
    return subprocess.run(cmd, stdin=subprocess.DEVNULL, env=env).returncode


if __name__ == '__main__':
    sys.exit(main())
