/* Dequantization, inverse DCT and packed output. No output is published for
 * incomplete images, including ones missing a component's first DC scan. */
.Leoi:
    cmp dword ptr [r15+J_SCANS],0
    je .Lbad
    /* No global dispatch state. Row scratch is free until expansion;
     * skip the serializing probes on very small pictures. */
    mov dword ptr [r15+J_SCRATCH],0
    mov eax,[r15+J_DW]
    imul eax,[r15+J_DH]
    cmp eax,2048
    jb .Lrender_sse2
    xor eax,eax
    cpuid
    cmp eax,7
    jb .Lrender_sse2
    mov eax,1
    cpuid
    and ecx,0x1c000000              /* XSAVE, OSXSAVE, AVX */
    cmp ecx,0x1c000000
    jne .Lrender_sse2
    xor ecx,ecx
    xgetbv
    and eax,6                      /* XMM and YMM state enabled */
    cmp eax,6
    jne .Lrender_sse2
    mov eax,7
    xor ecx,ecx
    cpuid
    test ebx,32                    /* AVX2 */
    jz .Lrender_sse2
    mov dword ptr [r15+J_SCRATCH],1
.Lrender_sse2:
    lea rbx,[r15+J_COMP]
    xor ebp,ebp
.Lplane:
    cmp byte ptr [rbx+C_BITS],0
    je .Lbad
    mov eax,[r15+J_DCT]
    /* At reduced sizes spend available IDCT resolution on chroma instead
     * of reducing the plane just to expand it again. */
1:  cmp eax,8
    jae 2f
    cmp dword ptr [rbx+C_HX],0
    je 2f
    cmp dword ptr [rbx+C_VX],0
    je 2f
    dec dword ptr [rbx+C_HX]
    dec dword ptr [rbx+C_VX]
    add eax,eax
    jmp 1b
2:  mov [rbx+C_N],eax
    imul eax,[rbx+C_BW]
    mov [rbx+C_PS],eax
    mov ecx,[rbx+C_HX]
    mov eax,[r15+J_DW]
    dec eax
    shr eax,cl
    inc eax
    cmp eax,[rbx+C_PS]
    ja .Lbad
    mov [rbx+C_PW],eax
    mov ecx,[rbx+C_VX]
    mov eax,[r15+J_DH]
    dec eax
    shr eax,cl
    inc eax
    mov [rbx+C_PH],eax
    mov edi,[rbx+C_N]
    imul edi,[rbx+C_BH]
    cmp eax,edi
    ja .Lbad
    imul edi,[rbx+C_PS]
    call malloc@PLT
    test rax,rax
    jz .Lbad
    mov [rbx+C_PIX],rax
    mov r14,rax
    mov r12,[rbx+C_COEF]
    mov r13d,[rbx+C_BH]
    /* Save setup once per plane. Reserve scratch[0:16] for dispatch,
     * then four consecutive pairs of basis factors across four outputs
     * per group. Zero-pad the last group without reading past a basis. */
    mov r8d,[rbx+C_N]
    cmp r8d,1
    je .Lblock_row
    cmp r8d,8
    jne .Lscaled_setup
    cmp dword ptr [r15+J_SCRATCH],0
    jne .Lplane8_avx
    jmp .Lblock_row
.Lscaled_setup:
    call .Lbasis
    mov [r15+J_SCRATCH+8],rdi
    mov [r15+J_SCRATCH+4],ecx
    lea rsi,[r15+J_SCRATCH+31]
    and rsi,-16
    xor edx,edx
.Ltranspose:
    movdqa xmm0,[rdi]
    pxor xmm1,xmm1
    pxor xmm2,xmm2
    pxor xmm3,xmm3
    lea eax,[rdx+1]
    cmp eax,r8d
    jae 1f
    movdqa xmm1,[rdi+16]
    inc eax
    cmp eax,r8d
    jae 1f
    movdqa xmm2,[rdi+32]
    inc eax
    cmp eax,r8d
    jae 1f
    movdqa xmm3,[rdi+48]
1:  movdqa xmm4,xmm0
    movdqa xmm5,xmm2
    punpckldq xmm0,xmm1
    punpckhdq xmm4,xmm1
    punpckldq xmm2,xmm3
    punpckhdq xmm5,xmm3
    movdqa xmm1,xmm0
    movdqa xmm3,xmm4
    punpcklqdq xmm0,xmm2
    punpckhqdq xmm1,xmm2
    punpcklqdq xmm4,xmm5
    punpckhqdq xmm3,xmm5
    movdqa [rsi],xmm0
    movdqa [rsi+16],xmm1
    movdqa [rsi+32],xmm4
    movdqa [rsi+48],xmm3
    add rdi,64
    add rsi,64
    add edx,4
    cmp edx,r8d
    jb .Ltranspose
.Lblock_row:
    mov eax,[rbx+C_BW]
    mov [r15+J_X],eax
.Linverse:
    call .Lidct
    add r12,BLOCK_BYTES
    mov eax,[rbx+C_N]
    add r14,rax
    dec dword ptr [r15+J_X]
    jnz .Linverse
    mov eax,[rbx+C_BW]
    imul eax,eax,BLOCK_BYTES
    mov edx,[rbx+C_STRIDE]
    sub edx,eax
    add r12,rdx
    mov eax,[rbx+C_N]
    dec eax
    imul eax,[rbx+C_PS]
    add r14,rax
    dec r13d
    jnz .Lblock_row
.Lplane_done:
    mov rdi,[rbx+C_COEF]
    call free@PLT
    mov qword ptr [rbx+C_COEF],0
    add rbx,COMP_SIZE
    inc ebp
    cmp ebp,[r15+J_NC]
    jb .Lplane

    mov eax,[r15+J_SCRATCH]
    mov [r15+J_X],eax
    mov r13,[r15+J_DST]
    test dword ptr [r15+J_FLAGS],2  /* TJFLAG_BOTTOMUP */
    jz 1f
    mov eax,[r15+J_DH]
    dec eax
    mov edx,[r15+J_PITCH]
    imul rax,rdx
    add r13,rax
    neg dword ptr [r15+J_PITCH]
1:  xor r12d,r12d
.Loutput_row:
    lea rbx,[r15+J_COMP]
    xor ebp,ebp
.Lexpand:
    mov ecx,[rbx+C_VX]
    mov eax,r12d
    shr eax,cl
    mov r8d,[rbx+C_PS]
    imul r8d,eax
    add r8,[rbx+C_PIX]    /* current source row */
    mov [rbx+C_LINE],r8
    mov edx,[rbx+C_HX]
    or edx,ecx
    jz .Lhave_line
    mov edi,ebp
    shl edi,13
    lea rdi,[r15+J_SCRATCH+rdi]
    mov [rbx+C_LINE],rdi
    xor esi,esi
    mov r11d,[r15+J_DW]
    cmp edx,1
    jne .Lreplicate
    cmp dword ptr [r15+J_DCT],1
    je .Lreplicate
    test dword ptr [r15+J_FLAGS],256 /* TJFLAG_FASTUPSAMPLE */
    jnz .Lreplicate
    mov r9,r8
    test ecx,ecx
    jz .Lhorizontal
    /* Vertical factor 2: adjacent row is above for the first output and
     * below for the second one. Extend the real edge (not block padding). */
    mov edx,[rbx+C_PS]
    test r12d,1
    jnz 1f
    test eax,eax
    jz .Lvertical
    sub r9,rdx
    jmp .Lvertical
1:  inc eax
    cmp eax,[rbx+C_PH]
    jae .Lvertical
    add r9,rdx
.Lvertical:
    cmp dword ptr [rbx+C_HX],0
    jne .Lhorizontal
    mov ecx,r12d
    and ecx,1
    inc ecx
1:  movzx eax,byte ptr [r8+rsi]
    movzx edx,byte ptr [r9+rsi]
    lea eax,[rax+rax*2]
    add eax,edx
    add eax,ecx
    shr eax,2
    mov [rdi+rsi],al
    inc esi
    cmp esi,r11d
    jb 1b
    jmp .Lhave_line
.Lhorizontal:
    mov r10d,[rbx+C_PW]
    cmp r10d,2
    jbe .Lreplicate
    /* Centered 3:1 interpolation in one or two axes, rounding just once.
     * Horizontal-only uses the same row twice and complementary tie bias. */
.Lfancy:
    mov ecx,esi
    shr ecx,1
    mov edx,esi
    and edx,1
    lea edx,[rcx+rdx*2-1]
    cmp edx,r10d
    cmovae edx,ecx
    movzx eax,byte ptr [r8+rcx]
    movzx ecx,byte ptr [r9+rcx]
    lea eax,[rax+rax*2]
    add eax,ecx
    movzx ecx,byte ptr [r8+rdx]
    movzx edx,byte ptr [r9+rdx]
    lea ecx,[rcx+rcx*2]
    add ecx,edx
    lea eax,[rax+rax*2+7]
    add eax,ecx
    mov edx,[rbx+C_VX]
    xor edx,esi
    and edx,1
    add eax,edx
    shr eax,4
    mov [rdi+rsi],al
    inc esi
    cmp esi,2
    je .Lfancy_check
    cmp esi,r11d
    jb .Lfancy
    jmp .Lhave_line
.Lreplicate:
    mov ecx,[rbx+C_HX]
1:  mov eax,esi
    shr eax,cl
    movzx eax,byte ptr [r8+rax]
    mov [rdi+rsi],al
    inc esi
    cmp esi,r11d
    jb 1b
.Lhave_line:
    inc ebp
    add rbx,COMP_SIZE
    cmp ebp,[r15+J_NC]
    jb .Lexpand

    mov r8,[r15+J_COMP+C_LINE]
    mov r9,[r15+J_COMP+COMP_SIZE+C_LINE]
    mov r10,[r15+J_COMP+2*COMP_SIZE+C_LINE]
    mov r11,[r15+J_COMP+3*COMP_SIZE+C_LINE]
    mov ebp,[r15+J_COLOR]
    mov ebx,[r15+J_DW]
    xor edi,edi
    cmp ebp,2
    je .Lgray
    cmp ebp,3
    je .Ldirect
    test ebp,ebp
    jz .Ldirect
    cmp ebp,1
    jne .Lfrom_ycc
    cmp ebx,16
    jb .Lycc_sse
    cmp dword ptr [r15+J_X],0
    je .Lycc_sse
    /* Sixteen independent pixels. For every signed byte c,
     * (c*26345+32768)>>16 == (c*13172+16384)>>15; the exact
     * blue residual multiplier is -14942/2. Round green once. */
    vpcmpeqw ymm14,ymm14,ymm14
    vpbroadcastw ymm13,word ptr [rip+.Lplus128]
    vpbroadcastw ymm12,word ptr [rip+.Lred15]
    vpbroadcastw ymm11,word ptr [rip+.Lblue15]
    vpbroadcastd ymm10,dword ptr [rip+.Lgreen]
    vpbroadcastd ymm9,dword ptr [rip+.Lbias16]
    lea edx,[rbx-16]
    .p2align 4
.Lycc16:
    vpmovzxbw ymm0,[r8+rdi]
    vpmovzxbw ymm1,[r9+rdi]
    vpmovzxbw ymm2,[r10+rdi]
    vpsubw ymm1,ymm1,ymm13
    vpsubw ymm2,ymm2,ymm13
    vpunpcklwd ymm3,ymm1,ymm2
    vpunpckhwd ymm4,ymm1,ymm2
    vpmaddwd ymm3,ymm3,ymm10
    vpmaddwd ymm4,ymm4,ymm10
    vpaddd ymm3,ymm3,ymm9
    vpaddd ymm4,ymm4,ymm9
    vpsrad ymm3,ymm3,16
    vpsrad ymm4,ymm4,16
    vpackssdw ymm3,ymm3,ymm4
    vpsubw ymm3,ymm3,ymm2
    vpaddw ymm3,ymm3,ymm0
    vpmulhrsw ymm4,ymm1,ymm11
    vpaddw ymm1,ymm1,ymm1
    vpaddw ymm4,ymm4,ymm1
    vpaddw ymm4,ymm4,ymm0
    vpaddw ymm0,ymm0,ymm2
    vpmulhrsw ymm2,ymm2,ymm12
    vpaddw ymm0,ymm0,ymm2
    vpackuswb ymm0,ymm0,ymm0
    vpackuswb ymm3,ymm3,ymm3
    vpackuswb ymm4,ymm4,ymm4
    vpunpcklbw ymm0,ymm0,ymm3
    vpunpcklbw ymm4,ymm4,ymm14
    vpunpcklwd ymm1,ymm0,ymm4
    vpunpckhwd ymm2,ymm0,ymm4
    vperm2i128 ymm0,ymm1,ymm2,0x20
    vperm2i128 ymm3,ymm1,ymm2,0x31
    vmovdqu [r13+rdi*4],ymm0
    vmovdqu [r13+rdi*4+32],ymm3
    add edi,16
    cmp edi,edx
    jbe .Lycc16
    vzeroupper
    cmp edi,ebx
    je .Lrow_done
.Lycc_sse:
    lea edx,[rdi+8]
    cmp ebx,edx
    jb .Lfrom_ycc
    /* Eight YCbCr pixels in parallel. Split integral multiples of Cr/Cb
     * from R/B to use signed high-word multiplication. For any integer p,
     * ((2*p >> 16) + 1) >> 1 == (p + 32768) >> 16. Green needs both
     * products before rounding; fold -Cr into Y and use pmaddwd. */
    pxor xmm15,xmm15
    pcmpeqw xmm14,xmm14
    movdqa xmm13,[rip+.Lplus128]
    movdqa xmm12,[rip+.Lred]
    movdqa xmm11,[rip+.Lblue]
    movdqa xmm10,[rip+.Lgreen]
    movdqa xmm9,[rip+.Lbias16]
    lea edx,[rbx-8]
.Lycc8:
    movq xmm0,[r8+rdi]
    movq xmm1,[r9+rdi]
    movq xmm2,[r10+rdi]
    punpcklbw xmm0,xmm15
    punpcklbw xmm1,xmm15
    punpcklbw xmm2,xmm15
    psubw xmm1,xmm13
    psubw xmm2,xmm13
    movdqa xmm3,xmm1
    movdqa xmm4,xmm1
    punpcklwd xmm3,xmm2
    punpckhwd xmm4,xmm2
    pmaddwd xmm3,xmm10
    pmaddwd xmm4,xmm10
    paddd xmm3,xmm9
    paddd xmm4,xmm9
    psrad xmm3,16
    psrad xmm4,16
    packssdw xmm3,xmm4
    psubw xmm3,xmm2
    paddw xmm3,xmm0
    paddw xmm1,xmm1
    movdqa xmm4,xmm1
    pmulhw xmm4,xmm11
    psubw xmm4,xmm14
    psraw xmm4,1
    paddw xmm4,xmm1
    paddw xmm4,xmm0
    paddw xmm0,xmm2
    paddw xmm2,xmm2
    pmulhw xmm2,xmm12
    psubw xmm2,xmm14
    psraw xmm2,1
    paddw xmm0,xmm2
    packuswb xmm0,xmm0
    packuswb xmm3,xmm3
    packuswb xmm4,xmm4
    punpcklbw xmm0,xmm3
    punpcklbw xmm4,xmm14
    movdqa xmm1,xmm0
    punpcklwd xmm0,xmm4
    punpckhwd xmm1,xmm4
    movdqu [r13+rdi*4],xmm0
    movdqu [r13+rdi*4+16],xmm1
    add edi,8
    cmp edi,edx
    jbe .Lycc8
    cmp edi,ebx
    je .Lrow_done
.Lfrom_ycc:
    movzx ecx,byte ptr [r8+rdi]
    movzx esi,byte ptr [r9+rdi]
    movzx edx,byte ptr [r10+rdi]
    sub esi,128
    sub edx,128
    imul eax,edx,91881         /* R = Y + 1.402 Cr */
    add eax,32768
    sar eax,16
    add eax,ecx
    movd xmm0,eax
    imul edx,edx,-46802
    imul eax,esi,-22554
    lea eax,[rax+rdx+32768]
    sar eax,16
    add eax,ecx
    pinsrw xmm0,eax,1
    imul eax,esi,116130        /* B = Y + 1.772 Cb */
    add eax,32768
    sar eax,16
    add eax,ecx
    pinsrw xmm0,eax,2
    packuswb xmm0,xmm0
    movd eax,xmm0
    cmp ebp,4
    je .Lycck
    or eax,0xff000000
    mov [r13+rdi*4],eax
    inc edi
    cmp edi,ebx
    jb .Lfrom_ycc
    jmp .Lrow_done
.Lgray:
    movzx eax,byte ptr [r8+rdi]
    imul eax,eax,0x10101
    or eax,0xff000000
    mov [r13+rdi*4],eax
    inc edi
    cmp edi,ebx
    jb .Lgray
    jmp .Lrow_done
.Ldirect:
    movzx eax,byte ptr [r10+rdi]
    shl eax,8
    mov al,[r9+rdi]
    shl eax,8
    mov al,[r8+rdi]
    cmp ebp,3
    je .Lcmyk
    or eax,0xff000000
    mov [r13+rdi*4],eax
    inc edi
    cmp edi,ebx
    jb .Ldirect
    jmp .Lrow_done
.Lycck:
    not eax       /* YCCK decodes to 255-C,255-M,255-Y before inversion */
.Lcmyk:
    movzx edx,byte ptr [r11+rdi]
    cmp dword ptr [r15+J_ADOBE],0
    jne 1f
    not eax
    xor edx,255
1:  /* Adobe files store inverted inks. Round channel * K / 255 with
     * (p + 128 + ((p + 128) >> 8)) >> 8, parallel across RGB. */
    movd xmm0,eax
    pxor xmm1,xmm1
    punpcklbw xmm0,xmm1
    movd xmm1,edx
    pshuflw xmm1,xmm1,0
    pmullw xmm0,xmm1
    paddw xmm0,[rip+.Lplus128]
    movdqa xmm1,xmm0
    psrlw xmm1,8
    paddw xmm0,xmm1
    psrlw xmm0,8
    packuswb xmm0,xmm0
    movd eax,xmm0
    or eax,0xff000000
    mov [r13+rdi*4],eax
    inc edi
    cmp edi,ebx
    jae .Lrow_done
    cmp ebp,4
    je .Lfrom_ycc
    jmp .Ldirect
.Lrow_done:
    movsxd rax,dword ptr [r15+J_PITCH]
    add r13,rax
    inc r12d
    cmp r12d,[r15+J_DH]
    jb .Loutput_row
    jmp .Lgood

/* 13-bit inverse cosine basis. Each full-size row is a fixed-point IDCT
 * kernel, with the rounding of the integer even/odd butterflies folded
 * into its constants. For 4 and 2, sum adjacent rows of the ideal cosine
 * transform before rounding. The remaining kernels use n-point IDCTs
 * of the min(n,8) lowest frequencies. Non-DC basis = 8192 sqrt(2)
 * cos((x+1/2) k pi/n), again allowing integer butterfly rounding. The
 * 10,12,14-row matrices are for scaled chroma (n/8 with n=5,6,7).
 * Negate the 2-output kernel to fit the 32768 DC factor in a signed word. */
.section .rodata
.balign 16
.Lred:     .fill 8,2,26345
.Lblue:    .fill 8,2,-14942
.Lgreen:   .rept 4
           .short -22554,18734
           .endr
.Lbias16:  .fill 4,4,32768
/* Transposed pairs from the first four rows of .Lbasis8. */
.Leven02:  .short 8192,10703,8192,4433,8192,-4433,8192,-10703
.Leven46:  .short 8192,4433,-8192,-10704,-8192,10704,8192,-4433
.Lodd13:   .short 11363,9633,9633,-2259,6437,-11362,2260,-6436
.Lodd57:   .short 6437,2260,-11362,-6436,2261,9633,9633,-11363
.Lbias18:  .fill 4,4,131072
.Lplus128: .fill 8,2,128
.Lminval:  .fill 8,2,-4096
.Lmaxval:  .fill 8,2,4096
.Lminpass: .fill 8,2,-8192
.Lmaxpass: .fill 8,2,8192
.Lbasis10:
    .short 8192,11443,11019,10323,9372,8192,6810,5260
    .short 8192,10323,6810,1812,-3580,-8192,-11018,-11443
    .short 8192,8192,0,-8192,-11584,-8192,0,8192
    .short 8192,5260,-6810,-11443,-3580,8192,11018,1812
    .short 8192,1812,-11019,-5260,9372,8192,-6810,-10323
    .short 8192,-1812,-11019,5260,9372,-8192,-6810,10323
    .short 8192,-5260,-6810,11443,-3580,-8192,11018,-1812
    .short 8192,-8192,0,8192,-11584,8192,0,-8192
    .short 8192,-10323,6810,-1812,-3580,8192,-11018,11443
    .short 8192,-11443,11019,-10323,9372,-8192,6810,-5260
.Lbasis12:
    .short 8192,11486,11190,10703,10033,9191,8192,7053
    .short 8192,10703,8192,4433,0,-4433,-8192,-10703
    .short 8192,9191,2998,-4433,-10033,-11486,-8192,-1512
    .short 8192,7053,-2998,-10703,-10033,-1512,8192,11486
    .short 8192,4433,-8192,-10703,0,10703,8192,-4433
    .short 8192,1512,-11190,-4433,10033,7053,-8192,-9191
    .short 8192,-1512,-11190,4433,10033,-7053,-8192,9191
    .short 8192,-4433,-8192,10703,0,-10703,8192,4433
    .short 8192,-7053,-2998,10703,-10033,1512,8192,-11486
    .short 8192,-9191,2998,4433,-10033,11486,-8192,1512
    .short 8192,-10703,8192,-4433,0,4433,-8192,10703
    .short 8192,-11486,11190,-10703,10033,-9191,8192,-7053
.Lbasis14:
    .short 8192,11512,11295,10935,10438,9810,9058,8192
    .short 8192,10935,9058,6164,2578,-1297,-5027,-8192
    .short 8192,9810,5027,-1297,-7223,-10935,-11295,-8192
    .short 8192,8192,0,-8192,-11585,-8192,0,8192
    .short 8192,6164,-5027,-11512,-7223,3826,11295,8192
    .short 8192,3826,-9058,-9810,2578,11512,5027,-8192
    .short 8192,1297,-11295,-3826,10438,6164,-9058,-8192
    .short 8192,-1297,-11295,3826,10438,-6164,-9058,8192
    .short 8192,-3826,-9058,9810,2578,-11512,5027,8192
    .short 8192,-6164,-5027,11512,-7223,-3826,11295,-8192
    .short 8192,-8192,0,8192,-11585,8192,0,-8192
    .short 8192,-9810,5027,1297,-7223,10935,-11295,8192
    .short 8192,-10935,9058,-6164,2578,1297,-5027,8192
    .short 8192,-11512,11295,-10935,10438,-9810,9058,-8192
.Lbasis3:
    .short 8192,10033,5793,0,0,0,0,0
    .short 8192,0,-11586,0,0,0,0,0
    .short 8192,-10033,5793,0,0,0,0,0
.Lbasis5:
    .short 8192,11019,9372,6810,3580,0,0,0
    .short 8192,6810,-3580,-11018,-9372,0,0,0
    .short 8192,0,-11584,0,11584,0,0,0
    .short 8192,-6810,-3580,11018,-9372,0,0,0
    .short 8192,-11019,9372,-6810,3580,0,0,0
.Lbasis6:
    .short 8192,11190,10033,8192,5793,2998,0,0
    .short 8192,8192,0,-8192,-11586,-8192,0,0
    .short 8192,2998,-10033,-8192,5793,11190,0,0
    .short 8192,-2998,-10033,8192,5793,-11190,0,0
    .short 8192,-8192,0,8192,-11586,8192,0,0
    .short 8192,-11190,10033,-8192,5793,-2998,0,0
.Lbasis7:
    .short 8192,11295,10438,9058,7223,5027,2578,0
    .short 8192,9058,2578,-5027,-10438,-11295,-7223,0
    .short 8192,5027,-7223,-11295,-2578,9058,10438,0
    .short 8192,0,-11585,0,11585,0,-11585,0
    .short 8192,-5027,-7223,11295,-2578,-9058,10438,0
    .short 8192,-9058,2578,5027,-10438,11295,-7223,0
    .short 8192,-11295,10438,-9058,7223,-5027,2578,0
.Lbasis8:
    .short 8192, 11363, 10703, 9633, 8192, 6437, 4433, 2260
    .short 8192, 9633, 4433, -2259, -8192, -11362, -10704, -6436
    .short 8192, 6437, -4433, -11362, -8192, 2261, 10704, 9633
    .short 8192, 2260, -10703, -6436, 8192, 9633, -4433, -11363
    .short 8192, -2260, -10703, 6436, 8192, -9633, -4433, 11363
    .short 8192, -6437, -4433, 11362, -8192, -2261, 10704, -9633
    .short 8192, -9633, 4433, 2259, -8192, 11362, -10704, 6436
    .short 8192, -11363, 10703, -9633, 8192, -6437, 4433, -2260
.Lbasis4:
    .short 16384,20995,15137,7373,0,-4926,-6270,-4176
    .short 16384,8697,-15137,-17799,0,11893,6270,-1730
    .short 16384,-8697,-15137,17799,0,-11893,6270,1730
    .short 16384,-20995,15137,-7373,0,4926,-6270,4176
.Lbasis2:
    .short -32768,-29692,0,10426,0,-6967,0,5906
    .short -32768,29692,0,-10426,0,6967,0,-5906
.text

/* rbx component, r12 block, r14 output. Preserve all three, r13 and rbp.
 * Use signed 32-bit products, clipping dequantization and the intermediate
 * pass only outside the physically useful range for 8-bit samples. */
.macro dequant off, dest
    movdqu \dest,[r12+\off]
    movdqu xmm0,[rbx+C_Q+\off]
    movdqa xmm1,\dest
    pmullw \dest,xmm0
    pmulhw xmm1,xmm0
    movdqa xmm0,\dest
    punpcklwd \dest,xmm1
    punpckhwd xmm0,xmm1
    packssdw \dest,xmm0
    pmaxsw \dest,[rip+.Lminval]
    pminsw \dest,[rip+.Lmaxval]
.endm
.macro prepare off, low, high
    dequant \off, \low
    dequant (\off+16), xmm2
    movdqa \high,\low
    punpcklwd \low,xmm2
    punpckhwd \high,xmm2
.endm
.macro accumulate lane, low, high
    pshufd xmm3,xmm2,\lane
    movdqa xmm4,xmm3
    pmaddwd xmm3,\low
    pmaddwd xmm4,\high
    paddd xmm0,xmm3
    paddd xmm1,xmm4
.endm

.Lidct:
    mov r8d,[rbx+C_N]
    cmp r8d,1
    je .Ldc_value
    cmp qword ptr [r12+128],0
    jne .Lmatrix
    /* DC only: the first pass multiplies by 4 exactly. Values clipped
     * by dequantization or the first pass already saturate in byte output. */
.Ldc_value:
    movsx eax,word ptr [r12]
    movzx edx,word ptr [rbx+C_Q]
    imul eax,edx
    add eax,1028
    sar eax,3
    xor ecx,ecx
    test eax,eax
    cmovs eax,ecx
    mov ecx,255
    cmp eax,ecx
    cmovg eax,ecx
    cmp r8d,1
    jne 1f
    mov [r14],al
    ret
1:  imul eax,eax,0x01010101
    movd xmm0,eax
    punpckldq xmm0,xmm0
    mov edx,[rbx+C_PS]
    mov rsi,r14
    mov ecx,r8d
    cmp r8d,8
    je .Ldc8
    /* Two overlapping 2-, 4- or 8-byte stores span exactly n bytes. */
    cmp r8d,4
    jb .Ldc23
    cmp r8d,8
    ja .Ldc_large
.Ldc47:
    mov [rsi],eax
    mov [rsi+r8-4],eax
    add rsi,rdx
    dec ecx
    jnz .Ldc47
    ret
.Ldc23:
    mov [rsi],ax
    mov [rsi+r8-2],ax
    add rsi,rdx
    dec ecx
    jnz .Ldc23
    ret
.Ldc_large:
    movq [rsi],xmm0
    movq [rsi+r8-8],xmm0
    add rsi,rdx
    dec ecx
    jnz .Ldc_large
    ret
.Ldc8:
    .rept 7
        movq [rsi],xmm0
        add rsi,rdx
    .endr
    movq [rsi],xmm0
    ret
.Lmatrix:
    prepare 0,xmm8,xmm9
    prepare 32,xmm10,xmm11
    prepare 64,xmm12,xmm13
    prepare 96,xmm14,xmm15
    lea rdi,[rip+.Lbasis8]
    mov ecx,11
    cmp r8d,8
    je 1f
    mov rdi,[r15+J_SCRATCH+8]
    mov ecx,[r15+J_SCRATCH+4]
1:  movd xmm5,ecx
    mov eax,1
    shl eax,cl
    shr eax,1                  /* rounding bias for first pass */
    movd xmm6,eax
    pshufd xmm6,xmm6,0
    add ecx,7
    movd xmm7,ecx
    shl eax,7
    imul r10d,eax,257           /* rounding bias + 128 output levels */
    mov r11d,[rbx+C_PS]
    mov rsi,r14
    xor r9d,r9d
.Lidct_y:
    movdqa xmm2,[rdi+r9]
    pxor xmm0,xmm0
    pxor xmm1,xmm1
    accumulate 0,xmm8,xmm9
    accumulate 0x55,xmm10,xmm11
    accumulate 0xaa,xmm12,xmm13
    accumulate 0xff,xmm14,xmm15
    cmp r8d,2
    jne 1f
    pxor xmm2,xmm2
    pxor xmm3,xmm3
    psubd xmm2,xmm0
    psubd xmm3,xmm1
    movdqa xmm0,xmm2
    movdqa xmm1,xmm3
1:  paddd xmm0,xmm6
    paddd xmm1,xmm6
    psrad xmm0,xmm5
    psrad xmm1,xmm5
    packssdw xmm0,xmm1
    pmaxsw xmm0,[rip+.Lminpass]
    pminsw xmm0,[rip+.Lmaxpass]
    cmp r8d,8
    je .Lx8
    lea rcx,[r15+J_SCRATCH+31]
    and rcx,-16
    xor edx,edx
.Lidct_x4:
    pshufd xmm1,xmm0,0
    pshufd xmm2,xmm0,0x55
    pshufd xmm3,xmm0,0xaa
    pshufd xmm4,xmm0,0xff
    pmaddwd xmm1,[rcx]
    pmaddwd xmm2,[rcx+16]
    pmaddwd xmm3,[rcx+32]
    pmaddwd xmm4,[rcx+48]
    paddd xmm1,xmm2
    paddd xmm3,xmm4
    paddd xmm1,xmm3
    cmp r8d,2
    jne 1f
    pxor xmm2,xmm2
    psubd xmm2,xmm1
    movdqa xmm1,xmm2
1:  movd xmm2,r10d
    pshufd xmm2,xmm2,0
    paddd xmm1,xmm2
    psrad xmm1,xmm7
    packssdw xmm1,xmm1
    packuswb xmm1,xmm1
    mov eax,r8d
    sub eax,edx
    cmp eax,4
    jb .Lxtail
    movd [rsi+rdx],xmm1
    add edx,4
    add rcx,64
    cmp edx,r8d
    jb .Lidct_x4
    jmp .Lnext_y
.Lxtail:
    movd ecx,xmm1
    cmp eax,1
    je 1f
    mov [rsi+rdx],cx
    cmp eax,2
    je .Lnext_y
    shr ecx,16
    add edx,2
1:  mov [rsi+rdx],cl
.Lnext_y:
    add rsi,r11
    add r9d,16
    mov eax,r8d
    shl eax,4
    cmp r9d,eax
    jb .Lidct_y
    ret

/* Horizontal full-size IDCT. A mirrored basis row negates just the odd
 * terms; reuse the even sum (including bias) and add/subtract the odd. */
.Lx8:
    pshuflw xmm0,xmm0,0xd8
    pshufhw xmm0,xmm0,0xd8
    pshufd xmm1,xmm0,0
    pshufd xmm2,xmm0,0xaa
    pshufd xmm3,xmm0,0x55
    pshufd xmm4,xmm0,0xff
    pmaddwd xmm1,[rip+.Leven02]
    pmaddwd xmm2,[rip+.Leven46]
    pmaddwd xmm3,[rip+.Lodd13]
    pmaddwd xmm4,[rip+.Lodd57]
    paddd xmm1,[rip+.Lbias18]
    paddd xmm1,xmm2
    paddd xmm3,xmm4
    movdqa xmm0,xmm1
    paddd xmm0,xmm3
    psubd xmm1,xmm3
    psrad xmm0,18
    psrad xmm1,18
    pshufd xmm1,xmm1,0x1b
    packssdw xmm0,xmm1
    paddw xmm0,[rip+.Lplus128]
    packuswb xmm0,xmm0
    movq [rsi],xmm0
    jmp .Lnext_y

/* Full-size AVX2 transform. Keep a whole row of eight signed products
 * in one register. Multiply both halves before saturating (large signed
 * coefficients and 16-bit quantizers need not fit a low-word product). */
.section .rodata
.balign 32
.Lvmin:   .fill 16,2,-4096
.Lvmax:   .fill 16,2,4096
.Lvminp:  .fill 16,2,-8192
.Lvmaxp:  .fill 16,2,8192
.Lvbias:  .fill 8,4,1024
.Lvlevel: .fill 8,4,(128<<18)+(1<<17)
.Lvperm:
    .rept 2
    .byte 0,1,4,5,2,3,6,7,8,9,12,13,10,11,14,15
    .endr
.Lred15:  .short 13172
.Lblue15: .short -7471
.text
.macro v_dequant off, out
    vmovdqu ymm0,[r12+\off]
    vmovdqu ymm1,[rbx+C_Q+\off]
    vpmullw ymm2,ymm0,ymm1
    vpmulhw ymm3,ymm0,ymm1
    vpunpcklwd ymm0,ymm2,ymm3
    vpunpckhwd ymm1,ymm2,ymm3
    vpackssdw \out,ymm0,ymm1
    vpmaxsw \out,\out,[rip+.Lvmin]
    vpminsw \out,\out,[rip+.Lvmax]
.endm

/* Pair rows f,f+2 in the low lane, f+1,f+3 in the high lane,
 * then concatenate lanes across all eight columns. */
.macro v_prepare off, even, odd
    v_dequant \off, ymm4
    v_dequant (\off+32), ymm5
    vpunpcklwd ymm0,ymm4,ymm5
    vpunpckhwd ymm1,ymm4,ymm5
    vperm2i128 \even,ymm0,ymm1,0x20
    vperm2i128 \odd,ymm0,ymm1,0x31
.endm

/* Mirrors of row i have the same even terms and negated odd terms.
 * After vertical rounding/clipping, process rows i and 7-i together,
 * one per 128-bit lane. Horizontal bias includes the output level. */
.macro v_rows i, dst, mirror
    vpbroadcastd ymm0,dword ptr [rip+.Leven02+4*\i]
    vpbroadcastd ymm1,dword ptr [rip+.Leven46+4*\i]
    vpbroadcastd ymm2,dword ptr [rip+.Lodd13+4*\i]
    vpbroadcastd ymm3,dword ptr [rip+.Lodd57+4*\i]
    vpmaddwd ymm0,ymm0,ymm8
    vpmaddwd ymm1,ymm1,ymm10
    vpmaddwd ymm2,ymm2,ymm9
    vpmaddwd ymm3,ymm3,ymm11
    vpaddd ymm0,ymm0,[rip+.Lvbias]
    vpaddd ymm0,ymm0,ymm1
    vpaddd ymm2,ymm2,ymm3
    vpaddd ymm1,ymm0,ymm2
    vpsubd ymm0,ymm0,ymm2
    vpsrad ymm1,ymm1,11
    vpsrad ymm0,ymm0,11
    vpackssdw ymm0,ymm1,ymm0
    vpmaxsw ymm0,ymm0,[rip+.Lvminp]
    vpminsw ymm0,ymm0,[rip+.Lvmaxp]
    vpermq ymm0,ymm0,0xd8
    vpshufb ymm0,ymm0,[rip+.Lvperm]
    vpshufd ymm1,ymm0,0
    vpshufd ymm2,ymm0,0xaa
    vpshufd ymm3,ymm0,0x55
    vpshufd ymm4,ymm0,0xff
    vpmaddwd ymm1,ymm1,ymm12
    vpmaddwd ymm2,ymm2,ymm13
    vpmaddwd ymm3,ymm3,ymm14
    vpmaddwd ymm4,ymm4,ymm15
    vpaddd ymm1,ymm1,[rip+.Lvlevel]
    vpaddd ymm1,ymm1,ymm2
    vpaddd ymm3,ymm3,ymm4
    vpaddd ymm0,ymm1,ymm3
    vpsubd ymm1,ymm1,ymm3
    vpsrad ymm0,ymm0,18
    vpsrad ymm1,ymm1,18
    vpshufd ymm1,ymm1,0x1b
    vpackssdw ymm0,ymm0,ymm1
    vpackuswb ymm0,ymm0,ymm0
    vmovq \dst,xmm0
    vextracti128 xmm1,ymm0,1
    vmovq \mirror,xmm1
.endm

.Lplane8_avx:
    vbroadcasti128 ymm12,[rip+.Leven02]
    vbroadcasti128 ymm13,[rip+.Leven46]
    vbroadcasti128 ymm14,[rip+.Lodd13]
    vbroadcasti128 ymm15,[rip+.Lodd57]
    mov edx,[rbx+C_PS]
    lea rcx,[rdx+rdx*2]
    mov r8d,[rbx+C_STRIDE]
    imul eax,[rbx+C_BW],BLOCK_BYTES
    sub r8d,eax
    movzx r10d,word ptr [rbx+C_Q]
.Lvblock_row:
    mov r9d,[rbx+C_BW]
    .p2align 4
.Lvinverse:
    lea rsi,[r14+rdx*4]
    cmp qword ptr [r12+128],0
    je .Lvdc
    v_prepare 0, ymm8, ymm9
    v_prepare 64, ymm10, ymm11
    v_rows 0,[r14],[rsi+rcx]
    v_rows 1,[r14+rdx],[rsi+rdx*2]
    v_rows 2,[r14+rdx*2],[rsi+rdx]
    v_rows 3,[r14+rcx],[rsi]
.Lvnext:
    add r12,BLOCK_BYTES
    add r14,8
    dec r9d
    jnz .Lvinverse
    add r12,r8
    lea r14,[rsi+rcx+8]
    dec r13d
    jnz .Lvblock_row
    vzeroupper
    jmp .Lplane_done
.Lvdc:
    movsx eax,word ptr [r12]
    imul eax,r10d
    add eax,1028
    sar eax,3
    vmovd xmm0,eax
    vpackssdw xmm0,xmm0,xmm0
    vpackuswb xmm0,xmm0,xmm0
    vpbroadcastb xmm0,xmm0
    vmovq [r14],xmm0
    vmovq [r14+rdx],xmm0
    vmovq [r14+rdx*2],xmm0
    vmovq [r14+rcx],xmm0
    vmovq [rsi],xmm0
    vmovq [rsi+rdx],xmm0
    vmovq [rsi+rdx*2],xmm0
    vmovq [rsi+rcx],xmm0
    jmp .Lvnext

.Lbasis:
    mov ecx,11
    lea rdi,[rip+.Lbasis10]
    cmp r8d,10
    je 1f
    lea rdi,[rip+.Lbasis12]
    cmp r8d,12
    je 1f
    lea rdi,[rip+.Lbasis14]
    cmp r8d,14
    je 1f
    lea rdi,[rip+.Lbasis7]
    cmp r8d,7
    je 1f
    lea rdi,[rip+.Lbasis6]
    cmp r8d,6
    je 1f
    lea rdi,[rip+.Lbasis5]
    cmp r8d,5
    je 1f
    lea rdi,[rip+.Lbasis3]
    cmp r8d,3
    je 1f
    lea rdi,[rip+.Lbasis4]
    inc ecx
    cmp r8d,4
    je 1f
    lea rdi,[rip+.Lbasis2]
    inc ecx
1:  ret

/* The first pair is scalar (replicated left boundary). Each interior
 * group reads exactly eight neighbors on either side plus eight centers,
 * so a true right-edge neighbor always exists. v(i) = 3*a(i)+b(i);
 * output (3*v(i)+v(i+/-1)+bias)>>4 with complementary biases. */
.macro v_weighted dest, off
    movq \dest,[r8+rsi+\off]
    movq xmm4,[r9+rsi+\off]
    punpcklbw \dest,xmm7
    punpcklbw xmm4,xmm7
    movdqa xmm3,\dest
    paddw \dest,\dest
    paddw xmm3,xmm4
    paddw \dest,xmm3
.endm
.Lfancy_check:
    cmp r10d,10
    jb .Lfancy
    mov eax,[rbx+C_VX]
    add eax,7
    mov edx,15
    sub edx,eax
    movd xmm5,eax
    movd xmm6,edx
    pshuflw xmm5,xmm5,0
    pshuflw xmm6,xmm6,0
    punpcklqdq xmm5,xmm5
    punpcklqdq xmm6,xmm6
    pxor xmm7,xmm7
    mov esi,1
.Lfancy16:
    v_weighted xmm0,-1
    v_weighted xmm1,0
    v_weighted xmm2,1
    movdqa xmm3,xmm1
    paddw xmm1,xmm1
    paddw xmm1,xmm3
    paddw xmm0,xmm5
    paddw xmm2,xmm6
    paddw xmm0,xmm1
    paddw xmm2,xmm1
    psrlw xmm0,4
    psrlw xmm2,4
    packuswb xmm0,xmm0
    packuswb xmm2,xmm2
    punpcklbw xmm0,xmm2
    movdqu [rdi+rsi*2],xmm0
    add esi,8
    lea eax,[rsi+8]
    cmp eax,r10d
    jb .Lfancy16
    add esi,esi
    jmp .Lfancy
