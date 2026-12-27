#include "abi.inc"
/* A passage (Spot, exclusive end) has the same first 16 bytes as Mark.
 * Its offsets, including the drag origin, are paragraph-relative UTF-8 bytes.
 * Only the mouse hit test works in screen cells. */
.bss
.balign 8
.globl note_label
.type note_label,@object
.size note_label,8
note_label: .quad 0                /* owned here; borrowed by the note editor */
.Lorigin: .zero 16

.section .rodata
.Lempty:       .asciz ""
.Lselected:    .asciz "Selected   ·   h  Highlight   a  Note   y  Copy   Esc  Clear"
.Lnotext:      .asciz "Select a word or line"
.Lnocopy:      .asciz "No text selected"
.Ltoolarge:    .asciz "Selection too large for clipboard"
.Lbookadded:   .asciz "Bookmark saved"
.Lbookremoved: .asciz "Bookmark removed"
.Lhighlight:   .asciz "Highlight saved"
.Lnoted:       .asciz "Note saved"
.Lalready:     .asciz "Already highlighted · a edits the note"
.Lremoved:     .asciz "Highlight removed"
.Lentrygone:   .asciz "Entry removed"
.Lnote_fmt:    .asciz "✎  %s"
.Lbadnote:     .asciz "Cannot edit this note safely"

.text
.macro public name
    .p2align 4
    .globl \name
    .type \name,@function
\name:
.endm

/* edi chapter number -> Chapter* or NULL (positions can come from storage). */
.Lchapter:
    mov rax,[rip+book]
    test rax,rax
    jz 1f
    mov rax,[rax+B_CHS]
    test rax,rax
    jz 1f
    cmp edi,[rax+PA_LEN]
    jae 1f
    mov rax,[rax+PA_DATA]
    mov edi,edi
    mov rax,[rax+rdi*8]
    ret
1:  xor eax,eax
    ret

/* rdi passage -> rax pointer to its first byte, edx length, rcx paragraph.
 * Reject stale ranges before doing pointer arithmetic, including endpoints
 * in the middle of a multibyte scalar. On failure rax=0. */
.Lspan:
    push rbx
    push r12
    push r13
    mov r12d,[rdi+P_OFF]
    mov r13d,[rdi+M_END]
    cmp r13d,r12d
    jbe .Lbad_span
    mov ebx,[rdi+P_BLOCK]
    mov edi,[rdi+P_CH]
    call .Lchapter
    test rax,rax
    jz .Lbad_span
    mov rax,[rax+C_BLOCKS]
    test rax,rax
    jz .Lbad_span
    cmp ebx,[rax+PA_LEN]
    jae .Lbad_span
    mov rax,[rax+PA_DATA]
    mov rbx,[rax+rbx*8]
    test rbx,rbx
    jz .Lbad_span
    mov rdi,rbx
    call strlen@PLT
    cmp r13,rax
    ja .Lbad_span
    mov al,[rbx+r12]
    and al,0xc0
    cmp al,0x80
    je .Lbad_span
    mov al,[rbx+r13]
    and al,0xc0
    cmp al,0x80
    je .Lbad_span
    mov rcx,rbx
    lea rax,[rbx+r12]
    mov edx,r13d
    sub edx,r12d
    jmp .Lspan_out
.Lbad_span:
    xor eax,eax
.Lspan_out:
    pop r13
    pop r12
    pop rbx
    ret

/* rdi output passage. Selection wins; otherwise use the first visible text
 * row. A search result, bookmark, or reflow may put pos *inside* that row:
 * retain its exact byte as the anchor rather than snapping back to the left. */
.Lpassage:
    cmp dword ptr [rip+sel_end],0
    je .Lvisible
    movdqu xmm0,[rip+selection]
    movdqu [rdi],xmm0
    jmp .Lspan
.Lvisible:
    push rbx
    mov rbx,rdi
    mov rdi,[rip+lines]
    test rdi,rdi
    jz .Lno_line
    mov esi,[rip+row]
    cmp esi,[rdi+PA_LEN]
    jae .Lno_line
    mov edx,[rip+body_h]
    call visible_end@PLT
    mov rcx,[rip+lines]
    cmp eax,[rcx+PA_LEN]
    cmova eax,[rcx+PA_LEN]
    mov rcx,[rcx+PA_DATA]
    mov edx,[rip+row]
.Lnext_line:
    cmp edx,eax
    jae .Lno_line
    mov rsi,[rcx+rdx*8]
    inc edx
    cmp dword ptr [rsi+L_FIG],-1
    jne .Lnext_line
    mov edi,[rsi+L_FROM]
    cmp edi,[rsi+L_TO]
    jae .Lnext_line
    mov eax,[rip+pos+P_CH]
    mov [rbx+P_CH],eax
    mov eax,[rsi+L_BLOCK]
    mov [rbx+P_BLOCK],eax
    mov edx,[rsi+L_TO]
    mov [rbx+M_END],edx
    cmp eax,[rip+pos+P_BLOCK]
    jne 1f
    mov eax,[rip+pos+P_OFF]
    cmp eax,edi
    jb 1f
    cmp eax,edx
    cmovb edi,eax
1:  mov [rbx+P_OFF],edi
    mov rdi,rbx
    pop rbx
    jmp .Lspan
.Lno_line:
    xor eax,eax
    pop rbx
    ret

/* Find by Spot, esi = 0 bookmark, 1 annotation, 2 annotation containing
 * the beginning of the clicked word. Return Mark* or NULL, edx=array id. */
.Lfind:
    mov rcx,[rip+marks]
    test rcx,rcx
    jz .Lmiss
    mov r8,[rcx+PA_DATA]
    mov ecx,[rcx+PA_LEN]
    mov r9,[rdi]
    mov edi,[rdi+P_OFF]
    xor edx,edx
.Lscan:
    cmp edx,ecx
    jae .Lmiss
    mov rax,[r8+rdx*8]
    cmp [rax],r9
    jne .Lskip
    cmp esi,2
    je .Loverlap
    cmp [rax+P_OFF],edi
    jne .Lskip
    xor r10d,r10d
    cmp dword ptr [rax+M_END],0
    setne r10b
    cmp r10d,esi
    je .Lfound
.Lskip:
    inc edx
    jmp .Lscan
.Loverlap:
    cmp [rax+P_OFF],edi
    ja .Lskip
    cmp [rax+M_END],edi
    jbe .Lskip
.Lfound:
    ret
.Lmiss:
    xor eax,eax
    ret

/* Bookmarks use the precise location even if there is no visible text. */
.Lbookmark_spot:
    lea rax,[rip+pos]
    lea rdx,[rip+selection]
    cmp dword ptr [rip+sel_end],0
    cmovne rax,rdx
    ret

public has_bookmark
    sub rsp,8
    call .Lbookmark_spot
    mov rdi,rax
    xor esi,esi
    call .Lfind
    add rsp,8
    test rax,rax
    setne al
    movzx eax,al
    ret

/* Return rax=matching annotation or NULL; edx=index if present. */
.Lannotation:
    sub rsp,24
    mov rdi,rsp
    call .Lpassage
    test rax,rax
    jz 1f
    mov rdi,rsp
    mov esi,1
    call .Lfind
1:  add rsp,24
    ret

public has_annotation
    sub rsp,8
    call .Lannotation
    add rsp,8
    test rax,rax
    setne al
    movzx eax,al
    ret

.Ldeselect:
    pxor xmm0,xmm0
    movdqu [rip+selection],xmm0
    movdqu [rip+.Lorigin],xmm0
    ret

public marks_reset
    sub rsp,8
    call .Ldeselect
    add rsp,8
.Lfree_quote:
    xor edi,edi
    xchg rdi,[rip+note_label]
    jmp g_free@PLT

/* Convert a zero-based column to a grapheme boundary, then look the word up
 * in its paragraph, not the displayed slice. Handles a double-width cell's
 * second column and words split across rows. Stack local is a passage. */
public select_line
    push rbx
    push r12
    push r13
    sub rsp,16
    mov ebx,edx                      /* 0 click, 1 drag, 2 context */
    mov r12d,esi
    cmp dword ptr [rip+panel],READ
    jne .Lmouse_done
    mov rax,[rip+lines]
    test rax,rax
    jz .Lmouse_done
    cmp edi,[rax+PA_LEN]
    jae .Lmouse_done
    mov edi,edi
    mov rax,[rax+PA_DATA]
    mov rax,[rax+rdi*8]
    cmp dword ptr [rax+L_FIG],-1
    jne .Lmouse_done
    test r12d,r12d
    js .Lblank
    mov ecx,[rip+pos+P_CH]
    mov [rsp+P_CH],ecx
    mov ecx,[rax+L_BLOCK]
    mov [rsp+P_BLOCK],ecx
    mov rcx,[rax+L_FROM]
    mov [rsp+P_OFF],rcx
    mov rdi,rsp
    call .Lspan
    test rax,rax
    jz .Lblank
    mov r13,rcx                      /* full paragraph */
    mov rdi,rax
    mov esi,r12d
    call fit_bytes@PLT
    test eax,eax
    js .Lblank
    add eax,[rsp+P_OFF]
    jc .Lblank
    cmp eax,[rsp+M_END]
    jae .Lblank
    mov rdi,r13
    mov esi,eax
    lea rdx,[rsp+P_OFF]
    lea rcx,[rsp+M_END]
    call desktop_range@PLT
    test eax,eax
    jz .Lblank
    mov rdi,rsp
    call .Lspan
    test rax,rax
    jz .Lblank
    mov rax,[rsp]
    mov ecx,[rsp+P_OFF]
    mov edx,[rsp+M_END]
    cmp ebx,1
    je .Ldrag
    cmp ebx,2
    jne .Lclick
    /* A right click inside a selection keeps that entire selection. */
    mov dword ptr [rip+.Lorigin+M_END],0
    cmp rax,[rip+selection]
    jne .Lexpand
    cmp ecx,[rip+selection+P_OFF]
    jb .Lexpand
    cmp ecx,[rip+sel_end]
    jb .Lmouse_done
    jmp .Lexpand
.Lclick:
    movdqu xmm0,[rsp]
    movdqu [rip+.Lorigin],xmm0       /* anchor on word, not old annotation */
.Lexpand:
    mov rdi,rsp
    mov esi,2
    call .Lfind
    test rax,rax
    jz .Lset_word
    mov r13,rax
    mov rdi,rax
    call .Lspan
    test rax,rax
    jz .Lset_word
    movdqu xmm0,[r13]
    jmp .Lset_selection
.Ldrag:
    cmp dword ptr [rip+sel_end],0
    je .Lmouse_done
    cmp dword ptr [rip+.Lorigin+M_END],0
    je .Lmouse_done
    cmp rax,[rip+.Lorigin]
    jne .Lmouse_done
    cmp rax,[rip+selection]
    jne .Lmouse_done
    cmp ecx,[rip+.Lorigin+P_OFF]
    cmova ecx,[rip+.Lorigin+P_OFF]
    cmp edx,[rip+.Lorigin+M_END]
    cmovb edx,[rip+.Lorigin+M_END]
    mov [rsp+P_OFF],ecx
    mov [rsp+M_END],edx
.Lset_word:
    movdqu xmm0,[rsp]
.Lset_selection:
    movdqu [rip+selection],xmm0
    lea rdi,[rip+.Lselected]
    call notice@PLT
    jmp .Lmouse_done
.Lblank:
    cmp ebx,1
    je .Lmouse_done
    call .Ldeselect
.Lmouse_done:
    add rsp,16
    pop r13
    pop r12
    pop rbx
    ret

/* rax/edx valid span, esi label width. Only the *label* is clipped. Bound
 * pathological zero-width clusters too; never split a UTF-8 scalar. */
.Llabel:
    push rbx
    push r12
    sub rsp,8
    mov rbx,rax
    mov r12d,edx
    mov rdi,rax
    call fit_bytes@PLT
    cmp eax,r12d
    cmova eax,r12d
    cmp eax,8191
    jbe 2f
    mov eax,8191
1:  mov cl,[rbx+rax]
    and cl,0xc0
    cmp cl,0x80
    jne 2f
    dec eax
    jnz 1b
2:  mov rdi,rbx
    mov esi,eax
    add rsp,8
    pop r12
    pop rbx
    jmp g_strndup@PLT

/* rdi passage, rsi owned label, rdx borrowed note. Insert in reading order
 * (chapter, block, byte, bookmark first). The array owns the new record. */
.Linsert:
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12,rsi
    mov r13,rdx
    mov edi,M_SIZE
    call g_malloc0@PLT
    movdqu xmm0,[rbx]
    movdqu [rax],xmm0
    mov [rax+M_LABEL],r12
    mov rbx,rax
    mov rdi,r13
    call g_strdup@PLT
    mov [rbx+M_NOTE],rax
    mov rdi,[rip+marks]
    mov rcx,[rdi+PA_DATA]
    xor esi,esi
.Linsert_at:
    cmp esi,[rdi+PA_LEN]
    jae .Lput
    mov rax,[rcx+rsi*8]
    mov edx,[rax+P_CH]
    cmp edx,[rbx+P_CH]
    ja .Lput
    jb .Llater
    mov edx,[rax+P_BLOCK]
    cmp edx,[rbx+P_BLOCK]
    ja .Lput
    jb .Llater
    mov edx,[rax+P_OFF]
    cmp edx,[rbx+P_OFF]
    ja .Lput
    jb .Llater
    mov edx,[rax+M_END]
    cmp edx,[rbx+M_END]
    ja .Lput
.Llater:
    inc esi
    jmp .Linsert_at
.Lput:
    mov rdx,rbx
    pop r13
    pop r12
    pop rbx
    jmp g_ptr_array_insert@PLT

/* Keep a normal find session alive when taking notes. Only the transient
 * annotation hit list references removed/replaced passages. */
.Linvalidate_annotations:
    cmp dword ptr [rip+annotation_mode],0
    jne search_clear@PLT
    ret

.Ltoggle:
    push rbx
    sub rsp,32
    call .Lbookmark_spot
    mov rbx,rax
    mov rdi,rbx
    xor esi,esi
    call .Lfind
    test rax,rax
    jz .Ladd_bookmark
    mov rdi,[rip+marks]
    mov esi,edx
    call g_ptr_array_remove_index@PLT
    lea rbx,[rip+.Lbookremoved]
    jmp .Lbookmark_changed
.Ladd_bookmark:
    mov rax,[rbx]
    mov [rsp],rax
    mov eax,[rbx+P_OFF]
    mov [rsp+P_OFF],rax             /* zero end = bookmark */
    lea rdi,[rsp+16]
    call .Lpassage
    test rax,rax
    jz .Lfallback_label
    mov esi,104
    call .Llabel
    jmp .Lput_bookmark
.Lfallback_label:
    /* Bookmarks are allowed on illustration-only pages. A bad selection,
     * however, must not turn into a bookmark with a stale byte offset. */
    cmp dword ptr [rip+sel_end],0
    jne .Ltoggle_done
    mov edi,[rsp+P_CH]
    call .Lchapter
    test rax,rax
    jz .Ltoggle_done
    mov rax,[rax+C_TITLE]
    mov edx,-1                      /* full NUL-terminated title */
    mov esi,104
    call .Llabel
.Lput_bookmark:
    mov rdi,rsp
    mov rsi,rax
    lea rdx,[rip+.Lempty]
    call .Linsert
    lea rbx,[rip+.Lbookadded]
.Lbookmark_changed:
    call changed@PLT
    mov rdi,rbx
    call notice@PLT
.Ltoggle_done:
    add rsp,32
    pop rbx
    ret

/* rdi = NULL for the h key (don't overwrite), note otherwise. */
.Lsave_annotation:
    push rbx
    push r12
    push r13
    sub rsp,16
    mov rbx,rdi
    mov rdi,rsp
    call .Lpassage
    test rax,rax
    jz .Lnothing
    mov r12,rax
    mov r13d,edx
    mov rdi,rsp
    mov esi,1
    call .Lfind
    test rax,rax
    jz .Lnew_note
    test rbx,rbx
    jz .Lduplicate
    mov ecx,[rax+M_END]
    cmp ecx,[rsp+M_END]
    jne .Lreplace_range
    /* Text-only edit: keep the quote, list order and n/N navigation. */
    mov r12,rax
    mov rdi,rbx
    call g_strdup@PLT
    mov rdi,[r12+M_NOTE]
    mov [r12+M_NOTE],rax
    call g_free@PLT
    jmp .Lannotation_changed
.Lreplace_range:
    mov rdi,[rip+marks]
    mov esi,edx
    call g_ptr_array_remove_index@PLT
.Lnew_note:
    lea rax,[rip+.Lempty]
    test rbx,rbx
    cmovz rbx,rax
    mov rax,r12
    mov edx,r13d
    mov esi,240
    call .Llabel
    mov rsi,rax
    mov rdi,rsp
    mov rdx,rbx
    call .Linsert
    call .Linvalidate_annotations
.Lannotation_changed:
    call .Ldeselect
    call changed@PLT
    lea rdi,[rip+.Lhighlight]
    lea rax,[rip+.Lnoted]
    cmp byte ptr [rbx],0
    cmovne rdi,rax
    jmp .Lsave_notice
.Lduplicate:
    lea rdi,[rip+.Lalready]
    jmp .Lsave_notice
.Lnothing:
    lea rdi,[rip+.Lnotext]
.Lsave_notice:
    call notice@PLT
    add rsp,16
    pop r13
    pop r12
    pop rbx
    ret

public mark_action
    cmp edi,'a'
    je .Lopen_note
    cmp edi,'y'
    je .Lsend
    cmp edi,'d'
    je .Lsend
    cmp qword ptr [rip+marks],0
    je .Laction_done
    cmp edi,'b'
    je .Ltoggle
    cmp edi,'h'
    je .Lsave_highlight
    cmp edi,K_REMOVE
    jne .Laction_done
    sub rsp,8
    call .Lannotation
    test rax,rax
    jz 1f
    mov rdi,[rip+marks]
    mov esi,edx
    call g_ptr_array_remove_index@PLT
    call .Ldeselect
    call .Linvalidate_annotations
    call changed@PLT
    lea rdi,[rip+.Lremoved]
    call notice@PLT
1:  add rsp,8
.Laction_done:
    ret
.Lopen_note:
    mov edi,NOTE
    jmp open_panel@PLT
.Lsave_highlight:
    xor edi,edi
    jmp .Lsave_annotation
.Lsend:
    push rbx
    sub rsp,16
    mov ebx,edi
    mov rdi,rsp
    call .Lpassage
    test rax,rax
    jz .Lsend_empty
    cmp ebx,'y'
    jne .Lsend_text
    lea rdi,[rip+.Ltoolarge]
    cmp edx,65536
    ja .Lsend_error
.Lsend_text:
    mov rdi,rax
    mov esi,edx
    call g_strndup@PLT
    mov rdi,rax
    cmp ebx,'y'
    mov rbx,rax
    jne 1f
    call desktop_copy@PLT
    jmp 2f
1:  call desktop_word@PLT
2:  mov rdi,rbx
    call g_free@PLT
    jmp .Lsent
.Lsend_empty:
    lea rdi,[rip+.Lnotext]
    lea rax,[rip+.Lnocopy]
    cmp ebx,'y'
    cmove rdi,rax
.Lsend_error:
    call notice@PLT
.Lsent:
    add rsp,16
    pop rbx
    ret

/* Save the exact passage into selection before entering the editor; wrapping
 * may change while the panel is open. Opening an existing annotation without
 * a selection should retain its original end, not today's right margin. */
public note_init
    push rbx
    sub rsp,16
    call .Lfree_quote
    mov byte ptr [rip+edit],0
    mov rdi,rsp
    call .Lpassage
    test rax,rax
    jz .Lnote_empty
    mov rdi,rsp
    mov esi,1
    call .Lfind
    test rax,rax
    jz .Lquote
    mov rbx,rax
    mov rdi,rbx
    call .Lspan
    test rax,rax
    jz .Lnote_unsafe
    cmp dword ptr [rip+sel_end],0
    jne .Lnote_text
    mov eax,[rbx+M_END]
    mov [rsp+M_END],eax
.Lnote_text:
    mov rsi,[rbx+M_NOTE]
    test rsi,rsi
    jz .Lquote
    lea rdi,[rip+edit]
    mov edx,8192
    call g_strlcpy@PLT
    cmp rax,8192
    jae .Lnote_unsafe
    lea rdi,[rip+edit]
    mov rsi,-1
    xor edx,edx
    call g_utf8_validate@PLT
    test eax,eax
    jz .Lnote_unsafe
.Lquote:
    mov rdi,rsp
    call .Lspan
    test rax,rax
    jz .Lnote_empty
    movdqu xmm0,[rsp]
    movdqu [rip+selection],xmm0
    mov rdi,rax
    mov esi,edx
    call g_strndup@PLT
    mov [rip+note_label],rax
    jmp .Lnote_ready
.Lnote_empty:
    lea rbx,[rip+.Lnotext]
    jmp .Lnote_abort
.Lnote_unsafe:
    lea rbx,[rip+.Lbadnote]
    mov byte ptr [rip+edit],0
.Lnote_abort:
    call return_read@PLT
    mov rdi,rbx
    call notice@PLT
.Lnote_ready:
    add rsp,16
    pop rbx
    ret

/* Trim Unicode whitespace at both ends of a valid, NUL-terminated edit.
 * No copying; return pointer to the first kept character (or final NUL). */
.Ltrim_edit:
    push rbx
    push r12
    push r13
    lea rbx,[rip+edit]
    xor r12d,r12d
    mov r13,rbx
.Ltrim_test:
    cmp byte ptr [rbx],0
    je .Ltrimmed
    mov rdi,rbx
    call g_utf8_get_char@PLT
    mov edi,eax
    call g_unichar_isspace@PLT
    mov rdx,rbx
1:  inc rbx
    mov cl,[rbx]
    and cl,0xc0
    cmp cl,0x80
    je 1b
    test eax,eax
    jnz .Ltrim_test
    test r12,r12
    cmovz r12,rdx
    mov r13,rbx
    jmp .Ltrim_test
.Ltrimmed:
    mov byte ptr [r13],0
    mov rax,r13
    test r12,r12
    cmovne rax,r12
    pop r13
    pop r12
    pop rbx
    ret

public note_accept
    sub rsp,8
    cmp qword ptr [rip+marks],0
    je 1f
    call .Ltrim_edit
    mov rdi,rax
    call .Lsave_annotation
1:  call .Lfree_quote
    add rsp,8
    jmp return_read@PLT

/* Build display entries with indices into marks (not the filtered list).
 * Both quote and note stay searchable because the hint is retained. */
public mark_choices
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx,[rip+marks]
    test rbx,rbx
    jz .Llist_done
    xor r12d,r12d
    xor r13d,r13d
    test edi,edi
    setne r13b
.Llist:
    cmp r12d,[rbx+PA_LEN]
    jae .Llist_done
    mov rax,[rbx+PA_DATA]
    mov r14,[rax+r12*8]
    xor eax,eax
    cmp dword ptr [r14+M_END],0
    setne al
    cmp eax,r13d
    jne .Llist_next
    xor r15d,r15d
    mov rsi,[r14+M_NOTE]
    test rsi,rsi
    jz .Lplain
    cmp byte ptr [rsi],0
    je .Lplain
    lea rdi,[rip+.Lnote_fmt]
    xor eax,eax
    call g_strdup_printf@PLT
    mov r15,rax
    mov rdi,rax
    mov rsi,[r14+M_LABEL]
    jmp .Ladd_choice
.Lplain:
    mov edi,[r14+P_CH]
    call .Lchapter
    xor esi,esi
    test rax,rax
    jz 1f
    mov rsi,[rax+C_TITLE]
1:  mov rdi,[r14+M_LABEL]
    lea rax,[rip+.Lempty]
    test rdi,rdi
    cmovz rdi,rax
.Ladd_choice:
    mov edx,r12d
    call choice_add@PLT
    test rax,rax
    jz 2f
    movdqu xmm0,[r14+M_POS]
    movdqu [rax+O_POS],xmm0
2:  mov rdi,r15
    call g_free@PLT
.Llist_next:
    inc r12d
    jmp .Llist
.Llist_done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* rdi Option* -> rax Mark* or NULL, esi original mark index. */
.Lby_id:
    test rdi,rdi
    jz .Lmiss
    mov rax,[rip+marks]
    test rax,rax
    jz .Lmiss
    mov esi,[rdi+O_ID]
    cmp esi,[rax+PA_LEN]
    jae .Lmiss
    mov rax,[rax+PA_DATA]
    mov rax,[rax+rsi*8]
    ret

public mark_accept
    sub rsp,8
    call .Lby_id
    add rsp,8
    test rax,rax
    jz 1f
    cmp dword ptr [rax+M_END],0
    jne .Ljump_annotation
    mov rdi,rax
    mov esi,1
    jmp goto_spot@PLT
.Ljump_annotation:
    mov edi,esi
    jmp annotation_hits@PLT
1:  ret

public mark_delete
    push rbx
    call .Lby_id
    test rax,rax
    jz .Ldelete_done
    mov ebx,[rax+M_END]
    mov rdi,[rip+marks]
    call g_ptr_array_remove_index@PLT
    test ebx,ebx
    jz 1f
    call .Linvalidate_annotations
1:  call .Ldeselect
    call changed@PLT
    call refresh_options@PLT
    mov rax,[rip+choices]
    mov eax,[rax+PA_LEN]
    test eax,eax
    jz 2f
    dec eax
    cmp eax,[rip+selected]
    cmova eax,[rip+selected]
2:  mov [rip+selected],eax
    lea rdi,[rip+.Lentrygone]
    call notice@PLT
.Ldelete_done:
    pop rbx
    ret
