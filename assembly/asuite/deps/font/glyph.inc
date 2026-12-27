/* Append one glyph to [POINTS, NEXT_PT). Each simple contour marks its
 * final point with 0x100. Never trust maxp's advisory maxima. */
.Lglyph:
    test esi, esi
    jz .Lzero
    sub dword ptr [r15+COMPONENTS], 1
    jb .Lzero
    cmp edi, [r15+NUM_GLYPHS]
    jae .Lzero
    mov rdx, [r15+LOCA]
    cmp dword ptr [r15+LONG_LOCA], 0
    je .Lshort_loca
    be32 r8d, [rdx+rdi*4]
    be32 r9d, [rdx+rdi*4+4]
    jmp .Lspan
.Lshort_loca:
    be16 r8d, r8w, [rdx+rdi*2]
    be16 r9d, r9w, [rdx+rdi*2+2]
    add r8d, r8d
    add r9d, r9d
.Lspan:
    cmp r9d, [r15+GLYF_LEN]
    ja .Lzero
    cmp r9d, r8d
    jb .Lzero
    je .Lone_ret                       /* empty glyph e.g. space */
    add r8, [r15+GLYF]
    add r9, [r15+GLYF]
    lea rax, [r8+10]
    cmp rax, r9
    ja .Lzero
    be16 r10d, r10w, [r8]
    mov r8, rax
    test r10w, r10w
    jz .Lone_ret
    js .Lcompound

    /* The final endPt index counts all points, not control pairs. */
    mov r11, r8
    lea r8, [r8+r10*2+2]
    cmp r8, r9
    ja .Lzero
    be16 ecx, cx, [r8-2]
    be16 edx, dx, [r8-4]
    add r8, rcx                        /* skip instructions */
    cmp r8, r9
    ja .Lzero
    inc edx
    cmp edx, r10d
    jb .Lzero
    shl edx, 5
    mov rsi, [r15+NEXT_PT]
    add rdx, rsi
    lea rax, [r15+EDGES]
    cmp rdx, rax
    ja .Lzero
    mov rdi, rsi
.Lflag:
    cmp r8, r9
    jae .Lzero
    movzx eax, byte ptr [r8]
    inc r8
    test al, 128                        /* reserved flag */
    jnz .Lzero
    mov ecx, 1
    test al, 8
    jz .Lflag_repeat
    cmp r8, r9
    jae .Lzero
    movzx ecx, byte ptr [r8]
    inc r8
    inc ecx
.Lflag_repeat:
    cmp rdi, rdx
    jae .Lzero
    mov [rdi+16], eax
    add rdi, 32
    dec ecx
    jnz .Lflag_repeat
    cmp rdi, rdx
    jb .Lflag
    mov rdi, rsi
.Lmark:
    be16 eax, ax, [r11]
    add r11, 2
    shl eax, 5
    add rax, rsi
    cmp rax, rdi
    jb .Lzero
    cmp rax, rdx
    jae .Lzero
    or dword ptr [rax+16], 256
    lea rdi, [rax+32]
    dec r10d
    jnz .Lmark

    /* Flags distinguish omitted zero, unsigned short +/- and signed word.
     * The deltas continue between contours. */
.macro coordinates offset, shortBit, sameBit
    mov rdi, rsi
    xor ecx, ecx
.Laxis\@:
    test byte ptr [rdi+16], \shortBit
    jnz .Lbyte_delta\@
    test byte ptr [rdi+16], \sameBit
    jnz .Lstore_axis\@
    lea rax, [r8+2]
    cmp rax, r9
    ja .Lzero
    be16 eax, ax, [r8]
    add r8, 2
    movsx eax, ax
    jmp .Laccum\@
.Lbyte_delta\@:
    cmp r8, r9
    jae .Lzero
    movzx eax, byte ptr [r8]
    inc r8
    test byte ptr [rdi+16], \sameBit
    jnz .Laccum\@
    neg eax
.Laccum\@:
    add ecx, eax
    movsx eax, cx
    cmp eax, ecx
    jne .Lzero
.Lstore_axis\@:
    cvtsi2sd xmm0, ecx
    movsd [rdi+\offset], xmm0
    add rdi, 32
    cmp rdi, rdx
    jb .Laxis\@
.endm
    coordinates 0, 2, 16
    coordinates 8, 4, 32
    mov [r15+NEXT_PT], rdx
    jmp .Lone_ret

.section .rodata
.balign 16
.Lf214: .double 0.00006103515625
.text
/* The component matrix is stored columnwise, in TrueType record order
 * xscale, scale01, scale10, yscale. Apply it after expanding child glyphs
 * so that point-number attachments can use their actual contours. */
.macro matrix_product
    movapd xmm1, xmm0
    unpcklpd xmm0, xmm0
    unpckhpd xmm1, xmm1
    mulpd xmm0, [rsp]
    mulpd xmm1, [rsp+16]
    addpd xmm0, xmm1
.endm
.macro read_scale off
    be16 eax, ax, [rbx]
    add rbx, 2
    movsx eax, ax
    cvtsi2sd xmm0, eax
    mulsd xmm0, [rip+.Lf214]
    movsd [rsp+\off], xmm0
.endm
.Lcompound:
    cmp r10w, -1
    jne .Lzero
    push rbp
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 80
    dec esi
    mov [rsp+56], esi
    mov dword ptr [rsp+64], 0
    mov rbx, r8
    mov r12, r9
    mov r13, [r15+NEXT_PT]
.Lcomponent:
    lea rax, [rbx+6]
    cmp rax, r12
    ja .Lcomp_err
    be16 ebp, bp, [rbx]
    test ebp, 0xe000
    jnz .Lcomp_err
    or [rsp+64], ebp
    be16 eax, ax, [rbx+2]
    mov [rsp+60], eax
    add rbx, 4
    test ebp, 1
    jz .Larg8
    lea rax, [rbx+4]
    cmp rax, r12
    ja .Lcomp_err
    be16 edx, dx, [rbx]
    be16 ecx, cx, [rbx+2]
    add rbx, 4
    test ebp, 2
    jz .Largs
    movsx edx, dx
    movsx ecx, cx
    jmp .Largs
.Larg8:
    movzx edx, byte ptr [rbx]
    movzx ecx, byte ptr [rbx+1]
    add rbx, 2
    test ebp, 2
    jz .Largs
    movsx edx, dl
    movsx ecx, cl
.Largs:
    mov [rsp+48], edx
    mov [rsp+52], ecx
    movsd xmm0, [rip+.Lone]
    movapd [rsp], xmm0
    shufpd xmm0, xmm0, 1
    movapd [rsp+16], xmm0
    mov eax, ebp
    and eax, 0xc8
    jz .Lchild
    cmp eax, 8
    je .Luniform
    cmp eax, 64
    je .Lseparate
    cmp eax, 128
    jne .Lcomp_err
    lea rax, [rbx+8]
    cmp rax, r12
    ja .Lcomp_err
    read_scale 0
    read_scale 8
    read_scale 16
    read_scale 24
    jmp .Lchild
.Luniform:
    lea rax, [rbx+2]
    cmp rax, r12
    ja .Lcomp_err
    read_scale 0
    movsd [rsp+24], xmm0
    jmp .Lchild
.Lseparate:
    lea rax, [rbx+4]
    cmp rax, r12
    ja .Lcomp_err
    read_scale 0
    read_scale 24
.Lchild:
    mov r14, [r15+NEXT_PT]
    mov edi, [rsp+60]
    mov esi, [rsp+56]
    call .Lglyph
    test eax, eax
    jz .Lcomp_err
    mov rdx, [r15+NEXT_PT]
    test ebp, 2
    jz .Lpoint_attach
    cvtdq2pd xmm0, qword ptr [rsp+48]
    test ebp, 0x800                    /* SCALED_COMPONENT_OFFSET */
    jz .Ltranslate
    test ebp, 0x1000
    jnz .Lcomp_err
    matrix_product
    jmp .Ltranslate
.Lpoint_attach:
    mov eax, [rsp+48]
    mov ecx, [rsp+52]
    shl eax, 5
    shl ecx, 5
    add rax, r13
    add rcx, r14
    cmp rax, r14
    jae .Lcomp_err
    cmp rcx, rdx
    jae .Lcomp_err
    movupd xmm0, [rcx]
    matrix_product
    movupd xmm1, [rax]
    subpd xmm1, xmm0
    movapd xmm0, xmm1
.Ltranslate:
    movapd xmm2, xmm0
    mov rcx, r14
    cmp rcx, rdx
    jae .Lchild_end
.Lmove:
    movupd xmm0, [rcx]
    matrix_product
    addpd xmm0, xmm2
    movupd [rcx], xmm0
    add rcx, 32
    cmp rcx, rdx
    jb .Lmove
.Lchild_end:
    test ebp, 32
    jnz .Lcomponent
    test dword ptr [rsp+64], 256
    jz .Lcomp_ok
    lea rax, [rbx+2]
    cmp rax, r12
    ja .Lcomp_err
    be16 ecx, cx, [rbx]
    add rax, rcx
    cmp rax, r12
    ja .Lcomp_err
.Lcomp_ok:
    mov eax, 1
    jmp .Lcomp_done
.Lcomp_err:
    xor eax, eax
.Lcomp_done:
    add rsp, 80
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
