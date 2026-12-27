/* Only fixed, local data files. Never consult document paths, environment,
 * fontconfig, hints or executable font programs. Read a private snapshot. */
.section .rodata
.Lbold:
    .asciz "/usr/share/fonts/liberation/LiberationSans-Bold.ttf"
    .asciz "/usr/share/fonts/truetype/liberation2/LiberationSans-Bold.ttf"
    .asciz "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf"
    .asciz "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf"
    .asciz "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
    .asciz "/usr/share/fonts/noto/NotoSans-Bold.ttf"
    .asciz "/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf"
    .asciz "/usr/share/fonts/TTF/OpenSans-Bold.ttf"
/* When no bold file is installed, use a regular face. */
.Lregular:
    .asciz "/usr/share/fonts/liberation/LiberationSans-Regular.ttf"
    .asciz "/usr/share/fonts/truetype/liberation2/LiberationSans-Regular.ttf"
    .asciz "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf"
    .asciz "/usr/share/fonts/TTF/DejaVuSans.ttf"
    .asciz "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
    .asciz "/usr/share/fonts/noto/NotoSans-Regular.ttf"
    .asciz "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf"
    .asciz "/usr/share/fonts/TTF/OpenSans-Regular.ttf"
    .byte 0
.text
.Lload:
    push rbx
    push r12
    push r13
    sub rsp, 144
    lea r12, [rip+.Lregular]
    cmp dword ptr [r15+WEIGHT], 600
    jl .Ltry
    lea r12, [rip+.Lbold]
.Ltry:
    mov rdi, r12
    mov esi, 0x80800                    /* RDONLY | NONBLOCK | CLOEXEC */
    xor eax, eax
    call open@PLT
    test eax, eax
    jns .Lopened
.Lpath_skip:
    cmp byte ptr [r12], 0
    lea r12, [r12+1]
    jne .Lpath_skip
    cmp byte ptr [r12], 0
    jne .Ltry
    xor ebx, ebx
    jmp .Lload_done
.Lopened:
    mov r13d, eax
    xor ebx, ebx
    mov edi, eax
    mov rsi, rsp
    call fstat@PLT
    test eax, eax
    jne .Lclose
    mov eax, [rsp+24]
    and eax, 0xf000
    cmp eax, 0x8000
    jne .Lclose
    mov rdi, [rsp+48]
    cmp rdi, 12
    jb .Lclose
    cmp rdi, MAX_FILE
    ja .Lclose
    mov [r15+FILE_LEN], rdi
    call malloc@PLT
    test rax, rax
    jz .Lclose
    mov [r15+FONT], rax
    xor r12d, r12d
.Lread_file:
    mov edi, r13d
    mov rsi, [r15+FONT]
    add rsi, r12
    mov rdx, [r15+FILE_LEN]
    sub rdx, r12
    call read@PLT
    test rax, rax
    jle .Lclose
    add r12, rax
    cmp r12, [r15+FILE_LEN]
    jb .Lread_file
    mov ebx, 1
.Lclose:
    mov edi, r13d
    call close@PLT
.Lload_done:
    mov eax, ebx
    add rsp, 144
    pop r13
    pop r12
    pop rbx
    ret

/* eax: native tag; return rax: table, edx: verified length (0 on miss). */
.Ltable:
    mov rsi, [r15+FONT]
    be16 ecx, cx, [rsi+4]
    lea rdi, [rsi+12]
.Ltable_next:
    cmp [rdi], eax
    je .Ltable_found
    add rdi, 16
    dec ecx
    jnz .Ltable_next
.Ltable_bad:
    xor edx, edx
    jmp .Lzero
.Ltable_found:
    be32 eax, [rdi+8]
    be32 edx, [rdi+12]
    lea rcx, [rax+rdx]
    cmp rcx, [r15+FILE_LEN]
    ja .Ltable_bad
    add rax, rsi
    ret

.Lparse:
    push rbx
    mov rsi, [r15+FONT]
    cmp dword ptr [rsi], 0x100
    jne .Lparse_err
    be16 eax, ax, [rsi+4]
    dec eax
    cmp eax, 511
    ja .Lparse_err
    shl eax, 4
    add eax, 28
    cmp rax, [r15+FILE_LEN]
    ja .Lparse_err
    mov eax, 0x64616568                 /* head */
    call .Ltable
    cmp edx, 54
    jb .Lparse_err
    cmp dword ptr [rax+12], 0xf53c0f5f
    jne .Lparse_err
    be16 ecx, cx, [rax+18]
    cmp ecx, 16
    jb .Lparse_err
    cmp ecx, 16384
    ja .Lparse_err
    cvtsi2sd xmm1, ecx
    movsd xmm0, [r15+SCALE]
    divsd xmm0, xmm1
    movsd [r15+SCALE], xmm0
    be16 ecx, cx, [rax+50]
    cmp ecx, 1
    ja .Lparse_err
    mov [r15+LONG_LOCA], ecx
    mov eax, 0x7078616d                 /* maxp */
    call .Ltable
    cmp edx, 6
    jb .Lparse_err
    be16 ebx, bx, [rax+4]
    test ebx, ebx
    jz .Lparse_err
    mov [r15+NUM_GLYPHS], ebx
    mov eax, 0x61636f6c                 /* loca */
    call .Ltable
    lea edi, [rbx*2+2]
    mov ecx, [r15+LONG_LOCA]
    shl edi, cl
    cmp edx, edi
    jb .Lparse_err
    mov [r15+LOCA], rax
    mov eax, 0x66796c67                 /* glyf */
    call .Ltable
    test edx, edx
    jz .Lparse_err
    mov [r15+GLYF], rax
    mov [r15+GLYF_LEN], edx
    mov eax, 0x61656868                 /* hhea */
    call .Ltable
    cmp edx, 36
    jb .Lparse_err
    be16 ecx, cx, [rax+34]
    test ecx, ecx
    jz .Lparse_err
    cmp ecx, ebx
    ja .Lparse_err
    mov [r15+NUM_METRICS], ecx
    add ebx, ecx
    add ebx, ebx
    mov eax, 0x78746d68                 /* hmtx */
    call .Ltable
    cmp edx, ebx
    jb .Lparse_err
    mov [r15+HMTX], rax

    /* Optional classic horizontal kern format 0, first subtable. */
    mov dword ptr [r15+KERN_COUNT], 0
    mov eax, 0x6e72656b
    call .Ltable
    cmp edx, 18
    jb .Lcmap
    cmp word ptr [rax], 0
    jne .Lcmap
    cmp word ptr [rax+2], 0
    je .Lcmap
    cmp word ptr [rax+8], 0x0100
    jne .Lcmap
    be16 ecx, cx, [rax+6]
    sub edx, 4
    cmp ecx, edx
    ja .Lcmap
    be16 edx, dx, [rax+10]
    imul edi, edx, 6
    add edi, 14
    cmp edi, ecx
    ja .Lcmap
    add rax, 18
    mov [r15+KERN], rax
    mov [r15+KERN_COUNT], edx
.Lcmap:
    mov eax, 0x70616d63                 /* cmap */
    call .Ltable
    cmp edx, 4
    jb .Lparse_err
    cmp word ptr [rax], 0
    jne .Lparse_err
    be16 ecx, cx, [rax+2]
    lea esi, [rcx*8+4]
    cmp esi, edx
    ja .Lparse_err
    mov qword ptr [r15+CMAP], 0
    lea rdi, [rax+4]
.Lmap_next:
    test ecx, ecx
    jz .Lmap_end
    dec ecx
    mov esi, [rdi]
    be32 r8d, [rdi+4]
    add rdi, 8
    test si, si                        /* Unicode, or Windows Unicode */
    jz .Lmap_sub
    cmp esi, 0x01000300
    je .Lmap_sub
    cmp esi, 0x0a000300
    jne .Lmap_next
.Lmap_sub:
    mov r9d, edx
    sub r9d, r8d
    jb .Lmap_next
    cmp r9d, 16
    jb .Lmap_next
    add r8, rax
    cmp word ptr [r8], 0xc00
    je .Lformat12
    cmp word ptr [r8], 0x400
    jne .Lmap_next
    be16 r10d, r10w, [r8+2]
    cmp r10d, r9d
    ja .Lmap_next
    be16 r11d, r11w, [r8+6]
    shr r11d, 1
    jc .Lmap_next
    jz .Lmap_next
    lea esi, [r11*8+16]
    cmp esi, r10d
    ja .Lmap_next
    mov [r15+CMAP], r8
    mov [r15+MAP_SIZE], r10d
    mov [r15+MAP_COUNT], r11d
    jmp .Lmap_next
.Lformat12:
    be32 r10d, [r8+4]
    cmp r10d, r9d
    ja .Lmap_next
    be32 r11d, [r8+12]
    test r11d, r11d
    jz .Lmap_next
    imul rsi, r11, 12
    add rsi, 16
    cmp rsi, r10
    ja .Lmap_next
    mov [r15+CMAP], r8
    mov [r15+MAP_SIZE], r10d
    mov [r15+MAP_COUNT], r11d
.Lmap_end:
    cmp qword ptr [r15+CMAP], 0
    je .Lparse_err
    pop rbx
    jmp .Lone_ret
.Lparse_err:
    pop rbx
    jmp .Lzero

/* edi = scalar. Return .notdef (0) on miss, -1 on a corrupt mapping. */
.Llookup:
    mov rsi, [r15+CMAP]
    mov r8d, [r15+MAP_COUNT]
    mov ecx, r8d
    xor edx, edx
    cmp word ptr [rsi], 0xc00
    je .Lgroups
    /* First segment with endCode >= scalar. */
.Lseg:
    cmp edx, ecx
    jae .Lseg_at
    lea eax, [rdx+rcx]
    shr eax, 1
    be16 r9d, r9w, [rsi+rax*2+14]
    cmp r9d, edi
    jae .Lseg_lo
    lea edx, [rax+1]
    jmp .Lseg
.Lseg_lo:
    mov ecx, eax
    jmp .Lseg
.Lseg_at:
    cmp edx, r8d
    jae .Lzero
    add edx, r8d
    be16 ecx, cx, [rsi+rdx*2+16]       /* startCode */
    cmp edi, ecx
    jb .Lzero
    add edx, r8d
    be16 r9d, r9w, [rsi+rdx*2+16]      /* idDelta */
    add edx, r8d
    be16 eax, ax, [rsi+rdx*2+16]       /* idRangeOffset */
    test eax, eax
    jz .Lseg_delta
    test al, 1
    jnz .Lmap_corrupt
    sub edi, ecx
    add edx, edi
    lea eax, [rax+rdx*2+18]           /* end of indexed glyph ID */
    lea ecx, [r8*8+18]                /* must be within glyphIdArray */
    cmp eax, ecx
    jb .Lmap_corrupt
    cmp eax, [r15+MAP_SIZE]
    ja .Lmap_corrupt
    be16 edi, di, [rsi+rax-2]
    test edi, edi
    jz .Lzero
.Lseg_delta:
    lea eax, [rdi+r9]
    movzx eax, ax
    jmp .Lcheck_gid
.Lgroups:
    cmp edx, ecx
    jae .Lzero
    lea eax, [rdx+rcx]
    shr eax, 1
    imul r8d, eax, 12
    be32 r9d, [rsi+r8+16]
    cmp edi, r9d
    jb .Lgroup_lo
    be32 r10d, [rsi+r8+20]
    cmp edi, r10d
    ja .Lgroup_hi
    be32 eax, [rsi+r8+24]
    sub edi, r9d
    add eax, edi
    jc .Lmap_corrupt
.Lcheck_gid:
    cmp eax, [r15+NUM_GLYPHS]
    jae .Lmap_corrupt
    ret
.Lgroup_lo:
    mov ecx, eax
    jmp .Lgroups
.Lgroup_hi:
    lea edx, [rax+1]
    jmp .Lgroups
.Lmap_corrupt:
    mov eax, -1
    ret

/* Decode exactly one UTF-8 scalar at a time. Measure in integer font
 * units, including pair adjustments, before applying the SVG anchor. */
.Llayout:
    push rbx
    push r12
    push r13
    mov r12, [r15+TEXT]
    xor ebx, ebx                        /* count */
    xor r13d, r13d                      /* advance */
.Lscalar:
    movzx edi, byte ptr [r12]
    inc r12
    test edi, edi
    jz .Lmeasured
    cmp ebx, MAX_RUN
    jae .Llayout_err
    cmp edi, 128
    jb .Lascii
    cmp edi, 0xc2
    jb .Llayout_err
    mov ecx, 1
    mov edx, 0x80
    cmp edi, 0xe0
    jb .Ltwo
    inc ecx
    mov edx, 0x800
    cmp edi, 0xf0
    jb .Lthree
    cmp edi, 0xf4
    ja .Llayout_err
    inc ecx
    mov edx, 0x10000
    and edi, 7
.Lthree:
    and edi, 15
.Ltwo:
    and edi, 31
.Lcontinuation:
    movzx eax, byte ptr [r12]
    inc r12
    sub eax, 128
    cmp eax, 63
    ja .Llayout_err
    shl edi, 6
    or edi, eax
    dec ecx
    jnz .Lcontinuation
    cmp edi, edx
    jb .Llayout_err
    cmp edi, 0x10ffff
    ja .Llayout_err
    lea eax, [rdi-0xd800]
    cmp eax, 0x7ff
    jbe .Llayout_err
    jmp .Lget_gid
.Lascii:
    cmp edi, 32
    jae .Lget_gid
    mov edi, 32
.Lget_gid:
    call .Llookup
    test eax, eax
    js .Llayout_err
    mov [r15+GLYPH_RUN+rbx*8], eax
    test ebx, ebx
    jz .Lpen
    mov ecx, [r15+KERN_COUNT]
    test ecx, ecx
    jz .Lpen
    mov edi, [r15+GLYPH_RUN+rbx*8-8]
    shl edi, 16
    or edi, eax
    mov rsi, [r15+KERN]
    xor edx, edx
.Lkern_bin:
    cmp edx, ecx
    jae .Lpen
    lea r8d, [rdx+rcx]
    shr r8d, 1
    imul r9d, r8d, 6
    be32 r10d, [rsi+r9]
    cmp edi, r10d
    jb .Lkern_lo
    ja .Lkern_hi
    be16 r10d, r10w, [rsi+r9+4]
    movsx r10d, r10w
    add r13d, r10d
    jmp .Lpen
.Lkern_lo:
    mov ecx, r8d
    jmp .Lkern_bin
.Lkern_hi:
    lea edx, [r8+1]
    jmp .Lkern_bin
.Lpen:
    mov [r15+GLYPH_RUN+rbx*8+4], r13d
    mov ecx, [r15+NUM_METRICS]
    dec ecx
    cmp eax, ecx
    cmova eax, ecx
    mov rsi, [r15+HMTX]
    be16 ecx, cx, [rsi+rax*4]
    add r13d, ecx
    inc ebx
    jmp .Lscalar
.Lmeasured:
    mov [r15+RUN_LEN], ebx
    cvtsi2sd xmm0, r13d
    mulsd xmm0, [r15+SCALE]
    cvtsi2sd xmm1, dword ptr [r15+ANCHOR]
    mulsd xmm1, [rip+.Lhalf]
    mulsd xmm0, xmm1
    movsd xmm1, [r15+ORIGIN]
    subsd xmm1, xmm0
    movsd [r15+ORIGIN], xmm1
    mov eax, 1
    jmp .Llayout_done
.Llayout_err:
    xor eax, eax
.Llayout_done:
    pop r13
    pop r12
    pop rbx
    ret
