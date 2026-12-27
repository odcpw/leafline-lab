/* Container and public ABI for the reader. All input ranges half-open. */
.intel_syntax noprefix

.equ CAN_W,    0
.equ CAN_H,    4
.equ W,        8
.equ H,       12
.equ XPOS,    16
.equ YPOS,    20
.equ RAW,     24
.equ RAWLEN,  32
.equ ALPH,    40
.equ ALEN,    48
.equ ISL,     56
.equ STATE,   60          /* 0 plain, 1 still, 2 after ANIM, 3 in ANMF, 4 before ANIM */
.equ DESC,    64

.text
/* Parse(data,size,descriptor,info_only). Never recurse into unbounded containers. */
.type .Lparse,@function
.Lparse:
    pxor xmm0, xmm0
    movups [rdx], xmm0
    movups [rdx+16], xmm0
    movups [rdx+32], xmm0
    movups [rdx+48], xmm0
    test rdi, rdi
    jz .Lbad
    cmp rsi, 12
    jb .Lbad
    add rsi, rdi
    jc .Lbad
    mov r10, rsi                          /* declared end; rsi is accessible end */
    cmp dword ptr [rdi], 0x46464952            /* RIFF */
    jne .Lbare
    cmp dword ptr [rdi+8], 0x50424557          /* WEBP */
    jne .Lbad
    mov eax, [rdi+4]
    cmp eax, 12
    jb .Lbad
    cmp eax, -10
    ja .Lbad
    add rax, 8
    add rax, rdi
    jc .Lbad
    mov r10, rax
    cmp rax, rsi
    jbe .LriffEnd
    test ecx, ecx                         /* only probing accepts a partial RIFF */
    jz .Lbad
    mov rax, rsi
.LriffEnd:
    mov rsi, rax
    add rdi, 12
    sub rax, rdi
    cmp rax, 8
    jb .Lbad
    cmp dword ptr [rdi], 0x20385056
    je .Lchunk
    cmp dword ptr [rdi], 0x4c385056
    je .Lchunk
    cmp dword ptr [rdi], 0x58385056            /* VP8X */
    jne .Lbad
    cmp dword ptr [rdi+4], 10
    jne .Lbad
    cmp rax, 18
    jb .Lbad
    mov eax, [rdi+11]
    shr eax, 8
    inc eax
    mov [rdx+CAN_W], eax
    mov r8d, [rdi+14]
    shr r8d, 8
    inc r8d
    mov [rdx+CAN_H], r8d
    imul rax, r8
    shr rax, 32
    jnz .Lbad
    mov dword ptr [rdx+STATE], 1
    test byte ptr [rdi+8], 2
    jz .Lstill
    mov dword ptr [rdx+STATE], 4
    test ecx, ecx
    jnz .Lgood
.Lstill:
    add rdi, 18
    jmp .Lchunk
.Lpartial:
    test ecx, ecx
    jz .Lbad
    cmp dword ptr [rdx+STATE], 1
    je .Lgood
    jmp .Lbad
.Lbare:
    mov eax, [rdi]
    cmp eax, 0x20385056
    je .Lchunk
    cmp eax, 0x4c385056
    je .Lchunk
    cmp eax, 0x48504c41
    je .Lchunk
    mov r8, rsi
    sub r8, rdi
    cmp al, 0x2f
    je .Llossless
    jmp .Llossy
.Lchunk:
    mov rax, rsi
    sub rax, rdi
    cmp rax, 8
    jb .Lpartial
    sub rax, 8
    mov r8d, [rdi+4]
    lea r9, [r8+1]
    and r9, -2
    cmp r9, rax
    jbe .Lcomplete
    test ecx, ecx
    jz .Lbad
    mov rax, r10
    sub rax, rdi
    sub rax, 8
    cmp r8, rax
    ja .Lbad
    mov eax, [rdi]
    add rdi, 8
    cmp eax, 0x20385056
    je .Llossy
    cmp eax, 0x4c385056
    je .Llossless
    jmp .Lpartial
.Lcomplete:
    mov eax, [rdi]
    add rdi, 8
    cmp eax, 0x4d494e41                  /* ANIM */
    je .Lanim
    cmp eax, 0x464d4e41                  /* ANMF */
    je .Lframe
    cmp eax, 0x20385056                  /* VP8 */
    je .Llossy
    cmp eax, 0x4c385056                  /* VP8L */
    je .Llossless
    cmp eax, 0x58385056
    je .Lbad
    cmp eax, 0x48504c41                  /* ALPH */
    jne .Lskip
    cmp qword ptr [rdx+ALPH], 0
    jne .Lbad
    cmp r8, 1
    jbe .Lbad
    mov [rdx+ALPH], rdi
    mov [rdx+ALEN], r8
.Lskip:
    add rdi, r9
    jmp .Lchunk
.Lanim:
    cmp dword ptr [rdx+STATE], 4
    jne .Lbad
    cmp r8, 6
    jb .Lbad
    mov dword ptr [rdx+STATE], 2
    jmp .Lskip
.Lframe:
    cmp dword ptr [rdx+STATE], 2
    jne .Lbad
    cmp qword ptr [rdx+ALPH], 0
    jne .Lbad
    cmp r8, 24
    jb .Lbad
    mov dword ptr [rdx+STATE], 3
    mov eax, [rdi]
    and eax, 0xffffff
    add eax, eax
    mov [rdx+XPOS], eax
    mov r9d, [rdi+6]
    and r9d, 0xffffff
    inc r9d
    mov [rdx+W], r9d
    add eax, r9d
    cmp eax, [rdx+CAN_W]
    ja .Lbad
    mov eax, [rdi+3]
    and eax, 0xffffff
    add eax, eax
    mov [rdx+YPOS], eax
    mov r9d, [rdi+9]
    and r9d, 0xffffff
    inc r9d
    mov [rdx+H], r9d
    add eax, r9d
    cmp eax, [rdx+CAN_H]
    ja .Lbad
    lea rsi, [rdi+r8]
    add rdi, 16
    jmp .Lchunk
.Llossless:
    cmp qword ptr [rdx+ALPH], 0
    jne .Lbad
    cmp r8, 5
    jb .Lbad
    mov rax, rsi
    sub rax, rdi
    cmp rax, 5
    jb .Lpartial
    cmp byte ptr [rdi], 0x2f
    jne .Lbad
    mov eax, [rdi+1]
    test eax, 0xe0000000                /* version */
    jnz .Lbad
    mov r9d, eax
    shr r9d, 14
    and r9d, 0x3fff
    and eax, 0x3fff
    inc eax
    inc r9d
    mov dword ptr [rdx+ISL], 1
    jmp .Lshape
.Llossy:
    cmp r8, 10
    jb .Lbad
    mov rax, rsi
    sub rax, rdi
    cmp rax, 10
    jb .Lpartial
    mov eax, [rdi]
    mov r9d, eax
    and r9d, 0x19                      /* displayed keyframe, profiles 0..3 */
    cmp r9d, 0x10
    jne .Lbad
    shl eax, 8
    shr eax, 13
    inc eax                              /* probe: partition length < chunk size */
    test ecx, ecx
    jnz .LcheckSize
    add eax, 9                           /* decode requires the entire partition */
.LcheckSize:
    cmp rax, r8
    ja .Lbad
    mov eax, [rdi+2]
    shr eax, 8
    cmp eax, 0x2a019d
    jne .Lbad
    movzx eax, word ptr [rdi+6]
    and eax, 0x3fff
    jz .Lbad
    movzx r9d, word ptr [rdi+8]
    and r9d, 0x3fff
    jz .Lbad
.Lshape:
    mov [rdx+RAW], rdi
    mov [rdx+RAWLEN], r8
    cmp dword ptr [rdx+STATE], 3
    je .Lsubrect
    cmp dword ptr [rdx+STATE], 2
    jae .Lbad
    cmp dword ptr [rdx+STATE], 0
    je .Lsetcanvas
    cmp eax, [rdx+CAN_W]
    jne .Lbad
    cmp r9d, [rdx+CAN_H]
    jne .Lbad
.Lsetcanvas:
    mov [rdx+CAN_W], eax
    mov [rdx+CAN_H], r9d
    mov [rdx+W], eax
    mov [rdx+H], r9d
    jmp .Lgood
.Lsubrect:
    cmp eax, [rdx+W]
    jne .Lbad
    cmp r9d, [rdx+H]
    jne .Lbad
.Lgood:
    mov eax, 1
    ret
.Lbad:
    xor eax, eax
    ret
.size .Lparse,.-.Lparse

.globl WebPGetInfo
.type WebPGetInfo,@function
WebPGetInfo:
    sub rsp, DESC+8
    mov [rsp+DESC], rdx
    mov r11, rcx                        /* parse preserves r11 */
    mov rdx, rsp
    mov ecx, 1
    call .Lparse
    test eax, eax
    jz .LinfoEnd
    mov r10, [rsp+DESC]
    test r10, r10
    jz .LinfoH
    mov edx, [rsp+CAN_W]
    mov [r10], edx
.LinfoH:
    test r11, r11
    jz .LinfoEnd
    mov edx, [rsp+CAN_H]
    mov [r11], edx
.LinfoEnd:
    add rsp, DESC+8
    ret
.size WebPGetInfo,.-WebPGetInfo

.globl WebPDecodeRGBAInto
.type WebPDecodeRGBAInto,@function
WebPDecodeRGBAInto:
    push rbx
    push r12
    push r13
    sub rsp, DESC
    mov rbx, rdx
    mov r12, rcx
    mov r13d, r8d
    test rbx, rbx
    jz .Lfail
    mov rdx, rsp
    xor ecx, ecx
    call .Lparse
    test eax, eax
    jz .Lfail
    mov eax, [rsp+CAN_W]
    mov edx, [rsp+CAN_H]
    imul rdx, rax
    cmp rdx, 16777216                   /* reader ART_PIXELS */
    ja .Lfail
    shl eax, 2
    cmp r13d, eax
    jl .Lfail
    mov edx, [rsp+CAN_H]
    dec edx
    imul rdx, r13
    add rdx, rax
    cmp rdx, r12
    ja .Lfail
    add rdx, rbx
    jc .Lfail
    mov r12, rbx
    cmp dword ptr [rsp+STATE], 3
    jne .Lpayload
    /* Animation frame 0 is composited over transparent black, not ANIM.bg. */
    xor eax, eax
    mov edx, [rsp+CAN_H]
.Lclear:
    mov rdi, r12
    mov ecx, [rsp+CAN_W]
    rep stosd
    add r12, r13
    dec edx
    jnz .Lclear
    mov eax, [rsp+YPOS]
    imul rax, r13
    mov edx, [rsp+XPOS]
    lea r12, [rax+rdx*4]
    add r12, rbx
.Lpayload:
    mov rdi, [rsp+RAW]
    mov rsi, [rsp+RAWLEN]
    mov rdx, r12
    mov ecx, r13d
    mov r8d, [rsp+W]
    mov r9d, [rsp+H]
    cmp dword ptr [rsp+ISL], 0
    jz .Lvp8
    call aed_vp8l_decode@PLT
    jmp .Lcheck
.Lvp8:
    call aed_webp_vp8@PLT
    test eax, eax
    jz .Lfail
    cmp qword ptr [rsp+ALPH], 0
    je .Ldone
    mov rdi, rsp
    mov rsi, r12
    mov edx, r13d
    call .Lalpha
.Lcheck:
    test eax, eax
    jnz .Ldone
.Lfail:
    xor ebx, ebx
.Ldone:
    mov rax, rbx
    add rsp, DESC
    pop r13
    pop r12
    pop rbx
    ret
.size WebPDecodeRGBAInto,.-WebPDecodeRGBAInto

/* ALPH compressed data is a headerless VP8L bitstream; its green channel
 * encodes the alpha residuals. Decode to a private temporary, then predict
 * in-place on the destination alpha, leaving color channels untouched. */
.type .Lalpha,@function
.Lalpha:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov rbp, rdi
    mov rbx, rsi
    mov r12d, edx
    xor r15d, r15d
    mov rsi, [rbp+ALPH]
    movzx r13d, byte ptr [rsi]
    test r13b, 0xe2                     /* reserved, preprocessing >1, method >1 */
    jnz .LalphaBad
    inc rsi
    mov rdx, [rbp+ALEN]
    dec rdx
    mov eax, [rbp+W]
    imul eax, [rbp+H]
    mov r14d, 1
    test r13b, 1
    jz .LrawAlpha
    cmp rdx, 67108864
    ja .LalphaBad
    lea edi, [rax*4]
    mov [rsp], rdi
    add rdi, rdx
    add rdi, 5
    call malloc@PLT
    test rax, rax
    jz .LalphaBad
    mov r15, rax
    add rax, [rsp]
    mov [rsp+8], rax
    mov byte ptr [rax], 0x2f
    mov edx, [rbp+H]
    dec edx
    shl edx, 14
    add edx, [rbp+W]
    dec edx
    mov [rax+1], edx
    lea rdi, [rax+5]
    mov rsi, [rbp+ALPH]
    inc rsi
    mov rdx, [rbp+ALEN]
    dec rdx
    call memcpy@PLT
    mov rdi, [rsp+8]
    mov rsi, [rbp+ALEN]
    add rsi, 4
    mov rdx, r15
    mov r8d, [rbp+W]
    mov r9d, [rbp+H]
    lea ecx, [r8*4]
    call aed_vp8l_decode@PLT
    test eax, eax
    jz .LalphaBad
    lea rsi, [r15+1]
    mov r14d, 4
    jmp .Lunfilter
.LrawAlpha:
    cmp rdx, rax
    jb .LalphaBad
.Lunfilter:
    shr r13d, 2
    and r13d, 3
    xor r8d, r8d                         /* row */
    add rbx, 3
.Larow:
    xor r9d, r9d                         /* col */
    mov r10, rbx
    sub r10, r12                         /* previous row, used only if row!=0 */
.Lapixel:
    movzx eax, byte ptr [rsi]
    test r13d, r13d
    jz .Lastore
    test r8d, r8d
    jz .Lafirst
    test r9d, r9d
    jz .Latop
    cmp r13d, 2
    jb .Laleft
    je .Latop
    movzx edx, byte ptr [rbx+r9*4-4]
    movzx ecx, byte ptr [r10+r9*4]
    add edx, ecx
    movzx ecx, byte ptr [r10+r9*4-4]
    sub edx, ecx
    xor ecx, ecx
    test edx, edx
    cmovs edx, ecx
    mov ecx, 255
    cmp edx, ecx
    cmova edx, ecx
    add eax, edx
    jmp .Lastore
.Latop:
    add al, [r10+r9*4]
    jmp .Lastore
.Lafirst:
    test r9d, r9d
    jz .Lastore
.Laleft:
    add al, [rbx+r9*4-4]
.Lastore:
    mov [rbx+r9*4], al
    add rsi, r14
    inc r9d
    cmp r9d, [rbp+W]
    jb .Lapixel
    add rbx, r12
    inc r8d
    cmp r8d, [rbp+H]
    jb .Larow
    mov ebx, 1
    jmp .LalphaExit
.LalphaBad:
    xor ebx, ebx
.LalphaExit:
    mov rdi, r15
    call free@PLT
    mov eax, ebx
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.size .Lalpha,.-.Lalpha
.section .note.GNU-stack,"",@progbits
