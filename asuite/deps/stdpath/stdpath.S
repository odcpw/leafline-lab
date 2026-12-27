/* Linux x86-64 private reader runtime.  Linux dirent64 is also the reader's
 * public struct dirent.  Only the directory stream itself is private. */
.intel_syntax noprefix
.section .note.GNU-stack,"",@progbits

.equ SYS_close,        3
.equ SYS_fstat,        5
.equ SYS_lstat,        6
.equ SYS_fcntl,       72
.equ SYS_getcwd,      79
.equ SYS_readlink,    89
.equ SYS_futex,      202
.equ SYS_getdents64, 217
.equ SYS_openat,     257
.equ SYS_getrandom,  318
.equ AT_FDCWD,      -100
.equ PATH_MAX,      4096
.equ STAT_MODE,       24
.equ S_IFMT,      0xf000
.equ S_IFDIR,     0x4000
.equ S_IFLNK,     0xa000
.equ ENOENT,           2
.equ EINTR,            4
.equ EIO,              5
.equ EBADF,            9
.equ ENOMEM,          12
.equ EACCES,          13
.equ EEXIST,          17
.equ ENOTDIR,         20
.equ EINVAL,          22
.equ ENAMETOOLONG,    36
.equ ELOOP,           40

.text
/* Negative kernel result in eax.  Tail entries with the caller's stack. */
.Lint_error:
    mov edx, -1
    jmp .Lset_errno
.Lptr_error:
    xor edx, edx
.Lset_errno:
    neg eax
    sub rsp, 8
    mov [rsp], eax
    mov [rsp+4], edx
    call __errno_location@PLT
    mov edx, [rsp]
    mov [rax], edx
    mov eax, [rsp+4]
    add rsp, 8
    ret

.equ D_FD,    0
.equ D_LOCK,  4
.equ D_USED,  8
.equ D_NEXT, 12
.equ D_BUF,  16
.equ D_CAP,  65536               /* fits even the largest 16-bit reclen */

.globl opendir
.type opendir,@function
opendir:
    mov rsi, rdi
    mov edi, AT_FDCWD
    mov edx, 0x90800             /* O_RDONLY|O_DIRECTORY|O_NONBLOCK|O_CLOEXEC */
    xor r10d, r10d
.Lopen_dir:
    mov eax, SYS_openat
    syscall
    cmp rax, -EINTR
    je .Lopen_dir
    test rax, rax
    js .Lptr_error
    push rbx
    push r12
    sub rsp, 152
    mov ebx, eax
    mov r12d, 1                 /* we own this fd even on allocation failure */
    jmp .Lalloc_dir
.size opendir,.-opendir

.globl fdopendir
.type fdopendir,@function
fdopendir:
    push rbx
    push r12
    sub rsp, 152
    mov ebx, edi
    xor r12d, r12d              /* leave the caller's fd alone on failure */
    mov rsi, rsp
    mov eax, SYS_fstat
    syscall
    test rax, rax
    js .Ldir_failed
    mov edx, [rsp+STAT_MODE]
    and edx, S_IFMT
    mov eax, -ENOTDIR
    cmp edx, S_IFDIR
    jne .Ldir_failed
    mov esi, 3                  /* F_GETFL */
    mov eax, SYS_fcntl
    syscall
    test rax, rax
    js .Ldir_failed
    test eax, 0x200001          /* O_PATH or write-only: no getdents access */
    jnz .Ldir_badfd
.Lalloc_dir:
    mov edi, D_BUF+D_CAP
    call malloc@PLT
    test rax, rax
    jz .Ldir_nomem
    mov [rax+D_FD], ebx
    mov dword ptr [rax+D_LOCK], 0
    mov qword ptr [rax+D_USED], 0
    test r12d, r12d
    jnz .Ldir_return
    mov [rsp], rax
    mov edi, ebx
    mov esi, 2                  /* F_SETFD, FD_CLOEXEC; never replace the fd */
    mov edx, 1
    mov eax, SYS_fcntl
    syscall
    test rax, rax
    js .Ldir_flags_error
    mov rax, [rsp]
.Ldir_return:
    add rsp, 152
    pop r12
    pop rbx
    ret
.Ldir_flags_error:
    mov ebx, eax
    mov rdi, [rsp]
    call free@PLT
    mov eax, ebx
    jmp .Ldir_failed
.Ldir_badfd:
    mov eax, -EBADF
    jmp .Ldir_failed
.Ldir_nomem:
    test r12d, r12d
    jz 1f
    mov edi, ebx
    mov eax, SYS_close
    syscall
1:  mov eax, -ENOMEM
.Ldir_failed:
    add rsp, 152
    pop r12
    pop rbx
    jmp .Lptr_error
.size fdopendir,.-fdopendir

.globl dirfd
.type dirfd,@function
dirfd:
    mov eax, -EBADF
    test rdi, rdi
    jz .Lint_error
    mov eax, [rdi+D_FD]
    ret
.size dirfd,.-dirfd

.globl closedir
.type closedir,@function
closedir:
    mov eax, -EINVAL
    test rdi, rdi
    jz .Lint_error
    push rbx
    mov ebx, [rdi+D_FD]
    call free@PLT
    mov edi, ebx
    pop rbx
    mov eax, SYS_close          /* on Linux never retry a close after EINTR */
    syscall
    test rax, rax
    js .Lint_error
    ret
.size closedir,.-closedir

/* Serialize stream state, not other streams.  No pthread/TLS requirement;
 * the lock is 0 free, 1 owned, 2 owned with possible waiters.  A returned
 * pointer is only borrowed until the next call on the same stream. */
.globl readdir
.type readdir,@function
readdir:
    mov eax, -EBADF
    test rdi, rdi
    jz .Lptr_error
    mov r8, rdi
    xor eax, eax
    mov edx, 1
    lock cmpxchg [r8+D_LOCK], edx
    je .Ldir_held
.Ldir_contended:
    mov eax, 2
    xchg [r8+D_LOCK], eax
    test eax, eax
    jz .Ldir_held
    lea rdi, [r8+D_LOCK]
    mov esi, 128                /* FUTEX_WAIT_PRIVATE */
    mov edx, 2
    xor r10d, r10d
    mov eax, SYS_futex
    syscall
    jmp .Ldir_contended
.Ldir_held:
    mov eax, [r8+D_USED]
    mov edx, [r8+D_NEXT]
    cmp edx, eax
    jb .Ldir_record
    mov edi, [r8+D_FD]
    lea rsi, [r8+D_BUF]
    mov edx, D_CAP
.Ldir_more:
    mov eax, SYS_getdents64
    syscall
    cmp rax, -EINTR
    je .Ldir_more
    xor r9d, r9d
    cmp rax, -ENOENT            /* removed directory: end, not an I/O error */
    je .Ldir_unlock
    test rax, rax
    jz .Ldir_unlock             /* normal EOF must not change errno */
    mov r9, rax
    js .Ldir_unlock
    cmp rax, D_CAP
    ja .Ldir_corrupt
    mov [r8+D_USED], eax
    xor edx, edx
.Ldir_record:
    sub eax, edx
    cmp eax, 24                 /* header + nonempty name + NUL, aligned */
    jb .Ldir_corrupt
    lea r9, [r8+rdx+D_BUF]
    movzx ecx, word ptr [r9+16]
    cmp ecx, 24
    jb .Ldir_corrupt
    cmp ecx, eax
    ja .Ldir_corrupt
    test cl, 7
    jnz .Ldir_corrupt
    cmp byte ptr [r9+19], 0
    je .Ldir_corrupt
    mov eax, 19
.Ldir_name:
    cmp byte ptr [r9+rax], '/'
    je .Ldir_corrupt
    cmp byte ptr [r9+rax], 0
    je .Ldir_valid
    inc eax
    cmp eax, ecx
    jb .Ldir_name
.Ldir_corrupt:
    mov qword ptr [r8+D_USED], 0
    mov r9, -EIO
    jmp .Ldir_unlock
.Ldir_valid:
    add edx, ecx
    mov [r8+D_NEXT], edx
.Ldir_unlock:
    xor eax, eax
    xchg [r8+D_LOCK], eax
    cmp eax, 2
    jne .Ldir_result
    lea rdi, [r8+D_LOCK]
    mov esi, 129                /* FUTEX_WAKE_PRIVATE */
    mov edx, 1
    mov eax, SYS_futex
    syscall
.Ldir_result:
    mov rax, r9
    test rax, rax
    js .Lptr_error
    ret
.size readdir,.-readdir

.section .rodata
.Ldot: .asciz "."
.text
/* Remove trailing slashes, then the leaf and its entire separator.  The
 * special root '//' survives, but a run of three or more becomes '/'. */
.globl dirname
.type dirname,@function
dirname:
    test rdi, rdi
    jz .Ldirname_dot
    mov rdx, rdi
.Ldirname_scan:
    cmp byte ptr [rdx], 0
    je .Ldirname_trim
    inc rdx
    jmp .Ldirname_scan
.Ldirname_trim:
    cmp rdx, rdi
    je .Ldirname_root
    cmp byte ptr [rdx-1], '/'
    jne .Ldirname_leaf
    dec rdx
    jmp .Ldirname_trim
.Ldirname_leaf:
    dec rdx
    cmp byte ptr [rdx], '/'
    je .Ldirname_sep
    cmp rdx, rdi
    jne .Ldirname_leaf
.Ldirname_dot:
    lea rax, [rip+.Ldot]
    ret
.Ldirname_sep:
    cmp rdx, rdi
    je .Ldirname_root
    cmp byte ptr [rdx-1], '/'
    jne .Ldirname_cut
    dec rdx
    jmp .Ldirname_sep
.Ldirname_root:
    cmp byte ptr [rdi], 0
    je .Ldirname_dot
    lea rdx, [rdi+1]
    cmp byte ptr [rdx], '/'
    jne .Ldirname_cut
    cmp byte ptr [rdx+1], '/'
    je .Ldirname_cut
    inc rdx
.Ldirname_cut:
    mov rax, rdi
    cmp byte ptr [rdx], 0
    je 1f
    mov byte ptr [rdx], 0
1:  ret
.size dirname,.-dirname

/* realpath: expand each symlink before interpreting the following '..'.
 * rbx .. r12 = absolute canonical prefix (no trailing slash except root).
 * r13 = cursor, r14 = optional caller buffer, r15 = link expansion frame.
 * A frame holds its predecessor, the unconsumed suffix in the predecessor
 * (or input), and the link text. A link at the end can reuse its frame.
 * No recursion, chdir, external command, /proc dependency or open of the
 * requested device/file. Only the result and link text need allocation. */
.equ RP_PARENT, 144             /* following Linux struct stat */
.equ RP_LINKS,  152
.equ RP_PATH,   160
.equ LINK_PREV,   0
.equ LINK_TAIL,   8
.equ LINK_TEXT,  16
.globl realpath
.type realpath,@function
realpath:
    mov eax, -EINVAL
    test rdi, rdi
    jz .Lptr_error
    mov eax, -ENOENT
    cmp byte ptr [rdi], 0
    je .Lptr_error
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, PATH_MAX
    mov rbx, rsp
    mov byte ptr [rbx], '/'
    sub rsp, RP_PATH
    mov dword ptr [rsp+RP_LINKS], 40
    mov r13, rdi
    mov r14, rsi
    xor r15d, r15d
    cmp byte ptr [r13], '/'
    je .Lrp_root
    mov rdi, rbx
    mov esi, PATH_MAX
    mov eax, SYS_getcwd
    syscall
    test rax, rax
    js .Lrp_fail
    cmp rax, PATH_MAX
    ja .Lrp_toolong
    cmp eax, 2                  /* "/" and NUL at a minimum */
    jb .Lrp_missing
    lea r12, [rbx+rax-1]         /* kernel length includes final NUL */
    mov eax, -ENOENT
    cmp byte ptr [rbx], '/'      /* reject "(unreachable)" cwd */
    jne .Lrp_fail
    jmp .Lrp_next
.Lrp_root:
    lea r12, [rbx+1]
.Lrp_next:
    mov al, [r13]
    test al, al
    jz .Lrp_end
    cmp al, '/'
    jne .Lrp_noslash
    inc r13
    jmp .Lrp_next
.Lrp_noslash:
    cmp al, '.'
    jne .Lrp_segment
    mov al, [r13+1]
    test al, al
    jz .Lrp_dot
    cmp al, '/'
    je .Lrp_dot
    cmp al, '.'
    jne .Lrp_segment
    mov al, [r13+2]
    test al, al
    jz .Lrp_parent
    cmp al, '/'
    jne .Lrp_segment
.Lrp_parent:
    add r13, 2
.Lrp_pop_leaf:
    dec r12
    cmp r12, rbx
    je .Lrp_root
    cmp byte ptr [r12], '/'
    jne .Lrp_pop_leaf
    jmp .Lrp_next
.Lrp_dot:
    inc r13
    jmp .Lrp_next
.Lrp_segment:
    mov [rsp+RP_PARENT], r12
    lea rdx, [rbx+PATH_MAX-1]
    cmp byte ptr [r12-1], '/'
    je .Lrp_copy
    cmp r12, rdx
    jae .Lrp_toolong
    mov byte ptr [r12], '/'
    inc r12
.Lrp_copy:
    cmp r12, rdx
    jae .Lrp_toolong
    mov al, [r13]
    mov [r12], al
    inc r13
    inc r12
    mov al, [r13]
    test al, al
    jz .Lrp_check
    cmp al, '/'
    jne .Lrp_copy
.Lrp_check:
    mov byte ptr [r12], 0
    mov rdi, rbx
    mov rsi, rsp
    mov eax, SYS_lstat
    syscall
    cmp rax, -EINTR
    je .Lrp_check
    test rax, rax
    js .Lrp_lookup_error
    mov eax, [rsp+STAT_MODE]
    and eax, S_IFMT
    cmp eax, S_IFLNK
    je .Lrp_link
    cmp eax, S_IFDIR
    je .Lrp_next
    /* A slash even before '.' or '..' requires a directory. Include a
     * slash saved outside this link text, e.g. link-to-file followed by /. */
    cmp byte ptr [r13], 0
    jne .Lrp_notdir
    test r15, r15
    jz .Lrp_end
    mov rdx, [r15+LINK_TAIL]
    cmp byte ptr [rdx], 0
    je .Lrp_end
.Lrp_notdir:
    mov eax, -ENOTDIR
    jmp .Lrp_fail
.Lrp_link:
    sub dword ptr [rsp+RP_LINKS], 1
    js .Lrp_loop
    test r15, r15
    jz .Lrp_push
    cmp byte ptr [r13], 0
    je .Lrp_readlink
.Lrp_push:
    mov edi, LINK_TEXT+PATH_MAX
    call malloc@PLT
    test rax, rax
    jz .Lrp_nomem
    mov [rax+LINK_PREV], r15
    mov [rax+LINK_TAIL], r13
    mov r15, rax
.Lrp_readlink:
    mov rdi, rbx
    lea rsi, [r15+LINK_TEXT]
    mov edx, PATH_MAX
    mov eax, SYS_readlink
    syscall
    cmp rax, -EINTR
    je .Lrp_readlink
    test rax, rax
    js .Lrp_lookup_error
    jz .Lrp_missing
    cmp rax, PATH_MAX
    jae .Lrp_toolong
    mov r13, rsi
    mov byte ptr [r13+rax], 0
    cmp byte ptr [r13], '/'
    je .Lrp_root
    mov r12, [rsp+RP_PARENT]
    jmp .Lrp_next
.Lrp_end:
    test r15, r15
    jz .Lrp_done
    mov rdi, r15
    mov r13, [r15+LINK_TAIL]
    mov r15, [r15+LINK_PREV]
    call free@PLT
    jmp .Lrp_next
.Lrp_done:
    mov byte ptr [r12], 0
    sub r12, rbx
    inc r12
    test r14, r14
    jnz .Lrp_result
    mov rdi, r12
    call malloc@PLT
    test rax, rax
    jz .Lrp_nomem
    mov r14, rax
.Lrp_result:
    mov rdi, r14
    mov rsi, rbx
    mov rcx, r12
    rep movsb
    mov rax, r14
    add rsp, RP_PATH+PATH_MAX
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.Lrp_lookup_error:
    /* GNU extension: return the failing prefix in a supplied buffer for
     * ENOENT/EACCES only. Keep errno intact across frame disposal. */
    test r14, r14
    jz .Lrp_fail
    cmp eax, -ENOENT
    je 1f
    cmp eax, -EACCES
    jne .Lrp_fail
1:  mov rdi, r14
    mov rsi, rbx
    lea rcx, [r12+1]
    sub rcx, rbx
    rep movsb
    jmp .Lrp_fail
.Lrp_missing:
    mov eax, -ENOENT
    jmp .Lrp_fail
.Lrp_toolong:
    mov eax, -ENAMETOOLONG
    jmp .Lrp_fail
.Lrp_loop:
    mov eax, -ELOOP
    jmp .Lrp_fail
.Lrp_nomem:
    mov eax, -ENOMEM
.Lrp_fail:
    mov ebx, eax
.Lrp_clean:
    test r15, r15
    jz .Lrp_failed
    mov rdi, r15
    mov r15, [r15+LINK_PREV]
    call free@PLT
    jmp .Lrp_clean
.Lrp_failed:
    mov eax, ebx
    add rsp, RP_PATH+PATH_MAX
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    jmp .Lptr_error
.size realpath,.-realpath

.section .rodata
.Lalphabet: .ascii "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
.text
.globl mkostemp
.type mkostemp,@function
mkostemp:
    mov edx, esi
    xor esi, esi
    jmp .Lcreate_temp
.size mkostemp,.-mkostemp

/* Generate six independent base-62 characters with rejection sampling.
 * No predictable fallback, and no shared PRNG or counter to race. */
.globl mkostemps
.type mkostemps,@function
mkostemps:
.Lcreate_temp:
    mov eax, -EINVAL
    test rdi, rdi
    jz .Lint_error
    test esi, esi
    js .Lint_error
    test edx, 0x610000          /* no O_PATH, __O_TMPFILE or O_DIRECTORY */
    jnz .Lint_error
    xor ecx, ecx
.Ltemplate_len:
    cmp byte ptr [rdi+rcx], 0
    je .Ltemplate_end
    inc ecx
    cmp ecx, PATH_MAX
    jb .Ltemplate_len
    mov eax, -ENAMETOOLONG
    jmp .Lint_error
.Ltemplate_end:
    sub ecx, esi
    jb .Lint_error
    sub ecx, 6
    jb .Lint_error
    lea r8, [rdi+rcx]
    cmp dword ptr [r8], 0x58585858
    jne .Lint_error
    cmp word ptr [r8+4], 0x5858
    jne .Lint_error
    /* The random characters must belong to the new file's leaf. */
    lea rcx, [r8+6]
.Lsuffix:
    cmp byte ptr [rcx], '/'
    je .Lint_error
    cmp byte ptr [rcx], 0
    je .Ltemplate_ok
    inc rcx
    jmp .Lsuffix
.Ltemplate_ok:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov rbx, rdi
    mov r12, r8
    mov r13d, edx
    and r13d, -4
    or r13d, 0xc2               /* O_RDWR|O_CREAT|O_EXCL; no symlink follow */
    mov r14d, 238328            /* Linux TMP_MAX, bounded collision retries */
    lea r15, [rip+.Lalphabet]
.Ltemp_draw:
    xor r9d, r9d
    mov r10d, 64                /* cap refills even with a broken entropy source */
.Lentropy:
    sub r10d, 1
    js .Lentropy_failure
.Lentropy_read:
    mov rdi, rsp
    mov esi, 16
    xor edx, edx
    mov eax, SYS_getrandom
    syscall
    cmp rax, -EINTR
    je .Lentropy_read
    test rax, rax
    js .Ltemp_failed
    jz .Lentropy_failure
    cmp rax, 16
    ja .Lentropy_failure
    mov r8d, eax
    mov ecx, 62
.Lletter:
    dec r8d
    movzx eax, byte ptr [rsp+r8]
    cmp eax, 248                /* four equally sized ranges of 62 */
    jae .Ldiscard
    xor edx, edx
    div ecx
    mov al, [r15+rdx]
    mov [r12+r9], al
    inc r9d
    cmp r9d, 6
    je .Ltemp_open
.Ldiscard:
    test r8d, r8d
    jnz .Lletter
    jmp .Lentropy
.Ltemp_open:
    mov edi, AT_FDCWD
    mov rsi, rbx
    mov edx, r13d
    mov r10d, 0600
    mov eax, SYS_openat
    syscall
    cmp rax, -EINTR
    je .Ltemp_open
    test rax, rax
    jns .Ltemp_success
    cmp rax, -EEXIST
    jne .Ltemp_failed
    dec r14d
    jnz .Ltemp_draw
    jmp .Ltemp_failed
.Lentropy_failure:
    mov eax, -EIO
.Ltemp_failed:
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    jmp .Lint_error
.Ltemp_success:
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size mkostemps,.-mkostemps
