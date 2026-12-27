/* RFC 1950 Adler-32. SSE2 only. For a run of N bytes x[i],
 *  A' = A + sum(x[i])
 *  B' = B + N*A + sum((N-i)*x[i])       (i starts at 0)
 * Each vector adds its weighted bytes plus 16 times the previous vectors'
 * byte sums. With <=5552 bytes between reductions even B fits in uint32_t. */
.intel_syntax noprefix
.section .rodata
.balign 16
.Lhi: .short 16,15,14,13,12,11,10,9
.Llo: .short  8, 7, 6, 5, 4, 3, 2,1
.text
.p2align 4
.globl az_adler32
.type az_adler32,@function
az_adler32:
    mov eax,1
    test rsi,rsi
    jz .Lret
    mov r10,rdx
    movzx r8d,di
    mov r9d,edi
    shr r9d,16
    mov r11d,65521
    pxor xmm7,xmm7
    movdqa xmm5,[rip+.Lhi]
    movdqa xmm6,[rip+.Llo]
.Lchunk:
    mov edi,5552
    cmp r10,rdi
    cmovb rdi,r10
    sub r10,rdi
    mov ecx,edi
    and edi,15
    and ecx,-16
    jz .Ltail
    mov eax,ecx
    imul eax,r8d
    add r9d,eax
    shr ecx,4
    pxor xmm2,xmm2                      /* pairs weighted by (16..1) */
    pxor xmm3,xmm3                      /* vector sums */
    pxor xmm4,xmm4                      /* sum of preceding vector sums */
.p2align 4
.Lvector:
    movdqu xmm0,[rsi]
    add rsi,16
    paddd xmm4,xmm3
    movdqa xmm1,xmm0
    movdqa xmm8,xmm0
    punpcklbw xmm0,xmm7
    punpckhbw xmm1,xmm7
    psadbw xmm8,xmm7
    pmaddwd xmm0,xmm5
    pmaddwd xmm1,xmm6
    paddd xmm3,xmm8
    paddd xmm0,xmm1
    paddd xmm2,xmm0
    dec ecx
    jnz .Lvector
    pslld xmm4,4
    paddd xmm2,xmm4
    pshufd xmm0,xmm3,0x4e
    pshufd xmm1,xmm2,0x4e
    paddd xmm3,xmm0
    paddd xmm2,xmm1
    movd eax,xmm3
    pshufd xmm1,xmm2,0xb1
    add r8d,eax
    paddd xmm2,xmm1
    movd eax,xmm2
    add r9d,eax
.Ltail:
    test edi,edi
    jz .Lreduce
.Lbyte:
    movzx eax,byte ptr [rsi]
    inc rsi
    add r8d,eax
    add r9d,r8d
    dec edi
    jnz .Lbyte
.Lreduce:
    mov eax,r8d
    xor edx,edx
    div r11d
    mov r8d,edx
    mov eax,r9d
    xor edx,edx
    div r11d
    mov r9d,edx
    test r10,r10
    jnz .Lchunk
    mov eax,r9d
    shl eax,16
    or eax,r8d
.Lret:
    ret
.size az_adler32,.-az_adler32
.section .note.GNU-stack,"",@progbits
