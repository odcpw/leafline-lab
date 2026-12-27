/* VP8 key frames: in-loop filtering (RFC 6386, section 15) and display.
 * Input and output buffers belong to the caller. Frame layout: abi/vp8.md.
 * All vector paths are baseline SSE2. */
.intel_syntax noprefix

.equ F_Y,       0
.equ F_U,       8
.equ F_V,      16
.equ F_MAP,    24
.equ F_WIDTH,  32
.equ F_HEIGHT, 36
.equ F_YS,     40
.equ F_UVS,    44
.equ F_SIMPLE, 48
.equ F_SHARP,  52

/* Aligned locals, shared by the internal routines. */
.equ T_LIMIT,   0
.equ T_HEV,    16
.equ T_BLOCK,  32
.equ T_DST,    48
.equ T_STEP,   56
.equ T_START,  64

.section .rodata
.balign 16
.Lsign:    .fill 16,1,128
.Leven:    .fill 16,1,254
.Lplus3:   .fill 16,1,3
.Lplus4:   .fill 16,1,4
.Lone:     .fill 8,2,1
.Lround6:  .fill 8,2,63
.Ltap0:    .fill 8,2,27
.Ltap1:    .fill 8,2,18
.Ltap2:    .fill 8,2,9
.LroundUV: .fill 8,2,8
.Ly:       .fill 8,2,19077
.Lrv:      .fill 8,2,26149
.Lgu:      .fill 8,2,6419
.Lgv:      .fill 8,2,13320
.Lbu:      .fill 8,2,33050
.LoffR:    .fill 8,2,14234
.LoffG:    .fill 8,2,8708
.LoffB:    .fill 8,2,17685

.text
/* void aed_vp8_output(Frame *f, uint8_t *rgba, int stride) */
.globl aed_vp8_output
.type aed_vp8_output,@function
aed_vp8_output:
    test rdi, rdi
    jz .Linvalid
    test rsi, rsi
    jz .Linvalid
    mov eax, [rdi+F_WIDTH]
    dec eax
    cmp eax, 16382
    ja .Linvalid
    mov ecx, [rdi+F_HEIGHT]
    dec ecx
    cmp ecx, 16382
    ja .Linvalid
    movsxd rdx, edx
    mov rcx, rdx
    neg rcx
    cmovs rcx, rdx
    lea r8d, [rax*4+4]
    cmp rcx, r8
    jb .Linvalid
    or eax, 15
    inc eax
    cmp [rdi+F_YS], eax
    jne .Linvalid
    shr eax, 1
    cmp [rdi+F_UVS], eax
    jne .Linvalid
    cmp dword ptr [rdi+F_SHARP], 7
    ja .Linvalid
    cmp qword ptr [rdi+F_Y], 0
    je .Linvalid
    cmp qword ptr [rdi+F_U], 0
    je .Linvalid
    cmp qword ptr [rdi+F_V], 0
    je .Linvalid

    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 72
    mov rbp, rsp
    mov r15, rdi
    mov [rbp+T_DST], rsi
    mov [rbp+T_STEP], rdx
    pxor xmm15, xmm15
    movdqa xmm14, [rip+.Lsign]
    mov r12, [r15+F_MAP]
    test r12, r12
    jz .Ldisplay

    /* Visit MBs in raster order; edges depend on already filtered samples. */
    xor r14d, r14d
.Lmb_row:
    xor r13d, r13d
.Lmb:
    movzx eax, byte ptr [r12]
    test eax, eax
    jz .Lnext_mb
    mov ecx, [r15+F_SHARP]
    mov edx, eax
    test ecx, ecx
    jz .Llimit_ready
    shr edx, 1
    cmp ecx, 4
    jbe .Lsharp_cap
    shr edx, 1
.Lsharp_cap:
    mov esi, 9
    sub esi, ecx
    cmp edx, esi
    cmova edx, esi
    mov esi, 1
    test edx, edx
    cmovz edx, esi
.Llimit_ready:
    lea esi, [rdx+rax*2]
    xor ecx, ecx
    cmp eax, 15
    setae cl
    cmp eax, 40
    jb .Lhev_ready
    inc ecx
.Lhev_ready:
    imul edx, edx, 0x01010101
    imul esi, esi, 0x01010101
    imul ecx, ecx, 0x01010101
    movd xmm0, edx
    movd xmm1, esi
    movd xmm2, ecx
    pshufd xmm0, xmm0, 0
    pshufd xmm1, xmm1, 0
    pshufd xmm2, xmm2, 0
    movdqa [rbp+T_LIMIT], xmm0
    movdqa [rbp+T_BLOCK], xmm1
    movdqa [rbp+T_HEV], xmm2

    mov rdi, [r15+F_Y]
    mov edx, [r15+F_YS]
    mov ebx, 16
    call .Lplane
    cmp dword ptr [r15+F_SIMPLE], 0
    jne .Lnext_mb
    mov rdi, [r15+F_U]
    mov edx, [r15+F_UVS]
    mov ebx, 8
    call .Lplane
    mov rdi, [r15+F_V]
    mov edx, [r15+F_UVS]
    call .Lplane
.Lnext_mb:
    add r12, 2
    inc r13d
    mov eax, r13d
    shl eax, 4
    cmp eax, [r15+F_WIDTH]
    jb .Lmb
    inc r14d
    mov eax, r14d
    shl eax, 4
    cmp eax, [r15+F_HEIGHT]
    jb .Lmb_row
    jmp .Ldisplay

/* Filter one MB in one plane. rdi=base, edx=pitch, ebx=side (8 or 16).
 * rdx is step through the edge, rsi is step along it. Do vertical edges
 * from left to right, followed by horizontal edges from top to bottom. */
.Lplane:
    sub rsp, 8
    mov eax, r14d
    imul eax, edx
    add eax, r13d
    imul eax, ebx
    add rdi, rax
    mov [rbp+T_START], rdi
    mov esi, edx
    mov edx, 1
    test r13d, r13d
    jz .Linner
.Louter:
    movdqa xmm13, [rbp+T_BLOCK]
    paddb xmm13, [rip+.Lplus4]
    mov r8d, 1
    call .Ledge
.Linner:
    cmp byte ptr [r12+1], 0
    je .Ldirection_done
    movdqa xmm13, [rbp+T_BLOCK]
    xor r8d, r8d
    mov r9d, 4
.Lsubblock:
    lea rdi, [rdi+rdx*4]
    call .Ledge
    add r9d, 4
    cmp r9d, ebx
    jb .Lsubblock
.Ldirection_done:
    cmp edx, 1
    jne .Lplane_done
    mov edx, esi
    mov esi, 1
    mov rdi, [rbp+T_START]
    test r14d, r14d
    jnz .Louter
    jmp .Linner
.Lplane_done:
    add rsp, 8
    ret

/* Low bytes of xmm0..7: eight 8-byte rows <-> eight columns. */
.macro transpose8
    punpcklbw xmm0, xmm1
    punpcklbw xmm2, xmm3
    punpcklbw xmm4, xmm5
    punpcklbw xmm6, xmm7
    movdqa xmm1, xmm0
    punpcklwd xmm0, xmm2
    punpckhwd xmm1, xmm2
    movdqa xmm5, xmm4
    punpcklwd xmm4, xmm6
    punpckhwd xmm5, xmm6
    movdqa xmm2, xmm0
    punpckldq xmm0, xmm4
    punpckhdq xmm2, xmm4
    movdqa xmm4, xmm1
    movdqa xmm6, xmm1
    punpckldq xmm4, xmm5
    punpckhdq xmm6, xmm5
    movdqa xmm1, xmm0
    movdqa xmm3, xmm2
    movdqa xmm5, xmm4
    movdqa xmm7, xmm6
    psrldq xmm1, 8
    psrldq xmm3, 8
    psrldq xmm5, 8
    psrldq xmm7, 8
.endm

.macro absdiff out, a, b
    movdqa \out, \a
    movdqa xmm10, \b
    psubusb \out, \b
    psubusb xmm10, \a
    por \out, xmm10
.endm

.macro smooth6 p, q, weight
    movdqa xmm11, xmm10
    pmullw xmm11, [rip+\weight]
    paddw xmm11, [rip+.Lround6]
    psraw xmm11, 7
    packsswb xmm11, xmm11
    paddsb \p, xmm11
    psubsb \q, xmm11
.endm

/* Eight independent lanes per tile. Only vertical edges need a transpose.
 * rdi = q0, r8d = MB boundary, xmm13 = current edge threshold.
 * Preserve both input steps, pointer and all caller loop variables. */
.Ledge:
    mov r10, rdx
    cmp edx, 1
    cmove r10, rsi
    lea rax, [rdx*4]
    mov r11, rdi
    sub r11, rax
    xor ecx, ecx
.Ltile:
    movq xmm0, [r11]
    movq xmm1, [r11+r10]
    movq xmm2, [r11+r10*2]
    lea rax, [r11+r10*2]
    movq xmm3, [rax+r10]
    lea rax, [r11+r10*4]
    movq xmm4, [rax]
    movq xmm5, [rax+r10]
    movq xmm6, [rax+r10*2]
    lea rax, [rax+r10*2]
    movq xmm7, [rax+r10]
    cmp edx, 1
    jne .Lcheck
    transpose8
.Lcheck:
    /* xmm0..7 = p3 p2 p1 p0 | q0 q1 q2 q3.
     * 2*abs(p0-q0) + floor(abs(p1-q1)/2) <= threshold. Threshold
     * never exceeds 193, so saturating additions preserve the decision. */
    absdiff xmm8, xmm3, xmm4
    paddusb xmm8, xmm8
    absdiff xmm9, xmm2, xmm5
    pand xmm9, [rip+.Leven]
    psrlw xmm9, 1
    paddusb xmm8, xmm9
    psubusb xmm8, xmm13
    pxor xmm12, xmm12
    cmp dword ptr [r15+F_SIMPLE], 0
    jne .Lmask

    /* Normal filter: reject rough neighborhoods; mark flat edges for
     * the longer kernels. xmm12 = !HEV (always false in simple mode). */
    absdiff xmm11, xmm2, xmm3
    absdiff xmm9, xmm4, xmm5
    pmaxub xmm11, xmm9
    movdqa xmm12, xmm11
    psubusb xmm12, [rbp+T_HEV]
    pcmpeqb xmm12, xmm15
    absdiff xmm9, xmm0, xmm1
    pmaxub xmm11, xmm9
    absdiff xmm9, xmm1, xmm2
    pmaxub xmm11, xmm9
    absdiff xmm9, xmm5, xmm6
    pmaxub xmm11, xmm9
    absdiff xmm9, xmm6, xmm7
    pmaxub xmm11, xmm9
    psubusb xmm11, [rbp+T_LIMIT]
    por xmm8, xmm11
.Lmask:
    pcmpeqb xmm8, xmm15
    pmovmskb eax, xmm8
    test al, al
    jz .Ltile_done

    /* Signed filter amplitude 3*(q0-p0) plus the clipped outer
     * difference p1-q1 (omit this term only in the 4-pixel kernel). */
    movdqa xmm9, xmm4
    movdqa xmm10, xmm3
    punpcklbw xmm9, xmm15
    punpcklbw xmm10, xmm15
    psubw xmm9, xmm10
    movdqa xmm10, xmm9
    paddw xmm9, xmm9
    paddw xmm9, xmm10
    pxor xmm2, xmm14
    pxor xmm3, xmm14
    pxor xmm4, xmm14
    pxor xmm5, xmm14
    movdqa xmm10, xmm2
    psubsb xmm10, xmm5
    test r8d, r8d
    jnz .Lcombine
    movdqa xmm11, xmm12
    pandn xmm11, xmm10
    movdqa xmm10, xmm11
.Lcombine:
    punpcklbw xmm10, xmm10
    psraw xmm10, 8
    paddw xmm9, xmm10
    packsswb xmm9, xmm9
    pand xmm9, xmm8
    test r8d, r8d
    jz .Lnarrow
    cmp dword ptr [r15+F_SIMPLE], 0
    jne .Lnarrow

    /* Flat MB boundaries: 27/128, 18/128, 9/128 outwards from edge.
     * Remove those lanes from the narrow filter. */
    movdqa xmm10, xmm12
    pand xmm10, xmm9
    pandn xmm12, xmm9
    movdqa xmm9, xmm12
    pxor xmm12, xmm12
    punpcklbw xmm10, xmm10
    psraw xmm10, 8
    smooth6 xmm3, xmm4, .Ltap0
    smooth6 xmm2, xmm5, .Ltap1
    pxor xmm1, xmm14
    pxor xmm6, xmm14
    smooth6 xmm1, xmm6, .Ltap2
    pxor xmm1, xmm14
    pxor xmm6, xmm14
.Lnarrow:
    /* Narrow corrections: floor((a+3)/8) and floor((a+4)/8), with
     * signed byte saturation before shifting. Extend to p1,q1 only for
     * flat inner edges. Subtracting 128 lets us saturate as signed bytes. */
    movdqa xmm10, xmm9
    paddsb xmm9, [rip+.Lplus3]
    paddsb xmm10, [rip+.Lplus4]
    punpcklbw xmm9, xmm9
    punpcklbw xmm10, xmm10
    psraw xmm9, 11
    psraw xmm10, 11
    packsswb xmm9, xmm9
    paddsb xmm3, xmm9
    movdqa xmm11, xmm10
    packsswb xmm10, xmm10
    psubsb xmm4, xmm10
    paddw xmm11, [rip+.Lone]
    psraw xmm11, 1
    packsswb xmm11, xmm11
    pand xmm11, xmm12
    paddsb xmm2, xmm11
    psubsb xmm5, xmm11
    pxor xmm2, xmm14
    pxor xmm3, xmm14
    pxor xmm4, xmm14
    pxor xmm5, xmm14
    cmp edx, 1
    jne .Lstore
    transpose8
.Lstore:
    movq [r11], xmm0
    movq [r11+r10], xmm1
    movq [r11+r10*2], xmm2
    lea rax, [r11+r10*2]
    movq [rax+r10], xmm3
    lea rax, [r11+r10*4]
    movq [rax], xmm4
    movq [rax+r10], xmm5
    movq [rax+r10*2], xmm6
    lea rax, [rax+r10*2]
    movq [rax+r10], xmm7
.Ltile_done:
    lea r11, [r11+rsi*8]
    add ecx, 8
    cmp ecx, ebx
    jb .Ltile
    ret

/* Chroma interpolation. For a chroma square a b / c d, nearest a,
 * use (9a + 3b + 3c + d + 8) >> 4. Round only once. */
.macro sample1 plane, dst
    movzx eax, byte ptr [\plane+r9]
    movzx ecx, byte ptr [\plane+r10]
    lea eax, [rax+rax*2]
    add eax, ecx
    lea r11, [\plane+rdx]
    movzx ecx, byte ptr [r11+r9]
    movzx r11d, byte ptr [r11+r10]
    lea ecx, [rcx+rcx*2]
    add ecx, r11d
    lea eax, [rax+rax*2+8]
    add eax, ecx
    shr eax, 4
    movd \dst, eax
.endm

/* Eight pixels starting at odd x interpolate five consecutive samples.
 * Index (x-1)/2 is a multiple of four. Given at least five samples
 * remaining, padding to whole 8x8 blocks guarantees this 8-byte load. */
.macro sample8 plane, dst
    movq \dst, [\plane+r9]
    lea r11, [\plane+rdx]
    movq xmm3, [r11+r9]
    punpcklbw \dst, xmm15
    punpcklbw xmm3, xmm15
    paddw xmm3, \dst
    paddw \dst, \dst
    paddw \dst, xmm3
    movdqa xmm3, \dst
    psrldq xmm3, 2
    movdqa xmm4, \dst
    paddw xmm4, xmm3
    paddw xmm4, [rip+.LroundUV]
    paddw \dst, \dst
    paddw xmm3, xmm3
    paddw \dst, xmm4
    paddw xmm3, xmm4
    punpcklwd \dst, xmm3
    psrlw \dst, 4
.endm

/* Limited-range BT.601, using WebP's fixed point convention: truncate
 * each product at six fractional bits; offsets include final rounding.
 * Input: xmm0=Y bytes, xmm1/2=U/V words. Result: RGBA in xmm0/xmm4. */
.macro colors
    punpcklbw xmm0, xmm15
    psllw xmm0, 8
    psllw xmm1, 8
    psllw xmm2, 8
    pmulhuw xmm0, [rip+.Ly]
    movdqa xmm3, xmm1
    movdqa xmm4, xmm2
    pmulhuw xmm3, [rip+.Lbu]
    pmulhuw xmm4, [rip+.Lrv]
    pmulhuw xmm1, [rip+.Lgu]
    pmulhuw xmm2, [rip+.Lgv]
    psubw xmm3, [rip+.LoffB]
    psubw xmm4, [rip+.LoffR]
    paddsw xmm3, xmm0
    paddw xmm4, xmm0
    psubw xmm0, xmm1
    psubw xmm0, xmm2
    paddw xmm0, [rip+.LoffG]
    psraw xmm4, 6
    psraw xmm0, 6
    psraw xmm3, 6
    packuswb xmm4, xmm4
    packuswb xmm0, xmm0
    packuswb xmm3, xmm3
    punpcklbw xmm4, xmm0
    punpcklbw xmm3, xmm14
    movdqa xmm0, xmm4
    punpcklwd xmm0, xmm3
    punpckhwd xmm4, xmm3
.endm

.Ldisplay:
    pcmpeqb xmm14, xmm14
    mov rbx, [rbp+T_DST]
    mov r12, [r15+F_Y]
    mov r13d, [r15+F_WIDTH]
    xor r14d, r14d
.Lrow:
    mov edx, [r15+F_UVS]
    mov eax, r14d
    shr eax, 1
    imul eax, edx
    mov rsi, [r15+F_U]
    mov rdi, [r15+F_V]
    add rsi, rax
    add rdi, rax
    /* Neighbor row is previous on even lines, next on odd lines; repeat
     * the actual last sample, never look into reconstruction padding. */
    test r14d, 1
    jnz .Lodd_row
    neg rdx
    test r14d, r14d
    jnz .Lrow_ready
    jmp .Lrepeat_row
.Lodd_row:
    lea eax, [r14+1]
    cmp eax, [r15+F_HEIGHT]
    jb .Lrow_ready
.Lrepeat_row:
    xor edx, edx
.Lrow_ready:
    xor r8d, r8d
    xor r9d, r9d
    xor r10d, r10d
    jmp .Lone_pixel
.Ltail:
    cmp r8d, r13d
    jae .Lrow_done
    mov r9d, r8d
    shr r9d, 1
    lea r10d, [r9-1]
    test r8d, 1
    jz .Lone_pixel
    lea r10d, [r9+1]
    lea eax, [r8+1]
    cmp eax, r13d
    cmovae r10d, r9d
.Lone_pixel:
    sample1 rsi, xmm1
    sample1 rdi, xmm2
    movzx eax, byte ptr [r12+r8]
    movd xmm0, eax
    colors
    movd [rbx+r8*4], xmm0
    inc r8d
.Lgroups:
    lea eax, [r8+8]
    cmp eax, r13d
    ja .Ltail
    mov r9d, r8d
    shr r9d, 1
    sample8 rsi, xmm1
    sample8 rdi, xmm2
    movq xmm0, [r12+r8]
    colors
    movdqu [rbx+r8*4], xmm0
    movdqu [rbx+r8*4+16], xmm4
    add r8d, 8
    jmp .Lgroups
.Lrow_done:
    add rbx, [rbp+T_STEP]
    mov eax, [r15+F_YS]
    add r12, rax
    inc r14d
    cmp r14d, [r15+F_HEIGHT]
    jb .Lrow
    add rsp, 72
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
.Linvalid:
    ret
.size aed_vp8_output, .-aed_vp8_output
.section .note.GNU-stack,"",@progbits
