.section .rodata
/* x0, y0, log2(delta x), log2(delta y) for Adam7 and noninterlaced */
.Lpasses:
    .byte 0,0,3,3, 4,0,3,3, 0,4,2,3, 2,0,2,2
    .byte 0,2,1,2, 1,0,1,1, 0,1,0,1, 0,0,0,0
.text

/* Layout is used both to budget the inflate and to walk its output.
 * ceil((dimension - start) / step), including passes absent in tiny images.
 * rbx = control, r14d = pass; return eax columns, edx rows, ecx bytes/row,
 * r8 = geometry. All extents here are bounded by MAX_EDGE. */
.Llayout:
    lea r8, [rip+.Lpasses]
    lea r8, [r8+r14*4]
    movzx ecx, byte ptr [r8+2]
    movzx esi, byte ptr [r8]
    mov eax, 1
    shl eax, cl
    dec eax
    add eax, [rbx+C_w]
    sub eax, esi
    shr eax, cl
    movzx ecx, byte ptr [r8+3]
    movzx esi, byte ptr [r8+1]
    mov edx, 1
    shl edx, cl
    dec edx
    add edx, [rbx+C_h]
    sub edx, esi
    shr edx, cl
    mov ecx, [rbx+C_bits]
    imul ecx, eax
    add ecx, 7
    shr ecx, 3
    ret

.globl png_image_finish_read
.type png_image_finish_read,@function
png_image_finish_read:
    test rdi, rdi
    jz .Lzero
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 80
    mov r12, rdi
    mov rbx, [rdi]
    mov qword ptr [rsp+8], 0
    mov [rsp+72], r8
    test rbx, rbx
    jz .Lr_args
    cmp dword ptr [rdi+I_version], 1
    jne .Lr_args
    mov rax, [rdi+I_width]
    cmp rax, [rbx+C_w]
    jne .Lr_args
    mov rsi, rdx
    mov edx, ecx
    call .Lrows
    test rax, rax
    jz .Lr_args
    mov r13, rax
    mov [rsp], rdx
    mov eax, [r12+I_format]
    mov [rbx+C_out], eax
    test al, 8
    jz .Lr_direct
    cmp dword ptr [rbx+C_type], 3
    jne .Lr_args
    cmp qword ptr [rsp+72], 0
    je .Lr_args
    mov edx, [rbx+C_plte]
    cmp [r12+I_entries], edx
    jb .Lr_args
.Lr_direct:
    /* Require lossless channel expansion; no silent alpha/color removal. */
    test al, 2
    jnz 1f
    test dword ptr [rbx+C_type], 2
    jnz .Lr_args
1:  test al, 1
    jnz 2f
    test dword ptr [rbx+C_type], 4
    jnz .Lr_args
    cmp dword ptr [rbx+C_trns], 0
    jne .Lr_args
2:  mov r14d, [rbx+C_start]
    xor r15d, r15d
.Lr_measure:
    call .Llayout
    test eax, eax
    jz 1f
    inc ecx                                /* filter byte */
    imul ecx, edx
    add r15d, ecx
1:  inc r14d
    cmp r14d, [rbx+C_end]
    jbe .Lr_measure
    mov rdi, r15
    call malloc@PLT
    test rax, rax
    jz .Lr_alloc
    mov [rsp+8], rax
    mov [rsp+16], r15
    mov rcx, [rbx+C_zlen]
    mov [rsp+24], rcx
    mov rdi, rax
    lea rsi, [rsp+16]
    lea rdx, [rbx+C_data]
    lea rcx, [rsp+24]
    call az_uncompress2@PLT
    test eax, eax
    jnz .Lr_bad
    cmp [rsp+16], r15
    jne .Lr_bad
    mov rcx, [rbx+C_zlen]
    cmp [rsp+24], rcx
    jne .Lr_bad
    call .Lcolors
    test dword ptr [rbx+C_out], 8
    jz 1f
    mov rdi, [rsp+72]
    call .Lr_palette
1:  mov r15, [rsp+8]
    mov r14d, [rbx+C_start]
.Lr_pass:
    call .Llayout
    test eax, eax
    jz .Lr_next
    test edx, edx
    jz .Lr_next
    mov [rsp+32], ecx
    mov [rsp+36], eax
    mov [rsp+40], edx
    mov edi, [rbx+C_out]
    test dil, 8
    jz 1f
    xor edi, edi
1:  and edi, 3
    inc edi
    movzx eax, byte ptr [r8]
    imul eax, edi
    movzx ecx, byte ptr [r8+2]
    shl edi, cl
    mov [rsp+44], edi                      /* step between columns */
    movzx edx, byte ptr [r8+1]
    imul rdx, [rsp]
    add rax, r13
    add rax, rdx
    mov [rsp+48], rax
    mov rax, [rsp]
    movzx ecx, byte ptr [r8+3]
    shl rax, cl
    mov [rsp+56], rax                      /* step between rows */
    mov qword ptr [rsp+64], 0
.Lr_row:
    movzx r8d, byte ptr [r15]
    cmp r8d, 4
    ja .Lr_bad
    inc r15
    test r8d, r8d
    jz .Lr_emit
    mov rdi, r15
    mov rsi, [rsp+64]
    mov edx, [rsp+32]
    mov ecx, [rbx+C_bpp]
    call .Lunfilter
.Lr_emit:
    mov rsi, r15
    mov rdx, [rsp+48]
    mov ecx, [rsp+36]
    mov r8d, [rsp+44]
    call .Lpixels
    test eax, eax
    jz .Lr_bad
    mov [rsp+64], r15
    mov eax, [rsp+32]
    add r15, rax
    mov rax, [rsp+56]
    add [rsp+48], rax
    dec dword ptr [rsp+40]
    jnz .Lr_row
.Lr_next:
    inc r14d
    cmp r14d, [rbx+C_end]
    jbe .Lr_pass
    mov eax, 1
    jmp .Lr_done
.Lr_alloc:
    lea rsi, [rip+.Lalloc]
    jmp .Lr_error
.Lr_args:
    lea rsi, [rip+.Largs]
    jmp .Lr_error
.Lr_bad:
    lea rsi, [rip+.Ldata]
.Lr_error:
    mov rdi, r12
    call .Lerror
.Lr_done:
    mov r13d, eax
    mov rdi, [rsp+8]
    call free@PLT
    mov rdi, r12
    call png_image_free@PLT
    mov eax, r13d
    add rsp, 80
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size png_image_finish_read,.-png_image_finish_read

/* In-place reconstruction. rdi row, rsi above (or NULL), edx row length,
 * ecx rounded bytes/pixel, r8d filter number. First pixel always complete. */
.Lunfilter:
    cmp r8d, 1
    je .Lsub
    cmp r8d, 2
    je .Lup
    cmp r8d, 3
    je .Lavg
    test rsi, rsi
    jnz .Lpaeth
    /* Paeth with the upper row zero reduces to Sub. */
.Lsub:
    mov eax, ecx
    sub edx, ecx
    jz .Lf_ret
    lea rsi, [rdi+rax]
    xor eax, eax
1:  mov cl, [rdi+rax]
    add [rsi+rax], cl
    inc eax
    cmp eax, edx
    jb 1b
.Lf_ret:
    ret
.Lup:
    test rsi, rsi
    jz .Lf_ret
    xor eax, eax
    cmp edx, 16
    jb 2f
1:  movdqu xmm0, [rdi+rax]
    movdqu xmm1, [rsi+rax]
    paddb xmm0, xmm1
    movdqu [rdi+rax], xmm0
    add eax, 16
    sub edx, 16
    cmp edx, 16
    jae 1b
    test edx, edx
    jz .Lf_ret
2:  mov cl, [rsi+rax]
    add [rdi+rax], cl
    inc eax
    dec edx
    jnz 2b
    ret
.Lavg:
    xor eax, eax
    test rsi, rsi
    jz .Lhalf
1:  movzx r9d, byte ptr [rsi+rax]
    shr r9d, 1
    add [rdi+rax], r9b
    inc eax
    cmp eax, ecx
    jb 1b
    sub edx, ecx
    jz .Lf_ret
    add rsi, rcx
    lea r8, [rdi+rcx]
    xor eax, eax
2:  movzx ecx, byte ptr [rdi+rax]
    movzx r9d, byte ptr [rsi+rax]
    add ecx, r9d
    shr ecx, 1
    add [r8+rax], cl
    inc eax
    cmp eax, edx
    jb 2b
    ret
.Lhalf:
    sub edx, ecx
    jz .Lf_ret
    lea rsi, [rdi+rcx]
1:  mov cl, [rdi+rax]
    shr cl, 1
    add [rsi+rax], cl
    inc eax
    cmp eax, edx
    jb 1b
    ret
.Lpaeth:
    /* With left=upper-left=0 the predictor returns above. */
    xor eax, eax
1:  mov r8b, [rsi+rax]
    add [rdi+rax], r8b
    inc eax
    cmp eax, ecx
    jb 1b
    sub edx, ecx
    jz .Lf_ret
    push rbx
    push rbp
    push r12
    push r13
    lea r11, [rdi+rcx]
    lea r12, [rsi+rcx]
    xor eax, eax
2:  movzx ebx, byte ptr [rdi+rax]          /* L */
    movzx ebp, byte ptr [r12+rax]          /* U */
    movzx ecx, byte ptr [rsi+rax]          /* D (diagonal) */
    mov r8d, ebp
    sub r8d, ecx
    mov r9d, ebx
    sub r9d, ecx
    lea r10d, [r8+r9]
    .irp diff,r8d,r9d,r10d
    mov r13d, \diff
    neg \diff
    cmovs \diff, r13d
    .endr
    cmp r8d, r9d                           /* |U-D|, |L-D|, |U+L-2D| */
    cmova ebx, ebp
    cmova r8d, r9d
    cmp r8d, r10d
    cmova ebx, ecx
    add [r11+rax], bl
    inc eax
    cmp eax, edx
    jb 2b
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
