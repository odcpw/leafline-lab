#include "abi.inc"

/* The UI thread owns the three views.  Books and their metadata belong to
 * the store.  A Volume* survives a scan/rename, while neither the file name
 * nor the current sort index does.  Only keep Volume* between frames. */
.equ COUNT, 0
.equ CURSOR, 4
.equ EDITING, 8
.equ QUERY, 12
.equ QUERY_CAP, 2049
.equ VIEW_SIZE, 2064

.macro save_regs
    push rbx
    push r12
    push r13
    push r14
    push r15
.endm
.macro restore_regs
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
.endm

.section .bss
.p2align 4
.Llist:         .zero VIEW_SIZE
.Ldetail:       .zero VIEW_SIZE
.Lmenu:         .zero VIEW_SIZE
.Lvisible:      .quad 0         /* GPtrArray of visible Volume* */
.Lchosen:       .quad 0         /* GHashTable set, keyed by Volume* */
.Ltargets:      .quad 0         /* immutable selection for menu/confirmation */
.Lanchor:       .quad 0
.Linspected:    .quad 0
.Llast_click:   .quad 0         /* monotonic microseconds */
.Llast_index:   .long 0
.Lcollection:   .long 0
.Lbase:         .long 0         /* underlying panel while menu is open */
.Lmenu_flags:   .long 0
.Lmenu_x:       .long 0
.Lmenu_y:       .long 0
.Lmenu_drawn:   .long 0         /* reject clicks left over from an earlier menu */
.Linset:        .long 0
.Lwidth:        .long 0
.Lgrid:         .long 0
.Lcolumns:      .long 0
.Lcell_w:       .long 0
.Lcell_h:       .long 0
.Lpage:         .long 0
.Lfirst:        .long 0
.Ldetail_pct:   .zero 16
.p2align 3
.Ldetail_rows:  .zero 4*16      /* {value,label}, rebuilt after every scan */

.section .rodata
.Lall:          .asciz "All books"
.Lcontinue:     .asciz "Continue"
.Lrecent:       .asciz "Recently added"
.Lunread:       .asciz "Unread"
.Lfinished:     .asciz "Finished"
.Lshelf:        .asciz "Bookshelf"
.Ldetails:      .asciz "Book details"
.Ltitle:        .asciz "Title"
.Lauthor:       .asciz "Author"
.Lprogress:     .asciz "Progress"
.Llocation:     .asciz "Location"
.Lunknown:      .asciz "Unknown"
.Lanonymous:    .asciz "Unknown author"
.Lpercent_fmt:  .asciz "%u%%"
.Lhint_fmt:     .asciz "%u%%  ·  %s"
.Lnone:         .asciz "No matches."
.Lempty:        .asciz ""
.Lremoved:      .asciz "Removed from shelf · files and notes kept"
.Ldone_read:    .asciz "Marked finished"
.Lreset:        .asciz "Marked unread"
.Lstale:        .asciz "Book no longer on shelf"
.p2align 2
.Lcollections:
    .long .Lall-.Lcollections, .Lcontinue-.Lcollections, .Lrecent-.Lcollections
    .long .Lunread-.Lcollections, .Lfinished-.Lcollections

.text
/* int shown_percent(Volume*) -- setting the override never destroys V_POS */
.Lpercent:
    mov eax, 100
    cmp DWORD PTR [rdi+V_FIN], 0
    jne 1f
    cmp DWORD PTR [rdi+V_PCT], eax
    cmovb eax, DWORD PTR [rdi+V_PCT]
1:  ret

.Lbyline:
    mov rax, [rdi+V_AUTHOR]
    cmp BYTE PTR [rax], 0
    jne 1f
    lea rax, [rip+.Lanonymous]
1:  ret

/* Allocated once per displayed list row, or when filtering by metadata. */
.Lhint:
    sub rsp, 8
    call .Lpercent
    mov esi, eax
    call .Lbyline
    mov rdx, rax
    lea rdi, [rip+.Lhint_fmt]
    xor eax, eax
    add rsp, 8
    jmp g_strdup_printf@PLT

/* Comparator for GLib's stable pointer-array sort (descending V_ADDED). */
.Lrecent_first:
    mov rax, [rdi]
    mov rdx, [rsi]
    mov rcx, [rax+V_ADDED]
    xor eax, eax
    cmp rcx, [rdx+V_ADDED]
    setb al
    seta dl
    movzx edx, dl
    sub eax, edx
    ret

.Lcurrent:
    mov eax, [rip+.Llist+CURSOR]
    cmp eax, [rip+.Llist+COUNT]
    jae 1f
    mov rdx, [rip+.Lvisible]
    mov rdx, [rdx+PA_DATA]
    mov rax, [rdx+rax*8]
    ret
1:  xor eax, eax
    ret

.Lclear_chosen:
    mov QWORD PTR [rip+.Lanchor], 0
    mov rdi, [rip+.Lchosen]
    jmp g_hash_table_remove_all@PLT

.globl shelf_open
.type shelf_open,@function
shelf_open:
    sub rsp, 8
    cmp QWORD PTR [rip+.Lvisible], 0
    je 2f
    call .Lclear_chosen
    jmp 1f
2:  call g_ptr_array_new@PLT
    mov [rip+.Lvisible], rax
    call g_ptr_array_new@PLT
    mov [rip+.Ltargets], rax
1:  mov rdi, [rip+.Lvisible]
    xor esi, esi
    call g_ptr_array_set_size@PLT
    mov rdi, [rip+.Ltargets]
    xor esi, esi
    call g_ptr_array_set_size@PLT
    mov QWORD PTR [rip+.Linspected], 0
    mov QWORD PTR [rip+.Lanchor], 0
    mov DWORD PTR [rip+.Lcollection], 0
    mov QWORD PTR [rip+.Llist], 0
    mov QWORD PTR [rip+.Llist+EDITING], 0
    mov DWORD PTR [rip+panel], SHELF
    add rsp, 8
    jmp shelf_refresh
.size shelf_open,.-shelf_open

.globl shelf_close
.type shelf_close,@function
shelf_close:
    sub rsp, 8
    mov rdi, [rip+.Lvisible]
    test rdi, rdi
    jz 1f
    call g_ptr_array_unref@PLT
    mov rdi, [rip+.Ltargets]
    call g_ptr_array_unref@PLT
    mov rdi, [rip+.Lchosen]
    call g_hash_table_unref@PLT
    mov QWORD PTR [rip+.Lvisible], 0
    mov QWORD PTR [rip+.Ltargets], 0
    mov QWORD PTR [rip+.Lchosen], 0
    mov QWORD PTR [rip+.Llist], 0
1:  add rsp, 8
    ret
.size shelf_close,.-shelf_close

/* Save the focused book and retain only selections still visible. Do not
 * change the set of targets behind a confirmation, even during a rescan. */
.globl shelf_refresh
.type shelf_refresh,@function
shelf_refresh:
    cmp QWORD PTR [rip+.Lvisible], 0
    je .Lrefresh_idle
    save_regs
    call .Lcurrent
    mov r15, rax
    mov QWORD PTR [rip+.Llast_click], 0
    mov rdi, [rip+.Lvisible]
    xor esi, esi
    call g_ptr_array_set_size@PLT
    xor edi, edi
    xor esi, esi
    call g_hash_table_new@PLT
    mov r14, rax
    mov r13, [rip+volumes]
    xor ebx, ebx
.Lrefresh_loop:
    cmp ebx, [r13+PA_LEN]
    jae .Lrefresh_sorted
    mov rax, [r13+PA_DATA]
    mov r12, [rax+rbx*8]
    inc ebx
    cmp DWORD PTR [r12+V_HIDE], 0
    jne .Lrefresh_loop
    mov rdi, r12
    call .Lpercent
    mov ecx, [rip+.Lcollection]
    cmp ecx, 1
    jne 1f
    dec eax
    cmp eax, 98
    ja .Lrefresh_loop
1:  cmp ecx, 3
    jne 2f
    test eax, eax
    jnz .Lrefresh_loop
2:  cmp ecx, 4
    jne 3f
    cmp eax, 100
    jne .Lrefresh_loop
3:  cmp BYTE PTR [rip+.Llist+QUERY], 0
    je .Linclude
    mov rdi, [r12+V_TITLE]
    lea rsi, [rip+.Llist+QUERY]
    call matches@PLT
    test eax, eax
    jnz .Linclude
    mov rdi, r12
    call .Lhint
    sub rsp, 16
    mov [rsp], rax
    mov rdi, rax
    lea rsi, [rip+.Llist+QUERY]
    call matches@PLT
    mov [rsp+8], eax
    mov rdi, [rsp]
    call g_free@PLT
    mov eax, [rsp+8]
    add rsp, 16
    test eax, eax
    jz .Lrefresh_loop
.Linclude:
    mov rdi, [rip+.Lvisible]
    mov rsi, r12
    call g_ptr_array_add@PLT
    mov rdi, [rip+.Lchosen]
    test rdi, rdi
    jz .Lrefresh_loop
    mov rsi, r12
    call g_hash_table_contains@PLT
    test eax, eax
    jz .Lrefresh_loop
    mov rdi, r14
    mov rsi, r12
    call g_hash_table_add@PLT
    jmp .Lrefresh_loop
.Lrefresh_sorted:
    mov rdi, [rip+.Lchosen]
    test rdi, rdi
    jz 1f
    call g_hash_table_unref@PLT
1:  mov [rip+.Lchosen], r14
    mov rbx, [rip+.Lvisible]
    cmp DWORD PTR [rip+.Lcollection], 2
    jne 2f
    mov rdi, rbx
    lea rsi, [rip+.Lrecent_first]
    call g_ptr_array_sort@PLT
2:  mov eax, [rbx+PA_LEN]
    mov [rip+.Llist+COUNT], eax
    mov DWORD PTR [rip+.Llist+CURSOR], 0
    test r15, r15
    jz 3f
    mov rdi, rbx
    mov rsi, r15
    lea rdx, [rip+.Llist+CURSOR]
    call g_ptr_array_find@PLT
3:  cmp QWORD PTR [rip+.Linspected], 0
    je 4f
    call .Ldetail_refresh
4:  restore_regs
.Lrefresh_idle:
    ret
.size shelf_refresh,.-shelf_refresh

/* Details and list have independent edits and cursors. */
.Ldetail_refresh:
    push rbx
    mov rbx, [rip+.Linspected]
    mov DWORD PTR [rip+.Ldetail+COUNT], 0
    cmp DWORD PTR [rbx+V_HIDE], 0
    jne 2f
    mov rdi, rbx
    call .Lpercent
    mov ecx, eax
    lea rdi, [rip+.Ldetail_pct]
    mov esi, 16
    lea rdx, [rip+.Lpercent_fmt]
    xor eax, eax
    call g_snprintf@PLT
    mov rdi, [rbx+V_TITLE]
    lea rsi, [rip+.Ltitle]
    call .Lfield
    mov rdi, [rbx+V_AUTHOR]
    cmp BYTE PTR [rdi], 0
    jne 1f
    lea rdi, [rip+.Lunknown]
1:  lea rsi, [rip+.Lauthor]
    call .Lfield
    lea rdi, [rip+.Ldetail_pct]
    lea rsi, [rip+.Lprogress]
    call .Lfield
    mov rdi, [rbx+V_PATH]
    lea rsi, [rip+.Llocation]
    call .Lfield
2:  mov ecx, [rip+.Ldetail+COUNT]
    cmp [rip+.Ldetail+CURSOR], ecx
    jb 3f
    mov DWORD PTR [rip+.Ldetail+CURSOR], 0
3:  pop rbx
    ret

.Lfield:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    cmp BYTE PTR [rip+.Ldetail+QUERY], 0
    je 1f
    lea rsi, [rip+.Ldetail+QUERY]
    call matches@PLT
    test eax, eax
    jnz 1f
    mov rdi, r12
    lea rsi, [rip+.Ldetail+QUERY]
    call matches@PLT
    test eax, eax
    jz 2f
1:  mov eax, [rip+.Ldetail+COUNT]
    inc DWORD PTR [rip+.Ldetail+COUNT]
    shl eax, 4
    lea rdx, [rip+.Ldetail_rows]
    mov [rdx+rax], rbx
    mov [rdx+rax+8], r12
2:  add rsp, 8
    pop r12
    pop rbx
    ret

/* Determine the underlying view and one shared grid/list geometry for both
 * painting and input. Rows center on the cursor, except at either edge. */
.Lunderlying:
    mov eax, [rip+panel]
    cmp eax, SHELFMENU
    cmovae eax, DWORD PTR [rip+.Lbase]
    cmp eax, DETAIL
    lea rax, [rip+.Llist]
    lea rcx, [rip+.Ldetail]
    cmove rax, rcx
    ret

.Llayout:
    sub rsp, 8
    call .Lunderlying
    add rsp, 8
    mov r10, rax
    mov DWORD PTR [rip+.Lgrid], 0
    mov DWORD PTR [rip+.Lcolumns], 1
    mov DWORD PTR [rip+.Lpage], 1
    mov DWORD PTR [rip+.Lfirst], 0
    mov DWORD PTR [rip+.Lwidth], 0
    mov ecx, [rip+cols]
    mov r8d, [rip+rows]
    cmp ecx, 24
    jl .Llayout_done
    cmp r8d, 8
    jl .Llayout_done
    sub r8d, 7
    mov edi, 1
    cmp ecx, 46
    jb 1f
    mov edi, 3
1:  mov [rip+.Linset], edi
    sub ecx, edi
    sub ecx, edi
    mov [rip+.Lwidth], ecx
    lea rax, [rip+.Ldetail]
    cmp r10, rax
    je .Llayout_list
    cmp DWORD PTR [rip+prefs+T_GRID], 0
    je .Llayout_list
    cmp DWORD PTR [rip+cols], 36
    jb .Llayout_list
    cmp r8d, 7
    jb .Llayout_list
    cmp DWORD PTR [r10+COUNT], 0
    je .Llayout_list
    mov DWORD PTR [rip+.Lgrid], 1
    mov eax, ecx
    xor edx, edx
    mov edi, 25
    div edi
    mov edi, 7
    cmp eax, edi
    cmova eax, edi
    mov esi, eax
    mov [rip+.Lcolumns], esi
    mov eax, ecx
    xor edx, edx
    div esi
    mov [rip+.Lcell_w], eax
    mov eax, r8d
    xor edx, edx
    mov edi, 11
    div edi
    mov edi, 1
    cmp eax, edi
    cmovb eax, edi
    mov edi, 5
    cmp eax, edi
    cmova eax, edi
    mov r9d, eax
    mov eax, r8d
    xor edx, edx
    div r9d
    mov edi, 16
    cmp eax, edi
    cmova eax, edi
    jmp .Llayout_page
.Llayout_list:
    mov esi, 1
    mov eax, 1
    mov r9d, r8d
    mov [rip+.Lcell_w], ecx
    cmp r8d, 8
    jb .Llayout_page
    shr r9d, 1
    inc eax
.Llayout_page:
    mov [rip+.Lcell_h], eax
    mov ecx, r9d
    imul ecx, esi
    mov [rip+.Lpage], ecx
    mov eax, [r10+COUNT]
    cmp eax, ecx
    jbe .Llayout_done
    dec eax
    xor edx, edx
    div esi
    lea edi, [rax+1]
    sub edi, r9d
    shr r9d, 1
    mov eax, [r10+CURSOR]
    xor edx, edx
    div esi
    sub eax, r9d
    jbe .Llayout_done
    cmp eax, edi
    cmova eax, edi
    imul eax, esi
    mov [rip+.Lfirst], eax
.Llayout_done:
    mov rax, r10
    ret

.section .rodata
.Lesc:          .asciz "Esc ×"
.Llist_btn:     .asciz "v List"
.Lgrid_btn:     .asciz "v Grid"
.Lsearch_btn:   .asciz "s Search all"
.Lopen_btn:     .asciz "o Open"
.Lprefs_btn:    .asciz ", Settings"
.Lfilter_fmt:   .asciz "Filter  ›  %s▏"
.Llist_fmt:     .asciz "%s · %u book%s%s   Tab collections   / filter   %s"
.Lsel_fmt:      .asciz " · %u selected"
.Ldetail_fmt:   .asciz "%u entries   ·   / filter"
.Lplural:       .asciz "s"
.Lgrid_hint:    .asciz "Enter Read   Right-click Actions   i Details   r Scan   Ctrl+K Commands"
.Lmid_hint:     .asciz "Enter Read   Right-click Actions   i Info   r Scan"
.Llist_hint:    .asciz "Enter Read   Right-click Actions   r Scan   o Open"
.Lsmall_hint:   .asciz "Enter Read   Ctrl+K Actions"
.Ldetail_hint:  .asciz "Enter Read   Esc Bookshelf"
.Ltick:         .asciz "✓"
.Lfocus:        .asciz "▌"
.Lspine:        .asciz "│"
.Lbar:
    .rept 500
    .ascii "━"
    .endr
    .byte 0

.text
/* int button(x, available_until, label, key). Returns x for next button. */
.Lbutton:
    save_regs
    mov ebx, edi
    mov r12d, esi
    mov r13, rdx
    mov r14d, ecx
    mov rdi, rdx
    call cells@PLT
    mov r15d, eax
    add eax, ebx
    cmp eax, r12d
    jg 1f
    mov edi, ebx
    mov esi, 1
    mov edx, r15d
    mov rcx, r13
    mov r8d, PANEL+ACCENT+BOLD
    call draw@PLT
    mov edi, ebx
    mov esi, 1
    mov edx, r15d
    mov ecx, 1
    mov r8d, Z_KEY
    mov r9d, r14d
    call zone@PLT
    lea ebx, [rbx+r15+3]
1:  mov eax, ebx
    restore_regs
    ret

/* Fit the end of a UTF-8 edit buffer (rather than hiding newly typed text).
 * Input: rdi string, esi cell budget. */
.Lsuffix:
    save_regs
    mov rbx, rdi
    mov r12d, esi
    call strlen@PLT
    mov r13d, eax
1:  test r13d, r13d
    jz 2f
    mov rdi, rbx
    mov esi, r13d
    call prev_cluster@PLT
    cmp eax, r13d
    jae 2f
    mov r14d, eax
    lea rdi, [rbx+r14]
    mov esi, r13d
    sub esi, r14d
    call cells_n@PLT
    sub r12d, eax
    js 2f
    mov r13d, r14d
    jmp 1b
2:  lea rax, [rbx+r13]
    restore_regs
    ret

.Lheader:
    save_regs
    mov r15, rdi
    xor edi, edi
    xor esi, esi
    mov edx, [rip+cols]
    mov ecx, PANEL+ACCENT
    call rule@PLT
    mov ebx, [rip+.Linset]
    mov r12d, [rip+.Lwidth]
    mov edi, ebx
    mov esi, 1
    lea edx, [r12-6]
    lea rcx, [rip+.Lshelf]
    lea rax, [rip+.Ldetail]
    cmp r15, rax
    lea rax, [rip+.Ldetails]
    cmove rcx, rax
    mov r8d, PANEL+BOLD
    call draw@PLT
    lea r13d, [rbx+r12-5]
    mov edi, r13d
    mov esi, [rip+cols]
    lea rdx, [rip+.Lesc]
    mov ecx, K_ESC
    call .Lbutton
    lea rax, [rip+.Ldetail]
    cmp r15, rax
    je .Lheader_info
    sub r13d, 2
    lea edi, [rbx+13]
    mov esi, r13d
    lea rdx, [rip+.Llist_btn]
    lea rax, [rip+.Lgrid_btn]
    cmp DWORD PTR [rip+prefs+T_GRID], 0
    cmove rdx, rax
    mov ecx, 'v'
    call .Lbutton
    mov edi, eax
    mov esi, r13d
    lea rdx, [rip+.Lsearch_btn]
    mov ecx, 's'
    call .Lbutton
    mov edi, eax
    mov esi, r13d
    lea rdx, [rip+.Lopen_btn]
    mov ecx, 'o'
    call .Lbutton
    mov edi, eax
    mov esi, r13d
    lea rdx, [rip+.Lprefs_btn]
    mov ecx, ','
    call .Lbutton
.Lheader_info:
    mov r14d, PANEL+DIM
    cmp DWORD PTR [r15+EDITING], 0
    je .Lheader_default
    mov r14d, PANEL+ACCENT+BOLD
    lea rdi, [r15+QUERY]
    lea esi, [r12-12]
    call .Lsuffix
    mov rsi, rax
    lea rdi, [rip+.Lfilter_fmt]
    xor eax, eax
    call g_strdup_printf@PLT
    jmp .Lheader_write
.Lheader_default:
    lea rax, [rip+.Ldetail]
    cmp r15, rax
    jne .Lheader_list
    mov esi, [r15+COUNT]
    lea rdi, [rip+.Ldetail_fmt]
    xor eax, eax
    call g_strdup_printf@PLT
    jmp .Lheader_write
.Lheader_list:
    mov rdi, [rip+.Lchosen]
    call g_hash_table_size@PLT
    sub rsp, 48
    mov BYTE PTR [rsp], 0
    test eax, eax
    jz 1f
    mov ecx, eax
    mov rdi, rsp
    mov esi, 48
    lea rdx, [rip+.Lsel_fmt]
    xor eax, eax
    call g_snprintf@PLT
1:  lea rsi, [rip+.Lcollections]
    mov eax, [rip+.Lcollection]
    movsxd rax, DWORD PTR [rsi+rax*4]
    add rsi, rax
    mov edx, [r15+COUNT]
    lea rcx, [rip+.Lplural]
    lea rax, [rip+.Lempty]
    cmp edx, 1
    cmove rcx, rax
    mov r8, rsp
    lea r9, [rip+scan_info]
    lea rdi, [rip+.Llist_fmt]
    xor eax, eax
    call g_strdup_printf@PLT
    add rsp, 48
.Lheader_write:
    mov r13, rax
    mov edi, ebx
    mov esi, 3
    mov edx, r12d
    mov rcx, rax
    mov r8d, r14d
    call draw@PLT
    mov rdi, r13
    call g_free@PLT
    mov edi, ebx
    mov esi, 4
    mov edx, r12d
    mov ecx, PANEL+RULE
    call rule@PLT
    lea rcx, [rip+.Ldetail_hint]
    lea rax, [rip+.Ldetail]
    cmp r15, rax
    je 2f
    lea rcx, [rip+.Lsmall_hint]
    cmp r12d, 48
    jb 2f
    lea rcx, [rip+.Llist_hint]
    cmp DWORD PTR [rip+.Lgrid], 0
    je 2f
    lea rcx, [rip+.Lmid_hint]
    cmp r12d, 71
    jb 2f
    lea rcx, [rip+.Lgrid_hint]
2:  mov edi, ebx
    mov esi, [rip+rows]
    sub esi, 2
    mov edx, r12d
    mov r8d, PANEL+ACCENT+BOLD
    call draw@PLT
    restore_regs
    ret

/* Text fallback: binding plus the first scalar of the first two words.
 * Do not copy a title into a fixed-size buffer or split a UTF-8 sequence. */
.Linitials:
    save_regs
    sub rsp, 32
    mov rbx, rdi
    mov r12d, esi
    shr edx, 1
    add r12d, edx                   /* middle column */
    dec edx
    mov r13d, ecx                   /* height */
    cmp edx, ecx
    cmova edx, ecx
    mov [rsp+16], edx               /* half-width */
    mov r14d, r8d                   /* top */
    mov r15d, r12d
    sub r15d, edx
    mov edi, r15d
    mov esi, r14d
    add edx, edx
    xor r8d, r8d
    call fill@PLT
    xor ecx, ecx
1:  mov [rsp+20], ecx
    mov edi, r15d
    lea esi, [r14+rcx]
    mov edx, 1
    lea rcx, [rip+.Lspine]
    mov r8d, ACCENT
    call draw@PLT
    mov ecx, [rsp+20]
    inc ecx
    cmp ecx, r13d
    jb 1b
    mov r15, rsp
    mov DWORD PTR [rsp+20], 0
    lea rax, [rbx+4096]
    mov [rsp+24], rax
.Linitial_loop:
    cmp rbx, [rsp+24]
    jae .Linitial_done
    cmp BYTE PTR [rbx], 0
    je .Linitial_done
    mov rdi, rbx
    mov rsi, -1
    call g_utf8_get_char_validated@PLT
    cmp eax, 0x10ffff
    ja .Linitial_done
    mov [rsp+12], eax
    mov edi, eax
    call g_unichar_isspace@PLT
    test eax, eax
    jz 2f
    mov DWORD PTR [rsp+20], 0
    jmp 3f
2:  cmp DWORD PTR [rsp+20], 0
    jne 3f
    mov DWORD PTR [rsp+20], 1
    mov edi, [rsp+12]
    mov rsi, r15
    call g_unichar_to_utf8@PLT
    mov eax, eax
    cmp r15, rsp
    lea r15, [r15+rax]
    jne .Linitial_done
3:  inc rbx
    mov al, [rbx]
    and al, 0xc0
    cmp al, 0x80
    je 3b
    jmp .Linitial_loop
.Linitial_done:
    mov BYTE PTR [r15], 0
    lea edi, [r12-1]
    shr r13d, 1
    lea esi, [r14+r13]
    mov edx, [rsp+16]
    mov rcx, rsp
    mov r8d, ACCENT+BOLD
    call draw@PLT
    add rsp, 32
    restore_regs
    ret

/* Draw the art and captions inside a grid tile. Arguments: volume, slot,
 * x, y, width (inside gutters), style. */
.Ltile:
    save_regs
    sub rsp, 32
    mov rbx, rdi
    mov r12d, edx
    mov r13d, ecx
    mov r14d, r8d
    mov r15d, r9d
    mov r9d, [rip+.Lcell_h]
    sub r9d, 4
    mov [rsp+16], r9d
    cmp DWORD PTR [rip+native], 0
    je .Lno_tile
    mov rdi, [rbx+V_THUMB]
    test rdi, rdi
    jz .Lno_tile
    cmp BYTE PTR [rdi], 0
    je .Lno_tile
    add esi, ID_GRID
    call tile_file@PLT
    test eax, eax
    jnz .Ltile_label
.Lno_tile:
    mov rdi, [rbx+V_TITLE]
    mov esi, r12d
    mov edx, r14d
    mov ecx, [rsp+16]
    mov r8d, r13d
    call .Linitials
.Ltile_label:
    add r13d, [rsp+16]
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    mov rcx, [rbx+V_TITLE]
    mov r8d, r15d
    or r8d, BOLD
    call draw@PLT
    mov rdi, rbx
    call .Lbyline
    mov rcx, rax
    mov edi, r12d
    lea esi, [r13+1]
    mov edx, r14d
    mov r8d, r15d
    or r8d, DIM
    call draw@PLT
    add r13d, 2
    mov rdi, rbx
    call .Lpercent
    mov ebx, eax
    lea rcx, [rip+.Lfinished]
    cmp eax, 100
    je 1f
    lea rcx, [rip+.Lunread]
    test eax, eax
    jz 1f
    mov ecx, eax
    mov rdi, rsp
    mov esi, 16
    lea rdx, [rip+.Lpercent_fmt]
    xor eax, eax
    call g_snprintf@PLT
    mov rcx, rsp
1:  mov edi, r12d
    mov esi, r13d
    mov edx, 8
    mov r8d, r15d
    or r8d, ACCENT+BOLD
    call draw@PLT
    add r12d, 9
    sub r14d, 10
    imul ebx, r14d
    mov eax, ebx
    xor edx, edx
    mov ecx, 100
    div ecx
    mov ebx, eax
    test eax, eax
    jz 2f
    mov edi, r12d
    mov esi, r13d
    mov edx, ebx
    lea rcx, [rip+.Lbar]
    mov r8d, r15d
    or r8d, ACCENT
    call draw@PLT
2:  sub r14d, ebx
    jz 3f
    lea edi, [r12+rbx]
    mov esi, r13d
    mov edx, r14d
    mov ecx, r15d
    or ecx, DIM
    call rule@PLT
3:  add rsp, 32
    restore_regs
    ret

/* Both shelf list rows and details use this layout. */
.Lline:
    save_regs
    mov rbx, rdi                    /* title */
    mov r12, rsi                    /* hint */
    mov r13d, edx                   /* y */
    mov r14d, ecx                   /* style */
    mov r15d, [rip+.Linset]
    mov eax, 2
    cmp r15d, eax
    cmovb r15d, eax
    sub rsp, 16
    mov eax, [rip+cols]
    sub eax, [rip+.Linset]
    sub eax, r15d
    mov [rsp], eax
    mov DWORD PTR [rsp+4], 0
    cmp DWORD PTR [rip+.Lcell_h], 2
    je 1f
    cmp eax, 48
    jae 2f
    test r8d, r8d
    jz 1f
2:  mov rdi, r12
    call cells@PLT
    add eax, 2
    mov ecx, [rsp]
    shr ecx, 1
    cmp eax, ecx
    cmova eax, ecx
    mov [rsp+4], eax
    sub [rsp], eax
1:  mov edi, r15d
    mov esi, r13d
    mov edx, [rsp]
    mov rcx, rbx
    mov r8d, r14d
    test r8d, SEL
    jz 3f
    or r8d, BOLD
3:  call draw@PLT
    mov edi, r15d
    lea esi, [r13+1]
    mov edx, [rsp]
    cmp DWORD PTR [rip+.Lcell_h], 2
    je 4f
    add edi, edx
    dec esi
    mov edx, [rsp+4]
    test edx, edx
    jz 5f
4:  mov rcx, r12
    mov r8d, r14d
    or r8d, DIM
    call draw@PLT
5:  add rsp, 16
    restore_regs
    ret

/* One item and its exact hit rectangle. Locals: x, y, w, checked, entry. */
.Litem:
    save_regs
    sub rsp, 32
    mov ebx, edi
    mov r15, rsi
    mov r12d, PANEL
    mov DWORD PTR [rsp+12], 0
    cmp edi, [rsi+CURSOR]
    jne 1f
    or r12d, SEL
1:  lea rax, [rip+.Ldetail]
    cmp r15, rax
    je 2f
    mov rax, [rip+.Lvisible]
    mov rax, [rax+PA_DATA]
    mov rsi, [rax+rbx*8]
    mov [rsp+16], rsi
    mov rdi, [rip+.Lchosen]
    call g_hash_table_contains@PLT
    test eax, eax
    jz 2f
    or r12d, SEL
    mov DWORD PTR [rsp+12], 1
2:  mov r13d, ebx
    sub r13d, [rip+.Lfirst]
    mov eax, r13d
    xor edx, edx
    div DWORD PTR [rip+.Lcolumns]
    imul eax, [rip+.Lcell_h]
    lea r14d, [rax+5]
    mov DWORD PTR [rsp], 1
    mov eax, [rip+cols]
    sub eax, 2
    cmp DWORD PTR [rip+.Lgrid], 0
    je 3f
    mov eax, [rip+.Lcell_w]
    imul edx, eax
    add edx, [rip+.Linset]
    mov [rsp], edx
    dec eax
3:  mov [rsp+8], eax
    mov edi, [rsp]
    mov esi, r14d
    mov edx, eax
    mov ecx, [rip+.Lcell_h]
    mov r8d, Z_ITEM
    mov r9d, ebx
    call zone@PLT
    test r12d, SEL
    jz 4f
    mov edi, [rsp]
    mov esi, r14d
    mov edx, [rsp+8]
    mov ecx, [rip+.Lcell_h]
    mov r8d, r12d
    call fill@PLT
    mov edi, [rsp]
    mov esi, r14d
    mov edx, 1
    lea rcx, [rip+.Lfocus]
    lea rax, [rip+.Ltick]
    cmp DWORD PTR [rsp+12], 0
    cmovne rcx, rax
    mov r8d, PANEL+SEL+ACCENT+BOLD
    call draw@PLT
4:  lea rax, [rip+.Ldetail]
    cmp r15, rax
    je .Litem_detail
    mov rdi, [rsp+16]
    cmp DWORD PTR [rip+.Lgrid], 0
    je .Litem_list
    mov esi, r13d
    mov edx, [rsp]
    inc edx
    mov ecx, r14d
    mov r8d, [rsp+8]
    sub r8d, 2
    mov r9d, r12d
    call .Ltile
    jmp .Litem_end
.Litem_list:
    call .Lhint
    mov rbx, rax
    mov rdi, [rsp+16]
    mov rdi, [rdi+V_TITLE]
    mov rsi, rbx
    mov edx, r14d
    mov ecx, r12d
    xor r8d, r8d
    call .Lline
    mov rdi, rbx
    call g_free@PLT
    jmp .Litem_end
.Litem_detail:
    lea rax, [rip+.Ldetail_rows]
    shl ebx, 4
    mov rdi, [rax+rbx]
    mov rsi, [rax+rbx+8]
    mov edx, r14d
    mov ecx, r12d
    mov r8d, 1
    call .Lline
.Litem_end:
    add rsp, 32
    restore_regs
    ret

.globl shelf_render
.type shelf_render,@function
shelf_render:
    save_regs
    call .Llayout
    mov r12, rax
    cmp DWORD PTR [rip+.Lwidth], 0
    je .Lrender_end
    xor edi, edi
    xor esi, esi
    mov edx, [rip+cols]
    mov ecx, [rip+rows]
    dec ecx
    mov r8d, PANEL
    call fill@PLT
    mov rdi, r12
    call .Lheader
    mov ebx, [rip+.Lfirst]
    mov r13d, [rip+.Lpage]
    add r13d, ebx
    cmp DWORD PTR [r12+COUNT], 0
    jne .Lrender_items
    mov edi, [rip+.Linset]
    mov esi, 5
    mov edx, [rip+.Lwidth]
    lea rcx, [rip+.Lnone]
    mov r8d, PANEL+DIM
    call draw@PLT
.Lrender_items:
    cmp ebx, [r12+COUNT]
    jae .Lrender_menu
    cmp ebx, r13d
    jae .Lrender_menu
    mov edi, ebx
    mov rsi, r12
    call .Litem
    inc ebx
    jmp .Lrender_items
.Lrender_menu:
    cmp DWORD PTR [rip+panel], SHELFMENU
    jb .Lrender_end
    call .Lmenu_render
.Lrender_end:
    restore_regs
    ret
.size shelf_render,.-shelf_render

/* A bounded, read-only action table with relative string offsets.  Each row
 * belongs to one or more availability groups. Search tokens must all match
 * somewhere in its label or shortcut, so e.g. "folder show" is valid. */
.equ GROUP_ONE,      1
.equ GROUP_REAL,     2
.equ GROUP_FINISH,   4
.equ GROUP_RESET,    8
.equ GROUP_GRID,    16
.equ GROUP_LIST,    32
.equ GROUP_READER,  64
.equ GROUP_COMMON, 128
.equ GROUP_DETAIL, 256
.equ GROUP_REMOVE, 512
.equ GROUP_UNREAD,1024
.equ ACTION_OPEN,    256
.equ ACTION_INSPECT, 257
.equ ACTION_REVEAL,  258
.equ ACTION_FINISH,  259
.equ ACTION_ASK_HIDE,260
.equ ACTION_ASK_RESET,261
.equ ACTION_CANCEL,  262
.equ ACTION_HIDE,    263
.equ ACTION_UNREAD,  264
.equ ACTION_GROUP,   270
.equ ACTION_READ,    512

.section .rodata
.Lmenu_title:   .asciz "Leafline commands"
.Lmenu_edit:    .asciz "⌕  %s▏"
.Lmenu_help:    .asciz "/ Filter   ↵ Select"
.Lmenu_search:  .asciz "↵ Select   Esc Close"
.Lmenu_none:    .asciz "No matching actions"
.Lmenu_count:   .asciz "%u/%u"
.Lmany:         .asciz "%u books"
.Lquestion:     .asciz "Remove %u from shelf?"
.Lquestion2:    .asciz "Reset progress for %u?"
.Lseparators:   .asciz " \t\r\n"
.Lmenu_esc:     .asciz "Esc"
.macro action flags, code, label, hint
    .long \flags, \code, .Lm_label\@-.Lcommands, .Lm_hint\@-.Lcommands
    .pushsection .rodata.shelf,"a",@progbits
.Lm_label\@: .asciz "\label"
.Lm_hint\@:  .asciz "\hint"
    .popsection
.endm
.p2align 3
.Lcommands:
    action GROUP_ONE, ACTION_OPEN, "Continue reading", "Enter"
    action GROUP_ONE, ACTION_INSPECT, "Book details", "i"
    action GROUP_REAL, ACTION_REVEAL, "Show in folder", ""
    action GROUP_FINISH, ACTION_FINISH, "Mark as finished", ""
    action GROUP_RESET, ACTION_ASK_RESET, "Mark as unread…", ""
    action GROUP_FINISH+GROUP_RESET, ACTION_ASK_HIDE, "Remove from shelf…", "Del"
    action GROUP_GRID, 'v', "List view", "v"
    action GROUP_LIST, 'v', "Cover grid", "v"
    action GROUP_GRID+GROUP_LIST, ACTION_GROUP, "All books", ""
    action GROUP_GRID+GROUP_LIST, ACTION_GROUP+1, "Continue", ""
    action GROUP_GRID+GROUP_LIST, ACTION_GROUP+2, "Recently added", ""
    action GROUP_GRID+GROUP_LIST, ACTION_GROUP+3, "Unread", ""
    action GROUP_GRID+GROUP_LIST, ACTION_GROUP+4, "Finished", ""
    action GROUP_GRID+GROUP_LIST, 'r', "Scan folders", "r"
    action GROUP_DETAIL, ACTION_OPEN, "Open selection", "Enter"
    action GROUP_READER, ACTION_READ+'m', "Bookmarks", "m"
    action GROUP_READER, ACTION_READ+'H', "Highlights and notes", "H"
    action GROUP_READER, ACTION_READ+'c', "Contents", "c"
    action GROUP_READER, ACTION_READ+'f', "Focus mode", "f"
    action GROUP_READER, ACTION_READ+'/', "Find in book", "/"
    action GROUP_READER, ACTION_READ+'l', "Bookshelf", "l"
    action GROUP_COMMON, 's', "Search all books", "s"
    action GROUP_COMMON, 'o', "Open book…", "o"
    action GROUP_COMMON, 44, "Reading settings", ","
    action GROUP_READER, '?', "Keyboard shortcuts", "?"
    action GROUP_REMOVE+GROUP_UNREAD, ACTION_CANCEL, "Cancel", "Esc"
    action GROUP_REMOVE, ACTION_HIDE, "Remove · keep files and notes", ""
    action GROUP_UNREAD, ACTION_UNREAD, "Mark unread · keep notes", ""
.Lcommands_end:
.section .bss
.p2align 3
.Loptions: .zero (.Lcommands_end-.Lcommands)/2
.text

/* Snapshot selected Volume*s in their current visual order. */
.Lsnapshot:
    save_regs
    mov r12, [rip+.Ltargets]
    mov rdi, r12
    xor esi, esi
    call g_ptr_array_set_size@PLT
    cmp DWORD PTR [rip+panel], DETAIL
    jne 1f
    cmp DWORD PTR [rip+.Ldetail+COUNT], 0
    je .Lsnapshot_done
    mov rsi, [rip+.Linspected]
    jmp .Lsnapshot_one
1:  mov rdi, [rip+.Lchosen]
    call g_hash_table_size@PLT
    test eax, eax
    jnz .Lsnapshot_multi
    call .Lcurrent
    mov rsi, rax
.Lsnapshot_one:
    test rsi, rsi
    jz .Lsnapshot_done
    mov rdi, r12
    call g_ptr_array_add@PLT
    jmp .Lsnapshot_done
.Lsnapshot_multi:
    mov r13, [rip+.Lvisible]
    mov r14, [r13+PA_DATA]
    xor ebx, ebx
1:  cmp ebx, [r13+PA_LEN]
    jae .Lsnapshot_done
    mov r15, [r14+rbx*8]
    inc ebx
    mov rdi, [rip+.Lchosen]
    mov rsi, r15
    call g_hash_table_contains@PLT
    test eax, eax
    jz 1b
    mov rdi, r12
    mov rsi, r15
    call g_ptr_array_add@PLT
    jmp 1b
.Lsnapshot_done:
    mov eax, [r12+PA_LEN]
    restore_regs
    ret

.Ltarget:
    mov rax, [rip+.Ltargets]
    cmp DWORD PTR [rax+PA_LEN], 0
    je 1f
    mov rax, [rax+PA_DATA]
    mov rax, [rax]
    ret
1:  xor eax, eax
    ret

/* edi: searchable command palette, esi: on a book, edx: use mouse anchor. */
.Lactions:
    save_regs
    mov ebx, GROUP_COMMON
    mov [rip+.Lmenu+EDITING], edi
    test edi, edi
    jz 1f
    or ebx, GROUP_READER
1:  mov eax, -1
    mov ecx, -1
    test edx, edx
    cmovne eax, DWORD PTR [rip+mouse_x]
    cmovne ecx, DWORD PTR [rip+mouse_y]
    mov [rip+.Lmenu_x], eax
    mov [rip+.Lmenu_y], ecx
    test esi, esi
    jz 2f
    call .Lsnapshot
    jmp 3f
2:  mov rdi, [rip+.Ltargets]
    xor esi, esi
    call g_ptr_array_set_size@PLT
3:  mov r12, [rip+.Ltargets]
    mov r13d, [r12+PA_LEN]
    cmp DWORD PTR [rip+panel], DETAIL
    jne .Lbook_actions
    test r13d, r13d
    jz .Lactions_open
    or ebx, GROUP_DETAIL
    jmp .Lactions_open
.Lbook_actions:
    mov eax, GROUP_GRID
    cmp DWORD PTR [rip+prefs+T_GRID], 0
    jne 1f
    mov eax, GROUP_LIST
1:  or ebx, eax
    test r13d, r13d
    jz .Lactions_open
    cmp r13d, 1
    jne 2f
    or ebx, GROUP_ONE
    call sample_path@PLT
    mov rsi, rax
    mov rax, [r12+PA_DATA]
    mov rax, [rax]
    mov rdi, [rax+V_PATH]
    call strcmp@PLT
    test eax, eax
    jz 2f
    or ebx, GROUP_REAL
2:  mov r14, [r12+PA_DATA]
3:  dec r13d
    mov rdi, [r14+r13*8]
    call .Lpercent
    cmp eax, 100
    jb 4f
    test r13d, r13d
    jnz 3b
    or ebx, GROUP_RESET
    jmp .Lactions_open
4:  or ebx, GROUP_FINISH
.Lactions_open:
    mov [rip+.Lmenu_flags], ebx
    mov eax, [rip+panel]
    mov [rip+.Lbase], eax
    mov DWORD PTR [rip+panel], SHELFMENU
    mov BYTE PTR [rip+.Lmenu+QUERY], 0
    restore_regs
    jmp .Lmenu_filter

.Lconfirm:
    mov [rip+.Lmenu_flags], edi
    mov DWORD PTR [rip+.Lmenu_x], -1
    mov DWORD PTR [rip+.Lmenu_y], -1
    mov eax, [rip+panel]
    mov [rip+.Lbase], eax
    mov DWORD PTR [rip+panel], CONFIRM
    mov QWORD PTR [rip+.Lmenu+EDITING], 0
.Lmenu_filter:
    save_regs
    mov DWORD PTR [rip+.Lmenu_drawn], 0
    mov QWORD PTR [rip+.Lmenu], 0
    lea rdi, [rip+.Lmenu+QUERY]
    lea rsi, [rip+.Lseparators]
    mov edx, -1
    call g_strsplit_set@PLT
    mov r15, rax
    lea r12, [rip+.Lcommands]
    mov rbx, r12
.Lcommand_next:
    mov eax, [rip+.Lmenu_flags]
    test eax, [rbx]
    jz .Lcommand_skip
    mov r13, r15
.Lword_next:
    mov r14, [r13]
    test r14, r14
    jz .Lcommand_add
    add r13, 8
    cmp BYTE PTR [r14], 0
    je .Lword_next
    movsxd rdi, DWORD PTR [rbx+8]
    add rdi, r12
    mov rsi, r14
    call matches@PLT
    test eax, eax
    jnz .Lword_next
    movsxd rdi, DWORD PTR [rbx+12]
    add rdi, r12
    mov rsi, r14
    call matches@PLT
    test eax, eax
    jnz .Lword_next
    jmp .Lcommand_skip
.Lcommand_add:
    mov ecx, [rip+.Lmenu+COUNT]
    lea rax, [rip+.Loptions]
    mov [rax+rcx*8], rbx
    inc DWORD PTR [rip+.Lmenu+COUNT]
.Lcommand_skip:
    add rbx, 16
    lea rax, [rip+.Lcommands_end]
    cmp rbx, rax
    jb .Lcommand_next
    mov rdi, r15
    restore_regs
    jmp g_strfreev@PLT

/* Menu uses only rows above the universal footer. */
.Lmenu_page:
    mov eax, [rip+rows]
    sub eax, 3
    mov edx, 1
    cmp eax, edx
    cmovl eax, edx
    mov edx, 15
    cmp eax, edx
    cmovg eax, edx
    ret

/* Return a borrowed heading, formatting into the caller's buffer if needed. */
.Lheading:
    mov rax, [rip+.Ltargets]
    mov ecx, [rax+PA_LEN]
    lea rdx, [rip+.Lquestion]
    test DWORD PTR [rip+.Lmenu_flags], GROUP_REMOVE
    jnz 2f
    lea rdx, [rip+.Lquestion2]
    test DWORD PTR [rip+.Lmenu_flags], GROUP_UNREAD
    jnz 2f
    test DWORD PTR [rip+.Lmenu_flags], GROUP_READER
    jz 1f
    lea rax, [rip+.Lmenu_title]
    ret
1:  cmp ecx, 1
    je 3f
    jb 4f
    lea rdx, [rip+.Lmany]
2:  push rbx
    mov rbx, rdi
    mov esi, 80
    xor eax, eax
    call g_snprintf@PLT
    mov rax, rbx
    pop rbx
    ret
3:  mov rax, [rax+PA_DATA]
    mov rax, [rax]
    mov rax, [rax+V_TITLE]
    ret
4:  lea rax, [rip+.Lshelf]
    lea rdx, [rip+.Ldetails]
    cmp DWORD PTR [rip+.Lbase], DETAIL
    cmove rax, rdx
    ret

/* One menu line, a left label and a short right-aligned hint. */
.Lmenu_line:
    save_regs
    sub rsp, 16
    mov ebx, edi
    mov r12d, esi
    mov r13d, edx
    mov r14, rcx
    mov r15d, r8d
    mov [rsp], r9
    mov rdi, r9
    call cells@PLT
    lea edx, [rax+9]
    cmp edx, r13d
    jae 1f
    test eax, eax
    jz 1f
    sub r13d, eax
    lea edi, [rbx+r13-1]
    mov esi, r12d
    mov edx, eax
    mov rcx, [rsp]
    mov r8d, r15d
    call draw@PLT
    dec r13d
1:  inc ebx
    sub r13d, 2
    test r15d, SEL
    jz 2f
    mov edi, ebx
    mov esi, r12d
    mov edx, 1
    lea rcx, [rip+.Lfocus]
    mov r8d, r15d
    call draw@PLT
    add ebx, 2
    sub r13d, 2
2:  mov edi, ebx
    mov esi, r12d
    mov edx, r13d
    mov rcx, r14
    mov r8d, r15d
    add rsp, 16
    restore_regs
    jmp draw@PLT

.Lmenu_render:
    save_regs
    sub rsp, 112
    mov rdi, rsp
    call .Lheading
    mov [rsp+80], rax
    mov rdi, rax
    call cells@PLT
    add eax, 8
    mov r14d, 40
    cmp DWORD PTR [rip+.Lmenu+EDITING], 0
    je 1f
    mov r14d, 48
1:  cmp eax, r14d
    cmova r14d, eax
    mov eax, 70
    cmp r14d, eax
    cmova r14d, eax
    mov eax, [rip+cols]
    lea ecx, [r14+12]
    cmp eax, ecx
    cmovb r14d, eax
    cmp eax, 68
    cmovbe r14d, eax
    sub eax, r14d
    mov r12d, [rip+.Lmenu_x]
    mov ecx, eax
    shr ecx, 1
    test r12d, r12d
    cmovs r12d, ecx
    cmp r12d, eax
    cmova r12d, eax
    call .Lmenu_page
    mov r15d, [rip+.Lmenu+COUNT]
    cmp r15d, eax
    cmova r15d, eax
    test r15d, r15d
    jnz 2f
    inc r15d
2:  mov eax, [rip+rows]
    sub eax, 3
    sub eax, r15d
    mov r13d, [rip+.Lmenu_y]
    mov ecx, eax
    shr ecx, 1
    test r13d, r13d
    cmovs r13d, ecx
    cmp r13d, eax
    cmova r13d, eax
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    lea ecx, [r15+2]
    mov r8d, PANEL
    call fill@PLT
    mov rcx, [rsp+80]
    lea r9, [rip+.Lmenu_esc]
    cmp DWORD PTR [rip+.Lmenu+EDITING], 0
    je 3f
    lea rdi, [rip+.Lmenu+QUERY]
    lea esi, [r14-6]
    call .Lsuffix
    mov rsi, rax
    lea rdi, [rip+.Lmenu_edit]
    xor eax, eax
    call g_strdup_printf@PLT
    mov [rsp+88], rax
    mov rcx, rax
    mov r9, [rsp+80]
3:  mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    mov r8d, PANEL+ACCENT+BOLD
    call .Lmenu_line
    cmp DWORD PTR [rip+.Lmenu+EDITING], 0
    je 4f
    mov rdi, [rsp+88]
    call g_free@PLT
4:  inc r13d
    mov ebx, [rip+.Lmenu+CURSOR]
    inc ebx
    sub ebx, r15d
    jns .Lmenu_next
    xor ebx, ebx
.Lmenu_next:
    cmp ebx, [rip+.Lmenu+COUNT]
    jae .Lmenu_empty
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    mov ecx, 1
    mov r8d, Z_MENU
    mov r9d, ebx
    call zone@PLT
    mov DWORD PTR [rsp+96], PANEL
    cmp ebx, [rip+.Lmenu+CURSOR]
    jne 5f
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    mov ecx, 1
    mov r8d, PANEL+SEL
    call fill@PLT
    mov DWORD PTR [rsp+96], PANEL+SEL+BOLD
5:  lea rax, [rip+.Loptions]
    mov rax, [rax+rbx*8]
    lea rdx, [rip+.Lcommands]
    movsxd rcx, DWORD PTR [rax+8]
    movsxd r9, DWORD PTR [rax+12]
    add rcx, rdx
    add r9, rdx
    lea edi, [r12+2]
    mov esi, r13d
    lea edx, [r14-2]
    mov r8d, [rsp+96]
    test r8d, SEL
    jz 6f
    mov edi, r12d
    mov edx, r14d
6:  call .Lmenu_line
    inc r13d
    inc ebx
    dec r15d
    jnz .Lmenu_next
    mov rdi, rsp
    mov esi, 80
    lea rdx, [rip+.Lmenu_count]
    mov ecx, [rip+.Lmenu+CURSOR]
    inc ecx
    mov r8d, [rip+.Lmenu+COUNT]
    xor eax, eax
    call g_snprintf@PLT
    jmp .Lmenu_status
.Lmenu_empty:
    lea edi, [r12+1]
    mov esi, r13d
    lea edx, [r14-2]
    lea rcx, [rip+.Lmenu_none]
    mov r8d, PANEL+DIM
    call draw@PLT
    inc r13d
    mov BYTE PTR [rsp], 0
.Lmenu_status:
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    lea rcx, [rip+.Lmenu_help]
    lea rax, [rip+.Lmenu_search]
    cmp DWORD PTR [rip+.Lmenu+EDITING], 0
    cmovne rcx, rax
    mov r8d, PANEL+DIM
    mov r9, rsp
    call .Lmenu_line
    mov DWORD PTR [rip+.Lmenu_drawn], 1
    add rsp, 112
    restore_regs
    ret

/* Click selection. SGR bit 2 extends a range, bit 4 toggles. A secondary
 * click within a selection keeps the set for its context menu. */
.Lchoose:
    save_regs
    sub rsp, 16
    mov ebx, edi
    mov r12d, esi
    mov [rip+.Llist+CURSOR], ebx
    mov r13, [rip+.Lchosen]
    mov r14, [rip+.Lvisible]
    mov rax, [r14+PA_DATA]
    mov r15, [rax+rbx*8]
    test r12d, 2
    jz .Lchoose_range
    mov rdi, r13
    mov rsi, r15
    call g_hash_table_contains@PLT
    test eax, eax
    jnz .Lchoose_done
    xor r12d, r12d
.Lchoose_range:
    test r12d, 4
    jz .Lchoose_single
    mov rsi, [rip+.Lanchor]
    test rsi, rsi
    jz .Lchoose_single
    mov rdi, r14
    mov rdx, rsp
    call g_ptr_array_find@PLT
    test eax, eax
    jz .Lchoose_single
    test r12d, 16
    jnz 1f
    mov rdi, r13
    call g_hash_table_remove_all@PLT
1:  mov r12d, [rsp]
    cmp r12d, ebx
    jbe 2f
    xchg r12d, ebx
2:  mov rax, [r14+PA_DATA]
    mov rsi, [rax+r12*8]
    mov rdi, r13
    call g_hash_table_add@PLT
    inc r12d
    cmp r12d, ebx
    jbe 2b
    jmp .Lchoose_done
.Lchoose_single:
    mov [rip+.Lanchor], r15
    mov rdi, r13
    test r12d, 16
    jnz 1f
    call g_hash_table_remove_all@PLT
    jmp .Lchoose_done
1:  mov rsi, r15
    call g_hash_table_remove@PLT
    test eax, eax
    jnz .Lchoose_done
    mov rdi, r13
    mov rsi, r15
    call g_hash_table_add@PLT
.Lchoose_done:
    add rsp, 16
    restore_regs
    ret

/* Validate the entire frozen set before changing anything. Finishing a book
 * overrides only the displayed percentage. Removing never touches its file,
 * location or marks. Resetting is the only action that changes a position. */
.Lset_status:
    save_regs
    mov ebx, edi
    mov rax, [rip+.Ltargets]
    mov r12, [rax+PA_DATA]
    mov r13d, [rax+PA_LEN]
    test r13d, r13d
    jz .Lstatus_invalid
    xor r14d, r14d
1:  mov rax, [r12+r14*8]
    cmp DWORD PTR [rax+V_HIDE], 0
    jne .Lstatus_invalid
    inc r14d
    cmp r14d, r13d
    jb 1b
    xor r14d, r14d
.Lstatus_loop:
    mov r15, [r12+r14*8]
    cmp ebx, ACTION_HIDE
    jne 1f
    mov DWORD PTR [r15+V_HIDE], 1
    jmp .Lstatus_next
1:  cmp ebx, ACTION_FINISH
    jne 2f
    mov DWORD PTR [r15+V_FIN], 1
    jmp .Lstatus_next
2:  mov DWORD PTR [r15+V_FIN], 0
    mov DWORD PTR [r15+V_PCT], 0
    mov rax, [r15+V_START]
    mov [r15+V_POS], rax
    mov eax, [r15+V_START+P_OFF]
    mov [r15+V_POS+P_OFF], eax
    cmp r15, [rip+curvol]
    jne .Lstatus_next
    call reset_active@PLT
.Lstatus_next:
    inc r14d
    cmp r14d, r13d
    jb .Lstatus_loop
    call changed@PLT
    call shelf_refresh
    lea rdi, [rip+.Lremoved]
    lea rax, [rip+.Ldone_read]
    cmp ebx, ACTION_FINISH
    cmove rdi, rax
    lea rax, [rip+.Lreset]
    cmp ebx, ACTION_UNREAD
    cmove rdi, rax
    jmp .Lstatus_message
.Lstatus_invalid:
    lea rdi, [rip+.Lstale]
.Lstatus_message:
    restore_regs
    jmp notice@PLT

/* Shared saturating movement: view, signed amount. */
.Lstep:
    mov ecx, [rdi+COUNT]
    test ecx, ecx
    jz 1f
    dec ecx
    mov eax, [rdi+CURSOR]
    add eax, esi
    mov edx, 0
    cmovs eax, edx
    cmp eax, ecx
    cmova eax, ecx
    mov [rdi+CURSOR], eax
1:  ret

/* Dispatch. rbx = key, r12 = active list/details/menu view, r13d = panel.
 * The mouse and menu handlers branch back to the same shortcuts, bypassing
 * text entry. Thus editing a filter never eats a clicked header button. */
.macro key code, destination
    cmp ebx, \code
    je \destination
.endm
.globl shelf_key
.type shelf_key,@function
shelf_key:
    save_regs
    mov ebx, edi
    call .Llayout
    mov r12, rax
    mov r13d, [rip+panel]
    cmp r13d, SHELFMENU
    jb 1f
    lea r12, [rip+.Lmenu]
1:  key K_MOUSE, .Lmouse
    mov QWORD PTR [rip+.Llast_click], 0
    key K_ESC, .Lescape
    key K_ENTER, .Lactivate
    key K_UP, .Lup
    key K_DOWN, .Ldown
    key K_LEFT, .Lleft
    key K_RIGHT, .Lright
    key K_HOME, .Lhome
    key K_END, .Lend
    key K_PGUP, .Lpage_up
    key K_PGDN, .Lpage_down
    cmp r13d, SHELFMENU
    jae .Lmenu_key
    key 11, .Lpalette
    key K_MENU, .Lcontext_key
    key 12, .Lpath
    cmp DWORD PTR [r12+EDITING], 0
    je .Lshortcut
    lea rdi, [r12+QUERY]
    mov esi, QUERY_CAP
    mov edx, ebx
    call text_edit@PLT
    test eax, eax
    jnz .Lquery_changed
.Lshortcut:
    key 'q', .Lquit
    key 's', .Lsearch
    key 44, .Lsettings
    key 'o', .Lfiles
    key '?', .Lhelp
    key K_F1, .Lhelp
    key '/', .Lstart_edit
    key 'g', .Lhome
    key 'G', .Lend
    key 'j', .Ldown
    key 'k', .Lup
    cmp r13d, DETAIL
    je .Lkey_end
    key 'v', .Ltoggle
    key 'r', .Lscan
    key 'i', .Linspect_key
    key K_TAB, .Lnext_collection
    key K_BTAB, .Lprev_collection
    key K_DEL, .Ldelete
    key 32, .Lspace
    jmp .Lkey_end
.Lescape:
    cmp r13d, SHELFMENU
    jae .Ldismiss_menu
    cmp DWORD PTR [r12+EDITING], 0
    jne .Lcancel_edit
    cmp r13d, DETAIL
    jne .Lleave
    mov DWORD PTR [rip+panel], SHELF
    mov QWORD PTR [rip+.Linspected], 0
    jmp .Lkey_end
.Lleave:
    mov DWORD PTR [rip+away], 0
    mov DWORD PTR [rip+panel], READ
    jmp .Lkey_end
.Lquit:
    mov DWORD PTR [rip+quit_flag], 1
    jmp .Lkey_end
.Lstart_edit:
    mov DWORD PTR [r12+EDITING], 1
    jmp .Lkey_end
.Lcancel_edit:
    mov QWORD PTR [r12+EDITING], 0
.Lquery_changed:
    cmp r13d, DETAIL
    je .Ldetail_edit
    call .Lclear_chosen
    mov DWORD PTR [rip+.Llist+CURSOR], -1
    call shelf_refresh
    jmp .Lkey_end
.Ldetail_edit:
    mov DWORD PTR [rip+.Ldetail+CURSOR], 0
    call .Ldetail_refresh
    jmp .Lkey_end
.Lhome:
    mov DWORD PTR [r12+CURSOR], 0
    jmp .Lkey_end
.Lend:
    mov eax, [r12+COUNT]
    test eax, eax
    jz .Lkey_end
    dec eax
    mov [r12+CURSOR], eax
    jmp .Lkey_end
.Lup:
.Ldown:
    mov esi, 1
    cmp r13d, SHELF
    cmove esi, DWORD PTR [rip+.Lcolumns]
    key K_UP, .Lbackward
    key 'k', .Lbackward
    jmp .Lmove
.Lleft:
.Lright:
    cmp r13d, SHELF
    jne .Lkey_end
    cmp DWORD PTR [rip+.Lcolumns], 1
    jbe .Lkey_end
    mov esi, 1
    key K_LEFT, .Lbackward
    jmp .Lmove
.Lpage_up:
.Lpage_down:
    mov esi, [rip+.Lpage]
    cmp r13d, SHELFMENU
    jb 1f
    call .Lmenu_page
    mov esi, eax
1:  key K_PGDN, .Lmove
.Lbackward:
    neg esi
.Lmove:
    mov rdi, r12
    call .Lstep
    jmp .Lkey_end
.Lnext_collection:
    mov eax, [rip+.Lcollection]
    inc eax
    cmp eax, 5
    jb .Lcollection_set
    xor eax, eax
    jmp .Lcollection_set
.Lprev_collection:
    mov eax, [rip+.Lcollection]
    dec eax
    jns .Lcollection_set
    mov eax, 4
.Lcollection_set:
    mov [rip+.Lcollection], eax
    call .Lclear_chosen
    call shelf_refresh
    jmp .Lkey_end
.Ltoggle:
    xor DWORD PTR [rip+prefs+T_GRID], 1
    call changed@PLT
    jmp .Lkey_end
.Lscan:
    call scan_request@PLT
    jmp .Lkey_end
.Lspace:
    mov edi, [r12+CURSOR]
    cmp edi, [r12+COUNT]
    jae .Lkey_end
    mov esi, 16
    call .Lchoose
    jmp .Lkey_end
.Linspect_key:
    call .Lsnapshot
.Linspect:
    call .Ltarget
    test rax, rax
    jz .Lkey_end
    mov [rip+.Linspected], rax
    mov QWORD PTR [rip+.Ldetail], 0
    mov QWORD PTR [rip+.Ldetail+EDITING], 0
    mov DWORD PTR [rip+panel], DETAIL
    call .Ldetail_refresh
    jmp .Lkey_end
.Lactivate:
    mov eax, [r12+CURSOR]
    cmp eax, [r12+COUNT]
    jae .Lkey_end
    cmp r13d, SHELFMENU
    jae .Ldispatch
    mov rax, [rip+.Linspected]
    cmp r13d, DETAIL
    je .Lopen_volume
    call .Lcurrent
    jmp .Lopen_volume
.Lopen_target:
    call .Ltarget
.Lopen_volume:
    test rax, rax
    jz .Lkey_end
    cmp DWORD PTR [rax+V_HIDE], 0
    jne .Lstale_target
    mov rdi, [rax+V_PATH]
    call switch_path@PLT
    jmp .Lkey_end
.Lstale_target:
    lea rdi, [rip+.Lstale]
    call notice@PLT
    jmp .Lkey_end
.Lpath:
    mov edi, PATHBOX
    jmp .Lvisit
.Lfiles:
    mov edi, FILES
    jmp .Lvisit
.Lsettings:
    mov edi, SETTINGS
    jmp .Lvisit
.Lsearch:
    mov edi, ALLFIND
    jmp .Lvisit
.Lhelp:
    mov edi, HELP
.Lvisit:
    mov DWORD PTR [rip+panel], SHELF
    mov QWORD PTR [rip+.Linspected], 0
    call open_panel@PLT
    jmp .Lkey_end
.Lpalette:
    mov edi, 1
    jmp .Lcontext
.Lcontext_key:
    xor edi, edi
.Lcontext:
    mov esi, 1
    xor edx, edx
    call .Lactions
    jmp .Lkey_end
.Lmenu_key:
    cmp DWORD PTR [r12+EDITING], 0
    jne 1f
    key 'j', .Ldown
    key 'k', .Lup
    key '/', .Lstart_edit
1:  lea rdi, [r12+QUERY]
    mov esi, 129
    mov edx, ebx
    call text_edit@PLT
    test eax, eax
    jz .Lkey_end
    key K_BS, 2f
    key 21, 2f
    mov DWORD PTR [r12+EDITING], 1
2:  call .Lmenu_filter
    jmp .Lkey_end
.Ldismiss_menu:
    mov eax, [rip+.Lbase]
    mov [rip+panel], eax
    jmp .Lkey_end
.Ldispatch:
    lea rcx, [rip+.Loptions]
    mov rax, [rcx+rax*8]
    mov ebx, [rax+4]
    mov r13d, [rip+.Lbase]
    mov [rip+panel], r13d
    call .Lunderlying
    mov r12, rax
    cmp ebx, ACTION_OPEN
    jb .Lshortcut
    key ACTION_OPEN, .Lopen_target
    key ACTION_INSPECT, .Linspect
    key ACTION_REVEAL, .Lreveal
    key ACTION_CANCEL, .Lkey_end
    key ACTION_ASK_HIDE, .Lask_hide
    key ACTION_ASK_RESET, .Lask_reset
    key ACTION_HIDE, .Lchange_status
    key ACTION_UNREAD, .Lchange_status
    key ACTION_FINISH, .Lchange_status
    cmp ebx, ACTION_READ
    jae .Lto_reader
    lea eax, [rbx-ACTION_GROUP]
    cmp eax, 4
    jbe .Lcollection_set
    jmp .Lkey_end
.Lto_reader:
    mov DWORD PTR [rip+away], 0
    mov DWORD PTR [rip+panel], READ
    mov QWORD PTR [rip+.Linspected], 0
    lea edi, [rbx-ACTION_READ]
    call read_key@PLT
    jmp .Lkey_end
.Lreveal:
    call .Ltarget
    test rax, rax
    jz .Lkey_end
    cmp DWORD PTR [rax+V_HIDE], 0
    jne .Lstale_target
    mov rdi, [rax+V_PATH]
    call desktop_reveal@PLT
    jmp .Lkey_end
.Ldelete:
    call .Lsnapshot
    test eax, eax
    jz .Lkey_end
.Lask_hide:
    mov edi, GROUP_REMOVE
    call .Lconfirm
    jmp .Lkey_end
.Lask_reset:
    mov edi, GROUP_UNREAD
    call .Lconfirm
    jmp .Lkey_end
.Lchange_status:
    mov edi, ebx
    call .Lset_status
    jmp .Lkey_end

/* Raw SGR mouse bits: wheel 64, motion 32, Ctrl 16, Alt 8, Shift 4. */
.Lmouse:
    cmp DWORD PTR [rip+mouse_up], 0
    jne .Lkey_end
    mov r14d, [rip+mouse_btn]
    test r14d, 64
    jnz .Lwheel
    test r14d, 32
    jnz .Lhover
    test r14d, 1
    jnz .Lkey_end
    mov r15, [rip+.Llast_click]
    mov QWORD PTR [rip+.Llast_click], 0
    call zone_find@PLT
    mov ebx, [rip+zone_arg]
    cmp r13d, SHELFMENU
    jae .Lmenu_click
    cmp eax, Z_ITEM
    je .Litem_click
    test r14d, 2
    jnz .Lbackground_menu
    cmp eax, Z_KEY
    jne .Lkey_end
    key K_ESC, .Lescape
    jmp .Lshortcut
.Litem_click:
    cmp ebx, [r12+COUNT]
    jae .Lkey_end
    mov [r12+CURSOR], ebx
    cmp r13d, SHELF
    jne 1f
    mov edi, ebx
    mov esi, r14d
    call .Lchoose
1:  test r14d, 2
    jnz .Lbook_menu
    test r14d, 28
    jnz .Lkey_end
    call g_get_monotonic_time@PLT
    test r15, r15
    jz 2f
    cmp ebx, [rip+.Llast_index]
    jne 2f
    mov rdx, rax
    sub rdx, r15
    cmp rdx, 440000
    jb .Lactivate
2:  mov [rip+.Llast_click], rax
    mov [rip+.Llast_index], ebx
    jmp .Lkey_end
.Lbackground_menu:
    xor esi, esi
    jmp 1f
.Lbook_menu:
    mov esi, 1
1:  xor edi, edi
    mov edx, 1
    call .Lactions
    jmp .Lkey_end
.Lmenu_click:
    /* tty_next can deliver a double-click before the confirmation has been
     * painted. A stale Z_MENU hit must never confirm a destructive action. */
    cmp DWORD PTR [rip+.Lmenu_drawn], 0
    je .Lkey_end
    test r14d, 2
    jnz .Ldismiss_menu
    cmp eax, Z_MENU
    jne .Ldismiss_menu
    cmp ebx, [r12+COUNT]
    jae .Ldismiss_menu
    mov [r12+CURSOR], ebx
    jmp .Lactivate
.Lhover:
    cmp r13d, SHELFMENU
    jb .Lkey_end
    cmp DWORD PTR [rip+.Lmenu_drawn], 0
    je .Lkey_end
    call zone_find@PLT
    cmp eax, Z_MENU
    jne .Lkey_end
    mov eax, [rip+zone_arg]
    cmp eax, [r12+COUNT]
    jae .Lkey_end
    mov [r12+CURSOR], eax
    jmp .Lkey_end
.Lwheel:
    mov QWORD PTR [rip+.Llast_click], 0
    mov esi, 3
    cmp r13d, SHELFMENU
    jb 1f
    mov esi, 1
1:  test r14d, 1
    jnz .Lmove
    jmp .Lbackward
.Lkey_end:
    restore_regs
    ret
.size shelf_key,.-shelf_key
