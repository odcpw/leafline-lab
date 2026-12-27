"""Build names, expected locations and private XDG directories."""
RATTLE = {'rattle': 'original', 'scalar': 'scalar', 'rattlesuite': 'suite'}
READERS = {
    'rust': 'rust/febookreader/target/original',
    'rsuite': 'rust/febookreader/target/rsuite',
    'rsuite-shelf': 'rust/febookreader/target/rsuite-shelf',
    'frankensearch': 'rust/febookreader/target/frankensearch',
    'frankensuite': 'rust/febookreader/target/frankensuite',
    'blood': 'blood/bebookreader/bin/original',
    'bsuite': 'blood/bebookreader/bin/suite',
    'assembly': 'assembly/abookreader/bin/system',
    'asuite': 'assembly/abookreader/bin/full',
    'next': 'assembly/abookreader/bin/next',
    **{k: f'rattle/rebookreader/build/bin/{v}/rebookreader' for k, v in RATTLE.items()},
}
DATA_DIR = {
    'rust': 'febookreader', 'rsuite': 'febookreader', 'rsuite-shelf': 'febookreader',
    'frankensuite': 'febookreader', 'frankensearch': 'febookreader',
    'blood': 'bebookreader', 'bsuite': 'bebookreader',
    'assembly': 'aebookreader', 'asuite': 'aebookreader',
    'next': 'aebookreader', 'rattle': 'reabookreader', 'scalar': 'rebookreader',
    'rattlesuite': 'rebookreader',
}
