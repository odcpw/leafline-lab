/* VP8 key frames: partitions, boolean decoder, key-frame macroblock
 * syntax and coefficient reconstruction (RFC 6386). The last two stages
 * use the private Frame and macroblock layouts in deps/abi/vp8.md. */
.intel_syntax noprefix

.section .rodata
#include "tables.inc"
.Lscan: .byte 0,1,4,8,5,2,3,6,9,12,13,10,7,11,14,15
.Lband: .byte 0,1,2,3,6,4,5,6,6,6,6,6,6,6,6,7
/* Base magnitude, extra bit count, then probabilities, 16 bytes/category. */
.balign 16
.Lcats:
    .byte 5,1,159
.balign 16
    .byte 7,2,165,145
.balign 16
    .byte 11,3,173,148,140
.balign 16
    .byte 19,4,176,155,140,135
.balign 16
    .byte 35,5,180,157,141,134,130
.balign 16
    .byte 67,11,254,254,243,230,196,177,153,140,133,130,129
.Lmode16: .byte 0,2,3,1
/* B-mode tree: pair of edges per probability; bit 7 marks a leaf. */
.LbTree: .byte 128,1, 129,2, 130,3, 4,6, 131,5, 133,134, 132,7, 135,8, 136,137
/* Top and left nonzero-context offsets for each Y, U, V, Y2 block. */
.Lnz:
    .byte 4,4, 5,4, 6,4, 7,4, 4,5, 5,5, 6,5, 7,5
    .byte 4,6, 5,6, 6,6, 7,6, 4,7, 5,7, 6,7, 7,7
    .byte 8,8, 9,8, 8,9, 9,9, 10,10, 11,10, 10,11, 11,11, 12,12

/* Private stack context. Frame first; all fields zero-initialized. */
.equ PY,         0
.equ PU,         8
.equ PV,        16
.equ FMAP,      24
.equ WIDTH,     32
.equ HEIGHT,    36
.equ YSTRIDE,   40
.equ UVSTRIDE,  44
.equ SIMPLE,    48
.equ SHARP,     52
.equ DST,       56
.equ STRIDE,    64
.equ COLS,      68
.equ ROWS,      72
.equ PARTMASK,  76
.equ SEGMAP,    80
.equ SEGABS,    84
.equ SEGPROB,   88
.equ SEGQ,      92
.equ SEGF,     108
.equ LEVEL,    124
.equ LFDELTA,  128
.equ BASEQ,    160
.equ DELTA,    164
.equ SKIPPROB, 184
.equ SEGMENT,  188
.equ DEQUANT,  192             /* DC/AC word pairs: Y, Y2, chroma; levels +12,+13 */
.equ HDR,      256
.equ PART,     288
.equ PROBS,    544
.equ LEFT,    1600
.equ MODE,    1616
.equ SKIPMB,  1634
.equ NONZERO, 1635
.equ TOP,     1640
.equ COEFF,   1648
.equ SIZE,    2448

.equ BPTR,    0
.equ BEND,    8
.equ RANGE,  16
.equ VALUE,  20
.equ BITS,   24
.equ ERROR,  28

.text
/* init(BoolReader*, begin, end). An empty coefficient partition may be
 * unused; a read is an error. Input spans are checked at partition split. */
.type .Linit,@function
.Linit:
    mov [rdi+BEND], rdx
    mov dword ptr [rdi+RANGE], 255
    cmp rsi, rdx
    je .Lempty
    movzx eax, byte ptr [rsi]
    shl eax, 8
    mov [rdi+VALUE], eax
    inc rsi
    mov [rdi+BPTR], rsi
    ret
.Lempty:
    mov [rdi+BPTR], rsi
    mov dword ptr [rdi+ERROR], 1
    ret

/* bit(rdi=reader, esi=probability of 0) -> eax, ZF. Locally preserves rdi,
 * r9,r10,r11. VALUE is in units of 1/256, shifted together with RANGE.
 * Count spare low bits, fetching bytes only as the code needs them. */
.p2align 4
.Lhalf:
    mov esi, 128
.Lbit:
    mov edx, [rdi+RANGE]
    lea eax, [rdx-1]
    imul eax, esi
    shr eax, 8
    inc eax
    mov r8d, [rdi+VALUE]
    mov esi, eax
    shl esi, 8
    cmp r8d, esi
    jb .Lzero
    sub r8d, esi
    sub edx, eax
    mov eax, 1
    jmp .Lnorm
.Lzero:
    mov edx, eax
    xor eax, eax
.Lnorm:
    cmp edx, 128
    jae .Lsaved
    bsr ecx, edx
    xor ecx, 7
    shl edx, cl
    shl r8d, cl
    mov esi, [rdi+BITS]
    sub esi, ecx
    jns .LsaveBits
    mov ecx, esi
    neg ecx                               /* bits to take from next byte */
    mov rsi, [rdi+BPTR]
    cmp rsi, [rdi+BEND]
    jae .Lunderrun
    inc qword ptr [rdi+BPTR]
    movzx esi, byte ptr [rsi]
    shl esi, cl
    or r8d, esi
    mov esi, 8
    sub esi, ecx
.LsaveBits:
    mov [rdi+BITS], esi
.Lsaved:
    mov [rdi+RANGE], edx
    mov [rdi+VALUE], r8d
    test eax, eax
    ret
.Lunderrun:
    mov dword ptr [rdi+ERROR], 1
    xor esi, esi
    jmp .LsaveBits

/* n equiprobable bits, most significant first. */
.Lliteral:
    sub rsp, 8
    mov r10d, esi
    xor r9d, r9d
.LliteralLoop:
    call .Lhalf
    lea r9d, [rax+r9*2]
    dec r10d
    jnz .LliteralLoop
    mov eax, r9d
    add rsp, 8
    ret
/* Optional signed literal: presence, magnitude, sign. */
.Ldelta:
    push rsi
    call .Lhalf
    jz .LdeltaEnd
    mov esi, [rsp]
    call .Lliteral
    call .Lhalf
    mov eax, r9d
    jz .LdeltaEnd
    neg eax
.LdeltaEnd:
    pop rsi
    ret

/* Build a per-segment dequantization table. ecx = segment quantizer. */
.macro dq index, dstoff, ac=0, cap=127, scale=1
    mov eax, ecx
.if \index >= 0
    add eax, [rbp+DELTA+4*\index]
.endif
    xor edx, edx
    test eax, eax
    cmovs eax, edx
    mov edx, \cap
    cmp eax, edx
    cmova eax, edx
.if \ac
    lea rsi, [rip+.LDqAC]
    movzx eax, word ptr [rsi+rax*2]
.else
    lea rsi, [rip+.LDqDC]
    movzx eax, byte ptr [rsi+rax]
.endif
.if \scale == 2
    add eax, eax
.elseif \scale == 155
    imul eax, eax, 155
    xor edx, edx
    mov esi, 100
    div esi
    mov edx, 8
    cmp eax, edx
    cmovb eax, edx
.endif
    mov [rdi+\dstoff], ax
.endm
.macro level off
    xor edx, edx
    test eax, eax
    cmovns edx, eax
    mov esi, 63
    cmp edx, esi
    cmova edx, esi
    mov [rdi+\off], dl
.endm
.LmakeQ:
    lea rdi, [rbp+DEQUANT]
    xor r8d, r8d
.LmakeLoop:
    mov ecx, [rbp+SEGQ+r8*4]
    cmp dword ptr [rbp+SEGABS], 0
    jne .LqAbsolute
    add ecx, [rbp+BASEQ]
.LqAbsolute:
    dq 0,0
    dq -1,2,1
    dq 1,4,0,127,2
    dq 2,6,1,127,155
    dq 3,8,0,117
    dq 4,10,1
    cmp dword ptr [rbp+LEVEL], 0          /* frame-level 0 suppresses all edges */
    je .LnextQ
    mov eax, [rbp+SEGF+r8*4]
    cmp dword ptr [rbp+SEGABS], 0
    jne .LfAbsolute
    add eax, [rbp+LEVEL]
.LfAbsolute:
    add eax, [rbp+LFDELTA]
    level 12
    add eax, [rbp+LFDELTA+16]           /* only B_PRED has a mode delta */
    level 13
.LnextQ:
    add rdi, 16
    inc r8d
    cmp r8d, 4
    jb .LmakeLoop
    ret

/* Decode one block. esi=type, edx=top+left context, rcx=destination,
 * r8=dequant pair. Returns whether any nonzero token was present. */
.Lblock:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rcx
    mov r13, r8
    imul eax, esi, 264
    lea r14, [rbp+PROBS+rax]
    xor r15d, r15d
    test esi, esi
    setz r15b                            /* type 0 skips DC */
    xor r11d, r11d
.Ltoken:
    lea r9, [rip+.Lband]
    movzx eax, byte ptr [r9+r15]
    lea eax, [rax+rax*2]
    add eax, edx
    imul eax, eax, 11
    lea r9, [r14+rax]
    movzx esi, byte ptr [r9]
    call .Lbit
    jz .LendBlock
.LhasToken:
    movzx esi, byte ptr [r9+1]
    call .Lbit
    jz .LzeroToken
    mov r11d, 1
    movzx esi, byte ptr [r9+2]
    call .Lbit
    mov ebx, 1
    jz .Lsign
    movzx esi, byte ptr [r9+3]
    call .Lbit
    jnz .Lcategory
    movzx esi, byte ptr [r9+4]
    call .Lbit
    mov ebx, 2
    jz .Lsign
    movzx esi, byte ptr [r9+5]
    call .Lbit
    lea ebx, [rax+3]
    jmp .Lsign
.Lcategory:
    movzx esi, byte ptr [r9+6]
    call .Lbit
    jnz .Lbig
    movzx esi, byte ptr [r9+7]
    call .Lbit
    jmp .Lmore
.Lbig:
    movzx esi, byte ptr [r9+8]
    call .Lbit
    lea ebx, [rax*2+2]
    movzx esi, byte ptr [r9+rax+9]
    call .Lbit
    add eax, ebx
.Lmore:
    shl eax, 4
    lea r9, [rip+.Lcats]
    add r9, rax
    xor ebx, ebx
    xor r10d, r10d
.LextraBit:
    movzx esi, byte ptr [r9+r10+2]
    call .Lbit
    lea ebx, [rax+rbx*2]
    inc r10d
    cmp r10b, [r9+1]
    jb .LextraBit
    movzx eax, byte ptr [r9]
    add ebx, eax
.Lsign:
    call .Lhalf
    mov eax, ebx
    jz .Lpositive
    neg eax
.Lpositive:
    xor edx, edx
    test r15d, r15d
    setnz dl
    movzx edx, word ptr [r13+rdx*2]
    imul eax, edx
    lea rcx, [rip+.Lscan]
    movzx ecx, byte ptr [rcx+r15]
    mov [r12+rcx*2], ax
    inc r15d
    cmp r15d, 16
    je .LendBlock
    mov edx, 1
    cmp ebx, 1
    je .Ltoken
    inc edx
    jmp .Ltoken
.LzeroToken:
    inc r15d
    cmp r15d, 16
    je .LendBlock
    lea r9, [rip+.Lband]
    movzx eax, byte ptr [r9+r15]
    imul eax, eax, 33
    lea r9, [r14+rax]
    jmp .LhasToken                       /* no EOB directly after a zero */
.LendBlock:
    mov eax, r11d
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

.globl aed_webp_vp8
.hidden aed_webp_vp8
.type aed_webp_vp8,@function
/* Checked by .Lparse: 10 byte uncompressed header, complete partition 0,
 * matching nonempty dimensions, and enough space for a strided RGBA frame. */
aed_webp_vp8:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, SIZE+8
    mov rbp, rsp
    mov r12, rdi
    lea r13, [rdi+rsi]
    mov ebx, ecx
    xor eax, eax
    mov ecx, SIZE/8
    mov rdi, rbp
    rep stosq
    mov [rbp+DST], rdx
    mov [rbp+STRIDE], ebx
    mov [rbp+WIDTH], r8d
    mov [rbp+HEIGHT], r9d
    add r8d, 15
    and r8d, -16
    mov [rbp+YSTRIDE], r8d
    shr r8d, 1
    mov [rbp+UVSTRIDE], r8d
    shr r8d, 3
    mov [rbp+COLS], r8d
    add r9d, 15
    shr r9d, 4
    mov [rbp+ROWS], r9d
    mov eax, [r12]
    shl eax, 8
    shr eax, 13
    lea rsi, [r12+10]
    lea r14, [rsi+rax]
    cmp r14, r13                        /* recheck partition length at point of use */
    ja .Lfail
    mov rdx, r14
    lea rdi, [rbp+HDR]
    call .Linit
    call .Lhalf                           /* colorspace */
    jnz .Lfail
    call .Lhalf                           /* clamp type */
    call .Lhalf                           /* segmentation */
    jz .Lfilter
    call .Lhalf
    mov [rbp+SEGMAP], eax
    call .Lhalf
    jz .LsegMap
    call .Lhalf
    mov [rbp+SEGABS], eax
    xor ebx, ebx
.LsegData:
    mov esi, 7
    cmp ebx, 4
    jb .LsegField
    dec esi
.LsegField:
    call .Ldelta
    mov [rbp+SEGQ+rbx*4], eax             /* 4 quantizers, 4 filter strengths */
    inc ebx
    cmp ebx, 8
    jb .LsegData
.LsegMap:
    cmp dword ptr [rbp+SEGMAP], 0
    je .Lfilter
    xor ebx, ebx
.LsegProb:
    call .Lhalf
    mov eax, 255
    jz .LsegSave
    mov esi, 8
    call .Lliteral
.LsegSave:
    mov [rbp+SEGPROB+rbx], al
    inc ebx
    cmp ebx, 3
    jb .LsegProb
.Lfilter:
    call .Lhalf
    mov [rbp+SIMPLE], eax
    mov esi, 6
    call .Lliteral
    mov [rbp+LEVEL], eax
    mov esi, 3
    call .Lliteral
    mov [rbp+SHARP], eax
    call .Lhalf
    jz .LpartCount
    call .Lhalf
    jz .LpartCount
    xor ebx, ebx
.LlfDelta:
    mov esi, 6
    call .Ldelta
    mov [rbp+LFDELTA+rbx*4], eax
    inc ebx
    cmp ebx, 8
    jb .LlfDelta
.LpartCount:
    mov esi, 2
    call .Lliteral
    mov ecx, eax
    mov eax, 1
    shl eax, cl
    dec eax
    mov [rbp+PARTMASK], eax
    mov esi, 7
    call .Lliteral
    mov [rbp+BASEQ], eax
    xor ebx, ebx
.LqDelta:
    mov esi, 4
    call .Ldelta
    mov [rbp+DELTA+rbx*4], eax
    inc ebx
    cmp ebx, 5
    jb .LqDelta
    call .Lhalf                            /* refresh entropy, no reference frames */
    xor ebx, ebx
    lea r12, [rip+.LUpdate]
    lea r15, [rip+.LCoeffs]
.Lupdates:
    movzx esi, byte ptr [r12+rbx]
    call .Lbit
    movzx eax, byte ptr [r15+rbx]
    jz .LprobSave
    mov esi, 8
    call .Lliteral
.LprobSave:
    mov [rbp+PROBS+rbx], al
    inc ebx
    cmp ebx, 1056
    jb .Lupdates
    call .Lhalf
    mov eax, 256
    jz .LnoSkipProb
    mov esi, 8
    call .Lliteral
.LnoSkipProb:
    mov [rbp+SKIPPROB], eax
    cmp dword ptr [rbp+HDR+ERROR], 0
    jne .Lfail
    call .LmakeQ

    /* N-1 little-endian 24-bit lengths, followed by N coefficient streams. */
    mov eax, [rbp+PARTMASK]
    lea eax, [rax+rax*2]
    lea r15, [r14+rax]
    cmp r15, r13
    ja .Lfail
    xor ebx, ebx
    lea rdi, [rbp+PART]
.Lsplit:
    mov rsi, r15
    mov rdx, r13
    cmp ebx, [rbp+PARTMASK]
    je .Llast
    movzx eax, word ptr [r14]
    movzx edx, byte ptr [r14+2]
    add r14, 3
    shl edx, 16
    add edx, eax
    add rdx, rsi
    cmp rdx, r13
    ja .Lfail
    mov r15, rdx
    call .Linit
    add rdi, 32
    inc ebx
    jmp .Lsplit
.Llast:
    call .Linit
    mov ebx, [rbp+COLS]
    imul ebx, [rbp+ROWS]
    imul edi, ebx, 386                     /* 16x16 Y, 2 x 8x8 chroma, filter map */
    mov r12d, [rbp+COLS]
    shl r12d, 4
    add edi, r12d
    call malloc@PLT
    test rax, rax
    jz .Lfail
    mov [rbp+PY], rax
    mov ecx, ebx
    shl ecx, 6
    lea rax, [rax+rcx*4]
    mov [rbp+PU], rax
    add rax, rcx
    mov [rbp+PV], rax
    add rax, rcx
    mov [rbp+FMAP], rax
    lea rdi, [rax+rbx*2]
    mov [rbp+TOP], rdi
    mov ecx, r12d
    xor eax, eax
    rep stosb

    xor r14d, r14d                         /* MB row */
.Lrow:
    xor r13d, r13d                         /* MB column */
    pxor xmm0, xmm0
    movups [rbp+LEFT], xmm0
    mov r12, [rbp+TOP]
    mov eax, r14d
    and eax, [rbp+PARTMASK]
    shl eax, 5
    lea r15, [rbp+PART+rax]
.Lmb:
    lea rdi, [rbp+HDR]
    cmp dword ptr [rbp+SEGMAP], 0
    je .LnoMap
    movzx esi, byte ptr [rbp+SEGPROB]
    call .Lbit
    mov ebx, eax
    movzx esi, byte ptr [rbp+SEGPROB+1+rax]
    call .Lbit
    lea eax, [rax+rbx*2]
    shl eax, 4
    mov [rbp+SEGMENT], eax
.LnoMap:
    mov esi, [rbp+SKIPPROB]
    cmp esi, 256
    je .LyMode
    call .Lbit
    mov [rbp+SKIPMB], al
.LyMode:
    mov esi, 145
    call .Lbit
    jz .Lintra4
    mov esi, 156
    call .Lbit
    mov ebx, eax
    mov esi, 163
    jz .LyBranch
    mov esi, 128
.LyBranch:
    call .Lbit
    lea eax, [rax+rbx*2]
    mov [rbp+MODE], al
    lea rcx, [rip+.Lmode16]
    movzx eax, byte ptr [rcx+rax]
    imul eax, eax, 0x1010101
    mov [r12], eax
    mov [rbp+LEFT], eax
    jmp .LuvMode
.Lintra4:
    mov byte ptr [rbp+MODE], 4
    xor ebx, ebx
    lea r11, [rip+.LbTree]
.Lnext4:
    mov eax, ebx
    and eax, 3
    movzx eax, byte ptr [r12+rax]
    imul eax, eax, 10
    mov ecx, ebx
    shr ecx, 2
    movzx ecx, byte ptr [rbp+LEFT+rcx]
    add eax, ecx
    imul eax, eax, 9
    lea r9, [rip+.LBMode]
    add r9, rax
    xor r10d, r10d
.Ltree:
    movzx esi, byte ptr [r9+r10]
    call .Lbit
    lea ecx, [rax+r10*2]
    movzx r10d, byte ptr [r11+rcx]
    test r10b, 128
    jz .Ltree
    and r10d, 127
    mov [rbp+MODE+2+rbx], r10b
    mov eax, ebx
    and eax, 3
    mov [r12+rax], r10b
    mov eax, ebx
    shr eax, 2
    mov [rbp+LEFT+rax], r10b
    inc ebx
    cmp ebx, 16
    jb .Lnext4
.LuvMode:
    mov esi, 142
    call .Lbit
    jz .LuvDone
    mov esi, 114
    call .Lbit
    mov eax, 1
    jz .LuvDone
    mov esi, 183
    call .Lbit
    add eax, 2
.LuvDone:
    mov [rbp+MODE+1], al
    cmp dword ptr [rbp+HDR+ERROR], 0
    jne .Lfail
    lea rdi, [rbp+COEFF]
    xor eax, eax
    mov ecx, 100
    rep stosq
    mov byte ptr [rbp+NONZERO], 0
    cmp byte ptr [rbp+SKIPMB], 0
    jne .LskipResidual
    mov rdi, r15
    xor ebx, ebx
    cmp byte ptr [rbp+MODE], 4
    je .Lresidual
    mov ebx, 24                             /* WHT block before Y ACs */
.Lresidual:
    lea rax, [rip+.Lnz]
    movzx edx, byte ptr [rax+rbx*2]
    movzx ecx, byte ptr [rax+rbx*2+1]
    movzx edx, byte ptr [r12+rdx]
    movzx ecx, byte ptr [rbp+LEFT+rcx]
    add edx, ecx
    mov ecx, ebx
    shl ecx, 5
    lea rcx, [rbp+COEFF+rcx]
    mov r8d, [rbp+SEGMENT]
    lea r8, [rbp+DEQUANT+r8]
    cmp ebx, 16
    jb .LresY
    cmp ebx, 24
    jb .LresUV
    add r8, 4
    mov esi, 1
    jmp .LgetBlock
.LresUV:
    add r8, 8
    mov esi, 2
    jmp .LgetBlock
.LresY:
    xor esi, esi
    cmp byte ptr [rbp+MODE], 4
    jne .LgetBlock
    mov esi, 3
.LgetBlock:
    call .Lblock
    or [rbp+NONZERO], al
    lea r9, [rip+.Lnz]
    movzx edx, byte ptr [r9+rbx*2]
    movzx ecx, byte ptr [r9+rbx*2+1]
    mov [r12+rdx], al
    mov [rbp+LEFT+rcx], al
    cmp ebx, 24
    je .LafterY2
    inc ebx
    cmp ebx, 24
    jb .Lresidual
    cmp dword ptr [r15+ERROR], 0
    jne .Lfail
    jmp .Lrecon
.LafterY2:
    xor ebx, ebx
    jmp .Lresidual
.LskipResidual:
    mov qword ptr [r12+4], 0
    mov qword ptr [rbp+LEFT+4], 0
    cmp byte ptr [rbp+MODE], 4
    je .Lrecon                              /* retain last Y2 context in B_PRED */
    mov byte ptr [r12+12], 0
    mov byte ptr [rbp+LEFT+12], 0
.Lrecon:
    mov eax, r14d
    imul eax, [rbp+COLS]
    add eax, r13d
    mov rsi, [rbp+FMAP]
    mov ecx, [rbp+SEGMENT]
    xor edx, edx
    cmp byte ptr [rbp+MODE], 4
    sete dl
    add ecx, edx
    mov cl, [rbp+DEQUANT+12+rcx]
    or dl, [rbp+NONZERO]
    mov [rsi+rax*2], cl
    mov [rsi+rax*2+1], dl
    mov rdi, rbp
    mov esi, r13d
    mov edx, r14d
    lea rcx, [rbp+MODE]
    lea r8, [rbp+COEFF]
    call aed_vp8_recon@PLT
    add r12, 16
    inc r13d
    cmp r13d, [rbp+COLS]
    jb .Lmb
    inc r14d
    cmp r14d, [rbp+ROWS]
    jb .Lrow
    mov rdi, rbp
    mov rsi, [rbp+DST]
    mov edx, [rbp+STRIDE]
    call aed_vp8_output@PLT
    mov ebx, 1
    jmp .Lrelease
.Lfail:
    xor ebx, ebx
.Lrelease:
    mov rdi, [rbp+PY]
    call free@PLT
    mov eax, ebx
    add rsp, SIZE+8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.size aed_webp_vp8,.-aed_webp_vp8
.section .note.GNU-stack,"",@progbits
