"""Import a folder through the UI. Require every book in the exported reading state."""
from pathlib import Path
import json
import select

from corpus import CROSS, JUNGLE, MOBY, PETER
from driver import EPUB, OPEN, interactive, now, profile, read, require


def exercise(command, raw, directory):
    expected = {str(p) for p in [EPUB, PETER, JUNGLE, MOBY, *EPUB.parent.glob('library/*.txt')]}
    with profile() as env:
        path = Path(env['XDG_DATA_HOME']) / directory / 'progress.json'
        def registered():
            try:
                return set(json.loads(path.read_bytes()))
            except (FileNotFoundError, json.JSONDecodeError):
                return set()

        def wait_for_import(master, start):
            # Some readers scan in the event loop after acknowledging the watch.
            # Drain redraws so no reader blocks on terminal backpressure.
            while registered() != expected:
                require(now() - start < 60_000_000_000,
                        f'watch recorded {len(registered())} of {len(expected)} books')
                if select.select([master], [], [], 0.02)[0]:
                    require(read(master), 'reader exited during scan')
            return (now() - start) / 1e6

        first = {}
        interactive(command, env, raw, [OPEN, ('folder', b'o', EPUB.name.encode()),
                    ('watch', b'w', b'Watching')], {}, first, book=EPUB, after_watch=wait_for_import)
        require(registered() == expected, 'import did not persist')
        search = {}
        interactive(command, env, raw, [OPEN, ('library', b'l', b'All books'),
                    ('close', b'\x1b', b'The Mole had been working'), *CROSS[1:]], {}, search, book=EPUB)
        require(registered() == expected, 'lost books after restart')
        require(json.loads(path.read_bytes())[str(MOBY)] > 90, 'jump position lost')
        return dict(books=len(expected), import_ms=first['import_ms'], shelf_ms=search['library_ms'],
                    result_ms=search['find_elsewhere_ms'], jump_ms=search['jump_ms'])
