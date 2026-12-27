/* Linux x86-64 private reader ABI: byte paths, percent decoding and timers. */
.intel_syntax noprefix

.section .rodata
.Ldot:       .asciz "."
.Lroot:      .asciz "/"
.Lpwd:       .asciz "PWD"
.Lhome:      .asciz "HOME"
.Lcache:     .asciz "XDG_CACHE_HOME"
.Lcache_dir: .asciz ".cache"
.Ldigits:    .ascii "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"

.bss
.p2align 3
.Lhome_ptr:  .zero 8
.Lcache_ptr: .zero 8

.text
.globl g_get_monotonic_time
.type g_get_monotonic_time,@function
g_get_monotonic_time:
    sub rsp, 24
    mov edi, 1                         /* CLOCK_MONOTONIC */
    mov rsi, rsp
    call clock_gettime@PLT
    test eax, eax
    jnz .Lclock_failed
    mov rax, [rsp+8]
    xor edx, edx
    mov ecx, 1000
    div rcx
    imul rdx, [rsp], 1000000
    add rax, rdx
    add rsp, 24
    ret
.Lclock_failed:
    xor eax, eax
    add rsp, 24
    ret
.size g_get_monotonic_time,.-g_get_monotonic_time

.globl g_usleep
.type g_usleep,@function
g_usleep:
    sub rsp, 24
    mov rax, rdi
    xor edx, edx
    mov ecx, 1000000
    div rcx
    mov [rsp], rax
    imul rdx, rdx, 1000
    mov [rsp+8], rdx
.Lsleep_more:
    mov rdi, rsp
    mov rsi, rsp                       /* replace with remaining time on EINTR */
    call nanosleep@PLT
    test eax, eax
    jz .Lsleep_out
    call __errno_location@PLT
    cmp dword ptr [rax], 4
    je .Lsleep_more
.Lsleep_out:
    add rsp, 24
    ret
.size g_usleep,.-g_usleep

/* String APIs reject NUL (even an unescaped NUL within an explicit range).
 * Binary API preserves every octet. Neither API interprets '+' specially,
 * enforces UTF-8 or forbids literal occurrences of illegal_characters. */
.globl g_uri_unescape_string
.type g_uri_unescape_string,@function
g_uri_unescape_string:
    mov rdx, rsi
    mov rsi, -1
    xor ecx, ecx
    jmp .Ldecode
.size g_uri_unescape_string,.-g_uri_unescape_string

.globl g_uri_unescape_segment
.type g_uri_unescape_segment,@function
g_uri_unescape_segment:
    test rsi, rsi
    jz .Lsegment_all
    sub rsi, rdi
    jc .Lnull
    xor ecx, ecx
    jmp .Ldecode
.Lsegment_all:
    mov rsi, -1
    xor ecx, ecx
    jmp .Ldecode
.size g_uri_unescape_segment,.-g_uri_unescape_segment

.globl g_uri_unescape_bytes
.type g_uri_unescape_bytes,@function
g_uri_unescape_bytes:
    /* Reader has no GError domain/allocator; it always passes NULL. */
    test rcx, rcx
    jz .Lbinary
    cmp qword ptr [rcx], 0
    jne .Lnull
.Lbinary:
    mov ecx, 1
    jmp .Ldecode
.size g_uri_unescape_bytes,.-g_uri_unescape_bytes

.Lnull:
    xor eax, eax
    ret

.macro nibble reg, offset
    movzx \reg, byte ptr [r12+\offset]
    sub \reg, '0'
    cmp \reg, 9
    jbe 1f
    or \reg, 32                       /* 'A'-'0'..'F'-'0' = 17..22; fold to 49..54 */
    sub \reg, 'a'-'0'
    cmp \reg, 5
    ja .Ldecode_bad
    add \reg, 10
1:
.endm

/* rdi: input; rsi: byte count or -1; rdx: forbidden escapes; ecx: binary. */
.type .Ldecode,@function
.Ldecode:
    test rdi, rdi
    jz .Lnull
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 32
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15d, ecx
    cmp rsi, -1
    jne .Ldecode_size
    call strlen@PLT
    mov r13, rax
.Ldecode_size:
    test r13, r13
    js .Ldecode_fail
    lea rdi, [r13+1]
    add r13, r12
    jc .Ldecode_fail
    call malloc@PLT
    test rax, rax
    jz .Ldecode_fail
    mov rbx, rax
    mov rdi, rax
    test r14, r14
    jz .Ldecode_next
    /* As with strchr(illegal, decoded), include the terminator. */
    pxor xmm0, xmm0
    movdqa [rsp], xmm0
    movdqa [rsp+16], xmm0
    mov rcx, r14
.Lforbidden:
    movzx eax, byte ptr [rcx]
    inc rcx
    bts qword ptr [rsp], rax
    test eax, eax
    jnz .Lforbidden
.Ldecode_next:
    cmp r12, r13
    je .Ldecoded
    movzx eax, byte ptr [r12]
    inc r12
    cmp al, '%'
    jne .Lliteral
    mov rdx, r13
    sub rdx, r12
    cmp rdx, 2
    jb .Ldecode_bad
    nibble eax, 0
    nibble edx, 1
    add r12, 2
    shl eax, 4
    or eax, edx
    test r14, r14
    jz .Lliteral
    bt qword ptr [rsp], rax
    jc .Ldecode_bad
.Lliteral:
    test eax, eax
    jnz .Lemit_octet
    test r15d, r15d
    jz .Ldecode_bad
.Lemit_octet:
    mov [rdi], al
    inc rdi
    jmp .Ldecode_next
.Ldecoded:
    mov byte ptr [rdi], 0
    test r15d, r15d
    jz .Ldecoded_string
    mov rsi, rdi
    sub rsi, rbx
    mov rdi, rbx
    call g_bytes_new_take@PLT
    jmp .Ldecode_out
.Ldecoded_string:
    mov rax, rbx
    jmp .Ldecode_out
.Ldecode_bad:
    mov rdi, rbx
    call free@PLT
.Ldecode_fail:
    xor eax, eax
.Ldecode_out:
    add rsp, 32
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size .Ldecode,.-.Ldecode

/* GLib path-string constructors are non-null for valid input. Match their
 * fail-stop allocation semantics: reader callers may immediately dereference. */
.Lcopy_path:
    sub rsp, 8
    call strdup@PLT
    jmp .Lpath_allocated
.Lcopy_prefix:
    sub rsp, 8
    call strndup@PLT
.Lpath_allocated:
    test rax, rax
    jz .Loom
    add rsp, 8
    ret
.Loom:
    call abort@PLT
    ud2

/* Unix basename strips trailing separators. GLib dirname instead returns
 * the prefix before the final run of separators, including a trailing run. */
.globl g_path_get_basename
.type g_path_get_basename,@function
g_path_get_basename:
    test rdi, rdi
    jz .Lnull
    cmp byte ptr [rdi], 0
    je .Ldup_dot
    push rbx
    mov rbx, rdi
    call strlen@PLT
    mov rdi, rbx
    pop rbx
.Ltrim_end:
    cmp byte ptr [rdi+rax-1], '/'
    jne .Lbase_end
    dec rax
    jnz .Ltrim_end
    lea rdi, [rip+.Lroot]
    jmp .Lcopy_path
.Lbase_end:
    mov rcx, rax
.Lbase_scan:
    cmp byte ptr [rdi+rcx-1], '/'
    je .Lbase_dup
    dec rcx
    jnz .Lbase_scan
.Lbase_dup:
    add rdi, rcx
    mov rsi, rax
    sub rsi, rcx
    jmp .Lcopy_prefix
.size g_path_get_basename,.-g_path_get_basename

.globl g_path_get_dirname
.type g_path_get_dirname,@function
g_path_get_dirname:
    test rdi, rdi
    jz .Lnull
    push rbx
    mov rbx, rdi
    mov esi, '/'
    call strrchr@PLT
    mov rdi, rbx
    pop rbx
    test rax, rax
    jz .Ldup_dot
    sub rax, rdi
    mov esi, 1                         /* keep the root if all separators */
    jz .Ldir_dup
.Ldir_trim:
    cmp byte ptr [rdi+rax-1], '/'
    jne .Ldir_prefix
    dec rax
    jnz .Ldir_trim
    jmp .Ldir_dup
.Ldir_prefix:
    mov rsi, rax
.Ldir_dup:
    jmp .Lcopy_prefix
.Ldup_dot:
    lea rdi, [rip+.Ldot]
    jmp .Lcopy_path
.size g_path_get_dirname,.-g_path_get_dirname

/* Variadic pointer stream: first 6 args are spilled here; after these skip
 * our saved registers + return address to continue in the caller's frame. */
.macro next_arg
    add rbx, 8
    cmp rbx, r12
    lea rax, [rsp+80]
    cmove rbx, rax
.endm
.globl g_build_filename
.type g_build_filename,@function
g_build_filename:
    push rbx
    push r12
    push r13
    sub rsp, 48
    mov [rsp], rdi
    mov [rsp+8], rsi
    mov [rsp+16], rdx
    mov [rsp+24], rcx
    mov [rsp+32], r8
    mov [rsp+40], r9
    mov rbx, rsp
    lea r12, [rsp+48]
    mov r13d, 1
.Ljoin_measure:
    mov rdi, [rbx]
    test rdi, rdi
    jz .Ljoin_alloc
    call strlen@PLT
    add r13, rax
    jc .Loom
    add r13, 1                         /* upper bound incl. separators */
    jc .Loom
    next_arg
    jmp .Ljoin_measure
.Ljoin_alloc:
    mov rdi, r13
    call malloc@PLT
    test rax, rax
    jz .Loom
    mov r13, rax                       /* allocation */
    mov rdi, rax                       /* end including trailing slashes */
    mov r9, rax                        /* end excluding trailing slashes */
    mov rbx, rsp
.Ljoin_next:
    mov rsi, [rbx]
    test rsi, rsi
    jz .Ljoin_done
    next_arg
    cmp byte ptr [rsi], 0
    je .Ljoin_next
    cmp r9, r13
    je .Ljoin_copy                     /* preserve *all* initial slashes */
    mov rdi, r9
    mov r8, rsi
.Ljoin_skip:
    cmp byte ptr [rsi], '/'
    jne .Ljoin_part
    inc rsi
    jmp .Ljoin_skip
.Ljoin_part:
    cmp byte ptr [rsi], 0
    jne .Ljoin_sep
    mov rsi, r8                        /* all slashes: possible final run */
    jmp .Ljoin_copy
.Ljoin_sep:
    cmp byte ptr [rdi-1], '/'
    je .Ljoin_copy
    mov byte ptr [rdi], '/'
    inc rdi
.Ljoin_copy:
    mov al, [rsi]
    test al, al
    jz .Ljoin_copied
    inc rsi
    mov [rdi], al
    inc rdi
    cmp al, '/'
    cmovne r9, rdi
    jmp .Ljoin_copy
.Ljoin_copied:
    cmp r9, r13
    cmove r9, rdi                      /* first, separator-only component */
    jmp .Ljoin_next
.Ljoin_done:
    mov byte ptr [rdi], 0
    mov rax, r13
    add rsp, 48
    pop r13
    pop r12
    pop rbx
    ret
.size g_build_filename,.-g_build_filename

/* Prefer logical PWD only when it really names the process cwd. */
.type .Lcwd,@function
.Lcwd:
    push rbx
    sub rsp, 288
    lea rdi, [rip+.Lpwd]
    call getenv@PLT
    test rax, rax
    jz .Lphysical
    cmp byte ptr [rax], '/'
    jne .Lphysical
    mov rbx, rax
    mov rdi, rax
    mov rsi, rsp
    call stat@PLT
    test eax, eax
    jnz .Lphysical
    lea rdi, [rip+.Ldot]
    lea rsi, [rsp+144]
    call stat@PLT
    test eax, eax
    jnz .Lphysical
    mov rax, [rsp]
    cmp rax, [rsp+144]                 /* st_dev */
    jne .Lphysical
    mov rax, [rsp+8]
    cmp rax, [rsp+152]                 /* st_ino */
    jne .Lphysical
    mov rdi, rbx
    add rsp, 288
    pop rbx
    jmp .Lcopy_path
.Lphysical:
    add rsp, 288
    pop rbx
    xor edi, edi
    xor esi, esi
    jmp getcwd@PLT
.size .Lcwd,.-.Lcwd

.globl g_canonicalize_filename
.type g_canonicalize_filename,@function
g_canonicalize_filename:
    test rdi, rdi
    jz .Lnull
    test rsi, rsi
    jz .Lcanon_start
    cmp byte ptr [rsi], '/'
    jne .Lnull
.Lcanon_start:
    push rbx
    cmp byte ptr [rdi], '/'
    je .Lcanon_absolute
    test rsi, rsi
    jnz .Lcanon_based
    mov rbx, rdi
    call .Lcwd
    test rax, rax
    jz .Lcanon_return
    mov rsi, rbx
    mov rbx, rax
    mov rdi, rax
    xor edx, edx
    xor eax, eax
    call g_build_filename@PLT
    mov rdi, rbx
    mov rbx, rax
    call free@PLT
    mov rax, rbx
    jmp .Lcanon_reduce
.Lcanon_based:
    xchg rdi, rsi
    xor edx, edx
    xor eax, eax
    call g_build_filename@PLT
    jmp .Lcanon_reduce
.Lcanon_absolute:
    call .Lcopy_path
.Lcanon_reduce:
    /* The write pointer rdi never overtakes the read pointer rsi. Keep
     * exactly two leading slashes (POSIX), but compress three or more. */
    lea r8, [rax+1]
    cmp byte ptr [rax+1], '/'
    jne .Lcanon_root
    cmp byte ptr [rax+2], '/'
    je .Lcanon_root
    inc r8
.Lcanon_root:
    mov rdi, r8
    mov rsi, r8
.Lcanon_next:
    cmp byte ptr [rsi], '/'
    jne .Lcanon_component
    inc rsi
    jmp .Lcanon_next
.Lcanon_component:
    cmp byte ptr [rsi], 0
    je .Lcanon_end
    mov r9, rsi
.Lcanon_scan:
    inc rsi
    cmp byte ptr [rsi], '/'
    je .Lcanon_test
    cmp byte ptr [rsi], 0
    jne .Lcanon_scan
.Lcanon_test:
    mov rcx, rsi
    sub rcx, r9
    cmp byte ptr [r9], '.'
    jne .Lcanon_emit
    cmp rcx, 1
    je .Lcanon_next
    cmp rcx, 2
    jne .Lcanon_emit
    cmp byte ptr [r9+1], '.'
    jne .Lcanon_emit
.Lcanon_pop:
    cmp rdi, r8
    je .Lcanon_next
    dec rdi
    cmp byte ptr [rdi], '/'
    jne .Lcanon_pop
    jmp .Lcanon_next
.Lcanon_emit:
    cmp rdi, r8
    je .Lcanon_copy
    mov byte ptr [rdi], '/'
    inc rdi
.Lcanon_copy:
    mov dl, [r9]
    mov [rdi], dl
    inc r9
    inc rdi
    cmp r9, rsi
    jne .Lcanon_copy
    jmp .Lcanon_next
.Lcanon_end:
    mov byte ptr [rdi], 0
.Lcanon_return:
    pop rbx
    ret
.size g_canonicalize_filename,.-g_canonicalize_filename

/* Each environment value is copied once and immutable once published. Two
 * concurrent first calls may allocate copies; the loser frees its own copy.
 * Never consult passwd/NSS, or silently choose a shared writable directory. */
.globl g_get_home_dir
.type g_get_home_dir,@function
g_get_home_dir:
    mov rax, [rip+.Lhome_ptr]
    test rax, rax
    jnz .Lhome_return
    push rbx
    lea rdi, [rip+.Lhome]
    call getenv@PLT
    test rax, rax
    jz .Lenv_return
    lea rbx, [rip+.Lhome_ptr]
    jmp .Lenv_copy
.Lhome_return:
    ret
.size g_get_home_dir,.-g_get_home_dir

.globl g_get_user_cache_dir
.type g_get_user_cache_dir,@function
g_get_user_cache_dir:
    mov rax, [rip+.Lcache_ptr]
    test rax, rax
    jnz .Lhome_return
    push rbx
    lea rbx, [rip+.Lcache_ptr]
    lea rdi, [rip+.Lcache]
    call getenv@PLT
    test rax, rax
    jz .Lcache_fallback
    cmp byte ptr [rax], 0
    jne .Lenv_copy
.Lcache_fallback:
    call g_get_home_dir@PLT
    test rax, rax
    jz .Lenv_return
    mov rdi, rax
    lea rsi, [rip+.Lcache_dir]
    xor edx, edx
    xor eax, eax
    call g_build_filename@PLT
    jmp .Lenv_publish
.Lenv_copy:
    mov rdi, rax
    call strdup@PLT
.Lenv_publish:
    test rax, rax
    jz .Lenv_return
    mov rdi, rax
    xor eax, eax
    lock cmpxchg [rbx], rdi
    je .Lenv_loaded
    call free@PLT
.Lenv_loaded:
    mov rax, [rbx]
.Lenv_return:
    pop rbx
    ret
.size g_get_user_cache_dir,.-g_get_user_cache_dir

/* Test bitmask is disjunctive. Follow links except for IS_SYMLINK itself. */
.globl g_file_test
.type g_file_test,@function
g_file_test:
    test rdi, rdi
    jz .Lnull
    push rbx
    push r12
    sub rsp, 152
    mov rbx, rdi
    mov r12d, esi
    test esi, 16                       /* EXISTS */
    jz .Ltest_x
    xor esi, esi
    call access@PLT
    test eax, eax
    jz .Ltest_yes
.Ltest_x:
    test r12d, 8                        /* IS_EXECUTABLE */
    jz .Ltest_link
    mov rdi, rbx
    mov esi, 1
    call access@PLT
    test eax, eax
    jz .Ltest_yes
.Ltest_link:
    test r12d, 2
    jz .Ltest_type
    mov rdi, rbx
    mov rsi, rsp
    call lstat@PLT
    test eax, eax
    jnz .Ltest_type
    mov eax, [rsp+24]                  /* st_mode */
    and eax, 0170000
    cmp eax, 0120000
    je .Ltest_yes
.Ltest_type:
    test r12d, 5
    jz .Ltest_no
    mov rdi, rbx
    mov rsi, rsp
    call stat@PLT
    test eax, eax
    jnz .Ltest_no
    mov eax, [rsp+24]
    and eax, 0170000
    test r12d, 1
    jz .Ltest_dir
    cmp eax, 0100000
    je .Ltest_yes
.Ltest_dir:
    test r12d, 4
    jz .Ltest_no
    cmp eax, 0040000
    jne .Ltest_no
.Ltest_yes:
    mov eax, 1
    jmp .Ltest_return
.Ltest_no:
    xor eax, eax
.Ltest_return:
    add rsp, 152
    pop r12
    pop rbx
    ret
.size g_file_test,.-g_file_test

/* Directory creation with pinned parents. Walk each component using the
 * previous O_PATH fd; allow existing symlinked home directories, but don't
 * follow a substituted link when reopening a newly created directory.
 * Raw Linux openat/mkdirat/close retain their negative errno until cleanup. */
.equ GP_DIR, 0x290000                  /* O_PATH | O_CLOEXEC | O_DIRECTORY */
.globl g_mkdir_with_parents
.type g_mkdir_with_parents,@function
g_mkdir_with_parents:
    test rdi, rdi
    jz .Linvalid
    cmp byte ptr [rdi], 0
    je .Linvalid
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r13d, esi
    mov esi, 4096
    call strnlen@PLT
    cmp rax, 4096
    je .Ltoo_long
    mov rsi, rax
    mov rdi, rbx
    call strndup@PLT
    test rax, rax
    jz .Lmkdir_failed
    mov rbx, rax                       /* writable path */
    mov r12, rax                       /* next component */
    mov r14d, -100                     /* AT_FDCWD */
    lea rsi, [rip+.Ldot]
    lea rax, [rip+.Lroot]
    cmp byte ptr [r12], '/'
    cmove rsi, rax
    mov eax, 257                       /* openat */
    mov edi, r14d
    mov edx, GP_DIR
    xor r10d, r10d
    syscall
    test eax, eax
    js .Lmkdir_error
    mov r14d, eax
.Lmkdir_next:
    cmp byte ptr [r12], '/'
    jne .Lmkdir_start
    inc r12
    jmp .Lmkdir_next
.Lmkdir_start:
    cmp byte ptr [r12], 0
    je .Lmkdir_ok
    mov r15, r12
.Lmkdir_scan:
    inc r12
    cmp byte ptr [r12], 0
    je .Lmkdir_open
    cmp byte ptr [r12], '/'
    jne .Lmkdir_scan
    mov byte ptr [r12], 0
.Lmkdir_skip:
    inc r12
    cmp byte ptr [r12], '/'
    je .Lmkdir_skip
.Lmkdir_open:
    mov eax, 257
    mov edi, r14d
    mov rsi, r15
    mov edx, GP_DIR
    xor r10d, r10d
    syscall
    test eax, eax
    jns .Lmkdir_descend
    cmp eax, -2                        /* ENOENT */
    jne .Lmkdir_not_found
    mov eax, 258                       /* mkdirat */
    mov edi, r14d
    mov rsi, r15
    mov edx, r13d
    syscall
    test eax, eax
    jz .Lmkdir_created
    cmp eax, -17                       /* EEXIST: racing mkdir or broken link */
    jne .Lmkdir_error
    jmp .Lmkdir_reopen
.Lmkdir_created:
    cmp byte ptr [r12], 0
    je .Lmkdir_ok
.Lmkdir_reopen:
    mov edx, GP_DIR | 0x20000          /* O_NOFOLLOW, even on racing EEXIST */
    mov eax, 257
    mov edi, r14d
    mov rsi, r15
    xor r10d, r10d
    syscall
    test eax, eax
    jns .Lmkdir_descend
    cmp eax, -20                       /* dangling link: initial lookup was ENOENT */
    jne .Lmkdir_not_found
    mov eax, -2
    jmp .Lmkdir_not_found
.Lmkdir_descend:
    mov edi, r14d
    mov r14d, eax
    mov eax, 3                         /* close */
    syscall
    jmp .Lmkdir_next
.Lmkdir_not_found:
    cmp byte ptr [r12], 0
    jne .Lmkdir_error
    cmp eax, -2
    je .Lmkdir_wrong_type
    cmp eax, -40                       /* ELOOP */
    jne .Lmkdir_error
.Lmkdir_wrong_type:
    mov eax, -20                       /* ENOTDIR */
    jmp .Lmkdir_error
.Lmkdir_ok:
    xor eax, eax
.Lmkdir_error:
    mov r13d, eax
    test r14d, r14d
    js .Lmkdir_release
    mov edi, r14d
    mov eax, 3
    syscall
.Lmkdir_release:
    mov rdi, rbx
    call free@PLT
    xor eax, eax
    test r13d, r13d
    jz .Lmkdir_return
    neg r13d
    jmp .Lmkdir_errno
.Ltoo_long:
    mov r13d, 36                       /* ENAMETOOLONG */
.Lmkdir_errno:
    call __errno_location@PLT
    mov [rax], r13d
.Lmkdir_failed:
    mov eax, -1
.Lmkdir_return:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size g_mkdir_with_parents,.-g_mkdir_with_parents

.Linvalid:
    sub rsp, 8
    call __errno_location@PLT
    mov dword ptr [rax], 22            /* EINVAL */
    mov eax, -1
    add rsp, 8
    ret

/* GLib accepts a suffix after the last run of six X's and honors the mode
 * and access bits passed by the caller. Use kernel entropy and O_EXCL: no
 * predictable fallback and no post-creation chmod race. */
.globl g_mkstemp_full
.type g_mkstemp_full,@function
g_mkstemp_full:
    test rdi, rdi
    jz .Linvalid
    test esi, 0x610000                 /* O_PATH, O_DIRECTORY, __O_TMPFILE */
    jnz .Linvalid
    mov eax, esi
    and eax, 3
    cmp eax, 3
    je .Linvalid
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov rbx, rdi
    mov r12d, esi
    or r12d, 0xc0                      /* O_CREAT | O_EXCL */
    mov r13d, edx
    call strlen@PLT
    sub rax, 6
    jc .Ltemp_invalid
.Ltemp_find:
    cmp dword ptr [rbx+rax], 0x58585858
    jne .Ltemp_prev
    cmp word ptr [rbx+rax+4], 0x5858
    je .Ltemp_found
.Ltemp_prev:
    sub rax, 1
    jnc .Ltemp_find
.Ltemp_invalid:
    call __errno_location@PLT
    mov dword ptr [rax], 22
    jmp .Ltemp_failure
.Ltemp_found:
    lea r14, [rbx+rax]
    mov r15d, 128
.Ltemp_try:
    xor eax, eax
    mov [rsp+8], rax
.Ltemp_random:
    mov rax, [rsp+8]
    lea rdi, [rsp+rax]
    mov esi, 8
    sub esi, eax
    xor edx, edx
    call getrandom@PLT
    test rax, rax
    js .Ltemp_rng_error
    jz .Ltemp_no_entropy
    add [rsp+8], rax
    cmp qword ptr [rsp+8], 8
    jb .Ltemp_random
    mov rax, [rsp]
    lea r8, [rip+.Ldigits]
    mov ecx, 36
    xor edi, edi
.Ltemp_digit:
    xor edx, edx
    div rcx
    mov dl, [r8+rdx]
    mov [r14+rdi], dl
    inc edi
    cmp edi, 6
    jb .Ltemp_digit
    mov rdi, rbx
    mov esi, r12d
    mov edx, r13d
    xor eax, eax
    call open@PLT
    test eax, eax
    jns .Ltemp_return
    call __errno_location@PLT
    cmp dword ptr [rax], 17            /* EEXIST */
    jne .Ltemp_failure
    dec r15d
    jnz .Ltemp_try
    jmp .Ltemp_failure
.Ltemp_rng_error:
    call __errno_location@PLT
    cmp dword ptr [rax], 4             /* EINTR */
    je .Ltemp_random
    jmp .Ltemp_failure
.Ltemp_no_entropy:
    call __errno_location@PLT
    mov dword ptr [rax], 5             /* EIO */
.Ltemp_failure:
    mov eax, -1
.Ltemp_return:
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size g_mkstemp_full,.-g_mkstemp_full

.section .note.GNU-stack,"",@progbits
