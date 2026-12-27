#include "core.inc"
/* Startup artwork. Only the UI owns the Book, database, dirty flag, image
 * table, and terminal. A single worker borrows the immutable cover bytes until
 * join. Exit and switch join *before* any book release, even on failed opens.
 * The two outputs have exactly the old dimensions; neither is a stand-in
 * for the other. Only the second output can trigger a rail redraw. */
.bss
.balign 8
.Lworker:      .zero 8
.Lbytes:       .zero 8
.Lvolume:      .zero 8
.Lstamp:       .zero 8
.Lpath:        .zero 8
.Lpicture:     .zero 8
.globl next_art_requested
.hidden next_art_requested
next_art_requested:
.Lrender:      .zero 4
.globl next_art_ready
.hidden next_art_ready
next_art_ready:
.Lready:       .zero 4
.globl fast_side_pending
.hidden fast_side_pending
fast_side_pending: .zero 4
.section .rodata
.Lname: .asciz "reader-jacket"
.text

.Lcompute:
    push rbx
    /* Private memo spans just two synchronous renders of the same
     * immutable GBytes. No mutable global decoder cache. */
    sub rsp,48
    pxor xmm0,xmm0
    movups [rsp],xmm0
    movups [rsp+16],xmm0
    movups [rsp+32],xmm0
    mov rdi,[rip+.Lbytes]
    xor r8d,r8d
    cmp dword ptr [rip+.Lrender],0
    cmovne r8,rsp
    call next_thumb_save
    mov [rip+.Lpath],rax
    cmp dword ptr [rip+.Lrender],0
    je .Lpublish
    mov rdi,[rip+.Lbytes]
    mov esi,256
    mov edx,384
    mov rcx,rsp
    call next_art_png
    mov [rip+.Lpicture],rax
    mov rdi,[rsp+16]
    call free@PLT
    mov rdi,[rsp]
    test rdi,rdi
    jz .Lpublish
    call g_object_unref@PLT
.Lpublish:
    add rsp,48
    /* Release store. UI waits for actual thread exit before reading results. */
    mov dword ptr [rip+.Lready],1
    cmp dword ptr [rip+.Lrender],0
    je .Lworker_done
    call tty_wake_worker
.Lworker_done:
    pop rbx
    xor eax,eax
    ret

proc fast_thumb_start
    mov rax,[rip+book]
    mov rdi,[rax+B_COVER]
    test rdi,rdi
    jz .Lno_work
    mov [rip+.Lbytes],rdi
    mov rax,[rip+curvol]
    mov [rip+.Lvolume],rax
    mov rax,[rax+V_STAMP]
    mov [rip+.Lstamp],rax
    xor eax,eax
    cmp dword ptr [rip+rail],0
    setg al
    and eax,[rip+native]
    mov [rip+.Lrender],eax
    /* Defer only a rail the worker is actually rendering. A cache-only
     * worker never wakes the terminal. If a resize exposes the rail,
     * paint it in that frame rather than waiting for another key. */
    mov [rip+fast_side_pending],eax
    sub rsp,8
    lea rdi,[rip+.Lname]
    lea rsi,[rip+.Lcompute]
    xor edx,edx
    xor ecx,ecx
    call g_thread_try_new@PLT
    mov [rip+.Lworker],rax
    test rax,rax
    jnz .Lstarted
    call .Lcompute
    call fast_thumb_poll
.Lstarted:
    add rsp,8
.Lno_work:
    ret

proc fast_thumb_poll
    xor eax,eax
    cmp dword ptr [rip+.Lready],0
    je .Lno_work
.Ltake:
    push rbx
    mov rdi,[rip+.Lworker]
    test rdi,rdi
    jz .Lapply
    call g_thread_join@PLT
    mov qword ptr [rip+.Lworker],0
.Lapply:
    mov dword ptr [rip+.Lready],0
    mov dword ptr [rip+fast_side_pending],0
    mov rdi,[rip+.Lpath]
    mov qword ptr [rip+.Lpath],0
    test rdi,rdi
    jz .Lredraw
    cmp byte ptr [rdi],0
    je .Ldiscard
    mov rax,[rip+.Lvolume]
    cmp rax,[rip+curvol]
    jne .Ldiscard
    mov rcx,[rip+.Lstamp]
    cmp rcx,[rax+V_STAMP]       /* don't undo newer metadata from a scan */
    jne .Ldiscard
    call fast_store_thumb@PLT
    jmp .Lredraw
.Ldiscard:
    call g_free@PLT
.Lredraw:
    /* With no rail on screen, a cache-only job changed no visible
     * placement. Don't replay the page over an in-flight interaction. */
    xor eax,eax
    cmp dword ptr [rip+rail],0
    setg al
    and eax,[rip+native]
    and eax,[rip+.Lrender]
    pop rbx
    ret

/* Consuming transfer into Kitty's ordinary R_PNG slot. A failed render or
 * a different key follows the normal synchronous path, including retries. */
proc fast_side_png
    xor eax,eax
    cmp rdi,[rip+.Lbytes]
    jne .Lno_work
    mov rax,[rip+.Lpicture]
    mov qword ptr [rip+.Lpicture],0
    ret

proc fast_thumb_finish
    sub rsp,8
    cmp qword ptr [rip+.Lworker],0
    je .Lrelease
    call .Ltake
.Lrelease:
    mov qword ptr [rip+.Lbytes],0
    mov rdi,[rip+.Lpicture]
    mov qword ptr [rip+.Lpicture],0
    add rsp,8
    test rdi,rdi
    jnz g_bytes_unref@PLT
    ret
