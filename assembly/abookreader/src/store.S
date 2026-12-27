#include "abi.inc"

/* Main-thread shelf. A Volume owns a little more storage than its public ABI:
 * identity, last-opened order and the last committed mutable fields. Indexing
 * only changes the in-memory shelf. db_save batches discoveries and UI changes
 * in one SQLite transaction. Losing the write race disables this snapshot. */
.equ VX_DIGEST, V_SIZE
.equ VX_OPENED, V_SIZE+8
.equ VX_DIRTY,  V_SIZE+16
.equ VX_SAVED,  V_SIZE+24
.equ VX_SIZE,   V_SIZE+48
.equ SQL_ROW,100
.equ SQL_DONE,101

.section .bss
.align 8
.Ldb:         .zero 8
.Lprogress:   .zero 8
.Lpublished:  .zero 8
.Lpub_stamp:  .zero 8
.Lrevision:   .zero 8
.Llast_id:    .zero 8
.Llast_added: .zero 8
.Llast_open:  .zero 8
.Lenabled:    .zero 4

.section .rodata
.Lxdg:          .asciz "XDG_DATA_HOME"
.Lhome:         .asciz "HOME"
.Lhome_subdir:  .asciz ".local/share/aebookreader"
.Lsubdir:       .asciz "aebookreader"
.Ldb_name:      .asciz "library.db"
.Lexport_name:  .asciz "progress.json"
.Ltemp_suffix:  .asciz ".XXXXXX"
.Lsample:       .asciz "/assets/the-wind-in-the-willows.epub"
.Lempty:        .asciz ""
.Lpragmas:      .asciz "PRAGMA trusted_schema=OFF; PRAGMA foreign_keys=ON; BEGIN IMMEDIATE"
.Lbegin:        .asciz "BEGIN IMMEDIATE"
.Lcommit:       .asciz "COMMIT"
.Lrollback:     .asciz "ROLLBACK"
.Lversion:      .asciz "PRAGMA user_version"
.Ldata_version: .asciz "PRAGMA data_version"
.Lcount_schema: .asciz "SELECT count(*) FROM sqlite_schema"
/* The version alone isn't sufficient grounds to write an existing database.
 * Require the four real, strict tables, with no third-party triggers. */
.Lcheck_schema:
    .ascii "SELECT count(*) FROM pragma_table_list WHERE schema='main' AND type='table' AND strict=1 "
    .ascii "AND name IN ('books','marks','prefs','roots') "
    .asciz "AND NOT EXISTS(SELECT 1 FROM sqlite_schema WHERE type='trigger')"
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
#define BOOK_COLUMNS "id,path,title,author,thumb,chapter,block,offset,start_chapter,start_block,start_offset,percent,finished,hidden,added,stamp,digest,opened"
#define MARK_COLUMNS "chapter,block,offset,[end],label,note"
#define PREF_COLUMNS "width,margin,gap,indent,leading,palette,grid,catalogue,focus"
.Lread_books:
    .ascii "SELECT "
    .ascii BOOK_COLUMNS
    .asciz " FROM books ORDER BY opened DESC,id"
.Lread_roots:   .asciz "SELECT path FROM roots ORDER BY rowid"
.Lread_prefs:
    .ascii "SELECT "
    .ascii PREF_COLUMNS
    .asciz " FROM prefs WHERE id=1"
.Lread_marks:
    .ascii "SELECT "
    .ascii MARK_COLUMNS
    .asciz " FROM marks WHERE book_id=? ORDER BY seq"
.Lwrite_book:
    .ascii "INSERT INTO books("
    .ascii BOOK_COLUMNS
    .ascii ") VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET "
    .ascii "path=excluded.path,title=excluded.title,author=excluded.author,thumb=excluded.thumb,"
    .ascii "chapter=excluded.chapter,block=excluded.block,offset=excluded.offset,"
    .ascii "start_chapter=excluded.start_chapter,start_block=excluded.start_block,start_offset=excluded.start_offset,"
    .ascii "percent=excluded.percent,finished=excluded.finished,hidden=excluded.hidden,"
    .asciz "added=excluded.added,stamp=excluded.stamp,digest=excluded.digest,opened=excluded.opened"
.Lwrite_prefs:
    .ascii "INSERT OR REPLACE INTO prefs(id,"
    .ascii PREF_COLUMNS
    .asciz ") VALUES(1,?,?,?,?,?,?,?,?,?)"
.Lclear_roots: .asciz "DELETE FROM roots"
.Lwrite_root:  .asciz "INSERT INTO roots(path) VALUES(?) ON CONFLICT(path) DO NOTHING"
.Lclear_marks: .asciz "DELETE FROM marks WHERE book_id=?"
.Lwrite_mark:
    .ascii "INSERT INTO marks("
    .ascii MARK_COLUMNS
    .asciz ",book_id,seq) VALUES(?,?,?,?,?,?,?,?)"
.Lexport_sql:
    .ascii "SELECT json_group_object(path,CASE WHEN finished THEN 100 ELSE percent END) "
    .asciz "FROM (SELECT path,finished,percent FROM books WHERE hidden=0 AND substr(path,1,1)='/' ORDER BY path)"

/* Each descriptor is offset:u16, kind:u8, min:u8, max:u32. Read and bind
 * use the same column order. Paths and strings must be NUL-free UTF-8. */
.equ I32,1
.equ I64,2
.equ TEXT_UTF8,3
.equ ABS_PATH,4
.macro field at, kind=I32, min=0, max=0x7fffffff
    .short \at
    .byte \kind,\min
    .long \max
.endm
.align 8
.Lbook_fields:
    field V_ID,I64,1
    field V_PATH,ABS_PATH,1,1048576
    field V_TITLE,TEXT_UTF8,0,16777216
    field V_AUTHOR,TEXT_UTF8,0,16777216
    field V_THUMB,ABS_PATH,0,1048576
    field V_POS+P_CH
    field V_POS+P_BLOCK
    field V_POS+P_OFF
    field V_START+P_CH
    field V_START+P_BLOCK
    field V_START+P_OFF
    field V_PCT,I32,0,100
    field V_FIN,I32,0,1
    field V_HIDE,I32,0,1
    field V_ADDED,I64
    field V_STAMP,I64
    field VX_DIGEST,TEXT_UTF8,64,64
    field VX_OPENED,I64
    .quad 0
.Lmark_fields:
    field M_POS+P_CH
    field M_POS+P_BLOCK
    field M_POS+P_OFF
    field M_END
    field M_LABEL,TEXT_UTF8,0,16777216
    field M_NOTE,TEXT_UTF8,0,16777216
    .quad 0
.Lroot_fields:
    field 0,ABS_PATH,1,1048576
    .quad 0
.Lpref_fields:
    field T_WIDTH,I32,32,110
    field T_MARGIN,I32,0,10
    field T_GAP,I32,0,3
    field T_INDENT,I32,0,8
    field T_LEAD,I32,1,2
    field T_THEME,I32,0,2
    field T_GRID,I32,0,1
    field T_CATALOG,I32,0,1
    field T_FOCUS,I32,0,1
    .quad 0

.text
/* Five pushes restore 16-byte alignment. Optional local area is a multiple
 * of sixteen. All helpers below use the SysV ABI, including local calls. */
.macro save_regs space=0
    push rbx
    push r12
    push r13
    push r14
    push r15
    .if \space
      sub rsp,\space
    .endif
.endm
.macro restore_regs space=0
    .if \space
      add rsp,\space
    .endif
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.endm
.macro exec_sql label, fail
    lea rdi,[rip+\label]
    call .Lexec
    test eax,eax
    jne \fail
.endm
.macro prepare_sql label, fail
    lea rdi,[rip+\label]
    call .Lprepare
    test rax,rax
    jz \fail
.endm

.Lvolume_free:
    push rbx
    mov rbx,rdi
    mov rdi,[rbx+V_PATH]
    call g_free@PLT
    mov rdi,[rbx+V_TITLE]
    call g_free@PLT
    mov rdi,[rbx+V_AUTHOR]
    call g_free@PLT
    mov rdi,[rbx+V_THUMB]
    call g_free@PLT
    mov rdi,[rbx+VX_DIGEST]
    call g_free@PLT
    mov rdi,rbx
    pop rbx
    jmp g_free@PLT
.Lmark_free:
    push rbx
    mov rbx,rdi
    mov rdi,[rbx+M_LABEL]
    call g_free@PLT
    mov rdi,[rbx+M_NOTE]
    call g_free@PLT
    mov rdi,rbx
    pop rbx
    jmp g_free@PLT
.Lnew_marks:
    lea rdi,[rip+.Lmark_free]
    jmp g_ptr_array_new_with_free_func@PLT

/* sqlite3_exec is used only for constant, parameter-free statements. */
.Lexec:
    mov rsi,rdi
    mov rdi,[rip+.Ldb]
    xor edx,edx
    xor ecx,ecx
    xor r8d,r8d
    jmp sqlite3_exec@PLT
.Lprepare:
    sub rsp,8
    mov rsi,rdi
    mov rdi,[rip+.Ldb]
    mov edx,-1
    mov rcx,rsp
    xor r8d,r8d
    call sqlite3_prepare_v2@PLT
    test eax,eax
    mov eax,0
    cmovz rax,[rsp]
    add rsp,8
    ret

/* Read a nonnegative single integer. -1 is always an error. */
.Lscalar:
    push rbx
    push r12
    sub rsp,8
    mov r12,-1
    call .Lprepare
    test rax,rax
    jz .Lscalar_done
    mov rbx,rax
    mov rdi,rbx
    call sqlite3_step@PLT
    cmp eax,SQL_ROW
    jne .Lscalar_close
    mov rdi,rbx
    xor esi,esi
    call sqlite3_column_int64@PLT
    mov r12,rax
.Lscalar_close:
    mov rdi,rbx
    call sqlite3_finalize@PLT
    test eax,eax
    jz .Lscalar_done
    mov r12,-1
.Lscalar_done:
    mov rax,r12
    add rsp,8
    pop r12
    pop rbx
    ret

/* int read_fields(stmt, destination, descriptor). Owned strings are installed
 * only after validation; callers own even a partially filled destination. */
.Lread_fields:
    save_regs 16
    mov rbx,rdi
    mov r12,rsi
    mov r13,rdx
    xor r14d,r14d
.Lread_column:
    cmp byte ptr [r13+2],0
    je .Lread_fields_ok
    movzx r15d,word ptr [r13]
    add r15,r12
    mov rdi,rbx
    mov esi,r14d
    call sqlite3_column_type@PLT
    mov rdi,rbx
    mov esi,r14d
    cmp byte ptr [r13+2],TEXT_UTF8
    jae .Lread_string
    cmp eax,1                       /* SQLITE_INTEGER */
    jne .Lread_fields_bad
    call sqlite3_column_int64@PLT
    movzx edx,byte ptr [r13+3]
    cmp rax,rdx
    jl .Lread_fields_bad
    cmp byte ptr [r13+2],I64
    jne .Lread_small
    mov [r15],rax
    jmp .Lread_next
.Lread_small:
    mov edx,[r13+4]
    cmp rax,rdx
    ja .Lread_fields_bad
    mov [r15],eax
    jmp .Lread_next
.Lread_string:
    cmp eax,3                       /* SQLITE_TEXT */
    jne .Lread_fields_bad
    call sqlite3_column_text@PLT
    test rax,rax
    jz .Lread_fields_bad
    mov [rsp],rax
    mov rdi,rbx
    mov esi,r14d
    call sqlite3_column_bytes@PLT
    cmp eax,[r13+4]
    ja .Lread_fields_bad
    movzx edx,byte ptr [r13+3]
    cmp eax,edx
    jb .Lread_fields_bad
    mov rdi,[rsp]
    cmp byte ptr [r13+2],ABS_PATH
    jne .Lread_utf8
    test eax,eax
    jz .Lread_utf8
    cmp byte ptr [rdi],'/'
    jne .Lread_fields_bad
.Lread_utf8:
    mov esi,eax
    xor edx,edx
    call g_utf8_validate@PLT
    test eax,eax
    jz .Lread_fields_bad
    mov rdi,[rsp]
    call g_strdup@PLT
    mov [r15],rax
.Lread_next:
    inc r14d
    add r13,8
    jmp .Lread_column
.Lread_fields_ok:
    mov eax,1
    jmp .Lread_fields_end
.Lread_fields_bad:
    xor eax,eax
.Lread_fields_end:
    restore_regs 16

/* int bind_fields(stmt, object, descriptor). SQLITE_STATIC: these buffers
 * stay owned by the shelf until the statement is reset and finalized. */
.Lbind_fields:
    save_regs 16
    mov rbx,rdi
    mov r12,rsi
    mov r13,rdx
    mov r14d,1
.Lbind_column:
    movzx eax,byte ptr [r13+2]
    test eax,eax
    jz .Lbind_ok
    movzx r15d,word ptr [r13]
    add r15,r12
    cmp eax,TEXT_UTF8
    jae .Lbind_string
    cmp eax,I64
    je .Lbind_wide
    mov edx,[r15]
    cmp edx,[r13+4]
    ja .Lbind_bad
    jmp .Lbind_integer
.Lbind_wide:
    mov rdx,[r15]
.Lbind_integer:
    movzx eax,byte ptr [r13+3]
    cmp rdx,rax
    jl .Lbind_bad
    mov rdi,rbx
    mov esi,r14d
    call sqlite3_bind_int64@PLT
    jmp .Lbind_result
.Lbind_string:
    mov r15,[r15]
    test r15,r15
    jnz .Lbind_length
    lea r15,[rip+.Lempty]
.Lbind_length:
    mov rdi,r15
    call strlen@PLT
    mov edx,[r13+4]
    cmp rax,rdx
    ja .Lbind_bad
    movzx edx,byte ptr [r13+3]
    cmp eax,edx
    jb .Lbind_bad
    cmp byte ptr [r13+2],ABS_PATH
    jne .Lbind_text
    test eax,eax
    je .Lbind_text
    cmp byte ptr [r15],'/'
    jne .Lbind_bad
.Lbind_text:
    mov [rsp],eax
    mov rdi,r15
    mov esi,eax
    xor edx,edx
    call g_utf8_validate@PLT
    test eax,eax
    jz .Lbind_bad
    mov ecx,[rsp]
    mov rdi,rbx
    mov esi,r14d
    mov rdx,r15
    xor r8d,r8d
    call sqlite3_bind_text@PLT
.Lbind_result:
    test eax,eax
    jne .Lbind_bad
    add r13,8
    inc r14d
    jmp .Lbind_column
.Lbind_ok:
    mov eax,1
    jmp .Lbind_end
.Lbind_bad:
    xor eax,eax
.Lbind_end:
    restore_regs 16

/* int load_rows(owned stmt, array, struct size or 0 for char*, descriptor) */
.Lload_rows:
    save_regs 16
    mov rbx,rdi
    mov r12,rsi
    mov r13d,edx
    mov r14,rcx
.Lload_step:
    mov rdi,rbx
    call sqlite3_step@PLT
    cmp eax,SQL_DONE
    je .Lload_complete
    cmp eax,SQL_ROW
    jne .Lload_fail
    cmp dword ptr [r12+PA_LEN],1000000
    jae .Lload_fail
    test r13d,r13d
    jz .Lload_root
    mov edi,r13d
    call g_malloc0@PLT
    mov r15,rax
    mov rdi,r12
    mov rsi,rax
    call g_ptr_array_add@PLT
    mov rdi,rbx
    mov rsi,r15
    mov rdx,r14
    call .Lread_fields
    test eax,eax
    jz .Lload_fail
    jmp .Lload_step
.Lload_root:
    mov rdi,rbx
    mov rsi,rsp
    mov rdx,r14
    call .Lread_fields
    test eax,eax
    jz .Lload_fail
    mov rdi,r12
    mov rsi,[rsp]
    call g_ptr_array_add@PLT
    jmp .Lload_step
.Lload_complete:
    mov rdi,rbx
    call sqlite3_finalize@PLT
    test eax,eax
    sete al
    movzx eax,al
    jmp .Lload_end
.Lload_fail:
    mov rdi,rbx
    call sqlite3_finalize@PLT
    xor eax,eax
.Lload_end:
    restore_regs 16

/* Snapshot the public, mutable state, only after a successful commit. */
.Lremember:
    mov rax,[rdi+V_POS]
    mov [rdi+VX_SAVED],rax
    mov eax,[rdi+V_POS+8]
    mov [rdi+VX_SAVED+8],eax
    mov rax,[rdi+V_PCT]
    mov [rdi+VX_SAVED+12],rax
    mov eax,[rdi+V_HIDE]
    mov [rdi+VX_SAVED+20],eax
    mov dword ptr [rdi+VX_DIRTY],0
    ret

/* No implicit save on shutdown or after an incomplete load. */
.Lclose_handle:
    mov dword ptr [rip+.Lenabled],0
    xor eax,eax
    xchg rax,[rip+.Ldb]
    mov rdi,rax
    jmp sqlite3_close_v2@PLT

.globl db_close
.type db_close,@function
db_close:
    sub rsp,8
    call .Lclose_handle
    mov qword ptr [rip+curvol],0
    .irp array,volumes,roots,marks
      xor edi,edi
      xchg rdi,[rip+\array]
      test rdi,rdi
      je 1f
      call g_ptr_array_unref@PLT
1:
    .endr
    xor edi,edi
    xchg rdi,[rip+.Lprogress]
    call g_free@PLT
    xor edi,edi
    xchg rdi,[rip+.Lpublished]
    call g_free@PLT
    add rsp,8
    ret
.size db_close,.-db_close

/* Build the XDG directory without consulting a login database or accepting
 * relative XDG values. Precreate the file 0600 before SQLite opens it. */
.Lopen_handle:
    save_regs 144
    lea rdi,[rip+.Lxdg]
    call getenv@PLT
    lea rsi,[rip+.Lsubdir]
    test rax,rax
    jz .Luse_home
    cmp byte ptr [rax],'/'
    je .Ljoin_dir
.Luse_home:
    lea rdi,[rip+.Lhome]
    call getenv@PLT
    test rax,rax
    jz .Lopen_fail
    cmp byte ptr [rax],'/'
    jne .Lopen_fail
    lea rsi,[rip+.Lhome_subdir]
.Ljoin_dir:
    mov rdi,rax
    xor edx,edx
    xor eax,eax
    call g_build_filename@PLT
    mov rbx,rax
    mov rdi,rbx
    mov esi,0700
    call g_mkdir_with_parents@PLT
    test eax,eax
    jne .Ldir_fail
    /* SQLite NOFOLLOW checks all path components. Resolve the existing
     * data directory, not the database leaf, for symlinked home folders. */
    mov rdi,rbx
    xor esi,esi
    call realpath@PLT
    test rax,rax
    jz .Ldir_fail
    mov rdi,rbx
    mov rbx,rax
    call g_free@PLT
    mov rdi,rbx
    lea rsi,[rip+.Lexport_name]
    xor edx,edx
    xor eax,eax
    call g_build_filename@PLT
    mov [rip+.Lprogress],rax
    mov rdi,rbx
    lea rsi,[rip+.Ldb_name]
    xor edx,edx
    xor eax,eax
    call g_build_filename@PLT
    mov r12,rax
    mov rdi,rbx
    call g_free@PLT
    mov rdi,r12
    mov esi,0xa0842                 /* RDWR|CREAT|NONBLOCK|NOFOLLOW|CLOEXEC */
    mov edx,0600
    xor eax,eax
    call open@PLT
    test eax,eax
    js .Lpath_fail
    mov ebx,eax
    mov edi,eax
    mov rsi,rsp
    call fstat@PLT
    test eax,eax
    jne .Lfd_fail
    mov eax,[rsp+24]
    and eax,0xf000
    cmp eax,0x8000
    jne .Lfd_fail
    cmp qword ptr [rsp+16],1        /* Never chmod a hard-linked file. */
    jne .Lfd_fail
    call geteuid@PLT
    cmp eax,[rsp+28]
    jne .Lfd_fail
    mov eax,[rsp+24]
    and eax,07777
    cmp eax,0600
    je .Lfd_private
    mov edi,ebx
    mov esi,0600
    call fchmod@PLT
    test eax,eax
    jne .Lfd_fail
.Lfd_private:
    mov edi,ebx
    call close@PLT
    test eax,eax
    jne .Lpath_fail
    mov rdi,r12
    lea rsi,[rip+.Ldb]
    mov edx,0x1000006               /* READWRITE | CREATE | NOFOLLOW */
    xor ecx,ecx
    call sqlite3_open_v2@PLT
    mov ebx,eax
    mov rdi,r12
    call g_free@PLT
    test ebx,ebx
    jne .Lopen_fail
    mov rdi,[rip+.Ldb]
    mov esi,3000
    call sqlite3_busy_timeout@PLT
    test eax,eax
    jne .Lopen_fail
    mov eax,1
    jmp .Lopen_done
.Ldir_fail:
    mov rdi,rbx
    call g_free@PLT
    jmp .Lopen_fail
.Lfd_fail:
    mov edi,ebx
    call close@PLT
.Lpath_fail:
    mov rdi,r12
    call g_free@PLT
.Lopen_fail:
    xor eax,eax
.Lopen_done:
    restore_regs 144

.globl db_init
.type db_init,@function
db_init:
    save_regs 48
    mov qword ptr [rip+.Llast_id],0
    mov qword ptr [rip+.Llast_added],0
    mov qword ptr [rip+.Llast_open],0
    lea rdi,[rip+.Lvolume_free]
    call g_ptr_array_new_with_free_func@PLT
    mov [rip+volumes],rax
    mov rdi,[rip+g_free@GOTPCREL]
    call g_ptr_array_new_with_free_func@PLT
    mov [rip+roots],rax
    call .Lnew_marks
    mov [rip+marks],rax
    call .Lopen_handle
    test eax,eax
    jz .Linit_fail
    exec_sql .Lpragmas,.Linit_fail
    lea rdi,[rip+.Lversion]
    call .Lscalar
    cmp rax,1
    je .Lschema_ready
    test rax,rax
    jne .Linit_fail
    lea rdi,[rip+.Lcount_schema]
    call .Lscalar
    test rax,rax
    jne .Linit_fail
    exec_sql .Lschema,.Linit_fail
.Lschema_ready:
    lea rdi,[rip+.Lcheck_schema]
    call .Lscalar
    cmp rax,4
    jne .Linit_fail
    prepare_sql .Lread_books,.Linit_fail
    mov rdi,rax
    mov rsi,[rip+volumes]
    mov edx,VX_SIZE
    lea rcx,[rip+.Lbook_fields]
    call .Lload_rows
    test eax,eax
    jz .Linit_fail
    mov r12,[rip+volumes]
    xor ebx,ebx
.Linit_book:
    cmp ebx,[r12+PA_LEN]
    jae .Linit_roots
    mov rax,[r12+PA_DATA]
    mov rdi,[rax+rbx*8]
    mov rax,[rdi+V_ID]
    cmp rax,[rip+.Llast_id]
    cmovb rax,[rip+.Llast_id]
    mov [rip+.Llast_id],rax
    mov rax,[rdi+V_ADDED]
    cmp rax,[rip+.Llast_added]
    cmovb rax,[rip+.Llast_added]
    mov [rip+.Llast_added],rax
    mov rax,[rdi+VX_OPENED]
    cmp rax,[rip+.Llast_open]
    cmovb rax,[rip+.Llast_open]
    mov [rip+.Llast_open],rax
    call .Lremember
    inc ebx
    jmp .Linit_book
.Linit_roots:
    prepare_sql .Lread_roots,.Linit_fail
    mov rdi,rax
    mov rsi,[rip+roots]
    xor edx,edx
    lea rcx,[rip+.Lroot_fields]
    call .Lload_rows
    test eax,eax
    jz .Linit_fail
    prepare_sql .Lread_prefs,.Linit_fail
    mov rbx,rax
    mov rdi,rbx
    call sqlite3_step@PLT
    xor r12d,r12d
    cmp eax,SQL_DONE
    je .Linit_prefs_done
    cmp eax,SQL_ROW
    jne .Linit_bad_prefs
    mov rdi,rbx
    mov rsi,rsp
    lea rdx,[rip+.Lpref_fields]
    call .Lread_fields
    test eax,eax
    jz .Linit_bad_prefs
    mov r12d,1
.Linit_prefs_done:
    mov rdi,rbx
    call sqlite3_finalize@PLT
    test eax,eax
    jne .Linit_fail
    lea rdi,[rip+.Ldata_version]
    call .Lscalar
    test rax,rax
    js .Linit_fail
    mov [rip+.Lrevision],rax
    exec_sql .Lcommit,.Linit_fail
    test r12d,r12d
    jz .Linit_ok
    mov rsi,rsp
    lea rdi,[rip+prefs]
    mov ecx,T_SIZE/4
    rep movsd
.Linit_ok:
    mov dword ptr [rip+.Lenabled],1
    mov eax,1
    jmp .Linit_done
.Linit_bad_prefs:
    mov rdi,rbx
    call sqlite3_finalize@PLT
.Linit_fail:
    call .Lclose_handle              /* rollback, leave usable empty arrays */
    mov rdi,[rip+volumes]
    xor esi,esi
    call g_ptr_array_set_size@PLT
    mov rdi,[rip+roots]
    xor esi,esi
    call g_ptr_array_set_size@PLT
    xor eax,eax
.Linit_done:
    restore_regs 48
.size db_init,.-db_init

/* Find the strongest match: same content AND path first; otherwise only
 * reconnect a record with matching content whose former file is ENOENT.
 * In particular a permission failure isn't a move and a live copy can't
 * acquire its sibling's private notes. The sample is its own namespace. */
.Lfind_volume:
    save_regs 160
    mov r12,rdi
    mov r13,rsi
    lea rsi,[rip+.Lsample]
    call g_str_has_suffix@PLT
    mov [rsp+144],eax
    mov r14,[rip+volumes]
    xor r15d,r15d
    xor ebx,ebx
.Lcandidate:
    cmp ebx,[r14+PA_LEN]
    jae .Lcandidate_end
    mov rax,[r14+PA_DATA]
    mov rax,[rax+rbx*8]
    inc ebx
    mov [rsp+152],rax
    mov rdi,[rax+VX_DIGEST]
    mov rsi,r13
    call strcmp@PLT
    test eax,eax
    jne .Lcandidate
    mov rax,[rsp+152]
    mov rdi,[rax+V_PATH]
    mov rsi,r12
    call strcmp@PLT
    test eax,eax
    je .Lexact_volume
    test r15,r15
    jne .Lcandidate
    mov rax,[rsp+152]
    mov rdi,[rax+V_PATH]
    lea rsi,[rip+.Lsample]
    call g_str_has_suffix@PLT
    cmp eax,[rsp+144]
    jne .Lcandidate
    mov rax,[rsp+152]
    mov rdi,[rax+V_PATH]
    mov rsi,rsp
    call stat@PLT
    test eax,eax
    jz .Lcandidate
    call __errno_location@PLT
    cmp dword ptr [rax],2           /* ENOENT */
    jne .Lcandidate
    mov r15,[rsp+152]
    jmp .Lcandidate
.Lexact_volume:
    mov r15,[rsp+152]
.Lcandidate_end:
    mov rax,r15
    restore_regs 160

/* Load into a new array so an error never discards the active book's marks. */
.Lmarks_for_id:
    save_regs
    mov r12,rdi
    call .Lnew_marks
    mov rbx,rax
    test r12,r12
    je .Lmarks_ok
    cmp dword ptr [rip+.Lenabled],0
    je .Lmarks_ok
    prepare_sql .Lread_marks,.Lmarks_fail
    mov r13,rax
    mov rdi,rax
    mov esi,1
    mov rdx,r12
    call sqlite3_bind_int64@PLT
    test eax,eax
    jne .Lmarks_bad_bind
    mov rdi,r13
    mov rsi,rbx
    mov edx,M_SIZE
    lea rcx,[rip+.Lmark_fields]
    call .Lload_rows
    test eax,eax
    jz .Lmarks_fail
.Lmarks_ok:
    mov rax,rbx
    jmp .Lmarks_end
.Lmarks_bad_bind:
    mov rdi,r13
    call sqlite3_finalize@PLT
.Lmarks_fail:
    mov rdi,rbx
    call g_ptr_array_unref@PLT
    mov dword ptr [rip+.Lenabled],0
    xor eax,eax
.Lmarks_end:
    restore_regs

/* Copy before freeing the old storage; callers may pass the same string. */
.Lreplace_string:
    push rbx
    mov rbx,rdi
    mov rdi,rsi
    call g_strdup@PLT
    mov rdi,[rbx]
    mov [rbx],rax
    pop rbx
    jmp g_free@PLT

/* UI thread only. Accept an owned cache path after a deferred startup
 * thumbnail completes; save even if a checkpoint already happened. */
.globl fast_store_thumb
.hidden fast_store_thumb
.type fast_store_thumb,@function
fast_store_thumb:
    mov rax,[rip+curvol]
    mov rsi,[rax+V_THUMB]
    mov [rax+V_THUMB],rdi
    mov dword ptr [rax+VX_DIRTY],1
    mov rdi,rsi
    sub rsp,8
    call g_free@PLT
    add rsp,8
    jmp changed@PLT
.size fast_store_thumb,.-fast_store_thumb

.globl db_enter
.type db_enter,@function
db_enter:
    save_regs 16
    mov r12,rdi                     /* Book */
    mov r13,rsi                     /* thumbnail */
    mov r14d,edx                    /* opening, not scanning */
    test rdi,rdi
    jz .Lenter_fail
    mov rax,[r12+B_PATH]
    test rax,rax
    jz .Lenter_fail
    cmp byte ptr [rax],'/'
    jne .Lenter_fail
    call store_digest
    test rax,rax
    jz .Lenter_fail
    mov r15,rax
    mov rdi,[r12+B_PATH]
    mov rsi,r15
    call .Lfind_volume
    mov rbx,rax
    test r14d,r14d
    jz .Lenter_place
    xor edi,edi
    test rbx,rbx
    jz .Lempty_marks
    mov rdi,[rbx+V_ID]
.Lempty_marks:
    call .Lmarks_for_id
    test rax,rax
    jz .Lenter_bad_marks
    mov [rsp],rax
.Lenter_place:
    test rbx,rbx
    jnz .Lchange_metadata
    mov edi,VX_SIZE
    call g_malloc0@PLT
    mov rbx,rax
    inc qword ptr [rip+.Llast_id]
    mov rax,[rip+.Llast_id]
    mov [rbx+V_ID],rax
    inc qword ptr [rip+.Llast_added]
    mov rax,[rip+.Llast_added]
    mov [rbx+V_ADDED],rax
    mov rax,[r12+B_START]
    mov [rbx+V_POS],rax
    mov eax,[r12+B_START+8]
    mov [rbx+V_POS+8],eax
    mov rdi,[rip+volumes]
    mov rsi,rbx
    call g_ptr_array_add@PLT
.Lchange_metadata:
    mov dword ptr [rbx+VX_DIRTY],1
    mov rdi,[rbx+VX_DIGEST]
    mov [rbx+VX_DIGEST],r15
    call g_free@PLT
    mov rax,[r12+B_START]
    mov [rbx+V_START],rax
    mov eax,[r12+B_START+8]
    mov [rbx+V_START+8],eax
    lea rdi,[rbx+V_PATH]
    mov rsi,[r12+B_PATH]
    call .Lreplace_string
    lea rdi,[rbx+V_TITLE]
    mov rsi,[r12+B_TITLE]
    call .Lreplace_string
    lea rdi,[rbx+V_AUTHOR]
    mov rsi,[r12+B_AUTHOR]
    call .Lreplace_string
    test r13,r13
    jz .Lno_thumbnail
    cmp byte ptr [r13],0
    jne .Lset_thumbnail
.Lno_thumbnail:
    cmp qword ptr [rbx+V_THUMB],0
    jne .Lthumb_ok
    lea r13,[rip+.Lempty]
.Lset_thumbnail:
    lea rdi,[rbx+V_THUMB]
    mov rsi,r13
    call .Lreplace_string
.Lthumb_ok:
    mov rdi,[rbx+V_PATH]
    call file_stamp@PLT
    mov [rbx+V_STAMP],rax

    /* An unrelated replacement at the same path gets a fresh row. Hide but
     * never delete the old row, even if that is still the open book. */
    mov r12,[rip+volumes]
    xor r13d,r13d
.Lfind_others:
    cmp r13d,[r12+PA_LEN]
    jae .Lothers_done
    mov rax,[r12+PA_DATA]
    mov r15,[rax+r13*8]
    cmp r15,rbx
    jne .Lother_book
    mov [rsp+8],r13
    jmp .Lother_next
.Lother_book:
    mov rdi,[r15+V_PATH]
    mov rsi,[rbx+V_PATH]
    call strcmp@PLT
    test eax,eax
    jne .Lother_next
    mov dword ptr [r15+V_HIDE],1
.Lother_next:
    inc r13d
    jmp .Lfind_others
.Lothers_done:
    test r14d,r14d
    jz .Lentered
    inc qword ptr [rip+.Llast_open]
    mov rax,[rip+.Llast_open]
    mov [rbx+VX_OPENED],rax
    mov dword ptr [rbx+V_HIDE],0
    /* Move only the pointers; callers may still hold any Volume*. */
    mov r13,[r12+PA_DATA]
    mov rdx,[rsp+8]
    shl rdx,3
    lea rdi,[r13+8]
    mov rsi,r13
    call memmove@PLT
    mov [r13],rbx
    mov rdi,[rip+marks]
    mov rax,[rsp]
    mov [rip+marks],rax
    call g_ptr_array_unref@PLT
.Lentered:
    mov rax,rbx
    jmp .Lenter_end
.Lenter_bad_marks:
    mov rdi,r15
    call g_free@PLT
.Lenter_fail:
    xor eax,eax
.Lenter_end:
    restore_regs 16
.size db_enter,.-db_enter

/* Write a whole array with a single prepared statement, resetting between
 * rows. Skip stable volumes entirely, including their title/path bindings. */
.equ WRITE_BOOKS,1
.equ WRITE_ROOTS,2
.equ WRITE_MARKS,3
.Lwrite_rows:
    save_regs
    mov rbx,rdi                     /* owned statement */
    mov r12,rsi                     /* GPtrArray */
    mov r13,rdx                     /* fields */
    mov r14d,ecx                    /* mode */
    xor r15d,r15d
.Lwrite_row:
    cmp r15d,[r12+PA_LEN]
    jae .Lwrite_complete
    mov rax,[r12+PA_DATA]
    lea rsi,[rax+r15*8]
    cmp r14d,WRITE_ROOTS
    je .Lwrite_bind
    mov rsi,[rsi]
    cmp r14d,WRITE_BOOKS
    jne .Lwrite_bind
    cmp dword ptr [rsi+VX_DIRTY],0
    jne .Lwrite_bind
    mov rax,[rsi+V_POS]
    cmp rax,[rsi+VX_SAVED]
    jne .Lwrite_bind
    mov eax,[rsi+V_POS+8]
    cmp eax,[rsi+VX_SAVED+8]
    jne .Lwrite_bind
    mov rax,[rsi+V_PCT]
    cmp rax,[rsi+VX_SAVED+12]
    jne .Lwrite_bind
    mov eax,[rsi+V_HIDE]
    cmp eax,[rsi+VX_SAVED+20]
    je .Lwrite_next
.Lwrite_bind:
    mov rdi,rbx
    mov rdx,r13
    call .Lbind_fields
    test eax,eax
    jz .Lwrite_failed
    cmp r14d,WRITE_MARKS
    jne .Lwrite_step
    mov rdi,rbx
    mov esi,7
    mov rax,[rip+curvol]
    mov rdx,[rax+V_ID]
    call sqlite3_bind_int64@PLT
    test eax,eax
    jne .Lwrite_failed
    mov rdi,rbx
    mov esi,8
    mov rdx,r15
    call sqlite3_bind_int64@PLT
    test eax,eax
    jne .Lwrite_failed
.Lwrite_step:
    mov rdi,rbx
    call sqlite3_step@PLT
    cmp eax,SQL_DONE
    jne .Lwrite_failed
    mov rdi,rbx
    call sqlite3_reset@PLT
    test eax,eax
    jne .Lwrite_failed
.Lwrite_next:
    inc r15d
    jmp .Lwrite_row
.Lwrite_complete:
    mov rdi,rbx
    call sqlite3_finalize@PLT
    test eax,eax
    sete al
    movzx eax,al
    jmp .Lwrite_done
.Lwrite_failed:
    mov rdi,rbx
    call sqlite3_finalize@PLT
    xor eax,eax
.Lwrite_done:
    restore_regs

/* Replace via a fresh 0600 sibling, never inheriting old permissions or
 * following a symlink at the export path. A failed write leaves the previous
 * export intact. The SQLite database remains the authoritative copy. */
.Lwrite_progress:
    save_regs
    mov r12,rdi
    mov r13,rsi
    mov rdi,rsi
    call strlen@PLT
    mov r14,rax
    mov rdi,r12
    lea rsi,[rip+.Ltemp_suffix]
    xor edx,edx
    xor eax,eax
    call g_strconcat@PLT
    mov rbx,rax
    mov rdi,rax
    mov esi,0x80002                  /* O_RDWR | O_CLOEXEC */
    mov edx,0600
    call g_mkstemp_full@PLT
    test eax,eax
    js .Ltemp_fail
    mov r15d,eax
    mov edi,eax
    mov esi,0600
    call fchmod@PLT
    test eax,eax
    jne .Ltemp_close
.Ltemp_write:
    mov edi,r15d
    mov rsi,r13
    mov rdx,r14
    call write@PLT
    test rax,rax
    js .Ltemp_interrupted
    jz .Ltemp_close
    add r13,rax
    sub r14,rax
    jnz .Ltemp_write
    mov edi,r15d
    call fsync@PLT
    test eax,eax
    jne .Ltemp_close
    mov edi,r15d
    call close@PLT
    test eax,eax
    jne .Ltemp_unlink
    mov rdi,rbx
    mov rsi,r12
    call rename@PLT
    test eax,eax
    jne .Ltemp_unlink
    mov rdi,rbx
    call g_free@PLT
    mov eax,1
    jmp .Ltemp_done
.Ltemp_interrupted:
    call __errno_location@PLT
    cmp dword ptr [rax],4            /* EINTR */
    je .Ltemp_write
.Ltemp_close:
    mov edi,r15d
    call close@PLT
.Ltemp_unlink:
    mov rdi,rbx
    call unlink@PLT
.Ltemp_fail:
    mov rdi,rbx
    call g_free@PLT
    xor eax,eax
.Ltemp_done:
    restore_regs

/* The catalogue sees only committed, non-hidden absolute paths. SQLite's
 * JSON aggregate handles arbitrary quoted paths and Unicode without building
 * dynamic SQL. */
.Lpublish:
    save_regs 144
    prepare_sql .Lexport_sql,.Lpublish_fail
    mov rbx,rax
    mov rdi,rbx
    call sqlite3_step@PLT
    cmp eax,SQL_ROW
    jne .Lpublish_bad_stmt
    mov rdi,rbx
    xor esi,esi
    call sqlite3_column_text@PLT
    test rax,rax
    jz .Lpublish_bad_stmt
    mov rdi,rax
    call g_strdup@PLT
    mov r12,rax
    mov rdi,rbx
    call sqlite3_finalize@PLT
    test eax,eax
    jne .Lpublish_free
    mov rdi,[rip+.Lpublished]
    test rdi,rdi
    jz .Lpublish_new
    mov rsi,r12
    call strcmp@PLT
    test eax,eax
    jne .Lpublish_new
    mov rdi,[rip+.Lprogress]
    mov rsi,rsp
    call lstat@PLT
    test eax,eax
    jne .Lpublish_new
    mov eax,[rsp+24]
    and eax,0xffff
    cmp eax,0100600
    jne .Lpublish_new
    mov rdi,[rip+.Lprogress]
    call file_stamp@PLT
    test rax,rax
    jz .Lpublish_new
    cmp rax,[rip+.Lpub_stamp]
    jne .Lpublish_new
    mov rdi,r12
    call g_free@PLT
    jmp .Lpublish_ok
.Lpublish_new:
    mov rdi,[rip+.Lprogress]
    mov rsi,r12
    call .Lwrite_progress
    test eax,eax
    jz .Lpublish_free
    mov rdi,[rip+.Lpublished]
    mov [rip+.Lpublished],r12
    call g_free@PLT
    mov rdi,[rip+.Lprogress]
    call file_stamp@PLT
    mov [rip+.Lpub_stamp],rax
.Lpublish_ok:
    mov eax,1
    jmp .Lpublish_end
.Lpublish_bad_stmt:
    mov rdi,rbx
    call sqlite3_finalize@PLT
    jmp .Lpublish_fail
.Lpublish_free:
    mov rdi,r12
    call g_free@PLT
.Lpublish_fail:
    xor eax,eax
.Lpublish_end:
    restore_regs 144

.macro write_array sql, array, layout, kind
    prepare_sql \sql,.Lsave_rollback
    mov rdi,rax
    mov rsi,[rip+\array]
    lea rdx,[rip+\layout]
    mov ecx,\kind
    call .Lwrite_rows
    test eax,eax
    jz .Lsave_rollback
.endm

/* data_version changes only for commits from OTHER connections. Check
 * while holding the write reservation, before replacing any marks. Reject
 * a database replaced by a rename, even though its original fd is valid. */
.macro begin_current
    exec_sql .Lbegin,.Lsave_fail
    lea rdi,[rip+.Ldata_version]
    call .Lscalar
    cmp rax,[rip+.Lrevision]
    jne .Lsave_rollback
    mov rdi,[rip+.Ldb]
    xor esi,esi
    mov edx,20                      /* SQLITE_FCNTL_HAS_MOVED */
    mov rcx,rsp
    call sqlite3_file_control@PLT
    test eax,eax
    jne .Lsave_rollback
    cmp dword ptr [rsp],0
    jne .Lsave_rollback
.endm

.globl db_save
.type db_save,@function
db_save:
    save_regs 16
    cmp dword ptr [rip+.Lenabled],0
    je .Lsave_fail
    begin_current
    write_array .Lwrite_book,volumes,.Lbook_fields,WRITE_BOOKS
    prepare_sql .Lwrite_prefs,.Lsave_rollback
    mov rbx,rax
    mov rdi,rbx
    lea rsi,[rip+prefs]
    lea rdx,[rip+.Lpref_fields]
    call .Lbind_fields
    test eax,eax
    jz .Lsave_bad_stmt
    mov rdi,rbx
    call sqlite3_step@PLT
    cmp eax,SQL_DONE
    jne .Lsave_bad_stmt
    mov rdi,rbx
    call sqlite3_finalize@PLT
    test eax,eax
    jne .Lsave_rollback
    exec_sql .Lclear_roots,.Lsave_rollback
    write_array .Lwrite_root,roots,.Lroot_fields,WRITE_ROOTS
    cmp qword ptr [rip+curvol],0
    je .Lsave_commit
    prepare_sql .Lclear_marks,.Lsave_rollback
    mov rbx,rax
    mov rdi,rbx
    mov esi,1
    mov rax,[rip+curvol]
    mov rdx,[rax+V_ID]
    call sqlite3_bind_int64@PLT
    test eax,eax
    jne .Lsave_bad_stmt
    mov rdi,rbx
    call sqlite3_step@PLT
    cmp eax,SQL_DONE
    jne .Lsave_bad_stmt
    mov rdi,rbx
    call sqlite3_finalize@PLT
    test eax,eax
    jne .Lsave_rollback
    write_array .Lwrite_mark,marks,.Lmark_fields,WRITE_MARKS
.Lsave_commit:
    exec_sql .Lcommit,.Lsave_rollback
    mov rbx,[rip+volumes]
    xor r12d,r12d
.Lsave_record:
    cmp r12d,[rbx+PA_LEN]
    jae .Lsave_publish
    mov rax,[rbx+PA_DATA]
    mov rdi,[rax+r12*8]
    call .Lremember
    inc r12d
    jmp .Lsave_record
.Lsave_publish:
    /* Publish only after commit. Retake the reservation and recheck revision
     * so a slow old writer cannot clobber a newer process's progress file. */
    begin_current
    call .Lpublish
    test eax,eax
    jz .Lsave_rollback
    exec_sql .Lcommit,.Lsave_rollback
    mov eax,1
    jmp .Lsave_end
.Lsave_bad_stmt:
    mov rdi,rbx
    call sqlite3_finalize@PLT
.Lsave_rollback:
    lea rdi,[rip+.Lrollback]
    call .Lexec
.Lsave_fail:
    mov dword ptr [rip+.Lenabled],0
    xor eax,eax
.Lsave_end:
    restore_regs 16
.size db_save,.-db_save
