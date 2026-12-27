/* Row ownership and relational operations. Next is the first word, so a
 * pointer-to-link is either the table or the preceding row itself. */
.text
.LfreeRow:                              /* (row,table number) */
    push rbx
    push r12
    sub rsp,8
    mov rbx,rdi
    lea rax,[rip+.LtextBits]
    mov esi,esi
    mov r12d,[rax+rsi*4]
.LfreeFields:
    bsf eax,r12d
    jz .LrowFreed
    btr r12d,eax
    mov rdi,[rbx+F+rax*8]
    call free@PLT
    jmp .LfreeFields
.LrowFreed:
    mov rdi,rbx
    add rsp,8
    pop r12
    pop rbx
    jmp free@PLT

.LclearDB:
    enter5
    mov rbx,rdi
    xor r12d,r12d
    lea r13,[rbx+BOOKS]
.LclearTable:
    mov r14,[r13+FIRST]
.LclearRow:
    test r14,r14
    jz .LclearNext
    mov rdi,r14
    mov r14,[r14+NEXT]
    mov esi,r12d
    call .LfreeRow
    jmp .LclearRow
.LclearNext:
    add r13,32
    inc r12d
    cmp r12d,4
    jb .LclearTable
    mov rdi,rbx
    mov ecx,DB_SIZE/8
    xor eax,eax
    rep stosq
    leave5

.LequalDB:
    enter5 16
    mov rax,[rdi+VERSION]
    cmp [rsi+VERSION],rax
    jne .Ldifferent
    mov rax,[rdi+CHANGE]
    cmp [rsi+CHANGE],rax
    jne .Ldifferent
    lea rbx,[rdi+BOOKS]
    add rsi,BOOKS
    mov [rsp],rsi
    xor r12d,r12d
.LequalTable:
    mov rdx,[rsp]
    mov rax,[rbx+COUNT]
    cmp [rdx+COUNT],rax
    jne .Ldifferent
    mov r13,[rbx+FIRST]
    mov r14,[rdx+FIRST]
.LequalRow:
    test r13,r13
    jz .LequalNext
    test r14,r14
    jz .Ldifferent
    mov rax,[r13+ROWID]
    cmp [r14+ROWID],rax
    jne .Ldifferent
    xor r15d,r15d
.LequalField:
    mov rdi,[r13+F+r15*8]
    mov rsi,[r14+F+r15*8]
    lea rax,[rip+.LtextBits]
    bt dword ptr [rax+r12*4],r15d
    jnc .LequalInt
    call strcmp@PLT
    test eax,eax
    jnz .Ldifferent
    jmp .LequalMore
.LequalInt:
    cmp rdi,rsi
    jne .Ldifferent
.LequalMore:
    inc r15d
    lea rax,[rip+.Lfields]
    cmp r15b,[rax+r12]
    jb .LequalField
    mov r13,[r13+NEXT]
    mov r14,[r14+NEXT]
    jmp .LequalRow
.LequalNext:
    test r14,r14
    jnz .Ldifferent
    add rbx,32
    add qword ptr [rsp],32
    inc r12d
    cmp r12d,4
    jb .LequalTable
    mov eax,1
    jmp .LequalEnd
.Ldifferent:
    xor eax,eax
.LequalEnd:
    leave5 16

/* delete(db, 1 for marks of given book, 3 for all roots, book_id) */
.Ldelete:
    enter5
    mov rbx,rdi
    mov r12d,esi
    mov r13,rdx
    mov r14,r12
    shl r14,5
    lea r14,[rbx+BOOKS+r14]
    mov r15,r14
.LdeleteNext:
    mov rdi,[r15]
    test rdi,rdi
    jz .LdeleteDone
    cmp r12d,3
    je .LdeleteRow
    cmp [rdi+F],r13
    je .LdeleteRow
    mov r15,rdi
    jmp .LdeleteNext
.LdeleteRow:
    mov rax,[rdi+NEXT]
    mov [r15],rax
    dec qword ptr [r14+COUNT]
    mov dword ptr [rbx+D_DIRTY],1
    mov esi,r12d
    call .LfreeRow
    jmp .LdeleteNext
.LdeleteDone:
    xor eax,eax
    cmp r14,r15
    cmovne rax,r15
    mov [r14+LAST],rax
    xor eax,eax
    leave5

/* Materialize in declaration order. Text fields must be independent from
 * the statement: reset preserves bindings and a re-bind can free them. */
.LmakeRow:
    enter5
    mov rbx,rdi
    mov r12d,esi
    lea rax,[rip+.Lfields]
    movzx r13d,byte ptr [rax+r12]
    lea rsi,[r13*8+F]
    mov edi,1
    call calloc@PLT
    mov r14,rax
    test rax,rax
    jz .Lmade
    xor r15d,r15d
.LfieldCopy:
    mov eax,r15d
    cmp r12d,1
    je .LmarkOrder
    cmp r12d,2
    jne .LgetBind
    dec eax
    jns .LgetBind
    mov eax,1                          /* prefs.id */
    jmp .LputField
.LmarkOrder:
    add eax,6
    and eax,7
.LgetBind:
    mov rax,[rbx+S_BIND+rax*8]
    lea rcx,[rip+.LtextBits]
    bt dword ptr [rcx+r12*4],r15d
    jnc .LputField
    mov rdi,rax
    call strdup@PLT
    test rax,rax
    jz .LmakeFail
.LputField:
    mov [r14+F+r15*8],rax
    inc r15d
    cmp r15d,r13d
    jb .LfieldCopy
    mov rax,r14
    jmp .Lmade
.LmakeFail:
    mov rdi,r14
    mov esi,r12d
    call .LfreeRow
    xor eax,eax
.Lmade:
    leave5

/* A statement can batch up to a million inserts across resets. Keep a
 * transient open-addressed key index of borrowed row pointers. No other
 * statement can change the lists meanwhile. Slots stay <= half full; use
 * triangular probes over a power of two and always confirm exact equality.
 * A pathological collision chain fails safely rather than monopolizing the
 * UI. Inputs: slots, mask, row, table number. Result: matching/empty slot. */
.Lprobe:
    enter5
    mov rbx,rdi
    mov r12,rsi
    mov r13,rdx
    mov r14d,ecx
    mov rax,[r13+F]
    cmp r14d,3
    je .LhashPath
    cmp r14d,1
    jne .Lmix
    rol rax,29
    xor rax,[r13+F+8]
    jmp .Lmix
.LhashPath:
    mov rdx,rax
    mov rax,0xcbf29ce484222325
    mov rsi,0x100000001b3
.LhashByte:
    movzx ecx,byte ptr [rdx]
    inc rdx
    test ecx,ecx
    jz .Lmix
    xor rax,rcx
    imul rax,rsi
    jmp .LhashByte
.Lmix:
    mov rcx,0x9e3779b97f4a7c15
    imul rax,rcx
    mov rcx,rax
    shr rcx,32
    xor rax,rcx
    xor r15d,r15d
.LprobeNext:
    and rax,r12
    lea rdx,[rbx+rax*8]
    mov rcx,[rdx]
    test rcx,rcx
    jz .LprobeHit
    mov rdi,[r13+F]
    mov rsi,[rcx+F]
    cmp r14d,3
    je .LprobePath
    cmp rdi,rsi
    jne .LprobeAgain
    cmp r14d,1
    jne .LprobeHit
    mov rdi,[r13+F+8]
    cmp [rcx+F+8],rdi
    je .LprobeHit
    jmp .LprobeAgain
.LprobePath:
    /* BINARY equality, inlined to keep the candidate slot in rdx. */
1:  mov cl,[rdi]
    cmp cl,[rsi]
    jne .LprobeAgain
    inc rdi
    inc rsi
    test cl,cl
    jnz 1b
.LprobeHit:
    mov rax,rdx
    jmp .LprobeEnd
.LprobeAgain:
    inc r15d
    add rax,r15
    cmp r15d,4096
    jb .LprobeNext
    xor eax,eax
.LprobeEnd:
    leave5

/* Find the slot for the incoming row. On growth rebuild from the canonical
 * linked list; preserve the previous index on any allocation/probe failure. */
.Lslot:
    enter5 16
    mov rbx,rdi                         /* statement */
    mov r12,rsi                         /* table */
    mov r13,rdx                         /* candidate */
    mov r14d,ecx                        /* table number */
    mov rax,[r12+COUNT]
    lea rax,[rax*2+2]
    cmp rax,[rbx+S_CAP]
    jbe .Llookup
    mov edi,16
1:  cmp rdi,rax
    jae 2f
    add rdi,rdi
    jmp 1b
2:  mov [rsp+8],rdi
    mov esi,8
    call calloc@PLT
    test rax,rax
    jz .LslotEnd
    mov [rsp],rax
    mov r15,[r12+FIRST]
.Lrebuild:
    test r15,r15
    jz .Linstall
    mov rdi,[rsp]
    mov rsi,[rsp+8]
    dec rsi
    mov rdx,r15
    mov ecx,r14d
    call .Lprobe
    test rax,rax
    jz .LindexFail
    cmp qword ptr [rax],0
    jne .LindexFail
    mov [rax],r15
    mov r15,[r15+NEXT]
    jmp .Lrebuild
.Linstall:
    mov rdi,[rbx+S_INDEX]
    call free@PLT
    mov rax,[rsp]
    mov [rbx+S_INDEX],rax
    mov rax,[rsp+8]
    mov [rbx+S_CAP],rax
.Llookup:
    mov rdi,[rbx+S_INDEX]
    mov rsi,[rbx+S_CAP]
    dec rsi
    mov rdx,r13
    mov ecx,r14d
    call .Lprobe
    jmp .LslotEnd
.LindexFail:
    mov rdi,[rsp]
    call free@PLT
    xor eax,eax
.LslotEnd:
    leave5 16

/* insert(stmt, table no). Keep all lists in signed rowid order. All errors
 * precede mutation so a failed statement leaves earlier statements intact. */
.Linsert:
    enter5 16
    mov r12,rdi
    mov r13d,esi
    mov rbx,r13
    shl rbx,5
    add rbx,[r12+S_DB]
    add rbx,BOOKS
    call .LmakeRow
    mov r14,rax
    test rax,rax
    mov eax,NOMEM
    jz .LinsertEnd
    cmp r13d,1
    je .LinsertMark
    test r13d,r13d
    jnz .LinsertKey
    cmp qword ptr [r14+F+11*8],100
    ja .Lconstraint
    jmp .LinsertKey
.LinsertMark:
    /* store.S writes every mark for a book with a single statement. */
    mov rdx,[r14+F]
    test rdx,rdx
    jz .Lconstraint
    cmp rdx,[r12+S_CACHE]
    je .LinsertKey
    mov rax,[r12+S_DB]
    mov rax,[rax+BOOKS+FIRST]
.LmarkFK:
    test rax,rax
    jz .Lconstraint
    cmp [rax+ROWID],rdx
    je .LmarkFound
    jg .Lconstraint
    mov rax,[rax+NEXT]
    jmp .LmarkFK
.LmarkFound:
    mov [r12+S_CACHE],rdx
.LinsertKey:
    mov rdi,r12
    mov rsi,rbx
    mov rdx,r14
    mov ecx,r13d
    call .Lslot
    test rax,rax
    jz .LindexError
    mov [rsp+8],rax
    mov r15,[rax]
    test r15,r15
    jz .LnewRow
    cmp r13d,1
    je .Lconstraint
    cmp r13d,3
    mov eax,0
    je .LinsertDrop                    /* ON CONFLICT DO NOTHING */
    /* Existing book or prefs row. Preserve list links and index pointers
     * by swapping field ownership, then free the superseded values. */
    lea rax,[rip+.Lfields]
    movzx ecx,byte ptr [rax+r13]
.LswapFields:
    dec ecx
    mov rax,[r14+F+rcx*8]
    mov rdx,[r15+F+rcx*8]
    mov [r15+F+rcx*8],rax
    mov [r14+F+rcx*8],rdx
    jnz .LswapFields
    mov rdi,r14
    mov esi,r13d
    call .LfreeRow
    jmp .Llinked
.LnewRow:
    cmp qword ptr [rbx+COUNT],MAX_ROWS
    jae .Lfull
    mov r15,[rbx+LAST]
    test r15,r15
    cmovz r15,rbx
    test r13d,1                        /* automatic rowid for marks/roots */
    jnz .Lappend
    mov rdx,[r14+F]
    mov [r14+ROWID],rdx
    cmp r15,rbx
    je .Lcursor
    cmp [r15+ROWID],rdx
    jl .Lcursor
    mov r15,[r12+S_CACHE]              /* monotone inserts before the tail */
    test r15,r15
    jz .LfromHead
    cmp [r15+ROWID],rdx
    jl .LseekId
.LfromHead:
    mov r15,rbx
.LseekId:
    mov rdi,[r15]
    test rdi,rdi
    jz .Lcursor
    cmp [rdi+ROWID],rdx
    jge .Lcursor
    mov r15,rdi
    jmp .LseekId
.Lcursor:
    mov [r12+S_CACHE],r14
    jmp .LnewLink
.Lappend:
    mov eax,1
    cmp r15,rbx
    je .LappendId
    mov rax,[r15+ROWID]
    inc rax
    jo .Lfull
.LappendId:
    mov [r14+ROWID],rax
.LnewLink:
    mov rax,[rsp+8]
    mov [rax],r14
    inc qword ptr [rbx+COUNT]
    mov rax,[r15]
    mov [r14+NEXT],rax
    mov [r15],r14
    cmp qword ptr [r14+NEXT],0
    jne .Llinked
    mov [rbx+LAST],r14
.Llinked:
    mov rax,[r12+S_DB]
    mov dword ptr [rax+D_DIRTY],1
    xor eax,eax
    jmp .LinsertEnd
.LindexError:
    mov eax,NOMEM
    jmp .LinsertDrop
.Lconstraint:
    mov eax,CONSTRAINT
    jmp .LinsertDrop
.Lfull:
    mov eax,FULL
.LinsertDrop:
    mov [rsp],eax
    mov rdi,r14
    mov esi,r13d
    call .LfreeRow
    mov eax,[rsp]
.LinsertEnd:
    leave5 16

/* qsort comparators on pointers to rows. ORDER BY path uses SQLite BINARY
 * collation and table-scan rowid as the stable tie-break for duplicate keys. */
.LcmpPath:
    push rbx
    push r12
    sub rsp,8
    mov rbx,[rdi]
    mov r12,[rsi]
    mov rdi,[rbx+F+8]
    mov rsi,[r12+F+8]
    call strcmp@PLT
    mov rdi,rbx
    mov rsi,r12
    add rsp,8
    pop r12
    pop rbx
    test eax,eax
    jnz .LcmpEnd
    jmp .LcmpId
.LcmpBooks:
    mov rdi,[rdi]
    mov rsi,[rsi]
    mov rax,[rsi+F+17*8]
    cmp rax,[rdi+F+17*8]
    jne .LcmpResult
.LcmpId:
    mov rax,[rdi+ROWID]
    cmp rax,[rsi+ROWID]
    jmp .LcmpResult
.LcmpMarks:
    mov rdi,[rdi]
    mov rsi,[rsi]
    mov rax,[rdi+F+8]
    cmp rax,[rsi+F+8]
.LcmpResult:
    setg al
    setl dl
    sub al,dl
    movsx eax,al
.LcmpEnd:
    ret

/* collect(stmt,opcode) allocates an array of borrowed row pointers. */
.Lcollect:
    enter5
    mov rbx,rdi
    mov r12d,esi
    mov r13d,esi
    sub r13d,Q_BOOKS
    cmp esi,Q_JSON
    jne 1f
    xor r13d,r13d
1:  shl r13,5
    add r13,[rbx+S_DB]
    add r13,BOOKS
    mov rdi,[r13+COUNT]
    test rdi,rdi
    jz .Lcollected
    mov eax,CORRUPT
    cmp rdi,MAX_ROWS
    ja .LcollectEnd
    shl rdi,3
    call malloc@PLT
    mov [rbx+S_ROWS],rax
    mov r14,rax
    test rax,rax
    mov eax,NOMEM
    jz .LcollectEnd
    xor r15d,r15d
    mov rdx,[r13+FIRST]
.LcollectRow:
    test rdx,rdx
    jz .LsortRows
    cmp r12d,Q_MARKS
    je .LfilterMarks
    cmp r12d,Q_PREFS
    je .LfilterPrefs
    cmp r12d,Q_JSON
    jne .Ltake
    cmp qword ptr [rdx+F+13*8],0
    jne .Lskip
    mov rax,[rdx+F+8]
    cmp byte ptr [rax],'/'
    jne .Lskip
    jmp .Ltake
.LfilterMarks:
    mov rax,[rbx+S_BIND]
    cmp [rdx+F],rax
    jne .Lskip
    jmp .Ltake
.LfilterPrefs:
    cmp qword ptr [rdx+F],1
    jne .Lskip
.Ltake:
    mov eax,CORRUPT
    cmp r15,[r13+COUNT]
    jae .LcollectEnd
    mov [r14+r15*8],rdx
    inc r15
.Lskip:
    mov rdx,[rdx+NEXT]
    jmp .LcollectRow
.LsortRows:
    mov [rbx+S_COUNT],r15
    cmp r15,2
    jb .Lcollected
    lea rcx,[rip+.LcmpBooks]
    cmp r12d,Q_BOOKS
    je .Lsort
    lea rcx,[rip+.LcmpMarks]
    cmp r12d,Q_MARKS
    je .Lsort
    lea rcx,[rip+.LcmpPath]
    cmp r12d,Q_JSON
    jne .Lcollected
.Lsort:
    mov rdi,r14
    mov rsi,r15
    mov edx,8
    call qsort@PLT
.Lcollected:
    xor eax,eax
.LcollectEnd:
    leave5

/* Build SQLite's compact JSON object, including control character escapes.
 * Bounding pass: 7 bytes/row besides quoted contents cover quotes, comma,
 * colon and at most 3 decimal digits. No locale or floating point needed. */
.section .rodata
.Lescapes: .byte 'b','t','n',0,'f','r'
.text
.Ljson:
    enter5
    mov rbx,rdi
    mov r12,[rbx+S_ROWS]
    mov r13,[rbx+S_COUNT]
    mov edi,3
    xor r14d,r14d
.LjsonMeasure:
    cmp r14,r13
    jae .LjsonAlloc
    mov rax,[r12+r14*8]
    mov rsi,[rax+F+8]
    add rdi,7
.LjsonByte:
    movzx eax,byte ptr [rsi]
    inc rsi
    test eax,eax
    jz .LjsonMeasured
    inc rdi
    cmp al,32
    jb .LjsonCtrl
    cmp al,34
    je .LjsonEsc
    cmp al,92
    jne .LjsonByte
.LjsonEsc:
    inc rdi
    jmp .LjsonByte
.LjsonCtrl:
    add rdi,5
    jmp .LjsonByte
.LjsonMeasured:
    inc r14
    cmp rdi,MAX_FILE
    jbe .LjsonMeasure
    mov eax,TOOBIG
    jmp .LjsonEnd
.LjsonAlloc:
    call malloc@PLT
    mov [rbx+S_DATA],rax
    mov rdi,rax
    test rax,rax
    mov eax,NOMEM
    jz .LjsonEnd
    mov al,'{'
    stosb
    xor r14d,r14d
    lea r9,[rip+.Lhex]
    lea r10,[rip+.Lescapes]
.LjsonPair:
    cmp r14,r13
    jae .LjsonDone
    mov r15,[r12+r14*8]
    mov rsi,[r15+F+8]
    test r14,r14
    jz 1f
    mov al,','
    stosb
1:  mov al,34
    stosb
.LjsonChars:
    lodsb
    test al,al
    jz .LjsonNumber
    cmp al,32
    jb .LjsonControl
    cmp al,34
    je .LjsonSlash
    cmp al,92
    jne .LjsonEmit
.LjsonSlash:
    mov byte ptr [rdi],92
    inc rdi
.LjsonEmit:
    stosb
    jmp .LjsonChars
.LjsonControl:
    movzx edx,al
    mov al,92
    stosb
    lea ecx,[rdx-8]
    cmp ecx,5
    ja .LjsonUnicode
    mov al,[r10+rcx]
    test al,al
    jnz .LjsonEmit
.LjsonUnicode:
    mov al,'u'
    stosb
    mov ax,0x3030
    stosw
    mov ecx,edx
    shr ecx,4
    and edx,15
    mov al,[r9+rcx]
    stosb
    mov al,[r9+rdx]
    jmp .LjsonEmit
.LjsonNumber:
    mov ax,0x3a22                      /* ": */
    stosw
    mov rax,[r15+F+11*8]
    cmp rax,100
    ja .LbadPercent
    je .Lhundred
    cmp qword ptr [r15+F+12*8],0
    jne .Lhundred
    xor edx,edx
    mov ecx,10
    div ecx
    test eax,eax
    jz .LoneDigit
    add al,'0'
    stosb
.LoneDigit:
    lea eax,[rdx+'0']
    stosb
    jmp .LjsonNext
.Lhundred:
    mov al,'1'
    stosb
    mov ax,0x3030
    stosw
.LjsonNext:
    inc r14
    jmp .LjsonPair
.LbadPercent:
    mov eax,CORRUPT
    jmp .LjsonEnd
.LjsonDone:
    mov ax,'}'
    stosw
    mov qword ptr [rbx+S_COUNT],1
    xor eax,eax
.LjsonEnd:
    leave5
