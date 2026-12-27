"""More end-to-end checks for the x86-64 implementation. No desktop access."""
from pathlib import Path
import os, subprocess, sys, tempfile, zipfile
from db import library
from terminal import ROOT, SAMPLE, run


APP = Path(sys.argv[1] if len(sys.argv)>1 else ROOT/'bin/full').resolve()
ESC = '\x1b'
RIGHT = ESC+'[C'
DOWN = ESC+'[B'
TAB = '\t'
CTRLK = '\x0b'
BS = '\x7f'
DEL = ESC+'[3~'


def private(root):
    root.mkdir()
    env = dict(TERM='xterm-256color', HOME=str(root), LANG='C.UTF-8', PATH=str(root/'no-helpers'),
               G_DEBUG='fatal-criticals', MALLOC_PERTURB_='175')
    for key in ('DATA_HOME','CACHE_HOME','STATE_HOME','CONFIG_HOME','RUNTIME_DIR'):
        env['XDG_'+key] = str(root/key.lower())
    return env, root/'data_home/aebookreader/library.db'


def open2(path, body='<body><p>Intro</p><p id="café">A green lamp beside the river.</p></body>'):
    with zipfile.ZipFile(path, 'w', compression=zipfile.ZIP_DEFLATED) as f:
        f.writestr('META-INF/container.xml','<container><rootfile full-path="OPS/book.opf"/></container>')
        f.writestr('OPS/book.opf','''<package><metadata><title>Lantern Song</title></metadata>
        <manifest><item id="first" href="first.html" media-type="text/html"/>
        <item id="last" href="end%20piece.html" media-type="text/html"/>
        <item id="ncx" href="nav/book.ncx" media-type="application/x-dtbncx+xml"/></manifest>
        <spine toc="ncx"><itemref idref="first"/><itemref idref="last"/></spine>
        <guide><reference type="text" href="end%20piece.html#caf%C3%A9"/></guide></package>''')
        f.writestr('OPS/nav/book.ncx','''<ncx><navMap><navPoint><navLabel><text>Preface</text></navLabel>
        <content src="../first.html"/><navPoint><navLabel><text>Lanterns</text></navLabel>
        <content src="../end%20piece.html#caf%C3%A9"/></navPoint></navPoint></navMap></ncx>''')
        f.writestr('OPS/first.html','<body><p>The old inn.</p></body>')
        f.writestr('OPS/end piece.html',body)


def archive(root):
    env, db = private(root)
    target = root/'Lantern Song.epub'
    open2(target)
    proc = subprocess.run([APP,'--preview','120x31',target], env=env, cwd=root,
                           capture_output=True, check=True, timeout=8)
    assert b'A green lamp' in proc.stdout and b'Intro' not in proc.stdout
    assert b'Lanterns' in proc.stdout and not db.exists()
    run(APP,root,env,[target],[(None,'A green lamp'), ('[','The old inn.'),
        (BS,'A green lamp'), ('b','Bookmark saved')],size=(31,120))
    book, = library(db)['books']
    assert book['at'] == book['marks'][0]['at'] == dict(chapter=1,block=1,offset=0)

    # Corrupted or unsupported inputs should return promptly without a TTY.
    fifo = root/'not-a-book.txt'
    os.mkfifo(fifo)
    bad = root/'broken.txt'
    bad.write_bytes(b'one\0two')
    for file in (fifo, bad, root):
        proc = subprocess.run([APP,'--inspect',file],env=env,capture_output=True,timeout=4)
        assert proc.returncode == 1 and not proc.stdout, (file, proc)


def notes(root):
    env,db=private(root)
    txt=root/'Tree.txt'
    txt.write_text('\n\n'.join(f'Grove {i:03} — three willow trees.' for i in range(88)),encoding='utf-8')
    run(APP,root,env,[txt],[(None,'Grove 000'),(' b','Bookmark saved'),
        ('a','Selection'),('Orchard 👩🏽\u200d🔬'+BS+'🌙\r','Note saved'),('H','Orchard 🌙'),
        ('a','Orchard 🌙'),('\x15New note\r','Note saved'),('H','New note'),
        (CTRLK+'open selection\r','Annotation 1/1'),('m','Bookmarks'),(DEL,'Entry removed'),
        (ESC,'Grove 014'),('/Grove 03','10 matches'),('\r','1/10'),('n','2/10'),('N','1/10'),
        (BS+BS+BS,'Grove 014'),('H','New note'),(DEL,'Entry removed'),(ESC,'Grove 014')],size=(37,124))
    book, = library(db)['books']
    assert not book['marks'] and book['at']['block'] == 14, book


def preferences(root):
    env,db=private(root)
    run(APP,root,env,[SAMPLE],[(None,'CONTENTS'),(',', 'Text width'),(RIGHT,'74 columns'),
        (DOWN+RIGHT,'4 columns'),(DOWN+RIGHT,'2 blank lines'),(DOWN+RIGHT,'1 column'),
        (DOWN+RIGHT,'2×'),(DOWN+RIGHT,'Parchment'),(DOWN+RIGHT,'List'),(DOWN+RIGHT,'Off'),
        (ESC,'CONTENTS'),('f','Leave focus')],size=(37,124))
    saved = library(db)
    keys='width margin gap indent leading palette grid catalogue focus'.split()
    assert [saved[k] for k in keys] == [74,4,2,1,2,1,0,0,1],saved
    run(APP,root,env,[],[(None,'Leave focus'),(',G','Restore defaults'), ('\r','72 columns'),
       (ESC,'CONTENTS')],size=(37,124))
    saved = library(db)
    assert [saved[k] for k in keys] == [72,3,1,0,1,0,1,1,0],saved


def bulk(root):
    env,db=private(root)
    def go(args,steps): return run(APP,root,env,args,steps,size=(37,124))
    for i in range(3):
        path=root/f'Volume {i}.txt'
        path.write_text(f'A chapter about topic {i}.',encoding='utf-8')
        go([path],[(None,f'topic {i}')])
    go(['--library'],[(None,'All books'),('v','Grid'),(' ','1 selected'),('j ','2 selected'),
        (CTRLK+'mark finished','Mark as finished'),('\r','Marked finished')])
    state = library(db)
    assert [v['finished'] for v in state['books']] == [1,1,0],state
    go(['--library'],[(None,'All books'),(ESC+'[Z','Finished'),(' ','1 selected'),('j ','2 selected'),
        (CTRLK+'mark unread\r','Reset progress for 2'), ('j\r','Marked unread')])
    assert not any(v['finished'] or v['hidden'] for v in library(db)['books'])


def search(root):
    env,db=private(root)
    source=root/'needle.txt'
    source.write_text('A needle and a haystack.\n\n'*520,encoding='utf-8')
    go=lambda args,steps: run(APP,root,env,args,steps,size=(37,124))
    go([source],[(None,'haystack'), ('/needle','500 matches'), ('\r','1/500')])
    path=root/'Other.txt'; path.write_text('Elsewhere.',encoding='utf-8')
    go([path],[(None,'Elsewhere.'), ('s','Search all books'), ('not found\x15haystack','needle'),
        (CTRLK+'open selection','Open selection'), ('\r','1/500')])
    assert library(db)['books'][0]['path']==str(source)


with tempfile.TemporaryDirectory(prefix='ae-check-') as tmp:
    for case in (archive, notes, preferences, bulk, search):
        case(Path(tmp)/case.__name__)
        print(f'Scenario {case.__name__}: passed',flush=True)
