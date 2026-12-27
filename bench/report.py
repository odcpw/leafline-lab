"""Read a successful comparison and emit Markdown tables from its raw samples."""
from pathlib import Path
import argparse
import json
from statistics import median, quantiles

PAIRS = [('rust', 'frankensearch'), ('frankensearch', 'frankensuite'),
         ('rust', 'frankensuite'), ('rust', 'rsuite'), ('rsuite', 'rsuite-shelf'),
         ('rust', 'rsuite-shelf'), ('blood', 'bsuite'), ('bsuite', 'next'),
         ('frankensuite', 'rsuite-shelf'), ('assembly', 'asuite'), ('asuite', 'next'),
         ('rattle', 'rattlesuite'), ('scalar', 'rattlesuite')]
LATENCY = {'First text': 'fresh_opening_ms', 'Text + PNG': 'fresh_prose_png_ms',
           'Cached text': 'warm_opening_ms', 'Page': 'warm_page_ms', 'Find': 'warm_find_ms',
           'Inspect': 'inspect_new_exit_ms'}
TEXT = {'Open': 'large_first_ms', 'Find 1': 'large_query_ms', 'Jump 1': 'large_jump_ms',
        'Find 2': 'large_second_query_ms', 'Jump 2': 'large_second_jump_ms'}


def table(fields, body, *, last=False):
    def write(row):
        print('| ' + ' | '.join(str(v) for v in row) + ' |')
    write(fields)
    write([':---'] + ['---:'] * (len(fields) - 1))
    for row in body:
        write(row)
    if not last:
        print()


def calculate(run, *, half=False):
    timing = run['timing']
    n = run['rounds_requested']
    samples = timing['samples']
    builds = list(samples)
    period = len(builds) if half else 2 * len(builds)
    if not (builds and run['eligible'] and all(run['variant_parity'].values()) and n > 0
            and len(timing['order']) == n and n % period == 0):
        raise ValueError('unsuccessful or unbalanced run')
    for row in timing['order']:
        if sorted(row) != sorted(builds):
            raise ValueError('incomplete round')
    for slot in zip(*timing['order']):
        if any(slot.count(key) != n // len(builds) for key in builds):
            raise ValueError('unbalanced positions')
    if not half:
        for i, name in enumerate(builds):
            for other in builds[i+1:]:
                if sum(row.index(name) < row.index(other) for row in timing['order']) != n // 2:
                    raise ValueError('unbalanced pair order')
    summary = {}
    for name, trials in samples.items():
        record = run['qualification'][name]
        if (len(trials) != n or record['errors'] or not all(record['gates'].values())
                or any(t.keys() != trials[0].keys() for t in trials)):
            raise ValueError(f'incomplete data for {name}')
        summary[name] = {key: median(t[key] for t in trials) for key in trials[0]}
    if summary != timing['median']:
        raise ValueError('median mismatch')
    return n, summary, samples


def merge(first, second):
    for run, label in [(first, 'forward'), (second, 'reverse')]:
        n, _, samples = calculate(run, half=True)
        if run['block'] != label or n != len(samples) or samples.keys() != run['sha256'].keys():
            raise ValueError(f'expected one {label} block')
    exclude = {'block', 'qualification', 'timing'}
    def metadata(run):
        return {k: v for k, v in run.items() if k not in exclude}
    if metadata(first) != metadata(second):
        raise ValueError('different binaries, recorded settings or inputs')
    a, b = first['timing'], second['timing']
    if [row[::-1] for row in a['order']] != b['order'] or a['warmup'][::-1] != b['warmup']:
        raise ValueError('expected reversed order')
    for key in first['sha256']:
        def inspection(run):
            return run['qualification'][key]['checks']['inspect_new']
        if inspection(first) != inspection(second):
            raise ValueError(f'inspection drift in {key}')
    samples = {k: rows + b['samples'][k] for k, rows in a['samples'].items()}
    stats = {k: {m: median(t[m] for t in rows) for m in rows[0]} for k, rows in samples.items()}
    timing = dict(warmup=a['warmup'], second_warmup=b['warmup'], order=a['order'] + b['order'],
                  samples=samples, median=stats)
    result = dict(first, block='combined', rounds_requested=2*n, timing=timing,
                  second_qualification=second['qualification'])
    calculate(result)
    return result


def report(run):
    n, stats, trials = calculate(run)
    print(f'# Leafline results\n\n{n} measured rounds per build. Times are medians in milliseconds. Lower is faster.\n')
    for title, columns in [('EPUB with illustrated cover', LATENCY),
                           ('Generated TXT, two different queries in one session', TEXT)]:
        print(f'## {title}\n')
        table(['Build', *columns],
              ([k, *(f'{v[m]:.3f}' for m in columns.values())] for k, v in stats.items()))
    if run.get('block') == 'combined':
        print('## First text and thumbnail ready, by block\n')
        print('Both blocks ran on the same CPU. Many times fell in the second block. '
              'Use the paired changes below when comparing builds.\n')
        def halves(v):
            times = [trial['fresh_prose_png_ms'] for trial in v]
            return [f'{median(half):.3f}' for half in (times[:n//2], times[n//2:])]
        table(['Build', 'Forward', 'Reverse'], ([k, *halves(v)] for k, v in trials.items()))
    print('## Memory, file sizes and processor time\n')
    print('Memory values are in MiB. The shared files column counts whole mapped library files once per process. '
          'The CPU columns cover the whole interactive run, including saving state and exiting.\n')
    table(['Build', 'Executable', 'Shared files', 'Idle RSS', 'Idle PSS', 'Find RSS',
           'Fresh CPU ms', 'Cached CPU ms'], (
          [k, f'{run["bytes"][k]/2**20:.3f}', f'{v["warm_shared_bytes"]/2**20:.3f}',
           *(f'{v[m]/1024:.2f}' for m in ['warm_idle_rss_kib','warm_idle_pss_kib','warm_results_rss_kib']),
           f'{v["fresh_cpu_ms"]:.2f}', f'{v["warm_cpu_ms"]:.2f}'] for k, v in stats.items()))
    print('## Within-round changes\n')
    print('Each row compares the second build with the first. Negative changes favor the second build. '
          'The ranges show the middle half of paired percentage changes. '
          'Wins count strictly lower values.\n')
    metrics = {**LATENCY, **{'TXT ' + key: TEXT[key] for key in ('Find 1', 'Find 2')},
               'Idle PSS': 'warm_idle_pss_kib'}
    rows = []
    for left, right in PAIRS:
        if left not in trials or right not in trials:
            continue
        for name, key in metrics.items():
            ratios = [100 * (b[key]/a[key]-1) for a, b in zip(trials[left], trials[right])]
            lo, mid, hi = quantiles(ratios, n=4, method='inclusive')
            rows.append([f'{left} → {right}', name, f'{mid:+.1f}%', f'{lo:+.1f}% to {hi:+.1f}%',
                         f'{sum(v<0 for v in ratios)}/{n}'])
    table(['Pair', 'Measure', 'Median change', 'Middle half', 'Wins'], rows, last=True)


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('data', type=Path)
    p.add_argument('--merge', type=Path, metavar='REVERSE', help='combine matching forward and reverse blocks into JSON')
    args = p.parse_args()
    data = json.loads(args.data.read_bytes())
    if args.merge:
        print(json.dumps(merge(data, json.loads(args.merge.read_bytes())), indent=2, allow_nan=False))
    else:
        report(data)
