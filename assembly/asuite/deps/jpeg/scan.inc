/* Start of scan. Validate parameters and progression before consuming any
 * entropy-coded bytes. The same descriptor walk covers single-component
 * scans (one actual block per MCU) and interleaved scans (padded MCUs). */
.Lsos:
    inc dword ptr [r15+J_SCANS]
    cmp dword ptr [r15+J_SCANS],100
    ja .Lbad
    cmp ecx,6
    jb .Lbad
    movzx ebp,byte ptr [r14]
    test ebp,ebp
    jz .Lbad
    cmp ebp,[r15+J_NC]
    ja .Lbad
    lea edx,[rbp+rbp+4]
    cmp ecx,edx
    jne .Lbad
    mov [r15+J_NS],ebp
    movzx eax,byte ptr [r13-3]
    movzx edx,byte ptr [r13-2]
    cmp edx,63
    ja .Lbad
    cmp eax,edx
    ja .Lbad
    mov [r15+J_SS],eax
    mov [r15+J_SE],edx
    movzx ecx,byte ptr [r13-1]
    mov esi,ecx
    and ecx,15
    shr esi,4
    cmp ecx,13
    ja .Lbad
    cmp esi,13
    ja .Lbad
    mov [r15+J_AH],esi
    mov [r15+J_AL],ecx
    mov edi,1
    shl edi,cl
    mov [r15+J_STEP],edi
    cmp dword ptr [r15+J_PROG],0
    jne .Lprog_params
    or eax,ecx
    or eax,esi
    jnz .Lbad
    cmp edx,63
    jne .Lbad
    jmp .Lscan_params
.Lprog_params:
    test esi,esi
    jz 1f
    inc ecx
    cmp esi,ecx
    jne .Lbad
1:  test eax,eax
    jnz 2f
    test edx,edx
    jnz .Lbad
    jmp .Lscan_params
2:  cmp ebp,1
    jne .Lbad
.Lscan_params:
    mov eax,[r15+J_COLS]
    mov [r15+J_XMCU],eax
    mov eax,[r15+J_ROWS]
    mov [r15+J_YMCU],eax
    mov dword ptr [r15+J_NBLOCK],0
    inc r14
.Lscan_component:
    movzx eax,byte ptr [r14]
    lea rbx,[r15+J_COMP]
    mov ecx,[r15+J_NC]
1:  cmp eax,[rbx+C_ID]
    je .Lscan_found
    add rbx,COMP_SIZE
    dec ecx
    jnz 1b
    jmp .Lbad
.Lscan_found:
    movzx eax,byte ptr [r14+1]
    add r14,2
    test eax,0xcc
    jnz .Lbad
    mov ecx,eax
    shr ecx,4
    and eax,3
    shl ecx,11
    shl eax,11
    lea rcx,[r15+J_HUFF+rcx]
    lea rax,[r15+J_HUFF+4*2048+rax]
    mov [rbx+C_DC],rcx
    mov [rbx+C_AC],rax
    mov dword ptr [rbx+C_PRED],0
    cmp dword ptr [r15+J_HEAD],0
    jne .Lprogression
    cmp dword ptr [r15+J_SE],0
    je 1f
    cmp dword ptr [rax+T_VALID],0
    je .Lbad
1:  cmp dword ptr [r15+J_SS],0
    jne .Lprogression
    cmp dword ptr [r15+J_AH],0
    jne .Lprogression
    cmp dword ptr [rcx+T_VALID],0
    je .Lbad
    mov eax,[rbx+C_TQ]
    shl eax,7
    lea rsi,[r15+J_QUANT+rax]
    cmp word ptr [rsi],0
    je .Lbad
    lea rdi,[rbx+C_Q]
    mov ecx,16
    rep movsq
.Lprogression:
    mov eax,[r15+J_SS]
    test eax,eax
    jz 1f
    cmp byte ptr [rbx+C_BITS],0  /* DC must precede AC */
    je .Lbad
1:  mov edx,[r15+J_AH]
    test edx,edx
    jz 2f
    inc edx
2:  mov ecx,[r15+J_AL]
    inc ecx
3:  cmp [rbx+C_BITS+rax],dl
    jne .Lbad
    mov [rbx+C_BITS+rax],cl
    inc eax
    cmp eax,[r15+J_SE]
    jbe 3b
    cmp dword ptr [r15+J_HEAD],0
    jne 4f
    cmp dword ptr [r15+J_SE],0
    jne 5f
    cmp dword ptr [r15+J_AH],0
    jne 4f
5:  call .Lbuild_lut
4:
    mov r8d,[rbx+C_H]
    mov r9d,[rbx+C_V]
    cmp dword ptr [r15+J_NS],1
    jne .Lbuild_desc
    mov eax,[rbx+C_BW]
    mov [r15+J_XMCU],eax
    mov eax,[rbx+C_BH]
    mov [r15+J_YMCU],eax
    mov r8d,1
    mov r9d,1
.Lbuild_desc:
    mov rsi,[rbx+C_COEF]
    mov r10d,r8d
    imul r10d,r10d,BLOCK_BYTES
    mov r11d,r9d
    imul r11d,[rbx+C_STRIDE]
.Lbuild_row:
    xor ecx,ecx
.Lbuild_one:
    mov eax,[r15+J_NBLOCK]
    cmp eax,10
    jae .Lbad
    inc dword ptr [r15+J_NBLOCK]
    shl eax,5
    lea rdi,[r15+J_DESC+rax]
    mov [rdi+D_COMP],rbx
    mov eax,ecx
    imul eax,eax,BLOCK_BYTES
    add rax,rsi
    mov [rdi+D_BASE],rax
    mov [rdi+D_DX],r10d
    mov [rdi+D_DY],r11d
    inc ecx
    cmp ecx,r8d
    jb .Lbuild_one
    mov eax,[rbx+C_STRIDE]
    add rsi,rax
    dec r9d
    jnz .Lbuild_row
    dec ebp
    jnz .Lscan_component
    mov r14,r13
    cmp dword ptr [r15+J_SCANS],1
    jne .Lrun_scan

    /* APP0/APP14, then component names, then conventional defaults. */
    mov dword ptr [r15+J_COLOR],2
    mov dword ptr [r15+J_SAMP],3
    cmp dword ptr [r15+J_NC],1
    je .Lclassified
    lea rbx,[r15+J_COMP]
    mov eax,-1
    cmp qword ptr [rbx+C_HX],0
    jne 1f
    mov rcx,[rbx+COMP_SIZE+C_HX]
    cmp rcx,[rbx+2*COMP_SIZE+C_HX]
    jne 1f
    mov ecx,[rbx+COMP_SIZE+C_HX]
    lea ecx,[rcx+rcx*2]
    add ecx,[rbx+COMP_SIZE+C_VX]
    lea rdx,[rip+.Lsampling]
    movsx eax,byte ptr [rdx+rcx]
1:  mov [r15+J_SAMP],eax
    cmp dword ptr [r15+J_NC],4
    jne 2f
    mov eax,3
    cmp dword ptr [r15+J_ADOBE],3
    jne 4f
    inc eax
    jmp 4f
2:  mov eax,1
    cmp dword ptr [r15+J_JFIF],0
    jne 4f
    cmp dword ptr [r15+J_ADOBE],1
    je 3f
    ja 4f
    cmp dword ptr [rbx+C_ID],'R'
    jne 4f
    cmp dword ptr [rbx+COMP_SIZE+C_ID],'G'
    jne 4f
    cmp dword ptr [rbx+2*COMP_SIZE+C_ID],'B'
    jne 4f
3:  xor eax,eax
4:  mov [r15+J_COLOR],eax
.Lclassified:
    cmp dword ptr [r15+J_HEAD],0
    jne .Lheader_done
    /* Select the largest n/8 reduction within both requested dimensions.
     * Although the reader halves up to three times, two scales may round
     * to the same requested size on very small images. */
    mov ecx,8
.Lfit:
    mov eax,[r15+J_W]
    imul eax,ecx
    add eax,7
    shr eax,3
    mov edx,[r15+J_H]
    imul edx,ecx
    add edx,7
    shr edx,3
    cmp dword ptr [r15+J_DW],0
    je 1f
    cmp eax,[r15+J_DW]
    jg .Lreduce
1:  cmp dword ptr [r15+J_DH],0
    je 2f
    cmp edx,[r15+J_DH]
    jg .Lreduce
2:  mov [r15+J_DCT],ecx
    mov [r15+J_DW],eax
    mov [r15+J_DH],edx
    shl eax,2
    cmp dword ptr [r15+J_PITCH],0
    jne 3f
    mov [r15+J_PITCH],eax
3:  mov ecx,[r15+J_PITCH]
    cmp ecx,eax
    jl .Lbad
    dec edx
    imul rdx,rcx
    add rdx,rax
    add rdx,[r15+J_DST]
    jc .Lbad
    jmp .Lrun_scan
.Lreduce:
    dec ecx
    jnz .Lfit
    jmp .Lbad

/* Private scan temporaries in unused decoder padding. */
.equ J_ROW_END,184
.equ J_GAP,8
.equ J_BYTES,12
.Lrun_scan:
    mov eax,[r15+J_SE]
    sub eax,[r15+J_SS]
    inc eax
    imul eax,[r15+J_NBLOCK]
    imul eax,[r15+J_XMCU]
    imul eax,[r15+J_YMCU]
    sub [r15+J_BUDGET],eax
    jc .Lbad
    mov rax,-1
    mov ecx,[r15+J_SS]
    shl rax,cl
    mov ecx,63
    sub ecx,[r15+J_SE]
    mov rdx,-1
    shr rdx,cl
    and rax,rdx
    mov [r15+J_BAND],rax
    lea rbp,[rip+.Lzig]
    xor r8d,r8d                 /* bits remaining */
    xor r9d,r9d                 /* bits left-justified */
    mov eax,[r15+J_RESTART]
    mov [r15+J_RSTCOUNT],eax
    mov dword ptr [r15+J_EOB],0
    mov dword ptr [r15+J_NXT],0xd0
    mov dword ptr [r15+J_Y],0
/* AC scans have one component and one actual (not padded) block per MCU.
 * Without restart markers we can advance a single pointer across each row.
 * The descriptor walk remains in use for DC, sequential, and restarts. */
    mov qword ptr [r15+J_ROW_END],0
    test eax,eax
    jnz .Lmcu_row
    cmp dword ptr [r15+J_SE],0
    je .Ldc_only
    cmp dword ptr [r15+J_SS],0
    je .Lmcu_row
    mov r12,[r15+J_DESC+D_BASE]
    mov rbx,[r15+J_DESC+D_COMP]
    mov rdi,[rbx+C_LUT]
    mov eax,[r15+J_XMCU]
    imul eax,eax,BLOCK_BYTES
    mov edx,[rbx+C_STRIDE]
    sub edx,eax
    mov [r15+J_GAP],edx
    mov [r15+J_BYTES],eax
.Lstrip_row:
    mov eax,[r15+J_BYTES]
    add rax,r12
    mov [r15+J_ROW_END],rax
    jmp .Lstrip_block
.p2align 4
.Lac_end:
    cmp qword ptr [r15+J_ROW_END],0
    je .Lblock_end
    add r12,BLOCK_BYTES
    cmp r12,[r15+J_ROW_END]
    je .Lstrip_next
.Lstrip_block:
    mov rbx,[r15+J_DESC+D_COMP]
    mov r13d,[r15+J_SS]
    jmp .Lac_scan
.Lstrip_next:
    inc dword ptr [r15+J_Y]
    mov eax,[r15+J_Y]
    cmp eax,[r15+J_YMCU]
    jae .Lscan_end
    mov eax,[r15+J_GAP]
    add r12,rax
    jmp .Lstrip_row
.Lmcu_row:
    mov dword ptr [r15+J_X],0
.Lmcu:
    cmp dword ptr [r15+J_RESTART],0
    je .Lstart_mcu
    cmp dword ptr [r15+J_RSTCOUNT],0
    jne .Lcount_rst
    cmp r8d,8                  /* padding never includes a complete byte */
    jae .Lbad
    cmp dword ptr [r15+J_EOB],0
    jne .Lbad
    mov rax,[r15+J_END]
    cmp r14,rax
    jae .Lbad
    cmp byte ptr [r14],255
    jne .Lbad
1:  inc r14
    cmp r14,rax
    jae .Lbad
    cmp byte ptr [r14],255
    je 1b
    movzx eax,byte ptr [r14]
    inc r14
    cmp eax,[r15+J_NXT]
    jne .Lbad
    inc eax
    and eax,0xd7
    mov [r15+J_NXT],eax
    xor r8d,r8d
    xor r9d,r9d
    .irp I,0,1,2,3
        mov [r15+J_COMP+\I*COMP_SIZE+C_PRED],r8d
    .endr
    mov eax,[r15+J_RESTART]
    mov [r15+J_RSTCOUNT],eax
.Lcount_rst:
    dec dword ptr [r15+J_RSTCOUNT]
.Lstart_mcu:
    xor eax,eax
.Lsubblock:
    mov [r15+J_B],eax
    shl eax,5
    lea rdi,[r15+J_DESC+rax]
    mov rbx,[rdi+D_COMP]
    mov r12d,[r15+J_X]
    imul r12d,[rdi+D_DX]
    mov edx,[r15+J_Y]
    imul edx,[rdi+D_DY]
    add r12d,edx
    add r12,[rdi+D_BASE]
    jmp .Lblock
.Lblock_end:
    mov eax,[r15+J_B]
    inc eax
    cmp eax,[r15+J_NBLOCK]
    jb .Lsubblock
    inc dword ptr [r15+J_X]
    mov eax,[r15+J_X]
    cmp eax,[r15+J_XMCU]
    jb .Lmcu
    inc dword ptr [r15+J_Y]
    mov eax,[r15+J_Y]
    cmp eax,[r15+J_YMCU]
    jb .Lmcu_row
.Lscan_end:
    cmp r8d,8                  /* padding never includes a complete byte */
    jae .Lbad
    cmp dword ptr [r15+J_EOB],0
    jne .Lbad
    jmp .Lmarker

/* r9 holds r8d left-justified bits, zero below. Enter with 0..15 bits.
 * Append six bytes at once on ordinary input. Near markers, stuffing or
 * EOF, stop at the first non-entropy byte (possibly with <16 bits).
 * Callers must verify the number of bits they actually consume. */
.Lrefill:
    mov rax,[r15+J_END]
    sub rax,r14
    cmp rax,8
    jb .Lslow_bytes
    mov rdx,[r14]
    movq xmm0,rdx
    pcmpeqb xmm1,xmm1
    pcmpeqb xmm0,xmm1
    pmovmskb eax,xmm0
    test al,63
    jnz .Lslow_bytes
    bswap rdx
    xor dx,dx
    mov ecx,r8d
    shr rdx,cl
    add r14,6
    add r8d,48
    or r9,rdx
    ret
.Lslow_bytes:
    cmp r14,[r15+J_END]
    jae .Lready
    movzx eax,byte ptr [r14]
    cmp eax,255
    jne 1f
    lea rdx,[r14+1]
    cmp rdx,[r15+J_END]
    jae .Lready
    cmp byte ptr [rdx],0
    jne .Lready
    inc r14
1:  inc r14
    mov ecx,56
    sub ecx,r8d
    shl rax,cl
    or r9,rax
    add r8d,8
    cmp r8d,16
    jb .Lslow_bytes
.Lready:
    ret

.macro nextbit
    test r8d,r8d
    jnz .Lhave\@
    call .Lrefill
    test r8d,r8d
    jz .Lblock_fail
.Lhave\@:
    dec r8d
    add r9,r9
.endm

/* [rdi] = validated table, result eax. Even at the last partial byte,
 * unused zero bits cannot affect the prefix of any valid symbol. */
.macro symbol
    cmp r8d,16
    jae .Lprefix\@
    call .Lrefill
.Lprefix\@:
    mov rax,r9
    shr rax,55
    movzx eax,word ptr [rdi+T_FAST+rax*2]
    movzx ecx,al
    test ecx,ecx
    jnz .Lshort\@
    call .Llong_code
    jc .Lblock_fail
    jmp .Ldecoded\@
.Lshort\@:
    shr eax,8
    shl r9,cl
    sub r8d,ecx
    jb .Lblock_fail
.Ldecoded\@:
.endm

/* Unassigned 9-bit prefix: fall back to canonical limits for lengths
 * 10..16. A match still needs the indicated number of real input bits. */
.Llong_code:
    mov ecx,10
1:  mov rax,r9
    neg ecx
    shr rax,cl
    neg ecx
    cmp eax,[rdi+T_LIMIT+rcx*4-4]
    jb 2f
    inc ecx
    cmp ecx,16
    jbe 1b
    stc
    ret
2:  add eax,[rdi+T_BASE+rcx*4-4]
    movzx eax,byte ptr [rdi+T_SYM+rax]
    shl r9,cl
    sub r8d,ecx
    ret

/* Receive-and-extend a nonzero category, ecx in [1,11]. */
.Lextend:
    cmp r8d,ecx
    jae 1f
    push rcx
    call .Lrefill
    pop rcx
1:  sub r8d,ecx
    jb .Lentropy_fail
    mov rax,r9
    shl r9,cl
    mov edx,-1
    shl edx,cl
    neg ecx
    shr rax,cl
    lea edx,[rax+rdx+1]
    neg ecx
    dec ecx
    bt eax,ecx
    cmovnc eax,edx
    clc
    ret

/* ecx = run exponent. Store number of blocks *after* the current one. */
.Leobrun:
    test ecx,ecx
    jz 2f                          /* J_EOB already zero */
    cmp r8d,ecx
    jae 1f
    push rcx
    call .Lrefill
    pop rcx
1:  sub r8d,ecx
    jb .Lentropy_fail
    mov rax,r9
    shl r9,cl
    mov edx,1
    shl edx,cl
    neg ecx
    shr rax,cl
    lea eax,[rax+rdx-1]
    mov [r15+J_EOB],eax
2:  clc
    ret

.Lentropy_fail:
    stc
    ret

/* Build a scan-local 11-bit decode table for this component's AC codes
 * (DC instead for a DC-only first scan). The upsampler's J_SCRATCH is
 * unused until EOI; it fits four 2048-dword tables. Persistent canonical
 * tables stay intact: all zero entries fall back to the regular decoder,
 * including any invalid sizes, extended EOBs, ZRL and out-of-range values.
 *
 * Bits 0..7: total length including amplitude. 8..15: run (128 = EOB).
 * Bits 16..31: signed AC coefficient (scaled), or unscaled DC difference.
 * Prefixes of each length are contiguous in canonical-code order. */
.equ C_LUT,288
.Lbuild_lut:
    push rbx
    push rbp
    push r12
    push r13
    mov rsi,[rbx+C_AC]
    cmp dword ptr [r15+J_SE],0
    jne 1f
    mov rsi,[rbx+C_DC]
1:  mov rax,rsi
    sub rax,r15
    sub eax,J_HUFF
    and eax,3*2048
    lea rdi,[r15+J_SCRATCH+rax*4]
    mov [rbx+C_LUT],rdi
    /* The whole frame has a single size. On tiny images use the initial
     * all-zero scratch from calloc (all lookups escape), so we do not
     * spend more time constructing the table than decoding the scan. */
    mov eax,[r15+J_W]
    imul eax,[r15+J_H]
    cmp eax,2048
    jb .Llut_done
    mov r13,rdi
    xor eax,eax
    mov ecx,2048
    rep stosd
    mov rdi,r13
    xor ebx,ebx                   /* index in T_SYM */
    mov ebp,1                     /* depth */
    mov r12d,1024                 /* completions of one symbol */
.Llut_depth:
    mov r13d,[rsi+T_LIMIT+rbp*4-4]
    add r13d,[rsi+T_BASE+rbp*4-4]
.Llut_symbol:
    cmp ebx,r13d
    je .Llut_deeper
    movzx ecx,byte ptr [rsi+T_SYM+rbx]
    mov r8d,ebp
    mov r11d,1
    cmp dword ptr [r15+J_SE],0
    je .Llut_category
    test ecx,ecx
    jz .Llut_eob
    mov eax,ecx
    and eax,240
    shl eax,4
    or r8d,eax
    and ecx,15
    jz .Llut_skip
    cmp ecx,10
    ja .Llut_skip
    cmp dword ptr [r15+J_AH],0
    je 1f
    cmp ecx,1
    jne .Llut_skip
1:  mov r11d,[r15+J_STEP]
.Llut_category:
    lea eax,[rbp+rcx]
    cmp eax,11
    ja .Llut_skip
    add r8d,ecx
    mov r9d,r12d
    shr r9d,cl                     /* completions per amplitude */
    mov r10d,1
    shl r10d,cl                    /* number of amplitudes */
    xor edx,edx
.Llut_extend:
    lea ecx,[rdx+rdx]
    mov eax,edx
    sub eax,r10d
    inc eax
    cmp ecx,r10d
    cmovae eax,edx
    imul eax,r11d
    lea ecx,[rax+32767]
    cmp ecx,65534
    ja .Llut_unpacked
    shl eax,16
    or eax,r8d
    mov ecx,r9d
    rep stosd
.Llut_more:
    inc edx
    cmp edx,r10d
    jb .Llut_extend
    jmp .Llut_next
.Llut_unpacked:
    lea rdi,[rdi+r9*4]
    jmp .Llut_more
.Llut_eob:
    lea eax,[rbp+32768]
    mov ecx,r12d
    rep stosd
    jmp .Llut_next
.Llut_skip:
    lea rdi,[rdi+r12*4]
.Llut_next:
    inc ebx
    jmp .Llut_symbol
.Llut_deeper:
    inc ebp
    shr r12d,1
    jnz .Llut_depth
.Llut_done:
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

/* Zero padding in r9 is only used for the lookup. Even at the last byte
 * the actual length is checked before accepting a value. */
.macro unpack11 slow
    cmp r8d,16
    jae .Lpacked\@
    call .Lrefill
.Lpacked\@:
    mov rax,r9
    shr rax,53
    mov eax,[rdi+rax*4]
    movzx ecx,al
    test eax,eax
    jz \slow
    shl r9,cl
    sub r8d,ecx
    jb .Lblock_fail
.endm

/* Decode one block; rbp = zigzag map, r12 = block, rbx = component,
 * r13d = spectral index. Direct jumps back to the MCU traversal. */
.Lblock:
    mov r13d,[r15+J_SS]
    mov rdi,[rbx+C_LUT]
    test r13d,r13d
    jnz .Lac_scan
    cmp dword ptr [r15+J_AH],0
    jne .Ldc_refine
    cmp dword ptr [r15+J_SE],0
    jne .Ldc_long
    unpack11 .Ldc_long
    sar eax,16
.Lpredict:
    add eax,[rbx+C_PRED]
    mov [rbx+C_PRED],eax
    mov ecx,[r15+J_AL]
    shl eax,cl
    lea edx,[rax+32768]
    cmp edx,65535
    ja .Lblock_fail
    mov [r12],ax
    cmp dword ptr [r15+J_SE],0
    je .Lblock_end
    inc r13d
    mov rdi,[rbx+C_LUT]
    jmp .Lac_first
.Ldc_refine:
    nextbit
    sbb eax,eax
    and eax,[r15+J_STEP]
    or [r12],ax
    jmp .Lblock_end
.Ldc_long:
    mov rdi,[rbx+C_DC]
    symbol
    test eax,eax
    jz .Lpredict
    cmp eax,11
    ja .Lblock_fail
    mov ecx,eax
    call .Lextend
    jc .Lblock_fail
    jmp .Lpredict

.Lac_scan:
    cmp dword ptr [r15+J_AH],0
    jne .Lrefine
.Lac_sparse:
    cmp dword ptr [r15+J_EOB],0
    je .Lac_first
    dec dword ptr [r15+J_EOB]
    jmp .Lac_end
.Lac_first:
    mov rsi,[r12+128]
.p2align 4
.Lac_code:
    unpack11 .Lac_long
    movzx ecx,ah
    cmp ecx,128
    je .Lstore_occ
    add r13d,ecx
    cmp r13d,[r15+J_SE]
    ja .Lblock_fail
    shr eax,16
.Lac_value:
    movzx ecx,byte ptr [rbp+r13]
    bts rsi,r13
    mov [r12+rcx*2],ax
.Lac_next:
    inc r13d
    cmp r13d,[r15+J_SE]
    jbe .Lac_code
.Lstore_occ:
    mov [r12+128],rsi
    jmp .Lac_end
.Lac_long:
    mov rdi,[rbx+C_AC]
    symbol
    mov rdi,[rbx+C_LUT]
    mov ecx,eax
    shr eax,4
    and ecx,15
    jz .Lac_special
    cmp dword ptr [r15+J_AH],0
    je 2f
    cmp ecx,1
    jne .Lblock_fail
2:
    cmp ecx,10
    ja .Lblock_fail
    add r13d,eax
    cmp r13d,[r15+J_SE]
    ja .Lblock_fail
    call .Lextend
    jc .Lblock_fail
    mov ecx,[r15+J_AL]
    shl eax,cl
    lea edx,[rax+32767]
    cmp edx,65534
    ja .Lblock_fail
    jmp .Lac_value
.Lac_special:
    cmp eax,15
    je 1f
    test eax,eax
    jz .Lstore_occ
    cmp dword ptr [r15+J_PROG],0
    je .Lblock_fail
    mov ecx,eax
    call .Leobrun
    jc .Lblock_fail
    jmp .Lstore_occ
1:  add r13d,15
    cmp r13d,[r15+J_SE]
    ja .Lblock_fail
    jmp .Lac_next

/* rsi = not-yet-corrected nonzeros in this band, r10d = lowest set
 * bit. rbx caches the full occupancy including new insertions, which do
 * not consume correction bits. When no old values remain, jump into
 * the AC-first loop (the table and escape still enforce size = 1).
 * EOB uses run 128 to force all remaining corrections. A normal run
 * can never reach it, even on invalid input: k + remaining <= 64,
 * run <= 15. Refinement is always single-component. */
.Lrefine:
    mov rsi,[r12+128]
    and rsi,[r15+J_BAND]
    jz .Lac_sparse
    mov rbx,[r12+128]
    bsf r10,rsi
    cmp dword ptr [r15+J_EOB],0
    je .Lref_code
    dec dword ptr [r15+J_EOB]
    jmp .Ltail
.p2align 4
.Linsert:
    /* Here k < r10, and r10 is still in the band. Neither k nor
     * k+1 can be past Se. ZRL consumes its 16th zero without a store. */
    cmp r11d,65536
    je .Lref_next
    movzx ecx,byte ptr [rbp+r13]
    bts rbx,r13
    mov [r12+rcx*2],r11w
.Lref_next:
    inc r13d
.Lref_code:
    unpack11 .Lref_long
    movzx ecx,ah
    mov r11d,eax
    shr r11d,16
.Ltarget:
    add r13d,ecx
    cmp r13d,r10d
    jb .Linsert
.Lcorrect:
    nextbit
    sbb edx,edx
    and edx,[r15+J_STEP]
    movzx r10d,byte ptr [rbp+r10]
    movsx eax,word ptr [r12+r10*2]
    mov ecx,edx
    neg ecx
    test eax,eax
    cmovs edx,ecx
    add eax,edx
    lea edx,[rax+32767]
    cmp edx,65534
    ja .Lblock_fail
    mov [r12+r10*2],ax
    inc r13d
    lea rax,[rsi-1]
    and rsi,rax
    bsf r10,rsi
    jz .Lno_corr
    cmp r13d,r10d
    jae .Lcorrect
    jmp .Linsert
.Lno_corr:
    cmp r13d,[r15+J_SE]
    ja .Lpast_end
    mov rsi,rbx
    mov rbx,[r15+J_DESC+D_COMP]
    cmp r11d,65536
    je .Lac_next
    mov eax,r11d
    jmp .Lac_value
.Lpast_end:
    cmp r13d,128
    jb .Lblock_fail
    mov [r12+128],rbx
    jmp .Lac_end
.Ltail:
    mov r13d,128
    jmp .Lcorrect
.Lref_long:
    mov rdi,[r15+J_DESC+D_COMP]
    mov rdi,[rdi+C_AC]
    symbol
    mov rdi,[r15+J_DESC+D_COMP]
    mov rdi,[rdi+C_LUT]
    mov edx,eax
    and edx,15
    shr eax,4
    mov ecx,eax
    test edx,edx
    jz .Lref_special
    cmp edx,1
    jne .Lblock_fail
    mov r11d,[r15+J_STEP]
    add r13d,eax
    nextbit
    sbb eax,eax
    xor r11d,eax
    sub r11d,eax
    neg r11d
    xor ecx,ecx
    jmp .Ltarget
.Lref_special:
    cmp ecx,15
    jne 1f
    mov r11d,65536         /* ZRL (16th zero) */
    jmp .Ltarget
1:  call .Leobrun
    jc .Lblock_fail
    jmp .Ltail
.Lblock_fail:
    jmp .Lbad

/* DC-only scans without restarts: keep the descriptor cursor and row
 * counters in registers. D_BASE advances once per row; derive each
 * block at horizontal index r13d from D_BASE + index * D_DX. */
.Ldc_only:
    mov r11d,[r15+J_NBLOCK]
    shl r11d,5
    lea r11,[r15+J_DESC+r11]
    mov esi,[r15+J_YMCU]
.Ldc_row:
    xor r13d,r13d
.Ldc_mcu:
    lea r10,[r15+J_DESC]
.p2align 4
.Ldc_block:
    mov r12d,r13d
    imul r12d,[r10+D_DX]
    add r12,[r10+D_BASE]
    cmp dword ptr [r15+J_AH],0
    jne .Ldc_bit
    mov rbx,[r10+D_COMP]
    mov rdi,[rbx+C_LUT]
    unpack11 .Ldc_escape
    sar eax,16
.Ldc_diff:
    add eax,[rbx+C_PRED]
    mov [rbx+C_PRED],eax
    mov ecx,[r15+J_AL]
    shl eax,cl
    lea edx,[rax+32768]
    cmp edx,65535
    ja .Lblock_fail
    mov [r12],ax
.Ldc_done:
    add r10,32
    cmp r10,r11
    jb .Ldc_block
    inc r13d
    cmp r13d,[r15+J_XMCU]
    jb .Ldc_mcu
    dec esi
    jz .Lscan_end
    lea r10,[r15+J_DESC]
1:  mov eax,[r10+D_DY]
    add [r10+D_BASE],rax
    add r10,32
    cmp r10,r11
    jb 1b
    jmp .Ldc_row
.Ldc_bit:
    nextbit
    sbb eax,eax
    and eax,[r15+J_STEP]
    or [r12],ax
    jmp .Ldc_done
.Ldc_escape:
    mov rdi,[rbx+C_DC]
    symbol
    test eax,eax
    jz .Ldc_diff
    cmp eax,11
    ja .Lblock_fail
    mov ecx,eax
    call .Lextend
    jc .Lblock_fail
    jmp .Ldc_diff
