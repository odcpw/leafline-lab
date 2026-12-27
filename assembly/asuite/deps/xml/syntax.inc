/* Validate before tokenizing. Padded copy always has at least 32 trailing
 * zero bytes: fixed-width lookahead never touches the caller's padding. */
.section .rodata
.p2align 4
.Lc0:     .fill 16,1,31
.Ltab:    .fill 16,1,9
.Llf:     .fill 16,1,10
.Lspaces: .fill 16,1,32
.Lamps:   .fill 16,1,38
.Llt:     .fill 16,1,60
.Lrbr:    .fill 16,1,93
.text
.Lnormalize:
    sub rsp,8
    movdqa xmm1,[rip+.Lspaces]
    movdqa xmm6,[rip+.Llf]
    movdqa xmm7,[rip+.Ltab]
    lea r10,[rbx+r14-32]
    mov rsi,rbx
    mov rax,[rbx]
    and eax,0xffffff
    cmp eax,0xbfbbef
    jne 1f
    add rsi,3
/* A signed comparison selects every non-ASCII byte and ASCII control,
 * including the zero sentinel. Stop at the first one, never skipping a
 * continuation, embedded NUL or CR. Until a BOM/CRLF is removed there
 * is no need to store anything on the ordinary path. */
1:  cmp rbx,rsi
    jne .Lnorm_shift
.Lnorm_scan:
    movdqa xmm0,xmm1
    movdqu xmm2,[rsi]
    pcmpgtb xmm0,xmm2
    movdqa xmm3,xmm2
    pcmpeqb xmm2,xmm6
    pcmpeqb xmm3,xmm7
    por xmm2,xmm3
    pandn xmm2,xmm0
    pmovmskb eax,xmm2
    test eax,eax
    jnz .Lnorm_hit
    add rsi,16
    /* Long printable runs: reduce four signed tests to one mask. The
     * last two vectors may lie in the 32-byte private zero padding. */
    cmp rsi,r10
    ja .Lnorm_scan
.Lsprint:
    movdqu xmm2,[rsi]
    movdqu xmm3,[rsi+16]
    movdqu xmm4,[rsi+32]
    movdqu xmm5,[rsi+48]
    movdqa xmm8,xmm1
    movdqa xmm9,xmm1
    movdqa xmm10,xmm1
    movdqa xmm11,xmm1
    pcmpgtb xmm8,xmm2
    pcmpgtb xmm9,xmm3
    pcmpgtb xmm10,xmm4
    pcmpgtb xmm11,xmm5
    por xmm8,xmm9
    por xmm10,xmm11
    por xmm8,xmm10
    pmovmskb eax,xmm8
    test eax,eax
    jnz .Lnorm_scan
    add rsi,64
    cmp rsi,r10
    jbe .Lsprint
    jmp .Lnorm_scan
.Lnorm_hit:
    bsf eax,eax
    add rsi,rax
    /* E1..EC followed by two 80..BF bytes encodes exactly one legal
     * scalar in U+1000..U+CFFF. All irregular ranges still use .Lutf8. */
    mov ecx,[rsi]
    and ecx,0xc0c0ff
    sub ecx,0x8080e1
    cmp ecx,0xec-0xe1
    ja .Lnorm_other
    mov byte ptr [r15+NON_ASCII],1
    add rsi,3
    jmp .Lnorm_scan
.Lnorm_other:
    mov rbx,rsi
    jmp .Lnorm_check
/* Output lags input: a complete block can overlap its source on the
 * left, but a partial block must not clobber the unconsumed suffix. */
.Lnorm_shift:
    movdqa xmm0,xmm1
    movdqu xmm2,[rsi]
    pcmpgtb xmm0,xmm2
    pmovmskb eax,xmm0
    test eax,eax
    jnz .Lnorm_prefix
    movdqu [rbx],xmm2
    add rsi,16
    add rbx,16
    jmp .Lnorm_shift
.Lnorm_prefix:
    bsf ecx,eax
    mov rdi,rbx
    rep movsb
    mov rbx,rdi
.Lnorm_check:
    movzx eax,byte ptr [rsi]
    test eax,eax
    jz 6f
    cmp al,128
    jae 4f
    inc rsi
    cmp al,13
    je 2f
    cmp al,10
    je 3f
    cmp al,9
    je 3f
    cmp dword ptr [r15+MODE],0
    je .Lreject
    jmp 3f
2:  mov al,10
    cmp [rsi],al
    jne 3f
    inc rsi
3:  mov [rbx],al
    inc rbx
    jmp 1b
4:  mov byte ptr [r15+NON_ASCII],1
    call .Lutf8
    cmp eax,0xfffe
    jb 5f
    cmp eax,0xffff
    ja 5f
    cmp dword ptr [r15+MODE],0
    je .Lreject
5:  cmp rbx,rsi
    jne .Lnorm_move
    add rsi,rdx
    jmp .Lnorm_scan
.Lnorm_move:
    mov ecx,edx
    mov rdi,rbx
    rep movsb
    mov rbx,rdi
    jmp 1b
6:
    mov rdi,[r15+BASE]
    add rdi,r14
    cmp rsi,rdi
    jne .Lreject                    /* embedded zero */
    pxor xmm0,xmm0
    movdqu [rbx],xmm0
    movdqu [rbx+16],xmm0
    mov rbx,[r15+BASE]
    add rsp,8
    ret

/* Non-ASCII scalar at rsi -> eax, edx length. Reject non-shortest forms,
 * non-scalars and truncated continuation sequences. Clobbers rcx,r8,r9. */
.Lutf8:
    movzx eax,byte ptr [rsi]
    cmp al,0xc2
    jb .Lreject
    cmp al,0xf4
    ja .Lreject
    mov edx,2
    mov r8d,0x80
    cmp al,0xe0
    jb 1f
    inc edx
    mov r8d,0x800
    cmp al,0xf0
    jb 1f
    inc edx
    mov r8d,0x10000
1:  mov ecx,edx
    mov r9d,0x7f
    shr r9d,cl
    and eax,r9d
    mov ecx,1
2:  movzx r9d,byte ptr [rsi+rcx]
    sub r9d,0x80
    cmp r9d,63
    ja .Lreject
    shl eax,6
    or eax,r9d
    inc ecx
    cmp ecx,edx
    jb 2b
    cmp eax,r8d
    jb .Lreject
    cmp eax,0x10ffff
    ja .Lreject
    lea ecx,[rax-0xd800]
    cmp ecx,0x7ff
    jbe .Lreject
    ret

/* Return how many whitespace bytes were consumed. */
.Lws:
    mov rax,rbx
1:  movzx ecx,byte ptr [rbx]
    cmp ecx,32
    je 2f
    cmp ecx,9
    je 2f
    cmp ecx,10
    je 2f
    cmp ecx,12
    jne 3f
    cmp dword ptr [r15+MODE],0
    je 3f
2:  inc rbx
    jmp 1b
3:  neg rax
    add rax,rbx
    ret

/* XML 1.0 (5th edition) NCNameStartChar/NCNameChar. At most one colon,
 * not at either end. Keep literal QName spelling until start-tag end. */
.section .rodata
.p2align 2
.Lname_ranges:
    .long 0xc0,0xd6, 0xd8,0xf6, 0xf8,0x2ff, 0x370,0x37d
    .long 0x37f,0x1fff, 0x200c,0x200d, 0x2070,0x218f, 0x2c00,0x2fef
    .long 0x3001,0xd7ff, 0xf900,0xfdcf, 0xfdf0,0xfffd, 0x10000,0xeffff
    .long 0x110000
.text
.Lxml_name:
    sub rsp,8
    mov rdi,rbx
    mov r10,rbx
1:  movzx eax,byte ptr [rbx]
    cmp al,128
    jae 5f
    mov ecx,eax
    or ecx,32
    sub ecx,'a'
    cmp ecx,25
    jbe 3f
    cmp al,'_'
    je 3f
    cmp rbx,r10
    je .Lreject
    lea ecx,[rax-'0']
    cmp ecx,9
    jbe 3f
    cmp al,'.'
    je 3f
    cmp al,'-'
    je 3f
    cmp al,':'
    jne 4f
    cmp r10,rdi
    jne .Lreject
    lea r10,[rbx+1]
3:  inc rbx
    jmp 1b
4:  add rsp,8
    jmp .Lslice_name
5:  mov rsi,rbx
    call .Lutf8
    lea rcx,[rip+.Lname_ranges]
6:  cmp eax,[rcx]
    jb 7f
    cmp eax,[rcx+4]
    jbe 8f
    add rcx,8
    jmp 6b
7:  cmp rbx,r10
    je .Lreject
    cmp eax,0xb7
    je 8f
    lea ecx,[rax-0x300]
    cmp ecx,0x6f
    jbe 8f
    lea ecx,[rax-0x203f]
    cmp ecx,1
    ja .Lreject
8:  add rbx,rdx
    jmp 1b

/* Prolog: XMLDecl is only legal as the first token. Parse pseudo-attrs
 * separately so quoting, order, version and standalone remain constrained. */
.Ldeclaration:
    cmp dword ptr [rbx],0x6d783f3c /* <?xm */
    jne 9f
    cmp byte ptr [rbx+4],'l'
    jne 9f
    cmp byte ptr [rbx+5],32
    ja 9f
    sub rsp,8
    add rbx,5
    call .Lws
    mov rax,0x006e6f6973726576     /* version */
    mov rdx,[rbx]
    shl rdx,8
    shr rdx,8
    cmp rax,rdx
    jne .Lreject
    add rbx,7
    call .Lquote
    cmp word ptr [rbx],0x2e31
    jne .Lreject
    add rbx,2
    mov rdx,rbx
1:  movzx eax,byte ptr [rbx]
    sub eax,'0'
    cmp eax,9
    ja 2f
    inc rbx
    jmp 1b
2:  cmp rbx,rdx
    je .Lreject
    cmp [rbx],cl
    jne .Lreject
    inc rbx
    mov dword ptr [r12+STANDALONE],-2
    call .Lws
    test eax,eax
    jz 8f
    mov rax,0x676e69646f636e65     /* encoding */
    cmp [rbx],rax
    jne 6f
    add rbx,8
    call .Lquote
    mov rdx,rbx
3:  movzx eax,byte ptr [rbx]
    mov esi,eax
    or esi,32
    sub esi,'a'
    cmp esi,25
    jbe 4f
    cmp rbx,rdx
    je .Lreject
    cmp al,cl
    je 5f
    cmp al,'-'
    je 4f
    cmp al,'_'
    je 4f
    cmp al,'.'
    je 4f
    sub eax,'0'
    cmp eax,9
    ja .Lreject
4:  inc rbx
    jmp 3b
5:  test dword ptr [r15+OPTIONS],0x200000
    jnz .Lenc_ok
    cmp byte ptr [r15+FORCED],0
    jne .Lenc_ok
    mov byte ptr [rbx],0            /* consumed quote, in the private copy */
    mov rdi,rdx
    call .Lcheck_encoding
.Lenc_ok:
    inc rbx
    call .Lws
    test eax,eax
    jz 8f
6:  mov rax,0x6f6c61646e617473     /* standalone */
    cmp [rbx],rax
    jne 8f
    cmp word ptr [rbx+8],0x656e
    jne .Lreject
    add rbx,10
    call .Lquote
    mov eax,[rbx]
    and eax,0xffffff
    cmp eax,0x736579
    jne 7f
    mov dword ptr [r12+STANDALONE],1
    add rbx,3
    jmp .Ldecl_end
7:  cmp word ptr [rbx],0x6f6e
    jne .Lreject
    mov dword ptr [r12+STANDALONE],0
    add rbx,2
.Ldecl_end:
    cmp [rbx],cl
    jne .Lreject
    inc rbx
    call .Lws
8:  cmp word ptr [rbx],0x3e3f
    jne .Lreject
    add rbx,2
    add rsp,8
9:  ret

/* The reader forces UTF-8 or asks for detection. For ASCII-only artwork
 * the common legacy declarations below are also byte-for-byte identical.
 * Never guess an encoding or reinterpret bytes after preflight. */
.section .rodata
.Lutf_names: .asciz "UTF-8", "UTF8", ""
.Lascii_names: .asciz "ASCII", "US-ASCII", "ISO-8859-1", "Windows-1252", ""
.text
.Lcheck_encoding:
    push r13
    push r14
    sub rsp,8
    mov r13,rdi
    lea r14,[rip+.Lutf_names]
1:  mov rdi,r13
    mov rsi,r14
    call strcasecmp@PLT
    test eax,eax
    jz 3f
2:  inc r14
    cmp byte ptr [r14-1],0
    jne 2b
    cmp byte ptr [r14],0
    jne 1b
    cmp byte ptr [r15+FORCED],0
    jne .Lreject
    cmp byte ptr [r15+NON_ASCII],0
    jne .Lreject
    lea rax,[rip+.Lascii_names]
    cmp r14,rax
    jae .Lreject
    mov r14,rax
    jmp 1b
3:  add rsp,8
    pop r14
    pop r13
    ret

.Lquote:
    sub rsp,8
    call .Lws
    cmp byte ptr [rbx],'='
    jne .Lreject
    inc rbx
    call .Lws
    add rsp,8
.Lqstart:
    mov cl,[rbx]
    cmp cl,34
    je 1f
    cmp cl,39
    jne .Lreject
1:  inc rbx
    ret

/* XML miscellaneous nodes; PI and DTD stay visible to the SVG preflight. */
.Lpi:
    inc rbx
    call .Lxml_name
    mov rdi,rax
    lea rsi,[rip+.Lxml]
    call strcasecmp@PLT
    test eax,eax
    jz .Lreject
    call .Lws
    mov rdi,rbx
    test rax,rax
    jnz 1f
    cmp word ptr [rbx],0x3e3f
    jne .Lreject
    jmp 3f
1:  cmp byte ptr [rbx],0
    je .Lreject
    cmp word ptr [rbx],0x3e3f
    je 2f
    inc rbx
    jmp 1b
2:  call .Lliteral
3:  add rbx,2
    mov edi,7
    mov rsi,r12
    call .Lmake
    jmp .Lloop

.Lbang:
    inc rbx
    cmp word ptr [rbx],0x2d2d
    je .Lxml_comment
    mov rax,[rbx]
    shl rax,8
    mov rcx,0x45505954434f4400     /* DOCTYPE */
    cmp rax,rcx
    je .Ldoctype
    mov rcx,0x5b41544144435b00     /* [CDATA[ */
    cmp rax,rcx
    jne .Lreject
    cmp r12,[r15+DOCUMENT]
    je .Lreject
    add rbx,7
    mov rdi,rbx
1:  mov eax,[rbx]
    test al,al
    jz .Lreject
    and eax,0xffffff
    cmp eax,0x3e5d5d
    je 2f
    inc rbx
    jmp 1b
2:  call .Lliteral
    add rbx,3
    mov edi,4
    mov rsi,r12
    call .Lmake
    jmp .Lloop

.Lxml_comment:
    add rbx,2
    mov rdi,rbx
    call .Luntil_dashes
    call .Lliteral
    add rbx,3
.Lput_comment:
    lea rdi,[rip+.Lcomment]
    call .Lcopy_name
    mov edi,8
    mov rsi,r12
    call .Lmake
    jmp .Lloop
.Luntil_dashes:
    cmp byte ptr [rbx],0
    je .Lreject
    cmp word ptr [rbx],0x2d2d
    je 1f
    inc rbx
    jmp .Luntil_dashes
1:  cmp byte ptr [rbx+2],'>'
    jne .Lreject
    ret

/* Ignore external identifiers (never open them). Only an empty or comment-
 * only internal subset can be represented: no entity, parameter entity,
 * element, notation or attribute-list declarations, no substitutions. */
.Ldoctype:
    cmp r12,[r15+DOCUMENT]
    jne .Lreject
    cmp qword ptr [r15+ROOT],0
    jne .Lreject
    cmp qword ptr [r12+DTD],0
    jne .Lreject
    add rbx,7
    call .Lneed_ws
    call .Lxml_name
    call .Lws
    test eax,eax
    jz 3f
    mov rax,[rbx]
    shl rax,16
    mov rcx,0x4d45545359530000     /* SYSTEM */
    cmp rax,rcx
    je 2f
    mov rcx,0x43494c4255500000     /* PUBLIC */
    cmp rax,rcx
    jne 3f
    add rbx,6
    call .Lexternal_id
    /* XML PubidLiteral has a narrower alphabet than SystemLiteral. */
    lea rdi,[rip+.Lpubid_chars]
.section .rodata
.Lpubid_chars: .asciz " \n-'()+,./:=?;!*#@$_%"
.text
.Lpubid_loop:
    movzx eax,byte ptr [r13]
    inc r13
    cmp r13,rbx
    je 1f
    lea ecx,[rax-'0']
    cmp ecx,9
    jbe .Lpubid_loop
    mov ecx,eax
    or ecx,32
    sub ecx,'a'
    cmp ecx,25
    jbe .Lpubid_loop
    mov rdx,rdi
.Lpubid_byte:
    cmp byte ptr [rdx],0
    je .Lreject
    inc rdx
    cmp [rdx-1],al
    je .Lpubid_loop
    jmp .Lpubid_byte
2:  add rbx,6
1:  call .Lexternal_id
    call .Lws
3:  cmp byte ptr [rbx],'['
    jne 6f
    inc rbx
4:  call .Lws
    cmp byte ptr [rbx],']'
    je 5f
    cmp dword ptr [rbx],0x2d2d213c
    jne .Lreject
    add rbx,4
    call .Luntil_dashes
    add rbx,3
    jmp 4b
5:  inc rbx
    call .Lws
6:  cmp byte ptr [rbx],'>'
    jne .Lreject
    inc rbx
    mov edi,14
    mov rsi,r12
    call .Lmake
    mov [r12+DTD],rax
    jmp .Lloop
.Lexternal_id:
    sub rsp,8
    call .Lneed_ws
    call .Lqstart
    mov r13,rbx
    add rsp,8
1:  cmp byte ptr [rbx],0
    je .Lreject
    inc rbx
    cmp [rbx-1],cl
    jne 1b
    ret
.Lneed_ws:
    sub rsp,8
    call .Lws
    add rsp,8
    test rax,rax
    jz .Lreject
    ret
