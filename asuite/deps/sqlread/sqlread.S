/* Read-only SQLite 3 file decoder for the reader's version-1 store.
 * All addresses in the input are transient. Only decoded, privately owned
 * rows escape; on error partial lists are valid for caller cleanup. */
.intel_syntax noprefix

/* RBX points to this per-call context in all private helpers. */
.equ BASE,       0                 /* immutable file bytes */
.equ DB,         8                 /* destination AedDB */
.equ VISITED,   16                 /* page ownership */
.equ USED,      24                 /* per-depth byte occupancy maps */
.equ VECTOR,    32                 /* table row pointers for index lookup */
.equ PREV,      40                 /* last row in index order */
.equ BOOK,      48                 /* cursor for marks FK check */
.equ BOUND,     56                 /* exclusive lower rowid bound */
.equ TABLE,     64                 /* current table (or index's table) */
.equ NP,        72                 /* page count */
.equ U,         76                 /* usable bytes = page size */
.equ REMAIN,    80                 /* unowned pages */
.equ XLOCAL,    84                 /* max local payload for this btree */
.equ MLOCAL,    88                 /* min local payload */
.equ TREE,      92
.equ DEPTH,     96                 /* leaf level, initially -1 */
.equ NINDEX,   100                 /* validated index entries */
.equ ROOTS,    104                 /* 6 root page numbers from sqlite_schema */
.equ CTXSIZE,  128
.equ LEVELS,    16
.equ MARK_INDEX, 4
.equ ROOT_INDEX, 5
.equ SCHEMA,     6

.macro frame n=0
    push rbp
    push r12
    push r13
    push r14
    push r15
    .if \n
      sub rsp,\n
    .endif
.endm
.macro unframe n=0
    .if \n
      add rsp,\n
    .endif
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    ret
.endm
.macro be16 rd,rw,addr
    movzx \rd,word ptr \addr
    rol \rw,8
.endm
.macro be32 rd,addr
    mov \rd,dword ptr \addr
    bswap \rd
.endm

.section .rodata
.Lmagic: .asciz "SQLite format 3"
.text
.globl aed_sqlread
.type aed_sqlread,@function
aed_sqlread:
    push rbx
    push r12
    push r13
    sub rsp,CTXSIZE
    mov rbx,rsp
    mov r13,rdi
    mov r12,rsi
    mov rdi,rsp
    mov ecx,CTXSIZE/8
    xor eax,eax
    rep stosq
    mov [rbx+BASE],r13
    mov [rbx+DB],rdx
    test rdx,rdx
    jz .Lreject
    test r12,r12
    jz .Lsuccess                   /* brand-new zeroed DB */
    test r13,r13
    jz .Lreject
    cmp r12,512
    jb .Lreject
    cmp r12,1073741824             /* no pending-byte page in this subset */
    ja .Lreject
    mov rdi,r13
    lea rsi,[rip+.Lmagic]
    mov edx,16
    call memcmp@PLT
    test eax,eax
    jne .Lreject
    be16 ecx,cx,[r13+16]
    cmp ecx,1
    jne 1f
    mov ecx,65536
1:  cmp ecx,512
    jb .Lreject
    lea eax,[rcx-1]
    test eax,ecx
    jnz .Lreject
    mov [rbx+U],ecx
    cmp word ptr [r13+18],0x0101    /* rollback, not WAL */
    jne .Lreject
    cmp dword ptr [r13+20],0x20204000
    jne .Lreject
    be32 eax,[r13+28]
    cmp eax,7
    jb .Lreject
    mov [rbx+NP],eax
    mov [rbx+REMAIN],eax
    imul rax,rcx
    cmp rax,r12
    jne .Lreject
    mov eax,[r13+24]
    cmp eax,[r13+92]                /* version-valid-for */
    jne .Lreject
    cmp dword ptr [r13+40],0
    je .Lreject
    cmp dword ptr [r13+44],0x04000000
    jne .Lreject
    cmp qword ptr [r13+48],0        /* no persistent cache or auto-vacuum */
    jne .Lreject
    cmp dword ptr [r13+56],0x01000000 /* UTF-8 */
    jne .Lreject
    cmp dword ptr [r13+60],0x01000000 /* user_version */
    jne .Lreject
    mov rax,[r13+64]                /* no incremental vacuum, application id,
                                      or header extensions */
    or rax,[r13+72]
    or rax,[r13+80]
    mov edx,[r13+88]
    or rax,rdx
    jnz .Lreject
    be32 eax,[r13+96]
    test eax,eax                    /* 0 = non-libsqlite3 writer */
    jz 1f
    cmp eax,3037000                 /* STRICT support */
    jb .Lreject
    cmp eax,4000000
    jae .Lreject

1:  mov edi,[rbx+NP]
    mov esi,1
    call calloc@PLT
    test rax,rax
    jz .Lreject
    mov [rbx+VISITED],rax
    mov edi,[rbx+U]
    shl edi,4                       /* LEVELS * U */
    call malloc@PLT
    test rax,rax
    jz .Lreject
    mov [rbx+USED],rax
    call .Lfreelist
    test eax,eax
    jnz .Lreject
    mov eax,[rbx+U]
    sub eax,12
    shl eax,5
    xor edx,edx
    mov ecx,255
    div ecx
    sub eax,23
    mov [rbx+MLOCAL],eax

    /* Visit sqlite_schema first, then tables, then their UNIQUE indexes. */
    mov r12d,SCHEMA
    mov edi,1
    jmp .Ltree
.Lnext_tree:
    mov edi,[rbx+ROOTS+r12*4]
    mov eax,r12d
    cmp eax,MARK_INDEX
    jb 1f
    sub eax,MARK_INDEX
    lea eax,[rax*2+1]
1:  shl eax,5
    add rax,[rbx+DB]
    add rax,16
    mov [rbx+TABLE],rax
.Ltree:
    mov [rbx+TREE],r12d
    mov dword ptr [rbx+DEPTH],-1
    mov qword ptr [rbx+BOUND],0
    mov eax,[rbx+U]
    sub eax,35
    cmp r12d,SCHEMA
    je .Ltraverse
    cmp r12d,MARK_INDEX
    jb .Ltraverse
    mov dword ptr [rbx+NINDEX],0
    mov qword ptr [rbx+PREV],0
    mov rax,[rbx+DB]
    mov rax,[rax+16]
    mov [rbx+BOOK],rax
    mov rax,[rbx+TABLE]
    cmp qword ptr [rax+16],0
    jz .Lindex_size
    mov rdi,[rax+16]
    shl edi,3
    call malloc@PLT
    test rax,rax
    jz .Lreject
    mov [rbx+VECTOR],rax
    mov rdx,[rbx+TABLE]
    mov rdx,[rdx]
1:  mov [rax],rdx
    add rax,8
    mov rdx,[rdx]
    test rdx,rdx
    jnz 1b
.Lindex_size:
    mov edi,[rbx+ROOTS+r12*4]
    mov eax,[rbx+U]
    sub eax,12
    shl eax,6
    xor edx,edx
    mov ecx,255
    div ecx
    sub eax,23
.Ltraverse:
    mov [rbx+XLOCAL],eax
    xor esi,esi
    call .Lwalk
    test eax,eax
    jne .Lreject
    cmp r12d,SCHEMA
    jne 1f
    xor r12d,r12d
    jmp .Lnext_tree
1:  cmp r12d,MARK_INDEX
    jb 2f
    mov rdx,[rbx+TABLE]
    mov eax,[rbx+NINDEX]
    cmp rax,[rdx+16]
    jne .Lreject
    mov rdi,[rbx+VECTOR]
    call free@PLT
    mov qword ptr [rbx+VECTOR],0
2:  inc r12d
    cmp r12d,SCHEMA
    jb .Lnext_tree
    cmp dword ptr [rbx+REMAIN],0
    jne .Lreject
    mov rdx,[rbx+DB]
    mov qword ptr [rdx],1
    be32 eax,[r13+24]
    mov [rdx+8],rax
.Lsuccess:
    xor r12d,r12d
    jmp .Lcleanup
.Lreject:
    mov r12d,1
.Lcleanup:
    mov rdi,[rbx+VECTOR]
    call free@PLT
    mov rdi,[rbx+USED]
    call free@PLT
    mov rdi,[rbx+VISITED]
    call free@PLT
    mov eax,r12d
    add rsp,CTXSIZE
    pop r13
    pop r12
    pop rbx
    ret
.size aed_sqlread,.-aed_sqlread

/* Page number EDI -> unique page pointer, zero for alias or out of range. */
.Lclaim:
    dec edi
    cmp edi,[rbx+NP]
    jae 1f
    mov rdx,[rbx+VISITED]
    cmp byte ptr [rdx+rdi],0
    jne 1f
    mov byte ptr [rdx+rdi],1
    dec dword ptr [rbx+REMAIN]
    mov eax,[rbx+U]
    imul eax,edi
    add rax,[rbx+BASE]
    ret
1:  xor eax,eax
    ret

/* Validate all trunk pages, their leaf counts, and ownership. */
.Lfreelist:
    frame
    mov rax,[rbx+BASE]
    be32 r12d,[rax+36]
    be32 edi,[rax+32]
.Ltrunk:
    test edi,edi
    jz .Lfreelist_done
    call .Lclaim
    test rax,rax
    jz .Lfreelist_bad
    mov r13,rax
    be32 r14d,[r13+4]
    mov eax,[rbx+U]
    shr eax,2
    sub eax,2
    cmp r14d,eax
    ja .Lfreelist_bad
    lea eax,[r14+1]
    sub r12d,eax
    jb .Lfreelist_bad
.Lfree_leaf:
    test r14d,r14d
    jz 1f
    be32 edi,[r13+r14*4+4]
    call .Lclaim
    test rax,rax
    jz .Lfreelist_bad
    dec r14d
    jmp .Lfree_leaf
1:  be32 edi,[r13]
    jmp .Ltrunk
.Lfreelist_bad:
    mov r12d,1
.Lfreelist_done:
    mov eax,r12d
    unframe

/* Decode a canonical SQLite varint, bounded by RSI. RDI advances, RAX
 * receives the 64-bit value. Carry on truncation or overlong encoding. */
.Lvar:
    xor eax,eax
    mov ecx,8
1:  cmp rdi,rsi
    jae 4f
    movzx edx,byte ptr [rdi]
    inc rdi
    shl rax,7
    test dl,dl
    jns 3f
    and dl,127
    or rax,rdx
    dec ecx
    jnz 1b
    cmp rdi,rsi
    jae 4f
    shl rax,8
    mov al,[rdi]
    inc rdi
    mov rdx,rax
    shr rdx,56
    jz 4f
    clc
    ret
3:  or rax,rdx
    cmp ecx,8
    je 5f
    cmp byte ptr [rdi+rcx-9],0x80
    je 4f
5:  clc
    ret
4:  stc
    ret

/* Mark a checked span [RDI,RSI) in the current page's content map. */
.Lspan:
    cmp byte ptr [rdi],0
    jne 1f
    mov byte ptr [rdi],1
    inc rdi
    cmp rdi,rsi
    jb .Lspan
    xor eax,eax
    ret
1:  mov eax,1
    ret

/* DFS in btree order. R12..15 = page, end, header, cell pointer slot.
 * RBP converts addresses on this page to addresses in its occupancy map.
 * Stack: depth, top, end of pointer array, current cell, key, length. */
.Lwalk:
    frame 48
    cmp esi,LEVELS
    jae .Lwalk_bad
    mov [rsp],esi
    call .Lclaim
    test rax,rax
    jz .Lwalk_bad
    mov r12,rax
    mov r14,rax
    cmp rax,[rbx+BASE]
    jne 1f
    add r14,100
1:  mov r13d,[rbx+U]
    mov ebp,r13d
    imul ebp,[rsp]
    add rbp,[rbx+USED]
    sub rbp,r12
    add r13,r12
    /* 0x05/0x0d table; 0x02/0x0a index. */
    mov al,[r14]
    and al,0xf7
    cmp dword ptr [rbx+TREE],SCHEMA
    je .Lwant_table
    cmp dword ptr [rbx+TREE],MARK_INDEX
    jb .Lwant_table
    cmp al,2
    jne .Lwalk_bad
    jmp .Lpage_type
.Lwant_table:
    cmp al,5
    jne .Lwalk_bad
.Lpage_type:
    be16 ecx,cx,[r14+3]
    lea r15,[r14+8]
    test byte ptr [r14],8
    jz .Linner
    mov eax,[rsp]
    test ecx,ecx
    jnz 1f
    test eax,eax
    jnz .Lwalk_bad                  /* only a root leaf can be empty */
1:  cmp dword ptr [rbx+DEPTH],-1
    jne 2f
    mov [rbx+DEPTH],eax
2:  cmp [rbx+DEPTH],eax
    jne .Lwalk_bad
    jmp .Lpage_size
.Linner:
    add r15,4
    test ecx,ecx
    jnz .Lpage_size
    cmp r12,[rbx+BASE]              /* page one may have a lone child */
    jne .Lwalk_bad
.Lpage_size:
    lea rax,[r15+rcx*2]
    mov [rsp+16],rax
    be16 edx,dx,[r14+5]
    test edx,edx
    jnz 1f
    mov edx,65536
1:  lea rdi,[r12+rdx]
    cmp rdi,rax
    jb .Lwalk_bad
    cmp rdi,r13
    ja .Lwalk_bad
    mov [rsp+8],rdi
    mov rcx,r13
    sub rcx,rdi
    add rdi,rbp
    xor eax,eax
    rep stosb
    cmp byte ptr [r14+7],60
    ja .Lwalk_bad
    be16 eax,ax,[r14+1]
    mov rdx,[rsp+8]
.Lblock:
    test eax,eax
    jz .Lslot
    lea rdi,[r12+rax]
    cmp rdi,rdx
    jb .Lwalk_bad
    lea rax,[rdi+4]
    cmp rax,r13
    ja .Lwalk_bad
    be16 edx,dx,[rdi+2]
    cmp edx,4
    jb .Lwalk_bad
    add rdx,rdi
    cmp rdx,r13
    ja .Lwalk_bad
    be16 r8d,r8w,[rdi]
    lea rsi,[rdx+rbp]
    add rdi,rbp
    call .Lspan                     /* preserves RDX, R8 */
    test eax,eax
    jnz .Lwalk_bad
    /* SQLite requires a gap of >=4 bytes between consecutive blocks;
     * adjacent free space and shorter fragments must have been merged. */
    add rdx,4
    mov eax,r8d
    jmp .Lblock
.Lslot:
    cmp r15,[rsp+16]
    jae .Lright_child
    be16 edi,di,[r15]
    add r15,2
    add rdi,r12
    cmp rdi,[rsp+8]
    jb .Lwalk_bad
    cmp rdi,r13
    jae .Lwalk_bad
    mov [rsp+24],rdi
    test byte ptr [r14],8
    jnz .Lhas_payload
    lea rax,[rdi+4]
    cmp rax,r13
    ja .Lwalk_bad
    be32 edi,[rdi]
    mov esi,[rsp]
    inc esi
    call .Lwalk
    test eax,eax
    jnz .Lwalk_bad
    mov rdi,[rsp+24]
    add rdi,4
    cmp byte ptr [r14],5
    jne .Lhas_payload
    /* A table separator can outlive deletion of its old maximum. */
    mov rsi,r13
    call .Lvar
    jc .Lwalk_bad
    cmp rax,[rbx+BOUND]
    jl .Lwalk_bad
    mov [rbx+BOUND],rax
    lea rsi,[rbp+rdi]
    mov rdi,[rsp+24]
    add rdi,rbp
    call .Lspan
    test eax,eax
    jne .Lwalk_bad
    jmp .Lslot
.Lhas_payload:
    mov rsi,r13
    call .Lvar
    jc .Lwalk_bad
    test rax,rax
    jz .Lwalk_bad
    cmp rax,36*1024*1024
    ja .Lwalk_bad
    mov [rsp+40],rax
    xor eax,eax
    cmp byte ptr [r14],13
    jne 1f
    call .Lvar
    jc .Lwalk_bad
    cmp rax,[rbx+BOUND]
    jle .Lwalk_bad
    mov [rbx+BOUND],rax
1:  mov [rsp+32],rax
    mov rdx,[rsp+40]
    mov rcx,[rsp+24]
    mov r8,rbp
    call .Lpayload
    test rax,rax
    jz .Lwalk_bad
    mov [rsp+24],rdx
    mov rdi,rax
    mov rsi,[rsp+40]
    mov rdx,[rsp+32]
    call .Lrecord
    mov [rsp+32],eax
    mov rdi,[rsp+24]
    test rdi,rdi
    jz 1f
    call free@PLT
1:  cmp dword ptr [rsp+32],0
    jne .Lwalk_bad
    jmp .Lslot
.Lright_child:
    test byte ptr [r14],8
    jnz .Lfragments
    be32 edi,[r14+8]
    mov esi,[rsp]
    inc esi
    call .Lwalk
    test eax,eax
    jne .Lwalk_bad
.Lfragments:
    /* After rebalancing there can be adjacent fragments. Check the
     * total of ALL unowned content bytes against the header, like SQLite. */
    mov rdi,[rsp+8]
    movzx ecx,byte ptr [r14+7]
1:  cmp rdi,r13
    jae 2f
    cmp byte ptr [rdi+rbp],1
    sbb ecx,0
    inc rdi
    jmp 1b
2:  mov eax,ecx
    jmp .Lwalk_done
.Lwalk_bad:
    mov eax,1
.Lwalk_done:
    unframe 48

/* RDI local start, RSI page end, RDX payload size P, RCX cell start, R8
 * occupancy delta. RAX payload address (0 on error), RDX optional owner. */
.Lpayload:
    frame
    mov r12,rdi
    mov r13,rdx
    mov r14,rdx
    xor r15d,r15d
    xor ebp,ebp
    cmp edx,[rbx+XLOCAL]
    jbe .Llocal
    /* Overflow: K = M + (P - M) % (U - 4). If K is too large, use M. */
    mov eax,edx
    sub eax,[rbx+MLOCAL]
    mov r9d,[rbx+U]
    sub r9d,4
    xor edx,edx
    div r9d
    add edx,[rbx+MLOCAL]
    cmp edx,[rbx+XLOCAL]
    cmova edx,[rbx+MLOCAL]
    mov r14d,edx
    mov ebp,4
.Llocal:
    lea rax,[r12+r14]
    add rax,rbp
    cmp rax,rsi
    ja .Lpayload_bad
    lea rdi,[rcx+r8]
    lea rsi,[rax+r8]
    call .Lspan
    test eax,eax
    jnz .Lpayload_bad
    test ebp,ebp
    jnz .Loverflow
    mov rax,r12
    xor edx,edx
    jmp .Lpayload_done
.Loverflow:
    mov eax,[rbx+REMAIN]
    imul eax,[rbx+U]
    add eax,r14d
    cmp eax,r13d
    jb .Lpayload_bad
    mov rdi,r13
    call malloc@PLT
    test rax,rax
    jz .Lpayload_bad
    mov r15,rax
    mov rbp,rax
    mov rdi,rbp
    mov rsi,r12
    mov rdx,r14
    call memcpy@PLT
    add rbp,r14
    sub r13,r14
    be32 edi,[r12+r14]
.Lcopy_part:
    call .Lclaim
    test rax,rax
    jz .Lpayload_bad
    mov r12,rax
    mov r14d,[rbx+U]
    sub r14d,4
    cmp r14,r13
    cmova r14,r13
    mov rdi,rbp
    lea rsi,[r12+4]
    mov rdx,r14
    call memcpy@PLT
    be32 edi,[r12]
    add rbp,r14
    sub r13,r14
    jnz .Lcopy_part
    test edi,edi
    jnz .Lpayload_bad
    mov rax,r15
    mov rdx,r15
    jmp .Lpayload_done
.Lpayload_bad:
    mov rdi,r15
    call free@PLT
    xor eax,eax
.Lpayload_done:
    unframe

/* Record descriptors in physical column order. Only integer PK aliases
 * and the two implicit indexes' sqlite_schema.sql may be NULL on disk. */
.equ PK,       1
.equ I32,      2
.equ I64,      3
.equ ID,       4
.equ FLAG,     5
.equ PERCENT,  6
.equ WIDTH,    7
.equ MARGIN,   8
.equ GAP,      9
.equ INDENT,  10
.equ LEADING, 11
.equ PALETTE, 12
.equ PATH,    13
.equ THUMB,   14
.equ STR,     15
.equ DIGEST,  16
.equ NAME,    17
.equ DDL,     18
.section .rodata
.Lbooks_d:
    .byte PK,PATH,STR,STR,THUMB,I32,I32,I32,I32,I32,I32
    .byte PERCENT,FLAG,FLAG,I64,I64,DIGEST,I64,0
.Lmarks_d: .byte ID,I64,I32,I32,I32,I32,STR,STR,0
.Lprefs_d: .byte PK,WIDTH,MARGIN,GAP,INDENT,LEADING,PALETTE,FLAG,FLAG,FLAG,0
.Lroots_d: .byte PATH,0
.Lmarks_i: .byte ID,I64,ID,0
.Lroots_i: .byte PATH,ID,0
.Lschema_d: .byte NAME,NAME,NAME,ID,DDL,0
.p2align 2
.Ldescs:
    .long .Lbooks_d-.Ldescs,.Lmarks_d-.Ldescs,.Lprefs_d-.Ldescs,.Lroots_d-.Ldescs
    .long .Lmarks_i-.Ldescs,.Lroots_i-.Ldescs,.Lschema_d-.Ldescs
.Lcounts: .byte 18,8,10,1
.Lint_len: .byte 0,1,2,3,4,6,8
.Lmins: .byte 0,0,0,0,1,0,0,32,0,0,0,1,0
.p2align 3
.Lmaxs:
    .quad 0,0,0x7fffffff,0x7fffffffffffffff,0x7fffffffffffffff
    .quad 1,100,110,10,3,8,2,2
    .quad 1048576,1048576,16777216,64,64,2048

.text
/* Decode the record header and body in tandem. R12/R13 are the header
 * cursor and limit, R14 the body cursor, R15 the initialized row. Index
 * entries and schema records borrow a small row on the stack. */
.Lrecord:
    frame 96
    lea rax,[rdi+rsi]
    mov [rsp],rax
    mov [rsp+16],rdx
    mov r12,rdi
    mov eax,[rbx+TREE]
    lea rbp,[rip+.Ldescs]
    movsxd rcx,dword ptr [rbp+rax*4]
    add rbp,rcx
    mov [rsp+8],rbp
    cmp eax,MARK_INDEX
    jb .Lnew_row
    lea r15,[rsp+32]
    mov rdi,r15
    mov ecx,7
    xor eax,eax
    rep stosq
    jmp .Lrecord_begin
.Lnew_row:
    mov r15,[rbx+TABLE]
    cmp qword ptr [r15+16],1000000
    jae .Lrecord_oom
    cmp eax,2
    jne 1f
    cmp rdx,1                       /* prefs.id CHECK */
    jne .Lrecord_oom
1:  lea rcx,[rip+.Lcounts]
    movzx edi,byte ptr [rcx+rax]
    add edi,2
    mov esi,8
    call calloc@PLT
    test rax,rax
    jz .Lrecord_oom
    /* Link immediately. On failure no non-string can occupy a string slot. */
    mov rdx,[r15+8]
    test rdx,rdx
    cmovz rdx,r15
    mov [rdx],rax
    mov [r15+8],rax
    inc qword ptr [r15+16]
    mov r15,rax
.Lrecord_begin:
    mov rax,[rsp+16]
    mov [r15+8],rax
    mov rdi,r12
    mov rsi,[rsp]
    call .Lvar
    jc .Lrecord_bad
    mov rdx,rsi
    sub rdx,r12
    cmp rax,rdx
    ja .Lrecord_bad
    lea r13,[r12+rax]
    mov r12,rdi
    mov r14,r13
.Lcolumn:
    movzx r8d,byte ptr [rbp]
    test r8d,r8d
    jz .Lrecord_end
    mov rdi,r12
    mov rsi,r13
    call .Lvar
    jc .Lrecord_bad
    mov r12,rdi
    test rax,rax
    jz .Lnull
    cmp r8d,PATH
    jae .Lstring
    cmp r8d,PK
    je .Lrecord_bad
    cmp rax,6
    ja .Lint_constant
    lea rdx,[rip+.Lint_len]
    movzx ecx,byte ptr [rdx+rax]
    lea rdi,[r14+rcx]
    cmp rdi,[rsp]
    ja .Lrecord_bad
    /* Every integer domain used by store.S is nonnegative. */
    test byte ptr [r14],128
    jnz .Lrecord_bad
    xor eax,eax
1:  shl rax,8
    mov al,[r14]
    inc r14
    dec ecx
    jnz 1b
    jmp .Lint_range
.Lint_constant:
    sub rax,8
    cmp rax,1
    ja .Lrecord_bad
.Lint_range:
    lea rcx,[rip+.Lmins]
    movzx edx,byte ptr [rcx+r8]
    cmp rax,rdx
    jb .Lrecord_bad
    lea rcx,[rip+.Lmaxs]
    cmp rax,[rcx+r8*8]
    ja .Lrecord_bad
    jmp .Lfield
.Lnull:
    cmp r8d,DDL
    je .Lfield
    cmp r8d,PK
    jne .Lrecord_bad
    mov rax,[r15+8]
    jmp .Lfield
.Lstring:
    /* Odd serial types >= 13 encode UTF-8 bytes, not BLOBs. */
    cmp rax,13
    jb .Lrecord_bad
    test al,1
    jz .Lrecord_bad
    sub rax,13
    shr rax,1
    lea rcx,[rip+.Lmaxs]
    cmp rax,[rcx+r8*8]
    ja .Lrecord_bad
    lea rdx,[r14+rax]
    cmp rdx,[rsp]
    ja .Lrecord_bad
    cmp r8d,DIGEST
    jne 1f
    cmp eax,64
    jne .Lrecord_bad
1:  cmp r8d,THUMB
    ja .Lvalidate
    test eax,eax
    jnz 2f
    cmp r8d,PATH
    je .Lrecord_bad
    jmp .Lvalidate
2:  cmp byte ptr [r14],'/'
    jne .Lrecord_bad
.Lvalidate:
    mov [rsp+24],rax
    mov rdi,r14
    mov rsi,rdx
    call .Lutf8
    test eax,eax
    jne .Lrecord_bad
    mov rdi,[rsp+24]
    inc rdi
    call malloc@PLT
    test rax,rax
    jz .Lrecord_bad
    mov rdi,rax
    mov rsi,r14
    mov rdx,[rsp+24]
    call memcpy@PLT
    mov rcx,[rsp+24]
    mov byte ptr [rax+rcx],0
    add r14,rcx
.Lfield:
    mov rcx,rbp
    sub rcx,[rsp+8]
    mov [r15+rcx*8+16],rax
    inc rbp
    jmp .Lcolumn
.Lrecord_end:
    cmp r12,r13
    jne .Lrecord_bad
    cmp r14,[rsp]
    jne .Lrecord_bad
    xor eax,eax
    cmp dword ptr [rbx+TREE],MARK_INDEX
    jb .Lrecord_return
    mov rdi,r15
    cmp dword ptr [rbx+TREE],SCHEMA
    jne 1f
    call .Lschema
    jmp .Ltemp_drop
1:  call .Lindex
    jmp .Ltemp_drop
.Lrecord_bad:
    cmp dword ptr [rbx+TREE],MARK_INDEX
    jb .Lrecord_oom
    mov eax,1
.Ltemp_drop:
    mov r12d,eax
    mov rbp,[rsp+8]
1:  cmp byte ptr [rbp],0
    je 3f
    cmp byte ptr [rbp],PATH
    jb 2f
    mov rdi,[r15+16]
    call free@PLT
2:  add r15,8
    inc rbp
    jmp 1b
3:  mov eax,r12d
    jmp .Lrecord_return
.Lrecord_oom:
    mov eax,1
.Lrecord_return:
    unframe 96

/* Strict Unicode scalars, rejecting NUL and non-shortest encodings. */
.Lutf8:
    cmp rdi,rsi
    jae .Lutf_ok
    movzx eax,byte ptr [rdi]
    inc rdi
    test al,al
    jz .Lutf_bad
    jns .Lutf8
    cmp al,0xc2
    jb .Lutf_bad
    cmp al,0xf4
    ja .Lutf_bad
    cmp rdi,rsi
    jae .Lutf_bad
    mov dl,[rdi]
    mov ecx,1
    cmp al,0xe0
    jb .Lutf_tail
    inc ecx
    cmp al,0xe0
    jne 2f
    cmp dl,0xa0
    jb .Lutf_bad
2:  cmp al,0xed
    jne 3f
    cmp dl,0xa0
    jae .Lutf_bad
3:  cmp al,0xf0
    jb .Lutf_tail
    jne 4f
    cmp dl,0x90
    jb .Lutf_bad
4:  cmp al,0xf4
    jne 5f
    cmp dl,0x90
    jae .Lutf_bad
5:  inc ecx
.Lutf_tail:
    cmp rdi,rsi
    jae .Lutf_bad
    mov dl,[rdi]
    and dl,0xc0
    cmp dl,0x80
    jne .Lutf_bad
    inc rdi
    dec ecx
    jnz .Lutf_tail
    jmp .Lutf8
.Lutf_ok:
    xor eax,eax
    ret
.Lutf_bad:
    mov eax,1
    ret

/* Exact DDL as stored by SQLite after executing store.S:.Lschema. */
.section .rodata
.Ltable_type: .asciz "table"
.Lindex_type: .asciz "index"
.Lbooks: .asciz "books"
.Lmarks: .asciz "marks"
.Lprefs: .asciz "prefs"
.Lroots: .asciz "roots"
.Lmarks_idx: .asciz "sqlite_autoindex_marks_1"
.Lroots_idx: .asciz "sqlite_autoindex_roots_1"
.Lbooks_sql:
    .ascii "CREATE TABLE books("
    .ascii "id INTEGER PRIMARY KEY, path TEXT NOT NULL, title TEXT NOT NULL, author TEXT NOT NULL, thumb TEXT NOT NULL,"
    .ascii "chapter INTEGER NOT NULL, block INTEGER NOT NULL, offset INTEGER NOT NULL,"
    .ascii "start_chapter INTEGER NOT NULL, start_block INTEGER NOT NULL, start_offset INTEGER NOT NULL,"
    .ascii "percent INTEGER NOT NULL CHECK(percent BETWEEN 0 AND 100), finished INTEGER NOT NULL, hidden INTEGER NOT NULL,"
    .asciz "added INTEGER NOT NULL, stamp INTEGER NOT NULL, digest TEXT NOT NULL, opened INTEGER NOT NULL) STRICT"
.Lmarks_sql:
    .ascii "CREATE TABLE marks(book_id INTEGER NOT NULL REFERENCES books(id), seq INTEGER NOT NULL,"
    .ascii "chapter INTEGER NOT NULL, block INTEGER NOT NULL, offset INTEGER NOT NULL, [end] INTEGER NOT NULL,"
    .asciz "label TEXT NOT NULL, note TEXT NOT NULL, PRIMARY KEY(book_id,seq)) STRICT"
.Lprefs_sql:
    .ascii "CREATE TABLE prefs(id INTEGER PRIMARY KEY CHECK(id=1), width INTEGER NOT NULL, margin INTEGER NOT NULL,"
    .ascii "gap INTEGER NOT NULL, indent INTEGER NOT NULL, leading INTEGER NOT NULL, palette INTEGER NOT NULL,"
    .asciz "grid INTEGER NOT NULL, catalogue INTEGER NOT NULL, focus INTEGER NOT NULL) STRICT"
.Lroots_sql:
    .asciz "CREATE TABLE roots(path TEXT PRIMARY KEY) STRICT"
.p2align 2
.Lschema_desc:                      /* name, type, tbl_name, sql */
    .long .Lbooks-.Lschema_desc,.Ltable_type-.Lschema_desc,.Lbooks-.Lschema_desc,.Lbooks_sql-.Lschema_desc
    .long .Lmarks-.Lschema_desc,.Ltable_type-.Lschema_desc,.Lmarks-.Lschema_desc,.Lmarks_sql-.Lschema_desc
    .long .Lprefs-.Lschema_desc,.Ltable_type-.Lschema_desc,.Lprefs-.Lschema_desc,.Lprefs_sql-.Lschema_desc
    .long .Lroots-.Lschema_desc,.Ltable_type-.Lschema_desc,.Lroots-.Lschema_desc,.Lroots_sql-.Lschema_desc
    .long .Lmarks_idx-.Lschema_desc,.Lindex_type-.Lschema_desc,.Lmarks-.Lschema_desc,0
    .long .Lroots_idx-.Lschema_desc,.Lindex_type-.Lschema_desc,.Lroots-.Lschema_desc,0

.text
.Lschema:
    frame
    mov r12,rdi
    lea r13,[rip+.Lschema_desc]
    mov r14,r13
    xor r15d,r15d
1:  mov rdi,[r12+24]
    movsxd rsi,dword ptr [r14]
    add rsi,r13
    call strcmp@PLT
    test eax,eax
    jz 2f
    add r14,16
    inc r15d
    cmp r15d,6
    jb 1b
    jmp .Lschema_bad
2:  cmp dword ptr [rbx+ROOTS+r15*4],0
    jne .Lschema_bad
    mov rdi,[r12+16]
    movsxd rsi,dword ptr [r14+4]
    add rsi,r13
    call strcmp@PLT
    test eax,eax
    jnz .Lschema_bad
    mov rdi,[r12+32]
    movsxd rsi,dword ptr [r14+8]
    add rsi,r13
    call strcmp@PLT
    test eax,eax
    jnz .Lschema_bad
    mov rdi,[r12+48]
    movsxd rsi,dword ptr [r14+12]
    test rsi,rsi
    jz 3f
    test rdi,rdi
    jz .Lschema_bad
    add rsi,r13
    call strcmp@PLT
    test eax,eax
    jnz .Lschema_bad
    jmp 4f
3:  test rdi,rdi
    jnz .Lschema_bad
4:  mov rax,[r12+40]
    mov edx,[rbx+NP]
    cmp rax,rdx
    ja .Lschema_bad
    mov [rbx+ROOTS+r15*4],eax
    xor eax,eax
    jmp .Lschema_done
.Lschema_bad:
    mov eax,1
.Lschema_done:
    unframe

/* Validate both autoindexes as a whole: resolve each rowid by binary
 * search, compare keys with table data, demand strict in-order uniqueness.
 * Equal row counts then prove coverage. The monotone book_id stream lets
 * us check every marks FK with a single simultaneous scan of books. */
.Lindex:
    frame
    mov r12,rdi
    mov rdi,[r12+24]
    cmp dword ptr [rbx+TREE],ROOT_INDEX
    je 1f
    mov rdi,[r12+32]
1:  mov rcx,[rbx+TABLE]
    mov ecx,[rcx+16]
    cmp [rbx+NINDEX],ecx
    jae .Lindex_bad
    mov r8,[rbx+VECTOR]
    xor edx,edx
.Lsearch:
    cmp edx,ecx
    jae .Lindex_bad
    lea eax,[rdx+rcx]
    shr eax,1
    mov r13,[r8+rax*8]
    cmp rdi,[r13+8]
    je .Lfound
    jb 1f
    lea edx,[rax+1]
    jmp .Lsearch
1:  mov ecx,eax
    jmp .Lsearch
.Lfound:
    mov r14,[rbx+PREV]
    cmp dword ptr [rbx+TREE],ROOT_INDEX
    je .Lindex_path
    mov rdi,[r12+16]
    cmp rdi,[r13+16]
    jne .Lindex_bad
    mov rsi,[r12+24]
    cmp rsi,[r13+24]
    jne .Lindex_bad
    test r14,r14
    jz .Lcheck_book
    cmp rdi,[r14+16]
    jb .Lindex_bad
    ja .Lcheck_book
    cmp rsi,[r14+24]
    jbe .Lindex_bad
.Lcheck_book:
    mov rax,[rbx+BOOK]
1:  test rax,rax
    jz .Lindex_bad
    cmp rdi,[rax+8]
    jb .Lindex_bad
    je 2f
    mov rax,[rax]
    jmp 1b
2:  mov [rbx+BOOK],rax
    jmp .Lindex_ok
.Lindex_path:
    mov rdi,[r12+16]
    mov rsi,[r13+16]
    call strcmp@PLT
    test eax,eax
    jne .Lindex_bad
    test r14,r14
    jz .Lindex_ok
    mov rdi,[r14+16]
    mov rsi,[r13+16]
    call strcmp@PLT
    test eax,eax
    jns .Lindex_bad
.Lindex_ok:
    mov [rbx+PREV],r13
    inc dword ptr [rbx+NINDEX]
    xor eax,eax
    jmp .Lindex_done
.Lindex_bad:
    mov eax,1
.Lindex_done:
    unframe

.section .note.GNU-stack,"",@progbits
