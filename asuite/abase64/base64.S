/* RFC 4648: bounded codecs and allocating GLib-compatible entry points.
   SysV x86-64. The two decode grammars share the same alphabet-only loop. */
.intel_syntax noprefix

.section .bss
.balign 4
.Lcpu_kind:
    .zero 4                         /* 0: unknown, 1: scalar, 2: AVX2 */

.section .rodata

/* Scalar encoding uses two adjacent letters per 12-bit lookup. */
.macro letter n
    .if (\n) < 26
        .byte 65 + (\n)
    .elseif (\n) < 52
        .byte 71 + (\n)
    .elseif (\n) < 62
        .byte (\n) - 4
    .elseif (\n) == 62
        .byte 43
    .else
        .byte 47
    .endif
.endm
.balign 64
.Lpairs:
.set .Li, 0
.rept 4096
    letter (.Li >> 6)
    letter (.Li & 63)
    .set .Li, .Li + 1
.endr

/* Negative entries propagate through the signed scalar unpack. For the
   permissive grammar, '=' is also zero mod 64, ordered below junk. */
.balign 64
.Ldigits:
.set .Li, 0
.rept 256
    .if (.Li >= 65) && (.Li <= 90)
        .byte .Li - 65
    .elseif (.Li >= 97) && (.Li <= 122)
        .byte .Li - 71
    .elseif (.Li >= 48) && (.Li <= 57)
        .byte .Li + 4
    .elseif .Li == 43
        .byte 62
    .elseif .Li == 47
        .byte 63
    .elseif .Li == 61
        .byte -64
    .else
        .byte -1
    .endif
    .set .Li, .Li + 1
.endr

/* Two overlapping loads cover exactly [0,24). Each three-byte group ABC
   becomes a pair of little-endian words with values AB and BC. */
.balign 64
.Le_order:
    .byte 1,0,2,1, 4,3,5,4, 7,6,8,7, 10,9,11,10
    .byte 5,4,6,5, 8,7,9,8, 11,10,12,11, 14,13,15,14
.Le_even_mask: .fill 8,4,0x0fc0fc00
.Le_even_mul:  .fill 8,4,0x04000040
.Le_odd_mask:  .fill 8,4,0x003f03f0
.Le_odd_mul:   .fill 8,4,0x01000010
.Le_25:        .fill 32,1,25
.Le_51:        .fill 32,1,51
.Le_bias:
.rept 2
    .byte 65,71
    .fill 10,1,-4
    .byte -19,-16,0,0
.endr

/* High nibbles select one bit; low nibbles supply the set of allowed
   bits. E.g., 0x3a fails bit 2, but 0x39 and 0x5a pass. A byte with its
   sign bit set makes VPSHUFB return the empty set and always fails. */
.balign 64
.Ld_0f: .fill 32,1,15
.Ld_hi:
.rept 2
    .byte 16,16,1,2,4,8,4,8,16,16,16,16,16,16,16,16
.endr
.Ld_lo:
.rept 2
    .byte 10,14,14,14,14,14,14,14,14,14,12,5,4,4,4,5
.endr
.Ld_slash: .fill 32,1,47
.Ld_bias:
.rept 2
    .byte 0,16,19,4,-65,-65,-71,-71,0,0,0,0,0,0,0,0
.endr
.Ld_6:  .fill 16,2,0x0140
.Ld_12: .fill 8,4,0x00011000
.Ld_triples:
.rept 2
    .byte 2,1,0, 6,5,4, 10,9,8, 14,13,12, -1,-1,-1,-1
.endr

.text
/* Aligned loads/stores publish one immutable decision on x86; concurrent
   first callers may independently probe. No OSXSAVE => never XGETBV. */
.p2align 4
.Lprobe:
    .cfi_startproc
    push rbx
    .cfi_adjust_cfa_offset 8
    .cfi_offset rbx,-16
    push rdx
    .cfi_adjust_cfa_offset 8
    xor eax,eax
    cpuid
    cmp eax,7
    jb .Lbaseline
    mov eax,1
    cpuid
    and ecx,0x1c000000              /* XSAVE, OSXSAVE, AVX */
    cmp ecx,0x1c000000
    jne .Lbaseline
    xor ecx,ecx
    xgetbv
    and eax,6                       /* XMM + YMM state enabled */
    cmp eax,6
    jne .Lbaseline
    mov eax,7
    xor ecx,ecx
    cpuid
    test ebx,0x20
    jz .Lbaseline
    mov eax,2
    jmp .Lpublish
.Lbaseline:
    mov eax,1
.Lpublish:
    mov DWORD PTR [rip+.Lcpu_kind],eax
    pop rdx
    .cfi_adjust_cfa_offset -8
    pop rbx
    .cfi_adjust_cfa_offset -8
    .cfi_restore rbx
    ret
    .cfi_endproc

/* Clobbers EAX, ECX. */
.macro dispatch scalar
#ifdef ABASE64_SCALAR
    jmp \scalar
#else
    mov eax,DWORD PTR [rip+.Lcpu_kind]
    test eax,eax
    jnz .Lknown\@
    sub rsp,8
    .cfi_adjust_cfa_offset 8
    call .Lprobe
    add rsp,8
    .cfi_adjust_cfa_offset -8
.Lknown\@:
    cmp eax,2
    jne \scalar
#endif
.endm

/* rdx = 4 * ceil(rsi/3). Both this length and length+1 must fit. */
.macro encoded_size failure
    movabs rax,0xbffffffffffffffd
    cmp rsi,rax
    ja \failure
    lea rax,[rsi+2]
    movabs rdx,0xaaaaaaaaaaaaaaab
    mul rdx
    shr rdx,1
    shl rdx,2
.endm

/* AVX2 encode: extract the even sextets via high-half products (right
   shifts 10,6) and the odd sextets via low-half products (left 4,8).
   Saturating subtraction followed by a range correction yields table
   indices 0 = A..Z, 1 = a..z, 2..11 = digits, 12 = '+', 13 = '/'. */
.macro encode24 input,output,exact=0
.if \exact
    vmovdqu xmm0,XMMWORD PTR [rdi+\input]
    vinserti128 ymm0,ymm0,XMMWORD PTR [rdi+\input+8],1
    vpshufb ymm0,ymm0,ymm8
.else
    vmovdqu ymm0,YMMWORD PTR [rdi+\input-4]
    vpshufb ymm0,ymm0,ymm7
.endif
    vpand ymm1,ymm0,ymm9
    vpand ymm0,ymm0,ymm11
    vpmulhuw ymm1,ymm1,ymm10
    vpmullw ymm0,ymm0,ymm12
    vpor ymm0,ymm0,ymm1
    vpsubusb ymm1,ymm0,ymm14
    vpcmpgtb ymm2,ymm0,ymm13
    vpsubb ymm1,ymm1,ymm2
    vpshufb ymm1,ymm15,ymm1
    vpaddb ymm0,ymm0,ymm1
    vmovdqu YMMWORD PTR [rdx+\output],ymm0
.endm

/* size_t az_b64_encode(src, n, dst, cap) */
.p2align 5
.globl az_b64_encode
.type az_b64_encode,@function
az_b64_encode:
    .cfi_startproc
    test rsi,rsi
    jz .Lenc_zero
    test rdi,rdi
    jz .Lenc_error
    test rdx,rdx
    jz .Lenc_error
    mov r8,rdx
    encoded_size .Lenc_error
    cmp rdx,rcx
    ja .Lenc_error
    mov rdx,r8
.Lencode:
    mov r8,rdx                      /* initial output pointer */
    cmp rsi,24
    jb .Lenc_scalar
    dispatch .Lenc_scalar
    vmovdqa ymm8,YMMWORD PTR [rip+.Le_order]
    vmovdqa ymm9,YMMWORD PTR [rip+.Le_even_mask]
    vmovdqa ymm10,YMMWORD PTR [rip+.Le_even_mul]
    vmovdqa ymm11,YMMWORD PTR [rip+.Le_odd_mask]
    vmovdqa ymm12,YMMWORD PTR [rip+.Le_odd_mul]
    vmovdqa ymm13,YMMWORD PTR [rip+.Le_25]
    vmovdqa ymm14,YMMWORD PTR [rip+.Le_51]
    vmovdqa ymm15,YMMWORD PTR [rip+.Le_bias]
    vperm2i128 ymm7,ymm8,ymm8,1
.Lenc_exact:
    encode24 0,0,1
    add rdi,24
    add rdx,32
    sub rsi,24
    cmp rsi,52
    jb .Lenc_check
    /* Interior blocks use a single load covering four extra bytes on
       either side. The initial exact block and remaining count guard it. */
.p2align 5
.Lenc_two:
    encode24 0,0
    encode24 24,32
    add rdi,48
    add rdx,64
    sub rsi,48
    cmp rsi,52
    jae .Lenc_two
.Lenc_check:
    cmp rsi,24
    jae .Lenc_exact
    vzeroupper
.Lenc_scalar:
    test rsi,rsi
    jz .Lenc_done
    lea r9,[rip+.Lpairs]
    cmp rsi,4
    jb .Lenc_last
.p2align 4
.Lenc_triple:
    mov eax,DWORD PTR [rdi]
    bswap eax
    mov ecx,eax
    shr eax,20
    shr ecx,8
    and ecx,4095
    movzx eax,WORD PTR [r9+rax*2]
    movzx ecx,WORD PTR [r9+rcx*2]
    mov WORD PTR [rdx],ax
    mov WORD PTR [rdx+2],cx
    add rdi,3
    add rdx,4
    sub rsi,3
    cmp rsi,4
    jae .Lenc_triple
.Lenc_last:
    movzx eax,BYTE PTR [rdi]
    shl eax,16
    cmp esi,1
    je .Lenc_emit
    movzx ecx,BYTE PTR [rdi+1]
    shl ecx,8
    or eax,ecx
    cmp esi,2
    je .Lenc_emit
    mov al,BYTE PTR [rdi+2]
.Lenc_emit:
    mov ecx,eax
    shr eax,12
    and ecx,4095
    movzx eax,WORD PTR [r9+rax*2]
    movzx ecx,WORD PTR [r9+rcx*2]
    mov WORD PTR [rdx],ax
    mov WORD PTR [rdx+2],cx
    add rdx,4
    cmp esi,3
    je .Lenc_done
    mov BYTE PTR [rdx-1],61
    cmp esi,2
    je .Lenc_done
    mov BYTE PTR [rdx-2],61
.Lenc_done:
    mov rax,rdx
    sub rax,r8
    ret
.Lenc_zero:
    xor eax,eax
    ret
.Lenc_error:
    mov rax,-1
    ret
    .cfi_endproc
.size az_b64_encode,.-az_b64_encode

/* char *az_base64_encode(data, n) */
.p2align 4
.globl az_base64_encode
.type az_base64_encode,@function
az_base64_encode:
    .cfi_startproc
    test rdi,rdi
    jnz .Lalloc_enc
    test rsi,rsi
    jnz .Lalloc_enc_bad
.Lalloc_enc:
    encoded_size .Lalloc_enc_bad
    push rbx
    .cfi_adjust_cfa_offset 8
    .cfi_offset rbx,-16
    push r12
    .cfi_adjust_cfa_offset 8
    .cfi_offset r12,-24
    push r13
    .cfi_adjust_cfa_offset 8
    .cfi_offset r13,-32
    mov r12,rdi
    mov r13,rsi
    lea rdi,[rdx+1]
    call malloc@PLT
    test rax,rax
    jz .Lalloc_enc_end
    mov rbx,rax
    mov rdx,rax
    mov rsi,r13
    mov rdi,r12
    call .Lencode
    mov BYTE PTR [rbx+rax],0
    mov rax,rbx
.Lalloc_enc_end:
    pop r13
    .cfi_adjust_cfa_offset -8
    .cfi_restore r13
    pop r12
    .cfi_adjust_cfa_offset -8
    .cfi_restore r12
    pop rbx
    .cfi_adjust_cfa_offset -8
    .cfi_restore rbx
    ret
.Lalloc_enc_bad:
    xor eax,eax
    ret
    .cfi_endproc
.size az_base64_encode,.-az_base64_encode

/* Decode 32 ordinary alphabet bytes. Validate before storing, so a
   non-alphabet byte can restart at the beginning of this group. For '/',
   decrement the high nibble for the bias lookup (index 1 instead of 2).
   Merge sextets to pairs and pairs to triples, then discard the gaps. */
.macro decode32
    vmovdqu ymm0,YMMWORD PTR [rdi]
    vpsrlw ymm1,ymm0,4
    vpand ymm1,ymm1,ymm7
    vpshufb ymm2,ymm9,ymm0
    vpshufb ymm3,ymm8,ymm1
    vpcmpeqb ymm4,ymm0,ymm10
    vptest ymm2,ymm3                /* CF = ((~allowed & selected) == 0) */
    jnc .Ldec_special
    vpaddb ymm1,ymm1,ymm4
    vpshufb ymm1,ymm11,ymm1
    vpaddb ymm0,ymm0,ymm1
    vpmaddubsw ymm0,ymm0,ymm12
    vpmaddwd ymm0,ymm0,ymm13
    vpshufb ymm0,ymm0,ymm14
.endm

/* size_t az_b64_decode(src, n, dst, cap) */
.p2align 5
.globl az_b64_decode
.type az_b64_decode,@function
az_b64_decode:
    .cfi_startproc
    test rsi,rsi
    jz .Ldec_zero
    test sil,3
    jnz .Ldec_error
    test rdi,rdi
    jz .Ldec_error
    test rdx,rdx
    jz .Ldec_error
    mov rax,rsi
    shr rax,2
    lea rax,[rax+rax*2]
    cmp rcx,rax
    jae .Ldec_strict
    /* With exact capacity, account for up to two final '=' bytes. */
    sub rax,2
    cmp rcx,rax
    jb .Ldec_error
    cmp BYTE PTR [rdi+rsi-1],61
    jne .Ldec_error
    cmp rcx,rax
    ja .Ldec_strict
    cmp BYTE PTR [rdi+rsi-2],61
    jne .Ldec_error
.Ldec_strict:
    xor r9d,r9d
.Ldecode:
    mov r8,rdx                      /* initial output pointer */
.Ldec_resume:
    cmp rsi,32
    jb .Ldec_scalar
    dispatch .Ldec_scalar
    vmovdqa ymm7,YMMWORD PTR [rip+.Ld_0f]
    vmovdqa ymm8,YMMWORD PTR [rip+.Ld_hi]
    vmovdqa ymm9,YMMWORD PTR [rip+.Ld_lo]
    vmovdqa ymm10,YMMWORD PTR [rip+.Ld_slash]
    vmovdqa ymm11,YMMWORD PTR [rip+.Ld_bias]
    vmovdqa ymm12,YMMWORD PTR [rip+.Ld_6]
    vmovdqa ymm13,YMMWORD PTR [rip+.Ld_12]
    vmovdqa ymm14,YMMWORD PTR [rip+.Ld_triples]
    cmp rsi,40
    jb .Ldec_short
    /* 40 source bytes guarantee space for at least 28 bytes, even
       with final padding. Write 24 bytes plus 4 overwritten next time. */
.p2align 5
.Ldec_loop:
    decode32
    vmovdqu XMMWORD PTR [rdx],xmm0
    vextracti128 XMMWORD PTR [rdx+12],ymm0,1
    add rdi,32
    add rdx,24
    sub rsi,32
    cmp rsi,40
    jae .Ldec_loop
    cmp rsi,32
    jb .Ldec_exit
.Ldec_short:
    decode32
    vextracti128 xmm1,ymm0,1
    vmovdqu XMMWORD PTR [rdx],xmm0
    vmovq QWORD PTR [rdx+12],xmm1
    vpextrd DWORD PTR [rdx+20],xmm1,2
    add rdi,32
    add rdx,24
    sub rsi,32
    jmp .Ldec_exit
.Ldec_special:
    test r9d,r9d
    jnz .Ldec_exit
    /* Strict: only the last quartet might legitimately use '='. */
    cmp rsi,32
    je .Ldec_exit
    vzeroupper
    jmp .Ldec_error
.Ldec_exit:
    vzeroupper
.Ldec_scalar:
    test rsi,rsi
    jz .Ldec_done
    lea r10,[rip+.Ldigits]
    test r9d,r9d
    jnz .Lloose
    cmp rsi,4
    je .Ldec_last
    /* An invalid digit is negative, hence sets the sign bit after
       shift and OR. Requires space for one extra byte after the triple. */
.macro decode4 special
    movzx eax,BYTE PTR [rdi]
    movzx ecx,BYTE PTR [rdi+1]
    movzx r9d,BYTE PTR [rdi+2]
    movzx r11d,BYTE PTR [rdi+3]
    movsx eax,BYTE PTR [r10+rax]
    movsx ecx,BYTE PTR [r10+rcx]
    movsx r9d,BYTE PTR [r10+r9]
    movsx r11d,BYTE PTR [r10+r11]
    shl eax,18
    shl ecx,12
    shl r9d,6
    or eax,ecx
    or r9d,r11d
    or eax,r9d
    js \special
    bswap eax
    shr eax,8
    mov DWORD PTR [rdx],eax
    add rdi,4
    add rdx,3
    sub rsi,4
.endm
.p2align 4
.Ldec_quad:
    decode4 .Ldec_error
    cmp rsi,4
    ja .Ldec_quad
.Ldec_last:
    movzx eax,BYTE PTR [rdi]
    movzx ecx,BYTE PTR [rdi+1]
    movsx eax,BYTE PTR [r10+rax]
    movsx ecx,BYTE PTR [r10+rcx]
    shl eax,6
    or eax,ecx
    js .Ldec_error
    movzx ecx,BYTE PTR [rdi+2]
    cmp cl,61
    je .Lpad_two
    movsx ecx,BYTE PTR [r10+rcx]
    shl eax,6
    or eax,ecx
    js .Ldec_error
    movzx ecx,BYTE PTR [rdi+3]
    cmp cl,61
    je .Lpad_one
    movsx ecx,BYTE PTR [r10+rcx]
    shl eax,6
    or eax,ecx
    js .Ldec_error
    bswap eax
    mov BYTE PTR [rdx],ah
    shr eax,16
    mov WORD PTR [rdx+1],ax
    add rdx,3
.Ldec_done:
    mov rax,rdx
    sub rax,r8
    ret
.Lpad_one:
    test al,3                       /* two unused bits */
    jnz .Ldec_error
    shr eax,2
    rol ax,8
    mov WORD PTR [rdx],ax
    add rdx,2
    jmp .Ldec_done
.Lpad_two:
    test al,15                      /* four unused bits */
    jnz .Ldec_error
    cmp BYTE PTR [rdi+3],61
    jne .Ldec_error
    shr eax,4
    mov BYTE PTR [rdx],al
    inc rdx
    jmp .Ldec_done
.Ldec_zero:
    xor eax,eax
    ret
.Ldec_error:
    mov rax,-1
    ret

/* GLib grammar: keep alphabet bytes and '=', discard everything else.
   Decode complete groups only. Any '=' contributes zero; '=' in position
   three suppresses the middle output byte and in four the last byte.
   A sentinel and four carries track quartet length and presence bits. */
.p2align 4
.Lloose:
    cmp rsi,4
    jb .Ldec_done
    decode4 .Lloose_group            /* extra byte reserved by malloc */
    jmp .Lloose
.Lloose_group:
    xor eax,eax
    mov r11d,1
.Lloose_byte:
    test rsi,rsi
    jz .Ldec_done
    movzx ecx,BYTE PTR [rdi]
    inc rdi
    dec rsi
    movzx ecx,BYTE PTR [r10+rcx]
    cmp ecx,192
    ja .Lloose_byte
    adc r11d,r11d
    and ecx,63
    shl eax,6
    or eax,ecx
    cmp r11d,16
    jb .Lloose_byte
    mov ecx,eax
    shr ecx,16
    mov BYTE PTR [rdx],cl
    inc rdx
    test r11b,2
    jz .Lloose_third
    mov BYTE PTR [rdx],ah
    inc rdx
.Lloose_third:
    test r11b,1
    jz .Lloose_more
    mov BYTE PTR [rdx],al
    inc rdx
.Lloose_more:
    /* After crossing a line break, try the vector path again. */
    cmp rsi,32
    jb .Lloose
    mov r9d,1
    jmp .Ldec_resume
    .cfi_endproc
.size az_b64_decode,.-az_b64_decode

/* unsigned char *az_base64_decode(text, outlen) */
.p2align 4
.globl az_base64_decode
.type az_base64_decode,@function
az_base64_decode:
    .cfi_startproc
    test rdi,rdi
    jz .Lalloc_dec_bad
    test rsi,rsi
    jz .Lalloc_dec_bad
    push rbx
    .cfi_adjust_cfa_offset 8
    .cfi_offset rbx,-16
    push r12
    .cfi_adjust_cfa_offset 8
    .cfi_offset r12,-24
    push r13
    .cfi_adjust_cfa_offset 8
    .cfi_offset r13,-32
    mov r12,rdi
    mov r13,rsi
    call strlen@PLT
    mov rbx,rax
    shr rax,2
    lea rdi,[rax+rax*2+1]
    call malloc@PLT
    test rax,rax
    jz .Lalloc_dec_end
    mov rsi,rbx
    mov rdi,r12
    mov rbx,rax
    mov rdx,rax
    mov r9d,1
    call .Ldecode
    mov QWORD PTR [r13],rax
    mov BYTE PTR [rbx+rax],0
    mov rax,rbx
.Lalloc_dec_end:
    pop r13
    .cfi_adjust_cfa_offset -8
    .cfi_restore r13
    pop r12
    .cfi_adjust_cfa_offset -8
    .cfi_restore r12
    pop rbx
    .cfi_adjust_cfa_offset -8
    .cfi_restore rbx
    ret
.Lalloc_dec_bad:
    xor eax,eax
    ret
    .cfi_endproc
.size az_base64_decode,.-az_base64_decode
.section .note.GNU-stack,"",@progbits
