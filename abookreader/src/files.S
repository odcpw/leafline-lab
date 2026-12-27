#include "abi.inc"

/* Main-thread browser, watched folders and reading preferences. The folder,
 * root array and option paths have distinct ownership. A call into main can
 * invalidate the entire choices array (including the current option). */
.bss
.balign 8
.globl folder
.type folder,@object
.size folder,8
folder: .zero 8

.section .rodata
.Ldot:            .asciz "."
.Lparent:         .asciz ".."
.Lparent_hint:    .asciz "Parent folder"
.Lslash:          .asciz "/"
.Ldir_hint:       .asciz "Folder"
.Lepub:           .asciz ".epub"
.Ltxt:            .asciz ".txt"
.Lhidden:         .asciz "/."
.Ldir_error:      .asciz "Cannot read this directory"
.Lpath_error:     .asciz "Cannot open this path · check the name and permissions"
.Lfile_error:     .asciz "Choose an EPUB or UTF-8 TXT file"
.Ltoo_many:       .asciz "Large folder · showing a partial listing"
.Lmissing:        .asciz "Folder unavailable"
.Lunsafe:         .asciz "Choose a visible folder, not a symlink or filesystem root"
.Lwatch:          .asciz "Watching · %s"
.Lunwatch:        .asciz "Stopped watching · %s"

.equ IS_REGULAR, 1                  /* GFileTest */
.equ IS_DIR, 4
.equ DT_DIR, 4                      /* Linux struct dirent types */
.equ DT_REG, 8
.equ D_TYPE, 18
.equ D_NAME, 19

.text
/* Require filesystem names that can safely be passed to UTF-8 APIs. */
.Lresolved:
    push rbx
    xor esi, esi
    call realpath@PLT
    mov rbx, rax
    test rax, rax
    jz .Lresolve_out
    mov rdi, rax
    mov rsi, -1
    xor edx, edx
    call g_utf8_validate@PLT
    test eax, eax
    jnz .Lresolve_out
    mov rdi, rbx
    call g_free@PLT
    xor ebx, ebx
.Lresolve_out:
    mov rax, rbx
    pop rbx
    ret

/* Take ownership of rdi. */
.Lset_folder:
    mov rax, [rip+folder]
    mov [rip+folder], rdi
    mov rdi, rax
    jmp g_free@PLT

.globl files_close
.type files_close,@function
files_close:
    xor edi, edi
    jmp .Lset_folder
.size files_close,.-files_close

.globl files_init
.type files_init,@function
files_init:
    push rbx
    mov rax, [rip+book]
    test rax, rax
    jz .Ldownloads
    mov rbx, [rax+B_PATH]
    test rbx, rbx
    jz .Ldownloads
    call sample_path@PLT
    mov rdi, rbx
    mov rsi, rax
    call g_strcmp0@PLT
    test eax, eax
    jz .Ldownloads
    mov rdi, rbx
    call g_path_get_dirname@PLT
    jmp .Linit_set
.Ldownloads:
    call downloads_dir@PLT
    mov rbx, rax
    mov rdi, rax
    call .Linitial_dir
    mov rdi, rbx
    mov rbx, rax
    call g_free@PLT
    mov rax, rbx
    test rax, rax
    jnz .Linit_set
    call g_get_home_dir@PLT
    mov rdi, rax
    call .Linitial_dir
    test rax, rax
    jnz .Linit_set
    lea rdi, [rip+.Ldot]             /* PWD may contain symlinks */
    call .Lresolved
    test rax, rax
    jnz .Linit_set
    lea rdi, [rip+.Lslash]
    call g_strdup@PLT
.Linit_set:
    mov rdi, rax
    pop rbx
    jmp .Lset_folder
.size files_init,.-files_init

.Linitial_dir:
    xor eax, eax
    test rdi, rdi
    jz .Linitial_out
    push rbx
    mov rbx, rdi
    mov esi, IS_DIR
    call g_file_test@PLT
    mov rdi, rbx
    pop rbx
    test eax, eax
    jnz .Lresolved
.Linitial_out:
    ret

/* Stage just names and sort keys, not absolute paths. Compute Unicode
 * lowercase once per entry; tie-break by original bytes for stable order. */
.equ E_NAME, 0
.equ E_KEY, 8
.equ E_DIR, 16
.equ E_SIZE, 24
.Lby_name:
    mov eax, [rsi+E_DIR]
    sub eax, [rdi+E_DIR]
    jnz .Lordered
    push rdi
    push rsi
    sub rsp, 8
    mov rdi, [rdi+E_KEY]
    mov rsi, [rsi+E_KEY]
    call strcmp@PLT
    add rsp, 8
    pop rsi
    pop rdi
    test eax, eax
    jnz .Lordered
    mov rdi, [rdi+E_NAME]
    mov rsi, [rsi+E_NAME]
    jmp strcmp@PLT
.Lordered:
    ret

/* For filesystems returning DT_UNKNOWN, use fstatat on the open directory,
 * never following the entry if it is a link. Linux x86-64 struct stat. */
.Lentry_type:
    push rbx
    sub rsp, 144
    mov rbx, rsi
    call dirfd@PLT
    mov edi, eax
    mov rsi, rbx
    mov rdx, rsp
    mov ecx, 0x100                   /* AT_SYMLINK_NOFOLLOW */
    call fstatat@PLT
    test eax, eax
    jnz .Ltype_out
    movzx eax, word ptr [rsp+24]     /* st_mode */
    shr eax, 12
.Ltype_out:
    add rsp, 144
    pop rbx
    ret

.globl files_list
.type files_list,@function
files_list:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 48                     /* entry, errno pointer, path overhead */
    cmp qword ptr [rip+folder], 0
    jne .Lhave_folder
    call files_init
.Lhave_folder:
    mov r12, [rip+folder]
    cmp byte ptr [r12+1], 0         /* canonical "/" has no parent */
    je .Lopen_dir
    lea rdi, [rip+.Lparent]
    lea rsi, [rip+.Lparent_hint]
    mov edx, 1
    call choice_add@PLT
    mov rbx, rax
    mov rdi, r12
    call g_path_get_dirname@PLT
    mov [rbx+O_PATH], rax
.Lopen_dir:
    mov rdi, r12
    call opendir@PLT
    test rax, rax
    jnz .Llist_start
    lea rdi, [rip+.Ldir_error]
    call notice@PLT
    jmp .Llist_out
.Llist_start:
    mov r13, rax
    xor edi, edi
    xor esi, esi
    mov edx, E_SIZE
    call g_array_new@PLT
    mov r14, rax
    /* Bound both entry count and storage of absolute paths, including
     * filesystems whose directory names can exceed the usual 255 bytes. */
    mov rdi, r12
    call strlen@PLT
    add eax, 2                      /* separator and terminating NUL */
    mov [rsp+32], eax
    mov r15d, 32*1024*1024
    call __errno_location@PLT
    mov [rsp+24], rax
.Lread_entry:
    mov rax, [rsp+24]
    mov dword ptr [rax], 0
    mov rdi, r13
    call readdir@PLT
    test rax, rax
    jz .Lread_end
    lea rbx, [rax+D_NAME]
    cmp byte ptr [rbx], '.'
    je .Lread_entry
    movzx eax, byte ptr [rax+D_TYPE]
    test eax, eax
    jnz .Lcheck_type
    mov rdi, r13
    mov rsi, rbx
    call .Lentry_type
.Lcheck_type:
    mov qword ptr [rsp+E_DIR], 1
    cmp eax, DT_DIR
    je .Ladd_entry
    cmp eax, DT_REG
    jne .Lread_entry
    mov dword ptr [rsp+E_DIR], 0
    mov rdi, rbx
    mov esi, '.'
    call strrchr@PLT
    test rax, rax
    jz .Lread_entry
    mov [rsp], rax
    mov rdi, rax
    lea rsi, [rip+.Lepub]
    call g_ascii_strcasecmp@PLT
    test eax, eax
    jz .Ladd_entry
    mov rdi, [rsp]
    lea rsi, [rip+.Ltxt]
    call g_ascii_strcasecmp@PLT
    test eax, eax
    jnz .Lread_entry
.Ladd_entry:
    mov rdi, rbx
    mov rsi, -1
    mov rdx, rsp                    /* end of validated filename */
    call g_utf8_validate@PLT
    test eax, eax
    jz .Lread_entry
    cmp dword ptr [r14+PA_LEN], 65536
    jae .Llist_cap
    mov rax, [rsp]
    sub rax, rbx
    add eax, [rsp+32]
    sub r15d, eax
    jb .Llist_cap
    mov rdi, rbx
    call g_strdup@PLT
    mov [rsp+E_NAME], rax
    mov rdi, rbx
    mov rsi, -1
    call g_utf8_strdown@PLT
    mov [rsp+E_KEY], rax
    mov rdi, r14
    mov rsi, rsp
    mov edx, 1
    call g_array_append_vals@PLT
    jmp .Lread_entry
.Llist_cap:
    lea rdi, [rip+.Ltoo_many]
    call notice@PLT
    jmp .Lsort_entries
.Lread_end:
    mov rax, [rsp+24]
    cmp dword ptr [rax], 0
    je .Lsort_entries
    lea rdi, [rip+.Ldir_error]
    call notice@PLT
.Lsort_entries:
    mov rdi, r13
    call closedir@PLT
    mov rdi, r14
    lea rsi, [rip+.Lby_name]
    call g_array_sort@PLT
    mov rbx, [r14+PA_DATA]
    mov r15d, [r14+PA_LEN]
    test r15d, r15d
    jz .Llist_free
.Lemit_entry:
    mov rdi, [rbx+E_KEY]
    call g_free@PLT
    mov rdi, [rbx+E_NAME]
    cmp dword ptr [rbx+E_DIR], 0
    je .Lemit_book
    lea rsi, [rip+.Lslash]
    xor edx, edx
    xor eax, eax
    call g_strconcat@PLT
    mov r13, rax
    mov rdi, rax
    lea rsi, [rip+.Ldir_hint]
    mov edx, 1
    call choice_add@PLT
    mov rdi, r13
    mov r13, rax
    call g_free@PLT
    jmp .Lemit_path
.Lemit_book:
    xor esi, esi
    xor edx, edx
    call choice_add@PLT
    mov r13, rax
.Lemit_path:
    mov rdi, r12
    mov rsi, [rbx+E_NAME]
    xor edx, edx
    xor eax, eax
    call g_build_filename@PLT
    mov [r13+O_PATH], rax
    mov rdi, [rbx+E_NAME]
    call g_free@PLT
    add rbx, E_SIZE
    dec r15d
    jnz .Lemit_entry
.Llist_free:
    mov rdi, r14
    call g_array_unref@PLT
.Llist_out:
    add rsp, 48
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size files_list,.-files_list

/* rdi borrowed path, esi expected kind: 0 book, 1 directory, 2 typed.
 * Resolve explicit paths (including symlinks and ..) as the OS would. For a
 * selection, reject stale entries replaced with a link since listing. */
.Lvisit:
    test rdi, rdi
    jz .Lvisit_return
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12d, esi
    call .Lresolved
    mov r13, rax
    test rax, rax
    jz .Lbad_path
    cmp r12d, 2
    je .Lcheck_dir
    mov rdi, rax
    mov rsi, rbx
    call strcmp@PLT
    test eax, eax
    jnz .Lbad_path
    test r12d, r12d
    jz .Lvisit_book
    jmp .Lvisit_dir
.Lcheck_dir:
    mov rdi, r13
    mov esi, IS_DIR
    call g_file_test@PLT
    test eax, eax
    jnz .Lvisit_dir
.Lvisit_book:
    mov rdi, r13
    mov esi, IS_REGULAR
    call g_file_test@PLT
    test eax, eax
    jz .Lbad_file
    mov rdi, r13
    call switch_path@PLT
    jmp .Lvisit_free
.Lvisit_dir:
    mov rdi, r13
    call opendir@PLT
    test rax, rax
    jz .Lbad_dir
    mov rdi, rax
    call closedir@PLT
    mov rdi, r13
    call .Lset_folder
    cmp dword ptr [rip+panel], FILES
    jne .Lopen_browser
    mov dword ptr [rip+selected], 0
    call .Lrefresh_unfiltered
    jmp .Lvisit_out
.Lopen_browser:
    mov edi, FILES
    call open_panel@PLT
    jmp .Lvisit_out
.Lbad_dir:
    lea rdi, [rip+.Ldir_error]
    jmp .Lvisit_error
.Lbad_file:
    lea rdi, [rip+.Lfile_error]
    jmp .Lvisit_error
.Lbad_path:
    lea rdi, [rip+.Lpath_error]
.Lvisit_error:
    call notice@PLT
.Lvisit_free:
    mov rdi, r13
    call g_free@PLT
.Lvisit_out:
    pop r13
    pop r12
    pop rbx
.Lvisit_return:
    ret

.Lrefresh_unfiltered:
    mov dword ptr [rip+filtering], 0
    mov byte ptr [rip+edit], 0
    jmp refresh_options@PLT

.globl files_accept
.type files_accept,@function
files_accept:
    test rdi, rdi
    jz .Lvisit_return
    mov esi, [rdi+O_ID]
    mov rdi, [rdi+O_PATH]
    jmp .Lvisit
.size files_accept,.-files_accept

.globl files_up
.type files_up,@function
files_up:
    mov rdi, [rip+folder]
    test rdi, rdi
    jz .Lvisit_return
    push rbx
    call g_path_get_dirname@PLT
    mov rbx, rax
    mov rdi, rax
    mov esi, 1
    call .Lvisit
    mov rdi, rbx
    pop rbx
    jmp g_free@PLT
.size files_up,.-files_up

.globl file_path
.type file_path,@function
file_path:
    push rbx
    push r12
    push r13
    /* Like str::trim, ignore Unicode whitespace on both ends of pasted
     * paths. Leave edit intact if the path cannot be opened. */
    lea rbx, [rip+edit]
    xor r12d, r12d                  /* first non-space scalar */
.Linput_trim:
    cmp byte ptr [rbx], 0
    je .Ltrimmed
    mov rdi, rbx
    mov rsi, -1
    call g_utf8_get_char_validated@PLT
    test eax, eax
    js .Linput_return
    cmp eax, 0x0b                   /* VT and NEL are not GLib spaces */
    je .Linput_next
    cmp eax, 0x85
    je .Linput_next
    mov edi, eax
    call g_unichar_isspace@PLT
    test eax, eax
    jnz .Linput_next
    test r12, r12
    cmovz r12, rbx
    mov r13, rbx                    /* last non-space scalar */
.Linput_next:
    mov rdi, rbx
    xor esi, esi
    call g_utf8_find_next_char@PLT
    mov rbx, rax
    jmp .Linput_trim
.Ltrimmed:
    test r12, r12
    jz .Linput_return
    mov rdi, r13
    xor esi, esi
    call g_utf8_find_next_char@PLT
    sub rax, r12
    mov rsi, rax
    mov rdi, r12
    call g_strndup@PLT
    mov rbx, rax
    cmp byte ptr [rbx], '/'
    je .Linput_open
    cmp byte ptr [rbx], '~'
    jne .Lrelative
    cmp byte ptr [rbx+1], 0
    je .Ltilde
    cmp byte ptr [rbx+1], '/'
    jne .Lrelative
.Ltilde:
    call g_get_home_dir@PLT
    lea rsi, [rbx+1]
    jmp .Ljoin_input
.Lrelative:
    cmp dword ptr [rip+previous_panel], FILES
    jne .Linput_open
    mov rax, [rip+folder]
    mov rsi, rbx
.Ljoin_input:
    test rax, rax
    jz .Linput_open
    mov rdi, rax
    xor edx, edx
    xor eax, eax
    call g_build_filename@PLT
    mov rdi, rbx
    mov rbx, rax
    call g_free@PLT
.Linput_open:
    mov rdi, rbx
    mov esi, 2
    call .Lvisit
    mov rdi, rbx
    call g_free@PLT
.Linput_return:
    pop r13
    pop r12
    pop rbx
    ret
.size file_path,.-file_path

/* For Delete, enter with esi=0 so a stale row can never add a root.
 * Always allow removal first: directories may have moved or disappeared. */
.globl toggle_watch
.type toggle_watch,@function
toggle_watch:
    mov esi, 1
.Lwatch_change:
    test rdi, rdi
    jz .Lwatch_return
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r13d, esi
    mov r12, [rip+roots]
    test r12, r12
    jz .Lwatch_out
    sub rsp, 16
    mov rdi, r12
    mov rsi, rbx
    mov rdx, [rip+g_str_equal@GOTPCREL]
    mov dword ptr [rsp], 0
    mov rcx, rsp
    call g_ptr_array_find_with_equal_func@PLT
    mov edx, [rsp]
    add rsp, 16
    test eax, eax
    jz .Lroot_new
    mov r13d, edx
    lea rdi, [rip+.Lunwatch]
    mov rsi, rbx
    xor eax, eax
    call alert@PLT
    mov rdi, r12
    mov esi, r13d
    call g_ptr_array_remove_index@PLT
    jmp .Lwatch_changed
.Lroot_new:
    test r13d, r13d
    jz .Lwatch_out
    cmp byte ptr [rbx], '/'
    jne .Lroot_unsafe
    cmp byte ptr [rbx+1], 0
    je .Lroot_unsafe
    mov rdi, rbx
    lea rsi, [rip+.Lhidden]
    call strstr@PLT
    test rax, rax
    jnz .Lroot_unsafe
    mov rdi, rbx
    mov esi, IS_DIR
    call g_file_test@PLT
    test eax, eax
    jz .Lroot_missing
    mov rdi, rbx
    call .Lresolved
    test rax, rax
    jz .Lroot_missing
    mov r13, rax
    mov rdi, rax
    mov rsi, rbx
    call strcmp@PLT
    test eax, eax
    jnz .Lroot_mismatch
    mov rdi, r12
    mov rsi, r13
    call g_ptr_array_add@PLT
    lea rdi, [rip+.Lwatch]
    mov rsi, r13
    xor eax, eax
    call alert@PLT
.Lwatch_changed:
    call changed@PLT
    call scan_request@PLT
    cmp dword ptr [rip+panel], SETTINGS
    jne .Lwatch_out
    call .Lrefresh_unfiltered
    jmp .Lwatch_out
.Lroot_mismatch:
    mov rdi, r13
    call g_free@PLT
.Lroot_unsafe:
    lea rdi, [rip+.Lunsafe]
    jmp .Lroot_error
.Lroot_missing:
    lea rdi, [rip+.Lmissing]
.Lroot_error:
    call notice@PLT
.Lwatch_out:
    pop r13
    pop r12
    pop rbx
.Lwatch_return:
    ret
.size toggle_watch,.-toggle_watch

/* Setting IDs 0..7 match Typeset's first eight members. Focus lives on
 * the reader shortcut, not in this list. 8 adds a folder, 9 is a watched
 * folder and 10 resets preferences without touching the library. */
.section .rodata
.Lwidth:      .asciz "Text width"
.Lmargin:     .asciz "Side margins"
.Lgap:        .asciz "Paragraph gap"
.Lindent:     .asciz "First line indent"
.Llead:       .asciz "Line spacing"
.Lcolumn_fmt: .asciz "%u column%s"
.Lblank_fmt:  .asciz "%u blank line%s"
.Ltimes_fmt:  .asciz "%u×"
.Lplural:     .asciz "s"
.Lpalette:    .asciz "Palette"
.Lview:       .asciz "Shelf view"
.Lgrid:       .asciz "Cover grid"
.Llist:       .asciz "List"
.Lcatalogue:  .asciz "Discover catalogue EPUBs"
.Lon:         .asciz "On"
.Loff:        .asciz "Off"
.Ladd:        .asciz "Add a book folder"
.Lpress_w:    .asciz "Press w inside a folder"
.Lwatching:   .asciz "Watching"
.Lrestore:    .asciz "Restore defaults"
.Lretain:     .asciz "Retain books and folders"

.balign 4
.Lfields:
    .long .Lwidth-.Lfields,  .Lcolumn_fmt-.Lfields
    .long .Lmargin-.Lfields, .Lcolumn_fmt-.Lfields
    .long .Lgap-.Lfields,    .Lblank_fmt-.Lfields
    .long .Lindent-.Lfields, .Lcolumn_fmt-.Lfields
    .long .Llead-.Lfields,   .Ltimes_fmt-.Lfields
.Lbounds:                           /* low, high, step, padding */
    .byte 32, 110, 2, 0
    .byte  0,  10, 1, 0
    .byte  0,   3, 1, 0
    .byte  0,   8, 1, 0
    .byte  1,   2, 1, 0
    .byte  0,   2, 1, 0
    .byte  0,   1, 1, 0
    .byte  0,   1, 1, 0

.text
.globl settings_list
.type settings_list,@function
settings_list:
    push rbx
    push r12
    push r13
    lea r12, [rip+.Lfields]
    xor ebx, ebx
.Lnumbers:
    lea rax, [rip+prefs]
    mov esi, [rax+rbx*4]
    lea rdx, [rip+.Lplural]
    cmp esi, 1
    sete al
    movzx eax, al
    add rdx, rax
    movsxd rdi, dword ptr [r12+rbx*8+4]
    add rdi, r12
    xor eax, eax
    call g_strdup_printf@PLT
    mov r13, rax
    movsxd rdi, dword ptr [r12+rbx*8]
    add rdi, r12
    mov rsi, rax
    mov edx, ebx
    call choice_add@PLT
    mov rdi, r13
    call g_free@PLT
    inc ebx
    cmp ebx, 5
    jb .Lnumbers
    call theme_name@PLT
    mov rsi, rax
    lea rdi, [rip+.Lpalette]
    mov edx, 5
    call choice_add@PLT
    lea rdi, [rip+.Lview]
    lea rsi, [rip+.Lgrid]
    lea rax, [rip+.Llist]
    cmp dword ptr [rip+prefs+T_GRID], 0
    cmove rsi, rax
    mov edx, 6
    call choice_add@PLT
    lea rdi, [rip+.Lcatalogue]
    lea rsi, [rip+.Lon]
    lea rax, [rip+.Loff]
    cmp dword ptr [rip+prefs+T_CATALOG], 0
    cmove rsi, rax
    mov edx, 7
    call choice_add@PLT
    lea rdi, [rip+.Ladd]
    lea rsi, [rip+.Lpress_w]
    mov edx, 8
    call choice_add@PLT
    mov r12, [rip+roots]
    xor ebx, ebx
    test r12, r12
    jz .Ldefaults_row
.Lroots_loop:
    cmp ebx, [r12+PA_LEN]
    jae .Ldefaults_row
    mov rax, [r12+PA_DATA]
    mov rdi, [rax+rbx*8]
    call g_strdup@PLT
    mov r13, rax
    lea rdi, [rip+.Lwatching]
    mov rsi, rax
    mov edx, 9
    call choice_add@PLT
    mov [rax+O_PATH], r13
    inc ebx
    jmp .Lroots_loop
.Ldefaults_row:
    lea rdi, [rip+.Lrestore]
    lea rsi, [rip+.Lretain]
    mov edx, 10
    call choice_add@PLT
    add ebx, 9
    cmp dword ptr [rip+selected], ebx
    jbe .Lsettings_out
    mov [rip+selected], ebx
.Lsettings_out:
    pop r13
    pop r12
    pop rbx
    ret
.size settings_list,.-settings_list

.globl settings_adjust
.type settings_adjust,@function
settings_adjust:
    test rdi, rdi
    jz .Ladjust_out
    mov eax, [rdi+O_ID]
    test esi, esi
    jz .Ldelete_root
    cmp eax, 8
    jb .Lcycle
    cmp eax, 10
    je .Lreset_prefs
    test esi, esi
    js .Ladjust_out
    cmp eax, 8
    je .Ladd_folder
    cmp eax, 9
    jne .Ladjust_out
    mov rdi, [rdi+O_PATH]
    mov esi, 1
    jmp .Lvisit
.Ladd_folder:
    mov edi, FILES
    jmp open_panel@PLT
.Ldelete_root:
    cmp eax, 9
    jne .Ladjust_out
    mov rdi, [rdi+O_PATH]
    jmp .Lwatch_change
.Ladjust_out:
    ret
.Lcycle:
    lea rdi, [rip+.Lbounds]
    movzx ecx, byte ptr [rdi+rax*4]
    movzx edx, byte ptr [rdi+rax*4+1]
    movzx r8d, byte ptr [rdi+rax*4+2]
    test esi, esi
    jns .Lpositive
    neg r8d
.Lpositive:
    lea rdi, [rip+prefs]
    add r8d, [rdi+rax*4]
    cmp r8d, ecx
    cmovl r8d, edx
    cmp r8d, edx
    cmovg r8d, ecx
    mov [rdi+rax*4], r8d
    mov [rip+selected], eax
    sub rsp, 8
    cmp eax, 7
    jne .Lapply
    jmp .Lrescan
.Lreset_prefs:
    sub rsp, 8
    call default_prefs@PLT
    mov rax, [rip+roots]
    mov ecx, 9                      /* restore row follows all watch rows */
    test rax, rax
    jz .Lreset_row
    add ecx, [rax+PA_LEN]
.Lreset_row:
    mov [rip+selected], ecx
.Lrescan:
    call scan_request@PLT
.Lapply:
    call apply_pref@PLT
    add rsp, 8
    jmp .Lrefresh_unfiltered
.size settings_adjust,.-settings_adjust
