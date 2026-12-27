/* Private read state. Dword fields except for the IDAT byte count and
 * trailing arrays. Palette entries hold R,G,B,A in memory order. */
.equ C_w, 0
.equ C_h, 4
.equ C_type, 8
.equ C_depth, 12
.equ C_bits, 16
.equ C_bpp, 20
.equ C_start, 24
.equ C_end, 28
.equ C_plte, 32
.equ C_trns, 36
.equ C_red, 40
.equ C_green, 44
.equ C_blue, 48
.equ C_gamma, 52
.equ C_srgb, 56
.equ C_state, 60
.equ C_zlen, 64
.equ C_out, 72
.equ C_linear_copy, 76
.equ C_sbit, 80
.equ C_chrm, 84
.equ C_pal, 96
.equ C_lut, C_pal+1024
.equ C_data, C_lut+65536

.section .rodata
.Lchannels: .byte 1,0,3,1,2,0,4
.Lprimaries: .long 31270,32900,64000,33000,30000,60000,15000,6000
.text
.globl png_image_begin_read_from_memory
.type png_image_begin_read_from_memory,@function
png_image_begin_read_from_memory:
    test rdi, rdi
    jz .Lzero
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    xor ebx, ebx
    cmp dword ptr [rdi+I_version], 1
    jne .Lb_args
    cmp qword ptr [rdi], 0
    jne .Lb_args
    test rsi, rsi
    jz .Lb_args
    cmp rdx, 57
    jb .Lb_invalid
    cmp rdx, MAX_FILE
    ja .Lb_invalid
    add rdx, rsi
    jc .Lb_invalid
    mov rax, SIGNATURE
    cmp qword ptr [rsi], rax
    jne .Lb_invalid
    mov rax, 0x524448490d000000             /* length 13, IHDR */
    cmp [rsi+8], rax
    jne .Lb_invalid
    lea rsi, [r13+12]
    mov edx, 17
    xor edi, edi
    call az_crc32@PLT
    bswap eax
    cmp [r13+29], eax
    jne .Lb_crc
    mov edi, 1
    lea rsi, [r14+C_data]
    call calloc@PLT
    test rax, rax
    jz .Lb_alloc
    mov rbx, rax
    mov eax, [r13+16]
    mov edx, [r13+20]
    bswap eax
    bswap edx
    lea ecx, [rax-1]
    cmp ecx, MAX_EDGE-1
    ja .Lb_invalid
    lea ecx, [rdx-1]
    cmp ecx, MAX_EDGE-1
    ja .Lb_invalid
    mov [rbx+C_w], eax
    mov [rbx+C_h], edx
    imul eax, edx
    cmp eax, MAX_PIXELS
    ja .Lb_invalid
    cmp word ptr [r13+26], 0                /* compression and filter method */
    jne .Lb_invalid
    movzx edx, byte ptr [r13+28]
    cmp edx, 1
    ja .Lb_invalid
    mov eax, 7
    sub eax, edx
    mov [rbx+C_end], eax
    neg edx
    not edx
    and edx, 7
    mov [rbx+C_start], edx                   /* Adam7 0..6, normal 7..7 */
    movzx ecx, byte ptr [r13+25]
    cmp ecx, 6
    ja .Lb_invalid
    mov [rbx+C_type], ecx
    lea rax, [rip+.Lchannels]
    movzx eax, byte ptr [rax+rcx]
    test eax, eax
    jz .Lb_invalid
    movzx edx, byte ptr [r13+24]
    mov [rbx+C_depth], edx
    lea esi, [rdx-1]
    cmp esi, 15
    ja .Lb_invalid
    test esi, edx
    jnz .Lb_invalid
    cmp edx, 8
    je .Lb_depth_ok
    jb .Lb_packed
    cmp ecx, 3
    je .Lb_invalid
    jmp .Lb_depth_ok
.Lb_packed:
    cmp eax, 1
    jne .Lb_invalid
.Lb_depth_ok:
    imul eax, edx
    mov [rbx+C_bits], eax
    add eax, 7
    shr eax, 3
    mov [rbx+C_bpp], eax
    add r13, 33
    sub r14, 33

/* Check entire chunk extent before looking at type, payload or CRC. */
.Lb_next:
    sub r14, 12
    jb .Lb_invalid
    mov r15d, [r13]
    bswap r15d
    sub r14, r15
    jb .Lb_invalid
    lea rsi, [r13+4]
    lea rdx, [r15+4]
    xor edi, edi
    call az_crc32@PLT
    bswap eax
    cmp [r13+r15+8], eax
    jne .Lb_crc
    mov eax, [r13+4]
    cmp eax, K_IDAT
    je .Lb_idat
    cmp eax, K_IEND
    je .Lb_iend
    cmp dword ptr [rbx+C_state], 0
    je .Lb_before
    mov dword ptr [rbx+C_state], 2           /* no more IDATs permitted */
    jmp .Lb_other
.Lb_before:
    cmp eax, K_PLTE
    je .Lb_plte
    cmp eax, K_tRNS
    je .Lb_trns
    cmp eax, K_gAMA
    je .Lb_gamma
    cmp eax, K_sRGB
    je .Lb_srgb
    cmp eax, K_sBIT
    je .Lb_sbit
    cmp eax, K_cHRM
    je .Lb_chrm
.Lb_other:
    test al, 32                            /* reject unknown critical chunks */
    jz .Lb_invalid
    cmp eax, K_tRNS
    je .Lb_invalid
    cmp eax, K_gAMA
    je .Lb_invalid
    cmp eax, K_sRGB
    je .Lb_invalid
    cmp eax, K_sBIT
    je .Lb_invalid
    cmp eax, K_cHRM
    je .Lb_invalid
    test eax, 0x200000                      /* reserved type bit */
    jnz .Lb_invalid
    mov ecx, 4
.Lb_letters:
    mov edx, eax
    and edx, 0xdf
    sub edx, 'A'
    cmp edx, 25
    ja .Lb_invalid
    shr eax, 8
    dec ecx
    jnz .Lb_letters
.Lb_advance:
    lea r13, [r13+r15+12]
    jmp .Lb_next

.Lb_idat:
    cmp dword ptr [rbx+C_state], 2
    je .Lb_invalid
    mov dword ptr [rbx+C_state], 1
    mov rdi, [rbx+C_zlen]
    lea rdi, [rbx+rdi+C_data]
    add [rbx+C_zlen], r15
    lea rsi, [r13+8]
    mov rdx, r15
    call memcpy@PLT
    jmp .Lb_advance

.Lb_sbit:
    cmp dword ptr [rbx+C_plte], 0
    jne .Lb_invalid
    cmp dword ptr [rbx+C_sbit], 0
    jne .Lb_invalid
    mov eax, [rbx+C_type]
    mov edx, [rbx+C_depth]
    cmp eax, 3
    jne 1f
    mov eax, 2                            /* indexed: RGB precision in PLTE */
    mov edx, 8
1:  lea rdi, [rip+.Lchannels]
    movzx ecx, byte ptr [rdi+rax]
    cmp ecx, r15d
    jne .Lb_invalid
    shr eax, 2                            /* number of alpha samples */
    sub ecx, eax
    xor esi, esi
    xor edi, edi
.Lb_significance:
    movzx eax, byte ptr [r13+rsi+8]
    test eax, eax
    jz .Lb_invalid
    cmp eax, edx
    ja .Lb_invalid
    cmp esi, ecx
    jae 2f
    cmp edi, eax
    cmovb edi, eax                        /* max precision, ignoring alpha */
2:  inc esi
    cmp esi, r15d
    jb .Lb_significance
    mov [rbx+C_sbit], edi
    jmp .Lb_advance

.Lb_chrm:
    cmp dword ptr [rbx+C_plte], 0
    jne .Lb_invalid
    cmp dword ptr [rbx+C_chrm], 0
    jne .Lb_invalid
    cmp r15d, 32
    jne .Lb_invalid
    mov edx, 1                            /* seen, nominal sRGB primaries */
    lea rdi, [rip+.Lprimaries]
    xor ecx, ecx
1:  mov eax, [r13+rcx+8]
    bswap eax
    sub eax, [rdi+rcx]
    add eax, 1000
    cmp eax, 2000
    jbe 2f
    mov edx, 3                            /* deviates by over 0.01 */
2:  add ecx, 4
    cmp ecx, 32
    jb 1b
    mov [rbx+C_chrm], edx
    jmp .Lb_advance

.Lb_gamma:
    cmp r15d, 4
    jne .Lb_invalid
    cmp dword ptr [rbx+C_plte], 0
    jne .Lb_invalid
    cmp dword ptr [rbx+C_gamma], 0
    jne .Lb_invalid
    mov eax, [r13+8]
    bswap eax
    test eax, eax
    jle .Lb_invalid
    mov [rbx+C_gamma], eax
    jmp .Lb_advance
.Lb_srgb:
    cmp r15d, 1
    jne .Lb_invalid
    cmp dword ptr [rbx+C_plte], 0
    jne .Lb_invalid
    cmp dword ptr [rbx+C_srgb], 0
    jne .Lb_invalid
    cmp byte ptr [r13+8], 3
    ja .Lb_invalid
    mov dword ptr [rbx+C_srgb], 1
    jmp .Lb_advance

.Lb_plte:
    test dword ptr [rbx+C_type], 2
    jz .Lb_invalid
    cmp dword ptr [rbx+C_plte], 0
    jne .Lb_invalid
    cmp dword ptr [rbx+C_trns], 0
    jne .Lb_invalid
    mov eax, r15d
    xor edx, edx
    mov ecx, 3
    div ecx
    test edx, edx
    jnz .Lb_invalid
    lea edx, [rax-1]
    cmp edx, 255
    ja .Lb_invalid
    mov ecx, [rbx+C_depth]
    shr edx, cl
    jnz .Lb_invalid
    mov [rbx+C_plte], eax
    lea rsi, [r13+8]
    lea rdi, [rbx+C_pal]
    mov ecx, eax
.Lb_color:
    movsw
    movsb
    mov al, 255
    stosb
    dec ecx
    jnz .Lb_color
    jmp .Lb_advance

.Lb_trns:
    cmp dword ptr [rbx+C_trns], 0
    jne .Lb_invalid
    mov dword ptr [rbx+C_trns], 1
    mov eax, [rbx+C_type]
    cmp eax, 3
    je .Lb_alpha
    ja .Lb_invalid
    lea edx, [rax*2+2]                    /* 2 bytes for gray, 6 for RGB */
    cmp edx, r15d
    jne .Lb_invalid
    mov ecx, [rbx+C_depth]
    xor esi, esi
.Lb_key:
    movzx eax, word ptr [r13+rsi+8]
    rol ax, 8
    mov [rbx+rsi*2+C_red], eax
    shr eax, cl
    jnz .Lb_invalid
    add esi, 2
    cmp esi, edx
    jb .Lb_key
    jmp .Lb_advance
.Lb_alpha:
    test r15d, r15d
    jz .Lb_invalid
    cmp r15d, [rbx+C_plte]
    ja .Lb_invalid
    xor ecx, ecx
.Lb_palalpha:
    mov al, [r13+rcx+8]
    mov [rbx+rcx*4+C_pal+3], al
    inc ecx
    cmp ecx, r15d
    jb .Lb_palalpha
    jmp .Lb_advance

.Lb_iend:
    or r14, r15
    jnz .Lb_invalid
    cmp qword ptr [rbx+C_zlen], 6
    jb .Lb_invalid
    mov ecx, [rbx+C_depth]
    mov esi, [rbx+C_type]
    mov edx, 256
    cmp esi, 3
    je .Lb_mapped
    lea rax, [rip+.Lchannels]
    movzx eax, byte ptr [rax+rsi]
    dec eax
    cmp ecx, 16
    jne 1f
    or eax, 4
    jmp .Lb_set
1:  test esi, esi
    jnz .Lb_set
    mov edx, 1
    shl edx, cl
    jmp .Lb_set
.Lb_mapped:
    mov edx, [rbx+C_plte]
    test edx, edx
    jz .Lb_invalid
    mov eax, 10
.Lb_set:
    or eax, [rbx+C_trns]
    mov [r12+I_format], eax
    mov [r12+I_entries], edx
    mov rax, [rbx+C_w]
    mov [r12+I_width], rax
    mov eax, [rbx+C_chrm]
    and eax, [rbx+C_type]
    shr eax, 1
    cmp dword ptr [rbx+C_srgb], 0
    je 1f
    xor eax, eax
1:  mov [r12+I_flags], eax
    mov dword ptr [r12+I_error], 0
    mov byte ptr [r12+I_message], 0
    mov [r12], rbx
    mov eax, 1
    jmp .Lb_return
.Lb_crc:
    lea r13, [rip+.Lcrc]
    jmp .Lb_fail
.Lb_alloc:
    lea r13, [rip+.Lalloc]
    jmp .Lb_fail
.Lb_args:
    lea r13, [rip+.Largs]
    jmp .Lb_fail
.Lb_invalid:
    lea r13, [rip+.Lchunks]
.Lb_fail:
    mov rdi, rbx
    call free@PLT
    mov rdi, r12
    mov rsi, r13
    call .Lerror
.Lb_return:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size png_image_begin_read_from_memory,.-png_image_begin_read_from_memory
