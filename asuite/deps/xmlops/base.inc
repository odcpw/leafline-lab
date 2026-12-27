/* Offsets shared by xmlNode, xmlAttr and xmlDoc. */
.equ TYPE,       8
/* Paired with xml/xml.S. Parser-only XML objects have a tag in ABI
 * padding, not in the application data field. Mutations set the low
 * bits when the current name/text is independently heap-owned. */
.equ OWN,       12
.equ POOLED,    0x504f4f4c
.equ NEWNAME,   1
.equ NEWTEXT,   2
.equ DIRTY,     192
.equ INPUT,     184
.equ LENGTH,    196
.macro pooled node
    mov eax,[\node+OWN]
    and eax,-4
    cmp eax,POOLED
.endm
.equ NAME,      16
.equ CHILD,     24
.equ LAST,      32
.equ PARENT,    40
.equ NEXT,      48
.equ PREV,      56
.equ DOC,       64
/* xmlNode (ns also on xmlAttr). */
.equ NS,        72
.equ TEXT,      80
.equ PROP,      88
.equ DEFS,      96
.equ LINE,     116
.equ NODESIZE, 120
.equ ATYPE,     80
.equ OLDNS,     96    /* on xmlDoc */
/* xmlNs */
.equ NSNEXT,     0
.equ HREF,      16
.equ PREFIX,    24
.equ NSSIZE,    48
/* xmlBuffer */
.equ DATA,       0
.equ USED,       8
.equ CAP,       12
.equ ALLOC,     16
.equ IO,        24
.equ BUFSIZE,   32
.equ MAXBUF,    33554432
.equ MAXDEPTH,  512

.macro begin name
.globl \name
.type \name,@function
\name:
.endm
.macro end name
.size \name,.-\name
.endm
.macro save local=0
    push rbx
    push r12
    push r13
    push r14
    push r15
    .if \local
    sub rsp,\local
    .endif
.endm
.macro restore local=0
    .if \local
    add rsp,\local
    .endif
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.endm

.section .rodata
.Lempty: .byte 0
.Ltext:  .asciz "text"
.Lxml:   .asciz "xml"
.text

begin xmlBufferCreate
    push rbx
    mov edi,1
    mov esi,BUFSIZE
    call calloc@PLT
    mov rbx,rax
    test rax,rax
    jz 1f
    mov edi,4096
    call malloc@PLT
    test rax,rax
    jz 2f
    mov byte ptr [rax],0
    mov [rbx+DATA],rax
    mov [rbx+IO],rax
    mov dword ptr [rbx+CAP],4096
    mov dword ptr [rbx+ALLOC],3
1:  mov rax,rbx
    pop rbx
    ret
2:  mov rdi,rbx
    call free@PLT
    xor eax,eax
    pop rbx
    ret
end xmlBufferCreate

begin xmlBufferFree
    test rdi,rdi
    jz 1f
    push rdi
    mov rdi,[rdi+DATA]
    call free@PLT
    pop rdi
    jmp free@PLT
1:  ret
end xmlBufferFree

begin xmlBufferContent
    xor eax,eax
    test rdi,rdi
    jz 1f
    mov rax,[rdi+DATA]
1:  ret
end xmlBufferContent

begin xmlBufferLength
    xor eax,eax
    test rdi,rdi
    jz 1f
    mov eax,[rdi+USED]
1:  ret
end xmlBufferLength

/* Append a non-aliasing byte span (no trailing NUL counted), return 0/-1.
 * Also used with a zeroed, stack-resident buffer for string values. */
.Lappend:
    save
    mov rbx,rdi
    mov r12,rsi
    mov r13,rdx
    mov r14d,[rbx+USED]
    cmp rdx,MAXBUF-1
    ja .Lap_err
    add r14,rdx
    cmp r14,MAXBUF
    jae .Lap_err
    mov r15d,[rbx+CAP]
    cmp r14,r15
    jb .Lap_copy
    test r15d,r15d
    jnz .Lap_grow
    mov r15d,32
.Lap_grow:
    add r15d,r15d
    cmp r14,r15
    jae .Lap_grow
    mov rdi,[rbx+DATA]
    mov esi,r15d
    call realloc@PLT
    test rax,rax
    jz .Lap_err
    mov [rbx+DATA],rax
    mov [rbx+IO],rax
    mov [rbx+CAP],r15d
.Lap_copy:
    mov edi,[rbx+USED]
    add rdi,[rbx+DATA]
    mov rsi,r12
    mov rdx,r13
    call memcpy@PLT
    mov rdx,[rbx+DATA]
    mov byte ptr [rdx+r14],0
    mov [rbx+USED],r14d
    xor eax,eax
    restore
.Lap_err:
    mov eax,-1
    restore

.Lputs:
    test rsi,rsi
    jz 1f
    sub rsp,8
    push rdi
    push rsi
    mov rdi,rsi
    call strlen@PLT
    mov rdx,rax
    pop rsi
    pop rdi
    add rsp,8
    jmp .Lappend
1:  xor eax,eax
    ret

/* A namespace list belongs to the element that declares it. A node's
 * ns field, by contrast, is a non-owning reference. */
.Lfree_defs:
    push rbx
    test rdi,rdi
    jz 2f
1:  mov rbx,rdi
    cmp dword ptr [rbx+OWN],POOLED
    je 3f
    mov rdi,[rbx+HREF]
    call free@PLT
    mov rdi,[rbx+PREFIX]
    call free@PLT
    mov rdi,rbx
    mov rbx,[rbx+NSNEXT]
    call free@PLT
    jmp 4f
3:  mov rbx,[rbx+NSNEXT]
4:  mov rdi,rbx
    test rdi,rdi
    jnz 1b
2:  pop rbx
    ret

/* Free just the argument's subtree, not siblings or ancestors. Destructively
 * consume child and property heads, using parent links for the return path.
 * This also works during unwinding of a partly constructed subtree. */
begin xmlFreeNode
.Lfree_node:
    test rdi,rdi
    jz .Lfreeret
    cmp dword ptr [rdi+TYPE],18
    je .Lfree_defs
    push rbx
    mov rbx,rdi
    mov qword ptr [rbx+PARENT],0
.Lfree_descend:
    mov eax,[rbx+TYPE]
    cmp eax,1
    jne .Lfree_non_elem
    mov rdi,[rbx+PROP]
    test rdi,rdi
    jz .Lfree_children
    mov rdx,[rdi+NEXT]
    mov [rbx+PROP],rdx
    jmp .Lfree_down
.Lfree_non_elem:
    cmp eax,2
    jne .Lfree_leaf
.Lfree_children:
    mov rdi,[rbx+CHILD]
    test rdi,rdi
    jz .Lfree_self
    mov rdx,[rdi+NEXT]
    mov [rbx+CHILD],rdx
.Lfree_down:
    mov [rdi+PARENT],rbx
    mov rbx,rdi
    jmp .Lfree_descend
.Lfree_self:
    cmp eax,2
    je .Lfree_name
    mov rdi,[rbx+DEFS]
    call .Lfree_defs
    jmp .Lfree_name
.Lfree_leaf:
    cmp eax,14                  /* private DTD has only a name */
    je .Lfree_name
    pooled rbx
    jne 1f
    test byte ptr [rbx+OWN],NEWTEXT
    jz .Lfree_pool_name
1:  mov rdi,[rbx+TEXT]
    call free@PLT
.Lfree_name:
    pooled rbx
    je .Lfree_pool_name
    mov rdi,[rbx+NAME]
    call free@PLT
    mov rdi,rbx
    mov rbx,[rbx+PARENT]
    call free@PLT
    jmp .Lfree_up
.Lfree_pool_name:
    test byte ptr [rbx+OWN],NEWNAME
    jz 2f
    mov rdi,[rbx+NAME]
    call free@PLT
2:  mov rbx,[rbx+PARENT]
.Lfree_up:
    test rbx,rbx
    jnz .Lfree_descend
    pop rbx
.Lfreeret:
    ret
end xmlFreeNode

begin xmlRemoveProp
    test rdi,rdi
    jz .Lremove_bad
    cmp dword ptr [rdi+TYPE],2
    jne .Lremove_bad
    mov rdx,[rdi+PARENT]
    test rdx,rdx
    jz .Lremove_bad
    mov rcx,[rdi+PREV]
    lea rax,[rdx+PROP]
    test rcx,rcx
    jz 1f
    lea rax,[rcx+NEXT]
1:  cmp [rax],rdi
    jne .Lremove_bad
    mov rdx,[rdi+NEXT]
    mov [rax],rdx
    test rdx,rdx
    jz 2f
    mov [rdx+PREV],rcx
2:  sub rsp,8
    call .Lfree_node
    add rsp,8
    xor eax,eax
    ret
.Lremove_bad:
    mov eax,-1
    ret
end xmlRemoveProp

/* xmlHasProp/xmlGetProp intentionally ignore namespace URIs, comparing
 * the stored name verbatim. An undeclared prefix is part of that name. */
begin xmlHasProp
.Lhas_prop:
    xor eax,eax
    test rdi,rdi
    jz 4f
    test rsi,rsi
    jz 4f
    cmp dword ptr [rdi+TYPE],1
    jne 4f
    push rbx
    push r12
    sub rsp,8
    mov rbx,[rdi+PROP]
    mov r12,rsi
1:  test rbx,rbx
    jz 3f
    mov rdi,[rbx+NAME]
    mov rsi,r12
    call strcmp@PLT
    test eax,eax
    jz 3f
    mov rbx,[rbx+NEXT]
    jmp 1b
3:  mov rax,rbx
    add rsp,8
    pop r12
    pop rbx
4:  ret
end xmlHasProp

begin xmlGetProp
    sub rsp,8
    call .Lhas_prop
    add rsp,8
    mov rdi,rax
    jmp .Lget_content
end xmlGetProp

/* String value: only text/CDATA contribute *inside* a container. Comments
 * and processing instructions have their own directly queryable values. */
begin xmlNodeGetContent
.Lget_content:
    test rdi,rdi
    jz .Lget_null
    mov eax,[rdi+TYPE]
    cmp eax,18
    je .Lget_href
    cmp eax,1
    je .Lget_tree
    cmp eax,2
    je .Lget_tree
    cmp eax,9
    je .Lget_tree
    cmp eax,13
    je .Lget_tree
    cmp eax,3
    je .Lget_text
    cmp eax,4
    je .Lget_text
    cmp eax,7
    je .Lget_text
    cmp eax,8
    jne .Lget_null
.Lget_text:
    /* Large literal strings such as SVG data URIs: only our own padded
     * input permits scanning by vectors. Check both ownership and span;
     * a setter or copy can supply an exact, unpadded allocation instead.
     * Re-scan rather than assume a cached length for a mutable leaf. */
    cmp dword ptr [rdi+OWN],POOLED
    jne .Lget_scalar
    mov rcx,[rdi+DOC]
    mov rdi,[rdi+TEXT]
    mov rax,[rcx+INPUT]
    cmp rdi,rax
    jb .Lget_value
    mov edx,[rcx+LENGTH]
    add rdx,rax
    cmp rdi,rdx
    jae .Lget_value
    mov rsi,rdi
    pxor xmm2,xmm2
.Lget_scan:
    movdqu xmm0,[rsi]
    movdqu xmm1,[rsi+16]
    pcmpeqb xmm0,xmm2
    pcmpeqb xmm1,xmm2
    pmovmskb eax,xmm0
    pmovmskb ecx,xmm1
    shl ecx,16
    or eax,ecx
    jnz .Lget_size
    add rsi,32
    cmp rsi,rdx
    jb .Lget_scan
    /* Nonzero complete final block would require a corrupted sentinel. */
    jmp .Lget_value
.Lget_size:
    cmp rsi,rdi
    je .Lget_value
    bsf eax,eax
    sub rsi,rdi
    lea rdx,[rsi+rax+1]
    push rdi
    push rdx
    sub rsp,8
    mov rdi,rdx
    call malloc@PLT
    add rsp,8
    pop rdx
    pop rsi
    test rax,rax
    jz .Lget_null
    mov rdi,rax
    jmp memcpy@PLT
.Lget_scalar:
    mov rdi,[rdi+TEXT]
    jmp .Lget_value
.Lget_href:
    mov rdi,[rdi+HREF]
.Lget_value:
    test rdi,rdi
    jnz strdup@PLT
.Lget_empty:
    lea rdi,[rip+.Lempty]
    jmp strdup@PLT
.Lget_null:
    xor eax,eax
    ret
.Lget_tree:
    mov rcx,[rdi+CHILD]
    test rcx,rcx
    jz .Lget_empty
    cmp qword ptr [rcx+NEXT],0
    jne .Lget_multi
    mov eax,[rcx+TYPE]
    sub eax,3
    cmp eax,1
    ja .Lget_multi
    mov rdi,rcx
    jmp .Lget_text
.Lget_multi:
    save BUFSIZE
    mov qword ptr [rsp+DATA],0
    mov qword ptr [rsp+USED],0
    mov rbx,rdi
    mov r12,rcx
.Lget_visit:
    mov eax,[r12+TYPE]
    cmp eax,1
    je .Lget_down
    sub eax,3
    cmp eax,1
    ja .Lget_next
    mov rsi,[r12+TEXT]
    mov rdi,rsp
    call .Lputs
    test eax,eax
    jnz .Lget_abort
    jmp .Lget_next
.Lget_down:
    mov rax,[r12+CHILD]
    test rax,rax
    jz .Lget_next
    mov r12,rax
    jmp .Lget_visit
.Lget_next:
    mov rax,[r12+NEXT]
    test rax,rax
    jz .Lget_up
    mov r12,rax
    jmp .Lget_visit
.Lget_up:
    mov r12,[r12+PARENT]
    test r12,r12
    jz .Lget_abort
    cmp r12,rbx
    jne .Lget_next
    mov rax,[rsp+DATA]
    test rax,rax
    jnz .Lget_done
    lea rdi,[rip+.Lempty]
    call strdup@PLT
    jmp .Lget_done
.Lget_abort:
    mov rdi,[rsp+DATA]
    call free@PLT
    xor eax,eax
.Lget_done:
    restore BUFSIZE
end xmlNodeGetContent
