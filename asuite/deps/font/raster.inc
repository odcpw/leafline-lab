/* Convert a glyph in design units to a clipped, antialiased, nonzero
 * winding fill. Doubles preserve fractional SVG placement throughout. */
.section .rodata
.balign 16
.Lflat:   .double 0.125
.Leight:  .double 8.0
.Lsubpx:  .double 256.0
.balign 16
.Lround:  .word 128,128,128,128,128,128,128,128
.text
.Lrender:
    movsd xmm1, [r15+SCALE]
    unpcklpd xmm1, xmm1
    xorpd xmm1, [rip+.LnegY]
    lea rdi, [r15+POINTS]
    movupd xmm2, [rdi]
    mulpd xmm2, xmm1
    addpd xmm2, xmm0
    movapd xmm3, xmm2
.Lto_pixels:
    movupd xmm4, [rdi]
    mulpd xmm4, xmm1
    addpd xmm4, xmm0
    movupd [rdi], xmm4
    minpd xmm2, xmm4
    maxpd xmm3, xmm4
    add rdi, 32
    cmp rdi, [r15+NEXT_PT]
    jb .Lto_pixels
    mov rsi, [r15+SURFACE]
    cvtdq2pd xmm4, qword ptr [rsi]
    pxor xmm5, xmm5
    maxpd xmm2, xmm5
    minpd xmm3, xmm4
    movapd xmm4, xmm2
    cmpltpd xmm4, xmm3
    movmskpd eax, xmm4
    cmp eax, 3
    jne .Lone_ret                       /* entirely outside clip */
    cvttsd2si eax, xmm2
    mov [r15+FIRST_X], eax
    cvttsd2si eax, xmm3
    inc eax
    cmp eax, [rsi]
    cmova eax, [rsi]
    mov [r15+LAST_X], eax
    mov dword ptr [r15+FIRST_Y], MAX_SIDE*8
    mov dword ptr [r15+LAST_Y], 0
    mov dword ptr [r15+NEDGES], 0
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 72
    lea r12, [r15+POINTS]
.Lcontour:
    mov r13, r12
.Lfind_end:
    mov eax, [r13+16]
    add r13, 32
    test eax, 256
    jz .Lfind_end                       /* marker validated by decoder */
    mov r14, r13
    movupd xmm0, [r12]
    test byte ptr [r12+16], 1
    jz .Lfirst_off
    add r12, 32
    jmp .Lstart_path
.Lfirst_off:
    test eax, 1
    jz .Lboth_off
    sub r14, 32
    movupd xmm0, [r14]
    jmp .Lstart_path
.Lboth_off:
    movupd xmm1, [r13-32]
    addpd xmm0, xmm1
    mulpd xmm0, [rip+.Lhalf]
.Lstart_path:
    movapd [rsp], xmm0                  /* initial on-curve point */
    movapd [rsp+16], xmm0                /* most recent on-curve point */
    xor ebx, ebx                         /* pending quadratic control */
.Lpath_step:
    cmp r12, r14
    je .Lclosing
    movupd xmm2, [r12]
    mov eax, [r12+16]
    add r12, 32
    test al, 1
    jnz .Lon_point
    test ebx, ebx
    jz .Lcontrol
    /* Consecutive off-curve points imply an on-curve midpoint. */
    movapd [rsp+48], xmm2
    movapd xmm1, [rsp+32]
    addpd xmm2, xmm1
    mulpd xmm2, [rip+.Lhalf]
    movapd xmm0, [rsp+16]
    movapd [rsp+16], xmm2
    mov edi, 12
    call .Lcurve
    test eax, eax
    jz .Lpath_done
    movapd xmm2, [rsp+48]
.Lcontrol:
    movapd [rsp+32], xmm2
    mov ebx, 1
    jmp .Lpath_step
.Lclosing:
    movapd xmm2, [rsp]
    add r12, 32                          /* past sentinel after close */
.Lon_point:
    movapd xmm0, [rsp+16]
    movapd [rsp+16], xmm2
    test ebx, ebx
    jz .Lstraight
    movapd xmm1, [rsp+32]
    mov edi, 12
    call .Lcurve
    xor ebx, ebx
    jmp .Lsegment
.Lstraight:
    call .Ledge
.Lsegment:
    test eax, eax
    jz .Lpath_done
    cmp r12, r14
    jbe .Lpath_step
    mov r12, r13
    cmp r12, [r15+NEXT_PT]
    jb .Lcontour
    call .Lscan
.Lpath_done:
    add rsp, 72
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* Split at t=1/2 until maximum deviation in x and y is <= 1/32 px.
 * Parameters: xmm0,xmm1,xmm2 = P0, control, P2. */
.Lcurve:
    movapd xmm3, xmm0
    addpd xmm3, xmm2
    movapd xmm4, xmm1
    addpd xmm4, xmm4
    subpd xmm3, xmm4
    andpd xmm3, [rip+.Labs]
    movapd xmm4, xmm3
    unpckhpd xmm4, xmm4
    maxsd xmm3, xmm4
    ucomisd xmm3, [rip+.Lflat]
    jbe .Ledge
    test edi, edi
    jz .Lzero
    sub rsp, 56
    dec edi
    mov [rsp+48], edi
    movapd [rsp+32], xmm2
    addpd xmm2, xmm1
    mulpd xmm2, [rip+.Lhalf]
    movapd [rsp+16], xmm2
    addpd xmm1, xmm0
    mulpd xmm1, [rip+.Lhalf]
    addpd xmm2, xmm1
    mulpd xmm2, [rip+.Lhalf]
    movapd [rsp], xmm2
    call .Lcurve
    movapd xmm0, [rsp]
    movapd xmm1, [rsp+16]
    movapd xmm2, [rsp+32]
    mov edi, [rsp+48]
    add rsp, 56
    test eax, eax
    jnz .Lcurve
    ret

/* Emit a nonhorizontal edge. The shared half-open subrow convention
 * counts each vertex just once. Store x at first center and dx/subrow. */
.Ledge:
    sub dword ptr [r15+LINES_LEFT], 1
    jb .Lzero
    mov rdi, [r15+SURFACE]
    mov eax, [rdi+4]
    shl eax, 3
    cvtsi2sd xmm7, eax
    pxor xmm6, xmm6
    movapd xmm1, xmm0
    movapd xmm3, xmm2
    unpckhpd xmm1, xmm1
    unpckhpd xmm3, xmm3
    mulsd xmm1, [rip+.Leight]
    mulsd xmm3, [rip+.Leight]
    movapd xmm4, xmm1
    movapd xmm5, xmm3
    addsd xmm4, [rip+.Lhalf]
    addsd xmm5, [rip+.Lhalf]
    maxsd xmm4, xmm6
    maxsd xmm5, xmm6
    minsd xmm4, xmm7
    minsd xmm5, xmm7
    cvttsd2si ecx, xmm4
    cvttsd2si edx, xmm5
    mov esi, 1
    cmp ecx, edx
    je .Lone_ret
    jb .Ledge_ordered
    xchg ecx, edx
    neg esi
    movapd xmm4, xmm0
    movapd xmm0, xmm2
    movapd xmm2, xmm4
    movapd xmm4, xmm1
    movapd xmm1, xmm3
    movapd xmm3, xmm4
.Ledge_ordered:
    mov eax, [r15+NEDGES]
    cmp eax, MAX_EDGES
    jae .Lzero
    inc dword ptr [r15+NEDGES]
    shl eax, 5
    lea rdi, [r15+EDGES+rax]
    mov [rdi], ecx
    mov [rdi+4], edx
    mov [rdi+24], esi
    subsd xmm2, xmm0
    subsd xmm3, xmm1
    divsd xmm2, xmm3
    cvtsi2sd xmm4, ecx
    addsd xmm4, [rip+.Lhalf]
    subsd xmm4, xmm1
    mulsd xmm4, xmm2
    addsd xmm0, xmm4
    movsd [rdi+8], xmm0
    movsd [rdi+16], xmm2
    cmp ecx, [r15+FIRST_Y]
    cmova ecx, [r15+FIRST_Y]
    mov [r15+FIRST_Y], ecx
    cmp edx, [r15+LAST_Y]
    cmovb edx, [r15+LAST_Y]
    mov [r15+LAST_Y], edx
    jmp .Lone_ret

/* Eight vertical samples, exact horizontal intervals at 1/256 pixel
 * resolution. Only transitions in/out of nonzero winding contribute to
 * a row's coverage difference buffer, so overlapping components fill
 * once and counters cut cleanly. Charge scans, pixels and sort moves. */
.Lscan:
    mov eax, [r15+NEDGES]
    test eax, eax
    jz .Lone_ret
    mov ecx, [r15+FIRST_Y]
    and ecx, -8
    mov edx, [r15+LAST_Y]
    add edx, 7
    and edx, -8
    sub edx, ecx
    mov edi, [r15+LAST_X]
    sub edi, [r15+FIRST_X]
    lea eax, [rdi+rax*8]
    shr edx, 3
    imul rax, rdx
    sub [r15+WORK_LEFT], rax
    jb .Lzero
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov r12d, ecx
    mov r13d, [r15+NEDGES]
    shl r13d, 5
    lea r13, [r15+EDGES+r13]
    lea r14, [r15+CROSSINGS]
    mov ebx, [r15+FIRST_X]
    mov ebp, [r15+LAST_X]
    cvtsi2sd xmm8, ebx
    cvtsi2sd xmm9, ebp
    pxor xmm10, xmm10
    movd xmm11, [r15+COLOR]
    punpcklbw xmm11, xmm10
.Lrow:
    mov ecx, ebp
    sub ecx, ebx
    add ecx, 2
    lea rdi, [r15+DIFF+rbx*4]
    xor eax, eax
    rep stosd
.Lsubrow:
    lea rdi, [r15+EDGES]
    mov rsi, r14
.Lintersect:
    cmp r12d, [rdi]
    jb .Lskip_edge
    cmp r12d, [rdi+4]
    jae .Lskip_edge
    movsd xmm0, [rdi+8]
    movapd xmm1, xmm0
    addsd xmm1, [rdi+16]
    movsd [rdi+8], xmm1
    maxsd xmm0, xmm8
    minsd xmm0, xmm9
    mulsd xmm0, [rip+.Lsubpx]
    cvttsd2si eax, xmm0
    shl rax, 32
    mov ecx, [rdi+24]
    or rax, rcx
    mov rdx, rsi
.Linsert:
    cmp rdx, r14
    je .Lput
    mov rcx, [rdx-8]
    cmp rax, rcx
    jae .Lput
    sub qword ptr [r15+WORK_LEFT], 1
    jb .Lscan_err
    mov [rdx], rcx
    sub rdx, 8
    jmp .Linsert
.Lput:
    mov [rdx], rax
    add rsi, 8
.Lskip_edge:
    add rdi, 32
    cmp rdi, r13
    jb .Lintersect
    mov rdi, r14
    xor ecx, ecx                         /* winding */
.Lcross:
    cmp rdi, rsi
    je .Lsub_end
    mov rax, [rdi]
    add rdi, 8
    mov edx, ecx
    add ecx, eax
    test edx, edx
    jz .Ltransition
    test ecx, ecx
    jne .Lcross
.Ltransition:
    shr rax, 32
    movzx r8d, al
    shr eax, 8
    mov r9d, 256
    sub r9d, r8d
    test edx, edx
    jz .Ladd_delta
    neg r9d
    neg r8d
.Ladd_delta:
    add [r15+DIFF+rax*4], r9d
    add [r15+DIFF+rax*4+4], r8d
    jmp .Lcross
.Lsub_end:
    inc r12d
    test r12d, 7
    jnz .Lsubrow

    /* Source-over onto premultiplied BGRA with 0..256 coverage. All
     * four lanes (including alpha) use the same rounded interpolation. */
    mov rsi, [r15+SURFACE]
    mov edi, r12d
    shr edi, 3
    dec edi
    mov eax, [rsi+8]
    imul rdi, rax
    add rdi, [rsi+16]
    mov ecx, ebx
    xor edx, edx
.Lpixel:
    add edx, [r15+DIFF+rcx*4]
    test edx, edx
    jz .Lpixel_step
    lea eax, [rdx+4]
    shr eax, 3
    movd xmm0, eax
    pshuflw xmm0, xmm0, 0
    movd xmm1, [rdi+rcx*4]
    punpcklbw xmm1, xmm10
    movdqa xmm2, xmm11
    psubw xmm2, xmm1
    pmullw xmm2, xmm0
    psllw xmm1, 8
    paddw xmm2, xmm1
    paddw xmm2, [rip+.Lround]
    psrlw xmm2, 8
    packuswb xmm2, xmm10
    movd [rdi+rcx*4], xmm2
.Lpixel_step:
    inc ecx
    cmp ecx, ebp
    jb .Lpixel
    cmp r12d, [r15+LAST_Y]
    jb .Lrow
    mov eax, 1
    jmp .Lscan_done
.Lscan_err:
    xor eax, eax
.Lscan_done:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
