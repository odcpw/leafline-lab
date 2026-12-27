.section .rodata
.Llt:        .asciz "&lt;"
.Lgt:        .asciz "&gt;"
.Lamp:       .asciz "&amp;"
.Lquote:     .asciz "&quot;"
.Lcr:        .asciz "&#13;"
.Llf:        .asciz "&#10;"
.Ltab:       .asciz "&#9;"
.Lopen:      .asciz "<"
.Lclose:     .asciz ">"
.Lshut:      .asciz "/>"
.Lendtag:    .asciz "</"
.Lspace:     .asciz " "
.Lcolon:     .asciz ":"
.Leq:        .asciz "=\""
.Ldq:        .asciz "\""
.Lxmlns:     .asciz " xmlns"
.Lcdopen:    .asciz "<![CDATA["
.Lcdclose:   .asciz "]]>"
.Lcdsplit:   .asciz "]]]]><![CDATA[>"
.Lcomopen:   .asciz "<!--"
.Lcomclose:  .asciz "-->"
.Ldashes:    .asciz "--"
.Lpiopen:    .asciz "<?"
.Lpiclose:   .asciz "?>"
.text

/* Escape for XML, not HTML. Preserve UTF-8 bytes. edx=1 attributes also
 * escape quotes and whitespace subject to attribute normalization. */
.Lescape:
    test rsi,rsi
    jz .Lesc_empty
    save
    mov rbx,rdi
    mov r12,rsi
    mov r13,rsi
    mov r14d,edx
.Lesc_loop:
    movzx eax,byte ptr [r13]
    cmp al,32
    jb .Lesc_low
    lea r15,[rip+.Lamp]
    cmp al,'&'
    je .Lesc_emit
    lea r15,[rip+.Llt]
    cmp al,'<'
    je .Lesc_emit
    lea r15,[rip+.Lgt]
    cmp al,'>'
    je .Lesc_emit
    test r14d,r14d
    jz .Lesc_next
    lea r15,[rip+.Lquote]
    cmp al,34
    je .Lesc_emit
.Lesc_next:
    inc r13
    jmp .Lesc_loop
.Lesc_low:
    test al,al
    jz .Lesc_finish
    lea r15,[rip+.Lcr]
    cmp al,13
    je .Lesc_emit
    lea r15,[rip+.Llf]
    cmp al,10
    je .Lesc_ws
    lea r15,[rip+.Ltab]
    cmp al,9
    jne .Lesc_bad
.Lesc_ws:
    test r14d,r14d
    jz .Lesc_next
.Lesc_emit:
    cmp r13,r12
    je 1f
    mov rdi,rbx
    mov rsi,r12
    mov rdx,r13
    sub rdx,r12
    call .Lappend
    test eax,eax
    jnz .Lesc_done
1:  mov rdi,rbx
    mov rsi,r15
    call .Lputs
    test eax,eax
    jnz .Lesc_done
    inc r13
    mov r12,r13
    jmp .Lesc_loop
.Lesc_finish:
    mov rdi,rbx
    mov rsi,r12
    mov rdx,r13
    sub rdx,r12
    jz .Lesc_done                /* eax = 0 at the terminating byte */
    call .Lappend
    jmp .Lesc_done
.Lesc_bad:
    mov eax,-1
.Lesc_done:
    restore
.Lesc_empty:
    xor eax,eax
    ret

/* Reject unsafe recovered HTML names rather than paste a delimiter into an
 * XML tag. Non-ASCII input here already passed the parser's UTF-8 checks. */
.Lwrite_name:
    test rsi,rsi
    jz .Lname_bad
    xor edx,edx
.Lname_more:
    movzx eax,byte ptr [rsi+rdx]
    test al,al
    jz .Lname_end
    cmp al,128
    jae .Lname_ok
    cmp al,':'
    je .Lname_ok
    cmp al,'_'
    je .Lname_ok
    mov ecx,eax
    or ecx,32
    sub ecx,'a'
    cmp ecx,25
    jbe .Lname_ok
    test rdx,rdx
    jz .Lname_bad
    cmp al,'.'
    je .Lname_ok
    cmp al,'-'
    je .Lname_ok
    sub eax,'0'
    cmp eax,9
    ja .Lname_bad
.Lname_ok:
    inc rdx
    jmp .Lname_more
.Lname_end:
    test rdx,rdx
    jnz .Lappend
.Lname_bad:
    mov eax,-1
    ret

.macro emit label,fail=.Ldump_error
    mov rdi,rbx
    lea rsi,[rip+\label]
    call .Lputs
    test eax,eax
    jnz \fail
.endm
.macro qname
    mov rsi,[r12+NS]
    test rsi,rsi
    jz .Llocal\@
    mov rsi,[rsi+PREFIX]
    test rsi,rsi
    jz .Llocal\@
    mov rdi,rbx
    call .Lwrite_name
    test eax,eax
    jnz .Ldump_error
    emit .Lcolon
.Llocal\@:
    mov rdi,rbx
    mov rsi,[r12+NAME]
    call .Lwrite_name
    test eax,eax
    jnz .Ldump_error
.endm

/* XML serialization of one subtree (never its siblings). rbx is the
 * destination buffer, r12 the node, r14d the depth, r13 iterates lists. */
.Ldump:
    save
    mov rbx,rdi
    mov r12,rsi
    mov r14d,edx
    cmp edx,MAXDEPTH
    ja .Ldump_error
    mov eax,[r12+TYPE]
    cmp eax,1
    je .Ldump_element
    cmp eax,2
    je .Ldump_attr
    cmp eax,3
    je .Ldump_text
    cmp eax,4
    je .Ldump_cdata
    cmp eax,7
    je .Ldump_pi
    cmp eax,8
    je .Ldump_comment
    jmp .Ldump_error
.Ldump_element:
    emit .Lopen
    qname
    mov r13,[r12+DEFS]
.Ldump_defs:
    test r13,r13
    jz .Ldump_props
    cmp qword ptr [r13+HREF],0
    je .Ldump_nextdef
    mov r15,[r13+PREFIX]
    test r15,r15
    jz .Ldump_decl
    mov rdi,r15
    lea rsi,[rip+.Lxml]
    call strcmp@PLT
    test eax,eax
    jz .Ldump_nextdef
.Ldump_decl:
    emit .Lxmlns
    test r15,r15
    jz 1f
    emit .Lcolon
    mov rdi,rbx
    mov rsi,r15
    call .Lwrite_name
    test eax,eax
    jnz .Ldump_error
1:  emit .Leq
    mov rdi,rbx
    mov rsi,[r13+HREF]
    mov edx,1
    call .Lescape
    test eax,eax
    jnz .Ldump_error
    emit .Ldq
.Ldump_nextdef:
    mov r13,[r13+NSNEXT]
    jmp .Ldump_defs
.Ldump_props:
    mov r13,[r12+PROP]
.Ldump_prop:
    test r13,r13
    jz .Ldump_children
    mov rdi,rbx
    mov rsi,r13
    lea edx,[r14+1]
    call .Ldump
    test eax,eax
    jnz .Ldump_error
    mov r13,[r13+NEXT]
    jmp .Ldump_prop
.Ldump_children:
    mov r13,[r12+CHILD]
    test r13,r13
    jnz .Ldump_pair
    emit .Lshut
    jmp .Ldump_ok
.Ldump_pair:
    emit .Lclose
.Ldump_child:
    mov rdi,rbx
    mov rsi,r13
    lea edx,[r14+1]
    call .Ldump
    test eax,eax
    jnz .Ldump_error
    mov r13,[r13+NEXT]
    test r13,r13
    jnz .Ldump_child
    emit .Lendtag
    qname
    emit .Lclose
    jmp .Ldump_ok
.Ldump_attr:
    emit .Lspace
    qname
    emit .Leq
    mov r13,[r12+CHILD]
.Ldump_value:
    test r13,r13
    jz .Ldump_endvalue
    mov eax,[r13+TYPE]
    sub eax,3
    cmp eax,1
    ja .Ldump_error
    mov rdi,rbx
    mov rsi,[r13+TEXT]
    mov edx,1
    call .Lescape
    test eax,eax
    jnz .Ldump_error
    mov r13,[r13+NEXT]
    jmp .Ldump_value
.Ldump_endvalue:
    emit .Ldq
    jmp .Ldump_ok
.Ldump_text:
    mov rsi,[r12+TEXT]
    xor edx,edx
    call .Lescape
    jmp .Ldump_done
.Ldump_cdata:
    emit .Lcdopen
    mov r13,[r12+TEXT]
    test r13,r13
    jz .Ldump_endcd
.Ldump_split:
    mov rdi,r13
    lea rsi,[rip+.Lcdclose]
    call strstr@PLT
    test rax,rax
    jz .Ldump_cdrest
    mov rdi,rbx
    mov rsi,r13
    mov rdx,rax
    sub rdx,r13
    lea r13,[rax+3]
    call .Lappend
    test eax,eax
    jnz .Ldump_error
    emit .Lcdsplit
    jmp .Ldump_split
.Ldump_cdrest:
    mov rdi,rbx
    mov rsi,r13
    call .Lputs
    test eax,eax
    jnz .Ldump_error
.Ldump_endcd:
    emit .Lcdclose
    jmp .Ldump_ok
.Ldump_pi:
    emit .Lpiopen
    mov rdi,rbx
    mov rsi,[r12+NAME]
    call .Lwrite_name
    test eax,eax
    jnz .Ldump_error
    mov r13,[r12+TEXT]
    test r13,r13
    jz .Ldump_endpi
    mov rdi,r13
    lea rsi,[rip+.Lpiclose]
    call strstr@PLT
    test rax,rax
    jnz .Ldump_error
    emit .Lspace
    mov rdi,rbx
    mov rsi,r13
    call .Lputs
    test eax,eax
    jnz .Ldump_error
.Ldump_endpi:
    emit .Lpiclose
    jmp .Ldump_ok
.Ldump_comment:
    emit .Lcomopen
    mov r13,[r12+TEXT]
    test r13,r13
    jz .Ldump_endcom
    mov rdi,r13
    lea rsi,[rip+.Ldashes]
    call strstr@PLT
    test rax,rax
    jnz .Ldump_error
    mov rdi,r13
    call strlen@PLT
    test rax,rax
    jz .Ldump_endcom
    cmp byte ptr [r13+rax-1],'-'
    je .Ldump_error
    mov rdi,rbx
    mov rsi,r13
    mov rdx,rax
    call .Lappend
    test eax,eax
    jnz .Ldump_error
.Ldump_endcom:
    emit .Lcomclose
.Ldump_ok:
    xor eax,eax
    jmp .Ldump_done
.Ldump_error:
    mov eax,-1
.Ldump_done:
    restore

/* Append the compact XML representation. Retain previous bytes on error. */
begin xmlNodeDump
    test rdi,rdi
    jz .Ldump_bad
    test rdx,rdx
    jz .Ldump_bad
    test r8d,r8d
    jnz .Ldump_bad
    push rbx
    push r12
    sub rsp,8
    mov rbx,rdi
    mov r12d,[rbx+USED]
    mov rsi,rdx
    xor edx,edx
    call .Ldump
    test eax,eax
    jnz .Ldump_rewind
    mov eax,[rbx+USED]
    sub eax,r12d
    jmp .Ldump_exit
.Ldump_rewind:
    mov [rbx+USED],r12d
    mov rdx,[rbx+DATA]
    mov byte ptr [rdx+r12],0
    mov eax,-1
.Ldump_exit:
    add rsp,8
    pop r12
    pop rbx
    ret
.Ldump_bad:
    mov eax,-1
    ret
end xmlNodeDump
