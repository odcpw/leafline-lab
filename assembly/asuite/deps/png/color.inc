/* Transfer into the reader's unassociated, display-encoded bytes. A file
 * without gamma information defaults to display encoding at <=8 bits, and
 * to linear light at 16 bits (unless PNG_IMAGE_FLAG_16BIT_sRGB was set).
 * Build per-image tables: no libm, no shared initialization. */
.section .rodata
.balign 8
.Lgamma_scale: .double 100000.0
.Lgamma_unit:  .double 10000000000.0
.Ldisplay:     .double 2.2
.Lunder:       .double -32.0
.text

/* round(den * (x/den)^exponent). eax x>0, edx den, xmm1 exponent.
 * Only used at table construction. Split exponent for the x87 f2xm1. */
.Lpower:
    movsd [rsp-8], xmm1
    mov [rsp-12], eax
    mov [rsp-16], edx
    fld qword ptr [rsp-8]
    fild dword ptr [rsp-12]
    fidiv dword ptr [rsp-16]
    fyl2x
    fst qword ptr [rsp-8]
    movsd xmm0, [rsp-8]
    comisd xmm0, [rip+.Lunder]
    jb 1f
    fld st(0)
    frndint
    fxch st(1)
    fsub st, st(1)
    f2xm1
    fld1
    faddp st(1), st
    fscale
    fstp st(1)
    fimul dword ptr [rsp-16]
    fistp dword ptr [rsp-12]
    mov eax, [rsp-12]
    ret
1:  fstp st(0)
    xor eax, eax
    ret

/* rbx control, r12 png_image */
.Lcolors:
    sub rsp, 8
    lea r8, [rbx+C_lut]
    cmp dword ptr [rbx+C_srgb], 0
    jne .Lidentity
    mov eax, [rbx+C_gamma]
    test eax, eax
    jnz .Lset_gamma
    cmp dword ptr [rbx+C_depth], 16
    jne .Lidentity
    test dword ptr [r12+I_flags], 4
    jnz .Lidentity
    mov eax, 100000
.Lset_gamma:
    cvtsi2sd xmm0, eax
    mulsd xmm0, [rip+.Ldisplay]
    cvtsd2si rax, xmm0
    sub rax, 95000
    cmp rax, 10000
    jbe .Lidentity
    /* Match fixed point gamma arithmetic: 5 fractional decimal places. */
    movsd xmm1, [rip+.Lgamma_unit]
    divsd xmm1, xmm0
    cvtsd2si rax, xmm1
    cvtsi2sd xmm1, rax
    cmp dword ptr [rbx+C_depth], 16
    je .Lthresholds
    lea rcx, [rax-95000]
    cmp rcx, 10000
    jbe .Lidentity
    divsd xmm1, [rip+.Lgamma_scale]
    mov edx, 255
    mov ecx, 1
.Lg8:
    mov eax, ecx
    call .Lpower
    mov [r8+rcx], al
    inc ecx
    cmp ecx, 255
    jbe .Lg8
    jmp .Lg_samples
.Lthresholds:
    /* Quantize to 8..11 significant bits at the inverse-gamma midpoints
     * between adjacent display values. Expand runs in the 16-bit table. */
    movsd xmm0, [rip+.Lgamma_unit]
    divsd xmm0, xmm1
    cvtsd2si rax, xmm0
    cvtsi2sd xmm1, rax
    divsd xmm1, [rip+.Lgamma_scale]
    xor r9d, r9d
    mov rdi, r8
    mov r10d, 65535
    mov eax, [rbx+C_sbit]
    mov ecx, 11
    test eax, eax
    jz 1f
    cmp eax, ecx
    cmovb ecx, eax
    mov eax, 8
    cmp ecx, eax
    cmovb ecx, eax
1:  mov r11d, 1
    shl r11d, cl
    dec r11d
    neg ecx
    add ecx, 16
    mov [rsp], ecx
.Lg16:
    imul eax, r9d, 257
    add eax, 128
    mov edx, 65535
    call .Lpower
    cmp eax, r10d
    cmova eax, r10d
    imul eax, r11d
    add eax, 32768
    xor edx, edx
    div r10d
    inc eax
    mov ecx, [rsp]
    shl eax, cl
    lea rcx, [r8+rax]
    sub rcx, rdi
    jbe 2f
    mov eax, r9d
    rep stosb
2:  inc r9d
    cmp r9d, 255
    jb .Lg16
    lea rcx, [r8+65536]
    sub rcx, rdi
    mov al, 255
    rep stosb
    jmp .Lg_done
.Lidentity:
    mov dword ptr [rbx+C_linear_copy], 1
    xor ecx, ecx
    cmp dword ptr [rbx+C_depth], 16
    jne .Lg_bytes
1:  lea eax, [rcx+128]
    imul eax, eax, 65281                    /* rounded division by 257 */
    shr eax, 24
    mov [r8+rcx], al
    inc ecx
    cmp ecx, 65536
    jb 1b
    jmp .Lg_done
.Lg_bytes:
    mov [r8+rcx], cl
    inc ecx
    cmp ecx, 256
    jb .Lg_bytes
.Lg_samples:
    cmp dword ptr [rbx+C_type], 3
    je .Lg_palette
    mov ecx, [rbx+C_depth]
    cmp ecx, 8
    jae .Lg_done
    /* Packed gray: turn its finite range into an exact RGBA palette. */
    mov edi, 1
    shl edi, cl
    mov [rbx+C_plte], edi
    dec edi
    mov eax, 255
    xor edx, edx
    div edi
    mov edx, eax
    xor ecx, ecx
    xor esi, esi
.Lg_gray:
    movzx eax, byte ptr [r8+rsi]
    imul eax, eax, 0x010101
    cmp dword ptr [rbx+C_trns], 0
    je 1f
    cmp ecx, [rbx+C_red]
    je 2f
1:  or eax, 0xff000000
2:  mov [rbx+rcx*4+C_pal], eax
    add esi, edx
    inc ecx
    cmp ecx, edi
    jbe .Lg_gray
    jmp .Lg_done
.Lg_palette:
    lea rdi, [rbx+C_pal]
    mov ecx, [rbx+C_plte]
1:  .irp i,0,1,2
    movzx eax, byte ptr [rdi+\i]
    mov al, [r8+rax]
    mov [rdi+\i], al
    .endr
    add rdi, 4
    dec ecx
    jnz 1b
.Lg_done:
    add rsp, 8
    ret

/* Convert one pass row, scattering if necessary. rbx control, rsi row,
 * rdx destination, ecx columns, r8 destination step. All loads are bounded
 * by complete pixels; even the last packed byte needs no padding. */
.Lpixels:
    cmp dword ptr [rbx+C_type], 6
    jne .Lp_slow
    cmp dword ptr [rbx+C_depth], 8
    jne .Lp_slow
    cmp dword ptr [rbx+C_linear_copy], 0
    je .Lp_slow
    cmp dword ptr [rbx+C_out], 3
    jne .Lp_slow
    cmp r8d, 4
    jne .Lp_slow
    mov rdi, rdx
    rep movsd
    mov eax, 1
    ret
.Lp_slow:
    push r12
    push r13
    push r14
    push r15
    mov r12d, [rbx+C_type]
    mov r13d, [rbx+C_depth]
    mov r14, rdx
    mov r15d, ecx
    xor r10d, r10d
    lea r11, [rbx+C_lut]
.Lp_pixel:
    cmp r13d, 8
    jb .Lp_packed
    cmp r12d, 3
    je .Lp_index
    test r12b, 2
    jz .Lp_gray
    cmp r13d, 8
    jne .Lp_rgb16
    movzx eax, byte ptr [rsi]
    movzx edx, byte ptr [rsi+1]
    movzx ecx, byte ptr [rsi+2]
    cmp r12d, 2
    je .Lp_key
    movzx r9d, byte ptr [rsi+3]
    jmp .Lp_map
.Lp_rgb16:
    movzx eax, word ptr [rsi]
    movzx edx, word ptr [rsi+2]
    movzx ecx, word ptr [rsi+4]
    rol ax, 8
    rol dx, 8
    rol cx, 8
    cmp r12d, 2
    je .Lp_key
    movzx r9d, word ptr [rsi+6]
    jmp .Lp_alpha16
.Lp_gray:
    cmp r13d, 8
    jne .Lp_gray16
    movzx eax, byte ptr [rsi]
    mov edx, eax
    mov ecx, eax
    test r12d, r12d
    jz .Lp_key
    movzx r9d, byte ptr [rsi+1]
    jmp .Lp_map
.Lp_gray16:
    movzx eax, word ptr [rsi]
    rol ax, 8
    mov edx, eax
    mov ecx, eax
    test r12d, r12d
    jz .Lp_key
    movzx r9d, word ptr [rsi+2]
.Lp_alpha16:
    rol r9w, 8
    add r9d, 128
    imul r9d, r9d, 65281
    shr r9d, 24
    jmp .Lp_map
.Lp_key:
    mov r9d, 255
    cmp dword ptr [rbx+C_trns], 0
    je .Lp_map
    cmp eax, [rbx+C_red]
    jne .Lp_map
    test r12d, r12d
    jz .Lp_clear
    cmp edx, [rbx+C_green]
    jne .Lp_map
    cmp ecx, [rbx+C_blue]
    jne .Lp_map
.Lp_clear:
    xor r9d, r9d
.Lp_map:
    movzx eax, byte ptr [r11+rax]
    movzx edx, byte ptr [r11+rdx]
    movzx ecx, byte ptr [r11+rcx]
    mov edi, [rbx+C_bpp]
    add rsi, rdi
    jmp .Lp_out
.Lp_packed:
    mov edi, r10d
    imul edi, r13d
    mov ecx, edi
    shr edi, 3
    movzx eax, byte ptr [rsi+rdi]
    and ecx, 7
    shl eax, cl
    movzx eax, al
    mov ecx, 8
    sub ecx, r13d
    shr eax, cl
    jmp .Lp_lookup
.Lp_index:
    movzx eax, byte ptr [rsi+r10]
.Lp_lookup:
    cmp eax, [rbx+C_plte]
    jae .Lp_bad
    test dword ptr [rbx+C_out], 8
    jz 1f
    mov [r14], al
    jmp .Lp_next
1:  mov eax, [rbx+rax*4+C_pal]
    cmp dword ptr [rbx+C_out], 3
    je .Lp_word
    mov r9d, eax
    shr r9d, 24
    mov ecx, eax
    shr ecx, 16
    movzx ecx, cl
    movzx edx, ah
    movzx eax, al
.Lp_out:
    mov edi, [rbx+C_out]
    test dil, 2
    jz .Lp_out_gray
    test dil, 16
    jz 1f
    xchg eax, ecx
1:  shl edx, 8
    or eax, edx
    test dil, 1
    jz .Lp_triple
    shl ecx, 16
    shl r9d, 24
    or eax, ecx
    or eax, r9d
    test dil, 32
    jz .Lp_word
    rol eax, 8
.Lp_word:
    mov [r14], eax
    jmp .Lp_next
.Lp_triple:
    mov [r14], ax
    mov [r14+2], cl
    jmp .Lp_next
.Lp_out_gray:
    test dil, 1
    jz 1f
    shl r9d, 8
    or eax, r9d
    test dil, 32
    jz 2f
    rol ax, 8
2:  mov [r14], ax
    jmp .Lp_next
1:  mov [r14], al
.Lp_next:
    add r14, r8
    inc r10d
    cmp r10d, r15d
    jb .Lp_pixel
    mov eax, 1
    jmp .Lp_return
.Lp_bad:
    xor eax, eax
.Lp_return:
    pop r15
    pop r14
    pop r13
    pop r12
    ret
