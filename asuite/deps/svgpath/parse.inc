/* Input cursor r15, active (uppercased) command r14d, relative flag
 * r13d. Argument count r12d, argument index ebx. No speculative lookahead
 * past the current byte (the terminator may abut an unmapped page). */
.section .rodata
.Larity:
    .byte 7,0,6,0,0,0,0,1,0,0,0,2,2   /* A .. M */
    .byte 0,0,0,4,0,4,2,0,1,0,0,0,0   /* N .. Z, Z handled separately */
.text
.Lwsp:
    movzx eax, byte ptr [r15]
    cmp al, ' '
    je .Lws1
    cmp al, 9
    je .Lws1
    cmp al, 10
    je .Lws1
    cmp al, 13
    je .Lws1
    ret
.Lws1:
    inc r15
    jmp .Lwsp

/* Number grammar: [+-]? (digits [. digits?] | . digits) ([Ee][+-]?digits)?
 * Keep up to 17 significant digits, and account for the decimal point and
 * excess digits in a single base-10 exponent. No locale dependency. */
.Lnumber:
    xor r10d, r10d
    cmp al, '-'
    sete r10b
    je .LgotSign
    cmp al, '+'
    jne .LdigitStart
.LgotSign:
    inc r15
.LdigitStart:
    movabs r11, 10000000000000000
    xor r8d, r8d
    xor r9d, r9d
    xor ecx, ecx
    xor edx, edx
.Ldigit:
    movzx eax, byte ptr [r15]
    sub eax, '0'
    cmp eax, 9
    ja .LnotDigit
    inc r15
    inc ecx
    sub r9d, edx
    cmp r8, r11
    jae .LoverflowDigit
    lea r8, [r8+r8*4]
    lea r8, [rax+r8*2]
    jmp .Ldigit
.LoverflowDigit:
    inc r9d
    jmp .Ldigit
.LnotDigit:
    cmp eax, '.'-'0'
    jne .LcheckExp
    test edx, edx
    jnz .LcheckExp
    inc edx
    inc r15
    jmp .Ldigit
.LcheckExp:
    test ecx, ecx
    jz .Lfail
    movzx eax, byte ptr [r15]
    or al, 32
    cmp al, 'e'
    jne .Lconvert
    inc r15
    movzx eax, byte ptr [r15]
    xor edx, edx
    cmp al, '-'
    sete dl
    je .LexpSign
    cmp al, '+'
    jne .Lexp1
.LexpSign:
    inc r15
.Lexp1:
    xor ecx, ecx
    movzx eax, byte ptr [r15]
    sub eax, '0'
    cmp eax, 9
    ja .Lfail
.LexpNext:
    lea ecx, [rcx+rcx*4]
    lea ecx, [rax+rcx*2]
    cmp ecx, 4096
    ja .Lfail
    inc r15
    movzx eax, byte ptr [r15]
    sub eax, '0'
    cmp eax, 9
    jbe .LexpNext
    test edx, edx
    jz .LexpPos
    neg ecx
.LexpPos:
    add r9d, ecx
.Lconvert:
    pxor xmm0, xmm0
    test r8, r8
    jz .LnumOK
    cmp r9d, 9
    jg .Lfail
    cmp r9d, -64
    jl .Lfail
    cvtsi2sd xmm0, r8
    test r9d, r9d
    jz .LcheckNum
    js .LnumSmall
.LnumBig:
    mulsd xmm0, [rip+.Lten]
    dec r9d
    jnz .LnumBig
    jmp .LcheckNum
.LnumSmall:
    movsd xmm1, [rip+.Lone]
.Lpow10:
    mulsd xmm1, [rip+.Lten]
    inc r9d
    jnz .Lpow10
    divsd xmm0, xmm1
.LcheckNum:
    ucomisd xmm0, [rip+.LmaxArg]
    ja .Lfail
    test r10d, r10d
    jz .LnumOK
    xorpd xmm0, [rip+.LflipX]
.LnumOK:
    ret

/* Resolve a command. Missing verbs repeat the previous command (M -> L).
 * A comma is a separator only between two operands, never before a verb. */
.Lparse:
    sub rsp, 8
    xor r14d, r14d
.Lverb:
    call .Lwsp
    test eax, eax
    jz .LendPath
    dec dword ptr [rbp+cmdBudget]
    js .Lfail
    mov edx, eax
    and edx, -33
    test r14d, r14d
    jnz .LhaveVerb
    cmp edx, 'M'
    jne .Lfail
.LhaveVerb:
    lea ecx, [rdx-'A']
    cmp ecx, 25
    ja .Lrepeat
    inc r15
    mov r13d, eax
    and r13d, 32
    mov r14d, edx
    cmp edx, 'Z'
    je .LdoClose
    lea rax, [rip+.Larity]
    movzx r12d, byte ptr [rax+rcx]
    test r12d, r12d
    jz .Lfail
    xor ebx, ebx
    call .Lwsp
    jmp .LreadArg
.Lrepeat:
    cmp r14d, 'Z'
    je .Lfail
    xor ebx, ebx
    jmp .LmaybeComma
.LnextArg:
    call .Lwsp
.LmaybeComma:
    cmp al, ','
    jne .LreadArg
    inc r15
    call .Lwsp
.LreadArg:
    cmp r14d, 'A'
    jne .Lordinary
    lea ecx, [rbx-3]
    cmp ecx, 1
    ja .Lordinary
    sub eax, '0'                        /* arc flags are single digits */
    cmp eax, 1
    ja .Lfail
    inc r15
    cvtsi2sd xmm0, eax
    jmp .LstoreArg
.Lordinary:
    call .Lnumber
.LstoreArg:
    movsd [rbp+args+rbx*8], xmm0
    inc ebx
    cmp ebx, r12d
    jb .LnextArg

    movapd xmm0, [rbp+args]
    movapd xmm3, [rbp+point]
    cmp r14d, 'H'
    je .Lhorizontal
    cmp r14d, 'V'
    je .Lvertical
    cmp r14d, 'A'
    je .LdoArc
    movapd xmm1, [rbp+args+16]
    movapd xmm2, [rbp+args+32]
    test r13d, r13d
    jz .Labsolute
    addpd xmm0, xmm3
    addpd xmm1, xmm3
    addpd xmm2, xmm3
.Labsolute:
    cmp r14d, 'M'
    je .Lmove
    cmp r14d, 'L'
    je .Lline
    cmp r14d, 'C'
    je .Lcubic
    cmp r14d, 'S'
    je .LshortC
    cmp r14d, 'Q'
    je .Lquad
    /* T: reflect the previous quadratic handle, or use current point. */
    movapd xmm1, xmm0
    movapd xmm0, xmm3
    cmp dword ptr [rbp+ctrlKind], 'Q'
    jne .Lquad
    addpd xmm0, xmm3
    subpd xmm0, [rbp+ctrl]
.Lquad:
    movapd [rbp+ctrl], xmm0
    mov dword ptr [rbp+ctrlKind], 'Q'
    /* Degree elevation to a cubic. */
    movapd xmm2, xmm1
    movapd xmm1, xmm0
    subpd xmm0, xmm3
    subpd xmm1, xmm2
    mulpd xmm0, [rip+.Ltwo3]
    mulpd xmm1, [rip+.Ltwo3]
    addpd xmm0, xmm3
    addpd xmm1, xmm2
    jmp .LcurveStart
.LshortC:
    movapd xmm2, xmm1
    movapd xmm1, xmm0
    movapd xmm0, xmm3
    cmp dword ptr [rbp+ctrlKind], 'C'
    jne .Lcubic
    addpd xmm0, xmm3
    subpd xmm0, [rbp+ctrl]
.Lcubic:
    movapd [rbp+ctrl], xmm1
    mov dword ptr [rbp+ctrlKind], 'C'
.LcurveStart:
    movapd xmm4, xmm3
    movapd xmm3, xmm2
    movapd xmm2, xmm1
    movapd xmm1, xmm0
    movapd xmm0, xmm4
    mov edi, 18
    call .Lcurve
    jmp .Lverb

.Lhorizontal:
    test r13d, r13d
    jz .LhAbs
    addsd xmm0, xmm3
.LhAbs:
    movsd xmm3, xmm0
    movapd xmm0, xmm3
    jmp .Lline
.Lvertical:
    unpcklpd xmm3, xmm0
    test r13d, r13d
    jz .LvAbs
    addsd xmm0, [rbp+point+8]
    unpcklpd xmm3, xmm0
.LvAbs:
    movapd xmm0, xmm3
.Lline:
    call .Lsegment
    jmp .LnonCurve
.LdoArc:
    movupd xmm0, [rbp+args+40]
    test r13d, r13d
    jz .LaAbs
    addpd xmm0, xmm3
.LaAbs:
    call .Larc
    jmp .LnonCurve
.Lmove:
    movapd xmm1, xmm0
    andpd xmm1, [rip+.Labs]
    cmplepd xmm1, [rip+.LmaxXY]
    movmskpd eax, xmm1
    cmp eax, 3
    jne .Lfail
    movapd [rbp+dest], xmm0
    call .Limplicit
    movapd xmm0, [rbp+dest]
    movapd [rbp+point], xmm0
    movapd [rbp+first], xmm0
    mov dword ptr [rbp+haveNorm], 0
    mov r14d, 'L'
    jmp .LnonCurve
.LdoClose:
    movapd xmm0, [rbp+first]
    call .Lsegment
    cmp dword ptr [rbp+haveNorm], 0
    je .LnonCurve
    movapd xmm0, [rbp+initialN]
    movapd [rbp+newN], xmm0
    call .Ljoin
    mov dword ptr [rbp+haveNorm], 0
.LnonCurve:
    mov dword ptr [rbp+ctrlKind], 0
    jmp .Lverb
.LendPath:
    add rsp, 8
.Limplicit:                             /* open contours close for fill only */
    cmp dword ptr [rbp+fill], -1
    je .Lnothing
    movapd xmm0, [rbp+point]
    movapd xmm1, [rbp+first]
    xor edi, edi
    jmp .Ledge
.Lnothing:
    ret
