/* Write a single IDAT zlib stream; compression and exact dimension checks
 * precede any stores to the caller's memory. Length queries and writes take
 * the same path, including the same compressor policy. */
.section .rodata
.Lct: .byte 0,4,2,6
.text
.globl png_image_write_to_memory
.type png_image_write_to_memory,@function
png_image_write_to_memory:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 48
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    xor r14d, r14d
    xor r15d, r15d
    test r13, r13
    jz .Lw_args
    test r12, r12
    jnz 1f
    mov qword ptr [r13], 0
1:  test rbx, rbx
    jz .Lw_args
    cmp dword ptr [rbx+I_version], 1
    jne .Lw_args
    cmp qword ptr [rbx], 0
    jne .Lw_args
    mov rsi, r8
    mov edx, r9d
    call .Lrows
    test rax, rax
    jz .Lw_args
    mov [rsp+16], rax
    mov [rsp+24], rdx
    imul ecx, [rbx+I_width]
    mov dword ptr [rsp+40], 8              /* file depth */
    mov dword ptr [rsp+44], 0              /* PLTE + tRNS byte count */
    test dword ptr [rbx+I_format], 8
    jz .Lw_row_len
    cmp qword ptr [rsp+96], 0              /* seventh argument: colormap */
    je .Lw_args
    mov eax, [rbx+I_entries]
    lea edx, [rax-1]
    cmp edx, 255
    ja .Lw_args
    lea edx, [rax+rax*2+12]
    test dword ptr [rbx+I_format], 1
    jz 1f
    lea edx, [rdx+rax+12]
1:  mov [rsp+44], edx
    mov edx, 1
    cmp eax, 2
    jbe .Lw_depth
    mov edx, 2
    cmp eax, 4
    jbe .Lw_depth
    mov edx, 4
    cmp eax, 16
    jbe .Lw_depth
    mov edx, 8
.Lw_depth:
    mov [rsp+40], edx
    imul ecx, edx
    add ecx, 7
    shr ecx, 3
.Lw_row_len:
    inc ecx
    imul ecx, [rbx+I_height]
    mov [rsp], rcx
    mov edi, ecx
    call malloc@PLT
    test rax, rax
    jz .Lw_alloc
    mov r14, rax
    mov rdi, rax
    mov rsi, [rsp+16]
    mov rdx, [rsp+24]
    test dword ptr [rbx+I_format], 8
    jz .Lw_direct
    mov r8d, [rsp+40]
    call .Lw_indices
    test eax, eax
    jz .Lw_args
    jmp .Lw_compress
.Lw_direct:
    call .Lw_filter
.Lw_compress:
    mov rdi, [rsp]
    call az_compressBound@PLT
    mov [rsp+8], rax
    mov edi, [rsp+44]
    lea rdi, [rdi+rax+73]
    call malloc@PLT
    test rax, rax
    jz .Lw_alloc
    mov r15, rax
    mov edi, [rsp+44]
    add edi, 54
    test dword ptr [rbx+I_flags], 1
    jz 1f
    add edi, 3                            /* gAMA rather than sRGB */
1:  mov [rsp+32], rdi
    add rdi, r15
    lea rsi, [rsp+8]
    mov rdx, r14
    mov rcx, [rsp]
    mov r8d, 6
    test dword ptr [rbx+I_flags], 2
    jz 2f
    mov r8d, 1
2:  call az_compress2@PLT
    test eax, eax
    jnz .Lw_zfail
    mov rax, [rsp+8]
    add rax, [rsp+32]
    add rax, 16
    mov rcx, [r13]
    mov [r13], rax
    test r12, r12
    jz .Lw_success
    cmp rcx, rax
    jb .Lw_small

    mov rax, SIGNATURE
    mov [r15], rax
    mov eax, [rbx+I_width]
    bswap eax
    mov [r15+16], eax
    mov eax, [rbx+I_height]
    bswap eax
    mov [r15+20], eax
    mov eax, [rsp+40]
    mov [r15+24], al
    mov eax, 3
    test dword ptr [rbx+I_format], 8
    jnz .Lw_type
    and eax, [rbx+I_format]
    lea rcx, [rip+.Lct]
    movzx eax, byte ptr [rcx+rax]
.Lw_type:
    mov [r15+25], eax                      /* also compression/filter/interlace */
    lea rdi, [r15+8]
    mov esi, K_IHDR
    mov edx, 13
    call .Lw_chunk
    mov rdi, rax
    mov esi, K_sRGB
    mov edx, 1
    mov byte ptr [rdi+8], 0
    test dword ptr [rbx+I_flags], 1
    jz 3f
    mov esi, K_gAMA
    mov edx, 4
    mov dword ptr [rdi+8], 0x8fb10000     /* 45455, network order */
3:  call .Lw_chunk
    test dword ptr [rbx+I_format], 8
    jz 4f
    mov rdi, rax
    mov rsi, [rsp+96]
    call .Lw_palette
4:  mov rdi, rax
    mov esi, K_IDAT
    mov edx, [rsp+8]
    call .Lw_chunk
    mov rdi, rax
    mov esi, K_IEND
    xor edx, edx
    call .Lw_chunk
    mov rdi, r12
    mov rsi, r15
    mov rdx, [r13]
    call memcpy@PLT
.Lw_success:
    mov dword ptr [rbx+I_error], 0
    mov byte ptr [rbx+I_message], 0
    mov eax, 1
    jmp .Lw_done
.Lw_args:
    lea rsi, [rip+.Largs]
    jmp .Lw_error
.Lw_alloc:
    lea rsi, [rip+.Lalloc]
    jmp .Lw_error
.Lw_zfail:
    lea rsi, [rip+.Lzfail]
    jmp .Lw_error
.Lw_small:
    lea rsi, [rip+.Lsmall]
.Lw_error:
    mov rdi, rbx
    call .Lerror
.Lw_done:
    mov ebx, eax
    mov rdi, r15
    call free@PLT
    mov rdi, r14
    call free@PLT
    mov eax, ebx
    add rsp, 48
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size png_image_write_to_memory,.-png_image_write_to_memory

/* Write the length, type and CRC around an already prepared payload. */
.Lw_chunk:
    mov eax, edx
    bswap eax
    mov [rdi], eax
    mov [rdi+4], esi
    lea rax, [rdi+rdx+8]
    push rax
    lea rsi, [rdi+4]
    xor edi, edi
    add edx, 4
    call az_crc32@PLT
    pop rdi
    bswap eax
    mov [rdi], eax
    lea rax, [rdi+4]
    ret

/* Byte order normalization and optional Sub filtering. rbx image, rdi
 * uncompressed stream, rsi first input row, rdx signed input pitch. */
.Lw_filter:
    mov r8d, [rbx+I_format]
    mov r9d, r8d
    and r9d, 3
    inc r9d
    mov r10d, [rbx+I_width]
    imul r10d, r9d
    mov r11d, [rbx+I_height]
    sub rdx, r10
.Lw_row:
    mov byte ptr [rdi], 0
    inc rdi
    test r8b, 48
    jnz .Lw_swap
    mov ecx, r10d
    rep movsb
    jmp .Lw_predict
.Lw_swap:
    mov ecx, [rbx+I_width]
    cmp r9d, 3
    je .Lw_bgr
    jb .Lw_ag
    /* Cairo BGRA: exchange adjacent words, selecting only their low
       bytes so that green and alpha stay in place. Stop at row end. */
    test r8b, 32
    jnz .Lw_four
    cmp ecx, 4
    jb .Lw_four
    pcmpeqd xmm2, xmm2
    psrlw xmm2, 8
.Lw_bgra:
    movdqu xmm0, [rsi]
    pshuflw xmm1, xmm0, 0xb1
    pshufhw xmm1, xmm1, 0xb1
    pxor xmm1, xmm0
    pand xmm1, xmm2
    pxor xmm0, xmm1
    movdqu [rdi], xmm0
    add rsi, 16
    add rdi, 16
    sub ecx, 4
    cmp ecx, 4
    jae .Lw_bgra
    test ecx, ecx
    jz .Lw_predict
.Lw_four:
    lodsd
    test r8b, 32
    jz 1f
    ror eax, 8                            /* move alpha from first to last */
1:  test r8b, 16
    jz 2f
    bswap eax
    ror eax, 8                            /* BGRA -> RGBA */
2:  stosd
    dec ecx
    jnz .Lw_four
    jmp .Lw_predict
.Lw_ag:
    lodsw
    rol ax, 8
    stosw
    dec ecx
    jnz .Lw_ag
    jmp .Lw_predict
.Lw_bgr:
    mov al, [rsi+2]
    stosb
    mov al, [rsi+1]
    stosb
    mov al, [rsi]
    stosb
    add rsi, 3
    dec ecx
    jnz .Lw_bgr
.Lw_predict:
    test dword ptr [rbx+I_flags], 2        /* FAST skips prediction */
    jnz .Lw_next
    mov rcx, rdi
    sub rcx, r10
    mov byte ptr [rcx-1], 1
    mov eax, r10d
    sub eax, r9d
    jz .Lw_next
    /* Sub subtracts the unmodified previous pixel. Process backwards
       so both vector operands can be loaded before any byte changes. */
    lea rdi, [rcx+r9]
    cmp eax, 16
    jb 2f
1:  sub eax, 16
    movdqu xmm0, [rdi+rax]
    movdqu xmm1, [rcx+rax]
    psubb xmm0, xmm1
    movdqu [rdi+rax], xmm0
    cmp eax, 16
    jae 1b
    test eax, eax
    jz 4f
2:  dec eax
    mov r8b, [rcx+rax]
    sub [rdi+rax], r8b
    test eax, eax
    jnz 2b
    mov r8d, [rbx+I_format]
4:  lea rdi, [rcx+r10]
.Lw_next:
    add rsi, rdx
    dec r11d
    jnz .Lw_row
    ret
