/* Read-only EPUB ZIP access, SysV AMD64. Only byte spans copied by pread
 * are dereferenced. Offsets into the archive fit in 27 bits (+ endpoint);
 * uncompressed sizes stay unsigned 64-bit until the member-open check. */
.intel_syntax noprefix
.text

.equ ZIP_MAX,   134217728
.equ FILE_MAX,    8388608
.equ COUNT_MAX,     65536
.equ TAIL,           4096
.equ MAX_TAIL,  65535 + 22 + 76

/* One persistent allocation: header, entries in central order, sorted
 * pointers to those entries, directory bytes and one NUL guard byte. */
.equ A_FD,       0
.equ A_COUNT,    4
.equ A_ORDER,    8
.equ A_ENT,     16
.equ E_NAME,     0
.equ E_SIZE,     8
.equ E_PACKED,  16
.equ E_OFFSET,  20                /* local header, then payload */
.equ E_CRC,     24
.equ E_METHOD,  28
.equ E_FLAGS,   30
.equ E_LEN,     32

/* fdopen-only context; first 144 bytes reused after fstat. */
.equ C_BUF,      0
.equ C_CAP,      8
.equ C_START,   12                /* [start,end) cached file bytes */
.equ C_END,     16
.equ C_FD,      20
.equ C_LEN,     24
.equ C_N,       28
.equ C_DIR,     32
.equ C_DLEN,    36
.equ C_ERR,     40

.macro enter5 n=0
    push rbx
    push r12
    push r13
    push r14
    push r15
.if \n
    sub rsp, \n
.endif
.endm
.macro leave5 n=0
.if \n
    add rsp, \n
.endif
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.endm

/* Exact pread(fd, dst, length, offset). A truncation cannot produce a
 * partially initialized header, even when a short read precedes EOF. */
.Lread:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 8
    mov ebx, edi
    mov r12, rsi
    mov r13d, edx
    mov r14d, ecx
.Lread_more:
    mov edi, ebx
    mov rsi, r12
    mov edx, r13d
    mov ecx, r14d
    call pread@PLT
    cmp rax, r13
    je .Lread_ok
    test rax, rax
    js .Lread_errno
    jz .Lread_fail
    add r12, rax
    add r14d, eax
    sub r13d, eax
    jmp .Lread_more
.Lread_errno:
    call __errno_location@PLT
    cmp dword ptr [rax], 4        /* EINTR */
    je .Lread_more
.Lread_fail:
    mov eax, -1
    jmp .Lread_done
.Lread_ok:
    xor eax, eax
.Lread_done:
    add rsp, 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* fetch(context, offset, length). Borrowed until the next fetch. Calls
 * here have offset <= ZIP_MAX and length <= 65535+76+30. */
.Lfetch:
    mov ecx, esi
    sub ecx, [rdi+C_START]
    jb .Lmiss
    lea eax, [rsi+rdx]
    cmp eax, [rdi+C_END]
    ja .Lmiss
    mov rax, [rdi+C_BUF]
    add rax, rcx
    ret
.Lmiss:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12d, esi
    mov r13d, [rbx+C_LEN]
    sub r13d, esi
    jb .Lfetch_fail
    cmp r13d, edx
    jb .Lfetch_fail
    mov eax, 1024
    cmp edx, eax
    cmovb edx, eax
    cmp r13d, edx
    cmova r13d, edx
    cmp r13d, [rbx+C_CAP]
    jbe .Lfetch_read
    mov rdi, [rbx+C_BUF]
    mov esi, r13d
    call realloc@PLT
    test rax, rax
    jz .Lfetch_oom
    mov [rbx+C_BUF], rax
    mov [rbx+C_CAP], r13d
.Lfetch_read:
    mov edi, [rbx+C_FD]
    mov rsi, [rbx+C_BUF]
    mov edx, r13d
    mov ecx, r12d
    call .Lread
    test eax, eax
    jnz .Lfetch_io
    mov [rbx+C_START], r12d
    add r13d, r12d
    mov [rbx+C_END], r13d
    mov rax, [rbx+C_BUF]
    jmp .Lfetch_done
.Lfetch_io:
    mov dword ptr [rbx+C_ERR], 5
    jmp .Lfetch_fail
.Lfetch_oom:
    mov dword ptr [rbx+C_ERR], 14
.Lfetch_fail:
    xor eax, eax
.Lfetch_done:
    pop r13
    pop r12
    pop rbx
    ret

/* Search backwards from EOF-22. A signature in a comment is not by
 * itself an EOCD: require a matching comment length and a directory
 * ending exactly at this record (or its ZIP64 companion). */
.Lfind_end:
    mov rsi, [rdi+C_BUF]
    mov edx, [rdi+C_END]
    sub edx, [rdi+C_START]
    lea rax, [rsi+rdx-22]
    xor edx, edx
.Lcandidate:
    cmp dword ptr [rax], 0x06054b50
    jne .Lback
    cmp word ptr [rax+20], dx
    jne .Lback
    cmp dword ptr [rax+4], 0     /* no split archives */
    jne .Lback
    movzx r9d, word ptr [rax+10]
    cmp word ptr [rax+8], r9w
    jne .Lback
    mov r8d, [rdi+C_LEN]
    sub r8d, 22
    sub r8d, edx
    mov r10d, [rax+12]
    mov r11d, [rax+16]
    lea rcx, [r10+r11]
    cmp rcx, r8
    je .Lend_counts

    /* ZIP64 v1, single disk, no extensible data sector. Both records
     * immediately precede the EOCD. Verify the locator before use. */
    lea rcx, [rsi+76]
    cmp rax, rcx
    jb .Lback
    sub r8d, 76
    cmp dword ptr [rax-20], 0x07064b50
    jne .Lback
    cmp dword ptr [rax-16], 0
    jne .Lback
    cmp [rax-12], r8
    jne .Lback
    cmp dword ptr [rax-4], 1
    jne .Lback
    cmp dword ptr [rax-76], 0x06064b50
    jne .Lback
    cmp qword ptr [rax-72], 44
    jne .Lback
    cmp qword ptr [rax-60], 0
    jne .Lback
    cmp r9d, 65535
    je 1f
    cmp r9, [rax-44]
    jne .Lback
1:  mov r9, [rax-44]
    cmp r9, COUNT_MAX
    ja .Lback
    cmp r9, [rax-52]
    jne .Lback
    cmp r10d, -1
    je 2f
    cmp r10, [rax-36]
    jne .Lback
2:  mov r10, [rax-36]
    cmp r10, r8
    ja .Lback
    cmp r11d, -1
    je 3f
    cmp r11, [rax-28]
    jne .Lback
3:  mov r11, [rax-28]
    cmp r11, r8
    ja .Lback
    lea rcx, [r10+r11]
    cmp rcx, r8
    jne .Lback
.Lend_counts:
    test r9d, r9d
    jnz 4f
    test r8d, r8d                /* empty archive: no preceding data */
    jnz .Lback
4:  imul ecx, r9d, 47
    cmp ecx, r10d
    ja .Lback
    mov [rdi+C_N], r9d
    mov [rdi+C_DLEN], r10d
    mov [rdi+C_DIR], r11d
    xor eax, eax
    ret
.Lback:
    inc edx
    dec rax
    cmp edx, 65535
    ja 5f
    cmp rax, rsi
    jae .Lcandidate
5:  mov eax, -1
    ret

/* extra({size64, packed32, offset32}, bytes, len, disk). Parse the
 * ordered ZIP64 replacements for sentinel fields. Every TLV, including
 * ignored vendor data, must fit. Offset/packed are bounded before any
 * narrowing. A single 0x0001 field is permitted. */
.Lextra:
    lea r8, [rsi+rdx]
    xor r9d, r9d
.Ltlv:
    cmp rsi, r8
    je .Lextra_end
    lea rdx, [rsi+4]
    cmp rdx, r8
    ja .Lextra_bad
    movzx eax, word ptr [rsi+2]
    add rax, rdx
    cmp rax, r8
    ja .Lextra_bad
    cmp word ptr [rsi], 1
    mov rsi, rax
    jne .Ltlv
    test r9d, r9d
    jnz .Lextra_bad
    inc r9d
    mov r10d, -1
    cmp [rdi], r10
    jne .Lz_packed
    add rdx, 8
    cmp rdx, rsi
    ja .Lextra_bad
    mov rax, [rdx-8]
    mov [rdi], rax
.Lz_packed:
    cmp dword ptr [rdi+8], -1
    jne .Lz_offset
    add rdx, 8
    cmp rdx, rsi
    ja .Lextra_bad
    mov rax, [rdx-8]
    cmp rax, ZIP_MAX
    ja .Lextra_bad
    mov [rdi+8], eax
.Lz_offset:
    cmp dword ptr [rdi+12], -1
    jne .Lz_disk
    add rdx, 8
    cmp rdx, rsi
    ja .Lextra_bad
    mov rax, [rdx-8]
    cmp rax, ZIP_MAX
    ja .Lextra_bad
    mov [rdi+12], eax
.Lz_disk:
    cmp ecx, 65535
    jne .Lz_done
    add rdx, 4
    cmp rdx, rsi
    ja .Lextra_bad
    mov ecx, [rdx-4]
.Lz_done:
    cmp rdx, rsi
    je .Ltlv
.Lextra_bad:
    mov eax, -1
    ret
.Lextra_end:
    test ecx, ecx
    jnz .Lextra_bad
    cmp dword ptr [rdi+8], ZIP_MAX
    ja .Lextra_bad
    cmp dword ptr [rdi+12], ZIP_MAX
    ja .Lextra_bad
    test r9d, r9d
    jnz 1f
    mov eax, -1
    cmp [rdi], rax
    je .Lextra_bad
1:  xor eax, eax
    ret

.Loffset_cmp:
    mov rax, [rdi]
    mov rcx, [rsi]
    mov eax, [rax+E_OFFSET]
    sub eax, [rcx+E_OFFSET]
    ret
.Lname_cmp:
    mov rdi, [rdi]
    mov rsi, [rsi]
    mov rdi, [rdi+E_NAME]
    mov rsi, [rsi+E_NAME]
    jmp strcmp@PLT

/* central(archive, dir, end). Each central entry is checked before
 * its pointer is indexed. Preserve central order for zip_fopen_index;
 * only the side array is sorted by offset (usually already ordered). */
.Lcentral:
    enter5 16
    mov rbx, rsi
    mov r12, rdx
    lea r13, [rdi+A_ENT]
    mov r14, [rdi+A_ORDER]
    mov r15d, [rdi+A_COUNT]
    mov [rsp], rdi
    mov qword ptr [rsp+8], 0     /* previous offset, needs sort */
    test r15d, r15d
    jz .Lcentral_end
.Lcentral_next:
    lea rdi, [rbx+46]
    cmp rdi, r12
    ja .Lcentral_bad
    cmp dword ptr [rbx], 0x02014b50
    jne .Lcentral_bad
    movzx eax, word ptr [rbx+8]
    test eax, 0x2041              /* encryption, strong, masked */
    jnz .Lcentral_enc
    test eax, 0xf7f1              /* only deflate options, bit 3, UTF-8 */
    jnz .Lcentral_bad
    mov [r13+E_FLAGS], ax
    movzx eax, word ptr [rbx+10]
    test eax, eax
    jz 1f
    cmp eax, 8
    jne .Lcentral_method
1:  mov [r13+E_METHOD], ax
    mov eax, [rbx+16]
    mov [r13+E_CRC], eax
    mov eax, [rbx+24]
    mov [r13+E_SIZE], rax
    mov eax, [rbx+20]
    mov [r13+E_PACKED], eax
    mov eax, [rbx+42]
    mov [r13+E_OFFSET], eax
    mov [r13+E_NAME], rdi
    movzx edx, word ptr [rbx+28]
    test edx, edx
    jz .Lcentral_bad
    movzx ecx, word ptr [rbx+30]
    movzx eax, word ptr [rbx+32]
    add eax, ecx
    add eax, edx
    add rax, rdi
    cmp rax, r12
    ja .Lcentral_bad
    xor esi, esi
    call memchr@PLT
    test rax, rax
    jnz .Lcentral_bad
    movzx esi, word ptr [rbx+28]
    lea rsi, [rbx+rsi+46]
    movzx edx, word ptr [rbx+30]
    movzx ecx, word ptr [rbx+34]
    movzx eax, word ptr [rbx+32]
    add rax, rdx
    lea rbx, [rsi+rax]
    lea rdi, [r13+E_SIZE]
    call .Lextra
    test eax, eax
    jnz .Lcentral_bad
    mov eax, [r13+E_PACKED]
    cmp word ptr [r13+E_METHOD], 0
    jne 2f
    cmp rax, [r13+E_SIZE]
    jne .Lcentral_bad
    jmp 3f
2:  cmp eax, 2                    /* shortest raw deflate stream */
    jb .Lcentral_bad
3:  mov eax, [r13+E_OFFSET]
    cmp eax, [rsp+8]
    jae 4f
    mov dword ptr [rsp+12], 1
4:  mov [rsp+8], eax
    mov [r14], r13
    add r13, E_LEN
    add r14, 8
    dec r15d
    jnz .Lcentral_next
.Lcentral_end:
    cmp rbx, r12
    jne .Lcentral_bad
    cmp dword ptr [rsp+12], 0
    je .Lcentral_ok
    mov rax, [rsp]
    mov rdi, [rax+A_ORDER]
    mov esi, [rax+A_COUNT]
    mov edx, 8
    lea rcx, [rip+.Loffset_cmp]
    call qsort@PLT
.Lcentral_ok:
    xor eax, eax
    jmp .Lcentral_ret
.Lcentral_method:
    mov eax, 16
    jmp .Lcentral_ret
.Lcentral_enc:
    mov eax, 24
    jmp .Lcentral_ret
.Lcentral_bad:
    mov eax, 21
.Lcentral_ret:
    leave5 16

/* local(ctx, entry, next_header_or_directory). The physical order, not
 * the central order, supplies the limit for every variable-length span.
 * Read the fixed header and known-length name together. Never use a
 * pointer into the cache after another fetch, even on a cache hit. */
.Llocal:
    enter5 32
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    mov r14, [r12+E_NAME]
    movzx edx, word ptr [r14-18]  /* central name length */
    add edx, 30
    mov esi, [r12+E_OFFSET]
    lea r15d, [rsi+rdx]
    cmp r15d, r13d
    ja .Llocal_bad
    call .Lfetch
    test rax, rax
    jz .Llocal_bad
    cmp dword ptr [rax], 0x04034b50
    jne .Llocal_bad
    mov edx, [rax+6]
    cmp edx, [r14-38]             /* flags + method */
    jne .Llocal_bad
    movzx edx, word ptr [rax+26]
    cmp dx, [r14-18]
    jne .Llocal_bad
    mov ecx, [rax+14]
    cmp ecx, [r12+E_CRC]
    je 1f
    test ecx, ecx
    jnz .Llocal_bad
    test byte ptr [r12+E_FLAGS], 8
    jz .Llocal_bad
1:  mov ecx, [rax+22]              /* local size triple for .Lextra */
    mov [rsp], rcx
    mov ecx, [rax+18]
    mov [rsp+8], rcx
    movzx ecx, word ptr [rax+28]
    mov [rsp+16], ecx
    add ecx, r15d
    add ecx, [r12+E_PACKED]       /* at most 2*ZIP_MAX + 65535 */
    cmp ecx, r13d
    ja .Llocal_bad
    mov [rsp+20], ecx             /* end of compressed payload */
    xor ecx, ecx
    cmp dword ptr [rax+18], -1
    je 2f
    cmp dword ptr [rax+22], -1
    je 2f
    cmp dword ptr [r14-26], -1
    je 2f
    cmp dword ptr [r14-22], -1
    jne 3f
2:  mov ecx, 8                    /* descriptor sizes are 8 not 4 */
3:  mov [rsp+24], ecx
    lea rdi, [rax+30]
    mov rsi, r14
    call memcmp@PLT
    test eax, eax
    jnz .Llocal_bad
    /* All central records have already been parsed. The byte following
     * the name may now replace an extra/comment byte, the next (unused)
     * central signature's first byte, or the allocation's guard byte. */
    movzx edx, word ptr [r14-18]
    mov byte ptr [r14+rdx], 0
    mov edx, [rsp+16]
    test edx, edx
    jnz .Llocal_extra
    cmp dword ptr [rsp], -1      /* missing ZIP64 replacement */
    je .Llocal_bad
    jmp .Llocal_sizes
.Llocal_extra:
    mov rdi, rbx
    mov esi, r15d
    call .Lfetch
    test rax, rax
    jz .Llocal_bad
    mov rdi, rsp
    mov rsi, rax
    mov edx, [rsp+16]
    add r15d, edx
    xor ecx, ecx
    call .Lextra
    test eax, eax
    jnz .Llocal_bad
.Llocal_sizes:
    mov [r12+E_OFFSET], r15d
    mov rax, [rsp]
    mov ecx, [rsp+8]
    test byte ptr [r12+E_FLAGS], 8
    jnz .Ldescriptor
    cmp rax, [r12+E_SIZE]
    jne .Llocal_bad
    cmp ecx, [r12+E_PACKED]
    jne .Llocal_bad
    jmp .Llocal_ok
.Ldescriptor:
    /* Bit 3 permits zeros in the local header, never in place of the
     * actual lengths or CRC in the data descriptor itself. */
    test rax, rax
    jz 1f
    cmp rax, [r12+E_SIZE]
    jne .Llocal_bad
1:  test ecx, ecx
    jz 2f
    cmp ecx, [r12+E_PACKED]
    jne .Llocal_bad
2:  mov esi, [rsp+20]
    sub r13d, esi
    mov r14d, [rsp+24]
    add r14d, 12
    cmp r13d, r14d
    jb .Llocal_bad
    lea edx, [r14+4]
    cmp edx, r13d
    cmova edx, r13d
    mov rdi, rbx
    call .Lfetch
    test rax, rax
    jz .Llocal_bad
    mov ecx, [r12+E_CRC]
    cmp dword ptr [rax], 0x08074b50
    jne .Ldd_crc
    /* Disambiguate an unsigned descriptor whose CRC equals the signature.
     * No valid packed size in this subset equals that signature. */
    cmp ecx, 0x08074b50
    jne .Ldd_signed
    cmp [rax+4], ecx
    jne .Ldd_crc
.Ldd_signed:
    add r14d, 4
    cmp r13d, r14d
    jb .Llocal_bad
    add rax, 4
.Ldd_crc:
    cmp [rax], ecx
    jne .Llocal_bad
    mov edx, [r12+E_PACKED]
    cmp dword ptr [rsp+24], 0
    jne .Ldd64
    cmp [rax+4], edx
    jne .Llocal_bad
    mov eax, [rax+8]
    jmp .Ldd_size
.Ldd64:
    cmp [rax+4], rdx
    jne .Llocal_bad
    mov rax, [rax+12]
.Ldd_size:
    cmp rax, [r12+E_SIZE]
    jne .Llocal_bad
.Llocal_ok:
    xor eax, eax
    jmp .Llocal_ret
.Llocal_bad:
    mov eax, -1
.Llocal_ret:
    leave5 32

/* Validate locals, then turn the physical-order index into an exact
 * binary-search name index. No hash collisions or attacker-chosen chains. */
.Lindex:
    enter5
    mov rbx, rdi
    mov r12, [rsi+A_ORDER]
    mov r13d, [rsi+A_COUNT]
    xor r14d, r14d
    test r13d, r13d
    jz .Lindexed
.Lindex_next:
    mov rsi, [r12+r14*8]
    inc r14d
    mov edx, [rbx+C_DIR]
    cmp r14d, r13d
    je 1f
    mov rax, [r12+r14*8]
    mov edx, [rax+E_OFFSET]
    cmp edx, [rbx+C_DIR]
    ja .Lindex_bad
1:  mov rdi, rbx
    call .Llocal
    test eax, eax
    jnz .Lindex_bad
    cmp r14d, r13d
    jb .Lindex_next
    cmp r13d, 2
    jb .Lindexed
    mov rdi, r12
    mov esi, r13d
    mov edx, 8
    lea rcx, [rip+.Lname_cmp]
    call qsort@PLT
    mov r14d, 1
.Ldups:
    mov rdi, [r12+r14*8-8]
    mov rsi, [r12+r14*8]
    mov rdi, [rdi+E_NAME]
    mov rsi, [rsi+E_NAME]
    call strcmp@PLT
    test eax, eax
    jz .Lindex_bad
    inc r14d
    cmp r14d, r13d
    jb .Ldups
.Lindexed:
    xor eax, eax
    jmp .Lindex_ret
.Lindex_bad:
    mov eax, -1
.Lindex_ret:
    leave5

/* zip_t *az_fdopen(int fd, int flags, int *errorp). Ownership changes
 * only after all directory and local structure checks succeed. */
.p2align 4
.globl az_fdopen
.type az_fdopen,@function
az_fdopen:
    enter5 144
    mov r12, rdx
    mov r13d, edi
    xor ebx, ebx
    test edi, edi
    js .Linvalid
    test esi, -21                 /* only ZIP_RDONLY | ZIP_CHECKCONS */
    jnz .Linvalid
    mov rsi, rsp
    call fstat@PLT
    test eax, eax
    jnz .Linvalid
    mov eax, [rsp+24]
    and eax, 0xf000
    cmp eax, 0x8000               /* S_IFREG */
    jne .Linvalid
    mov rax, [rsp+48]
    cmp rax, ZIP_MAX
    ja .Linvalid
    cmp eax, 22
    jb .Lnot_zip
    mov [rsp+C_LEN], eax
    mov [rsp+C_FD], r13d
    mov qword ptr [rsp+C_BUF], 0
    mov qword ptr [rsp+C_CAP], 0
    mov dword ptr [rsp+C_END], 0
    mov dword ptr [rsp+C_ERR], 19
    mov r14d, TAIL
.Ltail:
    mov esi, [rsp+C_LEN]
    cmp r14d, esi
    cmova r14d, esi
    sub esi, r14d
    mov edx, r14d
    mov rdi, rsp
    call .Lfetch
    test rax, rax
    jz .Lopen_fail
    mov rdi, rsp
    call .Lfind_end
    test eax, eax
    jz .Lhave_directory
    cmp r14d, MAX_TAIL
    jae .Lopen_fail
    cmp r14d, [rsp+C_LEN]
    jae .Lopen_fail
    mov r14d, MAX_TAIL
    jmp .Ltail
.Lhave_directory:
    mov dword ptr [rsp+C_ERR], 14
    mov r14d, [rsp+C_N]
    imul edi, r14d, E_LEN + 8
    add edi, [rsp+C_DLEN]
    add edi, A_ENT + 1
    call malloc@PLT
    test rax, rax
    jz .Lopen_fail
    mov rbx, rax
    mov [rbx+A_FD], r13d
    mov [rbx+A_COUNT], r14d
    mov eax, r14d
    shl eax, 5
    lea rax, [rbx+rax+A_ENT]
    mov [rbx+A_ORDER], rax
    lea r15, [rax+r14*8]
    mov edx, [rsp+C_DLEN]
    mov ecx, [rsp+C_DIR]
    mov esi, ecx
    sub esi, [rsp+C_START]
    jb .Ldir_pread
    add rsi, [rsp+C_BUF]
    mov rdi, r15
    call memcpy@PLT
    jmp .Ldir_ready
.Ldir_pread:
    mov dword ptr [rsp+C_ERR], 5
    mov edi, r13d
    mov rsi, r15
    call .Lread
    test eax, eax
    jnz .Lopen_fail
.Ldir_ready:
    mov rdi, rbx
    mov rsi, r15
    mov edx, [rsp+C_DLEN]
    add rdx, r15
    call .Lcentral
    mov [rsp+C_ERR], eax
    test eax, eax
    jnz .Lopen_fail
    mov dword ptr [rsp+C_ERR], 21
    mov rdi, rsp
    mov rsi, rbx
    call .Lindex
    test eax, eax
    jnz .Lopen_fail
    mov rdi, [rsp+C_BUF]
    call free@PLT
    mov rax, rbx
    jmp .Lopen_ret
.Lopen_fail:
    mov rdi, rbx
    call free@PLT
    mov rdi, [rsp+C_BUF]
    call free@PLT
    mov eax, [rsp+C_ERR]
    jmp .Lset_error
.Linvalid:
    mov eax, 18
    jmp .Lset_error
.Lnot_zip:
    mov eax, 19
.Lset_error:
    test r12, r12
    jz 1f
    mov [r12], eax
1:  xor eax, eax
.Lopen_ret:
    leave5 144
.size az_fdopen,.-az_fdopen

.p2align 4
.globl az_discard
.type az_discard,@function
az_discard:
    test rdi, rdi
    jz 1f
    push rdi
    mov edi, [rdi+A_FD]
    call close@PLT
    pop rdi
    jmp free@PLT
1:  ret
.size az_discard,.-az_discard

.p2align 4
.globl az_get_num_entries
.type az_get_num_entries,@function
az_get_num_entries:
    mov rax, -1
    test rdi, rdi
    jz 1f
    test esi, -9                 /* ZIP_FL_UNCHANGED or 0 */
    jnz 1f
    mov eax, [rdi+A_COUNT]
1:  ret
.size az_get_num_entries,.-az_get_num_entries

/* int az_stat(zip_t *, const char *, unsigned, zip_stat_t *) */
.p2align 4
.globl az_stat
.type az_stat,@function
az_stat:
    test rdi, rdi
    jz .Lstat_invalid
    test rsi, rsi
    jz .Lstat_invalid
    test rcx, rcx
    jz .Lstat_invalid
    test edx, -9
    jnz .Lstat_invalid
    enter5 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, rcx
    xor r14d, r14d
    mov r15d, [rbx+A_COUNT]
.Lsearch:
    cmp r14d, r15d
    jae .Lno_name
    lea eax, [r14+r15]
    shr eax, 1
    mov [rsp], eax
    mov rsi, [rbx+A_ORDER]
    mov rsi, [rsi+rax*8]
    mov [rsp+8], rsi
    mov rsi, [rsi+E_NAME]
    mov rdi, r12
    call strcmp@PLT
    mov ecx, [rsp]
    test eax, eax
    jz .Lfound
    js .Lsearch_left
    lea r14d, [rcx+1]
    jmp .Lsearch
.Lsearch_left:
    mov r15d, ecx
    jmp .Lsearch
.Lfound:
    mov rsi, [rsp+8]
    mov qword ptr [r13], 0xef     /* name/index/sizes/CRC/method/encryption */
    mov rax, [rsi+E_NAME]
    mov [r13+8], rax
    lea rax, [rsi-A_ENT]
    sub rax, rbx
    shr rax, 5
    mov [r13+16], rax
    mov rax, [rsi+E_SIZE]
    mov [r13+24], rax
    mov eax, [rsi+E_PACKED]
    mov [r13+32], rax
    mov qword ptr [r13+40], 0
    mov eax, [rsi+E_CRC]
    mov [r13+48], eax
    movzx eax, word ptr [rsi+E_METHOD]
    mov [r13+52], eax             /* encryption = none */
    mov qword ptr [r13+56], 0
    xor eax, eax
    jmp .Lstat_ret
.Lno_name:
    mov eax, -1
.Lstat_ret:
    leave5 16
.Lstat_invalid:
    mov eax, -1
    ret
.size az_stat,.-az_stat

/* Fully validate before exposing any bytes. The returned file is an
 * independent allocation {position64, length64, bytes[]}; a failure
 * leaves no half-decoded member in the archive or the caller's buffer. */
.p2align 4
.globl az_fopen_index
.type az_fopen_index,@function
az_fopen_index:
    mov r10d,16
    jmp .Lopen_member
/* Reader-only transfer of the *same verified allocation*, NUL-terminated
 * but not lengthened. Use the plain length returned by az_stat; the read-only
 * directory is immutable. A normal file handle still gets its 16-byte header. */
.globl reader_zip_take
.hidden reader_zip_take
reader_zip_take:
    xor r10d,r10d
.Lopen_member:
    test rdi, rdi
    jz .Lmember_invalid
    test edx, -9
    jnz .Lmember_invalid
    mov eax, [rdi+A_COUNT]
    cmp rsi, rax
    jae .Lmember_invalid
    shl esi, 5
    lea rsi, [rdi+rsi+A_ENT]
    cmp qword ptr [rsi+E_SIZE], FILE_MAX
    ja .Lmember_invalid
    enter5 32
    mov [rsp+16],r10
    mov rbx, rsi
    mov r12d, [rdi+A_FD]
    mov r13d, [rbx+E_SIZE]
    lea edi, [r13+17]
    call malloc@PLT
    test rax, rax
    jz .Lmember_done
    mov r14, rax
    add r14,[rsp+16]
    mov edx, [rbx+E_PACKED]
    cmp word ptr [rbx+E_METHOD], 0
    jne .Lmember_deflate
    test edx, edx
    jz .Lmember_crc
    mov edi, r12d
    mov rsi, r14
    mov ecx, [rbx+E_OFFSET]
    call .Lread
    test eax, eax
    jnz .Lmember_fail
    jmp .Lmember_crc
.Lmember_deflate:
    mov edi, edx
    call malloc@PLT
    test rax, rax
    jz .Lmember_fail
    mov r15, rax
    mov edi, r12d
    mov rsi, r15
    mov edx, [rbx+E_PACKED]
    mov ecx, [rbx+E_OFFSET]
    call .Lread
    test eax, eax
    jnz .Lpacked_fail
    mov rdi, r15
    mov esi, [rbx+E_PACKED]
    mov rdx, r14
    mov rcx, r13
    mov r8, rsp
    lea r9, [rsp+8]
    call az_inflate@PLT
    test eax, eax
    jnz .Lpacked_fail
    cmp [rsp], r13
    jne .Lpacked_fail
    mov eax, [rbx+E_PACKED]
    cmp [rsp+8], rax
    jne .Lpacked_fail
    mov rdi, r15
    call free@PLT
.Lmember_crc:
    xor edi, edi
    mov rsi, r14
    mov rdx, r13
    call az_crc32@PLT
    cmp eax, [rbx+E_CRC]
    jne .Lmember_fail
    mov byte ptr [r14+r13],0
    mov rax,r14
    sub rax,[rsp+16]
    cmp rax,r14
    je .Lmember_done
    mov qword ptr [rax],0
    mov [rax+8],r13
    jmp .Lmember_done
.Lpacked_fail:
    mov rdi, r15
    call free@PLT
.Lmember_fail:
    mov rdi, r14
    sub rdi,[rsp+16]
    call free@PLT
    xor eax, eax
.Lmember_done:
    leave5 32
.Lmember_invalid:
    xor eax, eax
    ret
.size az_fopen_index,.-az_fopen_index

/* Claim a disjoint range before copying. As in libzip, a request above
 * INT64_MAX is a sticky ZIP_ER_INVAL; -1 is the terminal cursor. */
.p2align 4
.globl az_fread
.type az_fread,@function
az_fread:
    test rdi, rdi
    jz .Lfread_bad
    mov rax, [rdi]
    test rdx, rdx
    js .Lfread_invalid
    jz .Lfread_zero
    test rsi, rsi
    jz .Lfread_invalid
.Lclaim:
    test rax, rax
    js .Lfread_bad
    mov rcx, [rdi+8]
    sub rcx, rax
    jz .Lfread_zero
    cmp rcx, rdx
    cmova rcx, rdx
    lea r8, [rax+rcx]
    lock cmpxchg [rdi], r8
    jne .Lclaim
    push rcx
    lea rax, [rdi+rax+16]
    mov rdi, rsi
    mov rsi, rax
    mov rdx, rcx
    call memcpy@PLT
    pop rax
    ret
.Lfread_zero:
    sar rax, 63
    ret
.Lfread_invalid:
    mov qword ptr [rdi], -1
.Lfread_bad:
    mov rax, -1
    ret
.size az_fread,.-az_fread

.p2align 4
.globl az_fclose
.type az_fclose,@function
az_fclose:
    test rdi, rdi
    jz 1f
    push qword ptr [rdi]
    call free@PLT
    pop rax
    sar rax, 63
    and eax, 18
    ret
1:  mov eax, -1
    ret
.size az_fclose,.-az_fclose

.section .note.GNU-stack,"",@progbits
