/* Private TurboJPEG reader ABI. 8-bit, Huffman-coded DCT frames.
 * r15 = per-call decoder, r14 = input cursor. All subroutines here are
 * private and share those registers and a single failure/cleanup path. */
.intel_syntax noprefix

/* Decoder layout; scalar fields are dwords unless noted. */
.equ J_END,         0  /* exclusive, qword */
.equ J_HEAD,       16
.equ J_MARKS,      20
.equ J_SCANS,      24
.equ J_NC,         28
.equ J_W,          32
.equ J_H,          36
.equ J_HMAX,       40
.equ J_VMAX,       44
.equ J_COLS,       48
.equ J_ROWS,       52
.equ J_SAMP,       56
.equ J_COLOR,      60
.equ J_PROG,       64
.equ J_JFIF,       68
.equ J_ADOBE,      72  /* APP14 transform + 1, 0 absent */
.equ J_RESTART,    76
.equ J_NS,         80
.equ J_SS,         84
.equ J_SE,         88
.equ J_AH,         92
.equ J_AL,         96
.equ J_STEP,      100
.equ J_EOB,       104
.equ J_NBLOCK,    108
.equ J_XMCU,      112
.equ J_YMCU,      116
.equ J_X,         120
.equ J_Y,         124
.equ J_B,         128
.equ J_NXT,       132
.equ J_RSTCOUNT,  136
.equ J_DST,       144  /* qword */
.equ J_DW,        152
.equ J_DH,        156
.equ J_PITCH,     160
.equ J_FLAGS,     164
.equ J_DCT,       168
.equ J_BUDGET,    172
.equ J_COMP,      192  /* 4 components, stride 320 */
.equ J_DESC,     1472  /* scan MCU block descriptors, 10 * 32 */
.equ J_QUANT,    1792  /* 4 * 64 words in natural order */
.equ J_HUFF,     2304  /* DC tables 0..3, AC 4..7, stride 2048 */
.equ J_BAND,      176 /* spectral bit mask for current scan */
.equ BLOCK_BYTES, 136 /* 64 signed words, then 64-bit nonzero AC mask */
.equ T_FAST,      512 /* 512 words: low byte length, high byte symbol */
.equ J_SCRATCH,  J_HUFF + 8*2048  /* 4 upsampled rows */
.equ J_SIZE,    J_SCRATCH + 8192*4

.equ C_ID,        0
.equ C_H,         4
.equ C_V,         8
.equ C_TQ,       12
.equ C_STRIDE,   16  /* padded coefficient row length (bytes) */
.equ C_BW,       20  /* actual blocks across */
.equ C_BH,       24
.equ C_PRED,     28
.equ C_COEF,     32  /* qword, padded to complete MCUs */
.equ C_DC,       40  /* qword */
.equ C_AC,       48  /* qword */
.equ C_PIX,      56  /* qword */
.equ C_LINE,     64  /* current expanded row, qword */
.equ C_PS,       72  /* plane stride */
.equ C_PW,       76
.equ C_PH,       80
.equ C_HX,       84  /* log2 horizontal expansion */
.equ C_VX,       88
.equ C_N,        92  /* scaled IDCT block side */
.equ C_BITS,     96  /* per-spectral-index successive approx low bit + 1 */
.equ C_Q,       160  /* snapshot of the first scan's quantizer */
.equ COMP_SIZE, 320

.equ D_COMP, 0  /* qword */
.equ D_BASE, 8  /* qword */
.equ D_DX,  16
.equ D_DY,  20

.equ T_LIMIT,   0   /* 16 exclusive canonical limits */
.equ T_BASE,   64   /* 16 offsets: code + offset -> symbol index */
.equ T_SYM,   128
.equ T_VALID, 384

.section .rodata
.Lzig:
    .byte 0,1,8,16,9,2,3,10,17,24,32,25,18,11,4,5
    .byte 12,19,26,33,40,48,41,34,27,20,13,6,7,14,21,28
    .byte 35,42,49,56,57,50,43,36,29,22,15,23,30,37,44,51
    .byte 58,59,52,45,38,31,39,46,53,60,61,54,47,55,62,63
.Lsampling: /* log2(h ratio) * 3 + log2(v ratio) */
    .byte 0,4,6,1,2,8,5,7,-1

.text
.globl tjInitDecompress
.type tjInitDecompress,@function
tjInitDecompress:
    /* No mutable handle state. Even two independent reads with the same
     * live handle cannot share tables, cursor, allocations or predictors. */
    mov edi, 1
    jmp malloc@PLT
.size tjInitDecompress,.-tjInitDecompress

.globl tjDestroy
.type tjDestroy,@function
tjDestroy:
    test rdi,rdi
    jz .Linvalid
    sub rsp,8
    call free@PLT
    add rsp,8
    xor eax,eax
    ret
.size tjDestroy,.-tjDestroy
.Linvalid:
    mov eax,-1
    ret

.globl tjDecompressHeader3
.type tjDecompressHeader3,@function
tjDecompressHeader3:
    test r8,r8
    jz .Linvalid
    test r9,r9
    jz .Linvalid
    cmp qword ptr [rsp+8],0
    je .Linvalid
    mov eax,1
    jmp .Lread
.size tjDecompressHeader3,.-tjDecompressHeader3

.globl tjDecompress2
.type tjDecompress2,@function
tjDecompress2:
    cmp dword ptr [rsp+16],7    /* TJPF_RGBA */
    jne .Linvalid
    xor eax,eax
    jmp .Lread
.size tjDecompress2,.-tjDecompress2

.type .Lread,@function
.Lread:
    test rdi,rdi
    jz .Linvalid
    test rsi,rsi
    jz .Linvalid
    test rcx,rcx
    jz .Linvalid
    cmp rdx,4
    jb .Linvalid
    cmp rdx,33554432
    ja .Linvalid
    add rdx,rsi
    jc .Linvalid
    cmp word ptr [rsi],0xd8ff
    jne .Linvalid
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp,40
    /* args 7-9 are now at +96, +104, +112 */
    mov [rsp],rcx
    mov [rsp+8],r8
    mov [rsp+16],r9
    mov [rsp+24],rdx
    mov [rsp+32],eax
    lea r14,[rsi+2]
    mov edi,1
    mov esi,J_SIZE
    call calloc@PLT
    mov r15,rax
    mov ebp,-1
    test rax,rax
    jz .Lreturn
    mov rax,[rsp+24]
    mov [r15+J_END],rax
    mov eax,[rsp+32]
    mov [r15+J_HEAD],eax
    mov dword ptr [r15+J_BUDGET],268435456
    test eax,eax
    jnz .Lmarker
    mov rax,[rsp]
    mov [r15+J_DST],rax
    mov eax,[rsp+8]
    mov [r15+J_DW],eax
    mov eax,[rsp+16]
    mov [r15+J_PITCH],eax
    mov eax,[rsp+96]
    mov [r15+J_DH],eax
    mov eax,[rsp+112]
    mov [r15+J_FLAGS],eax
.Lmarker:
    inc dword ptr [r15+J_MARKS]
    cmp dword ptr [r15+J_MARKS],4096
    ja .Lbad
    mov r13,[r15+J_END]
    cmp r14,r13
    jae .Lbad
    cmp byte ptr [r14],255
    jne .Lbad
.Lfill:
    inc r14
    cmp r14,r13
    jae .Lbad
    movzx eax,byte ptr [r14]
    cmp al,255
    je .Lfill
    inc r14
    cmp al,0xd9
    je .Leoi
    sub r13,r14
    cmp r13,2
    jb .Lbad
    movzx ecx,word ptr [r14]
    rol cx,8
    cmp ecx,2
    jb .Lbad
    cmp rcx,r13
    ja .Lbad
    lea r13,[r14+rcx]   /* pair [r14, r13) is payload from here */
    add r14,2
    sub ecx,2
    cmp al,0xda
    je .Lsos
    cmp al,0xc4
    je .Ldht
    cmp al,0xdb
    je .Ldqt
    cmp al,0xdd
    je .Ldri
    cmp al,0xc0
    jb .Lbad
    cmp al,0xc2
    jbe .Lsof
    cmp al,0xfe
    je .Lskip
    cmp al,0xe0
    jb .Lbad
    cmp al,0xef
    ja .Lbad
    cmp dword ptr [r15+J_SCANS],0
    jne .Lskip
    cmp al,0xe0
    je .Ljfif
    cmp al,0xee
    jne .Lskip
    cmp ecx,12
    jb .Lskip
    cmp dword ptr [r14],0x626f6441  /* Adob */
    jne .Lskip
    cmp byte ptr [r14+4],'e'
    jne .Lskip
    movzx eax,byte ptr [r14+11]
    inc eax
    mov [r15+J_ADOBE],eax
    jmp .Lskip
.Ljfif:
    cmp ecx,14
    jb .Lskip
    cmp dword ptr [r14],0x4649464a
    jne .Lskip
    cmp byte ptr [r14+4],0
    jne .Lskip
    mov dword ptr [r15+J_JFIF],1
.Lskip:
    mov r14,r13
    jmp .Lmarker
.Ldri:
    cmp ecx,2
    jne .Lbad
    movzx eax,word ptr [r14]
    rol ax,8
    mov [r15+J_RESTART],eax
    jmp .Lskip

/* Quantizers are transmitted in zigzag order. */
.Ldqt:
    mov rax,r13
    sub rax,r14
    cmp rax,65
    jb .Lbad
    movzx ebx,byte ptr [r14]
    test ebx,0xec
    jnz .Lbad
    cmp ebx,16
    jb 1f
    cmp rax,129
    jb .Lbad
1:  mov edx,ebx
    and edx,3
    shl edx,7
    lea rdi,[r15+J_QUANT+rdx]
    inc r14
    lea rsi,[rip+.Lzig]
    xor ecx,ecx
.Lquant:
    movzx eax,byte ptr [r14]
    cmp ebx,16
    jb 1f
    movzx eax,word ptr [r14]
    rol ax,8
    inc r14
    /* Dequantized coefficients are clipped to +/-4096 below. Bounding a
     * 16-bit multiplier here has the same effect for every nonzero input
     * and keeps it in range for signed pmulhw. */
    mov edx,4096
    cmp eax,edx
    cmova eax,edx
1:  inc r14
    test eax,eax
    jz .Lbad
    movzx edx,byte ptr [rsi+rcx]
    mov [rdi+rdx*2],ax
    inc ecx
    cmp ecx,64
    jb .Lquant
    cmp r14,r13
    jb .Ldqt
    jmp .Lmarker

/* Canonical codes. At each depth one prefix (all ones) stays unassigned. */
.Ldht:
    mov rax,r13
    sub rax,r14
    cmp rax,17
    jb .Lbad
    movzx eax,byte ptr [r14]
    inc r14
    test eax,0xec
    jnz .Lbad
    cmp eax,16
    jb 1f
    sub eax,12
1:  shl eax,11
    lea rdi,[r15+J_HUFF+rax]
    xor ecx,ecx
    xor edx,edx       /* end code */
    xor esi,esi       /* next symbol index */
    mov ebx,1
.Lcode:
    add ebx,ebx
    add edx,edx
    mov eax,esi
    sub eax,edx
    mov [rdi+T_BASE+rcx*4],eax
    movzx eax,byte ptr [r14+rcx]
    add esi,eax
    add edx,eax
    cmp edx,ebx
    jae .Lbad
    mov [rdi+T_LIMIT+rcx*4],edx
    inc ecx
    cmp ecx,16
    jb .Lcode
    test esi,esi
    jz .Lbad
    cmp esi,256
    ja .Lbad
    add r14,16
    lea rax,[r14+rsi]
    cmp rax,r13
    ja .Lbad
    mov dword ptr [rdi+T_VALID],1
    mov r11,rdi
    add rdi,T_SYM
    mov ecx,esi
    mov rsi,r14
    mov r14,rax
    rep movsb
    /* Canonical prefixes form consecutive runs. Populate all completions
     * of each short code and clear the unused suffix on redefinition. */
    mov rdx,r11
    lea rdi,[rdx+T_FAST]
    xor ebx,ebx
    mov eax,1
    mov r8d,256
.Lprefix_depth:
    mov r9d,[rdx+T_LIMIT+rax*4-4]
    add r9d,[rdx+T_BASE+rax*4-4]
.Lprefix_emit:
    cmp ebx,r9d
    je .Lprefix_next
    mov ah,[rdx+T_SYM+rbx]
    mov ecx,r8d
    rep stosw
    inc ebx
    jmp .Lprefix_emit
.Lprefix_next:
    movzx eax,al
    inc eax
    shr r8d,1
    jnz .Lprefix_depth
    lea rcx,[rdx+T_FAST+1024]
    sub rcx,rdi
    xor eax,eax
    rep stosb
    cmp r14,r13
    jb .Ldht
    jmp .Lmarker

/* SOF0/SOF1/SOF2. Establish both true and padded block grids before SOS. */
.Lsof:
    cmp dword ptr [r15+J_NC],0
    jne .Lbad
    cmp al,0xc2
    sete byte ptr [r15+J_PROG]
    cmp ecx,9
    jb .Lbad
    cmp byte ptr [r14],8
    jne .Lbad
    movzx edx,byte ptr [r14+5]
    cmp edx,1
    je 1f
    cmp edx,3
    jb .Lbad
    cmp edx,4
    ja .Lbad
1:  mov [r15+J_NC],edx
    lea eax,[rdx+rdx*2+6]
    cmp eax,ecx
    jne .Lbad
    movzx eax,word ptr [r14+1]
    rol ax,8
    lea ecx,[rax-1]
    cmp ecx,8191
    ja .Lbad
    mov [r15+J_H],eax
    movzx eax,word ptr [r14+3]
    rol ax,8
    lea ecx,[rax-1]
    cmp ecx,8191
    ja .Lbad
    mov [r15+J_W],eax
    imul eax,[r15+J_H]
    cmp eax,16777216
    ja .Lbad
    add r14,6
    lea rbx,[r15+J_COMP]
.Lframe_comp:
    movzx eax,byte ptr [r14]
    lea rcx,[r15+J_COMP]
1:  cmp rcx,rbx
    je 2f
    cmp eax,[rcx+C_ID]
    je .Lbad
    add rcx,COMP_SIZE
    jmp 1b
2:  mov [rbx+C_ID],eax
    movzx eax,byte ptr [r14+2]
    cmp eax,3
    ja .Lbad
    mov [rbx+C_TQ],eax
    movzx eax,byte ptr [r14+1]
    mov ecx,eax
    and ecx,15
    shr eax,4
    lea edx,[rax-1]
    cmp edx,3
    ja .Lbad
    lea edx,[rcx-1]
    cmp edx,3
    ja .Lbad
    cmp dword ptr [r15+J_NC],1
    jne 3f
    mov eax,1
    mov ecx,1
3:  mov [rbx+C_H],eax
    mov [rbx+C_V],ecx
    cmp eax,[r15+J_HMAX]
    cmovb eax,[r15+J_HMAX]
    cmp ecx,[r15+J_VMAX]
    cmovb ecx,[r15+J_VMAX]
    mov [r15+J_HMAX],eax
    mov [r15+J_VMAX],ecx
    add rbx,COMP_SIZE
    add r14,3
    cmp r14,r13
    jb .Lframe_comp
    mov ecx,[r15+J_HMAX]
    shl ecx,3
    mov eax,[r15+J_W]
    lea eax,[rax+rcx-1]
    xor edx,edx
    div ecx
    mov [r15+J_COLS],eax
    mov ecx,[r15+J_VMAX]
    shl ecx,3
    mov eax,[r15+J_H]
    lea eax,[rax+rcx-1]
    xor edx,edx
    div ecx
    mov [r15+J_ROWS],eax
    xor ebp,ebp
    lea rbx,[r15+J_COMP]
.Lgrids:
    /* Support integral 1:1, 2:1 and 4:1 expansion on either axis. */
    .macro GRID maxv,factor,dim,exp,blocks
        mov eax,[r15+\maxv]
        xor edx,edx
        div dword ptr [rbx+\factor]
        test edx,edx
        jnz .Lbad
        cmp eax,3
        je .Lbad
        bsf ecx,eax
        mov [rbx+\exp],ecx
        shl eax,3
        add eax,[r15+\dim]
        dec eax
        add ecx,3
        shr eax,cl
        mov [rbx+\blocks],eax
    .endm
    GRID J_HMAX,C_H,J_W,C_HX,C_BW
    GRID J_VMAX,C_V,J_H,C_VX,C_BH
    mov esi,[r15+J_COLS]
    imul esi,[rbx+C_H]
    imul esi,esi,BLOCK_BYTES
    mov [rbx+C_STRIDE],esi
    cmp dword ptr [r15+J_HEAD],0
    jne 1f
    mov edi,[r15+J_ROWS]
    imul edi,[rbx+C_V]
    call calloc@PLT
    test rax,rax
    jz .Lbad
    mov [rbx+C_COEF],rax
1:  inc ebp
    add rbx,COMP_SIZE
    cmp ebp,[r15+J_NC]
    jb .Lgrids
    jmp .Lmarker

#include "scan.inc"
#include "render.inc"

.Lheader_done:
    mov rcx,[rsp]
    mov eax,[r15+J_W]
    mov [rcx],eax
    mov rcx,[rsp+8]
    mov eax,[r15+J_H]
    mov [rcx],eax
    mov rcx,[rsp+16]
    mov eax,[r15+J_SAMP]
    mov [rcx],eax
    mov rcx,[rsp+96]
    mov eax,[r15+J_COLOR]
    mov [rcx],eax
.Lgood:
    xor ebp,ebp
    jmp .Ldone
.Lbad:
    mov ebp,-1
.Ldone:
    lea rbx,[r15+J_COMP]
    mov r12d,4
.Lfree_comp:
    mov rdi,[rbx+C_COEF]
    call free@PLT
    mov rdi,[rbx+C_PIX]
    call free@PLT
    add rbx,COMP_SIZE
    dec r12d
    jnz .Lfree_comp
    mov rdi,r15
    call free@PLT
.Lreturn:
    mov eax,ebp
    add rsp,40
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.size .Lread,.-.Lread
.section .note.GNU-stack,"",@progbits
