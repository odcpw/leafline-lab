"""Sum the response times within a round before calculating medians."""
import json
from statistics import median
from report import TASKS, calculate, totals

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


def show(path):
    rounds, rows = ranking(path)
    print(f'Median wait in milliseconds over {rounds} rounds. Lower is faster.\n')
    print(f'{"#":>2}  {"Build":<24}' + ''.join(f'{key:>8}' for key in TASKS) + '    Total    ./leafline try …')
    for i, (total, name, *times) in enumerate(rows, 1):
        print(f'{i:2}  {LABELS[name]:<24}' + ''.join(f'{t:8.1f}' for t in times) + f'{total:9.1f}    {name}')
    print('\nOpen and Find use The Wind in the Willows. Text searches Moby-Dick twice.')
    print('Rabbit and Jungle open a book, turn two illustrated pages and enlarge the second image.')
    print('Total is the median of the five waits added within each round.')
