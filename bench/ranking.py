"""Read the recorded trials. Sum response times within a round before taking medians."""
import json
from statistics import median
from report import calculate

LABELS = {
    'assembly': 'Assembly · system',
    'asuite': 'Assembly · ASuite',
    'next': 'Assembly · ASuite optimized',
    'blood': 'Blood · original',
    'bsuite': 'Blood · BSuite',
    'rattle': 'Rattle · original',
    'scalar': 'Rattle · scalar',
    'rattlesuite': 'Rattle · RattleSuite',
    'rust': 'Rust · original',
    'rsuite': 'Rust · RSuite',
    'rsuite-shelf': 'Rust · RSuite + shelf',
    'frankensearch': 'Rust · FrankenSearch',
    'frankensuite': 'Rust · FrankenSuite',
}
TASKS = (
    ('fresh_prose_png_ms',),
    ('warm_opening_ms', 'warm_page_ms', 'warm_open_find_ms', 'warm_find_ms'),
    ('large_first_ms', 'large_open_find_ms', 'large_query_ms', 'large_jump_ms',
     'large_second_find_ms', 'large_second_query_ms', 'large_second_jump_ms'),
)


def ranking(path):
    rounds, _, trials = calculate(json.loads(path.read_bytes()))
    rows = []
    for name, samples in trials.items():
        tasks = [[sum(t[k] for k in task) for task in TASKS] for t in samples]
        total = median(sum(row) for row in tasks)
        rows.append((total, name, *map(median, zip(*tasks))))
    return rounds, sorted(rows)


def show(path):
    rounds, rows = ranking(path)
    print(f'Median response times in ms over {rounds} rounds. Lower is faster.\n')
    print(f'{"#":>2}  {"Build":<28} {"EPUB":>6} {"Find":>6} {"TXT":>6} {"Total":>7}   Try with ./leafline try')
    for i, (total, name, fresh, cached, text) in enumerate(rows, 1):
        print(f'{i:2}  {LABELS[name]:<28} {fresh:6.1f} {cached:6.1f} {text:6.1f} {total:7.1f}   {name}')
    print('\nEPUB opens an illustrated book and caches the cover.')
    print('Find opens with the cover cached, turns a page and searches for “sixpence”.')
    print('TXT opens a text file, searches twice and jumps to both hits.')
    print('Total is the median of the three tasks added within each round.')
