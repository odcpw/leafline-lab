"""Read a successful comparison and emit Markdown tables from its raw samples."""
from pathlib import Path
import argparse
import json
from statistics import median, quantiles

PAIRS = [('rust', 'frankensuite'), ('rust', 'rsuite'), ('frankensuite', 'rsuite'),
         ('blood', 'bsuite'), ('assembly', 'asuite'), ('rattle', 'rattlesuite')]
LATENCY = {'First text': 'fresh_opening_ms', 'Text + PNG': 'fresh_prose_png_ms',
           'Cached text': 'warm_opening_ms', 'Page': 'warm_page_ms', 'Find': 'warm_find_ms',
           'Inspect': 'inspect_new_exit_ms'}
TEXT = {'Open': 'large_first_ms', 'Find 1': 'large_query_ms', 'Jump 1': 'large_jump_ms',
        'Find 2': 'large_second_query_ms', 'Jump 2': 'large_second_jump_ms'}


TASKS = {
    'Open': ('fresh_prose_png_ms',),
    'Find': ('warm_opening_ms', 'warm_page_ms', 'warm_open_find_ms', 'warm_find_ms'),
    'Text': ('large_first_ms', 'large_open_find_ms', 'large_query_ms', 'large_jump_ms',
             'large_second_find_ms', 'large_second_query_ms', 'large_second_jump_ms'),
    'Rabbit': tuple('peter-rabbit_' + stage + '_ms' for stage in ('open', 'page2', 'page3', 'enlarge')),
    'Jungle': tuple('jungle-book_' + stage + '_ms' for stage in ('open', 'page2', 'page3', 'enlarge')),
}


def totals(sample):
    return [sum(sample[k] for k in task) for task in TASKS.values()]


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
    def plates(book):
        return {name: book + '_' + key + '_ms' for name, key in
                [('Cover', 'open'), ('First picture', 'page2'), ('Second picture', 'page3'),
                 ('Enlarge', 'enlarge'), ('CPU', 'cpu')]}
    for title, columns in [('The Wind in the Willows', LATENCY),
                           ('Moby-Dick', TEXT),
                           ('The Tale of Peter Rabbit', plates('peter-rabbit')),
                           ('The Jungle Book', plates('jungle-book')),
                           ('Returning to a book', {'Bookmark': 'navigation_bookmark_ms',
                             'Save note': 'navigation_note_ms', 'Reopen': 'resume_reopen_ms',
                             'Read notes': 'resume_notes_ms'})]:
        print(f'## {title}\n')
        table(['Build', *columns],
              ([k, *(f'{v[m]:.3f}' for m in columns.values())] for k, v in stats.items()))
    if run.get('block') == 'combined':
        print('## First text and thumbnail ready, by block\n')
        print('The second block reverses the build order of the first.\n')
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
    print('## Memory while viewing the enlarged image (MiB)\n')
    table(['Build', 'Rabbit RSS', 'Rabbit PSS', 'Jungle RSS', 'Jungle PSS'],
          ([k, *(f'{v[b + "_preview_" + m + "_kib"]/1024:.2f}'
                 for b in ('peter-rabbit', 'jungle-book') for m in ('rss', 'pss'))]
           for k, v in stats.items()))
    print('## How often did the second build win?\n')
    print('For each pair, compare the five-task totals within the same round. '
          'Negative percentages mean the second build finished faster. '
          'The range covers the middle half of the paired changes.\n')
    rows = []
    for left, right in PAIRS:
        if left not in trials or right not in trials:
            continue
        ratio = [100*(sum(totals(b))/sum(totals(a))-1)
                 for a, b in zip(trials[left], trials[right])]
        lo, mid, hi = quantiles(ratio, n=4, method='inclusive')
        rows.append([f'{left} → {right}', f'{mid:+.1f}%', f'{lo:+.1f}% to {hi:+.1f}%',
                     f'{sum(x<0 for x in ratio)}/{n}'])
    table(['Pair', 'Median change', 'Middle half', 'Wins'], rows, last=True)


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
