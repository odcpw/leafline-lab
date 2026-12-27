/* VP8 key-frame reconstruction. Private macroblock ABI: deps/abi/vp8.md.
 * All references are to unfiltered reconstructed pixels. No border allocation
 * is required. The caller visits macroblocks in raster order. */
.intel_syntax noprefix
.text

/* Stack frame of aed_vp8_recon. First 64 bytes hold expanded Y2 DCs. */
.equ MBX,   64
.equ MBY,   68
.equ EDGE,  72                      /* missing left = 1, missing top = 2 */
.equ PLANE, 76
.equ KIND,  80                      /* 0: Y with Y2, 1: B, 2: chroma */
.equ RIGHT, 84                      /* four top-right pixels of Y MB */
.equ MASK,  88                      /* blocks per row - 1 */
.equ COUNT, 92
.equ SIDE,  96                      /* 16 or 8 */

.globl aed_vp8_recon
.type aed_vp8_recon,@function
aed_vp8_recon:
    /* Frame*, mbx, mby, mode bytes, dequantized s16[25][16]. */
    mov eax, [rdi+32]
    dec eax
    cmp eax, 16382
    ja .Linvalid
    shr eax, 4
    cmp esi, eax
    ja .Linvalid
    mov eax, [rdi+36]
    dec eax
    cmp eax, 16382
    ja .Linvalid
    shr eax, 4
    cmp edx, eax
    ja .Linvalid
    cmp byte ptr [rcx+1], 3
    ja .Linvalid
    cmp byte ptr [rcx], 4
    ja .Linvalid
    jb .Lvalid
    mov eax, 17
.Lcheck_b:
    cmp byte ptr [rcx+rax], 9
    ja .Linvalid
    dec eax
    cmp eax, 2
    jae .Lcheck_b
.Lvalid:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 104
    mov r12, rdi                    /* frame */
    mov r13, rcx                    /* modes */
    mov r14, r8                     /* current residual block */
    mov [rsp+MBX], esi
    mov [rsp+MBY], edx
    xor eax, eax
    test edx, edx
    sete al
    cmp esi, 1
    adc eax, eax
    mov [rsp+EDGE], eax
    mov dword ptr [rsp+PLANE], 0
    cmp byte ptr [r13], 4
    je .Lplane
    lea rdi, [r14+24*32]
    mov rsi, rsp
    call .Lwalsh
.Lplane:
    mov eax, [rsp+PLANE]
    mov r15, [r12+rax*8]            /* current output block */
    test eax, eax
    jnz .Lchroma
    mov ebx, [r12+40]               /* stride */
    mov r8d, 16
    movzx edx, byte ptr [r13]
    mov dword ptr [rsp+MASK], 3
    mov dword ptr [rsp+COUNT], 16
    mov dword ptr [rsp+KIND], 0
    jmp .Lbase
.Lchroma:
    mov ebx, [r12+44]
    mov r8d, 8
    movzx edx, byte ptr [r13+1]
    mov dword ptr [rsp+MASK], 1
    mov dword ptr [rsp+COUNT], 4
    mov dword ptr [rsp+KIND], 2
.Lbase:
    mov [rsp+SIDE], r8
    mov eax, [rsp+MBY]
    imul eax, r8d
    imul rax, rbx
    add r15, rax
    mov eax, [rsp+MBX]
    imul eax, r8d
    add r15, rax
    xor ebp, ebp                    /* raster index within this plane */
    mov ecx, [rsp+EDGE]
    cmp edx, 4
    je .Lsetup_b
    mov rdi, r15
    mov rsi, rbx
    call .Lpredict
    jmp .Lblock
.Lsetup_b:
    mov dword ptr [rsp+KIND], 1
    /* Rightmost blocks of all four rows borrow E..H from the same
     * macroblock above-right, or repeat the last sample at frame edge. */
    mov edx, 0x7f7f7f7f
    test ecx, 2
    jnz .Lgot_right
    mov rdi, r15
    sub rdi, rbx
    add eax, 16
    cmp eax, [r12+32]
    jb .Lhas_right
    movzx edx, byte ptr [rdi+15]
    imul edx, edx, 0x01010101
    jmp .Lgot_right
.Lhas_right:
    mov edx, [rdi+16]
.Lgot_right:
    mov [rsp+RIGHT], edx
.Lblock:
    cmp dword ptr [rsp+KIND], 1
    jb .Lexpanded_dc
    ja .Lown_dc
    /* B prediction must see the immediately preceding IDCT results. */
    mov rdi, r15
    mov rsi, rbx
    movzx edx, byte ptr [r13+rbp+2]
    mov ecx, [rsp+EDGE]
    test ebp, 3
    jz .Lcheck_top
    and ecx, -2
.Lcheck_top:
    cmp ebp, 4
    jb .Lcheck_angle
    and ecx, -3
.Lcheck_angle:
    cmp edx, 2
    jb .Ldc_tm4
    mov eax, ebp
    and eax, 3
    cmp eax, 3
    jne .Ldo_angle
    or ecx, 4
.Ldo_angle:
    mov r8d, [rsp+RIGHT]
    call .Langle
    jmp .Lown_dc
.Ldc_tm4:
    /* B mode 1 means TM, not vertical. */
    lea edx, [rdx+rdx*2]
    mov r8d, 4
    call .Lpredict
.Lown_dc:
    movsx ecx, word ptr [r14]
    jmp .Ltransform
.Lexpanded_dc:
    mov ecx, [rsp+rbp*4]
.Ltransform:
    mov rdi, r15
    mov rsi, rbx
    mov rdx, r14
    call .Ladd_residual
    add r14, 32
    add r15, 4
    inc ebp
    cmp ebp, [rsp+COUNT]
    je .Ldone_plane
    test [rsp+MASK], ebp
    jnz .Lblock
    sub r15, [rsp+SIDE]
    lea r15, [r15+rbx*4]
    jmp .Lblock
.Ldone_plane:
    inc dword ptr [rsp+PLANE]
    cmp dword ptr [rsp+PLANE], 3
    jb .Lplane
    add rsp, 104
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
.Linvalid:
    ret
.size aed_vp8_recon,.-aed_vp8_recon

/* DC/V/H/TM on a square of side r8d. rdi = dst, rsi = stride,
 * edx = mode (0..3), ecx = edge flags. Also handles B_DC and B_TM. */
.type .Lpredict,@function
.Lpredict:
    pxor xmm6, xmm6
    mov r10d, r8d
    mov r9, rdi
    sub r9, rsi
    test cl, 2
    jnz .Lno_top
    cmp r8d, 16
    je .Lread16
    cmp r8d, 8
    je .Lread8
    movd xmm0, [r9]
    jmp .Lcorner
.Lread8:
    movq xmm0, [r9]
    jmp .Lcorner
.Lread16:
    movdqu xmm0, [r9]
.Lcorner:
    mov eax, 129
    test cl, 1
    jnz .Ltop_ready
    movzx eax, byte ptr [r9-1]
    jmp .Ltop_ready
.Lno_top:
    mov eax, 0x7f7f7f7f
    movd xmm0, eax
    pshufd xmm0, xmm0, 0
    mov eax, 127
.Ltop_ready:
    test edx, edx
    jz .Ldc
    cmp edx, 3
    jne .Lrow
    /* TM = clip(top - corner + left). Widen before subtracting. */
    imul eax, eax, 65537
    movd xmm2, eax
    pshufd xmm2, xmm2, 0
    movdqa xmm1, xmm0
    punpcklbw xmm0, xmm6
    punpckhbw xmm1, xmm6
    psubw xmm0, xmm2
    psubw xmm1, xmm2
    jmp .Lrow
.Ldc:
    /* Large blocks average only existing edges (128 if neither).
     * B_DC always averages eight, including virtual boundary pixels. */
    xor eax, eax
    xor r11d, r11d                  /* sample count */
    test cl, 2
    jnz .Ldc_no_top
    psadbw xmm0, xmm6
    movdqa xmm1, xmm0
    psrldq xmm1, 8
    paddd xmm0, xmm1
    movd eax, xmm0
    mov r11d, r8d
    jmp .Ldc_left
.Ldc_no_top:
    cmp r8d, 4
    jne .Ldc_left
    mov eax, 4*127
    mov r11d, 4
.Ldc_left:
    test cl, 1
    jnz .Ldc_no_left
    add r11d, r8d
    mov r9, rdi
    mov ecx, r8d
.Lsum_left:
    movzx edx, byte ptr [r9-1]
    add eax, edx
    add r9, rsi
    dec ecx
    jnz .Lsum_left
    jmp .Lmean
.Ldc_no_left:
    cmp r8d, 4
    jne .Ldc_any
    add eax, 4*129
    add r11d, 4
.Ldc_any:
    test r11d, r11d
    jnz .Lmean
    mov eax, 128
    jmp .Lgot_dc
.Lmean:
    bsf ecx, r11d
    shr r11d, 1
    add eax, r11d
    shr eax, cl
.Lgot_dc:
    xor edx, edx
    imul eax, eax, 0x01010101
    movd xmm0, eax
    pshufd xmm0, xmm0, 0
.Lrow:
    movdqa xmm4, xmm0
    cmp edx, 2
    jb .Lstore_row
    mov eax, 129
    test cl, 1
    jnz .Lhave_left
    movzx eax, byte ptr [rdi-1]
.Lhave_left:
    cmp edx, 2
    je .Lhorizontal
    imul eax, eax, 65537
    movd xmm2, eax
    pshufd xmm2, xmm2, 0
    paddw xmm4, xmm2
    paddw xmm2, xmm1
    packuswb xmm4, xmm2
    jmp .Lstore_row
.Lhorizontal:
    imul eax, eax, 0x01010101
    movd xmm4, eax
    pshufd xmm4, xmm4, 0
.Lstore_row:
    cmp r8d, 16
    je .Lwrite16
    cmp r8d, 8
    je .Lwrite8
    movd [rdi], xmm4
    jmp .Lnext_row
.Lwrite8:
    movq [rdi], xmm4
    jmp .Lnext_row
.Lwrite16:
    movdqu [rdi], xmm4
.Lnext_row:
    add rdi, rsi
    dec r10d
    jnz .Lrow
    ret
.size .Lpredict,.-.Lpredict

/* Directional 4x4 prediction. Assemble this edge sequence in the red zone:
 *   L L K J I X A B C D E F G H H H
 * with X the corner, I..L the left column, A..H the top row. */
.type .Langle,@function
.Langle:
    mov eax, 0x81818181
    test cl, 1
    jnz .Lleft4
    movzx eax, byte ptr [rdi-1]
    shl eax, 8
    mov al, [rdi+rsi-1]
    shl eax, 8
    mov al, [rdi+rsi*2-1]
    shl eax, 8
    lea r9, [rdi+rsi*2]
    mov al, [r9+rsi-1]
.Lleft4:
    mov [rsp-24], al
    mov [rsp-23], eax
    test cl, 2
    jnz .Ltop4_virtual
    mov r9, rdi
    sub r9, rsi
    mov al, 129
    test cl, 1
    jnz .Lcorner4
    mov al, [r9-1]
.Lcorner4:
    mov [rsp-19], al
    mov eax, [r9]
    mov [rsp-18], eax
    test cl, 4
    jnz .Lright4
    mov r8d, [r9+4]
.Lright4:
    mov [rsp-14], r8d
    shr r8d, 24
    imul eax, r8d, 257
    mov [rsp-10], ax
    jmp .Lavg4
.Ltop4_virtual:
    movabs rax, 0x7f7f7f7f7f7f7f7f
    mov [rsp-19], rax
    mov [rsp-16], rax
.Lavg4:
    movdqa xmm0, [rsp-24]
    movdqa xmm1, xmm0
    movdqa xmm2, xmm0
    pslldq xmm1, 1
    psrldq xmm2, 1
    /* avg2(y,z) and avg3(x,y,z) = avg2(floor((x+z)/2),y).
     * pavgb rounds up; subtract the parity bit for floor. */
    movdqa xmm3, xmm0
    pavgb xmm3, xmm2
    movdqa xmm4, xmm1
    pxor xmm4, xmm2
    pand xmm4, [rip+.Lones]
    pavgb xmm1, xmm2
    psubb xmm1, xmm4
    pavgb xmm1, xmm0
    movdqa [rsp-40], xmm1
    movdqa [rsp-24], xmm3
    lea r9, [rip+.Ldirections]
    sub edx, 2
    shl edx, 4
    add r9, rdx
    mov ecx, 4
.Lgather4:
    .irp i,0,1,2,3
        movzx eax, byte ptr [r9+\i]
        movzx eax, byte ptr [rsp+rax-40]
        mov [rdi+\i], al
    .endr
    add rdi, rsi
    add r9, 4
    dec ecx
    jnz .Lgather4
    ret
.size .Langle,.-.Langle

/* Transform four columns in parallel, then transpose and repeat. */
.macro transpose
    movdqa xmm4, xmm0
    punpckldq xmm0, xmm1
    punpckhdq xmm4, xmm1
    movdqa xmm5, xmm2
    punpckldq xmm2, xmm3
    punpckhdq xmm5, xmm3
    movdqa xmm1, xmm0
    punpcklqdq xmm0, xmm2
    punpckhqdq xmm1, xmm2
    movdqa xmm2, xmm4
    movdqa xmm3, xmm4
    punpcklqdq xmm2, xmm5
    punpckhqdq xmm3, xmm5
.endm
.macro load_coeff ptr
    .irp i,0,1,2,3
        movq xmm\i, [\ptr+\i*8]
        punpcklwd xmm\i, xmm\i
        psrad xmm\i, 16
    .endr
.endm
.macro walsh_step
    movdqa xmm4, xmm0
    movdqa xmm5, xmm1
    paddd xmm0, xmm3                /* a */
    psubd xmm4, xmm3                /* d */
    paddd xmm1, xmm2                /* b */
    psubd xmm5, xmm2                /* c */
    movdqa xmm2, xmm0
    movdqa xmm3, xmm4
    paddd xmm0, xmm1                /* a+b */
    psubd xmm2, xmm1                /* a-b */
    movdqa xmm1, xmm4
    paddd xmm1, xmm5                /* d+c */
    psubd xmm3, xmm5                /* d-c */
.endm
.type .Lwalsh,@function
.Lwalsh:
    load_coeff rdi
    walsh_step
    transpose
    walsh_step
    transpose
    movdqa xmm4, [rip+.Lthree]
    .irp i,0,1,2,3
        paddd xmm\i, xmm4
        psrad xmm\i, 3
        movdqa [rsi+\i*16], xmm\i
    .endr
    ret
.size .Lwalsh,.-.Lwalsh

/* Exact floor(x*C/65536), including negative x and intermediates wider
 * than 16 bits: x = signed_hi*65536 + unsigned_lo. pmaddwd multiplies
 * signed_hi by the signed constant (35468 represented as -30068 with
 * its missing 65536*hi added back); pmulhuw supplies the fractional term. */
.macro products x,cos,sin
    movdqa \cos, \x
    pmulhuw \cos, xmm11
    movdqa xmm4, \x
    pmaddwd xmm4, xmm12
    paddd \cos, xmm4
    movdqa \sin, \x
    pmulhuw \sin, xmm13
    movdqa xmm4, \x
    pmaddwd xmm4, xmm14
    paddd \sin, xmm4
    movdqa xmm4, \x
    pand xmm4, xmm15
    paddd \sin, xmm4
.endm
.macro idct_step
    products xmm1,xmm5,xmm6
    products xmm3,xmm7,xmm8
    paddd xmm5, xmm1
    paddd xmm5, xmm8               /* d = cos(1) + sin(3) */
    psubd xmm6, xmm3
    psubd xmm6, xmm7               /* c = sin(1) - cos(3) */
    movdqa xmm1, xmm0
    paddd xmm0, xmm2               /* a */
    psubd xmm1, xmm2               /* b */
    movdqa xmm3, xmm0
    movdqa xmm2, xmm1
    paddd xmm0, xmm5
    paddd xmm1, xmm6
    psubd xmm2, xmm6
    psubd xmm3, xmm5
.endm

/* Add 4x4 inverse transform of rdx, using ecx for its DC. */
.type .Ladd_residual,@function
.Ladd_residual:
    movdqu xmm0, [rdx]
    movdqu xmm1, [rdx+16]
    psrldq xmm0, 2
    por xmm0, xmm1
    pxor xmm9, xmm9
    pcmpeqb xmm0, xmm9
    pmovmskb eax, xmm0
    cmp eax, 65535
    jne .Lfull
    add ecx, 4
    sar ecx, 3
    jz .Lskip
    movd xmm0, ecx
    pshuflw xmm0, xmm0, 0
    movdqa xmm1, xmm0
    movdqa xmm2, xmm0
    movdqa xmm3, xmm0
    jmp .Lplus
.Lfull:
    load_coeff rdx
    movd xmm4, ecx
    movss xmm0, xmm4
    movdqa xmm11, [rip+.Lcos_lo]
    movdqa xmm12, [rip+.Lcos_hi]
    movdqa xmm13, [rip+.Lsin_lo]
    movdqa xmm14, [rip+.Lsin_hi]
    movdqa xmm15, [rip+.Lhigh]
    idct_step
    transpose
    idct_step
    transpose
    movdqa xmm4, [rip+.Lfour]
    .irp i,0,1,2,3
        paddd xmm\i, xmm4
        psrad xmm\i, 3
        packssdw xmm\i, xmm\i
    .endr
.Lplus:
    .irp i,0,1,2,3
        movd xmm4, [rdi]
        punpcklbw xmm4, xmm9
        paddsw xmm4, xmm\i
        packuswb xmm4, xmm4
        movd [rdi], xmm4
        add rdi, rsi
    .endr
.Lskip:
    ret
.size .Ladd_residual,.-.Ladd_residual

.section .rodata
.p2align 4
/* Entries 0..15: avg3 centered at index i; 16..31: avg2 of i-16
 * and i-15 in the edge sequence above. VP8's VL includes two special
 * three-tap samples in the bottom half of its last column. */
.Ldirections:
    .byte  6, 7, 8, 9,   6, 7, 8, 9,   6, 7, 8, 9,   6, 7, 8, 9  /* VE */
    .byte  4, 4, 4, 4,   3, 3, 3, 3,   2, 2, 2, 2,   1, 1, 1, 1  /* HE */
    .byte  7, 8, 9,10,   8, 9,10,11,   9,10,11,12,  10,11,12,13  /* LD */
    .byte  5, 6, 7, 8,   4, 5, 6, 7,   3, 4, 5, 6,   2, 3, 4, 5  /* RD */
    .byte 21,22,23,24,   5, 6, 7, 8,   4,21,22,23,   3, 5, 6, 7  /* VR */
    .byte 22,23,24,25,   7, 8, 9,10,  23,24,25,11,   8, 9,10,12  /* VL */
    .byte 20, 5, 6, 7,  19, 4,20, 5,  18, 3,19, 4,  17, 2,18, 3  /* HD */
    .byte 19, 3,18, 2,  18, 2,17, 1,  17, 1,16,16,  16,16,16,16  /* HU */
.Lones:   .fill 16,1,1
.Lthree:  .fill 4,4,3
.Lfour:   .fill 4,4,4
.Lcos_lo: .fill 4,4,20091
.Lcos_hi: .fill 4,4,20091<<16
.Lsin_lo: .fill 4,4,35468
.Lsin_hi: .fill 4,4,35468<<16
.Lhigh:   .fill 4,4,0xffff0000
.section .note.GNU-stack,"",@progbits
