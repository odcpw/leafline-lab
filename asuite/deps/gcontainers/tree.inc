/* AVL tree, with a separate ascending thread. Rotations never change
 * the thread or invalidate a GTreeNode handle. */
.equ T_CMP,   0
.equ T_DATA,  8
.equ T_KFREE,16
.equ T_VFREE,24
.equ T_ROOT, 32
.equ T_FIRST,40
.equ T_REFS, 48
.equ N_KEY,   0
.equ N_VAL,   8
.equ N_LEFT, 16
.equ N_RIGHT,24
.equ N_NEXT, 32
.equ N_HT,   40

entry g_tree_new_full
    test rdi,rdi
    jz .Lnull
    push rdi
    push rsi
    push rdx
    push rcx
    sub rsp,8
    mov edi,56
    call .Lalloc
    add rsp,8
    pop qword ptr [rax+T_VFREE]
    pop qword ptr [rax+T_KFREE]
    pop qword ptr [rax+T_DATA]
    pop qword ptr [rax+T_CMP]
    mov qword ptr [rax+T_ROOT],0
    mov qword ptr [rax+T_FIRST],0
    mov qword ptr [rax+T_REFS],1
    ret
endfn g_tree_new_full

entry g_tree_node_first
    test rdi,rdi
    jz .Lnull
    mov rax,[rdi+T_FIRST]
    ret
endfn g_tree_node_first

entry g_tree_node_next
    test rdi,rdi
    jz .Lnull
    mov rax,[rdi+N_NEXT]
    ret
endfn g_tree_node_next

entry g_tree_node_key
    test rdi,rdi
    jz .Lnull
    mov rax,[rdi+N_KEY]
    ret
endfn g_tree_node_key

entry g_tree_replace
    test rdi,rdi
    jz .Ldone
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12,rsi
    mov r13,rdx
    lea rsi,[rbx+T_FIRST]
    mov rdi,[rbx+T_ROOT]
    call .Lt_put
    mov [rbx+T_ROOT],rax
    pop r13
    pop r12
    pop rbx
    ret
endfn g_tree_replace

/* rbx/r12/r13 hold the tree and the incoming key/value throughout.
 * rdi = subtree root, rsi = link to its first node from its predecessor.
 * Return the new root (possibly rotated). Depth bounded by AVL height. */
.Lt_put:
    push r14
    push rsi
    sub rsp,8
    mov r14,rdi
    test r14,r14
    jz .Lt_leaf
    mov rdi,r12
    mov rsi,[r14+N_KEY]
    mov rdx,[rbx+T_DATA]
    call [rbx+T_CMP]
    test eax,eax
    jz .Lt_duplicate
    jg .Lt_right
    mov rdi,[r14+N_LEFT]
    mov rsi,[rsp+8]
    call .Lt_put
    mov [r14+N_LEFT],rax
    jmp .Lt_repair
.Lt_right:
    mov rdi,[r14+N_RIGHT]
    lea rsi,[r14+N_NEXT]
    call .Lt_put
    mov [r14+N_RIGHT],rax
.Lt_repair:
    mov rdi,r14
    call .Lt_height
    cmp eax,1
    jg .Lt_left_heavy
    cmp eax,-1
    jl .Lt_right_heavy
    mov rax,r14
    jmp .Lt_return
.Lt_left_heavy:
    mov rdi,[r14+N_LEFT]
    call .Lt_height
    test eax,eax
    jns 1f
    mov esi,1                          /* left-right double rotation */
    call .Lt_promote
    mov [r14+N_LEFT],rax
1:  mov rdi,r14
    xor esi,esi
    call .Lt_promote
    jmp .Lt_return
.Lt_right_heavy:
    mov rdi,[r14+N_RIGHT]
    call .Lt_height
    test eax,eax
    jle 1f
    xor esi,esi                        /* right-left double rotation */
    call .Lt_promote
    mov [r14+N_RIGHT],rax
1:  mov rdi,r14
    mov esi,1
    call .Lt_promote
    jmp .Lt_return
.Lt_duplicate:
    /* GTree replacement notifies for the old value, then old key. */
    mov rax,[rbx+T_VFREE]
    test rax,rax
    jz 1f
    mov rdi,[r14+N_VAL]
    call rax
1:  mov [r14+N_VAL],r13
    mov rax,[rbx+T_KFREE]
    test rax,rax
    jz 2f
    mov rdi,[r14+N_KEY]
    call rax
2:  mov [r14+N_KEY],r12
    mov rax,r14
    jmp .Lt_return
.Lt_leaf:
    mov edi,48
    call .Lalloc
    mov [rax+N_KEY],r12
    mov [rax+N_VAL],r13
    mov qword ptr [rax+N_LEFT],0
    mov qword ptr [rax+N_RIGHT],0
    mov dword ptr [rax+N_HT],1
    mov rcx,[rsp+8]
    mov rdx,[rcx]
    mov [rax+N_NEXT],rdx
    mov [rcx],rax
.Lt_return:
    add rsp,16
    pop r14
    ret

/* Set height of *rdi; return left height minus right height. This private
 * leaf touches only eax,ecx,edx; .Lt_promote keeps the pivot in r8. */
.Lt_height:
    mov rax,[rdi+N_LEFT]
    mov rdx,[rdi+N_RIGHT]
    test rax,rax
    jz 1f
    mov eax,[rax+N_HT]
1:  test rdx,rdx
    jz 2f
    mov edx,[rdx+N_HT]
2:  mov ecx,eax
    cmp eax,edx
    cmovb ecx,edx
    inc ecx
    mov [rdi+N_HT],ecx
    sub eax,edx
    ret

/* Rotate towards the opposite side, promoting child esi (left=0). */
.Lt_promote:
    sub rsp,8
    mov r8,[rdi+N_LEFT+rsi*8]
    mov edx,esi
    xor edx,1
    mov rcx,[r8+N_LEFT+rdx*8]
    mov [rdi+N_LEFT+rsi*8],rcx
    mov [r8+N_LEFT+rdx*8],rdi
    call .Lt_height
    mov rdi,r8
    call .Lt_height
    mov rax,r8
    add rsp,8
    ret

entry g_tree_unref
    test rdi,rdi
    jz .Ldone
    lock dec qword ptr [rdi+T_REFS]
    jnz .Ldone
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12,[rbx+T_FIRST]
.Lt_drain:
    test r12,r12
    jz .Lt_drained
    mov r13,[r12+N_NEXT]
    mov rax,[rbx+T_KFREE]
    test rax,rax
    jz 1f
    mov rdi,[r12+N_KEY]
    call rax
1:  mov rax,[rbx+T_VFREE]
    test rax,rax
    jz 2f
    mov rdi,[r12+N_VAL]
    call rax
2:  mov rdi,r12
    call free@PLT
    mov r12,r13
    jmp .Lt_drain
.Lt_drained:
    mov rdi,rbx
    pop r13
    pop r12
    pop rbx
    jmp free@PLT
endfn g_tree_unref
