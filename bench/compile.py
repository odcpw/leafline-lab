"""Offline application rebuilds. Run after building the required readers once."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import resource
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'bench'))
from builds import READERS, RATTLE
from isolate import guard


def sha(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def measure(command, cwd, env, binary):
    start = time.perf_counter_ns()
    result = subprocess.run(command, cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    seconds = (time.perf_counter_ns() - start) / 1e9
    log = result.stdout.decode(errors='replace')
    if result.returncode:
        sys.exit(log)
    if not os.access(binary, os.X_OK):
        sys.exit('missing executable')
    return dict(seconds=seconds, sha256=sha(binary), size=binary.stat().st_size), log


def measure_build(name, dest, jobs):
    binary = dest / READERS[name]
    language, app = binary.relative_to(dest).parts[:2]
    source = ROOT / language
    shutil.copytree(ROOT / 'assets', dest / 'assets')
    dest = dest / language
    arm = binary.name
    env = dict(os.environ, CARGO_NET_OFFLINE='true', CARGO_BUILD_JOBS=str(jobs),
               LC_ALL='C.UTF-8', CARGO_TERM_COLOR='never')
    cwd = dest / app
    exclude = shutil.ignore_patterns('build', 'target', 'bin', '.tools', '.blood', '__pycache__')
    if app == 'febookreader':
        projects = [app, 'rsuite', 'f-suite-ui']
        edit = cwd / 'src/main.rs'
        before, after = 'Choose a book to inspect', 'Select a book to inspect'
        env.setdefault('CARGO_TARGET_DIR', str(source / app / 'target'))
        command = ['./build.sh', arm]
    elif app == 'abookreader':
        projects = [app, 'asuite']
        command = ['make', '-j', str(jobs), arm]
        edit = cwd / 'src/main.S'
        before, after = 'Usage: aebookreader', 'Usage: Aebookreader'
    else:
        projects = [app, 'bsuite']
        command = ['./build.sh', 'compile', arm]
        env['BLOOD_BUILD_HOME'] = str(dest / 'cache')
        edit = cwd / 'build' / arm / 'main.blood'
        before, after = 'Usage: bebookreader', 'Usage: Bebookreader'
    for project in projects:
        shutil.copytree(source / project, dest / project, symlinks=True, ignore=exclude)

    if app == 'febookreader':
        # Precompile third-party crates, then force all local crates for this arm.
        measure(command, cwd, env, binary)
        for d in ['febookreader', 'f-suite-ui', 'rsuite', 'rsuite/shelf']:
            for path in (dest / d / 'src').rglob('*.rs'):
                path.touch()
    if app == 'bebookreader':
        (cwd / '.tools').symlink_to(source / app / '.tools', target_is_directory=True)
        deps = Path('build') / arm / '.blood/pkgs'
        shutil.copytree(source / app / deps, cwd / deps)
        subprocess.run(['./build.sh', 'prepare', arm], cwd=cwd, env=env, check=True, stdout=sys.stderr)

    full, full_log = measure(command, cwd, env, binary)
    original = edit.read_text()
    if original.count(before) != 1:
        sys.exit('edit location changed')
    edit.write_text(original.replace(before, after))
    changed, edit_log = measure(command, cwd, env, binary)
    if full['sha256'] == changed['sha256']:
        sys.exit('edit did not change the program')
    if app == 'febookreader':
        for data, log in [(full, full_log), (changed, edit_log)]:
            data['crates_rebuilt'] = sorted(re.findall(r'Compiling ([\w-]+) v', log))
        wanted = ['f-suite-ui', 'febookreader']
        if arm.startswith('rsuite'):
            wanted.append('rsuite')
        if arm == 'rsuite-shelf':
            wanted.append('rsuite-shelf')
        if full['crates_rebuilt'] != wanted or changed['crates_rebuilt'] != ['febookreader']:
            sys.exit(full_log + edit_log)
    return dict(project=full, edit=changed)


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('builds', nargs='*', help='labels for the locally compiled builds')
    p.add_argument('--jobs', type=int, default=2)
    args = p.parse_args()
    names = args.builds or [k for k in READERS if k not in RATTLE]
    if any(k not in READERS or k in RATTLE for k in names):
        p.error('expected Rust, Blood or assembly labels')
    os.umask(0o077)
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    guard()
    rows = {}
    for label in names:
        print(f'Building {label}', file=sys.stderr, flush=True)
        with tempfile.TemporaryDirectory() as work:
            rows[label] = measure_build(label, Path(work), args.jobs)
        print(json.dumps(rows[label]), file=sys.stderr, flush=True)
    print(json.dumps(dict(jobs=args.jobs, samples=rows), indent=2))
