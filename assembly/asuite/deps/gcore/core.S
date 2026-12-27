/* Allocation, ASCII and byte string operations for the reader. */
#include "defs.inc"

.Lnull:
    xor eax,eax
    ret
.Lfatal:
    fatal

fn g_free
    jmp free@PLT
endfn g_free

fn g_try_malloc
    test rdi,rdi
    jz .Lnull
    jmp malloc@PLT
endfn g_try_malloc

fn g_malloc_n
    mov rax,rdi
    mul rsi
    jc .Lfatal
    mov rdi,rax
    jmp .Lmalloc
endfn g_malloc_n

fn g_malloc
.Lmalloc:
    test rdi,rdi
    jz .Lnull
    sub rsp,8
    call malloc@PLT
.Lchecked:
    test rax,rax
    jz .Lfatal
    add rsp,8
    ret
endfn g_malloc

fn g_malloc0_n
    mov rax,rdi
    mul rsi
    jc .Lfatal
    mov rdi,rax
    jmp .Lmalloc0
endfn g_malloc0_n

fn g_malloc0
.Lmalloc0:
    test rdi,rdi
    jz .Lnull
    mov esi,1
    sub rsp,8
    call calloc@PLT
    jmp .Lchecked
endfn g_malloc0

fn g_realloc
    sub rsp,8
    test rsi,rsi
    jz 1f
    call realloc@PLT
    jmp .Lchecked
1:  call free@PLT
    add rsp,8
    jmp .Lnull
endfn g_realloc

/* Fold just ASCII letters; compare bytes as unsigned integers. */
fn g_ascii_strcasecmp
    mov rdx,-1
    jmp .Lcmp
endfn g_ascii_strcasecmp

fn g_ascii_strncasecmp
.Lcmp:
    test rdi,rdi
    jz .Lnull
    test rsi,rsi
    jz .Lnull
    test rdx,rdx
    jz .Lnull
.Lcompare:
    movzx eax,byte ptr [rdi]
    movzx ecx,byte ptr [rsi]
    /* At a terminator, GLib returns the raw (unfolded) difference. */
    test eax,eax
    jz .Lcmp_end
    test ecx,ecx
    jz .Lcmp_out
    lea r8d,[rax-'A']
    cmp r8d,25
    ja 1f
    or eax,32
1:  lea r8d,[rcx-'A']
    cmp r8d,25
    ja 2f
    or ecx,32
2:  sub eax,ecx
    jne .Lcmp_out
    inc rdi
    inc rsi
    dec rdx
    jne .Lcompare
    ret
.Lcmp_end:
    sub eax,ecx
.Lcmp_out:
    ret
endfn g_ascii_strncasecmp

fn g_str_hash
    mov eax,5381
1:  movsx ecx,byte ptr [rdi]        /* GLib uses signed bytes here */
    test ecx,ecx
    jz 2f
    imul eax,eax,33
    add eax,ecx
    inc rdi
    jmp 1b
2:  ret
endfn g_str_hash

fn g_str_equal
    sub rsp,8
    call strcmp@PLT
    add rsp,8
    test eax,eax
    sete al
    movzx eax,al
    ret
endfn g_str_equal

fn g_strcmp0
    cmp rdi,rsi
    je .Lnull
    mov eax,-1
    test rdi,rdi
    jz 1f
    mov eax,1
    test rsi,rsi
    jnz strcmp@PLT
1:  ret
endfn g_strcmp0

fn g_str_has_prefix
    test rdi,rdi
    jz .Lnull
    test rsi,rsi
    jz .Lnull
1:  movzx edx,byte ptr [rsi]
    test edx,edx
    jz 2f
    cmp [rdi],dl
    jne .Lnull
    inc rdi
    inc rsi
    jmp 1b
2:  mov eax,1
    ret
endfn g_str_has_prefix

fn g_str_has_suffix
    test rdi,rdi
    jz .Lnull
    test rsi,rsi
    jz .Lnull
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12,rsi
    call strlen@PLT
    mov r13,rax
    mov rdi,r12
    call strlen@PLT
    sub r13,rax
    jb 1f
    lea rdi,[rbx+r13]
    mov rsi,r12
    mov rdx,rax
    call memcmp@PLT
    test eax,eax
1:  sete al
    movzx eax,al
    pop r13
    pop r12
    pop rbx
    ret
endfn g_str_has_suffix

fn g_strdup
    test rdi,rdi
    jz .Lnull
    push rbx
    mov rbx,rdi
    call strlen@PLT
    lea rdi,[rax+1]
    call .Lmalloc
    mov rdi,rax
    mov rsi,rbx
    pop rbx
    jmp strcpy@PLT
endfn g_strdup

fn g_strndup
    test rdi,rdi
    jz .Lnull
    push rbx
    push r12
    sub rsp,8
    mov rbx,rdi
    mov r12,rsi
    lea rdi,[rsi+1]
    test rdi,rdi
    jz .Lfatal
    call .Lmalloc
    mov rdi,rax
    mov rsi,rbx
    mov rdx,r12
    mov byte ptr [rax+r12],0
    add rsp,8
    pop r12
    pop rbx
    jmp strncpy@PLT
endfn g_strndup

fn g_strlcpy
    test rdi,rdi
    jz .Lnull
    test rsi,rsi
    jz .Lnull
    xor eax,eax
    test rdx,rdx
    jz .Llcpy_tail
    dec rdx
.Llcpy_next:
    cmp rax,rdx
    jae .Llcpy_cut
    movzx ecx,byte ptr [rsi+rax]
    mov [rdi+rax],cl
    test ecx,ecx
    jz .Llcpy_out
    inc rax
    jmp .Llcpy_next
.Llcpy_cut:
    mov byte ptr [rdi+rax],0
.Llcpy_tail:
    cmp byte ptr [rsi+rax],0
    je .Llcpy_out
    inc rax
    jmp .Llcpy_tail
.Llcpy_out:
    ret
endfn g_strlcpy

/* g_ascii_isspace: HT LF FF CR SP (not VT). */
fn g_strchug
    mov rax,rdi
    test rdi,rdi
    jz .Lchug_out
    mov r8,0x100003600
    mov rsi,rdi
1:  movzx ecx,byte ptr [rsi]
    cmp ecx,32
    ja 2f
    bt r8,rcx
    jnc 2f
    inc rsi
    jmp 1b
2:  cmp rsi,rdi
    je .Lchug_out
3:  movzx ecx,byte ptr [rsi]
    mov [rdi],cl
    inc rsi
    inc rdi
    test ecx,ecx
    jnz 3b
.Lchug_out:
    ret
endfn g_strchug

fn g_strchomp
    test rdi,rdi
    jz .Lnull
    push rdi
    call strlen@PLT
    mov rdx,rax
    pop rax
    mov r8,0x100003600
1:  test rdx,rdx
    jz 2f
    dec rdx
    movzx ecx,byte ptr [rax+rdx]
    cmp ecx,32
    ja 2f
    bt r8,rcx
    jnc 2f
    mov byte ptr [rax+rdx],0
    jmp 1b
2:  ret
endfn g_strchomp

.section .rodata
.Ldefault_delimiters: .asciz "_-|> <."
.text

/* Use a 256-bit membership map for delimiters. */
.macro bitmap ptr
    pxor xmm0,xmm0
    movdqa [rsp],xmm0
    movdqa [rsp+16],xmm0
1:  movzx ecx,byte ptr [\ptr]
    test ecx,ecx
    je 2f
    bts [rsp],rcx
    inc \ptr
    jmp 1b
2:
.endm

fn g_strdelimit
    test rdi,rdi
    jz .Lnull
    lea rax,[rip+.Ldefault_delimiters]
    test rsi,rsi
    cmovz rsi,rax
    sub rsp,40
    bitmap rsi
    mov rax,rdi
3:  movzx ecx,byte ptr [rdi]
    test ecx,ecx
    jz 5f
    bt [rsp],rcx
    jnc 4f
    mov [rdi],dl
4:  inc rdi
    jmp 3b
5:  add rsp,40
    ret
endfn g_strdelimit

fn g_strrstr
    test rdi,rdi
    jz .Lnull
    test rsi,rsi
    jz .Lnull
    mov rax,rdi
    cmp byte ptr [rsi],0
    je 3f
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12,rsi
    call strlen@PLT
    mov r13,rax
    mov rdi,r12
    call strlen@PLT
    sub r13,rax
    jb 1f
    mov r8,rax
    mov dl,[r12]
.Lrstr_next:
    cmp [rbx+r13],dl
    jne .Lrstr_prev
    lea rdi,[rbx+r13]
    mov rsi,r12
    mov rcx,r8
    repe cmpsb
    lea rax,[rbx+r13]
    je 2f
.Lrstr_prev:
    sub r13,1
    jnc .Lrstr_next
1:  xor eax,eax
2:  pop r13
    pop r12
    pop rbx
3:  ret
endfn g_strrstr

/* Two passes over a NULL-terminated vararg list, including stack arguments.
   rbx steps across our 6 saved arguments, then skips to the overflow area. */
.macro next_arg
    lea rax,[rsp+48]
    cmp rbx,rax
    lea rax,[rsp+96]
    cmove rbx,rax
    mov rsi,[rbx]
    add rbx,8
    test rsi,rsi
.endm

fn g_strconcat
    test rdi,rdi
    jz .Lnull
    push rbx
    push r12
    push r13
    sub rsp,64
    mov [rsp],rdi
    mov [rsp+8],rsi
    mov [rsp+16],rdx
    mov [rsp+24],rcx
    mov [rsp+32],r8
    mov [rsp+40],r9
    mov rbx,rsp
    mov r12d,1
.Lcat_measure:
    next_arg
    jz .Lcat_alloc
    mov rdi,rsi
    call strlen@PLT
    add r12,rax
    jc .Lfatal
    jmp .Lcat_measure
.Lcat_alloc:
    mov rdi,r12
    call .Lmalloc
    mov r13,rax
    mov rbx,rsp
.Lcat_copy:
    mov rdi,rax
    next_arg
    jz .Lcat_out
    call stpcpy@PLT
    jmp .Lcat_copy
.Lcat_out:
    mov rax,r13
    add rsp,64
    pop r13
    pop r12
    pop rbx
    ret
endfn g_strconcat

fn g_strsplit_set
    test rdi,rdi
    jz .Lnull
    test rsi,rsi
    jz .Lnull
    cmp byte ptr [rdi],0
    jne .Lsplit
    mov edi,8
    jmp .Lmalloc0
.Lsplit:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,32
    bitmap rsi
    mov rbx,rdi
    mov r12d,1                      /* count the final field now */
    test edx,edx
    mov eax,0x7fffffff
    cmovle edx,eax
.Lsplit_count:
    cmp r12d,edx
    jae .Lsplit_alloc
    movzx ecx,byte ptr [rdi]
    test ecx,ecx
    jz .Lsplit_alloc
    inc rdi
    bt [rsp],rcx
    adc r12d,0
    jmp .Lsplit_count
.Lsplit_alloc:
    lea rdi,[r12*8+8]
    call .Lmalloc
    mov r13,rax
    mov r14,rax
    mov r15,rbx
.Lsplit_next:
    dec r12d
    jz .Lsplit_last
.Lsplit_scan:
    movzx ecx,byte ptr [r15]
    inc r15
    bt [rsp],rcx
    jnc .Lsplit_scan
    mov rdi,rbx
    lea rsi,[r15-1]
    sub rsi,rbx
    call g_strndup@PLT
    mov [r14],rax
    add r14,8
    mov rbx,r15
    jmp .Lsplit_next
.Lsplit_last:
    mov rdi,rbx
    call g_strdup@PLT
    mov [r14],rax
    mov qword ptr [r14+8],0
    mov rax,r13
    add rsp,32
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
endfn g_strsplit_set

fn g_strfreev
    test rdi,rdi
    jz 3f
    push rbx
    push r12
    sub rsp,8
    mov rbx,rdi
    mov r12,rdi
1:  mov rdi,[rbx]
    test rdi,rdi
    jz 2f
    add rbx,8
    call free@PLT
    jmp 1b
2:  mov rdi,r12
    add rsp,8
    pop r12
    pop rbx
    jmp free@PLT
3:  ret
endfn g_strfreev
