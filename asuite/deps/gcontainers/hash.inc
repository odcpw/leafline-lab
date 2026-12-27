/* Linear probing at <= 3/4 load. A slot is a (key,value,hash) triple;
 * hash == 0 denotes vacancy, so keys and values can both be NULL. */
.equ H_HASH,  0
.equ H_EQUAL, 8
.equ H_KFREE,16
.equ H_VFREE,24
.equ H_BASE, 32
.equ H_MASK, 40
.equ H_LEN,  48
.equ H_VER,  52
.equ H_REFS, 56
.equ HK,      0
.equ HV,      8
.equ HH,     16
.equ H_SLOT, 24

entry g_hash_table_new
    xor edx,edx
    xor ecx,ecx
    jmp .Lh_new
endfn g_hash_table_new

entry g_hash_table_new_full
.Lh_new:
    push rdi
    push rsi
    push rdx
    push rcx
    sub rsp,8
    mov edi,64
    call .Lalloc
    add rsp,8
    pop qword ptr [rax+H_VFREE]
    pop qword ptr [rax+H_KFREE]
    pop qword ptr [rax+H_EQUAL]
    pop qword ptr [rax+H_HASH]
    mov qword ptr [rax+H_BASE],0
    mov qword ptr [rax+H_MASK],0
    mov qword ptr [rax+H_LEN],0
    mov qword ptr [rax+H_REFS],1
    ret
endfn g_hash_table_new_full

entry g_hash_table_size
    test rdi,rdi
    jz .Lnull
    mov eax,[rdi+H_LEN]
    ret
endfn g_hash_table_size

/* Find (table, key) -> rax: matching or empty slot, NULL if no backing
 * store yet; rcx: slot index; rdx: nonzero fingerprint (also on miss).
 * Compare stored key against search key, not the other way around. */
.Lh_find:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx,rdi
    mov r12,rsi
    mov eax,esi                       /* g_direct_hash truncates to guint */
    cmp qword ptr [rbx+H_HASH],0
    je .Lh_mix
    mov rdi,rsi
    call [rbx+H_HASH]
    mov eax,eax
.Lh_mix:
    /* Diffuse alignment bits before masking. */
    mov rdx,rax
    shr rdx,30
    xor rax,rdx
    mov rdx,0xbf58476d1ce4e5b9
    imul rax,rdx
    mov rdx,rax
    shr rdx,27
    xor rax,rdx
    mov rdx,0x94d049bb133111eb
    imul rax,rdx
    mov r13,rax
    shr rax,31
    xor r13,rax
    jnz 2f
    inc r13
2:  mov r14,r13
    xor r15d,r15d
    cmp qword ptr [rbx+H_BASE],0
    je .Lh_found
.Lh_probe:
    and r14,[rbx+H_MASK]
    lea rax,[r14+r14*2]
    mov r15,[rbx+H_BASE]
    lea r15,[r15+rax*8]
    mov rax,[r15+HH]
    test rax,rax
    jz .Lh_found
    cmp rax,r13
    jne .Lh_probe_next
    mov rdi,[r15+HK]
    cmp qword ptr [rbx+H_EQUAL],0
    je .Lh_pointer_eq
    mov rsi,r12
    call [rbx+H_EQUAL]
    test eax,eax
    jnz .Lh_found
    jmp .Lh_probe_next
.Lh_pointer_eq:
    cmp rdi,r12
    je .Lh_found
.Lh_probe_next:
    inc r14
    jmp .Lh_probe
.Lh_found:
    mov rax,r15
    mov rcx,r14
    mov rdx,r13
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

entry g_hash_table_contains
    test rdi,rdi
    jz .Lnull
    sub rsp,8
    call .Lh_find
    add rsp,8
    test rax,rax
    jz .Lnull
    cmp qword ptr [rax+HH],0
    setne al
    movzx eax,al
    ret
endfn g_hash_table_contains

entry g_hash_table_lookup
    test rdi,rdi
    jz .Lnull
    sub rsp,8
    call .Lh_find
    add rsp,8
    test rax,rax
    jz .Lnull
    cmp qword ptr [rax+HH],0
    je .Lnull
    mov rax,[rax+HV]
    ret
endfn g_hash_table_lookup

/* rdi table, rdx nonzero fingerprint. We already know the key is new. */
.Lh_empty:
    mov rcx,rdx
    mov r8,[rdi+H_BASE]
1:  and rcx,[rdi+H_MASK]
    lea rax,[rcx+rcx*2]
    lea rax,[r8+rax*8]
    cmp qword ptr [rax+HH],0
    je .Ldone
    inc rcx
    jmp 1b

/* Rehash live entries without reinvoking user callbacks. */
.Lh_grow:
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12,[rbx+H_BASE]
    mov r13,[rbx+H_MASK]
    inc r13
    lea rdi,[r13+r13]
    test r12,r12
    jnz 1f
    mov edi,8
1:  lea rax,[rdi-1]
    mov [rbx+H_MASK],rax
    mov esi,H_SLOT
    call calloc@PLT
    test rax,rax
    jz .Loverflow
    mov [rbx+H_BASE],rax
    test r12,r12
    jz .Lh_grown
    lea rax,[r13+r13*2]
    lea r13,[r12+rax*8]
    mov r9,r12
.Lh_transfer:
    mov rdx,[r12+HH]
    test rdx,rdx
    jz 2f
    mov rdi,rbx
    call .Lh_empty                    /* private leaf preserves rdx,r9 */
    movdqu xmm0,[r12]
    movdqu [rax],xmm0
    mov [rax+HH],rdx
2:  add r12,H_SLOT
    cmp r12,r13
    jb .Lh_transfer
    mov rdi,r9
    call free@PLT
.Lh_grown:
    pop r13
    pop r12
    pop rbx
    ret

/* Destruction happens after publishing the change. Destroy notifiers
 * can remove other entries while a reference to the table is held. */
.Lh_dispose:
    push rdx
    push qword ptr [rdi+H_VFREE]
    sub rsp,8
    mov rax,[rdi+H_KFREE]
    test rax,rax
    jz 1f
    mov rdi,rsi
    call rax
1:  add rsp,8
    pop rax
    pop rdi
    test rax,rax
    jz .Ldone
    jmp rax

entry g_hash_table_insert
    xor ecx,ecx
    jmp .Lh_put
endfn g_hash_table_insert

entry g_hash_table_add
    mov rdx,rsi
    jmp .Lh_replace
endfn g_hash_table_add

entry g_hash_table_replace
.Lh_replace:
    mov ecx,1
.Lh_put:
    test rdi,rdi
    jz .Lnull
    cmp qword ptr [rdi+H_REFS],0
    je .Lnull
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx,rdi
    mov r12,rsi
    mov r13,rdx
    mov r14d,ecx
    call .Lh_find
    mov r15,rdx
    test rax,rax
    jz .Lh_expand
    cmp qword ptr [rax+HH],0
    jne .Lh_existing
    mov ecx,[rbx+H_LEN]
    cmp ecx,-1
    je .Loverflow
    mov rdx,[rbx+H_MASK]
    inc rdx
    shr rdx,2
    lea rdx,[rdx+rdx*2]
    cmp rcx,rdx
    jb .Lh_fill
.Lh_expand:
    mov rdi,rbx
    call .Lh_grow
    mov rdi,rbx
    mov rdx,r15
    call .Lh_empty
.Lh_fill:
    mov [rax+HK],r12
    mov [rax+HV],r13
    mov [rax+HH],r15
    inc dword ptr [rbx+H_VER]
    inc dword ptr [rbx+H_LEN]
    mov eax,1
    jmp .Lh_put_done
.Lh_existing:
    mov rsi,r12                         /* insert retains original key */
    test r14d,r14d
    jz 1f
    mov rsi,[rax+HK]                    /* replace/add retain new key */
    mov [rax+HK],r12
1:  mov rdx,[rax+HV]
    mov [rax+HV],r13
    mov rdi,rbx
    call .Lh_dispose
    xor eax,eax
.Lh_put_done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
endfn g_hash_table_replace

entry g_hash_table_remove
    test rdi,rdi
    jz .Lnull
    push rbx
    mov rbx,rdi
    call .Lh_find
    test rax,rax
    jz .Lh_no_remove
    cmp qword ptr [rax+HH],0
    je .Lh_no_remove
    mov rsi,[rax+HK]
    mov rdx,[rax+HV]
    dec dword ptr [rbx+H_LEN]
    inc dword ptr [rbx+H_VER]
    /* Backward-shift deletion. Move each following slot to the hole iff
     * the hole lies on its probe path, including across the wrap point.
     * rcx,rax = hole index,address. r8,r9 = scanned index,address. */
    mov r8,rcx
.Lh_close:
    inc r8
    and r8,[rbx+H_MASK]
    lea r9,[r8+r8*2]
    mov rdi,[rbx+H_BASE]
    lea r9,[rdi+r9*8]
    mov rdi,[r9+HH]
    test rdi,rdi
    jz .Lh_closed
    mov r10,rcx
    mov r11,r8
    sub r10,rdi
    sub r11,rdi
    and r10,[rbx+H_MASK]
    and r11,[rbx+H_MASK]
    cmp r10,r11
    jae .Lh_close
    movdqu xmm0,[r9]
    movdqu [rax],xmm0
    mov [rax+HH],rdi
    mov rcx,r8
    mov rax,r9
    jmp .Lh_close
.Lh_closed:
    pxor xmm0,xmm0
    movdqu [rax],xmm0
    mov qword ptr [rax+HH],0
    mov rdi,rbx
    call .Lh_dispose
    mov eax,1
    pop rbx
    ret
.Lh_no_remove:
    xor eax,eax
    pop rbx
    ret
endfn g_hash_table_remove

entry g_hash_table_foreach
    test rdi,rdi
    jz .Ldone
    test rsi,rsi
    jz .Ldone
    cmp dword ptr [rdi+H_LEN],0
    je .Ldone
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,8
    mov rbx,rdi
    mov r12,rsi
    mov r13,rdx
    mov r14,[rbx+H_BASE]
    mov r15,[rbx+H_MASK]
    inc r15
    mov ebp,[rbx+H_VER]
.Lh_visit:
    cmp qword ptr [r14+HH],0
    je 1f
    mov rdi,[r14+HK]
    mov rsi,[r14+HV]
    mov rdx,r13
    call r12
    cmp ebp,[rbx+H_VER]
    jne .Lh_visit_end                   /* invalidated by mutation */
1:  add r14,H_SLOT
    dec r15
    jnz .Lh_visit
.Lh_visit_end:
    add rsp,8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
endfn g_hash_table_foreach

entry g_hash_table_remove_all
.Lh_clear:
    test rdi,rdi
    jz .Ldone
    cmp qword ptr [rdi+H_BASE],0
    je .Ldone
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12,[rbx+H_BASE]
    mov r13,[rbx+H_MASK]
    inc r13
    /* Detach the old slots as a unit before calling any notifiers. */
    mov qword ptr [rbx+H_BASE],0
    mov qword ptr [rbx+H_MASK],0
    mov dword ptr [rbx+H_LEN],0
    inc dword ptr [rbx+H_VER]
    mov rdi,r12
    mov rax,[rbx+H_KFREE]
    or rax,[rbx+H_VFREE]
    jz .Lh_free_slots
    sub rsp,16
    mov [rsp],r12
.Lh_drain:
    cmp qword ptr [r12+HH],0
    je 1f
    mov rsi,[r12+HK]
    mov rdx,[r12+HV]
    mov rdi,rbx
    call .Lh_dispose
1:  add r12,H_SLOT
    dec r13
    jnz .Lh_drain
    mov rdi,[rsp]
    add rsp,16
.Lh_free_slots:
    pop r13
    pop r12
    pop rbx
    jmp free@PLT
endfn g_hash_table_remove_all

entry g_hash_table_unref
    test rdi,rdi
    jz .Ldone
    lock dec qword ptr [rdi+H_REFS]
    jnz .Ldone
    push rdi
    call .Lh_clear
    pop rdi
    jmp free@PLT
endfn g_hash_table_unref
