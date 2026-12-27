/* The entire SQL grammar is the vocabulary of store.S.  Do not normalize
 * arbitrary SQL, ignore suffixes or match just prefixes. */
.section .rodata
.Lpragmas: .asciz "PRAGMA trusted_schema=OFF; PRAGMA foreign_keys=ON; BEGIN IMMEDIATE"
.Lbegin: .asciz "BEGIN IMMEDIATE"
.Lcommit: .asciz "COMMIT"
.Lrollback: .asciz "ROLLBACK"
.LclearRoots: .asciz "DELETE FROM roots"
.Lschema:
    .ascii "CREATE TABLE books("
    .ascii "id INTEGER PRIMARY KEY, path TEXT NOT NULL, title TEXT NOT NULL, author TEXT NOT NULL, thumb TEXT NOT NULL,"
    .ascii "chapter INTEGER NOT NULL, block INTEGER NOT NULL, offset INTEGER NOT NULL,"
    .ascii "start_chapter INTEGER NOT NULL, start_block INTEGER NOT NULL, start_offset INTEGER NOT NULL,"
    .ascii "percent INTEGER NOT NULL CHECK(percent BETWEEN 0 AND 100), finished INTEGER NOT NULL, hidden INTEGER NOT NULL,"
    .ascii "added INTEGER NOT NULL, stamp INTEGER NOT NULL, digest TEXT NOT NULL, opened INTEGER NOT NULL) STRICT;"
    .ascii "CREATE TABLE marks(book_id INTEGER NOT NULL REFERENCES books(id), seq INTEGER NOT NULL,"
    .ascii "chapter INTEGER NOT NULL, block INTEGER NOT NULL, offset INTEGER NOT NULL, [end] INTEGER NOT NULL,"
    .ascii "label TEXT NOT NULL, note TEXT NOT NULL, PRIMARY KEY(book_id,seq)) STRICT;"
    .ascii "CREATE TABLE prefs(id INTEGER PRIMARY KEY CHECK(id=1), width INTEGER NOT NULL, margin INTEGER NOT NULL,"
    .ascii "gap INTEGER NOT NULL, indent INTEGER NOT NULL, leading INTEGER NOT NULL, palette INTEGER NOT NULL,"
    .ascii "grid INTEGER NOT NULL, catalogue INTEGER NOT NULL, focus INTEGER NOT NULL) STRICT;"
    .ascii "CREATE TABLE roots(path TEXT PRIMARY KEY) STRICT;"
    .asciz "PRAGMA user_version=1"

#define BOOK_COLS "id,path,title,author,thumb,chapter,block,offset,start_chapter,start_block,start_offset,percent,finished,hidden,added,stamp,digest,opened"
#define MARK_COLS "chapter,block,offset,[end],label,note"
#define PREF_COLS "width,margin,gap,indent,leading,palette,grid,catalogue,focus"
.Lversion: .asciz "PRAGMA user_version"
.Lrevision: .asciz "PRAGMA data_version"
.LschemaCount: .asciz "SELECT count(*) FROM sqlite_schema"
.Lcheck:
    .ascii "SELECT count(*) FROM pragma_table_list WHERE schema='main' AND type='table' AND strict=1 "
    .ascii "AND name IN ('books','marks','prefs','roots') "
    .asciz "AND NOT EXISTS(SELECT 1 FROM sqlite_schema WHERE type='trigger')"
.LreadBooks:
    .ascii "SELECT "
    .ascii BOOK_COLS
    .asciz " FROM books ORDER BY opened DESC,id"
.LreadMarks:
    .ascii "SELECT "
    .ascii MARK_COLS
    .asciz " FROM marks WHERE book_id=? ORDER BY seq"
.LreadPrefs:
    .ascii "SELECT "
    .ascii PREF_COLS
    .asciz " FROM prefs WHERE id=1"
.LreadRoots: .asciz "SELECT path FROM roots ORDER BY rowid"
.Lexport:
    .ascii "SELECT json_group_object(path,CASE WHEN finished THEN 100 ELSE percent END) "
    .asciz "FROM (SELECT path,finished,percent FROM books WHERE hidden=0 AND substr(path,1,1)='/' ORDER BY path)"
.LwriteBook:
    .ascii "INSERT INTO books("
    .ascii BOOK_COLS
    .ascii ") VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET "
    .ascii "path=excluded.path,title=excluded.title,author=excluded.author,thumb=excluded.thumb,"
    .ascii "chapter=excluded.chapter,block=excluded.block,offset=excluded.offset,"
    .ascii "start_chapter=excluded.start_chapter,start_block=excluded.start_block,start_offset=excluded.start_offset,"
    .ascii "percent=excluded.percent,finished=excluded.finished,hidden=excluded.hidden,"
    .asciz "added=excluded.added,stamp=excluded.stamp,digest=excluded.digest,opened=excluded.opened"
.LwriteMark:
    .ascii "INSERT INTO marks("
    .ascii MARK_COLS
    .asciz ",book_id,seq) VALUES(?,?,?,?,?,?,?,?)"
.LwritePrefs:
    .ascii "INSERT OR REPLACE INTO prefs(id,"
    .ascii PREF_COLS
    .asciz ") VALUES(1,?,?,?,?,?,?,?,?,?)"
.LwriteRoot: .asciz "INSERT INTO roots(path) VALUES(?) ON CONFLICT(path) DO NOTHING"
.LdeleteMarks: .asciz "DELETE FROM marks WHERE book_id=?"

.equ Q_OP,4
.equ Q_IN,5
.equ Q_OUT,6
.equ Q_SKIP,7
.equ Q_TEXT_IN,8
.equ Q_TEXT_OUT,12
.equ Q_VERSION,0
.equ Q_REV,1
.equ Q_COUNT,2
.equ Q_CHECK,3
.equ Q_BOOKS,4
.equ Q_MARKS,5
.equ Q_PREFS,6
.equ Q_ROOTS,7
.equ Q_JSON,8
.equ Q_WRITE,9                /* add table number for inserts */
.equ Q_DELETE,13
.macro query text,op,inputs,outputs,skip,inmask,outmask
    .long \text-.
    .byte \op,\inputs,\outputs,\skip
    .long \inmask,\outmask
.endm
.p2align 4
.Lqueries:
    query .Lversion,Q_VERSION,0,1,0,0,0
    query .Lrevision,Q_REV,0,1,0,0,0
    query .LschemaCount,Q_COUNT,0,1,0,0,0
    query .Lcheck,Q_CHECK,0,1,0,0,0
    query .LreadBooks,Q_BOOKS,0,18,0,0,0x1001e
    query .LreadMarks,Q_MARKS,1,6,2,0,0x30
    query .LreadPrefs,Q_PREFS,0,9,1,0,0
    query .LreadRoots,Q_ROOTS,0,1,0,0,1
    query .Lexport,Q_JSON,0,1,0,0,1
    query .LwriteBook,Q_WRITE,18,0,0,0x1001e,0
    query .LwriteMark,Q_WRITE+1,8,0,0,0x30,0
    query .LwritePrefs,Q_WRITE+2,9,0,0,0,0
    query .LwriteRoot,Q_WRITE+3,1,0,0,1,0
    query .LdeleteMarks,Q_DELETE,1,0,0,0,0
.LqueriesEnd:
.LtextBits: .long 0x1001e,0xc0,0,1
.Lfields: .byte 18,8,10,1
.text
