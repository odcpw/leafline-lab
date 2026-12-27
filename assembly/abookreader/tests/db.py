"""Read-only adapter for porting the Blood library assertions to SQLite."""
from contextlib import closing
import sqlite3


def library(path):
    assert path.is_file() and (path.stat().st_mode & 0o777) == 0o600
    with closing(sqlite3.connect(path.as_uri() + '?mode=ro', uri=True)) as db:
        assert db.execute('pragma integrity_check').fetchone()[0] == 'ok'
        db.row_factory = sqlite3.Row
        state = dict(db.execute('select * from prefs where id=1').fetchone())
        state['roots'] = [r[0] for r in db.execute('select path from roots order by rowid')]

        def record(row):
            value = dict(row)
            value['at'] = {k:value.pop(k) for k in ('chapter','block','offset')}
            return value

        books = []
        for row in db.execute('select * from books order by opened desc,id'):
            entry = record(row)
            entry['marks'] = [record(m) for m in db.execute(
                'select * from marks where book_id=? order by seq', (row['id'],))]
            books.append(entry)
        state['books'] = books
        return state
