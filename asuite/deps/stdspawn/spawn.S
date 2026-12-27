/* Linux x86-64 posix_spawnp for the reader. No libc, TLS, heap or shared
 * file table in the child. The only IPC is a private word in the caller's
 * frame, visible until clone(CLONE_VM|CLONE_VFORK) releases the caller. */
.intel_syntax noprefix

/* Public LP64 spawn.h object offsets. */
.equ CAPACITY,     0
.equ COUNT,        4
.equ RECORDS,      8
.equ ACTION_SIZE, 80
.equ FLAGS,        0
.equ PGRP,         4
.equ SIGDEFAULT,   8
.equ SIGMASK,    136
.equ SCHEDPARAM, 264
.equ POLICY,     268
.equ ATTR_SIZE,  336

/* Private records: op, fd, oflags or newfd, mode, owned name. */
.equ OP_OPEN,      1
.equ OP_DUP2,      2
.equ OP_CLOSEFROM, 3
.equ OP,           0
.equ FD,           4
.equ ARG,          8
.equ MODE,        12
.equ NAME,        16
.equ STEP,        24

.equ EBADF,         9
.equ ENOMEM,       12
.equ EINVAL,       22
.equ ENOENT,        2
.equ EACCES,       13
.equ ENAMETOOLONG, 36

.text
.globl posix_spawn_file_actions_init
.type posix_spawn_file_actions_init,@function
posix_spawn_file_actions_init:
.Lactions_zero:
    mov ecx, ACTION_SIZE/8
    xor eax, eax
    rep stosq
    ret
.size posix_spawn_file_actions_init,.-posix_spawn_file_actions_init

.globl posix_spawn_file_actions_destroy
.type posix_spawn_file_actions_destroy,@function
posix_spawn_file_actions_destroy:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13d, [r12+COUNT]
    mov rbx, [r12+RECORDS]
    test r13d, r13d
    jz .Lfree_records
.Lfree_next:
    mov rdi, [rbx+NAME]
    test rdi, rdi
    jz .Lfree_skip
    call free@PLT
.Lfree_skip:
    add rbx, STEP
    dec r13d
    jnz .Lfree_next
.Lfree_records:
    mov rdi, [r12+RECORDS]
    call free@PLT
    mov rdi, r12
    pop r13
    pop r12
    pop rbx
    jmp .Lactions_zero
.size posix_spawn_file_actions_destroy,.-posix_spawn_file_actions_destroy

.globl posix_spawn_file_actions_addopen
.type posix_spawn_file_actions_addopen,@function
posix_spawn_file_actions_addopen:
    test rdx, rdx
    jz .Linvalid
    mov r9, rdx
    mov edx, ecx
    mov ecx, r8d
    mov r8, r9
    mov r9d, OP_OPEN
    jmp .Lappend
.size posix_spawn_file_actions_addopen,.-posix_spawn_file_actions_addopen

.globl posix_spawn_file_actions_addclosefrom_np
.type posix_spawn_file_actions_addclosefrom_np,@function
posix_spawn_file_actions_addclosefrom_np:
    xor edx, edx
    mov r9d, OP_CLOSEFROM
    jmp .Lno_path
.size posix_spawn_file_actions_addclosefrom_np,.-posix_spawn_file_actions_addclosefrom_np

.globl posix_spawn_file_actions_adddup2
.type posix_spawn_file_actions_adddup2,@function
posix_spawn_file_actions_adddup2:
    mov r9d, OP_DUP2
.Lno_path:
    xor ecx, ecx
    xor r8d, r8d
    jmp .Lappend
.size posix_spawn_file_actions_adddup2,.-posix_spawn_file_actions_adddup2

/* Build an uncommitted record. Registering dup2 checks descriptor range,
 * not current openness: an earlier action may create the source. */
.Lappend:
    push rbx
    push r12
    sub rsp, 40
    mov r12, rdi
    mov [rsp+OP], r9d
    mov [rsp+FD], esi
    mov [rsp+ARG], edx
    mov [rsp+MODE], ecx
    mov [rsp+NAME], r8
    mov eax, 97                         /* getrlimit(RLIMIT_NOFILE) */
    mov edi, 7
    lea rsi, [rsp+STEP]
    syscall
    test eax, eax
    js .Lappend_sysfail
    mov eax, EBADF
    mov edi, [rsp+FD]
    test edi, edi
    js .Lappend_done
    cmp rdi, [rsp+STEP]
    jae .Lappend_done
    cmp dword ptr [rsp+OP], OP_DUP2
    jne .Lensure_space
    mov edi, [rsp+ARG]
    test edi, edi
    js .Lappend_done
    cmp rdi, [rsp+STEP]
    jae .Lappend_done
.Lensure_space:
    mov ebx, [r12+CAPACITY]
    cmp ebx, [r12+COUNT]
    ja .Lspace
    test ebx, ebx
    jnz .Lgrow
    mov ebx, 4
.Lgrow:
    cmp ebx, 0x40000000
    jae .Lappend_nomem
    add ebx, ebx
    imul rsi, rbx, STEP
    mov rdi, [r12+RECORDS]
    call realloc@PLT
    test rax, rax
    jz .Lappend_nomem
    mov [r12+RECORDS], rax
    mov [r12+CAPACITY], ebx
.Lspace:
    mov rdi, [rsp+NAME]
    test rdi, rdi
    jz .Lcommit
    call strdup@PLT
    test rax, rax
    jz .Lappend_nomem
    mov [rsp+NAME], rax
.Lcommit:
    mov edi, [r12+COUNT]
    imul rdi, rdi, STEP
    add rdi, [r12+RECORDS]
    mov rsi, rsp
    mov ecx, STEP/8
    rep movsq
    inc dword ptr [r12+COUNT]
    xor eax, eax
.Lappend_done:
    add rsp, 40
    pop r12
    pop rbx
    ret
.Lappend_nomem:
    mov eax, ENOMEM
    jmp .Lappend_done
.Lappend_sysfail:
    neg eax
    jmp .Lappend_done

.globl posix_spawnattr_destroy
.type posix_spawnattr_destroy,@function
posix_spawnattr_destroy:
    jmp .Lattr_zero
.size posix_spawnattr_destroy,.-posix_spawnattr_destroy

.globl posix_spawnattr_init
.type posix_spawnattr_init,@function
posix_spawnattr_init:
.Lattr_zero:
    mov ecx, ATTR_SIZE/8
    xor eax, eax
    rep stosq
    ret
.size posix_spawnattr_init,.-posix_spawnattr_init

.globl posix_spawnattr_setsigdefault
.type posix_spawnattr_setsigdefault,@function
posix_spawnattr_setsigdefault:
    add rdi, SIGDEFAULT
    mov ecx, 128/8
    rep movsq
    xor eax, eax
    ret
.size posix_spawnattr_setsigdefault,.-posix_spawnattr_setsigdefault

.globl posix_spawnattr_setflags
.type posix_spawnattr_setflags,@function
posix_spawnattr_setflags:
    test si, 0xff00                     /* no clone3/cgroup extension */
    jnz .Linvalid
    mov [rdi+FLAGS], si
    xor eax, eax
    ret
.Linvalid:
    mov eax, EINVAL
    ret
.size posix_spawnattr_setflags,.-posix_spawnattr_setflags

.section .rodata
.Lpath_key: .asciz "PATH"
.Lfallback: .asciz "/usr/bin:/bin"
.balign 8
.Lfull_set: .quad -1
.Ldefault_action: .zero 32               /* kernel struct sigaction */

/* One frame per call, even when many threads spawn concurrently. */
.equ SAVE_MASK,  0
.equ PIDPTR,     8
.equ FILEPTR,   16
.equ ACTIONPTR, 24
.equ ATTRPTR,   32
.equ ARGV,      40
.equ ENVP,      48
.equ SEARCH,    56
.equ ERROR,     64
.equ OLD_ACT,   72
.equ BUFFER,   112
.equ MAX_PATH, 4096

.text
.globl posix_spawnp
.type posix_spawnp,@function
posix_spawnp:
    push rbx
    sub rsp, MAX_PATH
    mov [rsp], rdi                      /* probe the intervening stack page */
    sub rsp, BUFFER
    mov [rsp+PIDPTR], rdi
    mov [rsp+FILEPTR], rsi
    mov [rsp+ACTIONPTR], rdx
    mov [rsp+ATTRPTR], rcx
    mov [rsp+ARGV], r8
    mov [rsp+ENVP], r9
    mov dword ptr [rsp+ERROR], 0
    mov ebx, EINVAL
    test rsi, rsi
    jz .Lparent_out
    test r8, r8
    jz .Lparent_out
    test rcx, rcx
    jz .Lpath
    test word ptr [rcx+FLAGS], 0xff00
    jnz .Lparent_out
.Lpath:
    /* Like execvp, search the calling process's PATH, not the new envp. */
    lea rdi, [rip+.Lpath_key]
    call getenv@PLT
    lea rcx, [rip+.Lfallback]
    test rax, rax
    cmovz rax, rcx
    mov [rsp+SEARCH], rax

    /* No handler may touch the child's borrowed stack or parent's TLS. */
    mov eax, 14                         /* rt_sigprocmask(SIG_BLOCK) */
    xor edi, edi
    lea rsi, [rip+.Lfull_set]
    lea rdx, [rsp+SAVE_MASK]
    mov r10d, 8
    syscall
    test eax, eax
    js .Lmask_failed
    mov eax, 56                         /* clone, separate files and sighand */
    mov edi, 0x4111                     /* CLONE_VM|CLONE_VFORK|SIGCHLD */
    mov rsi, rsp
    xor edx, edx
    xor r10d, r10d
    xor r8d, r8d
    syscall
    test eax, eax
    jz .Lchild
    js .Lclone_failed

    /* The child has exec'd or exited. A nonzero status word was written
     * *only* on setup/exec error; successful programs may exit 127 too. */
    mov edi, eax
    mov ebx, [rsp+ERROR]
    test ebx, ebx
    jnz .Lreap_failed
    mov rdx, [rsp+PIDPTR]
    test rdx, rdx
    jz .Lrestore
    mov [rdx], edi
    jmp .Lrestore
.Lreap_failed:
    mov eax, 61                         /* wait4(pid,NULL,0,NULL) */
    xor esi, esi
    xor edx, edx
    xor r10d, r10d
    syscall
    cmp eax, -4                         /* EINTR */
    je .Lreap_failed
    jmp .Lrestore
.Lclone_failed:
    neg eax
    mov ebx, eax
.Lrestore:
    mov eax, 14                         /* rt_sigprocmask(SIG_SETMASK) */
    mov edi, 2
    lea rsi, [rsp+SAVE_MASK]
    xor edx, edx
    mov r10d, 8
    syscall
.Lparent_out:
    test ebx, ebx
    jz .Lreturn
    call __errno_location@PLT
    mov [rax], ebx
.Lreturn:
    mov eax, ebx
    add rsp, BUFFER+MAX_PATH
    pop rbx
    ret
.Lmask_failed:
    neg eax
    mov ebx, eax
    jmp .Lparent_out

/* Child. No calls or pushes from here through execve/_exit. The child may
 * use any GPR; clone preserved the parent's register file separately. */
.Lchild:
    mov r12, [rsp+ATTRPTR]
    xor r13d, r13d                      /* flags */
    xor r14d, r14d                      /* explicit default dispositions */
    test r12, r12
    jz .Lsignals
    movzx r13d, word ptr [r12+FLAGS]
    test r13b, 4
    jz .Lsignals
    mov r14, [r12+SIGDEFAULT]
.Lsignals:
    /* Disarm caught handlers before unblocking. Preserve SIG_IGN except
     * for explicit SETSIGDEF (the reader uses this for SIGPIPE). */
    mov edi, 1
    mov r10d, 8
.Lsignal:
    cmp edi, 9                          /* SIGKILL/SIGSTOP are immutable */
    je .Lnext_signal
    cmp edi, 19
    je .Lnext_signal
    lea eax, [rdi-1]
    bt r14, rax
    jc .Lreset
    mov eax, 13                         /* rt_sigaction(signo,NULL,&old,8) */
    xor esi, esi
    lea rdx, [rsp+OLD_ACT]
    syscall
    test eax, eax
    js .Lchild_error
    cmp qword ptr [rsp+OLD_ACT], 1      /* SIG_DFL or SIG_IGN */
    jbe .Lnext_signal
.Lreset:
    mov eax, 13
    lea rsi, [rip+.Ldefault_action]
    xor edx, edx
    syscall
    test eax, eax
    js .Lchild_error
.Lnext_signal:
    inc edi
    cmp edi, 64
    jbe .Lsignal

    test r13b, 0x20                     /* SETSCHEDULER */
    jz .Lparam
    mov eax, 144
    xor edi, edi
    mov esi, [r12+POLICY]
    lea rdx, [r12+SCHEDPARAM]
    syscall
    test eax, eax
    js .Lchild_error
    jmp .Lsession
.Lparam:
    test r13b, 0x10                     /* SETSCHEDPARAM */
    jz .Lsession
    mov eax, 142
    xor edi, edi
    lea rsi, [r12+SCHEDPARAM]
    syscall
    test eax, eax
    js .Lchild_error
.Lsession:
    test r13b, 0x80                     /* SETSID */
    jz .Lgroup
    mov eax, 112
    syscall
    test eax, eax
    js .Lchild_error
.Lgroup:
    test r13b, 2                        /* SETPGROUP */
    jz .Lids
    mov eax, 109
    xor edi, edi
    mov esi, [r12+PGRP]
    syscall
    test eax, eax
    js .Lchild_error
.Lids:
    test r13b, 1                        /* RESETIDS */
    jz .Lactions
    mov eax, 104                        /* getgid */
    syscall
    mov esi, eax
    mov edi, -1
    mov edx, -1
    mov eax, 119                        /* setresgid(-1,gid,-1) */
    syscall
    test eax, eax
    js .Lchild_error
    mov eax, 102                        /* getuid */
    syscall
    mov esi, eax
    mov edi, -1
    mov edx, -1
    mov eax, 117                        /* setresuid(-1,uid,-1) */
    syscall
    test eax, eax
    js .Lchild_error

.Lactions:
    mov rax, [rsp+ACTIONPTR]
    test rax, rax
    jz .Lchild_mask
    mov ebx, [rax+COUNT]
    mov r14, [rax+RECORDS]
    test ebx, ebx
    jz .Lchild_mask
.Laction:
    mov eax, [r14+OP]
    mov edi, [r14+FD]
    cmp eax, OP_OPEN
    je .Lopen
    cmp eax, OP_DUP2
    je .Ldup
    cmp eax, OP_CLOSEFROM
    jne .Lbad_action
    /* No status pipe can be hit here or accidentally inherited elsewhere.
     * Never exec with leaked descriptors if the kernel denies close_range. */
    mov eax, 436                        /* close_range(low,UINT_MAX,0) */
    mov esi, -1
    xor edx, edx
    syscall
    test eax, eax
    js .Lchild_error
    jmp .Lnext_action
.Lopen:
    /* Closing first also permits opening when the descriptor table is full. */
    mov eax, 3
    syscall
    mov eax, 257                        /* openat(AT_FDCWD,...) */
    mov edi, -100
    mov rsi, [r14+NAME]
    mov edx, [r14+ARG]
    mov r10d, [r14+MODE]
    syscall
    test eax, eax
    js .Lchild_error
    mov esi, [r14+FD]
    cmp eax, esi
    je .Lnext_action
    mov edi, eax
    mov eax, 33                         /* dup2(temp, target) */
    syscall
    test eax, eax
    js .Lchild_error
    mov eax, 3                          /* close(temp) */
    syscall
    test eax, eax
    js .Lchild_error
    jmp .Lnext_action
.Ldup:
    mov esi, [r14+ARG]
    cmp esi, edi
    je .Ldup_same
    mov eax, 33
    syscall
    test eax, eax
    js .Lchild_error
    jmp .Lnext_action
.Ldup_same:
    /* POSIX spawn dup2(fd,fd) must clear FD_CLOEXEC, unlike dup2 itself. */
    mov eax, 72                         /* fcntl(F_GETFD) */
    mov esi, 1
    syscall
    test eax, eax
    js .Lchild_error
    test al, 1
    jz .Lnext_action
    and eax, -2
    mov edx, eax
    mov eax, 72                         /* fcntl(F_SETFD) */
    mov esi, 2
    syscall
    test eax, eax
    js .Lchild_error
.Lnext_action:
    add r14, STEP
    dec ebx
    jnz .Laction
.Lchild_mask:
    lea rsi, [rsp+SAVE_MASK]
    lea rax, [r12+SIGMASK]
    test r13b, 8                        /* SETSIGMASK */
    cmovnz rsi, rax
    mov eax, 14
    mov edi, 2
    xor edx, edx
    mov r10d, 8
    syscall
    test eax, eax
    js .Lchild_error

    mov r12, [rsp+FILEPTR]
    xor r13d, r13d
.Lscan_file:
    mov al, [r12+r13]
    cmp al, '/'
    je .Ldirect
    test al, al
    jz .Lsearch
    inc r13d
    cmp r13d, 255                       /* Linux NAME_MAX */
    jbe .Lscan_file
    jmp .Ltoo_long
.Ldirect:
    mov rdi, r12
    mov rsi, [rsp+ARGV]
    mov rdx, [rsp+ENVP]
    mov eax, 59
    syscall
    jmp .Lchild_error

.Lsearch:
    mov eax, -ENOENT
    test r13d, r13d
    jz .Lchild_error
    inc r13d                            /* filename bytes including NUL */
    mov r14, [rsp+SEARCH]
    xor r15d, r15d                      /* remembered EACCES */
    mov ebx, -ENAMETOOLONG              /* if every directory was too long */
.Lcomponent:
    mov rsi, r14
.Ldelimiter:
    mov al, [r14]
    test al, al
    jz .Lcompose
    cmp al, ':'
    je .Lcompose
    inc r14
    jmp .Ldelimiter
.Lcompose:
    mov rcx, r14
    sub rcx, rsi
    jz .Lcurrent_dir
    cmp rcx, MAX_PATH
    jae .Ladvance
    lea rax, [rcx+r13+1]
    cmp eax, MAX_PATH
    ja .Ltoo_long
    lea rdi, [rsp+BUFFER]
    rep movsb
    mov al, '/'
    stosb
    mov rsi, r12
    mov rcx, r13
    rep movsb
    lea rdi, [rsp+BUFFER]
    jmp .Ltry
.Lcurrent_dir:
    mov rdi, r12
.Ltry:
    mov rsi, [rsp+ARGV]
    mov rdx, [rsp+ENVP]
    mov eax, 59                         /* execve; never fall back to a shell */
    syscall
    mov ebx, eax
    cmp eax, -EACCES
    jne .Lmiss
    mov r15d, eax
    jmp .Ladvance
.Lmiss:
    cmp eax, -ENOENT
    je .Ladvance
    cmp eax, -20                        /* ENOTDIR */
    je .Ladvance
    cmp eax, -116                       /* ESTALE */
    je .Ladvance
    cmp eax, -19                        /* ENODEV */
    je .Ladvance
    cmp eax, -110                       /* ETIMEDOUT */
    jne .Lchild_error
.Ladvance:
    cmp byte ptr [r14], 0
    je .Lexhausted
    inc r14
    jmp .Lcomponent
.Lexhausted:
    mov eax, ebx
    test r15d, r15d
    cmovnz eax, r15d
    jmp .Lchild_error
.Ltoo_long:
    mov eax, -ENAMETOOLONG
    jmp .Lchild_error
.Lbad_action:
    mov eax, -EINVAL
.Lchild_error:
    neg eax
    mov [rsp+ERROR], eax
    mov eax, 60
    mov edi, 127
    syscall
    ud2
.size posix_spawnp,.-posix_spawnp

.section .note.GNU-stack,"",@progbits
