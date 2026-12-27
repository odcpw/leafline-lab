/* TrueType outlines for SVG text. Private routines use r15 for this one
 * draw's context. No persistent face, glyph, path or rasterizer state. */
.intel_syntax noprefix

.equ MAX_RUN,      4096
.equ MAX_POINTS,   4096
.equ MAX_EDGES,    8192
.equ MAX_SIDE,     32768
.equ MAX_FILE,     16777216

.equ SURFACE,        0
.equ TEXT,           8
.equ ORIGIN,        16
.equ BASE,          24
.equ SCALE,         32                  /* em size, then pixels per unit */
.equ COLOR,         40
.equ ANCHOR,        44
.equ WEIGHT,        48
.equ RUN_LEN,       52
.equ FONT,          56
.equ FILE_LEN,      64
.equ LOCA,          72
.equ LONG_LOCA,     80
.equ NUM_GLYPHS,    84
.equ GLYF,          88
.equ GLYF_LEN,      96
.equ NUM_METRICS,  100
.equ HMTX,         104
.equ CMAP,         112
.equ MAP_COUNT,    120
.equ MAP_SIZE,     124
.equ KERN,         128
.equ KERN_COUNT,   136
.equ COMPONENTS,   140
.equ NEXT_PT,      144
.equ NEDGES,       152
.equ FIRST_Y,      156
.equ LAST_Y,       160
.equ FIRST_X,      164
.equ LAST_X,       168
.equ LINES_LEFT,   172
.equ WORK_LEFT,    176
.equ GLYPH_RUN,    192                  /* (glyph id, pen position) */
.equ POINTS,       GLYPH_RUN + MAX_RUN*8  /* (double x,y; flags with end bit) */
.equ EDGES,        POINTS + MAX_POINTS*32 /* (int first,last; double x,dx; sign) */
.equ CROSSINGS,    EDGES + MAX_EDGES*32   /* packed x and winding direction */
.equ DIFF,         CROSSINGS + MAX_EDGES*8
.equ CTX_SIZE,     DIFF + (MAX_SIDE+2)*4

.section .rodata
.balign 16
.Lhalf:    .double 0.5, 0.5
.Lone:     .double 1.0, 1.0
.LnegY:    .quad 0, 0x8000000000000000
.Labs:     .quad 0x7fffffffffffffff, 0x7fffffffffffffff
.LxyLim:   .double 16777216.0
.LpxLim:   .double 16384.0

.text
/* (surface, utf8, x, baseline, px, rgb, anchor, weight) */
.globl aed_font_draw
.type aed_font_draw,@function
aed_font_draw:
    test rdi, rdi
    jz .Lzero
    test rsi, rsi
    jz .Lzero
    cmp ecx, 2
    ja .Lzero
    cmp dword ptr [rdi+12], 0           /* premultiplied ARGB32 */
    jne .Lzero
    cmp qword ptr [rdi+16], 0
    je .Lzero
    mov eax, [rdi]
    dec eax
    cmp eax, MAX_SIDE-1
    ja .Lzero
    lea eax, [rax*4+4]
    cmp [rdi+8], eax
    jl .Lzero
    mov eax, [rdi+4]
    dec eax
    cmp eax, MAX_SIDE-1
    ja .Lzero
    pxor xmm3, xmm3
    ucomisd xmm2, xmm3
    jbe .Lzero
    ucomisd xmm2, [rip+.LpxLim]
    ja .Lzero
    movapd xmm3, xmm0
    unpcklpd xmm3, xmm1
    andpd xmm3, [rip+.Labs]
    movsd xmm4, [rip+.LxyLim]
    unpcklpd xmm4, xmm4
    cmplepd xmm3, xmm4
    movmskpd eax, xmm3
    cmp eax, 3
    jne .Lzero
    cmp byte ptr [rsi], 0
    je .Lone_ret

    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 64
    mov [rsp+SURFACE], rdi
    mov [rsp+TEXT], rsi
    movsd [rsp+ORIGIN], xmm0
    movsd [rsp+BASE], xmm1
    movsd [rsp+SCALE], xmm2
    or edx, 0xff000000
    mov [rsp+COLOR], edx
    mov [rsp+ANCHOR], ecx
    mov [rsp+WEIGHT], r8d
    mov dword ptr [rsp+RUN_LEN], 0
    mov edi, CTX_SIZE
    call malloc@PLT
    mov r15, rax
    xor ebx, ebx
    test rax, rax
    jz .Ldone
    mov rdi, rax
    mov rsi, rsp
    mov ecx, 7
    rep movsq
    mov qword ptr [r15+FONT], 0
    call .Lload
    test eax, eax
    jz .Lrelease
    call .Lparse
    test eax, eax
    jz .Lrelease
    call .Llayout
    test eax, eax
    jz .Lrelease
    mov dword ptr [r15+LINES_LEFT], 1048576
    mov qword ptr [r15+WORK_LEFT], 134217728
    xor r12d, r12d
.Ldraw_next:
    mov edi, [r15+GLYPH_RUN+r12*8]
    mov dword ptr [r15+COMPONENTS], 256
    lea r13, [r15+POINTS]
    mov [r15+NEXT_PT], r13
    mov esi, 12
    call .Lglyph
    test eax, eax
    jz .Lrelease
    cmp [r15+NEXT_PT], r13
    je .Ldraw_step
    cvtsi2sd xmm0, dword ptr [r15+GLYPH_RUN+r12*8+4]
    mulsd xmm0, [r15+SCALE]
    addsd xmm0, [r15+ORIGIN]
    movhpd xmm0, [r15+BASE]
    call .Lrender
    test eax, eax
    jz .Lrelease
.Ldraw_step:
    inc r12d
    cmp r12d, [r15+RUN_LEN]
    jb .Ldraw_next
    mov ebx, 1
.Lrelease:
    mov rdi, [r15+FONT]
    call free@PLT
    mov rdi, r15
    call free@PLT
.Ldone:
    mov eax, ebx
    add rsp, 64
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size aed_font_draw,.-aed_font_draw

.Lzero:
    xor eax, eax
    ret
.Lone_ret:
    mov eax, 1
    ret

/* Big-endian unaligned field reads; caller checks the enclosing extent. */
.macro be16 reg, lo, addr:vararg
    movzx \reg, word ptr \addr
    rol \lo, 8
.endm
.macro be32 reg, addr:vararg
    mov \reg, dword ptr \addr
    bswap \reg
.endm

#include "face.inc"
#include "glyph.inc"
#include "raster.inc"

.section .note.GNU-stack,"",@progbits
