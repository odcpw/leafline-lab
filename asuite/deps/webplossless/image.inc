/* VP8L spatial distance code, packed as y : (8 - x) nibbles. */
.section .rodata
.Lplane:
    .byte 0x18,0x07,0x17,0x19,0x28,0x06,0x27,0x29
    .byte 0x16,0x1a,0x26,0x2a,0x38,0x05,0x37,0x39
    .byte 0x15,0x1b,0x36,0x3a,0x25,0x2b,0x48,0x04
    .byte 0x47,0x49,0x14,0x1c,0x35,0x3b,0x46,0x4a
    .byte 0x24,0x2c,0x58,0x45,0x4b,0x34,0x3c,0x03
    .byte 0x57,0x59,0x13,0x1d,0x56,0x5a,0x23,0x2d
    .byte 0x44,0x4c,0x55,0x5b,0x33,0x3d,0x68,0x02
    .byte 0x67,0x69,0x12,0x1e,0x66,0x6a,0x22,0x2e
    .byte 0x54,0x5c,0x43,0x4d,0x65,0x6b,0x32,0x3e
    .byte 0x78,0x01,0x77,0x79,0x53,0x5d,0x11,0x1f
    .byte 0x64,0x6c,0x42,0x4e,0x76,0x7a,0x21,0x2f
    .byte 0x75,0x7b,0x31,0x3f,0x63,0x6d,0x52,0x5e
    .byte 0x00,0x74,0x7c,0x41,0x4f,0x10,0x20,0x62
    .byte 0x6e,0x30,0x73,0x7d,0x51,0x5f,0x40,0x72
    .byte 0x7e,0x61,0x6f,0x50,0x71,0x7f,0x60,0x70
.text

/* Frame (rbp). */
.equ IW,        0
.equ IH,        4
.equ MAIN_IMG,  8
.equ NPIX,     12
.equ MARKER,   16
.equ META,     24
.equ META_W,   32
.equ META_LOG, 36
.equ GROUPS,   40
.equ NUM_GRP,  48
.equ GRP_SIZE, 52
.equ CACHE_N,  56
.equ CACHE_SH, 60
.equ BOFF,     64
.equ AOFF,     68
.equ DOFF,     72
.equ GOFF,     76

/* Per-tile code group. Red is always at +0. Fast table storage is
 * 512+4*symbols bytes per alphabet; compact is round16(32+symbols/2).
 * The compact representation covers the full 16-bit group space even
 * for maximum-size color caches, in at most 109 MiB of group storage. */
#ifndef VP8L_FAST_GROUPS
#define VP8L_FAST_GROUPS 4096
#endif
.equ GBASE, 6912                        /* plus 4*cache_entries */
.section .rodata
.Lfast_offsets:    .long 1536,3072,4608,5280
.Lcompact_offsets: .long 160,320,480,544
.text

.macro alphabet offset
    mov edi, [rbp+\offset]
    add rdi, r13
.endm

/* edi width, esi height, edx main flag, ecx minimum buffer pixels.
 * Returns packed ARGB words. All dimensions bounded by the source frame. */
.Limage:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 80
    mov rbp, rsp
    mov [rbp+IW], edi
    mov [rbp+IH], esi
    mov [rbp+MAIN_IMG], edx
    imul edi, esi
    mov [rbp+NPIX], edi
    cmp edi, ecx
    cmovb edi, ecx
    shl edi, 2
    call .Lalloc
    mov r12, rax
    mov rax, [r15+BLOCKS]
    mov [rbp+MARKER], rax
    mov qword ptr [rbp+META], 0
    mov dword ptr [rbp+NUM_GRP], 1
    mov dword ptr [rbp+GRP_SIZE], GBASE
    mov dword ptr [rbp+CACHE_N], 0
    xor r14d, r14d
    mov ecx, 1
    call .Lbits
    test eax, eax
    jz .Lmeta_start
    mov ecx, 4
    call .Lbits
    test eax, eax
    jz .Lfail
    cmp eax, 11
    ja .Lfail
    mov ecx, eax
    mov eax, 32
    sub eax, ecx
    mov [rbp+CACHE_SH], eax
    mov edi, 1
    shl edi, cl
    mov [rbp+CACHE_N], edi
    shl edi, 2
    add [rbp+GRP_SIZE], edi
    call .Lalloc
    mov r14, rax
.Lmeta_start:
    cmp dword ptr [rbp+MAIN_IMG], 0
    je .Lgroups_start
    mov ecx, 1
    call .Lbits
    test eax, eax
    jz .Lgroups_start
    mov ecx, 3
    call .Lbits
    lea ecx, [rax+2]
    mov [rbp+META_LOG], ecx
    mov edi, [rbp+IW]
    mov esi, [rbp+IH]
    dec edi
    dec esi
    shr edi, cl
    shr esi, cl
    inc edi
    inc esi
    mov [rbp+META_W], edi
    mov ebx, edi
    imul ebx, esi
    xor ecx, ecx
    xor edx, edx
    call .Limage
    mov [rbp+META], rax
    xor ecx, ecx
    xor esi, esi
.Lscan_groups:
    movzx edx, word ptr [rax+rcx*4+1]     /* group number = green + red*256 */
    cmp edx, esi
    cmova esi, edx
    mov [rax+rcx*4], edx
    inc ecx
    cmp ecx, ebx
    jb .Lscan_groups
    inc esi
    mov [rbp+NUM_GRP], esi
.Lgroups_start:
    mov edi, [rbp+NUM_GRP]
    imul eax, edi, 20                     /* at least five 4-bit simple codes */
    add rax, [r15+POS]
    cmp rax, [r15+NBITS]
    ja .Lfail
    movdqu xmm0, [rip+.Lfast_offsets]
    cmp edi, VP8L_FAST_GROUPS
    jbe .Lgroup_alloc
    mov eax, [rbp+CACHE_N]
    shr eax, 1
    add eax, 716+15
    and eax, -16
    mov [rbp+GRP_SIZE], eax
    movdqu xmm0, [rip+.Lcompact_offsets]
.Lgroup_alloc:
    movdqu [rbp+BOFF], xmm0
    imul edi, [rbp+GRP_SIZE]
    call .Lalloc
    cmp dword ptr [rbp+NUM_GRP], VP8L_FAST_GROUPS
    jbe .Lgroup_init
    inc rax                              /* pointer bit zero tags compact trees */
.Lgroup_init:
    mov [rbp+GROUPS], rax
    mov r13, rax
    xor ebx, ebx
.Lgroup:
    alphabet GOFF
    mov esi, [rbp+CACHE_N]
    add esi, 280
    call .Lread_code
    mov rdi, r13
    mov esi, 256
    call .Lread_code
    alphabet BOFF
    mov esi, 256
    call .Lread_code
    alphabet AOFF
    mov esi, 256
    call .Lread_code
    alphabet DOFF
    mov esi, 40
    call .Lread_code
    mov eax, [rbp+GRP_SIZE]
    add r13, rax
    inc ebx
    cmp ebx, [rbp+NUM_GRP]
    jb .Lgroup
    mov r13, [rbp+GROUPS]
    xor ebx, ebx
.Ltoken:
    mov rdi, [rbp+META]
    test rdi, rdi
    jz .Lgreen_symbol
    mov eax, ebx
    xor edx, edx
    div dword ptr [rbp+IW]
    mov ecx, [rbp+META_LOG]
    shr eax, cl
    shr edx, cl
    imul eax, [rbp+META_W]
    add eax, edx
    mov r13d, [rdi+rax*4]
    imul r13d, [rbp+GRP_SIZE]
    add r13, [rbp+GROUPS]
.Lgreen_symbol:
    alphabet GOFF
    call .Lsym
    cmp eax, 256
    jae .Lnonliteral
    shl eax, 8
    mov r10d, eax
    mov rdi, r13
    call .Lsym
    shl eax, 16
    or r10d, eax
    alphabet BOFF
    call .Lsym
    or r10d, eax
    alphabet AOFF
    call .Lsym
    shl eax, 24
    or eax, r10d
    jmp .Lone_pixel
.Lnonliteral:
    cmp eax, 280
    jb .Lcopy
    /* The green alphabet ends at 279+cache_n; no other index possible. */
    mov eax, [r14+rax*4-1120]
.Lone_pixel:
    mov r10d, 1
    jmp .Lstore_pixel
.Lcopy:
    sub eax, 256
    call .Lexpand
    mov r10d, eax
    add eax, ebx
    cmp eax, [rbp+NPIX]
    ja .Lfail
    alphabet DOFF
    call .Lsym
    call .Lexpand
    cmp eax, 120
    ja .Llinear_distance
    lea rcx, [rip+.Lplane]
    movzx eax, byte ptr [rcx+rax-1]
    mov edx, eax
    and edx, 15
    shr eax, 4
    imul eax, [rbp+IW]
    add eax, 8
    sub eax, edx
    mov edx, 1
    cmovle eax, edx
    jmp .Ldistance
.Llinear_distance:
    sub eax, 120
.Ldistance:
    mov r9d, ebx
    sub r9d, eax
    jb .Lfail
.Lcopy_pixel:
    mov eax, [r12+r9*4]
    inc r9d
.Lstore_pixel:
    mov [r12+rbx*4], eax
    inc ebx
    test r14, r14
    jz .Lnext_pixel
    imul edx, eax, 0x1e35a7bd
    mov ecx, [rbp+CACHE_SH]
    shr edx, cl
    mov [r14+rdx*4], eax
.Lnext_pixel:
    dec r10d
    jnz .Lcopy_pixel
    cmp ebx, [rbp+NPIX]
    jb .Ltoken
    mov rdi, [rbp+MARKER]
    call .Lrelease
    mov rax, r12
    add rsp, 80
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
