/* Small lookahead for the foreground opener. While the cover member is
 * inflated & localized, one worker reads a prefix of the spine. It can
 * only see immutable manifest attributes, names, and the archive. The
 * system adapter locks libzip calls. ASuite uses independent pread calls.
 * The worker cannot publish model data. Join before
 * consuming even the first byte. Plain chapters can be pre-parsed;
 * the real stage still owns budgets, spine order and all publishing.
 *
 * Even for a pathological OPF, inspect at most 128 siblings, retain at
 * most 32 unique text entries, at most 2 MiB plain and 4 MiB compressed.
 * Hard limits, object creation, jacket suppression and matching order are
 * still applied in the normal consume path. A missed/failed prefetch uses
 * the normal read. Never pass a partial or unverified buffer to markup. */
.pushsection .rodata
.Lprefetch_name: .asciz "reader-spine"
.popsection
frame pkg_read_ahead, 80
    mov rbx,rdi
    mov r12,[rbx+PKG_SPINE]
    mov r12,[r12+X_CHILD]
    mov r15,[rbx+PKG_BOOK]
    mov r15,[r15+B_ZIP]
    mov dword ptr [rsp+64],128
    mov dword ptr [rsp+68],2*1024*1024
    mov dword ptr [rsp+72],4*1024*1024
    mov dword ptr [rsp+76],16384   /* aggregate speculative markup limit */
    lea r14,[rbx+PKG_CACHE]
.Lprefetch_node:
    test r12,r12
    jz .Lprefetch_end
    dec dword ptr [rsp+64]
    js .Lprefetch_end
    cmp dword ptr [r12+X_KIND],1
    jne .Lprefetch_next
    named r12, .Litemref, .Lprefetch_item
    jmp .Lprefetch_next
.Lprefetch_item:
    attr r12, .Lidref
    mov rdi,[rbx+PKG_ITEMS]
    mov rsi,rax
    call g_hash_table_lookup@PLT
    test rax,rax
    jz .Lprefetch_end
    cmp dword ptr [rax+I_KIND],1
    jne .Lprefetch_next
    mov r13,[rax+I_PATH]
    mov rdi,r15
    mov rsi,r13
    mov rdx,rsp
    call pkg_zip_stat
    test eax,eax
    jz .Lprefetch_end
    mov rax,[rsp+16]                  /* ZIP index: catches id aliases */
    lea rcx,[rbx+PKG_CACHE]
.Lprefetch_duplicate:
    cmp rcx,r14
    je .Lprefetch_new
    cmp [rcx+16],rax
    je .Lprefetch_next
    add rcx,32
    jmp .Lprefetch_duplicate
.Lprefetch_new:
    mov [r14+16],rax
    mov eax,[rsp+68]
    sub rax,[rsp+24]
    jb .Lprefetch_end
    mov [rsp+68],eax
    mov eax,[rsp+72]
    sub rax,[rsp+32]
    jb .Lprefetch_end
    mov [rsp+72],eax
    mov rdi,r15
    mov rsi,r13
    call zip_bytes@PLT
    test rax,rax
    jz .Lprefetch_end
    mov [r14],r13
    mov [r14+8],rax
    mov rdi,rax
    call pkg_valid
    test eax,eax
    jz .Lprefetch_invalid
    /* pkg_valid leaves the checked '<' count in ecx. The title and path
     * inputs are immutable. A picture, including an object or inline SVG,
     * aborts the speculative parse BEFORE any resource lookup, so no work
     * depends on which jacket path pkg_art is resolving concurrently. */
    cmp ecx,[rsp+76]
    ja .Lretain_text
    sub [rsp+76],ecx
    mov rdi,[rbx+PKG_LABELS]
    mov rsi,r13
    call g_hash_table_lookup@PLT
    lea rcx,[rip+.Lempty]
    test rax,rax
    jz .Lprepare_chapter
    mov rax,[rax+PA_DATA]
    mov rax,[rax]
    mov rcx,[rax+N_TITLE]
.Lprepare_chapter:
    mov rdi,[rbx+PKG_BOOK]
    mov rsi,r13
    mov rdx,[r14+8]
    mov r8,-1
    call epub_chapter@PLT
    mov [r14+24],rax
.Lretain_text:
    add r14,32
    inc dword ptr [rbx+PKG_CACHED]
    cmp dword ptr [rbx+PKG_CACHED],32
    jae .Lprefetch_end
.Lprefetch_next:
    mov r12,[r12+X_NEXT]
    jmp .Lprefetch_node
.Lprefetch_invalid:
    mov rdi,[r14+8]
    call g_bytes_unref@PLT
.Lprefetch_end:
    xor eax,eax
    done pkg_read_ahead,80

frame pkg_prefetch,64
    mov rbx,rdi
    xor eax,eax
    cmp dword ptr [rbx+PKG_PARALLEL],0
    je .Lno_prefetch
    mov rdi,[rbx+PKG_BOOK]
    mov rdi,[rdi+B_ZIP]
    mov rsi,[rbx+PKG_JACKET]
    mov rdx,rsp
    call pkg_zip_stat
    test eax,eax
    jz .Lno_prefetch
    xor eax,eax
    cmp qword ptr [rsp+24],128*1024
    jb .Lno_prefetch
    mov rdx,rbx
    lea rdi,[rip+.Lprefetch_name]
    lea rsi,[rip+pkg_read_ahead]
    xor ecx,ecx
    call g_thread_try_new@PLT
.Lno_prefetch:
    done pkg_prefetch,64
