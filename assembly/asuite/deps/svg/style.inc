.section .rodata
.LfillAlpha: .asciz "fill-opacity"
.LstrokeAlpha: .asciz "stroke-opacity"
.LstrokeWidth: .asciz "stroke-width"
.LfillRule: .asciz "fill-rule"
.LfontSize: .asciz "font-size"
.LfontWeight: .asciz "font-weight"
.LtextAnchor: .asciz "text-anchor"
.Lrgb: .asciz "rgb("
.Lprops:
.irp p,color,fill,stroke,opacity,fillAlpha,strokeAlpha,strokeWidth,fillRule,fontSize,fontWeight,textAnchor,display,visibility
 .long .L\p-.Lprops
.endr
.equ NPROPS,(.-.Lprops)/4
.Lcolors:
.macro color key, rgb
 .long \rgb
 .asciz "\key"
.endm
 color none,-1
 color transparent,-1
 color currentColor,-2
 color black,0
 color white,0xffffff
 color red,0xff0000
 color lime,0x00ff00
 color blue,0x0000ff
 color green,0x008000
 color yellow,0xffff00
 color aqua,0x00ffff
 color cyan,0x00ffff
 color magenta,0xff00ff
 color fuchsia,0xff00ff
 color silver,0xc0c0c0
 color gray,0x808080
 color grey,0x808080
 color maroon,0x800000
 color purple,0x800080
 color olive,0x808000
 color navy,0x000080
 color teal,0x008080
 color orange,0xffa500
 color pink,0xffc0cb
 color brown,0xa52a2a
 color gold,0xffd700
 color lightgray,0xd3d3d3
 color lightgrey,0xd3d3d3
 color darkgray,0xa9a9a9
 color darkgrey,0xa9a9a9
 color darkred,0x8b0000
 color darkgreen,0x006400
 color darkblue,0x00008b
 color indigo,0x4b0082
 color violet,0xee82ee
 color steelblue,0x4682b4
 color skyblue,0x87ceeb
 color whitesmoke,0xf5f5f5
 color aliceblue,0xf0f8ff
 color beige,0xf5f5dc
 color crimson,0xdc143c
 color coral,0xff7f50
 color rebeccapurple,0x663399
 .long -3
.text
/* CSS paint: RGB or -1 none, -2 currentColor, -3 invalid. */
.LpaintColor:
 save5 32
 mov rbx,rdi
 cmp byte ptr [rdi],'#'
 je .Lhex
 lea rsi,[rip+.Lrgb]
 mov edx,4
 call strncasecmp@PLT
 test eax,eax
 jz .Lrgbfunc
 lea r12,[rip+.Lcolors]
1: movsxd rax,dword ptr [r12]
 cmp eax,-3
 je .Lcolorout
 mov rdi,rbx
 lea rsi,[r12+4]
 call strcasecmp@PLT
 test eax,eax
 jz 2f
 lea rdi,[r12+4]
 call strlen@PLT
 lea r12,[r12+rax+5]
 jmp 1b
2: movsxd rax,dword ptr [r12]
 jmp .Lcolorout
.Lhex:
 inc rbx
 lea r15,[rbx+3]
 mov rdi,rbx
 call strlen@PLT
 mov ecx,eax
 xor eax,eax
 cmp ecx,6
 je 1f
 cmp ecx,3
 jne .Lbadcolor
1: movzx edx,byte ptr [rbx]
 inc rbx
 sub edx,48
 cmp edx,9
 jbe 2f
 or edx,32
 sub edx,49
 cmp edx,5
 ja .Lbadcolor
 add edx,10
2: shl eax,4
 or eax,edx
 dec ecx
 cmp byte ptr [rbx],0
 je 3f
 jmp 1b
3: /* Expand #RGB by duplicating each nibble. */
 cmp rbx,r15
 jne .Lcolorout
 mov edx,eax
 and edx,0xf00
 shl edx,8
 mov ecx,eax
 and ecx,0xf0
 shl ecx,4
 and eax,15
 or eax,edx
 or eax,ecx
 imul eax,eax,17
 jmp .Lcolorout
.Lrgbfunc:
 add rbx,4
 xor r12d,r12d
 mov r13d,3
1: mov rdi,rbx
 lea rsi,[rip+.Lsep]
 call strspn@PLT
 add rbx,rax
 mov rdi,rbx
 mov rsi,rsp
 call g_ascii_strtod@PLT
 cmp [rsp],rbx
 je .Lbadcolor
 mov rbx,[rsp]
 cmp byte ptr [rbx],'%'
 jne 2f
 inc rbx
 mulsd xmm0,[rip+.Lalpha]
 divsd xmm0,[rip+.Lhundred]
2: pxor xmm1,xmm1
 maxsd xmm0,xmm1
 minsd xmm0,[rip+.Lalpha]
 addsd xmm0,[rip+.Lhalf]
 cvttsd2si eax,xmm0
 shl r12d,8
 or r12d,eax
 dec r13d
 jnz 1b
 mov rdi,rbx
 lea rsi,[rip+.Lws]
 call strspn@PLT
 cmp byte ptr [rbx+rax],')'
 jne .Lbadcolor
 mov eax,r12d
 jmp .Lcolorout
.Lbadcolor:
 mov rax,-3
.Lcolorout:
 done5 32

/* (state, property index, mutable value) */
.Lapply:
 push rbx
 push r12
 push r13
 mov r12,rdi
 mov r13d,esi
 mov rdi,rdx
 call .Ltrim
 mov rbx,rax
 mov rdi,rax
 cmp r13d,3
 jb .LpaintProp
 mov rsi,r12
 movsd xmm0,[rip+.Lone]
 cmp r13d,6
 jb .LalphaProp
 movsd xmm0,[r12+VW]
 je .LpenProp
 cmp r13d,7
 je .LruleProp
 movsd xmm0,[r12+FONT]
 cmp r13d,8
 je .LsizeProp
 cmp r13d,9
 je .LweightProp
 cmp r13d,10
 je .LanchorProp
 cmp r13d,11
 je .LdisplayProp
 match rbx,hidden,.LhideProp
 jmp .Lpropout
.LdisplayProp:
 match rbx,none,.LhideProp
 jmp .Lpropout
.LhideProp:
 mov dword ptr [r12+HIDE],1
 jmp .Lpropout
.LpaintProp:
 call .LpaintColor
 cmp eax,-3
 je .Lpropout
 test r13d,r13d
 jz 1f
 mov [r12+r13*8+FILL-8],rax
 jmp .Lpropout
1: test eax,eax
 js .Lpropout
 mov [r12+COLOR],rax
 jmp .Lpropout
.LalphaProp:
 call .Llength
 pxor xmm1,xmm1
 maxsd xmm0,xmm1
 minsd xmm0,[rip+.Lone]
 mulsd xmm0,[rip+.Lalpha]
 addsd xmm0,[rip+.Lhalf]
 cvttsd2si eax,xmm0
 cmp r13d,3
 jne 1f
 mov [r12+ALPHA],eax
 jmp .Lpropout
1: mov [r12+r13*4+FALPHA-16],eax
 jmp .Lpropout
.LpenProp:
 call .Llength
 movsd [r12+PEN],xmm0
 jmp .Lpropout
.LruleProp:
 lea rsi,[rip+.Levenodd]
 call strcmp@PLT
 test eax,eax
 sete al
 movzx eax,al
 mov [r12+RULE],eax
 jmp .Lpropout
.LsizeProp:
 call .Llength
 movsd [r12+FONT],xmm0
 jmp .Lpropout
.LweightProp:
 match rbx,bold,.LboldProp
 mov rdi,rbx
 mov rsi,r12
 pxor xmm0,xmm0
 call .Llength
 cvttsd2si eax,xmm0
 cmp eax,600
 jl 1f
.LboldProp:
 mov dword ptr [r12+WEIGHT],700
 jmp .Lpropout
1: mov dword ptr [r12+WEIGHT],400
 jmp .Lpropout
.LanchorProp:
 match rbx,middle,1f
 match rbx,end,2f
 xor eax,eax
 jmp 3f
1: mov eax,1
 jmp 3f
2: mov eax,2
3: mov [r12+ANCHOR],eax
.Lpropout:
 pop r13
 pop r12
 pop rbx
 ret

/* Split a disposable declaration block in-place. */
.Ldecls:
 save5
 mov r12,rdi
 mov rbx,rsi
 lea r15,[rip+.Lprops]
.Ldeclnext:
 test rbx,rbx
 jz .Ldeclout
 mov rdi,rbx
 mov esi,';'
 call strchr@PLT
 mov r14,rax
 test rax,rax
 jz 1f
 mov byte ptr [rax],0
 inc r14
1: mov rdi,rbx
 mov esi,':'
 call strchr@PLT
 test rax,rax
 jz .Ldeclskip
 mov byte ptr [rax],0
 lea r13,[rax+1]
 mov rdi,rbx
 call .Ltrim
 mov rbx,rax
 xor ecx,ecx
1: movsxd rsi,dword ptr [r15+rcx*4]
 add rsi,r15
 mov rdi,rbx
 sub rsp,16
 mov [rsp],ecx
 call strcasecmp@PLT
 mov ecx,[rsp]
 add rsp,16
 test eax,eax
 jz 2f
 inc ecx
 cmp ecx,NPROPS
 jb 1b
 jmp .Ldeclskip
2: mov rdi,r12
 mov esi,ecx
 mov rdx,r13
 call .Lapply
.Ldeclskip:
 mov rbx,r14
 jmp .Ldeclnext
.Ldeclout:
 done5

/* Each rule: next, selector, declarations, specificity, block length.
 * Styles are collected before drawing, regardless of their DOM position. */
.Lfreecss:
 push rbx
 push r12
 sub rsp,8
 mov rbx,rdi
1: test rbx,rbx
 jz 2f
 mov r12,[rbx]
 mov rdi,[rbx+8]
 call free@PLT
 mov rdi,[rbx+16]
 call free@PLT
 mov rdi,rbx
 call free@PLT
 mov rbx,r12
 jmp 1b
2: add rsp,8
 pop r12
 pop rbx
 ret

.Lcollect:
 cmp edx,128
 ja .Lbad
 save5 16
 mov rbx,rdi
 mov r12,rsi
 mov [rsp],edx
.Lcolnode:
 test rbx,rbx
 jz .Lcolgood
 dec dword ptr [r12+C_NODES]
 js .Lcolbad
 cmp dword ptr [rbx+KIND],1
 jne .Lcolnext
 /* Build the local fragment index before drawing (forward references). */
 prop rbx,id
 test rax,rax
 jz .Lnoid
 mov r13,rax
 mov rdi,rax
 call strlen@PLT
 cmp rax,256
 ja .Lidbad
 dec dword ptr [r12+C_IDSLEFT]
 js .Lidbad
 mov edi,32
 call malloc@PLT
 test rax,rax
 jz .Lidbad
 mov rcx,[r12+C_IDS]
 mov [rax],rcx
 mov [rax+8],r13
 mov [rax+16],rbx
 mov qword ptr [rax+24],0
 mov [r12+C_IDS],rax
.Lnoid:
 mov r13,[rbx+NAME]
 match r13,style,.Lsheet
 mov rdi,[rbx+KIDS]
 test rdi,rdi
 jz .Lcolnext
 mov rsi,r12
 mov edx,[rsp]
 inc edx
 call .Lcollect
 test eax,eax
 jz .Lcolbad
.Lcolnext:
 mov rbx,[rbx+NEXT]
 jmp .Lcolnode
.Lcolgood:
 mov eax,1
 jmp .Lcoldone
.Lidbad:
 mov rdi,r13
 call .Lxfree
.Lcolbad:
 xor eax,eax
.Lcoldone:
 done5 16
.Lfreeids:
 push rbx
 mov rbx,rdi
1: test rbx,rbx
 jz 2f
 mov rdi,[rbx+8]
 call .Lxfree
 mov rdi,rbx
 mov rbx,[rbx]
 call free@PLT
 jmp 1b
2: pop rbx
 ret
.Lsheet:
 mov rdi,rbx
 call xmlNodeGetContent@PLT
 test rax,rax
 jz .Lcolnext
 mov [rsp+8],rax
 mov r13,rax
 mov rdi,rax
 call strlen@PLT
 cmp rax,262144
 ja .Lsheetbad
 /* Erase CSS comments, stopping at the end of the supplied string. */
 mov rdi,r13
1: cmp byte ptr [rdi],0
 je .Lrulemore
 cmp word ptr [rdi],0x2a2f
 jne 3f
 mov word ptr [rdi],0x2020
 add rdi,2
2: cmp byte ptr [rdi],0
 je .Lrulemore
 cmp word ptr [rdi],0x2f2a
 je 4f
 mov byte ptr [rdi],32
 inc rdi
 jmp 2b
4: mov word ptr [rdi],0x2020
 inc rdi
3: inc rdi
 jmp 1b
.Lrulemore:
 mov rdi,r13
 mov esi,'{'
 call strchr@PLT
 test rax,rax
 jz .Lsheetend
 mov byte ptr [rax],0
 lea r14,[rax+1]
 mov rdi,r14
 mov esi,'}'
 call strchr@PLT
 test rax,rax
 jz .Lsheetend
 mov byte ptr [rax],0
 lea r15,[rax+1]
.Lselector:
 dec dword ptr [r12+C_RULES]
 js .Lsheetbad
 mov edi,1
 mov esi,32
 call calloc@PLT
 test rax,rax
 jz .Lsheetbad
 mov rcx,[r12+C_TAIL]
 mov [rcx],rax
 mov [r12+C_TAIL],rax
 mov rdi,r13
 mov esi,','
 call strchr@PLT
 mov rdi,r13
 mov r13,rax
 test rax,rax
 jz 1f
 mov byte ptr [rax],0
 inc r13
1: call .Ltrim
 mov rdi,rax
 call strdup@PLT
 test rax,rax
 jz .Lsheetbad
 mov rcx,[r12+C_TAIL]
 mov [rcx+8],rax
 xor edx,edx
 cmp byte ptr [rax],'.'
 jne 1f
 inc edx
1: cmp byte ptr [rax],'#'
 jne 2f
 mov edx,2
2: mov [rcx+24],edx
 mov rdi,r14
 call strdup@PLT
 test rax,rax
 jz .Lsheetbad
 mov rcx,[r12+C_TAIL]
 mov [rcx+16],rax
 mov rdi,rax
 call strlen@PLT
 mov rcx,[r12+C_TAIL]
 mov [rcx+28],eax
 test r13,r13
 jnz .Lselector
 mov r13,r15
 jmp .Lrulemore
.Lsheetbad:
 mov rdi,[rsp+8]
 call .Lxfree
 jmp .Lcolbad
.Lsheetend:
 mov rdi,[rsp+8]
 call .Lxfree
 jmp .Lcolnext

/* Match individual class tokens in a whitespace-separated class list. */
.Lhasclass:
 push rbx
 push r12
 push r13
 mov rbx,rdi
 mov r12,rsi
 mov rdi,rsi
 call strlen@PLT
 mov r13,rax
1: mov rdi,rbx
 lea rsi,[rip+.Lws]
 call strspn@PLT
 add rbx,rax
 cmp byte ptr [rbx],0
 je 3f
 mov rdi,rbx
 lea rsi,[rip+.Lws]
 call strcspn@PLT
 cmp rax,r13
 jne 2f
 mov rdi,rbx
 mov rsi,r12
 mov rdx,rax
 call memcmp@PLT
 test eax,eax
 jz 4f
 mov rax,r13
2: add rbx,rax
 jmp 1b
3: mov eax,1
4: pop r13
 pop r12
 pop rbx
 ret

/* Presentation attributes < tag < class < id < style. */
.Lcascade:
 save5 32
 mov rbx,rdi
 mov r12,rsi
 lea r15,[rip+.Lprops]
 xor r13d,r13d
1: movsxd rsi,dword ptr [r15+r13*4]
 add rsi,r15
 mov rdi,rbx
 call xmlGetProp@PLT
 test rax,rax
 jz 2f
 mov r14,rax
 mov rdi,r12
 mov esi,r13d
 mov rdx,rax
 call .Lapply
 mov rdi,r14
 call .Lxfree
2: inc r13d
 cmp r13d,NPROPS
 jb 1b
 mov r15,[r12+CTX]
 cmp qword ptr [r15+C_HEAD],0
 je .Linline
 prop rbx,class
 mov [rsp],rax
 mov dword ptr [rsp+24],0
 test rax,rax
 jz 1f
 mov rdi,rax
 call strlen@PLT
 mov [rsp+24],eax
1: prop rbx,id
 mov [rsp+8],rax
 xor r14d,r14d
.Lspecific:
 mov r13,[r15+C_HEAD]
.Lrulenext:
 cmp [r13+24],r14d
 jne .Lruleskip
 mov rsi,[r13+8]
 test r14d,r14d
 jz .Ltagmatch
 inc rsi
 mov rdi,[rsp+r14*8-8]
 test rdi,rdi
 jz .Lruleskip
 cmp r14d,1
 jne .Lstringmatch
 mov eax,[rsp+24]
 sub [r15+C_WORK],eax
 js .Lrulesfail
 call .Lhasclass
 jmp .Lmatched
.Ltagmatch:
 cmp byte ptr [rsi],'*'
 je .Lrulehit
 mov rdi,[rbx+NAME]
.Lstringmatch:
 call strcmp@PLT
.Lmatched:
 test eax,eax
 jne .Lruleskip
.Lrulehit:
 mov eax,[r13+28]
 sub [r15+C_WORK],eax
 js .Lrulesfail
 mov rdi,[r13+16]
 call strdup@PLT
 test rax,rax
 jz .Lrulesfail
 mov [rsp+16],rax
 mov rdi,r12
 mov rsi,rax
 call .Ldecls
 mov rdi,[rsp+16]
 call free@PLT
.Lruleskip:
 mov r13,[r13]
 test r13,r13
 jnz .Lrulenext
 inc r14d
 cmp r14d,3
 jne .Lspecific
.Lrulesfail:
 mov rdi,[rsp]
 call .Lxfree
 mov rdi,[rsp+8]
 call .Lxfree
 cmp r14d,3
 jne .Lcascadebad
.Linline:
 prop rbx,style
 mov r13,rax
 test rax,rax
 jz 1f
 mov rdi,r12
 mov rsi,rax
 call .Ldecls
 mov rdi,r13
 call .Lxfree
1: mov eax,1
 jmp 2f
.Lcascadebad:
 xor eax,eax
2: done5 32
