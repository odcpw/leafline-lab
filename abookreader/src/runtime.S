#include "core.inc"
/* Entry, book ownership, and scheduling. SQLite and screen access are
 * confined to this thread. File/EPUB decoding runs without a UI lock. */
.bss
.align 8
.Lpreview_volume: .zero V_SIZE
.Lopen_path: .zero 8
.Lnew_book: .zero 8
.Lnew_thumb: .zero 8
.Lready: .zero 4
.Ldraw: .zero 4
.section .rodata
.Lopen_thread: .asciz "open-book"
.Lopening: .asciz "Opening book…   Esc  Cancel"
.Lcancelled: .asciz "Open cancelled"
.Lempty: .asciz ""
.Lerror: .asciz "Cannot open book · check the file and its format"
.Lresume: .asciz "Could not resume · choose another book"
.Ltoo_small: .asciz "Enlarge the terminal · 24×8 minimum"
.Lfailed: .asciz "aebookreader: library unavailable or modified by another reader; changes not saved\n"
.text

proc paint_frame
    push rbx
    mov dword ptr [rip+zone_count],0
    call begin_frame
    call tiles_start
    mov ebx,[rip+panel]
    cmp dword ptr [rip+cols],24
    jl .Lsmall
    cmp dword ptr [rip+rows],8
    jl .Lsmall
    cmp ebx,SHELF
    jae .Lshelf_render
    cmp ebx,COVER
    jae .Lpicture_render
    call reader_render
    test ebx,ebx
    jz .Lfooter
    call panel_render
    jmp .Lfooter
.Lshelf_render:
    call shelf_render
    jmp .Lfooter
.Lpicture_render:
    call image_render
.Lfooter:
    call reader_footer
    jmp .Lemit
.Lsmall:
    xor edi,edi
    xor esi,esi
    mov edx,[rip+cols]
    lea rcx,[rip+.Ltoo_small]
    mov r8d,ACCENT
    call draw
.Lemit:
    call tiles_end
    pop rbx
    jmp present

/* Preview never creates a DB, writes a thumbnail, or starts a worker. */
proc preview_book
    push rbx
    mov rbx,rdi
    mov [rip+book],rbx
    call g_ptr_array_new@PLT
    mov [rip+marks],rax
    call g_ptr_array_new@PLT
    mov [rip+roots],rax
    call g_ptr_array_new@PLT
    mov [rip+volumes],rax
    lea rsi,[rip+.Lpreview_volume]
    mov [rip+curvol],rsi
    mov rcx,[rbx+B_PATH]
    mov [rsi+V_PATH],rcx
    mov rcx,[rbx+B_TITLE]
    mov [rsi+V_TITLE],rcx
    mov rcx,[rbx+B_AUTHOR]
    mov [rsi+V_AUTHOR],rcx
    lea rcx,[rip+.Lempty]
    mov [rsi+V_THUMB],rcx
    mov rcx,[rbx+B_START]
    mov [rip+pos],rcx
    mov [rsi+V_POS],rcx
    mov ecx,[rbx+B_START+8]
    mov [rip+pos+8],ecx
    mov [rsi+V_POS+8],ecx
    mov rdi,rax
    call g_ptr_array_add@PLT
    call screen_init
    call theme_tick
    call nav_start
    cmp dword ptr [rip+arg_library],0
    je 1f
    mov dword ptr [rip+panel],SHELF
    call shelf_open
1:  call paint_frame
    call shelf_close
    call nav_close
    call clear_art
    call screen_done
    mov rdi,[rip+marks]
    call g_ptr_array_unref@PLT
    mov rdi,[rip+volumes]
    call g_ptr_array_unref@PLT
    mov rdi,[rip+roots]
    call g_ptr_array_unref@PLT
    mov rdi,rbx
    pop rbx
    jmp book_free

/* Simple single-flight open. Keep the last book valid, including the
 * options that initiated the operation, until the candidate is complete. */
.Ldecode:
    push rbx
    mov rdi,[rip+.Lopen_path]
    call canonical_book
    mov [rip+.Lnew_book],rax
    test rax,rax
    jz 1f
    mov rdi,[rax+B_COVER]
    call thumb_save
    mov [rip+.Lnew_thumb],rax
1:  mov eax,1
    xchg [rip+.Lready],eax
    xor eax,eax
    pop rbx
    ret

.Ldrop_active:
    sub rsp,8
    call search_clear
    call marks_reset
    call nav_close
    call clear_art
    call files_close
    mov rdi,[rip+book]
    call book_free
    mov qword ptr [rip+book],0
    add rsp,8
    ret

proc switch_path
    enter3
    mov [rip+.Lopen_path],rdi
    mov qword ptr [rip+.Lnew_thumb],0
    mov dword ptr [rip+.Lready],0
    cmp qword ptr [rip+book],0
    jne .Lswitch
    call .Ldecode
    jmp .Lcommit
.Lswitch:
    cmp qword ptr [rip+save_due],0
    je 1f
    call save_state
1:  lea rdi,[rip+.Lopen_thread]
    lea rsi,[rip+.Ldecode]
    xor edx,edx
    xor ecx,ecx
    call g_thread_try_new@PLT
    test rax,rax
    jnz 1f
    call .Ldecode
    jmp .Lcommit
1:  mov rbx,rax
    call g_get_monotonic_time@PLT
    lea r12,[rax+125000]
.Lload_wait:
    cmp dword ptr [rip+.Lready],0
    jne .Ljoin
    call g_get_monotonic_time@PLT
    cmp rax,r12
    jb 1f
    /* Keep the open modal responsive. The old file and its choices stay
     * live until join; do not dispatch actions against a half-open book. */
    lea rdi,[rip+.Lopening]
    call notice
    call paint_frame
.Lopening_input:
    cmp dword ptr [rip+.Lready],0
    jne .Ljoin
    call desktop_poll
    mov edi,16
    call tty_next
    cmp eax,K_SIZE
    je .Lresize
    cmp eax,K_ESC
    je .Lcancel
    cmp eax,K_QUIT
    je .Lstop_open
    cmp eax,17
    je .Lstop_open
    cmp eax,3
    jne .Lopening_input
.Lstop_open:
    mov dword ptr [rip+quit_flag],1
    jmp .Lcancel
.Lresize:
    call reflow
    call paint_frame
    jmp .Lopening_input
.Lcancel:
    /* Cooperative cancellation: a codec already running must finish. */
    mov rdi,rbx
    call g_thread_join@PLT
    mov rdi,[rip+.Lnew_thumb]
    call g_free@PLT
    mov rdi,[rip+.Lnew_book]
    test rdi,rdi
    jz 2f
    call book_free
2:  lea rdi,[rip+.Lcancelled]
    call notice
    xor eax,eax
    leave3
1:  /* Preserve typed-ahead keys for fast opens before showing a modal. */
    mov edi,1500
    call g_usleep@PLT
    jmp .Lload_wait
.Ljoin:
    mov rdi,rbx
    call g_thread_join@PLT
.Lcommit:
    mov r12,[rip+.Lnew_book]
    test r12,r12
    je .Lbad
    mov rdi,r12
    mov rsi,[rip+.Lnew_thumb]
    mov edx,1
    call db_enter
    mov r13,rax
    mov rdi,[rip+.Lnew_thumb]
    call g_free@PLT
    test r13,r13
    jz .Ldiscard
    cmp qword ptr [rip+book],0
    je 1f
    call .Ldrop_active
1:  mov [rip+curvol],r13
    mov [rip+book],r12
    mov rax,[r13+V_POS]
    mov [rip+pos],rax
    mov eax,[r13+V_POS+8]
    mov [rip+pos+8],eax
    mov dword ptr [rip+sel_end],0
    mov dword ptr [rip+panel],READ
    mov dword ptr [rip+away],0
    mov byte ptr [rip+message],0
    call return_read
    call choices_clear
    call nav_start
    call files_init
    call changed
    mov eax,1
    leave3
.Ldiscard:
    mov rdi,r12
    call book_free
.Lbad:
    lea rdi,[rip+.Lerror]
    call notice
    xor eax,eax
    leave3

/* Interactive sessions may start from an explicit path, a resumable
 * library item, or the bundled book. Previews never go through here. */
proc interactive
    enter3
    call db_init
    test eax,eax
    jnz 1f
    mov dword ptr [rip+failed_save],1
1:  call inline_supported
    mov [rip+native],eax
    call tty_size
    call dialogs_init
    mov rdi,[rip+arg_book]
    test rdi,rdi
    jnz .Lexplicit
    mov r12,[rip+volumes]
    xor ebx,ebx
.Lfind_resume:
    cmp ebx,[r12+PA_LEN]
    jae .Lsample
    loadpa rax,r12,rbx
    inc ebx
    cmp dword ptr [rax+V_HIDE],0
    jne .Lfind_resume
    mov rdi,[rax+V_PATH]
    call switch_path
    test eax,eax
    jnz .Lstart
    mov dword ptr [rip+arg_library],2
.Lsample:
    call sample_path
    mov rdi,rax
.Lexplicit:
    call switch_path
    test eax,eax
    jne .Lstart
    mov ebx,2
    jmp .Ldone
.Lstart:
    call tty_init
    test eax,eax
    jne 1f
    mov ebx,3
    jmp .Lfreebook
1:  call screen_init
    call theme_tick
    call reflow
    call scan_start
    cmp dword ptr [rip+arg_library],0
    je 1f
    mov edi,SHELF
    call open_panel
    cmp dword ptr [rip+arg_library],2
    jne 1f
    lea rdi,[rip+.Lresume]
    call notice
1:  cmp dword ptr [rip+failed_save],0
    je 1f
    call save_error
1:  call .Levent_loop
    call tiles_done
    call screen_done
    call tty_close
    call scan_stop
    call desktop_close
    call shelf_close
    cmp qword ptr [rip+save_due],0
    je 1f
    call save_state
1:  mov ebx,[rip+failed_save]
    test ebx,ebx
    je .Lfreebook
    mov edi,2
    lea rsi,[rip+.Lfailed]
    xor eax,eax
    call dprintf@PLT
.Lfreebook:
    call .Ldrop_active
    call search_close
.Ldone:
    call dialogs_close
    call db_close
    mov eax,ebx
    leave3

.Levent_loop:
    enter3
    xor r12d,r12d
    mov dword ptr [rip+.Ldraw],1
.Lpass:
    cmp dword ptr [rip+quit_flag],0
    jne .Lstop
    call g_get_monotonic_time@PLT
    mov r13,rax
    cmp rax,r12
    jb 1f
    lea r12,[rax+1100000]
    call theme_tick
    or [rip+.Ldraw],eax
1:  mov rax,[rip+save_due]
    test rax,rax
    je 2f
    cmp rax,r13
    ja 2f
    call save_state
    mov eax,[rip+failed_save]
    or [rip+.Ldraw],eax
2:  call search_tick
    or [rip+.Ldraw],eax
    call desktop_poll
    or [rip+.Ldraw],eax
    call scan_tick
    test eax,eax
    jz 3f
    cmp dword ptr [rip+panel],SHELF
    jb 3f
    call shelf_refresh
    mov dword ptr [rip+.Ldraw],1
3:  xor eax,eax
    xchg eax,[rip+.Ldraw]
    test eax,eax
    je .Lwait
    call paint_frame
.Lwait:
    mov edi,40
    mov ebx,64
.Lread:
    call tty_next
    test eax,eax
    jz .Lpass
    mov edi,eax
    call dispatch
    mov dword ptr [rip+.Ldraw],1
    cmp dword ptr [rip+quit_flag],0
    jne .Lstop
    dec ebx
    jz .Lpass
    xor edi,edi
    jmp .Lread
.Lstop:
    leave3
