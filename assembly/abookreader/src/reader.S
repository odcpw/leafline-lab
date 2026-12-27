#include "abi.inc"

/* Reader canvas. The controller owns all books, strings and image references;
 * painting only borrows them and never mutates reading positions. */
.macro frame size=0
    push rbx
    push r12
    push r13
    push r14
    push r15
    .if \size
    sub rsp,\size
    .endif
.endm
.macro done size=0
    .if \size
    add rsp,\size
    .endif
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.endm
.equ KEY_INK,PANEL|ACCENT|BOLD
.equ SELECT_INK,PANEL|SEL|BOLD

.bss
.Lhas_picture: .zero 1
.balign 4
.Lfixed_zones: .zero 4

.section .rodata
.Lresize:      .asciz "Resize to 24×8 · q quits"
.Lbrand:       .asciz "▥  LEAFLINE"
.Lshelf:       .asciz "l  Bookshelf"
.Lshelf_short: .asciz "l  Shelf"
.Lopen:        .asciz "o  Open book"
.Lkeys:        .asciz "?  Keys"
.Lkeys_short:  .asciz "?"
.Lrail_title:  .asciz "CONTENTS"
.Lcover:       .asciz "Cover  v"
.Lmarks:       .asciz "m  Bookmarks"
.Lbar:         .asciz "│"
.Lmarker:      .asciz "▌"
.Lpencil:      .asciz "✎"
.Lellipsis:    .asciz "…"
.Lnumerals:    .asciz "IVXLCDM0123456789"
.Lchapter:     .asciz "CHAPTER %.*s"
.Lsection:     .asciz "SECTION %u / %u"
.Lnumber:      .asciz "%u"
.Lpage:        .asciz "Page %u / %u%s"
.Lflag:        .asciz "  ◆"
.Lempty:       .asciz ""
.Lpercent:     .asciz "%u%% of book"
.Lpercent_min: .asciz "%u%%"
.Lalt_key:     .asciz "i  "
.Lalt:         .asciz "[Illustration]"
.Lalt_suffix:  .asciz " · image unavailable"
.Lmissing:     .asciz "Image unavailable"
.Lbook_cover:  .asciz "Book cover"
.Lpicture:     .asciz "Illustration"
.Lclose:       .asciz "Esc ×"

.text
/* Do not leak background controls into a dialog's click map. */
.Lreader_zone:
    cmp dword ptr [rip+panel],READ
    je zone@PLT
    ret

/* (x,y,right,text,key) -> next x. Buttons never clip or crowd their neighbour. */
.Lbutton:
    frame
    mov ebx,edi
    mov r12d,esi
    mov r13d,edx
    mov r14,rcx
    mov r15d,r8d
    mov rdi,rcx
    call cells@PLT
    sub r13d,ebx
    cmp eax,r13d
    jg .Lbutton_end
    mov r13d,eax
    mov edi,ebx
    mov esi,r12d
    mov edx,eax
    mov rcx,r14
    mov r8d,KEY_INK
    call draw@PLT
    mov edi,ebx
    mov esi,r12d
    mov edx,r13d
    mov ecx,1
    mov r8d,Z_KEY
    mov r9d,r15d
    call .Lreader_zone
    lea ebx,[rbx+r13+3]
.Lbutton_end:
    mov eax,ebx
    done

/* Short metadata labels: fit by cluster, not byte; an ellipsis replaces the
 * last cell on overflow. Unlike prose, these strings do not wrap by default. */
.Llabel:
    xor r9d,r9d
    jmp .Lfit_label
.Llabel_right:
    mov r9d,1
.Lfit_label:
    test edx,edx
    jle .Llabel_skip
    frame 16
    mov ebx,edi
    mov r12d,esi
    mov r13d,edx
    mov r14,rcx
    mov r15d,r8d
    mov [rsp],r9d
    mov rdi,r14
    mov esi,r13d
    call fit_bytes@PLT
    xor edx,edx
    cmp byte ptr [r14+rax],0
    je .Llabel_fits
    mov rdi,r14
    lea esi,[r13-1]
    call fit_bytes@PLT
    mov edx,1
.Llabel_fits:
    mov [rsp+4],eax
    mov [rsp+8],edx
    mov rdi,r14
    mov esi,eax
    call cells_n@PLT
    mov [rsp+12],eax
    cmp dword ptr [rsp],0
    je .Llabel_draw
    add ebx,r13d
    sub ebx,eax
    sub ebx,[rsp+8]
.Llabel_draw:
    mov edi,ebx
    mov esi,r12d
    mov edx,eax
    mov rcx,r14
    mov r8d,r15d
    mov r9d,[rsp+4]
    call draw_n@PLT
    cmp dword ptr [rsp+8],0
    je .Llabel_end
    mov edi,ebx
    add edi,[rsp+12]
    mov esi,r12d
    mov edx,1
    lea rcx,[rip+.Lellipsis]
    mov r8d,r15d
    call draw@PLT
.Llabel_end:
    done 16
.Llabel_skip:
    ret

.Lheader:
    frame
    mov ebx,[rip+cols]
    mov r12d,[rip+topbar]
    xor edi,edi
    xor esi,esi
    mov edx,ebx
    mov ecx,r12d
    mov r8d,PANEL
    call fill@PLT
    shr r12d,1
    mov r13d,1
    cmp ebx,45
    jb .Llogo
    mov r13d,3
.Llogo:
    mov edi,r13d
    mov esi,r12d
    mov edx,12
    lea rcx,[rip+.Lbrand]
    mov r8d,PANEL|BOLD
    call draw@PLT
    cmp ebx,26
    jb .Lhelp_button
    mov edi,16
    lea rcx,[rip+.Lshelf_short]
    cmp ebx,66
    jb .Lshelf_button
    mov edi,19
    lea rcx,[rip+.Lshelf]
.Lshelf_button:
    mov esi,r12d
    mov edx,ebx
    mov r8d,'l'
    call .Lbutton
    cmp ebx,72
    jb .Lhelp_button
    mov edi,eax
    mov esi,r12d
    mov edx,ebx
    lea rcx,[rip+.Lopen]
    mov r8d,'o'
    call .Lbutton
.Lhelp_button:
    mov edi,ebx
    sub edi,r13d
    dec edi
    lea rcx,[rip+.Lkeys_short]
    cmp ebx,45
    jb .Ldraw_help
    sub edi,6
    lea rcx,[rip+.Lkeys]
.Ldraw_help:
    mov esi,r12d
    mov edx,ebx
    mov r8d,'?'
    call .Lbutton
    done

/* Only "I: The River Bank" and analogous numeric prefixes split in two.
 * Returns the prefix length, zero for a plain section title. */
.Lroman:
    push rdi
    lea rsi,[rip+.Lnumerals]
    call strspn@PLT
    pop rdi
    cmp byte ptr [rdi+rax],':'
    jne .Lnot_roman
    cmp byte ptr [rdi+rax+1],' '
    je .Lroman_ret
.Lnot_roman:
    xor eax,eax
.Lroman_ret:
    ret

.Lheading:
    frame 512                          /* ASCII tag, max 500 display cells */
    mov ebx,[rip+body_x]
    mov r12d,[rip+topbar]
    cmp dword ptr [rip+rows],21
    jb .Lheading_row
    inc r12d
.Lheading_row:
    mov r13d,[rip+body_w]
    mov r14,[rip+current_ch]
    mov r14,[r14+C_TITLE]
    mov r15,[rip+book]
    mov rdi,r14
    call .Lroman
    mov rdi,rsp
    mov esi,512
    test eax,eax
    jz .Lsection_tag
    lea rdx,[rip+.Lchapter]
    mov ecx,eax
    mov r8,r14
    lea r14,[r14+rax+2]
    jmp .Lmake_tag
.Lsection_tag:
    lea rdx,[rip+.Lsection]
    mov ecx,[rip+pos+P_CH]
    inc ecx
    mov r8,[r15+B_CHS]
    mov r8d,[r8+PA_LEN]
.Lmake_tag:
    xor eax,eax
    call snprintf@PLT
    cmp dword ptr [rip+rail],0
    jne .Ldraw_tag
    mov edx,r13d
    sub edx,eax
    sub edx,3
    cmp edx,10
    jl .Ldraw_tag
    lea edi,[rbx+rax+3]
    mov esi,r12d
    mov rcx,[r15+B_TITLE]
    mov r8d,DIM
    call .Llabel_right
.Ldraw_tag:
    mov edi,ebx
    mov esi,r12d
    mov edx,r13d
    mov rcx,rsp
    mov r8d,ACCENT|BOLD
    call draw@PLT
    mov edi,ebx
    lea esi,[r12+1]
    mov edx,r13d
    mov rcx,r14
    mov r8d,BOLD
    call .Llabel
    cmp dword ptr [rip+rows],21
    jb .Lheading_end
    mov edi,ebx
    lea esi,[r12+2]
    mov edx,r13d
    mov ecx,RULE
    call rule@PLT
.Lheading_end:
    done 512

/* (x,y,width,bottom,text,style) -> next free row. Title and author share
 * the thumbnail's height. Keep at least one row free for the author. */
.Lmetadata:
    frame 16
    mov ebx,edi
    mov r12d,esi
    mov r13d,edx
    mov r14d,ecx
    mov r15,r8
    mov [rsp],r9d
.Lwrap_next:
    cmp r12d,r14d
    jge .Lwrap_end
    cmp byte ptr [r15],0
    je .Lwrap_end
    lea eax,[r12+1]
    cmp eax,r14d
    je .Lwrap_last
    mov rdi,r15
    mov esi,r13d
    call fit_bytes@PLT
    test eax,eax
    jz .Lwrap_end
    mov r9d,eax
    cmp byte ptr [r15+rax],0
    je .Lwrap_draw
    cmp byte ptr [r15+rax],' '
    je .Lwrap_draw
    /* Do not trim a space that is itself part of a combining sequence. */
    mov [rsp+4],eax
.Lwrap_seek:
    dec eax
    jz .Lwrap_draw
    cmp byte ptr [r15+rax],' '
    jne .Lwrap_seek
    mov [rsp+8],eax
    mov rdi,r15
    mov esi,eax
    call next_cluster@PLT
    mov edx,eax
    mov eax,[rsp+8]
    mov r9d,[rsp+4]
    sub edx,eax
    cmp edx,1
    jne .Lwrap_seek
    mov r9d,eax
.Lwrap_draw:
    mov edi,ebx
    mov esi,r12d
    mov edx,r13d
    mov rcx,r15
    mov r8d,[rsp]
    add r15,r9
    call draw_n@PLT
    inc r12d
.Lwrap_space:
    cmp byte ptr [r15],' '
    jne .Lwrap_next
    mov rdi,r15
    xor esi,esi
    call next_cluster@PLT
    cmp eax,1
    jne .Lwrap_next
    inc r15
    jmp .Lwrap_space
.Lwrap_last:
    mov edi,ebx
    mov esi,r12d
    mov edx,r13d
    mov rcx,r15
    mov r8d,[rsp]
    call .Llabel
    inc r12d
.Lwrap_end:
    mov eax,r12d
    done 16

/* Visible TOC slice centered around the active destination, clamped at both
 * ends. Its index identifies a destination, not necessarily a chapter. */
.Ltoc:
    frame 16
    mov ebx,[rip+rail]
    mov r12d,edi                         /* first y */
    mov r13d,[rip+rows]
    sub r13d,4                           /* bottom exclusive */
    cmp r12d,r13d
    jge .Ltoc_end
    mov rax,[rip+book]
    mov rax,[rax+B_TOC]
    mov ecx,[rax+PA_LEN]
    mov rax,[rax+PA_DATA]
    mov [rsp],rax
    mov eax,r13d
    sub eax,r12d                         /* available rows */
    xor r14d,r14d                        /* first TOC index */
    sub ecx,eax
    jg .Ltoc_scroll
    add r13d,ecx                         /* short list */
    jmp .Ltoc_loop
.Ltoc_scroll:
    shr eax,1
    mov edx,[rip+toc_idx]
    sub edx,eax
    jle .Ltoc_loop
    mov r14d,edx
    cmp r14d,ecx
    cmova r14d,ecx
.Ltoc_loop:
    cmp r12d,r13d
    jge .Ltoc_end
    mov dword ptr [rsp+8],PANEL
    cmp r14d,[rip+toc_idx]
    jne .Ltoc_title
    mov dword ptr [rsp+8],SELECT_INK
    mov edi,1
    mov esi,r12d
    lea edx,[rbx-3]
    mov ecx,1
    mov r8d,SELECT_INK
    call fill@PLT
    mov edi,1
    mov esi,r12d
    mov edx,1
    lea rcx,[rip+.Lmarker]
    mov r8d,SELECT_INK
    call draw@PLT
.Ltoc_title:
    mov rax,[rsp]
    mov r15,[rax+r14*8]
    mov r15,[r15+D_TITLE]
    mov rdi,r15
    call .Lroman
    mov edi,3
    test eax,eax
    jz .Ltoc_name
    mov esi,r12d
    mov edx,5
    mov rcx,r15
    mov r8d,[rsp+8]
    cmp r8d,PANEL
    jne .Ltoc_number
    or r8d,DIM
.Ltoc_number:
    mov r9d,eax
    lea r15,[r15+rax+2]
    call draw_n@PLT
    mov edi,8
.Ltoc_name:
    mov esi,r12d
    lea edx,[rbx-2]
    sub edx,edi
    mov rcx,r15
    mov r8d,[rsp+8]
    call .Llabel
    mov edi,1
    mov esi,r12d
    lea edx,[rbx-3]
    mov ecx,1
    mov r8d,Z_TOC
    mov r9d,r14d
    call .Lreader_zone
    inc r12d
    inc r14d
    jmp .Ltoc_loop
.Ltoc_end:
    done 16

.Lrail:
    frame 32
    mov [rsp+16],edi                     /* bookmark count */
    mov ebx,[rip+rail]
    mov r12d,[rip+topbar]
    mov r13d,[rip+rows]
    xor edi,edi
    mov esi,r12d
    mov edx,ebx
    lea ecx,[r13-1]
    sub ecx,r12d
    mov r8d,PANEL
    call fill@PLT
    mov r14d,r12d
.Ldivider:
    lea edi,[rbx-1]
    mov esi,r14d
    mov edx,1
    lea rcx,[rip+.Lbar]
    mov r8d,PANEL|RULE
    call draw@PLT
    inc r14d
    lea eax,[r13-1]
    cmp r14d,eax
    jl .Ldivider

    inc r12d                             /* top of cover / metadata */
    mov r14d,2                           /* metadata x */
    mov r15d,3                           /* cover height */
    mov rax,[rip+book]
    mov rdi,[rax+B_COVER]
    test rdi,rdi
    jz .Ljacket_labels
    cmp dword ptr [rip+native],0
    je .Ljacket_labels
    mov r15d,5
    mov r8d,6
    cmp r13d,26
    jb .Ljacket_ready
    mov r15d,8
    mov r8d,10
.Ljacket_ready:
    /* Reserve the usual height while the worker computes the rail PNG. */
    cmp dword ptr [rip+fast_side_pending],0
    jne .Ljacket_labels
    mov [rsp+20],r8d
    mov esi,ID_SIDE
    mov edx,2
    mov ecx,r12d
    mov r9d,r15d
    call tile@PLT
    test eax,eax
    jz .Ljacket_labels
    mov edi,2
    mov esi,r12d
    mov edx,[rsp+20]
    lea r14d,[rdx+4]
    mov ecx,r15d
    mov r8d,Z_KEY
    mov r9d,'v'
    call .Lreader_zone
.Ljacket_labels:
    add r15d,r12d                        /* content limit */
    mov edi,r14d
    mov esi,r12d
    lea edx,[rbx-2]
    sub edx,r14d
    lea ecx,[r15-1]
    mov r8,[rip+book]
    mov r8,[r8+B_TITLE]
    mov r9d,PANEL|BOLD
    call .Lmetadata
    mov edi,r14d
    mov esi,eax
    lea edx,[rbx-2]
    sub edx,r14d
    mov ecx,r15d
    mov r8,[rip+book]
    mov r8,[r8+B_AUTHOR]
    mov r9d,PANEL|DIM
    call .Lmetadata
    mov edi,2
    lea esi,[r15+1]
    mov edx,ebx
    lea rcx,[rip+.Lrail_title]
    mov r8d,'c'
    call .Lbutton
    add r15d,3
    mov rax,[rip+book]
    cmp qword ptr [rax+B_COVER],0
    je .Lrail_contents
    mov edi,3
    mov esi,r15d
    mov edx,ebx
    lea rcx,[rip+.Lcover]
    mov r8d,'v'
    call .Lbutton
    inc r15d
.Lrail_contents:
    mov edi,r15d
    call .Ltoc
    mov edi,2
    lea esi,[r13-4]
    lea edx,[rbx-5]
    mov ecx,PANEL|RULE
    call rule@PLT
    mov edi,2
    lea esi,[r13-3]
    mov edx,ebx
    lea rcx,[rip+.Lmarks]
    mov r8d,'m'
    call .Lbutton
    mov rdi,rsp
    mov esi,16
    lea rdx,[rip+.Lnumber]
    mov ecx,[rsp+16]
    xor eax,eax
    call snprintf@PLT
    lea edi,[rbx-3]
    sub edi,eax
    lea esi,[r13-3]
    mov edx,eax
    mov rcx,rsp
    mov r8d,PANEL|DIM
    call draw@PLT
    done 32

/* Count bookmarks only. The page marker is for a bookmark on the current
 * byte anchor, not merely on the same page or at the same paragraph. */
.Lbookmark_count:
    xor eax,eax
    xor edx,edx
    mov rsi,[rip+marks]
    test rsi,rsi
    jz .Lcount_ret
    mov ecx,[rsi+PA_LEN]
    mov rsi,[rsi+PA_DATA]
    mov r8,[rip+pos]
    mov r9d,[rip+pos+P_OFF]
.Lcount_loop:
    test ecx,ecx
    jz .Lcount_ret
    dec ecx
    mov rdi,[rsi+rcx*8]
    cmp dword ptr [rdi+M_END],0
    jne .Lcount_loop
    inc eax
    cmp [rdi+M_POS],r8
    jne .Lcount_loop
    cmp [rdi+M_POS+P_OFF],r9d
    jne .Lcount_loop
    mov edx,1
    jmp .Lcount_loop
.Lcount_ret:
    ret

.Lstatus:
    frame 64
    mov r15d,edi
    mov ebx,[rip+body_x]
    mov r12d,[rip+rows]
    sub r12d,2
    mov r13d,[rip+body_w]
    mov rdi,rsp
    mov esi,64
    lea rdx,[rip+.Lpercent]
    cmp r13d,32
    jge .Lmake_progress
    lea rdx,[rip+.Lpercent_min]
.Lmake_progress:
    mov ecx,[rip+pct]
    xor eax,eax
    call snprintf@PLT
    mov r14d,r13d
    sub r14d,eax
    lea edi,[rbx+r14]
    mov esi,r12d
    mov edx,eax
    mov rcx,rsp
    mov r8d,DIM
    call draw@PLT
    mov rdi,rsp
    mov esi,64
    lea rdx,[rip+.Lpage]
    mov ecx,[rip+pgnum]
    mov r8d,[rip+pgcount]
    lea r9,[rip+.Lempty]
    test r15d,r15d
    jz .Lmake_page
    lea r9,[rip+.Lflag]
.Lmake_page:
    xor eax,eax
    call snprintf@PLT
    mov edi,ebx
    mov esi,r12d
    lea edx,[r14-1]
    mov rcx,rsp
    mov r8d,DIM
    call draw@PLT
    done 64

/* Styled prose. One entry per *visible* grapheme; a line can have many
 * zero-width clusters, but never more glyph boxes than terminal columns.
 * Intersections test source bytes, so even a hit on a combining scalar
 * shades the entire displayed cluster. Anchors are never rounded in storage.
 * Table lives on the stack of .Ltext_row. */
.equ G_FROM,0
.equ G_TO,4
.equ G_X,8
.equ G_STYLE,12
.equ G_SIZE,16
.equ GLYPHS,500
.equ GLYPH_STACK,32+G_SIZE*GLYPHS

/* .Ltint(lo,hi,style,table_end), r15 = first glyph. */
.Ltint:
    cmp edi,esi
    jae .Ltint_ret
    cmp edi,[rbx+L_TO]
    jae .Ltint_ret
    cmp esi,[rbx+L_FROM]
    jbe .Ltint_ret
    mov rax,r15
.Ltint_seek:
    cmp rax,rcx
    jae .Ltint_ret
    cmp [rax+G_FROM],esi
    jae .Ltint_ret
    cmp [rax+G_TO],edi
    jbe .Ltint_next
    test edx,SEL
    jz .Ltint_emphasis
    mov [rax+G_STYLE],edx
    jmp .Ltint_next
.Ltint_emphasis:
    or [rax+G_STYLE],edx
.Ltint_next:
    add rax,G_SIZE
    jmp .Ltint_seek
.Ltint_ret:
    ret

/* .Ltext_row(Line*,block_utf8,y,line_index) */
.Ltext_row:
    frame GLYPH_STACK
    mov rbx,rdi
    mov r12,rsi
    mov r13d,edx
    mov r14d,ecx
    lea r15,[rsp+32]
    mov eax,[rbx+L_INDENT]
    mov edi,[rip+body_x]
    add edi,eax
    mov [rsp+8],edi                     /* text x */
    mov esi,r13d
    mov edx,[rip+body_w]
    sub edx,eax
    mov [rsp+12],edx                    /* width after indent */
    mov ecx,1
    mov r8d,Z_LINE
    mov r9d,r14d
    call .Lreader_zone
    mov rax,[rip+marks]
    test rax,rax
    jz .Lactive_test
    cmp dword ptr [rax+PA_LEN],0
    jne .Lgather
.Lactive_test:
    mov eax,[rip+sel_end]
    or eax,[rip+hit_end]
    jnz .Lgather
    mov rax,[rip+current_ch]
    mov rax,[rax+C_STYLES]
    cmp dword ptr [rax+PA_LEN],0
    je .Lplain_row
    /* A styled chapter need not mean a styled line. Reuse the same
     * ordered search as the tint pass and reject any possible overlap. */
    call .Lspan_seek
    cmp r8d,r11d
    jae .Ltest_plain
    mov rax,[r10+8*r8]
    mov ecx,[rax+S_BLOCK]
    cmp ecx,[rbx+L_BLOCK]
    jne .Ltest_plain
    mov edi,[rax+S_FROM]
    cmp edi,[rbx+L_TO]
    jb .Lgather
.Ltest_plain:
    /* Preserve the full path for combining or zero-width characters,
     * controls and clipped rows. Only unambiguous printable ASCII here. */
    mov eax,[rbx+L_FROM]
    mov edx,[rbx+L_TO]
    cmp byte ptr [r12+rdx],0
    js .Lgather
    sub edx,eax
    cmp edx,[rsp+12]
    jg .Lgather
    lea rdi,[r12+rax]
    cmp edx,16
    jb .Lrow_tail
    mov eax,0x20202020
    movd xmm2,eax
    pshufd xmm2,xmm2,0
    mov eax,0x7f7f7f7f
    movd xmm3,eax
    pshufd xmm3,xmm3,0
.Lrow_group:
    movdqu xmm0,[rdi]
    movdqa xmm1,xmm2
    pcmpgtb xmm1,xmm0
    pcmpeqb xmm0,xmm3
    por xmm0,xmm1
    pmovmskb eax,xmm0
    test eax,eax
    jnz .Lgather
    add rdi,16
    sub edx,16
    cmp edx,16
    jae .Lrow_group
.Lrow_tail:
    test edx,edx
    jz .Lplain_row
    movzx eax,byte ptr [rdi]
    sub eax,32
    cmp eax,94
    ja .Lgather
    inc rdi
    dec edx
    jmp .Lrow_tail
.Lplain_row:
    mov edi,[rsp+8]
    mov esi,r13d
    mov edx,[rsp+12]
    mov ecx,[rbx+L_FROM]
    mov r9d,[rbx+L_TO]
    sub r9d,ecx
    add rcx,r12
    mov r8d,INK
    call draw_n@PLT
    jmp .Ltext_done

.Lgather:
    mov [rsp],r15                       /* table end */
    mov dword ptr [rsp+16],0            /* column relative to text x */
    mov ecx,[rbx+L_FROM]
.Lcluster_loop:
    cmp ecx,[rbx+L_TO]
    jae .Lspans
    mov edx,[rsp+16]
    cmp edx,GLYPHS
    jae .Lspans
    cmp edx,[rsp+12]
    jae .Lspans
    /* Printable ASCII with ASCII lookahead cannot join another scalar. */
    movzx eax,byte ptr [r12+rcx]
    sub eax,32
    cmp eax,94
    ja .Lcomplex
    cmp byte ptr [r12+rcx+1],0
    js .Lcomplex
    lea esi,[rcx+1]
    mov eax,1
    jmp .Lglyph
.Lcomplex:
    mov [rsp+20],ecx
    mov rdi,r12
    mov esi,ecx
    call next_cluster@PLT
    mov ecx,[rsp+20]
    cmp eax,ecx
    jbe .Lspans
    cmp eax,[rbx+L_TO]
    ja .Lspans
    mov [rsp+24],eax
    lea rdi,[r12+rcx]
    mov esi,eax
    sub esi,ecx
    call cells_n@PLT
    mov ecx,[rsp+20]
    mov esi,[rsp+24]
    test eax,eax
    jle .Lnext_glyph
.Lglyph:
    mov rdi,[rsp]
    mov [rdi+G_FROM],ecx
    mov [rdi+G_TO],esi
    mov edx,[rsp+16]
    mov [rdi+G_X],edx
    mov dword ptr [rdi+G_STYLE],INK
    add [rsp+16],eax
    add qword ptr [rsp],G_SIZE
.Lnext_glyph:
    mov ecx,esi
    jmp .Lcluster_loop

    /* Emphasis spans from the parser are in document order and do not
     * overlap. Find the first one ending after this line's start. */
.Lspans:
    call .Lspan_seek
    jmp .Lspan_loop
.Lspan_seek:
    mov rax,[rip+current_ch]
    mov rax,[rax+C_STYLES]
    mov r10,[rax+PA_DATA]
    mov r11d,[rax+PA_LEN]
    xor r8d,r8d
    mov r9d,r11d
.Lbisect:
    cmp r8d,r9d
    jae .Lspan_ret
    lea eax,[r8+r9]
    shr eax,1
    mov rdx,[r10+8*rax]
    mov ecx,[rdx+S_BLOCK]
    cmp ecx,[rbx+L_BLOCK]
    jb .Lbefore
    ja .Lafter
    mov ecx,[rdx+S_TO]
    cmp ecx,[rbx+L_FROM]
    ja .Lafter
.Lbefore:
    lea r8d,[rax+1]
    jmp .Lbisect
.Lafter:
    mov r9d,eax
    jmp .Lbisect
.Lspan_ret:
    ret
.Lspan_loop:
    cmp r8d,r11d
    jae .Lmarks_start
    mov rax,[r10+r8*8]
    mov ecx,[rax+S_BLOCK]
    cmp ecx,[rbx+L_BLOCK]
    jne .Lmarks_start
    mov edi,[rax+S_FROM]
    cmp edi,[rbx+L_TO]
    jae .Lmarks_start
    mov esi,[rax+S_TO]
    mov ecx,[rax+S_FLAGS]
    mov edx,ecx
    and edx,3
    shl edx,5                           /* bold, italic */
    test ecx,4
    jz .Lspan_style
    or edx,BOLD|ACCENT                  /* heading */
.Lspan_style:
    mov rcx,[rsp]
    call .Ltint                         /* preserves r8..r11 */
    inc r8d
    jmp .Lspan_loop

.Lmarks_start:
    mov dword ptr [rsp+16],0
.Lmark_loop:
    mov rax,[rip+marks]
    test rax,rax
    jz .Lactive
    mov ecx,[rsp+16]
    cmp ecx,[rax+PA_LEN]
    jae .Lactive
    inc dword ptr [rsp+16]
    mov rax,[rax+PA_DATA]
    mov rax,[rax+rcx*8]
    mov edx,[rax+M_POS+P_CH]
    cmp edx,[rip+pos+P_CH]
    jne .Lmark_loop
    mov edx,[rax+M_POS+P_BLOCK]
    cmp edx,[rbx+L_BLOCK]
    jne .Lmark_loop
    mov esi,[rax+M_END]
    test esi,esi
    jz .Lbookmark
    mov edi,[rax+M_POS+P_OFF]
    mov edx,SEL|BOLD
    mov rcx,[rsp]
    call .Ltint
    jmp .Lmark_loop
.Lbookmark:
    cmp dword ptr [rip+body_x],0
    jle .Lmark_loop
    mov [rsp+24],rax
    mov rdi,[rip+lines]
    lea rsi,[rax+M_POS]
    call line_at@PLT
    cmp eax,r14d
    jne .Lmark_loop
    mov rax,[rsp+24]
    mov rax,[rax+M_NOTE]
    lea rcx,[rip+.Lmarker]
    test rax,rax
    jz .Lmargin
    cmp byte ptr [rax],0
    je .Lmargin
    lea rcx,[rip+.Lpencil]
.Lmargin:
    mov edi,[rip+body_x]
    dec edi
    mov esi,r13d
    mov edx,1
    mov r8d,BOLD|ACCENT
    call draw@PLT
    jmp .Lmark_loop

.Lactive:
    /* Both a live drag and the active search result trump saved highlights. */
.macro active_range spot,last
    mov esi,[rip+\last]
    test esi,esi
    jz 1f
    mov eax,[rip+\spot+P_CH]
    cmp eax,[rip+pos+P_CH]
    jne 1f
    mov eax,[rip+\spot+P_BLOCK]
    cmp eax,[rbx+L_BLOCK]
    jne 1f
    mov edi,[rip+\spot+P_OFF]
    mov edx,SEL|UNDER
    mov rcx,[rsp]
    call .Ltint
1:
.endm
    active_range hit_pos,hit_end
    active_range selection,sel_end

    /* Paint each run once, in reading order. No glyph is split across SGRs. */
.Lrun:
    cmp r15,[rsp]
    jae .Ltext_done
    mov eax,[r15+G_X]
    mov edi,[rsp+8]
    add edi,eax
    mov esi,r13d
    mov edx,[rsp+12]
    sub edx,eax
    mov ecx,[r15+G_FROM]
    mov r8d,[r15+G_STYLE]
.Lextend_run:
    add r15,G_SIZE
    cmp r15,[rsp]
    jae .Lemit_run
    cmp r8d,[r15+G_STYLE]
    je .Lextend_run
.Lemit_run:
    mov r9d,[r15-G_SIZE+G_TO]
    sub r9d,ecx
    add rcx,r12
    call draw_n@PLT
    jmp .Lrun
.Ltext_done:
    done GLYPH_STACK

/* .Lfigure_row(Line*,block_utf8,y,line_index). Reserve a bounded tile ID
 * per visible logical row, independent of document size or figure index. */
.Lfigure_row:
    frame 16
    sub ecx,[rip+row]
    add ecx,ID_FIG
    mov [rsp],ecx
    mov ebx,[rdi+L_FIG]
    mov r12,rsi
    mov r13d,edx
    mov r14d,[rdi+L_HEIGHT]
    mov r15d,[rip+body_x]
    mov byte ptr [rip+.Lhas_picture],1
    cmp byte ptr [r12],0
    jne .Lalt_ready
    lea r12,[rip+.Lalt]
.Lalt_ready:
    cmp dword ptr [rip+native],0
    je .Lplain_image
    mov edi,ebx
    call current_image@PLT
    test rax,rax
    jz .Lbad_image
    mov rdi,rax
    mov esi,[rsp]
    mov edx,r15d
    mov ecx,r13d
    mov r8d,[rip+body_w]
    mov r9d,r14d
    call tile@PLT
    test eax,eax
    jnz .Limage_zone
.Lbad_image:
    mov edi,r15d
    mov esi,r13d
    mov edx,[rip+body_w]
    mov rcx,r12
    mov r8d,DIM|ITALIC
    call .Llabel
    mov rdi,r12
    mov esi,[rip+body_w]
    call fit_bytes@PLT
    cmp byte ptr [r12+rax],0
    jne .Limage_zone
    mov rdi,r12
    mov esi,eax
    call cells_n@PLT
    mov edx,[rip+body_w]
    sub edx,eax
    jle .Limage_zone
    lea edi,[r15+rax]
    mov esi,r13d
    lea rcx,[rip+.Lalt_suffix]
    jmp .Limage_caption
.Lplain_image:
    mov edi,r15d
    mov esi,r13d
    mov edx,3
    lea rcx,[rip+.Lalt_key]
    mov r8d,DIM|ITALIC
    call draw@PLT
    lea edi,[r15+3]
    mov esi,r13d
    mov edx,[rip+body_w]
    sub edx,3
    mov rcx,r12
.Limage_caption:
    mov r8d,DIM|ITALIC
    call .Llabel
.Limage_zone:
    mov edi,r15d
    mov esi,r13d
    mov edx,[rip+body_w]
    mov ecx,r14d
    mov r8d,Z_FIG
    mov r9d,ebx
    call .Lreader_zone
    done 16

.Lprose:
    frame
    mov rbx,[rip+lines]
    mov r12d,[rip+row]
    mov r13d,[rip+body_y]
    mov rdi,rbx
    mov esi,r12d
    mov edx,[rip+body_h]
    call visible_end@PLT
    mov r14d,eax
    mov rbx,[rbx+PA_DATA]
.Lline:
    cmp r12d,r14d
    jae .Lprose_done
    mov r15,[rbx+r12*8]
    cmp dword ptr [r15+L_FIG],-2
    je .Ladvance
    mov rax,[rip+current_ch]
    mov rax,[rax+C_BLOCKS]
    mov ecx,[r15+L_BLOCK]
    cmp ecx,[rax+PA_LEN]
    jae .Ladvance
    mov rax,[rax+PA_DATA]
    mov rdi,r15
    mov rsi,[rax+rcx*8]
    mov edx,r13d
    mov ecx,r12d
    cmp dword ptr [r15+L_FIG],0
    jge .Lfigure
    mov eax,[r15+L_TO]
    cmp eax,[r15+L_FROM]
    jbe .Ladvance
    call .Ltext_row
    jmp .Ladvance
.Lfigure:
    call .Lfigure_row
.Ladvance:
    add r13d,[r15+L_HEIGHT]
    inc r12d
    jmp .Lline
.Lprose_done:
    done

.globl reader_render
.type reader_render,@function
reader_render:
    mov byte ptr [rip+.Lhas_picture],0
    cmp dword ptr [rip+cols],24
    jl .Lsmall
    cmp dword ptr [rip+rows],8
    jl .Lsmall
    sub rsp,8
    cmp dword ptr [rip+topbar],0
    jle .Lbookmarks
    call .Lheader
.Lbookmarks:
    call .Lbookmark_count
    mov [rsp],edx
    cmp dword ptr [rip+rail],0
    jle .Lbody
    mov edi,eax
    call .Lrail
.Lbody:
    call .Lheading
    mov eax,[rip+zone_count]
    mov [rip+.Lfixed_zones],eax
    call .Lprose
    mov edi,[rsp]
    add rsp,8
    jmp .Lstatus
.Lsmall:
    xor edi,edi
    xor esi,esi
    mov edx,[rip+cols]
    lea rcx,[rip+.Lresize]
    mov r8d,BOLD
    jmp draw@PLT
.size reader_render,.-reader_render

.section .rodata
.Limage_key:  .asciz "i  Image"
.Lcontents:   .asciz "c  Contents"
.Lfind:       .asciz "/  Find"
.Lmark:       .asciz "b  Mark"
.Lfocus:      .asciz "f  Focus"
.Lsettings:   .asciz ",  Settings"
.Lnotes:      .asciz "H  Notes"
.Lnext:       .asciz "Space  Next →"
.Lunfocus:    .asciz "f  Leave focus"
.balign 4
.Lshortcuts:
    .long .Limage_key-.Lshortcuts,'i'
    .long .Lcontents-.Lshortcuts,'c'
    .long .Lfind-.Lshortcuts,'/'
    .long .Lmark-.Lshortcuts,'b'
    .long .Lmarks-.Lshortcuts,'m'
    .long .Lfocus-.Lshortcuts,'f'
    .long .Lsettings-.Lshortcuts,','
    .long .Lnotes-.Lshortcuts,'H'
.Lshortcuts_end:

.Lhint_marks:    .asciz "Enter  Go to location   ·   Del  Remove bookmark"
.Lhint_notes:    .asciz "Enter  Jump   ·   a  Edit note   ·   Del  Remove"
.Lhint_files:    .asciz "w  Watch / unwatch   ·   Ctrl+L  Path   ·   Enter  Open"
.Lhint_path:     .asciz "EPUB, UTF-8 text or directory   ·   Enter  Open"
.Lhint_note:     .asciz "Enter  Save   ·   Empty note keeps the highlight"
.Lhint_settings: .asciz "↑ ↓  Choose   ·   ← →  Change   ·   Esc  Done"
.Lhint_help:     .asciz "↑ ↓  Scroll   ·   Enter  Use shortcut"
.Lhint_commands: .asciz "Type to filter   ·   Enter  Run   ·   Esc  Return"
.Lhint_view:     .asciz "Enter  Open in image viewer   ·   Esc  Return"
.balign 4
.Lhints:
    .long .Lhint_marks-.Lhints           /* MARKS..CONTEXT; search is dynamic */
    .long .Lhint_notes-.Lhints
    .long 0,0
    .long .Lhint_files-.Lhints
    .long .Lhint_path-.Lhints
    .long .Lhint_note-.Lhints
    .long .Lhint_settings-.Lhints
    .long .Lhint_help-.Lhints
    .long .Lhint_commands-.Lhints
    .long .Lhint_commands-.Lhints

.text
/* Last row is globally reserved, including over dialogs and shelf views. */
.globl reader_footer
.type reader_footer,@function
reader_footer:
    frame
    mov ebx,[rip+cols]
    mov r12d,[rip+rows]
    cmp ebx,24
    jl .Lfooter_end
    cmp r12d,8
    jl .Lfooter_end
    dec r12d
    xor edi,edi
    mov esi,r12d
    mov edx,ebx
    mov ecx,1
    mov r8d,PANEL
    call fill@PLT
    mov r13d,1
    cmp ebx,45
    jb .Lpad_done
    mov r13d,3
.Lpad_done:
    sub ebx,r13d                         /* right edge excluding padding */
    lea rcx,[rip+message]
    mov r8d,KEY_INK
    cmp byte ptr [rcx],0
    jne .Lfooter_label
    mov edx,[rip+panel]
    cmp edx,READ
    je .Lread_shortcuts
    cmp edx,COVER
    je .Lview_hint
    cmp edx,PICTURE
    je .Lview_hint
    /* The shelf already has its own context-sensitive hints above us. */
    cmp edx,CONTEXT
    ja .Lfooter_end
    mov r8d,PANEL|DIM
    cmp edx,CONTENTS
    jne .Lother_hint
    mov rcx,[rip+book]
    mov rcx,[rcx+B_TITLE]
    jmp .Lfooter_label
.Lother_hint:
    lea rcx,[rip+search_info]
    cmp edx,FIND
    je .Lfooter_label
    cmp edx,ALLFIND
    je .Lfooter_label
    sub edx,MARKS
    lea rcx,[rip+.Lhints]
    movsxd rax,dword ptr [rcx+rdx*4]
    add rcx,rax
    jmp .Lfooter_label
.Lview_hint:
    mov edi,r13d
    mov esi,r12d
    mov edx,ebx
    sub edx,r13d
    cmp edx,27
    jle .Lview_zone
    mov edx,27
.Lview_zone:
    mov ecx,1
    mov r8d,Z_KEY
    mov r9d,K_ENTER
    call zone@PLT
    lea rcx,[rip+.Lhint_view]
    mov r8d,KEY_INK
.Lfooter_label:
    mov edi,r13d
    mov esi,r12d
    mov edx,ebx
    sub edx,r13d
    call .Llabel
    jmp .Lfooter_end
.Lread_shortcuts:
    lea rcx,[rip+search_caption]
    cmp byte ptr [rcx],0
    jne .Lfooter_label
    cmp dword ptr [rip+prefs+T_FOCUS],0
    je .Lbook_keys
    mov edi,r13d
    mov esi,r12d
    mov edx,ebx
    lea rcx,[rip+.Lunfocus]
    mov r8d,'f'
    call .Lbutton
    jmp .Lfooter_end
.Lbook_keys:
    lea r14,[rip+.Lshortcuts]
    xor r15d,r15d
    cmp byte ptr [rip+.Lhas_picture],0
    jne .Lkey_loop
    inc r15d
.Lkey_loop:
    mov edi,r13d
    mov esi,r12d
    mov edx,ebx
    movsxd rcx,dword ptr [r14+r15*8]
    add rcx,r14
    mov r8d,[r14+r15*8+4]
    call .Lbutton
    mov r13d,eax
    inc r15d
    cmp r15d,(.Lshortcuts_end-.Lshortcuts)/8
    jb .Lkey_loop
    lea edi,[rbx-13]
    cmp edi,r13d
    jl .Lfooter_end
    mov esi,r12d
    mov edx,ebx
    lea rcx,[rip+.Lnext]
    mov r8d,' '
    call .Lbutton
.Lfooter_end:
    done
.size reader_footer,.-reader_footer

.globl image_render
.type image_render,@function
image_render:
    cmp dword ptr [rip+cols],24
    jl .Lsmall
    cmp dword ptr [rip+rows],8
    jl .Lsmall
    frame
    mov ebx,[rip+cols]
    mov r12d,[rip+rows]
    mov r13d,1
    cmp ebx,46
    jb .Lview_pad
    mov r13d,3
.Lview_pad:
    mov r14d,ebx
    sub r14d,r13d
    sub r14d,r13d
    xor edi,edi
    xor esi,esi
    mov edx,ebx
    lea ecx,[r12-1]
    mov r8d,PANEL
    call fill@PLT
    xor edi,edi
    xor esi,esi
    mov edx,ebx
    mov ecx,KEY_INK
    call rule@PLT
    mov edi,r13d
    mov esi,1
    lea edx,[r14-6]
    lea rcx,[rip+.Lbook_cover]
    cmp dword ptr [rip+panel],PICTURE
    jne .Lview_heading
    lea rcx,[rip+.Lpicture]
.Lview_heading:
    mov r8d,PANEL|BOLD
    call draw@PLT
    lea edi,[rbx-5]
    sub edi,r13d
    mov esi,1
    mov edx,5
    lea rcx,[rip+.Lclose]
    mov r8d,KEY_INK
    call draw@PLT
    mov rdi,[rip+view_image]
    test rdi,rdi
    jz .Lview_missing
    mov esi,ID_VIEW
    mov edx,r13d
    mov ecx,3
    mov r8d,r14d
    lea r9d,[r12-6]
    call tile@PLT
    test eax,eax
    jnz .Lview_caption
.Lview_missing:
    mov edi,r13d
    mov esi,3
    mov edx,r14d
    lea rcx,[rip+.Lmissing]
    mov r8d,PANEL|DIM
    call draw@PLT
.Lview_caption:
    mov rcx,[rip+view_title]
    test rcx,rcx
    jz .Lview_end
    mov edi,r13d
    lea esi,[r12-3]
    mov edx,r14d
    mov r8d,PANEL|DIM
    call .Llabel
.Lview_end:
    done
.size image_render,.-image_render

/* No page controls above the first line change on an ordinary turn
 * within a text chapter and the same TOC entry. Retain their hit zones. */
.text
.globl next_paint_page
.hidden next_paint_page
next_paint_page:
    push rbx
    mov eax,[rip+.Lfixed_zones]
    mov [rip+zone_count],eax
    call fast_begin_delta
    call next_clear_page
    call .Lbookmark_count
    mov ebx,edx
    call .Lprose
    mov edi,ebx
    call .Lstatus
    call reader_footer
    pop rbx
    jmp present
