#include "abi.inc"

/* Linux x86-64 terminal host. Only the UI thread reads, parses and changes
 * modes. A signal on any thread can wake it, including between a flags
 * check and poll(). Keep all restoration out of the signal handler. */
.equ WINCH, 28
.equ ACT_SIZE, 152                 /* glibc struct sigaction */
.equ TIOCGWINSZ, 0x5413
.equ EFD_FLAGS, 0x80800            /* CLOEXEC | NONBLOCK */
.equ RX_CAP, 8192
.equ PASTE_MAX, 65535

.section .rodata
.Lenter_modes:
    .ascii "\033[?1049h\033[?25l\033[?7l\033[?1002h\033[?1006h\033[?2004h"
.equ ENTER_N, . - .Lenter_modes
.Lleave_modes:
    .ascii "\033[0m\033[?2004l\033[?1006l\033[?1002l\033[?7h\033[?1049l\033[?25h"
.equ LEAVE_N, . - .Lleave_modes
.Lsignals:
    .byte 1, 2, 3, 15, WINCH        /* HUP, INT, QUIT, TERM, WINCH */
.equ NSIGS, . - .Lsignals
.balign 8
.Lone: .quad 1
.Lpaste_end: .ascii "\033[201~"
.equ END_N, . - .Lpaste_end

.data
.balign 8
.Lpollfds:
    .long 0, 1                       /* stdin, POLLIN */
.Lwakefd:
    .long -1, 1                      /* eventfd, POLLIN */

.bss
.balign 8
.Lsaved_actions: .zero ACT_SIZE * NSIGS
.Laction:        .zero ACT_SIZE
.Loriginal:      .zero 64            /* glibc struct termios */
.Lraw:           .zero 64
.Lactive:        .zero 4
.Lnhandlers:     .zero 4
.Linflight:      .zero 4
.Lterminate:     .zero 4
.Lresize:        .zero 4

/* Decoder state survives short polls, resizes and split UTF-8/CSI. */
.equ ST_TEXT, 0
.equ ST_ESC, 1
.equ ST_CSI, 2
.equ ST_PASTE, 3
.equ ST_STRING, 4
.equ ST_STRING_ESC, 5
.equ ST_LINUX, 6
.balign 8
.Lexpires:       .zero 8
.Lhead:          .zero 4
.Ltail:          .zero 4
.Lstate:         .zero 4
.Lutf_n:         .zero 4
.Lutf:           .zero 4
.Lparams:        .zero 12
.Lindex:         .zero 4
.Lsgr:           .zero 4
.Linvalid:       .zero 4
.Ldigits:        .zero 4
.Lpaste_n:       .zero 4
.Lmatch:         .zero 4
.Lrx:            .zero RX_CAP
.balign 8
.Ldiscard:       .zero 8

.macro tty_storage name, length
    .globl \name
    .type \name,@object
\name:
    .zero \length
    .size \name, . - \name
.endm
tty_storage mouse_x, 4
tty_storage mouse_y, 4
tty_storage mouse_btn, 4
tty_storage mouse_up, 4
tty_storage paste_buf, 65536

.text
/* Don't call libc or touch errno in signal context. Coalesce resizes; a
 * full eventfd means there's already a readable wakeup. */
/* Share the signal-safe nonblocking eventfd and its close interlock.
 * The ready flag owns the event; writes are just hints, safely coalesced. */
.globl tty_wake_worker
.hidden tty_wake_worker
tty_wake_worker:
    lock inc dword ptr [rip+.Linflight]
    jmp .Lwake
.Lsignal:
    lock inc dword ptr [rip+.Linflight]
    cmp edi, WINCH
    jne .Lstop
    mov dword ptr [rip+.Lresize], 1
    jmp .Lwake
.Lstop:
    mov dword ptr [rip+.Lterminate], 1
.Lwake:
    mov edi, [rip+.Lwakefd]
    test edi, edi
    js .Lsignalled
    lea rsi, [rip+.Lone]
    mov edx, 8
    mov eax, 1                       /* SYS_write */
    syscall
.Lsignalled:
    lock dec dword ptr [rip+.Linflight]
    ret

/* Write the short mode switches, retrying partial writes and EINTR. */
.Lmodes:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rsi
    mov r12d, edx
.Lwrite:
    mov edi, 1
    mov rsi, rbx
    mov rdx, r12
    call write@PLT
    test rax, rax
    jg .Lwrote
    jz .Lwrite_done
    call __errno_location@PLT
    cmp dword ptr [rax], 4
    je .Lwrite
    xor eax, eax
    jmp .Lwrite_done
.Lwrote:
    add rbx, rax
    sub r12, rax
    jnz .Lwrite
    mov eax, 1
.Lwrite_done:
    add rsp, 8
    pop r12
    pop rbx
    ret

.globl tty_init
.type tty_init,@function
tty_init:
    push rbx
    cmp dword ptr [rip+.Lactive], 0
    jne .Lok
    xor edi, edi
    call isatty@PLT
    test eax, eax
    jz .Lfail
    mov edi, 1
    call isatty@PLT
    test eax, eax
    jz .Lfail
    xor edi, edi
    lea rsi, [rip+.Loriginal]
    call tcgetattr@PLT
    test eax, eax
    jnz .Lfail
    lea rsi, [rip+.Loriginal]
    lea rdi, [rip+.Lraw]
    mov ecx, 8
    rep movsq
    lea rdi, [rip+.Lraw]
    call cfmakeraw@PLT

    xor edi, edi
    mov esi, EFD_FLAGS
    call eventfd@PLT
    test eax, eax
    js .Lfail
    mov [rip+.Lwakefd], eax
    xor ebx, ebx
    mov [rip+.Lterminate], ebx
    mov [rip+.Lresize], ebx
    mov [rip+.Lexpires], rbx
    mov [rip+.Lhead], ebx
    mov [rip+.Ltail], ebx
    mov [rip+.Lstate], ebx
    mov [rip+.Lutf_n], ebx
    mov byte ptr [rip+paste_buf], 0
    lea rax, [rip+.Lsignal]
    mov [rip+.Laction], rax
    mov dword ptr [rip+.Laction+136], 0x10000000 /* SA_RESTART */
.Linstall:
    lea rdi, [rip+.Lsignals]
    movzx edi, byte ptr [rdi+rbx]
    lea rsi, [rip+.Laction]
    imul eax, ebx, ACT_SIZE
    lea rdx, [rip+.Lsaved_actions]
    add rdx, rax
    call sigaction@PLT
    test eax, eax
    jnz .Lrollback
    inc ebx
    mov [rip+.Lnhandlers], ebx
    cmp ebx, NSIGS
    jb .Linstall
    xor edi, edi
    xor esi, esi                       /* TCSANOW */
    lea rdx, [rip+.Lraw]
    call tcsetattr@PLT
    test eax, eax
    jnz .Lrollback
    mov dword ptr [rip+.Lactive], 1
    call tty_size
    lea rsi, [rip+.Lenter_modes]
    mov edx, ENTER_N
    call .Lmodes
    test eax, eax
    jz .Lrollback
.Lok:
    mov eax, 1
    pop rbx
    ret
.Lrollback:
    call tty_close
.Lfail:
    xor eax, eax
    pop rbx
    ret
.size tty_init, . - tty_init

.globl tty_close
.type tty_close,@function
tty_close:
    push rbx
    cmp dword ptr [rip+.Lactive], 0
    je .Luninstall
    mov dword ptr [rip+.Lactive], 0
    xor edi, edi
    xor esi, esi                       /* don't pass raw typeahead to shell */
    call tcflush@PLT
.Lrestore:
    xor edi, edi
    xor esi, esi
    lea rdx, [rip+.Loriginal]
    call tcsetattr@PLT
    test eax, eax
    jz .Lleave
    call __errno_location@PLT
    cmp dword ptr [rax], 4
    je .Lrestore
.Lleave:
    lea rsi, [rip+.Lleave_modes]
    mov edx, LEAVE_N
    call .Lmodes
.Luninstall:
    mov ebx, [rip+.Lnhandlers]
    test ebx, ebx
    jz .Lclosefd
    dec ebx
    mov [rip+.Lnhandlers], ebx
    lea rdi, [rip+.Lsignals]
    movzx edi, byte ptr [rdi+rbx]
    imul eax, ebx, ACT_SIZE
    lea rsi, [rip+.Lsaved_actions]
    add rsi, rax
    xor edx, edx
    call sigaction@PLT
    jmp .Luninstall
.Lclosefd:
    mov edi, -1
    xchg [rip+.Lwakefd], edi
    test edi, edi
    js .Lclosed
    /* Workers can still be alive. Don't let a handler using the old fd
     * race a close and write its wakeup to a newly opened file. */
.Ldrain_handlers:
    cmp dword ptr [rip+.Linflight], 0
    je .Lclose_wake
    pause
    jmp .Ldrain_handlers
.Lclose_wake:
    call close@PLT
.Lclosed:
    pop rbx
    ret
.size tty_close, . - tty_close

.globl tty_size
.type tty_size,@function
tty_size:
    sub rsp, 8
    xor edi, edi
    mov esi, TIOCGWINSZ
    mov rdx, rsp
    xor eax, eax
    call ioctl@PLT
    mov ecx, 80
    mov edx, 24
    test eax, eax
    jnz .Lsize_set
    movzx eax, word ptr [rsp+2]
    test eax, eax
    cmovnz ecx, eax
    movzx eax, word ptr [rsp]
    test eax, eax
    cmovnz edx, eax
    mov eax, 500
    cmp ecx, eax
    cmova ecx, eax
    mov eax, 200
    cmp edx, eax
    cmova edx, eax
.Lsize_set:
    mov [rip+cols], ecx
    mov [rip+rows], edx
    add rsp, 8
    ret
.size tty_size, . - tty_size

/* r12 = absolute caller deadline in monotonic microseconds. The escape
 * deadline is independent: tty_next(0) never has to sleep to resolve ESC.
 * Always permit one nonblocking refill even at an expired caller deadline. */
.globl fast_tty_drained
.hidden fast_tty_drained
.type fast_tty_drained,@function
fast_tty_drained:
    mov eax,[rip+.Lhead]
    sub eax,[rip+.Ltail]
    or eax,[rip+.Lstate]
    or eax,[rip+.Lutf_n]
    or eax,[rip+.Lterminate]
    or eax,[rip+.Lresize]
    sete al
    movzx eax,al
    ret
.size fast_tty_drained,.-fast_tty_drained

.globl tty_next
.type tty_next,@function
tty_next:
    push rbx
    push r12
    push r13
    cmp dword ptr [rip+.Lactive], 0
    je .Lquit
    xor ebx, ebx
    movsxd r12, edi
    test edi, edi
    js .Linfinite
    call g_get_monotonic_time@PLT
    imul r12, r12, 1000
    add r12, rax
    jmp .Lcheck
.Linfinite:
    mov r12, 0x3fffffffffffffff
.Lcheck:
    cmp dword ptr [rip+.Lterminate], 0
    jne .Lquit
    cmp dword ptr [rip+.Lresize], 0
    jne .Lresized
    mov eax, [rip+.Lhead]
    cmp eax, [rip+.Ltail]
    jae .Lwait
    lea rdx, [rip+.Lrx]
    movzx edi, byte ptr [rdx+rax]
    inc eax
    mov [rip+.Lhead], eax
    mov qword ptr [rip+.Lexpires], 0
    call .Ldecode
    test eax, eax
    jz .Lcheck
    jmp .Lreturn
.Lwait:
    /* Only after consuming available keys. Neither modify the state of
     * a split sequence nor identify an early wake as an idle timeout. */
    cmp dword ptr [rip+next_art_ready],0
    je .Lwait_normal
    cmp dword ptr [rip+next_art_requested],0
    je .Lwait_normal
    mov eax,0x120000
    jmp .Lreturn
.Lwait_normal:
    call g_get_monotonic_time@PLT
    mov r13, r12
    mov ecx, [rip+.Lstate]
    cmp ecx, ST_PASTE                /* never time out into command mode */
    je .Lcompute_wait
    or ecx, [rip+.Lutf_n]
    jz .Lcompute_wait
    mov rdx, [rip+.Lexpires]
    test rdx, rdx
    jnz .Lpending
    lea rdx, [rax+500000]
    lea rcx, [rax+35000]
    cmp dword ptr [rip+.Lstate], ST_ESC
    cmove rdx, rcx
    mov [rip+.Lexpires], rdx
.Lpending:
    cmp rax, rdx
    jae .Lexpired
    cmp rdx, r13
    cmovb r13, rdx
.Lcompute_wait:
    sub r13, rax
    jg .Lpositive
    test ebx, ebx
    jnz .Ltimeout
    xor edx, edx
    jmp .Lpoll
.Lpositive:
    lea rax, [r13+999]
    xor edx, edx
    mov ecx, 1000
    div rcx
    mov edx, 0x7fffffff
    cmp rax, rdx
    cmovb edx, eax
.Lpoll:
    lea rdi, [rip+.Lpollfds]
    mov esi, 2
    call poll@PLT
    test eax, eax
    js .Lpoll_error
    jz .Lpoll_timeout
    cmp word ptr [rip+.Lwakefd+6], 0
    je .Lread
    test word ptr [rip+.Lwakefd+6], 1
    jz .Lquit
    mov edi, [rip+.Lwakefd]
    lea rsi, [rip+.Ldiscard]
    mov edx, 8
    call read@PLT
    /* An eventfd write also announces a scanner packet. Always give
     * signals and bytes already waiting on the terminal priority. */
    mov eax, [rip+.Lterminate]
    or eax, [rip+.Lresize]
    jnz .Lcheck
    cmp word ptr [rip+.Lpollfds+6], 0
    jne .Lread
    mov eax, 0x120000
    jmp .Lreturn
.Lread:
    test word ptr [rip+.Lpollfds+6], 1
    jz .Lquit                         /* HUP/ERR/NVAL without data */
    xor edi, edi
    lea rsi, [rip+.Lrx]
    mov edx, RX_CAP
    call read@PLT
    test rax, rax
    js .Lpoll_error
    jz .Lquit
    mov dword ptr [rip+.Lhead], 0
    mov [rip+.Ltail], eax
    mov ebx, 1
    jmp .Lcheck
.Lpoll_error:
    call __errno_location@PLT
    cmp dword ptr [rax], 4            /* EINTR */
    je .Lcheck
    cmp dword ptr [rax], 11           /* EAGAIN */
    jne .Lquit
.Lpoll_timeout:
    mov ebx, 1
    jmp .Lcheck
.Lexpired:
    mov eax, [rip+.Lstate]
    mov dword ptr [rip+.Lstate], ST_TEXT
    mov qword ptr [rip+.Lexpires], 0
    cmp eax, ST_ESC
    mov eax, K_ESC
    je .Lreturn
    cmp dword ptr [rip+.Lutf_n], 0
    je .Lcheck
    mov dword ptr [rip+.Lutf_n], 0
    mov eax, 0xfffd
    jmp .Lreturn
.Lresized:
    mov dword ptr [rip+.Lresize], 0    /* incorporate all resizes up to now */
    call tty_size
    mov eax, K_SIZE
    jmp .Lreturn
.Lquit:
    mov eax, K_QUIT
    jmp .Lreturn
.Ltimeout:
    xor eax, eax
.Lreturn:
    pop r13
    pop r12
    pop rbx
    ret
.size tty_next, . - tty_next

/* Consume one buffered byte in edi; return 0 until a complete event.
 * Unknown CSI and control strings (notably Kitty replies) are swallowed
 * whole instead of interpreting their contents as reader commands. */
.Ldecode:
    mov eax, [rip+.Lstate]
    cmp eax, ST_PASTE
    je .Lpaste_byte
    cmp eax, ST_CSI
    je .Lcsi
    cmp eax, ST_ESC
    je .Lescape
    cmp eax, ST_STRING
    jae .Lstring_byte
    mov ecx, [rip+.Lutf_n]
    test ecx, ecx
    jnz .Lcontinuation
    cmp edi, K_ESC
    je .Lstart_escape
    mov eax, edi
    cmp edi, 128
    jb .Ldecoded
    lea eax, [rdi-0xc2]
    cmp eax, 0xf4-0xc2
    ja .Lreplacement
    jmp .Lutf_byte
.Lcontinuation:
    lea eax, [rdi-128]
    cmp eax, 63
    jbe .Lutf_byte
    dec dword ptr [rip+.Lhead]        /* don't swallow the next valid key */
    jmp .Lreplacement
.Lutf_byte:
    lea rax, [rip+.Lutf]
    mov [rax+rcx], dil
    inc ecx
    mov [rip+.Lutf_n], ecx
    mov rdi, rax
    mov esi, ecx
    sub rsp, 8
    call g_utf8_get_char_validated@PLT
    add rsp, 8
    test eax, eax
    jns .Lscalar
    cmp eax, -2
    jne .Lreplacement
    cmp dword ptr [rip+.Lutf_n], 4
    jb .Lmore
.Lreplacement:
    mov eax, 0xfffd
.Lscalar:
    mov dword ptr [rip+.Lutf_n], 0
.Ldecoded:
    ret

.Lstart_escape:
    mov dword ptr [rip+.Lstate], ST_ESC
.Lmore:
    xor eax, eax
    ret
.Lescape:
    cmp edi, '['
    je .Lstart_csi
    cmp edi, 'O'                      /* SS3: same finals as CSI */
    je .Lstart_csi
    cmp edi, ']'
    je .Lstart_string
    cmp edi, 'P'
    je .Lstart_string
    cmp edi, '_'
    je .Lstart_string
    cmp edi, '^'
    je .Lstart_string
    cmp edi, 'X'
    je .Lstart_string
    mov dword ptr [rip+.Lstate], ST_TEXT
    dec dword ptr [rip+.Lhead]        /* two quick, independent keystrokes */
    mov eax, K_ESC
    ret
.Lstring_byte:
    cmp eax, ST_LINUX                 /* Linux console F1 = ESC [[ A */
    je .Llinux_key
    cmp edi, 7
    je .Lend_string
    cmp edi, K_ESC
    je .Lstring_esc
    cmp eax, ST_STRING_ESC
    jne .Lmore
    cmp edi, 92                       /* ST = ESC backslash */
    je .Lend_string
.Lstart_string:
    mov dword ptr [rip+.Lstate], ST_STRING
    jmp .Lmore
.Lstring_esc:
    mov dword ptr [rip+.Lstate], ST_STRING_ESC
    jmp .Lmore
.Lend_string:
    mov dword ptr [rip+.Lstate], ST_TEXT
    jmp .Lmore
.Llinux_key:
    mov dword ptr [rip+.Lstate], ST_TEXT
    cmp edi, 'A'
    je .Lf1
    jmp .Lmore

/* Three decimal parameters suffice for mouse, CSI-u and modifyOtherKeys.
 * Consume malformed/oversized sequences through their final byte. */
.Lstart_csi:
    mov dword ptr [rip+.Lstate], ST_CSI
    pxor xmm0, xmm0
    movdqu [rip+.Lparams], xmm0       /* params and index */
    mov qword ptr [rip+.Lsgr], 0      /* sgr and invalid */
    mov dword ptr [rip+.Ldigits], 0
    jmp .Lmore
.Lcsi:
    cmp edi, K_ESC
    je .Lstart_escape
    cmp edi, 0x40
    jae .Lfinal
    cmp edi, '<'
    je .Lmouse_start
    mov ecx, [rip+.Lindex]
    cmp edi, ';'
    je .Lseparator
    cmp edi, ':'                      /* Kitty modifiers:event type */
    jne .Ldigit
    cmp ecx, 1
    jne .Lbad_csi
    cmp dword ptr [rip+.Lsgr], 0
    jne .Lbad_csi
    jmp .Lseparator
.Ldigit:
    sub edi, '0'
    cmp edi, 9
    ja .Lbad_csi
    lea rdx, [rip+.Lparams]
    mov eax, [rdx+rcx*4]
    inc dword ptr [rip+.Ldigits]
    cmp dword ptr [rip+.Ldigits], 7
    ja .Lbad_csi
    imul eax, eax, 10
    add eax, edi
    mov [rdx+rcx*4], eax
    jmp .Lmore
.Lseparator:
    cmp ecx, 2
    jae .Lbad_csi
    cmp dword ptr [rip+.Lsgr], 0
    je .Ladvance_param
    cmp dword ptr [rip+.Ldigits], 0
    je .Lbad_csi
.Ladvance_param:
    mov dword ptr [rip+.Ldigits], 0
    inc dword ptr [rip+.Lindex]
    jmp .Lmore
.Lmouse_start:
    mov eax, [rip+.Ldigits]
    or eax, [rip+.Lindex]
    or eax, [rip+.Lsgr]
    jnz .Lbad_csi
    mov dword ptr [rip+.Lsgr], 1
    jmp .Lmore
.Lbad_csi:
    mov dword ptr [rip+.Linvalid], 1
    jmp .Lmore
.Lfinal:
    mov dword ptr [rip+.Lstate], ST_TEXT
    cmp dword ptr [rip+.Linvalid], 0
    jne .Lmore
    mov eax, [rip+.Lparams]
    mov edx, [rip+.Lparams+4]
    mov ecx, [rip+.Lparams+8]
    cmp dword ptr [rip+.Lsgr], 0
    jne .Lmouse
    cmp edi, '~'
    je .Ltilde
    cmp ecx, 3                        /* ignore Kitty release events */
    je .Lmore
    cmp edi, 'u'
    je .Lcsi_u
    cmp edi, '['
    je .Llinux
    cmp edi, 'Z'
    je .Lbtab
    cmp edi, 'P'
    je .Lf1
    cmp edi, 'H'
    je .Lhome
    cmp edi, 'F'
    je .Lend_key
    sub edi, 'A'
    cmp edi, 3
    ja .Lmore
    lea rdx, [rip+.Larrows]
    mov eax, [rdx+rdi*4]
    ret
.Llinux:
    mov dword ptr [rip+.Lstate], ST_LINUX
    jmp .Lmore
.Lmouse:
    cmp dword ptr [rip+.Lindex], 2
    jne .Lmore
    cmp eax, 255
    ja .Lmore
    dec edx
    cmp edx, 65534
    ja .Lmore
    dec ecx
    cmp ecx, 65534
    ja .Lmore
    xor esi, esi
    cmp edi, 'M'
    je .Lmouse_emit
    cmp edi, 'm'
    jne .Lmore
    inc esi
.Lmouse_emit:
    mov [rip+mouse_btn], eax
    mov [rip+mouse_x], edx
    mov [rip+mouse_y], ecx
    mov [rip+mouse_up], esi
    mov eax, K_MOUSE
    ret

.Ltilde:
    cmp eax, 27                       /* xterm modifyOtherKeys */
    je .Lmodified
    cmp ecx, 3
    je .Lmore
    cmp eax, 200
    je .Lstart_paste
    cmp eax, 21
    je .Lf10
    cmp eax, 11
    je .Lf1
    cmp eax, 8
    ja .Lmore
    lea rdx, [rip+.Ltilde_keys]
    mov eax, [rdx+rax*4]
    ret
.Lmodified:
    mov eax, ecx
.Lcsi_u:
    cmp eax, 0x10ffff
    ja .Lmore
    cmp eax, 0xd800
    jb .Lmodifiers
    cmp eax, 0xdfff
    jbe .Lmore
    cmp eax, 63743                    /* outside Kitty's reserved PUA */
    ja .Lmodifiers
    cmp eax, 57373
    je .Lf10
    cmp eax, 57364
    je .Lf1
    cmp eax, 57363
    je .Lmenu
    cmp eax, 57357
    ja .Lmore                        /* unsupported Kitty function keys */
    sub eax, 57344
    mov ecx, eax
    lea rax, [rip+.Lkitty_keys]
    mov eax, [rax+rcx*4]
.Lmodifiers:
    test edx, edx
    jz .Ldecoded
    dec edx
    test edx, 0x3a                   /* no ABI for Alt, Super, Hyper, Meta */
    jnz .Lmore
    test edx, 4
    jnz .Lctrl
    test edx, 1
    jz .Ldecoded
    cmp eax, K_TAB
    je .Lbtab
    lea ecx, [rax-'a']
    cmp ecx, 25
    ja .Ldecoded
    sub eax, 32
    ret
.Lctrl:
    or eax, 32
    lea ecx, [rax-'a']
    cmp ecx, 25
    ja .Lmore
    sub eax, 96
    ret
.Lf10:
    test edx, edx
    jz .Lmore
    test edx, 1                      /* modifier 1 + Shift bit */
    jnz .Lmore
.Lmenu:
    mov eax, K_MENU
    ret
.Lbtab:
    mov eax, K_BTAB
    ret
.Lf1:
    mov eax, K_F1
    ret
.Lhome:
    mov eax, K_HOME
    ret
.Lend_key:
    mov eax, K_END
    ret

.section .rodata
.balign 4
.Larrows:     .long K_UP, K_DOWN, K_RIGHT, K_LEFT
.Ltilde_keys: .long 0, K_HOME, 0, K_DEL, K_END, K_PGUP, K_PGDN, K_HOME, K_END
.Lkitty_keys: .long K_ESC, K_ENTER, K_TAB, K_BS, 0, K_DEL, K_LEFT, K_RIGHT
              .long K_UP, K_DOWN, K_PGUP, K_PGDN, K_HOME, K_END
.text

/* Keep counting through the six delimiter bytes even after saturation.
 * A long paste is one event, never a series of interactive commands. */
.Lstart_paste:
    cmp dword ptr [rip+.Lindex], 0
    jne .Lmore
    mov dword ptr [rip+.Lstate], ST_PASTE
    mov dword ptr [rip+.Lpaste_n], 0
    mov dword ptr [rip+.Lmatch], 0
    mov byte ptr [rip+paste_buf], 0
    jmp .Lmore
.Lpaste_byte:
    mov ecx, [rip+.Lpaste_n]
    cmp ecx, PASTE_MAX
    jae .Lcount_only
    lea rdx, [rip+paste_buf]
    mov [rdx+rcx], dil
.Lcount_only:
    cmp ecx, PASTE_MAX+END_N
    jae .Lcheck_end
    inc ecx
    mov [rip+.Lpaste_n], ecx
.Lcheck_end:
    mov eax, [rip+.Lmatch]
    lea rdx, [rip+.Lpaste_end]
    cmp dil, [rdx+rax]
    je .Lmatched
    xor eax, eax
    cmp edi, K_ESC                   /* only overlapping prefix */
    sete al
    jmp .Lsave_match
.Lmatched:
    inc eax
    cmp eax, END_N
    je .Lfinish_paste
.Lsave_match:
    mov [rip+.Lmatch], eax
    jmp .Lmore

/* Compact in place, preserving complete UTF-8 scalars only. Like the Rust
 * editor, strip C0/C1 (including embedded NUL, CR/LF and DEL). */
.Lfinish_paste:
    push rbx
    push r12
    push r13
    sub rsp, 16
    mov dword ptr [rip+.Lstate], ST_TEXT
    lea rbx, [rip+paste_buf]
    mov r12, rbx
    lea r13, [rbx+rcx-END_N]
.Lfilter:
    mov rsi, r13
    sub rsi, rbx
    jbe .Lpaste_ready
    movzx edx, byte ptr [rbx]
    mov ecx, 1
    cmp edx, 128
    jb .Lprintable
    mov rdi, rbx
    mov rdx, rsp
    call utf8proc_iterate@PLT
    test eax, eax
    jle .Lskip_bad
    mov ecx, eax
    mov edx, [rsp]
.Lprintable:
    cmp edx, 32
    jb .Lskip
    sub edx, 127
    cmp edx, 32
    jbe .Lskip
    mov rsi, rbx
    mov rdi, r12
    rep movsb
    mov rbx, rsi
    mov r12, rdi
    jmp .Lfilter
.Lskip_bad:
    mov ecx, 1
.Lskip:
    add rbx, rcx
    jmp .Lfilter
.Lpaste_ready:
    mov byte ptr [r12], 0
    mov eax, K_PASTE
    add rsp, 16
    pop r13
    pop r12
    pop rbx
    ret
