"""Link-time probes for ASuite calls. Run with 'make observe', outside timed trials."""
from collections import Counter
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[3]
BUILD = Path('build')


def inventory():
    # Stick to the archive members selected by the uninstrumented release link.
    text = (BUILD / 'full.debug.map').read_text().split('Merging program properties')[0]
    members = set(re.findall(r'build/lib/(lib[\w-]+\.a)\(([\w-]+\.o)\)', text))
    libs = sorted({lib for lib, _ in members})
    if not libs:
        sys.exit('No archive members in the GNU ld link map')
    listing = subprocess.check_output(
        ['nm', '-Ag', '--defined-only', *(BUILD / 'lib' / name for name in libs)], text=True)
    functions = {}
    for line in listing.splitlines():
        fields = line.split()
        if len(fields) != 3 or fields[1] not in ('T', 'W'):
            continue
        lib, member, _ = fields[0].split(':')
        lib, name = Path(lib).name, fields[2]
        if (lib, member) in members and not name.startswith(('_start', '__libc_start_main', '__wrap_')):
            functions[name] = lib
    return libs, dict(sorted(functions.items()))


def prepare(functions):
    # Only an idempotent byte store before the tail jump. Arguments, flags,
    # stack arguments and return addresses are untouched, even for varargs.
    flags = ['--wrap=main']
    code = ['.intel_syntax noprefix', '.section .note.GNU-stack,"",@progbits',
            '.bss', f'hits: .zero {len(functions)}', '.text']
    for i, name in enumerate(functions):
        flags.append(f'--wrap={name}')
        code.extend([f'.globl __wrap_{name}', f'__wrap_{name}:',
                     f'mov byte ptr [rip+hits+{i}],1', f'jmp __real_{name}'])
    code.extend(['.globl __wrap_main', '__wrap_main:', 'push rbx', 'call __real_main',
                 'mov ebx,eax', 'mov eax,1', 'mov edi,2', 'lea rsi,[rip+hits]',
                 f'mov edx,{len(functions)}', 'syscall', 'mov eax,ebx', 'pop rbx', 'ret'])
    (BUILD / 'observe.args').write_text('\n'.join(flags) + '\n')
    (BUILD / 'observe.S').write_text('\n'.join(code) + '\n')


def exercise(functions):
    sys.path.insert(0, str(ROOT / 'bench'))
    import driver
    import pictures

    wind = ROOT / 'assets' / driver.BOOK
    pictures.EPUB = wind
    command = [(BUILD / 'observe').resolve()]
    seen = set()
    launch = subprocess.Popen

    def probe(task, *args, **kwargs):
        # Capture only this reader's binary report. Keep the ordinary CLI and
        # PTY drivers, isolated profiles, image and terminal checks intact.
        with tempfile.TemporaryFile() as log:
            def redirect(*a, **kw):
                kw['stderr'] = log
                return launch(*a, **kw)
            subprocess.Popen = redirect
            try:
                task(*args, **kwargs)
            finally:
                subprocess.Popen = launch
            log.seek(0)
            report = log.read()
        if len(report) != len(functions) or set(report) - {0, 1}:
            sys.exit('Invalid probe record or unexpected reader diagnostic')
        seen.update(k for k, hit in zip(functions, report) if hit)

    for book in (wind.name, 'jungle-book.epub', 'peter-rabbit.epub', 'moby-dick.txt'):
        with driver.profile() as env:
            probe(driver.inspect, command, env, {}, book=wind.with_name(book))
    with driver.profile() as env:
        probe(driver.interactive, command, env, False, driver.NAV, {}, {}, book=wind)
    for book in pictures.BOOKS:
        probe(pictures.exercise, command, False, book, {}, {})
    return seen


def report(libs, functions, seen):
    counts = Counter(functions[k] for k in seen)
    (BUILD / 'symbols.txt').write_text(''.join(f'{functions[k]} {k}\n' for k in sorted(seen)))
    print(f'{len(seen)} distinct entry points observed in {len(counts)} of {len(libs)} archives.')
    print('\n| Archive | Distinct entry points observed |\n| --- | ---: |')
    for lib in libs:
        print(f'| `{lib}` | {counts[lib]} |')


if __name__ == '__main__':
    archives, symbols = inventory()
    if sys.argv[1:] == ['prepare']:
        prepare(symbols)
    elif sys.argv[1:] == ['run']:
        report(archives, symbols, exercise(symbols))
    else:
        sys.exit('Use make observe')
