"""Sum the response times within a round before calculating medians."""
import json
from statistics import median
from report import GENERAL, TASKS, calculate, totals

LABELS = {
    'rust': 'Rust · general',
    'blood': 'Blood · general',
    'rattle': 'Rattle · general',
    'assembly': 'Assembly · general',
    'frankensuite': 'Rust · FrankenSuite',
    'rsuite': 'Rust · RSuite',
    'bsuite': 'Blood · BSuite',
    'rattlesuite': 'Rattle · RattleSuite',
    'asuite': 'Assembly · ASuite',
}


def ranking(path):
    rounds, _, trials = calculate(json.loads(path.read_bytes()))
    rows = []
    for name, samples in trials.items():
        tasks = [totals(t) for t in samples]
        total = median(sum(row) for row in tasks)
        rows.append((total, name, *map(median, zip(*tasks))))
    return rounds, sorted(rows)


def extra_wait(value, fastest):
    """Compare unrounded median times, keeping the fastest at zero."""
    if value == fastest:
        return '0%'
    delta = value / fastest - 1
    return '<1%' if delta < 0.005 else f'+{delta:.0%}'


def vs_general(name, values):
    """Compare a suite with the unrounded result for its own language."""
    baseline = values.get(GENERAL.get(name))
    if not baseline:
        return '—'
    delta = values[name] / baseline - 1
    return '0%' if abs(delta) < 0.0005 else f'{delta:+.1%}'.replace('-', '−')


def show(path):
    rounds, rows = ranking(path)
    print(f'Median wait in milliseconds over {rounds} rounds. Lower is faster.\n')
    waits = {name: total for total, name, *_ in rows}
    columns = ''.join(f'{key:>8}' for key in TASKS)
    print(f'{"#":>2}  {"Build":<24}{columns}    Total  vs fastest  vs general    ./leafline try …')
    for i, (total, name, *times) in enumerate(rows, 1):
        values = ''.join(f'{t:8.1f}' for t in times)
        delta = extra_wait(total, rows[0][0])
        print(f'{i:2}  {LABELS[name]:<24}{values}{total:9.1f}{delta:>12}{vs_general(name, waits):>12}    {name}')
    print('\nOpen and Find use The Wind in the Willows. Text searches Moby-Dick twice.')
    print('Rabbit and Jungle open a book, turn two illustrated pages and enlarge the second image.')
    print('Total is the median of the five waits added within each round.')
    print('vs general compares totals within a language. Negative means less waiting.')
