/* RFC 1950 around ASuite's independent RFC 1951 encoder and decoder. */
.intel_syntax noprefix
.equ Z_STREAM_ERROR,-2
.equ Z_DATA_ERROR,-3
.equ Z_BUF_ERROR,-5
.text
.globl az_compressBound
.type az_compressBound,@function
az_compressBound:
    sub rsp,8
    call az_deflate_bound@PLT
    add rsp,8
    add rax,6                        /* two header bytes and the Adler trailer */
    jnc 1f
    mov rax,-1
1:  ret
.size az_compressBound,.-az_compressBound

.globl az_compress
.type az_compress,@function
az_compress:
    mov r8d,6
    jmp az_compress2
.size az_compress,.-az_compress

.globl az_compress2
.type az_compress2,@function
az_compress2:
    mov eax,Z_STREAM_ERROR
    test rsi,rsi
    jz .Lc_ret
    mov r10,[rsi]
    mov qword ptr [rsi],0
    cmp r8d,-1
    jne 1f
    mov r8d,6
1:  cmp r8d,9
    ja .Lc_ret
    test rdx,rdx
    jnz 1f
    test rcx,rcx
    jnz .Lc_ret
1:  cmp r10,6
    jbe .Lc_full
    test rdi,rdi
    jz .Lc_ret
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx,rdi
    mov r12,rsi
    mov r13,rdx
    mov r14,rcx
    /* CMF 0x78: deflate, 32 KiB window. FCHECK chosen so CMF:FLG %31 == 0. */
    mov eax,0x0178
    cmp r8d,1
    jbe .Lc_hdr
    mov eax,0x5e78
    cmp r8d,5
    jbe .Lc_hdr
    mov eax,0x9c78
    cmp r8d,6
    je .Lc_hdr
    mov eax,0xda78
.Lc_hdr:
    mov [rbx],ax
    mov rdi,r13
    mov rsi,r14
    lea rdx,[rbx+2]
    lea rcx,[r10-6]
    call az_deflate@PLT
    cmp rax,-1
    je .Lc_small
    mov r15,rax
    mov edi,1
    mov rsi,r13
    mov rdx,r14
    call az_adler32@PLT
    bswap eax
    mov [rbx+r15+2],eax
    add r15,6
    mov [r12],r15
    xor eax,eax
    jmp .Lc_done
.Lc_small:
    mov eax,Z_BUF_ERROR
.Lc_done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
.Lc_ret:
    ret
.Lc_full:
    mov eax,Z_BUF_ERROR
    ret
.size az_compress2,.-az_compress2

.globl az_uncompress
.type az_uncompress,@function
az_uncompress:
    push rcx
    mov rcx,rsp
    call az_uncompress2
    add rsp,8
    ret
.size az_uncompress,.-az_uncompress

.globl az_uncompress2
.type az_uncompress2,@function
az_uncompress2:
    mov eax,Z_STREAM_ERROR
    test rsi,rsi
    jz .Lu_ret
    test rcx,rcx
    jz .Lu_ret
    mov r8,[rsi]
    mov r9,[rcx]
    mov qword ptr [rsi],0
    mov qword ptr [rcx],0
    test rdi,rdi
    jnz 1f
    test r8,r8
    jnz .Lu_ret
1:  mov eax,Z_DATA_ERROR
    test rdx,rdx
    jz .Lu_ret
    cmp r9,2
    jb .Lu_ret
    mov qword ptr [rcx],2
    movzx r10d,byte ptr [rdx]
    cmp r10d,0x78
    ja .Lu_ret
    and r10d,15
    cmp r10d,8
    jne .Lu_ret
    test byte ptr [rdx+1],0x20        /* no preset dictionary */
    jnz .Lu_ret
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,16
    mov rbx,rdi                      /* destination */
    mov r12,rsi                      /* destination length */
    mov r13,rdx                      /* original source */
    mov r14,rcx                      /* source length */
    mov r15,r9                       /* available input */
    movzx eax,word ptr [r13]
    xchg ah,al
    xor edx,edx
    mov ecx,31
    div ecx
    test edx,edx
    jnz .Lu_bad
    mov qword ptr [rsp],0
    mov qword ptr [rsp+8],0
    lea rdi,[r13+2]
    lea rsi,[r15-2]
    mov rdx,rbx
    mov rcx,r8
    mov r8,rsp
    lea r9,[rsp+8]
    call az_inflate@PLT
    mov rcx,[rsp+8]
    add rcx,2
    cmp rcx,r15
    ja .Lu_bad
    mov [r14],rcx
    mov rdx,[rsp]
    mov [r12],rdx
    cmp eax,3
    je .Lu_small
    test eax,eax
    jnz .Lu_bad
    sub r15,rcx
    cmp r15,4
    jb .Lu_truncated
    mov r15d,[r13+rcx]
    bswap r15d
    add qword ptr [r14],4
    mov rsi,rbx
    mov edi,1
    call az_adler32@PLT
    cmp eax,r15d
    jne .Lu_bad
    xor eax,eax
    jmp .Lu_done
.Lu_small:
    mov eax,Z_BUF_ERROR
    jmp .Lu_done
.Lu_truncated:
    add [r14],r15
.Lu_bad:
    mov eax,Z_DATA_ERROR
.Lu_done:
    add rsp,16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
.Lu_ret:
    ret
.size az_uncompress2,.-az_uncompress2
.section .note.GNU-stack,"",@progbits
