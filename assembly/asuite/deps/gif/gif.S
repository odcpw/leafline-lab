/* First image of a GIF87a / GIF89a, composited onto a transparent screen.
 * Private reader ABI.  All decode state is local to the invocation. */
.intel_syntax noprefix
.text

/* .Lparse writes this descriptor for both public entry points. */
.equ G_WIDTH,     0
.equ G_HEIGHT,    4
.equ G_OFFSET,    8              /* first image origin in screen pixels */
.equ G_FW,       12
.equ G_FH,       16
.equ G_STEP,     20              /* initial scan line increment: 1 or 8 */
.equ G_COUNT,    24
.equ G_TRANS,    28              /* transparent index, or negative */
.equ G_TABLE,    32
.equ G_MIN,      40              /* LZW minimum code size */
.equ G_DATA,     48              /* first image data sub-block length */
.equ G_END,      56              /* address of zero-length terminator */

/* int aed_gif_info(const void *src, size_t n, int *w, int *h)
 * Probe the container through the end of the first image's data blocks;
 * leave LZW validation to the decoder. */
.globl aed_gif_info
.type aed_gif_info,@function
aed_gif_info:
    test rdx, rdx
    jz .Lbad
    test rcx, rcx
    jz .Lbad
    sub rsp, 88
    mov [rsp+64], rdx
    mov [rsp+72], rcx
    mov rdx, rsp
    call .Lparse
    test eax, eax
    jz .Linfo_ret
    mov rdx, [rsp+64]
    mov rcx, [rsp+72]
    mov esi, [rsp+G_WIDTH]
    mov edi, [rsp+G_HEIGHT]
    mov [rdx], esi
    mov [rcx], edi
.Linfo_ret:
    add rsp, 88
    ret
.size aed_gif_info, .-aed_gif_info

/* Consume the RGB triples specified by the low bits of the packed byte
 * in AL.  RDI = cursor, RSI = bytes left, R8/R9 = selected table/count. */
.macro gif_table
    and eax, 7
    mov ecx, eax
    mov r9d, 2
    shl r9d, cl
    lea eax, [r9+r9*2]
    sub rsi, rax
    jb .Lbad
    mov r8, rdi
    add rdi, rax
.endm

.type .Lparse,@function
.Lparse:
    test rdi, rdi
    jz .Lbad
    cmp rsi, 8388608             /* reader art.S limits */
    ja .Lbad
    mov rax, rdi
    add rax, rsi
    jc .Lbad
    sub rsi, 13
    jb .Lbad
    cmp dword ptr [rdi], 0x38464947
    jne .Lbad
    movzx eax, word ptr [rdi+4]
    cmp eax, 0x6137
    je .Lscreen
    cmp eax, 0x6139
    jne .Lbad
.Lscreen:
    movzx eax, word ptr [rdi+6]
    movzx ecx, word ptr [rdi+8]
    mov [rdx+G_WIDTH], eax
    mov [rdx+G_HEIGHT], ecx
    lea r8d, [rax-1]
    cmp r8d, 8191
    ja .Lbad
    lea r8d, [rcx-1]
    cmp r8d, 8191
    ja .Lbad
    imul eax, ecx
    cmp eax, 16777216
    ja .Lbad

    mov dword ptr [rdx+G_TRANS], -2    /* no pending graphics control */
    xor r8d, r8d
    xor r9d, r9d
    movzx eax, byte ptr [rdi+10]
    add rdi, 13
    test al, 0x80
    jz .Lblock
    gif_table
.Lblock:
    cmp rsi, 2
    jb .Lbad
    cmp byte ptr [rdi], 0x2c
    je .Limage
    cmp byte ptr [rdi], 0x21
    jne .Lbad
    movzx eax, byte ptr [rdi+1]
    add rdi, 2
    sub rsi, 2
    test rsi, rsi
    jz .Lbad
    cmp al, 0xf9
    je .Lcontrol
    cmp al, 0xff
    je .Lapplication
    cmp al, 0x01
    jne .Lskip_blocks
    /* A plain-text graphic, unlike a comment or application block,
     * consumes the pending graphics control extension. */
    cmp byte ptr [rdi], 12
    jne .Lbad
    mov dword ptr [rdx+G_TRANS], -2
    jmp .Lskip_blocks
.Lapplication:
    cmp byte ptr [rdi], 11
    jne .Lbad
.Lskip_blocks:
    sub rsi, 1
    jb .Lbad
    movzx eax, byte ptr [rdi]
    inc rdi
    test eax, eax
    jz .Lblock
    sub rsi, rax
    jb .Lbad
    add rdi, rax
    jmp .Lskip_blocks

.Lcontrol:
    sub rsi, 6
    jb .Lbad
    cmp byte ptr [rdi], 4
    jne .Lbad
    cmp byte ptr [rdi+5], 0
    jne .Lbad
    cmp dword ptr [rdx+G_TRANS], -2
    jne .Lbad
    test byte ptr [rdi+1], 0xf0       /* reserved flags/disposal modes */
    jnz .Lbad
    mov eax, -1
    movzx ecx, byte ptr [rdi+4]
    test byte ptr [rdi+1], 1
    cmovnz eax, ecx
    mov [rdx+G_TRANS], eax
    add rdi, 6
    jmp .Lblock

.Limage:
    sub rsi, 10
    jb .Lbad
    movzx eax, word ptr [rdi+5]
    test eax, eax
    jz .Lbad
    mov [rdx+G_FW], eax
    movzx ecx, word ptr [rdi+1]
    add eax, ecx
    cmp eax, [rdx+G_WIDTH]
    ja .Lbad
    movzx eax, word ptr [rdi+3]
    mov r10d, eax
    imul eax, [rdx+G_WIDTH]
    add eax, ecx
    mov [rdx+G_OFFSET], eax
    movzx eax, word ptr [rdi+7]
    test eax, eax
    jz .Lbad
    mov [rdx+G_FH], eax
    add eax, r10d
    cmp eax, [rdx+G_HEIGHT]
    ja .Lbad
    movzx eax, byte ptr [rdi+9]
    add rdi, 10
    test al, 0x18
    jnz .Lbad
    mov ecx, 1
    mov r10d, 8
    test al, 0x40
    cmovnz ecx, r10d
    mov [rdx+G_STEP], ecx
    test al, 0x80
    jz .Lselected
    gif_table
.Lselected:
    test r9d, r9d
    jz .Lbad
    cmp [rdx+G_TRANS], r9d             /* negative sentinels are OK */
    jge .Lbad
    mov [rdx+G_COUNT], r9d
    mov [rdx+G_TABLE], r8
    cmp rsi, 4                         /* min, length, data, zero */
    jb .Lbad
    movzx eax, byte ptr [rdi]
    mov [rdx+G_MIN], eax
    sub eax, 2
    cmp eax, 6
    ja .Lbad
    inc rdi
    dec rsi
    mov [rdx+G_DATA], rdi
    cmp byte ptr [rdi], 0
    je .Lbad
.Lpayload:
    movzx eax, byte ptr [rdi]
    inc eax
    sub rsi, rax
    jbe .Lbad                          /* at least next length required */
    add rdi, rax
    cmp byte ptr [rdi], 0
    jne .Lpayload
    mov [rdx+G_END], rdi
    mov eax, 1
    ret
.Lbad:
    xor eax, eax
    ret
.size .Lparse, .-.Lparse
.purgem gif_table

/* Fixed storage above the descriptor. No image-sized temporary. */
.equ G_ORIGIN,   64
.equ G_Y,        72
.equ G_PASS,     76
.equ G_LEFT,     80
.equ G_HEAD,     84
.equ G_RGBA,     96
.equ G_PREFIX,   G_RGBA+256*4
.equ G_SUFFIX,   G_PREFIX+4096*2
.equ G_STACK,    G_SUFFIX+4096
.equ G_SIZE,     G_STACK+4096+8

/* int aed_gif_rgba(const void *src, size_t n, unsigned char *out,
 *                  int w, int h) */
.globl aed_gif_rgba
.type aed_gif_rgba,@function
aed_gif_rgba:
    test rdx, rdx
    jz .Lbad
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    .rept 4
        sub rsp, 4096
        mov byte ptr [rsp], 0
    .endr
    sub rsp, G_SIZE-16384
    mov r12, rdx
    mov r13d, ecx
    mov r14d, r8d
    mov rbx, rdi
    lea r15, [rdi+rsi]
    mov rdx, rsp
    call .Lparse
    test eax, eax
    jz .Lfail
    cmp [rsp+G_WIDTH], r13d
    jne .Lfail
    cmp [rsp+G_HEIGHT], r14d
    jne .Lfail
    mov ecx, r13d
    imul ecx, r14d
    lea rax, [r12+rcx*4]
    cmp rax, r12
    jb .Lfail
    cmp r12, r15                       /* output must not alias input */
    jae .Lcanvas
    cmp rbx, rax
    jb .Lfail
.Lcanvas:
    mov eax, [rsp+G_FW]
    imul eax, [rsp+G_FH]
    mov [rsp+G_LEFT], eax
    cmp eax, ecx
    je .Lcolors
    mov rdi, r12                       /* outside the frame is transparent */
    xor eax, eax
    rep stosd
.Lcolors:
    mov rsi, [rsp+G_TABLE]
    xor edx, edx
.Lcolor:
    movzx eax, word ptr [rsi]
    movzx ecx, byte ptr [rsi+2]
    shl ecx, 16
    or eax, ecx
    or eax, 0xff000000
    mov [rsp+G_RGBA+rdx*4], eax
    add rsi, 3
    inc edx
    cmp edx, [rsp+G_COUNT]
    jb .Lcolor
    mov eax, [rsp+G_TRANS]
    test eax, eax
    js .Lrows
    mov dword ptr [rsp+G_RGBA+rax*4], 0
.Lrows:
    mov eax, [rsp+G_OFFSET]
    lea rdi, [r12+rax*4]
    mov [rsp+G_ORIGIN], rdi
    mov dword ptr [rsp+G_Y], 0
    mov eax, [rsp+G_STEP]
    shr eax, 1
    mov [rsp+G_PASS], eax
    mov r15d, [rsp+G_FW]

    /* RSI: next payload byte; R8: end of current sub-block. R9D holds
     * R10D bits, earliest in the low bits. Codes cross block boundaries. */
    mov rsi, [rsp+G_DATA]
    mov r8, rsi
    xor r9d, r9d
    xor r10d, r10d
.Lclear:
    mov ecx, [rsp+G_MIN]
    mov r12d, 1
    shl r12d, cl                       /* clear; clear+1 = end of information */
    inc ecx                            /* current code width */
    lea r11d, [r12+r12-1]              /* current mask */
    lea r13d, [r12+2]                  /* first unused dictionary index */
    mov r14d, -1                       /* no previous phrase */
.Lread:
    cmp r10d, ecx
    jae .Lcode
    cmp rsi, r8
    jne .Lbyte
    cmp rsi, [rsp+G_END]
    jae .Lfail
    movzx eax, byte ptr [rsi]
    inc rsi
    test eax, eax
    jz .Lfail
    lea r8, [rsi+rax]
    cmp r8, [rsp+G_END]
    ja .Lfail
.Lbyte:
    movzx eax, byte ptr [rsi]
    inc rsi
    mov edx, ecx
    mov ecx, r10d
    shl eax, cl
    mov ecx, edx
    or r9d, eax
    add r10d, 8
    jmp .Lread
.Lcode:
    mov eax, r9d
    and eax, r11d
    shr r9d, cl
    sub r10d, ecx
    cmp eax, r12d
    je .Lclear
    lea edx, [r12+1]
    cmp eax, edx
    je .Leoi
    mov ebp, eax
    xor edx, edx
    cmp eax, r13d
    ja .Lfail
    jb .Lwalk

    /* KwKwK: the next index denotes previous phrase + its first byte. */
    cmp r14d, -1
    je .Lfail
    movzx eax, byte ptr [rsp+G_HEAD]
    mov [rsp+G_STACK], al
    inc edx
    mov eax, r14d
.Lwalk:
    /* Every installed prefix is smaller than its index. Thus the chain
     * strictly decreases and even KwKwK uses < 4096 stack bytes. */
    cmp eax, r12d
    jb .Lliteral
    mov bl, [rsp+G_SUFFIX+rax]
    mov [rsp+G_STACK+rdx], bl
    movzx eax, word ptr [rsp+G_PREFIX+rax*2]
    inc edx
    jmp .Lwalk
.Lliteral:
    cmp eax, [rsp+G_COUNT]             /* all stored suffixes checked here */
    jae .Lfail
    mov [rsp+G_STACK+rdx], al
    inc edx
    sub [rsp+G_LEFT], edx              /* reject excess before any write */
    jb .Lfail
    mov [rsp+G_HEAD], al
    cmp r14d, -1
    je .Lremember
    cmp r13d, 4096                     /* frozen until an explicit clear */
    je .Lremember
    mov [rsp+G_PREFIX+r13*2], r14w
    mov [rsp+G_SUFFIX+r13], al
    inc r13d
    cmp r13d, r11d
    jbe .Lremember
    cmp ecx, 12
    je .Lremember
    inc ecx
    lea r11d, [r11+r11+1]
.Lremember:
    mov r14d, ebp
.Lpixel:
    dec edx
    movzx eax, byte ptr [rsp+G_STACK+rdx]
    mov eax, [rsp+G_RGBA+rax*4]
    mov [rdi], eax
    add rdi, 4
    dec r15d
    jz .Lrow_end
.Lcontinue:
    test edx, edx
    jne .Lpixel
    jmp .Lread

.Lrow_end:
    mov eax, [rsp+G_Y]
    add eax, [rsp+G_STEP]
    cmp eax, [rsp+G_FH]
    jb .Lrow
.Lnext_pass:
    /* Interlaced starts/strides = 0/8, 4/8, 2/4, 1/2. Skip any
     * empty passes in short images. Non-interlaced starts with PASS=0. */
    mov eax, [rsp+G_PASS]
    test eax, eax
    jz .Lread                          /* G_LEFT now zero */
    shr dword ptr [rsp+G_PASS], 1
    lea ebx, [rax+rax]
    mov [rsp+G_STEP], ebx
    cmp eax, [rsp+G_FH]
    jae .Lnext_pass
.Lrow:
    mov [rsp+G_Y], eax
    imul eax, [rsp+G_WIDTH]
    mov rdi, [rsp+G_ORIGIN]
    lea rdi, [rdi+rax*4]
    mov r15d, [rsp+G_FW]
    jmp .Lcontinue

.Leoi:
    cmp dword ptr [rsp+G_LEFT], 0
    jne .Lfail
    cmp rsi, [rsp+G_END]               /* only final partial byte may pad */
    jne .Lfail
    mov eax, 1
    jmp .Lreturn
.Lfail:
    xor eax, eax
.Lreturn:
    add rsp, G_SIZE
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.size aed_gif_rgba, .-aed_gif_rgba

.section .note.GNU-stack,"",@progbits
