/* Mutable GString and printf-family shims. SysV AMD64 LP64. */
#include "defs.inc"

.equ BUF,0
.equ LEN,8
.equ CAP,16

.Lfatal:
    fatal

/* Grow to fit rsi bytes plus the sentinel, preserving the descriptor. */
.Lreserve:
    mov eax,127
    cmp rsi,rax
    cmovb rsi,rax
    bsr rcx,rsi
    cmp ecx,62
    jae .Lfatal
    mov esi,2
    shl rsi,cl
    mov [rdi+CAP],rsi
    push rdi
    mov rdi,[rdi+BUF]
    call g_realloc@PLT
    pop rdi
    mov [rdi+BUF],rax
    ret

fn g_string_sized_new
    push rdi
    mov edi,24
    call g_malloc@PLT
    mov rsi,[rsp]
    mov rdi,rax
    mov qword ptr [rdi+BUF],0
    mov qword ptr [rdi+LEN],0
    call .Lreserve
    mov byte ptr [rax],0
    mov rax,rdi
    add rsp,8
    ret
endfn g_string_sized_new

fn g_string_new
    test rdi,rdi
    jz g_string_sized_new@PLT
    push rbx
    push r12
    push r13
    mov rbx,rdi
    call strlen@PLT
    mov r12,rax
    lea rdi,[rax+2]                /* GLib's initial extra headroom */
    call g_string_sized_new@PLT
    mov r13,rax
    mov [rax+LEN],r12
    mov rdi,[rax+BUF]
    mov rsi,rbx
    lea rdx,[r12+1]
    call memcpy@PLT
    mov rax,r13
    pop r13
    pop r12
    pop rbx
    ret
endfn g_string_new

fn g_string_free
    test rdi,rdi
    jz 2f
    push rbx
    mov rbx,[rdi+BUF]
    test esi,esi
    jz 1f
    mov rbx,rdi
    mov rdi,[rdi+BUF]
    call free@PLT
    mov rdi,rbx
    xor ebx,ebx
1:  call free@PLT
    mov rax,rbx
    pop rbx
    ret
2:  xor eax,eax
    ret
endfn g_string_free

fn g_string_truncate
    mov rax,rdi
    test rdi,rdi
    jz 1f
    cmp rsi,[rdi+LEN]
    cmova rsi,[rdi+LEN]
    mov [rdi+LEN],rsi
    mov rdi,[rdi+BUF]
    mov byte ptr [rdi+rsi],0
1:  ret
endfn g_string_truncate

fn g_string_append
    mov rdx,-1
    jmp .Lappend
endfn g_string_append

fn g_string_append_len
.Lappend:
    mov rax,rdi
    test rdi,rdi
    jz .Ldone
    test rsi,rsi
    jz .Ldone
    test rdx,rdx
    jz .Ldone
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12,rsi
    jns .Lknown
    mov rdi,rsi
    call strlen@PLT
    mov rdx,rax
.Lknown:
    mov r13,rdx
    mov rsi,[rbx+LEN]
    add rsi,rdx
    jc .Lfatal
    cmp rsi,[rbx+CAP]
    jb .Lcopy
    /* Rebase a source inside the original buffer if realloc moves it. */
    mov rax,r12
    sub rax,[rbx+BUF]
    mov rdi,rbx
    cmp rax,[rbx+CAP]
    jae .Lexternal
    mov r12,rax
    call .Lreserve
    add r12,rax
    jmp .Lcopy
.Lexternal:
    call .Lreserve
.Lcopy:
    mov rdi,[rbx+BUF]
    add rdi,[rbx+LEN]
    mov rsi,r12
    mov rdx,r13
    call memmove@PLT
    mov byte ptr [rax+r13],0
    add [rbx+LEN],r13
    mov rax,rbx
    pop r13
    pop r12
    pop rbx
.Ldone:
    ret
endfn g_string_append_len

fn g_string_append_c
    mov rax,rdi
    test rdi,rdi
    jz .Ldone
    mov rcx,[rdi+LEN]
    inc rcx
    cmp rcx,[rdi+CAP]
    jae 1f
    mov [rdi+LEN],rcx
    mov rdx,[rdi+BUF]
    mov [rdx+rcx-1],sil
    mov byte ptr [rdx+rcx],0
    ret
1:  push rsi
    mov rsi,rsp
    mov edx,1
    call .Lappend
    add rsp,8
    ret
endfn g_string_append_c

fn g_string_append_unichar
    sub rsp,24
    mov [rsp+8],rdi
    mov edi,esi
    mov rsi,rsp
    call g_unichar_to_utf8@PLT
    mov edx,eax
    mov rdi,[rsp+8]
    mov rsi,rsp
    call .Lappend
    add rsp,24
    ret
endfn g_string_append_unichar

/* snprintf and g_snprintf have identical calling conventions here. */
fn g_snprintf
    jmp snprintf@PLT
endfn g_snprintf

/* Save the register arguments followed by a va_list at offset 176.
   The fixed arguments are all GP values and no XMM slots are skipped. */
.macro save_args gp_bytes,frame
    sub rsp,\frame
    mov [rsp+8],rsi
    mov [rsp+16],rdx
    mov [rsp+24],rcx
    mov [rsp+32],r8
    mov [rsp+40],r9
    test al,al
    jz 1f
    movaps [rsp+48],xmm0
    movaps [rsp+64],xmm1
    movaps [rsp+80],xmm2
    movaps [rsp+96],xmm3
    movaps [rsp+112],xmm4
    movaps [rsp+128],xmm5
    movaps [rsp+144],xmm6
    movaps [rsp+160],xmm7
1:  mov dword ptr [rsp+176],\gp_bytes
    mov dword ptr [rsp+180],48
    lea rax,[rsp+\frame+8]
    mov [rsp+184],rax
    mov [rsp+192],rsp
.endm

fn g_strdup_printf
    save_args 8,200
    lea rsi,[rsp+176]
    call g_strdup_vprintf@PLT
    add rsp,200
    ret
endfn g_strdup_printf

fn g_strdup_vprintf
    xor edx,edx
    jmp .Lvformat
endfn g_strdup_vprintf

/* Format (fmt,va_list,optional 256-byte scratch), returning in rax a heap
   string or the scratch pointer, in edx the exact byte count (embedded NULs
   included). Take a fresh va_copy for each pass. */
.macro vpass
    movdqu xmm0,[r12]
    movdqa [rsp],xmm0
    mov rax,[r12+16]
    mov [rsp+16],rax
    mov rdx,rbx
    mov rcx,rsp
    call vsnprintf@PLT
.endm

.Lvformat:
    push rbx
    push r12
    push r13
    push r14
    sub rsp,24
    mov rbx,rdi
    mov r12,rsi
    mov r13,rdx
    xor r14d,r14d
    test rbx,rbx
    jz .Lfmt_error
    test rdx,rdx
    jz 1f
    mov r14d,256
1:  mov rdi,r13
    mov esi,r14d
    vpass
    test eax,eax
    js .Lfmt_error
    cmp eax,r14d
    jb .Lfmt_ok
    lea r14d,[rax+1]
    mov edi,r14d
    call g_malloc@PLT
    mov r13,rax
    mov rdi,rax
    mov esi,r14d
    vpass
    cmp eax,r14d
    jb .Lfmt_ok
    mov rdi,r13
    call free@PLT
.Lfmt_error:
    xor r13d,r13d
    xor eax,eax
.Lfmt_ok:
    mov edx,eax
    mov rax,r13
    add rsp,24
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

fn g_string_append_printf
    /* Buffer short escape sequences locally; use a larger temporary for
       image packets. Both allow %s arguments inside the destination. */
    save_args 16,472
    mov [rsp+200],rdi
    mov rdi,rsi
    lea rsi,[rsp+176]
    lea rdx,[rsp+216]
    call .Lvformat
    test rax,rax
    jz 1f
    mov [rsp+208],rax
    mov rsi,rax
    mov rdi,[rsp+200]
    call .Lappend
    mov rdi,[rsp+208]
    lea rcx,[rsp+216]
    cmp rdi,rcx
    je 1f
    call free@PLT
1:  add rsp,472
    ret
endfn g_string_append_printf
