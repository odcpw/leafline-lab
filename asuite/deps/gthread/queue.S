/* GAsyncQueue reader subset. FIFO of non-NULL pointers. Queue storage
 * grows and shrinks one anonymous page at a time. Its first page doubles
 * as the first block; the queue header itself is never moved. */
.intel_syntax noprefix
.equ SYS_mmap,     9
.equ SYS_munmap,  11
.equ SYS_futex,  202
.equ WAIT_PRIVATE, 128
.equ WAKE_PRIVATE, 129

.equ Q_LOCK,     0               /* 0 free, 1 held, 2 held with contention */
.equ Q_READY,    4               /* exactly 1 if nonempty, futex predicate */
.equ Q_WAITERS,  8
.equ Q_REFS,    12
.equ Q_DROP,    16
.equ Q_OLDEST,  24
.equ Q_NEWEST,  32
/* Per block, including the initial inline block. [read, write) are the
 * occupied byte offsets in increasing (FIFO) order. */
.equ B_PREV,    40
.equ B_NEXT,    48
.equ B_READ,    56
.equ B_WRITE,   60
.equ B_BEGIN,   64
.equ B_END,  4096

.text
/* All mutex users keep q in rbx. A contended acquisition always leaves
 * the mutex in state 2 so unlock forwards a wakeup to another sleeper. */
.p2align 4
.Llock:
    xor eax, eax
    mov edx, 1
    lock cmpxchg [rbx+Q_LOCK], edx
    je .Llocked
.Lcontended:
    mov eax, 2
    xchg [rbx+Q_LOCK], eax
    test eax, eax
    jz .Llocked
    mov rdi, rbx
    mov esi, WAIT_PRIVATE
    mov edx, 2
    xor r10d, r10d
    mov eax, SYS_futex
    syscall
    jmp .Lcontended
.Llocked:
    ret

.p2align 4
.Lunlock:
    xor eax, eax
    xchg [rbx+Q_LOCK], eax
    cmp eax, 2
    jne .Lunlocked
    mov rdi, rbx
    mov esi, WAKE_PRIVATE
    mov edx, 1
    mov eax, SYS_futex
    syscall
.Lunlocked:
    ret

/* GLib's queue creation and push don't have a recoverable OOM result. */
.Lblock:
    xor edi, edi
    mov esi, B_END
    mov edx, 3                   /* PROT_READ | PROT_WRITE */
    mov r10d, 0x22               /* MAP_PRIVATE | MAP_ANONYMOUS */
    mov r8, -1
    xor r9d, r9d
    mov eax, SYS_mmap
    syscall
    cmp rax, -4095
    jae abort@PLT
    mov dword ptr [rax+B_READ], B_BEGIN
    mov dword ptr [rax+B_WRITE], B_BEGIN
    ret

.Lfree_block:
    mov esi, B_END
    mov eax, SYS_munmap
    syscall
    ret

.p2align 4
.globl g_async_queue_new
.type g_async_queue_new,@function
g_async_queue_new:
    xor edi, edi
    jmp .Lnew
.size g_async_queue_new,.-g_async_queue_new

.globl g_async_queue_new_full
.type g_async_queue_new_full,@function
g_async_queue_new_full:
.Lnew:
    push rdi
    call .Lblock
    pop rdi
    mov [rax+Q_DROP], rdi
    mov [rax+Q_OLDEST], rax
    mov [rax+Q_NEWEST], rax
    mov dword ptr [rax+Q_REFS], 1
    ret
.size g_async_queue_new_full,.-g_async_queue_new_full

.p2align 4
.globl g_async_queue_push
.type g_async_queue_push,@function
g_async_queue_push:
    test rdi, rdi
    jz .Lno_push
    test rsi, rsi
    jz .Lno_push
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    call .Llock
    mov r13, [rbx+Q_NEWEST]
    cmp dword ptr [r13+B_WRITE], B_END
    jne .Lappend
    call .Lblock
    mov [r13+B_NEXT], rax
    mov [rax+B_PREV], r13
    mov [rbx+Q_NEWEST], rax
    mov r13, rax
.Lappend:
    mov eax, [r13+B_WRITE]
    mov [r13+rax], r12
    add dword ptr [r13+B_WRITE], 8
    mov dword ptr [rbx+Q_READY], 1
    mov r13d, [rbx+Q_WAITERS]
    call .Lunlock
    test r13d, r13d
    jz .Lpushed
    /* Wake one per new item, not only on the empty-to-full edge. */
    lea rdi, [rbx+Q_READY]
    mov esi, WAKE_PRIVATE
    mov edx, 1
    mov eax, SYS_futex
    syscall
.Lpushed:
    pop r13
    pop r12
    pop rbx
.Lno_push:
    ret
.size g_async_queue_push,.-g_async_queue_push

.p2align 4
.globl g_async_queue_try_pop
.type g_async_queue_try_pop,@function
g_async_queue_try_pop:
    xor esi, esi
    jmp .Lpop
.size g_async_queue_try_pop,.-g_async_queue_try_pop

.globl g_async_queue_pop
.type g_async_queue_pop,@function
g_async_queue_pop:
    mov esi, 1
.Lpop:
    xor eax, eax
    test rdi, rdi
    jz .Lno_pop
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r13d, esi                /* blocking? */
    xor r12d, r12d               /* empty result */
    call .Llock
.Lcheck:
    cmp dword ptr [rbx+Q_READY], 0
    jne .Ltake
    test r13d, r13d
    jz .Lpopped
    /* Register while locked. FUTEX_WAIT checks empty again atomically
     * with sleeping, so an intervening push cannot be missed. If another
     * consumer already emptied the queue, sleeping is correct again. */
    inc dword ptr [rbx+Q_WAITERS]
    call .Lunlock
    lea rdi, [rbx+Q_READY]
    mov esi, WAIT_PRIVATE
    xor edx, edx
    xor r10d, r10d
    mov eax, SYS_futex
    syscall
    call .Llock
    dec dword ptr [rbx+Q_WAITERS]
    jmp .Lcheck
.Ltake:
    mov rdi, [rbx+Q_OLDEST]
    mov eax, [rdi+B_READ]
    mov r12, [rdi+rax]
    add eax, 8
    mov [rdi+B_READ], eax
    cmp eax, [rdi+B_WRITE]
    jne .Lpopped
    mov rax, [rdi+B_NEXT]
    test rax, rax
    jz .Lempty
    mov qword ptr [rax+B_PREV], 0
    mov [rbx+Q_OLDEST], rax
    jmp .Lretire
.Lempty:
    /* No blocks left. Reactivate the header's inline storage. */
    mov dword ptr [rbx+Q_READY], 0
    mov [rbx+Q_OLDEST], rbx
    mov [rbx+Q_NEWEST], rbx
    mov qword ptr [rbx+B_NEXT], 0
    mov dword ptr [rbx+B_READ], B_BEGIN
    mov dword ptr [rbx+B_WRITE], B_BEGIN
.Lretire:
    cmp rdi, rbx
    je .Lpopped
    call .Lfree_block
.Lpopped:
    call .Lunlock
    mov rax, r12
    pop r13
    pop r12
    pop rbx
.Lno_pop:
    ret
.size g_async_queue_pop,.-g_async_queue_pop

.p2align 4
.globl g_async_queue_unref
.type g_async_queue_unref,@function
g_async_queue_unref:
    test rdi, rdi
    jz .Lstill_live
    lock dec dword ptr [rdi+Q_REFS]
    jnz .Lstill_live
    /* Final reference: no concurrent users. Destroy unclaimed items
     * newest first as in GAsyncQueue, without calling out under a lock. */
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, [rdi+Q_NEWEST]
.Ldrain_block:
    cmp qword ptr [rbx+Q_DROP], 0
    je .Ldrained
    mov r13d, [r12+B_WRITE]
.Ldrain:
    cmp r13d, [r12+B_READ]
    je .Ldrained
    sub r13d, 8
    mov rdi, [r12+r13]
    call qword ptr [rbx+Q_DROP]
    jmp .Ldrain
.Ldrained:
    cmp r12, rbx
    je .Ldrop_header
    mov rdi, r12
    mov r12, [r12+B_PREV]
    call .Lfree_block
    test r12, r12
    jnz .Ldrain_block
.Ldrop_header:
    mov rdi, rbx
    pop r13
    pop r12
    pop rbx
    jmp .Lfree_block
.Lstill_live:
    ret
.size g_async_queue_unref,.-g_async_queue_unref

.section .note.GNU-stack,"",@progbits
