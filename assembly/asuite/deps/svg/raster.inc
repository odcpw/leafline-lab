.section .rodata
.Lmime:
 .byte 1
 .asciz "data:image/png;base64,"
 .byte 2
 .asciz "data:image/jpeg;base64,"
 .byte 2
 .asciz "data:image/jpg;base64,"
 .byte 3
 .asciz "data:image/gif;base64,"
 .byte 4
 .asciz "data:image/webp;base64,"
 .byte 0
.balign 16
.Lhalves: .double 0.5,0.5
.Lweights: .double 256,256
.Lunit: .word 256,256,256,256,256,256,256,256
.Lflipx: .quad 0x8000000000000000,0
.Lflipy: .quad 0,0x8000000000000000
.Ldetmin: .double 1.0e-18
.balign 16
.Llower: .fill 16,1,32
.LalphaStart: .fill 16,1,128-'a'
.LalphaEnd: .fill 16,1,128+26
.LdigitStart: .fill 16,1,128-'0'
.LdigitEnd: .fill 16,1,128+10
.Lplus: .fill 16,1,'+'
.Lslash: .fill 16,1,'/'
/* Mask the leading 1..4 interior pixels before complete groups. */
.LedgeMask: .long -1,-1,-1,-1,0,0,0,0
.Lones: .double 1,1
.LsafeRound: .double 0.49999999

.text

.Ldrawimage:
 save5 128
 mov rbx,rdi
 mov r12,rsi
 mov r13,[r12+CTX]
 dec dword ptr [r13+C_IMAGES]
 js .Limgbad
 /* Same immutable DOM, same exact image node. Still charge this
  * render's independent image/pixel budgets, resample every canvas. */
 mov rdx,[r13+C_MEMO]
 test rdx,rdx
 jz .Lload_image
 cmp [rdx+8],rbx
 jne .Lload_image
 mov r15,[rdx+16]
 mov rax,[rdx+24]
 mov [rsp+64],rax
 mov ecx,[rdx+32]
 mov [rsp+72],ecx
 imul eax,[rdx+28]
 sub [r13+C_PIXELS],eax
 js .Limgbad
 jmp .Lloaded_image
.Lload_image:
 prop rbx,href
 test rax,rax
 jnz 1f
 prop rbx,xhref
 test rax,rax
 jz .Limgbad
1: mov r14,rax
 mov rdi,rax
 mov rsi,r13
 lea rdx,[rsp+64]
 call .Ldatauri
 mov r15,rax
 mov rdi,r14
 call .Lxfree
 test r15,r15
 jz .Limgbad
 mov rdx,[r13+C_MEMO]
 test rdx,rdx
 jz .Lloaded_image
 cmp qword ptr [rdx+8],0
 jne .Lloaded_image
 mov rax,[rsp+64]
 mov ecx,eax
 imul ecx,[rsp+68]
 cmp ecx,4194304             /* at most 16 MiB; worker lifetime only */
 ja .Lloaded_image
 cmp ecx,65536
 jb .Lloaded_image
 mov [rdx+8],rbx
 mov [rdx+16],r15
 mov [rdx+24],rax
 mov eax,[rsp+72]
 mov [rdx+32],eax
.Lloaded_image:
 pxor xmm0,xmm0
 movups [rsp],xmm0
 movq xmm0,[rsp+64]
 cvtdq2pd xmm0,xmm0
 movupd [rsp+16],xmm0
 number x,VW,32
 number y,VH,40
 dimension width,VW,48,rsp,16,.Limgempty
 dimension height,VH,56,rsp,24,.Limgempty
 mov rdi,rbx
 mov rsi,r12
 mov rdx,rsp
 lea rcx,[rsp+32]
 call .Lfit
 test eax,eax
 jz .Limgfree
 mov rdi,[r12+SURF]
 mov rsi,r15
 mov rdx,[rsp+64]
 mov rcx,r12
 mov r8,rsp
 mov r9d,[rsp+72]
 call .Lsample
 jmp .Limgfree
.Limgempty:
 mov eax,1
.Limgfree:
 mov rdx,[r13+C_MEMO]
 test rdx,rdx
 jz .Limgdrop
 cmp [rdx+16],r15
 je .Limgout
.Limgdrop:
 mov ebx,eax
 mov rdi,r15
 call free@PLT
 mov eax,ebx
 jmp .Limgout
.Limgbad:
 xor eax,eax
.Limgout:
 done5 128

/* (NUL-terminated href, budget, out-wh-kind) -> premultiplied BGRA (opaque RGBA for JPEG).
 * Exact MIME endpoints only. No generic URL handling or recursive SVG. */
.Ldatauri:
 save5 16
 mov rbx,rdi
 mov r12,rsi
 mov r13,rdx
 lea r14,[rip+.Lmime]
1: cmp byte ptr [r14],0
 je .Luribad
 lea rdi,[r14+1]
 call strlen@PLT
 mov r15,rax
 mov rdi,rbx
 lea rsi,[r14+1]
 mov rdx,rax
 call strncasecmp@PLT
 test eax,eax
 jz .Luricheck
 lea r14,[r14+r15+2]
 jmp 1b
.Luricheck:
 add rbx,r15
 /* Check uninterrupted runs of 16 alphabet bytes. Never read beyond
  * the terminator. Fold case, bias ranges to -128 and compare signed. */
 mov rdi,rbx
 call strlen@PLT
 mov rdi,rbx
 movdqa xmm4,[rip+.LalphaEnd]
 movdqa xmm5,[rip+.LdigitEnd]
 movdqa xmm6,[rip+.Lplus]
 movdqa xmm7,[rip+.Lslash]
 cmp rax,16
 jb .Lurirest
.Luriblock:
 movdqu xmm0,[rdi]
 movdqa xmm1,xmm0
 por xmm1,[rip+.Llower]
 paddb xmm1,[rip+.LalphaStart]
 movdqa xmm2,xmm4
 pcmpgtb xmm2,xmm1
 movdqa xmm1,xmm0
 paddb xmm1,[rip+.LdigitStart]
 movdqa xmm3,xmm5
 pcmpgtb xmm3,xmm1
 por xmm2,xmm3
 movdqa xmm1,xmm0
 pcmpeqb xmm1,xmm6
 pcmpeqb xmm0,xmm7
 por xmm0,xmm1
 por xmm0,xmm2
 pmovmskb ecx,xmm0
 cmp ecx,65535
 jne .Lurirest
 add rdi,16
 sub rax,16
 cmp rax,16
 jae .Luriblock
.Lurirest:
 /* Whitespace and padding (including all that follows) use the
  * original grammar. The preceding count fits in the 12 MiB limit. */
 mov rcx,rdi
 sub rcx,rbx
 xor edx,edx
1: movzx eax,byte ptr [rdi]
 inc rdi
 test eax,eax
 jz 3f
 cmp eax,32
 je 1b
 lea esi,[rax-9]
 cmp esi,4
 jbe 1b
 inc ecx
 cmp eax,'='
 je 2f
 test edx,edx
 jnz .Luribad
 cmp eax,'/'
 je 1b
 cmp eax,'+'
 je 1b
 lea esi,[rax-'0']
 cmp esi,9
 jbe 1b
 or eax,32
 sub eax,'a'
 cmp eax,25
 jbe 1b
 jmp .Luribad
2: inc edx
 cmp edx,2
 jbe 1b
 jmp .Luribad
3: test ecx,ecx
 jz .Luribad
 test ecx,3
 jnz .Luribad
 mov rdi,rbx
 mov rsi,rsp
 call g_base64_decode@PLT
 test rax,rax
 jz .Luribad
 mov rbx,rax
 mov rdi,rax
 mov rsi,[rsp]
 movzx edx,byte ptr [r14]
 mov rcx,r12
 mov r8,r13
 call .Ldecode
 mov r15,rax
 mov rdi,rbx
 call g_free@PLT
 mov rax,r15
 jmp 1f
.Luribad:
 xor eax,eax
1: done5 16

/* Decode straight RGBA in bounded, tightly packed memory. Header and
 * decoder calls use exactly the same bytes. Stack: outgoing args 0..23,
 * dimensions 32..39, JPEG state 40..55, out pointer 56, png_image 64. */
.Ldecode:
 save5 176
 mov rbx,rdi
 mov r12,rsi
 mov r13d,edx
 mov r14,rcx
 mov [rsp+56],r8
 xor r15d,r15d
 cmp rsi,8
 jb .Ldecout
 cmp rsi,8388608
 ja .Ldecout
 cmp edx,1
 je .LdecPNG
 cmp edx,2
 je .LdecJPEG
 lea rdx,[rsp+32]
 lea rcx,[rsp+36]
 cmp r13d,3
 jne 1f
 call aed_gif_info@PLT
 jmp 2f
1: call WebPGetInfo@PLT
2: test eax,eax
 jz .Ldecout
 jmp .Ldecsize
.LdecPNG:
 lea rdi,[rsp+64]
 mov ecx,13
 xor eax,eax
 rep stosq
 mov dword ptr [rsp+72],1
 lea rdi,[rsp+64]
 mov rsi,rbx
 mov rdx,r12
 call png_image_begin_read_from_memory@PLT
 test eax,eax
 jz .Ldecclean
 mov rax,[rsp+76]
 mov [rsp+32],rax
 jmp .Ldecsize
.LdecJPEG:
 call tjInitDecompress@PLT
 test rax,rax
 jz .Ldecout
 mov [rsp+40],rax
 mov rdi,rax
 mov rsi,rbx
 mov rdx,r12
 lea rcx,[rsp+32]
 lea r8,[rsp+36]
 lea r9,[rsp+48]
 lea rax,[rsp+52]
 mov [rsp],rax
 call tjDecompressHeader3@PLT
 test eax,eax
 jne .Ldecclean
.Ldecsize:
 mov eax,[rsp+32]
 mov ecx,[rsp+36]
 lea edx,[rax-1]
 cmp edx,8191
 ja .Ldecclean
 lea edx,[rcx-1]
 cmp edx,8191
 ja .Ldecclean
 imul eax,ecx
 sub [r14+C_PIXELS],eax
 js .Ldecclean
 mov r14d,eax
 lea edi,[rax*4]
 call malloc@PLT
 test rax,rax
 jz .Ldecclean
 mov r15,rax
 cmp r13d,1
 je .Lpngread
 cmp r13d,2
 je .Ljpgread
 mov rdi,rbx
 mov rsi,r12
 mov rdx,r15
 cmp r13d,3
 jne .Lwebread
 mov ecx,[rsp+32]
 mov r8d,[rsp+36]
 call aed_gif_rgba@PLT
 test eax,eax
 jnz .Lconvert
 jmp .Ldecfail
.Lwebread:
 lea ecx,[r14*4]
 mov r8d,[rsp+32]
 shl r8d,2
 call WebPDecodeRGBAInto@PLT
 test rax,rax
 jnz .Lconvert
 jmp .Ldecfail
.Lpngread:
 mov dword ptr [rsp+84],3
 lea rdi,[rsp+64]
 xor esi,esi
 mov rdx,r15
 xor ecx,ecx
 xor r8d,r8d
 call png_image_finish_read@PLT
 test eax,eax
 jnz .Lconvert
 jmp .Ldecfail
.Ljpgread:
 mov rdi,[rsp+40]
 mov rsi,rbx
 mov rdx,r12
 mov rcx,r15
 mov r8d,[rsp+32]
 xor r9d,r9d
 mov eax,[rsp+36]
 mov [rsp],rax
 mov qword ptr [rsp+8],7
 mov qword ptr [rsp+16],32768
 call tjDecompress2@PLT
 test eax,eax
 jz .Lconvert
.Ldecfail:
 mov rdi,r15
 call free@PLT
 xor r15d,r15d
 jmp .Ldecclean
.Lconvert:
 mov rax,[rsp+32]
 mov rdx,[rsp+56]
 mov [rdx],rax
 mov [rdx+8],r13d
 /* TJPF_RGBA is opaque. Channel order commutes with both filters;
  * swizzle after resampling rather than rewriting the source. */
 cmp r13d,2
 je .Ldecclean
 overinit
 xor ecx,ecx
1: movd xmm0,[r15+rcx*4]
 punpcklbw xmm0,xmm7
 pshuflw xmm0,xmm0,0xc6
 pshuflw xmm1,xmm0,255
 mov eax,255
 pinsrw xmm0,eax,3
 pmullw xmm0,xmm1
 div255 xmm0,xmm1
 packuswb xmm0,xmm0
 movd [r15+rcx*4],xmm0
 inc ecx
 cmp ecx,r14d
 jb 1b
.Ldecclean:
 cmp r13d,2
 jne 1f
 mov rdi,[rsp+40]
 call tjDestroy@PLT
 jmp .Ldecout
1: cmp r13d,1
 jne .Ldecout
 lea rdi,[rsp+64]
 call png_image_free@PLT
.Ldecout:
 mov rax,r15
 done5 176

/* Interpolate two adjacent premultiplied source texels, clamping the right
 * and lower neighbors to the image boundary. Weights sum to 256. */
.macro interp dst, p
 movd \dst,[\p]
 movd xmm1,[\p+rax*4]
 punpcklbw \dst,xmm7
 punpcklbw xmm1,xmm7
 pmullw \dst,xmm3
 pmullw xmm1,xmm4
 paddw \dst,xmm1
 paddw \dst,xmm6
 psrlw \dst,8
.endm

/* Inverse affine map, sampling pixel centers in source coordinates.
 * xmm8 = inverse x step, xmm9 = y step, xmm10 = row start, xmm11 = pos,
 * xmm12 = source size, xmm13 = max index, xmm14 and xmm15 = constants. */
.Lsample:
 save5 80
 mov [rsp+60],r9d
 mov rbx,rdi
 mov rdi,[rbx+16]
 mov r12d,edx
 shr rdx,32
 mov r13d,edx
 movd xmm12,r12d
 movd xmm0,r13d
 punpckldq xmm12,xmm0
 cvtdq2pd xmm12,xmm12
 movapd xmm13,xmm12
 movsd xmm0,[rip+.Lone]
 unpcklpd xmm0,xmm0
 subpd xmm13,xmm0
 movupd xmm12,[r8+16]
 movupd xmm0,[r8]
 movapd [rsp+64],xmm0
 movapd xmm14,[rip+.Lhalves]
 movdqa xmm15,[rip+.Lunit]
 movsd xmm0,[rcx]
 mulsd xmm0,[rcx+24]
 movsd xmm1,[rcx+8]
 mulsd xmm1,[rcx+16]
 subsd xmm0,xmm1
 movapd xmm1,xmm0
 andpd xmm1,[rip+.Labs]
 ucomisd xmm1,[rip+.Ldetmin]
 jb .Lsampledone
 unpcklpd xmm0,xmm0
 movsd xmm8,[rcx+24]
 movhpd xmm8,[rcx+8]
 xorpd xmm8,[rip+.Lflipy]
 divpd xmm8,xmm0
 movsd xmm9,[rcx+16]
 movhpd xmm9,[rcx]
 xorpd xmm9,[rip+.Lflipx]
 divpd xmm9,xmm0
 movupd xmm1,[rcx+32]
 movapd xmm10,xmm14
 subpd xmm10,xmm1
 movapd xmm0,xmm10
 unpcklpd xmm10,xmm10
 unpckhpd xmm0,xmm0
 mulpd xmm10,xmm8
 mulpd xmm0,xmm9
 addpd xmm10,xmm0
 /* A shrinking, axis-aligned map partitions the entire source into
  * nonoverlapping footprints; integrate these rather than point-sampling
  * the high-frequency artwork. Skews use the bounded linear filter. */
 mov dword ptr [rsp+56],0
 movsd xmm0,xmm9
 movapd xmm1,xmm8
 unpckhpd xmm1,xmm1
 unpcklpd xmm0,xmm1
 pxor xmm1,xmm1
 cmpeqpd xmm0,xmm1
 movmskpd eax,xmm0
 cmp eax,3
 jne 1f
 movapd xmm0,xmm8
 shufpd xmm0,xmm9,2
 andpd xmm0,[rip+.Labs]
 movsd xmm1,[rip+.Lone]
 unpcklpd xmm1,xmm1
 movapd xmm2,xmm1
 cmplepd xmm1,xmm0
 movmskpd eax,xmm1
 cmp eax,3
 jne 1f
 cmpltpd xmm2,xmm0
 movmskpd eax,xmm2
 test eax,eax
 jz 1f
 mulpd xmm0,xmm14
 movapd [rsp],xmm0
 mov dword ptr [rsp+56],1
#ifndef ASVG_SSE2
 /* Each render probes independently; no process-wide state. Select the
  * regrouped path only for nearest rounding with ordinary subnormals. */
 stmxcsr [rsp+16]
 test dword ptr [rsp+16],0xe040
 jnz 1f
 push rbx
 xor eax,eax
 cpuid
 cmp eax,7
 jb 2f
 mov eax,1
 cpuid
 and ecx,0x1c000000
 cmp ecx,0x1c000000
 jne 2f
 xor ecx,ecx
 xgetbv
 and eax,6
 cmp eax,6
 jne 2f
 mov eax,7
 xor ecx,ecx
 cpuid
 test ebx,32
 jz 2f
 mov dword ptr [rsp+8+56],2
2: pop rbx
#endif
1: overinit
 xor r15d,r15d
.Lsamplerow:
 movapd xmm11,xmm10
 xor r14d,r14d
.Lsamplecol:
 movapd xmm0,[rsp+64]
 cmplepd xmm0,xmm11
 movapd xmm1,xmm11
 cmpltpd xmm1,xmm12
 andpd xmm0,xmm1
 movmskpd eax,xmm0
 cmp eax,3
 jne .Lsamplenext
 cmp dword ptr [rsp+56],0
 jne .Lboxpixel
 movapd xmm0,xmm11
 subpd xmm0,xmm14
 maxpd xmm0,xmm7
 minpd xmm0,xmm13
 cvttpd2dq xmm1,xmm0
 movd ecx,xmm1
 cvtdq2pd xmm2,xmm1
 psrldq xmm1,4
 movd edx,xmm1
 subpd xmm0,xmm2
 mulpd xmm0,[rip+.Lweights]
 cvtpd2dq xmm0,xmm0
 packssdw xmm0,xmm0
 pshuflw xmm4,xmm0,0
 pshuflw xmm2,xmm0,0x55
 movdqa xmm3,xmm15
 psubw xmm3,xmm4
 mov r9d,edx
 imul r9d,r12d
 add r9d,ecx
 lea r9,[rsi+r9*4]
 lea r10,[r9+r12*4]
 inc edx
 cmp edx,r13d
 cmovae r10,r9
 xor eax,eax
 inc ecx
 cmp ecx,r12d
 setb al
 interp xmm0,r9
 /* Save horizontal result outside the register scratch set. */
 movq [rsp-8],xmm0
 interp xmm0,r10
 movdqa xmm1,xmm15
 psubw xmm1,xmm2
 movq xmm4,[rsp-8]
 pmullw xmm4,xmm1
 pmullw xmm0,xmm2
 paddw xmm0,xmm4
 paddw xmm0,xmm6
 psrlw xmm0,8
.Lcomposepixel:
 cmp dword ptr [rsp+60],2
 jne 1f
 pshuflw xmm0,xmm0,0xc6
1: over [rdi+r14*4]
.Lsamplenext:
 addpd xmm11,xmm8
 inc r14d
 cmp r14d,[rbx]
 jb .Lsamplecol
 addpd xmm10,xmm9
 mov eax,[rbx+8]
 add rdi,rax
 inc r15d
 cmp r15d,[rbx+4]
 jb .Lsamplerow
.Lsampledone:
 mov eax,1
 done5 80

/* A pixel is an area, not its center. Integrate source texels over the
 * clipped box [lo,hi]; edge texels contribute their overlap fraction.
 * Each source pixel participates in at most four destination boxes. */
.Lboxpixel:
 movapd xmm0,xmm11
 subpd xmm0,[rsp]
 maxpd xmm0,[rsp+64]
 movapd xmm1,xmm11
 addpd xmm1,[rsp]
 minpd xmm1,xmm12
 movapd [rsp+16],xmm0
 movapd [rsp+32],xmm1
 movapd xmm2,xmm1
 subpd xmm2,xmm0
 movapd xmm3,xmm2
 unpckhpd xmm3,xmm3
 mulsd xmm2,xmm3
 movsd [rsp+48],xmm2
 cvttpd2dq xmm0,xmm0
 movd r8d,xmm0
 psrldq xmm0,4
 movd r9d,xmm0
#ifndef ASVG_SSE2
 cmp dword ptr [rsp+56],2
 je .Lboxwide
.Lboxscalar:
#endif
 pxor xmm4,xmm4
 pxor xmm5,xmm5
.Lboxrow:
 mov eax,r9d
 imul eax,r12d
 lea r10,[rsi+rax*4]
 cvtsi2sd xmm3,r9d
 movapd xmm1,xmm3
 addsd xmm3,[rip+.Lone]
 minsd xmm3,[rsp+40]
 maxsd xmm1,[rsp+24]
 subsd xmm3,xmm1
 mov edx,r8d
.Lboxcol:
 cvtsi2sd xmm2,edx
 movapd xmm1,xmm2
 addsd xmm2,[rip+.Lone]
 minsd xmm2,[rsp+32]
 maxsd xmm1,[rsp+16]
 subsd xmm2,xmm1
 mulsd xmm2,xmm3
 unpcklpd xmm2,xmm2
 movd xmm0,[r10+rdx*4]
 punpcklbw xmm0,xmm7
 punpcklwd xmm0,xmm7
 cvtdq2pd xmm1,xmm0
 psrldq xmm0,8
 cvtdq2pd xmm0,xmm0
 mulpd xmm1,xmm2
 mulpd xmm0,xmm2
 addpd xmm4,xmm1
 addpd xmm5,xmm0
 inc edx
 cvtsi2sd xmm1,edx
 ucomisd xmm1,[rsp+32]
 jb .Lboxcol
 inc r9d
 cvtsi2sd xmm1,r9d
 ucomisd xmm1,[rsp+40]
 jb .Lboxrow
 movsd xmm0,[rsp+48]
 unpcklpd xmm0,xmm0
 divpd xmm4,xmm0
 divpd xmm5,xmm0
 cvtpd2dq xmm4,xmm4
 cvtpd2dq xmm5,xmm5
 punpcklqdq xmm4,xmm5
 packssdw xmm4,xmm4
 movdqa xmm0,xmm4
 movdqa xmm5,[rip+.Lff]
 jmp .Lcomposepixel

#ifndef ASVG_SSE2
/* Split the footprint into 3x3 rectangles: two fractional borders and
 * the full interior on each axis. Keep channel sums exact in words,
 * applying weights only to the nine resulting vectors. Clipped boxes,
 * negative steps and slice all use the original lo/hi calculation.
 * xmm8..12 hold the loop state. r10, r11 = left and right pixels.
 * r13 = negative length of the full-vector run. r8d:r9d remain available to retry in source order. */
/* Leading 1..4 interior pixels use a fault-suppressing masked load;
 * remaining interior pixels are integral groups of four, traversed
 * using the right edge pointer and a negative index. */
.macro strip first
 vmovd xmm0,[r10]
 vpinsrd xmm0,xmm0,[r11],1
 vpmaskmovd xmm3,xmm15,[r10+4]
 .if \first
 vpmovzxbw xmm1,xmm0
 vpmovzxbw ymm2,xmm3
 .else
 vpmovzxbw xmm0,xmm0
 vpaddw xmm1,xmm1,xmm0
 vpmovzxbw ymm3,xmm3
 vpaddw ymm2,ymm2,ymm3
 .endif
 mov rax,r13
 test rax,rax
 jz 4f
3: vpmovzxbw ymm0,[r11+rax*4]
 vpaddw ymm2,ymm2,ymm0
 add rax,4
 jnz 3b
4: lea r10,[r10+r12*4]
 lea r11,[r11+r12*4]
.endm
/* Fold the interior to four sums and combine with weighted L/R. */
.macro integrate dst
 vextracti128 xmm0,ymm2,1
 vpmovzxwd ymm0,xmm0
 vpmovzxwd ymm2,xmm2
 vpaddd ymm0,ymm0,ymm2
 vextracti128 xmm2,ymm0,1
 vpaddd xmm0,xmm0,xmm2
 vcvtdq2pd ymm0,xmm0
 vpsrldq xmm2,xmm1,8
 vpmovzxwd xmm2,xmm2
 vpmovzxwd xmm1,xmm1
 vcvtdq2pd ymm2,xmm2
 vcvtdq2pd ymm1,xmm1
 vmulpd ymm2,ymm2,ymm14
 vmulpd ymm1,ymm1,ymm13
 vaddpd ymm2,ymm2,ymm1
 vaddpd \dst,ymm0,ymm2
.endm
.Lboxwide:
 /* hi is exclusive. Use ceil(hi)-1 even for integer endpoints. */
 vroundpd xmm3,xmm1,2
 vcvttpd2dq xmm4,xmm3
 vmovd ecx,xmm4
 vpextrd edx,xmm4,1
 sub ecx,r8d
 sub edx,r9d
 /* At least one interior pixel along each axis. Leave other boxes
  * and sums too large for unsigned words to the original loop. */
 sub ecx,2
 sub edx,2
 jle .Lboxscalar
 test ecx,ecx
 jle .Lboxscalar
 lea eax,[rcx+3]
 shr eax,2
 imul eax,edx
 cmp eax,257                          /* 257 * 255 = 65535 */
 ja .Lboxscalar
 mov eax,r9d
 imul eax,r12d
 add eax,r8d
 lea r10,[rsi+rax*4]
 lea r11,[r10+rcx*4+4]
 lea r13d,[rcx-1]
 and r13d,-4
 mov eax,r13d
 sub eax,ecx
 neg r13
 lea rcx,[rip+.LedgeMask+16]
 cdqe
 vmovdqu xmm15,[rcx+rax*4]
 vmovapd xmm0,[rsp+16]
 vroundpd xmm2,xmm0,1
 vaddpd xmm2,xmm2,[rip+.Lones]
 vsubpd xmm2,xmm2,xmm0
 vsubpd xmm3,xmm3,[rip+.Lones]
 vsubpd xmm3,xmm1,xmm3
 vbroadcastsd ymm13,xmm2
 vbroadcastsd ymm14,xmm3
 vunpckhpd xmm4,xmm2,xmm2
 vunpckhpd xmm5,xmm3,xmm3
 vbroadcastsd ymm4,xmm4
 vbroadcastsd ymm5,xmm5
 strip 1
 integrate ymm6
 vmulpd ymm6,ymm6,ymm4
 strip 1
 dec edx
 jz 2f
 .p2align 4
1: strip 0
 dec edx
 jnz 1b
2: integrate ymm7
 strip 1
 integrate ymm4
 vmulpd ymm4,ymm4,ymm5
 vaddpd ymm4,ymm4,ymm6
 vaddpd ymm4,ymm4,ymm7
 vbroadcastsd ymm2,[rsp+48]
 vdivpd ymm4,ymm4,ymm2
 /* Guard ties. At most 3200 nonnegative terms, weights <=1, divisor
  * >=1. The two evaluations differ by <1e-8 per channel (see README).
  * Retry in original order if any rounded value might change. */
 vcvtpd2dq xmm0,ymm4
 vcvtdq2pd ymm1,xmm0
 vsubpd ymm4,ymm4,ymm1
 vbroadcastsd ymm1,[rip+.Labs]
 vandpd ymm4,ymm4,ymm1
 vbroadcastsd ymm1,[rip+.LsafeRound]
 vcmplepd ymm4,ymm1,ymm4
 vmovmskpd eax,ymm4
 vpackssdw xmm0,xmm0,xmm0
 vzeroupper
 overinit
 test eax,eax
 jnz .Lboxscalar
 jmp .Lcomposepixel
#endif
