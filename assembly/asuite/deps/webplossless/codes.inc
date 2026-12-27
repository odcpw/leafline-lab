/* LSB-first input. Peek >= 25 bits when available. For a partial tail,
 * shift from the last in-bounds word instead. Over-peeking at exactly
 * EOF is harmless: only a zero-bit singleton can still be consumed. */
.macro peek
    mov rcx, [r15+POS]
    mov rdx, rcx
    shr rdx, 3
    add rdx, [r15+RAW]
    and ecx, 7
    cmp rdx, [r15+LAST4]
    jbe 1f
    sub rdx, [r15+LAST4]
    lea ecx, [rcx+rdx*8]
    mov rdx, [r15+LAST4]
1:
    mov eax, [rdx]
    shr eax, cl
.endm

/* ecx bits (1..18); returns eax. Both readers clobber rcx,rdx,rsi,r8. */
.Lbits:
    mov esi, ecx
    peek
    mov ecx, esi
    mov edx, 1
    shl edx, cl
    dec edx
    and eax, edx
.Lconsume:
    add rcx, [r15+POS]
    cmp rcx, [r15+NBITS]
    ja .Lfail
    mov [r15+POS], rcx
    ret

/* Tree at rdi starts with a byte-indexed table of (payload << 4 | n).
 * n=15 here means an internal node at depth eight, not a leaf. */
.Lsym:
    test dil, 1
    jnz .Lcompact_sym
    peek
    movzx edx, al
    movzx edx, word ptr [rdi+rdx*2]
    mov ecx, edx
    and ecx, 15
    shr edx, 4
    cmp ecx, 15
    je .Lsym_deep
    mov eax, edx
    jmp .Lconsume
.Lsym_deep:
    shr eax, 8
    mov ecx, 8
.Lsym_step:
    mov esi, eax
    and esi, 1
    shr eax, 1
    lea esi, [rsi+rdx*2]
    movsx edx, word ptr [rdi+rsi*2+512]
    inc ecx
    test edx, edx
    jns .Lsym_step
    not edx
    mov eax, edx
    jmp .Lconsume

/* Expand a length or distance prefix (eax) and its low-order bits. */
.Lexpand:
    cmp eax, 4
    jae .Lextra
    inc eax
    ret
.Lextra:
    mov ecx, eax
    shr ecx, 1
    dec ecx
    and eax, 1
    add eax, 2
    shl eax, cl
    push rax
    call .Lbits
    pop rcx
    lea eax, [rcx+rax+1]
    ret

/* Construct a canonical prefix code. rdi tree, rsi byte lengths, edx
 * alphabet size. Internal node k has two int16 children in slots 2k,
 * 2k+1. Entries are node numbers or complemented symbols. A complete
 * binary tree needs at most alphabet-1 internal nodes. Bound every level
 * BEFORE writing it, independently of whether the final Kraft sum fits. */
.Lbuild:
    sub rsp, 72
    pxor xmm0, xmm0
    movdqu [rsp], xmm0
    movdqu [rsp+16], xmm0
    movdqu [rsp+32], xmm0
    movdqu [rsp+48], xmm0
    xor ecx, ecx
    xor r8d, r8d
.Lcount:
    movzx eax, byte ptr [rsi+rcx]
    test eax, eax
    jz .Lcount_skip
    inc dword ptr [rsp+rax*4]
    inc r8d
    mov r9d, ecx
.Lcount_skip:
    inc ecx
    cmp ecx, edx
    jb .Lcount
    test r8d, r8d
    jz .Lfail
    test dil, 1
    jnz .Lcompact_build
    cmp r8d, 1
    jne .Lnonsingle
    mov eax, r9d
    shl eax, 4
    mov ecx, 256
    rep stosw
    add rsp, 72
    ret
.Lnonsingle:
    mov r9d, 1                             /* depth */
    xor r10d, r10d                          /* slot */
    mov r11d, 2                             /* slots on this level */
    mov ecx, 1                              /* next internal node */
.Lbuild_level:
    mov eax, [rsp+r9*4]
    mov [rsp+r9*4], r10d                    /* first leaf slot at depth */
    sub r11d, eax
    jb .Lfail
    add r10d, eax
    lea eax, [rcx+r11]
    cmp eax, r8d
    jae .Lfail                             /* total interiors <= leaves-1 */
    cmp ecx, eax
    je .Lbuild_level_end
.Lbuild_interiors:
    mov [rdi+r10*2+512], cx
    inc r10d
    inc ecx
    cmp ecx, eax
    jb .Lbuild_interiors
.Lbuild_level_end:
    add r11d, r11d
    inc r9d
    cmp r9d, 16
    jb .Lbuild_level
    test r11d, r11d
    jnz .Lfail
    xor ecx, ecx
.Lbuild_leaves:
    movzx eax, byte ptr [rsi+rcx]
    test eax, eax
    jz .Lbuild_leaves_skip
    mov r9d, [rsp+rax*4]
    inc dword ptr [rsp+rax*4]
    mov r8d, ecx
    not r8d
    mov [rdi+r9*2+512], r8w
.Lbuild_leaves_skip:
    inc ecx
    cmp ecx, edx
    jb .Lbuild_leaves
    xor edx, edx
.Lfast_entry:
    mov eax, edx
    xor ecx, ecx
    xor r8d, r8d
.Lfast_step:
    mov r9d, eax
    and r9d, 1
    shr eax, 1
    lea r9d, [r9+r8*2]
    movsx r8d, word ptr [rdi+r9*2+512]
    inc ecx
    test r8d, r8d
    js .Lfast_leaf
    cmp ecx, 8
    jb .Lfast_step
    mov ecx, 15
    jmp .Lfast_store
.Lfast_leaf:
    not r8d
.Lfast_store:
    shl r8d, 4
    or r8d, ecx
    mov [rdi+rdx*2], r8w
    inc edx
    cmp edx, 256
    jb .Lfast_entry
    add rsp, 72
    ret

.section .rodata
.Lcl_order:
    .byte 17,18,0,1,2,3,4,5,16,6,7,8,9,10,11,12,13,14,15
.text

/* Read one alphabet of esi symbols into rdi. Temporary frame:
 * 2328 length bytes (green + LZ77 + largest cache), 24 code-length
 * lengths, 592 bytes for the auxiliary tree, previous nonzero length. */
.equ CLENS, 2328
.equ CTREE, 2352
.equ PREV,  2944
.Lread_code:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 2952
    mov r12, rdi
    mov r13d, esi
    mov rdi, rsp
    xor eax, eax
    mov ecx, CTREE/8
    rep stosq
    mov ecx, 1
    call .Lbits
    test eax, eax
    jz .Lnormal_code
    mov ecx, 1
    call .Lbits
    mov ebx, eax
    mov ecx, 1
    call .Lbits
    imul ecx, eax, 7
    inc ecx
    call .Lbits
    cmp eax, r13d
    jae .Lfail
    mov byte ptr [rsp+rax], 1
    test ebx, ebx
    jz .Lcode_ready
    mov ecx, 8
    call .Lbits
    cmp eax, r13d
    jae .Lfail
    cmp byte ptr [rsp+rax], 0
    jne .Lfail
    mov byte ptr [rsp+rax], 1
    jmp .Lcode_ready
.Lnormal_code:
    mov ecx, 4
    call .Lbits
    lea r14d, [rax+4]
    xor ebx, ebx
.Lcl_read:
    mov ecx, 3
    call .Lbits
    lea rdx, [rip+.Lcl_order]
    movzx ecx, byte ptr [rdx+rbx]
    mov [rsp+rcx+CLENS], al
    inc ebx
    cmp ebx, r14d
    jb .Lcl_read
    lea rdi, [rsp+CTREE]
    lea rsi, [rsp+CLENS]
    mov edx, 19
    call .Lbuild
    mov r14d, r13d
    mov ecx, 1
    call .Lbits
    test eax, eax
    jz .Lcl_start
    mov ecx, 3
    call .Lbits
    lea ecx, [rax*2+2]
    call .Lbits
    lea r14d, [rax+2]                     /* limit tokens, not run output */
    cmp r14d, r13d
    ja .Lfail
.Lcl_start:
    mov byte ptr [rsp+PREV], 8
    xor ebx, ebx
.Lcl_token:
    lea rdi, [rsp+CTREE]
    call .Lsym
    cmp eax, 16
    jae .Lcl_run
    mov [rsp+rbx], al
    inc ebx
    test eax, eax
    jz .Lcl_advance
    mov [rsp+PREV], al
    jmp .Lcl_advance
.Lcl_run:
    je .Lcl_repeat
    cmp eax, 17
    je .Lcl_short_zero
    mov ecx, 7
    call .Lbits
    lea ecx, [rax+11]
    jmp .Lcl_zero
.Lcl_short_zero:
    mov ecx, 3
    call .Lbits
    lea ecx, [rax+3]
.Lcl_zero:
    xor eax, eax
    jmp .Lcl_fill
.Lcl_repeat:
    mov ecx, 2
    call .Lbits
    lea ecx, [rax+3]
    mov al, [rsp+PREV]
.Lcl_fill:
    lea rdi, [rsp+rbx]
    add ebx, ecx
    cmp ebx, r13d
    ja .Lfail
    rep stosb
.Lcl_advance:
    cmp ebx, r13d
    je .Lcode_ready
    dec r14d
    jnz .Lcl_token
.Lcode_ready:
    mov rdi, r12
    mov rsi, rsp
    mov edx, r13d
    call .Lbuild
    add rsp, 2952
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* For large entropy maps we keep canonical length counts and two lengths
 * per byte instead of a fixed fast table + binary tree. This path trades
 * speed for memory without dropping sparse or high-numbered code groups.
 * The tree pointer is tagged +1. Word 0 is 1+symbol for singletons, zero
 * otherwise, words 1..15 count symbols. All alphabets have even size. */
.Lcompact_build:
    cmp r8d, 1
    jne .Lcompact_levels
    inc r9d
    mov [rdi-1], r9w
    add rsp, 72
    ret
.Lcompact_levels:
    mov ecx, 1
    mov eax, 1
.Lcompact_level:
    mov r8d, [rsp+rcx*4]
    mov [rdi+rcx*2-1], r8w
    add eax, eax
    sub eax, r8d
    jb .Lfail
    inc ecx
    cmp ecx, 16
    jb .Lcompact_level
    test eax, eax
    jnz .Lfail
    xor ecx, ecx
    shr edx, 1
.Lpack_pair:
    movzx eax, word ptr [rsi+rcx*2]
    mov r8d, eax
    shr r8d, 4
    or eax, r8d
    mov [rdi+rcx+31], al
    inc ecx
    cmp ecx, edx
    jb .Lpack_pair
    add rsp, 72
    ret

.section .rodata
.balign 16
.Lnibbles: .fill 16,1,15
.text
.Lcompact_sym:
    movzx eax, word ptr [rdi-1]
    test eax, eax
    jz .Lcanonical
    dec eax
    ret
.Lcanonical:
    peek
    mov r8d, eax
    xor ecx, ecx
    xor eax, eax
.Lcanonical_bit:
    inc ecx
    shr r8d, 1
    adc eax, eax
    movzx edx, word ptr [rdi+rcx*2-1]
    cmp eax, edx
    jb .Lselect_rank
    sub eax, edx
    jmp .Lcanonical_bit
.Lselect_rank:
    /* ecx = length, eax = zero-based rank among symbols with this length.
     * Count matching packed nibbles 32 symbols at a time. Tables are
     * rounded to 16 bytes; zero padding cannot match a nonzero length. */
    imul edx, ecx, 0x01010101
    movd xmm0, edx
    pshufd xmm0, xmm0, 0
    movdqa xmm1, [rip+.Lnibbles]
    pxor xmm5, xmm5
    xor esi, esi
.Lrank_block:
    movdqu xmm2, [rdi+rsi+31]
    movdqa xmm3, xmm2
    psrlw xmm3, 4
    pand xmm2, xmm1
    pand xmm3, xmm1
    pcmpeqb xmm2, xmm0
    pcmpeqb xmm3, xmm0
    pxor xmm4, xmm4
    psubb xmm4, xmm2
    psubb xmm4, xmm3
    psadbw xmm4, xmm5
    pshufd xmm6, xmm4, 0xee
    paddd xmm4, xmm6
    movd edx, xmm4
    cmp eax, edx
    jb .Lrank_found
    sub eax, edx
    add esi, 16
    jmp .Lrank_block
.Lrank_found:
    movdqa xmm4, xmm2
    punpcklbw xmm2, xmm3
    punpckhbw xmm4, xmm3
    pmovmskb r8d, xmm4
    pmovmskb edx, xmm2
    shl r8d, 16
    or edx, r8d
    test eax, eax
    jz .Lrank_first
.Lrank_clear:
    lea r8d, [rdx-1]
    and edx, r8d
    dec eax
    jnz .Lrank_clear
.Lrank_first:
    bsf edx, edx
    lea eax, [rdx+rsi*2]
    jmp .Lconsume
