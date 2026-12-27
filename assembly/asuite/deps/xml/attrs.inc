/* Start-tag attributes. HTML discards duplicate keys after the first;
 * XML namespace declarations are stored separately from normal attrs. */
.Lattributes:
    push r13
.Lat_loop:
    call .Lws
    mov r13,rax
    mov al,[rbx]
    cmp al,'>'
    je .Lat_end
    cmp al,'/'
    je .Lat_slash
    test al,al
    jz .Lat_eof
    inc dword ptr [r15+NATTS]
    cmp dword ptr [r15+NATTS],1024
    ja .Lreject
    cmp dword ptr [r15+MODE],0
    jne .Lat_html
    test r13,r13
    jz .Lreject
    call .Lxml_name
    call .Lquote
    jmp .Lat_quoted
.Lat_html:
    call .Lhtml_name
    call .Lws
    cmp byte ptr [rbx],'='
    jne .Lat_empty
    inc rbx
    call .Lws
    mov cl,[rbx]
    cmp cl,39
    je 1f
    cmp cl,34
    jne .Lat_unquoted
1:  inc rbx
.Lat_quoted:
    mov rdi,rbx
    movzx eax,cl
    imul eax,eax,0x01010101
    movd xmm4,eax
    pshufd xmm4,xmm4,0
    pxor xmm3,xmm3
    cmp dword ptr [r15+MODE],0
    jne 1f
    scan_markup 1,1
    cmp byte ptr [rbx],cl
    jne 1f
    mov byte ptr [rbx],0
    mov [r15+VALUE],rdi
    inc rbx
    jmp .Lat_register
1:  scan_markup
    mov al,[rbx]
    cmp al,cl
    je 3f
    test al,al
    jz 4f
    cmp dword ptr [r15+MODE],0   /* literal '<' only allowed in HTML */
    je .Lreject
    inc rbx
    jmp 1b
3:  mov esi,1
    call .Ldecode
    inc rbx
    jmp .Lat_register
4:  cmp dword ptr [r15+MODE],0
    je .Lreject
    jmp .Lat_value
.Lat_unquoted:
    mov rdi,rbx
1:  mov al,[rbx]
    cmp al,'>'
    je .Lat_value
    cmp al,32
    je .Lat_value
    cmp al,10
    je .Lat_value
    cmp al,9
    je .Lat_value
    cmp al,12
    je .Lat_value
    test al,al
    jz .Lat_value
    inc rbx
    jmp 1b
.Lat_empty:
    mov rdi,rbx
.Lat_value:
    mov esi,1
    call .Ldecode
.Lat_register:
    cmp dword ptr [r15+DISCARD],0
    jne .Lat_drop
    cmp dword ptr [r15+MODE],0
    jne .Lat_normal
    mov rax,[r15+TMPNAME]
    /* Test source name with scalar reads: TMPNAME has exact allocation. */
    cmp byte ptr [rax],'x'
    jne .Lat_normal
    cmp byte ptr [rax+1],'m'
    jne .Lat_normal
    cmp byte ptr [rax+2],'l'
    jne .Lat_normal
    cmp byte ptr [rax+3],'n'
    jne .Lat_normal
    cmp byte ptr [rax+4],'s'
    jne .Lat_normal
    cmp byte ptr [rax+5],0
    je .Lat_default
    cmp byte ptr [rax+5],':'
    jne .Lat_normal
    mov rdi,[r15+VALUE]
    cmp byte ptr [rdi],0
    je .Lreject
    lea rdi,[rax+6]
    call strlen@PLT
    lea rdx,[rax+1]
    mov rdi,[r15+TMPNAME]
    lea rsi,[rdi+6]
    call memmove@PLT
    jmp .Lat_ns
.Lat_default:
    mov qword ptr [r15+TMPNAME],0
.Lat_ns:
    call .Lnamespace
    jmp .Lat_loop
.Lat_normal:
    mov r13,[r12+ATTR]
1:  test r13,r13
    jz 3f
    charge
    mov rdi,[r13+NAME]
    mov rsi,[r15+TMPNAME]
    call .Lsame
    je 2f
    mov r13,[r13+NEXT]
    jmp 1b
2:  cmp dword ptr [r15+MODE],0
    je .Lreject
.Lat_drop:
    call .Ldrop_pair
    jmp .Lat_loop
3:  mov edi,2
    mov rsi,r12
    call .Lmake
    mov rsi,rax
    call .Ltext_node
    jmp .Lat_loop
.Lat_slash:
    inc rbx
    cmp byte ptr [rbx],'>'
    je 1f
    cmp dword ptr [r15+MODE],0
    jne .Lat_loop
    jmp .Lreject
1:  inc rbx
    mov eax,1
    pop r13
    ret
.Lat_end:
    inc rbx
    xor eax,eax
    pop r13
    ret
.Lat_eof:
    cmp dword ptr [r15+MODE],0
    je .Lreject
    xor eax,eax
    pop r13
    ret

/* NULL-aware equality with comparison quota. In particular, huge common
 * prefixes of namespace URIs can't force unbounded repeated comparisons.
 * Returns ZF=1 iff equal. Clobbers eax, rcx, rdi, rsi. */
.Lsame:
    cmp rdi,rsi
    je 3f
    test rdi,rdi
    jz 4f
    test rsi,rsi
    jz 4f
    xor ecx,ecx
1:  mov al,[rdi+rcx]
    cmp al,[rsi+rcx]
    jne 2f
    test al,al
    je 2f
    inc rcx
    jmp 1b
2:  sub [r15+WORK],ecx
    js .Lreject
    cmp al,[rsi+rcx]
3:  ret
4:  cmp rdi,rsi
    ret

.section .rodata
.Lxmlns: .asciz "xmlns"
.text
.Lnamespace:
    push r13
    mov r13,[r12+NSDEF]
1:  test r13,r13
    jz 2f
    charge
    mov rdi,[r13+PREFIX]
    mov rsi,[r15+TMPNAME]
    call .Lsame
    je .Lreject
    mov r13,[r13]
    jmp 1b
2:  mov rdi,[r15+TMPNAME]
    lea rsi,[rip+.Lxmlns]
    call .Lsame
    je .Lreject
    mov rdi,[r15+VALUE]
    lea rsi,[rip+.Lxmlnsuri]
    call .Lsame
    je .Lreject
    mov rdi,[r15+TMPNAME]
    lea rsi,[rip+.Lxml]
    call .Lsame
    sete r13b
    mov rdi,[r15+VALUE]
    lea rsi,[rip+.Lxmluri]
    call .Lsame
    sete al
    cmp al,r13b
    jne .Lreject
    test al,al                    /* the xml binding is always implicit */
    jz 4f
    cmp dword ptr [r15+XML_DECLARED],0
    jne .Lreject
    mov dword ptr [r15+XML_DECLARED],1
    pop r13
    jmp .Ldrop_pair
4:  dec dword ptr [r15+BUDGET]
    js .Lreject
    mov esi,48
    call .Lpool_zero
    test rax,rax
    jz .Lreject
    mov dword ptr [rax+KIND],18
    mov rcx,[r15+TMPNAME]
    mov [rax+PREFIX],rcx
    mov rcx,[r15+VALUE]
    mov [rax+HREF],rcx
    mov qword ptr [r15+TMPNAME],0
    mov qword ptr [r15+VALUE],0
    mov rcx,[r15+NSTAIL]
    mov [r15+NSTAIL],rax
    test rcx,rcx
    jz 3f
    mov [rcx],rax
    pop r13
    ret
3:  mov [r12+NSDEF],rax
    pop r13
    ret

/* Bind after the whole tag, so the last declaration can qualify the first
 * attribute or the tag itself. Reject duplicate expanded attribute names. */
.Lbind:
    push r13
    push r14
    sub rsp,8
    mov rdi,r12
    call .Lresolve
    mov r13,[r12+ATTR]
1:  test r13,r13
    jz 5f
    mov rdi,r13
    call .Lresolve
    cmp qword ptr [r13+NS],0
    je 4f
    mov r14,[r13+PREV]
2:  test r14,r14
    jz 4f
    charge
    cmp qword ptr [r14+NS],0
    je 3f
    mov rdi,[r13+NAME]
    mov rsi,[r14+NAME]
    call .Lsame
    jne 3f
    mov rdi,[r13+NS]
    mov rdi,[rdi+HREF]
    mov rsi,[r14+NS]
    mov rsi,[rsi+HREF]
    call .Lsame
    je .Lreject
3:  mov r14,[r14+PREV]
    jmp 2b
4:  mov r13,[r13+NEXT]
    jmp 1b
5:  add rsp,8
    pop r14
    pop r13
    ret

.Lresolve:
    push rbp
    push r13
    push r14
    sub rsp,16
    mov rbp,rdi
    mov rdi,[rbp+NAME]
    mov esi,':'
    call strchr@PLT
    mov [rsp],rax
    test rax,rax
    jz 1f
    mov byte ptr [rax],0
    mov rdi,[rbp+NAME]
    mov [rsp+8],rdi
    lea rsi,[rip+.Lxmlns]
    call .Lsame
    je .Lreject
    jmp 2f
1:  cmp dword ptr [rbp+KIND],2
    je .Lresolved
    mov qword ptr [rsp+8],0
2:  mov r13,r12
3:  cmp r13,[r15+DOCUMENT]
    je .Lunknown
    charge
    mov r14,[r13+NSDEF]
4:  test r14,r14
    jz 5f
    charge
    mov rdi,[r14+PREFIX]
    mov rsi,[rsp+8]
    call .Lsame
    je .Lfound_ns
    mov r14,[r14]
    jmp 4b
5:  mov r13,[r13+PARENT]
    jmp 3b
.Lunknown:
    mov rdi,[rsp+8]
    test rdi,rdi
    jz .Lresolved
    lea rsi,[rip+.Lxml]
    call .Lsame
    je .Limplicit
    /* libxml2 retains undeclared prefixes literally, e.g. xlink:href. */
    mov rax,[rsp]
    mov byte ptr [rax],':'
    jmp .Lresolved
.Limplicit:
    mov r14,[r13+OLDNS]
    test r14,r14
    jnz .Lfound_ns
    mov esi,48
    call .Lpool_zero
    test rax,rax
    jz .Lreject
    mov [r13+OLDNS],rax
    mov r14,rax
    mov dword ptr [rax+KIND],18
    lea rdi,[rip+.Lxml]
    call .Ldupz
    test rax,rax
    jz .Lreject
    mov [r14+PREFIX],rax
    lea rdi,[rip+.Lxmluri]
    call .Ldupz
    test rax,rax
    jz .Lreject
    mov [r14+HREF],rax
.Lfound_ns:
    mov rax,[r14+HREF]
    cmp byte ptr [rax],0
    je .Lresolved
    mov [rbp+NS],r14
    mov rdi,[rsp]
    test rdi,rdi
    jz .Lresolved
    inc rdi
    call strlen@PLT
    lea rdx,[rax+1]
    mov rsi,[rsp]
    inc rsi
    mov rdi,[rbp+NAME]
    call memmove@PLT
.Lresolved:
    add rsp,16
    pop r14
    pop r13
    pop rbp
    ret
