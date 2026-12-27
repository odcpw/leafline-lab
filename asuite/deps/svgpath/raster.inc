/* Allocate start buckets only for the actual vertical range of each layer.
 * A glyph on a tall page shouldn't pay for whole-page tables. A bucket is
 * a singly linked list of one-based edge numbers, terminated by zero. */
.LindexRows:
    sub rsp, 8
    xor edx, edx
    mov r12d, [rbp+maxY]
    sub r12d, [rbp+minY]
    cmovs r12d, edx
    mov ebx, [rbp+maxY+4]
    sub ebx, [rbp+minY+4]
    cmovs ebx, edx
    add ebx, r12d
    mov edi, [rbp+width]
    lea edi, [rdi+rbx+2]
    mov esi, 4
    call calloc@PLT
    test rax, rax
    jz .Lfail
    mov [rbp+buckets], rax
    lea rdx, [rax+rbx*4]
    mov [rbp+coverage], rdx
    mov ecx, [rbp+minY]
    neg rcx
    lea rdx, [rax+rcx*4]
    mov [rbp+lineHeads], rdx
    mov ecx, [rbp+minY+4]
    sub r12, rcx
    lea rdx, [rax+r12*4]
    mov [rbp+lineHeads+8], rdx
    mov rax, [rbp+edges]
    mov ecx, 1
.LindexEdge:
    mov edx, [rax+20]
    mov esi, edx
    and esi, 1
    shr edx, 1
    mov rdi, [rbp+lineHeads+rsi*8]
    mov r8d, [rdi+rdx*4]
    mov [rax+20], r8d
    mov [rdi+rdx*4], ecx
    add rax, 32
    inc ecx
    cmp ecx, [rbp+nEdges]
    jbe .LindexEdge
    add rsp, 8
    ret

/* Sweep one layer. r14=active edge pointers, r12=intersection keys,
 * r13d=count, r15d=subsample y, rbx=bucket table. Keys sort as unsigned
 * (fixed-point x << 32) | (uint32_t)winding. Clip x AFTER intersection:
 * off-canvas edges can still affect winding inside the viewport. */
.Lraster:
    mov r15d, [rbp+minY+rdi*4]
    mov eax, [rbp+maxY+rdi*4]
    cmp r15d, eax
    jae .Lnothing
    sub rsp, 8
    mov [rbp+limitY], eax
    mov eax, [rbp+fill+rdi*4]
    or eax, 0xff000000
    mov [rbp+paint], eax
    mov eax, [rbp+rule]
    test edi, edi
    jz .LparityOK
    mov eax, -1
.LparityOK:
    mov [rbp+parity], eax
    mov rbx, [rbp+lineHeads+rdi*8]
    mov r14, [rbp+work]
    mov eax, [rbp+nEdges]
    lea r12, [r14+rax*8]
    xor r13d, r13d
.LresetX:
    mov dword ptr [rbp+leftX], 0x7fffffff
    mov dword ptr [rbp+rightX], 0
.Lsample:
    /* Remove expired edges before appending the current bucket. */
    xor ecx, ecx
    xor edx, edx
.Lfilter:
    cmp ecx, r13d
    jae .Lactivate
    mov rax, [r14+rcx*8]
    inc ecx
    cmp [rax+16], r15d
    jbe .Lfilter
    mov [r14+rdx*8], rax
    inc edx
    jmp .Lfilter
.Lactivate:
    mov r13d, edx
    mov eax, [rbx+r15*4]
.LactivateLoop:
    test eax, eax
    jz .LmakeKeys
    dec eax
    shl eax, 5
    add rax, [rbp+edges]
    mov [r14+r13*8], rax
    inc r13d
    mov eax, [rax+20]
    jmp .LactivateLoop
.LmakeKeys:
    test r13d, r13d
    jz .LnextSample
    xor ecx, ecx
    pxor xmm1, xmm1
    mov eax, [rbp+width]
    shl eax, 8
    cvtsi2sd xmm2, eax
.Lkey:
    mov rax, [r14+rcx*8]
    movsd xmm0, [rax]
    movapd xmm3, xmm0
    addsd xmm3, [rax+8]
    movsd [rax], xmm3
    maxsd xmm0, xmm1
    minsd xmm0, xmm2
    cvtsd2si edx, xmm0
    shl rdx, 32
    mov eax, [rax+24]
    or rdx, rax
    mov [r12+rcx*8], rdx
    inc ecx
    cmp ecx, r13d
    jb .Lkey
    call .Lsort

    /* Integrate horizontal spans exactly at the 1/256 grid. Accumulate
     * differences so the cost of a span does not scale with its width. */
    mov rdi, [rbp+coverage]
    mov r10d, [rbp+parity]
    xor r8d, r8d
    xor r9d, r9d
    xor r11d, r11d
.Lcrossing:
    mov rax, [r12+r8*8]
    mov edx, r9d
    add r9d, eax
    shr rax, 32
    test edx, r10d
    jnz .LwasInside
    mov r11d, eax
    jmp .LnextCrossing
.LwasInside:
    test r9d, r10d
    jnz .LnextCrossing
    cmp eax, r11d
    jbe .LnextCrossing
    mov ecx, r11d
    and ecx, 255
    shr r11d, 8
    cmp r11d, [rbp+leftX]
    jae .LleftReady
    mov [rbp+leftX], r11d
.LleftReady:
    add [rdi+r11*4+4], ecx
    neg ecx
    add ecx, 256
    add [rdi+r11*4], ecx
    mov ecx, eax
    and ecx, 255
    shr eax, 8
    cmp eax, [rbp+rightX]
    jbe .LrightReady
    mov [rbp+rightX], eax
.LrightReady:
    sub [rdi+rax*4+4], ecx
    sub ecx, 256
    add [rdi+rax*4], ecx
.LnextCrossing:
    inc r8d
    cmp r8d, r13d
    jb .Lcrossing
.LnextSample:
    inc r15d
    cmp r15d, [rbp+limitY]
    jae .LfinishRow
    test r15d, samples-1
    jnz .Lsample
.LfinishRow:
    mov ecx, [rbp+leftX]
    mov edx, [rbp+rightX]
    cmp ecx, edx
    ja .LrowDone
    mov rdi, [rbp+surf]
    lea eax, [r15-1]
    shr eax, subBits
    imul eax, [rdi+8]
    mov rsi, [rdi+16]
    add rsi, rax
    mov rdi, [rbp+coverage]
    mov dword ptr [rdi+rdx*4+4], 0
    mov r8d, [rbp+paint]
    pxor xmm0, xmm0
    movd xmm1, r8d
    punpcklbw xmm1, xmm0
    mov eax, 255
    movd xmm2, eax
    pshuflw xmm2, xmm2, 0
    mov eax, 128
    movd xmm3, eax
    pshuflw xmm3, xmm3, 0
    xor r9d, r9d
.Lpixel:
    add r9d, [rdi+rcx*4]
    mov dword ptr [rdi+rcx*4], 0
    cmp ecx, [rbp+width]
    jae .LrowDone
    test r9d, r9d
    jle .LpixelNext
    cmp r9d, 256*samples
    jb .Lpartial
    mov [rsi+rcx*4], r8d
    jmp .LpixelNext
.Lpartial:
    /* Premultiplied BGRA source-over. Alpha is coverage (4096 == 1).
     * Divide by 255 with (v + 128 + ((v + 128) >> 8)) >> 8. */
    imul eax, r9d, 255
    add eax, 128*samples
    shr eax, 8+subBits
    movd xmm4, eax
    pshuflw xmm4, xmm4, 0
    movd xmm5, [rsi+rcx*4]
    punpcklbw xmm5, xmm0
    movdqa xmm6, xmm2
    psubw xmm6, xmm4
    pmullw xmm5, xmm6
    pmullw xmm4, xmm1
    paddw xmm4, xmm5
    paddw xmm4, xmm3
    movdqa xmm5, xmm4
    psrlw xmm5, 8
    paddw xmm4, xmm5
    psrlw xmm4, 8
    packuswb xmm4, xmm0
    movd [rsi+rcx*4], xmm4
.LpixelNext:
    inc ecx
    cmp ecx, edx
    jbe .Lpixel
.LrowDone:
    cmp r15d, [rbp+limitY]
    jb .LresetX
    add rsp, 8
    ret

/* Very small intersection lists dominate text and icons. Larger lists
 * use an in-place max heap so highly self-intersecting paths cannot turn
 * each sample into a quadratic sort. r12=keys, r13d=n. */
.Lsort:
    cmp r13d, 24
    ja .Lheap
    mov eax, 1
.Linsert:
    cmp eax, r13d
    jae .Lnothing
    mov rcx, [r12+rax*8]
    mov edx, eax
.Lshift:
    mov rsi, [r12+rdx*8-8]
    cmp rsi, rcx
    jbe .Lput
    mov [r12+rdx*8], rsi
    dec edx
    jnz .Lshift
.Lput:
    mov [r12+rdx*8], rcx
    inc eax
    jmp .Linsert
.Lheap:
    mov edi, r13d
    mov esi, edi
    shr esi, 1
.Lbuild:
    test esi, esi
    jz .Lextract
    dec esi
    mov eax, esi
    mov r8, [r12+rax*8]
    jmp .Lsift
.Lextract:
    dec edi
    jz .Lnothing
    mov r8, [r12+rdi*8]
    mov rcx, [r12]
    mov [r12+rdi*8], rcx
    xor eax, eax
.Lsift:
    lea edx, [rax*2+1]
    cmp edx, edi
    jae .LheapPut
    mov rcx, [r12+rdx*8]
    lea r9d, [rdx+1]
    cmp r9d, edi
    jae .Lchild
    cmp rcx, [r12+r9*8]
    jae .Lchild
    mov edx, r9d
    mov rcx, [r12+rdx*8]
.Lchild:
    cmp rcx, r8
    jbe .LheapPut
    mov [r12+rax*8], rcx
    mov eax, edx
    jmp .Lsift
.LheapPut:
    mov [r12+rax*8], r8
    jmp .Lbuild
