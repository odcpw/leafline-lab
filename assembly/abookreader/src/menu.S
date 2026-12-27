#include "abi.inc"

/* Dialog and command UI. The controller owns all options and all editing
 * state, including a suspended list while a menu is open. Only literal
 * strings go in a menu entry; choice_add takes copies. */
.macro item code, text, hint
    .pushsection .rodata.str1.1,"aMS",@progbits,1
.Ltext\@: .asciz "\text"
.Lhint\@: .asciz "\hint"
    .popsection
    lea rdi, [rip+.Ltext\@]
    lea rsi, [rip+.Lhint\@]
    mov edx, \code
    call choice_add@PLT
.endm

.globl menu_list
.type menu_list,@function
menu_list:
    push rbx
    push r12
    push r13
    mov ebx, edi
    cmp ebx, HELP
    je .Lcommon
    cmp ebx, COMMANDS
    je .Lprior
    cmp ebx, CONTEXT
    jne .Llisted
.Lprior:
    mov r12d, [rip+previous_panel]
    test r12d, r12d
    jnz .Llist_actions
    cmp ebx, CONTEXT
    jne .Lannotation
    call has_bookmark@PLT
    test eax, eax
    jz .Lnew_mark
    item 'b', "Remove bookmark", "b"
    jmp .Lannotation
.Lnew_mark:
    item 'b', "Bookmark here", "b"
.Lannotation:
    call has_annotation@PLT
    test eax, eax
    jz .Lnew_highlight
    item K_REMOVE, "Remove highlight and note", ""
    jmp .Lpassage
.Lnew_highlight:
    cmp ebx, CONTEXT
    jne .Lpalette
    item 'h', "Highlight", "h"
.Lpassage:
    cmp ebx, CONTEXT
    jne .Lpalette
    item 'a', "Add or edit note…", "a"
    item 'y', "Copy selection", "y"
    item 'd', "Look up on Wiktionary ↗", "d"
    item 'm', "Bookmarks", "m"
    item 'H', "Highlights and notes", "H"
    item 'c', "Contents", "c"
    item 'f', "Focus mode", "f"
    item '/', "Find in book", "/"
    item 'l', "Bookshelf", "l"
    call .Lreveal
    jmp .Lmore

    /* No shadow copy here: look at the selected item in the *saved*
     * choices, not the menu's own, possibly filtered, list. */
.Llist_actions:
    /* Some non-list views (e.g. a cover) may retain old choices. */
    cmp r12d, SETTINGS
    je .Lsuspended_list
    cmp r12d, FILES
    ja .Lmore
.Lsuspended_list:
    call prior_option@PLT
    mov r13, rax
    test rax, rax
    jz .Lbrowser
    item K_ENTER, "Open selection", "Enter"
.Lbrowser:
    cmp r12d, FILES
    jne .Lother_list
    item 'w', "Toggle watch on current folder", "w"
    test r13, r13
    jz .Lmore
    cmp dword ptr [r13+O_ID], 1
    jne .Lmore
    mov rdi, [r13+O_LABEL]
    lea rsi, [rip+.Lparent]
    call strcmp@PLT
    test eax, eax
    jz .Lmore
    item K_ROOT, "Toggle watch on selected folder", ""
    jmp .Lmore
.Lother_list:
    test r13, r13
    jz .Lmore
    cmp r12d, SETTINGS
    jne .Lmark_list
    cmp qword ptr [r13+O_PATH], 0
    je .Lmore
    item K_DEL, "Stop watching folder", "Del"
    jmp .Lmore
.Lmark_list:
    cmp r12d, MARKS
    je .Ldelete
    cmp r12d, NOTES
    jne .Lmore
.Ldelete:
    item K_DEL, "Remove selected entry", "Del"
.Lmore:
    cmp ebx, COMMANDS
    je .Lpalette
    item 's', "Search all books", "s"
    item 'o', "Open book…", "o"
    item 44, "Reading settings", ","
    jmp .Llisted

.Lpalette:
    item '?', "Keyboard shortcuts", "?"
.Lcommon:
    item 'l', "Bookshelf", "l"
    item 'o', "Open book", "o"
    item 'O', "Open by path", "Ctrl+L"
    item 'c', "Contents", "c"
    item 's', "Search across bookshelf", "s"
    item '/', "Find in book", "/  Ctrl+F"
    item 'b', "Add or remove bookmark", "b"
    item 'm', "Bookmarks", "m"
    item 'H', "Highlights and notes", "H"
    item 'h', "Highlight passage", "h"
    item 'y', "Copy passage", "y"
    item 'd', "Look up on Wiktionary ↗", "d"
    item 'a', "Write or edit note", "a"
    item 'v', "Inspect cover", "v"
    item 'i', "View illustration", "i"
    item 'f', "Focus mode", "f"
    item 44, "Reading settings", ","
    item 'T', "Next palette", "Ctrl+T"
    item '+', "Widen column", "+"
    item '-', "Narrow column", "−"
    item 32, "Next page", "Space  →  PgDn"
    item K_LEFT, "Previous page", "←  PgUp"
    item 'j', "Next line", "j  ↓"
    item 'k', "Previous line", "k  ↑"
    item ']', "Next section", "]"
    item '[', "Previous section", "["
    item 'g', "First page of section", "g  Home"
    item 'G', "Last page of section", "G  End"
    item 'n', "Next match", "n"
    item 'N', "Previous match", "N"
    item K_BS, "Back after jump", "Backspace"
    cmp ebx, HELP
    je .Ltips
    test r12d, r12d                /* reveal applies to the open book */
    jnz .Lquit_entry
    call .Lreveal
    jmp .Lquit_entry
.Ltips:
    /* Informational rows have no reader-level action. */
    item 0, "Collections / grid or list", "Tab / v · shelf"
    item 0, "Book details / rescan", "i / r · shelf"
    item 0, "Toggle a book in a bulk selection", "Space · shelf"
    item 0, "Range / toggle one book", "Shift/Ctrl click"
    item 0, "Toggle folder watch in the browser", "w · Open"
    item 0, "Unwatch, delete entry or hide book", "Del · lists"
    item 0, "Filter a list", "/ · lists"
    item 0, "Keyboard shortcuts", "?  F1"
    item 0, "Search commands", "Ctrl+K"
    item 0, "Actions for selection", "Shift+F10"
    item 0, "Actions on a word or book", "Right click"
    item 0, "Open in desktop viewer", "Enter · image"
    item 0, "Clear input", "Ctrl+U"
    item 0, "Close panel", "Esc"
    item 0, "Quit from any input", "Ctrl+Q"
.Lquit_entry:
    item 'q', "Quit reader", "q"
.Llisted:
    pop r13
    pop r12
    pop rbx
    ret
.size menu_list, .-menu_list

/* Don't offer to open the application's own sample/assets directory. */
.Lreveal:
    push rbx
    mov rbx, [rip+book]
    test rbx, rbx
    jz .Lno_reveal
    mov rbx, [rbx+B_PATH]
    test rbx, rbx
    jz .Lno_reveal
    cmp byte ptr [rbx], 0
    je .Lno_reveal
    call sample_path@PLT
    mov rsi, rax
    mov rdi, rbx
    call g_strcmp0@PLT
    test eax, eax
    jz .Lno_reveal
    item K_REVEAL, "Show in folder", ""
.Lno_reveal:
    pop rbx
    ret

.globl menu_accept
.type menu_accept,@function
menu_accept:
    test rdi, rdi
    jz .Lidle
    mov eax, [rdi+O_ID]
    test eax, eax
    jz .Lidle
    push rax                       /* restore_panel frees the menu option */
    call restore_panel@PLT
    pop rdi
    jmp read_key@PLT
.Lidle:
    ret
.size menu_accept, .-menu_accept

.section .rodata
.balign 4
.Ltitles:                           /* panel - 1, offsets for PIE */
    .long .Ltoc-.Ltitles, .Lmarks-.Ltitles, .Lnotes-.Ltitles
    .long .Lfind-.Ltitles, .Lall-.Ltitles, .Lfiles-.Ltitles
    .long .Lpath-.Ltitles, .Lnote-.Ltitles, .Lsettings-.Ltitles
    .long .Lhelp-.Ltitles, .Lcommands-.Ltitles, .Lcontext-.Ltitles
.Ltoc:        .asciz "Contents"
.Lmarks:      .asciz "Bookmarks"
.Lnotes:      .asciz "Highlights and notes"
.Lfind:       .asciz "Find in book"
.Lall:        .asciz "Search all books"
.Lfiles:      .asciz "Open a book"
.Lpath:       .asciz "Open path"
.Lnote:       .asciz "Edit note"
.Lsettings:   .asciz "Reading settings"
.Lhelp:       .asciz "Keyboard shortcuts"
.Lcommands:   .asciz "Commands"
.Lcontext:    .asciz "Actions"
.Lparent:     .asciz ".."
.Lclose:      .asciz "Esc ×"
.Lmarker:     .asciz "▌"
.Lcaret:      .asciz "▏"
.Lfind_box:   .asciz "Find  ›  "
.Lpath_box:   .asciz "Path  ›  "
.Lfilter_box: .asciz "Filter  ›  "
.Lquote:      .asciz "Selection"
.Lshortcuts:  .asciz "Right-click actions · Ctrl+K commands · Shift+F10 context menu"
.Lposition:   .asciz "%u/%u"
.Lentry:      .asciz "1 entry   ·   / filter"
.Lentries:    .asciz "%u entries   ·   / filter"
.Lno_match:   .asciz "No matches"
.Lno_marks:   .asciz "No entries yet · b to mark a line"
.Lno_notes:   .asciz "No annotations yet · h to highlight, a to write a note"
.Ltype:       .asciz "Type to search"
.Lbusy:       .asciz "Searching"
.Lsearching:  .asciz "Searching…"

/* Frame local to panel_render. All painter helpers share rbx (its address)
 * and r12d (panel); no geometry or string ownership persists across frames. */
.equ X,        0
.equ Y,        4
.equ W,        8
.equ H,       12
.equ LEFT,    16                    /* interior, within inset */
.equ WIDTH,   20
.equ TX,      24                    /* item text, after selection marker */
.equ ROOM,    28
.equ COUNT,   32
.equ ACTIVE,  36
.equ STEP,    40
.equ STOP,    44
.equ STYLE,   48
.equ SPLIT,   52
.equ HINT,    56                    /* borrowed string */
.equ FRAME,   64

.bss
.balign 4
.Loccupied: .zero 4
.text
.globl panel_render
.type panel_render,@function
panel_render:
    mov eax, [rip+panel]
    dec eax
    cmp eax, CONTEXT-1
    ja .Lreturn
    mov dword ptr [rip+page_len], 1
    mov edi, [rip+cols]
    mov esi, [rip+rows]
    cmp edi, 24
    jl .Lreturn
    cmp esi, 8
    jl .Lreturn
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, FRAME
    mov rbx, rsp
    lea r12d, [rax+1]
    mov rax, [rip+choices]
    xor ecx, ecx
    test rax, rax
    jz .Lcounted
    mov ecx, [rax+PA_LEN]
.Lcounted:
    mov [rbx+COUNT], ecx
    xor edx, edx
    mov eax, [rip+selected]
    cmp eax, ecx
    cmovae eax, edx
    mov [rbx+ACTIVE], eax

    /* H includes the reserved bottom margin; in a full-height dialog this
     * falls on the global footer, which we must not paint. */
    mov r13d, edi
    mov r14d, esi
    cmp edi, 88
    jl .Lsize_menu
    cmp esi, 22
    jl .Lsize_menu
    sub r13d, 8
    sub r14d, 4
    mov eax, 83
    cmp r13d, eax
    cmovg r13d, eax
    mov eax, 33
    cmp r14d, eax
    cmovg r14d, eax
.Lsize_menu:
    cmp r12d, PATHBOX
    jne .Lsize_commands
    mov r14d, 8
    jmp .Lsized
.Lsize_commands:
    cmp r12d, COMMANDS
    jne .Lsize_context
    mov eax, 56
    mov edx, 22
    jmp .Llimit_menu
.Lsize_context:
    cmp r12d, CONTEXT
    jne .Lsized
    mov eax, 47
    lea edx, [rcx+7]
    test ecx, ecx
    jnz .Llimit_menu
    inc edx
.Llimit_menu:
    cmp r13d, eax
    cmovg r13d, eax
    cmp r14d, edx
    cmova r14d, edx
.Lsized:
    sub edi, r13d
    shr edi, 1
    sub esi, r14d
    shr esi, 1
    mov [rbx+X], edi
    mov [rbx+Y], esi
    mov [rbx+W], r13d
    mov [rbx+H], r14d
    mov ecx, 1
    cmp r13d, 46
    jb .Linset
    mov ecx, 3
.Linset:
    lea eax, [rdi+rcx]
    mov [rbx+LEFT], eax
    mov edx, r13d
    sub edx, ecx
    sub edx, ecx
    mov [rbx+WIDTH], edx
    cmp ecx, 1
    jne .Ltext_x
    inc eax
    dec edx
.Ltext_x:
    mov [rbx+TX], eax
    mov [rbx+ROOM], edx
    mov dword ptr [rbx+STEP], 1
    lea eax, [r14-7]
    cmp r14d, 15
    jb .Lcapacity
    cmp r12d, SETTINGS
    je .Ltwo_rows
    cmp r12d, MARKS
    jb .Lcapacity
    cmp r12d, ALLFIND
    ja .Lcapacity
.Ltwo_rows:
    mov dword ptr [rbx+STEP], 2
    shr eax, 1
.Lcapacity:
    mov [rip+page_len], eax
    mov edx, r13d
    mov ecx, r14d
    cmp ecx, [rip+rows]
    jne .Lpaint
    dec ecx
.Lpaint:
    /* Interactive FIND has a fixed box. On a pure edit only replace
     * the header (scroll counter), input row and old occupied list rows.
     * Empty lists have a one-line message. Footer is painted separately. */
    cmp r12d, FIND
    jne .Lpaint_box
    mov eax,[rbx+COUNT]
    cmp eax,[rip+page_len]
    cmova eax,[rip+page_len]
    imul eax,[rbx+STEP]
    test eax,eax
    jnz .Lremember_height
    inc eax
.Lremember_height:
    mov r14d,[rip+.Loccupied]
    mov [rip+.Loccupied],eax
    cmp dword ptr [rip+fast_find_delta],0
    je .Lpaint_box
    inc esi
    mov ecx,1
    mov r8d,PANEL
    call fill@PLT
    mov edi,[rbx+X]
    mov esi,[rbx+Y]
    add esi,3
    mov edx,[rbx+W]
    mov ecx,1
    mov r8d,PANEL
    call fill@PLT
    mov edi,[rbx+X]
    mov esi,[rbx+Y]
    add esi,5
    mov edx,[rbx+W]
    mov ecx,r14d
    mov r8d,PANEL
    call fill@PLT
    call .Lheader
    call .Linfo
    jmp .Lbody_start
.Lpaint_box:
    mov r8d, PANEL
    call fill@PLT
    mov edi, [rbx+X]
    mov esi, [rbx+Y]
    mov edx, [rbx+W]
    mov ecx, PANEL+ACCENT
    call rule@PLT
    call .Lheader
    call .Linfo
    mov edi, [rbx+LEFT]
    mov esi, [rbx+Y]
    add esi, 4
    mov edx, [rbx+WIDTH]
    mov ecx, PANEL+RULE
    call rule@PLT
.Lbody_start:
    mov r14d, [rbx+Y]
    add r14d, 5                     /* first body row */
    cmp r12d, NOTE
    je .Ledit_note
    cmp r12d, PATHBOX
    jne .Lstart_list
    cmp dword ptr [rip+previous_panel], FILES
    jne .Ldone
    mov rdi, [rip+folder]
    test rdi, rdi
    jz .Ldone
    mov esi, [rbx+WIDTH]
    call .Ltail
    mov rcx, rax
    jmp .Lbody_message

    /* Keep the active item visible and centered, limiting the interval to
     * [0,count). Item arguments are absolute indices in the filtered list. */
.Lstart_list:
    mov edx, [rbx+COUNT]
    test edx, edx
    jz .Lempty
    xor r13d, r13d
    mov eax, [rip+page_len]
    cmp edx, eax
    jbe .Llast_item
    sub edx, eax
    mov ecx, eax
    shr ecx, 1
    mov r13d, [rbx+ACTIVE]
    sub r13d, ecx
    jnc .Lclamp
    xor r13d, r13d
.Lclamp:
    cmp r13d, edx
    cmova r13d, edx
    lea edx, [r13+rax]
.Llast_item:
    mov [rbx+STOP], edx
.Lrow:
    mov rax, [rip+choices]
    mov rax, [rax+PA_DATA]
    mov r15, [rax+r13*8]
    cmp r12d,FIND
    jne .Lrow_ready
    cmp qword ptr [r15+O_LABEL],0
    jne .Lrow_ready
    mov rdi,r15
    call fast_find_label@PLT
.Lrow_ready:
    mov dword ptr [rbx+STYLE], PANEL
    cmp r13d, [rbx+ACTIVE]
    jne .Lordinary
    mov dword ptr [rbx+STYLE], PANEL+SEL
    mov edi, [rbx+X]
    inc edi
    mov esi, r14d
    mov edx, [rbx+W]
    sub edx, 2
    mov ecx, [rbx+STEP]
    mov r8d, PANEL+SEL
    call fill@PLT
    mov edi, [rbx+X]
    inc edi
    mov esi, r14d
    mov edx, 1
    lea rcx, [rip+.Lmarker]
    mov r8d, PANEL+SEL+BOLD
    call draw@PLT
.Lordinary:
    mov rdi, [r15+O_HINT]
    mov [rbx+HINT], rdi
    test rdi, rdi
    jz .Llabel_only
    cmp byte ptr [rdi], 0
    je .Llabel_only
    cmp dword ptr [rbx+STEP], 2
    je .Lstacked
    cmp r12d, HELP
    je .Lkey_left
    /* Right align the hint and leave two cells between fields. Limit the
     * amount of text measured even for chapter titles supplied by a book. */
    mov esi, [rbx+ROOM]
    shr esi, 1
    call fit_bytes@PLT
    mov rdi, [rbx+HINT]
    mov esi, eax
    call cells_n@PLT
    mov [rbx+SPLIT], eax
    mov edx, [rbx+ROOM]
    sub edx, eax
    sub edx, 2
    call .Llabel
    mov edx, [rbx+SPLIT]
    test edx, edx
    jz .Lhit
    mov edi, [rbx+TX]
    add edi, [rbx+ROOM]
    sub edi, edx
    mov esi, r14d
    jmp .Lhint
.Lkey_left:
    mov edx, [rbx+ROOM]
    shr edx, 1
    mov eax, 16
    cmp edx, eax
    cmova edx, eax
    mov [rbx+SPLIT], edx
    mov edi, [rbx+TX]
    mov esi, r14d
    mov rcx, [rbx+HINT]
    mov r8d, [rbx+STYLE]
    cmp r8d, PANEL
    jne .Lshortcut
    add r8d, ACCENT
.Lshortcut:
    call draw@PLT
    mov eax, [rbx+SPLIT]
    inc eax
    mov edi, [rbx+TX]
    add edi, eax
    mov edx, [rbx+ROOM]
    sub edx, eax
    mov esi, r14d
    mov rcx, [r15+O_LABEL]
    mov r8d, [rbx+STYLE]
    call draw@PLT
    jmp .Lhit
.Lstacked:
    mov edx, [rbx+ROOM]
    call .Llabel
    mov edi, [rbx+TX]
    lea esi, [r14+1]
    mov edx, [rbx+ROOM]
.Lhint:
    mov rcx, [rbx+HINT]
    mov r8d, [rbx+STYLE]
    cmp r8d, PANEL
    jne .Lhint_draw
    add r8d, DIM
.Lhint_draw:
    call draw@PLT
    jmp .Lhit
.Llabel_only:
    mov edx, [rbx+ROOM]
    call .Llabel
.Lhit:
    mov edi, [rbx+X]
    inc edi
    mov esi, r14d
    mov edx, [rbx+W]
    sub edx, 2
    mov ecx, [rbx+STEP]
    mov r8d, Z_ITEM
    mov r9d, r13d
    call zone@PLT
    add r14d, [rbx+STEP]
    inc r13d
    cmp r13d, [rbx+STOP]
    jb .Lrow
    jmp .Ldone

.Lempty:
    cmp dword ptr [rip+filtering], 0
    jne .Lnone
    lea rcx, [rip+.Lno_marks]
    cmp r12d, MARKS
    je .Lbody_message
    lea rcx, [rip+.Lno_notes]
    cmp r12d, NOTES
    je .Lbody_message
    cmp r12d, FIND
    je .Lsearch_empty
    cmp r12d, ALLFIND
    jne .Lnone
.Lsearch_empty:
    lea rcx, [rip+.Ltype]
    cmp byte ptr [rip+edit], 0
    je .Lbody_message
    lea rdi, [rip+search_info]
    lea rsi, [rip+.Lbusy]
    mov edx, 9
    call strncmp@PLT
    lea rcx, [rip+.Lsearching]
    test eax, eax
    jz .Lbody_message
.Lnone:
    lea rcx, [rip+.Lno_match]
.Lbody_message:
    mov edi, [rbx+LEFT]
    mov esi, r14d
    mov edx, [rbx+WIDTH]
    mov r8d, PANEL+DIM
    call draw@PLT
    jmp .Ldone
.Ledit_note:
    call .Lnote_body
.Ldone:
    add rsp, FRAME
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
.Lreturn:
    ret
.size panel_render, .-panel_render

.Llabel:                             /* edx = available cells */
    mov edi, [rbx+TX]
    mov esi, r14d
    mov rcx, [r15+O_LABEL]
    mov r8d, [rbx+STYLE]
    jmp draw@PLT

/* Title, optional position (only when scrolling), and clickable close. */
.Lheader:
    push r13
    push r14
    push r15
    mov r13d, [rbx+LEFT]
    add r13d, [rbx+WIDTH]
    sub r13d, 5
    mov r14d, [rbx+Y]
    inc r14d
    lea rax, [rip+.Ltitles]
    movsxd r15, dword ptr [rax+r12*4-4]
    add r15, rax
    mov edi, [rbx+LEFT]
    mov esi, r14d
    mov edx, [rbx+WIDTH]
    sub edx, 6
    mov rcx, r15
    mov r8d, PANEL+BOLD
    call draw@PLT
    mov edi, r13d
    mov esi, r14d
    mov edx, 5
    lea rcx, [rip+.Lclose]
    mov r8d, PANEL+ACCENT
    call draw@PLT
    mov edi, r13d
    mov esi, r14d
    mov edx, 5
    mov ecx, 1
    mov r8d, Z_KEY
    mov r9d, K_ESC
    call zone@PLT
    mov edx, [rbx+COUNT]
    cmp edx, [rip+page_len]
    jbe .Lheader_done
    cmp dword ptr [rbx+WIDTH], 40
    jb .Lheader_done
    lea rdi, [rip+.Lposition]
    mov esi, [rbx+ACTIVE]
    inc esi
    xor eax, eax
    call g_strdup_printf@PLT
    mov r15, rax
    mov rdi, rax
    call strlen@PLT                /* digits and slash only */
    lea edx, [rax+29]              /* longest title + padding + close */
    cmp edx, [rbx+WIDTH]
    ja .Lposition_done
    sub r13d, eax
    lea edi, [r13-3]
    mov esi, r14d
    mov edx, eax
    mov rcx, r15
    mov r8d, PANEL+DIM
    call draw@PLT
.Lposition_done:
    mov rdi, r15
    call g_free@PLT
.Lheader_done:
    pop r15
    pop r14
    pop r13
    ret

/* The third line is either a prompt with the visible tail of the field,
 * or a caption for non-editing lists. Reader owns the bottom-row hints. */
.Linfo:
    push r13
    push r14
    push r15
    xor r13d, r13d                  /* optional owned text */
    mov r14d, [rbx+LEFT]
    mov r15d, [rbx+WIDTH]
    lea rcx, [rip+.Lquote]
    cmp r12d, NOTE
    je .Lcaption
    lea rcx, [rip+.Lpath_box]
    cmp r12d, PATHBOX
    je .Lprompt
    lea rcx, [rip+.Lfind_box]
    cmp r12d, FIND
    je .Lprompt
    cmp r12d, ALLFIND
    je .Lprompt
    lea rcx, [rip+.Lfilter_box]
    cmp r12d, COMMANDS
    jae .Lprompt
    cmp dword ptr [rip+filtering], 0
    jne .Lprompt
    lea rcx, [rip+.Lshortcuts]
    cmp r12d, HELP
    je .Lcaption
    cmp r12d, FILES
    jne .Linfo_count
    mov rdi, [rip+folder]
    test rdi, rdi
    jz .Linfo_done
    mov esi, r15d
    call .Ltail
    mov rcx, rax
    jmp .Lcaption
.Linfo_count:
    lea rcx, [rip+.Lentry]
    mov esi, [rbx+COUNT]
    cmp esi, 1
    je .Lcaption
    lea rdi, [rip+.Lentries]
    xor eax, eax
    call g_strdup_printf@PLT
    mov rcx, rax
    mov r13, rax
    jmp .Lcaption
.Lprompt:
    mov edx, 9                     /* Find/Path plus '  ›  ' */
    lea rax, [rip+.Lfilter_box]
    cmp rcx, rax
    jne .Lprefix
    add edx, 2
.Lprefix:
    mov edi, r14d
    mov esi, [rbx+Y]
    add esi, 3
    mov r8d, PANEL+ACCENT
    add r14d, edx
    sub r15d, edx
    call draw@PLT
    call .Lwith_caret
    mov r13, rax
    mov rdi, rax
    mov esi, r15d
    call .Ltail
    mov rcx, rax
.Lcaption:
    mov edi, r14d
    mov esi, [rbx+Y]
    add esi, 3
    mov edx, r15d
    mov r8d, PANEL+ACCENT
    call draw@PLT
    mov rdi, r13
    call g_free@PLT
.Linfo_done:
    pop r15
    pop r14
    pop r13
    ret

.Lwith_caret:
    lea rdi, [rip+edit]
    lea rsi, [rip+.Lcaret]
    xor edx, edx
    xor eax, eax
    jmp g_strconcat@PLT

/* Fit a suffix in cells, without introducing a partial grapheme at left. */
.Ltail:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12d, esi
    call strlen@PLT
    mov r13d, eax
.Lprev:
    test r13d, r13d
    jz .Ltail_done
    mov rdi, rbx
    mov esi, r13d
    call prev_cluster@PLT
    cmp eax, r13d
    jae .Ltail_done
    mov r14d, eax
    lea rdi, [rbx+rax]
    mov esi, r13d
    sub esi, eax
    call cells_n@PLT
    sub r12d, eax
    js .Ltail_done
    mov r13d, r14d
    jmp .Lprev
.Ltail_done:
    lea rax, [rbx+r13]
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* Note editor: show as much of the selection as fits above a blank line
 * and at least two lines of input. Save the ends of the last screenful of
 * wrapped input lines. rows <= 200, so a 256-pointer ring includes both
 * boundaries of every visible line. No allocation depends on book text. */
.Lnote_body:
    push r13
    push r14
    push r15
    sub rsp, 2064
    mov r13d, [rip+page_len]
    mov eax, 255
    cmp r13d, eax
    cmova r13d, eax
    cmp r13d, 4
    jb .Lnote_input
    mov r15, [rip+note_label]
    test r15, r15
    jz .Lnote_input
    cmp byte ptr [r15], 0
    je .Lnote_input
.Lquote_row:
    mov rdi, r15
    call .Lwrap_bytes
    test eax, eax
    jz .Lnote_input
    mov edi, [rbx+LEFT]
    mov esi, r14d
    mov edx, [rbx+WIDTH]
    mov rcx, r15
    mov r8d, PANEL+DIM
    mov r9d, eax
    add r15, rax
    call draw_n@PLT
    inc r14d
    dec r13d
    cmp r13d, 4
    jb .Lspacer
    cmp byte ptr [r15], 0
    jne .Lquote_row
.Lspacer:
    inc r14d
    dec r13d
.Lnote_input:
    call .Lwith_caret
    mov [rsp+2048], rax
    mov r15, rax
    mov [rsp], rax
    mov dword ptr [rsp+2056], 0
.Lwrap_note:
    mov rdi, r15
    call .Lwrap_bytes
    test eax, eax
    jz .Lwrapped
    add r15, rax
    inc dword ptr [rsp+2056]
    movzx eax, byte ptr [rsp+2056]
    mov [rsp+rax*8], r15
    cmp byte ptr [r15], 0
    jne .Lwrap_note
.Lwrapped:
    xor eax, eax
    mov r15d, [rsp+2056]
    sub r15d, r13d
    cmovb r15d, eax
.Lnote_row:
    cmp r15d, [rsp+2056]
    jae .Lnote_done
    movzx eax, r15b
    mov rcx, [rsp+rax*8]
    inc r15d
    movzx eax, r15b
    mov r9, [rsp+rax*8]
    sub r9, rcx
    mov edi, [rbx+LEFT]
    mov esi, r14d
    mov edx, [rbx+WIDTH]
    mov r8d, PANEL
    call draw_n@PLT
    inc r14d
    jmp .Lnote_row
.Lnote_done:
    mov rdi, [rsp+2048]
    call g_free@PLT
    add rsp, 2064
    pop r15
    pop r14
    pop r13
    ret

/* Prefer a break after a space. Hard wrap unbroken words using fit_bytes'
 * grapheme boundary. Preserve the original bytes, including repeated spaces. */
.Lwrap_bytes:
    push rdi
    mov esi, [rbx+WIDTH]
    call fit_bytes@PLT
    pop rdi
    test eax, eax
    jz .Lwrap_done
    cmp byte ptr [rdi+rax], 0
    je .Lwrap_done
    mov ecx, eax
.Lbreak:
    cmp byte ptr [rdi+rcx-1], 32
    je .Lspace
    dec ecx
    jnz .Lbreak
    ret
.Lspace:
    /* A space can itself carry combining marks. Keep them on its line. */
    lea esi, [rcx-1]
    jmp next_cluster@PLT
.Lwrap_done:
    ret
