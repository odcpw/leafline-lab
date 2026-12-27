#include "abi.inc"

/* General-purpose library boundary for the same calls as the ASuite link.
 * librsvg owns its image caches. Its last argument is a GError **, not the
 * reader's optional pair-of-sizes memo. The handle itself is reused. */
.globl reader_svg_render
.hidden reader_svg_render
.type reader_svg_render,@function
reader_svg_render:
    xor ecx,ecx
    jmp rsvg_handle_render_document@PLT
.size reader_svg_render,.-reader_svg_render

/* A libzip handle has mutable cursor and error state. During foreground
 * prefetch the cover reader can also request an archive member. Serialize
 * libzip operations, but let the two parsers work independently. The
 * directory is read-only, and both threads join before zip_discard. */
.bss
.balign 8
.Larchive_lock: .zero 8          /* statically initialized GMutex */
.text

.globl __wrap_zip_stat
.hidden __wrap_zip_stat
.type __wrap_zip_stat,@function
__wrap_zip_stat:
    push rbx
    push rdi
    push rsi
    push rdx
    push rcx
    lea rdi,[rip+.Larchive_lock]
    call g_mutex_lock@PLT
    pop rcx
    pop rdx
    pop rsi
    pop rdi
    call __real_zip_stat@PLT
    mov ebx,eax
    lea rdi,[rip+.Larchive_lock]
    call g_mutex_unlock@PLT
    mov eax,ebx
    pop rbx
    ret
.size __wrap_zip_stat,.-__wrap_zip_stat

/* (archive, index, flags, checked size) -> owned NUL-terminated member.
 * The caller limits the member to 8 MiB. Read the extra byte to expose
 * truncation, overlong data and CRC failure before publishing anything. */
.globl reader_zip_take
.hidden reader_zip_take
.type reader_zip_take,@function
reader_zip_take:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx,rdi
    mov r14,rsi
    mov r15d,edx
    mov r12,rcx
    xor r13d,r13d
    lea rdi,[rip+.Larchive_lock]
    call g_mutex_lock@PLT
    mov rdi,rbx
    mov rsi,r14
    mov edx,r15d
    call zip_fopen_index@PLT
    test rax,rax
    jz .Lunlock
    mov rbx,rax
    lea rdi,[r12+1]
    call g_malloc@PLT
    mov r13,rax
    xor r14d,r14d
.Lmore:
    mov rdi,rbx
    lea rsi,[r13+r14]
    lea rdx,[r12+1]
    sub rdx,r14
    call zip_fread@PLT
    test rax,rax
    js .Lbad
    jz .Lfinish
    add r14,rax
    cmp r14,r12
    jbe .Lmore
.Lbad:
    mov r14,-1
.Lfinish:
    mov rdi,rbx
    call zip_fclose@PLT
    test eax,eax
    jnz .Ldiscard
    cmp r14,r12
    jne .Ldiscard
    mov byte ptr [r13+r12],0
    jmp .Lunlock
.Ldiscard:
    mov rdi,r13
    call g_free@PLT
    xor r13d,r13d
.Lunlock:
    lea rdi,[rip+.Larchive_lock]
    call g_mutex_unlock@PLT
    mov rax,r13
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size reader_zip_take,.-reader_zip_take
