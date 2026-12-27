/* UTF-8 and Unicode services for the assembly reader. SysV AMD64. */
.intel_syntax noprefix

.section .rodata
#include "ucd.inc"

.text
.macro entry name
    .p2align 4
    .globl \name
    .type \name, @function
\name:
.endm
.macro endfn name
    .size \name, .-\name
.endm

/* A byte per character, pages of 256 deduplicated by ucd.pl. The trailing
 * all-zero pages aren't stored. Take edi, return eax, clobber rcx, rdx. */
.macro property name
    xor eax, eax
    cmp edi, .L\name\()_max
    jae .Lprop_done\@
    mov ecx, edi
    shr ecx, 8
    lea rdx, [rip+.L\name\()_idx]
    movzx eax, byte ptr [rdx+rcx]
    shl eax, 8
    mov al, dil
    lea rdx, [rip+.L\name\()_data]
    movzx eax, byte ptr [rdx+rax]
.Lprop_done\@:
.endm

entry g_unichar_validate
    xor eax, eax
    cmp edi, 0x10ffff
    ja 1f
    sub edi, 0xd800
    cmp edi, 0x800
    setae al
1:  ret
endfn g_unichar_validate

entry g_unichar_isalnum
    property flags
    and eax, 1                        /* L* and N* */
    ret
endfn g_unichar_isalnum

entry g_unichar_isspace
    cmp edi, 128
    jae 2f
    /* HT, LF, FF, CR, space. Not vertical tab or NEL. */
    mov eax, 1
    cmp edi, 32
    je 1f
    lea edx, [rdi-9]
    cmp edx, 1
    jbe 1f
    sub edi, 12
    cmp edi, 1
    setbe al
1:  ret
2:  property flags
    shr eax, 2                        /* all Unicode separators */
    and eax, 1
    ret
endfn g_unichar_isspace

entry g_unichar_tolower
.Llower:
    property cases
    lea rdx, [rip+.Ldelta]
    mov eax, [rdx+rax*8]
    add eax, edi
    ret
endfn g_unichar_tolower

/* Unchecked GLib encoding includes legacy five/six-byte forms. No
 * termination byte is written. A null destination just queries size. */
entry g_unichar_to_utf8
.Lencode:
    mov eax, 1
    xor edx, edx
    cmp edi, 0x80
    jb .Lwrite
    inc eax
    mov dl, 0xc0
    cmp edi, 0x800
    jb .Lwrite
    inc eax
    mov dl, 0xe0
    cmp edi, 0x10000
    jb .Lwrite
    inc eax
    mov dl, 0xf0
    cmp edi, 0x200000
    jb .Lwrite
    inc eax
    mov dl, 0xf8
    cmp edi, 0x4000000
    jb .Lwrite
    inc eax
    mov dl, 0xfc
.Lwrite:
    test rsi, rsi
    jz .Lencoded
    lea ecx, [rax-1]
    test ecx, ecx
    jz .Llead
.Ltrail:
    mov r8d, edi
    and r8d, 63
    or r8d, 128
    mov [rsi+rcx], r8b
    shr edi, 6
    dec ecx
    jnz .Ltrail
.Llead:
    or edi, edx
    mov [rsi], dil
.Lencoded:
    ret
endfn g_unichar_to_utf8

/* Both the structural reader and the strict decoder return the width
 * advertised by the first byte in ecx. rdi, rsi and r11 are preserved.
 * A negative maximum acts as an unbounded unsigned count. Always stop
 * at a NUL instead of probing further in search of a continuation. */
entry g_utf8_get_char
    mov rsi, -1
.Lraw:
    xor r10d, r10d
    jmp .Lread
endfn g_utf8_get_char

entry g_utf8_get_char_validated
.Lstrict:
    mov r10d, 1
.Lread:
    mov ecx, 1
    test rsi, rsi
    jz .Lshort
    test rdi, rdi
    jz .Lbad
    movzx eax, byte ptr [rdi]
    test al, al
    js .Lmultibyte
    jnz .Ldecoded
    test rsi, rsi
    js .Ldecoded
    jmp .Lshort
.Lmultibyte:
    cmp al, 0xc0
    jb .Lbad
    cmp al, 0xfe
    jae .Lbad
    /* r8d = minimum code point for a canonical spelling of this length. */
    inc ecx
    mov r8d, 0x80
    cmp al, 0xe0
    jb .Ltwo
    inc ecx
    mov r8d, 0x800
    cmp al, 0xf0
    jb .Lthree
    inc ecx
    mov r8d, 0x10000
    cmp al, 0xf8
    jb .Lfour
    inc ecx
    cmp al, 0xfc
    jb .Lfive
    inc ecx
    and eax, 1
    jmp .Ltails
.Lfive:
    and eax, 3
    jmp .Ltails
.Lfour:
    and eax, 7
    jmp .Ltails
.Lthree:
    and eax, 15
    jmp .Ltails
.Ltwo:
    and eax, 31
.Ltails:
    mov r9d, 1
.Ltail_loop:
    cmp r9, rsi
    jae .Lshort
    movzx edx, byte ptr [rdi+r9]
    sub edx, 0x80
    cmp edx, 0x3f
    ja .Lnontrail
    shl eax, 6
    or eax, edx
    inc r9d
    cmp r9d, ecx
    jb .Ltail_loop
    test r10d, r10d
    jz .Ldecoded
    cmp ecx, 4
    ja .Lbad
    cmp eax, r8d
    jb .Lbad
    cmp eax, 0x10ffff
    ja .Lbad
    lea edx, [rax-0xd800]
    cmp edx, 0x800
    jb .Lbad
.Ldecoded:
    ret
.Lnontrail:
    /* GLib diagnoses a NUL while testing a short bounded prefix as
     * invalid. When there was room for the character it means partial. */
    cmp edx, -128
    jne .Lbad
    cmp rsi, rcx
    jb .Lbad
.Lshort:
    mov eax, -1
    sub eax, r10d                     /* -2 strict, -1 unchecked */
    ret
.Lbad:
    mov eax, -1
    ret
endfn g_utf8_get_char_validated

entry g_utf8_validate
    mov r11, rdx
    test rsi, rsi
    jz .Lvalid
    jns 1f
    mov rsi, -1
1:  test rdi, rdi
    jz .Linvalid
    /* Skip runs of 16 nonzero ASCII bytes. Signed 0 < x excludes both
     * NUL and every multibyte code unit. Only span loads with explicit
     * bounds: an unbounded C string stays on the strict scalar path. */
.Lscan_run:
    cmp rsi,16
    jl .Lscan
    pxor xmm0,xmm0
.Lscan_ascii:
    movdqu xmm1,[rdi]
    pcmpgtb xmm1,xmm0
    pmovmskb eax,xmm1
    xor eax,65535
    jnz .Lscan_first
    add rdi,16
    sub rsi,16
    cmp rsi,16
    jae .Lscan_ascii
    test rsi,rsi
    jz .Lvalid
    jmp .Lscan
.Lscan_first:
    bsf eax,eax
    add rdi,rax
    sub rsi,rax
.Lscan:
    movzx eax, byte ptr [rdi]
    test al, al
    js .Lscan_multi
    jz .Lscan_nul
    inc rdi
    dec rsi
    jnz .Lscan
    jmp .Lvalid
.Lscan_multi:
    sub rsp, 8
    call .Lstrict
    add rsp, 8
    test eax, eax
    js .Linvalid
    add rdi, rcx
    sub rsi, rcx
    jnz .Lscan_run
.Lvalid:
    mov eax, 1
    jmp .Lscan_end
.Lscan_nul:
    test rsi, rsi
    js .Lvalid
.Linvalid:
    xor eax, eax
.Lscan_end:
    test r11, r11
    jz 1f
    mov [r11], rdi
1:  ret
endfn g_utf8_validate

entry g_utf8_find_next_char
    test rdi, rdi
    jz .Lno_next
    test rsi, rsi
    jnz .Lnext
    cmp byte ptr [rdi], 0
    je .Lno_next
    mov rsi, -1
.Lnext:
    inc rdi
    cmp rdi, rsi
    jae .Lno_next
    movzx eax, byte ptr [rdi]
    and al, 0xc0
    cmp al, 0x80
    je .Lnext
    mov rax, rdi
    ret
.Lno_next:
    xor eax, eax
    ret
endfn g_utf8_find_next_char

/* The three string transformations share a count pass followed by an
 * exact-size write pass. r12/r13 are the input cursor and bytes remaining,
 * r14 the output length, rbp the destination or NULL, r15d the operation.
 * The two case operations have GLib's valid-UTF-8 precondition. Treat
 * incomplete input as malformed, never reading past a byte limit. */
.equ REPAIR, 0
.equ FOLD,   1
.equ LOWER,  2
.equ TURKIC, 3
.equ LITH,   4

entry g_utf8_make_valid
    mov edx, REPAIR
    jmp .Ltransform
endfn g_utf8_make_valid

entry g_utf8_casefold
    mov edx, FOLD
    jmp .Ltransform
endfn g_utf8_casefold

entry g_utf8_strdown
    mov edx, LOWER
.Ltransform:
    test rdi, rdi
    jz .Lnull
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 40
    mov [rsp], rdi
    mov r15d, edx
    xor ebp, ebp
    test rsi, rsi
    js .Lc_string
    mov rax, rsi
    test edx, edx
    jz .Lhave_len                     /* repair embedded NUL, too */
    call strnlen@PLT
    jmp .Lhave_len
.Lc_string:
    call strlen@PLT
.Lhave_len:
    mov [rsp+8], rax
    cmp r15d, LOWER
    jne .Lpass
    /* Snapshot the active LC_CTYPE language for both passes. */
    xor edi, edi
    xor esi, esi
    call setlocale@PLT
    test rax, rax
    jz .Lpass
    cmp byte ptr [rax], 0
    je .Lpass
    movzx eax, word ptr [rax]
    cmp eax, 0x7274                   /* tr */
    je .Lturkic_mode
    cmp eax, 0x7a61                   /* az */
    je .Lturkic_mode
    cmp eax, 0x746c                   /* lt */
    jne .Lpass
    mov r15d, LITH
    jmp .Lpass
.Lturkic_mode:
    mov r15d, TURKIC
.Lpass:
    mov r12, [rsp]
    mov r13, [rsp+8]
    xor r14d, r14d
.Lconvert:
    test r13, r13
    jz .Lpass_end
    movzx ebx, byte ptr [r12]
    test bl, bl
    js .Lconvert_multi
    jz .Lreplace
    inc r12
    dec r13
    cmp r15d, REPAIR
    je .Lascii
    lea eax, [rbx-'A']
    cmp eax, 'Z'-'A'
    ja .Lascii
    cmp r15d, TURKIC
    jae .Llocale_ascii
.Lascii_lower:
    or bl, 32
.Lascii:
    test rbp, rbp
    jz 1f
    mov [rbp+r14], bl
1:  inc r14
    jns .Lconvert
    jmp .Loverflow

.Lconvert_multi:
    mov [rsp+16], r12                 /* start of the original sequence */
    mov rdi, r12
    mov rsi, r13
    cmp r15d, REPAIR
    jne .Lcase
    call .Lstrict
    test eax, eax
    js .Lreplace
    add r12, rcx
    sub r13, rcx
    mov rsi, rdi
    jmp .Lappend
.Lreplace:
    inc r12
    dec r13
    mov eax, 0xfffd                   /* one replacement per bad byte */
    jmp .Lemit

.Lcase:
    call .Lraw
    cmp rcx, r13
    cmova rcx, r13
    add r12, rcx
    sub r13, rcx
    mov ebx, eax
    cmp r15d, FOLD
    jne .Ldown
    mov edi, ebx
    property cases
    lea rdx, [rip+.Ldelta]
    mov eax, [rdx+rax*8+4]
    cmp eax, 0x110000
    jge .Lexpand
    add eax, ebx
    jmp .Lemit
.Lexpand:
    lea rsi, [rip+.Lexpansion]
    lea rsi, [rsi+rax-0x110000]
    movzx ecx, byte ptr [rsi]
    inc rsi
    jmp .Lappend

.Ldown:
    cmp ebx, 0x3a3
    je .Lsigma
    cmp ebx, 0x130
    je .Ldotted_i
    cmp r15d, TURKIC
    jb .Lsimple
    je .Lturkic
    cmp ebx, 0x12e
    je .Lcheck_above
    lea eax, [rbx-0xff29]
    cmp eax, 1
    jbe .Lcheck_above
    cmp ebx, 0xcc
    je .Lgrave
    cmp ebx, 0xcd
    je .Lacute
    cmp ebx, 0x128
    je .Ltilde
.Lsimple:
    mov edi, ebx
    call .Llower
    cmp eax, ebx
    jne .Lemit
    mov rsi, [rsp+16]                 /* no change: retain source bytes */
    mov rcx, r12
    sub rcx, rsi
    jmp .Lappend
.Lsigma:
    /* GLib tests the immediately following character's letter category. */
    test r13, r13
    jz .Lfinal_sigma
    mov rdi, r12
    mov rsi, r13
    call .Lraw
    mov edi, eax
    property flags
    test al, 2
    jz .Lfinal_sigma
    mov eax, 0x3c3
    jmp .Lemit
.Lfinal_sigma:
    mov eax, 0x3c2
    jmp .Lemit

.Llocale_ascii:
    lea eax, [rbx-'I']
    cmp eax, 1
    ja .Lascii_lower
    cmp r15d, LITH
    je .Lcheck_above
    cmp bl, 'I'
    jne .Lascii_lower
    jmp .Lturkic_i
.Lturkic:
    cmp ebx, 0xff29                   /* full-width I */
    jne .Lsimple
.Lturkic_i:
    mov eax, 0x131
    cmp r13, 2
    jb .Lemit
    cmp word ptr [r12], 0x87cc        /* immediately followed by U+0307 */
    jne .Lemit
    add r12, 2
    sub r13, 2
.Lplain_i:
    mov eax, 'i'
    jmp .Lemit
.Ldotted_i:
    cmp r15d, TURKIC
    je .Lplain_i
    mov ebx, 'I'
    jmp .Ladd_dot

.Lcheck_above:
    /* Lithuanian More_Above: scan non-starters for class 230. */
    mov rdi, r12
    mov rsi, r13
.Laccent:
    test rsi, rsi
    jz .Lsimple
    call .Lraw
    sub rsi, rcx
    jb .Lsimple
    lea r11, [rdi+rcx]
    mov edi, eax
    property flags
    test al, 16
    jnz .Ladd_dot
    mov rdi, r11
    test al, 8
    jnz .Laccent
    jmp .Lsimple
.Ladd_dot:
    mov edi, ebx
    call .Llower
    mov edi, eax
    lea rsi, [rsp+24]
    call .Lencode
    lea rsi, [rsp+24]
    mov word ptr [rsi+rax], 0x87cc
    lea ecx, [rax+2]
    jmp .Lappend
.Lgrave:
    mov al, 0x80
    jmp .Li_accent
.Lacute:
    mov al, 0x81
    jmp .Li_accent
.Ltilde:
    mov al, 0x83
.Li_accent:
    lea rsi, [rsp+24]
    mov dword ptr [rsi], 0xcc87cc69   /* i + U+0307 + accent */
    mov [rsi+4], al
    mov ecx, 5
    jmp .Lappend

.Lemit:
    mov edi, eax
    lea rsi, [rbp+r14]
    test rbp, rbp
    cmovz rsi, rbp
    call .Lencode
    jmp .Lcount
.Lappend:
    mov eax, ecx
    test rbp, rbp
    jz .Lcount
    lea rdi, [rbp+r14]
    rep movsb
.Lcount:
    add r14, rax
    jns .Lconvert
.Loverflow:
    call abort@PLT                    /* like g_malloc on impossible sizes */
.Lpass_end:
    test rbp, rbp
    jnz .Lfinish
    lea rdi, [r14+1]
    call malloc@PLT
    test rax, rax
    jz .Loverflow
    mov rbp, rax
    jmp .Lpass
.Lfinish:
    mov byte ptr [rbp+r14], 0
    mov rax, rbp
    add rsp, 40
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.Lnull:
    xor eax, eax
    ret
endfn g_utf8_strdown

.section .note.GNU-stack,"",@progbits
