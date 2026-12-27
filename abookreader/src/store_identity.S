#include "abi.inc"

/* All storage for this call lives on the stack: the scanner may be running
 * concurrently with the UI. Linux x86-64 stat: mode 24, size 48, mtime 88. */
.globl file_stamp
.type file_stamp,@function
file_stamp:
    sub rsp,152
    mov rsi,rsp
    call stat@PLT
    test eax,eax
    jne .Lno_stamp
    mov eax,[rsp+24]
    and eax,0xf000
    cmp eax,0x8000
    jne .Lno_stamp
    imul rax,qword ptr [rsp+88],1000000000
    add rax,[rsp+96]
    mov rdx,0x9e3779b97f4a7c15
    imul rdx,[rsp+48]
    xor rax,rdx
    btr rax,63
    test rax,rax
    jne .Lstamp_done
    inc rax
    jmp .Lstamp_done
.Lno_stamp:
    xor eax,eax
.Lstamp_done:
    add rsp,152
    ret
.size file_stamp,.-file_stamp

/* SHA-256 for local content matching. Like Leafline, frame chapter block
 * counts and UTF-8 byte lengths with little endian u64s; exclude filenames,
 * metadata and image-only chapters so moving a book doesn't change its ID.
 * For a comic with no text, the image data (not the alt labels) identifies
 * the book. Never accept an ambiguous empty digest for a missing resource. */
.globl store_digest
.hidden store_digest
.type store_digest,@function
store_digest:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,96
    mov r12,rdi                     /* Book */
    mov r13,[rdi+B_CHS]
    mov edi,2                       /* G_CHECKSUM_SHA256 */
    call g_checksum_new@PLT
    mov rbx,rax
    mov dword ptr [rsp+8],0         /* any text? */
    xor r14d,r14d
.Lchapter:
    cmp r14d,[r13+PA_LEN]
    jae .Ltext_done
    mov rax,[r13+PA_DATA]
    mov rax,[rax+r14*8]
    inc r14d
    mov r15,[rax+C_BLOCKS]
    mov edx,[r15+PA_LEN]
    test edx,edx
    jz .Lchapter
    /* A figure owns its own display block. A plate has no prose blocks. */
    mov rax,[rax+C_FIGS]
    test rax,rax
    jz .Lhas_text
    cmp edx,[rax+PA_LEN]
    je .Lchapter
.Lhas_text:
    mov dword ptr [rsp+8],1
    mov [rsp],rdx
    mov rdi,rbx
    mov rsi,rsp
    mov edx,8
    call g_checksum_update@PLT
    mov dword ptr [rsp+12],0
.Lblock:
    mov eax,[rsp+12]
    cmp eax,[r15+PA_LEN]
    jae .Lchapter
    inc dword ptr [rsp+12]
    mov rdx,[r15+PA_DATA]
    mov rdi,[rdx+rax*8]
    mov [rsp+16],rdi
    call strlen@PLT
    mov [rsp],rax
    mov rdi,rbx
    mov rsi,rsp
    mov edx,8
    call g_checksum_update@PLT
    mov rdi,rbx
    mov rsi,[rsp+16]
    mov rdx,[rsp]
    call g_checksum_update@PLT
    jmp .Lblock
.Ltext_done:
    cmp dword ptr [rsp+8],0
    jne .Lfinish
    xor r14d,r14d
.Lplate:
    cmp r14d,[r13+PA_LEN]
    jae .Limages_done
    mov rax,[r13+PA_DATA]
    mov rax,[rax+r14*8]
    inc r14d
    mov r15,[rax+C_FIGS]
    test r15,r15
    jz .Lplate
    mov dword ptr [rsp+12],0
.Lfigure:
    mov eax,[rsp+12]
    cmp eax,[r15+PA_LEN]
    jae .Lplate
    inc dword ptr [rsp+12]
    mov rdx,[r15+PA_DATA]
    mov rax,[rdx+rax*8]
    mov rdi,[rax+F_BYTES]
    test rdi,rdi
    je .Lzip_figure
    mov rsi,rsp
    call g_bytes_get_data@PLT
    cmp qword ptr [rsp],0
    je .Lraw_fallback
    mov [rsp+16],rax
    mov rdi,rbx
    mov rsi,rsp
    mov edx,8
    call g_checksum_update@PLT
    mov rdi,rbx
    mov rsi,[rsp+16]
    mov rdx,[rsp]
    call g_checksum_update@PLT
    jmp .Limage_seen
.Lzip_figure:
    mov rsi,[rax+F_PATH]
    mov rdi,[r12+B_ZIP]
    test rdi,rdi
    jz .Lraw_fallback
    test rsi,rsi
    jz .Lraw_fallback
    mov [rsp+16],rsi
    xor edx,edx
    lea rcx,[rsp+32]                /* zip_stat_t, 64 bytes */
    call zip_stat@PLT
    test eax,eax
    jne .Lraw_fallback
    mov eax,[rsp+32]
    and eax,0x24                    /* ZIP_STAT_CRC | ZIP_STAT_SIZE */
    cmp eax,0x24
    jne .Lraw_fallback
    mov rdi,rbx
    mov rsi,[rsp+16]
    mov rdx,-1
    call g_checksum_update@PLT
    mov rdi,rbx
    lea rsi,[rsp+32+48]
    mov edx,4
    call g_checksum_update@PLT
    mov rdi,rbx
    lea rsi,[rsp+32+24]
    mov edx,8
    call g_checksum_update@PLT
.Limage_seen:
    mov dword ptr [rsp+8],1
    jmp .Lfigure
.Limages_done:
    cmp dword ptr [rsp+8],0
    jne .Lfinish
.Lraw_fallback:
    /* If libzip doesn't have enough information, hash the complete regular
     * file instead, streaming and bounded to the package reader's limit. */
    mov rdi,rbx
    call g_checksum_reset@PLT
    mov rdi,[r12+B_PATH]
    mov esi,0xa0800                 /* RDONLY | NONBLOCK | NOFOLLOW | CLOEXEC */
    xor eax,eax
    call open@PLT
    test eax,eax
    js .Ldigest_fail
    mov r13d,eax
    sub rsp,16384
    mov edi,r13d
    mov rsi,rsp
    call fstat@PLT
    test eax,eax
    jnz .Lread_fail
    mov eax,[rsp+24]
    and eax,0xf000
    cmp eax,0x8000
    jne .Lread_fail
    mov r15,[rsp+48]
    cmp r15,134217728
    ja .Lread_fail
    test r15,r15
    jz .Lread_fail
    xor r14d,r14d
.Lread_chunk:
    mov edi,r13d
    mov rsi,rsp
    mov edx,16384
    call read@PLT
    test rax,rax
    js .Lread_fail
    jz .Lread_end
    add r14,rax
    cmp r14,r15
    ja .Lread_fail
    mov rdi,rbx
    mov rsi,rsp
    mov rdx,rax
    call g_checksum_update@PLT
    jmp .Lread_chunk
.Lread_end:
    cmp r14,r15
    jne .Lread_fail
    mov edi,r13d
    call close@PLT
    add rsp,16384
.Lfinish:
    mov rdi,rbx
    call g_checksum_get_string@PLT
    mov rdi,rax
    call g_strdup@PLT
    mov r12,rax
    jmp .Ldigest_done
.Lread_fail:
    mov edi,r13d
    call close@PLT
    add rsp,16384
.Ldigest_fail:
    xor r12d,r12d
.Ldigest_done:
    mov rdi,rbx
    call g_checksum_free@PLT
    mov rax,r12
    add rsp,96
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size store_digest,.-store_digest
