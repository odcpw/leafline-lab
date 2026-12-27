/* In-place inverse transforms. rdi pixels, esi width at the input to the
 * encoder transform, edx height, rcx side image, r8d tile/packing log2. */
.Ladd_green:
    imul esi, edx
.Ladd_pixel:
    movzx eax, byte ptr [rdi+1]
    imul eax, eax, 0x10001
    movd xmm0, eax
    movd xmm1, [rdi]
    paddb xmm0, xmm1
    movd [rdi], xmm0
    add rdi, 4
    dec esi
    jnz .Ladd_pixel
    ret

/* Read packed green indices backwards: the expansion never overwrites
 * an earlier source byte, even in a partially filled final group. */
.Lunpack:
    push rbx
    push rbp
    push r12
    push r13
    mov r13, rcx
    mov ecx, r8d
    mov ebp, 8
    shr ebp, cl                            /* bits per index */
    lea r10d, [rsi-1]
    shr r10d, cl
    inc r10d                               /* packed row length */
    mov ecx, ebp
    mov ebx, 1
    shl ebx, cl
    dec ebx
    mov r12d, edx
    imul r12d, esi
    imul edx, r10d
.Lunpack_row:
    sub edx, r10d
    sub r12d, esi
    mov r9d, esi
.Lunpack_pixel:
    dec r9d
    mov ecx, r8d
    mov eax, r9d
    shr eax, cl
    add eax, edx
    movzx eax, byte ptr [rdi+rax*4+1]
    mov ecx, r9d
    imul ecx, ebp
    and ecx, 7
    shr eax, cl
    and eax, ebx
    mov eax, [r13+rax*4]
    lea r11d, [r12+r9]
    mov [rdi+r11*4], eax
    test r9d, r9d
    jnz .Lunpack_pixel
    test r12d, r12d
    jnz .Lunpack_row
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

/* Rotate arguments for tiled transforms. rdi row, esi w, edx h, ecx log,
 * r8 side data, r9d x, r10d y, r11d tiles_w, r13 side row. */
.macro tile_start
    mov rax, rcx
    mov ecx, r8d
    mov r8, rax
    lea r11d, [rsi-1]
    shr r11d, cl
    inc r11d
    xor r10d, r10d
.endm
.macro tile_row
    mov eax, r10d
    shr eax, cl
    imul eax, r11d
    lea r13, [r8+rax*4]
.endm

.Lcross_color:
    push rbx
    push rbp
    push r12
    push r13
    tile_start
.Lcross_row:
    tile_row
    xor r9d, r9d
.Lcross_pixel:
    mov eax, r9d
    shr eax, cl
    lea r12, [r13+rax*4]
    movsx ebp, byte ptr [rdi+r9*4+1]       /* signed green */
    movsx eax, byte ptr [r12]
    imul eax, ebp
    sar eax, 5
    add al, [rdi+r9*4+2]
    mov [rdi+r9*4+2], al
    movsx ebx, al                          /* signed reconstructed red */
    movsx eax, byte ptr [r12+2]
    imul eax, ebx
    sar eax, 5
    movsx ebx, byte ptr [r12+1]
    imul ebx, ebp
    sar ebx, 5
    add eax, ebx
    add [rdi+r9*4], al
    inc r9d
    cmp r9d, esi
    jb .Lcross_pixel
    lea rdi, [rdi+rsi*4]
    inc r10d
    cmp r10d, edx
    jb .Lcross_row
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

.section .rodata
.balign 4
.Lmodes:
    .long .Lpred0-.Lmodes,  .Lpred1-.Lmodes,  .Lpred2-.Lmodes,  .Lpred3-.Lmodes
    .long .Lpred4-.Lmodes,  .Lpred5-.Lmodes,  .Lpred6-.Lmodes,  .Lpred7-.Lmodes
    .long .Lpred8-.Lmodes,  .Lpred9-.Lmodes, .Lpred10-.Lmodes, .Lpred11-.Lmodes
    .long .Lpred12-.Lmodes,.Lpred13-.Lmodes,  .Lpred0-.Lmodes,  .Lpred0-.Lmodes
.text

/* SSE2 pavgb rounds up; subtract the low bit of the sum to round down. */
.macro avg a,b
    movdqa xmm5, \a
    pxor xmm5, \b
    pand xmm5, xmm7
    pavgb \a, \b
    psubb \a, xmm5
.endm

.Lpredict:
    push rbx
    push r12
    push r13
    tile_start
    lea rbx, [rip+.Lmodes]
    mov eax, 0x01010101
    movd xmm7, eax
    pxor xmm6, xmm6
    mov eax, 0xff000000
    movd xmm8, eax
    movdqa xmm0, xmm8
    xor r9d, r9d
.Lfirst_row:
    movd xmm4, [rdi+r9*4]
    paddb xmm0, xmm4
    movd [rdi+r9*4], xmm0
    inc r9d
    cmp r9d, esi
    jb .Lfirst_row
.Lpred_next_row:
    inc r10d
    cmp r10d, edx
    jae .Lpred_end
    mov r12, rdi
    lea rdi, [rdi+rsi*4]
    tile_row
    movd xmm0, [r12]
    movd xmm4, [rdi]
    paddb xmm0, xmm4
    movd [rdi], xmm0
    mov r9d, 1
    cmp r9d, esi
    je .Lpred_next_row
.Lpred_pixel:
    /* xmm0 = L, xmm1 = T, xmm2 = TL, xmm3 = TR. At the right edge TR
     * wraps to the first pixel of this row, which was just reconstructed. */
    movd xmm1, [r12+r9*4]
    movd xmm2, [r12+r9*4-4]
    movd xmm3, [r12+r9*4+4]
    mov eax, r9d
    shr eax, cl
    movzx eax, byte ptr [r13+rax*4+1]
    and eax, 15
    movsxd rax, dword ptr [rbx+rax*4]
    add rax, rbx
    jmp rax
.Lpred0:
    movdqa xmm0, xmm8
    jmp .Lpred1
.Lpred2:
    movdqa xmm0, xmm1
    jmp .Lpred1
.Lpred3:
    movdqa xmm0, xmm3
    jmp .Lpred1
.Lpred4:
    movdqa xmm0, xmm2
    jmp .Lpred1
.Lpred5:
    avg xmm0,xmm3
    jmp .Lpred7
.Lpred6:
    avg xmm0,xmm2
    jmp .Lpred1
.Lpred7:
    avg xmm0,xmm1
    jmp .Lpred1
.Lpred8:
    movdqa xmm0, xmm2
    jmp .Lpred7
.Lpred9:
    movdqa xmm0, xmm3
    jmp .Lpred7
.Lpred10:
    avg xmm0,xmm2
    avg xmm1,xmm3
    jmp .Lpred7
.Lpred11:
    movdqa xmm3, xmm1
    movdqa xmm4, xmm0
    psadbw xmm3, xmm2
    psadbw xmm4, xmm2
    /* Choose L iff |L-TL| > |T-TL|. T wins ties. */
    pcmpgtd xmm4, xmm3
    pand xmm0, xmm4
    pandn xmm4, xmm1
    por xmm0, xmm4
    jmp .Lpred1
.Lpred12:
    punpcklbw xmm0, xmm6
    punpcklbw xmm1, xmm6
    punpcklbw xmm2, xmm6
    paddw xmm0, xmm1
    psubw xmm0, xmm2
    packuswb xmm0, xmm6
    jmp .Lpred1
.Lpred13:
    avg xmm0,xmm1
    punpcklbw xmm0, xmm6
    punpcklbw xmm2, xmm6
    movdqa xmm3, xmm0
    psubw xmm3, xmm2
    movdqa xmm4, xmm3
    psrlw xmm4, 15
    paddw xmm3, xmm4                       /* signed divide by two toward zero */
    psraw xmm3, 1
    paddw xmm0, xmm3
    packuswb xmm0, xmm6
.Lpred1:
    movd xmm4, [rdi+r9*4]
    paddb xmm0, xmm4
    movd [rdi+r9*4], xmm0
    inc r9d
    cmp r9d, esi
    jb .Lpred_pixel
    jmp .Lpred_next_row
.Lpred_end:
    pop r13
    pop r12
    pop rbx
    ret
