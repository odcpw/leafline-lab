"""Drive the reader through Kitty's direct graphics protocol on a private PTY."""
import base64
import fcntl
from functools import lru_cache
from io import BytesIO
import os
import re
import select
import struct
import subprocess
import tempfile
import termios
import tty
from zipfile import ZipFile

from driver import (EPUB, COLS, ROWS, cleanup, controlling_tty, memory, now, paint,
                    profile, read, reap, require, sha, stderr_tail)

BOOKS = {
    'peter-rabbit': ('ab69fdc47fdb7e419da47821bde0d707ac557f26d39437d7ef4f427263532f9b',
                     ('6167896707003786019_cover.jpg', '6167896707003786019_peter04.jpg',
                      '6167896707003786019_peter02.gif.png')),
    'jungle-book': ('202a0aa6bd19f4ec1752f639b664e5a842cdf4ad3b7788f9a98600b5d450dac5',
                    ('8821215482179687191_cover.jpg', '183449936984221486_.jpg',
                     '6834789845156904312_.jpg')),
}
CONTROL = re.compile(rb'\x1b_G([^;\x1b]*);([^\x1b]*)\x1b\\')
PLACE = re.compile(rb'\x1b_Ga=p,[^;]*?c=(\d+),r=(\d+)[^;]*;\x1b\\')
CELL = '\U0010eeee'.encode()
REPLIES = {b'\x1bP+q524742\x1b\\': b'\x1bP0+r524742\x1b\\',
           b'\x1b[?2026$p': b'\x1b[?2026;0$y'}


def receive(master, start, opening, previous):
    """Stop the clock on output, before validating the frame. Exclude quiet time."""
    data = bytearray()
    replies = REPLIES.copy() if opening else {}
    placed = cells = False
    last = start
    while len(data) <= 20 << 20:
        left = start + 10**10 - now()
        require(left > 0, f'no image placement ({len(data)} bytes)')
        if placed and cells:
            left = min(left, max(0, last + 35_000_000 - now()))
        if not select.select([master], [], [], left / 1e9)[0]:
            if placed and cells:
                return data, (last - start) / 1e6
            raise ValueError(f'no inline image in {len(data)} bytes')
        buf = read(master)
        last = now()
        require(buf, 'reader exited before drawing')
        start_at = max(0, len(data)-128)
        data.extend(buf)
        cells = cells or data.find(CELL, start_at) >= 0
        if not placed:
            for m in PLACE.finditer(data, start_at):
                w, h = int(m[1]), int(m[2])
                if w >= (8 if opening else 14) and h >= (6 if opening else 10):
                    placed = True
                    # A diff renderer can leave the same cells in place when
                    # the terminal receives new pixels under the same ID.
                    ident = re.search(rb',i=(\d+),', m[0])
                    cells = cells or (ident is not None and previous == (int(ident[1]), w, h))
                    break
        for query in list(replies):
            if data.find(query, start_at) >= 0:
                os.write(master, replies.pop(query))
    raise ValueError('excessive graphics output')


@lru_cache(maxsize=8)
def reference(path, member):
    from PIL import Image
    with ZipFile(path) as z, Image.open(BytesIO(z.read(member))) as im:
        return im.convert('RGB')


# Cache verdicts, never decoded reader output. A changed byte forces a new check.
checked = {}


def check_image(path, member, png):
    from PIL import Image, ImageChops, ImageStat
    key = (path, member, sha(png))
    if key in checked:
        return checked[key]
    ref = reference(path, member)
    with Image.open(BytesIO(png), formats=['PNG']) as im:
        if member.endswith('_cover.jpg'):
            scale = min(256 / ref.width, 384 / ref.height)
            target = (round(scale * ref.width), round(scale * ref.height))
            require(all(abs(a-b) <= 1 for a,b in zip(target, im.size)), f'cover size {im.size}')
            ref = ref.resize(im.size, Image.Resampling.LANCZOS)
        require(im.size == ref.size and not im.is_animated, f'{member}: {im.size} != {ref.size}')
        im.verify()
    with Image.open(BytesIO(png), formats=['PNG']) as im:
        rgba = im.convert('RGBA')
        require(rgba.getchannel('A').getextrema() == (255, 255), 'transparent pixels')
        rgb = rgba.convert('RGB')
    stats = ImageStat.Stat(ImageChops.difference(rgb, ref))
    mae = sum(stats.mean)/3
    rms = (sum(stats.sum2)/sum(stats.count))**0.5
    if member.endswith('.png'):
        require(rms == 0, f'PNG pixels changed: RMS {rms}')
    elif member.endswith('_cover.jpg'):
        require(mae < 14 and rms < 28, f'cover error {mae:.3f}, RMS {rms:.3f}')
    else:
        require(mae < 6 and rms < 16, f'JPEG error {mae:.3f}, RMS {rms:.3f}')
    result = dict(size=rgb.size, rgb_sha256=sha(rgb.tobytes()), mae=mae, rms=rms)
    checked[key] = result
    return result


def placeholder_count(data, ident):
    # The foreground RGB triplet selects the low 24 bits of the image ID.
    # Count its cells only. Sidebar placeholders cannot satisfy a page check.
    foreground = None
    count = 0
    plain = CONTROL.sub(b'', data)
    offset = 0
    for match in re.finditer(rb'\x1b\[([0-9;]*)m', plain):
        if foreground == ident:
            count += plain.count(CELL, offset, match.start())
        codes = [int(s or 0) for s in match[1].split(b';')]
        i = 0
        while i < len(codes):
            code = codes[i]
            if code in (0, 39) or 30 <= code <= 37 or 90 <= code <= 97:
                foreground = None
            elif code in (38, 48, 58) and i+1 < len(codes):
                if code == 38:
                    foreground = (int.from_bytes(bytes(codes[i+2:i+5]), 'big')
                                  if codes[i+1] == 2 else None)
                i += 4 if codes[i+1] == 2 else 2
            i += 1
        offset = match.end()
    return count + (plain.count(CELL, offset) if foreground == ident else 0)


def frame(data, store, path, member, previous):
    chunks = bytearray()
    upload = None
    candidates = []
    for packet in CONTROL.finditer(data):
        opts = dict(field.split(b'=', 1) for field in packet[1].split(b',') if field)
        action = opts.get(b'a')
        ident = int(opts.get(b'i', 0))
        if action == b'd':
            store.pop(ident, None)
        elif action == b'p':
            w, h = int(opts[b'c']), int(opts[b'r'])
            require(opts.get(b'U') == b'1' and 0 < w <= COLS and 0 < h <= ROWS, 'invalid placement')
            if (w >= 14 and h >= 10) or (previous is None and w >= 8 and h >= 6):
                require(ident in store, 'no pixels for placement')
                candidates.append((ident, w, h))
        else:
            if action:
                require(action == b't' and opts[b'f'] == b'100' and opts.get(b't') == b'd'
                        and ident and upload is None, 'expected direct PNG transfer')
                upload = ident
            require(upload and opts.get(b'm') in (b'0', b'1'), 'invalid chunk')
            chunks.extend(packet[2])
            if opts[b'm'] == b'0':
                store[upload] = base64.b64decode(chunks, validate=True)
                chunks.clear()
                upload = None
    require(upload is None and candidates, 'incomplete graphic')
    ident, w, h = candidates[-1]
    if previous != (ident, w, h):
        count = placeholder_count(data, ident)
        require(count >= w*h, f'image {ident} has {count} of {w*h} placeholder cells')
    result = check_image(path, member, store[ident])
    return dict(**result, cells=[w,h], wire_bytes=len(data)), (ident, w, h)


def exercise(command, raw, book, case, metrics):
    path = EPUB.parent / (book + '.epub')
    _, members = BOOKS[book]
    actions = [('open', b'', 0), ('page2', b' ', 1), ('page3', b' ', 2), ('enlarge', b'i', 2)]
    with profile() as env, tempfile.TemporaryFile() as err:
        env.update(TERM='xterm-kitty', TERM_PROGRAM='kitty', COLORTERM='truecolor')
        master, slave = os.openpty()
        process = None
        try:
            try:
                fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH', ROWS,COLS,0,0))
                if raw:
                    tty.setraw(slave, termios.TCSANOW)
                before = termios.tcgetattr(slave)
                start = now()
                process = subprocess.Popen([*command, path], cwd=env['HOME'], env=env,
                                           stdin=slave, stdout=slave, stderr=err, preexec_fn=controlling_tty)
            finally:
                os.close(slave)
            store = {}
            previous = None
            for stage, key, index in actions:
                tick = start
                if key:
                    tick = now()
                    os.write(master, key)
                data, metrics[stage + '_ms'] = receive(master, tick, not key, previous)
                old = previous
                case[stage], previous = frame(data, store, path, 'OEBPS/' + members[index], previous)
                if stage == 'enlarge':
                    require(previous[1]*previous[2] > old[1]*old[2], 'preview did not enlarge')
                    require(case[stage]['rgb_sha256'] == case['page3']['rgb_sha256'],
                            'preview changed the illustration')
                    memory(process.pid, 'preview', metrics)
                elif not key:
                    require(b'\x1b[?1049h' in data, 'reader never entered alternate screen')
                    memory(process.pid, 'start', metrics)
            os.write(master, b'\x11')
            data, _, _ = paint(master, 'exit', None, now())
            reap(process, start, metrics)
            require(termios.tcgetattr(master) == before and b'\x1b[?1049l' in data
                    and b'\x1b[?25h' in data, 'terminal restoration failed')
        except Exception as exc:
            raise ValueError(f'{book} {len(case)} frames: {exc}' + stderr_tail(err)) from exc
        finally:
            cleanup(process)
            os.close(master)
