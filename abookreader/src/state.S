#include "core.inc"
/* Central event-loop state. No shared mutable UI memory is handed to workers. */
.bss
.macro state name,size=4
    .balign 8
    .globl \name
    .type \name,@object
    .size \name, \size
\name: .zero \size
.endm
state book,8
state curvol,8
state volumes,8
state roots,8
state marks,8
state prefs,T_SIZE
state pos,P_SIZE
state selection,P_SIZE+4
.globl sel_end
.set sel_end,selection+P_SIZE
state lines,8
state current_ch,8
state row
state pgnum
state pgcount
state pct
state toc_idx
state cols
state rows
state rail
state topbar
state body_x
state body_y
state body_w
state body_h
state native
state preview
state quit_flag
state message,1024
state panel
state away
state choices,8
state selected
state previous_panel
state filtering
state page_len
state edit,8192
state zone_arg
state zone_x
state zone_y
state view_image,8
state view_title,8
state failed_save
state save_due,8
state arg_library
state arg_sample
state arg_book,8

.section .rodata
.align 4
.Ldefaults: .long 72,3,1,0,1,0,1,1,0
.Lomarchy: .asciz "Omarchy"
.Lparchment: .asciz "Parchment"
.Lmidnight: .asciz "Midnight"
.Lsave: .asciz "Saving disabled · library unavailable or changed by another reader"
.text
proc default_prefs
    lea rdi,[rip+prefs]
    lea rsi,[rip+.Ldefaults]
    mov ecx,T_SIZE / 4
    rep movsd
    ret

proc theme_name
    mov ecx,[rip+prefs+T_THEME]
    lea rax,[rip+.Lomarchy]
    cmp ecx,1
    jne 1f
    lea rax,[rip+.Lparchment]
1:  cmp ecx,2
    jne 2f
    lea rax,[rip+.Lmidnight]
2:  ret

proc notice
    test rdi,rdi
    jz 1f
    mov rsi,rdi
    lea rdi,[rip+message]
    mov edx,1024
    jmp g_strlcpy@PLT
1:  mov byte ptr [rip+message],0
    ret

/* printf-style notices use only integer/pointer arguments. Construct the
 * SysV va_list and pass to GLib; user content is always a %s argument. */
proc alert
    sub rsp,88
    mov [rsp+40],rsi
    mov [rsp+48],rdx
    mov [rsp+56],rcx
    mov [rsp+64],r8
    mov [rsp+72],r9
    mov dword ptr [rsp],8
    mov dword ptr [rsp+4],48
    lea rax,[rsp+96]
    mov [rsp+8],rax
    lea rax,[rsp+32]
    mov [rsp+16],rax
    mov rsi,rsp
    call g_strdup_vprintf@PLT
    mov [rsp],rax
    mov rdi,rax
    call notice
    mov rdi,[rsp]
    add rsp,88
    jmp g_free@PLT

proc apply_pref
    sub rsp,8
    call reflow
    call theme_tick
    add rsp,8
    jmp changed

/* Coalesce key repeats and saves into a bounded latency checkpoint. */
proc changed
    cmp qword ptr [rip+save_due],0
    jne 1f
    sub rsp,8
    call g_get_monotonic_time@PLT
    add rax,300000
    mov [rip+save_due],rax
    add rsp,8
1:  ret

proc save_state
    mov qword ptr [rip+save_due],0
    cmp dword ptr [rip+failed_save],0
    jne save_error
    cmp dword ptr [rip+preview],0
    jne 1f
    sub rsp,8
    call db_save
    add rsp,8
    test eax,eax
    jz save_error
1:  ret
proc save_error
    mov dword ptr [rip+failed_save],1
    lea rdi,[rip+.Lsave]
    jmp notice
