/* Locale independent ASCII to IEEE-754 binary64. No libc strtod or libm.
 * Fast case: <=15 digits and |exp|<=22, exactly representable operands.
 * Slow case: an exact rational times a power of two, shift/subtract to the
 * guard bit and round once. A binary64 rounding boundary has at most 768
 * significant decimal digits (a <=54-bit coefficient times 5^1075 for the
 * smallest exponents), so 800 plus a sticky bit is sufficient at all scales.
 * Space is fixed even on a multi-megabyte mantissa or exponent.
 */
#include "defs.inc"

.section .rodata
.p2align 3
.Lpowers:
    .double 1.0,1.0e1,1.0e2,1.0e3,1.0e4,1.0e5,1.0e6,1.0e7,1.0e8,1.0e9
    .double 1.0e10,1.0e11,1.0e12,1.0e13,1.0e14,1.0e15,1.0e16,1.0e17
    .double 1.0e18,1.0e19,1.0e20,1.0e21,1.0e22
.Linf:   .ascii "infinity"
.Lnan:   .ascii "nan"
.text

/* Two little-endian 48-limb workspaces: the numerator is at most 10^800
   and the denominator at most 5^1123 before bit alignment (< 42 limbs).
   Leave a spare top limb for shifts during division. */
.equ NUM,800
.equ DEN,1184
.equ INPUT,1568
.equ END_PTR,1576
.equ SIGN,1584
.equ ERR_PTR,1592
.equ STICKY,1600
.equ MX,1608
.equ FRAME,1624

fn g_ascii_strtod
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp,FRAME
    mov rbx,rdi
    mov [rsp+INPUT],rdi
    mov [rsp+END_PTR],rsi
    mov qword ptr [rsp+SIGN],0
    call __errno_location@PLT
    mov [rsp+ERR_PTR],rax
    mov dword ptr [rax],0
    test rbx,rbx
    jz .Lzero
.Lws:
    movzx eax,byte ptr [rbx]
    cmp al,32
    je .Lskip
    lea ecx,[rax-9]
    cmp ecx,4
    ja .Lsign
.Lskip:
    inc rbx
    jmp .Lws
.Lsign:
    cmp al,'+'
    je .Lsign_skip
    cmp al,'-'
    jne .Lkind
    mov byte ptr [rsp+SIGN+7],128
.Lsign_skip:
    inc rbx
.Lkind:
    movzx eax,byte ptr [rbx]
    or al,32
    cmp al,'i'
    je .Linfinity
    cmp al,'n'
    je .Lnan_token
    mov ebp,1                      /* scale units per digit */
    mov r8d,800                    /* significant digits to keep */
    cmp al,'0'
    jne .Lmantissa
    mov al,[rbx+1]
    or al,32
    cmp al,'x'
    jne .Lmantissa
    mov ebp,4                      /* hex: use binary exponent */
    mov r8d,16
    add rbx,2
.Lmantissa:
    xor r12d,r12d                  /* stored digits, excluding leading 0s */
    xor r13d,r13d                  /* effective exponent */
    xor r14d,r14d                  /* bit 0: dot seen, bit 1: any digit */
    xor r15d,r15d                  /* sticky beyond digit buffer */
.Ldigit:
    movzx eax,byte ptr [rbx]
    cmp al,'.'
    je .Lpoint
    sub eax,'0'
    cmp eax,9
    jbe .Ltake
    cmp ebp,4
    jne .Ldigits_done
    add eax,'0'
    or eax,32
    sub eax,'a'
    cmp eax,5
    ja .Ldigits_done
    add eax,10
.Ltake:
    or r14d,2
    test r14b,1
    jz 1f
    sub r13,rbp
1:  test r12d,r12d
    jnz 2f
    test eax,eax
    jz .Lstep
2:  cmp r12d,r8d
    jae .Ldiscard
    mov [rsp+r12],al
    inc r12d
.Lstep:
    inc rbx
    jmp .Ldigit
.Ldiscard:
    or r15d,eax
    add r13,rbp
    jmp .Lstep
.Lpoint:
    test r14b,1
    jnz .Ldigits_done
    or r14d,1
    jmp .Lstep
.Ldigits_done:
    test r14b,2
    jnz .Lexp
    cmp ebp,4
    jne .Lno_conversion
    /* A bare 0x or 0x. only converts the initial zero. */
    and r14d,1
    sub rbx,r14
    dec rbx
    jmp .Lzero
.Lexp:
    mov al,[rbx]
    or al,32
    cmp ebp,4
    je 1f
    cmp al,'e'
    jne .Lconvert
    jmp 2f
1:  cmp al,'p'
    jne .Lconvert
2:  lea rdi,[rbx+1]
    xor edx,edx
    cmp byte ptr [rdi],'-'
    sete dl
    je 3f
    cmp byte ptr [rdi],'+'
    jne 4f
3:  inc rdi
4:  mov rsi,rdi
    xor ecx,ecx
.Lexp_digit:
    movzx eax,byte ptr [rdi]
    sub eax,'0'
    cmp eax,9
    ja .Lexp_end
    inc rdi
    mov r8,rcx
    shr r8,59                       /* dominates any possible input size */
    jnz .Lexp_digit
    lea rcx,[rcx+rcx*4]
    lea rcx,[rax+rcx*2]
    jmp .Lexp_digit
.Lexp_end:
    cmp rdi,rsi
    je .Lconvert                    /* no digits: leave marker unconsumed */
    mov rbx,rdi
    test edx,edx
    jz 1f
    neg rcx
1:  add r13,rcx
.Lconvert:
    test r12d,r12d
    jz .Lzero
    cmp ebp,4
    je .Lhex_scale
    lea rax,[r12+r13]
    cmp rax,309
    jg .Loverflow
    cmp rax,-323
    jl .Lunderflow
    cmp r12d,15
    ja .Lbig
    lea eax,[r13+22]
    cmp eax,44
    ja .Lbig
    /* Integer and power of ten are both exact in binary64. */
    xor ecx,ecx
    xor eax,eax
1:  movzx edx,byte ptr [rsp+rcx]
    lea rax,[rax+rax*4]
    lea rax,[rdx+rax*2]
    inc ecx
    cmp ecx,r12d
    jb 1b
    cvtsi2sd xmm0,rax
    movq xmm1,[rsp+SIGN]
    xorpd xmm0,xmm1
    lea rdi,[rip+.Lpowers]
    test r13d,r13d
    js 2f
    mulsd xmm0,[rdi+r13*8]
    jmp .Lreturn
2:  neg r13
    divsd xmm0,[rdi+r13*8]
    jmp .Lreturn
.Lhex_scale:
    lea rax,[r13+r12*4]
    cmp rax,1027
    jg .Loverflow
    cmp rax,-1075
    jle .Lunderflow

.Lbig:
    mov [rsp+STICKY],r15
    lea rdi,[rsp+NUM]
    xor eax,eax
    mov ecx,96
    rep stosq
    lea rdi,[rsp+NUM]
    mov qword ptr [rsp+DEN],1
    mov r15d,1                     /* denominator length in qwords */
    mov ecx,1
    mov esi,10
    cmp ebp,4
    jne 1f
    mov esi,16
1:  xor r10d,r10d
.Lload_digits:
    movzx r8d,byte ptr [rsp+r10]
    call .Lmuladd
    inc r10d
    cmp r10d,r12d
    jb .Lload_digits
    mov r14d,ecx                    /* numerator length */
    cmp ebp,4
    je .Lalign
    /* Decimal: M * 10^e = N / D * 2^e, storing 5^|e| in N or D. */
    mov r10d,r13d
    test r10d,r10d
    jz .Lalign
    jg .Lpow5
    neg r10d
    lea rdi,[rsp+DEN]
    mov ecx,1
.Lpow5:
    mov rsi,7450580596923828125     /* 5^27 */
1:  cmp r10d,27
    jb 2f
    xor r8d,r8d
    call .Lmuladd
    sub r10d,27
    jmp 1b
2:  mov esi,5
    test r10d,r10d
    jz 4f
3:  xor r8d,r8d
    call .Lmuladd
    dec r10d
    jnz 3b
4:  test r13d,r13d
    cmovs r15d,ecx
    cmovns r14d,ecx
.Lalign:
    mov ebp,r13d                    /* unadjusted power of two */
    lea r12,[rsp+NUM]
    lea r13,[rsp+DEN]
    bsr rax,[r12+r14*8-8]
    bsr rdx,[r13+r15*8-8]
    sub eax,edx
    mov esi,r14d
    sub esi,r15d
    shl esi,6
    add esi,eax                     /* bit length difference */
    add ebp,esi
    test esi,esi
    jz .Lwidth
    jg 1f
    neg esi
    mov rdi,r12
    mov edx,r14d
    jmp 2f
1:  mov rdi,r13
    mov edx,r15d
2:  call .Lleft
.Lwidth:
    cmp r14d,r15d
    cmovb r14d,r15d
    inc r14d                        /* leading room for shifts */
    call .Lcompare
    jae 1f
    call .Ldouble
    dec ebp
1:  cmp ebp,1023
    jg .Loverflow
    cmp ebp,-1075
    jl .Lunderflow
    /* N/D is now in [1,2). Divide for 53 bits plus guard, or fewer
       bits if the result lives on the subnormal grid. */
    lea r15d,[rbp+1076]
    mov eax,54
    cmp r15d,eax
    cmova r15d,eax
    xor r10d,r10d
.Ldivide:
    shl r10,1
    call .Lcompare
    jb .Lnext_bit
    or r10,1
    mov rdx,r14
    xor ecx,ecx
1:  mov rax,[r13+rcx*8]
    sbb [r12+rcx*8],rax
    inc rcx
    dec rdx
    jnz 1b
.Lnext_bit:
    dec r15d
    jz .Lround
    call .Ldouble
    jmp .Ldivide

.Lround:
    mov r11,[rsp+STICKY]
    mov rcx,r14
1:  or r11,[r12+rcx*8-8]
    dec rcx
    jnz 1b
    stmxcsr [rsp+MX]
    mov r8d,[rsp+MX]
    shr r8d,13
    and r8d,3                        /* nearest, down, up, toward zero */
    cmp r8d,1
    jb .Lmode
    cmp r8d,2
    ja .Lmode
    cmp qword ptr [rsp+SIGN],0
    je .Lmode
    xor r8d,3                        /* down/up with a negative sign */
.Lmode:
    mov rax,r10
    and eax,1                        /* guard */
    or rax,r11
    jz .Lexact
    or dword ptr [rsp+MX],0x20       /* inexact */
    cmp ebp,-1022
    jge .Lround_mode
    /* Test tininess after rounding with unbounded exponent. The high end
       of the last subnormal bin may round to minimum normal at 53 bits. */
    mov rax,0x1fffffffffffff
    cmp r10,rax
    jne .Ltiny
    test r8d,r8d
    jne 1f
    call .Ldouble
    call .Lcompare
    jae .Lround_mode
    jmp .Ltiny
1:  cmp r8d,2
    jne .Ltiny
    test r11,r11
    jnz .Lround_mode
.Ltiny:
    or dword ptr [rsp+MX],0x10
    mov rdi,[rsp+ERR_PTR]
    mov dword ptr [rdi],34           /* ERANGE */
.Lround_mode:
    ldmxcsr [rsp+MX]
    test r8d,r8d
    jnz 2f
    test r10b,1
    jz .Lexact
    test r11,r11
    jnz .Lbump
    test r10b,2                      /* exact tie to even */
    jz .Lexact
    jmp .Lbump
2:  cmp r8d,2
    jne .Lexact
.Lbump:
    add r10,2
.Lexact:
    shr r10,1
    mov rax,r10
    add ebp,1022                     /* implicit one included */
    jle .Lsigned
    shl rbp,52
    add rax,rbp
    mov rdx,0x7ff0000000000000
    cmp rax,rdx
    je .Loverflow
    jmp .Lsigned

/* Generate range results using hardware so sign, rounding mode, inexact
   and overflow/underflow flags agree even for huge exponents. */
.Lunderflow:
    mov rax,0x0010000000000000
    jmp .Lrange
.Loverflow:
    mov rax,0x7fefffffffffffff
.Lrange:
    mov rdi,[rsp+ERR_PTR]
    mov dword ptr [rdi],34
    movq xmm1,rax
    or rax,[rsp+SIGN]
    movq xmm0,rax
    mulsd xmm0,xmm1
    jmp .Lreturn

.Linfinity:
    mov rdi,rbx
    lea rsi,[rip+.Linf]
    mov edx,3
    call g_ascii_strncasecmp@PLT
    test eax,eax
    jnz .Lno_conversion
    add rbx,3
    mov rdi,rbx
    lea rsi,[rip+.Linf+3]
    mov edx,5
    call g_ascii_strncasecmp@PLT
    test eax,eax
    lea rdx,[rbx+5]
    cmovz rbx,rdx
    mov rax,0x7ff0000000000000
    jmp .Lsigned
.Lnan_token:
    mov rdi,rbx
    lea rsi,[rip+.Lnan]
    mov edx,3
    call g_ascii_strncasecmp@PLT
    test eax,eax
    jnz .Lno_conversion
    add rbx,3
    cmp byte ptr [rbx],'('
    jne .Lplain_nan
    lea rdi,[rbx+1]
.Lpayload:
    movzx eax,byte ptr [rdi]
    inc rdi
    cmp al,')'
    je .Lpayload_num
    cmp al,'_'
    je .Lpayload
    lea ecx,[rax-'0']
    cmp ecx,9
    jbe .Lpayload
    or al,32
    sub al,'a'
    cmp al,25
    jbe .Lpayload
    jmp .Lplain_nan
.Lpayload_num:
    lea rsi,[rbx+1]
    mov rbx,rdi                     /* consume all valid n-char sequences */
    mov ecx,10
    cmp byte ptr [rsi],'0'
    jne 1f
    mov ecx,8
    mov al,[rsi+1]
    or al,32
    cmp al,'x'
    jne 1f
    mov ecx,16
    add rsi,2
1:  xor eax,eax
.Lpayload_next:
    movzx r8d,byte ptr [rsi]
    inc rsi
    cmp r8b,')'
    je .Lnan_bits
    sub r8d,'0'
    cmp r8d,9
    jbe 2f
    add r8d,'0'
    or r8d,32
    sub r8d,'a'
    cmp r8d,5
    ja .Lplain_nan
    add r8d,10
2:  cmp r8d,ecx
    jae .Lplain_nan
    mul rcx
    jc 3f
    add rax,r8
    jnc .Lpayload_next
3:  mov rax,-1
    jmp .Lpayload_next
.Lplain_nan:
    xor eax,eax
.Lnan_bits:
    shl rax,13
    shr rax,13
    mov rdx,0x7ff8000000000000
    or rax,rdx
    jmp .Lsigned
.Lno_conversion:
    mov rbx,[rsp+INPUT]
    pxor xmm0,xmm0
    jmp .Lreturn
.Lzero:
    xor eax,eax
.Lsigned:
    or rax,[rsp+SIGN]
    movq xmm0,rax
.Lreturn:
    mov rdi,[rsp+END_PTR]
    test rdi,rdi
    jz 1f
    mov [rdi],rbx
1:  add rsp,FRAME
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
endfn g_ascii_strtod

/* Local limb helpers. The caller supplies all space as above. */
/* rdi[0..rcx) = rdi[0..rcx) * rsi + r8; update rcx, clobber rax,rdx,r8,r9. */
.Lmuladd:
    xor r9d,r9d
1:  mov rax,[rdi+r9*8]
    mul rsi
    add rax,r8
    adc rdx,0
    mov [rdi+r9*8],rax
    mov r8,rdx
    inc r9
    cmp r9,rcx
    jb 1b
    test r8,r8
    jz 2f
    mov [rdi+rcx*8],r8
    inc rcx
2:  ret

/* rdi[0..rdx] <<= esi, including a zero high limb. */
.Lleft:
    mov ecx,esi
    shr esi,6
    lea rsi,[rdi+rsi*8]
1:  mov rax,[rdi+rdx*8]
    mov r8,[rdi+rdx*8-8]
    shld rax,r8,cl
    mov [rsi+rdx*8],rax
    dec rdx
    jnz 1b
    shl r8,cl
    mov [rsi],r8
    mov rcx,rsi
    sub rcx,rdi
    shr rcx,3
    xor eax,eax
    rep stosq
    ret

/* CF set iff N < D. */
.Lcompare:
    mov rcx,r14
1:  mov rax,[r12+rcx*8-8]
    cmp rax,[r13+rcx*8-8]
    jne 2f
    dec rcx
    jnz 1b
2:  ret

.Ldouble:
    mov rdx,r14
    xor ecx,ecx
1:  mov rax,[r12+rcx*8]
    adc rax,rax
    mov [r12+rcx*8],rax
    inc rcx
    dec rdx
    jnz 1b
    ret
