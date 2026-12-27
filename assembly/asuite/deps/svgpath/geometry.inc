/* Adaptive de Casteljau subdivision. If the second forward differences
 * transformed to device space are small, so is max |B''| and hence the
 * deviation from the chord in each axis. This test also handles loops,
 * collinear reversals and coincident endpoints. Tail-recurse on the right. */
.Lcurve:
    movapd xmm4, xmm0
    subpd xmm4, xmm1
    movapd xmm5, xmm2
    subpd xmm5, xmm1
    addpd xmm4, xmm5
    movapd xmm6, xmm3
    subpd xmm6, xmm2
    subpd xmm6, xmm5
    linear xmm4, xmm7
    linear xmm6, xmm7
    andpd xmm4, [rip+.Labs]
    andpd xmm6, [rip+.Labs]
    maxpd xmm4, xmm6
    movhlps xmm5, xmm4
    maxsd xmm4, xmm5
    ucomisd xmm4, [rip+.Lerror]
    ja .Lsubdivide
    movapd xmm0, xmm3
    jmp .Lsegment
.Lsubdivide:
    dec edi
    js .Lfail
    sub rsp, 72
    mov [rsp+64], edi
    movapd [rsp+48], xmm3
    /* P01, P12, P23 */
    movapd xmm4, xmm1
    addpd xmm1, xmm0
    addpd xmm4, xmm2
    addpd xmm3, xmm2
    mulpd xmm1, [rip+.Lhalf]
    mulpd xmm4, [rip+.Lhalf]
    mulpd xmm3, [rip+.Lhalf]
    movapd [rsp+32], xmm3
    /* P012, P123, midpoint */
    movapd xmm2, xmm1
    addpd xmm2, xmm4
    addpd xmm3, xmm4
    mulpd xmm2, [rip+.Lhalf]
    mulpd xmm3, [rip+.Lhalf]
    movapd [rsp+16], xmm3
    addpd xmm3, xmm2
    mulpd xmm3, [rip+.Lhalf]
    movapd [rsp], xmm3
    call .Lcurve
    movapd xmm0, [rsp]
    movapd xmm1, [rsp+16]
    movapd xmm2, [rsp+32]
    movapd xmm3, [rsp+48]
    mov edi, [rsp+64]
    add rsp, 72
    jmp .Lcurve

/* Append a straight segment from point to xmm0. Stroke rectangles and
 * joins form a union by drawing every component with positive winding.
 * No unbounded temporary polygon or per-vertex stack accumulation. */
.Lsegment:
    dec dword ptr [rbp+segBudget]
    js .Lfail
    movapd xmm1, xmm0
    andpd xmm1, [rip+.Labs]
    cmplepd xmm1, [rip+.LmaxXY]
    movmskpd eax, xmm1
    cmp eax, 3
    jne .Lfail
    movapd xmm1, [rbp+point]
    cmpeqpd xmm1, xmm0
    movmskpd eax, xmm1
    cmp eax, 3
    je .Lnothing
    sub rsp, 8
    movapd [rbp+dest], xmm0
    cmp dword ptr [rbp+fill], -1
    je .LtryStroke
    movapd xmm1, xmm0
    movapd xmm0, [rbp+point]
    xor edi, edi
    call .Ledge
.LtryStroke:
    cmp dword ptr [rbp+stroke], -1
    je .Ladvance
    movapd xmm0, [rbp+dest]
    subpd xmm0, [rbp+point]
    movapd xmm1, xmm0
    mulpd xmm1, xmm1
    movhlps xmm2, xmm1
    addsd xmm1, xmm2
    pxor xmm3, xmm3
    ucomisd xmm1, xmm3
    jbe .Ladvance
    sqrtsd xmm1, xmm1
    movsd xmm2, [rbp+halfW]
    divsd xmm2, xmm1
    unpcklpd xmm2, xmm2
    shufpd xmm0, xmm0, 1
    xorpd xmm0, [rip+.LflipY]
    mulpd xmm0, xmm2                /* right normal, length stroke_width/2 */
    movapd [rbp+newN], xmm0
    cmp dword ptr [rbp+haveNorm], 0
    je .LfirstNormal
    call .Ljoin
    movapd xmm0, [rbp+newN]
    jmp .Lrectangle
.LfirstNormal:
    movapd [rbp+initialN], xmm0
    mov dword ptr [rbp+haveNorm], 1
.Lrectangle:
    movapd [rbp+normal], xmm0
    movapd xmm1, [rbp+point]
    movapd xmm2, [rbp+dest]
    movapd xmm3, xmm1
    movapd xmm4, xmm2
    addpd xmm1, xmm0
    addpd xmm2, xmm0
    subpd xmm3, xmm0
    subpd xmm4, xmm0
    movapd [rbp+polygon], xmm1
    movapd [rbp+polygon+16], xmm2
    movapd [rbp+polygon+32], xmm4
    movapd [rbp+polygon+48], xmm3
    mov eax, 4
    call .LstrokePoly
.Ladvance:
    movapd xmm0, [rbp+dest]
    movapd [rbp+point], xmm0
    add rsp, 8
    ret

/* Fill only the OUTER join wedge. SVG default miter with limit 4;
 * missing end wedge on open paths implements the default butt cap. */
.Ljoin:
    movapd xmm0, [rbp+normal]
    movapd xmm1, [rbp+newN]
    movapd xmm2, xmm1
    shufpd xmm2, xmm2, 1
    mulpd xmm2, xmm0
    movhlps xmm3, xmm2
    ucomisd xmm2, xmm3
    je .Lnothing
    ja .Louter
    movapd xmm2, xmm0
    movapd xmm0, xmm1
    movapd xmm1, xmm2
    xorpd xmm0, [rip+.Lneg]
    xorpd xmm1, [rip+.Lneg]
.Louter:
    movapd xmm2, xmm0
    mulpd xmm2, xmm1
    movhlps xmm3, xmm2
    addsd xmm2, xmm3
    movsd xmm3, [rbp+radius2]
    addsd xmm2, xmm3
    movapd xmm4, xmm3
    mulsd xmm4, [rip+.Lone8]
    movapd xmm5, [rbp+point]
    movapd [rbp+polygon], xmm5
    movapd xmm6, xmm0
    addpd xmm6, xmm5
    movapd [rbp+polygon+16], xmm6
    ucomisd xmm2, xmm4
    jbe .Lbevel
    divsd xmm3, xmm2
    unpcklpd xmm3, xmm3
    addpd xmm0, xmm1
    mulpd xmm0, xmm3
    addpd xmm0, xmm5
    addpd xmm1, xmm5
    movapd [rbp+polygon+32], xmm0
    movapd [rbp+polygon+48], xmm1
    mov eax, 4
    jmp .LstrokePoly
.Lbevel:
    addpd xmm1, xmm5
    movapd [rbp+polygon+32], xmm1
    mov eax, 3
.LstrokePoly:
    push rbx
    mov ebx, eax
    shl ebx, 4
    movapd xmm1, [rbp+polygon]
.LpolyEdge:
    sub ebx, 16
    movapd xmm0, [rbp+polygon+rbx]
    mov edi, 1
    call .Ledge
    movapd xmm1, [rbp+polygon+rbx]
    test ebx, ebx
    jnz .LpolyEdge
    pop rbx
    ret

/* edi=layer, xmm0/1=user endpoints. Normalize each edge from lower to
 * higher y, preserving its winding sign. A half-open interval of sample
 * rows prevents double-counting extrema. Clip vertically before allocating.
 *
 * 32-byte edge at [edges + (id-1)*32]: x in 1/256 pixels, x step per
 * sample, exclusive last y (dword), (first y * 2 + layer), winding.
 * The packed start key becomes a linked-list pointer once indexed. */
.Ledge:
    linear xmm0, xmm2
    linear xmm1, xmm3
    addpd xmm0, [rbp+matT]
    addpd xmm1, [rbp+matT]
    movhlps xmm2, xmm0
    movhlps xmm3, xmm1
    mov r11d, 1
    ucomisd xmm2, xmm3
    je .Lnothing
    jb .Lascending
    movapd xmm4, xmm2
    movapd xmm2, xmm3
    movapd xmm3, xmm4
    movapd xmm4, xmm0
    movapd xmm0, xmm1
    movapd xmm1, xmm4
    neg r11d
.Lascending:
    mov r8d, [rbp+height]
    shl r8d, subBits
    cvtsi2sd xmm6, r8d
    pxor xmm7, xmm7
    movapd xmm4, xmm2
    movapd xmm5, xmm3
    mulsd xmm4, [rip+.Lsub]
    mulsd xmm5, [rip+.Lsub]
    addsd xmm4, [rip+.Lhalf]
    addsd xmm5, [rip+.Lhalf]
    maxsd xmm4, xmm7
    minsd xmm4, xmm6
    maxsd xmm5, xmm7
    minsd xmm5, xmm6
    cvttsd2si r10d, xmm4
    cvttsd2si r9d, xmm5
    cmp r10d, r9d
    jae .Lnothing
    mov eax, r9d
    sub eax, r10d
    sub [rbp+rowBudget], eax
    js .Lfail
    subsd xmm1, xmm0
    subsd xmm3, xmm2
    divsd xmm1, xmm3
    cvtsi2sd xmm4, r10d
    addsd xmm4, [rip+.Lhalf]
    mulsd xmm4, [rip+.LsubInv]
    subsd xmm4, xmm2
    mulsd xmm4, xmm1
    addsd xmm0, xmm4
    mulsd xmm0, [rip+.Lfixed]
    mulsd xmm1, [rip+.LsubInv]
    mulsd xmm1, [rip+.Lfixed]
    cmp r10d, [rbp+minY+rdi*4]
    jae .LkeepMin
    mov [rbp+minY+rdi*4], r10d
.LkeepMin:
    cmp r9d, [rbp+maxY+rdi*4]
    jbe .LkeepMax
    mov [rbp+maxY+rdi*4], r9d
.LkeepMax:
    lea r10d, [rdi+r10*2]
    mov eax, [rbp+nEdges]
    cmp eax, [rbp+capacity]
    jb .Lappend
    cmp eax, maxEdges
    jae .Lfail
    lea esi, [rax*2]
    test esi, esi
    jnz .Lgrow
    mov esi, 64
.Lgrow:
    mov [rbp+capacity], esi
    shl esi, 5
    mov rdi, [rbp+edges]
    sub rsp, 40
    mov [rsp], r10d
    mov [rsp+8], r9d
    mov [rsp+12], r11d
    movsd [rsp+16], xmm0
    movsd [rsp+24], xmm1
    call realloc@PLT
    test rax, rax
    jz .Lfail
    mov [rbp+edges], rax
    mov eax, [rbp+nEdges]
    mov r10d, [rsp]
    mov r9d, [rsp+8]
    mov r11d, [rsp+12]
    movsd xmm0, [rsp+16]
    movsd xmm1, [rsp+24]
    add rsp, 40
.Lappend:
    mov ecx, eax
    shl ecx, 5
    add rcx, [rbp+edges]
    movsd [rcx], xmm0
    movsd [rcx+8], xmm1
    mov [rcx+16], r9d
    mov [rcx+20], r10d
    mov [rcx+24], r11d
    inc eax
    mov [rbp+nEdges], eax
    ret
