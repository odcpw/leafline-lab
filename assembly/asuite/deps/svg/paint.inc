.section .rodata
.balign 16
.Lff: .word 255,255,255,255,255,255,255,255
.Lround: .word 128,128,128,128,128,128,128,128
.Lmillion: .double 1000000
.LlineFmt: .asciz "MabLcd"
.LrectFmt: .asciz "MabHcVdHaZ"
/* a,b,c,d=left/top/right/bottom, e,f=radii, g,h,i,j=inset edges */
.LroundFmt: .asciz "MgbHiAef0 0 1 chVjAef0 0 1 idHgAef0 0 1 ajVhAef0 0 1 gbZ"
.LellipseFmt: .asciz "MabAef0 1 1 cbAef0 1 1 abZ"
.text

/* Premultiplied over operation. Source xmm0 is B,G,R,A in 16-bit lanes.
 * Rounded n/255 = (t+(t>>8))>>8 where t=n+128. */
.macro overinit
 pxor xmm7,xmm7
 movdqa xmm6,[rip+.Lround]
 movdqa xmm5,[rip+.Lff]
.endm
.macro div255 reg, tmp
 paddw \reg,xmm6
 movdqa \tmp,\reg
 psrlw \tmp,8
 paddw \reg,\tmp
 psrlw \reg,8
.endm
.macro over addr
 pshuflw xmm1,xmm0,255
 pxor xmm1,xmm5
 movd xmm2,\addr
 punpcklbw xmm2,xmm7
 pmullw xmm2,xmm1
 div255 xmm2,xmm1
 paddw xmm0,xmm2
 packuswb xmm0,xmm0
 movd \addr,xmm0
.endm

/* Invoke callback(node or path, state) with opacity, isolating overlapping
 * shapes in a group. Fully opaque layers need no intermediate surface. */
.Llayer:
 test edx,edx
 jz .Lok
 cmp edx,255
 je 1f
 save5 16
 mov rbx,rdi
 mov r12,rsi
 mov r13,[rsi+SURF]
 mov r14d,edx
 mov r15,rcx
 mov esi,[r13]
 mov edx,[r13+4]
 mov eax,esi
 imul eax,edx
 mov rcx,[r12+CTX]
 sub [rcx+C_LAYERS],eax
 js .Llayerbad
 xor edi,edi
 call cairo_image_surface_create@PLT
 test rax,rax
 jz .Llayerbad
 mov [rsp],rax
 cmp qword ptr [rax+16],0
 je .Llayerfail
 mov [r12+SURF],rax
 mov rdi,rbx
 mov rsi,r12
 call r15
 mov [r12+SURF],r13
 test eax,eax
 jz .Llayerfail
 mov rbx,[rsp]
 mov rsi,[rbx+16]
 mov rdi,[r13+16]
 mov edx,[r13+4]
 overinit
 movd xmm4,r14d
 pshuflw xmm4,xmm4,0
.Llayerrow:
 xor ecx,ecx
.Llayercol:
 mov eax,[rsi+rcx*4]
 test eax,eax
 jz 2f
 movd xmm0,eax
 punpcklbw xmm0,xmm7
 pmullw xmm0,xmm4
 div255 xmm0,xmm1
 over [rdi+rcx*4]
2: inc ecx
 cmp ecx,[r13]
 jb .Llayercol
 mov eax,[rbx+8]
 add rsi,rax
 mov eax,[r13+8]
 add rdi,rax
 dec edx
 jnz .Llayerrow
 mov ebx,1
 jmp .Llayerfree
.Llayerfail:
 xor ebx,ebx
.Llayerfree:
 mov rdi,[rsp]
 call cairo_surface_destroy@PLT
 mov eax,ebx
 jmp .Llayerdone
.Llayerbad:
 xor eax,eax
.Llayerdone:
 done5 16
1: jmp rcx

.Lvisit:
 cmp dword ptr [rdi+KIND],1
 jne .Lok
 mov rax,[rsi+CTX]
 dec dword ptr [rax+C_VISITS]
 js .Lbad
 cmp dword ptr [rsi+DEPTH],129
 jae .Lbad
 push rbx
 push r12
 sub rsp,STATE+8
 mov rbx,rdi
 mov r12,rsp
 mov rdi,rsp
 mov ecx,STATE/8
 rep movsq
 inc dword ptr [r12+DEPTH]
 mov dword ptr [r12+ALPHA],255
 mov rdi,rbx
 mov rsi,r12
 call .Lcascade
 test eax,eax
 jz 2f
 cmp dword ptr [r12+HIDE],0
 jne 1f
 mov rdi,rbx
 mov rsi,r12
 call .LtransformNode
 test eax,eax
 jz 2f
 mov rdi,rbx
 mov rsi,r12
 mov edx,[r12+ALPHA]
 lea rcx,[rip+.Ldraw]
 call .Llayer
 jmp 2f
1: mov eax,1
2: add rsp,STATE+8
 pop r12
 pop rbx
 ret

.Ldraw:
 save5 1136
 mov rbx,rdi
 mov r12,rsi
 mov r13,[rdi+NAME]
 match r13,svg,.LsvgNode
 match r13,g,.Lchildren
 match r13,use,.LuseNode
 match r13,symbol,.LsymbolNode
 match r13,a,.Lchildren
 match r13,switch,.Lchildren
 match r13,image,.LimageNode
 match r13,text,.LtextNode
 match r13,path,.LpathNode
 match r13,rect,.LrectNode
 match r13,circle,.LcircleNode
 match r13,ellipse,.LellipseNode
 match r13,line,.LlineNode
 match r13,polygon,.LpolygonNode
 match r13,polyline,.LpolylineNode
 /* Non-rendering nodes (defs, metadata, scripts, etc) never recurse. */
.Ldrawok:
 mov eax,1
 jmp .Ldrawret
.Ldrawbad:
 xor eax,eax
.Ldrawret:
 done5 1136
.LsymbolNode:
 cmp [r12+TARGET],rbx
 je .Lchildren
 jmp .Ldrawok
.LuseNode:
 mov rdi,rbx
 mov rsi,r12
 call .Ldrawuse
 jmp .Ldrawret
.LsvgNode:
 cmp dword ptr [r12+DEPTH],1
 je .Lchildren
 number x,VW,32
 number y,VH,40
 dimension width,VW,48,r12,VW,.Ldrawok
 dimension height,VH,56,r12,VH,.Ldrawok
 mov rdi,rbx
 mov rsi,rsp
 call .Lview
 test eax,eax
 js .Ldrawbad
 jnz 1f
 movupd xmm0,[rsp+48]
 movupd [rsp+16],xmm0
1: movupd xmm0,[rsp+16]
 movupd [r12+VW],xmm0
 mov rdi,rbx
 mov rsi,r12
 mov rdx,rsp
 lea rcx,[rsp+32]
 call .Lfit
 test eax,eax
 jz .Ldrawbad
.Lchildren:
 mov rbx,[rbx+KIDS]
1: test rbx,rbx
 jz .Ldrawok
 mov rdi,rbx
 mov rsi,r12
 call .Lvisit
 test eax,eax
 jz .Ldrawret
 mov rbx,[rbx+NEXT]
 jmp 1b
.LimageNode:
 mov rdi,rbx
 mov rsi,r12
 call .Ldrawimage
 jmp .Ldrawret
.LtextNode:
 cmp qword ptr [r12+FILL],-1
 je .Ldrawok
 mov rdi,rbx
 mov rsi,r12
 mov edx,[r12+FALPHA]
 lea rcx,[rip+.Ldrawtext]
 call .Llayer
 jmp .Ldrawret
.LpathNode:
 prop rbx,d
 test rax,rax
 jz .Ldrawok
 mov r13,rax
 mov rdi,rax
 mov rsi,r12
 call .Ldrawpath
 mov r14d,eax
 mov rdi,r13
 call .Lxfree
 mov eax,r14d
 jmp .Ldrawret
.LpolygonNode:
 mov r14d,'Z'
 jmp 1f
.LpolylineNode:
 xor r14d,r14d
1: prop rbx,points
 test rax,rax
 jz .Ldrawok
 mov r13,rax
 mov rdi,rax
 call strlen@PLT
 mov r15,rax
 lea rdi,[rax+3]
 call malloc@PLT
 mov rbx,rax
 test rax,rax
 jz 2f
 mov byte ptr [rax],'M'
 lea rdi,[rax+1]
 mov rsi,r13
 mov rdx,r15
 call memcpy@PLT
 mov [rbx+r15+1],r14w
 mov rdi,rbx
 mov rsi,r12
 call .Ldrawpath
 mov r14d,eax
 mov rdi,rbx
 call free@PLT
 jmp 3f
2: xor r14d,r14d
3: mov rdi,r13
 call .Lxfree
 mov eax,r14d
 jmp .Ldrawret
.LlineNode:
 number x1,VW,0
 number y1,VH,8
 number x2,VW,16
 number y2,VH,24
 lea r13,[rip+.LlineFmt]
 jmp .Lprimitive
.LcircleNode:
 number r,VW,32
 movsd [rsp+40],xmm0
 jmp 1f
.LellipseNode:
 number rx,VW,32
 number ry,VH,40
1: number cx,VW,0
 number cy,VH,8
 pxor xmm1,xmm1
 movsd xmm0,[rsp+32]
 ucomisd xmm0,xmm1
 jbe .Ldrawok
 movsd xmm2,[rsp+40]
 ucomisd xmm2,xmm1
 jbe .Ldrawok
 movsd xmm1,[rsp]
 movapd xmm2,xmm1
 subsd xmm1,xmm0
 addsd xmm2,xmm0
 movsd [rsp],xmm1
 movsd [rsp+16],xmm2
 lea r13,[rip+.LellipseFmt]
 jmp .Lprimitive
.LrectNode:
 number x,VW,0
 number y,VH,8
 number width,VW,16
 number height,VH,24
 number rx,VW,32
 number ry,VH,40
 movupd xmm1,[rsp+16]
 pxor xmm2,xmm2
 cmpltpd xmm2,xmm1
 movmskpd eax,xmm2
 cmp eax,3
 jne .Ldrawok
 movapd xmm2,xmm1
 addpd xmm2,[rsp]
 movupd [rsp+16],xmm2
 lea r13,[rip+.LrectFmt]
 movsd xmm0,[rsp+32]
 movsd xmm3,[rsp+40]
 pxor xmm4,xmm4
 ucomisd xmm0,xmm4
 ja 1f
 movapd xmm0,xmm3
1: ucomisd xmm0,xmm4
 jbe .Lprimitive
 ucomisd xmm3,xmm4
 ja 2f
 movapd xmm3,xmm0
2: unpcklpd xmm0,xmm3
 movsd xmm4,[rip+.Lhalf]
 unpcklpd xmm4,xmm4
 mulpd xmm1,xmm4
 minpd xmm0,xmm1
 movupd [rsp+32],xmm0
 subpd xmm2,xmm0
 addpd xmm0,[rsp]
 movupd [rsp+48],xmm0
 movupd [rsp+64],xmm2
 lea r13,[rip+.LroundFmt]
.Lprimitive:
 /* Emit checked absolute path commands, without depending on printf's
  * floating point support. At most 24 coordinates x 18 bytes. */
 lea rdi,[rsp+96]
1: movzx eax,byte ptr [r13]
 inc r13
 cmp al,'a'
 jae 2f
 stosb
 test al,al
 jnz 1b
 lea rdi,[rsp+96]
 mov rsi,r12
 call .Ldrawpath
 jmp .Ldrawret
2: sub eax,'a'
 movsd xmm0,[rsp+rax*8]
 call .Ldecimal
 jmp 1b

.Ldecimal:
 mulsd xmm0,[rip+.Lmillion]
 cvtsd2si rax,xmm0
 test rax,rax
 jns 1f
 mov byte ptr [rdi],'-'
 inc rdi
 neg rax
1: mov r8d,10
 lea rsi,[rsp-1]
 mov ecx,6
2: xor edx,edx
 div r8
 add dl,'0'
 mov [rsi],dl
 dec rsi
 dec ecx
 jnz 2b
 mov byte ptr [rsi],'.'
3: dec rsi
 xor edx,edx
 div r8
 add dl,'0'
 mov [rsi],dl
 test rax,rax
 jnz 3b
 mov rcx,rsp
 sub rcx,rsi
 rep movsb
 mov byte ptr [rdi],32
 inc rdi
 ret

/* Different fill and stroke opacities are applied before element opacity. */
.Ldrawpath:
 push rbx
 push r12
 push r13
 mov rbx,rdi
 mov r12,rsi
 cmp qword ptr [r12+FILL],-1
 jne 1f
 mov dword ptr [r12+FALPHA],0
1: pxor xmm0,xmm0
 movsd xmm1,[r12+PEN]
 ucomisd xmm1,xmm0
 jbe 2f
 cmp qword ptr [r12+STROKE],-1
 jne 3f
2: mov dword ptr [r12+SALPHA],0
3: mov edx,[r12+FALPHA]
 cmp edx,255
 jne 1f
 cmp dword ptr [r12+SALPHA],255
 je 2f
1: mov r13,[r12+STROKE]
 mov qword ptr [r12+STROKE],-1
 lea rcx,[rip+.Lpathcall]
 call .Llayer
 test eax,eax
 jz 3f
 mov [r12+STROKE],r13
 mov qword ptr [r12+FILL],-1
 mov rdi,rbx
 mov rsi,r12
 mov edx,[r12+SALPHA]
2: lea rcx,[rip+.Lpathcall]
 call .Llayer
3: pop r13
 pop r12
 pop rbx
 ret
.Lpathcall:
 /* Conservative draw budget: entire destination area plus per-path
  * allocation and setup, even for short paths and off-screen artwork. */
 mov rax,[rsi+SURF]
 mov edx,[rax]
 imul edx,[rax+4]
 add edx,131072
 mov rax,[rsi+CTX]
 sub [rax+C_COST],edx
 js .Lbad
 mov rdx,rsi
 mov rsi,rdi
 mov rdi,[rdx+SURF]
 mov rcx,[rdx+FILL]
 cmp rcx,-2
 cmove rcx,[rdx+COLOR]
 mov r8,[rdx+STROKE]
 cmp r8,-2
 cmove r8,[rdx+COLOR]
 movsd xmm0,[rdx+PEN]
 mov r9d,[rdx+RULE]
 jmp aed_svg_path@PLT

.Ldrawtext:
 mov rax,[rsi+CTX]
 dec dword ptr [rax+C_TEXT]
 js .Lbad
 save5 32
 mov rbx,rdi
 mov r12,rsi
 number x,VW,0
 number y,VH,8
 number dx,VW,16
 number dy,VH,24
 mov rdi,rbx
 call xmlNodeGetContent@PLT
 mov r13,rax
 test rax,rax
 jz .Ltextok
 /* Collapse XML whitespace with the default SVG white-space behavior. */
 mov rsi,rax
 mov rdi,rax
 xor edx,edx
1: lodsb
 test al,al
 jz 4f
 cmp al,32
 ja 2f
 cmp rdi,r13
 setne dl
 jmp 1b
2: test edx,edx
 jz 3f
 mov byte ptr [rdi],32
 inc rdi
 xor edx,edx
3: stosb
 jmp 1b
4: stosb
 movupd xmm0,[rsp]
 addpd xmm0,[rsp+16]
 movapd xmm1,xmm0
 unpcklpd xmm0,xmm0
 unpckhpd xmm1,xmm1
 movupd xmm3,[r12]
 movupd xmm2,[r12+16]
 mulpd xmm0,xmm3
 mulpd xmm1,xmm2
 addpd xmm0,xmm1
 movupd xmm1,[r12+32]
 addpd xmm0,xmm1
 movapd xmm1,xmm0
 unpckhpd xmm1,xmm1
 mulpd xmm2,xmm2
 movapd xmm3,xmm2
 unpckhpd xmm3,xmm3
 addsd xmm2,xmm3
 sqrtsd xmm2,xmm2
 mulsd xmm2,[r12+FONT]
 mov rdi,[r12+SURF]
 mov rsi,r13
 mov edx,[r12+FILL]
 cmp edx,-2
 cmove edx,[r12+COLOR]
 mov ecx,[r12+ANCHOR]
 mov r8d,[r12+WEIGHT]
 call aed_font_draw@PLT
 mov r14d,eax
 mov rdi,r13
 call .Lxfree
 mov eax,r14d
 jmp 1f
.Ltextok:
 mov eax,1
1: done5 32

/* Local use: translate the instance, render the referenced graphics subtree
 * with inherited styles. Entry.active belongs to this traversal only. */
.Ldrawuse:
 save5 80
 mov rbx,rdi
 mov r12,rsi
 mov r13,[rsi+CTX]
 dec dword ptr [r13+C_USE]
 js .Lusebad
 prop rbx,href
 test rax,rax
 jnz 1f
 prop rbx,xhref
 test rax,rax
 jz .Lusebad
1: mov r14,rax
 cmp byte ptr [rax],'#'
 jne .Luseinvalid
 mov r13,[r13+C_IDS]
1: test r13,r13
 jz .Luseinvalid
 mov rdi,[r13+8]
 lea rsi,[r14+1]
 call strcmp@PLT
 test eax,eax
 jz 2f
 mov r13,[r13]
 jmp 1b
2: mov rdi,r14
 call .Lxfree
 cmp dword ptr [r13+24],0
 jne .Lusebad
 mov r14,[r13+16]
 mov [r12+TARGET],r14
 lea rsi,[rip+.Lidentity]
 mov rdi,rsp
 mov ecx,6
 rep movsq
 number x,VW,32
 number y,VH,40
 mov rdi,r12
 mov rsi,rsp
 call .Lmul
 test eax,eax
 jz .Lusebad
 mov r15,[r14+NAME]
 match r15,symbol,.Lusesymbol
 jmp .Lusevisit
.Lusesymbol:
 mov rdi,r14
 mov rsi,rsp
 call .Lview
 test eax,eax
 js .Lusebad
 jz .Lusevisit
 pxor xmm0,xmm0
 movupd [rsp+32],xmm0
 number width,VW,48
 number height,VH,56
 .irp i,0,8
 pxor xmm0,xmm0
 ucomisd xmm0,[rsp+48+\i]
 jne 1f
 movsd xmm0,[r12+VW+\i]
 movsd [rsp+48+\i],xmm0
1:
 .endr
 movupd xmm0,[rsp+16]
 movupd [r12+VW],xmm0
 mov rdi,r14
 mov rsi,r12
 mov rdx,rsp
 lea rcx,[rsp+32]
 call .Lfit
 test eax,eax
 jz .Lusebad
.Lusevisit:
 mov dword ptr [r13+24],1
 mov rdi,r14
 mov rsi,r12
 call .Lvisit
 mov dword ptr [r13+24],0
 jmp .Luseout
.Luseinvalid:
 mov rdi,r14
 call .Lxfree
.Lusebad:
 xor eax,eax
.Luseout:
 done5 80
