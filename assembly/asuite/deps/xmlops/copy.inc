/* Copy context is private to one invocation. Imported, previously inherited
 * bindings are appended to the new root at first use; local declarations
 * remain where they were in the source tree. */
.equ CROOT,    0
.equ CDOC,     8
.equ CTAIL,   16
.equ CWORK,   24
.equ CCACHE,  32
.equ CSIZE,   CCACHE + 64*32

/* Bound both list searches and the work hidden in common prefixes. Charge
 * one unit for entering a comparison, then one more per matching byte.
 * rdi = context, rsi and rdx = nullable strings; eax = 0 same, 1 different,
 * -1 budget exhausted. */
.Lcost_eq:
    dec dword ptr [rdi+CWORK]
    js .Lcost_excess
    cmp rsi,rdx
    je .Lcost_equal
    test rsi,rsi
    jz .Lcost_diff
    test rdx,rdx
    jz .Lcost_diff
    xor ecx,ecx
.Lcost_loop:
    mov al,[rsi+rcx]
    cmp al,[rdx+rcx]
    jne .Lcost_finish
    test al,al
    jz .Lcost_finish
    inc rcx
    jmp .Lcost_loop
.Lcost_finish:
    sub [rdi+CWORK],ecx
    js .Lcost_excess
    cmp al,[rdx+rcx]
    jne .Lcost_diff
.Lcost_equal:
    xor eax,eax
    ret
.Lcost_diff:
    mov eax,1
    ret
.Lcost_excess:
    mov eax,-1
    ret

/* rdi = context, rsi = element, rdx = prefix. Return the closest in-scope
 * definition, NULL if absent, -1 on exhaustion of the comparison budget. */
.Lns_lookup:
    push rbx
    push r12
    push r13
    mov r12,rsi
    mov r13,rdx
.Llookup_level:
    dec dword ptr [rdi+CWORK]
    js .Llookup_budget
    mov rbx,[r12+DEFS]
.Llookup_defs:
    test rbx,rbx
    jz .Llookup_up
    mov rsi,[rbx+PREFIX]
    mov rdx,r13
    call .Lcost_eq                 /* preserves rdi */
    test eax,eax
    js .Llookup_budget
    jz .Llookup_exit
    mov rbx,[rbx+NSNEXT]
    jmp .Llookup_defs
.Llookup_up:
    mov r12,[r12+PARENT]
    test r12,r12
    jnz .Llookup_level
    jmp .Llookup_exit
.Llookup_budget:
    mov rbx,-1
.Llookup_exit:
    mov rax,rbx
    pop r13
    pop r12
    pop rbx
    ret

/* A single inherited binding can otherwise be duplicated for every inline
 * fragment in a chapter, or for every renamed attribute in a subtree. */
.Limport_ns:
    test rsi,rsi
    jz 3f
    xor eax,eax
1:  cmp byte ptr [rsi+rax],0
    je 2f
    inc eax
    cmp eax,16384
    jbe 1b
    jmp 3f
2:  sub [rdi+CWORK],eax
    jns .Lmake_ns
3:  xor eax,eax
    ret

/* Resolve source NS rdx in the copied element rsi. A prefix lookup (rather
 * than URI lookup) matters if the reader has just set a new SVG default on
 * an element previously inheriting the surrounding XHTML default. Cache the
 * primary mapping and report any URI mismatch in edx. Element names can
 * follow the new binding; attributes must preserve their original URI. */
.Lresolve_ns:
    save
    mov r13,rdi
    mov r14,rdx
    mov rax,rdx
    shr rax,4
    xor rax,rdx
    and eax,63*32
    lea r15,[r13+rax+CCACHE]
    cmp [r15],rdx
    jne .Lres_search
    mov rax,[r15+8]
    mov edx,[r15+16]
    jmp .Lres_done
.Lres_search:
    mov rdx,[r14+PREFIX]
    call .Lns_lookup
    mov rbx,rax
    test rax,rax
    js .Lres_abort
    jnz .Lres_hit
    /* The implicit xml: binding belongs to doc.oldNs. If copying without
     * such a document, give the copy its own non-emitting binding. */
    mov rax,[r13+CDOC]
    test rax,rax
    jz .Lres_import
    mov rbx,[rax+OLDNS]
    test rbx,rbx
    jz .Lres_import
    lea rdi,[rip+.Lxml]
    mov rsi,[r14+PREFIX]
    call .Lprefix_cmp
    test eax,eax
    jz .Lres_hit
.Lres_import:
    mov rdi,r13
    mov rsi,[r14+HREF]
    mov rdx,[r14+PREFIX]
    call .Limport_ns
    test rax,rax
    jz .Lres_done
    mov rcx,[r13+CTAIL]
    mov [rcx],rax
    lea rbx,[rax+NSNEXT]
    mov [r13+CTAIL],rbx
    mov rbx,rax
    xor edx,edx
    jmp .Lres_cache
.Lres_hit:
    mov rdi,r13
    mov rsi,[rbx+HREF]
    mov rdx,[r14+HREF]
    call .Lcost_eq
    test eax,eax
    js .Lres_abort
    mov edx,eax
.Lres_cache:
    mov [r15],r14
    mov [r15+8],rbx
    mov [r15+16],edx
    mov rax,rbx
    jmp .Lres_done
.Lres_abort:
    xor eax,eax
.Lres_done:
    restore

/* An inherited attribute prefix can be shadowed by a binding the reader
 * added on the fragment root. Reuse a visible alias for its URI. Otherwise
 * create a fresh prefix (p1, p2, ...) on this particular attribute's owner.
 * Do not cache this alias: siblings can have different bindings in scope. */
.Lattr_alias:
    save 64
    mov r13,rdi
    mov r12,rsi
    mov r14,rdx
    mov r15,rsi
.Lalias_level:
    dec dword ptr [r13+CWORK]
    js .Lalias_abort
    mov byte ptr [rsp+56],0
    mov rbx,[r15+DEFS]
.Lalias_defs:
    test rbx,rbx
    jnz .Lalias_check
    /* After declarations, consider the prefix used on the ancestor
     * element itself, provided it isn't shadowed at the new site. */
    cmp r15,r12
    je .Lalias_up
    mov rbx,[r15+NS]
    test rbx,rbx
    jz .Lalias_up
    mov byte ptr [rsp+56],1
.Lalias_check:
    mov rdi,r13
    mov rsi,[rbx+HREF]
    mov rdx,[r14+HREF]
    call .Lcost_eq
    test eax,eax
    js .Lalias_abort
    jnz .Lalias_next
    mov rdi,r13
    mov rsi,r12
    mov rdx,[rbx+PREFIX]
    call .Lns_lookup
    test rax,rax
    js .Lalias_abort
    cmp rax,rbx
    je .Lalias_done
.Lalias_next:
    cmp byte ptr [rsp+56],0
    jne .Lalias_up
    mov rbx,[rbx+NSNEXT]
    jmp .Lalias_defs
.Lalias_up:
    mov r15,[r15+PARENT]
    test r15,r15
    jnz .Lalias_level
    mov rsi,[r14+PREFIX]
    test rsi,rsi
    jz .Lalias_abort
    xor ebx,ebx
.Lalias_prefix:
    mov al,[rsi+rbx]
    test al,al
    jz .Lalias_suffix
    cmp ebx,48
    jae .Lalias_abort
    mov [rsp+rbx],al
    inc ebx
    jmp .Lalias_prefix
.Lalias_suffix:
    inc r15d
    cmp r15d,4096
    ja .Lalias_abort
    mov eax,r15d
    mov ecx,10
    lea rsi,[rsp+64]
1:  xor edx,edx
    div ecx
    add dl,'0'
    dec rsi
    mov [rsi],dl
    test eax,eax
    jnz 1b
    lea rdi,[rsp+rbx]
    lea rcx,[rsp+64]
    sub rcx,rsi
    rep movsb
    mov byte ptr [rdi],0
    mov rdi,r13
    mov rsi,r12
    mov rdx,rsp
    call .Lns_lookup
    test rax,rax
    js .Lalias_abort
    jnz .Lalias_suffix
    mov rdi,r13
    mov rsi,[r14+HREF]
    mov rdx,rsp
    call .Limport_ns
    test rax,rax
    jz .Lalias_done
    lea rcx,[r12+DEFS]
1:  mov rdx,[rcx]
    test rdx,rdx
    jz 2f
    lea rcx,[rdx+NSNEXT]
    jmp 1b
2:  mov [rcx],rax
    cmp r12,[r13+CROOT]
    jne .Lalias_done
    lea rcx,[rax+NSNEXT]
    mov [r13+CTAIL],rcx
    jmp .Lalias_done
.Lalias_abort:
    xor eax,eax
.Lalias_done:
    restore 64

/* Clone one node into an as-yet unlinked position. rdi = context,
 * rsi = original, rdx = parent, ecx = mode, r8d = depth. Children only
 * become reachable after they are complete, simplifying failure cleanup. */
.Lclone_one:
    test rsi,rsi
    jz .Lclone_null
    cmp r8d,MAXDEPTH
    ja .Lclone_null
    mov eax,[rsi+TYPE]
    cmp eax,1
    jb .Lclone_null
    cmp eax,4
    jbe .Lclone_enter
    cmp eax,7
    je .Lclone_enter
    cmp eax,8
    jne .Lclone_null
.Lclone_enter:
    save 32
    mov r13,rdi
    mov r12,rsi
    mov [rsp],rdx
    mov r14d,ecx
    mov r15d,r8d
    mov edi,1
    mov esi,NODESIZE
    call calloc@PLT
    test rax,rax
    jz .Lclone_done
    mov rbx,rax
    mov eax,[r12+TYPE]
    mov [rbx+TYPE],eax
    mov rax,[rsp]
    mov [rbx+PARENT],rax
    mov rax,[r13+CDOC]
    mov [rbx+DOC],rax
    mov rdi,[r12+NAME]
    test rdi,rdi
    jz 1f
    call strdup@PLT
    test rax,rax
    jz .Lclone_fail
    mov [rbx+NAME],rax
1:  cmp dword ptr [rbx+TYPE],2
    je .Lclone_attr
    mov eax,[r12+LINE]          /* includes extra field at +118 */
    mov [rbx+LINE],eax
    cmp dword ptr [rbx+TYPE],1
    je .Lclone_element
    mov rdi,[r12+TEXT]
    test rdi,rdi
    jz .Lclone_ok
    call strdup@PLT
    test rax,rax
    jz .Lclone_fail
    mov [rbx+TEXT],rax
    jmp .Lclone_ok
.Lclone_attr:
    mov eax,[r12+ATYPE]
    mov [rbx+ATYPE],eax
    mov rsi,[rbx+PARENT]
    test rsi,rsi
    jz .Lclone_children
    mov rdx,[r12+NS]
    test rdx,rdx
    jz .Lclone_children
    mov rdi,r13
    call .Lresolve_ns
    test rax,rax
    jz .Lclone_fail
    test edx,edx
    jz 1f
    mov rdi,r13
    mov rsi,[rbx+PARENT]
    mov rdx,[r12+NS]
    call .Lattr_alias
    test rax,rax
    jz .Lclone_fail
1:  mov [rbx+NS],rax
    jmp .Lclone_children
.Lclone_element:
    test r14d,r14d
    jz .Lclone_ok
    /* Copy the declaration list in order without duplicate-prefix scans. */
    mov rax,[r12+DEFS]
    mov [rsp],rax
    lea rax,[rbx+DEFS]
    mov [rsp+8],rax
.Lclone_defs:
    mov rcx,[rsp]
    test rcx,rcx
    jz .Lclone_bound
    mov rsi,[rcx+HREF]
    mov rdx,[rcx+PREFIX]
    mov rcx,[rcx+NSNEXT]
    mov [rsp],rcx
    call .Lmake_ns
    test rax,rax
    jz .Lclone_fail
    mov rcx,[rsp+8]
    mov [rcx],rax
    lea rax,[rax+NSNEXT]
    mov [rsp+8],rax
    jmp .Lclone_defs
.Lclone_bound:
    test r15d,r15d
    jnz 1f
    mov [r13+CROOT],rbx
    mov rax,[rsp+8]
    mov [r13+CTAIL],rax
1:  mov rdx,[r12+NS]
    test rdx,rdx
    jz .Lclone_props
    mov rdi,r13
    mov rsi,rbx
    call .Lresolve_ns
    test rax,rax
    jz .Lclone_fail
    mov [rbx+NS],rax
.Lclone_props:
    mov rax,[r12+PROP]
    lea rdx,[rbx+PROP]
    mov dword ptr [rsp+24],1
    jmp .Lclone_list
.Lclone_children:
    mov rax,[r12+CHILD]
    lea rdx,[rbx+CHILD]
    mov dword ptr [rsp+24],0
.Lclone_list:
    mov [rsp+8],rdx              /* next output slot */
    mov qword ptr [rsp+16],0     /* previous output node */
.Lclone_more:
    test rax,rax
    jz .Lclone_list_end
    mov rsi,rax
    mov rax,[rax+NEXT]
    mov [rsp],rax
    mov rdi,r13
    mov rdx,rbx
    mov ecx,1
    lea r8d,[r15+1]
    call .Lclone_one
    test rax,rax
    jz .Lclone_fail
    mov rdx,[rsp+8]
    mov [rdx],rax
    lea rdx,[rax+NEXT]
    mov [rsp+8],rdx
    mov rcx,[rsp+16]
    mov [rax+PREV],rcx
    mov [rsp+16],rax
    mov rax,[rsp]
    jmp .Lclone_more
.Lclone_list_end:
    cmp dword ptr [rsp+24],0
    je .Lclone_last
    cmp r14d,2
    jne .Lclone_children
    jmp .Lclone_ok
.Lclone_last:
    mov rax,[rsp+16]
    mov [rbx+LAST],rax
.Lclone_ok:
    mov rax,rbx
    jmp .Lclone_done
.Lclone_fail:
    mov rdi,rbx
    call .Lfree_node
    xor eax,eax
.Lclone_done:
    restore 32
.Lclone_null:
    xor eax,eax
    ret

/* Mode 0 = node only, 2 = also declarations/properties, 1 = full tree. */
begin xmlDocCopyNode
    sub rsp,CSIZE+8
    mov r9,rdi
    mov r10d,edx
    mov [rsp+CDOC],rsi
    mov dword ptr [rsp+CWORK],33554432
    lea rdi,[rsp+CCACHE]
    xor eax,eax
    mov ecx,64*4
    rep stosq
    mov rdi,rsp
    mov rsi,r9
    xor edx,edx
    mov ecx,r10d
    xor r8d,r8d
    call .Lclone_one
    add rsp,CSIZE+8
    ret
end xmlDocCopyNode
