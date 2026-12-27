/* A bulk SQLite 3 file builder for the reader's four STRICT tables.
 * The input is the private AedDB ABI in deps/abi/sql.md; never modified.
 * Page references and numbers on disk are big-endian. */
.intel_syntax noprefix

.equ PAGE_LOG,  12
.equ PAGE,      1<<PAGE_LOG           /* 4096-byte pages */
.equ MAX_PAGE,  (1<<30)/PAGE          /* 1 GiB, below SQLite's lock page */
.equ MAX_ROWS,  1000000
.equ X_TABLE,   PAGE-35
.equ X_INDEX,   ((PAGE-12)*64/255)-23
.equ MIN_LOCAL, ((PAGE-12)*32/255)-23

/* Per-write context. The second of the two page buffers is for overflow.
 * vec is an array of {row*, uint32_t child, padding}, plus one sentinel. */
.equ W_db,     0
.equ W_buf,    8
.equ W_vec,   16
.equ W_rec,   24
.equ W_fmt,   32
.equ W_cap,   40
.equ W_over,  44
.equ W_fd,    48
.equ W_npg,   52
.equ W_root,  56
.equ W_type,  60
.equ W_size,  64

.macro save locals=0
    push rbx
    push r12
    push r13
    push r14
    push r15
    .if \locals
      sub rsp,\locals
    .endif
.endm
.macro restore locals=0
    .if \locals
      add rsp,\locals
    .endif
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.endm

.section .rodata
/* Record field descriptors in row order:
 * n = integer primary key (serialized NULL), i = integer, r = rowid,
 * t = text, p = path, h = optional thumbnail, d = digest,
 * z = nullable SQL text (only for sqlite_schema). */
.Lf_schema: .asciz "tttiz"
.Lf_books:  .asciz "nptthiiiiiiiiiiidi"
.Lf_marks:  .asciz "iiiiiitt"
.Lf_mindex: .asciz "iir"
.Lf_prefs:  .asciz "niiiiiiiii"
.Lf_roots:  .asciz "p"
.Lf_rindex: .asciz "pr"

.Ltable:  .asciz "table"
.Lindex:  .asciz "index"
.Lbooks:  .asciz "books"
.Lmarks:  .asciz "marks"
.Lprefs:  .asciz "prefs"
.Lroots:  .asciz "roots"
.Lmindex: .asciz "sqlite_autoindex_marks_1"
.Lrindex: .asciz "sqlite_autoindex_roots_1"

/* Exactly the SQL in the reader's store.S, without separators. */
.Lsql_books:
    .ascii "CREATE TABLE books("
    .ascii "id INTEGER PRIMARY KEY, path TEXT NOT NULL, title TEXT NOT NULL, author TEXT NOT NULL, thumb TEXT NOT NULL,"
    .ascii "chapter INTEGER NOT NULL, block INTEGER NOT NULL, offset INTEGER NOT NULL,"
    .ascii "start_chapter INTEGER NOT NULL, start_block INTEGER NOT NULL, start_offset INTEGER NOT NULL,"
    .ascii "percent INTEGER NOT NULL CHECK(percent BETWEEN 0 AND 100), finished INTEGER NOT NULL, hidden INTEGER NOT NULL,"
    .asciz "added INTEGER NOT NULL, stamp INTEGER NOT NULL, digest TEXT NOT NULL, opened INTEGER NOT NULL) STRICT"
.Lsql_marks:
    .ascii "CREATE TABLE marks(book_id INTEGER NOT NULL REFERENCES books(id), seq INTEGER NOT NULL,"
    .ascii "chapter INTEGER NOT NULL, block INTEGER NOT NULL, offset INTEGER NOT NULL, [end] INTEGER NOT NULL,"
    .asciz "label TEXT NOT NULL, note TEXT NOT NULL, PRIMARY KEY(book_id,seq)) STRICT"
.Lsql_prefs:
    .ascii "CREATE TABLE prefs(id INTEGER PRIMARY KEY CHECK(id=1), width INTEGER NOT NULL, margin INTEGER NOT NULL,"
    .ascii "gap INTEGER NOT NULL, indent INTEGER NOT NULL, leading INTEGER NOT NULL, palette INTEGER NOT NULL,"
    .asciz "grid INTEGER NOT NULL, catalogue INTEGER NOT NULL, focus INTEGER NOT NULL) STRICT"
.Lsql_roots:
    .asciz "CREATE TABLE roots(path TEXT PRIMARY KEY) STRICT"

.text
/* Emit an unsigned SQLite varint; negative signed rowids thus use all
 * nine bytes. Bits 0..7 go into the last byte only for the 9-byte case.
 * Return next destination pointer. */
.Lvar:
    lea rax,[rdi+1]
    cmp rsi,128
    jae .Lv_multi
    mov [rdi],sil
    ret
.Lv_multi:
    mov rcx,rsi
    shr rcx,56
    jnz .Lv_nine
    mov rcx,rsi
.Lv_len:
    shr rcx,7
    jz .Lv_low
    inc rax
    jmp .Lv_len
.Lv_low:
    lea rcx,[rax-1]
    mov edx,esi
    and edx,127
    mov [rcx],dl
    shr rsi,7
    jmp .Lv_rest
.Lv_nine:
    lea rax,[rdi+9]
    lea rcx,[rdi+8]
    mov [rcx],sil
    shr rsi,8
.Lv_rest:
    dec rcx
    mov edx,esi
    or dl,128
    mov [rcx],dl
    shr rsi,7
    cmp rcx,rdi
    jne .Lv_rest
    ret

/* Signed integer -> serial type in eax, storage bytes in ecx. The positive
 * magnitude of x (or ~x when x<0) needs one further sign bit. */
.Linteger:
    xor ecx,ecx
    lea eax,[rdi+8]
    cmp rdi,1
    jbe .Lint_done
    mov rdx,rdi
    sar rdx,63
    xor rdx,rdi
    mov eax,1
    mov ecx,1
    cmp rdx,127
    jbe .Lint_done
    inc eax
    inc ecx
    cmp rdx,32767
    jbe .Lint_done
    inc eax
    inc ecx
    cmp rdx,8388607
    jbe .Lint_done
    inc eax
    inc ecx
    cmp rdx,2147483647
    jbe .Lint_done
    inc eax
    add ecx,2
    shr rdx,47
    jz .Lint_done
    inc eax
    add ecx,2
.Lint_done:
    ret

/* Count at most esi UTF-8 bytes, rejecting overlong forms, surrogates,
 * bad continuations, truncation and values past U+10FFFF. NUL-terminated
 * fields per ABI; no reads beyond the first NUL. Return -1 on error. */
.Ltextlen:
    xor eax,eax
.Lutf_next:
    movzx edx,byte ptr [rdi+rax]
    test dl,dl
    jz .Lutf_end
    cmp eax,esi
    jae .Lutf_bad
    inc eax
    cmp dl,128
    jb .Lutf_next
    cmp dl,194
    jb .Lutf_bad
    mov ecx,1
    cmp dl,224
    jb .Lutf_cont
    movzx r8d,byte ptr [rdi+rax]
    inc ecx
    cmp dl,240
    jae .Lutf_four
    cmp dl,224
    jne .Lutf_three
    cmp r8b,160
    jb .Lutf_bad
.Lutf_three:
    cmp dl,237
    jne .Lutf_cont
    cmp r8b,160
    jae .Lutf_bad
    jmp .Lutf_cont
.Lutf_four:
    inc ecx
    cmp dl,244
    ja .Lutf_bad
    jb .Lutf_lower
    cmp r8b,144
    jae .Lutf_bad
.Lutf_lower:
    cmp dl,240
    jne .Lutf_cont
    cmp r8b,144
    jb .Lutf_bad
.Lutf_cont:
    cmp eax,esi
    jae .Lutf_bad
    movzx edx,byte ptr [rdi+rax]
    sub edx,128
    cmp edx,63
    ja .Lutf_bad
    inc eax
    dec ecx
    jnz .Lutf_cont
    jmp .Lutf_next
.Lutf_bad:
    mov eax,-1
.Lutf_end:
    ret

/* Build one record. Stack workspace: header (1 + at most 18*4 bytes),
 * then 18 descriptors of {bytes*, length, big-endian integer storage}.
 * Output at W_rec: varint(payload), optional varint(rowid), payload.
 * Return length of its local prefix (0 on error), W_over = bytes to chain.
 * The caller handles any four-byte child or overflow references. */
.equ R_fields,  80
.equ R_bytes,  512
.equ R_size,   528
.Lrecord:
    save R_size
    mov rbx,rdi
    mov r12,rsi
    mov dword ptr [rbx+W_over],0
    cmp dword ptr [rbx+W_type],5
    jne .Lfields
    /* Table interior cells only have a child and the boundary rowid.
     * A lower level has necessarily allocated W_rec. */
    mov rdi,[rbx+W_rec]
    mov rsi,[r12+8]
    call .Lvar
    sub rax,[rbx+W_rec]
    jmp .Lrec_done
.Lfields:
    xor r13d,r13d
    lea r14,[rsp+R_fields]
    lea r15,[rsp+1]
    mov dword ptr [rsp+R_bytes],0
.Lfield:
    mov rax,[rbx+W_fmt]
    movzx edx,byte ptr [rax+r13]
    test dl,dl
    jz .Lheader_done
    cmp dl,'r'
    je .Lrowid
    mov rdi,[r12+16+r13*8]
    cmp dl,'i'
    je .Lnumber
    cmp dl,'n'
    je .Lnull
    test rdi,rdi
    jnz .Lstring
    cmp dl,'z'
    jne .Lrec_bad
.Lnull:
    xor esi,esi
    xor ecx,ecx
    mov [r14],rsp
    jmp .Lserial
.Lrowid:
    mov rdi,[r12+8]
.Lnumber:
    call .Linteger
    mov esi,eax
    bswap rdi
    mov [r14+16],rdi
    lea rdi,[r14+24]
    sub rdi,rcx
    mov [r14],rdi
    jmp .Lserial
.Lstring:
    mov [r14],rdi
    mov esi,16777216
    cmp dl,'d'
    je .Ldigest
    cmp dl,'p'
    je .Lpath
    cmp dl,'h'
    jne .Llen
    cmp byte ptr [rdi],0
    je .Llen
.Lpath:
    cmp byte ptr [rdi],'/'
    jne .Lrec_bad
    mov esi,1048576
.Llen:
    call .Ltextlen
    test eax,eax
    js .Lrec_bad
    jmp .Ltext_type
.Ldigest:
    mov esi,64
    call .Ltextlen
    cmp eax,64
    jne .Lrec_bad
.Ltext_type:
    mov ecx,eax
    lea esi,[rax*2+13]
.Lserial:
    mov [r14+8],rcx
    add [rsp+R_bytes],ecx
    mov rdi,r15
    call .Lvar
    mov r15,rax
    inc r13d
    add r14,24
    jmp .Lfield
.Lheader_done:
    sub r15,rsp
    mov [rsp],r15b
    add [rsp+R_bytes],r15d
    mov esi,[rsp+R_bytes]
    add esi,16
    cmp esi,[rbx+W_cap]
    jbe .Lrec_space
    add esi,4095
    and esi,-4096
    mov [rbx+W_cap],esi
    mov rdi,[rbx+W_rec]
    call realloc@PLT
    test rax,rax
    jz .Lrec_bad
    mov [rbx+W_rec],rax
.Lrec_space:
    mov rdi,[rbx+W_rec]
    mov esi,[rsp+R_bytes]
    call .Lvar
    cmp dword ptr [rbx+W_type],13
    jne .Lrec_copy
    mov rdi,rax
    mov rsi,[r12+8]
    call .Lvar
.Lrec_copy:
    mov rdi,rax
    mov rcx,r15
    mov rsi,rsp
    rep movsb
    lea rdx,[rsp+R_fields]
.Lcopy_field:
    mov rsi,[rdx]
    mov rcx,[rdx+8]
    rep movsb
    add rdx,24
    cmp rdx,r14
    jb .Lcopy_field
    sub rdi,[rbx+W_rec]
    mov eax,edi
    mov ecx,X_INDEX
    cmp dword ptr [rbx+W_type],13
    jne .Llocal
    mov ecx,X_TABLE
.Llocal:
    mov esi,[rsp+R_bytes]
    cmp esi,ecx
    jbe .Lrec_done
    /* SQLite K = M + (P-M) % (U-4). K if it fits; otherwise M. */
    lea eax,[rsi-MIN_LOCAL]
    xor edx,edx
    mov r8d,PAGE-4
    div r8d
    add edx,MIN_LOCAL
    mov eax,MIN_LOCAL
    cmp edx,ecx
    cmova edx,eax
    sub esi,edx
    mov [rbx+W_over],esi
    mov eax,edi
    sub eax,esi
    jmp .Lrec_done
.Lrec_bad:
    xor eax,eax
.Lrec_done:
    restore R_size

/* Write a whole page, including short writes and EINTR. Inputs context,
 * page buffer, 1-based page number. Returns zero on success. */
.Lwrite_page:
    save
    mov ebx,[rdi+W_fd]
    mov r12,rsi
    lea r13d,[rdx-1]
    shl r13,PAGE_LOG
    mov r14d,PAGE
.Lwrite_more:
    mov edi,ebx
    mov rsi,r12
    mov rdx,r14
    mov rcx,r13
    call pwrite@PLT
    test rax,rax
    js .Lwrite_error
    jz .Lwrite_fail
    add r12,rax
    add r13,rax
    sub r14,rax
    jnz .Lwrite_more
    xor eax,eax
    jmp .Lwrite_out
.Lwrite_error:
    call __errno_location@PLT
    cmp dword ptr [rax],4
    je .Lwrite_more
.Lwrite_fail:
    mov eax,1
.Lwrite_out:
    restore

/* Finish the cell with a page reference, then write the overflow chain
 * immediately. Inputs: context, pointer to remaining bytes, pointer to
 * four-byte link slot. Pad only the last overflow page. */
.Loverflow:
    save
    mov rbx,rdi
    mov r12,rsi
    mov r13d,[rbx+W_over]
    mov r14,[rbx+W_buf]
    add r14,PAGE
    mov r15d,[rbx+W_npg]
    inc r15d
    mov eax,r15d
    bswap eax
    mov [rdx],eax
.Lchain:
    cmp r15d,MAX_PAGE
    ja .Lchain_bad
    mov ecx,PAGE-4
    cmp r13d,ecx
    cmovb ecx,r13d
    sub r13d,ecx
    mov rsi,r12
    lea rdi,[r14+4]
    rep movsb
    mov r12,rsi
    lea eax,[r15+1]
    bswap eax
    test r13d,r13d
    jnz .Lchain_write
    lea rcx,[r14+PAGE]
    sub rcx,rdi
    xor eax,eax
    rep stosb
.Lchain_write:
    mov [r14],eax
    mov rdi,rbx
    mov rsi,r14
    mov edx,r15d
    call .Lwrite_page
    test eax,eax
    jne .Lchain_end
    mov [rbx+W_npg],r15d
    inc r15d
    test r13d,r13d
    jne .Lchain
    jmp .Lchain_end
.Lchain_bad:
    mov eax,1
.Lchain_end:
    restore

/* Comparators on vector entries, excluding rowid (keys must be unique). */
.Lby_mark:
    mov rdi,[rdi]
    mov rsi,[rsi]
    mov rax,[rdi+16]
    cmp rax,[rsi+16]
    jne .Lcmp_end
    mov rax,[rdi+24]
    cmp rax,[rsi+24]
.Lcmp_end:
    setg al
    setl dl
    movzx eax,al
    movzx edx,dl
    sub eax,edx
    ret
.Lby_path:
    mov rdi,[rdi]
    mov rsi,[rsi]
    mov rdi,[rdi+16]
    mov rsi,[rsi+16]
    jmp strcmp@PLT

/* Build the ordered input vector. Each index is built after its table,
 * so root strings have already been bounded and validated before qsort.
 * Check marks.book_id by merging the sorted keys with the books list. */
.Lorder:
    save
    mov rbx,rdi
    mov r12,[rbx+W_vec]
    mov r13,[rsi+16]
    mov r14,[rsi]
    mov r15d,[rbx+W_root]
    xor edx,edx
    mov rdi,r12
    mov rcx,r13
.Llist:
    test rcx,rcx
    jz .Llist_end
    test r14,r14
    jz .Lorder_bad
    mov rax,[r14+8]
    test rdx,rdx
    jz .Lconstraints
    cmp rax,[rdx+8]
    jle .Lorder_bad
.Lconstraints:
    cmp r15d,2
    je .Lcheck_book
    cmp r15d,5
    jne .Lordered
    cmp rax,1
    jne .Lorder_bad
    jmp .Lpk
.Lcheck_book:
    cmp qword ptr [r14+16+11*8],100
    ja .Lorder_bad
.Lpk:
    cmp [r14+16],rax
    jne .Lorder_bad
.Lordered:
    mov [rdi],r14
    mov qword ptr [rdi+8],0
    add rdi,16
    mov rdx,r14
    mov r14,[r14]
    dec rcx
    jmp .Llist
.Llist_end:
    test r14,r14
    jnz .Lorder_bad
    cmp rdx,[rsi+8]
    jne .Lorder_bad
    mov qword ptr [rdi+8],0
    test r13,r13
    jz .Lorder_ok
    lea rcx,[rip+.Lby_mark]
    cmp r15d,4
    je .Lsort
    cmp r15d,7
    jne .Lorder_ok
    lea rcx,[rip+.Lby_path]
.Lsort:
    mov rdi,r12
    mov rsi,r13
    mov edx,16
    call qsort@PLT
    mov rax,[rbx+W_db]
    mov r14,[rax+16]
.Lunique:
    mov rdi,r12
    lea rsi,[r12-16]
    cmp r15d,4
    jne .Lroot_unique
    mov rax,[r12]
    mov rax,[rax+16]
.Lfind_fk:
    test r14,r14
    jz .Lorder_bad
    cmp rax,[r14+8]
    jl .Lorder_bad
    je .Lfound_fk
    mov r14,[r14]
    jmp .Lfind_fk
.Lfound_fk:
    cmp r12,[rbx+W_vec]
    je .Lunique_next
    call .Lby_mark
    jmp .Lcheck_unique
.Lroot_unique:
    cmp r12,[rbx+W_vec]
    je .Lunique_next
    call .Lby_path
.Lcheck_unique:
    test eax,eax
    jle .Lorder_bad
.Lunique_next:
    add r12,16
    dec r13
    jnz .Lunique
.Lorder_ok:
    xor eax,eax
    jmp .Lorder_done
.Lorder_bad:
    mov eax,1
.Lorder_done:
    restore

/* The database header is materialized last so that the page count includes
 * all descendants and overflow pages. A fresh rollback-journal database,
 * schema format 4, UTF-8. No freelist, auto-vacuum or reserved region. */
.Lfile_header:
    mov rax,0x66206574694c5153          /* "SQLite f" */
    mov [rsi],rax
    mov rax,0x00332074616d726f          /* "ormat 3\0" */
    mov [rsi+8],rax
    mov rax,0x2020400001010000+(PAGE>>8) /* 10 00 01 01 00 40 20 20 */
    mov [rsi+16],rax
    mov rax,[rdi+W_db]
    mov eax,[rax+8]
    bswap eax
    mov [rsi+24],eax
    mov [rsi+92],eax
    mov eax,[rdi+W_npg]
    bswap eax
    mov [rsi+28],eax
    mov byte ptr [rsi+43],4            /* schema cookie */
    mov byte ptr [rsi+47],4
    mov byte ptr [rsi+59],1
    mov byte ptr [rsi+63],1            /* user_version */
    ret

/* Bulk-load a B-tree from left to right, a complete level at a time.
 * r12..r13 = unconsumed input; r14 = next parent entry (overwrites the
 * consumed prefix). Parent entries store the key and its LEFT child. One
 * extra sentinel holds the rightmost child. Interior table keys are copies
 * of left subtree maxima. Index keys, by contrast, occur exactly once:
 * promote a boundary key INSTEAD of writing it on either sibling.
 *
 * Reserve one worst-case cell on interior and index pages when there are
 * more keys. This ensures that the final key can never need promotion and
 * that all children are nonempty, including for large TEXT index keys. */
.equ T_hdr,    0
.equ T_next,   8
.equ T_tail,  12
.equ T_count, 16
.equ T_local, 20
.equ T_page,  24
.equ T_hold,  28
.equ T_size,  32
.Ltree:
    save T_size
    mov rbx,rdi
    mov r13,[rsi+16]
    call .Lorder
    test eax,eax
    jne .Ltree_done
    shl r13,4
    add r13,[rbx+W_vec]
    mov r15,[rbx+W_buf]
    mov dword ptr [rbx+W_type],13
    mov dword ptr [rsp+T_hold],0
    cmp dword ptr [rbx+W_root],4
    je .Lmark_tree
    cmp dword ptr [rbx+W_root],7
    jne .Llevel
    /* Index: child(4) + size(<=4) + local(<=X) + link(4) + ptr(2). */
    mov dword ptr [rsp+T_hold],X_INDEX+14
    jmp .Lindex_tree
.Lmark_tree:
    mov dword ptr [rsp+T_hold],40      /* three int64 fields at most */
.Lindex_tree:
    mov dword ptr [rbx+W_type],10
.Llevel:
    mov r12,[rbx+W_vec]
    mov r14,r12
.Lfresh:
    mov rdi,r15
    mov ecx,PAGE/8
    xor eax,eax
    rep stosq
    cmp dword ptr [rbx+W_root],1
    jne .Lnormal
    mov eax,100
.Lnormal:
    lea rdx,[r15+rax]
    mov [rsp+T_hdr],rdx
    mov ecx,[rbx+W_type]
    mov [rdx],cl
    add eax,8
    test cl,8
    jnz .Lleaf_header
    add eax,4
.Lleaf_header:
    mov [rsp+T_next],eax
    mov dword ptr [rsp+T_tail],PAGE
    mov dword ptr [rsp+T_count],0
.Lcell:
    cmp r12,r13
    je .Lflush
    mov rsi,[r12]
    mov rdi,rbx
    call .Lrecord
    test eax,eax
    jz .Ltree_bad
    mov [rsp+T_local],eax
    cmp dword ptr [rbx+W_over],0
    je .Lno_link
    add eax,4
.Lno_link:
    test byte ptr [rbx+W_type],8
    jnz .Lcell_size
    add eax,4
.Lcell_size:
    mov edx,[rsp+T_tail]
    sub edx,eax
    jc .Lfull
    mov ecx,[rsp+T_next]
    lea eax,[rcx+2]
    lea rsi,[r12+16]
    cmp rsi,r13
    je .Lfits
    add eax,[rsp+T_hold]
.Lfits:
    cmp edx,eax
    jb .Lfull
    mov [rsp+T_tail],edx
    lea rdi,[r15+rdx]
    rol dx,8
    mov [r15+rcx],dx
    add dword ptr [rsp+T_next],2
    inc dword ptr [rsp+T_count]
    test byte ptr [rbx+W_type],8
    jnz .Lcontent
    mov eax,[r12+8]
    bswap eax
    stosd
.Lcontent:
    mov rsi,[rbx+W_rec]
    mov ecx,[rsp+T_local]
    rep movsb
    cmp dword ptr [rbx+W_over],0
    je .Lconsume
    mov rdx,rdi
    mov rdi,rbx
    call .Loverflow
    test eax,eax
    jne .Ltree_done
.Lconsume:
    add r12,16
    jmp .Lcell
.Lfull:
    cmp dword ptr [rsp+T_count],0
    je .Ltree_bad
    cmp dword ptr [rbx+W_root],1
    je .Ltree_bad
.Lflush:
    mov rdx,[rsp+T_hdr]
    mov eax,[rsp+T_count]
    rol ax,8
    mov [rdx+3],ax
    mov eax,[rsp+T_tail]
    rol ax,8
    mov [rdx+5],ax
    test byte ptr [rbx+W_type],8
    jnz .Lwhere
    mov eax,[r12+8]
    bswap eax
    mov [rdx+8],eax
.Lwhere:
    cmp r12,r13
    jne .Lallocate_page
    cmp r14,[rbx+W_vec]
    jne .Lallocate_page
    /* A single page at this level: use the designated root number. */
    cmp dword ptr [rbx+W_root],1
    jne .Lroot_page
    mov rdi,rbx
    mov rsi,r15
    call .Lfile_header
.Lroot_page:
    mov edx,[rbx+W_root]
    jmp .Lsubmit
.Lallocate_page:
    mov edx,[rbx+W_npg]
    inc edx
    cmp edx,MAX_PAGE
    ja .Ltree_bad
    mov [rbx+W_npg],edx
.Lsubmit:
    mov [rsp+T_page],edx
    mov rdi,rbx
    mov rsi,r15
    call .Lwrite_page
    test eax,eax
    jne .Ltree_done
    cmp r12,r13
    je .Llast_page
    mov ecx,[rsp+T_page]
    mov [r14+8],ecx
    cmp dword ptr [rbx+W_type],13
    jne .Lpromote
    mov rax,[r12-16]                  /* copy last rowid as boundary */
    jmp .Lseparator
.Lpromote:
    mov rax,[r12]                     /* move this key to parent */
    add r12,16
    cmp r12,r13
    jae .Ltree_bad
.Lseparator:
    mov [r14],rax
    add r14,16
    jmp .Lfresh
.Llast_page:
    cmp r14,[rbx+W_vec]
    je .Ltree_done                    /* eax still zero */
    mov ecx,[rsp+T_page]
    mov [r14+8],ecx
    mov r13,r14
    and dword ptr [rbx+W_type],7      /* interior page of same kind */
    cmp dword ptr [rbx+W_type],5
    jne .Llevel
    mov dword ptr [rsp+T_hold],15      /* child, 9-byte varint, dir */
    jmp .Llevel
.Ltree_bad:
    mov eax,1
.Ltree_done:
    restore T_size

/* Construct the six metadata rows in the same layout as AedDB rows and
 * serialize them with the very same table machinery. */
.macro schema_row num, kind, name, table, sql
    .if \num != 6
      lea rax,[rdi+56]
      mov [rdi],rax
    .else
      mov qword ptr [rdi],0
    .endif
    mov qword ptr [rdi+8],\num
    lea rax,[rip+\kind]
    mov [rdi+16],rax
    lea rax,[rip+\name]
    mov [rdi+24],rax
    lea rax,[rip+\table]
    mov [rdi+32],rax
    mov qword ptr [rdi+40],\num+1
    .ifb \sql
      xor eax,eax
    .else
      lea rax,[rip+\sql]
    .endif
    mov [rdi+48],rax
    add rdi,56
.endm
.macro build_tree page,offset,fmt
    mov dword ptr [rsp+W_root],\page
    lea rax,[rip+\fmt]
    mov [rsp+W_fmt],rax
    lea rsi,[r12+\offset]
    mov rdi,rsp
    call .Ltree
    test eax,eax
    jnz .Lfree
.endm
.equ F_size, W_size+32+6*56
.globl aed_sqlwrite
.type aed_sqlwrite,@function
aed_sqlwrite:
    save F_size
    test edi,edi
    js .Lfail
    test rsi,rsi
    jz .Lfail
    cmp qword ptr [rsi],1
    jne .Lfail
    mov r12,rsi
    mov [rsp+W_db],rsi
    mov [rsp+W_fd],edi
    mov dword ptr [rsp+W_npg],7
    mov qword ptr [rsp+W_rec],0
    mov dword ptr [rsp+W_cap],0
    /* Never write over an existing database. Require an empty regular
     * temporary file; appending would defeat page-addressed writes. */
    lea rsi,[rsp+W_size]
    call fstat@PLT
    test eax,eax
    jne .Lfail
    cmp qword ptr [rsp+W_size+48],0
    jne .Lfail
    mov eax,[rsp+W_size+24]
    and eax,0xf000
    cmp eax,0x8000
    jne .Lfail
    mov edi,[rsp+W_fd]
    mov esi,3                         /* F_GETFL */
    xor edx,edx
    xor eax,eax
    call fcntl@PLT
    test eax,eax
    js .Lfail
    test eax,0x400                    /* O_APPEND */
    jnz .Lfail
    mov edi,6
    .irp pos,32,64,96,128
      mov rax,[r12+\pos]
      cmp rax,MAX_ROWS
      ja .Lfail
      cmp rax,rdi
      cmova rdi,rax
    .endr
    inc rdi
    shl rdi,4
    call malloc@PLT
    test rax,rax
    jz .Lfail
    mov [rsp+W_vec],rax
    mov edi,PAGE*2
    call malloc@PLT
    mov [rsp+W_buf],rax
    test rax,rax
    mov eax,1
    jz .Lfree
    build_tree 2,16,.Lf_books
    build_tree 3,48,.Lf_marks
    build_tree 4,48,.Lf_mindex
    build_tree 5,80,.Lf_prefs
    build_tree 6,112,.Lf_roots
    build_tree 7,112,.Lf_rindex
    lea r12,[rsp+W_size]
    lea rdi,[r12+32]
    mov [r12],rdi
    mov qword ptr [r12+16],6
    schema_row 1,.Ltable,.Lbooks,.Lbooks,.Lsql_books
    schema_row 2,.Ltable,.Lmarks,.Lmarks,.Lsql_marks
    schema_row 3,.Lindex,.Lmindex,.Lmarks
    schema_row 4,.Ltable,.Lprefs,.Lprefs,.Lsql_prefs
    schema_row 5,.Ltable,.Lroots,.Lroots,.Lsql_roots
    mov [r12+8],rdi
    schema_row 6,.Lindex,.Lrindex,.Lroots
    build_tree 1,0,.Lf_schema
.Lfree:
    mov ebx,eax
    mov rdi,[rsp+W_buf]
    call free@PLT
    mov rdi,[rsp+W_vec]
    call free@PLT
    mov rdi,[rsp+W_rec]
    call free@PLT
    mov eax,ebx
    jmp .Ldone
.Lfail:
    mov eax,1
.Ldone:
    restore F_size
.size aed_sqlwrite,.-aed_sqlwrite
.section .note.GNU-stack,"",@progbits
