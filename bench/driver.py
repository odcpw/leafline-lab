"""One direct exec per probe. Internal API for the isolated worker only."""
from contextlib import contextmanager
import errno
import fcntl
import hashlib
import os
from pathlib import Path
import re
import select
import signal
import struct
import subprocess
import tempfile
import termios
from time import perf_counter_ns as now
import tty

from qualify import BOOK

# Keep the books separate from the binary-relative sample path. Some readers
# deliberately open the user’s Downloads folder when browsing from a sample.
EPUB = Path('/books') / BOOK
ROWS, COLS = 37, 124
TIMEOUT = 10
MOLE = b'The Mole had been working'
ROAD = b'said the Mole suddenly'
PAGE = b'Onion-sauce'
MATCH = b'cash down'
NOTE = b'By the river'
PASTE = b'\x1b[200~sixpence\x1b[201~'
OPEN = ('opening', b'', MOLE)
FIND = [('open_find', b'/', b'Find in book'), ('find', PASTE, MATCH)]
FRESH = [OPEN]
WARM = [OPEN, ('page', b' ', PAGE), *FIND]
NAV = [OPEN, ('chapter2', b']', ROAD), ('back', b'[', MOLE), ('chapter2_again', b']', ROAD),
       *FIND, ('jump', b'\r', b'Sixpence'), ('forward', b']', ROAD),
       ('bookmark', b'b', b'Bookmark saved'), ('editor', b'a', b'Edit note'),
       ('note', b'\x1b[200~' + NOTE + b'\x1b[201~\r', b'Note saved')]
RESUME = [('reopen', b'', ROAD), ('remove', b'b', b'Bookmark removed'), ('notes', b'H', NOTE)]
CSI = re.compile(rb'\x1b\[[0-?]*[ -/]*[@-~]')
STRINGS = re.compile(rb'\x1b[]P_^].*?(?:\x1b\\|\x07|\Z)', re.S)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


@contextmanager
def profile():
    with tempfile.TemporaryDirectory() as home:
        env = dict(HOME=home, PATH='/nonexistent', TERM='xterm-256color', TZ='UTC',
                   LANG='C.UTF-8', LC_ALL='C.UTF-8', LEAFLINE_REQUIRE_INDEX='1',
                   COLUMNS=str(COLS), LINES=str(ROWS))
        for key in ('TMPDIR', 'XDG_DATA_HOME', 'XDG_CONFIG_HOME', 'XDG_CACHE_HOME',
                    'XDG_RUNTIME_DIR', 'XDG_STATE_HOME', 'XDG_CONFIG_DIRS', 'XDG_DATA_DIRS'):
            path = Path(home) / key
            path.mkdir(mode=0o700)
            env[key] = str(path)
        yield env


def timeout(*_):
    raise TimeoutError('reader did not exit')


def reap(proc, start, metrics):
    previous = signal.signal(signal.SIGALRM, timeout)
    signal.alarm(TIMEOUT)
    try:
        _, status, usage = os.wait4(proc.pid, 0)
        end = now()
        proc.returncode = os.waitstatus_to_exitcode(status)
    finally:
        signal.alarm(0)
        signal.signal(signal.SIGALRM, previous)
    require(proc.returncode == 0, f'exit status {proc.returncode}')
    metrics.update(exit_ms=(end - start) / 1e6, cpu_ms=(usage.ru_utime + usage.ru_stime) * 1e3,
                   wait4_maxrss_kib=usage.ru_maxrss)


def cleanup(proc):
    if proc and proc.poll() is None:
        proc.kill()
        proc.wait(timeout=TIMEOUT)


def stderr_tail(err):
    size = err.tell()
    err.seek(max(0, size - 320))
    data = err.read(320)
    return f'; stderr={data!r}' if data else ''


def inspect(command, env, metrics, book=EPUB):
    args = [*command, '--inspect', book]
    with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        start = now()
        proc = subprocess.Popen(args, cwd=env['HOME'], env=env, stdin=subprocess.DEVNULL,
                                stdout=out, stderr=err)
        try:
            reap(proc, start, metrics)
            require(out.tell() <= 1_000_000, 'excessive inspect JSON')
            require(not any(Path(env['XDG_DATA_HOME']).iterdir()), '--inspect touched library')
            out.seek(0)
            return out.read()
        except Exception as exc:
            raise ValueError(str(exc) + stderr_tail(err)) from exc
        finally:
            cleanup(proc)


def controlling_tty():
    os.setsid()
    fcntl.ioctl(0, termios.TIOCSCTTY, 0)


def read(fd):
    try:
        return os.read(fd, 65536)
    except OSError as exc:
        if exc.errno == errno.EIO:  # Linux PTY EOF
            return b''
        raise


def visible(data):
    # Wire markers, not a terminal emulator. Ignore control strings (including OSC).
    return CSI.sub(b'', STRINGS.sub(b'', data))


def paint(fd, stage, marker, start, ready=None, idle=False, opening=False):
    """Clock each read before parsing; quiet is outside marker intervals."""
    replies = {b'\x1bP+q524742\x1b\\': b'\x1bP0+r524742\x1b\\',
               b'\x1b[?2026$p': b'\x1b[?2026;0$y'} if opening else {}
    data = bytearray()
    hit = seen = last = 0
    deadline = start + TIMEOUT * 10**9
    quiet_ns = 100_000_000 if idle else 10_000_000
    while len(data) < 2_000_000:
        tick = now()
        left = deadline - tick
        if left <= 0:
            waiting = 'exact-size PNG' if hit and not seen and ready else repr(marker)
            raise TimeoutError(f'{stage}: missing {waiting}; last output {data[-200:]!r}')
        if hit:
            if ready and not seen:
                path, size = ready
                try:
                    if path.stat().st_size == size:
                        seen = now()
                except FileNotFoundError:
                    pass
            if ready and not seen:
                left = min(left, 250_000)
            else:
                left = min(left, max(last, seen) + quiet_ns - tick)
                if left <= 0:
                    return bytes(data), hit, seen
        if not select.select([fd], [], [], left / 1e9)[0]:
            continue
        chunk = read(fd)
        last = now()
        if not chunk and marker is None:
            return bytes(data), 0, 0
        require(chunk, f'{stage}: early PTY EOF; last output {data[-200:]!r}')
        data.extend(chunk)
        for query in list(replies):
            if query in data:
                os.write(fd, replies.pop(query))
        if marker and not hit and (marker in data or not select.select([fd], [], [], 0)[0]):
            if marker in visible(data):
                hit = last
    raise ValueError(f'{stage}: excessive PTY output')


def shared_bytes(pid):
    # Sum each loaded .so once, by file identity. This is a distribution
    # footprint estimate, independent of the resident page counts below.
    libs = {}
    for line in (Path('/proc') / str(pid) / 'maps').read_text().splitlines():
        fields = line.split(None, 5)
        if len(fields) == 6 and fields[5].startswith('/') and '.so' in Path(fields[5]).name:
            libs[tuple(fields[3:5])] = Path(fields[5]).stat().st_size
    return sum(libs.values())


def memory(pid, stage, metrics):
    fields = {}
    for name in ('status', 'smaps_rollup'):
        for line in (Path('/proc') / str(pid) / name).read_text().splitlines():
            if line.endswith(' kB'):
                fields[line.split(':')[0]] = int(line.split()[1])
    for key in ('Rss', 'Pss'):
        metrics[f'{stage}_{key.lower()}_kib'] = fields[key]
    metrics['observed_peak_kib'] = max(metrics.get('observed_peak_kib', 0),
                                       fields['Rss'], fields['VmHWM'])


def validate(stage, marker, data):
    text = visible(data)
    require(marker in text, f'{stage}: not a visible wire marker')
    if stage == 'opening':
        require(PAGE not in text, 'page marker already present at opening')
    if stage == 'open_find':
        require(MATCH not in text, 'result marker predates query')
    if stage == 'find':
        require(b'sixpence' in text and text.lower().count(b'sixpence') >= 5,
                'find did not paint the query and expected matches')
    if stage == 'reopen':
        require(MOLE not in text, 'reader reopened chapter I, not saved chapter II')


def interactive(command, env, raw, steps, result, metrics, ready=None, sample_ram=False, book=EPUB,
                after_watch=None):
    master, slave = os.openpty()
    proc = None
    wire = hashlib.sha256()
    stages = result['stages'] = {}
    args = [*command, book] if book else command
    with tempfile.TemporaryFile() as err:
        try:
            try:
                fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH', ROWS, COLS, 0, 0))
                if raw:
                    tty.setraw(slave, termios.TCSANOW)  # Only this private Rattle PTY.
                before = termios.tcgetattr(slave)
                start = now()
                proc = subprocess.Popen(args, cwd=env['HOME'], env=env, stdin=slave,
                                        stdout=slave, stderr=err, preexec_fn=controlling_tty)
            finally:
                os.close(slave)
            for stage, keys, marker in steps:
                begin = start
                if keys:
                    begin = now()
                    require(os.write(master, keys) == len(keys), 'partial PTY input')
                data, hit, seen = paint(master, stage, marker, begin, ready=ready if not keys else None,
                                        idle=not keys and steps is WARM, opening=not keys)
                validate(stage, marker, data)
                metrics[stage + '_ms'] = (hit - begin) / 1e6
                if stage == 'watch' and after_watch:
                    metrics['import_ms'] = after_watch(master, begin)
                if seen:
                    metrics['prose_png_ms'] = (max(hit, seen) - start) / 1e6
                if not keys:
                    require(b'\x1b[?1049h' in data, 'did not enter alternate screen')
                    require(Path(f'/proc/{proc.pid}/exe').samefile(command[0]), 'unexpected reader process')
                stages[stage] = {'sha256': sha(data), 'bytes': len(data)}
                wire.update(data)
                if sample_ram and stage in ('opening', 'find'):
                    memory(proc.pid, 'idle' if stage == 'opening' else 'results', metrics)
                    if stage == 'find':
                        metrics['shared_bytes'] = shared_bytes(proc.pid)
            os.write(master, b'\x11')  # Ctrl-Q, including from panels.
            final, _, _ = paint(master, 'exit', None, now())
            reap(proc, start, metrics)
            require(termios.tcgetattr(master) == before, 'reader changed PTY flags on exit')
            require(b'\x1b[?1049l' in final and b'\x1b[?25h' in final, 'screen or cursor not restored')
            wire.update(final)
            result['wire_sha256'] = wire.hexdigest()
        except Exception as exc:
            raise ValueError(str(exc) + stderr_tail(err)) from exc
        finally:
            cleanup(proc)
            os.close(master)
