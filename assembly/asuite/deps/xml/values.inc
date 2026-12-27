#include "entities.inc"
.section .rodata
.p2align 2
/* Legacy HTML numeric references (Windows-1252 compatibility). */
.Lc1:
    .long 0x20ac,0x81,0x201a,0x192,0x201e,0x2026,0x2020,0x2021
    .long 0x2c6,0x2030,0x160,0x2039,0x152,0x8d,0x17d,0x8f
    .long 0x90,0x2018,0x2019,0x201c,0x201d,0x2022,0x2013,0x2014
    .long 0x2dc,0x2122,0x161,0x203a,0x153,0x9d,0x17e,0x178
.text

/* Decode [rdi,rbx), esi=1 for attribute value. XML never expands; the
 * HTML table includes a few 2-scalar references longer than their source
 * (generator checks 2x bound). Tokens terminate on non-name delimiters. */
.Ldecode:
    push r13
    push r14
    push rbp
    mov r13,rdi
    mov ebp,esi
    mov rdi,rbx
    sub rdi,r13
    cmp dword ptr [r15+MODE],0
    jne 1f
    inc rdi
    call .Lpool
    jmp 2f
1:  lea rdi,[rdi+rdi+1]
    call malloc@PLT
2:
    test rax,rax
    jz .Lreject
    mov [r15+VALUE],rax
    mov r14,rax
    /* Only XML attributes collapse literal controls to spaces. Entities
     * are handled separately, preserving e.g. referenced line breaks. */
    pxor xmm3,xmm3
    test ebp,ebp
    jz .Ldec_loop
    cmp dword ptr [r15+MODE],0
    jne .Ldec_loop
    movdqa xmm3,[rip+.Lspaces]
.Ldec_loop:
    lea rax,[r13+16]
    cmp rax,rbx
    ja .Ldec_tail
    /* XML never expands, HTML emits at most 2x consumed bytes. With 16
     * source bytes remaining, all 16 stores are in bounds in both modes.
     * Data at/after the first '&' is speculative and always overwritten
     * or beyond the final NUL. No calls below that clobber xmm3. */
    movdqu xmm0,[r13]
    movdqa xmm1,xmm0
    pcmpeqb xmm1,[rip+.Lamps]
    pmaxub xmm0,xmm3
    movdqu [r14],xmm0
    pmovmskb eax,xmm1
    test eax,eax
    jnz .Ldec_ref
    add r13,16
    add r14,16
    jmp .Ldec_loop
.Ldec_ref:
    bsf eax,eax
    add r13,rax
    add r14,rax
    jmp .Lamp
.Ldec_tail:
    cmp r13,rbx
    jae .Ldec_end
    mov al,[r13]
    cmp al,'&'
    je .Lamp
    test ebp,ebp
    jz .Lcopy_byte
    cmp al,32
    jae .Lcopy_byte
    cmp dword ptr [r15+MODE],0
    jne .Lcopy_byte
    mov al,32
.Lcopy_byte:
    mov [r14],al
    inc r13
    inc r14
    jmp .Ldec_loop
.Ldec_end:
    mov byte ptr [r14],0
    mov rax,[r15+VALUE]
    pop rbp
    pop r14
    pop r13
    ret

.Lamp:
    cmp byte ptr [r13+1],'#'
    je .Lnumeric
    cmp dword ptr [r15+MODE],0
    jne .Lhtml_entity
    mov eax,[r13+1]
    cmp eax,0x3b706d61             /* amp; */
    je .Lxml_amp
    cmp eax,0x736f7061             /* apos */
    je .Lxml_apos
    cmp eax,0x746f7571             /* quot */
    je .Lxml_quot
    and eax,0xffffff
    cmp eax,0x3b746c               /* lt; */
    je .Lxml_lt
    cmp eax,0x3b7467               /* gt; */
    jne .Lreject
    mov al,'>'
    add r13,3
    jmp .Lcopy_byte
.Lxml_lt:
    mov al,'<'
    add r13,3
    jmp .Lcopy_byte
.Lxml_amp:
    mov al,'&'
    add r13,4
    jmp .Lcopy_byte
.Lxml_apos:
    mov al,39
    jmp 1f
.Lxml_quot:
    mov al,34
1:  cmp byte ptr [r13+5],';'
    jne .Lreject
    add r13,5
    jmp .Lcopy_byte

/* Match an exact name, falling back to the longest legacy prefix. */
.Lhtml_entity:
    xor r8d,r8d
1:  movzx eax,byte ptr [r13+r8+1]
    lea ecx,[rax-'0']
    cmp ecx,9
    jbe 2f
    or eax,32
    sub eax,'a'
    cmp eax,25
    ja 3f
2:  inc r8d
    cmp r8d,31
    jb 1b
3:  cmp r8d,2
    jb .Lliteral_amp
    cmp byte ptr [r13+r8+1],';'
    je .Llookup
    cmp r8d,6
    jbe .Llookup
    mov r8d,6
.Llookup:
    xor r9d,r9d
    mov r10d,NENTITIES
.Llookup_loop:
    cmp r9d,r10d
    jae .Lshorter
    lea edx,[r9+r10]
    shr edx,1
    mov eax,edx
    shl eax,4
    lea r11,[rip+.Lentities]
    add r11,rax
    mov eax,[r11]
    lea rsi,[rip+.Lenames]
    add rsi,rax
    movzx edi,byte ptr [r11+4]
    xor ecx,ecx
1:  cmp ecx,edi
    jae 2f
    cmp ecx,r8d
    jae 2f
    mov al,[r13+rcx+1]
    cmp al,[rsi+rcx]
    jb 3f
    ja 4f
    inc ecx
    jmp 1b
2:  cmp r8d,edi
    je .Lfound
    ja 4f
3:  mov r10d,edx
    jmp .Llookup_loop
4:  lea r9d,[rdx+1]
    jmp .Llookup_loop
.Lshorter:
    dec r8d
    cmp r8d,2
    jb .Lliteral_amp
    cmp r8d,6
    jbe .Llookup
    mov r8d,6
    jmp .Llookup
.Lfound:
    movzx eax,byte ptr [r13+r8+1]
    cmp al,';'
    je 1f
    cmp byte ptr [r11+5],0
    je .Lshorter
    test ebp,ebp
    jz 2f
    cmp al,'='
    je .Lliteral_amp
    lea ecx,[rax-'0']
    cmp ecx,9
    jbe .Lliteral_amp
    or eax,32
    sub eax,'a'
    cmp eax,25
    jbe .Lliteral_amp
    jmp 2f
1:  inc r8d
2:  lea r13,[r13+r8+1]
    lea rsi,[r11+8]
    movzx ecx,byte ptr [r11+6]
    mov rdi,r14
    rep movsb
    mov r14,rdi
    jmp .Ldec_loop
.Lliteral_amp:
    mov al,'&'
    jmp .Lcopy_byte

.Lnumeric:
    lea rsi,[r13+2]
    mov edi,10
    cmp byte ptr [rsi],'x'
    je 1f
    cmp dword ptr [r15+MODE],0
    je 2f
    cmp byte ptr [rsi],'X'
    jne 2f
1:  inc rsi
    mov edi,16
2:  mov rdx,rsi
    xor eax,eax
3:  movzx ecx,byte ptr [rsi]
    sub ecx,'0'
    cmp ecx,9
    jbe 4f
    cmp edi,10
    je 5f
    add ecx,'0'
    or ecx,32
    sub ecx,'a'
    cmp ecx,5
    ja 5f
    add ecx,10
4:  inc rsi
    cmp eax,0x10ffff
    ja 3b
    imul eax,edi
    add eax,ecx
    jmp 3b
5:  cmp rsi,rdx
    jne 6f
    cmp dword ptr [r15+MODE],0
    je .Lreject
    jmp .Lliteral_amp
6:  mov r13,rsi
    cmp byte ptr [rsi],';'
    je 7f
    cmp dword ptr [r15+MODE],0
    je .Lreject
    jmp 8f
7:  inc r13
8:  cmp eax,0x10ffff
    ja .Lbad_scalar
    test eax,eax
    jz .Lbad_scalar
    lea ecx,[rax-0xd800]
    cmp ecx,0x7ff
    jbe .Lbad_scalar
    cmp dword ptr [r15+MODE],0
    jne .Lhtml_scalar
    lea ecx,[rax-0xfffe]
    cmp ecx,1
    jbe .Lreject
    cmp eax,32
    jae .Lencode
    cmp eax,9
    je .Lencode
    cmp eax,10
    je .Lencode
    cmp eax,13
    jne .Lreject
    jmp .Lencode
.Lbad_scalar:
    cmp dword ptr [r15+MODE],0
    je .Lreject
    mov eax,0xfffd
    jmp .Lencode
.Lhtml_scalar:
    lea ecx,[rax-128]
    cmp ecx,31
    ja .Lencode
    lea rdx,[rip+.Lc1]
    mov eax,[rdx+rcx*4]
.Lencode:
    cmp eax,128
    jb 4f
    mov edx,eax
    and edx,63
    or edx,128
    shr eax,6
    cmp eax,32
    jb 3f
    mov ecx,eax
    and ecx,63
    or ecx,128
    shr eax,6
    cmp eax,16
    jb 2f
    mov esi,eax
    shr eax,6
    or eax,240
    mov [r14],al
    inc r14
    mov eax,esi
    and eax,63
    or eax,128
    jmp 1f
2:  or eax,224
1:  mov [r14],al
    inc r14
    mov eax,ecx
    jmp 5f
3:  or eax,192
5:  mov [r14],al
    inc r14
    mov eax,edx
4:  mov [r14],al
    inc r14
    jmp .Ldec_loop
