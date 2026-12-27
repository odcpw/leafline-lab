/* Linux/x86-64. Use a pinned directory for all I/O, and recheck that both
 * the caller's path and the pinned name still refer to our single-link fd.
 * openat2(RESOLVE_NO_SYMLINKS) covers every parent component, not just leaf. */
.section .rodata
.Ldot: .asciz "."
.Lslash: .asciz "/"
.Ljournal: .asciz "-journal"
.Lwal: .asciz "-wal"
.Lshm: .asciz "-shm"
.Lhex: .ascii "0123456789abcdef"
.p2align 3
.Lhow: .quad 0x90000,0,4               /* O_DIRECTORY | O_CLOEXEC */
.text
.LopenDir:
    mov rsi,rdi
    mov edi,-100
    lea rdx,[rip+.Lhow]
    mov r10d,24
    mov eax,437
    syscall
    ret

/* named(fd, dirfd, name) -> 0 if identity, type and ownership check out. */
.Lnamed:
    enter5 288
    mov r12d,esi
    mov r13,rdx
    mov rsi,rsp
    call fstat@PLT
    test eax,eax
    jnz .LbadName
    cmp qword ptr [rsp+16],1
    jne .LbadName
    mov eax,[rsp+24]
    and eax,0170000
    cmp eax,0100000
    jne .LbadName
    call geteuid@PLT
    cmp eax,[rsp+28]
    jne .LbadName
    mov edi,r12d
    mov rsi,r13
    lea rdx,[rsp+144]
    mov ecx,0x100
    call fstatat@PLT
    test eax,eax
    jnz .LbadName
    mov rax,[rsp]
    cmp [rsp+144],rax
    jne .LbadName
    mov rax,[rsp+8]
    cmp [rsp+152],rax
    jne .LbadName
    cmp qword ptr [rsp+160],1
    jne .LbadName
    xor eax,eax
    jmp .LnameReturn
.LbadName:
    mov eax,IOERR
.LnameReturn:
    leave5 288

.Lmoved:
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov rdi,[rbx+D_PARENT]
    call .LopenDir
    mov r13d,IOERR
    test eax,eax
    js .LmovedEnd
    mov r12d,eax
    mov edi,[rbx+D_FD]
    mov esi,r12d
    mov rdx,[rbx+D_NAME]
    call .Lnamed
    mov r13d,eax
    mov edi,r12d
    call close@PLT
    test r13d,r13d
    jnz .LmovedEnd
    mov edi,[rbx+D_FD]
    mov esi,[rbx+D_DIR]
    mov rdx,[rbx+D_NAME]
    call .Lnamed
    mov r13d,eax
.LmovedEnd:
    mov eax,r13d
    pop r13
    pop r12
    pop rbx
    ret

/* Refuse even dangling links or empty sidecars. There is no recovery or WAL
 * implementation here. Only an unambiguous ENOENT means absence. */
.macro absent suffix
    mov rdi,r12
    lea rsi,[rip+\suffix]
    call strcpy@PLT
    mov edi,[rbx+D_DIR]
    mov rsi,rsp
    lea rdx,[rsp+256]
    mov r10d,0x100
    mov eax,262                         /* newfstatat */
    syscall
    cmp rax,-2
    jne .Lunsafe
.endm
.Lcurrent:
    enter5 400
    mov rbx,rdi
    call .Lmoved
    test eax,eax
    jnz .Lunsafe
    mov rdi,rsp
    mov rsi,[rbx+D_NAME]
    call stpcpy@PLT
    mov r12,rax
    absent .Ljournal
    absent .Lwal
    absent .Lshm
    xor eax,eax
    jmp .LcurrentEnd
.Lunsafe:
    mov eax,IOERR
.LcurrentEnd:
    leave5 400

public sqlite3_open_v2
    enter5
    mov r12,rsi
    mov r13,rdi
    mov r14d,edx
    mov r15d,CANTOPEN
    test rsi,rsi
    jz .LopenReturn
    mov qword ptr [r12],0
    test rcx,rcx
    jnz .LopenReturn
    test rdi,rdi
    jz .LopenReturn
    and edx,~0x1000004                  /* optional CREATE, NOFOLLOW */
    cmp edx,2                           /* READWRITE */
    jne .LopenReturn
    mov esi,4096
    call strnlen@PLT
    cmp eax,4096
    jae .LopenReturn
    mov edi,1
    mov esi,D_SIZE
    call calloc@PLT
    mov r15d,NOMEM
    test rax,rax
    jz .LopenReturn
    mov rbx,rax
    mov qword ptr [rbx+D_FD],-1
    mov qword ptr [rbx+D_REV],1
    mov rdi,r13
    mov esi,'/'
    call strrchr@PLT
    lea rdi,[rip+.Ldot]
    test rax,rax
    jz .LparentDup
    mov rdx,rax
    sub rdx,r13
    lea rdi,[rip+.Lslash]
    mov r13,rax
    inc r13
    test rdx,rdx
    jz .LparentDup
    mov rdi,rax
    sub rdi,rdx
    mov rsi,rdx
    call strndup@PLT
    jmp .LparentDone
.LparentDup:
    call strdup@PLT
.LparentDone:
    mov [rbx+D_PARENT],rax
    test rax,rax
    jz .LopenFail
    mov rdi,r13
    call strdup@PLT
    mov [rbx+D_NAME],rax
    test rax,rax
    jz .LopenFail
    mov rdi,rax
    call strlen@PLT
    mov r15d,CANTOPEN
    dec eax
    cmp eax,246                         /* leave space for -journal */
    ja .LopenFail
    mov rdi,[rbx+D_PARENT]
    call .LopenDir
    test eax,eax
    js .LopenFail
    mov [rbx+D_DIR],eax
    mov edi,eax
    mov rsi,[rbx+D_NAME]
    mov edx,0xa0802                     /* RDWR, NONBLOCK, CLOEXEC, NOFOLLOW */
    test r14d,4
    jz .LopenExisting
    or edx,0x40
.LopenExisting:
    mov ecx,0600
    xor eax,eax
    call openat@PLT
    test eax,eax
    js .LopenFail
    mov [rbx+D_FD],eax
    mov rdi,rbx
    call .Lmoved
    test eax,eax
    jnz .LopenFail
    mov [r12],rbx
    xor r15d,r15d
    jmp .LopenReturn
.LopenFail:
    mov rdi,rbx
    call .Ldestroy
.LopenReturn:
    mov eax,r15d
    leave5
endfn sqlite3_open_v2

public sqlite3_busy_timeout
    mov eax,MISUSE
    test rdi,rdi
    jz 1f
    xor eax,eax
    test esi,esi
    cmovs esi,eax
    mov [rdi+D_WAIT],esi
1:  ret
endfn sqlite3_busy_timeout

public sqlite3_file_control
    mov eax,MISUSE
    test rdi,rdi
    jz 1f
    test rsi,rsi
    jnz 1f
    cmp edx,20                          /* SQLITE_FCNTL_HAS_MOVED */
    jne 1f
    test rcx,rcx
    jz 1f
    push rcx
    call .Lmoved
    pop rcx
    test eax,eax
    setnz al
    movzx eax,al
    mov [rcx],eax
    xor eax,eax
1:  ret
endfn sqlite3_file_control

public sqlite3_close_v2
    test rdi,rdi
    jz .LcloseOK
    cmp qword ptr [rdi+D_STMT],0
    je .Ldestroy
    mov dword ptr [rdi+D_CLOSED],1
.LcloseOK:
    xor eax,eax
    ret
.Ldestroy:
    push rbx
    mov rbx,rdi
    cmp dword ptr [rbx+D_TX],0
    je .LdestroyFree
    call .LendTransaction
.LdestroyFree:
    mov rdi,[rbx+D_IMG]
    call free@PLT
    mov rdi,[rbx+D_PARENT]
    call free@PLT
    mov rdi,[rbx+D_NAME]
    call free@PLT
    mov edi,[rbx+D_FD]
    test edi,edi
    js 1f
    call close@PLT
1:  mov edi,[rbx+D_DIR]
    test edi,edi
    js 2f
    call close@PLT
2:  mov rdi,rbx
    call free@PLT
    pop rbx
    xor eax,eax
    ret
endfn sqlite3_close_v2

/* OFD locks conflict with SQLite's POSIX locks, even for other handles in
 * this process. PENDING, RESERVED and 510 SHARED bytes at 0x40000000.
 * lock(fd,type,relative start,count,timeout_ms) -> SQLite code. */
.Llock:
    sub rsp,56
    mov [rsp],si
    mov word ptr [rsp+2],0
    add edx,0x40000000
    mov [rsp+8],rdx
    mov ecx,ecx
    mov [rsp+16],rcx
    mov qword ptr [rsp+24],0
    mov qword ptr [rsp+32],0
    mov r9d,edi
.LretryLock:
    mov edi,r9d
    mov esi,37                          /* F_OFD_SETLK */
    mov rdx,rsp
    mov eax,72
    syscall
    test eax,eax
    jz .LlockReturn
    cmp eax,-4
    je .LretryLock
    cmp eax,-11
    je .Lcontention
    cmp eax,-13
    mov eax,IOERR
    jne .LlockReturn
.Lcontention:
    mov eax,BUSY
    test r8d,r8d
    jz .LlockReturn
    mov eax,5
    cmp r8d,eax
    cmovb eax,r8d
    sub r8d,eax
    imul eax,eax,1000000
    mov [rsp+40],rax
    lea rdi,[rsp+32]
    xor esi,esi
    mov eax,35                          /* nanosleep */
    syscall
    jmp .LretryLock
.LlockReturn:
    add rsp,56
    ret
.macro dbLock type,start,count
    mov edi,[rbx+D_FD]
    mov esi,\type
    mov edx,\start
    mov ecx,\count
    mov r8d,[rbx+D_WAIT]
    call .Llock
.endm

/* Read a bounded, regular file, using pread rather than mmap so concurrent
 * truncation can't cause a fault. Returns owned bytes (even empty) or NULL. */
.Limage:
    enter5 144
    mov ebx,edi
    mov r12,rsi
    mov rsi,rsp
    call fstat@PLT
    test eax,eax
    jnz .LimageFail
    mov r13,[rsp+48]
    cmp r13,MAX_FILE
    ja .LimageFail
    mov [r12],r13
    lea rdi,[r13+1]
    call malloc@PLT
    test rax,rax
    jz .LimageFail
    mov r14,rax
    xor r15d,r15d
.LimageNext:
    cmp r15,r13
    je .LimageDone
    mov edi,ebx
    lea rsi,[r14+r15]
    mov rdx,r13
    sub rdx,r15
    mov rcx,r15
    call pread@PLT
    test rax,rax
    jle .LimageShort
    add r15,rax
    jmp .LimageNext
.LimageShort:
    jz .LimageFree
    call __errno_location@PLT
    cmp dword ptr [rax],4
    je .LimageNext
.LimageFree:
    mov rdi,r14
    call free@PLT
.LimageFail:
    xor eax,eax
    jmp .LimageEnd
.LimageDone:
    mov rax,r14
.LimageEnd:
    leave5 144

.Ldecode:
    test rsi,rsi
    jz .LdecodeOK
    cmp rsi,100
    jb .LdecodeBad
    cmp word ptr [rdi+18],0x101         /* no WAL, even without sidecar */
    jne .LdecodeBad
.LdecodeOK:
    jmp aed_sqlread@PLT
.LdecodeBad:
    mov eax,CORRUPT
    ret

/* diff(db,image,len) compares actual committed contents; no timestamp or
 * wrapping 32-bit page change counter is trusted as a unique revision. */
.Ldiff:
    mov eax,1
    cmp [rdi+D_LEN],rdx
    jne 1f
    mov rdi,[rdi+D_IMG]
    jmp memcmp@PLT
1:  ret

/* start(db,1=immediate,2=implicit read). Bookkeeping tables are recreated
 * from a locked snapshot. A failed start never leaves a partial snapshot. */
.Lstart:
    enter5 16
    mov rbx,rdi
    mov r12d,esi
    mov eax,MISUSE
    cmp dword ptr [rbx+D_TX],0
    jne .LstartEnd
    mov eax,IOERR
    cmp dword ptr [rbx+D_FATAL],0
    jne .LstartEnd
    cmp r12d,1
    jne .LimplicitRead
    dbLock 1,1,1                        /* RESERVED */
    test eax,eax
    jnz .LstartEnd
    jmp .Lshared
.LimplicitRead:
    dbLock 0,0,1                        /* transient read of PENDING */
    test eax,eax
    jnz .LstartEnd
.Lshared:
    dbLock 0,2,510
    test eax,eax
    jnz .LstartFail
    cmp r12d,2
    jne .LstartCheck
    dbLock 2,0,1
    test eax,eax
    jnz .LstartFail
.LstartCheck:
    mov rdi,rbx
    call .Lcurrent
    test eax,eax
    jnz .LstartFail
    mov edi,[rbx+D_FD]
    mov rsi,rsp
    call .Limage
    mov r13,rax
    test rax,rax
    mov eax,IOERR
    jz .LstartFail
    mov rdi,r13
    mov rsi,[rsp]
    mov rdx,rbx
    call .Ldecode
    test eax,eax
    jnz .LstartInvalid
    cmp qword ptr [rbx+D_IMG],0
    je .Lobserve
    mov rdi,rbx
    mov rsi,r13
    mov rdx,[rsp]
    call .Ldiff
    test eax,eax
    jz .LsameRevision
    inc qword ptr [rbx+D_REV]
.LsameRevision:
    mov rdi,[rbx+D_IMG]
    call free@PLT
.Lobserve:
    mov [rbx+D_IMG],r13
    mov rax,[rsp]
    mov [rbx+D_LEN],rax
    mov [rbx+D_TX],r12d
    xor eax,eax
    jmp .LstartEnd
.LstartInvalid:
    mov rdi,r13
    call free@PLT
    mov eax,CORRUPT
.LstartFail:
    mov r14d,eax
    mov rdi,rbx
    call .LendTransaction
    mov eax,r14d
.LstartEnd:
    leave5 16

.LendTransaction:
    push rbx
    mov rbx,rdi
    call .LclearDB
    mov dword ptr [rbx+D_DIRTY],0
    mov dword ptr [rbx+D_TX],0
    dbLock 2,0,512
    test eax,eax
    jz 1f
    mov dword ptr [rbx+D_FATAL],1
1:  pop rbx
    ret

/* matches(db,bytes,len): -1 decode failure, 0 different, 1 identical.
 * Used both to suppress no-op saves and to check the newly encoded temp
 * database independently before putting it in place. */
.Lmatches:
    enter5 DB_SIZE
    mov rbx,rdi
    mov r12,rsi
    mov r13,rdx
    mov rdi,rsp
    xor eax,eax
    mov ecx,DB_SIZE/8
    rep stosq
    mov rdi,r12
    mov rsi,r13
    mov rdx,rsp
    call .Ldecode
    mov r14d,-1
    test eax,eax
    jnz .LmatchesFree
    mov rdi,rbx
    mov rsi,rsp
    call .LequalDB
    mov r14d,eax
.LmatchesFree:
    mov rdi,rsp
    call .LclearDB
    mov eax,r14d
    leave5 DB_SIZE

.LdoCommit:
    push rbx
    mov rbx,rdi
    call .Lcurrent
    test eax,eax
    jnz .LcommitEnd
    cmp dword ptr [rbx+D_DIRTY],0
    je .LcommitUnlock
    mov rdi,rbx
    mov rsi,[rbx+D_IMG]
    mov rdx,[rbx+D_LEN]
    call .Lmatches
    test eax,eax
    js .LcommitInvalid
    jnz .LcommitUnlock
    mov rdi,rbx
    call .Lpublish
    test eax,eax
    jnz .LcommitEnd
.LcommitUnlock:
    mov rdi,rbx
    call .LendTransaction
    jmp .LcommitEnd
.LcommitInvalid:
    mov eax,CORRUPT
.LcommitEnd:
    pop rbx
    ret

/* Serialize only to a new O_EXCL sibling. Lock both old and staged inode
 * across rename. No writes at all to the original database descriptor.
 * Stack: tmp basename[48], random[16], new length, old length. */
.Lpublish:
    enter5 80
    mov rbx,rdi
    dbLock 1,0,1                        /* PENDING: bar new readers */
    test eax,eax
    jnz .LpublishEnd
    dbLock 1,0,512                      /* EXCLUSIVE: drain readers */
    test eax,eax
    jnz .LpublishEnd
    mov r14d,IOERR
    lea rdi,[rsp+48]
    mov esi,16
    xor edx,edx
    mov eax,318                         /* getrandom */
    syscall
    cmp eax,16
    jne .LpublishFail
    mov dword ptr [rsp],0x6465612e      /* .aed-... */
    mov byte ptr [rsp+4],'-'
    lea rsi,[rip+.Lhex]
    xor ecx,ecx
.LrandomName:
    movzx eax,byte ptr [rsp+48+rcx]
    mov edx,eax
    shr eax,4
    and edx,15
    mov al,[rsi+rax]
    mov dl,[rsi+rdx]
    mov [rsp+5+rcx*2],al
    mov [rsp+6+rcx*2],dl
    inc ecx
    cmp ecx,16
    jb .LrandomName
    mov byte ptr [rsp+37],0
    mov edi,[rbx+D_DIR]
    mov rsi,rsp
    mov edx,0xa00c2                     /* RDWR|CREAT|EXCL|CLOEXEC|NOFOLLOW */
    mov ecx,0600
    xor eax,eax
    call openat@PLT
    test eax,eax
    js .LpublishFail
    mov r12d,eax
    xor r13d,r13d                       /* new image */
    mov edi,eax
    mov esi,0600
    call fchmod@PLT
    test eax,eax
    jnz .Ldiscard
    mov edi,r12d
    mov esi,1
    xor edx,edx
    mov ecx,512
    xor r8d,r8d
    call .Llock
    test eax,eax
    jnz .Ldiscard
    mov eax,[rbx+CHANGE]
    inc eax
    mov [rbx+CHANGE],rax
    mov edi,r12d
    mov rsi,rbx
    call aed_sqlwrite@PLT
    test eax,eax
    jnz .Ldiscard
    mov edi,r12d
    call fsync@PLT
    test eax,eax
    jnz .Ldiscard
    mov edi,r12d
    lea rsi,[rsp+64]
    call .Limage
    mov r13,rax
    test rax,rax
    jz .Ldiscard
    mov rdi,rbx
    mov rsi,r13
    mov rdx,[rsp+64]
    call .Lmatches
    cmp eax,1
    jne .Ldiscard
    /* A lock-unaware in-place update must not be silently discarded. */
    mov edi,[rbx+D_FD]
    lea rsi,[rsp+72]
    call .Limage
    mov r15,rax
    test rax,rax
    jz .Ldiscard
    mov rdi,rbx
    mov rsi,r15
    mov rdx,[rsp+72]
    call .Ldiff
    mov [rsp+48],eax
    mov rdi,r15
    call free@PLT
    cmp dword ptr [rsp+48],0
    jne .Ldiscard
    mov edi,r12d
    mov esi,[rbx+D_DIR]
    mov rdx,rsp
    call .Lnamed
    test eax,eax
    jnz .Ldiscard
    mov rdi,rbx
    call .Lcurrent
    test eax,eax
    jnz .Ldiscard
    mov edi,[rbx+D_DIR]
    mov rsi,rsp
    mov edx,edi
    mov r10,[rbx+D_NAME]
    mov eax,264                         /* renameat */
    syscall
    test eax,eax
    jnz .Ldiscard
    /* No rollback past this point. Record the new file as our *own* commit:
     * data_version does not advance. If durability is uncertain, poison the
     * handle so it can never subsequently commit a stale snapshot. */
    mov edi,[rbx+D_FD]
    mov [rbx+D_FD],r12d
    call close@PLT
    mov r15d,eax
    mov rdi,[rbx+D_IMG]
    mov [rbx+D_IMG],r13
    mov rax,[rsp+64]
    mov [rbx+D_LEN],rax
    call free@PLT
    mov edi,[rbx+D_DIR]
    call fsync@PLT
    or eax,r15d
    jz .LpublishEnd
    mov dword ptr [rbx+D_FATAL],1
    jmp .LpublishFail
.Ldiscard:
    mov rdi,r13
    call free@PLT
    mov edi,[rbx+D_DIR]
    mov rsi,rsp
    xor edx,edx
    mov eax,263                         /* unlinkat */
    syscall
    mov edi,r12d
    call close@PLT
.LpublishFail:
    mov eax,r14d
.LpublishEnd:
    leave5 80
