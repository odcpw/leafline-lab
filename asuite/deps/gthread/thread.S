/* GThread for reader workers.  Exactly one returned reference (consumed
 * by join OR unref), and one internal reference until the callback ends.
 * In a libc test link use the host thread bootstrap to preserve libc TLS. */
.intel_syntax noprefix

.equ SYS_mmap,             9
.equ SYS_mprotect,        10
.equ SYS_munmap,          11
.equ SYS_rt_sigprocmask,  14
.equ SYS_clone,           56
.equ SYS_exit,            60
.equ SYS_prctl,          157
.equ SYS_futex,          202
.equ SYS_set_tid_address,218

/* Anonymous mapping, zero on entry.  ID doubles as the join futex. */
.equ T_ID,     0              /* pid_t (static), pthread_t (test) */
.equ T_REFS,   8
.equ T_FN,    16
.equ T_ARG,   24
.equ T_NAME,  32              /* TASK_COMM_LEN bytes including NUL */
.equ T_VALUE, 48
.equ T_SIZE,  64

#if AED_STATIC
/* Low to high: PROT_NONE guard | downward stack | TLS | thread handle. */
.equ GUARD,       0x10000
.equ STACK,       0x800000
.equ TLS_SIZE,    64
.equ MAP_LEN,     GUARD + STACK
.equ HANDLE_OFF,  MAP_LEN - T_SIZE
/* VM | FS | FILES | SIGHAND | THREAD | SYSVSEM | SETTLS | PARENT_SETTID
 * | CHILD_CLEARTID. Parent TID is published by clone, never by a late
 * userspace store which might race the kernel clearing the exiting TID. */
.equ THREAD_FLAGS, 0x003d0f00
#else
.equ MAP_LEN,     4096
.equ HANDLE_OFF,  0
#endif

.text
.p2align 4
.globl g_thread_try_new
.type g_thread_try_new,@function
g_thread_try_new:
    test rsi, rsi
    jz .Lnull
    push r12
    push r13
    push r14
    mov r12, rdi                 /* name */
    mov r13, rsi                 /* entry */
    mov r14, rdx                 /* argument; reader passes NULL GError** */
    xor edi, edi
    mov esi, MAP_LEN
#if AED_STATIC
    xor edx, edx                 /* PROT_NONE */
    mov r10d, 0x20022            /* MAP_STACK | PRIVATE | ANONYMOUS */
#else
    mov edx, 3                   /* PROT_READ | PROT_WRITE */
    mov r10d, 0x22
#endif
    mov r8, -1
    xor r9d, r9d
    mov eax, SYS_mmap
    syscall
    cmp rax, -4095
    jae .Lfailed
    mov rsi, r12
    lea r12, [rax+HANDLE_OFF]
#if AED_STATIC
    mov r9, rsi
    lea rdi, [rax+GUARD]
    mov esi, STACK
    mov edx, 3
    mov eax, SYS_mprotect
    syscall
    test eax, eax
    jnz .Ldiscard
    mov rsi, r9
#endif
    mov dword ptr [r12+T_REFS], 2
    mov [r12+T_FN], r13
    mov [r12+T_ARG], r14
    /* Don't retain a possibly short-lived caller string. */
    test rsi, rsi
    jz .Lstart
    xor ecx, ecx
.Lcopy_name:
    mov al, [rsi+rcx]
    test al, al
    jz .Lstart
    mov [r12+rcx+T_NAME], al
    inc ecx
    cmp ecx, 15
    jb .Lcopy_name
.Lstart:
#if AED_STATIC
    lea r8, [r12-TLS_SIZE]       /* FS:0 = self; +8 errno initially zero */
    mov [r8], r8
    mov rsi, r8                  /* already aligned for child calls */
    lea rdx, [r12+T_ID]          /* parent_tid */
    mov r10, rdx                 /* child_tid */
    mov edi, THREAD_FLAGS
    mov eax, SYS_clone
    syscall
    test rax, rax
    jz .Lworker                  /* fresh stack; r12 inherited */
    js .Ldiscard
#else
    lea rdi, [r12+T_ID]
    xor esi, esi
    lea rdx, [rip+.Lworker]
    mov rcx, r12
    call pthread_create@PLT
    test eax, eax
    jnz .Ldiscard
#endif
    mov rax, r12
.Lcreated:
    pop r14
    pop r13
    pop r12
    ret
.Ldiscard:
    lea rdi, [r12-HANDLE_OFF]
    mov esi, MAP_LEN
    mov eax, SYS_munmap
    syscall
.Lfailed:
    xor eax, eax
    jmp .Lcreated
.Lnull:
    xor eax, eax
    ret
.size g_thread_try_new,.-g_thread_try_new

.p2align 4
.type .Lworker,@function
.Lworker:
#if !AED_STATIC
    push r12
    mov r12, rdi
#endif
    cmp byte ptr [r12+T_NAME], 0
    je .Lrun
    mov edi, 15                  /* PR_SET_NAME */
    lea rsi, [r12+T_NAME]
    xor edx, edx
    xor r10d, r10d
    xor r8d, r8d
    mov eax, SYS_prctl
    syscall
.Lrun:
    mov rdi, [r12+T_ARG]
    call qword ptr [r12+T_FN]
    mov [r12+T_VALUE], rax
#if AED_STATIC
    /* No signal frames may be delivered onto a detached stack between
     * self-unmap and exit. Block before handing the mapping to the owner. */
    push -1
    xor edi, edi                 /* SIG_BLOCK */
    mov rsi, rsp
    xor edx, edx
    mov r10d, 8
    mov eax, SYS_rt_sigprocmask
    syscall
    lock dec dword ptr [r12+T_REFS]
    jnz .Lexit                   /* owner reclaims after kernel TID clear */
    /* Last reference: detached. Disarm CHILD_CLEARTID so the kernel can
     * never write zero into a new mapping at the same virtual address.
     * Prefer a leaked stack over an unsafe unmap under syscall filtering. */
    test eax, eax
    jnz .Lexit
    xor edi, edi
    mov eax, SYS_set_tid_address
    syscall
    test eax, eax
    js .Lexit
    lea rdi, [r12-HANDLE_OFF]
    mov esi, MAP_LEN
    mov eax, SYS_munmap
    syscall
    /* No stack or TLS access from here. */
.Lexit:
    xor edi, edi
    mov eax, SYS_exit
    syscall
    ud2
#else
    lock dec dword ptr [r12+T_REFS]
    jnz .Ldone
    mov rdi, r12
    mov esi, MAP_LEN
    mov eax, SYS_munmap
    syscall
.Ldone:
    xor eax, eax
    pop r12
    ret
#endif
.size .Lworker,.-.Lworker

.p2align 4
.globl g_thread_unref
.type g_thread_unref,@function
g_thread_unref:
    test rdi, rdi
    jz .Lunref_done
#if !AED_STATIC
    push rdi
    mov rdi, [rdi+T_ID]
    call pthread_detach@PLT
    pop rdi
#endif
    /* If the worker is still running it will free itself. Otherwise it
     * has already finished the callback and we own the mapping. */
    lock dec dword ptr [rdi+T_REFS]
#if AED_STATIC
    jz .Lwait_tid
#else
    jz .Lreclaim
#endif
.Lunref_done:
    ret
.size g_thread_unref,.-g_thread_unref

.p2align 4
.globl g_thread_join
.type g_thread_join,@function
g_thread_join:
    test rdi, rdi
    jz .Lnull
#if AED_STATIC
.Lwait_tid:
    mov edx, [rdi+T_ID]
    test edx, edx
    jz .Lreclaim
    xor esi, esi                 /* FUTEX_WAIT, NOT private: kernel wake */
    xor r10d, r10d               /* no timeout */
    mov eax, SYS_futex
    syscall
    jmp .Lwait_tid               /* retry EINTR/EAGAIN/spurious wakes */
#else
    push rdi
    mov rdi, [rdi+T_ID]
    xor esi, esi
    call pthread_join@PLT
    pop rdi
    test eax, eax
    jnz .Lnull
#endif
.Lreclaim:
    mov rdx, [rdi+T_VALUE]
    sub rdi, HANDLE_OFF
    mov esi, MAP_LEN
    mov eax, SYS_munmap
    syscall
    mov rax, rdx
    ret
.size g_thread_join,.-g_thread_join

.section .note.GNU-stack,"",@progbits
