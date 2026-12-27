/* Endpoint-parameterized elliptical arcs. Work on a unit circle, restoring
 * radii and rotation only as we emit vertices. The only trigonometric calls
 * are bounded x87 instructions; the stack is empty again before any jumps
 * to a shared exit, allocator call, or recursive call. */
.equ arcP0,     arcBase
.equ arcP1,     arcBase+16
.equ arcCosSin, arcBase+32
.equ arcX,      arcBase+48
.equ arcY,      arcBase+64
.equ arcU0,     arcBase+80
.equ arcU,      arcBase+96
.equ arcStepX,  arcBase+112
.equ arcStepY,  arcBase+128
.equ arcK,      arcBase+144
.equ arcH,      arcBase+152
.equ arcLarge,  arcBase+160
.equ arcSweep,  arcBase+164
.equ arcCount,  arcBase+168
.equ arcTemp,   arcBase+176
.section .rodata
.balign 8
.Lradians:  .double 0.01745329251994329577
.Lturn:     .double 6.28318530717958647693
.LarcLimit: .double 65536.0
.text
.Lsincos:
    movsd [rbp+arcTemp], xmm0
    fld qword ptr [rbp+arcTemp]
    fsincos
    fstp qword ptr [rbp+arcTemp]
    fstp qword ptr [rbp+arcTemp+8]
    movapd xmm0, [rbp+arcTemp]
    ret

.Larc:
    movapd xmm1, [rbp+point]
    movapd [rbp+arcP0], xmm1
    movapd [rbp+arcP1], xmm0
    cmpeqpd xmm1, xmm0
    movmskpd eax, xmm1
    cmp eax, 3
    je .Lnothing
    movapd xmm1, [rbp+args]
    andpd xmm1, [rip+.Labs]
    movapd [rbp+args], xmm1
    pxor xmm2, xmm2
    cmpeqpd xmm1, xmm2
    movmskpd eax, xmm1
    test eax, eax
    jnz .Lsegment
    sub rsp, 8
    cvttsd2si eax, [rbp+args+24]
    cvttsd2si edx, [rbp+args+32]
    mov [rbp+arcLarge], eax
    mov [rbp+arcSweep], edx
    movsd xmm0, [rbp+args+16]
    mulsd xmm0, [rip+.Lradians]
    call .Lsincos
    movapd [rbp+arcCosSin], xmm0
    /* D = (P0-P1)/2 mapped into the unrotated, normalized ellipse. */
    movapd xmm1, [rbp+arcP0]
    subpd xmm1, [rbp+arcP1]
    mulpd xmm1, [rip+.Lhalf]
    movapd xmm2, xmm1
    mulpd xmm1, xmm0
    movhlps xmm3, xmm1
    addsd xmm1, xmm3
    shufpd xmm2, xmm2, 1
    xorpd xmm0, [rip+.LflipY]
    mulpd xmm2, xmm0
    movhlps xmm3, xmm2
    addsd xmm2, xmm3
    unpcklpd xmm1, xmm2
    movapd xmm2, [rbp+args]
    divpd xmm1, xmm2
    movapd xmm3, xmm1
    mulpd xmm3, xmm3
    movhlps xmm4, xmm3
    addsd xmm3, xmm4
    sqrtsd xmm3, xmm3                /* k: normalized half chord */
    pxor xmm4, xmm4
    ucomisd xmm3, xmm4
    jbe .LarcEnd
    ucomisd xmm3, [rip+.Lone]
    jbe .Lfits
    /* SVG radii correction: enlarge axes uniformly for distant endpoints. */
    unpcklpd xmm3, xmm3
    divpd xmm1, xmm3
    mulpd xmm2, xmm3
    movapd xmm4, xmm2
    cmplepd xmm4, [rip+.LmaxXY]
    movmskpd eax, xmm4
    cmp eax, 3
    jne .Lfail
    movsd xmm3, [rip+.Lone]
.Lfits:
    movsd [rbp+arcK], xmm3
    movapd xmm4, xmm3
    mulsd xmm4, xmm3
    movsd xmm5, [rip+.Lone]
    subsd xmm5, xmm4
    sqrtsd xmm5, xmm5               /* h = sqrt(1-k^2) */
    movsd [rbp+arcH], xmm5
    divsd xmm5, xmm3
    mov eax, [rbp+arcLarge]
    xor eax, [rbp+arcSweep]
    jnz .LchooseCenter
    xorpd xmm5, [rip+.LflipX]
.LchooseCenter:
    unpcklpd xmm5, xmm5
    movapd xmm4, xmm1
    shufpd xmm4, xmm4, 1
    xorpd xmm4, [rip+.LflipY]
    mulpd xmm4, xmm5                /* center relative to chord midpoint */
    subpd xmm1, xmm4                /* initial unit radius */
    movapd [rbp+arcU0], xmm1
    movapd [rbp+arcU], xmm1
    movapd xmm0, [rbp+arcCosSin]
    movapd xmm1, xmm0
    shufpd xmm1, xmm1, 1
    xorpd xmm1, [rip+.LflipX]
    movapd xmm3, xmm2
    unpcklpd xmm2, xmm2
    unpckhpd xmm3, xmm3
    mulpd xmm0, xmm2
    mulpd xmm1, xmm3
    movapd [rbp+arcX], xmm0
    movapd [rbp+arcY], xmm1
    /* Device-space Frobenius norm bounds the second derivative. Thus
     * delta_angle <= 1/sqrt(2*norm) bounds chord error by 1/16 pixel. */
    linear xmm0, xmm2
    linear xmm1, xmm3
    mulpd xmm0, xmm0
    mulpd xmm1, xmm1
    addpd xmm0, xmm1
    movhlps xmm2, xmm0
    addsd xmm2, xmm0
    sqrtsd xmm2, xmm2
    addsd xmm2, xmm2
    sqrtsd xmm2, xmm2
    fld qword ptr [rbp+arcK]
    fld qword ptr [rbp+arcH]
    fpatan
    fstp qword ptr [rbp+arcTemp]
    movsd xmm0, [rbp+arcTemp]
    addsd xmm0, xmm0
    cmp dword ptr [rbp+arcLarge], 0
    je .LsmallAngle
    movsd xmm1, [rip+.Lturn]
    subsd xmm1, xmm0
    movapd xmm0, xmm1
.LsmallAngle:
    mulsd xmm2, xmm0
    ucomisd xmm2, [rip+.LarcLimit]
    jae .Lfail
    jp .Lfail
    cvttsd2si eax, xmm2
    inc eax
    mov [rbp+arcCount], eax
    cvtsi2sd xmm2, eax
    divsd xmm0, xmm2
    cmp dword ptr [rbp+arcSweep], 0
    jne .Lclockwise
    xorpd xmm0, [rip+.LflipX]
.Lclockwise:
    call .Lsincos
    movapd [rbp+arcStepX], xmm0
    shufpd xmm0, xmm0, 1
    xorpd xmm0, [rip+.LflipX]
    movapd [rbp+arcStepY], xmm0
.LarcNext:
    dec dword ptr [rbp+arcCount]
    jz .LarcEnd
    movapd xmm0, [rbp+arcU]
    movapd xmm1, xmm0
    unpcklpd xmm0, xmm0
    unpckhpd xmm1, xmm1
    mulpd xmm0, [rbp+arcStepX]
    mulpd xmm1, [rbp+arcStepY]
    addpd xmm0, xmm1
    movapd [rbp+arcU], xmm0
    subpd xmm0, [rbp+arcU0]         /* avoid subtracting a distant center */
    movapd xmm1, xmm0
    unpcklpd xmm0, xmm0
    unpckhpd xmm1, xmm1
    mulpd xmm0, [rbp+arcX]
    mulpd xmm1, [rbp+arcY]
    addpd xmm0, xmm1
    addpd xmm0, [rbp+arcP0]
    call .Lsegment
    jmp .LarcNext
.LarcEnd:
    movapd xmm0, [rbp+arcP1]        /* exact end for the next relative verb */
    add rsp, 8
    jmp .Lsegment
