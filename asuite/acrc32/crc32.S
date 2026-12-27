/* ZIP / IEEE CRC-32, SysV x86-64. No CRC32 instruction: that uses CRC-32C. */
.intel_syntax noprefix
.text

/* Fold one 128-bit accumulator into a newer one. In stream order the
 * low qword is the high half of the polynomial. See .Lk16 below. */
.macro fold src, dst, k
    movdqa     xmm8, \src
    pclmulqdq  xmm8, \k, 0x00
    pclmulqdq  \src, \k, 0x11
    pxor       \dst, xmm8
    pxor       \dst, \src
.endm

/* Two independent folds per YMM. Keep the incoming bytes off the multiply
 * dependency chain and use the AVX memory xor for unaligned input. */
.macro pair_mem i, k
    vpclmulqdq ymm8, ymm\i, \k, 0x00
    vpclmulqdq ymm\i, ymm\i, \k, 0x11
    vpxor      ymm8, ymm8, YMMWORD PTR [rsi + 32*\i]
    vpxor      ymm\i, ymm\i, ymm8
.endm
.macro pair_join older, newer, k
    vpclmulqdq ymm8, \older, \k, 0x00
    vpclmulqdq \older, \older, \k, 0x11
    vpxor      ymm8, ymm8, \newer
    vpxor      \older, \older, ymm8
.endm

/* Interleave two YMM pairs per cache line in the steady-state loop. */
.macro line a, b, offset
    vpclmulqdq ymm8, \a, ymm15, 0x00
    vpclmulqdq \a, \a, ymm15, 0x11
    vpclmulqdq ymm9, \b, ymm15, 0x00
    vpclmulqdq \b, \b, ymm15, 0x11
    vpxor      ymm8, ymm8, YMMWORD PTR [rsi + \offset]
    vpxor      ymm9, ymm9, YMMWORD PTR [rsi + \offset + 32]
    vpxor      \a, \a, ymm8
    vpxor      \b, \b, ymm9
.endm

/* uint32_t az_crc32(uint32_t seed, const void *data, size_t n) */
.p2align 5
.globl az_crc32
.type az_crc32,@function
az_crc32:
    .cfi_startproc
    test       rsi, rsi
    jz         .Lnull
    mov        eax, edi
    not        eax
    cmp        rdx, 4
    jb         .Ltiny
#ifdef ACRC32_SCALAR
    jmp        .Lscalar
#else
    mov        ecx, DWORD PTR [rip + .Lengine]
#endif
.Lselected:
    cmp        ecx, 3
    jb         .Lless
    cmp        rdx, 128
    jb         .Lxmm

    /* Eight pairs at a 256-byte stride. Each horizontal merge halves
     * that stride and can absorb another group of the same width. */
    vmovd      xmm0, eax
    cmp        rdx, 32768
    jb         .Lstart
    test       sil, 31
    jnz        .Lalign_head
.Lstart:
    vpxor      ymm0, ymm0, YMMWORD PTR [rsi]
    vmovdqu    ymm1, YMMWORD PTR [rsi + 32]
.Lpair2:
    vmovdqu    ymm2, YMMWORD PTR [rsi + 64]
    vmovdqu    ymm3, YMMWORD PTR [rsi + 96]
    cmp        rdx, 256
    jb         .Lfour_pairs
    vmovdqu    ymm4, YMMWORD PTR [rsi + 128]
    vmovdqu    ymm5, YMMWORD PTR [rsi + 160]
    vmovdqu    ymm6, YMMWORD PTR [rsi + 192]
    vmovdqu    ymm7, YMMWORD PTR [rsi + 224]
    add        rsi, 256
    /* Precharge one iteration: only the low byte of the remaining
     * count matters on exit. Center the base for disp8 addressing. */
    sub        rdx, 512
    jb         .Lmerge_eight
    vbroadcasti128 ymm15, XMMWORD PTR [rip + .Lk256]
    sub        rsi, -128
    .p2align 6
.Lwide_loop:
    line       ymm0, ymm1, -128
    line       ymm2, ymm3, -64
    line       ymm4, ymm5, 0
    line       ymm6, ymm7, 64
    add        rsi, 256
    sub        rdx, 256
    jae        .Lwide_loop
    add        rsi, -128
.Lmerge_eight:
    vbroadcasti128 ymm14, XMMWORD PTR [rip + .Lk128]
    pair_join  ymm0, ymm4, ymm14
    pair_join  ymm1, ymm5, ymm14
    pair_join  ymm2, ymm6, ymm14
    pair_join  ymm3, ymm7, ymm14
    test       dl, 128
    jz         .Lmerge_four
    .irp i,0,1,2,3
        pair_mem \i, ymm14
    .endr
.Lfour_pairs:
    sub        rsi, -128
.Lmerge_four:
    vbroadcasti128 ymm13, XMMWORD PTR [rip + .Lk64]
    pair_join  ymm0, ymm2, ymm13
    pair_join  ymm1, ymm3, ymm13
    test       dl, 64
    jz         .Lmerge_two
    pair_mem   0, ymm13
    pair_mem   1, ymm13
    add        rsi, 64
.Lmerge_two:
    vbroadcasti128 ymm12, XMMWORD PTR [rip + .Lk32]
    pair_join  ymm0, ymm1, ymm12
    test       dl, 32
    jz         .Lmerge_one
    pair_mem   0, ymm12
    add        rsi, 32
.Lmerge_one:
    vmovdqa    xmm15, XMMWORD PTR [rip + .Lk16]
    vextracti128 xmm1, ymm0, 1
    vpclmulqdq xmm8, xmm0, xmm15, 0x00
    vpclmulqdq xmm0, xmm0, xmm15, 0x11
    vpxor      xmm1, xmm1, xmm8
    vpxor      xmm1, xmm1, xmm0
    vzeroupper
    and        edx, 31
    jmp        .Llast_blocks

    /* Long unaligned buffers: prepend up to 31 zero bytes in registers
     * after XORing the seed. The first two YMM pairs absorb the padding;
     * all subsequent 32-byte loads are aligned. No read before data. */
.Lalign_head:
    mov        ecx, esi
    neg        ecx
    and        ecx, 15
    lea        r8, [rip + .Lsplit]
    vmovdqu    xmm3, XMMWORD PTR [r8 + rcx]
    vpxor      xmm0, xmm0, XMMWORD PTR [rsi]
    add        rsi, rcx
    sub        rdx, rcx
    vpshufb    xmm1, xmm0, xmm3
    vpblendvb  xmm1, xmm1, XMMWORD PTR [rsi], xmm3
    vpxor      xmm3, xmm3, XMMWORD PTR [rip + .Ltoggle]
    vpshufb    xmm0, xmm0, xmm3
    test       sil, 16
    jz         .Lalign_pair
    vinserti128 ymm0, ymm0, xmm1, 1
    add        rsi, 16
    sub        rdx, 16
    vmovdqa    ymm1, YMMWORD PTR [rsi]
    jmp        .Lresume
.Lalign_pair:
    vpxor      xmm2, xmm2, xmm2
    vinserti128 ymm0, ymm2, xmm0, 1
    vinserti128 ymm1, ymm1, XMMWORD PTR [rsi+16], 1
.Lresume:
    /* Virtual start includes padding. Next load is at offset 64. */
    sub        rsi, 32
    add        rdx, 32
    jmp        .Lpair2

.Lless:
    test       ecx, ecx
    jz         .Ldetect
    cmp        ecx, 1
    je         .Lscalar

    /* Short messages, or machines with PCLMUL but not VPCLMUL. */
    .p2align 4
.Lxmm:
    movd       xmm0, eax
    cmp        rdx, 16
    jb         .Lshort
    movdqu     xmm1, XMMWORD PTR [rsi]
    pxor       xmm1, xmm0
    movdqa     xmm15, XMMWORD PTR [rip + .Lk16]
    add        rsi, 16
    sub        rdx, 16
    cmp        rdx, 48
    jb         .Llast_blocks
    movdqu     xmm2, XMMWORD PTR [rsi]
    movdqu     xmm3, XMMWORD PTR [rsi + 16]
    movdqu     xmm4, XMMWORD PTR [rsi + 32]
    add        rsi, 48
    sub        rdx, 48
    cmp        rdx, 64
    jb         .Lmerge_xmm
    movdqa     xmm14, XMMWORD PTR [rip + .Lk64]
    .p2align 5
.Lxmm_loop:
    .irp i,1,2,3,4
        movdqu     xmm9, XMMWORD PTR [rsi + 16*(\i-1)]
        fold       xmm\i, xmm9, xmm14
        movdqa     xmm\i, xmm9
    .endr
    add        rsi, 64
    sub        rdx, 64
    cmp        rdx, 64
    jae        .Lxmm_loop
.Lmerge_xmm:
    movdqa     xmm13, XMMWORD PTR [rip + .Lk48]
    movdqa     xmm12, XMMWORD PTR [rip + .Lk32]
    fold       xmm1, xmm4, xmm13
    fold       xmm2, xmm4, xmm12
    fold       xmm3, xmm4, xmm15
    movdqa     xmm1, xmm4
.Llast_blocks:
    cmp        edx, 16
    jb         .Lfragment
    movdqu     xmm2, XMMWORD PTR [rsi]
    fold       xmm1, xmm2, xmm15
    movdqa     xmm1, xmm2
    add        rsi, 16
    sub        edx, 16
    jmp        .Llast_blocks
.Lfragment:
    test       edx, edx
    jz         .Lreduce128
    /* r=1..15. Split [accumulator : r new bytes] into r bytes padded
     * on the left, followed by the last 16 bytes. The memory operand
     * overlaps data already consumed; only its final r bytes are used. */
    lea        rax, [rip + .Lsplit]
    movdqu     xmm0, XMMWORD PTR [rax + rdx]
    movdqu     xmm3, XMMWORD PTR [rsi + rdx - 16]
    movdqa     xmm2, xmm1
    pshufb     xmm2, xmm0
    pblendvb   xmm2, xmm3, xmm0
    pxor       xmm0, XMMWORD PTR [rip + .Ltoggle]
    pshufb     xmm1, xmm0
    fold       xmm1, xmm2, xmm15
    movdqa     xmm1, xmm2

    /* Let the accumulator be A*x^64+B. We want its remainder after
     * appending 32 zero bits. First form R=A*(x^96 mod G)+B*x^32,
     * a polynomial of at most 96 bits, reflected in the low 12 bytes. */
.Lreduce128:
    movdqa     xmm2, xmm1
    pclmulqdq  xmm1, xmm15, 0x10
    psrldq     xmm2, 8
    pxor       xmm1, xmm2
.Lreduce96:
    /* For H=floor(R/x^32), quotient=floor(H*floor(x^96/G)/x^64).
     * The low bit of the 65-bit reciprocal cannot affect that quotient.
     * In reflected order this takes the low 64 bits of the first CLMUL;
     * the remainder is dword 2 after quotient*G is cancelled from R. */
    movdqa     xmm2, xmm1
    movdqa     xmm3, XMMWORD PTR [rip + .Ldivide]
    pclmulqdq  xmm1, xmm3, 0x00
    pclmulqdq  xmm1, xmm3, 0x10
    pxor       xmm1, xmm2
    pextrd     eax, xmm1, 2
    not        eax
    ret

.Lshort:
    /* Two overlapping reads suffice for 4..7 and 8..15. Shuffle the
     * seed-xored prefix and unique suffix, prepending zero bytes. */
    lea        rax, [rip + .Lpad - 4*16]
    mov        ecx, edx
    shl        ecx, 4
    cmp        edx, 8
    jb         .Lunder8
    movq       xmm1, QWORD PTR [rsi]
    pinsrq     xmm1, QWORD PTR [rsi + rdx - 8], 1
    pxor       xmm1, xmm0
    pshufb     xmm1, XMMWORD PTR [rax + rcx]
    movdqa     xmm15, XMMWORD PTR [rip + .Lk16]
    jmp        .Lreduce128
.Lunder8:
    movd       xmm1, DWORD PTR [rsi]
    pinsrd     xmm1, DWORD PTR [rsi + rdx - 4], 1
    pxor       xmm1, xmm0
    pshufb     xmm1, XMMWORD PTR [rax + rcx]
    jmp        .Lreduce96

    /* Benign racing probes all compute the same immutable engine number.
     * Publish it with one naturally aligned store; no locks or calls. */
.Ldetect:
    push       rbx
    .cfi_adjust_cfa_offset 8
    .cfi_offset rbx,-16
    mov        r8, rdx
    mov        r9d, 1
    xor        eax, eax
    cpuid
    mov        r10d, eax
    mov        eax, 1
    cpuid
    mov        eax, ecx
    and        eax, 0x80202             /* SSE4.1, SSSE3, PCLMULQDQ */
    cmp        eax, 0x80202
    jne        .Lpublish
    inc        r9d
    cmp        r10d, 7
    jb         .Lpublish
    and        ecx, 0x1c000000          /* XSAVE, OSXSAVE, AVX */
    cmp        ecx, 0x1c000000
    jne        .Lpublish
    xor        ecx, ecx
    xgetbv
    and        eax, 6
    cmp        eax, 6                  /* XCR0 enables XMM and YMM state */
    jne        .Lpublish
    mov        eax, 7
    xor        ecx, ecx
    cpuid
    test       ebx, 1<<5               /* AVX2 */
    jz         .Lpublish
    test       ecx, 1<<10              /* VPCLMULQDQ */
    jz         .Lpublish
    inc        r9d
.Lpublish:
    mov        DWORD PTR [rip + .Lengine], r9d
    mov        ecx, r9d
    mov        rdx, r8
    mov        eax, edi
    not        eax
    pop        rbx
    .cfi_restore rbx
    .cfi_adjust_cfa_offset -8
    jmp        .Lselected
    .cfi_endproc
.size az_crc32,.-az_crc32

/* Four table lookups from ecx. Run the independent words first, so the
 * carried state only waits on the last group of lookups in each slice. */
.macro word base, init=0
    movzx      edx, cl
    movzx      edi, ch
    shr        ecx, 16
    .if \init
        mov    r10d, DWORD PTR [r9 + rdx*4 + (\base+3)*1024]
        mov    r11d, DWORD PTR [r9 + rdi*4 + (\base+2)*1024]
    .else
        xor    r10d, DWORD PTR [r9 + rdx*4 + (\base+3)*1024]
        xor    r11d, DWORD PTR [r9 + rdi*4 + (\base+2)*1024]
    .endif
    movzx      edx, cl
    shr        ecx, 8
    xor        r10d, DWORD PTR [r9 + rdx*4 + (\base+1)*1024]
    xor        r11d, DWORD PTR [r9 + rcx*4 + (\base)*1024]
.endm

.p2align 5
.globl az_crc32_scalar
.type az_crc32_scalar,@function
az_crc32_scalar:
    .cfi_startproc
    test       rsi, rsi
    jz         .Lnull
    mov        eax, edi
    not        eax
.Lscalar:
    mov        r8, rdx
    lea        r9, [rip + .Ltable]
    cmp        r8, 16
    jb         .Lunder16
    .p2align 5
.Lby16:
    mov        ecx, DWORD PTR [rsi + 12]
    word       0, 1
    mov        ecx, DWORD PTR [rsi + 8]
    word       4
    mov        ecx, DWORD PTR [rsi + 4]
    word       8
    xor        eax, DWORD PTR [rsi]
    mov        ecx, eax
    word       12
    mov        eax, r10d
    xor        eax, r11d
    add        rsi, 16
    sub        r8, 16
    cmp        r8, 16
    jae        .Lby16
.Lunder16:
    test       r8b, 8
    jz         .Lscalar4
    mov        ecx, DWORD PTR [rsi + 4]
    word       0, 1
    xor        eax, DWORD PTR [rsi]
    mov        ecx, eax
    word       4
    mov        eax, r10d
    xor        eax, r11d
    add        rsi, 8
.Lscalar4:
    test       r8b, 4
    jz         .Lscalar3
    xor        eax, DWORD PTR [rsi]
    mov        ecx, eax
    word       0, 1
    mov        eax, r10d
    xor        eax, r11d
    add        rsi, 4
    jmp        .Lscalar3
.Ltiny:
    mov        r8d, edx
    lea        r9, [rip + .Ltable]
.Lscalar3:
    and        r8d, 3
    jz         .Lreturn
.Lbyte:
    xor        al, BYTE PTR [rsi]
    movzx      ecx, al
    shr        eax, 8
    xor        eax, DWORD PTR [r9 + rcx*4]
    inc        rsi
    dec        r8d
    jnz        .Lbyte
.Lreturn:
    not        eax
    ret
.Lnull:
    xor        eax, eax
    ret
    .cfi_endproc
.size az_crc32_scalar,.-az_crc32_scalar

.bss
.p2align 2
.Lengine: .zero 4

.section .rodata
.p2align 6
/* G=x^32+0x04c11db7. A 64-by-33 bit product has 96 reflected bits.
 * To interpret that as a reflected 128-bit result adds 32 powers of x.
 * Thus a D-bit stride takes x^(D+32) and x^(D-32), reduced modulo G
 * and reversed over 33 bits. Generate them with the bit recurrence. */
.macro power n
    .set .Lc, 0x80000000
    .rept \n
        .set .Lc, (.Lc >> 1) ^ ((-(.Lc & 1)) & 0xedb88320)
    .endr
    .quad .Lc << 1
.endm
.macro stride bytes
.Lk\bytes:
    power (8*\bytes+32)
    power (8*\bytes-32)
.endm
stride 16
.Ldivide:
    .quad 0xb4e5b025f7011641, 0x1db710641
stride 32
stride 48
stride 64
stride 128
stride 256
.Ltoggle:
    .fill 16, 1, 0x80
.Lsplit:
    .byte 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15
    .byte 128,129,130,131,132,133,134,135,136,137,138,139,140,141,142,143
.Lpad:
    .irp width,4,8
        .set .Ln, \width
        .rept \width
            .set .Lpos, 0
            .rept 16
                .set .Lindex, .Lpos + .Ln - 2*\width
                .if .Lindex < 0 || .Lpos >= 2*\width
                    .byte 128
                .elseif .Lindex < \width
                    .byte .Lindex
                .else
                    .byte .Lpos
                .endif
                .set .Lpos, .Lpos+1
            .endr
            .set .Ln, .Ln+1
        .endr
    .endr

/* Slicing-by-16: table j includes another j zero bytes after the index. */
.p2align 6
.Ltable:
    .set .Lj, 0
    .rept 16
        .set .Li, 0
        .rept 256
            .set .Lc, .Li
            .rept 8*(.Lj+1)
                .set .Lc, (.Lc >> 1) ^ ((-(.Lc & 1)) & 0xedb88320)
            .endr
            .long .Lc
            .set .Li, .Li+1
        .endr
        .set .Lj, .Lj+1
    .endr

.section .note.GNU-stack,"",@progbits
