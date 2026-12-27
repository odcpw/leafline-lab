/* Private GLib-compatible containers for the reader, SysV x86-64. */
.intel_syntax noprefix
.text

.macro entry name
    .p2align 4
    .globl \name
    .type \name,@function
\name:
.endm
.macro endfn name
    .size \name,.-\name
.endm

/* Every request here is nonzero; like g_malloc, fail hard on exhaustion. */
.Lalloc:
    sub rsp,8
    call malloc@PLT
    add rsp,8
    test rax,rax
    jz .Loverflow
    ret
.Lresize:
    sub rsp,8
    call realloc@PLT
    add rsp,8
    test rax,rax
    jz .Loverflow
    ret
.Loverflow:
    and rsp,-16
    call abort@PLT
    ud2
.Lnull:
    xor eax,eax
.Ldone:
    ret

/* GBytes: (immutable data pointer, size, atomic references). Both
 * constructors end up owning exactly one free()-compatible allocation,
 * or NULL for a copied empty string. An empty take still owns its pointer. */
.equ B_DATA, 0
.equ B_SIZE, 8
.equ B_REFS, 16

entry g_bytes_new
    test rsi,rsi
    jz .Lcopy_empty
    test rdi,rdi
    jz .Lnull
    push rdi
    push rsi
    sub rsp,8
    mov rdi,rsi
    call .Lalloc
    mov rdi,rax
    mov rsi,[rsp+16]
    mov rdx,[rsp+8]
    call memcpy@PLT
    mov rdi,rax
    mov rsi,[rsp+8]
    add rsp,24
    jmp .Ltake
.Lcopy_empty:
    xor edi,edi
    jmp .Ltake
endfn g_bytes_new

entry g_bytes_new_take
    test rdi,rdi
    jnz .Ltake
    test rsi,rsi
    jnz .Lnull
.Ltake:
    push rdi
    push rsi
    sub rsp,8
    mov edi,24
    call .Lalloc
    add rsp,8
    pop qword ptr [rax+B_SIZE]
    pop qword ptr [rax+B_DATA]
    mov qword ptr [rax+B_REFS],1
    ret
endfn g_bytes_new_take

entry g_bytes_ref
    mov rax,rdi
    test rdi,rdi
    jz .Ldone
    lock inc qword ptr [rdi+B_REFS]
    jo .Loverflow
    ret
endfn g_bytes_ref

entry g_bytes_unref
    test rdi,rdi
    jz .Ldone
    lock dec qword ptr [rdi+B_REFS]
    jnz .Ldone
    push rdi
    mov rdi,[rdi+B_DATA]
    call free@PLT
    pop rdi
    jmp free@PLT
endfn g_bytes_unref

entry g_bytes_get_data
    test rdi,rdi
    jz .Lnull
    test rsi,rsi
    jz 1f
    mov rax,[rdi+B_SIZE]
    mov [rsi],rax
1:  mov rax,[rdi+B_DATA]
    ret
endfn g_bytes_get_data

entry g_bytes_get_size
    test rdi,rdi
    jz .Lnull
    mov rax,[rdi+B_SIZE]
    ret
endfn g_bytes_get_size

entry g_bytes_equal
    test rdi,rdi
    jz .Lnull
    test rsi,rsi
    jz .Lnull
    mov rdx,[rdi+B_SIZE]
    cmp rdx,[rsi+B_SIZE]
    jne .Lnull
    mov eax,1
    test rdx,rdx
    jz .Ldone
    mov rdi,[rdi+B_DATA]
    mov rsi,[rsi+B_DATA]
    cmp rsi,rdi
    je .Ldone
    sub rsp,8
    call memcmp@PLT
    add rsp,8
    test eax,eax
    sete al
    movzx eax,al
    ret
endfn g_bytes_equal

#include "arrays.inc"
#include "hash.inc"
#include "tree.inc"

.section .note.GNU-stack,"",@progbits
