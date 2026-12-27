#include "core.inc"
/* Dialog choices are owned by one array at a time. Opening a command,
 * context or help overlay swaps lists rather than losing the underlying
 * selection and the ongoing edit. */
.bss
.align 8
prior_list: .zero 8
prior_index: .zero 4
prior_mode: .zero 4
prior_filter: .zero 4
prior_previous: .zero 4
prior_edit: .zero 8192
.section .rodata
.Lspaces: .asciz " \t\n"
.Lcover: .asciz "Cover"
.text
.Lfree_option:
    push rbx
    mov rbx,rdi
    mov rdi,[rbx+O_LABEL]
    call g_free@PLT
    mov rdi,[rbx+O_HINT]
    call g_free@PLT
    mov rdi,[rbx+O_PATH]
    call g_free@PLT
    mov rdi,rbx
    pop rbx
    jmp g_free@PLT

proc dialogs_init
    sub rsp,8
    lea rdi,[rip+.Lfree_option]
    call g_ptr_array_new_with_free_func@PLT
    mov [rip+choices],rax
    mov dword ptr [rip+page_len],5
    add rsp,8
    ret

.Ldiscard_saved:
    xor edi,edi
    xchg [rip+prior_list],rdi
    test rdi,rdi
    jnz g_ptr_array_unref@PLT
    ret
proc dialogs_close
    sub rsp,8
    call .Ldiscard_saved
    mov rdi,[rip+choices]
    mov qword ptr [rip+choices],0
    add rsp,8
    jmp g_ptr_array_unref@PLT

proc choice_add
    enter3
    mov rbx,rdi
    mov r12,rsi
    mov r13d,edx
    mov edi,O_SIZE
    call g_malloc0@PLT
    mov [rax+O_ID],r13d
    mov r13,rax
    mov rdi,rbx
    call g_strdup@PLT
    mov [r13+O_LABEL],rax
    mov rdi,r12
    call g_strdup@PLT
    mov [r13+O_HINT],rax
    mov rsi,r13
    mov rdi,[rip+choices]
    call g_ptr_array_add@PLT
    mov rax,r13
    leave3

proc choices_clear
    mov rdi,[rip+choices]
    xor esi,esi
    jmp g_ptr_array_set_size@PLT

proc prior_option
    mov rax,[rip+prior_list]
    mov ecx,[rip+prior_index]
    jmp 1f
proc active_option
    mov rax,[rip+choices]
    mov ecx,[rip+selected]
1:  test rax,rax
    jz 2f
    cmp ecx,[rax+PA_LEN]
    jae 2f
    loadpa rax,rax,rcx
    ret
2:  xor eax,eax
    ret

proc clamp_item
    mov rcx,[rip+choices]
    mov eax,[rcx+PA_LEN]
    test eax,eax
    je 1f
    dec eax
    cmp eax,[rip+selected]
    jae 2f
1:  mov [rip+selected],eax
2:  ret

/* All words must occur in the label or its hint. Keep order stable and
 * compact in one pass, even for a directory with thousands of books. */
.Lfilter:
    enter3
    push r14
    push r15
    sub rsp,16
    lea rdi,[rip+edit]
    lea rsi,[rip+.Lspaces]
    xor edx,edx
    call g_strsplit_set@PLT
    mov [rsp],rax
    mov rbx,[rip+choices]
    xor r12d,r12d
    xor r13d,r13d
.Lnext_option:
    cmp r12d,[rbx+PA_LEN]
    jae .Lcompact
    loadpa r14,rbx,r12
    mov r15,[rsp]
.Lword:
    mov rsi,[r15]
    test rsi,rsi
    jz .Lkeep
    cmp byte ptr [rsi],0
    je .Lword_ok
    mov rdi,[r14+O_LABEL]
    call matches
    test eax,eax
    jnz .Lword_ok
    mov rdi,[r14+O_HINT]
    test rdi,rdi
    jz .Lremove
    mov rsi,[r15]
    call matches
    test eax,eax
    jz .Lremove
.Lword_ok:
    add r15,8
    jmp .Lword
.Lremove:
    mov rdi,r14
    call .Lfree_option
    jmp .Lstep
.Lkeep:
    mov rcx,[rbx+PA_DATA]
    mov [rcx+8*r13],r14
    inc r13d
.Lstep:
    inc r12d
    jmp .Lnext_option
.Lcompact:
    mov [rbx+PA_LEN],r13d
    mov rdi,[rsp]
    call g_strfreev@PLT
    add rsp,16
    pop r15
    pop r14
    leave3

proc refresh_options
    enter3
    call choices_clear
    mov ebx,[rip+panel]
    branch CONTENTS,.Lcontents
    branch MARKS,.Lmarks
    branch NOTES,.Lmarks
    branch SETTINGS,.Lsettings
    branch FILES,.Lfiles
    branch COMMANDS,.Lmenu
    branch CONTEXT,.Lmenu
    branch HELP,.Lmenu
    branch FIND,.Lsearch
    branch ALLFIND,.Lsearch
    jmp .Llimit
.Lcontents:
    mov rax,[rip+book]
    mov r12,[rax+B_TOC]
    cmp qword ptr [rax+B_COVER],0
    je 3f
    lea rdi,[rip+.Lcover]
    xor esi,esi
    mov edx,-1
    call choice_add
3:  xor r13d,r13d
1:  cmp r13d,[r12+PA_LEN]
    jae 2f
    loadpa rax,r12,r13
    mov rdi,[rax+D_TITLE]
    xor esi,esi
    mov edx,r13d
    call choice_add
    loadpa rcx,r12,r13
    mov rdx,[rcx+D_POS]
    mov [rax+O_POS],rdx
    mov edx,[rcx+D_POS+8]
    mov [rax+O_POS+8],edx
    inc r13d
    jmp 1b
2:  jmp .Lcheck_filter
.Lmarks:
    xor edi,edi
    cmp ebx,NOTES
    sete dil
    call mark_choices
    jmp .Lcheck_filter
.Lsettings:
    call settings_list
    jmp .Lcheck_filter
.Lfiles:
    call files_list
    jmp .Lcheck_filter
.Lsearch:
    call search_edit
    jmp .Llimit
.Lmenu:
    mov edi,ebx
    call menu_list
    cmp ebx,HELP
    jne .Lapply_filter
.Lcheck_filter:
    cmp dword ptr [rip+filtering],0
    je .Llimit
.Lapply_filter:
    cmp byte ptr [rip+edit],0
    je .Llimit
    call .Lfilter
.Llimit:
    call clamp_item
    leave3

proc open_panel
    enter3
    mov ebx,edi
    mov r12d,[rip+panel]
    cmp r12d,SHELF
    jb 1f
    mov dword ptr [rip+away],1
1:  branch COMMANDS,.Loverlay
    branch CONTEXT,.Loverlay
    branch HELP,.Loverlay
    call .Ldiscard_saved
    jmp .Lnew
.Loverlay:
    cmp qword ptr [rip+prior_list],0
    jne .Lreplace
    mov rax,[rip+choices]
    mov [rip+prior_list],rax
    mov [rip+prior_mode],r12d
    mov eax,[rip+selected]
    mov [rip+prior_index],eax
    mov eax,[rip+previous_panel]
    mov [rip+prior_previous],eax
    mov eax,[rip+filtering]
    mov [rip+prior_filter],eax
    lea rdi,[rip+prior_edit]
    lea rsi,[rip+edit]
    mov ecx,1024
    rep movsq
    call dialogs_init
    jmp .Lnew
.Lreplace:
    mov r12d,[rip+prior_mode]
.Lnew:
    mov [rip+previous_panel],r12d
    mov [rip+panel],ebx
    mov byte ptr [rip+edit],0
    mov dword ptr [rip+filtering],0
    mov dword ptr [rip+selected],0
    branch SHELF,.Lshelf
    branch NOTE,.Lnote
    cmp ebx,CONTENTS
    jne 1f
    mov eax,[rip+toc_idx]
    mov rcx,[rip+book]
    cmp qword ptr [rcx+B_COVER],0
    je 2f
    inc eax
2:  mov [rip+selected],eax
1:  call refresh_options
    leave3
.Lnote:
    call choices_clear
    call note_init
    leave3
.Lshelf:
    mov dword ptr [rip+away],0
    call choices_clear
    call shelf_open
    leave3

proc restore_panel
    cmp qword ptr [rip+prior_list],0
    je return_read
    sub rsp,8
    mov rdi,[rip+choices]
    call g_ptr_array_unref@PLT
    xor eax,eax
    xchg rax,[rip+prior_list]
    mov [rip+choices],rax
    mov eax,[rip+prior_mode]
    mov [rip+panel],eax
    mov eax,[rip+prior_index]
    mov [rip+selected],eax
    mov eax,[rip+prior_previous]
    mov [rip+previous_panel],eax
    mov eax,[rip+prior_filter]
    mov [rip+filtering],eax
    lea rsi,[rip+prior_edit]
    lea rdi,[rip+edit]
    mov ecx,1024
    rep movsq
    add rsp,8
    mov eax,[rip+panel]
    cmp eax,SHELF
    jae shelf_refresh
    /* Do not clear a saved choice just before executing Open selection.
     * Restart a cancelled cross-book query only if it has no results. */
    cmp eax,ALLFIND
    jne 1f
    mov rdx,[rip+choices]
    cmp dword ptr [rdx+PA_LEN],0
    je refresh_options
1:  ret

proc return_read
    sub rsp,8
    call .Ldiscard_saved
    add rsp,8
    mov dword ptr [rip+panel],READ
    mov dword ptr [rip+filtering],0
    xor eax,eax
    xchg eax,[rip+away]
    test eax,eax
    jz 1f
    mov dword ptr [rip+panel],SHELF
    jmp shelf_refresh
1:  ret

proc close_panel
    cmp qword ptr [rip+prior_list],0
    jne restore_panel
    cmp dword ptr [rip+filtering],0
    je 1f
    mov dword ptr [rip+filtering],0
    mov dword ptr [rip+selected],0
    mov byte ptr [rip+edit],0
    jmp refresh_options
1:  cmp dword ptr [rip+panel],PATHBOX
    jne return_read
    cmp dword ptr [rip+previous_panel],FILES
    jne return_read
    mov edi,FILES
    jmp open_panel

proc accept_choice
    push rbx
    mov ebx,[rip+panel]
    branch NOTE,.Lsave_note
    branch PATHBOX,.Lpath
    call active_option
    test rax,rax
    jz .Lnothing
    mov rdi,rax
    branch CONTENTS,.Lsection
    branch FILES,.Lfile
    branch MARKS,.Lmark
    branch NOTES,.Lmark
    branch SETTINGS,.Ladjust
    branch FIND,.Lfound
    branch ALLFIND,.Lfound
    branch COMMANDS,.Lcommand
    branch CONTEXT,.Lcommand
    branch HELP,.Lcommand
.Lnothing:
    pop rbx
    ret
.Lsave_note:
    pop rbx
    jmp note_accept
.Lpath:
    pop rbx
    jmp file_path
.Lsection:
    pop rbx
    cmp dword ptr [rax+O_ID],-1
    jne 1f
    mov dword ptr [rip+panel],READ
    jmp show_cover
1:  add rdi,O_POS
    mov esi,1
    jmp goto_spot
.Lfile:
    pop rbx
    jmp files_accept
.Lmark:
    pop rbx
    jmp mark_accept
.Ladjust:
    pop rbx
    mov esi,1
    jmp settings_adjust
.Lfound:
    pop rbx
    jmp search_accept
.Lcommand:
    pop rbx
    jmp menu_accept
