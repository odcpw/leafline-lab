"""Sum the response times within a round before calculating medians."""
import json
from statistics import median
from report import calculate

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
    print(f'Median wait in milliseconds over {rounds} rounds. Lower is faster.\\n')
    print(f'{"#":>2}  {"Build":<24}' + ''.join(f'{key:>8}' for key in TASKS) + '    Total    ./leafline try …')
    for i, (total, name, *times) in enumerate(rows, 1):
        print(f'{i:2}  {LABELS[name]:<24}' + ''.join(f'{t:8.1f}' for t in times) + f'{total:9.1f}    {name}')
    print('\\nOpen and Find use The Wind in the Willows. Text searches Moby-Dick twice.')
    print('Rabbit and Jungle open a book, turn two illustrated pages and enlarge the second image.')
    print('Total is the median of the five waits added within each round.')
