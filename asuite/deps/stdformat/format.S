/* C-locale byte and integer formatting for the private reader runtime.
 * All cursors, staging buffers and conversions are local to one call. */
.intel_syntax noprefix

.section .rodata
.Lline:     .asciz "%s\n"
.Lnull:     .asciz "(null)"
.Lnil:      .asciz "(nil)"
.Llower:    .ascii "0123456789abcdef"
.Lupper:    .ascii "0123456789ABCDEF"

.text
/* Materialize a SysV va_list. No supported conversion takes FP arguments.
 * Stack on entry: return address, first argument that didn't fit, ...
 * After adjustment: va_list at +0, GP save area +32, optional buffer +80. */
.macro make_list gp,extra=0
    sub rsp, 88 + \extra
    .if \gp == 16
    mov [rsp+48], rdx
    .endif
    mov [rsp+56], rcx
    mov [rsp+64], r8
    mov [rsp+72], r9
    mov dword ptr [rsp], \gp
    mov dword ptr [rsp+4], 48
    lea rax, [rsp+96+\extra]
    mov [rsp+8], rax
    lea rax, [rsp+32]
    mov [rsp+16], rax
    mov rcx, rsp
.endm

.globl snprintf
.type snprintf,@function
snprintf:
    make_list 24
    mov r8, -1
    call .Lprint
    add rsp, 88
    ret
.size snprintf,.-snprintf

.globl vsnprintf
.type vsnprintf,@function
vsnprintf:
    mov r8, -1
    jmp .Lprint
.size vsnprintf,.-vsnprintf

.equ BUFSZ, 1024
.globl puts
.type puts,@function
puts:
    mov rdx, rdi
    lea rsi, [rip+.Lline]
    mov edi, 1
    jmp .Ldprintf
.size puts,.-puts

.globl dprintf
.type dprintf,@function
dprintf:
.Ldprintf:
    make_list 16, BUFSZ
    mov r8d, edi                 /* zero extend fd; -1 in 64 bits means memory */
    mov rdx, rsi
    mov esi, BUFSZ
    lea rdi, [rsp+80]
    call .Lprint
    add rsp, 88 + BUFSZ
    ret
.size dprintf,.-dprintf

.globl sscanf
.type sscanf,@function
sscanf:
    make_list 16
    call .Lscan
    add rsp, 88
    ret
.size sscanf,.-sscanf

/* Both engines keep the format cursor in r12. Copy the integer va_list
 * fields so even a size-only pass never advances the caller's list. */
.equ GP,  -48
.equ STK, -56
.equ REG, -64
.macro enter_engine framesize,format
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, \framesize-40
    mov r12, \format
    mov eax, [rcx]
    mov [rbp+GP], eax
    mov rax, [rcx+8]
    mov [rbp+STK], rax
    mov rax, [rcx+16]
    mov [rbp+REG], rax
.endm
.macro leave_engine
    lea rsp, [rbp-40]
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.endm

/* Returns the next integer or pointer in rax. Clobbers rdx. */
.Larg:
    mov eax, [rbp+GP]
    cmp eax, 48
    jae 1f
    mov rdx, [rbp+REG]
    add dword ptr [rbp+GP], 8
    mov rax, [rdx+rax]
    ret
1:  mov rdx, [rbp+STK]
    add qword ptr [rbp+STK], 8
    mov rax, [rdx]
    ret

/* Decimal width or precision. Saturate at INT_MAX+1, consuming all digits. */
.Ldecimal:
    xor eax, eax
1:  movzx edx, byte ptr [r12]
    sub edx, '0'
    cmp edx, 9
    ja 2f
    inc r12
    test eax, eax
    js 1b
    lea rax, [rax+rax*4]
    lea rax, [rdx+rax*2]
    cmp rax, 2147483647
    jbe 1b
    mov eax, 0x80000000
    jmp 1b
2:  ret

/* Integer length modifier -> byte size in ecx (LP64). */
.Lunit:
    mov ecx, 4
    mov al, [r12]
    cmp al, 'h'
    je 1f
    cmp al, 'l'
    je 2f
    cmp al, 'j'
    je 3f
    cmp al, 'z'
    je 3f
    cmp al, 't'
    je 3f
    cmp al, 'q'
    je 3f
    ret
1:  inc r12
    shr ecx, 1
    cmp byte ptr [r12], 'h'
    jne 4f
    inc r12
    shr ecx, 1
    ret
2:  cmp byte ptr [r12+1], 'l'
    jne 3f
    inc r12
3:  inc r12
    mov ecx, 8
4:  ret

/* Store low ecx bytes of rdx at rax. */
.Lstore:
    cmp ecx, 8
    je 1f
    cmp ecx, 4
    je 2f
    cmp ecx, 2
    je 3f
    mov [rax], dl
    ret
1:  mov [rax], rdx
    ret
2:  mov [rax], edx
    ret
3:  mov [rax], dx
    ret

/* snprintf, vsnprintf, dprintf, puts. rbx: write cursor, r15: bytes
 * available (excludes NUL), r14: would-be byte count, r13d: flags.
 * A file sink stages full chunks, never an allocation sized by input. */
.equ P_FD,      -72
.equ P_BUF,     -80
.equ P_WIDTH,   -88
.equ P_PREC,    -96
.equ P_ZEROS,  -104
.equ P_SPACES, -112
.equ P_DATA,   -120
.equ P_LEN,    -128
.equ P_NHEAD,  -136
.equ P_HEAD,   -144
.equ P_UNIT,   -148
.equ P_CHAR,   -152
.equ P_END,    -160              /* digits grow down from here */
.equ P_FRAME,   224
.equ LEFT,  1
.equ PLUS,  2
.equ SPACE, 4
.equ ALT,   8
.equ ZERO,  16

.Lprint:
    enter_engine P_FRAME,rdx
    mov [rbp+P_FD], r8
    mov [rbp+P_BUF], rdi
    mov rbx, rdi
    mov r15, rsi
    xor r14d, r14d
    test r8, r8
    jns .Lp_start
    test r15, r15
    jz 1f
    dec r15
    test rbx, rbx
    jz .Lp_invalid
    mov byte ptr [rbx], 0
    jmp .Lp_start
1:  xor ebx, ebx
.Lp_start:
    test r12, r12
    jz .Lp_invalid
.Lp_next:
    mov rsi, r12
.Lp_literal:
    mov al, [r12]
    test al, al
    jz 1f
    cmp al, '%'
    je 1f
    inc r12
    jmp .Lp_literal
1:  mov rdx, r12
    sub rdx, rsi
    jz 2f
    call .Lemit
2:  cmp byte ptr [r12], 0
    je .Lp_done
    inc r12
    xor r13d, r13d
    mov qword ptr [rbp+P_PREC], -1
    mov qword ptr [rbp+P_NHEAD], 0
    mov qword ptr [rbp+P_ZEROS], 0
.Lp_flags:
    mov al, [r12]
    cmp al, '-'
    je 1f
    cmp al, '+'
    je 2f
    cmp al, ' '
    je 3f
    cmp al, '#'
    je 4f
    cmp al, '0'
    je 5f
    cmp al, 39                   /* grouping is empty in C locale */
    je 6f
    jmp .Lp_width
1:  or r13d, LEFT
    jmp 6f
2:  or r13d, PLUS
    jmp 6f
3:  or r13d, SPACE
    jmp 6f
4:  or r13d, ALT
    jmp 6f
5:  or r13d, ZERO
6:  inc r12
    jmp .Lp_flags
.Lp_width:
    cmp byte ptr [r12], '*'
    je 1f
    call .Ldecimal
    test eax, eax
    js .Lp_overflow
    jmp 2f
1:  inc r12
    call .Larg
    mov eax, eax
    test eax, eax
    jns 2f
    neg eax                      /* zero extends even |INT_MIN| */
    or r13d, LEFT
2:  mov [rbp+P_WIDTH], rax
    cmp byte ptr [r12], '.'
    jne .Lp_unit
    inc r12
    cmp byte ptr [r12], '*'
    je 3f
    call .Ldecimal
    test eax, eax
    js .Lp_overflow
    jmp 4f
3:  inc r12
    call .Larg
    mov eax, eax
    test eax, eax
    js .Lp_unit                  /* negative precision = omitted */
4:  mov [rbp+P_PREC], rax
.Lp_unit:
    call .Lunit
    mov [rbp+P_UNIT], ecx
    movzx r11d, byte ptr [r12]
    inc r12
    cmp r11b, '%'
    je .Lp_percent
    cmp r11b, 'n'
    je .Lp_count
    cmp r11b, 'c'
    je .Lp_char
    cmp r11b, 's'
    je .Lp_str
    cmp r11b, 'p'
    je .Lp_ptr
    cmp r11b, 'd'
    je .Lp_signed
    cmp r11b, 'i'
    je .Lp_signed
    cmp r11b, 'u'
    je .Lp_unsigned
    cmp r11b, 'o'
    je .Lp_unsigned
    cmp r11b, 'x'
    je .Lp_unsigned
    cmp r11b, 'X'
    je .Lp_unsigned
    jmp .Lp_invalid

.Lp_percent:
    lea rsi, [r12-1]
    mov edx, 1
    call .Lemit
    jmp .Lp_next
.Lp_count:
    call .Larg
    mov rdx, r14
    call .Lstore
    jmp .Lp_next
.Lp_char:
    cmp ecx, 4
    jne .Lp_invalid
    call .Larg
    mov [rbp+P_CHAR], al
    lea rsi, [rbp+P_CHAR]
    mov edx, 1
    jmp .Lp_text
.Lp_str:
    cmp ecx, 4
    jne .Lp_invalid
    call .Larg
    mov rsi, rax
    mov rcx, [rbp+P_PREC]
    xor edx, edx
    test rsi, rsi
    jnz 1f
    lea rsi, [rip+.Lnull]
    cmp rcx, 6                   /* don't print a partial (null) */
    jb .Lp_text
1:  cmp rdx, rcx                 /* test bound before touching source */
    je .Lp_text
    cmp byte ptr [rsi+rdx], 0
    je .Lp_text
    inc rdx
    jmp 1b
.Lp_text:
    mov [rbp+P_DATA], rsi
    mov [rbp+P_LEN], rdx
    and r13d, ~ZERO
    jmp .Lp_render

.Lp_ptr:
    call .Larg
    test rax, rax
    jnz 1f
    lea rsi, [rip+.Lnil]
    mov edx, 5
    jmp .Lp_text
1:  or r13d, ALT
    mov r11d, 'x'
    jmp .Lp_positive
.Lp_signed:
    call .Larg
    cmp ecx, 8
    je 1f
    cmp ecx, 4
    je 2f
    cmp ecx, 2
    je 3f
    movsx rax, al
    jmp 1f
2:  movsxd rax, eax
    jmp 1f
3:  movsx rax, ax
1:  test rax, rax
    jns .Lp_positive
    neg rax                      /* magnitude, including 2^63 */
    mov dl, '-'
    jmp .Lp_sign
.Lp_positive:
    mov dl, '+'
    test r13d, PLUS
    jnz .Lp_sign
    mov dl, ' '
    test r13d, SPACE
    jz .Lp_base
.Lp_sign:
    mov [rbp+P_HEAD], dl
    mov qword ptr [rbp+P_NHEAD], 1
    jmp .Lp_base
.Lp_unsigned:
    call .Larg
    cmp ecx, 8
    je .Lp_base
    cmp ecx, 4
    je 1f
    cmp ecx, 2
    je 2f
    movzx eax, al
    jmp .Lp_base
1:  mov eax, eax
    jmp .Lp_base
2:  movzx eax, ax
.Lp_base:
    lea rsi, [rip+.Llower]
    mov r10d, 10
    cmp r11b, 'o'
    je 1f
    cmp r11b, 'X'
    je 2f
    cmp r11b, 'x'
    je 3f
    jmp .Lp_digits
1:  mov r10d, 8
    jmp .Lp_digits
2:  lea rsi, [rip+.Lupper]
3:  mov r10d, 16
    test rax, rax
    jz .Lp_digits
    test r13d, ALT
    jz .Lp_digits
    mov rcx, [rbp+P_NHEAD]
    mov byte ptr [rbp+P_HEAD+rcx], '0'
    mov [rbp+P_HEAD+rcx+1], r11b
    add qword ptr [rbp+P_NHEAD], 2
.Lp_digits:
    lea rdi, [rbp+P_END]
    mov rcx, rdi
    mov r8, [rbp+P_PREC]
    test rax, rax
    jnz 1f
    test r8, r8                  /* zero with precision 0 is empty */
    jz 2f
1:  xor edx, edx
    div r10
    mov dl, [rsi+rdx]
    dec rdi
    mov [rdi], dl
    test rax, rax
    jnz 1b
2:  sub rcx, rdi
    mov [rbp+P_DATA], rdi
    mov [rbp+P_LEN], rcx
    test r8, r8
    js 3f
    and r13d, ~ZERO              /* integer precision beats zero padding */
3:  cmp r8, rcx
    jg 5f
    cmp r11b, 'o'
    jne .Lp_render
    test r13d, ALT
    jz .Lp_render
    test rcx, rcx
    jz 4f
    cmp byte ptr [rdi], '0'
    je .Lp_render
4:  lea r8, [rcx+1]              /* alternate octal needs one leading 0 */
5:  sub r8, rcx
    mov [rbp+P_ZEROS], r8

/* Emit leading spaces, sign/base, zeros, data, trailing spaces. */
.Lp_render:
    mov rax, [rbp+P_NHEAD]
    add rax, [rbp+P_ZEROS]
    add rax, [rbp+P_LEN]
    mov rdx, [rbp+P_WIDTH]
    sub rdx, rax
    ja 1f
    xor edx, edx
1:  mov [rbp+P_SPACES], rdx
    test r13d, LEFT
    jnz 3f
    test r13d, ZERO
    jz 2f
    add [rbp+P_ZEROS], rdx
    jmp 3f
2:  test rdx, rdx
    jz 3f
    call .Lspaces
3:  mov rdx, [rbp+P_NHEAD]
    test rdx, rdx
    jz 4f
    lea rsi, [rbp+P_HEAD]
    call .Lemit
4:  mov rdx, [rbp+P_ZEROS]
    test rdx, rdx
    jz 5f
    mov al, '0'
    xor esi, esi
    call .Lemit
5:  mov rdx, [rbp+P_LEN]
    mov rsi, [rbp+P_DATA]
    call .Lemit
    test r13d, LEFT
    jz .Lp_next
    mov rdx, [rbp+P_SPACES]
    call .Lspaces
    jmp .Lp_next

/* Append rdx bytes at rsi or, with rsi=0, rdx copies of al. Large
 * padding on a truncated memory destination takes constant extra time. */
.Lspaces:
    mov al, ' '
    xor esi, esi
.Lemit:
    add r14, rdx
    cmp qword ptr [rbp+P_FD], 0
    jge .Lstream
    cmp rdx, r15
    cmova rdx, r15
.Lappend:
    sub r15, rdx
    mov rcx, rdx
    mov rdi, rbx
    test rsi, rsi
    jz 1f
    rep movsb
    jmp 2f
1:  rep stosb
2:  mov rbx, rdi
    cmp r14, 2147483647
    ja .Lp_overflow
    ret
.Lstream:
    cmp r14, 2147483647
    ja .Lp_overflow
    cmp rdx, r15
    jbe .Lappend
    sub rdx, r15
    mov rcx, r15
    mov rdi, rbx
    test rsi, rsi
    jz 1f
    rep movsb
    jmp 2f
1:  rep stosb
2:  mov rbx, rdi
    push rax
    push rsi
    push rdx
    call .Lflush
    pop rdx
    pop rsi
    pop rax
    jmp .Lstream

/* Flush [base,rbx), handling short writes and EINTR. Errors unwind the
 * engine directly; its fixed rbp is shared by all these private labels. */
.Lflush:
    sub rsp, 8
    mov r15, [rbp+P_BUF]
1:  mov rdx, rbx
    sub rdx, r15
    jz 3f
    mov edi, [rbp+P_FD]
    mov rsi, r15
    call write@PLT
    test rax, rax
    js 2f
    jz .Lp_ioerror
    add r15, rax
    jmp 1b
2:  call __errno_location@PLT
    cmp dword ptr [rax], 4
    je 1b
    jmp .Lp_error
3:  mov rbx, [rbp+P_BUF]
    mov r15d, BUFSZ
    add rsp, 8
    ret

.Lp_done:
    cmp qword ptr [rbp+P_FD], 0
    jl 1f
    call .Lflush
1:  mov eax, r14d
    jmp .Lp_finish
.Lp_invalid:
    mov r13d, 22                 /* EINVAL */
    jmp .Lp_seterr
.Lp_overflow:
    mov r13d, 75                 /* EOVERFLOW */
    jmp .Lp_seterr
.Lp_ioerror:
    mov r13d, 5                  /* EIO */
.Lp_seterr:
    lea rsp, [rbp-P_FRAME]
    call __errno_location@PLT
    mov [rax], r13d
.Lp_error:
    mov eax, -1
.Lp_finish:
    cmp qword ptr [rbp+P_FD], 0
    jge 1f
    test rbx, rbx
    jz 1f
    mov byte ptr [rbx], 0
1:  leave_engine

/* sscanf. rbx=input cursor, r13d=number of assignments, r14=remaining
 * field width. r15 holds an integer magnitude or byte destination. */
.equ S_INPUT, -72
.equ S_SUPP,  -76
.equ S_UNIT,  -80
.equ S_KIND,  -84
.equ S_NEG,   -88
.equ S_INV,   -92
.equ S_SIGN,  -96
.equ S_SET,   -352              /* 256 byte scanset table */
.equ S_FRAME, 352

.Lskip:
    mov al, [rbx]
    cmp al, ' '
    je 1f
    sub al, 9
    cmp al, 4
    ja 2f
1:  inc rbx
    jmp .Lskip
2:  ret

.Lscan:
    enter_engine S_FRAME,rsi
    mov rbx, rdi
    mov [rbp+S_INPUT], rdi
    xor r13d, r13d
.Ls_next:
    mov al, [r12]
    test al, al
    jz .Ls_stop
    inc r12
    cmp al, '%'
    je .Ls_field
    cmp al, ' '
    je .Ls_ws
    lea edx, [rax-9]
    cmp dl, 4
    jbe .Ls_ws
.Ls_literal:
    cmp byte ptr [rbx], 0
    je .Ls_eof
    cmp [rbx], al
    jne .Ls_stop
    inc rbx
    jmp .Ls_next
.Ls_ws:
    call .Lskip
    jmp .Ls_next

.Ls_field:
    xor eax, eax
    cmp byte ptr [r12], '*'
    jne 1f
    inc r12
    inc eax
1:  mov [rbp+S_SUPP], eax
    call .Ldecimal
    mov r14, rax
    call .Lunit
    mov [rbp+S_UNIT], ecx
    movzx edx, byte ptr [r12]
    mov [rbp+S_KIND], edx
    inc r12
    cmp dl, 'n'
    je .Ls_count
    cmp dl, 'c'
    je .Ls_char
    test r14, r14
    jnz 2f
    mov r14d, 2147483647
2:  cmp dl, '['
    je .Ls_set
    call .Lskip
    cmp dl, '%'
    jne 3f
    mov al, '%'
    jmp .Ls_literal
3:  cmp byte ptr [rbx], 0
    je .Ls_eof
    cmp dl, 's'
    je .Ls_bytes
    mov dword ptr [rbp+S_SIGN], 0
    mov r9d, 10
    cmp dl, 'u'
    je .Ls_number
    cmp dl, 'd'
    je .Ls_signed
    cmp dl, 'i'
    je .Ls_auto
    mov r9d, 8
    cmp dl, 'o'
    je .Ls_number
    mov r9d, 16
    cmp dl, 'x'
    je .Ls_number
    cmp dl, 'X'
    je .Ls_number
    cmp dl, 'p'
    jne .Ls_stop
    mov dword ptr [rbp+S_UNIT], 8
    cmp byte ptr [rbx], '('
    jne .Ls_number
    cmp r14, 5
    jb .Ls_stop
    lea rsi, [rip+.Lnil]
    xor r15d, r15d
1:  mov al, [rbx]
    or al, 32
    cmp al, [rsi]
    jne .Ls_stop
    inc rbx
    inc rsi
    cmp byte ptr [rsi], 0
    jne 1b
    jmp .Ls_assign
.Ls_auto:
    xor r9d, r9d
.Ls_signed:
    mov dword ptr [rbp+S_SIGN], 1
.Ls_number:
    mov dword ptr [rbp+S_NEG], 0
    mov al, [rbx]
    cmp al, '+'
    je 1f
    cmp al, '-'
    jne 2f
    mov dword ptr [rbp+S_NEG], 1
1:  inc rbx
    dec r14
    jz .Ls_stop
2:  test r9, r9
    jnz 3f
    mov r9d, 10
    cmp byte ptr [rbx], '0'
    jne .Ls_accum
    mov r9d, 8
    jmp 4f
3:  cmp r9d, 16
    jne .Ls_accum
    cmp byte ptr [rbx], '0'
    jne .Ls_accum
4:  cmp r14, 2
    jb .Ls_accum
    mov al, [rbx+1]
    or al, 32
    cmp al, 'x'
    jne .Ls_accum
    mov r9d, 16
    add rbx, 2
    sub r14, 2
    jz .Ls_stop
.Ls_accum:
    mov r11, rbx                  /* at least one digit is required */
    xor r15d, r15d
    xor r10d, r10d                /* sticky magnitude overflow */
.Ls_digit:
    movzx ecx, byte ptr [rbx]
    sub ecx, '0'
    cmp ecx, 9
    jbe 1f
    movzx ecx, byte ptr [rbx]
    or ecx, 32
    sub ecx, 'a'
    cmp ecx, 5
    ja .Ls_convert
    add ecx, 10
1:  cmp ecx, r9d
    jae .Ls_convert
    mov rax, r15
    mul r9
    test rdx, rdx
    jnz 2f
    add rax, rcx
    jnc 3f
2:  mov r10d, 1
3:  mov r15, rax
    inc rbx
    dec r14
    jnz .Ls_digit
.Ls_convert:
    cmp rbx, r11
    je .Ls_stop
    /* Match the LP64 strtol/strtoul range before narrowing. */
    cmp dword ptr [rbp+S_SIGN], 0
    je 2f
    mov rax, 0x7fffffffffffffff
    cmp dword ptr [rbp+S_NEG], 0
    je 1f
    inc rax
1:  test r10d, r10d
    jnz .Ls_range
    cmp r15, rax
    jbe 3f
    jmp .Ls_range
2:  mov rax, -1
    test r10d, r10d
    jnz .Ls_range
3:  cmp dword ptr [rbp+S_NEG], 0
    je .Ls_assign
    neg r15
    jmp .Ls_assign
.Ls_range:
    mov r15, rax
    call __errno_location@PLT
    mov dword ptr [rax], 34       /* ERANGE */
.Ls_assign:
    cmp dword ptr [rbp+S_SUPP], 0
    jne .Ls_next
    inc r13d
    jmp .Ls_write
.Ls_count:
    cmp dword ptr [rbp+S_SUPP], 0
    jne .Ls_next
    mov r15, rbx
    sub r15, [rbp+S_INPUT]
.Ls_write:
    call .Larg
    mov ecx, [rbp+S_UNIT]
    mov rdx, r15
    call .Lstore
    jmp .Ls_next

/* %[...]: ] is literal at the beginning, a-b denotes an ascending byte
 * interval, and an initial ^ inverts membership. */
.Ls_set:
    lea rdi, [rbp+S_SET]
    mov ecx, 256
    xor eax, eax
    rep stosb
    cmp byte ptr [r12], '^'
    jne 1f
    inc eax
    inc r12
1:  mov [rbp+S_INV], eax
    movzx eax, byte ptr [r12]
    test al, al
    jz .Ls_stop
.Ls_mark:
    mov byte ptr [rbp+S_SET+rax], 1
    inc r12
.Ls_setloop:
    movzx eax, byte ptr [r12]
    test al, al
    jz .Ls_stop
    cmp al, ']'
    je .Ls_setend
    cmp al, '-'
    jne .Ls_mark
    movzx edx, byte ptr [r12+1]
    cmp dl, ']'
    je .Ls_mark
    movzx ecx, byte ptr [r12-1]
    cmp edx, ecx
    jb .Ls_mark
1:  mov byte ptr [rbp+S_SET+rcx], 1
    inc ecx
    cmp ecx, edx
    jbe 1b
    add r12, 2
    jmp .Ls_setloop
.Ls_setend:
    inc r12
    jmp .Ls_bytes
.Ls_char:
    test r14, r14
    jnz .Ls_bytes
    inc r14
.Ls_bytes:
    cmp dword ptr [rbp+S_UNIT], 4
    jne .Ls_stop                 /* no wide-character conversions */
    cmp byte ptr [rbx], 0
    je .Ls_eof
    xor r15d, r15d
    cmp dword ptr [rbp+S_SUPP], 0
    jne 1f
    call .Larg
    mov r15, rax
1:  mov r11, rbx
    mov ecx, [rbp+S_KIND]
.Ls_byte:
    movzx eax, byte ptr [rbx]
    test al, al
    jz .Ls_byte_end
    cmp cl, 'c'
    je .Ls_copy
    cmp cl, 's'
    jne 1f
    cmp al, ' '
    je .Ls_byte_end
    lea edx, [rax-9]
    cmp dl, 4
    jbe .Ls_byte_end
    jmp .Ls_copy
1:  mov dl, [rbp+S_SET+rax]
    cmp dl, [rbp+S_INV]
    je .Ls_byte_end
.Ls_copy:
    test r15, r15
    jz 1f
    mov [r15], al
    inc r15
1:  inc rbx
    dec r14
    jnz .Ls_byte
.Ls_byte_end:
    cmp cl, 'c'
    jne 1f
    test r14, r14                /* %c requires its full width */
    jnz .Ls_eof
    jmp 2f
1:  cmp rbx, r11
    je .Ls_stop
    test r15, r15
    jz .Ls_next
    mov byte ptr [r15], 0
2:  test r15, r15
    jz .Ls_next
    inc r13d
    jmp .Ls_next

.Ls_eof:
    test r13d, r13d
    jnz .Ls_stop
    dec r13d
.Ls_stop:
    mov eax, r13d
    leave_engine

.section .note.GNU-stack,"",@progbits
