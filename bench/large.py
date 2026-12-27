"""A second workload without cover art. Generate before starting the reader."""
from pathlib import Path

PARAGRAPHS = 8192
STEPS = [('first', b'', b'Northbound train'), ('open_find', b'/', b'Find in book'),
         ('query', b'\x1b[200~weathercock\x1b[201~', b'silver finial'),
         ('jump', b'\r', b'Very last platform'),
         ('second_find', b'/', b'Find in book'),
         ('second_query', b'\x1b[200~seaglass\x1b[201~', b'blue marble'),
         ('second_jump', b'\r', b'Midpoint station')]


def book():
    text = '\n\n'.join(
        f'Northbound train {i:04}. The station clock strikes noon. '
        'A passenger steps down and walks beside the river.'
        if i != PARAGRAPHS // 2 else 'Midpoint station. A seaglass bead and a blue marble.'
        for i in range(PARAGRAPHS))
    return (text + '\n\nVery last platform. The Weathercock has a silver finial.').encode()


def run(command, env, raw, case, metrics):
    from driver import interactive, require
    path = Path(env['HOME']) / 'Railway.txt'
    path.write_bytes(book())
    interactive(command, env, raw, STEPS, case, metrics, book=path)
    require(len(case['stages']) == len(STEPS), 'missing large TXT stage')
