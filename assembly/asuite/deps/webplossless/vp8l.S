/* WebP lossless, from the VP8L chunk payload through straight RGBA.
 * Private helpers share r15 = decoder frame. No input-dependent recursion:
 * only the main image can contain a second-level (entropy group) image. */
.intel_syntax noprefix

.equ RAW,       0
.equ NBITS,     8
.equ POS,      16
.equ LAST4,    24
.equ BLOCKS,   32
.equ DEST,     40
.equ STRIDE,   48
.equ WIDTH,    52
.equ HEIGHT,   56
.equ SEEN,     60
.equ XFORMS,   64    /* four entries { byte type, byte bits, pad, int w, ptr aux } */

.text
.globl aed_vp8l_decode
.type aed_vp8l_decode,@function
aed_vp8l_decode:
    xor eax, eax
    test rdi, rdi
    jz .Lreject
    test rdx, rdx
    jz .Lreject
    cmp rsi, 5
    jb .Lreject
    cmp rsi, 0x7fffffff
    ja .Lreject
    cmp byte ptr [rdi], 0x2f
    jne .Lreject
    mov r10d, [rdi+1]
    test r10d, 0xe0000000                /* version, not the alpha hint */
    jnz .Lreject
    mov r11d, r10d
    and r11d, 0x3fff
    inc r11d
    cmp r8d, r11d
    jne .Lreject
    shr r10d, 14
    and r10d, 0x3fff
    inc r10d
    cmp r9d, r10d
    jne .Lreject
    imul r10d, r8d
    cmp r10d, 16777216
    ja .Lreject
    shl r11d, 2
    cmp ecx, r11d
    jl .Lreject
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 136
    mov r15, rsp
    mov [r15+RAW], rdi
    lea rax, [rdi+rsi-4]
    mov [r15+LAST4], rax
    shl rsi, 3
    mov [r15+NBITS], rsi
    mov qword ptr [r15+POS], 40
    mov qword ptr [r15+BLOCKS], 0
    mov [r15+DEST], rdx
    mov [r15+STRIDE], ecx
    mov [r15+WIDTH], r8d
    mov [r15+HEIGHT], r9d
    mov dword ptr [r15+SEEN], 0
    mov ebx, r8d
    mov r14d, r9d
    lea r12, [r15+XFORMS]
.Ltransform_next:
    mov ecx, 1
    call .Lbits
    test eax, eax
    jz .Lread_main
    mov ecx, 2
    call .Lbits
    bts dword ptr [r15+SEEN], eax
    jc .Lfail
    mov [r12], al
    mov [r12+4], ebx
    cmp eax, 2
    je .Ltransform_done                  /* subtract green: no side data */
    ja .Lread_palette
    mov ecx, 3
    call .Lbits
    lea ecx, [rax+2]
    mov [r12+1], cl
    lea edi, [rbx-1]
    shr edi, cl
    inc edi
    lea esi, [r14-1]
    shr esi, cl
    inc esi
    xor edx, edx
    xor ecx, ecx
    call .Limage
    mov [r12+8], rax
    jmp .Ltransform_done
.Lread_palette:
    mov ecx, 8
    call .Lbits
    lea ebp, [rax+1]
    mov edi, ebp
    mov esi, 1
    xor edx, edx
    mov ecx, 256                          /* out-of-range indices use zero */
    call .Limage
    mov [r12+8], rax
    pxor xmm0, xmm0
    xor edx, edx
.Lpalette_deltas:
    movd xmm1, [rax+rdx*4]
    paddb xmm0, xmm1
    movd [rax+rdx*4], xmm0
    inc edx
    cmp edx, ebp
    jb .Lpalette_deltas
    xor ecx, ecx
    cmp ebp, 16
    ja .Lpack_width
    inc ecx
    cmp ebp, 4
    ja .Lpack_width
    inc ecx
    cmp ebp, 2
    ja .Lpack_width
    inc ecx
.Lpack_width:
    mov [r12+1], cl
    dec ebx
    shr ebx, cl
    inc ebx
.Ltransform_done:
    add r12, 16
    jmp .Ltransform_next
.Lread_main:
    mov edi, ebx
    mov esi, r14d
    mov edx, 1
    mov ecx, [r15+WIDTH]
    imul ecx, r14d
    call .Limage
    mov r13, rax
.Lundo:
    lea rax, [r15+XFORMS]
    cmp r12, rax
    je .Lpublish
    sub r12, 16
    mov rdi, r13
    mov esi, [r12+4]
    mov edx, r14d
    movzx eax, byte ptr [r12]
    cmp eax, 2
    je .Lundo_subtract
    mov rcx, [r12+8]
    movzx r8d, byte ptr [r12+1]
    cmp al, 3
    je .Lundo_palette
    test al, al
    jz .Lundo_predict
    call .Lcross_color
    jmp .Lundo
.Lundo_subtract:
    call .Ladd_green
    jmp .Lundo
.Lundo_palette:
    call .Lunpack
    jmp .Lundo
.Lundo_predict:
    call .Lpredict
    jmp .Lundo
.Lpublish:
    mov rdi, [r15+DEST]
    mov esi, [r15+STRIDE]
    mov edx, [r15+WIDTH]
.Lout_row:
    xor ecx, ecx
.Lout_pixel:
    mov eax, [r13+rcx*4]
    bswap eax
    ror eax, 8
    mov [rdi+rcx*4], eax
    inc ecx
    cmp ecx, edx
    jb .Lout_pixel
    add rdi, rsi
    lea r13, [r13+rdx*4]
    dec r14d
    jnz .Lout_row
    mov ebx, 1
    jmp .Lfinish
.Lfail:
    /* All internal decode failures unwind to the same allocation list. */
    mov rsp, r15
    xor ebx, ebx
.Lfinish:
    xor edi, edi
    call .Lrelease
    mov eax, ebx
    add rsp, 136
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
.Lreject:
    ret
.size aed_vp8l_decode,.-aed_vp8l_decode

/* edi = byte count (bounded before call). Zero-initialized, including cache. */
.Lalloc:
    sub rsp, 8
    lea esi, [rdi+16]
    mov edi, 1
    call calloc@PLT
    add rsp, 8
    test rax, rax
    jz .Lfail
    mov rcx, [r15+BLOCKS]
    mov [rax], rcx
    mov [r15+BLOCKS], rax
    add rax, 16
    ret

/* Release work buffers allocated after marker rdi. */
.Lrelease:
    push rbx
    mov rbx, rdi
.Lrelease_loop:
    mov rdi, [r15+BLOCKS]
    cmp rdi, rbx
    je .Lrelease_done
    mov rcx, [rdi]
    mov [r15+BLOCKS], rcx
    call free@PLT
    jmp .Lrelease_loop
.Lrelease_done:
    pop rbx
    ret

#include "codes.inc"
#include "image.inc"
#include "inverse.inc"
.section .note.GNU-stack,"",@progbits
