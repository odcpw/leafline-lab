#include "abi.inc"

/* A pass gets copies of paths and stat tokens, not UI or SQLite pointers.
 * The worker enumerates, parses and makes thumbnails. Only scan_tick publishes
 * books. A bounded handoff keeps ZIPs and decoded chapters out of the backlog.
 * A new request cancels a pass without waiting on the parser on the UI thread.
 */
.equ POLL_US, 2000000
.equ MAX_DEPTH, 20
.equ PATH_BUDGET, 67108864
.equ PK_BOOK, 0
.equ PK_THUMB, 8
.equ PK_STAMP, 16
.equ PK_SIZE, 24

.section .rodata
.Lscanning:  .asciz "Scanning…"
.Lsummary:   .asciz "%u indexed · %u unreadable"
.Lunavailable: .asciz "Scan unavailable"
.Lworker_name: .asciz "shelf-scan"
.Ltxt:       .asciz ".txt"
.Lepub:      .asciz ".epub"
.Lhome:      .asciz "HOME"
.Ldata:      .asciz "XDG_DATA_HOME"
.Lconfig:    .asciz "XDG_CONFIG_HOME"
.Llocal:     .asciz ".local/share/fannasarchive/library-root.txt"
.Lpointer:   .asciz "fannasarchive/library-root.txt"
.Larchive:   .asciz "fannasarchive"
.Luserdirs:  .asciz "user-dirs.dirs"
.Ldotconfig: .asciz ".config/user-dirs.dirs"
.Ldownload:  .asciz "Downloads"
.Ldownload_key: .asciz "XDG_DOWNLOAD_DIR"
.Lhome_var:  .asciz "$HOME/"
.Lnewline:   .asciz "\n"
.Lparent:    .asciz "/../"
.Lparentend: .asciz "/.."
.Lempty:     .asciz ""
.Lend:       .byte 0                 /* unique queue sentinel */

/* Linux open_how {flags, mode, resolve}. RESOLVE_NO_SYMLINKS applies to
 * ancestors too. Directory fds stay pinned until closedir. O_PATH never
 * opens a device or blocks on a FIFO disguised as a book. */
.p2align 3
.Ldir_how:   .quad 0x90800, 0, 4    /* CLOEXEC | DIRECTORY | NONBLOCK */
.Lfile_how:  .quad 0x280000, 0, 4   /* CLOEXEC | PATH */

.bss
.p2align 4
.globl scan_info
.type scan_info,@object
scan_info:
.Linfo:       .zero 256
.size scan_info,256
/* Main-thread state */
.Lthread:     .quad 0
.Lnext_poll:  .quad 0
.Lactive:     .long 0
.Lpending:    .long 0
.Lmanual:     .long 0
.Lindexed:    .long 0
.Lwrite_errors: .long 0
.Llast_bad:   .long 0
/* Only this aligned flag and the two queues are shared during a pass.
 * x86 aligned 32-bit loads/stores are atomic with acquire/release ordering. */
.Lcancel:     .long 0
.p2align 3
.Lqueue:      .quad 0              /* worker -> UI: packets and completion */
.Lpermit:     .quad 0              /* UI -> worker: one free queue slot */
.Lfolders:    .quad 0              /* GPtrArray: owned root copies */
.Lknown:      .quad 0              /* GHashTable: path -> nonzero stamp */
.Lvisited:    .quad 0              /* GHashTable: path -> depth + 1 */
.Lfiles:      .quad 0              /* GTree: unique, sorted candidate paths */
.Lbad:        .quad 0              /* failures in previous completed pass */
.Lnew_bad:    .quad 0
.Lcatalogue:  .long 0
.Lunreadable: .long 0
.Lbudget:     .long 0

.text
/* getenv, accepting only an absolute path. Returns borrowed pointer or NULL. */
.Lenv_abs:
    sub rsp, 8
    call getenv@PLT
    add rsp, 8
    test rax, rax
    jz 1f
    cmp byte ptr [rax], '/'
    je 1f
    xor eax, eax
1:  ret

/* Join two non-null components. */
.Ljoin:
    xor edx, edx
    xor eax, eax
    jmp g_build_filename@PLT

/* Build the config filename, using an absolute XDG base or the HOME fallback.
 * rdi = XDG variable, rsi = XDG suffix, rdx = HOME suffix. */
.Lconfig_name:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13, rdx
    call .Lenv_abs
    test rax, rax
    jnz 1f
    lea rdi, [rip+.Lhome]
    call .Lenv_abs
    test rax, rax
    jz 2f
    mov r12, r13
1:  mov rdi, rax
    mov rsi, r12
    call .Ljoin
2:  pop r13
    pop r12
    pop rbx
    ret

/* Consume filename. Regular files only; bound actual bytes, not just st_size.
 * Reject malformed UTF-8 and embedded NULs. */
.Lread_config:
    test rax, rax
    jz .Lconfig_return
    push rbx
    push r12
    push r13
    sub rsp, 16560                 /* struct stat, 16 KiB + overflow byte */
    mov rbx, rax
    mov rdi, rax
    mov esi, 0xa0800               /* CLOEXEC | NOFOLLOW | NONBLOCK */
    xor eax, eax
    call open@PLT
    mov r12d, eax
    mov rdi, rbx
    call g_free@PLT
    xor ebx, ebx
    test r12d, r12d
    js .Lconfig_done
    mov edi, r12d
    mov rsi, rsp
    call fstat@PLT
    test eax, eax
    jnz .Lconfig_close
    mov eax, [rsp+24]
    and eax, 0xf000
    cmp eax, 0x8000
    jne .Lconfig_close
    cmp qword ptr [rsp+48], 16384
    ja .Lconfig_close
    xor r13d, r13d
.Lconfig_read:
    mov edi, r12d
    lea rsi, [rsp+r13+160]
    mov edx, 16385
    sub edx, r13d
    call read@PLT
    test rax, rax
    js .Lconfig_close
    jz .Lconfig_eof
    add r13, rax
    cmp r13, 16384
    jbe .Lconfig_read
    jmp .Lconfig_close
.Lconfig_eof:
    lea rdi, [rsp+160]
    mov rsi, r13
    xor edx, edx
    call g_utf8_validate@PLT
    test eax, eax
    jz .Lconfig_close
    lea rdi, [rsp+160]
    mov rsi, r13
    call g_strndup@PLT
    mov rbx, rax
.Lconfig_close:
    mov edi, r12d
    call close@PLT
.Lconfig_done:
    mov rax, rbx
    add rsp, 16560
    pop r13
    pop r12
    pop rbx
.Lconfig_return:
    ret

/* Normalize a borrowed absolute path lexically; do NOT resolve links into
 * new watch roots. Reject a filesystem root, hidden leaf or parent traversal. */
.Lnormalize:
    push rbx
    mov rbx, rdi
    test rdi, rdi
    jz .Linvalid
    cmp byte ptr [rdi], '/'
    jne .Linvalid
    mov esi, 4096
    call strnlen@PLT
    cmp eax, 4096
    jae .Linvalid
    mov rdi, rbx
    mov rsi, rax
    xor edx, edx
    call g_utf8_validate@PLT
    test eax, eax
    jz .Linvalid
    mov rdi, rbx
    lea rsi, [rip+.Lparent]
    call strstr@PLT
    test rax, rax
    jnz .Linvalid
    mov rdi, rbx
    lea rsi, [rip+.Lparentend]
    call g_str_has_suffix@PLT
    test eax, eax
    jnz .Linvalid
    mov rdi, rbx
    xor esi, esi
    call g_canonicalize_filename@PLT
    mov rbx, rax
    mov rdi, rax
    mov esi, '/'
    call strrchr@PLT
    cmp byte ptr [rax+1], 0
    je .Lreject_root
    cmp byte ptr [rax+1], '.'
    je .Lreject_root
    mov rax, rbx
    pop rbx
    ret
.Lreject_root:
    mov rdi, rbx
    call g_free@PLT
.Linvalid:
    xor eax, eax
    pop rbx
    ret

/* Parse one user-dirs.dirs assignment in place. Handle the literal $HOME/
 * prefix and quoted paths, never expand or execute shell expressions. */
.Ldownload_line:
    push rbx
    push r12
    push r13
    mov r12, rsi                    /* HOME, nullable */
    mov rbx, rdi
    mov esi, '='
    call strchr@PLT
    test rax, rax
    jz .Lbad_line
    mov byte ptr [rax], 0
    lea r13, [rax+1]
    mov rdi, rbx
    call g_strchug@PLT
    mov rdi, rax
    call g_strchomp@PLT
    mov rdi, rax
    lea rsi, [rip+.Ldownload_key]
    call strcmp@PLT
    test eax, eax
    jnz .Lbad_line
    mov rdi, r13
    call g_strchug@PLT
    cmp byte ptr [rax], '"'
    jne .Lbad_line
    lea rbx, [rax+1]
    mov rsi, rbx
    mov rdi, rbx
.Lunquote:
    lodsb
    test al, al
    jz .Lbad_line
    cmp al, '"'
    je .Lquoted
    cmp al, 92
    jne 1f
    lodsb
    test al, al
    jz .Lbad_line
1:  stosb
    jmp .Lunquote
.Lquoted:
    mov byte ptr [rdi], 0
    mov rdi, rbx
    lea rsi, [rip+.Lhome_var]
    call g_str_has_prefix@PLT
    test eax, eax
    jz .Ldownload_abs
    test r12, r12
    jz .Lbad_line
    mov rdi, r12
    lea rsi, [rbx+6]
    call .Ljoin
    mov r13, rax
    mov rdi, rax
    call .Lnormalize
    mov rbx, rax
    mov rdi, r13
    call g_free@PLT
    jmp .Lnot_home
.Ldownload_abs:
    mov rdi, rbx
    call .Lnormalize
    mov rbx, rax
.Lnot_home:
    mov rdi, rbx
    mov rsi, r12
    call g_strcmp0@PLT
    test eax, eax
    jne .Lline_out
    mov rdi, rbx                    /* XDG disabled: folder is HOME itself */
    call g_free@PLT
.Lbad_line:
    xor ebx, ebx
.Lline_out:
    mov rax, rbx
    pop r13
    pop r12
    pop rbx
    ret

.globl downloads_dir
.type downloads_dir,@function
downloads_dir:
    push rbx
    push r12
    push r13
    lea rdi, [rip+.Lhome]
    call .Lenv_abs
    mov r12, rax
    lea rdi, [rip+.Lconfig]
    lea rsi, [rip+.Luserdirs]
    lea rdx, [rip+.Ldotconfig]
    call .Lconfig_name
    call .Lread_config
    test rax, rax
    jz .Ldefault_download
    mov r13, rax
    mov rdi, rax
    lea rsi, [rip+.Lnewline]
    call .Ldownload_lines
    mov rbx, rax
    mov rdi, r13
    call g_free@PLT
    mov rax, rbx
    test rax, rax
    jnz .Ldownloads_out
.Ldefault_download:
    test r12, r12
    jz .Lno_download
    mov rdi, r12
    lea rsi, [rip+.Ldownload]
    call .Ljoin
    jmp .Ldownloads_out
.Lno_download:
    lea rdi, [rip+.Lempty]
    call g_strdup@PLT
.Ldownloads_out:
    pop r13
    pop r12
    pop rbx
    ret
.size downloads_dir,.-downloads_dir

/* Caller retains config text and HOME in r12. strtok_r's state is local. */
.Ldownload_lines:
    sub rsp, 8
    mov rdx, rsp
.Llines:
    call strtok_r@PLT
    test rax, rax
    jz .Llines_done
    mov rdi, rax
    mov rsi, r12
    call .Ldownload_line
    test rax, rax
    jnz .Llines_done
    xor edi, edi
    lea rsi, [rip+.Lnewline]
    mov rdx, rsp
    jmp .Llines
.Llines_done:
    add rsp, 8
    ret

/* A valid absolute pointer takes precedence even before the directory exists. */
.Lcatalogue_root:
    push rbx
    lea rdi, [rip+.Ldata]
    lea rsi, [rip+.Lpointer]
    lea rdx, [rip+.Llocal]
    call .Lconfig_name
    call .Lread_config
    test rax, rax
    jz .Lcatalogue_default
    mov rbx, rax
    mov rdi, rax
    call strlen@PLT
.Lstrip_crlf:
    test rax, rax
    jz .Ltrimmed
    mov cl, [rbx+rax-1]
    cmp cl, 10
    je 1f
    cmp cl, 13
    jne .Ltrimmed
1:  dec rax
    jmp .Lstrip_crlf
.Ltrimmed:
    mov byte ptr [rbx+rax], 0
    mov rdi, rbx
    call .Lnormalize
    mov rdi, rbx
    mov rbx, rax
    call g_free@PLT
    mov rax, rbx
    test rax, rax
    jnz .Lcatalogue_out
.Lcatalogue_default:
    call downloads_dir
    mov rbx, rax
    xor eax, eax
    cmp byte ptr [rbx], '/'
    jne 1f
    mov rdi, rbx
    lea rsi, [rip+.Larchive]
    call .Ljoin
1:  mov rdi, rbx
    mov rbx, rax
    call g_free@PLT
    mov rax, rbx
.Lcatalogue_out:
    pop rbx
    ret

/* Open a path without traversing symlinks. Linux 5.6+ provides atomic
 * component checks. On older kernels compare against realpath before open. */
.Lchecked_open:
    mov rdx, rsi
    mov rsi, rdi
    mov edi, -100                  /* AT_FDCWD */
    mov r10d, 24
    mov eax, 437                   /* __NR_openat2 */
    syscall
    cmp rax, -38                   /* ENOSYS */
    je .Llegacy_open
    ret
.Llegacy_open:
    push rbx
    push r12
    push r13
    mov rbx, rsi
    mov r12, rdx
    mov rdi, rsi
    xor esi, esi
    call realpath@PLT
    test rax, rax
    jz .Llegacy_reject
    mov r13, rax
    mov rdi, rax
    mov rsi, rbx
    call strcmp@PLT
    mov rdi, r13
    mov r13d, eax
    call free@PLT
    test r13d, r13d
    jnz .Llegacy_reject
    mov rdi, rbx
    mov esi, [r12]
    or esi, 0x20000                 /* O_NOFOLLOW */
    xor eax, eax
    call open@PLT
    jmp .Llegacy_done
.Llegacy_reject:
    mov eax, -1
.Llegacy_done:
    pop r13
    pop r12
    pop rbx
    ret

/* A nonzero token always refers to a regular file. Also used just before
 * db_enter to invalidate a result replaced during parsing or handoff. */
.Lchecked_stamp:
    push rbx
    push r12
    push r13
    sub rsp, 144
    mov rbx, rdi
    xor r13d, r13d
    lea rsi, [rip+.Lfile_how]
    call .Lchecked_open
    test eax, eax
    js .Lstamped
    mov r12d, eax
    mov edi, eax
    mov rsi, rsp
    call fstat@PLT
    test eax, eax
    jnz .Lstamp_close
    mov eax, [rsp+24]
    and eax, 0xf000
    cmp eax, 0x8000
    jne .Lstamp_close
    mov rdi, rbx
    call file_stamp@PLT
    mov r13, rax
.Lstamp_close:
    mov edi, r12d
    call close@PLT
.Lstamped:
    mov rax, r13
    add rsp, 144
    pop r13
    pop r12
    pop rbx
    ret

/* rdi = UTF-8 leaf or complete path; esi = admit plain text too. */
.Lsupported:
    push rbx
    push r12
    push r13
    mov r12d, esi
    mov esi, '.'
    call strrchr@PLT
    test rax, rax
    jz .Lunsupported
    mov rbx, rax
    mov rdi, rax
    lea rsi, [rip+.Lepub]
    call g_ascii_strcasecmp@PLT
    test eax, eax
    jz .Lsupported_yes
    test r12d, r12d
    jz .Lunsupported
    mov rdi, rbx
    lea rsi, [rip+.Ltxt]
    call g_ascii_strcasecmp@PLT
    test eax, eax
    jnz .Lunsupported
.Lsupported_yes:
    mov eax, 1
    jmp .Lsupported_out
.Lunsupported:
    xor eax, eax
.Lsupported_out:
    pop r13
    pop r12
    pop rbx
    ret

/* Charge the entire path plus collection overhead. A maliciously large
 * directory cannot grow the path tables unboundedly. */
.Lcharge:
    sub rsp, 8
    call strlen@PLT
    add rsp, 8
    cmp rax, 4096
    jae .Ltoo_long
    add eax, 256
    cmp dword ptr [rip+.Lbudget], eax
    jb .Lfull
    sub [rip+.Lbudget], eax
    ret
.Lfull:
    mov dword ptr [rip+.Lbudget], 0
.Ltoo_long:
    add dword ptr [rip+.Lunreadable], 1
    xor eax, eax
    ret

/* Consume path; GTree gives deterministic ordering and deduplicates paths
 * also found under a nested root, the catalogue, or a backfill row. */
.Lcandidate:
    push rbx
    mov rbx, rdi
    call .Lcharge
    test eax, eax
    jz .Ldrop_path
    mov rdi, [rip+.Lfiles]
    mov rsi, rbx
    mov edx, 1
    pop rbx
    jmp g_tree_replace@PLT
.Ldrop_path:
    mov rdi, rbx
    pop rbx
    jmp g_free@PLT

/* DFS of a normalized directory. rdi borrowed path, esi depth, edx plain.
 * Visit a nested explicit root again only when it extends the depth bound.
 * Process all explicit roots before the EPUB-only catalogue. */
.Lwalk:
    cmp esi, MAX_DEPTH
    ja .Lwalk_return
    cmp dword ptr [rip+.Lcancel], 0
    jne .Lwalk_return
    cmp dword ptr [rip+.Lbudget], 0
    je .Lwalk_return
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 160
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    mov rdi, [rip+.Lvisited]
    mov rsi, rbx
    call g_hash_table_lookup@PLT
    test rax, rax
    jz 1f
    dec eax
    cmp eax, r12d
    jbe .Lwalk_done
1:  mov rdi, rbx
    call .Lcharge
    test eax, eax
    jz .Lwalk_done
    mov rdi, rbx
    call g_strdup@PLT
    mov rdi, [rip+.Lvisited]
    mov rsi, rax
    lea edx, [r12+1]
    call g_hash_table_replace@PLT
    mov rdi, rbx
    lea rsi, [rip+.Ldir_how]
    call .Lchecked_open
    test eax, eax
    js .Lwalk_done
    mov dword ptr [rsp+144], eax
    mov edi, eax
    call fdopendir@PLT
    test rax, rax
    jnz 1f
    mov edi, [rsp+144]
    call close@PLT
    jmp .Lwalk_done
1:  mov r14, rax
.Lread_dir:
    cmp dword ptr [rip+.Lcancel], 0
    jne .Lwalk_close
    cmp dword ptr [rip+.Lbudget], 0
    je .Lwalk_close
    mov rdi, r14
    call readdir@PLT
    test rax, rax
    jz .Lwalk_close
    lea r15, [rax+19]               /* Linux x86-64 dirent.d_name */
    cmp byte ptr [r15], '.'
    je .Lread_dir
    movzx eax, byte ptr [rax+18]    /* d_type */
    test eax, eax
    jnz .Ldir_type
    mov edi, [rsp+144]              /* DT_UNKNOWN on some filesystems */
    mov rsi, r15
    mov rdx, rsp
    mov ecx, 0x100                  /* AT_SYMLINK_NOFOLLOW */
    call fstatat@PLT
    test eax, eax
    jnz .Lread_dir
    mov eax, [rsp+24]
    shr eax, 12
    and eax, 15
.Ldir_type:
    mov [rsp+148], eax
    cmp eax, 4                      /* DT_DIR */
    je .Lcheck_leaf
    cmp eax, 8                      /* DT_REG */
    jne .Lread_dir
    mov rdi, r15
    mov esi, r13d
    call .Lsupported
    test eax, eax
    jz .Lread_dir
.Lcheck_leaf:
    mov rdi, r15
    mov rsi, -1
    xor edx, edx
    call g_utf8_validate@PLT
    test eax, eax
    jz .Lread_dir
    mov rdi, rbx
    mov rsi, r15
    call .Ljoin
    mov rdi, rax
    cmp dword ptr [rsp+148], 4
    je .Ldescend
    call .Lcandidate
    jmp .Lread_dir
.Ldescend:
    mov r15, rdi
    lea esi, [r12+1]
    mov edx, r13d
    call .Lwalk
    mov rdi, r15
    call g_free@PLT
    jmp .Lread_dir
.Lwalk_close:
    mov rdi, r14
    call closedir@PLT
.Lwalk_done:
    add rsp, 160
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
.Lwalk_return:
    ret

.Ldrop_packet:
    lea rax, [rip+.Lend]
    cmp rdi, rax
    je .Lpacket_done
    push rbx
    mov rbx, rdi
    mov rdi, [rbx+PK_BOOK]
    call book_free@PLT
    mov rdi, [rbx+PK_THUMB]
    call g_free@PLT
    mov rdi, rbx
    pop rbx
    jmp g_free@PLT
.Lpacket_done:
    ret

/* The worker has no access to live volumes, marks, the UI book, or SQLite.
 * Only the completion sentinel is sent after cancellation. */
.type .Lworker,@function
.Lworker:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, [rip+.Lfolders]
    xor r12d, r12d
.Lroot_loop:
    cmp dword ptr [rip+.Lcancel], 0
    jne .Lworker_finish
    cmp r12d, [rbx+PA_LEN]
    jae .Lafter_roots
    mov rax, [rbx+PA_DATA]
    mov rdi, [rax+r12*8]
    call .Lnormalize
    test rax, rax
    jz .Lroot_next
    mov r13, rax
    mov rdi, rax
    xor esi, esi
    mov edx, 1
    call .Lwalk
    mov rdi, r13
    call g_free@PLT
.Lroot_next:
    inc r12d
    jmp .Lroot_loop
.Lafter_roots:
    cmp dword ptr [rip+.Lcatalogue], 0
    je .Lfile_list
    call .Lcatalogue_root
    test rax, rax
    jz .Lfile_list
    mov r13, rax
    mov rdi, rax
    xor esi, esi
    xor edx, edx
    call .Lwalk
    mov rdi, r13
    call g_free@PLT
.Lfile_list:
    mov rdi, [rip+.Lfiles]
    call g_tree_node_first@PLT
.Lfile_loop:
    test rax, rax
    jz .Lworker_finish
    cmp dword ptr [rip+.Lcancel], 0
    jne .Lworker_finish
    mov rbx, rax
    mov rdi, rax
    call g_tree_node_key@PLT
    mov r12, rax
    mov rdi, rax
    call .Lchecked_stamp
    test rax, rax
    jz .Lfile_next
    mov r13, rax
    mov rdi, [rip+.Lknown]
    mov rsi, r12
    call g_hash_table_lookup@PLT
    cmp rax, r13
    je .Lfile_next
    mov rdi, [rip+.Lbad]
    mov rsi, r12
    call g_hash_table_lookup@PLT
    cmp rax, r13
    je .Lfile_failed
    mov rdi, r12
    call book_open@PLT
    test rax, rax
    jz .Lfile_failed
    mov r14, rax
    cmp dword ptr [rip+.Lcancel], 0
    jne .Ldrop_book
    mov rdi, [r14+B_COVER]
    call thumb_save@PLT
    mov r15, rax
    /* Block without polling even if a modal UI pauses scan_tick. A cancel
     * returns a permit as well, so shutdown can always join this worker. */
    mov rdi, [rip+.Lpermit]
    call g_async_queue_pop@PLT
    cmp dword ptr [rip+.Lcancel], 0
    jne .Ldrop_thumbnail
    mov edi, PK_SIZE
    call g_malloc@PLT
    mov [rax+PK_BOOK], r14
    mov [rax+PK_THUMB], r15
    mov [rax+PK_STAMP], r13
    mov rdi, [rip+.Lqueue]
    mov rsi, rax
    call g_async_queue_push@PLT
    /* One outstanding packet only. Wake the UI to return its permit
     * without waiting for the ordinary 40 ms housekeeping timeout. */
    call tty_wake_worker
    jmp .Lfile_next
.Lfile_failed:
    /* Retain only failures still present in this pass. A new stamp retries. */
    add dword ptr [rip+.Lunreadable], 1
    mov rdi, r12
    call g_strdup@PLT
    mov rdi, [rip+.Lnew_bad]
    mov rsi, rax
    mov rdx, r13
    call g_hash_table_insert@PLT
.Lfile_next:
    mov rdi, rbx
    call g_tree_node_next@PLT
    jmp .Lfile_loop
.Ldrop_thumbnail:
    mov rdi, r15
    call g_free@PLT
.Ldrop_book:
    mov rdi, r14
    call book_free@PLT
.Lworker_finish:
    call .Ldrop_paths
    mov rdi, [rip+.Lqueue]
    lea rsi, [rip+.Lend]
    call g_async_queue_push@PLT
    xor eax, eax
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size .Lworker,.-.Lworker

/* Main-thread functions below. All hash keys are owned UTF-8 strings. */
.Lmap:
    mov rdi, [rip+g_str_hash@GOTPCREL]
    mov rsi, [rip+g_str_equal@GOTPCREL]
    mov rdx, [rip+g_free@GOTPCREL]
    xor ecx, ecx
    jmp g_hash_table_new_full@PLT

/* Snapshot row identity tokens. Old standalone rows without a stamp need a
 * one-time backfill even when no folders were configured. A hidden history
 * for a replaced book must not override the live row's stamp. */
.Lsnapshot:
    push rbx
    push r12
    push r13
    mov eax, [rip+prefs+T_CATALOG]
    mov [rip+.Lcatalogue], eax
    mov rdi, [rip+g_free@GOTPCREL]
    call g_ptr_array_new_with_free_func@PLT
    mov [rip+.Lfolders], rax
    mov rbx, [rip+roots]
    test rbx, rbx
    jz .Lrows
    xor r12d, r12d
.Lcopy_root:
    cmp r12d, [rbx+PA_LEN]
    jae .Lrows
    mov rax, [rbx+PA_DATA]
    mov rdi, [rax+r12*8]
    call g_strdup@PLT
    mov rdi, [rip+.Lfolders]
    mov rsi, rax
    call g_ptr_array_add@PLT
    inc r12d
    jmp .Lcopy_root
.Lrows:
    mov rbx, [rip+volumes]
    test rbx, rbx
    jz .Lsnapshot_done
    xor r12d, r12d
.Lcopy_row:
    cmp r12d, [rbx+PA_LEN]
    jae .Lsnapshot_done
    mov rax, [rbx+PA_DATA]
    mov r13, [rax+r12*8]
    inc r12d
    test r13, r13
    jz .Lcopy_row
    mov rsi, [r13+V_PATH]
    test rsi, rsi
    jz .Lcopy_row
    cmp qword ptr [r13+V_STAMP], 0
    je .Lbackfill
    cmp dword ptr [r13+V_HIDE], 0
    je .Lput_stamp
    mov rdi, [rip+.Lknown]
    call g_hash_table_contains@PLT
    test eax, eax
    jnz .Lcopy_row
.Lput_stamp:
    mov rdi, [r13+V_PATH]
    call g_strdup@PLT
    mov rdi, [rip+.Lknown]
    mov rsi, rax
    mov rdx, [r13+V_STAMP]
    call g_hash_table_replace@PLT
    jmp .Lcopy_row
.Lbackfill:
    cmp dword ptr [r13+V_HIDE], 0
    jne .Lcopy_row
    mov rdi, rsi
    mov esi, 1
    call .Lsupported
    test eax, eax
    jz .Lcopy_row
    mov rdi, [r13+V_PATH]
    call .Lnormalize
    test rax, rax
    jz .Lcopy_row
    mov rdi, rax
    call .Lcandidate
    jmp .Lcopy_row
.Lsnapshot_done:
    pop r13
    pop r12
    pop rbx
    ret

/* Destroy potentially large path tables on the worker, before signalling
 * completion. A published Book has its own copy of the path. */
.Ldrop_paths:
    sub rsp, 8
    mov rdi, [rip+.Lknown]
    call g_hash_table_unref@PLT
    mov rdi, [rip+.Lvisited]
    call g_hash_table_unref@PLT
    mov rdi, [rip+.Lfiles]
    add rsp, 8
    jmp g_tree_unref@PLT

/* Release pass state only after joining. An unconsumed packet (e.g. quit)
 * is freed by the async queue destroy notify, never committed implicitly. */
.Lrelease_pass:
    sub rsp, 8
    mov rdi, [rip+.Lqueue]
    call g_async_queue_unref@PLT
    mov rdi, [rip+.Lpermit]
    call g_async_queue_unref@PLT
    mov rdi, [rip+.Lfolders]
    call g_ptr_array_unref@PLT
    mov rdi, [rip+.Lnew_bad]
    call g_hash_table_unref@PLT
    mov qword ptr [rip+.Lthread], 0
    add rsp, 8
    ret

.Lschedule:
    mov qword ptr [rip+.Lnext_poll], 0
    cmp dword ptr [rip+.Lcatalogue], 0
    jne 1f
    mov rax, [rip+.Lfolders]
    cmp dword ptr [rax+PA_LEN], 0
    je 2f
1:  sub rsp, 8
    call g_get_monotonic_time@PLT
    add rsp, 8
    add rax, POLL_US
    mov [rip+.Lnext_poll], rax
2:  ret

/* edi = explicit/startup pass. Automatic polls stay quiet when idle. */
.Llaunch:
    sub rsp, 8
    mov [rip+.Lmanual], edi
    mov dword ptr [rip+.Lpending], 0
    mov dword ptr [rip+.Lcancel], 0
    mov dword ptr [rip+.Lindexed], 0
    mov dword ptr [rip+.Lwrite_errors], 0
    mov dword ptr [rip+.Lunreadable], 0
    mov dword ptr [rip+.Lbudget], PATH_BUDGET
    cmp qword ptr [rip+.Lbad], 0
    jne 1f
    call .Lmap
    mov [rip+.Lbad], rax
1:  call .Lmap
    mov [rip+.Lnew_bad], rax
    call .Lmap
    mov [rip+.Lknown], rax
    call .Lmap
    mov [rip+.Lvisited], rax
    mov rdi, [rip+g_strcmp0@GOTPCREL]
    xor esi, esi
    mov rdx, [rip+g_free@GOTPCREL]
    xor ecx, ecx
    call g_tree_new_full@PLT
    mov [rip+.Lfiles], rax
    lea rdi, [rip+.Ldrop_packet]
    call g_async_queue_new_full@PLT
    mov [rip+.Lqueue], rax
    call g_async_queue_new@PLT
    mov [rip+.Lpermit], rax
    call .Lgrant
    call .Lsnapshot
    lea rdi, [rip+.Lworker_name]
    lea rsi, [rip+.Lworker]
    xor edx, edx
    xor ecx, ecx
    call g_thread_try_new@PLT
    mov [rip+.Lthread], rax
    test rax, rax
    jnz 2f
    call .Ldrop_paths
    call .Lschedule
    call .Lrelease_pass
    lea rdi, [rip+.Linfo]
    lea rsi, [rip+.Lunavailable]
    mov edx, 256
    call g_strlcpy@PLT
    mov eax, 1
    jmp 3f
2:  mov eax, [rip+.Lmanual]
3:  add rsp, 8
    ret

.Lcancel_pass:
    cmp dword ptr [rip+.Lcancel], 0
    jne 1f
    mov dword ptr [rip+.Lcancel], 1
    cmp qword ptr [rip+.Lthread], 0
    jne .Lgrant
1:  ret
.Lgrant:
    mov rdi, [rip+.Lpermit]
    lea rsi, [rip+.Lend]
    jmp g_async_queue_push@PLT

.globl scan_start
.type scan_start,@function
scan_start:
    cmp dword ptr [rip+.Lactive], 0
    jne scan_request
    mov dword ptr [rip+.Lactive], 1
    sub rsp, 8
    call scan_request
    add rsp, 8
    mov edi, 1
    jmp .Llaunch
.size scan_start,.-scan_start

.globl scan_request
.type scan_request,@function
scan_request:
    sub rsp, 8
    call .Lcancel_pass
    add rsp, 8
    mov dword ptr [rip+.Lpending], 1
    lea rdi, [rip+.Linfo]
    lea rsi, [rip+.Lscanning]
    mov edx, 256
    jmp g_strlcpy@PLT
.size scan_request,.-scan_request

/* Only the main thread applies results. Never replace the active Book*, even
 * if its old path now names a different edition. db_enter handles identity. */
.globl scan_tick
.type scan_tick,@function
scan_tick:
    push rbx
    push r12
    push r13
    xor ebx, ebx                    /* redraw */
    xor r12d, r12d                  /* attempted commits in this tick */
    cmp dword ptr [rip+.Lactive], 0
    je .Ltick_out
    cmp qword ptr [rip+.Lthread], 0
    je .Ltick_idle
.Ldrain:
    mov rdi, [rip+.Lqueue]
    call g_async_queue_try_pop@PLT
    test rax, rax
    jz .Ltick_out
    lea rdx, [rip+.Lend]
    cmp rax, rdx
    je .Lcomplete
    mov r13, rax
    call .Lgrant
    cmp dword ptr [rip+.Lcancel], 0
    jne .Lconsume
    mov rax, [r13+PK_BOOK]
    mov rdi, [rax+B_PATH]
    call .Lchecked_stamp
    cmp rax, [r13+PK_STAMP]
    jne .Lconsume
    mov rdi, [r13+PK_BOOK]
    mov rsi, [r13+PK_THUMB]
    xor edx, edx
    call db_enter@PLT
    inc r12d                        /* save_state reports storage failures */
    mov ebx, 1
    test rax, rax
    jz .Lwrite_error
    add dword ptr [rip+.Lindexed], 1
    jmp .Lconsume
.Lwrite_error:
    add dword ptr [rip+.Lwrite_errors], 1
.Lconsume:
    mov rdi, r13
    call .Ldrop_packet
    cmp r12d, 4
    jb .Ldrain
    jmp .Ltick_out
.Lcomplete:
    mov rdi, [rip+.Lthread]
    call g_thread_join@PLT
    cmp dword ptr [rip+.Lcancel], 0
    jne .Lcancelled
    mov rax, [rip+.Lbad]
    mov rdx, [rip+.Lnew_bad]
    mov [rip+.Lbad], rdx
    mov [rip+.Lnew_bad], rax
    call .Lschedule
    call .Lrelease_pass
    mov r8d, [rip+.Lunreadable]
    add r8d, [rip+.Lwrite_errors]
    mov ecx, [rip+.Lindexed]
    cmp dword ptr [rip+.Lmanual], 0
    jne .Lsummary_update
    test ecx, ecx
    jnz .Lsummary_update
    cmp r8d, [rip+.Llast_bad]
    je .Ltick_out
.Lsummary_update:
    mov [rip+.Llast_bad], r8d
    lea rdi, [rip+.Linfo]
    mov esi, 256
    lea rdx, [rip+.Lsummary]
    xor eax, eax
    call snprintf@PLT
    mov ebx, 1
    jmp .Ltick_out
.Lcancelled:
    call .Lrelease_pass
.Ltick_idle:
    mov edi, [rip+.Lpending]
    test edi, edi
    jnz .Ltick_launch
    cmp qword ptr [rip+.Lnext_poll], 0
    je .Ltick_out
    call g_get_monotonic_time@PLT
    cmp rax, [rip+.Lnext_poll]
    jl .Ltick_out
    xor edi, edi
.Ltick_launch:
    call .Llaunch
    or ebx, eax
.Ltick_out:
    test r12d, r12d
    jz 1f
    call save_state@PLT
1:  mov eax, ebx
    pop r13
    pop r12
    pop rbx
    ret
.size scan_tick,.-scan_tick

.globl scan_stop
.type scan_stop,@function
scan_stop:
    sub rsp, 8
    call .Lcancel_pass
    mov dword ptr [rip+.Lactive], 0
    mov dword ptr [rip+.Lpending], 0
    mov rdi, [rip+.Lthread]
    test rdi, rdi
    jz 1f
    call g_thread_join@PLT
    call .Lrelease_pass
1:  mov rdi, [rip+.Lbad]
    test rdi, rdi
    jz 2f
    call g_hash_table_unref@PLT
    mov qword ptr [rip+.Lbad], 0
2:  mov byte ptr [rip+.Linfo], 0
    add rsp, 8
    ret
.size scan_stop,.-scan_stop
