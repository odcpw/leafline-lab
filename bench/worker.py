"""Run only via qualify.py. All profiles and PTYs are created after sandbox setup."""
import ctypes
import io
import json
import os
from pathlib import Path
import resource
import stat
import statistics
import struct
import sys
import sysconfig

if __name__ == '__main__':
    if (Path(__file__) != Path('/checks/worker.py') or Path.cwd() != Path('/tmp/.work')
            or os.environ['HOME'] != '/tmp/.work' or os.geteuid() == 0):
        sys.exit('Use qualify.py, not worker.py')
    sys.path.insert(0, '/checks')

from qualify import BOOK_HASH, REFERENCE_HASH, NAMES, digest
from driver import (EPUB, COLS, ROWS, FRESH, WARM, NAV, RESUME, inspect, interactive,
                    profile, require, sha)

from builds import DATA_DIR, RATTLE

EXPECTED = {
    'title': 'The Wind in the Willows', 'author': 'Kenneth Grahame',
    'description': 'The Wind in the Willows , the story of four animals and their adventures '
    'in the idyllic English countryside, started out as bedtime stories Grahame would tell his '
    'son. He eventually started writing them down, and finally produced this much-loved '
    'childrens classic. In continuous print since 1908, The Wind in the Willows has been '
    'illustrated countless times and adapted to stage, radio, and screen.',
}
SIZE = (170, 255)


def restrict():
    # bwrap is done. Keep only socketpair(AF_UNIX) for a TUI's self-wakeup.
    from isolate import guard
    guard()
    rows = [(32, 0, 0, 0), (21, 3, 0, 41), (21, 2, 0, 42), (21, 1, 0, 49),
            (6, 0, 0, 0x7fff0000), (6, 0, 0, 0x50001)]
    code = ctypes.create_string_buffer(b''.join(struct.pack('HBBI', *r) for r in rows))
    prog = ctypes.create_string_buffer(struct.pack('HP', len(rows), ctypes.addressof(code)))
    require(not ctypes.CDLL(None).prctl(22, 2, ctypes.byref(prog), 0, 0), 'seccomp required')
    os.umask(0o077)
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    resource.setrlimit(resource.RLIMIT_FSIZE, (16 << 20, 16 << 20))


def private_file(root, path, *, allow_empty=False):
    info = path.lstat()
    require(path.is_absolute() and path == path.resolve(strict=True) and path.is_relative_to(root)
            and stat.S_ISREG(info.st_mode) and info.st_nlink == 1 and info.st_mode & 0o777 == 0o600
            and info.st_uid == os.geteuid() and (info.st_size or allow_empty) and info.st_size <= 16 << 20,
            f'invalid private file {path} (mode={stat.S_IMODE(info.st_mode):o}, bytes={info.st_size})')
    return path.read_bytes()


def decode(data, size):
    from PIL import Image
    require(data.endswith(b'\0\0\0\0IEND\xaeB`\x82'), 'truncated/trailing PNG')
    with Image.open(io.BytesIO(data), formats=['PNG']) as im:
        require(im.size == size, f'expected PNG {size}, got {im.size}')
        im.verify()
    with Image.open(io.BytesIO(data), formats=['PNG']) as im:
        require(not im.is_animated and im.convert('RGBA').getchannel('A').getextrema() == (255, 255),
                'expected an opaque static thumbnail')
        return im.convert('RGB')


def reference():
    path = Path('/reference.png')
    require(digest(path) == REFERENCE_HASH, 'cover reference changed')
    rgb = decode(path.read_bytes(), (340, 255)).crop((170, 0, 340, 255))
    require(sha(rgb.tobytes()) == '34bfdcfb68ce45a7921f665bd6ec0b02f61f7ed55473a71305d1291fa52f1c07',
            'incorrect comparison reference')
    return rgb


def thumbnail(data, ref):
    from PIL import ImageChops, ImageStat
    rgb = decode(data, SIZE)
    diff = ImageStat.Stat(ImageChops.difference(rgb, ref))
    mae = sum(diff.mean) / 3
    rms = (sum(diff.sum2) / sum(diff.count)) ** 0.5
    return dict(size=SIZE, bytes=len(data), sha256=sha(data), rgb_sha256=sha(rgb.tobytes()),
                mae=mae, rms=rms, accepted=mae < 15 and rms < 35)


def unique(pairs):
    require(len(pairs) == len(dict(pairs)), 'duplicate JSON key')
    return dict(pairs)


def metadata(payload, env):
    obj = json.loads(payload, object_pairs_hook=unique)
    require(isinstance(obj, dict), 'expected JSON object')
    for key, value in EXPECTED.items():
        require(obj.get(key) == value, f'{key} mismatch: {str(obj.get(key))[:512]!r}')
    if any(k in obj for k in ('start', 'chapters', 'contents')):
        require(obj.get('chapters') == 16 and obj.get('start') == 2
                and len(obj.get('contents', [])) == 16 and obj['contents'][2] == 'I: The River Bank',
                'inspect spine or opening chapter mismatch')
    root = Path(env['XDG_CACHE_HOME'])
    cover = obj.get('cover_path')
    require(isinstance(cover, str), 'missing cover_path field')
    if cover:
        path = Path(cover)
        require(path.is_relative_to(root) and path == path.resolve(strict=True), 'nonlocal cache path')
        obj['cover_path'] = str(path.relative_to(root))
    return obj


def state(env, label):
    base = Path(env['XDG_DATA_HOME'])
    directory = base / DATA_DIR[label]
    progress = json.loads(private_file(base, directory / 'progress.json'), object_pairs_hook=unique)
    require(isinstance(progress, dict) and set(progress) == {str(EPUB)}, 'unexpected progress paths')
    percent = progress[str(EPUB)]
    require(type(percent) is int and 0 <= percent <= 100, 'invalid progress percentage')
    # Portable state contract: check permissions/content, then exercise via a fresh process.
    files = {}
    for p in directory.iterdir():
        if p.name == 'progress.json':
            continue
        if DATA_DIR[label] == 'febookreader' and p.name == 'library.db-fsqlite-ns-gate':
            # FrankenSQLite namespace lock, not a library. Keep privacy checks.
            private_file(base, p, allow_empty=True)
        elif not p.is_dir():
            files[p.name] = sha(private_file(base, p))
    library = 'library.db' if DATA_DIR[label] in ('febookreader','aebookreader') else None
    if DATA_DIR[label] == 'bebookreader':
        library = 'library.json'
    if label == 'rsuite':
        library = 'library.rsu'
    require(files and (not library or library in files), 'missing private library file')
    return {'percent': percent, 'files_sha256': files}


def trial(label, command, ref, verify=True, run_large=True):
    raw = label in RATTLE
    result = {'raw_slave_preconfigured': raw, 'checks': {}, 'errors': {}}
    checks, errors = result['checks'], result['errors']
    metrics = {}
    expected = None

    def run(env, name, steps):
        case = checks[name] = {}
        metrics[name] = {}
        try:
            ready = None
            if name == 'fresh' and expected:
                path = Path(env['XDG_CACHE_HOME']) / expected['metadata']['cover_path']
                require(not path.exists(), 'fresh thumbnail already exists')
                ready = path, expected['png']['bytes']
            interactive(command, env, raw, steps, case, metrics[name], ready=ready,
                        sample_ram=name == 'warm' and not verify)
            case['state'] = state(env, label)
            if expected:
                path = Path(env['XDG_CACHE_HOME']) / expected['metadata']['cover_path']
                case['png_sha256'] = sha(private_file(Path(env['XDG_CACHE_HOME']), path))
                require(case['png_sha256'] == expected['png']['sha256'], 'PTY cache != inspect PNG')
        except Exception as exc:
            errors[name] = f'{type(exc).__name__}: {exc}'

    with profile() as env:
        root = Path(env['XDG_CACHE_HOME'])
        for name in ('inspect_new', 'inspect_warm'):
            case = checks[name] = {}
            metrics[name] = {}
            try:
                payload = inspect(command, env, metrics[name])
                obj = case['metadata'] = metadata(payload, env)
                require(obj['cover_path'], 'no cached thumbnail')
                data = private_file(root, root / obj['cover_path'])
                case['png'] = thumbnail(data, ref)
                require(case['png']['accepted'], 'PNG outside cover tolerance')
                if name == 'inspect_new':
                    expected = case
                else:
                    require(case == expected, 'inspection or PNG changed on repeat')
            except Exception as exc:
                errors[name] = f'{type(exc).__name__}: {exc}'
        if any(Path(env['XDG_DATA_HOME']).iterdir()):
            errors['warm'] = 'inspect seeded library, refusing warm run'
        else:
            run(env, 'warm', WARM)
    with profile() as env:
        run(env, 'fresh', FRESH)
    if run_large:
        import large
        metrics['large'] = {}
        with profile() as env:
            try:
                large.run(command, env, raw, checks.setdefault('large', {}), metrics['large'])
            except Exception as exc:
                errors['large'] = f'{type(exc).__name__}: {exc}'
        import pictures
        for book in pictures.BOOKS:
            metrics[book] = {}
            try:
                pictures.exercise(command, raw, book, result.setdefault('illustrations', {}).setdefault(book, {}),
                                  metrics[book])
            except Exception as exc:
                errors[book] = f'{type(exc).__name__}: {exc}'
    if verify or run_large:
        with profile() as env:
            run(env, 'navigation', NAV)
            if 'navigation' not in errors:
                run(env, 'resume', RESUME)
                if 'resume' not in errors and 'fresh' not in errors:
                    pct = checks['navigation']['state']['percent']
                    if not (checks['fresh']['state']['percent'] < pct < 100
                            and checks['resume']['state']['percent'] == pct):
                        errors['resume'] = 'saved chapter progress not restored'
    passed = lambda *names: all(name in checks and name not in errors for name in names)
    result['gates'] = {
        'inspect_new': passed('inspect_new'), 'inspect_warm': passed('inspect_new', 'inspect_warm'),
        'fresh_prose_png': passed('inspect_new', 'fresh') and 'prose_png_ms' in metrics['fresh'],
        'page_find_with_cache': passed('inspect_new', 'inspect_warm', 'warm'),
    }
    if 'large' in metrics:
        result['gates']['large'] = passed('large')
        for book in pictures.BOOKS:
            result['gates'][book] = book not in errors
    if verify or run_large:
        result['gates']['navigation_state'] = passed('navigation', 'resume')
    return result, {f'{name}_{k}': v for name, values in metrics.items() for k, v in values.items()}


def order(names, index):
    block, shift = divmod(index, len(names))
    row = names[shift:] + names[:shift]
    return row[::-1] if block % 2 and len(names) > 2 else row


def parity(records):
    # Within Rattle require wire, state and PNG identity for the matched builds.
    # Other implementations use independent renderers, databases and codecs.
    tests = {}
    for x, y in [('rust', 'rsuite'), ('rust', 'frankensuite'), ('blood', 'bsuite'),
                 ('assembly', 'asuite'), ('rattle', 'rattlesuite')]:
        if x not in records or y not in records:
            continue
        a, b = (records[k]['checks'] for k in (x, y))
        for key in sorted(a.keys() | b.keys()):
            check = f'{x}/{y}/{key}'
            if key not in a or key not in b or any(key in records[r]['errors'] for r in (x, y)):
                tests[check] = False
            elif x == 'rattle':
                tests[check] = a[key] == b[key]
            elif key == 'large':
                tests[check] = (a[key]['stages'].keys() == b[key]['stages'].keys())
            elif 'metadata' in a[key]:
                def content(row):
                    return {k: v for k, v in row['metadata'].items() if k != 'cover_path'}
                tests[check] = (content(a[key]) == content(b[key]) and
                                (x == 'assembly' or y == 'frankensuite' or
                                 a[key]['png']['rgb_sha256'] == b[key]['png']['rgb_sha256']))
            else:
                tests[check] = a[key]['state']['percent'] == b[key]['state']['percent']
        if 'illustrations' in records[x] or 'illustrations' in records[y]:
            def arts(name):
                frames = records[name].get('illustrations', {})
                return {(book, stage): (data['size'], data['cells'],
                        data['rgb_sha256'] if x in ('blood', 'rattle') else None)
                        for book, pages in frames.items() for stage, data in pages.items()}
            tests[f'{x}/{y}/illustrations'] = bool(arts(x)) and arts(x) == arts(y)
    # Check the same exported user position even across implementations.
    for key in ('fresh', 'warm', 'navigation', 'resume'):
        if any(key in r['checks'] for r in records.values()):
            pcts = [r['checks'].get(key, {}).get('state', {}).get('percent') for r in records.values()]
            tests['progress/' + key] = None not in pcts and len(set(pcts)) == 1
    if any('corpus' in r for r in records.values()):
        tests['same_corpus'] = all(r['corpus'] == next(iter(records.values()))['corpus']
                                   for r in records.values())
    return tests


def eligible(records):
    return (all(not r['errors'] and all(r['gates'].values()) for r in records.values())
            and all((parity(records) or {}).values()))


def measure(names, commands, ref, rounds, baseline, block):
    samples = {name: [] for name in names}
    offset = len(names) if block == 'reverse' else 0
    schedule = [names if offset else names[::-1]] + [order(names, i + offset) for i in range(rounds)]
    for i, row in enumerate(schedule):
        print(f'{block} {i}/{rounds}', file=sys.stderr, flush=True)
        comparisons = {}
        for name in row:
            record, values = trial(name, commands[name], ref, verify=False)
            comparisons[name] = record
            if not eligible({name: record}):
                return {'rejected': dict(round=i, name=name, errors=record['errors'])}
            if record['checks']['inspect_new'] != baseline[name]['checks']['inspect_new']:
                return {'rejected': dict(round=i, name=name, errors='metadata or PNG drift')}
            if i:
                samples[name].append(values)
        if not eligible(comparisons):
            return {'rejected': dict(round=i, variant_parity=parity(comparisons))}
    medians = {name: {key: statistics.median(r[key] for r in rows) for key in rows[0]}
               for name, rows in samples.items()}
    return dict(warmup=schedule[0], order=schedule[1:], samples=samples, median=medians)


def main():
    restrict()
    sys.path.append(sysconfig.get_path('purelib'))  # System Pillow only, no user site / .pth.
    import PIL
    apps = json.loads(sys.argv[1])
    rounds = int(sys.argv[2])
    if EPUB.exists():
        require(digest(EPUB) == BOOK_HASH, 'book changed')
        ref = reference()
    if not apps:
        from selftest import run
        return run()
    names = list(apps)
    commands = {name: [Path('/bundle/bin') / name] for name in names}
    require(len(set(apps.values())) == len(names), 'byte-identical executables')
    for name, command in commands.items():
        require(name in NAMES and digest(command[0]) == apps[name], 'reader changed')
    import pictures
    output = dict(schema=3, picture_sha256={k: v[0] for k,v in pictures.BOOKS.items()}, affinity=sorted(os.sched_getaffinity(0)), labels='user-supplied, not proof of build provenance',
                  book_sha256=BOOK_HASH, reference_sha256=REFERENCE_HASH,
                  harness_sha256={p.name: digest(p) for p in sorted(Path('/checks').glob('*.py'))},
                  sha256=apps, bytes={name: cmd[0].stat().st_size for name, cmd in commands.items()},
                  missing=[n for n in NAMES if n not in apps], rounds_requested=rounds,
                  python=sys.version, pillow=PIL.__version__, kernel=os.uname().release,
                  tty=[COLS, ROWS], markers='The Mole had been working; Onion-sauce; Find in book; cash down')
    records = output['qualification'] = {}
    for name in names:
        records[name], _ = trial(name, commands[name], ref)
    from large import NAME
    text = EPUB.with_name(NAME)
    output['txt_sha256'] = digest(text)
    output['txt_bytes'] = text.stat().st_size
    output['extended'] = bool(int(sys.argv[3]))
    output['block'] = sys.argv[4]
    from corpus import exercise
    for name in names if output['extended'] else ():
        record = records[name]
        extra, errors = exercise(commands[name], record['raw_slave_preconfigured'], DATA_DIR[name])
        record['corpus'] = extra
        record['gates']['corpus'] = not errors
        record['errors'].update(errors)
    if int(sys.argv[5]):
        from library import exercise as library_trial
        output['library_sha256'] = {p.name: digest(p) for p in sorted(EPUB.parent.glob('library/*.txt'))}
        for name in names:
            record = records[name]
            try:
                entry = library_trial(commands[name], name in RATTLE, DATA_DIR[name])
                require(entry['books'] == 100, 'expected 100 books')
                record['library'] = entry
                record['gates']['library'] = True
            except Exception as exc:
                record['errors']['library'] = str(exc)
                record['gates']['library'] = False
    output['variant_parity'] = parity(records)
    passed = eligible(records)
    if rounds and passed:
        measured = output['timing'] = measure(names, commands, ref, rounds, records, output['block'])
        passed = 'rejected' not in measured
    output['eligible'] = passed
    output['all_gates_passed'] = passed and not output['missing']
    print(json.dumps(output, indent=2, allow_nan=False))
    return 0 if passed else 1


if __name__ == '__main__':
    sys.exit(main())
