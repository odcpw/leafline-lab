"""Build names, expected locations and private XDG directories."""
RATTLE = {'rattle': 'original', 'scalar': 'scalar', 'rattlesuite': 'suite'}
READERS = {
    'rust': 'febookreader/target/original',
    'rsuite': 'febookreader/target/rsuite',
    'rsuite-shelf': 'febookreader/target/rsuite-shelf',
    'frankensearch': 'febookreader/target/frankensearch',
    'frankensuite': 'febookreader/target/frankensuite',
    'blood': 'bebookreader/bin/original',
    'bsuite': 'bebookreader/bin/suite',
    'assembly': 'abookreader/bin/system',
    'asuite': 'abookreader/bin/full',
    'next': 'abookreader/bin/next',
    **{k: f'rebookreader/build/bin/{v}/rebookreader' for k, v in RATTLE.items()},
}
DATA_DIR = {
    'rust': 'febookreader', 'rsuite': 'febookreader', 'rsuite-shelf': 'febookreader',
    'frankensuite': 'febookreader', 'frankensearch': 'febookreader',
    'blood': 'bebookreader', 'bsuite': 'bebookreader',
    'assembly': 'aebookreader', 'asuite': 'aebookreader',
    'next': 'aebookreader', 'rattle': 'reabookreader', 'scalar': 'rebookreader',
    'rattlesuite': 'rebookreader',
}
