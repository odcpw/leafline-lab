#include "core.inc"
/* Small bounded hit map. The most recently painted control wins. */
.bss
.align 16
zones: .zero 1024*24
.globl zone_count
zone_count: .zero 4
click_index: .zero 4
.globl click_time
click_time: .zero 8
.text
proc zone
    mov eax,[rip+zone_count]
    cmp eax,1024
    jae 1f
    test edx,edx
    jle 1f
    test ecx,ecx
    jle 1f
    inc dword ptr [rip+zone_count]
    imul eax,eax,24
    lea r10,[rip+zones]
    add r10,rax
    mov [r10],edi
    mov [r10+4],esi
    mov [r10+8],edx
    mov [r10+12],ecx
    mov [r10+16],r8d
    mov [r10+20],r9d
1:  ret

proc zone_find
    mov ecx,[rip+zone_count]
    imul ecx,ecx,24
    lea rdx,[rip+zones]
1:  sub ecx,24
    js 2f
    mov eax,[rip+mouse_x]
    sub eax,[rdx+rcx]
    cmp eax,[rdx+rcx+8]
    jae 1b
    mov eax,[rip+mouse_y]
    sub eax,[rdx+rcx+4]
    cmp eax,[rdx+rcx+12]
    jae 1b
    mov eax,[rdx+rcx]
    mov [rip+zone_x],eax
    mov eax,[rdx+rcx+4]
    mov [rip+zone_y],eax
    mov eax,[rdx+rcx+20]
    mov [rip+zone_arg],eax
    mov eax,[rdx+rcx+16]
    ret
2:  xor eax,eax
    ret

proc click
    enter3
    mov ebx,[rip+mouse_btn]
    test ebx,64
    jnz .Lwheel
    and ebx,35
    cmp ebx,1
    je .Lexit
    call zone_find
    mov r12d,eax
    mov r13d,[rip+zone_arg]
    cmp ebx,2
    je .Lright
    cmp ebx,32
    je .Ldrag
    test ebx,ebx
    jnz .Lexit
    cmp r12d,Z_KEY
    je .Lkey
    cmp dword ptr [rip+panel],COVER
    jae .Lclose
    cmp r12d,Z_ITEM
    je .Litem
    cmp dword ptr [rip+panel],READ
    jne .Lelsewhere
    cmp r12d,Z_LINE
    je .Lline
    cmp r12d,Z_FIG
    je .Lfig
    cmp r12d,Z_TOC
    je .Lsection
    mov dword ptr [rip+sel_end],0
    jmp .Lexit
.Ldrag:
    cmp r12d,Z_LINE
    jne .Lexit
    mov ebx,1
.Lline:
    mov edi,r13d
    mov esi,[rip+mouse_x]
    sub esi,[rip+zone_x]
    mov edx,ebx
    call select_line
    jmp .Lexit
.Lfig:
    mov edi,r13d
    call show_figure
    jmp .Lexit
.Lsection:
    mov rax,[rip+book]
    mov rax,[rax+B_TOC]
    cmp r13d,[rax+PA_LEN]
    jae .Lexit
    loadpa rdi,rax,r13
    add rdi,D_POS
    mov esi,1
    call goto_spot
    jmp .Lexit
.Lkey:
    cmp r13d,K_MOUSE
    je .Lexit
    mov edi,r13d
    call dispatch
    jmp .Lexit
.Litem:
    mov rax,[rip+choices]
    cmp r13d,[rax+PA_LEN]
    jae .Lexit
    mov [rip+selected],r13d
    mov eax,[rip+panel]
    cmp eax,SETTINGS
    je .Lactivate
    cmp eax,COMMANDS
    je .Lactivate
    cmp eax,CONTEXT
    je .Lactivate
    call g_get_monotonic_time@PLT
    mov rcx,rax
    xchg [rip+click_time],rax
    sub rcx,rax
    xchg [rip+click_index],r13d
    cmp r13d,[rip+selected]
    jne .Lexit
    cmp rcx,440000
    ja .Lexit
.Lactivate:
    mov qword ptr [rip+click_time],0
    call accept_choice
    jmp .Lexit
.Lright:
    cmp r12d,Z_ITEM
    jne 1f
    mov [rip+selected],r13d
    call clamp_item
1:  cmp r12d,Z_LINE
    jne 2f
    mov edi,r13d
    mov esi,[rip+mouse_x]
    sub esi,[rip+zone_x]
    mov edx,2
    call select_line
2:  mov edi,CONTEXT
    call open_panel
    jmp .Lexit
.Lelsewhere:
    cmp dword ptr [rip+panel],COMMANDS
    jb .Lexit
.Lclose:
    call close_panel
    jmp .Lexit
.Lwheel:
    and ebx,1
    add ebx,K_UP
    mov r12d,3
1:  mov edi,ebx
    call dispatch
    dec r12d
    jnz 1b
.Lexit:
    leave3
