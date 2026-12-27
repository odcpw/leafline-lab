#include "core.inc"
/* Append one valid scalar or one sanitized bracketed paste. Never split a
 * UTF-8 code point at the byte ceiling, delete whole grapheme clusters. */
proc text_edit
    enter3
    sub rsp,16
    mov rbx,rdi
    mov r12d,esi
    mov r13d,edx
    cmp r12d,1
    jbe .Lnot_text
    cmp r13d,21
    je .Lclear
    cmp r13d,K_BS
    je .Ldelete
    cmp r13d,K_PASTE
    je .Lpaste
    cmp r13d,32
    jb .Lnot_text
    lea eax,[r13-127]
    cmp eax,32
    jbe .Lnot_text
    mov edi,r13d
    call g_unichar_validate@PLT
    test eax,eax
    jz .Lnot_text
    mov edi,r13d
    mov rsi,rsp
    call g_unichar_to_utf8@PLT
    mov byte ptr [rsp+rax],0
    mov r13,rsp
    jmp .Linsert
.Lpaste:
    lea r13,[rip+paste_buf]
.Linsert:
    mov rdi,rbx
    call strlen@PLT
    add rbx,rax
    sub r12d,eax
    dec r12d
    jle .Lused
    mov rdi,r13
    call strlen@PLT
    cmp r12d,eax
    cmova r12d,eax
1:  mov al,[r13+r12]
    and al,0xc0
    cmp al,0x80
    jne 2f
    dec r12d
    jnz 1b
2:  mov edx,r12d
    mov rsi,r13
    mov rdi,rbx
    call memcpy@PLT
    mov byte ptr [rbx+r12],0
    jmp .Lused
.Ldelete:
    mov rdi,rbx
    call strlen@PLT
    test eax,eax
    je .Lused
    mov esi,eax
    mov rdi,rbx
    call prev_cluster
    add rbx,rax
.Lclear:
    mov byte ptr [rbx],0
.Lused:
    mov eax,1
    jmp .Ldone
.Lnot_text:
    xor eax,eax
.Ldone:
    add rsp,16
    leave3

proc dispatch
    push rbx
    mov ebx,edi
    branch K_SIZE,.Lresize
    branch K_QUIT,.Lquit
    branch 3,.Lquit
    branch 17,.Lquit
    cmp ebx,K_MOUSE
    jne 1f
    cmp dword ptr [rip+mouse_up],0
    jne .Lexit
    jmp 2f
1:  mov qword ptr [rip+click_time],0
2:  mov byte ptr [rip+message],0
    branch 20,.Lpalette
    cmp dword ptr [rip+panel],SHELF
    jae .Lshelfkey
    branch 12,.Lpathbox
    branch 11,.Lcommands
    branch 6,.Lfind
    branch K_MENU,.Lcontext
    branch K_MOUSE,.Lmouse
    cmp dword ptr [rip+panel],READ
    je .Lreader
    branch K_ESC,.Lclose
    cmp dword ptr [rip+panel],COVER
    jae .Lpicture
    branch K_ENTER,.Laccept
    jmp .Ldialog
.Lresize:
    pop rbx
    jmp reflow
.Lquit:
    mov dword ptr [rip+quit_flag],1
.Lexit:
    pop rbx
    ret
.Lshelfkey:
    pop rbx
    jmp shelf_key
.Lmouse:
    pop rbx
    jmp click
.Lclose:
    pop rbx
    jmp close_panel
.Lpicture:
    branch 113,.Lquit
    cmp ebx,K_ENTER
    jne .Lclose
    mov rdi,[rip+view_image]
    pop rbx
    jmp desktop_view
.Laccept:
    pop rbx
    jmp accept_choice
.Lreader:
    pop rbx
    jmp read_key

/* Reader and command palette share this dispatcher. Certain actions refer
 * to the previously selected list item rather than to the active book. */
proc read_key
    push rbx
    mov ebx,edi
    branch 113,.Lquit
    branch 84,.Lpalette
    branch 79,.Lpathbox
    branch 58,.Lcommands
    branch 63,.Lhelp
    branch K_F1,.Lhelp
    branch 44,.Lsettings
    branch 111,.Lfiles
    branch 108,.Lshelf
    branch 115,.Lallfind
    branch 47,.Lfind
    branch 99,.Lcontents
    branch 109,.Lmarks
    branch 72,.Lnotes
    branch K_REVEAL,.Lreveal
    branch K_ROOT,.Lroot
    branch 119,.Lwatch
    branch K_RESET,.Lreset
    cmp dword ptr [rip+panel],READ
    je 1f
    branch K_ENTER,.Laccept
    branch K_DEL,.Ldelete_entry
    mov dword ptr [rip+panel],READ
    mov dword ptr [rip+away],0
1:  branch K_ESC,.Lclear_selection
    branch 102,.Lfocus
    branch 45,.Lnarrow
    branch 43,.Lwiden
    branch 61,.Lwiden
    branch 105,.Lfigure
    branch 118,.Lcover
    branch 98,.Lmark
    branch 97,.Lmark
    branch 104,.Lmark
    branch 121,.Lmark
    branch 100,.Lmark
    branch K_REMOVE,.Lmark
    branch 110,.Lnext
    branch 78,.Lprevious
    mov edi,ebx
    pop rbx
    jmp navigate
.Lpalette:
    mov eax,[rip+prefs+T_THEME]
    inc eax
    xor ecx,ecx
    cmp eax,3
    cmovae eax,ecx
    mov [rip+prefs+T_THEME],eax
    call theme_tick
    call changed
    cmp dword ptr [rip+panel],SETTINGS
    jne 1f
    call refresh_options
1:  call theme_name
    mov rdi,rax
    pop rbx
    jmp notice
.Lreveal:
    mov rax,[rip+book]
    mov rdi,[rax+B_PATH]
    pop rbx
    jmp desktop_reveal
.Lroot:
    call active_option
    test rax,rax
    jz .Lexit
    mov rdi,[rax+O_PATH]
    test rdi,rdi
    jz .Lexit
    pop rbx
    jmp toggle_watch
.Lwatch:
    mov rdi,[rip+folder]
    pop rbx
    jmp toggle_watch
.Lreset:
    call default_prefs
    call scan_request
    pop rbx
    jmp apply_pref
.Lclear_selection:
    mov dword ptr [rip+sel_end],0
    pop rbx
    ret
.Lfocus:
    xor dword ptr [rip+prefs+T_FOCUS],1
    pop rbx
    jmp apply_pref
.Lnarrow:
    mov eax,-4
    jmp .Lmeasure
.Lwiden:
    mov eax,4
.Lmeasure:
    add eax,[rip+prefs+T_WIDTH]
    mov ecx,32
    cmp eax,ecx
    cmovl eax,ecx
    mov ecx,110
    cmp eax,ecx
    cmovg eax,ecx
    mov [rip+prefs+T_WIDTH],eax
    lea rdi,[rip+.Lwidth]
    mov esi,eax
    call alert
    pop rbx
    jmp apply_pref
.Lfigure:
    pop rbx
    jmp first_figure
.Lcover:
    pop rbx
    jmp show_cover
.Lmark:
    mov edi,ebx
    pop rbx
    jmp mark_action
.Lnext:
    mov edi,1
    pop rbx
    jmp search_next
.Lprevious:
    mov edi,-1
    pop rbx
    jmp search_next
.macro dialog label,mode
\label:
    mov edi,\mode
    pop rbx
    jmp open_panel
.endm
dialog .Lpathbox,PATHBOX
dialog .Lcommands,COMMANDS
dialog .Lcontext,CONTEXT
dialog .Lhelp,HELP
dialog .Lfiles,FILES
dialog .Lsettings,SETTINGS
dialog .Lshelf,SHELF
dialog .Lallfind,ALLFIND
dialog .Lfind,FIND
dialog .Lcontents,CONTENTS
dialog .Lmarks,MARKS
dialog .Lnotes,NOTES

.Ldialog:
    mov eax,[rip+panel]
    cmp eax,CONTEXT
    jne 1f
    cmp byte ptr [rip+edit],0
    jne .Lediting
    branch 106,.Ldown
    branch 107,.Lup
    branch 47,.Lcommands
1:  cmp dword ptr [rip+filtering],0
    jne .Lediting
    cmp eax,FIND
    je .Lediting
    cmp eax,ALLFIND
    je .Lediting
    cmp eax,PATHBOX
    je .Lediting
    cmp eax,NOTE
    je .Lediting
    cmp eax,COMMANDS
    je .Lediting
    cmp eax,CONTEXT
    jne .Lkeys
.Lediting:
    lea rdi,[rip+edit]
    mov esi,8192
    mov edx,ebx
    call text_edit
    test eax,eax
    jz .Lkeys
    mov dword ptr [rip+selected],0
    cmp dword ptr [rip+panel],NOTE
    je .Lexit
    cmp dword ptr [rip+panel],PATHBOX
    je .Lexit
    cmp dword ptr [rip+panel],FIND
    sete byte ptr [rip+fast_edited]
    pop rbx
    jmp refresh_options
.Lkeys:
    branch 113,.Lquit
    branch 63,.Ltoggle_help
    branch K_F1,.Ltoggle_help
    branch 44,.Lsettings
    branch 115,.Lallfind
    branch 47,.Lfilter
    branch K_UP,.Lup
    branch 107,.Lup
    branch K_BTAB,.Lup
    branch K_DOWN,.Ldown
    branch 106,.Ldown
    branch K_TAB,.Ldown
    branch K_HOME,.Lhome
    branch 103,.Lhome
    branch K_END,.Lend
    branch 71,.Lend
    branch K_PGUP,.Lpageup
    branch K_PGDN,.Lpagedown
    branch K_DEL,.Ldelete_entry
    mov eax,[rip+panel]
    cmp eax,SETTINGS
    je .Lsettingkey
    cmp eax,FILES
    je .Lfilekey
    cmp eax,NOTES
    je .Ledit_note
    cmp eax,MARKS
    jne .Lexit
.Ledit_note:
    cmp ebx,97
    jne .Lexit
    call active_option
    test rax,rax
    jz .Lexit
    call accept_choice
    cmp dword ptr [rip+panel],READ
    jne .Lexit
    mov edi,NOTE
    pop rbx
    jmp open_panel
.Ltoggle_help:
    cmp dword ptr [rip+panel],HELP
    je .Lclose
    jmp .Lhelp
.Lfilter:
    mov dword ptr [rip+filtering],1
    mov dword ptr [rip+selected],0
    mov byte ptr [rip+edit],0
    jmp .Lexit
.Lfilekey:
    branch 119,.Lwatch
    cmp ebx,K_BS
    jne .Lexit
    pop rbx
    jmp files_up
.Lsettingkey:
    branch 45,.Lminus
    branch K_LEFT,.Lminus
    branch 43,.Lplus
    branch K_RIGHT,.Lplus
    jmp .Lexit
.Lminus:
    mov ebx,-1
    jmp .Lchange_setting
.Lplus:
    mov ebx,1
.Lchange_setting:
    call active_option
    test rax,rax
    jz .Lexit
    cmp dword ptr [rax+O_ID],8
    je .Lexit
    cmp dword ptr [rax+O_ID],9
    je .Lexit
    mov rdi,rax
    mov esi,ebx
    pop rbx
    jmp settings_adjust
.Ldelete_entry:
    call active_option
    test rax,rax
    jz .Lexit
    mov rdi,rax
    mov eax,[rip+panel]
    cmp eax,SETTINGS
    jne 1f
    xor esi,esi
    pop rbx
    jmp settings_adjust
1:  cmp eax,MARKS
    je 2f
    cmp eax,NOTES
    jne .Lexit
2:  pop rbx
    jmp mark_delete
.Ldown:
    mov eax,1
    jmp .Lmove
.Lup:
    mov eax,-1
    jmp .Lmove
.Lpageup:
    mov eax,[rip+page_len]
    neg eax
    jmp .Lmove
.Lpagedown:
    mov eax,[rip+page_len]
.Lmove:
    add eax,[rip+selected]
    jns .Lchoose
.Lhome:
    xor eax,eax
    jmp .Lchoose
.Lend:
    mov eax,0x7fffffff
.Lchoose:
    mov [rip+selected],eax
    pop rbx
    jmp clamp_item
.section .rodata
.Lwidth: .asciz "Measure · %d columns"
