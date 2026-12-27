/* Reader byte/string primitives. SysV x86-64, baseline SSE2. */
.intel_syntax noprefix
.text

.macro func name
    .p2align 4
    .globl \name
    .type \name, @function
\name:
.endm
.macro endfunc name
    .size \name, .-\name
.endm

/* Copy 64-byte groups in address order, or backwards for a right shift
 * with overlap. For the last 0..63 bytes, sample both ends of the range
 * before doing ANY stores. No DF changes, not even in the reverse loop. */
func memcpy
.Lcopy:
    mov rax, rdi
    cmp rdx, 64
    jb .Lcopy_small
.Lcopy_up:
    movdqu xmm0, [rsi]
    movdqu xmm1, [rsi+16]
    movdqu xmm2, [rsi+32]
    movdqu xmm3, [rsi+48]
    movdqu [rdi], xmm0
    movdqu [rdi+16], xmm1
    movdqu [rdi+32], xmm2
    movdqu [rdi+48], xmm3
    add rdi, 64
    add rsi, 64
    sub rdx, 64
    cmp rdx, 64
    jae .Lcopy_up
.Lcopy_small:
    cmp edx, 16
    jb .Lcopy_lt16
    movdqu xmm0, [rsi]
    movdqu xmm1, [rsi+rdx-16]
    cmp edx, 32
    jb 1f
    movdqu xmm2, [rsi+16]
    movdqu xmm3, [rsi+rdx-32]
    movdqu [rdi+16], xmm2
    movdqu [rdi+rdx-32], xmm3
1:  movdqu [rdi], xmm0
    movdqu [rdi+rdx-16], xmm1
    ret
.Lcopy_lt16:
    cmp edx, 8
    jb 1f
    mov rcx, [rsi]
    mov r8, [rsi+rdx-8]
    mov [rdi], rcx
    mov [rdi+rdx-8], r8
    ret
1:  cmp edx, 4
    jb 2f
    mov ecx, [rsi]
    mov r8d, [rsi+rdx-4]
    mov [rdi], ecx
    mov [rdi+rdx-4], r8d
    ret
2:  cmp edx, 2
    jb 3f
    movzx ecx, word ptr [rsi]
    movzx r8d, word ptr [rsi+rdx-2]
    mov [rdi], cx
    mov [rdi+rdx-2], r8w
    ret
3:  test edx, edx
    jz 4f
    mov cl, [rsi]
    mov [rdi], cl
4:  ret
endfunc memcpy

func memmove
    mov rax, rdi
    cmp rdx, 64
    jb .Lcopy_small
    mov rcx, rdi
    sub rcx, rsi
    jz 1f
    cmp rcx, rdx
    jae .Lcopy_up
.Lcopy_down:
    sub rdx, 64
    movdqu xmm0, [rsi+rdx]
    movdqu xmm1, [rsi+rdx+16]
    movdqu xmm2, [rsi+rdx+32]
    movdqu xmm3, [rsi+rdx+48]
    movdqu [rdi+rdx], xmm0
    movdqu [rdi+rdx+16], xmm1
    movdqu [rdi+rdx+32], xmm2
    movdqu [rdi+rdx+48], xmm3
    cmp rdx, 64
    jae .Lcopy_down
    jmp .Lcopy_small
1:  ret
endfunc memmove

/* A low byte replicated into each lane, independent of the other int bits. */
.macro splat vec, reg32
    movd \vec, \reg32
    punpcklbw \vec, \vec
    pshuflw \vec, \vec, 0
    pshufd \vec, \vec, 0
.endm

func bzero
    mov rdx, rsi
    xor esi, esi
    jmp .Lfill
endfunc bzero

func memset
.Lfill:
    mov rax, rdi
    cmp rdx, 16
    jb .Lfill_short
    splat xmm0, esi
    lea rcx, [rdi+rdx-16]
    cmp rdx, 64
    jb .Lfill_tail
.Lfill_groups:
    movdqu [rdi], xmm0
    movdqu [rdi+16], xmm0
    movdqu [rdi+32], xmm0
    movdqu [rdi+48], xmm0
    add rdi, 64
    sub rdx, 64
    cmp rdx, 64
    jae .Lfill_groups
    cmp rdi, rcx
    jae .Lfill_last
.Lfill_tail:
    movdqu [rdi], xmm0
    add rdi, 16
    cmp rdi, rcx
    jb .Lfill_tail
.Lfill_last:
    movdqu [rcx], xmm0
    ret
.Lfill_short:
    movzx esi, sil
    imul esi, esi, 0x01010101
    cmp edx, 8
    jb 1f
    movd xmm0, esi
    punpckldq xmm0, xmm0
    movq [rdi], xmm0
    movq [rdi+rdx-8], xmm0
    ret
1:  cmp edx, 4
    jb 2f
    mov [rdi], esi
    mov [rdi+rdx-4], esi
    ret
2:  test edx, edx
    jz 3f
    mov [rdi], sil
    cmp edx, 1
    je 3f
    mov [rdi+rdx-2], si
3:  ret
endfunc memset

func memcmp
    cmp rdx, 16
    jb .Lcmp_tail
.Lcmp_blocks:
    movdqu xmm0, [rdi]
    movdqu xmm1, [rsi]
    pcmpeqb xmm0, xmm1
    pmovmskb eax, xmm0
    xor eax, 0xffff
    jnz .Lcmp_mismatch
    add rdi, 16
    add rsi, 16
    sub rdx, 16
    cmp rdx, 16
    jae .Lcmp_blocks
.Lcmp_tail:
    xor ecx, ecx
    xor eax, eax
    test edx, edx
    jz 2f
1:  movzx eax, byte ptr [rdi+rcx]
    movzx r8d, byte ptr [rsi+rcx]
    sub eax, r8d
    jne 2f
    inc rcx
    cmp ecx, edx
    jb 1b
2:  ret
.Lcmp_mismatch:
    bsf ecx, eax
    movzx eax, byte ptr [rdi+rcx]
    movzx ecx, byte ptr [rsi+rcx]
    sub eax, ecx
    ret
endfunc memcmp

func memchr
.Lmemchr:
    test rdx, rdx
    jz .Lmem_not_found
    cmp rdx, 16
    jb .Lchr_bytes
    splat xmm1, esi
    /* Peel only if the first full vector would straddle a page; then
     * continue on 16-byte boundaries up to the explicit length. */
    mov ecx, edi
    and ecx, 4095
    cmp ecx, 4080
    ja .Lchr_peel
    movdqu xmm0, [rdi]
    pcmpeqb xmm0, xmm1
    pmovmskb eax, xmm0
    test eax, eax
    jnz .Lchr_found
    mov rcx, rdi
    and rcx, -16
    add rcx, 16
    add rdx, rdi
    sub rdx, rcx
    mov rdi, rcx
    jmp .Lchr_test
.Lchr_peel:
    cmp [rdi], sil
    je .Lchr_byte_found
    inc rdi
    dec rdx
    test dil, 15
    jnz .Lchr_peel
.Lchr_test:
    cmp rdx, 16
    jb .Lchr_tail
.Lchr_blocks:
    movdqa xmm0, [rdi]
    pcmpeqb xmm0, xmm1
    pmovmskb eax, xmm0
    test eax, eax
    jnz .Lchr_found
    add rdi, 16
    sub rdx, 16
    cmp rdx, 16
    jae .Lchr_blocks
.Lchr_tail:
    test edx, edx
    jz .Lmem_not_found
.Lchr_bytes:
    cmp [rdi], sil
    je .Lchr_byte_found
    inc rdi
    dec rdx
    jnz .Lchr_bytes
.Lmem_not_found:
    xor eax, eax
    ret
.Lchr_found:
    bsf eax, eax
    add rax, rdi
    ret
.Lchr_byte_found:
    mov rax, rdi
    ret
endfunc memchr

func memrchr
    cmp rdx, 16
    jb .Lrchr_tail
    splat xmm1, esi
.Lrchr_blocks:
    sub rdx, 16
    movdqu xmm0, [rdi+rdx]
    pcmpeqb xmm0, xmm1
    pmovmskb eax, xmm0
    test eax, eax
    jnz .Lrchr_found
    cmp rdx, 16
    jae .Lrchr_blocks
.Lrchr_tail:
    test edx, edx
    jz .Lmem_not_found
1:  dec rdx
    cmp [rdi+rdx], sil
    je 2f
    test rdx, rdx
    jnz 1b
    jmp .Lmem_not_found
2:  lea rax, [rdi+rdx]
    ret
.Lrchr_found:
    bsr eax, eax
    add rax, rdx
    add rax, rdi
    ret
endfunc memrchr

/* String objects need not have any padding, even within the last page.
 * Issue a byte load only after testing the preceding byte and the bound. */
func strlen
.Lstrlen:
    xor eax, eax
1:  cmp byte ptr [rdi+rax], 0
    je 4f
    cmp byte ptr [rdi+rax+1], 0
    je 3f
    cmp byte ptr [rdi+rax+2], 0
    je 2f
    cmp byte ptr [rdi+rax+3], 0
    je 5f
    add rax, 4
    jmp 1b
2:  inc rax
3:  inc rax
4:  ret
5:  add rax, 3
    ret
endfunc strlen

func strnlen
.Lstrnlen:
    xor eax, eax
    test rsi, rsi
    jz 2f
1:  cmp byte ptr [rdi+rax], 0
    je 2f
    inc rax
    cmp rax, rsi
    jb 1b
2:  ret
endfunc strnlen

func strcmp
    xor edx, edx
1:  movzx eax, byte ptr [rdi+rdx]
    movzx ecx, byte ptr [rsi+rdx]
    sub eax, ecx
    jnz 2f
    inc rdx
    test ecx, ecx
    jnz 1b
2:  ret
endfunc strcmp

func strncmp
    xor eax, eax
    test rdx, rdx
    jz 2f
    xor r8d, r8d
1:  movzx eax, byte ptr [rdi+r8]
    movzx ecx, byte ptr [rsi+r8]
    sub eax, ecx
    jne 2f
    test ecx, ecx
    jz 2f
    inc r8
    cmp r8, rdx
    jb 1b
2:  ret
endfunc strncmp

func strcasecmp
    mov rdx, -1
    jmp .Licmp
endfunc strcasecmp

func strncasecmp
.Licmp:
    xor eax, eax
    test rdx, rdx
    jz 2f
    lea r9, [rip+.Llower]
    xor r8d, r8d
1:  movzx eax, byte ptr [rdi+r8]
    movzx ecx, byte ptr [rsi+r8]
    movzx eax, byte ptr [r9+rax]
    movzx ecx, byte ptr [r9+rcx]
    sub eax, ecx
    jne 2f
    test ecx, ecx
    jz 2f
    inc r8
    cmp r8, rdx
    jb 1b
2:  ret
endfunc strncasecmp

func strchr
    mov rax, rdi
1:  mov dl, [rax]
    cmp dl, sil
    je 2f
    inc rax
    test dl, dl
    jnz 1b
    xor eax, eax
2:  ret
endfunc strchr

func strchrnul
    mov rax, rdi
1:  mov dl, [rax]
    cmp dl, sil
    je 2f
    test dl, dl
    jz 2f
    inc rax
    jmp 1b
2:  ret
endfunc strchrnul

func strrchr
    xor eax, eax
1:  mov dl, [rdi]
    cmp dl, sil
    cmove rax, rdi
    inc rdi
    test dl, dl
    jnz 1b
    ret
endfunc strrchr

func strcat
    mov rax, rdi
1:  cmp byte ptr [rdi], 0
    je .Lstrcpy_start
    inc rdi
    jmp 1b
endfunc strcat

func strcpy
    mov rax, rdi
.Lstrcpy_start:
    xor ecx, ecx
1:  mov dl, [rsi+rcx]
    mov [rdi+rcx], dl
    inc rcx
    test dl, dl
    jnz 1b
    ret
endfunc strcpy

func stpcpy
    xor eax, eax
1:  mov dl, [rsi+rax]
    mov [rdi+rax], dl
    test dl, dl
    jz 2f
    inc rax
    jmp 1b
2:  add rax, rdi
    ret
endfunc stpcpy

func strncpy
    mov rax, rdi
    test rdx, rdx
    jz 2f
    xor ecx, ecx
1:  mov r8b, [rsi+rcx]
    test r8b, r8b
    jz .Lpad
    mov [rdi+rcx], r8b
    inc rcx
    cmp rcx, rdx
    jb 1b
2:  ret
.Lpad:
    push rdi
    add rdi, rcx
    sub rdx, rcx
    xor esi, esi
    call .Lfill
    pop rax
    ret
endfunc strncpy

func strdup
    mov rsi, -1
    jmp .Ldup
endfunc strdup

func strndup
.Ldup:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    call .Lstrnlen
    mov r12, rax
    lea rdi, [rax+1]
    call malloc@PLT
    test rax, rax
    jz 1f
    mov rdi, rax
    mov rsi, rbx
    mov rdx, r12
    call .Lcopy
    mov byte ptr [rax+r12], 0
1:  add rsp, 8
    pop r12
    pop rbx
    ret
endfunc strndup

/* Membership table local to the call, indexed by unsigned byte. NUL
 * isn't a member; each scan tests it as a terminator where needed. */
.macro build_set
    sub rsp, 264
    pxor xmm0, xmm0
    .irp off, 0,16,32,48,64,80,96,112,128,144,160,176,192,208,224,240
        movdqa [rsp+\off], xmm0
    .endr
1:  movzx ecx, byte ptr [rsi]
    test ecx, ecx
    jz 2f
    mov byte ptr [rsp+rcx], 1
    inc rsi
    jmp 1b
2:
.endm

func strspn
    build_set
    xor eax, eax
1:  movzx ecx, byte ptr [rdi+rax]
    cmp byte ptr [rsp+rcx], 0
    je 2f
    inc rax
    jmp 1b
2:  add rsp, 264
    ret
endfunc strspn

func strpbrk
    mov r8d, 1
    jmp .Lreject
endfunc strpbrk

func strcspn
    xor r8d, r8d
.Lreject:
    build_set
    mov byte ptr [rsp], 1
    xor eax, eax
1:  movzx ecx, byte ptr [rdi+rax]
    cmp byte ptr [rsp+rcx], 0
    jne 2f
    inc rax
    jmp 1b
2:  add rsp, 264
    test r8d, r8d
    jz 3f
    add rax, rdi
    test ecx, ecx
    jnz 3f
    xor eax, eax
3:  ret
endfunc strcspn

func strtok_r
    test rdi, rdi
    jnz .Ltok_build
    mov rdi, [rdx]
.Ltok_build:
    build_set
.Ltok_skip:
    movzx ecx, byte ptr [rdi]
    cmp byte ptr [rsp+rcx], 0
    je .Ltok_start
    inc rdi
    jmp .Ltok_skip
.Ltok_start:
    xor eax, eax
    test ecx, ecx
    jz .Ltok_save
    mov rax, rdi
    mov byte ptr [rsp], 1
.Ltok_scan:
    inc rdi
    movzx ecx, byte ptr [rdi]
    cmp byte ptr [rsp+rcx], 0
    je .Ltok_scan
    test ecx, ecx
    jz .Ltok_save
    mov byte ptr [rdi], 0
    inc rdi
.Ltok_save:
    mov [rdx], rdi
    add rsp, 264
    ret
endfunc strtok_r

/* The reader's binary searches are mostly short markers in long spans.
 * Filter 16 candidate STARTS at once by their first and final bytes.
 * Both loads remain in range even at the last possible match. */
func memmem
    test rcx, rcx
    jz .Lmatch
    cmp rsi, rcx
    jb .Lmiss
    cmp rcx, 1
    je .Lsingle
    lea r8, [rip+.Lidentity]
    cmp rcx, 16
    ja .Ltwoway
    sub rsi, rcx
    inc rsi                          /* count of possible starts */
    dec rcx                          /* final index in needle */
    movzx r8d, byte ptr [rdx]
    movzx r9d, byte ptr [rdx+rcx]
    cmp rsi, 16
    jb .Lmm_scalar
    splat xmm2, r8d
    splat xmm3, r9d
.Lmm_group:
    movdqu xmm0, [rdi]
    movdqu xmm1, [rdi+rcx]
    pcmpeqb xmm0, xmm2
    pcmpeqb xmm1, xmm3
    pand xmm0, xmm1
    pmovmskb r11d, xmm0
    test r11d, r11d
    jz .Lmm_next
.Lmm_candidate:
    bsf eax, r11d
    add rax, rdi
    mov r10, rcx
1:  dec r10
    jz .Lmm_done
    mov r8b, [rdx+r10]
    cmp r8b, [rax+r10]
    je 1b
    lea eax, [r11-1]
    and r11d, eax
    jnz .Lmm_candidate
    mov r8b, [rdx]
.Lmm_next:
    add rdi, 16
    sub rsi, 16
    cmp rsi, 16
    jae .Lmm_group
    test esi, esi
    jz .Lmiss
.Lmm_scalar:
    cmp [rdi], r8b
    jne 2f
    cmp [rdi+rcx], r9b
    jne 2f
    mov r10, rcx
1:  dec r10
    jz .Lmatch
    mov al, [rdx+r10]
    cmp al, [rdi+r10]
    je 1b
2:  inc rdi
    dec rsi
    jnz .Lmm_scalar
.Lmiss:
    xor eax, eax
    ret
.Lmatch:
    mov rax, rdi
.Lmm_done:
    ret
.Lsingle:
    movzx eax, byte ptr [rdx]
    mov rdx, rsi
    mov esi, eax
    jmp .Lmemchr
endfunc memmem

func strstr
    lea r8, [rip+.Lidentity]
    jmp .Lstring_search
endfunc strstr

func strcasestr
    lea r8, [rip+.Llower]
.Lstring_search:
    mov rdx, rsi
    xor ecx, ecx
1:  cmp byte ptr [rdx+rcx], 0
    je 2f
    inc rcx
    jmp 1b
2:  test rcx, rcx
    jz .Lmatch
    cmp rcx, 16
    ja .Lstr_long
    /* For short strings scan directly to the first hit or NUL. */
    movzx eax, byte ptr [rdx]
    movzx r10d, byte ptr [r8+rax]
.Lstring_start:
    movzx eax, byte ptr [rdi]
    test eax, eax
    jz .Lmiss
    cmp [r8+rax], r10b
    jne .Lstring_next
    mov esi, 1
.Lstring_check:
    cmp rsi, rcx
    je .Lmatch
    movzx eax, byte ptr [rdi+rsi]
    movzx r9d, byte ptr [rdx+rsi]
    movzx eax, byte ptr [r8+rax]
    inc rsi
    cmp al, [r8+r9]
    je .Lstring_check
.Lstring_next:
    inc rdi
    jmp .Lstring_start
.Lstr_long:
    sub rsp, 8
    call .Lstrlen                    /* internal: clobbers only rax */
    add rsp, 8
    mov rsi, rax
endfunc strcasestr

/* Crochemore-Perrin Two-Way for unbounded needle sizes: constant space,
 * linear worst-case even on periodic input. Compute maximal suffix in
 * both alphabet orders; the later suffix selects the critical cut.
 * r9 = best start - 1; r10 = candidate - 1; r11 = offset + 1;
 * r12 = period of the current maximal suffix. */
.macro maximal advance
    mov r9, -1
    xor r10d, r10d
    mov r11d, 1
    mov r12d, 1
1:  lea rax, [r10+r11]
    cmp rax, rcx
    jae 5f
    movzx ebx, byte ptr [rdx+rax]
    movzx ebx, byte ptr [r8+rbx]
    lea rax, [r9+r11]
    movzx eax, byte ptr [rdx+rax]
    cmp bl, [r8+rax]
    \advance 4f
    jne 3f
    cmp r11, r12
    je 2f
    inc r11
    jmp 1b
2:  add r10, r12
    mov r11d, 1
    jmp 1b
3:  mov r9, r10
    inc r10
    mov r11d, 1
    mov r12d, 1
    jmp 1b
4:  add r10, r11
    mov r11d, 1
    mov r12, r10
    sub r12, r9
    jmp 1b
5:  inc r9
.endm

.type .Ltwoway, @function
.Ltwoway:
    /* rdi/rsi = haystack/size, rdx/rcx = needle/size, r8 maps bytes. */
    sub rsi, rcx                     /* remaining distance to last start */
    jb .Lmiss
    push rbx
    push r12
    push r13
    push r14
    maximal jb
    mov r13, r9
    mov r14, r12
    maximal ja
    cmp r9, r13
    cmova r13, r9                    /* cut */
    cmova r14, r12                   /* period */
    /* Is this also a period of the entire needle? */
    mov r12, rcx
    sub r12, r14                     /* prefix retained after full shift */
    cmp r12, r13
    jb .Laperiodic
    xor r9d, r9d
    lea r10, [rdx+r14]
1:  cmp r9, r13
    je .Ltw_reset
    movzx eax, byte ptr [rdx+r9]
    movzx ebx, byte ptr [r10+r9]
    movzx eax, byte ptr [r8+rax]
    inc r9
    cmp al, [r8+rbx]
    je 1b
.Laperiodic:
    mov r14, rcx
    sub r14, r13
    inc r14
    cmp r14, r13
    cmovb r14, r13
    xor r12d, r12d
.Ltw_reset:
    xor r11d, r11d                   /* bytes already known to match */
.Ltw_window:
    mov r9, r13
    cmp r9, r11
    cmovb r9, r11
.Ltw_right:
    cmp r9, rcx
    jae .Ltw_back
    movzx eax, byte ptr [rdx+r9]
    movzx ebx, byte ptr [rdi+r9]
    movzx eax, byte ptr [r8+rax]
    cmp al, [r8+rbx]
    jne .Ltw_skip
    inc r9
    jmp .Ltw_right
.Ltw_skip:
    sub r9, r13
    inc r9
    add rdi, r9
    sub rsi, r9
    jae .Ltw_reset
    jmp .Ltw_none
.Ltw_back:
    mov r9, r13
.Ltw_left:
    cmp r9, r11
    jbe .Ltw_hit
    dec r9
    movzx eax, byte ptr [rdx+r9]
    movzx ebx, byte ptr [rdi+r9]
    movzx eax, byte ptr [r8+rax]
    cmp al, [r8+rbx]
    je .Ltw_left
    mov r11, r12
    add rdi, r14
    sub rsi, r14
    jae .Ltw_window
.Ltw_none:
    xor edi, edi
.Ltw_hit:
    mov rax, rdi
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size .Ltwoway, .-.Ltwoway

/* In-place iterative max-heapsort. All indices are byte offsets, and
 * comparators always see two actual array slots. No global state, no
 * temporary element, no malloc, and no quadratic input distributions. */
func qsort
    cmp rsi, 2
    jb .Lsort_nothing
    test rdx, rdx
    jz .Lsort_nothing
    mov r8, rdx
    mov rax, rsi
    mul rdx
    test rdx, rdx
    jnz .Lsort_nothing
    test rax, rax
    js .Lsort_nothing                /* byte offsets must fit ptrdiff_t */
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov r12, rdi                     /* array */
    mov r13, r8                      /* element size */
    mov r14, rcx                     /* comparator */
    mov r15, rax                     /* exclusive heap limit */
    shr rsi, 1
    imul rsi, r13
    mov [rsp], rsi                   /* remaining parents to heapify */
.Lheap_next:
    mov rbx, [rsp]
    test rbx, rbx
    jz .Lheap_pop
    sub rbx, r13
    mov [rsp], rbx
    jmp .Lheap_sift
.Lheap_pop:
    sub r15, r13
    jz .Lsort_done
    mov rdi, r12
    lea rsi, [r12+r15]
    call .Lswap                     /* rbx = 0: new root to sift */
.Lheap_sift:
    lea rbp, [r13+rbx*2]
    cmp rbp, r15
    jae .Lheap_next
    lea rax, [rbp+r13]
    cmp rax, r15
    jae .Lheap_parent
    lea rdi, [r12+rbp]
    lea rsi, [r12+rax]
    call r14
    test eax, eax
    jns .Lheap_parent
    add rbp, r13
.Lheap_parent:
    lea rdi, [r12+rbx]
    lea rsi, [r12+rbp]
    call r14
    test eax, eax
    jns .Lheap_next
    lea rdi, [r12+rbx]
    lea rsi, [r12+rbp]
    call .Lswap
    mov rbx, rbp
    jmp .Lheap_sift
.Lsort_done:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
.Lsort_nothing:
    ret
endfunc qsort

.type .Lswap, @function
.Lswap:
    cmp r13, 8                       /* particularly the ZIP pointer arrays */
    jne .Lswap_var
    mov rax, [rdi]
    mov rdx, [rsi]
    mov [rdi], rdx
    mov [rsi], rax
    ret
.Lswap_var:
    mov rcx, r13
    cmp rcx, 16
    jb .Lswap_tail
1:  sub rcx, 16
    movdqu xmm0, [rdi+rcx]
    movdqu xmm1, [rsi+rcx]
    movdqu [rdi+rcx], xmm1
    movdqu [rsi+rcx], xmm0
    cmp rcx, 16
    jae 1b
    test ecx, ecx
    jz 3f
.Lswap_tail:
    dec rcx
    mov al, [rdi+rcx]
    mov dl, [rsi+rcx]
    mov [rdi+rcx], dl
    mov [rsi+rcx], al
    test rcx, rcx
    jnz .Lswap_tail
3:  ret
.size .Lswap, .-.Lswap

.section .rodata
.p2align 6
.Lidentity:
    .set .Lc, 0
    .rept 256
        .byte .Lc
        .set .Lc, .Lc+1
    .endr
.Llower:
    .set .Lc, 0
    .rept 256
        .if (.Lc >= 65) && (.Lc <= 90)
            .byte .Lc+32
        .else
            .byte .Lc
        .endif
        .set .Lc, .Lc+1
    .endr

.section .note.GNU-stack,"",@progbits
