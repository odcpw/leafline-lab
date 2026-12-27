/* Once a pooled tree accepts external allocations xmlFreeDoc must walk
 * its links to release those, then release the original parse wholesale.
 * rbx is the mutated owner, rdi the replaced string if any. */
.macro dirty bit=0
    pooled rbx
    jne .Lheap\@
    mov rax,[rbx+DOC]
    mov byte ptr [rax+DIRTY],1
    .if \bit
    test byte ptr [rbx+OWN],\bit
    jnz .Lheap\@
    or byte ptr [rbx+OWN],\bit
    xor edi,edi
    .endif
.Lheap\@:
.endm

begin xmlNodeSetName
    test rdi,rdi
    jz 3f
    test rsi,rsi
    jz 3f
    mov eax,[rdi+TYPE]
    cmp eax,1
    je 1f
    cmp eax,2
    je 1f
    cmp eax,7
    jne 3f
1:  push rbx
    mov rbx,rdi
    mov rdi,rsi
    call strdup@PLT
    test rax,rax
    jz 2f
    mov rdi,[rbx+NAME]
    mov [rbx+NAME],rax
    dirty NEWNAME
    call free@PLT
2:  pop rbx
3:  ret
end xmlNodeSetName

/* Decode character references in a private, writable ASCIIZ copy. The write
 * head never overtakes the read head. No DTD/user-defined entity expansion. */
.Lunescape:
    mov rsi,rdi
.Lu_more:
    movzx eax,byte ptr [rsi]
    inc rsi
    cmp al,'&'
    je .Lu_ref
    mov [rdi],al
    inc rdi
    test al,al
    jnz .Lu_more
    xor eax,eax
    ret
.Lu_bad:
    mov eax,1
    ret
.Lu_ref:
    cmp byte ptr [rsi],'#'
    je .Lu_num
    xor edx,edx
    mov ecx,4
.Lu_name:
    movzx eax,byte ptr [rsi]
    inc rsi
    cmp al,';'
    je .Lu_match
    test al,al
    jz .Lu_bad
    dec ecx
    js .Lu_bad
    shl edx,8
    or edx,eax
    jmp .Lu_name
.Lu_match:
    mov al,'&'
    cmp edx,0x616d70             /* amp */
    je .Lu_one
    mov al,'<'
    cmp edx,0x6c74               /* lt */
    je .Lu_one
    mov al,'>'
    cmp edx,0x6774               /* gt */
    je .Lu_one
    mov al,34
    cmp edx,0x71756f74           /* quot */
    je .Lu_one
    mov al,39
    cmp edx,0x61706f73           /* apos */
    jne .Lu_bad
.Lu_one:
    mov [rdi],al
    inc rdi
    jmp .Lu_more
.Lu_num:
    inc rsi
    mov ecx,10
    cmp byte ptr [rsi],'x'
    jne 1f
    inc rsi
    mov ecx,16
1:  xor edx,edx
.Lu_digit:
    movzx eax,byte ptr [rsi]
    inc rsi
    cmp al,';'
    je .Lu_scalar
    sub eax,'0'
    cmp eax,9
    jbe 1f
    cmp ecx,16
    jne .Lu_bad
    or eax,32
    sub eax,'a'-'0'
    cmp eax,5
    ja .Lu_bad
    add eax,10
1:  imul edx,ecx
    add edx,eax
    cmp edx,0x10ffff
    ja .Lu_bad
    jmp .Lu_digit
.Lu_scalar:
    mov eax,edx
    cmp edx,32
    jae 1f
    cmp edx,9
    je .Lu_one
    cmp edx,10
    je .Lu_one
    cmp edx,13
    je .Lu_one
    jmp .Lu_bad
1:  cmp edx,128
    jb .Lu_one
    cmp edx,0x800
    jb .Lu_two
    lea ecx,[rdx-0xd800]
    cmp ecx,0x7ff
    jbe .Lu_bad
    lea ecx,[rdx-0xfffe]
    cmp ecx,1
    jbe .Lu_bad
    cmp edx,0x10000
    jb .Lu_three
    shr eax,18
    or al,0xf0
    mov [rdi],al
    inc rdi
    mov eax,edx
    shr eax,12
    and al,63
    or al,128
    jmp .Lu_mid
.Lu_three:
    shr eax,12
    or al,0xe0
.Lu_mid:
    mov [rdi],al
    inc rdi
    mov eax,edx
    shr eax,6
    and al,63
    or al,128
    jmp .Lu_tail
.Lu_two:
    shr eax,6
    or al,0xc0
.Lu_tail:
    mov [rdi],al
    inc rdi
    mov eax,edx
    and al,63
    or al,128
    jmp .Lu_one

/* Element/attribute mutations replace the child list atomically after all
 * allocations. Text, CDATA, comment and PI values are literal strings. */
begin xmlNodeSetContent
    save
    mov rbx,rdi
    xor r12d,r12d
    xor r13d,r13d
    test rbx,rbx
    jz .Lset_invalid
    mov r14d,[rbx+TYPE]
    test rsi,rsi
    jz .Lset_dispatch
    mov rdi,rsi
    call strdup@PLT
    mov r12,rax
    test rax,rax
    jz .Lset_oom
.Lset_dispatch:
    cmp r14d,1
    je .Lset_children
    cmp r14d,2
    je .Lset_children
    cmp r14d,3
    je .Lset_leaf
    cmp r14d,4
    je .Lset_leaf
    cmp r14d,7
    je .Lset_leaf
    cmp r14d,8
    jne .Lset_invalid
.Lset_leaf:
    mov rdi,[rbx+TEXT]
    mov [rbx+TEXT],r12
    dirty NEWTEXT
    call free@PLT
    jmp .Lset_ok
.Lset_children:
    test r12,r12
    jz .Lset_swap
    cmp byte ptr [r12],0
    jne .Lset_text
    mov rdi,r12
    call free@PLT
    jmp .Lset_swap
.Lset_text:
    mov rdi,r12
    call .Lunescape
    test eax,eax
    jnz .Lset_invalid
    mov edi,1
    mov esi,NODESIZE
    call calloc@PLT
    test rax,rax
    jz .Lset_oom
    mov r13,rax
    lea rdi,[rip+.Ltext]
    call strdup@PLT
    test rax,rax
    jz .Lset_oom
    mov [r13+NAME],rax
    mov dword ptr [r13+TYPE],3
    mov [r13+PARENT],rbx
    mov rax,[rbx+DOC]
    mov [r13+DOC],rax
    mov [r13+TEXT],r12
.Lset_swap:
    dirty
    mov r12,[rbx+CHILD]
    mov [rbx+CHILD],r13
    mov [rbx+LAST],r13
.Lset_release:
    test r12,r12
    jz .Lset_ok
    mov rdi,r12
    mov r12,[r12+NEXT]
    call .Lfree_node
    jmp .Lset_release
.Lset_oom:
    mov rdi,r13
    call free@PLT
    mov r14d,-1
    jmp .Lset_fail
.Lset_invalid:
    mov r14d,1
.Lset_fail:
    mov rdi,r12
    call free@PLT
    mov eax,r14d
    jmp .Lset_done
.Lset_ok:
    xor eax,eax
.Lset_done:
    restore
end xmlNodeSetContent

/* Allocate a single detached xmlNs with independent storage for both strings. */
.Lmake_ns:
    push rbx
    push r12
    push r13
    mov r12,rsi
    mov r13,rdx
    mov edi,1
    mov esi,NSSIZE
    call calloc@PLT
    mov rbx,rax
    test rax,rax
    jz 3f
    mov dword ptr [rbx+TYPE],18
    test r12,r12
    jz 1f
    mov rdi,r12
    call strdup@PLT
    mov [rbx+HREF],rax
    test rax,rax
    jz 2f
1:  test r13,r13
    jz 3f
    mov rdi,r13
    call strdup@PLT
    mov [rbx+PREFIX],rax
    test rax,rax
    jnz 3f
2:  mov rdi,rbx
    call .Lfree_defs
    xor ebx,ebx
3:  mov rax,rbx
    pop r13
    pop r12
    pop rbx
    ret

/* Prefix identity, including NULL denoting the default namespace. */
.Lprefix_cmp:
    cmp rdi,rsi
    je 1f
    mov eax,1
    test rdi,rdi
    jz 2f
    test rsi,rsi
    jnz strcmp@PLT
2:  ret
1:  xor eax,eax
    ret

begin xmlNewNs
    test rdi,rdi
    jz .Lmake_ns
    save
    cmp dword ptr [rdi+TYPE],1
    jne .Lns_bad
    mov r15,rdi
    lea rbx,[rdi+DEFS]
    mov r12,rsi
    mov r13,rdx
.Lns_loop:
    mov r14,[rbx]
    test r14,r14
    jz .Lns_append
    mov rdi,[r14+PREFIX]
    mov rsi,r13
    call .Lprefix_cmp
    test eax,eax
    jz .Lns_bad
    lea rbx,[r14+NSNEXT]
    jmp .Lns_loop
.Lns_append:
    mov rsi,r12
    mov rdx,r13
    call .Lmake_ns
    mov [rbx],rax
    mov r12,rax
    mov rbx,r15
    dirty
    mov rax,r12
    jmp .Lns_done
.Lns_bad:
    xor eax,eax
.Lns_done:
    restore
end xmlNewNs
