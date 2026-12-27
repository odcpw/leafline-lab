"""Synthetic qualification fixtures, never mounted in application runs."""
import io
import json
import os
from pathlib import Path
import sys
import sysconfig
import termios
import tty
import unittest

if __name__ == '__main__':
    if Path(__file__) != Path('/checks/selftest.py') or Path.cwd().parent != Path('/tmp/.work'):
        sys.exit('Use qualify.py --self-test')
    sys.path.insert(0, '/checks')
    sys.path.append(sysconfig.get_path('purelib'))

import driver as d
import worker as w
from PIL import Image


def picture(color='#365da8', size=w.SIZE):
    out = io.BytesIO()
    Image.new('RGB', size, color).save(out, format='PNG')
    return out.getvalue()


def fixture(raw, args):
    """Exercise the wire driver and re-open checks without reading a book."""
    home = Path(os.environ['HOME'])
    assert Path.cwd() == home and os.environ['PATH'] == '/nonexistent'
    assert 'DISPLAY' not in os.environ and 'WAYLAND_DISPLAY' not in os.environ
    assert args[-1] == str(d.EPUB)
    prefix = 'reabookreader' if raw else 'febookreader'
    thumb = Path(os.environ['XDG_CACHE_HOME']) / prefix / 'shelf/test.png'
    thumb.parent.mkdir(parents=True, exist_ok=True)
    thumb.write_bytes(picture())
    if args[0] == '--inspect':
        print(json.dumps(dict(w.EXPECTED, cover_path=str(thumb))))
        return
    directory = Path(os.environ['XDG_DATA_HOME']) / prefix
    directory.mkdir(exist_ok=True)
    library = directory / ('test.state' if raw else 'library.db')
    if not raw:
        (directory / 'library.db-fsqlite-ns-gate').touch(mode=0o600)
    state = json.loads(library.read_text()) if library.exists() else dict(two=False, marked=False, note='')
    assert os.get_terminal_size(0) == (int(os.environ['COLUMNS']), int(os.environ['LINES'])) == (124, 37)
    original = termios.tcgetattr(0)
    assert bool(original[3] & termios.ICANON) != raw
    if not raw:
        tty.setraw(0)
    os.write(1, b'\x1b[?1049h\x1b[?25l\x1bP+q524742\x1b\\\x1b[?2026$p')
    replies = b'\x1bP0+r524742\x1b\\\x1b[?2026;0$y'
    data = b''
    while len(data) < len(replies):
        data += os.read(0, 128)
    assert data == replies
    os.write(1, d.ROAD if state['two'] else b'The Mole had \x1b[0mbeen working')
    while True:
        key = os.read(0, 256)
        if key == b'\x11':
            break
        if key in (b'[', b']', b'\r'):
            state['two'] = key == b']'
        if key == b'b':
            state['marked'] = not state['marked']
        if key == b'\x1b[200~By the river\x1b[201~\r':
            state['note'] = 'By the river'
            answer = b'Note saved'
        else:
            answer = {b' ': d.PAGE, b'/': b'Find in book', d.PASTE: b'sixpence ' * 6 + b'cash down',
                      b']': d.ROAD, b'[': d.MOLE, b'\r': b'Sixpence', b'a': b'Edit note',
                      b'H': state['note'].encode(),
                      b'b': b'Bookmark saved' if state['marked'] else b'Bookmark removed'}[key]
        os.write(1, answer)
    library.write_text(json.dumps(state))
    (directory / 'progress.json').write_text(json.dumps({str(d.EPUB): 8 if state['two'] else 0}))
    os.write(1, b'\x1b[?25h\x1b[?1049l')
    if not raw:
        termios.tcsetattr(0, termios.TCSANOW, original)


class Checks(unittest.TestCase):
    def test_wire_and_state(self):
        for label, kind in [('rust', 'canonical'), ('rattle', 'raw')]:
            with self.subTest(kind=kind):
                command = [sys.executable, '-IBS', __file__, kind]
                record, _ = w.trial(label, command, w.decode(picture(), w.SIZE), run_large=False)
                self.assertTrue(w.eligible({label: record}), record['errors'])
                self.assertEqual(record['checks']['resume']['state']['percent'], 8)

    def test_negative_controls(self):
        with self.assertRaises(ValueError):
            d.validate('opening', d.MOLE, d.MOLE + d.PAGE)
        with self.assertRaises(ValueError):
            d.validate('find', d.MATCH, d.MATCH)
        with self.assertRaises(ValueError):
            d.validate('find', d.MATCH, b'sixpence ' * 6 + b'\x1b]0;cash down\x07')
        ref = w.decode(picture(), w.SIZE)
        self.assertFalse(w.thumbnail(picture('#ffffff'), ref)['accepted'])
        with self.assertRaises(ValueError):
            w.thumbnail(picture(size=(3, 3)), ref)
        with self.assertRaises(ValueError):
            w.thumbnail(picture()[:-1], ref)
        with d.profile() as env:
            payload = json.dumps(dict(w.EXPECTED, cover_path='/tmp/not-in-profile.png'))
            with self.assertRaises(ValueError):
                w.metadata(payload, env)
            root = Path(env['XDG_CACHE_HOME'])
            (root / 'link').symlink_to('/checks/driver.py')
            with self.assertRaises(ValueError):
                w.private_file(root, root / 'link')

    def test_lock_is_not_a_library(self):
        with d.profile() as env:
            folder = Path(env['XDG_DATA_HOME']) / 'febookreader'
            folder.mkdir()
            (folder / 'progress.json').write_text(json.dumps({str(d.EPUB): 0}))
            (folder / 'library.db-fsqlite-ns-gate').touch(mode=0o600)
            with self.assertRaisesRegex(ValueError, 'missing private library'):
                w.state(env, 'rust')
            (folder / 'library.db').touch(mode=0o600)
            with self.assertRaisesRegex(ValueError, 'invalid private file'):
                w.state(env, 'rust')

    def test_variant_and_order(self):
        a, b = ({'gates': {'fresh': True}, 'errors': {}, 'checks': {'sample': k}} for k in (1, 2))
        self.assertFalse(w.eligible({'scalar': a, 'rattlesuite': b}))
        self.assertTrue(w.eligible({'scalar': a, 'rattlesuite': a}))
        names = list(w.NAMES)
        schedule = [w.order(names, i) for i in range(2 * len(names))]
        for column in zip(*schedule):
            self.assertCountEqual(column, names * 2)

    def test_proc_rollup(self):
        fields = {}
        d.memory(os.getpid(), 'idle', fields)
        self.assertGreaterEqual(fields['observed_peak_kib'], fields['idle_rss_kib'])
        self.assertGreater(fields['idle_pss_kib'], 0)


def run():
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(Checks)
    return int(not unittest.TextTestRunner(verbosity=2).run(suite).wasSuccessful())


if __name__ == '__main__':
    fixture(sys.argv[1] == 'raw', sys.argv[2:])
