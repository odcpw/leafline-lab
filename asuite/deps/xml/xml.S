/* Private, in-memory XML/HTML DOM parser. System V AMD64, tree.h ABI. */
.intel_syntax noprefix
.section .note.GNU-stack,"",@progbits

.section .data.rel,"aw",@progbits
.p2align 3
.globl xmlFree
.type xmlFree,@object
.size xmlFree,8
xmlFree: .quad free

/* Common prefix + node, attribute, document and namespace offsets. */
.equ KIND,8
.equ NAME,16
.equ CHILD,24
.equ LAST,32
.equ PARENT,40
.equ NEXT,48
.equ PREV,56
.equ DOC,64
.equ NS,72
.equ CONTENT,80
.equ ATTR,88
.equ NSDEF,96
.equ EXTRA,118
.equ STANDALONE,76
.equ DTD,80
.equ OLDNS,96
.equ PARSEFLAGS,168
.equ HREF,16
.equ PREFIX,24

/* Parser and xmlops build as a pair. The four padding bytes between
 * tree.h type and name (href on xmlNs) are private; all fields, including
 * _private, retain their ABI. Only our XML parser sets these tags. */
.equ OWN,12
.equ POOLED,0x504f4f4c
.equ BLOCKS,176                    /* private tail after xmlDoc */
.equ INPUT,184
.equ DIRTY,192
.equ LENGTH,196

.text
.globl xmlDocGetRootElement
.type xmlDocGetRootElement,@function
xmlDocGetRootElement:
    mov rax,rdi
    test rax,rax
    jz 3f
    mov rax,[rax+CHILD]
1:  test rax,rax
    jz 3f
    cmp dword ptr [rax+KIND],1
    je 3f
    mov rax,[rax+NEXT]
    jmp 1b
3:  ret
.size xmlDocGetRootElement,.-xmlDocGetRootElement

.globl xmlGetIntSubset
.type xmlGetIntSubset,@function
xmlGetIntSubset:
    mov rax,rdi
    test rax,rax
    jz 1f
    mov rax,[rax+DTD]
1:  ret
.size xmlGetIntSubset,.-xmlGetIntSubset

.globl xmlFreeDoc
.type xmlFreeDoc,@function
xmlFreeDoc:
    test rdi,rdi
    jz 3f
    push rbx
    push r12
    push r13
    mov rbx,rdi
    cmp dword ptr [rbx+OWN],POOLED
    jne .Lwalk_tree
    cmp byte ptr [rbx+DIRTY],0
    je .Lfree_blocks
.Lwalk_tree:
    mov r12,[rbx+CHILD]
1:  test r12,r12
    jz 2f
    mov r13,[r12+NEXT]
    mov qword ptr [r12+NEXT],0
    mov qword ptr [r12+PREV],0
    mov qword ptr [r12+PARENT],0
    mov rdi,r12
    call xmlFreeNode@PLT
    mov r12,r13
    jmp 1b
2:  cmp dword ptr [rbx+OWN],POOLED
    jne .Lfree_oldns
.Lfree_blocks:
    mov rdi,[rbx+INPUT]
    call free@PLT
    mov rdi,[rbx+BLOCKS]
.Lfree_block:
    test rdi,rdi
    jz 4f
    mov r12,[rdi]
    call free@PLT
    mov rdi,r12
    jmp .Lfree_block
.Lfree_oldns:
    mov r12,[rbx+OLDNS]           /* implicit xml binding, if used */
    test r12,r12
    jz 4f
    mov rdi,[r12+HREF]
    call free@PLT
    mov rdi,[r12+PREFIX]
    call free@PLT
    mov rdi,r12
    call free@PLT
4:  mov rdi,rbx
    pop r13
    pop r12
    pop rbx
    jmp free@PLT
3:  ret
.size xmlFreeDoc,.-xmlFreeDoc

/* Parser calling convention within this translation unit:
 * r15 -> per-invocation context; rbx -> next byte of private padded copy;
 * r12 -> open element or document. Helpers can consume input and adjust
 * the open stack. r13/r14 are callee-saved unless noted. All allocations
 * belong to doc, BASE, TMPNAME or VALUE before the next fallible operation,
 * so syntax, allocation and quota failures can share a single unwind. */
.equ DOCUMENT,0
.equ BASE,8
.equ TMPNAME,16
.equ VALUE,24
.equ ROOT,32
.equ HEAD,40
.equ BODY,48
.equ ATTAIL,56
.equ NSTAIL,64
.equ MODE,72                       /* 0 XML, 1 HTML */
.equ OPTIONS,76
.equ DEPTH,80
.equ BUDGET,84
.equ WORK,88
.equ NATTS,92
.equ FORCED,96
.equ NON_ASCII,97
.equ DISCARD,100
.equ XML_DECLARED,104
.equ FLAGS,108
.equ CUR,112
.equ END,120
.equ SIZE,128
.equ TAGS,144                      /* raw names in input, for XML close tags */
.equ LIMIT,256
.equ SAVED_RBP,TAGS+8*LIMIT
.equ CTX,SAVED_RBP+16

.macro charge
    dec dword ptr [r15+WORK]
    js .Lreject
.endm

.globl htmlReadMemory
.type htmlReadMemory,@function
htmlReadMemory:
    mov eax,1
    jmp .Lparse
.size htmlReadMemory,.-htmlReadMemory

.globl xmlReadMemory
.type xmlReadMemory,@function
xmlReadMemory:
    xor eax,eax
.Lparse:
    test rdi,rdi
    jz .Lno_input
    test esi,esi
    jle .Lno_input
    cmp esi,16777216
    ja .Lno_input
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,CTX
    mov r15,rsp
    mov [r15+SAVED_RBP],rbp         /* reject can bypass helper epilogues */
    mov r13,rdi
    mov r14d,esi
    mov r12d,eax
    mov rdi,rsp
    mov rbx,rcx
    mov ecx,TAGS/8
    xor eax,eax
    rep stosq
    mov [r15+MODE],r12d
    mov [r15+OPTIONS],r8d
    mov dword ptr [r15+SIZE],1024
    mov dword ptr [r15+BUDGET],600000
    mov dword ptr [r15+WORK],24000000
    test rbx,rbx
    jz 1f
    mov byte ptr [r15+FORCED],1
    mov rdi,rbx
    call .Lcheck_encoding
1:  lea rdi,[r14+32]
    call malloc@PLT
    test rax,rax
    jz .Lreject
    mov [r15+BASE],rax
    mov rdi,rax
    mov rsi,r13
    mov rdx,r14
    call memcpy@PLT
    mov rbx,[r15+BASE]
    lea rdi,[rbx+r14]
    pxor xmm0,xmm0
    movdqu [rdi],xmm0
    movdqu [rdi+16],xmm0
    call .Lnormalize
    mov edi,1
    mov esi,200
    call calloc@PLT
    test rax,rax
    jz .Lreject
    mov r12,rax
    mov [r15+DOCUMENT],rax
    mov [rax+DOC],rax
    mov dword ptr [rax+STANDALONE],-1
    mov ecx,[r15+OPTIONS]
    mov [rax+PARSEFLAGS],ecx
    mov dword ptr [rax+KIND],9
    cmp dword ptr [r15+MODE],0
    jne .Lhtml_begin
    mov dword ptr [rax+OWN],POOLED
    mov [rax+LENGTH],r14d
    call .Ldeclaration
.Lloop:
    cmp dword ptr [r15+MODE],0
    jne .Lhtml_loop
    cmp r12,[r15+DOCUMENT]
    jne 1f
    call .Lws
    cmp byte ptr [rbx],0
    je .Lxml_eof
    cmp byte ptr [rbx],'<'
    jne .Lreject
1:  mov al,[rbx]
    test al,al
    jz .Lreject
    cmp al,'<'
    jne .Lxml_text
.Lxml_lt_seen:
    inc rbx
    mov al,[rbx]
    cmp al,'!'
    je .Lbang
    cmp al,'?'
    je .Lpi
    cmp al,'/'
    je .Lclose
    mov r13,rbx
    call .Lxml_name
    cmp dword ptr [r15+DEPTH],LIMIT
    jae .Lreject
    mov ecx,[r15+DEPTH]
    mov [r15+TAGS+rcx*8],r13
    cmp r12,[r15+DOCUMENT]
    jne .Lopen
    cmp qword ptr [r15+ROOT],0
    jne .Lreject
.Lopen:
    mov edi,1
    mov rsi,r12
    call .Lmake
    mov r12,rax
    inc dword ptr [r15+DEPTH]
    cmp dword ptr [r15+DEPTH],LIMIT
    ja .Lreject
    cmp dword ptr [r15+DEPTH],1
    jne 1f
    mov [r15+ROOT],rax
1:  cmp byte ptr [rbx],'>'
    jne .Lwith_attrs
    cmp dword ptr [r15+MODE],0
    jne .Lwith_attrs
    inc rbx
    mov rdi,r12
    call .Lresolve
    jmp .Lloop
.Lwith_attrs:
    mov qword ptr [r15+ATTAIL],0
    mov qword ptr [r15+NSTAIL],0
    mov dword ptr [r15+XML_DECLARED],0
    mov dword ptr [r15+NATTS],0
.Lstart_attrs:
    call .Lattributes                 /* eax = syntax '/>' */
    cmp dword ptr [r15+MODE],0
    jne .Lhtml_opened
    mov r13d,eax
    call .Lbind
    test r13d,r13d
    jz .Lloop
    mov word ptr [r12+EXTRA],1
    jmp .Lpop

.Lclose:
    inc rbx
    mov eax,[r15+DEPTH]
    test eax,eax
    jz .Lreject
    mov r13,[r15+TAGS+rax*8-8]
1:  mov al,[r13]
    cmp al,'>'
    je 2f
    cmp al,32
    jbe 2f
    cmp [rbx],al
    jne .Lreject
    inc rbx
    inc r13
    jmp 1b
2:  call .Lws
    cmp byte ptr [rbx],'>'
    jne .Lreject
    inc rbx
.Lpop:
    mov r12,[r12+PARENT]
    dec dword ptr [r15+DEPTH]
    jmp .Lloop

/* Scan the padded private copy for '<', zero or xmm4 (splat).
 * The first sentinel always wins, even when later lanes are padding.
 * Keep xmm3/xmm4 live across a false delimiter such as isolated ']'. */
.macro scan_markup plain=0,attr=0
.Lmarkup_next\@:
    movdqu xmm0,[rbx]
    movdqa xmm1,xmm0
    movdqa xmm2,xmm0
    .if \plain
    movdqa xmm5,xmm0
    pcmpeqb xmm5,[rip+.Lamps]
    .if \attr
    psubusb xmm0,[rip+.Lc0]        /* 0..31 all become zero */
    .endif
    .endif
    pcmpeqb xmm0,xmm3
    pcmpeqb xmm1,[rip+.Llt]
    pcmpeqb xmm2,xmm4
    por xmm0,xmm1
    por xmm0,xmm2
    .if \plain
    por xmm0,xmm5
    .endif
    pmovmskb eax,xmm0
    test eax,eax
    jnz .Lmarkup_hit\@
    add rbx,16
    jmp .Lmarkup_next\@
.Lmarkup_hit\@:
    bsf eax,eax
    add rbx,rax
.endm

.Lxml_text:
    mov r13,rbx
    pxor xmm3,xmm3
    movdqa xmm4,[rip+.Lrbr]
    /* No entity? Keep the string in the owned input, terminating it
     * over '<' and dispatching as if that delimiter was consumed. */
    scan_markup 1
    cmp byte ptr [rbx],'<'
    jne 1f
    mov byte ptr [rbx],0
    mov [r15+VALUE],r13
    mov rsi,r12
    call .Ltext_node
    jmp .Lxml_lt_seen
1:  scan_markup
    mov al,[rbx]
    test al,al
    jz .Lreject
    cmp al,'<'
    je .Ladd_text
    inc rbx
    cmp word ptr [rbx],0x3e5d       /* ]]> */
    jne 1b
    jmp .Lreject
.Ladd_text:
    mov rdi,r13
    xor esi,esi
    call .Ldecode
    mov rsi,r12
    call .Ltext_node
    jmp .Lloop

.Lxml_eof:
    cmp qword ptr [r15+ROOT],0
    je .Lreject
    mov r12,[r15+DOCUMENT]
    mov rax,[r15+BASE]
    mov [r12+INPUT],rax
    mov qword ptr [r15+BASE],0
.Lsuccess:
    mov r12,[r15+DOCUMENT]
    jmp .Lfinish
.Lreject:
    mov rsp,r15
    mov rdi,[r15+DOCUMENT]
    call xmlFreeDoc@PLT
    xor r12d,r12d
.Lfinish:
    mov rdi,[r15+BASE]
    call free@PLT
    call .Ldrop_pair
    mov rax,r12
    mov rbp,[r15+SAVED_RBP]
    add rsp,CTX
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.Lno_input:
    xor eax,eax
    ret
.size xmlReadMemory,.-xmlReadMemory

/* Transfer pending name and value to a new DOM node. For attributes the
 * value belongs to their text child, so keep it pending until that call. */
.Lmake:
    dec dword ptr [r15+BUDGET]
    js .Lreject
    push rdi
    push rsi
    sub rsp,8
    mov esi,120                    /* sizeof(xmlNode) */
    cmp edi,14
    jne 4f
    mov esi,136                    /* sizeof(xmlDtd) */
4:  cmp edi,2
    jne 5f
    mov esi,104                    /* sizeof(xmlAttr) */
5:  cmp dword ptr [r15+MODE],0
    jne 6f
    call .Lpool_zero
    jmp 7f
6:  mov edi,1
    call calloc@PLT
7:
    add rsp,8
    pop rsi
    pop rdi
    test rax,rax
    jz .Lreject
    mov [rax+KIND],edi
    mov [rax+PARENT],rsi
    mov rcx,[r15+DOCUMENT]
    mov [rax+DOC],rcx
    mov rcx,[r15+TMPNAME]
    mov [rax+NAME],rcx
    mov qword ptr [r15+TMPNAME],0
    cmp edi,2
    je 3f
.Llink_child:
    mov rcx,[r15+VALUE]
    mov [rax+CONTENT],rcx
    mov qword ptr [r15+VALUE],0
    mov rcx,[rsi+LAST]
    mov [rsi+LAST],rax
    test rcx,rcx
    jz 2f
1:  mov [rcx+NEXT],rax
    mov [rax+PREV],rcx
    ret
2:  mov [rsi+CHILD],rax
    ret
3:  mov rcx,[r15+ATTAIL]
    mov [r15+ATTAIL],rax
    test rcx,rcx
    jnz 1b
    mov [rsi+ATTR],rax
    ret

.Ltext_node:
    cmp dword ptr [r15+MODE],0
    jne 1f
    /* No pending name on this path. Fold the independent writable
     * "text" name into the same reservation as the node. */
    dec dword ptr [r15+BUDGET]
    js .Lreject
    mov edi,128
    sub rsp,8
    call .Lpool
    add rsp,8
    pxor xmm0,xmm0
    movq [rax],xmm0
    mov dword ptr [rax+KIND],3
    mov dword ptr [rax+OWN],POOLED
    lea rcx,[rax+120]
    mov qword ptr [rcx],0x74786574
    mov [rax+NAME],rcx
    movdqu [rax+CHILD],xmm0
    mov [rax+PARENT],rsi
    movdqu [rax+NEXT],xmm0
    mov rcx,[r15+DOCUMENT]
    mov [rax+DOC],rcx
    movq [rax+NS],xmm0
    movdqu [rax+ATTR],xmm0
    movdqu [rax+104],xmm0
    jmp .Llink_child
1:  push rsi
    lea rdi,[rip+.Ltext]
    call .Lcopy_name
    pop rsi
    mov edi,3
    jmp .Lmake

.Lcopy_name:
    sub rsp,8
    call .Ldupz
    add rsp,8
    test rax,rax
    jz .Lreject
    mov [r15+TMPNAME],rax
    ret

.Lslice_name:                       /* [rdi,rbx) */
    sub rsp,8
    mov rsi,rbx
    sub rsi,rdi
    cmp rsi,50000
    ja .Lreject
    cmp rsi,8
    jae 1f
    cmp dword ptr [r15+MODE],0
    jne 1f
    /* Read only from the padded copy. A tiny QName occupies an entire
     * eight-byte slot; clear all the bytes following the name. */
    mov edi,8
    call .Lpool
    mov rdi,rbx
    sub rdi,rsi
    mov rdx,-1
    lea ecx,[rsi*8]
    shl rdx,cl
    not rdx
    and rdx,[rdi]
    mov [rax],rdx
    jmp 2f
1:  call .Ldupn
2:
    add rsp,8
    test rax,rax
    jz .Lreject
    mov [r15+TMPNAME],rax
    ret

.Lliteral:                          /* raw string [rdi,rbx) */
    sub rsp,8
    mov rsi,rbx
    sub rsi,rdi
    call .Ldupn
    add rsp,8
    test rax,rax
    jz .Lreject
    mov [r15+VALUE],rax
    ret

.Ldrop_pair:
    cmp dword ptr [r15+MODE],0
    jne 1f
    mov qword ptr [r15+TMPNAME],0
    mov qword ptr [r15+VALUE],0
    ret
1:  sub rsp,8
    mov rdi,[r15+TMPNAME]
    call free@PLT
    mov qword ptr [r15+TMPNAME],0
    mov rdi,[r15+VALUE]
    call free@PLT
    mov qword ptr [r15+VALUE],0
    add rsp,8
    ret

/* Small bump blocks for XML nodes and strings. No outstanding mallocs
 * on the error path: attach each block before returning. Max request is
 * bounded by the input limit or sizeof(xmlDtd); preserve rsi for callers.
 * Large strings get their own block without displacing the current one. */
.p2align 4
.Lpool:
    add rdi,7
    and rdi,-8
    mov rax,[r15+CUR]
    lea rdx,[rax+rdi]
    cmp rdx,[r15+END]
    ja .Lpool_more
    mov [r15+CUR],rdx
    ret
.Lpool_more:
    push rsi
    push rdi
    sub rsp,8
    lea rdi,[rdi+8]
    mov ecx,[r15+SIZE]
    cmp rdi,rcx
    cmovb rdi,rcx
    call malloc@PLT
    test rax,rax
    jz .Lreject
    add rsp,8
    pop rdi
    pop rsi
    mov rdx,[r15+DOCUMENT]
    mov rcx,[rdx+BLOCKS]
    mov [rax],rcx
    mov [rdx+BLOCKS],rax
    add rax,8
    mov ecx,[r15+SIZE]
    sub ecx,8
    cmp rdi,rcx
    ja 1f
    lea rdx,[rax+rcx]
    cmp ecx,65536-8
    je 2f
    shl dword ptr [r15+SIZE],1
2:
    mov [r15+END],rdx
    lea rdx,[rax+rdi]
    mov [r15+CUR],rdx
1:  ret

/* esi = 48 (ns), 104 (attr), 120 (node), or 136 (DTD) */
.Lpool_zero:
    sub rsp,8
    mov edi,esi
    call .Lpool
    add rsp,8
    pxor xmm0,xmm0
    movdqu [rax],xmm0
    movdqu [rax+16],xmm0
    movdqu [rax+32],xmm0
    mov dword ptr [rax+OWN],POOLED
    cmp esi,48
    je 1f
    movdqu [rax+48],xmm0
    movdqu [rax+64],xmm0
    movdqu [rax+80],xmm0
    movq [rax+96],xmm0
    cmp esi,104
    je 1f
    movdqu [rax+104],xmm0
    cmp esi,120
    je 1f
    movdqu [rax+120],xmm0
1:  ret

.Ldupz:
    cmp dword ptr [r15+MODE],0
    jne strdup@PLT
    push rdi
    call strlen@PLT
    pop rdi
    mov rsi,rax
.Ldupn:
    cmp dword ptr [r15+MODE],0
    jne strndup@PLT
    push rdi
    lea rdi,[rsi+1]
    call .Lpool
    mov rcx,rsi
    pop rsi
    mov rdi,rax
    rep movsb
    mov byte ptr [rdi],0
    ret

.section .rodata
.Ltext: .asciz "text"
.Lcomment: .asciz "comment"
.Lxml: .asciz "xml"
.Lxmluri: .asciz "http://www.w3.org/XML/1998/namespace"
.Lxmlnsuri: .asciz "http://www.w3.org/2000/xmlns/"
.text
#include "syntax.inc"
#include "values.inc"
#include "attrs.inc"
#include "html.inc"
