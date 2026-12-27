"""Two searches and jumps through the complete UTF-8 Moby-Dick."""
NAME = 'moby-dick.txt'
SHA256 = 'b5e88b71a1cda068e9ab1d94344c9d932338ba6da1a66def97a1aecd9cfcc87d'
STEPS = [('first', b'', b'Project Gutenberg eBook'), ('open_find', b'/', b'Find in book'),
         ('query', b'\x1b[200~dirgelike\x1b[201~', b'unharming sharks'),
         ('jump', b'\r', b'padlocks on their mouths'),
         ('second_find', b'/', b'Find in book'),
         ('second_query', b'\x1b[200~Sagittarius\x1b[201~', b'or the Archer'),
         ('second_jump', b'\r', b'Capricornus')]


def run(command, env, raw, case, metrics):
    from driver import EPUB, interactive, require
    interactive(command, env, raw, STEPS, case, metrics, book=EPUB.with_name(NAME))
    require(len(case['stages']) == len(STEPS), 'missing large TXT stage')
