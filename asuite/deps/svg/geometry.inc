.section .rodata
.Lpointsinch: .double 72
.Lcm: .double 2.54
.Lmm: .double 25.4
.Lsix: .double 6
.Lradians: .double 0.017453292519943295
.Lxmin: .asciz "xMin"
.Lxmax: .asciz "xMax"
.Lymin: .asciz "YMin"
.Lymax: .asciz "YMax"
.text

/* Whitespace trimming is safe on mutable copies only. */
.Ltrim:
 push rbx
 mov rbx,rdi
 lea rsi,[rip+.Lws]
 call strspn@PLT
 add rbx,rax
 mov rdi,rbx
 call strlen@PLT
1: test rax,rax
 jz 2f
 cmp byte ptr [rbx+rax-1],32
 ja 2f
 dec rax
 jmp 1b
2: mov byte ptr [rbx+rax],0
 mov rax,rbx
 pop rbx
 ret

/* Node, property name, inherited state, % basis -> double (zero if absent). */
.Lattrnum:
 push rbx
 sub rsp,16
 mov [rsp],rdx
 movsd [rsp+8],xmm0
 call xmlGetProp@PLT
 mov rbx,rax
 pxor xmm0,xmm0
 test rax,rax
 jz 1f
 mov rdi,rax
 mov rsi,[rsp]
 movsd xmm0,[rsp+8]
 call .Llength
 movsd [rsp],xmm0
 mov rdi,rbx
 call .Lxfree
 movsd xmm0,[rsp]
1: test rbx,rbx
 setne al
 add rsp,16
 pop rbx
 ret

.Llength:
 push rbx
 sub rsp,16
 mov rbx,rsi
 movsd [rsp+8],xmm0
 mov rsi,rsp
 call g_ascii_strtod@PLT
 mov rdx,[rsp]
 cmp byte ptr [rdx],0
 je .Llenend
 cmp byte ptr [rdx],32
 jbe .Llenend
 cmp byte ptr [rdx],'%'
 jne 1f
 mulsd xmm0,[rsp+8]
 divsd xmm0,[rip+.Lhundred]
 jmp .Llenend
1: movzx eax,word ptr [rdx]
 or eax,0x2020
 cmp eax,0x7870                 /* px */
 je .Llenend
 cmp eax,0x6d65                 /* em */
 jne 2f
 mulsd xmm0,[rbx+FONT]
 jmp .Llenend
2: mulsd xmm0,[rbx+DPI]
 cmp eax,0x6e69                 /* in */
 je .Llenend
 lea rdx,[rip+.Lpointsinch]
 cmp eax,0x7470                 /* pt */
 je 3f
 lea rdx,[rip+.Lsix]
 cmp eax,0x6370                 /* pc */
 je 3f
 lea rdx,[rip+.Lmm]
 cmp eax,0x6d6d                 /* mm */
 je 3f
 lea rdx,[rip+.Lcm]
 cmp eax,0x6d63                 /* cm */
 jne .Llenbad
3: divsd xmm0,[rdx]
.Llenend:
 movapd xmm1,xmm0
 andpd xmm1,[rip+.Labs]
 ucomisd xmm1,[rip+.Lmax]
 jp .Llenbad
 jbe 1f
.Llenbad:
 pxor xmm0,xmm0
1: add rsp,16
 pop rbx
 ret

/* Comma/space list. Returns count (or -1), rdx at first non-number. */
.Llist:
 save5 16
 mov rbx,rdi
 mov r12,rsi
 mov r13d,edx
 xor r14d,r14d
1: mov rdi,rbx
 lea rsi,[rip+.Lsep]
 call strspn@PLT
 add rbx,rax
 cmp r14d,r13d
 je 2f
 mov rdi,rbx
 mov rsi,rsp
 call g_ascii_strtod@PLT
 cmp [rsp],rbx
 je 2f
 mov rbx,[rsp]
 movapd xmm1,xmm0
 andpd xmm1,[rip+.Labs]
 ucomisd xmm1,[rip+.Lmax]
 jp 3f
 ja 3f
 movsd [r12+r14*8],xmm0
 inc r14d
 jmp 1b
3: mov r14d,-1
2: mov eax,r14d
 mov rdx,rbx
 done5 16

.Lview:
 push rbx
 push r12
 push r13
 mov rbx,rsi
 pxor xmm0,xmm0
 movups [rbx],xmm0
 movups [rbx+16],xmm0
 lea rsi,[rip+.LviewBox]
 call xmlGetProp@PLT
 test rax,rax
 jz 1f
 mov r12,rax
 mov rdi,rax
 mov rsi,rbx
 mov edx,4
 call .Llist
 mov r13d,-1
 cmp eax,4
 jne 2f
 cmp byte ptr [rdx],0
 jne 2f
 movupd xmm0,[rbx+16]
 pxor xmm1,xmm1
 cmpltpd xmm1,xmm0
 movmskpd eax,xmm1
 cmp eax,3
 jne 2f
 mov r13d,1
2: mov rdi,r12
 call .Lxfree
 mov eax,r13d
1: pop r13
 pop r12
 pop rbx
 ret

/* Postmultiply [a b c d e f] by another such matrix, paired x,y. */
.Lmul:
 movupd xmm4,[rdi]
 movupd xmm5,[rdi+16]
 movupd xmm6,[rdi+32]
 xor eax,eax
1: movsd xmm0,[rsi+rax]
 movsd xmm1,[rsi+rax+8]
 unpcklpd xmm0,xmm0
 unpcklpd xmm1,xmm1
 mulpd xmm0,xmm4
 mulpd xmm1,xmm5
 addpd xmm0,xmm1
 cmp eax,32
 jne 2f
 addpd xmm0,xmm6
2: movupd [rdi+rax],xmm0
 andpd xmm0,[rip+.Labs]
 movsd xmm1,[rip+.Lmax]
 unpcklpd xmm1,xmm1
 cmplepd xmm0,xmm1
 movmskpd ecx,xmm0
 cmp ecx,3
 jne .Lbad
 add eax,16
 cmp eax,48
 jb 1b
 jmp .Lok

/* Fit source [x,y,w,h] to viewport [x,y,w,h]. Image and svg share the
 * same preserveAspectRatio semantics. On success the disposable source
 * becomes a [loX,loY,hiX,hiY] crop in source space for the image sampler. */
.Lfit:
 save5 64
 mov rbx,rsi
 mov r12,rdx
 mov r13,rcx
 movupd xmm0,[r13+16]
 pxor xmm1,xmm1
 cmpltpd xmm1,xmm0
 movmskpd eax,xmm1
 cmp eax,3
 jne .Lfitbad
 movupd xmm1,[r12+16]
 divpd xmm0,xmm1
 movupd [rsp+48],xmm0
 movsd xmm0,[rip+.Lhalf]
 unpcklpd xmm0,xmm0
 movupd [rsp+32],xmm0
 lea rsi,[rip+.LpreserveAspectRatio]
 call xmlGetProp@PLT
 mov r14,rax
 test rax,rax
 jz .Lmeet
 mov rdi,rax
 lea rsi,[rip+.Lnone]
 call strstr@PLT
 test rax,rax
 jnz .LnoneFit
 .macro align_axis key,slot,value
 mov rdi,r14
 lea rsi,[rip+.L\key]
 call strstr@PLT
 test rax,rax
 jz 1f
 pxor xmm0,xmm0
 .if \value
 movsd xmm0,[rip+.Lone]
 .endif
 movsd [rsp+32+\slot],xmm0
1:
 .endm
 align_axis xmin,0,0
 align_axis xmax,0,1
 align_axis ymin,8,0
 align_axis ymax,8,1
 mov rdi,r14
 lea rsi,[rip+.Lslice]
 call strstr@PLT
 test rax,rax
 jz .Lmeet
 movsd xmm0,[rsp+48]
 maxsd xmm0,[rsp+56]
 jmp .Luniform
.Lmeet:
 movsd xmm0,[rsp+48]
 minsd xmm0,[rsp+56]
.Luniform:
 unpcklpd xmm0,xmm0
 movupd [rsp+48],xmm0
.LnoneFit:
 mov rdi,r14
 call .Lxfree
 movupd xmm0,[rsp+48]
 movupd xmm1,[r12+16]
 mulpd xmm1,xmm0
 movupd xmm2,[r13+16]
 subpd xmm2,xmm1
 mulpd xmm2,[rsp+32]
 movupd xmm3,[r13]
 addpd xmm2,xmm3
 movupd xmm1,[r12]
 mulpd xmm1,xmm0
 subpd xmm2,xmm1
 movupd [rsp+32],xmm2
 /* Intersect the viewport and the scaled source for slice. */
 movupd xmm3,[r13]
 subpd xmm3,xmm2
 movupd xmm4,[r13+16]
 addpd xmm4,xmm3
 divpd xmm3,xmm0
 divpd xmm4,xmm0
 movupd xmm1,[r12]
 maxpd xmm3,xmm1
 movupd xmm2,[r12+16]
 addpd xmm1,xmm2
 minpd xmm4,xmm1
 movupd [r12],xmm3
 movupd [r12+16],xmm4
 pxor xmm1,xmm1
 movups [rsp+8],xmm1
 movsd [rsp],xmm0
 movhpd [rsp+24],xmm0
 mov rdi,rbx
 mov rsi,rsp
 call .Lmul
 jmp 1f
.Lfitbad:
 xor eax,eax
1: done5 64

/* Parse an SVG transform list into the current user-to-device mapping.
 * Each operation starts with identity, omitted translate/centre args zero. */
.LtransformNode:
 save5 112
 mov r12,rsi
 lea rsi,[rip+.Ltransform]
 call xmlGetProp@PLT
 mov r13,rax
 test rax,rax
 jz .Ltxgood
 mov rbx,rax
.Ltxnext:
 mov rdi,rbx
 lea rsi,[rip+.Lsep]
 call strspn@PLT
 add rbx,rax
 cmp byte ptr [rbx],0
 je .Ltxgood
 mov rdi,rbx
 mov esi,'('
 call strchr@PLT
 test rax,rax
 jz .Ltxbad
 mov byte ptr [rax],0
 lea r14,[rax+1]
 mov rdi,rbx
 call .Ltrim
 mov r15,rax
 lea rsi,[rip+.Lidentity]
 mov rdi,rsp
 mov ecx,6
 rep movsq
 xor eax,eax
 mov ecx,6
 rep stosq
 mov rdi,r14
 lea rsi,[rsp+48]
 mov edx,6
 call .Llist
 mov r14d,eax
 test eax,eax
 jle .Ltxbad
 cmp byte ptr [rdx],')'
 jne .Ltxbad
 lea rbx,[rdx+1]
 match r15,translate,.Ltxmove
 match r15,scale,.Ltxscale
 match r15,matrix,.Ltxmatrix
 match r15,rotate,.Ltxrotate
 match r15,skewX,.Ltxskewx
 match r15,skewY,.Ltxskewy
 jmp .Ltxbad
.Ltxmove:
 cmp r14d,2
 ja .Ltxbad
 movups xmm0,[rsp+48]
 movups [rsp+32],xmm0
 jmp .Ltxapply
.Ltxscale:
 cmp r14d,2
 ja .Ltxbad
 movsd xmm0,[rsp+48]
 movsd [rsp],xmm0
 jne 1f
 movsd xmm0,[rsp+56]
1: movsd [rsp+24],xmm0
 jmp .Ltxapply
.Ltxmatrix:
 cmp r14d,6
 jne .Ltxbad
 lea rsi,[rsp+48]
 jmp .Ltxmul
.Ltxskewx:
 mov ecx,16
 jmp 1f
.Ltxskewy:
 mov ecx,8
1: cmp r14d,1
 jne .Ltxbad
 fld qword ptr [rsp+48]
 fmul qword ptr [rip+.Lradians]
 fsincos
 fdivp st(1),st(0)
 fstp qword ptr [rsp+rcx]
 jmp .Ltxapply
.Ltxrotate:
 cmp r14d,1
 je 1f
 cmp r14d,3
 jne .Ltxbad
1: fld qword ptr [rsp+48]
 fmul qword ptr [rip+.Lradians]
 fsincos
 fstp qword ptr [rsp]
 fstp qword ptr [rsp+8]
 movsd xmm0,[rsp]
 movsd [rsp+24],xmm0
 movsd xmm1,[rsp+8]
 xorpd xmm1,[rip+.Lneg]
 movsd [rsp+16],xmm1
 movsd xmm0,[rsp+56]
 unpcklpd xmm0,xmm0
 mulpd xmm0,[rsp]
 movsd xmm1,[rsp+64]
 unpcklpd xmm1,xmm1
 mulpd xmm1,[rsp+16]
 movupd xmm2,[rsp+56]
 subpd xmm2,xmm0
 subpd xmm2,xmm1
 movupd [rsp+32],xmm2
.Ltxapply:
 mov rsi,rsp
.Ltxmul:
 mov rdi,r12
 call .Lmul
 test eax,eax
 jnz .Ltxnext
.Ltxbad:
 xor r14d,r14d
 jmp 1f
.Ltxgood:
 mov r14d,1
1: mov rdi,r13
 call .Lxfree
 mov eax,r14d
 done5 112
