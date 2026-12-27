/* Recovery for HTML documents and fragments. Flag masks on the active
 * element stack drive omitted-end-tag handling without DOM rescans. */
.equ H_HTML,1
.equ H_HEAD,2
.equ H_BODY,4
.equ H_TOP,8                     /* may be placed in head */
.equ H_VOID,16
.equ H_RAW,32
.equ H_RCDATA,64
.equ H_BLOCK,128                 /* closes open paragraph */
.equ H_P,256
.equ H_LI,512
.equ H_LIST,1024
.equ H_DD,2048
.equ H_DL,4096
.equ H_TD,8192
.equ H_TR,16384
.equ H_PART,32768
.equ H_TABLE,65536
.equ H_OPT,131072
.equ H_SELECT,262144
.equ H_H,524288
.equ H_A,1048576
.equ H_OPTIONAL,H_LI|H_DD|H_TD|H_TR|H_PART|H_OPT|H_H|H_A

.section .rodata
.Lhtml: .asciz "html"
.Lhead: .asciz "head"
.Lbody: .asciz "body"
.macro htag name,flags
    .long \flags
    .byte 1f-.-1
    .asciz "\name"
1:
.endm
.Lhtags:
    htag p,H_P|H_BLOCK
    htag a,H_A
    htag br,H_VOID
    htag div,H_BLOCK
    htag img,H_VOID
    htag li,H_LI|H_BLOCK
    htag html,H_HTML
    htag body,H_BODY
    htag head,H_HEAD
    htag title,H_TOP|H_RCDATA
    htag style,H_TOP|H_RAW
    htag script,H_TOP|H_RAW
    htag noscript,H_TOP
    htag textarea,H_RCDATA
    htag xmp,H_RAW
    htag iframe,H_RAW
    htag noembed,H_RAW
    htag noframes,H_RAW
    htag meta,H_TOP|H_VOID
    htag link,H_TOP|H_VOID
    htag base,H_TOP|H_VOID
    htag basefont,H_TOP|H_VOID
    htag hr,H_VOID|H_BLOCK
    htag area,H_VOID
    htag col,H_VOID
    htag embed,H_VOID
    htag frame,H_VOID
    htag input,H_VOID
    htag isindex,H_VOID
    htag param,H_VOID
    htag source,H_VOID
    htag track,H_VOID
    htag wbr,H_VOID
    htag ul,H_LIST|H_BLOCK
    htag ol,H_LIST|H_BLOCK
    htag menu,H_LIST|H_BLOCK
    htag dl,H_DL|H_BLOCK
    htag dt,H_DD|H_BLOCK
    htag dd,H_DD|H_BLOCK
    htag table,H_TABLE|H_BLOCK
    htag thead,H_PART|H_BLOCK
    htag tfoot,H_PART|H_BLOCK
    htag tbody,H_PART|H_BLOCK
    htag td,H_TD|H_BLOCK
    htag th,H_TD|H_BLOCK
    htag tr,H_TR|H_BLOCK
    htag select,H_SELECT
    htag option,H_OPT
    htag h1,H_H|H_BLOCK
    htag h2,H_H|H_BLOCK
    htag h3,H_H|H_BLOCK
    htag h4,H_H|H_BLOCK
    htag h5,H_H|H_BLOCK
    htag h6,H_H|H_BLOCK
    htag address,H_BLOCK
    htag article,H_BLOCK
    htag aside,H_BLOCK
    htag blockquote,H_BLOCK
    htag fieldset,H_BLOCK
    htag figcaption,H_BLOCK
    htag figure,H_BLOCK
    htag footer,H_BLOCK
    htag form,H_BLOCK
    htag header,H_BLOCK
    htag hgroup,H_BLOCK
    htag main,H_BLOCK
    htag nav,H_BLOCK
    htag pre,H_BLOCK
    htag section,H_BLOCK
    .long 0
    .byte 0
.purgem htag
.text

.Lhtml_begin:
    mov dword ptr [r12+KIND],13
    test dword ptr [r15+OPTIONS],4   /* HTML_PARSE_NODEFDTD */
    jnz .Lhtml_loop
    call .Lhtml_dtd
    jmp .Lhtml_loop
.Lhtml_dtd:
    sub rsp,8
    lea rdi,[rip+.Lhtml]
    call .Lcopy_name
    mov edi,14
    mov rsi,[r15+DOCUMENT]
    call .Lmake
    mov rcx,[r15+DOCUMENT]
    mov [rcx+DTD],rax
    add rsp,8
    ret

.Lhtml_loop:
    cmp byte ptr [rbx],0
    je .Lsuccess
    cmp r12,[r15+DOCUMENT]
    jne 1f
    call .Lws
    cmp byte ptr [rbx],0
    je .Lsuccess
1:  mov r13,rbx
    xor r14d,r14d
2:  mov al,[rbx]
    test al,al
    jz .Lhtml_data
    cmp al,'<'
    je 4f
    cmp al,32
    jbe 3f
    mov r14d,1
3:  inc rbx
    jmp 2b
4:  movzx eax,byte ptr [rbx+1]
    cmp al,'!'
    je 5f
    cmp al,'?'
    je 5f
    cmp al,'/'
    je 5f
    or eax,32
    sub eax,'a'
    cmp eax,25
    jbe 5f
    mov r14d,1
    jmp 3b
5:  cmp r13,rbx
    je .Lhtml_tag
.Lhtml_data:
    test r14d,r14d
    jz .Ladd_text
    mov dword ptr [r15+FLAGS],0
    call .Lcontainers
    jmp .Ladd_text

.Lhtml_tag:
    inc rbx
    mov al,[rbx]
    cmp al,'!'
    je .Lhtml_bang
    cmp al,'?'
    je .Lbogus_comment
    cmp al,'/'
    je .Lhtml_close
    call .Lhtml_name
    mov rdi,rax
    call .Lclassify
    mov [r15+FLAGS],eax
    test eax,H_HTML
    jz 1f
    cmp qword ptr [r15+ROOT],0
    jne .Lignore_tag
    jmp .Lopen
1:  test eax,H_HEAD
    jz 2f
    cmp qword ptr [r15+HEAD],0
    jne .Lignore_tag
    cmp qword ptr [r15+BODY],0
    jne .Lignore_tag
2:  test eax,H_BODY
    jz 3f
    cmp qword ptr [r15+BODY],0
    jne .Lignore_tag
3:  call .Lcontainers
    mov edx,[r15+FLAGS]
    test edx,H_BLOCK
    jz 4f
    mov eax,H_P
    mov esi,H_TABLE|H_TD|H_LIST|H_DL
    call .Lauto_close
4:  mov eax,[r15+FLAGS]
    and eax,H_OPTIONAL
    jz .Lopen
    xor esi,esi
    test eax,H_LI
    jz 5f
    mov esi,H_LIST
5:  test eax,H_DD
    jz 6f
    mov esi,H_DL
6:  test eax,H_TD|H_TR|H_PART
    jz 7f
    mov esi,H_TABLE
7:  test eax,H_OPT
    jz 8f
    mov esi,H_SELECT
8:  call .Lauto_close
    jmp .Lopen
.Lignore_tag:
    mov dword ptr [r15+DISCARD],1
    call .Ldrop_pair
    mov dword ptr [r15+NATTS],0
    jmp .Lstart_attrs

.Lhtml_opened:
    cmp dword ptr [r15+DISCARD],0
    je 1f
    mov dword ptr [r15+DISCARD],0
    jmp .Lhtml_loop
1:  mov edx,[r15+FLAGS]
    mov ecx,[r15+DEPTH]
    mov [r15+TAGS+rcx*8-8],edx
    test edx,H_HEAD
    jz 2f
    mov [r15+HEAD],r12
2:  test edx,H_BODY
    jz 3f
    mov [r15+BODY],r12
3:  test eax,eax
    jz 4f
    mov word ptr [r12+EXTRA],1
    jmp .Lpop
4:  test edx,H_VOID
    jnz .Lpop
    test edx,H_RAW|H_RCDATA
    jz .Lhtml_loop

/* RAWTEXT/RCDATA: only a matching close can leave this tokenizer mode. */
    mov r13,rbx
    mov r14,[r12+NAME]
.Lraw_search:
    cmp byte ptr [rbx],0
    je .Lraw_emit
    cmp word ptr [rbx],0x2f3c
    jne .Lraw_next
    xor ecx,ecx
1:  mov al,[r14+rcx]
    test al,al
    jz 2f
    mov dl,[rbx+rcx+2]
    or dl,32
    cmp dl,al
    jne .Lraw_next
    inc ecx
    jmp 1b
2:  mov al,[rbx+rcx+2]
    cmp al,32
    jbe .Lraw_emit
    cmp al,'>'
    je .Lraw_emit
    cmp al,'/'
    je .Lraw_emit
.Lraw_next:
    inc rbx
    jmp .Lraw_search
.Lraw_emit:
    cmp rbx,r13
    je .Lhtml_loop
    test dword ptr [r15+FLAGS],H_RCDATA
    jnz .Ladd_text
    mov rdi,r13
    call .Lliteral
    mov edi,4
    mov rsi,r12
    call .Lmake
    jmp .Lhtml_loop

.Lhtml_close:
    inc rbx
    call .Lws
    movzx eax,byte ptr [rbx]
    or eax,32
    sub eax,'a'
    cmp eax,25
    ja .Lskip_tag
    call .Lhtml_name
    mov r13,r12
    mov r14d,[r15+DEPTH]
1:  test r14d,r14d
    jz 3f
    charge
    dec r14d
    mov rdi,[r13+NAME]
    mov rsi,[r15+TMPNAME]
    call .Lsame
    je 2f
    mov r13,[r13+PARENT]
    jmp 1b
2:  mov r12,[r13+PARENT]
    mov [r15+DEPTH],r14d
3:  call .Ldrop_pair
.Lskip_tag:
    cmp byte ptr [rbx],0
    je .Lsuccess
    inc rbx
    cmp byte ptr [rbx-1],'>'
    jne .Lskip_tag
    jmp .Lhtml_loop

.Lhtml_bang:
    inc rbx
    cmp word ptr [rbx],0x2d2d
    je .Lhtml_comment
    mov rax,[rbx]
    shl rax,8
    mov rcx,0x2020202020202000
    or rax,rcx
    mov rcx,0x65707974636f6400     /* doctype */
    cmp rax,rcx
    jne .Lbogus_comment
    cmp qword ptr [r15+ROOT],0
    jne .Lskip_tag
    cmp dword ptr [r15+XML_DECLARED],0
    jne .Lskip_tag
    mov dword ptr [r15+XML_DECLARED],1
    add rbx,7
    call .Lws
    movzx eax,byte ptr [rbx]
    cmp eax,32
    jbe .Lskip_tag
    cmp al,'>'
    je .Lskip_tag
    cmp al,'/'
    je .Lskip_tag
    call .Lhtml_name
    mov r13,[r12+DTD]
    test r13,r13
    jnz 1f
    mov edi,14
    mov rsi,r12
    call .Lmake
    mov [r12+DTD],rax
    jmp .Lskip_tag
1:  mov rdi,[r13+NAME]              /* replace synthetic default */
    call free@PLT
    mov rax,[r15+TMPNAME]
    mov [r13+NAME],rax
    mov qword ptr [r15+TMPNAME],0
    jmp .Lskip_tag
.Lbogus_comment:
    mov rdi,rbx
1:  cmp byte ptr [rbx],0
    je .Lcomment_eof
    cmp byte ptr [rbx],'>'
    je 2f
    inc rbx
    jmp 1b
2:  call .Lliteral
    inc rbx
    jmp .Lput_comment
.Lhtml_comment:
    add rbx,2
    cmp byte ptr [rbx],'>'
    je .Lbogus_comment
    cmp word ptr [rbx],0x3e2d
    je .Lbogus_comment
    mov rdi,rbx
1:  cmp byte ptr [rbx],0
    je .Lcomment_eof
    cmp word ptr [rbx],0x2d2d
    jne 2f
    cmp byte ptr [rbx+2],'>'
    je 3f
    cmp word ptr [rbx+2],0x3e21
    je 4f
2:  inc rbx
    jmp 1b
3:  call .Lliteral
    add rbx,3
    jmp .Lput_comment
4:  call .Lliteral
    add rbx,4
    jmp .Lput_comment
.Lcomment_eof:
    call .Lliteral
    jmp .Lput_comment

/* Scan and ASCII-fold tag and attribute names in our private copy. */
.Lhtml_name:
    mov rdi,rbx
1:  movzx eax,byte ptr [rbx]
    test al,al
    jz 4f
    cmp al,32
    je 4f
    cmp al,10
    je 4f
    cmp al,9
    je 4f
    cmp al,12
    je 4f
    cmp al,'>'
    je 4f
    cmp al,'/'
    je 4f
    cmp al,'='
    jne 2f
    cmp rdi,rbx
    jne 4f
2:  sub eax,'A'
    cmp eax,25
    ja 3f
    or byte ptr [rbx],32
3:  inc rbx
    jmp 1b
4:  cmp rdi,rbx
    je .Lreject
    jmp .Lslice_name

.Lclassify:
    lea rsi,[rip+.Lhtags]
1:  movzx edx,byte ptr [rsi+4]
    test edx,edx
    jz 4f
    xor ecx,ecx
2:  mov al,[rdi+rcx]
    cmp al,[rsi+rcx+5]
    jne 3f
    inc ecx
    test al,al
    jnz 2b
    jmp 4f
3:  lea rsi,[rsi+rdx+5]
    jmp 1b
4:  mov eax,[rsi]
    ret

/* Create missing html/head/body parents. Body is inserted only on first
 * body content, so a leading title, style, script, meta etc stays in head. */
.Lcontainers:
    sub rsp,8
    cmp qword ptr [r15+ROOT],0
    jne 1f
    lea rdi,[rip+.Lhtml]
    call .Lauto
    mov [r15+ROOT],r12
    mov dword ptr [r15+TAGS],H_HTML
1:  cmp r12,[r15+DOCUMENT]
    jne 2f
    mov r12,[r15+ROOT]
    mov dword ptr [r15+DEPTH],1
2:  test dword ptr [r15+FLAGS],H_HEAD
    jnz 6f
    cmp r12,[r15+HEAD]
    jne 3f
    test dword ptr [r15+FLAGS],H_TOP
    jnz 6f
    mov r12,[r15+ROOT]
    mov dword ptr [r15+DEPTH],1
3:  cmp r12,[r15+ROOT]
    jne 6f
    test dword ptr [r15+FLAGS],H_BODY
    jnz 6f
    cmp qword ptr [r15+BODY],0
    jne 6f
    test dword ptr [r15+FLAGS],H_TOP
    jz 4f
    cmp qword ptr [r15+HEAD],0
    jne 4f
    lea rdi,[rip+.Lhead]
    call .Lauto
    mov [r15+HEAD],r12
    mov dword ptr [r15+TAGS+8],H_HEAD
    jmp 6f
4:  lea rdi,[rip+.Lbody]
    call .Lauto
    mov [r15+BODY],r12
    mov dword ptr [r15+TAGS+8],H_BODY
6:  add rsp,8
    ret
.Lauto:
    push rdi
    mov edi,1
    mov rsi,r12
    call .Lmake
    mov r12,rax
    inc dword ptr [r15+DEPTH]
    mov rcx,[rax+NAME]
    mov [r15+TMPNAME],rcx
    mov qword ptr [rax+NAME],0
    mov rdi,[rsp]
    call strdup@PLT
    test rax,rax
    jz .Lreject
    mov [r12+NAME],rax
    pop rdi
    ret

/* Close through nearest matching ancestor within the indicated scope. */
.Lauto_close:
    mov ecx,[r15+DEPTH]
    mov rdi,r12
1:  test ecx,ecx
    jz 3f
    charge
    dec ecx
    mov edx,[r15+TAGS+rcx*8]
    test edx,esi
    jnz 3f
    mov rdi,[rdi+PARENT]
    test edx,eax
    jz 1b
    mov [r15+DEPTH],ecx
    mov r12,rdi
3:  ret
