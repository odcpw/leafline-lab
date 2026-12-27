/* Indexed byte arrays: one unpacked index per caller pixel, 1/2/4/8
 * bits per PNG pixel. No quantizer; reads preserve the file's indices. */
.text

/* rbx control, r12 image, rdi caller colormap. */
.Lr_palette:
    mov ecx, [rbx+C_plte]
    mov [r12+I_entries], ecx
    mov r8d, [rbx+C_out]
    lea rsi, [rbx+C_pal]
.Lr_entry:
    lodsd
    test r8b, 16
    jz 1f
    bswap eax
    ror eax, 8
1:  test r8b, 1
    jz 3f
    test r8b, 32
    jz 2f
    rol eax, 8
2:  stosd
    jmp 4f
3:  stosw
    shr eax, 16
    stosb
4:  dec ecx
    jnz .Lr_entry
    ret

/* rbx image, rdi packed stream, rsi first input row, rdx signed pitch,
 * r8d file bit depth. Pack MSB first, pad with zeroes, reject bad indices. */
.Lw_indices:
    mov r9d, [rbx+I_entries]
    mov r10d, [rbx+I_height]
    mov eax, [rbx+I_width]
    sub rdx, rax
.Lw_index_row:
    mov byte ptr [rdi], 0                 /* filter None */
    inc rdi
    mov r11d, [rbx+I_width]
    xor ecx, ecx
.Lw_index:
    test ecx, ecx
    jnz 1f
    mov byte ptr [rdi], 0
    inc rdi
    mov ecx, 8
1:  sub ecx, r8d
    movzx eax, byte ptr [rsi]
    inc rsi
    cmp eax, r9d
    jae .Lzero
    shl eax, cl
    or [rdi-1], al
    dec r11d
    jnz .Lw_index
    add rsi, rdx
    dec r10d
    jnz .Lw_index_row
    mov eax, 1
    ret

/* rbx image, rdi PLTE chunk start, rsi caller colormap. Convert entries
 * directly into the reserved payloads. Return rax = IDAT chunk start. */
.Lw_palette:
    mov ecx, [rbx+I_entries]
    mov r8d, [rbx+I_format]
    lea edx, [rcx+rcx*2]
    lea r9, [rdi+8]
    lea r10, [rdi+rdx+20]
.Lw_entry:
    test r8b, 32
    jz 1f
    lodsb
    mov [r10], al
1:  movzx eax, byte ptr [rsi]
    movzx r11d, byte ptr [rsi+2]
    test r8b, 16
    jz 2f
    xchg eax, r11d
2:  mov [r9], al
    mov al, [rsi+1]
    mov [r9+1], al
    mov [r9+2], r11b
    add rsi, 3
    test r8b, 1
    jz 3f
    test r8b, 32
    jnz 3f
    lodsb
    mov [r10], al
3:  add r9, 3
    inc r10
    dec ecx
    jnz .Lw_entry
    mov esi, K_PLTE
    sub rsp, 8
    call .Lw_chunk
    add rsp, 8
    test dword ptr [rbx+I_format], 1
    jz 4f
    mov rdi, rax
    mov esi, K_tRNS
    mov edx, [rbx+I_entries]
    jmp .Lw_chunk
4:  ret
