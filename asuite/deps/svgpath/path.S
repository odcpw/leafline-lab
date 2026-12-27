/* SVG path to antialiased ARGB32. Coordinates stay in user space through
 * curve flattening and stroke construction. Edge events are in device space.
 * Private SysV API (see README.md), no shared mutable state. */
.intel_syntax noprefix

/* Per-call frame, rbp-relative. Each xy is packed [x double, y double]. */
.equ matX,        0
.equ matY,       16
.equ matT,       32
.equ surf,       48
.equ width,      56
.equ height,     60
.equ fill,       64
.equ stroke,     68
.equ rule,       72
.equ ctrlKind,   76
.equ halfW,      80
.equ radius2,    88
.equ point,      96
.equ first,     112
.equ ctrl,      128
.equ args,      144                 /* up to seven doubles */
.equ cmdBudget, 208
.equ segBudget, 212
.equ rowBudget, 216
.equ haveNorm,  220
.equ normal,    224
.equ initialN,  240
.equ newN,      256
.equ dest,      272
.equ polygon,   288                 /* join or rectangle: four points */
.equ arcBase,   352                 /* see arc.inc */
.equ edges,     608
.equ nEdges,    616
.equ capacity,  620
.equ buckets,   624                 /* fill, stroke linked list heads */
.equ coverage,  632                 /* width+2 signed delta entries */
.equ work,      640                 /* active pointers; intersection keys */
.equ minY,      648                 /* [fill, stroke] first sample */
.equ maxY,      656                 /* [fill, stroke] exclusive end */
.equ leftX,     664
.equ rightX,    668
.equ paint,     672
.equ parity,    676
.equ limitY,    680
.equ lineHeads, 688                 /* [fill,stroke], biased for minY */
.equ frameSize, 712

.equ subBits,  4                     /* 16 horizontal lines per pixel */
.equ samples,  1 << subBits
.equ maxEdges, 524288

.section .rodata
.balign 16
.Labs:     .quad 0x7fffffffffffffff, 0x7fffffffffffffff
.Lneg:     .quad 0x8000000000000000, 0x8000000000000000
.LflipX:   .quad 0x8000000000000000, 0
.LflipY:   .quad 0, 0x8000000000000000
.Lhalf:    .double 0.5, 0.5
.Ltwo3:    .double 0.6666666666666666667, 0.6666666666666666667
.LmaxArg:  .double 1.0e9, 1.0e9
.LmaxXY:   .double 1.0e12, 1.0e12
.Lone:     .double 1.0
.Lten:     .double 10.0
.Lone8:    .double 0.125
.Lsub:     .double 16.0
.LsubInv:  .double 0.0625
.Lfixed:   .double 256.0
.Lerror:   .double 0.0625

.text
/* Apply linear part of CTM to packed point; both xmm regs clobbered. */
.macro linear xy,tmp
    movapd \tmp, \xy
    unpcklpd \xy, \xy
    unpckhpd \tmp, \tmp
    mulpd \xy, [rbp+matX]
    mulpd \tmp, [rbp+matY]
    addpd \xy, \tmp
.endm

.globl aed_svg_path
.type aed_svg_path,@function
aed_svg_path:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, frameSize
    mov rbp, rsp
    mov r15, rsi                    /* NUL-terminated path */
    mov r12, rdi
    mov r13d, ecx                   /* fill */
    mov r14d, r8d                   /* stroke */
    mov ebx, r9d                    /* evenodd */
    mov rdi, rsp
    xor eax, eax
    mov ecx, frameSize / 8
    rep stosq
    test r12, r12
    jz .Lfail
    test r15, r15
    jz .Lfail
    test rdx, rdx
    jz .Lfail
    mov [rbp+surf], r12
    cmp qword ptr [r12+16], 0
    je .Lfail
    cmp dword ptr [r12+12], 0       /* CAIRO_FORMAT_ARGB32 */
    jne .Lfail
    mov eax, [r12]
    mov ecx, [r12+4]
    mov esi, [r12+8]
    lea edi, [rax-1]
    cmp edi, 8191
    ja .Lfail
    lea edi, [rcx-1]
    cmp edi, 8191
    ja .Lfail
    lea edi, [rax*4]
    cmp esi, edi
    jl .Lfail
    imul esi, ecx                   /* reject impossible strides */
    jo .Lfail
    mov [rbp+width], eax
    mov [rbp+height], ecx
    imul eax, ecx
    cmp eax, 16777216
    ja .Lfail
    xor ecx, ecx
.Lmatrix:
    movupd xmm1, [rdx+rcx]
    movapd [rbp+matX+rcx], xmm1
    andpd xmm1, [rip+.Labs]
    cmplepd xmm1, [rip+.LmaxArg]
    movmskpd eax, xmm1
    cmp eax, 3
    jne .Lfail
    add ecx, 16
    cmp ecx, 48
    jne .Lmatrix
    mov [rbp+fill], r13d
    mov dword ptr [rbp+rule], -1
    test ebx, ebx
    jz .LruleReady
    mov dword ptr [rbp+rule], 1
.LruleReady:
    cmp r14d, -1
    je .LnoStroke
    movapd xmm1, xmm0
    andpd xmm1, [rip+.Labs]
    ucomisd xmm1, [rip+.LmaxArg]
    ja .Lfail
    jp .Lfail
    pxor xmm1, xmm1
    ucomisd xmm0, xmm1
    jbe .LnoStroke
    mulsd xmm0, [rip+.Lhalf]
    movsd [rbp+halfW], xmm0
    mulsd xmm0, xmm0
    ucomisd xmm0, xmm1
    jbe .LnoStroke
    movsd [rbp+radius2], xmm0
    jmp .LstrokeReady
.LnoStroke:
    mov r14d, -1
.LstrokeReady:
    mov [rbp+stroke], r14d
    xor eax, eax
.Llength:
    cmp eax, 8388608
    ja .Lfail
    cmp byte ptr [r15+rax], 0
    je .LlengthOK
    inc eax
    jmp .Llength
.LlengthOK:
    mov eax, [rbp+height]
    shl eax, subBits
    mov [rbp+minY], eax
    mov [rbp+minY+4], eax
    mov dword ptr [rbp+cmdBudget], 262144
    mov dword ptr [rbp+segBudget], 524288
    mov dword ptr [rbp+rowBudget], 8388608
    call .Lparse
    mov esi, [rbp+nEdges]
    test esi, esi
    jz .Ldone
    shl esi, 4                       /* 2 qwords per edge */
    xor edi, edi
    call realloc@PLT
    test rax, rax
    jz .Lfail
    mov [rbp+work], rax
    call .LindexRows
    /* All validation and allocation precedes any surface writes. */
    xor edi, edi
    call .Lraster
    mov edi, 1
    call .Lraster
.Ldone:
    mov ebx, 1
    jmp .Lcleanup
.Lfail:
    mov rsp, rbp                     /* abort also from recursive geometry */
    xor ebx, ebx
.Lcleanup:
    mov rdi, [rbp+work]
    call free@PLT
    mov rdi, [rbp+edges]
    call free@PLT
    mov rdi, [rbp+buckets]
    call free@PLT
    mov eax, ebx
    add rsp, frameSize
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.size aed_svg_path,.-aed_svg_path

#include "parse.inc"
#include "geometry.inc"
#include "arc.inc"
#include "raster.inc"
.section .note.GNU-stack,"",@progbits
