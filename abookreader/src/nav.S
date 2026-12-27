#include "abi.inc"
/* Private .Lplace modes. Only the first two are exposed by goto_spot. */
.equ NAV_GO, 0
.equ NAV_JUMP, 1
.equ NAV_RESET, 2
.equ NAV_INIT, 3

/* Reading positions are always source byte anchors, even immediately after
 * resizing. Lines and page starts belong only to the current layout. */
.section .bss
.balign 8
.Lprefix:   .zero 8             /* uint64_t *per_chapter[], then block offsets */
.Ltotal:    .zero 8             /* total bytes incl. one delimiter per block */
.Lpages:    .zero 8             /* uint32_t[pgcount]: logical row indices */
.Lback:     .zero 128 * P_SIZE
.Lback_len: .zero 4

.section .rodata
.Lfirst: .asciz "Start of book"
.Llast:  .asciz "End of book"

.text
/* Free only the layout. A new layout never invalidates an anchor or history. */
.type .Ldrop_layout, @function
.Ldrop_layout:
    sub rsp, 8
    mov rdi, [rip+lines]
    mov qword ptr [rip+lines], 0
    test rdi, rdi
    jz 1f
    call g_ptr_array_unref@PLT
1:  mov rdi, [rip+.Lpages]
    mov qword ptr [rip+.Lpages], 0
    mov dword ptr [rip+row], 0
    mov dword ptr [rip+pgnum], 1
    mov dword ptr [rip+pgcount], 1
    mov dword ptr [rip+pct], 0
    mov dword ptr [rip+toc_idx], 0
    add rsp, 8
    jmp g_free@PLT

.globl nav_close
.type nav_close, @function
nav_close:
    sub rsp, 8
    call .Ldrop_layout
    mov dword ptr [rip+.Lback_len], 0
    mov dword ptr [rip+sel_end], 0
    mov qword ptr [rip+current_ch], 0
    mov rdi, [rip+.Lprefix]
    mov qword ptr [rip+.Lprefix], 0
    mov qword ptr [rip+.Ltotal], 0
    add rsp, 8
    jmp g_free@PLT
.size nav_close, .-nav_close

/* Build one prefix sum over all blocks, plus an index into it for each
 * chapter. This avoids rescanning even a single long paragraph on each j/k.
 * The extra last entry also gives us the byte length of the final block. */
.globl nav_start
.type nav_start, @function
nav_start:
    push rbx
    push r12
    push r13
    push r14
    push r15
    call nav_close
    mov rax, [rip+book]
    test rax, rax
    jz .Lstart_done
    mov r12, [rax+B_CHS]
    mov edi, [r12+PA_LEN]
    test edi, edi
    jz .Lstart_done
    mov r8, [r12+PA_DATA]
    xor ecx, ecx
.Lcount_blocks:
    mov rax, [r8+rcx*8]
    mov rax, [rax+C_BLOCKS]
    mov eax, [rax+PA_LEN]
    add rdi, rax
    inc ecx
    cmp ecx, [r12+PA_LEN]
    jb .Lcount_blocks
    inc rdi
    mov esi, 8
    call g_malloc_n@PLT
    mov [rip+.Lprefix], rax
    mov ecx, [r12+PA_LEN]
    lea rbx, [rax+rcx*8]
    mov qword ptr [rbx], 0
    xor r13d, r13d
.Lprefix_chapter:
    mov rax, [rip+.Lprefix]
    mov [rax+r13*8], rbx
    mov rax, [r12+PA_DATA]
    mov rax, [rax+r13*8]
    mov r14, [rax+C_BLOCKS]
    xor r15d, r15d
.Lprefix_block:
    cmp r15d, [r14+PA_LEN]
    jae .Lprefix_next
    mov rax, [r14+PA_DATA]
    mov rdi, [rax+r15*8]
    call strlen@PLT
    add rax, [rbx]
    inc rax
    add rbx, 8
    mov [rbx], rax
    inc r15d
    jmp .Lprefix_block
.Lprefix_next:
    inc r13d
    cmp r13d, [r12+PA_LEN]
    jb .Lprefix_chapter
    mov rax, [rbx]
    mov [rip+.Ltotal], rax
    lea rdi, [rip+pos]
    mov esi, NAV_INIT
    call .Lplace
.Lstart_done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size nav_start, .-nav_start

/* clamp(src, dest) -> Chapter*. Treat stale persisted fields as unsigned,
 * cap the byte offset before dereferencing, then floor to a UTF-8 boundary. */
.type .Lclamp, @function
.Lclamp:
    mov rax, [rip+book]
    mov rax, [rax+B_CHS]
    mov ecx, [rdi+P_CH]
    mov edx, [rax+PA_LEN]
    dec edx
    cmp ecx, edx
    cmova ecx, edx
    mov [rsi+P_CH], ecx
    mov rax, [rax+PA_DATA]
    mov rax, [rax+rcx*8]
    mov r8, [rax+C_BLOCKS]
    mov edx, [r8+PA_LEN]
    test edx, edx
    jz .Lempty_chapter
    dec edx
    mov r9d, [rdi+P_BLOCK]
    cmp r9d, edx
    cmova r9d, edx
    mov [rsi+P_BLOCK], r9d
    mov r10, [rip+.Lprefix]
    mov r10, [r10+rcx*8]
    mov rdx, [r10+r9*8+8]
    sub rdx, [r10+r9*8]
    dec rdx
    mov ecx, [rdi+P_OFF]
    cmp rcx, rdx
    cmova rcx, rdx
    mov r8, [r8+PA_DATA]
    mov r8, [r8+r9*8]
.Lfloor_utf8:
    test ecx, ecx
    jz .Lclamped
    movzx edx, byte ptr [r8+rcx]
    and edx, 0xc0
    cmp edx, 0x80
    jne .Lclamped
    dec ecx
    jmp .Lfloor_utf8
.Lclamped:
    mov [rsi+P_OFF], ecx
    ret
.Lempty_chapter:
    mov qword ptr [rsi+P_BLOCK], 0
    ret

/* Geometry is in zero-based terminal cells. The last two rows are reserved
 * for page progress and the global footer; keep a usable tiny-grid layout. */
.type .Lgeometry, @function
.Lgeometry:
    mov ecx, [rip+cols]
    mov edx, [rip+rows]
    xor r8d, r8d                    /* rail */
    xor r9d, r9d                    /* topbar */
    cmp ecx, 24
    jl .Ltiny
    cmp edx, 8
    jl .Ltiny
    cmp dword ptr [rip+prefs+T_FOCUS], 0
    jne .Lbody
    mov r9d, 1
    cmp edx, 17
    jb .Lbody
    mov r9d, 3
    cmp edx, 19
    jb .Lbody
    cmp ecx, 98
    jb .Lbody
    mov r8d, ecx
    shr r8d, 2
    mov eax, 26
    cmp r8d, eax
    cmovb r8d, eax
    mov eax, 35
    cmp r8d, eax
    cmova r8d, eax
.Lbody:
    sub ecx, r8d
    lea eax, [rcx-22]
    shr eax, 1
    cmp eax, [rip+prefs+T_MARGIN]
    cmova eax, [rip+prefs+T_MARGIN]
    add eax, eax
    mov r10d, ecx
    sub r10d, eax                  /* available after both margins */
    mov eax, [rip+prefs+T_WIDTH]
    mov esi, 32
    cmp eax, esi
    cmovb eax, esi
    mov esi, 110
    cmp eax, esi
    cmova eax, esi
    cmp r10d, eax
    cmova r10d, eax
    sub ecx, r10d
    shr ecx, 1
    add ecx, r8d
    lea esi, [r9+3]
    cmp edx, 21
    jb 1f
    add esi, 2
1:  sub edx, esi
    sub edx, 2
    jmp .Lstore_body
.Ltiny:
    mov r10d, 20
    mov edx, 1
    xor ecx, ecx
    xor esi, esi
.Lstore_body:
    mov [rip+rail], r8d
    mov [rip+topbar], r9d
    mov [rip+body_x], ecx
    mov [rip+body_y], esi
    mov [rip+body_w], r10d
    mov [rip+body_h], edx
    ret

/* next_page from esi. Keep page construction strictly advancing even with
 * a stale oversized plate or a viewport only one row high. */
.type .Ladvance, @function
.Ladvance:
    push rbx
    mov ebx, esi
    mov rdi, [rip+lines]
    mov edx, [rip+body_h]
    call next_page@PLT
    mov eax, eax                   /* zero-extend int before indexing */
    cmp eax, ebx
    ja 1f
    lea eax, [rbx+1]
1:  mov rdi, [rip+lines]
    mov edx, [rdi+PA_LEN]
    mov rdi, [rdi+PA_DATA]
2:  cmp eax, edx
    jae 3f
    mov rcx, [rdi+rax*8]
    cmp dword ptr [rcx+L_FIG], -2
    jne 4f
    inc eax
    jmp 2b
3:  mov eax, edx
4:  pop rbx
    ret

.globl reflow
.type reflow, @function
reflow:
    push rbx
    push r12
    push r13
    call .Lgeometry
    call .Ldrop_layout
    mov rdi, [rip+current_ch]
    test rdi, rdi
    jz .Lflow_done
    mov esi, [rip+body_w]
    mov edx, [rip+body_h]
    lea rcx, [rip+prefs]
    mov r8d, [rip+native]
    call layout@PLT
    mov [rip+lines], rax
    test rax, rax
    jz .Lflow_done
    mov r13d, [rax+PA_LEN]
    test r13d, r13d
    jz .Lflow_done
    mov edi, r13d                  /* at most one page per logical line */
    mov esi, 4
    call g_malloc_n@PLT
    mov [rip+.Lpages], rax
    mov r12, rax
    xor ebx, ebx
    xor esi, esi
.Lnew_page:
    mov [r12+rbx*4], esi
    inc ebx
    call .Ladvance
    mov esi, eax
    cmp esi, r13d
    jb .Lnew_page
    mov [rip+pgcount], ebx
    call .Llocate
.Lflow_done:
    pop r13
    pop r12
    pop rbx
    ret
.size reflow, .-reflow

/* Map pos back to row. Page number is the upper bound of row among page
 * starts; TOC index is the last destination <= the full source anchor. */
.type .Llocate, @function
.Llocate:
    push rbx
    mov rdi, [rip+lines]
    test rdi, rdi
    jz .Llocated
    mov ebx, [rdi+PA_LEN]
    test ebx, ebx
    jz .Llocated
    lea rsi, [rip+pos]
    call line_at@PLT
    lea edx, [rbx-1]
    cmp eax, edx
    cmova eax, edx
    mov [rip+row], eax
    xor ecx, ecx
    mov edx, [rip+pgcount]
    mov r8, [rip+.Lpages]
.Lpage_search:
    cmp ecx, edx
    jae .Lpage_found
    mov esi, edx
    sub esi, ecx
    shr esi, 1
    add esi, ecx
    cmp [r8+rsi*4], eax
    ja 1f
    lea ecx, [rsi+1]
    jmp .Lpage_search
1:  mov edx, esi
    jmp .Lpage_search
.Lpage_found:
    mov [rip+pgnum], ecx
    mov rax, [rip+book]
    mov r8, [rax+B_TOC]
    xor ecx, ecx
    mov edx, [r8+PA_LEN]
    mov r8, [r8+PA_DATA]
    lea r9, [rip+pos]
.Ltoc_search:
    cmp ecx, edx
    jae .Ltoc_found
    mov esi, edx
    sub esi, ecx
    shr esi, 1
    add esi, ecx
    mov rdi, [r8+rsi*8]
    mov eax, [rdi+D_POS+P_CH]
    cmp eax, [r9+P_CH]
    ja .Ltoc_after
    jb .Ltoc_before
    mov eax, [rdi+D_POS+P_BLOCK]
    cmp eax, [r9+P_BLOCK]
    ja .Ltoc_after
    jb .Ltoc_before
    mov eax, [rdi+D_POS+P_OFF]
    cmp eax, [r9+P_OFF]
    ja .Ltoc_after
.Ltoc_before:
    lea ecx, [rsi+1]
    jmp .Ltoc_search
.Ltoc_after:
    mov edx, esi
    jmp .Ltoc_search
.Ltoc_found:
    test ecx, ecx
    jz 1f
    dec ecx
1:  mov [rip+toc_idx], ecx
    mov rax, [rip+book]
    mov rax, [rax+B_CHS]
    mov ecx, [rax+PA_LEN]
    dec ecx
    cmp [rip+pos+P_CH], ecx
    jne .Lpercent
    mov esi, [rip+row]
    call .Ladvance
    cmp eax, ebx
    jb .Lpercent
    mov dword ptr [rip+pct], 100
    jmp .Llocated
.Lpercent:
    mov r8, [rip+.Lprefix]
    mov ecx, [rip+pos+P_CH]
    mov r8, [r8+rcx*8]
    mov ecx, [rip+pos+P_BLOCK]
    mov eax, [rip+pos+P_OFF]
    add rax, [r8+rcx*8]
    mov ecx, 100
    mul rcx
    mov rcx, [rip+.Ltotal]
    test rcx, rcx
    jz 1f
    div rcx
1:  mov [rip+pct], eax
.Llocated:
    pop rbx
    ret

/* A single path for source jumps, entering a book, and marking unread.
 * INIT also lets a backwards turn visit the previous chapter's layout
 * without checkpointing the temporary position at its beginning. */
.globl reset_active
.type reset_active, @function
reset_active:
    mov rdi, [rip+book]
    test rdi, rdi
    jz 1f
    add rdi, B_START
    mov esi, NAV_RESET
    jmp .Lplace
1:  ret
.size reset_active, .-reset_active

.globl goto_spot
.type goto_spot, @function
goto_spot:
    test esi, esi
    setne sil
    movzx esi, sil
.Lplace:
    test rdi, rdi
    jz .Lignore
    cmp qword ptr [rip+.Lprefix], 0
    je .Lignore
    push rbx
    sub rsp, 16
    mov ebx, esi
    mov rsi, rsp
    call .Lclamp
    cmp ebx, NAV_JUMP
    jne .Lset_spot
    mov rcx, [rip+pos]
    cmp rcx, [rsp]
    jne .Lremember
    mov ecx, [rip+pos+P_OFF]
    cmp ecx, [rsp+P_OFF]
    je .Lset_spot
.Lremember:
    lea rdi, [rip+.Lback]
    mov edx, [rip+.Lback_len]
    cmp edx, 128
    jb 1f
    /* Compact a full stack by keeping its most recent 64 anchors. */
    lea rsi, [rdi+64*P_SIZE]
    mov ecx, 64*P_SIZE/8
    rep movsq
    mov edx, 64
    jmp 2f
1:  imul ecx, edx, P_SIZE
    add rdi, rcx
2:  mov rcx, [rip+pos]
    mov [rdi], rcx
    mov ecx, [rip+pos+P_OFF]
    mov [rdi+P_OFF], ecx
    inc edx
    mov [rip+.Lback_len], edx
.Lset_spot:
    mov rcx, [rsp]
    mov [rip+pos], rcx
    mov ecx, [rsp+P_OFF]
    mov [rip+pos+P_OFF], ecx
    mov dword ptr [rip+sel_end], 0
    cmp rax, [rip+current_ch]
    je .Lsame_chapter
    mov [rip+current_ch], rax
    call prep_art@PLT
    call reflow
    jmp .Lplaced
.Lsame_chapter:
    call .Llocate
.Lplaced:
    cmp ebx, NAV_INIT
    je .Lplace_done
    mov ecx, [rip+pct]
    cmp ebx, NAV_RESET
    jne 1f
    mov dword ptr [rip+.Lback_len], 0
    xor ecx, ecx                    /* unread, even on a one-page book */
    jmp 2f
1:  mov dword ptr [rip+panel], READ
    mov dword ptr [rip+away], 0
2:  mov rax, [rip+curvol]
    test rax, rax
    jz .Lplace_done
    mov [rax+V_PCT], ecx
    mov rdx, [rip+pos]
    mov [rax+V_POS], rdx
    mov edx, [rip+pos+P_OFF]
    mov [rax+V_POS+P_OFF], edx
    call changed@PLT
.Lplace_done:
    add rsp, 16
    pop rbx
.Lignore:
    ret
.size goto_spot, .-goto_spot

.globl navigate
.type navigate, @function
navigate:
    mov rax, [rip+lines]
    test rax, rax
    jz .Lignore
    cmp dword ptr [rax+PA_LEN], 0
    je .Lignore
    push rbx
    sub rsp, 16
    mov ebx, [rip+pos+P_CH]
    cmp edi, 'g'
    je .Lhome
    cmp edi, K_HOME
    je .Lhome
    cmp edi, 'G'
    je .Lend
    cmp edi, K_END
    je .Lend
    cmp edi, '['
    je .Lbracket_left
    cmp edi, ']'
    je .Lbracket_right
    cmp edi, K_BS
    je .Lbackspace
    cmp edi, ' '
    je .Lpage_forward
    cmp edi, K_RIGHT
    je .Lpage_forward
    cmp edi, K_ENTER
    je .Lpage_forward
    cmp edi, K_PGDN
    je .Lpage_forward
    cmp edi, 'j'
    je .Lline_forward
    cmp edi, K_DOWN
    je .Lline_forward
    cmp edi, K_LEFT
    je .Lpage_backward
    cmp edi, K_PGUP
    je .Lpage_backward
    cmp edi, 'k'
    je .Lline_backward
    cmp edi, K_UP
    je .Lline_backward
    jmp .Lnav_done

.Lbackspace:
    mov eax, [rip+.Lback_len]
    test eax, eax
    jz .Lnav_done
    dec eax
    mov [rip+.Lback_len], eax
    imul eax, eax, P_SIZE
    lea rdi, [rip+.Lback]
    add rdi, rax
    mov esi, NAV_GO
    jmp .Lvisit
.Lbracket_left:
    test ebx, ebx
    jz .Lnav_done
    dec ebx
    jmp .Lhome
.Lbracket_right:
    inc ebx
    mov rax, [rip+book]
    mov rax, [rax+B_CHS]
    cmp ebx, [rax+PA_LEN]
    jae .Lnav_done
.Lhome:
    mov esi, NAV_JUMP
.Lchapter_start:
    mov [rsp+P_CH], ebx
    mov qword ptr [rsp+P_BLOCK], 0
    mov rdi, rsp
    jmp .Lvisit
.Lend:
    mov esi, NAV_JUMP
    jmp .Llast_page

.Lpage_forward:
    mov esi, [rip+row]
    call .Ladvance
    mov rdi, [rip+lines]
    cmp eax, [rdi+PA_LEN]
    jae .Lnext_chapter
    jmp .Lturn_to
.Lline_forward:
    mov rdi, rax
    mov eax, [rip+row]
    mov rcx, [rdi+PA_DATA]
1:  inc eax
    cmp eax, [rdi+PA_LEN]
    jae .Lnext_chapter
    mov rdx, [rcx+rax*8]
    cmp dword ptr [rdx+L_FIG], -2
    je 1b
    jmp .Lturn_to
.Lnext_chapter:
    inc ebx
    mov rax, [rip+book]
    mov rax, [rax+B_CHS]
    mov esi, NAV_GO
    cmp ebx, [rax+PA_LEN]
    jb .Lchapter_start
    lea rdi, [rip+.Llast]
    jmp .Lboundary

.Lpage_backward:
    mov ecx, [rip+row]
    test ecx, ecx
    jz .Lprevious_page
    mov rdx, [rip+.Lpages]
    mov esi, [rip+pgnum]
    dec esi
    mov eax, [rdx+rsi*4]
    cmp ecx, eax                    /* mid-page? land on its own start */
    ja .Lturn_to
    test esi, esi
    jz .Lturn_to
    mov eax, [rdx+rsi*4-4]
    jmp .Lturn_to
.Lline_backward:
    mov rcx, [rax+PA_DATA]
    mov eax, [rip+row]
    test eax, eax
    jz .Lprevious_line
1:  dec eax
    jz .Lturn_to
    mov rdx, [rcx+rax*8]
    cmp dword ptr [rdx+L_FIG], -2
    je 1b
    jmp .Lturn_to
.Lprevious_page:
    mov ecx, 1
    jmp .Lprevious_chapter
.Lprevious_line:
    xor ecx, ecx
.Lprevious_chapter:
    test ebx, ebx
    jnz 1f
    lea rdi, [rip+.Lfirst]
.Lboundary:
    call notice@PLT
    jmp .Lnav_done
1:  dec ebx
    mov [rsp+P_CH], ebx
    mov qword ptr [rsp+P_BLOCK], 0
    mov ebx, ecx                    /* page turn, not line turn */
    mov rdi, rsp
    mov esi, NAV_INIT
    call .Lplace
    mov rax, [rip+lines]
    test rax, rax
    jz .Lnav_done
    mov eax, [rax+PA_LEN]
    test eax, eax
    jz .Lnav_done
    dec eax
    mov esi, NAV_GO
    test ebx, ebx
    jz .Ltake_row
.Llast_page:
    mov rdx, [rip+.Lpages]
    mov eax, [rip+pgcount]
    mov eax, [rdx+rax*4-4]
    jmp .Ltake_row
.Lturn_to:
    mov esi, NAV_GO
.Ltake_row:
    mov rcx, [rip+lines]
    mov rcx, [rcx+PA_DATA]
    mov rcx, [rcx+rax*8]
    mov eax, [rip+pos+P_CH]
    mov [rsp+P_CH], eax
    mov rax, [rcx+L_BLOCK]           /* adjacent block and from */
    mov [rsp+P_BLOCK], rax
    mov rdi, rsp
.Lvisit:
    call .Lplace
.Lnav_done:
    add rsp, 16
    pop rbx
    ret
.size navigate, .-navigate
