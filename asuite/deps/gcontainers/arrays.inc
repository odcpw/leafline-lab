/* GArray and GPtrArray share the public pointer and guint length prefix.
 * Capacity counts physical slots, including any zero terminator. */
.equ A_DATA, 0
.equ A_LEN,  8
.equ A_CAP, 12
.equ A_STEP,16
.equ A_ZERO,20
.equ A_FREE,24
.equ A_REFS,32

entry g_ptr_array_new
    xor edi,edi
    jmp .Lptr_new
endfn g_ptr_array_new

entry g_ptr_array_new_with_free_func
.Lptr_new:
    mov rsi,rdi
    xor edi,edi
    mov edx,8
    jmp .Larray_new
endfn g_ptr_array_new_with_free_func

entry g_array_new
    test edx,edx
    jz .Lnull
    /* clear_ only affects growth without values, not append. */
    xor esi,esi
    test edi,edi
    setne dil
    movzx edi,dil
.Larray_new:
    push rdi
    push rsi
    push rdx
    mov edi,40
    call .Lalloc
    pop rdx
    pop rsi
    pop rdi
    mov qword ptr [rax+A_DATA],0
    mov qword ptr [rax+A_LEN],0
    mov [rax+A_STEP],edx
    mov [rax+A_ZERO],edi
    mov [rax+A_FREE],rsi
    mov qword ptr [rax+A_REFS],1
    test edi,edi
    jz .Ldone
    push rax
    mov edi,1
    mov esi,edx
    call calloc@PLT
    test rax,rax
    jz .Loverflow
    pop rcx
    mov [rcx+A_DATA],rax
    mov dword ptr [rcx+A_CAP],1
    mov rax,rcx
    ret
endfn g_array_new

/* (array, required slots) -> data. Doubling saturates at G_MAXUINT. */
.Lreserve:
    mov eax,[rdi+A_CAP]
    cmp eax,esi
    jae .Lallocated
    add eax,eax
    jnc 1f
    mov eax,-1
1:  cmp eax,esi
    cmovb eax,esi
    cmp eax,4
    jae 2f
    mov eax,4
2:  mov [rdi+A_CAP],eax
    mov esi,[rdi+A_STEP]
    imul rsi,rax
    test rsi,rsi
    js .Loverflow
    push rdi
    mov rdi,[rdi+A_DATA]
    call .Lresize
    pop rdi
    mov [rdi+A_DATA],rax
    ret
.Lallocated:
    mov rax,[rdi+A_DATA]
    ret

entry g_array_append_vals
    test rdi,rdi
    jz .Lnull
    mov rax,rdi
    test edx,edx
    jz .Ldone
    test rsi,rsi
    jz .Lnull
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx,rdi
    mov r12,rsi
    mov r13d,edx
    mov r14d,[rbx+A_LEN]
    mov esi,r14d
    add esi,edx
    jc .Loverflow
    add esi,[rbx+A_ZERO]
    jc .Loverflow
    mov eax,[rbx+A_STEP]
    imul r14,rax                     /* byte offset where append starts */
    mov ecx,[rbx+A_CAP]
    imul rcx,rax
    mov r15,r12
    sub r15,[rbx+A_DATA]             /* handle self-appends across realloc */
    cmp r15,rcx
    jb 1f
    mov r15,-1
1:  call .Lreserve
    lea rsi,[rax+r15]
    cmp r15,-1
    cmove rsi,r12
    lea rdi,[rax+r14]
    add [rbx+A_LEN],r13d
    mov edx,[rbx+A_STEP]
    imul rdx,r13
    call memmove@PLT
    cmp dword ptr [rbx+A_ZERO],0
    je 1f
    mov ecx,[rbx+A_STEP]
    mov edi,[rbx+A_LEN]
    imul rdi,rcx
    add rdi,[rbx+A_DATA]
    xor eax,eax
    rep stosb
1:  mov rax,rbx
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
endfn g_array_append_vals

entry g_ptr_array_add
    test rdi,rdi
    jz .Ldone
    mov ecx,[rdi+A_LEN]
    cmp ecx,[rdi+A_CAP]
    jae .Lappend_grow
    mov rax,[rdi+A_DATA]
    mov [rax+rcx*8],rsi
    inc dword ptr [rdi+A_LEN]
    ret
.Lappend_grow:
    mov rdx,rsi
    mov esi,ecx
    jmp .Linsert
endfn g_ptr_array_add

entry g_ptr_array_insert
    test rdi,rdi
    jz .Ldone
    mov ecx,[rdi+A_LEN]
    cmp esi,-1
    jl .Ldone
    cmove esi,ecx
    cmp esi,ecx
    ja .Ldone
.Linsert:
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12d,esi
    mov r13,rdx
    mov esi,ecx
    add esi,1
    jc .Loverflow
    call .Lreserve
    mov edx,[rbx+A_LEN]
    sub edx,r12d
    jz 1f
    shl rdx,3
    lea rsi,[rax+r12*8]
    lea rdi,[rsi+8]
    call memmove@PLT
    mov rax,[rbx+A_DATA]
1:  mov [rax+r12*8],r13
    inc dword ptr [rbx+A_LEN]
    pop r13
    pop r12
    pop rbx
    ret
endfn g_ptr_array_insert

entry g_ptr_array_find
    mov rcx,rdx
    xor edx,edx
    jmp .Lfind
endfn g_ptr_array_find

entry g_ptr_array_find_with_equal_func
.Lfind:
    test rdi,rdi
    jz .Lnull
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx,rdi
    mov r12,rsi
    mov r13,rdx
    mov r14,rcx
    xor r15d,r15d
.Lfind_loop:
    cmp r15d,[rbx+A_LEN]
    jae .Lfind_miss
    mov rax,[rbx+A_DATA]
    mov rdi,[rax+r15*8]
    test r13,r13
    jz .Lfind_direct
    mov rsi,r12
    call r13
    test eax,eax
    jnz .Lfind_hit
    jmp .Lfind_next
.Lfind_direct:
    cmp rdi,r12
    je .Lfind_hit
.Lfind_next:
    inc r15d
    jmp .Lfind_loop
.Lfind_miss:
    xor eax,eax
    jmp .Lfind_out
.Lfind_hit:
    mov eax,1
    test r14,r14
    jz .Lfind_out
    mov [r14],r15d
.Lfind_out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
endfn g_ptr_array_find_with_equal_func

entry g_ptr_array_set_size
    test rdi,rdi
    jz .Ldone
    test esi,esi
    js .Ldone
    mov edx,[rdi+A_LEN]
    sub edx,esi
    ja .Lremove_range
    je .Ldone
    push rdi
    push rsi
    sub rsp,8
    call .Lreserve
    add rsp,8
    pop rcx
    pop rdx
    mov esi,[rdx+A_LEN]
    mov [rdx+A_LEN],ecx
    sub ecx,esi
    lea rdi,[rax+rsi*8]
    xor eax,eax
    rep stosq
    ret
endfn g_ptr_array_set_size

entry g_ptr_array_remove_index
    test rdi,rdi
    jz .Lnull
    cmp esi,[rdi+A_LEN]
    jae .Lnull
    mov esi,esi
    mov rax,[rdi+A_DATA]
    push qword ptr [rax+rsi*8]
    mov edx,1
    call .Lremove_range
    pop rax                         /* may already have been destroyed */
    ret
endfn g_ptr_array_remove_index

entry g_ptr_array_remove_range
.Lremove_range:
    test rdi,rdi
    jz .Lnull
    mov ecx,[rdi+A_LEN]
    sub ecx,esi
    jb .Lnull
    cmp edx,ecx
    ja .Lnull
    mov rax,rdi
    test edx,edx
    jz .Ldone
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12d,esi
    mov r13d,edx
    cmp qword ptr [rbx+A_FREE],0
    je .Lmove_tail
    push r12
    push r13
    add r13d,r12d
.Ldrop_element:
    mov rax,[rbx+A_DATA]
    mov rdi,[rax+r12*8]
    call [rbx+A_FREE]               /* also for NULL slots */
    inc r12d
    cmp r12d,r13d
    jb .Ldrop_element
    pop r13
    pop r12
.Lmove_tail:
    sub [rbx+A_LEN],r13d
    mov edx,[rbx+A_LEN]
    sub edx,r12d
    jz .Lrange_done
    shl rdx,3
    mov rdi,[rbx+A_DATA]
    lea rdi,[rdi+r12*8]
    lea rsi,[rdi+r13*8]
    call memmove@PLT
.Lrange_done:
    mov rax,rbx
    pop r13
    pop r12
    pop rbx
    ret
endfn g_ptr_array_remove_range

entry g_ptr_array_unref
    jmp .Larray_unref
endfn g_ptr_array_unref

entry g_array_unref
.Larray_unref:
    test rdi,rdi
    jz .Ldone
    lock dec qword ptr [rdi+A_REFS]
    jnz .Ldone
    push rbx
    mov rbx,rdi
    cmp qword ptr [rbx+A_FREE],0
    je 1f
    mov edx,[rbx+A_LEN]
    xor esi,esi
    call .Lremove_range
1:  mov rdi,[rbx+A_DATA]
    call free@PLT
    mov rdi,rbx
    pop rbx
    jmp free@PLT
endfn g_array_unref

/* Stable bottom-up merges. Run lengths and end pointers are in bytes;
 * the comparator always receives addresses of elements (including the
 * pointer slots themselves for GPtrArray). Left wins every tie. */
.equ S_ORIG,  0
.equ S_TMP,   8
.equ S_BYTES,16
.equ S_RUN,  24
.equ S_END,  32
.equ S_STOP, 40
.equ S_DEST, 48
entry g_ptr_array_sort
    jmp .Lsort
endfn g_ptr_array_sort

entry g_array_sort
.Lsort:
    test rdi,rdi
    jz .Ldone
    test rsi,rsi
    jz .Ldone
    mov eax,[rdi+A_LEN]
    cmp eax,2
    jb .Ldone
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,56
    mov rbx,rsi                       /* comparison function */
    mov r12d,[rdi+A_STEP]
    mov [rsp+S_RUN],r12
    mov r13,[rdi+A_DATA]
    mov [rsp+S_ORIG],r13
    imul rax,r12
    mov [rsp+S_BYTES],rax
    mov rdi,rax
    call .Lalloc
    mov [rsp+S_TMP],rax
    mov r15,rax
.Lpass:
    mov [rsp+S_DEST],r15
    mov rax,[rsp+S_BYTES]
    add rax,r13
    mov [rsp+S_END],rax
.Lpair:
    mov rax,[rsp+S_RUN]
    lea rbp,[r13+rax]                  /* end of left run */
    mov rcx,[rsp+S_END]
    cmp rbp,rcx
    jae .Lone_run
    mov r14,rbp
    add rax,rbp
    cmp rax,rcx
    cmova rax,rcx
    mov [rsp+S_STOP],rax               /* end of right run */
.Lmerge:
    mov rdi,r13
    mov rsi,r14
    call rbx
    test eax,eax
    jg .Ltake_right
    mov rsi,r13
    add r13,r12
    jmp .Lemit
.Ltake_right:
    mov rsi,r14
    add r14,r12
.Lemit:
    cmp r12,8
    jne .Lwide
    mov rax,[rsi]
    mov [r15],rax
    add r15,8
    jmp .Lemitted
.Lwide:
    mov rdi,r15
    mov rcx,r12
    rep movsb
    mov r15,rdi
.Lemitted:
    cmp r13,rbp
    jae .Lrest_right
    cmp r14,[rsp+S_STOP]
    jb .Lmerge
    mov rsi,r13
    mov rcx,rbp
    jmp .Lcopy_run
.Lone_run:
    mov [rsp+S_STOP],rcx
    mov rsi,r13
    jmp .Lcopy_run
.Lrest_right:
    mov rsi,r14
    mov rcx,[rsp+S_STOP]
.Lcopy_run:
    sub rcx,rsi
    mov rdi,r15
    rep movsb
    mov r15,rdi
    mov r13,[rsp+S_STOP]
    cmp r13,[rsp+S_END]
    jb .Lpair
    sub r13,[rsp+S_BYTES]              /* swap source and destination */
    mov r15,r13
    mov r13,[rsp+S_DEST]
    mov rax,[rsp+S_RUN]
    add rax,rax
    mov [rsp+S_RUN],rax
    cmp rax,[rsp+S_BYTES]
    jb .Lpass
    mov rdi,[rsp+S_ORIG]
    cmp rdi,r13
    je 1f
    mov rsi,r13
    mov rdx,[rsp+S_BYTES]
    call memcpy@PLT
1:  mov rdi,[rsp+S_TMP]
    call free@PLT
    add rsp,56
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
endfn g_array_sort
