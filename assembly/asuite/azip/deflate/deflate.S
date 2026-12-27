/* Raw DEFLATE.  SysV AMD64, x86-64 baseline. */
.intel_syntax noprefix

/* One private workspace.  Literal/length and distance alphabets share
   the arrays, with distance zero at slot 288. */
.equ FREQ,      0                     /* 320 dwords */
.equ CODES,     1280                  /* 320 dwords */
.equ LENS,      2560                  /* 320 bytes */
.equ CLFREQ,    2880                  /* 19 dwords */
.equ CLCODES,   2960                  /* 19 dwords */
.equ CLLENS,    3040                  /* 19 bytes */
.equ HEAP,      3072                  /* 287 dwords */
.equ PARENT,    4224                  /* 572 words */
.equ DEPTH,     5376                  /* 572 bytes */
.equ NEXTCODE,  5952                  /* 16 dwords */
.equ RLE,       6016                  /* up to 316 words */
.equ HASH,      6656
.equ MASK,      6664
.equ ORIGIN,    6672
.equ STAGE,     6680
.equ LEVEL,     6688
.equ PENDING,   6692
.equ NBIT,      6696
.equ FINAL,     6700
.equ RUN,       6704
.equ NTOK,      6712
.equ TOK,       6784

.text
.p2align 4
.globl az_deflate_bound
.type az_deflate_bound,@function
az_deflate_bound:
    /* One 5-byte stored block header per 65535 bytes, at least one. */
    mov eax, 5
    test rdi, rdi
    jz .Lbound_ret
    lea rax, [rdi-1]
    xor edx, edx
    mov ecx, 65535
    div rcx
    lea rax, [rax+rax*4+5]
    add rax, rdi
    sbb rcx, rcx
    or rax, rcx
.Lbound_ret:
    ret
.size az_deflate_bound,.-az_deflate_bound

.p2align 4
.globl az_deflate
.type az_deflate,@function
az_deflate:
    cmp r8d, 9
    ja .Lbad
    test rdx, rdx
    jz .Lbad
    cmp rcx, 2
    jb .Lbad
    mov r9, rdx
    add r9, rcx                        /* exclusive end of destination */
    jc .Lbad
    test rsi, rsi
    jz .Lempty
    test rdi, rdi
    jz .Lbad
    mov rax, rdi
    add rax, rsi
    jc .Lbad
    cmp rax, rdx                        /* require disjoint spans */
    jbe .Ldisjoint
    cmp r9, rdi
    ja .Lbad
.Ldisjoint:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 40
    mov r12, rdi                      /* current input */
    mov r13, rax                      /* input end */
    mov r14, rdx                      /* current output */
    mov r15, rcx                      /* space left */
    mov [rsp], rdx
    xor ebx, ebx
    test r8d, r8d
    jz .Lblock

    /* Adapt the hash to the input, 256..32768 heads. Each block gets
       a sparse match list and a private bitstream staging area. */
    mov ebp, 65535
    cmp rsi, rbp
    cmovb ebp, esi
    mov eax, ebp
    or eax, 255
    bsr ecx, eax
    mov edx, 2
    shl edx, cl
    cmp edx, 32768
    jbe .Lhashsize
    mov edx, 32768
.Lhashsize:
    lea eax, [rdx-1]
    mov [rsp+8], eax
    mov [rsp+12], r8d
    lea ecx, [rdx*8]
    add edx, edx
    cmp r8d, 4
    cmovae edx, ecx
    shr ecx, 1
    cmp r8d, 7
    cmovae edx, ecx
    mov [rsp+16], rdx
    /* Worst case <=15 bits per source byte (even for a 3-byte match)
       plus <1KiB dynamic header, with slack for the final qword store. */
    lea eax, [rbp+rbp*2]
    lea edi, [rax*2+TOK+1024+15]
    and edi, -16
    mov [rsp+24], rdi
    add rdi, rdx
    call malloc@PLT
    test rax, rax
    jz .Lfail
    mov rbx, rax
    mov [rbx+ORIGIN], r12
    mov eax, [rsp+8]
    mov [rbx+MASK], eax
    mov eax, [rsp+12]
    mov [rbx+LEVEL], eax
    mov QWORD PTR [rbx+PENDING], 0
    lea rax, [rbx+rbp*4+TOK+4]
    mov [rbx+STAGE], rax
    mov rdi, [rsp+24]
    add rdi, rbx
    mov [rbx+HASH], rdi
    mov rdx, [rsp+16]
    xor esi, esi
    call memset@PLT

.p2align 4
.Lblock:
    mov rax, r13
    sub rax, r12
    mov ebp, 65535
    cmp rax, rbp
    cmovb rbp, rax
    setbe dl
    movzx edx, dl
    test rbx, rbx
    jz .Lbyte_stored
    mov [rbx+FINAL], edx
    call .Ltokenize
    cmp ebp, 448
    jb .Luse_fixed
    cmp DWORD PTR [rbx+NTOK], 128
    jb .Luse_fixed
    call .Ldynamic
    /* Exact fixed and dynamic bit costs, including the respective
       headers, extension bits and the pending prefix. */
    mov r9, rdi
    sub r9, [rbx+STAGE]
    lea r9d, [rcx+r9*8]
    mov r10d, [rbx+NBIT]
    add r10d, 3
    lea rsi, [rip+.Lfixed]
    mov [rsp+32], rbp
    mov r11d, 317
.Lcost:
    mov eax, [rbx+r11*4+FREQ]
    test eax, eax
    jz .Lcost_next
    movzx ebp, BYTE PTR [rsi+r11*4]
    imul ebp, eax
    add r10d, ebp
    movzx ebp, BYTE PTR [r8+r11*4]
    imul ebp, eax
    add r9d, ebp
.Lcost_next:
    sub r11d, 1
    jnc .Lcost
    mov rbp, [rsp+32]
    lea eax, [rbp*8+40]
    cmp r10d, r9d
    jbe .Lmaybe_fixed
    cmp r9d, eax
    jae .Lstored
    jmp .Lwrite_tokens
.Lmaybe_fixed:
    cmp r10d, eax
    jae .Lstored
.Luse_fixed:
    mov rdi, [rbx+STAGE]
    mov edx, [rbx+PENDING]
    mov ecx, [rbx+NBIT]
    lea r8, [rip+.Lfixed]
    mov eax, [rbx+FINAL]
    or eax, 2                         /* fixed block header */
    shl eax, cl
    or edx, eax
    add ecx, 3
.Lwrite_tokens:
    call .Lemit
    /* rdi points past the whole bytes. edx holds the remaining cl bits. */
    cmp DWORD PTR [rbx+FINAL], 0
    je .Lsize
    test ecx, ecx
    jz .Lsize
    inc rdi
.Lsize:
    mov rsi, [rbx+STAGE]
    sub rdi, rsi
    /* A compressed block retires at most n + 4 whole bytes. This
       leaves room for a 6-byte stored header if a subsequent block
       starts in the last two bits of the pending byte. */
    lea rax, [rbp+5]
    cmp rdi, rax
    jae .Lstored
    cmp r15, rdi
    jb .Lfail
    mov [rbx+PENDING], edx
    mov [rbx+NBIT], ecx
    mov rdx, rdi
    jmp .Lcopy

.Lstored:
    /* The 3 header bits may straddle a byte after a compressed block. */
    mov ecx, [rbx+NBIT]
    mov edx, [rbx+FINAL]
    shl edx, cl
    or edx, [rbx+PENDING]
    mov QWORD PTR [rbx+PENDING], 0
    cmp ecx, 5
    jbe .Lbyte_stored
    cmp r15, 1
    jb .Lfail
    mov [r14], dl
    inc r14
    dec r15
    shr edx, 8
.Lbyte_stored:
    lea rax, [rbp+5]
    cmp r15, rax
    jb .Lfail
    mov [r14], dl
    mov [r14+1], bp
    mov eax, ebp
    not eax
    mov [r14+3], ax
    add r14, 5
    sub r15, 5
    mov rsi, r12
    mov rdx, rbp
.Lcopy:
    mov rdi, r14
    add r14, rdx
    sub r15, rdx
    call memcpy@PLT
    add r12, rbp
    cmp r12, r13
    jb .Lblock
    sub r14, [rsp]
    jmp .Lfinish
.Lfail:
    mov r14, -1
.Lfinish:
    test rbx, rbx
    jz .Lret
    mov rdi, rbx
    call free@PLT
.Lret:
    mov rax, r14
    add rsp, 40
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.Lempty:
    test r8d, r8d
    jz .Lempty0
    mov WORD PTR [rdx], 3
    mov eax, 2
    ret
.Lempty0:
    cmp rcx, 5
    jb .Lbad
    mov BYTE PTR [rdx], 1
    mov DWORD PTR [rdx+1], 0xffff0000
    mov eax, 5
    ret
.Lbad:
    mov rax, -1
    ret
.size az_deflate,.-az_deflate
/* Build one bounded canonical tree. Inputs rdi = frequencies, rsi =
   lengths, edx = alphabet size, rcx = encoding table. Return the number
   of entries through the last nonzero length. Heap items pack weight
   above a 10-bit node number; smaller numbers break ties toward leaves.
   If a tree is too deep, halve weights (rounding up) and retry. This
   preserves membership and converges to a balanced tree. */
.macro siftdown
    mov edx, 1
.Ldown\@:
    lea ecx, [rdx+rdx]
    cmp ecx, r8d
    ja .Lsettle\@
    je .Lleft\@
    mov r11d, [rbx+rcx*4+HEAP]
    cmp [rbx+rcx*4+HEAP+4], r11d
    adc ecx, 0                         /* right child iff strictly smaller */
.Lleft\@:
    mov r11d, [rbx+rcx*4+HEAP]
    cmp eax, r11d
    jbe .Lsettle\@
    mov [rbx+rdx*4+HEAP], r11d
    mov edx, ecx
    jmp .Ldown\@
.Lsettle\@:
    mov [rbx+rdx*4+HEAP], eax
.endm
.p2align 4
.Ltree:
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rbp, rcx
    mov r12d, edx
    mov r13d, 15
    cmp edx, 19
    jne .Ltreestart
    mov r13d, 7
.Ltreestart:
    xor r14d, r14d
.Lretry:
    pxor xmm0, xmm0
    movdqu [rbx+NEXTCODE], xmm0
    movdqu [rbx+NEXTCODE+16], xmm0
    movdqu [rbx+NEXTCODE+32], xmm0
    movdqu [rbx+NEXTCODE+48], xmm0
    mov ecx, r14d
    xor r8d, r8d
    xor r9d, r9d
.Lleaves:
    mov eax, [rdi+r9*4]
    mov BYTE PTR [rsi+r9], 0
    test eax, eax
    jz .Lskip_leaf
    mov r15d, r9d
    dec eax
    shr eax, cl
    inc eax
    shl eax, 10
    or eax, r9d
    inc r8d
    mov edx, r8d
.Lup:
    mov r10d, edx
    shr r10d, 1
    jz .Lheap_insert
    mov r11d, [rbx+r10*4+HEAP]
    cmp r11d, eax
    jbe .Lheap_insert
    mov [rbx+rdx*4+HEAP], r11d
    mov edx, r10d
    jmp .Lup
.Lheap_insert:
    mov [rbx+rdx*4+HEAP], eax
.Lskip_leaf:
    inc r9d
    cmp r9d, r12d
    jb .Lleaves
    cmp r8d, 2
    jb .Lsparse
.p2align 4
.Lmerge:
    /* Remove minimum, then replace the new minimum by their sum. */
    mov r10d, [rbx+HEAP+4]
    mov eax, r10d
    and eax, 1023
    mov [rbx+rax*2+PARENT], r9w
    mov eax, [rbx+r8*4+HEAP]
    dec r8d
    siftdown
    mov eax, [rbx+HEAP+4]
    mov edx, eax
    and edx, 1023
    mov [rbx+rdx*2+PARENT], r9w
    and eax, -1024
    and r10d, -1024
    add eax, r10d
    or eax, r9d
    inc r9d
    siftdown
    cmp r8d, 1
    ja .Lmerge
    /* Node indices increase from children to root. */
    dec r9d
    mov BYTE PTR [rbx+r9+DEPTH], 0
.Linternal:
    dec r9d
    cmp r9d, r12d
    jb .Lleaf_depth
    movzx eax, WORD PTR [rbx+r9*2+PARENT]
    movzx eax, BYTE PTR [rbx+rax+DEPTH]
    inc eax
    mov [rbx+r9+DEPTH], al
    jmp .Linternal
.Lleaf_depth:
    cmp DWORD PTR [rdi+r9*4], 0
    je .Lunused
    movzx eax, WORD PTR [rbx+r9*2+PARENT]
    movzx eax, BYTE PTR [rbx+rax+DEPTH]
    inc eax
    cmp eax, r13d
    ja .Ltoo_long
    mov [rsi+r9], al
    inc DWORD PTR [rbx+rax*4+NEXTCODE]
.Lunused:
    sub r9d, 1
    jnc .Lleaf_depth
    jmp .Lcanonical
.Ltoo_long:
    inc r14d
    jmp .Lretry
.Lsparse:
    /* With no matches use a one-bit distance code. The code-length
       alphabet cannot be incomplete, so pad a singleton there. */
    test r8d, r8d
    jnz .Lone
    xor r15d, r15d
.Lone:
    mov BYTE PTR [rsi+r15], 1
    mov DWORD PTR [rbx+NEXTCODE+4], 1
    cmp r12d, 19
    jne .Lcanonical
    mov eax, 0
    test r15d, r15d
    jnz .Lpad
    inc r15d
    inc eax
.Lpad:
    mov BYTE PTR [rsi+rax], 1
    inc DWORD PTR [rbx+NEXTCODE+4]
.Lcanonical:
    inc r15d
    mov eax, 1
    xor edx, edx
.Lbasecode:
    mov ecx, [rbx+rax*4+NEXTCODE]
    mov [rbx+rax*4+NEXTCODE], edx
    add edx, ecx
    add edx, edx
    inc eax
    cmp eax, r13d
    jbe .Lbasecode
    lea rdi, [rip+.Lrev]
    lea r10, [rip+.Lextra]
    cmp r12d, 30
    jne .Lnotdist
    add r10, 288
.Lnotdist:
    xor r9d, r9d
.Lcodes:
    movzx edx, BYTE PTR [rsi+r9]
    test edx, edx
    jz .Lnocode
    mov eax, [rbx+rdx*4+NEXTCODE]
    inc DWORD PTR [rbx+rdx*4+NEXTCODE]
    movzx ecx, al
    shr eax, 8
    movzx ecx, BYTE PTR [rdi+rcx]
    movzx eax, BYTE PTR [rdi+rax]
    shl ecx, 8
    or eax, ecx                       /* reversed, left aligned in 16 bits */
    cmp r12d, 30
    je .Lmatchcode
    cmp r9d, 256
    ja .Lmatchcode
    mov ecx, 16
    sub ecx, edx
    shr eax, cl
    shl eax, 8
    or eax, edx
    jmp .Lsetcode
.Lmatchcode:
    shl eax, 15
    mov ecx, 31
    sub ecx, edx
    shl ecx, 8
    or eax, ecx
    movzx ecx, BYTE PTR [r10+r9]
    add edx, ecx
    or eax, edx
.Lsetcode:
    mov [rbp+r9*4], eax
.Lnocode:
    inc r9d
    cmp r9d, r15d
    jb .Lcodes
    mov eax, r15d
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    ret

/* Write a dynamic header to the stage, including the code length runs.
   rdi, edx, ecx, r8 returned ready for .Lemit. */
.p2align 4
.Ldynamic:
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rdi, rbx
    lea rsi, [rbx+LENS]
    mov edx, 286
    lea rcx, [rbx+CODES]
    call .Ltree
    mov r12d, eax
    lea rdi, [rbx+FREQ+288*4]
    lea rsi, [rbx+LENS+288]
    mov edx, 30
    lea rcx, [rbx+CODES+288*4]
    call .Ltree
    mov r13d, eax
    lea rdi, [rbx+r12+LENS]
    lea rsi, [rbx+LENS+288]
    mov ecx, eax
    rep movsb                         /* concatenate lengths, forward */
    mov r9, rdi
    lea rdi, [rbx+CLFREQ]
    mov ecx, 19
    xor eax, eax
    rep stosd
    lea rsi, [rbx+LENS]
    lea r14, [rbx+RLE]
.Lrun:
    movzx edx, BYTE PTR [rsi]
    mov rdi, rsi
.Lcount_run:
    inc rsi
    cmp rsi, r9
    jae .Lrun_end
    cmp dl, [rsi]
    je .Lcount_run
.Lrun_end:
    mov ecx, esi
    sub ecx, edi
    test edx, edx
    jz .Lzeros
    mov [r14], dx
    add r14, 2
    inc DWORD PTR [rbx+rdx*4+CLFREQ]
    dec ecx
.Lrepeat:
    cmp ecx, 3
    jb .Lsingles
    mov eax, 6
    cmp ecx, eax
    cmovb eax, ecx
    sub ecx, eax
    sub eax, 3
    shl eax, 8
    or eax, 16
    mov [r14], ax
    add r14, 2
    inc DWORD PTR [rbx+CLFREQ+16*4]
    jmp .Lrepeat
.Lzeros:
    cmp ecx, 11
    jb .Lshort_zeros
    mov eax, 138
    cmp ecx, eax
    cmovb eax, ecx
    sub ecx, eax
    sub eax, 11
    shl eax, 8
    or eax, 18
    mov [r14], ax
    add r14, 2
    inc DWORD PTR [rbx+CLFREQ+18*4]
    jmp .Lzeros
.Lshort_zeros:
    cmp ecx, 3
    jb .Lsingles
    sub ecx, 3
    shl ecx, 8
    or ecx, 17
    mov [r14], cx
    add r14, 2
    inc DWORD PTR [rbx+CLFREQ+17*4]
    jmp .Lnext_run
.Lsingles:
    test ecx, ecx
    jz .Lnext_run
.Lone_length:
    mov [r14], dx
    add r14, 2
    inc DWORD PTR [rbx+rdx*4+CLFREQ]
    dec ecx
    jnz .Lone_length
.Lnext_run:
    cmp rsi, r9
    jb .Lrun
    lea rdi, [rbx+CLFREQ]
    lea rsi, [rbx+CLLENS]
    mov edx, 19
    lea rcx, [rbx+CLCODES]
    call .Ltree
    lea r15, [rip+.Lclorder]
    mov ebp, 19
.Ltrim_cl:
    movzx eax, BYTE PTR [r15+rbp-1]
    cmp BYTE PTR [rbx+rax+CLLENS], 0
    jne .Lcl_size
    dec ebp
    cmp ebp, 4
    ja .Ltrim_cl
.Lcl_size:
    lea eax, [rbp-4]
    shl eax, 13
    dec r13d
    shl r13d, 8
    or eax, r13d
    sub r12d, 257
    shl r12d, 3
    or eax, r12d
    or eax, 4
    or eax, [rbx+FINAL]
    mov ecx, [rbx+NBIT]
    shl eax, cl
    or eax, [rbx+PENDING]
    add ecx, 17
    mov rdi, [rbx+STAGE]
    mov [rdi], ax
    add rdi, 2
    sub ecx, 16
    shr eax, 16
    mov edx, eax
    xor r8d, r8d
.Lwrite_cl:
    movzx eax, BYTE PTR [r15+r8]
    movzx eax, BYTE PTR [rbx+rax+CLLENS]
    shl eax, cl
    or edx, eax
    add ecx, 3
    cmp ecx, 8
    jb .Lcl_continue
    mov [rdi], dl
    inc rdi
    shr edx, 8
    sub ecx, 8
.Lcl_continue:
    inc r8d
    cmp r8d, ebp
    jb .Lwrite_cl
    lea rsi, [rbx+RLE]
    lea r15, [rip+.Lrlebits]
.Lwrite_run:
    movzx eax, WORD PTR [rsi]
    add rsi, 2
    movzx r8d, al
    shr eax, 8
    mov r9d, [rbx+r8*4+CLCODES]
    movzx r8d, BYTE PTR [r15+r8]
    mov r10d, ecx
    movzx ecx, r9b
    shr r9d, 8
    shl eax, cl
    or eax, r9d
    add r8d, ecx
    mov ecx, r10d
    shl eax, cl
    or edx, eax
    add ecx, r8d
    mov [rdi], edx
    mov eax, ecx
    and ecx, -8
    shr edx, cl
    mov ecx, eax
    shr eax, 3
    and ecx, 7
    add rdi, rax
    cmp rsi, r14
    jb .Lwrite_run
    lea r8, [rbx+CODES]
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    ret

/* LZ77. Offsets are low 16 bits of positions relative to ORIGIN. Empty
   entries effectively refer to position 0. After wrapping, even stale
   entries are safe: project old heads into the preceding 32 KiB and
   compare actual bytes at that distance. Before position 32768 every
   head is exact. The history spans block boundaries. */
.p2align 4
.Ltokenize:
    push rbp
    push r12
    push r13
    push r14
    push r15
    /* Record [literal count:u16, match length:u16, token:u32] once
       per match plus EOB. Even with 3-byte matches the original space
       suffices: 8*(floor(n/3)+1) <= 4*n+4 for n >= 1. Keep the original
       token count separately for the fixed/dynamic threshold. */
    mov [rbx+RUN], r12
    lea eax, [rbp+1]
    mov [rbx+NTOK], eax
    lea r13, [r12+rbp]
    mov rbp, [rbx+ORIGIN]
    lea r14, [rbx+TOK]
    mov r15, [rbx+HASH]
    mov rdi, rbx
    xor eax, eax
    mov ecx, 160
    rep stosq
    cmp DWORD PTR [rbx+LEVEL], 7
    jae .Lchain
    cmp DWORD PTR [rbx+LEVEL], 4
    jae .Ldeep

.macro parse deep
    cmp r12, rbp
    jne .Lcheck\@
.if !\deep
    mov r9d, [rbx+MASK]
    xor r11d, r11d
    jmp .Llit\@
    /* Negative displacement = (head - position) | -32768. This is
       exactly -(((position - head - 1) & 32767) + 1). Keep head mask
       and position in registers through the common literal loop. */
.Lcheck\@:
    mov r9d, [rbx+MASK]
    mov r11d, r12d
    sub r11d, ebp
    jmp .Lprobe\@
.p2align 5
.Llit\@:
    movzx eax, BYTE PTR [r12]
    inc DWORD PTR [rbx+rax*4+FREQ]
    inc r12
    inc r11d
.Lprobe\@:
    lea rax, [r12+4]
    cmp rax, r13
    ja .Ltail
    mov eax, [r12]
    imul edi, eax, 0x9e3779b1
    shr edi, 16
    and edi, r9d
    movzx r8d, WORD PTR [r15+rdi*2]
    mov [r15+rdi*2], r11w
    sub r8d, r11d
    or r8d, -32768
    movsxd r8, r8d
    cmp eax, [r12+r8]
    jne .Llit\@
    lea rdi, [r12+r8]
    mov esi, r8d
    neg esi
.else
.p2align 4
.Llit\@:
    movzx eax, BYTE PTR [r12]
    inc DWORD PTR [rbx+rax*4+FREQ]
    inc r12
.Lcheck\@:
    lea rax, [r12+4]
    cmp rax, r13
    ja .Ltail
.if \deep==2
    mov eax, [r12]
    and eax, 0xffffff
    imul eax, eax, 0x9e3779b1
.else
    imul eax, DWORD PTR [r12], 0x9e3779b1
.endif
    shr eax, 16
    and eax, [rbx+MASK]
    mov r11d, r12d
    sub r11d, ebp
.if \deep==2
    /* A 16-bit head per hash plus a backward delta per window slot.
       Follow a bounded number of links with increasing distance. */
    mov esi, r11d
    sub si, [r15+rax*4]
    mov [r15+rax*4], r11w
    movzx esi, si
    mov edi, r11d
    and edi, 32767
    mov [r15+rdi*4+2], si
    mov ecx, [rbx+LEVEL]
    sub ecx, 4
    mov eax, 1
    shl eax, cl
    mov ecx, eax
    mov r9d, 2
    test esi, esi
    jz .Llit\@
.else
    mov r8, [r15+rax*8]
    mov rdx, r8
    shl rdx, 16
    mov dx, r11w
    mov [r15+rax*8], rdx
    mov ecx, 4
    mov r9d, 3
.endif
.Ltry\@:
.if \deep==2
    cmp esi, 32768
    ja .Lchoose\@
.else
    mov esi, r11d
    sub esi, r8d
    dec esi
    and esi, 32767
    inc esi
.endif
    mov rdi, r12
    sub rdi, rsi
    mov eax, [r12]
.if \deep==2
    xor eax, [rdi]
    jz .Lfour\@
    test eax, 0xffffff
    jnz .Lnext\@
    cmp esi, 4096
    ja .Lnext\@
    mov edx, 3
    jmp .Lfound\@
.Lfour\@:
.else
    cmp eax, [rdi]
    jne .Lnext\@
.endif
.endif
    lea rax, [r12+258]
    mov edx, 4
    cmp rax, r13
    ja .Lshort\@
    /* Most matches end within the first qword. */
.Lgrow\@:
    mov rax, [r12+rdx]
    xor rax, [rdi+rdx]
    jnz .Ldiff\@
    add edx, 8
    cmp edx, 250
    jbe .Lgrow\@
    mov edx, 250
    mov rax, [r12+250]
    xor rax, [rdi+250]
    jnz .Ldiff\@
    mov edx, 258
    jmp .Lfound\@
.Ldiff\@:
    bsf rax, rax
    shr eax, 3
    add edx, eax
    jmp .Lfound\@
.Lshort\@:
    lea rax, [r12+rdx]
    cmp rax, r13
    jae .Lfound\@
    movzx eax, BYTE PTR [r12+rdx]
    cmp al, [rdi+rdx]
    jne .Lfound\@
    inc edx
    jmp .Lshort\@
.Lfound\@:
.if \deep
    cmp edx, r9d
    jbe .Lnext\@
    mov r9d, edx
    mov r10d, esi
    cmp edx, 32
    jae .Lmatch\@
.Lnext\@:
.if \deep==2
    mov edi, r11d
    sub edi, esi
    and edi, 32767
    movzx eax, WORD PTR [r15+rdi*4+2]
    test eax, eax
    jz .Lchoose\@
    add esi, eax
.else
    shr r8, 16
    jz .Lchoose\@
.endif
    dec ecx
    jnz .Ltry\@
.Lchoose\@:
.if \deep==2
    cmp r9d, 2
.else
    cmp r9d, 3
.endif
    je .Llit\@
.Lmatch\@:
    mov edx, r9d
    mov esi, r10d
.endif
    /* A token is [distance extra:13 | length extra:5 | distance:5 |
       literal/length:9].  Emit without another search or division. */
    mov eax, r12d
    sub eax, [rbx+RUN]
    mov [r14], ax
    mov [r14+2], dx
    lea eax, [rdx-1]
    sub [rbx+NTOK], eax
    add r12, rdx
    mov [rbx+RUN], r12
    lea rdi, [rip+.Llentok]
    mov eax, [rdi+rdx*4-12]
    mov edi, eax
    and edi, 511
    inc DWORD PTR [rbx+rdi*4+FREQ]
    dec esi
    mov edi, esi
    shr edi, 7
    add edi, 256
    cmp esi, 256
    cmovb edi, esi
    lea rcx, [rip+.Ldistcode]
    movzx edi, BYTE PTR [rcx+rdi]
    inc DWORD PTR [rbx+rdi*4+FREQ+288*4]
    shl esi, 19
    lea rcx, [rip+.Ldisttok]
    add esi, [rcx+rdi*4]
    or eax, esi
    mov [r14+4], eax
    add r14, 8
.if \deep==2
    /* Insert the interior of short matches; do not hash every byte
       of long runs. With <3 bytes left, omit the last few heads. */
    lea rax, [r12+3]
    cmp rax, r13
    ja .Lcheck\@
    lea ecx, [rdx-1]
    mov eax, 1
    cmp edx, 48
    cmova ecx, eax
    mov rdi, r12
    sub rdi, rcx
.Linsert_more\@:
    mov eax, [rdi]
    and eax, 0xffffff
    imul eax, eax, 0x9e3779b1
    shr eax, 16
    and eax, [rbx+MASK]
    mov esi, edi
    sub esi, ebp
    mov edx, esi
    sub dx, [r15+rax*4]
    mov [r15+rax*4], si
    and esi, 32767
    mov [r15+rsi*4+2], dx
    inc rdi
    cmp rdi, r12
    jb .Linsert_more\@
.else
    /* Populate one head near the end of a skipped run. */
.if !\deep
    cmp edx, 32
    jb .Lcheck\@
.endif
    lea rax, [r12+3]
    cmp rax, r13
    ja .Lcheck\@
    imul eax, DWORD PTR [r12-1], 0x9e3779b1
    shr eax, 16
    and eax, [rbx+MASK]
    lea edi, [r12-1]
    sub edi, ebp
.if \deep
    mov rdx, [r15+rax*8]
    shl rdx, 16
    mov dx, di
    mov [r15+rax*8], rdx
.else
    mov [r15+rax*2], di
.endif
.endif
    jmp .Lcheck\@
.endm
    parse 0
.Ldeep:
    parse 1
.Lchain:
    parse 2
.Ltail:
    cmp r12, r13
    je .Lendtokens
    movzx eax, BYTE PTR [r12]
    inc DWORD PTR [rbx+rax*4+FREQ]
    inc r12
    jmp .Ltail
.Lendtokens:
    mov DWORD PTR [rbx+FREQ+256*4], 1
    mov eax, r12d
    sub eax, [rbx+RUN]
    mov [r14], eax
    mov DWORD PTR [r14+4], 256
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    ret

/* Pack codes LSB first. Input r8 = table, rdi = output, edx:cl =
   pending bits : count. Oversize stores touch only the private stage. */
.macro putbits
    shl rax, cl
    or rdx, rax
    add ecx, r9d
    mov [rdi], rdx
    mov eax, ecx
    and ecx, -8
    shr rdx, cl
    mov ecx, eax
    shr eax, 3
    and ecx, 7
    add rdi, rax
.endm
.p2align 4
.Lemit:
    push rbp
    push r12
    push r13
    push r14
    push r15
    /* Replay runs from the original, disjoint source. ebp is the number
       of literal bytes left before the next match (length 0 marks EOB). */
    mov r13, r12
    lea rsi, [rbx+TOK]
    movzx ebp, WORD PTR [rsi]
    jmp .Ltoken
.p2align 4
.Lliteral:
    mov eax, [r8+rax*4]
    movzx r9d, al
    shr eax, 8
.Lput:
    putbits
.Ltoken:
    cmp ebp, 3
    jb .Llast
    /* Pack triples: <=45 bits + <=7 pending. */
    movzx eax, BYTE PTR [r13]
    movzx r10d, BYTE PTR [r13+1]
    movzx r11d, BYTE PTR [r13+2]
    add r13, 3
    mov eax, [r8+rax*4]
    mov r10d, [r8+r10*4]
    mov r11d, [r8+r11*4]
    mov r15d, ecx
    movzx ecx, al
    movzx r9d, r10b
    movzx r14d, r11b
    shr eax, 8
    shr r10d, 8
    shr r11d, 8
    shl r10d, cl
    or eax, r10d
    add ecx, r9d
    shl r11, cl
    or rax, r11
    lea r9d, [rcx+r14]
    mov ecx, r15d
    sub ebp, 3
    jmp .Lput
.Llast:
    test ebp, ebp
    jz .Lcode
    movzx eax, BYTE PTR [r13]
    inc r13
    dec ebp
    jmp .Lliteral
.Lcode:
    movzx eax, WORD PTR [rsi+2]
    test eax, eax
    jz .Leob
    add r13, rax
    add rsi, 8
    mov eax, [rsi-4]
    movzx ebp, WORD PTR [rsi]
    /* Codes for matches are left justified at bit 30, shift in
       bits 8..15, count (including extra bits) in bits 0..7. */
    mov r15d, ecx
    mov r10d, eax
    and r10d, 511
    mov r11d, eax
    shr r11d, 9
    and r11d, 31
    mov r10d, [r8+r10*4]
    mov r11d, [r8+r11*4+288*4]
    mov r12d, eax
    shr eax, 14
    and eax, 31
    shr r12d, 19
    shl rax, 31
    shl r12, 31
    or rax, r10
    or r12, r11
    mov ecx, r10d
    shr ecx, 8
    shr rax, cl
    mov ecx, r11d
    shr ecx, 8
    shr r12, cl
    movzx ecx, r10b
    movzx r9d, r11b
    shl r12, cl
    add r9d, ecx
    or rax, r12
    mov ecx, r15d
    jmp .Lput
.Leob:
    mov eax, [r8+256*4]
    movzx r9d, al
    shr eax, 8
    putbits
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    ret

.section .rodata
.p2align 6
.Lrev:
.set sym8,0
.rept 256
    .set hcode,0
    .set tval,sym8
    .rept 8
        .set hcode,(hcode<<1)|(tval&1)
        .set tval,tval>>1
    .endr
    .byte hcode
    .set sym8,sym8+1
.endr
.Lclorder:
.byte 16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15
.Lrlebits:
.zero 16
.byte 2,3,7
.Lextra:
.zero 257
.byte 0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0,0,0
.byte 0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13
.p2align 6
.Llentok:
.set lsym,257
.irp extra,0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0
    .set x,0
    /* Code 284 stops at 257; 258 gets its own code. GAS true is -1. */
    .rept (1<<\extra)+(lsym==284)
        .long lsym | (x<<14)
        .set x,x+1
    .endr
    .set lsym,lsym+1
.endr
.p2align 6
.Ldistcode:
.set dsym,0
.irp bits,0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6
    .rept (1<<\bits)
        .byte dsym
    .endr
    .set dsym,dsym+1
.endr
.byte 0,0
.irp bits,0,0,1,1,2,2,3,3,4,4,5,5,6,6
    .rept (1<<\bits)
        .byte dsym
    .endr
    .set dsym,dsym+1
.endr
.p2align 6
.Ldisttok:
.set dsym,0
.set dbase,0
.irp bits,0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13
    .long ((dsym<<9)-(dbase<<19)) & 0xffffffff
    .set dsym,dsym+1
    .set dbase,dbase+(1<<\bits)
.endr

.macro fixedcode value, width, extra=-1
    .set hcode,0
    .set tval,\value
    .rept \width
        .set hcode,(hcode<<1)|(tval&1)
        .set tval,tval>>1
    .endr
    .if \extra==-1
        .long (hcode<<8)|\width
    .else
        .long (hcode<<(31-\width))|((31-\width)<<8)|(\width+\extra)
    .endif
.endm
.p2align 6
.Lfixed:
.set symbol,0
.rept 144
    fixedcode (48+symbol),8
    .set symbol,symbol+1
.endr
.rept 112
    fixedcode (400+symbol-144),9
    .set symbol,symbol+1
.endr
fixedcode 0,7
.set symbol,1
.irp extra,0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0,0,0
    .if symbol<24
        fixedcode symbol,7,\extra
    .else
        fixedcode (192+symbol-24),8,\extra
    .endif
    .set symbol,symbol+1
.endr
.set symbol,0
.irp extra,0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13
    fixedcode symbol,5,\extra
    .set symbol,symbol+1
.endr

.section .note.GNU-stack,"",@progbits
