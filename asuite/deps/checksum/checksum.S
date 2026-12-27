/* GChecksum subset for reader identities and content-addressed cache keys.
 * SHA-256 as specified in FIPS 180-4, sections 4.1.2, 4.2.2, 5 and 6.2.
 * All data belonging to one digest is in its context or on the stack. */
.intel_syntax noprefix

.equ .LSHA256, 2
/* Private context: H[8] at offset zero, then byte count, partial block,
 * and closed flag. After finalization the block holds the 64 hex digits
 * followed by a NUL, valid until reset or free. */
.equ .Lcount,  32
.equ .Lblock,  40
.equ .Lclosed, .Lblock + 65
.equ .Lni,     .Lclosed + 1
.equ .Lsize,   112

.section .rodata
.balign 16
.Linitial:
    .long 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a
    .long 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
.LK:
    .long 0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5
    .long 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5
    .long 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3
    .long 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174
    .long 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc
    .long 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da
    .long 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7
    .long 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967
    .long 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13
    .long 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85
    .long 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3
    .long 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070
    .long 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5
    .long 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3
    .long 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208
    .long 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
.Lhex:
    .ascii "0123456789abcdef"
#ifndef AED_CHECKSUM_BASELINE
.Lswap:
    .byte 3,2,1,0, 7,6,5,4, 11,10,9,8, 15,14,13,12
#endif

.text
.globl g_checksum_new
.type g_checksum_new,@function
g_checksum_new:
    cmp edi, .LSHA256
    jne .Lunsupported
    sub rsp, 8
    mov edi, .Lsize
    call g_malloc@PLT
    add rsp, 8
    mov rdi, rax
    jmp .Lreset
.Lunsupported:
    xor eax, eax
    ret
.size g_checksum_new,.-g_checksum_new

.globl g_checksum_reset
.type g_checksum_reset,@function
g_checksum_reset:
.Lreset:
    mov rax, rdi                       /* also the result for new */
    test rdi, rdi
    jz .Lreset_done
    movdqa xmm0, [rip+.Linitial]
    movdqa xmm1, [rip+.Linitial+16]
    movdqu [rdi], xmm0
    movdqu [rdi+16], xmm1
    mov qword ptr [rdi+.Lcount], 0
    mov byte ptr [rdi+.Lclosed], 0
#ifndef AED_CHECKSUM_BASELINE
    /* One probe per digest, not per update. Only legacy XMM state is
     * needed; Linux x86-64 already enables and saves it for SSE2. */
    push rbx
    mov byte ptr [rdi+.Lni], 0
    xor eax, eax
    cpuid
    cmp eax, 7
    jb .Lprobed
    mov eax, 1
    cpuid
    test ecx, 1<<9                     /* SSSE3: pshufb and palignr */
    jz .Lprobed
    mov eax, 7
    xor ecx, ecx
    cpuid
    bt ebx, 29                         /* SHA extensions */
    setc byte ptr [rdi+.Lni]
.Lprobed:
    pop rbx
    mov rax, rdi
#endif
.Lreset_done:
    ret
.size g_checksum_reset,.-g_checksum_reset

.globl g_checksum_free
.type g_checksum_free,@function
g_checksum_free:
    jmp g_free@PLT
.size g_checksum_free,.-g_checksum_free

/* (checksum, data, signed length). The low six bits of the old byte
 * count give the number of occupied bytes in the partial block. */
.globl g_checksum_update
.type g_checksum_update,@function
g_checksum_update:
.Lupdate:
    test rdi, rdi
    jz .Lupdate_ret
    test rsi, rsi
    jz .Lupdate_ret
    cmp byte ptr [rdi+.Lclosed], 0
    jne .Lupdate_ret
    test rdx, rdx
    jz .Lupdate_ret
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    cmp rdx, -1
    jl .Lupdate_done
    jne .Lhave_size
    mov rdi, rsi
    call strlen@PLT
    mov r13, rax
.Lhave_size:
    mov eax, [rbx+.Lcount]
    add [rbx+.Lcount], r13
    and eax, 63
    jz .Lwhole_blocks
    lea rdi, [rbx+rax+.Lblock]
    mov ecx, 64
    sub ecx, eax
    cmp r13, rcx
    jb .Lcopy_tail
    sub r13, rcx
    mov rsi, r12
    rep movsb
    mov r12, rsi
    mov rdi, rbx
    lea rsi, [rbx+.Lblock]
    mov edx, 64
    call .Lcompress
.Lwhole_blocks:
    /* Consume complete blocks directly, including unaligned inputs. */
    mov rdx, r13
    and rdx, -64
    jz .Ltail
    mov rdi, rbx
    mov rsi, r12
    add r12, rdx
    and r13d, 63
    call .Lcompress
.Ltail:
    lea rdi, [rbx+.Lblock]
.Lcopy_tail:
    mov rsi, r12
    mov rcx, r13
    rep movsb
.Lupdate_done:
    pop r13
    pop r12
    pop rbx
.Lupdate_ret:
    ret
.size g_checksum_update,.-g_checksum_update

.globl g_checksum_get_string
.type g_checksum_get_string,@function
g_checksum_get_string:
.Lget_string:
    xor eax, eax
    test rdi, rdi
    jz .Lstring_done
    lea rax, [rdi+.Lblock]
    cmp byte ptr [rdi+.Lclosed], 0
    jne .Lstring_done
    push rbx
    mov rbx, rdi
    /* Append a one bit, zeros, then the original bit count in big endian.
     * With 56 or more buffered bytes the length needs a second block. */
    mov edx, [rbx+.Lcount]
    and edx, 63
    lea rdi, [rax+rdx]
    mov byte ptr [rdi], 0x80
    inc rdi
    mov ecx, 63
    sub ecx, edx
    xor eax, eax
    rep stosb
    cmp edx, 56
    jb .Lput_length
    mov rdi, rbx
    lea rsi, [rbx+.Lblock]
    mov edx, 64
    call .Lcompress
    lea rdi, [rbx+.Lblock]
    xor eax, eax
    mov ecx, 7
    rep stosq
.Lput_length:
    mov rax, [rbx+.Lcount]
    shl rax, 3
    bswap rax
    mov [rbx+.Lblock+56], rax
    mov rdi, rbx
    lea rsi, [rbx+.Lblock]
    mov edx, 64
    call .Lcompress

    /* H is stored as native words; emit each most significant byte first. */
    lea rdi, [rbx+.Lblock]
    lea rsi, [rip+.Lhex]
    xor ecx, ecx
.Lencode:
    mov eax, ecx
    xor eax, 3
    movzx eax, byte ptr [rbx+rax]
    mov edx, eax
    shr eax, 4
    and edx, 15
    mov al, [rsi+rax]
    mov dl, [rsi+rdx]
    mov [rdi+rcx*2], al
    mov [rdi+rcx*2+1], dl
    inc ecx
    cmp ecx, 32
    jb .Lencode
    mov byte ptr [rdi+64], 0
    mov byte ptr [rbx+.Lclosed], 1
    mov rax, rdi
    pop rbx
.Lstring_done:
    ret
.size g_checksum_get_string,.-g_checksum_get_string

/* A stack-local context, followed by a gsize slot for g_bytes_get_data.
 * The caller receives its own copy and keeps ownership of the GBytes. */
.globl g_compute_checksum_for_bytes
.type g_compute_checksum_for_bytes,@function
g_compute_checksum_for_bytes:
    xor eax, eax
    cmp edi, .LSHA256
    jne .Lbytes_ret
    test rsi, rsi
    jz .Lbytes_ret
    sub rsp, .Lsize+8
    mov [rsp+.Lsize], rsi
    mov rdi, rsp
    call .Lreset
    mov rdi, [rsp+.Lsize]
    lea rsi, [rsp+.Lsize]
    call g_bytes_get_data@PLT
    mov rdx, [rsp+.Lsize]
    test rdx, rdx
    js .Lbad_bytes
    jz .Lbytes_end
    test rax, rax
    jz .Lbad_bytes
    mov rsi, rax
    mov rdi, rsp
    call .Lupdate
.Lbytes_end:
    mov rdi, rsp
    call .Lget_string
    mov rdi, rax
    call g_strdup@PLT
    jmp .Lbytes_done
.Lbad_bytes:
    xor eax, eax
.Lbytes_done:
    add rsp, .Lsize+8
.Lbytes_ret:
    ret
.size g_compute_checksum_for_bytes,.-g_compute_checksum_for_bytes

/* One SHA-256 round. The next invocation rotates the argument names,
 * so only h (next a) and d (next e) need to change in place. */
.macro SHA_ROUND off, a,b,c,d,e,f,g,h
    /* T1 = h + Sigma1(e) + Ch(e,f,g) + K[t] + W[t] */
    mov eax, \e
    mov edx, \e
    mov ebx, \e
    add \h, [rsp+rcx+\off]
    ror eax, 6
    ror edx, 11
    ror ebx, 25
    add \h, [rbp+rcx+\off]
    xor eax, edx
    mov edx, \f
    xor eax, ebx
    xor edx, \g
    and edx, \e
    xor edx, \g
    add \h, eax
    add \h, edx
    add \d, \h
    /* T2 = Sigma0(a) + Maj(a,b,c) */
    mov eax, \a
    mov edx, \a
    mov ebx, \a
    ror eax, 2
    ror edx, 13
    ror ebx, 22
    xor eax, edx
    mov edx, \a
    xor eax, ebx
    mov ebx, \a
    and edx, \b
    xor ebx, \b
    and ebx, \c
    xor edx, ebx
    add \h, eax
    add \h, edx
.endm

/* (context, input, positive multiple of 64 bytes). Does not change the
 * byte count. The scalar path keeps its 64-word schedule on the stack. */
.type .Lcompress,@function
.Lcompress:
#ifndef AED_CHECKSUM_BASELINE
    cmp byte ptr [rdi+.Lni], 0
    jne .Lsha_blocks
#endif
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 264
    add rdx, rsi
    mov [rsp+256], rdx
    lea rbp, [rip+.LK]
.Lnext_block:
    xor ecx, ecx
.Lload_word:
    mov eax, [rsi+rcx]
    bswap eax
    mov [rsp+rcx], eax
    add ecx, 4
    cmp ecx, 64
    jb .Lload_word
.Lexpand:
    /* W[t-16] + sigma0(W[t-15]) + W[t-7] + sigma1(W[t-2]) */
    mov edx, [rsp+rcx-60]
    mov eax, edx
    ror edx, 7
    shr eax, 3
    xor eax, edx
    ror edx, 11
    xor eax, edx
    add eax, [rsp+rcx-64]
    mov edx, [rsp+rcx-8]
    mov ebx, edx
    ror edx, 17
    shr ebx, 10
    xor ebx, edx
    ror edx, 2
    xor ebx, edx
    add eax, [rsp+rcx-28]
    add eax, ebx
    mov [rsp+rcx], eax
    add ecx, 4
    cmp ecx, 256
    jb .Lexpand

    mov r8d,  [rdi]
    mov r9d,  [rdi+4]
    mov r10d, [rdi+8]
    mov r11d, [rdi+12]
    mov r12d, [rdi+16]
    mov r13d, [rdi+20]
    mov r14d, [rdi+24]
    mov r15d, [rdi+28]
    xor ecx, ecx
.Lrounds:
    SHA_ROUND  0, r8d, r9d, r10d,r11d,r12d,r13d,r14d,r15d
    SHA_ROUND  4, r15d,r8d, r9d, r10d,r11d,r12d,r13d,r14d
    SHA_ROUND  8, r14d,r15d,r8d, r9d, r10d,r11d,r12d,r13d
    SHA_ROUND 12, r13d,r14d,r15d,r8d, r9d, r10d,r11d,r12d
    SHA_ROUND 16, r12d,r13d,r14d,r15d,r8d, r9d, r10d,r11d
    SHA_ROUND 20, r11d,r12d,r13d,r14d,r15d,r8d, r9d, r10d
    SHA_ROUND 24, r10d,r11d,r12d,r13d,r14d,r15d,r8d, r9d
    SHA_ROUND 28, r9d, r10d,r11d,r12d,r13d,r14d,r15d,r8d
    add ecx, 32
    cmp ecx, 256
    jb .Lrounds
    add [rdi],    r8d
    add [rdi+4],  r9d
    add [rdi+8],  r10d
    add [rdi+12], r11d
    add [rdi+16], r12d
    add [rdi+20], r13d
    add [rdi+24], r14d
    add [rdi+28], r15d
    add rsi, 64
    cmp rsi, [rsp+256]
    jb .Lnext_block
    add rsp, 264
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.size .Lcompress,.-.Lcompress
.purgem SHA_ROUND

#ifndef AED_CHECKSUM_BASELINE
/* Four rounds on W[4*i..4*i+3]. Keep four groups of W in a ring.
 * For group i+1, 'next' already holds W[t-16] + sigma0(W[t-15]).
 * Stitch W[t-7] from prev and cur; MSG2 adds sigma1(W[t-2]).
 * MSG1 starts a future group only after prev's last use in PALIGNR. */
.macro SHA_QUAD i, cur, next, prev
    movdqa xmm0, \cur
    paddd xmm0, [rip+.LK+16*(\i)]
    sha256rnds2 xmm2, xmm1, xmm0
    .if (\i) >= 3 && (\i) < 15
        movdqa xmm7, \cur
        palignr xmm7, \prev, 4
        paddd \next, xmm7
        sha256msg2 \next, \cur
    .endif
    pshufd xmm0, xmm0, 0x0e
    sha256rnds2 xmm1, xmm2, xmm0
    .if (\i) >= 1 && (\i) <= 12
        sha256msg1 \prev, \cur
    .endif
.endm

.type .Lsha_blocks,@function
.Lsha_blocks:
    /* State lanes low to high: xmm1=FEBA, xmm2=HGDC. Retain that
     * layout across all complete blocks of this update. */
    movdqu xmm3, [rdi]
    movdqu xmm1, [rdi+16]
    pshufd xmm3, xmm3, 0xb1
    pshufd xmm1, xmm1, 0xb1
    movdqa xmm2, xmm1
    punpcklqdq xmm1, xmm3
    punpckhqdq xmm2, xmm3
    movdqa xmm10, [rip+.Lswap]
    .p2align 4
.Lsha_loop:
    movdqu xmm3, [rsi]
    movdqu xmm4, [rsi+16]
    movdqu xmm5, [rsi+32]
    movdqu xmm6, [rsi+48]
    pshufb xmm3, xmm10
    pshufb xmm4, xmm10
    pshufb xmm5, xmm10
    pshufb xmm6, xmm10
    movdqa xmm8, xmm1
    movdqa xmm9, xmm2
    .irp k, 0,4,8,12
        SHA_QUAD \k+0, xmm3, xmm4, xmm6
        SHA_QUAD \k+1, xmm4, xmm5, xmm3
        SHA_QUAD \k+2, xmm5, xmm6, xmm4
        SHA_QUAD \k+3, xmm6, xmm3, xmm5
    .endr
    paddd xmm1, xmm8
    paddd xmm2, xmm9
    add rsi, 64
    sub rdx, 64
    jnz .Lsha_loop
    movdqa xmm3, xmm1
    punpckhqdq xmm1, xmm2
    punpcklqdq xmm3, xmm2
    pshufd xmm1, xmm1, 0xb1
    pshufd xmm3, xmm3, 0xb1
    movdqu [rdi], xmm1
    movdqu [rdi+16], xmm3
    ret
.size .Lsha_blocks,.-.Lsha_blocks
.purgem SHA_QUAD
#endif

.section .note.GNU-stack,"",@progbits
