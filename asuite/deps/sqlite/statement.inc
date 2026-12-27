.text
.macro execMatch str,target
    mov rdi,r12
    lea rsi,[rip+\str]
    call strcmp@PLT
    test eax,eax
    jz \target
.endm
public sqlite3_exec
    enter5
    mov rbx,rdi
    mov r12,rsi
    test r8,r8
    jz 1f
    mov qword ptr [r8],0
1:  mov eax,MISUSE
    test rbx,rbx
    jz .LexecEnd
    test r12,r12
    jz .LexecEnd
    test rdx,rdx
    jnz .LexecEnd
    cmp qword ptr [rbx+D_STMT],0
    jne .LexecEnd
    execMatch .Lbegin,.LexecBegin
    execMatch .Lpragmas,.LexecBegin
    cmp dword ptr [rbx+D_TX],1
    jne .LexecError
    execMatch .Lrollback,.LexecRollback
    cmp dword ptr [rbx+D_FATAL],0
    jne .LexecError
    execMatch .Lcommit,.LexecCommit
    execMatch .Lschema,.LexecCreate
    execMatch .LclearRoots,.LexecClear
.LexecError:
    mov eax,1
    jmp .LexecEnd
.LexecBegin:
    mov rdi,rbx
    mov esi,1
    call .Lstart
    jmp .LexecEnd
.LexecRollback:
    mov rdi,rbx
    call .LendTransaction
    jmp .LexecEnd
.LexecCommit:
    mov rdi,rbx
    call .LdoCommit
    jmp .LexecEnd
.LexecCreate:
    cmp qword ptr [rbx+VERSION],0
    jne .LexecError
    mov qword ptr [rbx+VERSION],1
    mov dword ptr [rbx+D_DIRTY],1
    xor eax,eax
    jmp .LexecEnd
.LexecClear:
    cmp qword ptr [rbx+VERSION],1
    jne .LexecError
    mov rdi,rbx
    mov esi,3
    xor edx,edx
    call .Ldelete
.LexecEnd:
    leave5
endfn sqlite3_exec

public sqlite3_prepare_v2
    enter5 16
    mov rbx,rdi
    mov r12,rsi
    mov r13,rcx
    mov [rsp],r8
    mov eax,MISUSE
    test rcx,rcx
    jz .LprepareEnd
    mov qword ptr [rcx],0
    test rbx,rbx
    jz .LprepareEnd
    test r12,r12
    jz .LprepareEnd
    cmp qword ptr [rbx+D_STMT],0
    jne .LprepareEnd
    cmp dword ptr [rbx+D_FATAL],0
    jne .LprepareEnd
    mov rdi,r12
    mov esi,edx
    cmp esi,4096
    jbe 1f
    mov esi,4096
1:  call strnlen@PLT
    mov r14,rax
    lea r15,[rip+.Lqueries]
.LmatchNext:
    movsxd rdi,dword ptr [r15]
    add rdi,r15
    mov [rsp+8],rdi
    call strlen@PLT
    cmp rax,r14
    jne .LmatchAdvance
    mov rdi,[rsp+8]
    mov rsi,r12
    mov rdx,r14
    call memcmp@PLT
    test eax,eax
    jz .LmatchFound
.LmatchAdvance:
    add r15,16
    lea rax,[rip+.LqueriesEnd]
    cmp r15,rax
    jb .LmatchNext
    mov eax,1
    jmp .LprepareEnd
.LmatchFound:
    mov edi,1
    mov esi,S_SIZE
    call calloc@PLT
    test rax,rax
    jz .LprepareOOM
    mov [rax+S_DB],rbx
    mov [rax+S_META],r15
    mov [rbx+D_STMT],rax
    mov [r13],rax
    mov rcx,[rsp]
    test rcx,rcx
    jz 1f
    add r12,r14
    mov [rcx],r12
1:  xor eax,eax
    jmp .LprepareEnd
.LprepareOOM:
    mov eax,NOMEM
.LprepareEnd:
    leave5 16
endfn sqlite3_prepare_v2

/* Bindings must match the known query signature. Only STATIC and TRANSIENT
 * text are used/supported; either way the statement takes its own copy. */
.macro validateBind bad
    mov eax,MISUSE
    test rdi,rdi
    jz \bad
    cmp dword ptr [rdi+S_STATE],0
    jne \bad
    mov r9,[rdi+S_META]
    movzx r10d,byte ptr [r9+Q_IN]
    dec esi
    mov eax,RANGE
    cmp esi,r10d
    jae \bad
    mov eax,MISMATCH
    bt dword ptr [r9+Q_TEXT_IN],esi
.endm
public sqlite3_bind_int64
    validateBind .LbindIntEnd
    jc .LbindIntEnd
    mov [rdi+S_BIND+rsi*8],rdx
    bts dword ptr [rdi+S_MASK],esi
    xor eax,eax
.LbindIntEnd:
    ret
endfn sqlite3_bind_int64

public sqlite3_bind_text
    enter5
    validateBind .LbindTextEnd
    jnc .LbindTextEnd
    test rdx,rdx
    jz .LbindTextEnd
    cmp r8,-1
    je 1f
    test r8,r8
    jnz .LbindTextEnd
1:  mov rbx,rdi
    mov r12d,esi
    mov r13,rdx
    mov r14d,ecx
    test ecx,ecx
    js .LbindCString
    mov eax,TOOBIG
    cmp ecx,16777216
    ja .LbindTextEnd
    mov rdi,r13
    xor esi,esi
    mov edx,r14d
    call memchr@PLT
    test rax,rax
    mov eax,MISMATCH
    jnz .LbindTextEnd
    jmp .LduplicateText
.LbindCString:
    mov rdi,r13
    mov esi,16777217
    call strnlen@PLT
    mov r14,rax
    cmp rax,16777216
    mov eax,TOOBIG
    ja .LbindTextEnd
.LduplicateText:
    mov rdi,r13
    mov rsi,r14
    call strndup@PLT
    mov r15,rax
    test rax,rax
    mov eax,NOMEM
    jz .LbindTextEnd
    mov rdi,[rbx+S_BIND+r12*8]
    mov [rbx+S_BIND+r12*8],r15
    bts dword ptr [rbx+S_MASK],r12d
    call free@PLT
    xor eax,eax
.LbindTextEnd:
    leave5
endfn sqlite3_bind_text

public sqlite3_step
    enter5
    mov rbx,rdi
    mov eax,MISUSE
    test rbx,rbx
    jz .LstepEnd
    mov r12,[rbx+S_DB]
    mov r13,[rbx+S_META]
    movzx r14d,byte ptr [r13+Q_OP]
    cmp dword ptr [rbx+S_STATE],1
    je .LnextResult
    cmp dword ptr [rbx+S_STATE],0
    je .LstepFirst
    mov eax,[rbx+S_RC]
    test eax,eax
    jnz .LstepEnd
    jmp .LstepDone
.LstepFirst:
    movzx ecx,byte ptr [r13+Q_IN]
    mov edx,1
    shl edx,cl
    dec edx
    mov eax,CONSTRAINT
    cmp [rbx+S_MASK],edx
    jne .LstepError
    cmp dword ptr [r12+D_TX],0
    jne .LstepOpen
    mov eax,MISUSE
    cmp r14d,Q_WRITE
    jae .LstepError
    mov rdi,r12
    mov esi,2
    call .Lstart
    test eax,eax
    jnz .LstepError
.LstepOpen:
    cmp r14d,Q_BOOKS
    jb .LstepScalar
    mov eax,1
    cmp qword ptr [r12+VERSION],1
    jne .LstepError
    cmp r14d,Q_WRITE
    jae .LstepWrite
    mov rdi,rbx
    mov esi,r14d
    call .Lcollect
    test eax,eax
    jnz .LstepError
    cmp r14d,Q_JSON
    jne .LnextResult
    mov rdi,rbx
    call .Ljson
    test eax,eax
    jnz .LstepError
    jmp .LnextResult
.LstepScalar:
    mov rax,[r12+VERSION]
    cmp r14d,Q_VERSION
    je .LscalarReady
    cmp r14d,Q_REV
    jne .LschemaScalar
    mov rax,[r12+D_REV]
    jmp .LscalarReady
.LschemaScalar:
    /* A decoded nonempty schema has exactly four tables and the two
     * automatic primary-key indices. Triggers/other tables fail decode. */
    mov ecx,6
    cmp r14d,Q_COUNT
    je 1f
    mov ecx,4
1:  imul rax,rcx
.LscalarReady:
    mov [rbx+S_DATA],rax
    mov qword ptr [rbx+S_COUNT],1
.LnextResult:
    mov rax,[rbx+S_POS]
    cmp rax,[rbx+S_COUNT]
    jae .LstepDone
    inc qword ptr [rbx+S_POS]
    lea rdx,[rbx+S_DATA]
    cmp r14d,Q_BOOKS
    jb .LstepRow
    cmp r14d,Q_JSON
    je .LstepRow
    mov rdx,[rbx+S_ROWS]
    mov rdx,[rdx+rax*8]
    movzx ecx,byte ptr [r13+Q_SKIP]
    lea rdx,[rdx+F+rcx*8]
.LstepRow:
    mov [rbx+S_CUR],rdx
    mov dword ptr [rbx+S_STATE],1
    mov eax,ROW
    jmp .LstepEnd
.LstepWrite:
    cmp r14d,Q_DELETE
    je .LstepDelete
    mov rdi,rbx
    lea esi,[r14-Q_WRITE]
    call .Linsert
    jmp .LstepWritten
.LstepDelete:
    mov rdi,r12
    mov esi,1
    mov rdx,[rbx+S_BIND]
    call .Ldelete
.LstepWritten:
    test eax,eax
    jnz .LstepError
.LstepDone:
    mov dword ptr [rbx+S_STATE],2
    mov qword ptr [rbx+S_CUR],0
    mov eax,DONE
    jmp .LstepEnd
.LstepError:
    mov [rbx+S_RC],eax
    mov dword ptr [rbx+S_STATE],3
.LstepEnd:
    leave5
endfn sqlite3_step

/* Column views are borrowed until step/reset/finalize. No coercion: the
 * reader first checks SQLITE_INTEGER/SQLITE_TEXT for strict schema columns. */
.Lcolumn:
    xor edx,edx
    mov eax,5                           /* SQLITE_NULL */
    test rdi,rdi
    jz 1f
    mov r8,[rdi+S_CUR]
    test r8,r8
    jz 1f
    mov r9,[rdi+S_META]
    movzx ecx,byte ptr [r9+Q_OUT]
    cmp esi,ecx
    jae 1f
    mov esi,esi
    mov rdx,[r8+rsi*8]
    mov eax,1
    bt dword ptr [r9+Q_TEXT_OUT],esi
    jnc 1f
    mov eax,3
1:  ret
public sqlite3_column_type
    jmp .Lcolumn
endfn sqlite3_column_type
public sqlite3_column_int64
    sub rsp,8
    call .Lcolumn
    add rsp,8
    cmp eax,1
    mov eax,0
    cmove rax,rdx
    ret
endfn sqlite3_column_int64
public sqlite3_column_text
    sub rsp,8
    call .Lcolumn
    add rsp,8
    cmp eax,3
    mov eax,0
    cmove rax,rdx
    ret
endfn sqlite3_column_text
public sqlite3_column_bytes
    sub rsp,8
    call .Lcolumn
    add rsp,8
    cmp eax,3
    jne 1f
    mov rdi,rdx
    jmp strlen@PLT
1:  xor eax,eax
    ret
endfn sqlite3_column_bytes

public sqlite3_reset
.Lreset:
    enter5
    mov rbx,rdi
    mov eax,MISUSE
    test rbx,rbx
    jz .LresetEnd
    mov r12,[rbx+S_DB]
    mov r13d,[rbx+S_RC]
    mov rdi,[rbx+S_ROWS]
    call free@PLT
    mov rax,[rbx+S_META]
    cmp byte ptr [rax+Q_OP],Q_JSON
    jne 1f
    mov rdi,[rbx+S_DATA]
    call free@PLT
1:  mov qword ptr [rbx+S_RC],0
    lea rdi,[rbx+S_CUR]
    mov ecx,(S_INDEX-S_CUR)/8
    xor eax,eax
    rep stosq
    cmp dword ptr [r12+D_TX],2
    jne 2f
    mov rdi,r12
    call .LendTransaction
    test r13d,r13d
    cmovz r13d,eax
2:  mov eax,r13d
.LresetEnd:
    leave5
endfn sqlite3_reset

public sqlite3_finalize
    enter5
    xor eax,eax
    test rdi,rdi
    jz .LfinalEnd
    mov rbx,rdi
    mov r12,[rbx+S_DB]
    call .Lreset
    mov r13d,eax
    mov rax,[rbx+S_META]
    mov r14d,[rax+Q_TEXT_IN]
.LfreeBind:
    bsf eax,r14d
    jz .LfreeStatement
    btr r14d,eax
    mov rdi,[rbx+S_BIND+rax*8]
    call free@PLT
    jmp .LfreeBind
.LfreeStatement:
    mov rdi,[rbx+S_INDEX]
    call free@PLT
    mov rdi,rbx
    call free@PLT
    mov qword ptr [r12+D_STMT],0
    cmp dword ptr [r12+D_CLOSED],0
    je 1f
    mov rdi,r12
    call .Ldestroy
1:  mov eax,r13d
.LfinalEnd:
    leave5
endfn sqlite3_finalize
