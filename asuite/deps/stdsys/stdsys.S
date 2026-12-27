/* Linux AMD64 syscall layer for the private reader runtime.  The exported
 * interface is SysV LP64, with the public glibc layouts, not kernel structs. */
.intel_syntax noprefix
.text

.macro function name
    .globl \name
    .type \name, @function
\name:
.endm
.macro endfunc name
    .size \name, . - \name
.endm

#if AED_STATIC
/* Both the initial thread and clone workers have our own TCB. Host-linked
 * tests keep their own libc TLS and resolve this symbol there instead. */
function __errno_location
    mov rax, qword ptr fs:0
    add rax, 8
    ret
endfunc __errno_location
#endif

/* Linux reserves just [-4095, -1] as syscall errors. No automatic retries:
 * the UI handles EINTR and its own short I/O and absolute poll deadlines. */
.Lresult:
    cmp rax, -4095
    jae .Lerror
    ret
.Linval:
    mov eax, -22
.Lerror:
#if AED_STATIC
    mov rcx, qword ptr fs:0
    neg eax
    mov dword ptr [rcx+8], eax
#else
    push rax
    call __errno_location@PLT
    pop rcx
    neg ecx
    mov [rax], ecx
#endif
    mov rax, -1
    ret
.Lnull_error:
    sub rsp, 8
    call .Lerror
    add rsp, 8
    xor eax, eax
    ret

/* For syscalls with four or more arguments transfer SysV's fourth argument
 * to r10 before SYSCALL destroys rcx.  struct stat (144), pollfd (8),
 * timespec (16), flock and iovec are already kernel-native on AMD64. */
.macro direct name, nr, argc
    function \name
    .if \argc >= 4
        mov r10, rcx
    .endif
    mov eax, \nr
    syscall
    jmp .Lresult
    endfunc \name
.endm

direct read,            0, 3
direct write,           1, 3
direct open,            2, 3
direct close,           3, 1
direct stat,            4, 2
direct fstat,           5, 2
direct lstat,           6, 2
direct poll,            7, 3
direct lseek,           8, 3
direct ioctl,          16, 3
direct pread,          17, 4
direct pwrite,         18, 4
direct access,         21, 2
direct nanosleep,      35, 2
direct getpid,         39, 0
direct socketpair,     53, 4
direct setsockopt,     54, 5
direct kill,           62, 2
direct flock,          73, 2
direct fsync,          74, 1
direct ftruncate,      77, 2
direct rename,         82, 2
direct mkdir,          83, 2
direct unlink,         87, 1
direct readlink,       89, 3
direct fchmod,         91, 2
direct umask,          95, 1
direct geteuid,       107, 0
direct gettid,        186, 0
direct clock_gettime, 228, 2
direct openat,        257, 4
direct fstatat,       262, 4      /* newfstatat */
direct eventfd,       290, 2      /* eventfd2: includes flags */
direct getrandom,     318, 3

function writev
    mov edx, edx                  /* int -> kernel unsigned long vlen */
    mov eax, 20
    syscall
    jmp .Lresult
endfunc writev

function waitpid
    xor r10d, r10d                /* wait4(pid, status, options, NULL) */
    mov eax, 61
    syscall
    jmp .Lresult
endfunc waitpid

function send
    mov r10d, ecx                 /* sendto(fd, data, n, flags, NULL, 0) */
    xor r8d, r8d
    xor r9d, r9d
    mov eax, 44
    syscall
    jmp .Lresult
endfunc send

function fcntl
    cmp esi, 9                    /* F_GETOWN can return a negative pgrp */
    je .Lgetowner
    mov eax, 72
    syscall
    jmp .Lresult
.Lgetowner:
    sub rsp, 8
    mov rdx, rsp
    mov esi, 16                   /* F_GETOWN_EX: {type, pid} */
    mov eax, 72
    syscall
    test rax, rax
    js .Lowner_failed
    movsxd rax, dword ptr [rsp+4]
    cmp dword ptr [rsp], 2        /* F_OWNER_PGRP */
    jne .Lowner_done
    neg rax
.Lowner_done:
    add rsp, 8
    ret
.Lowner_failed:
    add rsp, 8
    jmp .Lerror
endfunc fcntl

function fchmodat
    mov eax, 268                  /* legacy fchmodat does not take flags */
    test ecx, ecx
    jz .Lchmod
    mov eax, 452                  /* fchmodat2: never silently follow a link */
    mov r10d, ecx
    syscall
    cmp rax, -38                  /* kernel has no fchmodat2 */
    jne .Lresult
    mov eax, -95                  /* EOPNOTSUPP */
    jmp .Lerror
.Lchmod:
    syscall
    jmp .Lresult
endfunc fchmodat

/* Keep the only allocator-dependent code separable for freestanding links. */
.section .text.getcwd,"ax",@progbits
/* getcwd(buf, n) returns buf, unlike sys_getcwd which counts bytes. For
 * getcwd(NULL, 0) allow the full kernel path bound including the NUL. */
function getcwd
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    xor r13d, r13d
    test rbx, rbx
    jz .Lcwd_allocate
    mov eax, -22                  /* EINVAL: non-NULL, zero capacity */
    test r12, r12
    jz .Lcwd_failed
    jmp .Lcwd_query
.Lcwd_allocate:
    test r12, r12
    jnz .Lcwd_size
    mov r12d, 4096
.Lcwd_size:
    mov rdi, r12
    call malloc@PLT
    mov rbx, rax
    test rbx, rbx
    mov eax, -12                  /* ENOMEM */
    jz .Lcwd_failed
    mov r13d, 1
.Lcwd_query:
    mov rdi, rbx
    mov rsi, r12
    mov eax, 79
    syscall
    test rax, rax
    js .Lcwd_failed
    mov eax, -2                   /* ENOENT: reject "(unreachable)" */
    cmp byte ptr [rbx], '/'
    jne .Lcwd_failed
    mov rax, rbx
    jmp .Lcwd_done
.Lcwd_failed:
    mov r12, rax
    test r13d, r13d
    jz .Lcwd_errno
    mov rdi, rbx
    call free@PLT
.Lcwd_errno:
    mov rax, r12
    call .Lerror
    xor eax, eax
.Lcwd_done:
    pop r13
    pop r12
    pop rbx
    ret
endfunc getcwd
.text

/* Signals. The libc sigset_t occupies 128 bytes, but Linux rt_sigaction
 * reads and writes one 64-bit bitmap. Reject the two NPTL-private signals
 * as in the public glibc API, even for a host-linked test. */
.macro check_sig reg
    lea eax, [\reg-1]
    cmp eax, 63
    ja .Linval
    sub eax, 31
    cmp eax, 1
    jbe .Linval
.endm

function sigemptyset
    xor eax, eax
    mov ecx, 16
    rep stosq
    ret
endfunc sigemptyset

function sigaddset
    check_sig rsi
    dec esi
    bts qword ptr [rdi], rsi
    xor eax, eax
    ret
endfunc sigaddset

/* Kernel jumps here as the return address of a normal handler. Do not
 * disturb the stack: rt_sigreturn restores all registers and the mask. */
.type .Lrestore_rt, @function
.Lrestore_rt:
    mov rax, 15
    syscall
    ud2
.size .Lrestore_rt, . - .Lrestore_rt

function sigaction
.Lact:
    check_sig rdi
    sub rsp, 64                   /* kernel new action, old action */
    mov r8, rdx
    test rsi, rsi
    jz .Lact_output
    mov rax, [rsi]                /* sa_handler or sa_sigaction */
    mov [rsp], rax
    mov eax, [rsi+136]
    or eax, 0x04000000            /* SA_RESTORER */
    mov [rsp+8], rax
    lea rax, [rip+.Lrestore_rt]
    mov [rsp+16], rax
    mov rax, [rsi+8]
    mov [rsp+24], rax
    mov rsi, rsp
.Lact_output:
    test rdx, rdx
    jz .Lact_sys
    lea rdx, [rsp+32]
.Lact_sys:
    mov r10d, 8                   /* sizeof(kernel_sigset_t) */
    mov eax, 13                   /* rt_sigaction */
    syscall
    test rax, rax
    js .Lact_done
    test r8, r8
    jz .Lact_done
    mov rdx, [rsp+32]
    mov [r8], rdx
    mov rdx, [rsp+56]
    mov [r8+8], rdx
    lea rdi, [r8+16]              /* don't expose any uninitialized stack */
    mov ecx, 15
    rep stosq
    mov edx, [rsp+40]
    mov [r8+136], edx
    mov rdx, [rsp+48]
    mov [r8+144], rdx
.Lact_done:
    add rsp, 64
    jmp .Lresult
endfunc sigaction

function signal
    cmp rsi, -1                   /* SIG_ERR */
    je .Linval
    sub rsp, 152
    mov [rsp], rsi
    xor eax, eax
    lea ecx, [rdi-1]
    bts rax, rcx                  /* BSD signal blocks itself; .Lact validates */
    mov [rsp+8], rax
    mov dword ptr [rsp+136], 0x10000000  /* SA_RESTART */
    mov rsi, rsp
    mov rdx, rsp                   /* .Lact marshals before it overwrites */
    call .Lact
    test eax, eax
    jnz .Lsignal_done
    mov rax, [rsp]
.Lsignal_done:
    add rsp, 152
    ret
endfunc signal

/* Terminal operations.  Kernel termios and termios2 share 36 bytes:
 * four flag words, line discipline and 19 cc bytes. glibc reserves 32 cc
 * bytes, pads to offset 52 and stores two 32-bit numeric baud rates. */
.equ TCGETS,    0x5401
.equ TCSETS,    0x5402
.equ TCFLSH,    0x540b
.equ TCGETS2,   0x802c542a
.equ TCSETS2,   0x402c542b
.equ CBAUD,     0x100f
.equ CIBAUD,    0x100f0000
.equ BOTHER,    0x1000

function isatty
    sub rsp, 40
    mov rdx, rsp
    mov esi, TCGETS
    mov eax, 16
    syscall
    add rsp, 40
    test rax, rax
    js .Lnull_error
    mov eax, 1
    ret
endfunc isatty

function tcflush
    mov edx, esi                  /* int queue selector, not a pointer */
    mov esi, TCFLSH
    mov eax, 16
    syscall
    jmp .Lresult
endfunc tcflush

function cfmakeraw
    /* IGNBRK | BRKINT | PARMRK | ISTRIP | INLCR | IGNCR | ICRNL | IXON */
    and dword ptr [rdi], ~0x5eb
    and dword ptr [rdi+4], ~1     /* OPOST */
    and dword ptr [rdi+8], ~0x130 /* CSIZE | PARENB */
    or dword ptr [rdi+8], 0x30    /* CS8 */
    and dword ptr [rdi+12], ~0x804b /* ECHO | ECHONL | ICANON | ISIG | IEXTEN */
    mov word ptr [rdi+22], 0x100  /* VTIME=0, VMIN=1 */
    ret
endfunc cfmakeraw

.section .rodata
.balign 4
.Lbaud:
    .long 0,50,75,110,134,150,200,300,600,1200,1800,2400,4800,9600,19200,38400
    .long 0,57600,115200,230400,460800,500000,576000,921600,1000000
    .long 1152000,1500000,2000000,2500000,3000000,3500000,4000000
.text
/* eax = CBAUD bits, ecx = numeric rate for BOTHER. Return numeric eax. */
.Lbaud_value:
    and eax, CBAUD
    cmp eax, BOTHER
    je .Lcustom_baud
    jb .Lbaud_index
    sub eax, BOTHER-16
.Lbaud_index:
    lea rdx, [rip+.Lbaud]
    mov eax, [rdx+rax*4]
    ret
.Lcustom_baud:
    mov eax, ecx
    ret

/* ecx = numeric rate. Return standard CBAUD bits or BOTHER. */
.Lbaud_code:
    lea rdx, [rip+.Lbaud]
    xor eax, eax
.Lbaud_scan:
    cmp ecx, [rdx+rax*4]
    je .Lbaud_found
    inc eax
    cmp eax, 32
    jb .Lbaud_scan
    mov eax, BOTHER
    ret
.Lbaud_found:
    cmp eax, 16
    jb .Lbaud_ret
    add eax, BOTHER-16
.Lbaud_ret:
    ret

/* [rsp+8] = kernel termios2. Expand c_cflag to baud rates, including
 * implicit ispeed=ospeed. Only touch the 36..43 rate fields. */
.Ldecode_speeds:
    sub rsp, 8
    mov eax, [rsp+16+8]
    mov ecx, [rsp+16+40]
    call .Lbaud_value
    mov [rsp+16+40], eax
    mov ecx, [rsp+16+8]
    test ecx, CIBAUD
    jz .Lsame_speed
    mov eax, ecx
    shr eax, 16
    mov ecx, [rsp+16+36]
    call .Lbaud_value
.Lsame_speed:
    mov [rsp+16+36], eax
    add rsp, 8
    ret

/* Rebuild both CBAUD fields from ktermios2's numeric speeds. */
.Lencode_speeds:
    sub rsp, 8
    and dword ptr [rsp+16+8], ~(CBAUD | CIBAUD)
    mov ecx, [rsp+16+40]
    call .Lbaud_code
    or [rsp+16+8], eax
    mov ecx, [rsp+16+36]
    call .Lbaud_code
    shl eax, 16
    or [rsp+16+8], eax
    add rsp, 8
    ret

/* Only standard baud codes can round-trip through the 36-byte legacy
 * ioctls. In particular, never mistake a missing BOTHER rate for B0. */
.macro require_standard_rates fail
    mov ecx, [rsp+8]
    and ecx, CBAUD
    cmp ecx, BOTHER
    je \fail
    mov ecx, [rsp+8]
    and ecx, CIBAUD
    cmp ecx, BOTHER << 16
    je \fail
.endm

function tcgetattr
    sub rsp, 56
    mov r8, rsi
    mov rdx, rsp
    mov esi, TCGETS2
    mov eax, 16
    syscall
    cmp rax, -25                  /* ENOTTY: driver only knows TCGETS? */
    jne .Ltcget_check
    mov esi, TCGETS
    mov eax, 16
    syscall
    test rax, rax
    js .Ltcget_done
    require_standard_rates .Ltcget_custom
    mov qword ptr [rsp+36], 0
    call .Ldecode_speeds
    jmp .Ltcget_copy
.Ltcget_check:
    test rax, rax
    js .Ltcget_done
.Ltcget_copy:
    call .Lencode_speeds
    mov rdi, r8
    mov rsi, rsp
    mov ecx, 9
    rep movsd
    xor eax, eax
    stosq                         /* zero remaining cc and padding */
    stosq
    movsq                         /* numeric speeds */
    xor eax, eax
    jmp .Ltcget_done
.Ltcget_custom:
    mov rax, -95                  /* EOPNOTSUPP */
.Ltcget_done:
    add rsp, 56
    jmp .Lresult
endfunc tcgetattr

function tcsetattr
    cmp esi, 2                    /* TCSANOW, TCSADRAIN, TCSAFLUSH */
    ja .Linval
    sub rsp, 56
    mov r8d, edi
    mov r9d, esi
    mov rdi, rsp
    mov rsi, rdx
    mov ecx, 9
    rep movsd
    add rsi, 16
    movsq
    call .Ldecode_speeds
    call .Lencode_speeds
    mov eax, [rsp+36]
    cmp eax, [rsp+40]
    jne .Ltcset_apply
    and dword ptr [rsp+8], ~CIBAUD /* implicit input speed */
.Ltcset_apply:
    mov edi, r8d
    mov esi, TCSETS2
    add esi, r9d                  /* TCSETS2, TCSETSW2 or TCSETSF2 */
    mov rdx, rsp
    mov eax, 16
    syscall
    cmp rax, -25
    jne .Ltcset_done
    require_standard_rates .Ltcset_done
    lea esi, [r9+TCSETS]
    mov eax, 16
    syscall
.Ltcset_done:
    add rsp, 56
    jmp .Lresult
endfunc tcsetattr

.section .note.GNU-stack,"",@progbits
