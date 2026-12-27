/* Memory-only SVG paint engine for art.S.  All traversal, geometry, CSS and
 * compositing state belongs to a render, not to the document or the process. */
.intel_syntax noprefix
.section .note.GNU-stack,"",@progbits

/* Handle: private object prefix, owning doc, borrowed root, resolution. */
.equ H_DOC,16
.equ H_ROOT,24
.equ H_DPI,32
.equ H_BYTES,40
/* xmlNode */
.equ KIND,8
.equ NAME,16
.equ KIDS,24
.equ NEXT,48
/* Render budget & CSS */
.equ C_NODES,0
.equ C_IMAGES,4
.equ C_PIXELS,8
.equ C_LAYERS,12
.equ C_RULES,16
.equ C_WORK,20
.equ C_HEAD,24
.equ C_TAIL,32
.equ C_IDS,40
.equ C_IDSLEFT,48
.equ C_VISITS,52
.equ C_COST,56
.equ C_TEXT,60
.equ C_USE,64
.equ C_MEMO,72
.equ C_SIZE,80
/* Inherited state starts with the affine matrix */
.equ VW,48
.equ VH,56
.equ DPI,64
.equ FILL,72
.equ STROKE,80
.equ PEN,88
.equ FONT,96
.equ FALPHA,104
.equ SALPHA,108
.equ ALPHA,112
.equ RULE,116
.equ ANCHOR,120
.equ WEIGHT,124
.equ HIDE,128
.equ DEPTH,132
.equ SURF,136
.equ CTX,144
.equ COLOR,152
.equ TARGET,160
.equ STATE,176

.macro save5 locals=0
 push rbx
 push r12
 push r13
 push r14
 push r15
 .if \locals
 sub rsp,\locals
 .endif
.endm
.macro done5 locals=0
 .if \locals
 add rsp,\locals
 .endif
 pop r15
 pop r14
 pop r13
 pop r12
 pop rbx
 ret
.endm
.macro prop node, key
 mov rdi,\node
 lea rsi,[rip+.L\key]
 call xmlGetProp@PLT
.endm
.macro match reg, key, target
 mov rdi,\reg
 lea rsi,[rip+.L\key]
 call strcmp@PLT
 test eax,eax
 jz \target
.endm
.macro number key, axis, slot
 mov rdi,rbx
 lea rsi,[rip+.L\key]
 mov rdx,r12
 movsd xmm0,[r12+\axis]
 call .Lattrnum
 movsd [rsp+\slot],xmm0
.endm

/* Length with intrinsic fallback; a literal zero is not a missing length.
 * .Lattrnum returns al=1 if present and xmm0=resolved length. */
.macro dimension key,axis,slot,base,source,empty
 number \key,\axis,\slot
 test al,al
 jnz 8f
 movsd xmm0,[\base+\source]
 movsd [rsp+\slot],xmm0
8: pxor xmm1,xmm1
 ucomisd xmm0,xmm1
 jbe \empty
.endm

.section .rodata
.irp key,svg,viewBox,preserveAspectRatio,g,a,switch,defs,use,symbol,style,id,class,image,href,path,d,polyline,polygon,points,rect,line,circle,ellipse,text,tspan,x,y,width,height,x1,x2,y1,y2,cx,cy,rx,ry,r,dx,dy,transform,translate,scale,rotate,matrix,skewX,skewY,none,slice,fill,stroke,color,opacity,display,visibility,hidden,evenodd,middle,end,bold,normal,transparent,currentColor
.L\key: .asciz "\key"
.endr
.Lxhref: .asciz "xlink:href"
.Lsep: .asciz " ,\r\n\t"
.Lws: .asciz " \r\n\t\f"
.balign 16
.Labs: .quad 0x7fffffffffffffff,0x7fffffffffffffff
.Lneg: .quad 0x8000000000000000,0
.Lidentity: .double 1,0,0,1,0,0
.Lone: .double 1
.Lhalf: .double 0.5
.Ldpi: .double 96
.Ltwelve: .double 12
.Lhundred: .double 100
.Lmax: .double 10000000
.Ledge: .double 8192
.Lalpha: .double 255

.text
.Lxfree:
 test rdi,rdi
 jz 1f
 mov rax,[rip+xmlFree@GOTPCREL]
 jmp [rax]
1: ret
.Lok:
 mov eax,1
 ret
.Lbad:
 xor eax,eax
 ret
.Ldestroy:
 push rdi
 mov rdi,[rdi+H_DOC]
 call xmlFreeDoc@PLT
 pop rdi
 jmp free@PLT

.globl rsvg_handle_new_from_data
.type rsvg_handle_new_from_data,@function
rsvg_handle_new_from_data:
 test rdi,rdi
 jz .Lbad
 lea rax,[rsi-1]
 /* Reader can wrap up to 8 MiB of raster in a base64 document. */
 cmp rax,12582911
 ja .Lbad
 push rbx
 push r12
 sub rsp,8
 mov [rsp],esi
 xor edx,edx
 xor ecx,ecx
 mov r8d,0x800860             /* NO_XXE, NONET, NOWARNING, NOERROR */
 call xmlReadMemory@PLT
 test rax,rax
 jz .Lnewret
 mov rbx,rax
 mov rdi,rbx
 call xmlGetIntSubset@PLT
 test rax,rax
 jnz .Lnodoc
 mov rdi,rbx
 call xmlDocGetRootElement@PLT
 test rax,rax
 jz .Lnodoc
 mov r12,rax
 mov rdi,[rax+NAME]
 lea rsi,[rip+.Lsvg]
 call strcmp@PLT
 test eax,eax
 jnz .Lnodoc
 mov edi,48
 call malloc@PLT
 test rax,rax
 jz .Lnodoc
 lea rcx,[rip+.Ldestroy]
 mov [rax],rcx
 mov qword ptr [rax+8],1
 mov [rax+H_DOC],rbx
 mov [rax+H_ROOT],r12
 mov ecx,[rsp]
 mov [rax+H_BYTES],ecx
 movsd xmm0,[rip+.Ldpi]
 movsd [rax+H_DPI],xmm0
 jmp .Lnewret
.Lnodoc:
 mov rdi,rbx
 call xmlFreeDoc@PLT
 xor eax,eax
.Lnewret:
 add rsp,8
 pop r12
 pop rbx
 ret
.size rsvg_handle_new_from_data,.-rsvg_handle_new_from_data

.globl rsvg_handle_set_dpi
.type rsvg_handle_set_dpi,@function
rsvg_handle_set_dpi:
 test rdi,rdi
 jz 2f
 pxor xmm1,xmm1
 ucomisd xmm0,xmm1
 jbe 1f
 ucomisd xmm0,[rip+.Ledge]
 jbe 3f
1: movsd xmm0,[rip+.Ldpi]
3: movsd [rdi+H_DPI],xmm0
2: ret
.size rsvg_handle_set_dpi,.-rsvg_handle_set_dpi

/* Defaults + intrinsic sizes from absolute dimensions or the viewBox. */
.Linit:
 push rbx
 push r12
 sub rsp,56
 mov rbx,rdi
 mov r12,rsi
 mov rdi,rsi
 xor eax,eax
 mov ecx,STATE/8
 rep stosq
 movsd xmm0,[rip+.Lone]
 movsd [r12],xmm0
 movsd [r12+24],xmm0
 movsd [r12+PEN],xmm0
 movsd xmm0,[rip+.Ltwelve]
 movsd [r12+FONT],xmm0
 movsd xmm0,[rbx+H_DPI]
 movsd [r12+DPI],xmm0
 mov dword ptr [r12+WEIGHT],400
 mov qword ptr [r12+STROKE],-1
 mov dword ptr [r12+FALPHA],255
 mov dword ptr [r12+SALPHA],255
 mov rbx,[rbx+H_ROOT]
 mov rdi,rbx
 mov rsi,rsp
 call .Lview
 test eax,eax
 js 1f
 number width,VW,32
 number height,VH,40
 movupd xmm0,[rsp+32]
 pxor xmm1,xmm1
 cmpltpd xmm1,xmm0
 movmskpd eax,xmm1
 cmp eax,3
 je 2f
 movupd xmm0,[rsp+16]
2: movupd [r12+VW],xmm0
 mov eax,1
 jmp 3f
1: xor eax,eax
3: add rsp,56
 pop r12
 pop rbx
 ret

.globl rsvg_handle_render_document
.type rsvg_handle_render_document,@function
rsvg_handle_render_document:
 xor ecx,ecx
.globl reader_svg_render
.hidden reader_svg_render
reader_svg_render:
 mov r9,rcx
 test rdi,rdi
 jz .Lbad
 test rsi,rsi
 jz .Lbad
 test rdx,rdx
 jz .Lbad
 mov rsi,[rsi]
 test rsi,rsi
 jz .Lbad
 cmp qword ptr [rsi+16],0
 je .Lbad
 cmp dword ptr [rsi+12],0
 jne .Lbad
 mov eax,[rsi]
 mov ecx,[rsi+4]
 lea r8d,[rax-1]
 cmp r8d,8191
 ja .Lbad
 lea r8d,[rcx-1]
 cmp r8d,8191
 ja .Lbad
 lea r8d,[rax*4]
 cmp [rsi+8],r8d
 jl .Lbad
 mov r8d,[rsi+8]
 imul r8d,ecx
 jo .Lbad
 imul eax,ecx
 cmp eax,16777216
 ja .Lbad
 save5 STATE+C_SIZE+64
 mov [rsp+STATE+C_MEMO],r9
 mov r15,rdx
 /* Bound expansion even when a use target contains a very large subtree.
  * Charge at least 256 KiB, or the full input size, against 64 MiB. */
 mov ecx,[rdi+H_BYTES]
 mov eax,262144
 cmp ecx,eax
 cmovb ecx,eax
 mov eax,67108864
 xor edx,edx
 div ecx
 mov [rsp+STATE+C_USE],eax
 mov rbx,[rdi+H_ROOT]
 mov r12,rsp
 mov r14,rsi
 mov rsi,rsp
 call .Linit
 test eax,eax
 jz .Lrenderout
 lea r13,[rsp+STATE]
 mov [r12+CTX],r13
 mov [r12+SURF],r14
 mov qword ptr [r13+C_IDS],0
 mov dword ptr [r13+C_IDSLEFT],4096
 mov dword ptr [r13+C_VISITS],65536
 mov dword ptr [r13+C_COST],1500000000
 mov dword ptr [r13+C_TEXT],256
 mov dword ptr [r13+C_NODES],65536
 mov dword ptr [r13+C_IMAGES],16
 mov dword ptr [r13+C_PIXELS],16777216
 mov dword ptr [r13+C_LAYERS],67108864
 mov dword ptr [r13+C_RULES],128
 mov dword ptr [r13+C_WORK],33554432
 mov qword ptr [r13+C_HEAD],0
 lea rax,[r13+C_HEAD]
 mov [r13+C_TAIL],rax
 /* Root viewport; source box = viewBox or (0,0,intrinsic w,h). */
 mov rdi,rbx
 lea rsi,[r13+C_SIZE]
 call .Lview
 test eax,eax
 jnz .Lhavebox
 movupd xmm0,[r12+VW]
 pxor xmm1,xmm1
 cmpltpd xmm1,xmm0
 movmskpd eax,xmm1
 cmp eax,3
 je 1f
 movupd xmm0,[r15+16]
1: movupd [r13+C_SIZE+16],xmm0
.Lhavebox:
 movupd xmm0,[r13+C_SIZE+16]
 movupd [r12+VW],xmm0
 mov rdi,rbx
 mov rsi,r12
 lea rdx,[r13+C_SIZE]
 mov rcx,r15
 call .Lfit
 test eax,eax
 jz .Lrenderout
 mov rdi,rbx
 mov rsi,r13
 xor edx,edx
 call .Lcollect
 test eax,eax
 jz .Lrenderfree
 mov rdi,rbx
 mov rsi,r12
 call .Lvisit
.Lrenderfree:
 mov r15d,eax
 mov rdi,[r13+C_HEAD]
 call .Lfreecss
 mov rdi,[r13+C_IDS]
 call .Lfreeids
 mov eax,r15d
.Lrenderout:
 done5 STATE+C_SIZE+64
.size rsvg_handle_render_document,.-rsvg_handle_render_document

/* First-frame API, also works for vector documents. Cairo premultiplied
 * BGRA -> GdkPixbuf straight RGBA, including transparent pixels. */
.globl rsvg_handle_get_pixbuf_and_error
.type rsvg_handle_get_pixbuf_and_error,@function
rsvg_handle_get_pixbuf_and_error:
 test rdi,rdi
 jz .Lbad
 save5 STATE+48
 mov rbx,rdi
 mov rsi,rsp
 call .Linit
 test eax,eax
 jz .Lpbret
 movupd xmm0,[rsp+VW]
 movsd xmm1,[rip+.Lhalf]
 unpcklpd xmm1,xmm1
 addpd xmm0,xmm1
 cvttpd2dq xmm0,xmm0
 movd r13d,xmm0
 psrldq xmm0,4
 movd r14d,xmm0
 xor r15d,r15d
 lea eax,[r13-1]
 cmp eax,8191
 ja .Lpbout
 lea eax,[r14-1]
 cmp eax,8191
 ja .Lpbout
 mov eax,r13d
 imul eax,r14d
 cmp eax,16777216
 ja .Lpbout
 xor edi,edi
 mov esi,r13d
 mov edx,r14d
 call cairo_image_surface_create@PLT
 test rax,rax
 jz .Lpbout
 mov r12,rax
 mov [rsp],rax
 mov rdi,rbx
 mov rsi,rsp
 lea rdx,[rsp+16]
 pxor xmm0,xmm0
 movups [rdx],xmm0
 cvtsi2sd xmm0,r13d
 movsd [rdx+16],xmm0
 cvtsi2sd xmm0,r14d
 movsd [rdx+24],xmm0
 xor ecx,ecx
 call rsvg_handle_render_document@PLT
 test eax,eax
 jz .Lpbfree
 xor edi,edi
 mov esi,1
 mov edx,8
 mov ecx,r13d
 mov r8d,r14d
 call gdk_pixbuf_new@PLT
 test rax,rax
 jz .Lpbfree
 mov r15,rax
 mov rdi,rax
 call gdk_pixbuf_get_rowstride@PLT
 mov ebx,eax
 mov rdi,r15
 call gdk_pixbuf_get_pixels@PLT
 mov rdi,rax
 mov rsi,[r12+16]
.Lpbrow:
 xor ecx,ecx
.Lpbcol:
 mov r8d,[rsi+rcx*4]
 mov r9d,r8d
 shr r9d,24
 mov [rdi+rcx*4+3],r9b
 mov r10d,2
.Lpbcomp:
 movzx eax,r8b
 cmp r9d,255
 je 1f
 test r9d,r9d
 jz 1f
 imul eax,eax,255
 mov edx,r9d
 shr edx,1
 add eax,edx
 xor edx,edx
 div r9d
1: lea r11,[rdi+rcx*4]
 mov [r11+r10],al
 shr r8d,8
 dec r10d
 jns .Lpbcomp
 inc ecx
 cmp ecx,r13d
 jb .Lpbcol
 add rdi,rbx
 mov eax,[r12+8]
 add rsi,rax
 dec r14d
 jnz .Lpbrow
.Lpbfree:
 mov rdi,r12
 call cairo_surface_destroy@PLT
.Lpbout:
 mov rax,r15
.Lpbret:
 done5 STATE+48
.size rsvg_handle_get_pixbuf_and_error,.-rsvg_handle_get_pixbuf_and_error

#include "geometry.inc"
#include "style.inc"
#include "paint.inc"
#include "raster.inc"
