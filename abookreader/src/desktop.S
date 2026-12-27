#include "abi.inc"
#include <unicode/uvernum.h>

/* All jobs belong to the UI thread. No child inherits the reader's terminal,
 * library, or book descriptors. An opener can become a long-lived GUI program.
 * Only the clipboard helper is subject to a deadline. */
.equ COPY,     1
.equ LOOKUP,   2
.equ REVEAL,   3
.equ VIEWER,   4
.equ STOPPING, 5
.equ J_PID,    0
.equ J_KIND,   4
.equ J_UNTIL,  8
.equ J_SIZE,  16
.equ JOBS,    16
.equ MAX_COPY, 65536

.bss
.balign 16
.Ljobs: .zero JOBS * J_SIZE
.Ljobs_end:

.section .rodata
.Lpath_env:   .asciz "PATH"
.Lnull:       .asciz "/dev/null"
.Lwl:         .asciz "wl-copy"
.Lxdg:        .asciz "xdg-open"
.Lgio:        .asciz "gio"
.Lopen:       .asciz "open"
.Lwait_name:  .asciz "reader-wait"
.Losc_start:  .asciz "\033]52;c;"
.Losc_end:    .asciz "\007"
.Lhex:        .ascii "0123456789ABCDEF"
.Lwiki:       .ascii "https://en.wiktionary.org/wiki/"
.equ WIKI_LEN, . - .Lwiki
.Lempty:      .asciz "No text selected"
.Ltoo_big:    .asciz "Selection too large for clipboard"
.Lcopying:    .asciz "Copying…"
.Lcopied:     .asciz "Copied to clipboard"
.Lsent:       .asciz "Sent to terminal clipboard"
.Lcopy_fail:  .asciz "Copy failed · Clipboard unavailable"
.Ltimeout:    .asciz "Copy failed · Clipboard did not respond"
.Lword_none:  .asciz "Select a word first"
.Lword_big:   .asciz "Word too long for lookup"
.Lword_fail:  .asciz "Could not open Wiktionary"
.Lno_parent:  .asciz "No containing folder"
.Lno_dir:     .asciz "Folder unavailable"
.Ldir_fail:   .asciz "Could not open folder"
.Lxdg_fail:   .asciz "Could not start xdg-open"
.Lview_ok:    .asciz "Opened in image viewer"
.Lno_image:   .asciz "Image unavailable"
.Lno_cache:   .asciz "Could not cache image"
.Lgio_fail:   .asciz "Could not start the desktop image viewer with gio"
.Lview_fail:  .asciz "Desktop image viewer failed to open"

.text
/* int spawn(int kind, const char *target, int input_fd)
 * Owns input_fd (or -1). The GNU spawn ABI on Linux/AMD64 has an 80-byte
 * actions object and 336-byte attributes. Use only the libc accessors. */
.equ ACTIONS, 0
.equ ATTR,   80
.equ ARGV,  416
.equ PID,   448
.equ SIGSET,464
.equ FRAME, 592
.Lspawn:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, FRAME
    mov r12d, edi
    mov r13, rsi
    mov r14d, edx
    xor r15d, r15d
    lea rbx, [rip+.Ljobs]
    lea rax, [rip+.Ljobs_end]
.Lslot:
    cmp dword ptr [rbx+J_PID], 0
    je .Lslot_free
    add rbx, J_SIZE
    cmp rbx, rax
    jne .Lslot
    jmp .Lspawn_out
.Lslot_free:
    /* With PATH absent, posix_spawnp would silently try a system default. */
    lea rdi, [rip+.Lpath_env]
    call getenv@PLT
    test rax, rax
    jz .Lspawn_out
    cmp byte ptr [rax], 0
    je .Lspawn_out

    mov qword ptr [rsp+ARGV+24], 0
    mov qword ptr [rsp+ARGV+16], 0
    mov [rsp+ARGV+8], r13
    lea rax, [rip+.Lwl]
    cmp r12d, COPY
    je .Largs_ready
    lea rax, [rip+.Lxdg]
    cmp r12d, VIEWER
    jne .Largs_ready
    mov [rsp+ARGV+16], r13
    lea rax, [rip+.Lopen]
    mov [rsp+ARGV+8], rax
    lea rax, [rip+.Lgio]
.Largs_ready:
    mov [rsp+ARGV], rax
    lea rdi, [rsp+ACTIONS]
    call posix_spawn_file_actions_init@PLT
    test eax, eax
    jnz .Lspawn_out
    lea rdi, [rsp+ACTIONS]
    test r14d, r14d
    js .Lnull_stdin
    mov esi, r14d
    xor edx, edx
    call posix_spawn_file_actions_adddup2@PLT
    jmp .Lcheck_stdin
.Lnull_stdin:
    xor esi, esi
    lea rdx, [rip+.Lnull]
    xor ecx, ecx
    xor r8d, r8d
    call posix_spawn_file_actions_addopen@PLT
.Lcheck_stdin:
    test eax, eax
    jnz .Ldestroy_actions
    lea rdi, [rsp+ACTIONS]
    mov esi, 1
    lea rdx, [rip+.Lnull]
    mov ecx, 1                          /* O_WRONLY */
    xor r8d, r8d
    call posix_spawn_file_actions_addopen@PLT
    test eax, eax
    jnz .Ldestroy_actions
    lea rdi, [rsp+ACTIONS]
    mov esi, 1
    mov edx, 2
    call posix_spawn_file_actions_adddup2@PLT
    test eax, eax
    jnz .Ldestroy_actions
    lea rdi, [rsp+ACTIONS]
    mov esi, 3
    call posix_spawn_file_actions_addclosefrom_np@PLT
    test eax, eax
    jnz .Ldestroy_actions
    lea rdi, [rsp+ATTR]
    call posix_spawnattr_init@PLT
    test eax, eax
    jnz .Ldestroy_actions
    /* A parent that ignores SIGPIPE should not impose that disposition
     * on an unrelated browser, viewer or clipboard process. */
    lea rdi, [rsp+SIGSET]
    call sigemptyset@PLT
    lea rdi, [rsp+SIGSET]
    mov esi, 13                         /* SIGPIPE */
    call sigaddset@PLT
    lea rdi, [rsp+ATTR]
    lea rsi, [rsp+SIGSET]
    call posix_spawnattr_setsigdefault@PLT
    test eax, eax
    jnz .Ldestroy_attr
    lea rdi, [rsp+ATTR]
    mov esi, 0x84                       /* POSIX_SPAWN_SETSID | SETSIGDEF */
    call posix_spawnattr_setflags@PLT
    test eax, eax
    jnz .Ldestroy_attr
    lea rdi, [rsp+PID]
    mov rsi, [rsp+ARGV]
    lea rdx, [rsp+ACTIONS]
    lea rcx, [rsp+ATTR]
    lea r8, [rsp+ARGV]
    mov r9, [rip+environ@GOTPCREL]
    mov r9, [r9]
    call posix_spawnp@PLT
    test eax, eax
    jnz .Ldestroy_attr
    mov eax, [rsp+PID]
    mov [rbx+J_PID], eax
    mov [rbx+J_KIND], r12d
    mov r15d, 1
    cmp r12d, COPY
    jne .Ldestroy_attr
    call g_get_monotonic_time@PLT
    add rax, 3000000                     /* microseconds */
    mov [rbx+J_UNTIL], rax
.Ldestroy_attr:
    lea rdi, [rsp+ATTR]
    call posix_spawnattr_destroy@PLT
.Ldestroy_actions:
    lea rdi, [rsp+ACTIONS]
    call posix_spawn_file_actions_destroy@PLT
.Lspawn_out:
    test r14d, r14d
    js .Lspawn_done
    mov edi, r14d
    call close@PLT
.Lspawn_done:
    mov eax, r15d
    add rsp, FRAME
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* Check exactly one owned PID. Return raw exit status, -1 if running,
 * -2 if no longer waitable. Only shutdown/reaper threads may pass flags=0. */
.Lwait:
    push rbx
    push r12
    sub rsp, 8
    mov ebx, edi
    mov r12d, esi
.Lwait_again:
    mov edi, ebx
    mov rsi, rsp
    mov edx, r12d
    call waitpid@PLT
    test eax, eax
    jg .Lwait_status
    jz .Lwaiting
    call __errno_location@PLT
    cmp dword ptr [rax], 4             /* EINTR */
    je .Lwait_again
    mov eax, -2
    jmp .Lwait_out
.Lwaiting:
    mov eax, -1
    jmp .Lwait_out
.Lwait_status:
    mov eax, [rsp]
.Lwait_out:
    add rsp, 8
    pop r12
    pop rbx
    ret

.globl desktop_poll
.type desktop_poll, @function
desktop_poll:
    push rbx
    push r12
    push r13
    lea rbx, [rip+.Ljobs]
    lea r12, [rip+.Ljobs_end]
    xor r13d, r13d
.Lpoll_job:
    mov edi, [rbx+J_PID]
    test edi, edi
    jz .Lpoll_next
    mov esi, 1                         /* WNOHANG */
    call .Lwait
    mov ecx, [rbx+J_KIND]
    cmp eax, -1
    je .Lrunning
    mov dword ptr [rbx+J_PID], 0
    cmp ecx, STOPPING
    je .Lpoll_next
    test eax, eax
    jnz .Lfailed
    cmp ecx, COPY
    jne .Lpoll_next
    lea rdi, [rip+.Lcopied]
    jmp .Lpoll_notice
.Lfailed:
    lea rdi, [rip+.Lcopy_fail]
    cmp ecx, COPY
    je .Lpoll_notice
    lea rdi, [rip+.Lword_fail]
    cmp ecx, LOOKUP
    je .Lpoll_notice
    lea rdi, [rip+.Ldir_fail]
    cmp ecx, REVEAL
    je .Lpoll_notice
    lea rdi, [rip+.Lview_fail]
    jmp .Lpoll_notice
.Lrunning:
    cmp ecx, COPY
    jne .Lpoll_next
    call g_get_monotonic_time@PLT
    cmp rax, [rbx+J_UNTIL]
    jb .Lpoll_next
    /* The unreaped leader pins this private process group. Reap on a
     * subsequent poll rather than blocking the event loop in waitpid. */
    mov edi, [rbx+J_PID]
    neg edi
    mov esi, 9                         /* SIGKILL */
    call kill@PLT
    mov dword ptr [rbx+J_KIND], STOPPING
    lea rdi, [rip+.Ltimeout]
.Lpoll_notice:
    call notice@PLT
    mov r13d, 1
.Lpoll_next:
    add rbx, J_SIZE
    cmp rbx, r12
    jne .Lpoll_job
    mov eax, r13d
    pop r13
    pop r12
    pop rbx
    ret
.size desktop_poll, .-desktop_poll

/* A live GUI helper may outlast the reader. Reap it even if the process
 * continues after the UI closes; on process exit it is adopted by init. */
.Lreap_gui:
    sub rsp, 8
    xor esi, esi
    call .Lwait
    xor eax, eax
    add rsp, 8
    ret

.globl desktop_close
.type desktop_close, @function
desktop_close:
    push rbx
    push r12
    push r13
    lea rbx, [rip+.Ljobs]
    lea r12, [rip+.Ljobs_end]
.Lclose_job:
    mov r13d, [rbx+J_PID]
    test r13d, r13d
    jz .Lclose_next
    mov edi, r13d
    mov esi, 1
    call .Lwait
    cmp eax, -1
    jne .Lclose_clear
    cmp dword ptr [rbx+J_KIND], COPY
    je .Lclose_copy
    cmp dword ptr [rbx+J_KIND], STOPPING
    je .Lclose_copy
.Lclose_background:
    lea rdi, [rip+.Lwait_name]
    lea rsi, [rip+.Lreap_gui]
    mov edx, r13d
    xor ecx, ecx
    call g_thread_try_new@PLT
    test rax, rax
    jz .Lclose_next                   /* retain for polling if still alive */
    mov rdi, rax
    call g_thread_unref@PLT
    jmp .Lclose_clear
.Lclose_copy:
    mov edi, r13d
    neg edi
    mov esi, 9
    call kill@PLT
    test eax, eax
    jnz .Lclose_background              /* do not wait on an unsignaled child */
    mov edi, r13d
    xor esi, esi
    call .Lwait
.Lclose_clear:
    mov dword ptr [rbx+J_PID], 0
.Lclose_next:
    add rbx, J_SIZE
    cmp rbx, r12
    jne .Lclose_job
    pop r13
    pop r12
    pop rbx
    ret
.size desktop_close, .-desktop_close

/* Prepare stdin before spawning wl-copy. A local stream socket holds the
 * complete bounded selection followed by EOF. No write can block on a child
 * or raise SIGPIPE, and no clipboard data appears in argv or in a file. */
.Lcopy_input:
    push rbx
    push r12
    push r13
    sub rsp, 16
    mov r12, rdi
    mov r13, rsi
    mov edi, 1                         /* AF_UNIX */
    mov esi, 0x80001                   /* SOCK_CLOEXEC | SOCK_STREAM */
    xor edx, edx
    mov rcx, rsp
    call socketpair@PLT
    test eax, eax
    jnz .Linput_error
    mov dword ptr [rsp+8], MAX_COPY*2
    mov edi, [rsp+4]
    mov esi, 1                         /* SOL_SOCKET */
    mov edx, 7                         /* SO_SNDBUF */
    lea rcx, [rsp+8]
    mov r8d, 4
    call setsockopt@PLT
.Lsend_input:
    mov edi, [rsp+4]
    mov rsi, r12
    mov rdx, r13
    mov ecx, 0x4040                    /* MSG_NOSIGNAL | MSG_DONTWAIT */
    call send@PLT
    test rax, rax
    jg .Linput_sent
    je .Linput_end
    call __errno_location@PLT
    cmp dword ptr [rax], 4
    je .Lsend_input
    jmp .Linput_end
.Linput_sent:
    add r12, rax
    sub r13, rax
    jnz .Lsend_input
.Linput_end:
    mov edi, [rsp+4]
    call close@PLT
    mov eax, [rsp]
    test r13, r13
    jz .Linput_out
    mov edi, eax
    call close@PLT
.Linput_error:
    mov eax, -1
.Linput_out:
    add rsp, 16
    pop r13
    pop r12
    pop rbx
    ret

.globl desktop_copy
.type desktop_copy, @function
desktop_copy:
    test rdi, rdi
    jz .Lno_selection
    cmp byte ptr [rdi], 0
    je .Lno_selection
    push rbx
    push r12
    push r13
    sub rsp, 32
    mov rbx, rdi
    mov esi, MAX_COPY+1
    call strnlen@PLT
    lea rdi, [rip+.Ltoo_big]
    cmp rax, MAX_COPY
    ja .Lcopy_out
    mov r12, rax
    mov rdi, rbx
    mov rsi, rax
    call .Lcopy_input
    test eax, eax
    js .Losc
    mov edx, eax
    mov edi, COPY
    xor esi, esi
    call .Lspawn
    lea rdi, [rip+.Lcopying]
    test eax, eax
    jnz .Lcopy_out
.Losc:
    mov rdi, rbx
    mov rsi, r12
    call g_base64_encode@PLT
    mov rbx, rax
    lea rdi, [rip+.Losc_start]
    mov rsi, rax
    lea rdx, [rip+.Losc_end]
    xor ecx, ecx
    xor eax, eax
    call g_strconcat@PLT
    mov r12, rax
    mov rdi, rbx
    call g_free@PLT
    mov rdi, r12
    call strlen@PLT
    mov r13, rax
    mov rbx, r12
    /* A writable PTY may have room for only a few bytes. Keep the wire
     * contiguous with respect to frames, but never hang on a stopped PTY.
     * Restore stdout's flags before invoking any UI code. */
    mov edi, 1
    mov esi, 3                         /* F_GETFL */
    xor eax, eax
    call fcntl@PLT
    test eax, eax
    js .Losc_end_write
    mov [rsp+8], eax
    test eax, 0x800                    /* O_NONBLOCK */
    jnz .Losc_ready
    mov edx, eax
    or edx, 0x800
    mov edi, 1
    mov esi, 4                         /* F_SETFL */
    xor eax, eax
    call fcntl@PLT
    test eax, eax
    js .Losc_end_write
.Losc_ready:
    mov dword ptr [rsp], 1             /* pollfd: stdout, POLLOUT */
    mov dword ptr [rsp+4], 4
    call g_get_monotonic_time@PLT
    add rax, 20000                     /* at most one 20ms tick */
    mov [rsp+16], rax
.Losc_write:
    call g_get_monotonic_time@PLT
    cmp rax, [rsp+16]
    jae .Losc_restore
    mov rdi, rsp
    mov esi, 1
    mov edx, 1
    call poll@PLT
    test eax, eax
    js .Losc_errno
    jz .Losc_write
    cmp word ptr [rsp+6], 4
    jne .Losc_restore
    mov edi, 1
    mov rsi, rbx
    mov rdx, r13
    call write@PLT
    test rax, rax
    js .Losc_errno
    jz .Losc_restore
    add rbx, rax
    sub r13, rax
    jnz .Losc_write
    jmp .Losc_restore
.Losc_errno:
    call __errno_location@PLT
    cmp dword ptr [rax], 4
    je .Losc_write
    cmp dword ptr [rax], 11            /* EAGAIN */
    je .Losc_write
.Losc_restore:
    mov edx, [rsp+8]
    test edx, 0x800
    jnz .Losc_end_write
    mov edi, 1
    mov esi, 4
    xor eax, eax
    call fcntl@PLT
.Losc_end_write:
    mov rdi, r12
    call g_free@PLT
    lea rdi, [rip+.Lsent]
    test r13, r13
    jz .Lcopy_out
    lea rdi, [rip+.Lcopy_fail]
.Lcopy_out:
    add rsp, 32
    pop r13
    pop r12
    pop rbx
    jmp notice@PLT
.Lno_selection:
    lea rdi, [rip+.Lempty]
    jmp notice@PLT
.size desktop_copy, .-desktop_copy

/* Open an owned, absolute path or a URL constructed below. Launch success for
 * lookup/reveal clears the previous message, as in the Blood UI. */
.Lopen_target:
    push rbx
    push r12
    push r13
    mov ebx, edi
    mov r12, rsi
    mov edx, -1
    call .Lspawn
    mov r13d, eax
    mov rdi, r12
    call g_free@PLT
    lea rdi, [rip+.Lxdg_fail]
    cmp ebx, VIEWER
    jne .Lxdg_notice
    lea rdi, [rip+.Lgio_fail]
    test r13d, r13d
    jz .Lopen_out
    lea rdi, [rip+.Lview_ok]
    jmp .Lopen_out
.Lxdg_notice:
    test r13d, r13d
    jz .Lopen_out
    xor edi, edi
.Lopen_out:
    pop r13
    pop r12
    pop rbx
    jmp notice@PLT

.globl desktop_view
.type desktop_view, @function
desktop_view:
    test rdi, rdi
    jz .Limage_missing
    sub rsp, 8
    call art_export@PLT
    add rsp, 8
    test rax, rax
    jz .Lcache_missing
    cmp byte ptr [rax], '/'
    jne .Lcache_bad_path
    mov rsi, rax
    mov edi, VIEWER
    jmp .Lopen_target
.Lcache_bad_path:
    mov rdi, rax
    sub rsp, 8
    call g_free@PLT
    add rsp, 8
.Lcache_missing:
    lea rdi, [rip+.Lno_cache]
    jmp notice@PLT
.Limage_missing:
    lea rdi, [rip+.Lno_image]
    jmp notice@PLT
.size desktop_view, .-desktop_view

.globl desktop_reveal
.type desktop_reveal, @function
desktop_reveal:
    test rdi, rdi
    jz .Linvalid_book
    cmp byte ptr [rdi], '/'
    jne .Linvalid_book
    cmp byte ptr [rdi+1], 0
    je .Linvalid_book
    push rbx
    call g_path_get_dirname@PLT
    mov rbx, rax
    mov rdi, rax
    xor esi, esi
    call realpath@PLT
    mov rdi, rbx
    mov rbx, rax
    call g_free@PLT
    test rbx, rbx
    jz .Ldir_missing
    mov rdi, rbx
    mov esi, 4                         /* G_FILE_TEST_IS_DIR */
    call g_file_test@PLT
    test eax, eax
    jz .Lnot_dir
    mov rsi, rbx
    mov edi, REVEAL
    pop rbx
    jmp .Lopen_target
.Lnot_dir:
    mov rdi, rbx
    call free@PLT
.Ldir_missing:
    pop rbx
    lea rdi, [rip+.Lno_dir]
    jmp notice@PLT
.Linvalid_book:
    lea rdi, [rip+.Lno_parent]
    jmp notice@PLT
.size desktop_reveal, .-desktop_reveal

/* ICU supplies the Unicode Word_Break property, NOT dictionary segmentation:
 * like unicode-segmentation we must not send an entire unspaced sentence to
 * the browser. Mouse selection and lookup share the same byte boundaries.
 * These values are stable UWordBreak enum values from unicode/uchar.h. */
.equ WB_A,       1
.equ WB_FORMAT,  2
.equ WB_KATA,    3
.equ WB_MIDL,    4
.equ WB_MIDN,    5
.equ WB_NUMBER,  6
.equ WB_X,       7
.equ WB_EXTEND,  9
.equ WB_MID,    11
.equ WB_HEBREW, 14
.equ WB_SINGLE, 15
.equ WB_DOUBLE, 16
.equ WB_ZWJ,    21
.equ WB_END,    30
.equ WB_BAD,    31
.equ WB_AH,   (1 << WB_A) | (1 << WB_HEBREW)
.equ AHNX, WB_AH | (1 << WB_NUMBER) | (1 << WB_X)
.equ KX,   (1 << WB_KATA) | (1 << WB_X)
.equ BOTH, (1 << WB_MID) | (1 << WB_SINGLE)

/* Fast path for long ASCII paragraphs during repeated drag selection. */
.section .rodata
.Lascii:
    .zero 32
    .byte 0,0,WB_DOUBLE,0,0,0,0,WB_SINGLE,0,0,0,0,WB_MIDN,0,WB_MID,0
    .fill 10,1,WB_NUMBER
    .byte WB_MIDL,WB_MIDN,0,0,0,0
    .byte 0
    .fill 26,1,WB_A
    .byte 0,0,0,0,WB_X
    .byte 0
    .fill 26,1,WB_A
    .zero 5
.text
/* WB4. Skip Extend/Format/ZWJ before the next significant scalar. Return
 * eax=class, ecx=has alphanumeric, rdx=byte pointer, r8=following pointer,
 * r9d=joined pictograph (WB3c). Fail closed on malformed UTF-8. */
.Ltoken:
    movzx eax, byte ptr [rdi]
    cmp eax, 128
    jae .Lunicode
    mov rdx, rdi
    lea r8, [rdi+1]
    xor r9d, r9d
    test eax, eax
    jz .Lascii_end
    lea rcx, [rip+.Lascii]
    movzx eax, byte ptr [rcx+rax]
    mov ecx, 1
    cmp eax, WB_A
    je .Lascii_out
    cmp eax, WB_NUMBER
    sete cl
.Lascii_out:
    ret
.Lascii_end:
    mov eax, WB_END
    ret
.Lunicode:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    xor r15d, r15d
.Lread_scalar:
    movzx r12d, byte ptr [rbx]
    test r12d, r12d
    jz .Ltoken_end
    lea r14, [rbx+1]
    cmp r12d, 128
    jb .Lclassify
    mov rdi, rbx
    mov rsi, -1
    call g_utf8_get_char_validated@PLT
    cmp eax, 0x10ffff
    ja .Ltoken_bad
    mov r12d, eax
    inc r14
    cmp eax, 0x800
    jb .Lclassify
    inc r14
    cmp eax, 0x10000
    jb .Lclassify
    inc r14
.Lclassify:
    mov edi, r12d
    mov esi, 0x1014                    /* UCHAR_WORD_BREAK */
    call U_ICU_ENTRY_POINT_RENAME(u_getIntPropertyValue)@PLT
    cmp eax, WB_END
    jae .Ltoken_bad
    cmp eax, WB_EXTEND
    je .Lskip_mark
    cmp eax, WB_FORMAT
    je .Lskip_mark
    cmp eax, WB_ZWJ
    je .Lskip_mark
    mov r13d, eax
    test r15d, r15d
    jz .Lalphanumeric
    mov edi, r12d
    mov esi, 64                        /* UCHAR_EXTENDED_PICTOGRAPHIC */
    call U_ICU_ENTRY_POINT_RENAME(u_hasBinaryProperty)@PLT
    movzx r15d, al
.Lalphanumeric:
    /* Rust's is_alphanumeric is Alphabetic OR a Unicode number (Nd/Nl/No),
     * not merely Letter OR Decimal_Number. */
    mov edi, r12d
    call U_ICU_ENTRY_POINT_RENAME(u_isUAlphabetic)@PLT
    mov ecx, 1
    test al, al
    jnz .Ltoken_ok
    mov edi, r12d
    call U_ICU_ENTRY_POINT_RENAME(u_charType)@PLT
    sub al, 9
    xor ecx, ecx
    cmp al, 2
    setbe cl
.Ltoken_ok:
    mov eax, r13d
    mov r8, r14
    jmp .Ltoken_out
.Lskip_mark:
    cmp eax, WB_ZWJ
    sete r15b
    mov rbx, r14
    jmp .Lread_scalar
.Ltoken_bad:
    mov eax, WB_BAD
    jmp .Ltoken_out
.Ltoken_end:
    mov eax, WB_END
.Ltoken_out:
    mov r9d, r15d
    mov rdx, rbx
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* WB5, WB8–10, WB13–13b: bit mask of right-hand classes that join directly.
 * Lookup by the left class. Mid-letter/number punctuation needs lookahead. */
.section .rodata
.balign 4
.Ldirect:
    .long 0, AHNX, 0, KX, 0, 0, AHNX, AHNX|KX
    .long 0, 0, 0, 0, 0, 0, AHNX, 0
    .zero 16 * 4
.text

/* int desktop_range(const char *text, int offset, int *first, int *end)
 * Byte offset -> containing word [first,end). Punctuation/whitespace outside
 * a word gives no match. The private lookup entry uses offset=-1 for first. */
.globl desktop_range
.type desktop_range, @function
desktop_range:
    test rdx, rdx
    jz .Lrange_invalid
    test rcx, rcx
    jz .Lrange_invalid
    mov dword ptr [rdx], 0
    mov dword ptr [rcx], 0
    test esi, esi
    js .Lrange_invalid
.Lrange_start:
    test rdi, rdi
    jz .Lrange_invalid
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov [rsp], rdx
    mov [rsp+8], rcx
    mov r14, rdi                         /* paragraph base */
    mov r15d, esi                        /* requested byte or -1 */
.Lsegment:
    call .Ltoken
    cmp eax, WB_END
    jae .Lrange_none
    mov r13, rdx                         /* segment start */
    xor r12d, r12d                       /* has alphanumeric */
.Ljoin:
    or r12d, ecx
    mov ebp, eax                         /* left class */
    mov rdi, r8
    call .Ltoken
    cmp eax, WB_BAD
    je .Lrange_none
    cmp eax, WB_END
    je .Lboundary
    test r9d, r9d
    jnz .Ljoin
    lea rdi, [rip+.Ldirect]
    mov esi, [rdi+rbp*4]
    bt esi, eax
    jc .Ljoin

    /* WB6–7c and WB11–12: A.H, A'H, N,N etc. Only Hebrew keeps a
     * trailing single quote, and a double quote needs Hebrew on both sides. */
    mov rbx, rdx                         /* punctuation start */
    cmp ebp, WB_NUMBER
    je .Lbetween_numbers
    mov esi, WB_AH
    bt esi, ebp
    jnc .Lboundary
    cmp ebp, WB_HEBREW
    jne .Lbetween_letters
    cmp eax, WB_DOUBLE
    je .Lbetween_hebrew
    cmp eax, WB_SINGLE
    jne .Lbetween_letters
    xor ebx, ebx                         /* WB7a: include it even at the end */
.Lbetween_letters:
    mov esi, BOTH | (1 << WB_MIDL)
    bt esi, eax
    jnc .Lboundary
    mov dword ptr [rsp+16], WB_AH
    jmp .Lpeek
.Lbetween_hebrew:
    mov dword ptr [rsp+16], 1 << WB_HEBREW
    jmp .Lpeek
.Lbetween_numbers:
    mov esi, BOTH | (1 << WB_MIDN)
    bt esi, eax
    jnc .Lboundary
    mov dword ptr [rsp+16], 1 << WB_NUMBER
.Lpeek:
    mov rdi, r8
    call .Ltoken
    cmp eax, WB_BAD
    je .Lrange_none
    bt dword ptr [rsp+16], eax
    jc .Ljoin
    test rbx, rbx
    cmovnz rdx, rbx
.Lboundary:
    mov rax, rdx
    sub rax, r14
    cmp rax, 0x7fffffff
    ja .Lrange_none
    test r15d, r15d
    js .Lfirst_only
    cmp r15d, eax
    jae .Ladvance
    test r12d, r12d
    jz .Lrange_none
    sub r13, r14
    cmp r15d, r13d
    jb .Lrange_none
    jmp .Lrange_found
.Lfirst_only:
    test r12d, r12d
    jz .Ladvance
    sub r13, r14
.Lrange_found:
    mov rdi, [rsp]
    mov [rdi], r13d
    mov rdi, [rsp+8]
    mov [rdi], eax
    mov eax, 1
    jmp .Lrange_out
.Ladvance:
    mov rdi, rdx
    jmp .Lsegment
.Lrange_none:
    xor eax, eax
.Lrange_out:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.Lrange_invalid:
    xor eax, eax
    ret
.size desktop_range, .-desktop_range

.globl desktop_word
.type desktop_word, @function
desktop_word:
    push rbx
    push r12
    push r13
    sub rsp, 16
    mov rbx, rdi
    mov esi, -1
    mov rdx, rsp
    lea rcx, [rsp+4]
    call .Lrange_start
    lea rdi, [rip+.Lword_none]
    test eax, eax
    jz .Lword_error
    mov eax, [rsp]
    add rbx, rax
    mov r12d, [rsp+4]
    sub r12d, eax
    lea rdi, [rip+.Lword_big]
    cmp r12d, 65536
    ja .Lword_error
    lea rdi, [r12+r12*2+WIKI_LEN+1]
    call g_malloc@PLT
    mov r13, rax
    mov rdi, rax
    lea rsi, [rip+.Lwiki]
    mov ecx, WIKI_LEN
    rep movsb
    lea rsi, [rip+.Lhex]
    /* Rust NON_ALPHANUMERIC: even '.' and '_' must be percent-encoded. */
.Lencode:
    movzx eax, byte ptr [rbx]
    lea edx, [rax-'0']
    cmp edx, 9
    jbe .Lliteral
    mov edx, eax
    or edx, 32
    sub edx, 'a'
    cmp edx, 25
    jbe .Lliteral
    mov byte ptr [rdi], '%'
    mov edx, eax
    shr edx, 4
    mov dl, [rsi+rdx]
    mov [rdi+1], dl
    and eax, 15
    mov al, [rsi+rax]
    add rdi, 2
.Lliteral:
    mov [rdi], al
    inc rdi
    inc rbx
    dec r12d
    jnz .Lencode
    mov byte ptr [rdi], 0
    sub rdi, r13
    cmp rdi, 131072                     /* Linux MAX_ARG_STRLEN */
    jae .Lencoded_too_long
    mov rsi, r13
    mov edi, LOOKUP
    add rsp, 16
    pop r13
    pop r12
    pop rbx
    jmp .Lopen_target
.Lencoded_too_long:
    mov rdi, r13
    call g_free@PLT
    lea rdi, [rip+.Lword_big]
.Lword_error:
    add rsp, 16
    pop r13
    pop r12
    pop rbx
    jmp notice@PLT
.size desktop_word, .-desktop_word
