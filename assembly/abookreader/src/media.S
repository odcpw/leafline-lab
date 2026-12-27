#include "core.inc"
/* Keep a short, per-chapter LRU of decoded archive members, not every
 * illustration in the book. The tile layer has its own PNG upload cache. */
.equ CAP,10
.bss
.align 8
slots: .zero CAP*16
stamp: .zero 4
.balign 8
.Lsource: .zero 8
.Lpng:    .zero 8
.text

/* Inline illustrations and the large viewer have identical 1800px bounds.
 * Reuse one encoded PNG across placement changes. The strong GBytes key
 * prevents address reuse, even if a redraw evicts the original LRU slot.
 * The UI owns these refs. A chapter switch or close releases both. */
.Ldrop_png:
    sub rsp,8
    xor edi,edi
    xchg rdi,[rip+.Lsource]
    test rdi,rdi
    jz 1f
    call g_bytes_unref@PLT
    xor edi,edi
    xchg rdi,[rip+.Lpng]
    call g_bytes_unref@PLT
1:  add rsp,8
    ret

proc fullsize_png
    cmp rdi,[rip+.Lsource]
    jne .Lrender
    mov rdi,[rip+.Lpng]
    jmp g_bytes_ref@PLT
.Lrender:
    enter3
    mov rbx,rdi
    mov esi,1800
    mov edx,1800
    call art_kitty_png@PLT
    mov r12,rax
    test rax,rax
    jz .Lrendered
    mov rdi,rax
    call g_bytes_get_size@PLT
    cmp rax,2*1024*1024
    ja .Lrendered
    call .Ldrop_png
    mov rdi,rbx
    call g_bytes_ref@PLT
    mov [rip+.Lsource],rax
    mov rdi,r12
    call g_bytes_ref@PLT
    mov [rip+.Lpng],rax
.Lrendered:
    mov rax,r12
    leave3

proc clear_art
    enter3
    call .Ldrop_png
    lea rbx,[rip+slots]
    mov r12d,CAP
1:  mov rdi,[rbx]
    test rdi,rdi
    jz 2f
    call g_bytes_unref@PLT
    mov qword ptr [rbx],0
2:  add rbx,16
    dec r12d
    jnz 1b
    xor edi,edi
    xchg rdi,[rip+view_image]
    test rdi,rdi
    jz 3f
    call g_bytes_unref@PLT
3:  mov qword ptr [rip+view_title],0
    leave3

proc current_image
    enter3
    mov ebx,edi
    mov rax,[rip+current_ch]
    mov rcx,[rax+C_FIGS]
    cmp ebx,[rcx+PA_LEN]
    jae .Lmissing
    lea r12,[rip+slots]
    mov r13,r12
    mov edx,CAP
.Llookup:
    cmp qword ptr [r12],0
    je .Lload
    cmp ebx,[r12+8]
    je .Ltouch
    mov eax,[r13+12]
    cmp [r12+12],eax
    cmovb r13,r12
    add r12,16
    dec edx
    jnz .Llookup
    mov r12,r13
.Lload:
    loadpa rsi,rcx,rbx
    mov rdi,[rip+book]
    call figure_data
    test rax,rax
    jz .Lmissing
    mov r13,rax
    mov rdi,[r12]
    test rdi,rdi
    jz 1f
    call g_bytes_unref@PLT
1:  mov [r12],r13
    mov [r12+8],ebx
.Ltouch:
    inc dword ptr [rip+stamp]
    mov eax,[rip+stamp]
    mov [r12+12],eax
    mov rax,[r12]
    leave3
.Lmissing:
    xor eax,eax
    leave3

proc prep_art
    enter3
    call clear_art
    cmp dword ptr [rip+native],0
    je 4f
    mov rax,[rip+current_ch]
    mov rbx,[rax+C_FIGS]
    xor r12d,r12d
1:  cmp r12d,[rbx+PA_LEN]
    jae 4f
    /* Bound synchronous work on books with very large galleries. */
    cmp r12d,96
    jae 4f
    loadpa r13,rbx,r12
    cmp dword ptr [r13+F_W],0
    jne 3f
    mov edi,r12d
    call current_image
    test rax,rax
    jz 3f
    mov rdi,rax
    lea rsi,[r13+F_W]
    lea rdx,[r13+F_H]
    call art_size
3:  inc r12d
    jmp 1b
4:  leave3

proc show_cover
    mov rax,[rip+book]
    mov rdi,[rax+B_COVER]
    mov rsi,[rax+B_TITLE]
    mov edx,COVER
    jmp .Ldisplay

proc show_figure
    push rbx
    mov ebx,edi
    call current_image
    test rax,rax
    jz 1f
    mov rdi,rax
    mov rdx,[rip+current_ch]
    mov rcx,[rdx+C_FIGS]
    loadpa rcx,rcx,rbx
    mov eax,[rcx+F_BLOCK]
    mov rcx,[rdx+C_BLOCKS]
    cmp eax,[rcx+PA_LEN]
    jae 1f
    loadpa rsi,rcx,rax
    mov edx,PICTURE
    pop rbx
.Ldisplay:
    test rdi,rdi
    jz .Lno_art
    cmp dword ptr [rip+native],0
    je desktop_view
    mov [rip+panel],edx
    /* A nested dialog can repaint and evict the originating LRU entry. */
    mov [rip+view_title],rsi
    sub rsp,8
    call g_bytes_ref@PLT
    xchg rax,[rip+view_image]
    add rsp,8
    test rax,rax
    jz 2f
    mov rdi,rax
    jmp g_bytes_unref@PLT
2:  ret
1:  pop rbx
.Lno_art:
    lea rdi,[rip+.Lunavailable]
    jmp notice

proc first_figure
    push rbx
    mov rbx,[rip+lines]
    mov rdi,rbx
    mov esi,[rip+row]
    mov edx,[rip+body_h]
    call visible_end
    mov ecx,[rip+row]
1:  cmp ecx,eax
    jae 2f
    loadpa rdx,rbx,rcx
    mov edi,[rdx+L_FIG]
    inc ecx
    test edi,edi
    js 1b
    pop rbx
    jmp show_figure
2:  pop rbx
    lea rdi,[rip+.Lnone]
    jmp notice
.section .rodata
.Lnone: .asciz "No illustration on this page"
.Lunavailable: .asciz "Artwork unavailable"
