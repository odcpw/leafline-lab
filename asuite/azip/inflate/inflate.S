/* Raw DEFLATE, x86-64 SysV. All offsets are local to this translation unit. */
.intel_syntax noprefix

/* Persistent registers:
 *   rsi -> next byte, rbx = low-first bit queue, r8d = count (0..63)
 *   rdi -> next output, r12/r13 = input/output ends, r14 = output origin
 *   r15/rbp = active literal-length and distance tables
 * Stack scratch. The long-code rows in each table have 2^(15-root)
 * entries. Each used row must have >=2 leaves in a complete tree.
 */
.equ INBASE, 0
.equ WRITTEN, 8
.equ CONSUMED, 16
.equ FINAL, 24
.equ NLIT, 28
.equ NDIST, 32
.equ ACCEL, 36
.equ WIDTH, 40
.equ LENGTHS, 48
.equ COUNTS, LENGTHS+320
.equ FIRST, COUNTS+64
.equ DTAB, FIRST+64
.equ LTAB, DTAB+4*(256+15*128)
.equ FRAME, LTAB+4*(1024+143*32)+8
/* Mutually exclusive accelerators borrow the LAST 16 or 8 KiB of LTAB.
 * After BUILD, FIRST[10]/64 is the number of direct LL slots: the
 * builder has advanced each FIRST entry past all codes of that depth.
 * Each remaining root slot consumes exactly 32 entries in the tail. */
.equ DENSE_TAB, FRAME-8-4096*4
.equ DENSE_MIN_FIRST, 65536-((DENSE_TAB-LTAB-4096)/(32*4))*64
.equ PAIRTAB, FRAME-8-1024*8
.equ PAIR_MIN_FIRST, 65536-((PAIRTAB-LTAB-4096)/(32*4))*64

/* Table entry:
 *   [7:0] total number of bits (Huffman + extra)
 *   literals: [15:8] byte, upper half zero
 *   match:    [15:8] Huffman bit count, [31:16] base value
 *   LL bit 30: end-of-block or invalid code. Distance bases can have
 *   bit 30 set; compare against BAD rather than EOB in that alphabet.
 *   bit 31:   indirect, [23:8] = row start, low byte zero
 */
.equ EOB, 0x40000000
.equ BAD, 0x70010000

.section .rodata
.p2align 4
.Lorder:
    .byte 16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15
.p2align 4
.Lmasks:
.set .Li, 0
.rept 29
    .long (1 << .Li) - 1
    .set .Li, .Li+1
.endr

.macro REVERSE n, width
    .set .Lrev, 0
    .set .Lb, 0
    .rept \width
        .set .Lrev, (.Lrev<<1) | (((\n)>>.Lb)&1)
        .set .Lb, .Lb+1
    .endr
.endm
.p2align 6
.Lreverse8:
.set .Li, 0
.rept 256
    REVERSE .Li, 8
    .byte .Lrev
    .set .Li, .Li+1
.endr

/* With bits=0 these produce templates for the dynamic table builder. */
.macro LL sym, bits
    .if (\sym) < 256
        .long ((\sym)<<8) + (\bits)
    .elseif (\sym) == 256
        .long EOB + (\bits)
    .elseif (\sym) < 265
        .long (((\sym)-254)<<16) + 257*(\bits)
    .elseif (\sym) < 285
        .set .Lex, ((\sym)-261)/4
        .set .Lbase, 3 + ((4+(((\sym)-265)&3)) << .Lex)
        .long (.Lbase<<16) + 257*(\bits) + .Lex
    .elseif (\sym) == 285
        .long (258<<16) + 257*(\bits)
    .else
        .long BAD
    .endif
.endm
.macro DIST sym, bits
    .if (\sym) < 4
        .long (((\sym)+1)<<16) + 257*(\bits)
    .elseif (\sym) < 30
        .set .Lex, ((\sym)-2)/2
        .set .Lbase, 1 + ((2+((\sym)&1)) << .Lex)
        .long (.Lbase<<16) + 257*(\bits) + .Lex
    .else
        .long BAD
    .endif
.endm
.Lltemplate:
.set .Li, 0
.rept 286
    LL .Li, 0
    .set .Li, .Li+1
.endr
.Ldtemplate:
.set .Li, 0
.rept 30
    DIST .Li, 0
    .set .Li, .Li+1
.endr
.p2align 6
.LfixedLL:
.set .Li, 0
.rept 1024
    REVERSE .Li, 9
    .if .Lrev < 48*2
        LL 256+(.Lrev>>2), 7
    .elseif .Lrev < 192*2
        LL (.Lrev>>1)-48, 8
    .elseif .Lrev < 200*2
        LL (.Lrev>>1)+88, 8
    .else
        LL .Lrev-256, 9
    .endif
    .set .Li, .Li+1
.endr
.LfixedD:
.set .Li, 0
.rept 256
    REVERSE .Li, 5
    DIST .Lrev, 5
    .set .Li, .Li+1
.endr

/* For distances <16 repeat one period into an XMM register. */
#ifndef AZINFLATE_BASELINE
.Lsteps:
    .byte 0
.set .Li,1
.rept 15
    .byte (16/.Li)*.Li
    .set .Li,.Li+1
.endr
.Lrepeat:
.set .Li,1
.rept 15
    .set .Lj,0
    .rept 16
        .byte .Lj%.Li
        .set .Lj,.Lj+1
    .endr
    .set .Li,.Li+1
.endr

/* Once initialized, feature byte is immutable. Concurrent first calls can
 * publish the same value with a single atomic byte store. */
.bss
.Lcpu: .zero 1
#endif

.text
.p2align 5
.globl az_inflate
.type az_inflate,@function
az_inflate:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    /* Don't jump over a stack guard page. */
    .rept FRAME/4096
        sub rsp,4096
        mov byte ptr [rsp],0
    .endr
    sub rsp,FRAME%4096
    mov [rsp+INBASE],rdi
    mov [rsp+WRITTEN],r8
    mov [rsp+CONSUMED],r9
    test rdi,rdi
    jz .Lbad
    test rdx,rdx
    jnz .Ldest_ok
    test rcx,rcx
    jnz .Lbad
.Ldest_ok:
    mov r12,rdi
    add r12,rsi
    jc .Lbad
    mov r13,rdx
    add r13,rcx
    jc .Lbad
    mov r14,rdx
    mov rsi,rdi
    mov rdi,rdx
#ifndef AZINFLATE_BASELINE
    movzx eax,byte ptr [rip+.Lcpu]
    test eax,eax
    jz .Ldetect
.Lfeatures:
    mov [rsp+ACCEL],eax
#endif
    xor ebx,ebx
    xor r8d,r8d

.Lblock:
    call .Lfill
    sub r8d,3
    jb .Lbad
    mov eax,ebx
    and eax,1
    mov [rsp+FINAL],eax
    mov eax,ebx
    shr rbx,3
    and eax,6
    jz .Lstored
    cmp eax,4
    je .Ldynamic
    ja .Lbad
#ifndef AZINFLATE_BASELINE
    mov dword ptr [rsp+WIDTH],0
#endif
    lea r15,[rip+.LfixedLL]
    lea rbp,[rip+.LfixedD]
    jmp .Lresume

#ifndef AZINFLATE_BASELINE
.Ldetect:
    /* SSE state is part of the x86-64 Linux ABI. Neither BMI2 nor SSSE3
     * needs AVX state. CPUID clobbers only the still-free registers. */
    mov r10d,1
    xor eax,eax
    cpuid
    cmp eax,7
    jb .Lpublish
    mov eax,1
    cpuid
    test ecx,1<<9
    jz .Lpublish
    mov eax,7
    xor ecx,ecx
    cpuid
    test ebx,1<<8
    jz .Lpublish
    inc r10d
.Lpublish:
    mov eax,r10d
    mov [rip+.Lcpu],al
    jmp .Lfeatures
#endif

.Lstored:
    mov eax,r8d
    shr eax,3
    sub rsi,rax                 /* rewind unread whole bytes */
    xor ebx,ebx
    xor r8d,r8d
    mov rdx,r12
    sub rdx,rsi
    sub rdx,4
    jb .Lbad
    movzx ecx,word ptr [rsi]
    movzx eax,word ptr [rsi+2]
    xor eax,ecx
    cmp eax,65535
    jne .Lbad
    add rsi,4
    cmp rdx,rcx
    jb .Lbad
    mov rax,r13
    sub rax,rdi
    cmp rax,rcx
    jb .Lstored_partial
    rep movsb
    jmp .Lend
.Lstored_partial:
    mov rcx,rax
    rep movsb
    jmp .Lfull

/* Read dynamic block's code-length dictionary, then expand the two
 * concatenated length arrays. The 7-bit dictionary borrows DTAB. */
.Ldynamic:
    sub r8d,14
    jb .Lbad
    mov eax,ebx
    and eax,31
    cmp eax,29
    ja .Lbad
    add eax,257
    mov [rsp+NLIT],eax
    shr rbx,5
    mov eax,ebx
    and eax,31
    cmp eax,29
    ja .Lbad
    inc eax
    mov [rsp+NDIST],eax
    shr rbx,5
    mov r10d,ebx
    and r10d,15
    add r10d,4
    shr rbx,4
    pxor xmm0,xmm0
    movdqu [rsp+LENGTHS],xmm0
    mov dword ptr [rsp+LENGTHS+16],0
    lea r11,[rip+.Lorder]
    xor r9d,r9d
.Lread_cl:
    cmp r8d,3
    jb .Lneed_cl
.Lhave_cl:
    movzx eax,byte ptr [r11+r9]
    mov ecx,ebx
    and ecx,7
    shr rbx,3
    sub r8d,3
    mov [rsp+LENGTHS+rax],cl
    inc r9d
    cmp r9d,r10d
    jb .Lread_cl
    mov r15,rsi
    mov rbp,rdi
    lea rsi,[rsp+LENGTHS]
    lea rdi,[rsp+DTAB]
    mov edx,19
    lea r9,[rip+.Lltemplate]
    call .Lbuild_cl
    test eax,eax
    jnz .Lbad
    mov rsi,r15
    mov rdi,rbp
    mov r11d,[rsp+NLIT]
    add r11d,[rsp+NDIST]
    xor r10d,r10d
.Ldecode_cl:
    cmp r8d,14
    jae .Lhave_one
    call .Lfill
.Lhave_one:
    mov eax,ebx
    and eax,127
    mov ecx,[rsp+DTAB+rax*4]
    movzx eax,cl
    sub r8d,eax
    jb .Lbad
    shr rbx,cl
    shr ecx,8
    cmp ecx,16
    jae .Lrun
    mov byte ptr [rsp+LENGTHS+r10],cl
    inc r10d
.Lnext_cl:
    cmp r10d,r11d
    jb .Ldecode_cl
    cmp byte ptr [rsp+LENGTHS+256],0
    je .Lbad
    mov r15,rsi
    mov rbp,rdi
    lea rsi,[rsp+LENGTHS]
    lea rdi,[rsp+LTAB]
    mov edx,[rsp+NLIT]
    lea r9,[rip+.Lltemplate]
    call .Lbuild_ll
    test eax,eax
    jnz .Lbad
#ifndef AZINFLATE_BASELINE
    /* For a strong but imperfect 5- or 6-bit mode use a 12-bit lookup
     * rather than individually predicting each code. Nearly uniform
     * alphabets still benefit more from independent stride lookups. */
    cmp dword ptr [rsp+ACCEL],2
    jne .Ltry_stride
    mov r10d,6
    mov eax,[rsp+COUNTS+24]
    cmp eax,62
    jae .Ltry_stride
    cmp eax,36
    jae .Lduo_width
    dec r10d
    mov eax,[rsp+COUNTS+20]
    cmp eax,31
    jae .Ltry_stride
    cmp eax,20
    jb .Ltry_stride
.Lduo_width:
    cmp dword ptr [rsp+FIRST+10*4],DENSE_MIN_FIRST
    jb .Ltry_stride
    lea rax,[rbp+8192]
    cmp rax,r13
    ja .Ltry_stride
    lea rsi,[rsp+LTAB]
    lea rdi,[rsp+DENSE_TAB]
    /* Dense literals: [24] pair flag, [23:8] bytes, [7:0] total bits.
     * Nonliterals retain their LL entries with bit 31 forced on. An
     * indirect entry already has that bit, and consumes zero bits.
     * For each row of 2^width entries, the potential second LL index
     * is common. Add its payload only if both codes are literals, the
     * first uses exactly width bits and together they fit in 12. */
    mov eax,0xffff00ff
    movd xmm4,eax
    pshufd xmm4,xmm4,0
    movd xmm5,r10d
    pshufd xmm5,xmm5,0
    mov eax,65535
    movd xmm6,eax
    pshufd xmm6,xmm6,0
    mov eax,4
    shlx r11d,eax,r10d
    xor ecx,ecx
.Ldrow:
    shrx edx,ecx,r10d
    mov eax,[rsi+rdx*4]
    mov edx,eax
    and edx,0xffff00ff
    add edx,r10d
    cmp edx,12
    setbe dl
    movzx edx,dl
    neg edx
    movzx r9d,al
    and eax,0xff00
    shl eax,8
    lea eax,[rax+r9+0x1000000]
    and eax,edx
    movd xmm3,eax
    pshufd xmm3,xmm3,0
    mov edx,ecx
    and edx,1023
    lea rdx,[rsi+rdx*4]
    xor eax,eax
.Ldchunk:
    .irp off,0,16,32,48
    movdqa xmm0,[rdx+rax+\off]
    movdqa xmm1,xmm0
    pand xmm1,xmm4
    movdqa xmm2,xmm1
    pcmpeqd xmm2,xmm5
    pand xmm2,xmm3
    pcmpgtd xmm1,xmm6
    pslld xmm1,31
    por xmm1,xmm0
    paddd xmm2,xmm1
    movdqa [rdi+rax+\off],xmm2
    .endr
    add eax,64
    cmp eax,r11d
    jb .Ldchunk
    add rdi,r11
    shr eax,2
    add ecx,eax
    cmp ecx,4096
    jb .Ldrow
    mov ecx,12
    jmp .Lstride
.Ltry_stride:
    mov ecx,8
    mov eax,200
.Lwidth:
    cmp [rsp+COUNTS+rcx*4],eax
    jae .Lstride
    shr eax,1
    dec ecx
    cmp ecx,4
    jae .Lwidth
    xor ecx,ecx
    cmp dword ptr [rsp+ACCEL],2
    jne .Lstride
    /* In mixed text a short literal can share a 10-bit lookup with the
     * following literal or match. Don't build a pair table for tiny
     * alphabets, small outputs, or if any long-code row could alias it.
     * See FIRST[10] above for why the tail is available. */
    mov eax,[rsp+NLIT]
    sub eax,[rsp+COUNTS]
    cmp eax,16
    jb .Lstride
    cmp dword ptr [rsp+FIRST+10*4],PAIR_MIN_FIRST
    jb .Lstride
    lea rax,[rbp+8192]
    cmp rax,r13
    ja .Lstride
    lea rsi,[rsp+LTAB]
    lea rdi,[rsp+PAIRTAB]
    /* Low half: code as usual, including preceding literal in the
     * consumed counts. High half: optional literal plus 256 if present. */
.Lcombine:
    mov eax,[rsi+rcx*4]
    cmp eax,65536
    jae .Lplain
    shrx edx,ecx,eax
    mov edx,[rsi+rdx*4]
    cmp edx,EOB
    jae .Lplain
    movzx r9d,al
    add edx,r9d
    cmp dl,10
    ja .Lplain
    cmp edx,65536
    jb .Ltwo
    shl r9d,8
    add edx,r9d
.Ltwo:
    shr eax,8
    or eax,256
    shl rax,32
    or rax,rdx
.Lplain:
    mov [rdi+rcx*8],rax
    inc ecx
    cmp ecx,1024
    jb .Lcombine
    mov ecx,-1
.Lstride:
    mov [rsp+WIDTH],ecx
#endif
    mov esi,[rsp+NLIT]
    lea rsi,[rsp+LENGTHS+rsi]
    lea rdi,[rsp+DTAB]
    mov edx,[rsp+NDIST]
    lea r9,[rip+.Ldtemplate]
    call .Lbuild_d
    test eax,eax
    jnz .Lbad
    mov rsi,r15
    mov rdi,rbp
    lea r15,[rsp+LTAB]
    lea rbp,[rsp+DTAB]
    jmp .Lresume
.Lneed_cl:
    call .Lfill
    cmp r8d,3
    jae .Lhave_cl
    jmp .Lbad
.Lrun:
    mov eax,ebx
    je .Lrepeat_last
    xor edx,edx
    cmp ecx,17
    jne .Lrepeat_long
    and eax,7
    add eax,3
    shr rbx,3
    sub r8d,3
    jmp .Lrepeat_run
.Lrepeat_long:
    and eax,127
    add eax,11
    shr rbx,7
    sub r8d,7
    jmp .Lrepeat_run
.Lrepeat_last:
    test r10d,r10d
    jz .Lbad
    movzx edx,byte ptr [rsp+LENGTHS+r10-1]
    and eax,3
    add eax,3
    shr rbx,2
    sub r8d,2
.Lrepeat_run:
    jb .Lbad
    lea ecx,[r10+rax]
    cmp ecx,r11d
    ja .Lbad
    /* Write small runs directly; long runs are all zero. */
    cmp eax,16
    jb .Ltiny_run
    pxor xmm0,xmm0
.Lclear:
    movdqu [rsp+LENGTHS+r10],xmm0
    add r10d,16
    sub eax,16
    cmp eax,16
    jae .Lclear
    test eax,eax
    jz .Lnext_cl
.Ltiny_run:
    mov byte ptr [rsp+LENGTHS+r10],dl
    inc r10d
    dec eax
    jnz .Ltiny_run
    jmp .Lnext_cl

/* Refill enough to decode a full length/distance pair, or as much as
 * remains. Invariant: any bits beyond the valid count in rbx are zero
 * or the corresponding unconsumed input bits, never unrelated data.
 * Clobbers rax,rcx only. */
.p2align 4
.Lfill:
    cmp r8d,56
    jae .Lfilled
    lea rax,[rsi+8]
    cmp rax,r12
    ja .Ltail_fill
    mov rax,[rsi]
    mov ecx,r8d
    shl rax,cl
    or rbx,rax
    xor ecx,63
    shr ecx,3
    add rsi,rcx
    or r8d,56
.Lfilled:
    ret
.Ltail_fill:
    cmp rsi,r12
    je .Lfilled
    movzx eax,byte ptr [rsi]
    mov ecx,r8d
    shl rax,cl
    inc rsi
    or rbx,rax
    add r8d,8
    cmp r8d,56
    jb .Ltail_fill
    ret

/* The fast loop accepts up to two literals followed by any direct
 * LL/distance pair: 10+10+15+21 <= 56 bits. Indirect entries consume
 * nothing and transfer the original bits to the checked path. */
.macro LOOK_LL accel
    mov ecx,ebx
    and ecx,1023
    mov ecx,[r15+rcx*4]
    mov eax,ebx
    .if \accel
        shrx rbx,rbx,rcx
    .else
        shr rbx,cl
    .endif
    sub r8b,cl
    cmp ecx,65536
    jae .Lnonlit\accel
    mov [rdi],ch
    inc rdi
.endm

/* Input eax: unshifted bits; ecx: direct match entry. */
.macro EXTRACT accel
    .if \accel
        bzhi eax,eax,ecx
        shr ecx,8
        shrx eax,eax,ecx
    .else
        lea rdx,[rip+.Lmasks]
        movzx r10d,cl
        and eax,[rdx+r10*4]
        shr ecx,8
        shr eax,cl
    .endif
    shr ecx,8
    add eax,ecx
.endm

.Lresume:
#ifndef AZINFLATE_BASELINE
    lea r10,[rsp+PAIRTAB]
    mov r11d,[rsp+WIDTH]
    cmp r11d,12
    jne .Lkeep_pair
    lea r10,[rsp+DENSE_TAB]
.Lkeep_pair:
    cmp dword ptr [rsp+ACCEL],2
    jne .Lfast0
#endif
.macro FAST accel
    .p2align 5
.Lfast\accel:
    lea rax,[rsi+8]
    cmp rax,r12
    ja .Lslow
    /* Up to six preceding literals, 257 bytes before the last store,
     * and the 16-byte store itself all fit inside these 280 bytes. */
    lea rax,[rdi+280]
    cmp rax,r13
    ja .Lslow
    .if \accel
        shlx rax,[rsi],r8
        mov ecx,r8d
    .else
        mov rax,[rsi]
        mov ecx,r8d
        shl rax,cl
    .endif
    or rbx,rax
    xor ecx,63
    shr ecx,3
    add rsi,rcx
    or r8d,56
    .if \accel
        test r11d,r11d
        js .Lfused
        jnz .Ldense
    .endif
    LOOK_LL \accel
    LOOK_LL \accel
    LOOK_LL \accel
    jmp .Lfast\accel

.Lnonlit\accel:
    cmp ecx,EOB
    jae .Lspecial
    EXTRACT \accel
    mov r9d,eax
.Ldistance\accel:
    movzx ecx,bl
    mov ecx,[rbp+rcx*4]
    cmp ecx,BAD
    jae .Lslow_dist
    mov eax,ebx
    .if \accel
        shrx rbx,rbx,rcx
    .else
        shr rbx,cl
    .endif
    sub r8b,cl
    EXTRACT \accel
    mov rcx,rdi
    sub rcx,r14
    cmp rcx,rax
    jb .Lbad
    mov rdx,rdi
    sub rdx,rax
    cmp eax,16
    jb .Lshort\accel
    movdqu xmm0,[rdx]
    movdqu [rdi],xmm0
    cmp r9d,16
    ja .Llong\accel
    add rdi,r9
    jmp .Lfast\accel
.Llong\accel:
    mov ecx,16
.Lcopy\accel:
    movdqu xmm0,[rdx+rcx]
    movdqu [rdi+rcx],xmm0
    add ecx,16
    cmp ecx,r9d
    jb .Lcopy\accel
    add rdi,r9
    jmp .Lfast\accel
.Lshort\accel:
    .if \accel
        movdqu xmm0,[rdx]
        lea rcx,[rip+.Lsteps]
        movzx edx,byte ptr [rcx+rax]
        shl eax,4
        pshufb xmm0,[rcx+rax]
        xor ecx,ecx
.Lsplat\accel:
        movdqu [rdi+rcx],xmm0
        add ecx,edx
        cmp ecx,r9d
        jb .Lsplat\accel
        add rdi,r9
        jmp .Lfast\accel
    .else
        cmp eax,1
        je .Lsingle
        /* Double the initialized portion until it is a full vector. */
.Lgrow:
        movdqu xmm0,[rdx]
        movdqu [rdi],xmm0
        cmp r9d,eax
        jbe .Lgrown
        add rdi,rax
        sub r9d,eax
        add eax,eax
        cmp eax,16
        jb .Lgrow
        xor ecx,ecx
        jmp .Lcopy0
.Lgrown:
        add rdi,r9
        jmp .Lfast0
.Lsingle:
        movzx eax,byte ptr [rdx]
        imul eax,eax,0x01010101
        movd xmm0,eax
        pshufd xmm0,xmm0,0
        xor ecx,ecx
.Lfill_byte:
        movdqu [rdi+rcx],xmm0
        add ecx,16
        cmp ecx,r9d
        jb .Lfill_byte
        add rdi,r9
        jmp .Lfast0
    .endif
.endm
#ifndef AZINFLATE_BASELINE
    FAST 1

/* Four 12-bit lookups use at most 48 of the 56 available bits. Every
 * direct LL (<=15 bits) is still fully buffered for lookups 1..4. For
 * matches check the remaining bits before the distance lookup. */
.macro LIT2
    mov ecx,ebx
    and ecx,4095
    mov ecx,[r10+rcx*4]
    mov eax,ebx
    shrx rbx,rbx,rcx
    sub r8b,cl
    test ecx,ecx
    js .Ldmatch
    shr ecx,8
    mov [rdi],cx
    shr ecx,16
    lea rdi,[rdi+rcx+1]
.endm
.p2align 5
.Lduo:
    lea rax,[rsi+8]
    cmp rax,r12
    ja .Lslow
    lea rax,[rdi+280]
    cmp rax,r13
    ja .Lslow
    shlx rax,[rsi],r8
    mov ecx,r8d
    or rbx,rax
    xor ecx,63
    shr ecx,3
    add rsi,rcx
    or r8d,56
.Llit2:
    LIT2
    LIT2
    LIT2
    LIT2
    jmp .Lduo
.Ldmatch:
    test cl,cl
    jz .Lslow
    and ecx,0x7fffffff
    cmp ecx,EOB
    jae .Lspecial
    EXTRACT 1
    mov r9d,eax
    cmp r8d,21
    jb .Lslow_dist
    jmp .Ldistance1

.macro PAIR
    mov ecx,ebx
    and ecx,1023
    mov rcx,[r10+rcx*8]
    mov eax,ebx
    shrx rbx,rbx,rcx
    sub r8b,cl
    mov rdx,rcx
    shr rdx,32
    mov [rdi],dl
    shr edx,8
    add rdi,rdx
    cmp ecx,65536
    jae .Lnonlit1
    mov [rdi],ch
    inc rdi
.endm
.Lfused:
    PAIR
    PAIR
    PAIR
    jmp .Lfast1

/* Verify each prediction before advancing: after xor the low byte and
 * high half must be zero. On a miss the table lookup is still correct
 * because all previous strides were verified. The first three positions
 * always leave >=40 bits for a direct LL + D pair. Later positions can
 * leave fewer than 36; check on the miss. The sixth lookup always has
 * >=16 bits for the direct LL index. */
.macro PREDICT index, offset
    .if \index
        shrx rax,rbx,\offset
        mov ecx,eax
    .else
        mov eax,ebx
        mov ecx,ebx
    .endif
    and ecx,1023
    mov ecx,[r15+rcx*4]
    mov [rdi+\index],ch
    xor ecx,r11d
    test ecx,0xffff00ff
    jnz .Lmiss\index
.endm
.p2align 4
.Ldense:
    cmp r11d,12
    je .Llit2
    lea r10d,[r11+r11]
    lea r9d,[r11+r11*2]
    PREDICT 0,0
    PREDICT 1,r11
    PREDICT 2,r10
    PREDICT 3,r9
    lea edx,[r11*4]
    lea r10d,[r11+r11*4]
    PREDICT 4,rdx
    PREDICT 5,r10
    add r9d,r9d
    shrx rbx,rbx,r9
    sub r8b,r9b
    add rdi,6
    jmp .Lfast1
.macro MISSED index, count
.Lmiss\index:
    .if \index
        mov rbx,rax
        sub r8b,\count
        add rdi,\index
    .endif
    .if \index >= 3
        cmp r8d,36
        jb .Lslow
    .endif
    jmp .Lresolve
.endm
    MISSED 0,0
    MISSED 1,r11b
    MISSED 2,r10b
    MISSED 3,r9b
    MISSED 4,dl
    MISSED 5,r10b
.Lresolve:
    xor ecx,r11d
    shrx rbx,rbx,rcx
    sub r8b,cl
    cmp ecx,65536
    jae .Lnonlit1
    inc rdi
    jmp .Lfast1
#endif
    FAST 0

.Lspecial:
    /* A fast EOB has already consumed its code. */
    test ecx,ecx
    js .Lslow
    cmp ecx,BAD
    jae .Lbad
    jmp .Lend

/* Checked path: near either boundary, or for codes below the root.
 * Zero-padding may select an entry, but the actual bit length is checked
 * against the available input before committing any result. */
.p2align 4
.Lslow:
    cmp r8d,20
    jae .Lget_ll
    call .Lfill
.Lget_ll:
    mov ecx,ebx
    and ecx,1023
    mov ecx,[r15+rcx*4]
    test ecx,ecx
    jns .Ldirect_ll
    mov eax,ebx
    shr eax,10
    and eax,31
    shl ecx,1
    shr ecx,9
    add ecx,eax
    mov ecx,[r15+rcx*4]
.Ldirect_ll:
    movzx eax,cl
    sub r8d,eax
    jb .Lbad
    mov eax,ebx
    shr rbx,cl
    cmp ecx,65536
    jae .Lslow_nonlit
    cmp rdi,r13
    je .Lfull
    mov [rdi],ch
    inc rdi
    jmp .Lresume
.Lslow_nonlit:
    cmp ecx,BAD
    jae .Lbad
    cmp ecx,EOB
    jae .Lend
    EXTRACT 0
    mov r9d,eax
.Lslow_dist:
    cmp r8d,28
    jae .Lget_d
    call .Lfill
.Lget_d:
    movzx ecx,bl
    mov ecx,[rbp+rcx*4]
    test ecx,ecx
    jns .Ldirect_d
    mov eax,ebx
    shr eax,8
    and eax,127
    shl ecx,1
    shr ecx,9
    add ecx,eax
    mov ecx,[rbp+rcx*4]
.Ldirect_d:
    cmp ecx,BAD
    jae .Lbad
    movzx eax,cl
    sub r8d,eax
    jb .Lbad
    mov eax,ebx
    shr rbx,cl
    EXTRACT 0
    mov rcx,rdi
    sub rcx,r14
    cmp rcx,rax
    jb .Lbad
    mov rdx,rdi
    sub rdx,rax
    mov rcx,r13
    sub rcx,rdi
    cmp rcx,r9
    jb .Lpartial
    mov rcx,r9
    xchg rsi,rdx
    rep movsb
    mov rsi,rdx
    jmp .Lresume
.Lpartial:
    xchg rsi,rdx
    rep movsb
    mov rsi,rdx
.Lfull:
    mov eax,3
    jmp .Lreport
.Lend:
    cmp dword ptr [rsp+FINAL],0
    je .Lblock
    xor eax,eax
.Lreport:
    mov rcx,[rsp+WRITTEN]
    test rcx,rcx
    jz .Lno_written
    sub rdi,r14
    mov [rcx],rdi
.Lno_written:
    mov rcx,[rsp+CONSUMED]
    test rcx,rcx
    jz .Lreturn
    shr r8d,3
    sub rsi,r8
    sub rsi,[rsp+INBASE]
    mov [rcx],rsi
    jmp .Lreturn
.Lbad:
    mov eax,1
.Lreturn:
    add rsp,FRAME
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret
.size az_inflate,.-az_inflate

/* Build a complete root table and compact rows for codes longer than
 * 'root'. RSI = lengths, EDX = count, RDI = table, R9 = entry templates.
 * FIRST holds canonical codes left-justified to 16 bits. The long-code
 * prefixes occupy a contiguous range at the top of canonical space;
 * assigning their rows backwards avoids a second pass or scratch map.
 * Registers holding live streams are preserved. */
.macro BUILD name, root
.p2align 4
.Lbuild_\name:
    push rbx
    push r8
    pxor xmm0,xmm0
    movdqu [rsp+24+COUNTS],xmm0
    movdqu [rsp+24+COUNTS+16],xmm0
    movdqu [rsp+24+COUNTS+32],xmm0
    movdqu [rsp+24+COUNTS+48],xmm0
    xor eax,eax
.Lcount\@:
    movzx ecx,byte ptr [rsi+rax]
    inc dword ptr [rsp+24+COUNTS+rcx*4]
    inc eax
    cmp eax,edx
    jb .Lcount\@
    mov ecx,1
    xor r10d,r10d
    mov ebx,32768
.Lfirst\@:
    mov [rsp+24+FIRST+rcx*4],r10d
    mov eax,[rsp+24+COUNTS+rcx*4]
    imul eax,ebx
    add r10d,eax
    shr ebx,1
    inc ecx
    .if \root == 7
        cmp ecx,8
    .else
        cmp ecx,16
    .endif
    jb .Lfirst\@
    cmp r10d,65536
    jne .Lincomplete\@
.Lmake\@:
    lea r11,[rip+.Lreverse8]
    add rdx,rsi
.Lsymbol\@:
    movzx ecx,byte ptr [rsi]
    test ecx,ecx
    jz .Lskip\@
    mov r10d,[r9]
    mov eax,[rsp+24+FIRST+rcx*4]
    mov ebx,65536
    shr ebx,cl
    add [rsp+24+FIRST+rcx*4],ebx
    add r10d,ecx
    .if \root != 7
        cmp r10d,65536
        jb .Lliteral\@
        mov ebx,ecx
        shl ebx,8
        add r10d,ebx
.Lliteral\@:
    .endif
    .if \root != 7
        mov ebx,eax
        movzx r8d,al
        movzx r8d,byte ptr [r11+r8]
        shl r8d,8
    .endif
    shr eax,8
    movzx eax,byte ptr [r11+rax]
    .if \root != 7
        or eax,r8d
        cmp ecx,\root
        ja .Lrow\@
    .endif
    mov ebx,1
    shl ebx,cl
.Lrepeat\@:
    mov [rdi+rax*4],r10d
    add eax,ebx
    cmp eax,1<<\root
    jb .Lrepeat\@
.Lskip\@:
    inc rsi
    add r9,4
    cmp rsi,rdx
    jb .Lsymbol\@
.Lok\@:
    xor eax,eax
.Ldone\@:
    pop r8
    pop rbx
    ret
    .if \root != 7
.Lrow\@:
    /* row start = 2^root + ((complement(code) >> (16-root)) << (15-root)) */
    xor ebx,65535
    shr ebx,1
    and ebx,-(1<<(15-\root))
    add ebx,1<<\root
    mov r8d,ebx
    shl r8d,8
    or r8d,0x80000000
    mov r11d,eax
    and r11d,(1<<\root)-1
    mov [rdi+r11*4],r8d
    lea r11,[rip+.Lreverse8]
    shr eax,\root
    sub ecx,\root
    mov r8d,1
    shl r8d,cl
    add eax,ebx
    add ebx,1<<(15-\root)
.Lsuffix\@:
    mov [rdi+rax*4],r10d
    add eax,r8d
    cmp eax,ebx
    jb .Lsuffix\@
    jmp .Lskip\@
    .endif
.Lincomplete\@:
    .if \root != 7
        /* The sole exceptions are a single length-one symbol, or a
         * distance alphabet with no symbols (no matches allowed). */
        .if \root == 8
            test r10d,r10d
            jz .Lunused\@
        .endif
        cmp r10d,32768
        jne .Lfail\@
        cmp dword ptr [rsp+24+COUNTS+4],1
        jne .Lfail\@
.Lunused\@:
        mov ecx,1<<\root
        mov eax,BAD
        mov rbx,rdi
        rep stosd
        mov rdi,rbx
        test r10d,r10d
        jz .Lok\@
        jmp .Lmake\@
    .endif
.Lfail\@:
    mov eax,1
    jmp .Ldone\@
.endm
BUILD cl,7
BUILD ll,10
BUILD d,8

.section .note.GNU-stack,"",@progbits
