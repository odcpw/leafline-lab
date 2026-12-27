#include "abi.inc"

/* All coordinates in the source are bytes. The scanner has a bounded form
 * for cells_n and substrings, and a NUL form for the editor and renderer.
 * In particular, next_cluster does not call strlen. */

/* Decode one scalar at rdi before rsi (or rsi = -1); return next pointer
 * in rax, scalar in edx. Invalid input consumes exactly one byte. */
.Ldecode:
    movzx edx, byte ptr [rdi]
    lea rax, [rdi+1]
    test dl, dl
    jns .Ldecoded
    push rdi
    cmp rsi, -1
    je .Ldecode_call
    sub rsi, rdi
.Ldecode_call:
    call g_utf8_get_char_validated@PLT
    pop rdi
    mov edx, eax
    lea rax, [rdi+1]
    test edx, edx
    js .Linvalid
    inc rax
    cmp edx, 0x800
    jb .Ldecoded
    inc rax
    cmp edx, 0x10000
    jb .Ldecoded
    inc rax
.Ldecoded:
    ret
.Linvalid:
    mov edx, 0xfffd
    ret

/* Low six bits of utf8proc_property_t's boundclass byte, libutf8proc.so.3. */
.equ U8_FLAGS, 20
.equ U8_BOUNDCLASS, 21
.equ U8_PREPEND, 13
.equ U8_EXTENDED_PICTOGRAPHIC, 19

/* One *extended* grapheme at a nonempty cursor (rdi, end rsi).
 * Returns rax = next cursor, edx = display cells, ecx = space kind:
 * 0 content; 1 breakable space; 2 trim only (e.g. NBSP). A space carrying
 * combining marks counts as content. Controls occupy replacement cells. */
.Lcluster:
    movzx ecx, byte ptr [rdi]
    lea rax, [rdi+1]
    test cl, cl
    js .Ltry_simple
    mov edx, 1
    cmp rax, rsi
    jae .Lascii
    cmp byte ptr [rax], 0
    js .Lcheck_suffix
    cmp ecx, 13
    jne .Lascii
    cmp byte ptr [rax], 10
    jne .Lascii
    inc rax
    mov edx, 2
    mov ecx, 1
    ret
.Lascii:
    cmp ecx, 127
    je .Ldel
    cmp ecx, 32
    setbe cl
    ret
.Ldel:
    mov ecx, 1
    ret

/* A few broad ranges with uniform display properties in the linked
 * Unicode data. These can end a cluster before ASCII or one another:
 * no Prepend on the left, no suffix/Hangul/RI or Indic join on the
 * right. In particular do not take the shortcut before a selector,
 * ZWJ or possible combining mark. The first scalar must validate in
 * full. For lookahead only, a malformed sequence would be U+FFFD,
 * which also breaks in this context. */
.Ltry_simple:
    cmp rax, rsi
    jae .Lcomplex
    lea edx, [rcx-0xc2]
    cmp edx, 9                   /* U+0080..02FF, C1 replaced */
    ja .Ltry_three
    movzx r8d, byte ptr [rax]
    sub r8d, 128
    cmp r8d, 63
    ja .Lcomplex
    inc rax
    shl edx, 6
    add edx, r8d
    xor ecx, ecx
    cmp edx, 32                  /* U+0080..00A0 trim only */
    setbe cl
    add ecx, ecx
    mov edx, 1
    jmp .Lsimple_end
.Ltry_three:
    lea rax, [rdi+3]
    cmp rax, rsi
    ja .Lcomplex
    sub ecx, 0xe4                /* U+4000..9FFF */
    cmp ecx, 5
    ja .Ltry_punct
    movzx r8d, byte ptr [rdi+1]
    sub r8d, 128
    cmp r8d, 63
    ja .Lcomplex
    movzx r8d, byte ptr [rdi+2]
    sub r8d, 128
    cmp r8d, 63
    ja .Lcomplex
    mov edx, 2
    xor ecx, ecx
    jmp .Lsimple_end
.Ltry_punct:
    cmp ecx, -2                  /* U+2010..2027 */
    jne .Lcomplex
    cmp byte ptr [rdi+1], 0x80
    jne .Lcomplex
    movzx r8d, byte ptr [rdi+2]
    sub r8d, 0x90
    cmp r8d, 23
    ja .Lcomplex
    mov edx, 1
    xor ecx, ecx
.Lsimple_end:
    cmp rax, rsi
    jae .Lsimple_ret
.Lcheck_suffix:
    movzx r8d, byte ptr [rax]
    cmp r8d, 0xcb
    jbe .Lsimple_kind
    sub r8d, 0xe4
    cmp r8d, 5
    jbe .Lsimple_kind
    cmp r8d, -2
    jne .Lcomplex
    lea r8, [rax+2]
    cmp r8, rsi
    jae .Lcomplex
    cmp byte ptr [rax+1], 0x80
    jne .Lcomplex
    cmp byte ptr [rax+2], 0x90   /* U+2010..203F or malformed */
    jb .Lcomplex
.Lsimple_kind:
    lea r8, [rdi+1]              /* One source byte means ASCII here. */
    cmp rax, r8
    je .Lascii
.Lsimple_ret:
    ret

.Lcomplex:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov r13, rsi
    mov dword ptr [rsp], 0       /* utf8proc UAX #29 state, reset at break */
    call .Ldecode
    mov r12, rax
    mov r14d, edx
    xor r15d, r15d
    xor ebx, ebx
    cmp edx, 32
    jbe .Lspace
    cmp edx, 127
    jb .Lwidth
    je .Lspace
    /* C1 replacements occupy the same two source bytes as NBSP. */
    cmp edx, 0xa0
    jbe .Lnbsp
    cmp edx, 0x202f
    je .Lnbsp
    mov edi, edx
    call g_unichar_isspace@PLT
    test eax, eax
    jz .Lwidth
.Lspace:
    mov ebx, 1
    jmp .Lwidth
.Lnbsp:
    mov ebx, 2
.Lwidth:
    /* A combining sequence / syllable or joined family occupies a single
     * glyph box. Use the widest component, not the sum of ZWJ components. */
    cmp r15d, 2
    je .Llookahead
    mov edi, r14d
    mov eax, 1
    cmp edi, 0xa0                  /* ASCII + replacement controls */
    jb .Lmax
    /* Same packed charwidth as utf8proc_charwidth, but retain GCB.
     * After non-ASCII, only Prepend can join an ASCII scalar. This
     * also holds at the end of a combining sequence: no ASCII right
     * operand is Indic Consonant, EP, Hangul, RI, Extend or ZWJ. */
    call utf8proc_get_property@PLT
    movzx ecx, byte ptr [rax+U8_BOUNDCLASS]
    movzx eax, byte ptr [rax+U8_FLAGS]
    shr eax, 4
    and eax, 3
    cmp eax, r15d
    cmova r15d, eax
    cmp r12, r13
    jae .Lfinish_cluster
    cmp byte ptr [r12], 0
    js .Lread_next
    and ecx, 63
    cmp ecx, U8_PREPEND
    jne .Lfinish_cluster
    jmp .Llookahead
.Lmax:
    cmp eax, r15d
    cmova r15d, eax
.Llookahead:
    cmp r12, r13
    jae .Lfinish_cluster
    cmp byte ptr [r12], 0
    je .Lfinish_cluster
.Lread_next:
    mov rdi, r12
    mov rsi, r13
    call .Ldecode
    mov [rsp+8], rax
    mov [rsp+4], edx
    mov edi, r14d
    mov esi, edx
    mov rdx, rsp
    call utf8proc_grapheme_break_stateful@PLT
    test al, al
    jnz .Lfinish_cluster
    mov r12, [rsp+8]
    mov eax, [rsp+4]
    xor ebx, ebx
    /* Paired regional indicators, emoji presentation and keycaps. */
    lea ecx, [rax-0x1f1e6]
    cmp ecx, 25
    ja .Lmaybe_selector
    lea ecx, [r14-0x1f1e6]
    cmp ecx, 25
    jbe .Lwide
.Lmaybe_selector:
    cmp eax, 0x20e3
    je .Lkeycap
    cmp eax, 0xfe0f
    jne .Laccept
    cmp r14d, 0xa9
    jb .Lkeycap
    cmp r15d, 2
    je .Laccept
    /* An arbitrary combining mark / letter followed by VS16 is not
     * an emoji. In particular, a stack of selectors still has width 0. */
    mov edi, r14d
    call utf8proc_get_property@PLT
    movzx edx, byte ptr [rax+U8_BOUNDCLASS]
    and edx, 63
    mov eax, [rsp+4]
    cmp edx, U8_EXTENDED_PICTOGRAPHIC
    je .Lwide
    jmp .Laccept
.Lkeycap:
    cmp r14d, '#'
    je .Lwide
    cmp r14d, '*'
    je .Lwide
    lea ecx, [r14-48]
    cmp ecx, 9
    ja .Laccept
.Lwide:
    mov r15d, 2
.Laccept:
    mov r14d, eax
    jmp .Lwidth
.Lfinish_cluster:
    mov rax, r12
    mov edx, r15d
    mov ecx, ebx
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

.globl next_cluster
.type next_cluster,@function
next_cluster:
    xor eax, eax
    test rdi, rdi
    jz .Lnext_ret
    test esi, esi
    js .Lnext_ret
    mov eax, esi
    cmp byte ptr [rdi+rax], 0
    je .Lnext_ret
    push rdi
    add rdi, rax
    mov rsi, -1
    call .Lcluster
    pop rdi
    sub rax, rdi
.Lnext_ret:
    ret
.size next_cluster, .-next_cluster

/* Reverse traversal: find the nearest *stateless* boundary before end.
 * In case of malformed input, don't back up past the start or swallow
 * unrelated bytes preceding an invalid continuation. */
.Lsimple_start:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    mov ebx, -1
.Lback:
    lea r14, [r13-1]
    mov ecx, 3
.Lback_more:
    cmp r14, r12
    jbe .Lback_decode
    movzx eax, byte ptr [r14]
    and al, 0xc0
    cmp al, 0x80
    jne .Lback_decode
    dec r14
    dec ecx
    jnz .Lback_more
.Lback_decode:
    mov rdi, r14
    mov rsi, r13
    call .Ldecode
    cmp rax, r13
    je .Lback_valid
    lea r14, [r13-1]
    mov edx, 0xfffd
.Lback_valid:
    mov r15d, edx
    cmp ebx, -1
    je .Lback_take
    mov edi, edx
    mov esi, ebx
    call utf8proc_grapheme_break@PLT
    test al, al
    jnz .Lback_done
.Lback_take:
    mov r13, r14
    mov ebx, r15d
    cmp r13, r12
    ja .Lback
.Lback_done:
    mov rax, r13
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

.globl prev_cluster
.type prev_cluster,@function
prev_cluster:
.Lprev:
    xor eax, eax
    test rdi, rdi
    jz .Lprev_ret
    test esi, esi
    jle .Lprev_ret
    lea eax, [rsi-1]
    test eax, eax
    jz .Lprev_ret
    cmp byte ptr [rdi+rax], 0
    js .Lprev_complex
    cmp byte ptr [rdi+rax-1], 0
    js .Lprev_complex
    cmp word ptr [rdi+rax-1], 0x0a0d
    jne .Lprev_ret
    dec eax
.Lprev_ret:
    ret
.Lprev_complex:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov esi, esi
    lea r13, [rdi+rsi]
    mov rsi, r13
    call .Lsimple_start
    mov r14, rax
    /* A run of regional indicators has hidden pair boundaries. Replay
     * just that local run, not the prefix of the paragraph. */
    mov rbx, rax
.Lrecover:
    mov rdi, rbx
    mov rsi, r13
    call .Lcluster
    cmp rax, r13
    jae .Lrecovered
    mov rbx, rax
    jmp .Lrecover
.Lrecovered:
    cmp rbx, r14
    jne .Lprev_done
    /* Conversely a stateless break may split a pictographic ZWJ sequence
     * or Indic conjunct. The preceding simple segment supplies its local
     * context. Check one join at a time, bounding replay at the first
     * scalar on the right, so even very long ZWJ chains stay linear. */
.Lcheck_join:
    cmp rbx, r12
    jbe .Lprev_done
    cmp byte ptr [rbx], 0
    jns .Lprev_done
    cmp byte ptr [rbx-1], 0
    jns .Lprev_done
    mov rdi, r12
    mov rsi, rbx
    call .Lsimple_start
    mov r15, rax
    mov rdi, rbx
    mov rsi, r13
    call .Ldecode
    mov rdi, r15
    mov rsi, rax
    call .Lcluster
    cmp rax, rbx
    jb .Lhidden_pair
    je .Lprev_done
    mov rbx, r15
    jmp .Lcheck_join
.Lhidden_pair:
    /* A flag run before a possible join. Resume from the first real
     * pair boundary and let the stateful scanner settle the suffix. */
    mov r14, r15
    mov rbx, rax
    jmp .Lrecover
.Lprev_done:
    mov rax, rbx
    sub rax, r12
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size prev_cluster, .-prev_cluster

.globl cells
.type cells,@function
cells:
    mov rsi, -1
    jmp .Lcount
.size cells, .-cells

.globl cells_n
.type cells_n,@function
cells_n:
    cmp esi, 1
    jl .Lzero
    je .Lmeasure_byte
    mov esi, esi
    add rsi, rdi
.Lcount:
    mov edx, -1
    jmp .Lmeasure
.Lmeasure_byte:
    /* A lone non-ASCII byte is an invalid scalar, also one cell. */
    xor eax, eax
    test rdi, rdi
    jz .Lbyte_ret
    cmp byte ptr [rdi], 0
    setne al
.Lbyte_ret:
    ret
.size cells_n, .-cells_n

.globl fit_bytes
.type fit_bytes,@function
fit_bytes:
    test esi, esi
    jle .Lzero
    mov edx, esi
    mov rsi, -1
.Lmeasure:
    test rdi, rdi
    jz .Lzero
    mov r8, rdi                    /* original pointer */
    mov r9d, edx                   /* original cell budget (-1 = counting) */
/* Scan an ASCII prefix with one signed compare per byte. There is no
 * padding requirement, even in cells_n with a bound past the first NUL.
 * CRLF costs two cells, but a fit ending between the pair must back off.
 * Defer the final ASCII byte before any high byte to the UAX scanner.
 * edx holds the remaining budget at rdi (for counting, -1 minus the
 * number of cells already seen, modulo 2^32). rax scans ahead of rdi
 * only until the end bound, NUL, high byte or end of the budget. */
.Lmeasure_loop:
    mov rax, rdi
    mov r10, rsi
    cmp r9d, -1
    je .Lmeasure_end
    lea rcx, [rdi+rdx]
    cmp rcx, rsi
    cmovb r10, rcx
.Lmeasure_end:
    lea r11, [r10-8]
    cmp rax, r11
    ja .Lmeasure_tail
    .p2align 4
.Lmeasure_8:
    cmp byte ptr [rax], 0
    jle .Lstop
    cmp byte ptr [rax+1], 0
    jle .Lstop1
    cmp byte ptr [rax+2], 0
    jle .Lstop2
    cmp byte ptr [rax+3], 0
    jle .Lstop3
    cmp byte ptr [rax+4], 0
    jle .Lstop4
    cmp byte ptr [rax+5], 0
    jle .Lstop5
    cmp byte ptr [rax+6], 0
    jle .Lstop6
    cmp byte ptr [rax+7], 0
    jle .Lstop7
    add rax, 8
    cmp rax, r11
    jbe .Lmeasure_8
.Lmeasure_tail:
    cmp rax, r10
    jae .Lmeasure_limit
    cmp byte ptr [rax], 0
    jle .Lstop
    inc rax
    jmp .Lmeasure_tail
.Lstop7:
    add rax, 4
.Lstop3:
    add rax, 2
.Lstop1:
    inc rax
    jmp .Lstop
.Lstop6:
    add rax, 4
.Lstop2:
    add rax, 2
    jmp .Lstop
.Lstop5:
    inc rax
.Lstop4:
    add rax, 4
.Lstop:
    cmp byte ptr [rax], 0
    jne .Lmeasure_complex
.Lmeasured:
    cmp r9d, -1
    jne .Lfit_done
    sub rax, rdi
    sub eax, edx
    dec eax
    ret
.Lmeasure_limit:
    cmp rax, rsi
    jae .Lmeasured
    cmp byte ptr [rax], 0
    js .Lmeasure_complex
    cmp byte ptr [rax], 10
    jne .Lfit_done
    cmp rax, rdi
    je .Lfit_done
    cmp byte ptr [rax-1], 13
    jne .Lfit_done
    dec rax
.Lfit_done:
    sub eax, r8d
    ret
.Lmeasure_complex:
    cmp rax, rdi
    je .Lmeasure_cluster
    dec rax
    add edx, edi
    sub edx, eax
    mov rdi, rax
.Lmeasure_cluster:
    push rdi
    push rsi
    push rdx
    push r8
    push r9
    call .Lcluster
    pop r9
    pop r8
    mov ecx, edx
    pop rdx
    pop rsi
    pop rdi
    sub edx, ecx
    jnc .Lcluster_fits
    cmp r9d, -1
    je .Lcluster_fits
    mov rax, rdi
    jmp .Lfit_done
.Lcluster_fits:
    mov rdi, rax
    jmp .Lmeasure_loop
.Lzero:
    xor eax, eax
    ret
.size fit_bytes, .-fit_bytes

/* Pages consist of whole logical rows. Clamp stale indices and always
 * advance on a turn, even if resizing has made the first image too tall. */
.globl visible_end
.type visible_end,@function
visible_end:
.Lvisible:
    test rdi, rdi
    jz .Lzero
    mov ecx, [rdi+PA_LEN]
    mov r8, [rdi+PA_DATA]
    mov eax, esi
    cmp eax, ecx
    cmova eax, ecx
    mov r9d, 1
    test edx, edx
    cmovle edx, r9d
.Lvisible_loop:
    cmp eax, ecx
    jae .Lvisible_ret
    mov r10, [r8+rax*8]
    mov r10d, [r10+L_HEIGHT]
    test r10d, r10d
    cmovz r10d, r9d
    sub edx, r10d
    jb .Lvisible_ret
    inc eax
    jmp .Lvisible_loop
.Lvisible_ret:
    ret
.size visible_end, .-visible_end

.globl next_page
.type next_page,@function
next_page:
    test rdi, rdi
    jz .Lzero
    sub rsp, 8
    call .Lvisible                 /* also returns ecx=len, r8=data; preserves esi */
    add rsp, 8
    cmp eax, ecx
    jae .Lturn_done
    cmp eax, esi
    jne .Lskip_gaps
    inc eax
.Lskip_gaps:
    cmp eax, ecx
    jae .Lturn_done
    mov rdx, [r8+rax*8]
    cmp dword ptr [rdx+L_FIG], -2
    jne .Lturn_done
    inc eax
    jmp .Lskip_gaps
.Lturn_done:
    ret
.size next_page, .-next_page

/* Upper bound on (block, byte), then correct for leading whitespace and
 * inter-paragraph gaps. A spacer shares the next real line's anchor. */
.globl line_at
.type line_at,@function
line_at:
    test rdi, rdi
    jz .Lzero
    test rsi, rsi
    jz .Lzero
    mov r8d, [rsi+P_BLOCK]
    mov r9d, [rsi+P_OFF]
    mov ecx, [rdi+PA_LEN]
    mov rdi, [rdi+PA_DATA]
    mov r10d, ecx
    xor eax, eax
.Lbisect:
    cmp eax, ecx
    jae .Lfound
    lea edx, [rax+rcx]
    shr edx, 1
    mov rsi, [rdi+rdx*8]
    cmp [rsi+L_BLOCK], r8d
    jb .Llower
    ja .Lupper
    cmp [rsi+L_FROM], r9d
    jbe .Llower
.Lupper:
    mov ecx, edx
    jmp .Lbisect
.Llower:
    lea eax, [rdx+1]
    jmp .Lbisect
.Lfound:
    test eax, eax
    jz .Lfound_ret
    cmp eax, r10d
    jae .Lbefore
    mov rsi, [rdi+rax*8]
    cmp [rsi+L_BLOCK], r8d
    jne .Lbefore
    mov rsi, [rdi+rax*8-8]
    cmp [rsi+L_BLOCK], r8d
    jne .Lfound_ret
    cmp dword ptr [rsi+L_FIG], -2
    je .Lfound_ret
.Lbefore:
    dec eax
.Lfound_ret:
    ret
.size line_at, .-line_at

/* Reentrant layout context, addressed through rbp by the following private
 * helpers. Auxiliary memory is one int per block, independent of text size. */
.equ FL_LINES,    0
.equ FL_WIDTH,    8
.equ FL_HEIGHT,  12
.equ FL_INDENT,  16
.equ FL_GAP,     20
.equ FL_LEAD,    24
.equ FL_NATIVE,  28
.equ FL_TEXT,    32
.equ FL_BLOCK,   36

/* Append one owned line (eax=from, edx=to, ecx=indent, edi=height, esi=fig).
 * Text stays in the chapter, so marks and style ranges need no translation. */
.Lappend:
    sub rsp, 24
    mov r8d, [rbp+FL_BLOCK]
    mov [rsp+L_BLOCK], r8d
    mov [rsp+L_FROM], eax
    mov [rsp+L_TO], edx
    mov [rsp+L_INDENT], ecx
    mov [rsp+L_HEIGHT], edi
    mov [rsp+L_FIG], esi
    mov edi, L_SIZE
    call g_malloc@PLT
    movdqu xmm0, [rsp]
    mov rdx, [rsp+16]
    movdqu [rax], xmm0
    mov [rax+16], rdx
    add rsp, 24
    mov rdi, [rbp+FL_LINES]
    mov rsi, rax
    jmp g_ptr_array_add@PLT

/* edi spacer rows, anchored at esi in the incoming paragraph. */
.Lgaps:
    test edi, edi
    jz .Lgaps_done
    mov rax, [rbp+FL_LINES]
    cmp dword ptr [rax+PA_LEN], 0
    je .Lgaps_done
    push rbx
    push r12
    sub rsp, 8
    mov ebx, edi
    mov r12d, esi
.Lgap_loop:
    mov eax, r12d
    mov edx, eax
    xor ecx, ecx
    mov edi, 1
    mov esi, -2
    call .Lappend
    dec ebx
    jnz .Lgap_loop
    add rsp, 8
    pop r12
    pop rbx
.Lgaps_done:
    ret

/* Wrap one paragraph (rdi=text, esi=first-line indent). r12 is the base,
 * rbx the trimmed limit, r15 the line start, r13 the scanning cursor, r14d
 * the occupied cells. Keep the last run of spaces, not a copy of the word.
 * Each word can be examined at most twice, even with very narrow widths. */
.equ WR_BREAK,  0
.equ WR_NEXT,   8
.equ WR_INSET, 16
.Lwrap:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 32
    mov [rsp+WR_INSET], esi
    mov r12, rdi
    mov r13, rdi
    call strlen@PLT
    lea rbx, [r12+rax]
.Ltrim_left:
    cmp r13, rbx
    jae .Lwrap_done
    mov rdi, r13
    mov rsi, rbx
    call .Lcluster
    test ecx, ecx
    jz .Ltrim_right
    mov dword ptr [rsp+WR_INSET], 0
    mov r13, rax
    jmp .Ltrim_left
.Ltrim_right:
    movzx eax, byte ptr [rbx-1]
    sub eax, 33
    cmp eax, 93                   /* printable ASCII except space */
    jbe .Lparagraph
    mov rdi, r12
    mov rsi, rbx
    sub rsi, r12
    call .Lprev
    lea r15, [r12+rax]
    mov rdi, r15
    mov rsi, rbx
    call .Lcluster
    test ecx, ecx
    jz .Lparagraph
    mov rbx, r15
    cmp rbx, r13
    ja .Ltrim_right
    jmp .Lwrap_done
.Lparagraph:
    mov dword ptr [rbp+FL_TEXT], 1
    mov eax, [rbp+FL_GAP]
    xor esi, esi
    jmp .Lbefore_line
.Lcontinuation:
    mov dword ptr [rsp+WR_INSET], 0
    mov eax, [rbp+FL_LEAD]
    mov rsi, r13
    sub rsi, r12
.Lbefore_line:
    mov edi, eax
    call .Lgaps
    mov r15, r13
    mov r14d, [rsp+WR_INSET]
    mov qword ptr [rsp+WR_NEXT], 0
.Lscan_row:
    cmp r13, rbx
    jae .Lhard_break
    /* This paragraph is already length-bounded. Keep the final lane
     * for lookahead: stop one byte *before* the first high byte. Each
     * consumed ASCII byte costs one cell; CRLF may straddle two batches,
     * but both halves are spaces and a break is only taken on content.
     * No batch may cross the cell limit. Beyond it, spaces still extend
     * the break as usual until the first overflowing content cluster. */
    lea rax, [r13+16]
    cmp rax, rbx
    ja .Lscan_single
    mov edx, [rbp+FL_WIDTH]
    sub edx, r14d
    jbe .Lscan_single
    movdqu xmm0, [r13]
    pmovmskb eax, xmm0
    test al, 3
    jnz .Lscan_single
    or eax, 0x10000
    bsf ecx, eax
    dec ecx
    cmp ecx, edx
    cmova ecx, edx
    /* Signed (byte + 1) < 34 selects <=32 and DEL among ASCII. */
    paddb xmm0, [rip+.Ladd_one]
    movdqa xmm1, [rip+.Lbelow]
    pcmpgtb xmm1, xmm0
    pmovmskb r8d, xmm1
    mov eax, -1
    shl eax, cl
    not eax
    and r8d, eax
    lea rax, [r13+rcx]
    add r14d, ecx
    test r8d, r8d
    jz .Ladvance
    /* Last set bit ends the final run. Find the last zero preceding
     * it, or merge a run starting at lane zero with the prior batch. */
    bsr ecx, r8d
    lea r9, [r13+rcx+1]
    mov edx, -1
    shl edx, cl
    or edx, r8d
    not edx
    bsr edx, edx
    jz .Lstarts_space
    lea rdx, [r13+rdx+1]
    mov [rsp+WR_BREAK], rdx
    jmp .Lsave_space
.Lstarts_space:
    cmp [rsp+WR_NEXT], r13
    je .Lsave_space
    mov [rsp+WR_BREAK], r13
.Lsave_space:
    mov [rsp+WR_NEXT], r9
    jmp .Ladvance
.Lscan_single:
    mov rdi, r13
    mov rsi, rbx
    call .Lcluster
    add r14d, edx
    cmp ecx, 1
    je .Lspace_run
    cmp r14d, [rbp+FL_WIDTH]
    jbe .Ladvance
    cmp r13, r15                  /* always consume at least one grapheme */
    je .Ladvance
    cmp qword ptr [rsp+WR_NEXT], 0
    je .Lhard_break
    mov rax, [rsp+WR_BREAK]
    mov r13, [rsp+WR_NEXT]
    jmp .Lemit_row
.Lspace_run:
    cmp [rsp+WR_NEXT], r13
    je .Lmore_spaces
    mov [rsp+WR_BREAK], r13
.Lmore_spaces:
    mov [rsp+WR_NEXT], rax
.Ladvance:
    mov r13, rax
    jmp .Lscan_row
.Lhard_break:
    mov rax, r13
.Lemit_row:
    mov rdx, rax
    sub rdx, r12
    mov rax, r15
    sub rax, r12
    mov ecx, [rsp+WR_INSET]
    mov edi, 1
    mov esi, -1
    call .Lappend
    cmp r13, rbx
    jb .Lcontinuation
.Lwrap_done:
    add rsp, 32
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* rdi=Figure*. Native plates occupy ceil(cols*h / (2*w)) rows, with
 * cols=min(viewport, ceil(w/10)). 64-bit integer arithmetic also covers
 * UINT32_MAX dimensions. Missing sizes and non-native captions use one row. */
.Lfigure_height:
    cmp dword ptr [rbp+FL_NATIVE], 0
    je .Lone
    mov esi, [rdi+F_W]
    test esi, esi
    jz .Lone
    mov edi, [rdi+F_H]
    test edi, edi
    jz .Lone
    lea rax, [rsi+9]
    xor edx, edx
    mov ecx, 10
    div rcx
    cmp eax, [rbp+FL_WIDTH]
    cmova eax, [rbp+FL_WIDTH]
    imul rax, rdi
    add rsi, rsi
    lea rax, [rax+rsi-1]
    xor edx, edx
    div rsi
    cmp rax, 0x7fffffff
    ja .Lfull_height
    cmp eax, [rbp+FL_HEIGHT]
    jbe .Lsize_done
.Lfull_height:
    mov eax, [rbp+FL_HEIGHT]
.Lsize_done:
    ret
.Lone:
    mov eax, 1
    ret

.globl layout
.type layout,@function
layout:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 40
    mov rbp, rsp
    mov r12, rdi
    mov eax, 1
    test esi, esi
    cmovle esi, eax
    test edx, edx
    cmovle edx, eax
    mov [rbp+FL_WIDTH], esi
    mov [rbp+FL_HEIGHT], edx
    mov [rbp+FL_NATIVE], r8d
    mov dword ptr [rbp+FL_TEXT], 0
    mov dword ptr [rbp+FL_BLOCK], 0
    /* Leave room for a wide first glyph, cap damaged or stale prefs. */
    xor edx, edx
    test rcx, rcx
    jz .Ldefaults
    cmp dword ptr [rcx+T_LEAD], 2
    setae dl
    mov eax, 3
    cmp eax, [rcx+T_GAP]
    cmova eax, [rcx+T_GAP]
    sub esi, 2
    mov edi, 0
    cmovl esi, edi
    mov edi, 8
    cmp esi, edi
    cmova esi, edi
    cmp esi, [rcx+T_INDENT]
    cmova esi, [rcx+T_INDENT]
    jmp .Lconfigured
.Ldefaults:
    xor esi, esi
.Lconfigured:
    mov [rbp+FL_GAP], eax
    mov [rbp+FL_INDENT], esi
    mov [rbp+FL_LEAD], edx
    mov rdi, [rip+g_free@GOTPCREL]
    call g_ptr_array_new_with_free_func@PLT
    mov [rbp+FL_LINES], rax
    test r12, r12
    jz .Lsentinel
    mov r13, [r12+C_BLOCKS]
    test r13, r13
    jz .Lsentinel
    mov edi, [r13+PA_LEN]
    test edi, edi
    jz .Lsentinel
    mov esi, 4
    call g_malloc0_n@PLT
    mov rbx, rax
    /* Build the block index once: 0 prose, -1 heading, positive figure
     * index + 1. No requirement on the order of inline style spans. */
    mov rdi, [r12+C_STYLES]
    test rdi, rdi
    jz .Lfigures
    mov rsi, [rdi+PA_DATA]
    xor ecx, ecx
.Lstyle_loop:
    cmp ecx, [rdi+PA_LEN]
    jae .Lfigures
    mov rax, [rsi+rcx*8]
    inc ecx
    test dword ptr [rax+S_FLAGS], 4
    jz .Lstyle_loop
    mov eax, [rax+S_BLOCK]
    cmp eax, [r13+PA_LEN]
    jae .Lstyle_loop
    mov dword ptr [rbx+rax*4], -1
    jmp .Lstyle_loop
.Lfigures:
    mov rdi, [r12+C_FIGS]
    test rdi, rdi
    jz .Lparagraphs
    mov rsi, [rdi+PA_DATA]
    xor ecx, ecx
.Lfig_loop:
    cmp ecx, [rdi+PA_LEN]
    jae .Lparagraphs
    mov rax, [rsi+rcx*8]
    inc ecx
    mov eax, [rax+F_BLOCK]
    cmp eax, [r13+PA_LEN]
    jae .Lfig_loop
    mov [rbx+rax*4], ecx
    jmp .Lfig_loop
.Lparagraphs:
    xor r14d, r14d
.Lblock_loop:
    mov [rbp+FL_BLOCK], r14d
    mov rax, [r13+PA_DATA]
    mov rdi, [rax+r14*8]
    mov r15d, [rbx+r14*4]
    test r15d, r15d
    jg .Lpicture
    mov esi, [rbp+FL_INDENT]
    jz .Lprose
    xor esi, esi
.Lprose:
    call .Lwrap
    jmp .Lnext_block
.Lpicture:
    dec r15d
    mov edi, [rbp+FL_GAP]
    xor esi, esi
    call .Lgaps
    mov rax, [r12+C_FIGS]
    mov rax, [rax+PA_DATA]
    mov rdi, [rax+r15*8]
    call .Lfigure_height
    mov [rbx+r14*4], eax         /* this block's index is no longer needed */
    mov rax, [r13+PA_DATA]
    mov rdi, [rax+r14*8]
    call strlen@PLT
    mov edx, eax
    xor eax, eax
    xor ecx, ecx
    mov edi, [rbx+r14*4]
    mov esi, r15d
    call .Lappend
.Lnext_block:
    inc r14d
    cmp r14d, [r13+PA_LEN]
    jb .Lblock_loop
    mov rdi, rbx
    call g_free@PLT
    mov rax, [rbp+FL_LINES]
    cmp dword ptr [rax+PA_LEN], 0
    je .Lsentinel
    /* Mixed chapters reserve a third of the viewport for text. Test the
     * emitted rows, not the number of blocks: blank blocks don't count. */
    cmp dword ptr [rbp+FL_TEXT], 0
    je .Llayout_done
    cmp dword ptr [rbp+FL_NATIVE], 0
    je .Llayout_done
    mov rdi, [r12+C_FIGS]
    test rdi, rdi
    jz .Llayout_done
    cmp dword ptr [rdi+PA_LEN], 0
    je .Llayout_done
    mov eax, [rbp+FL_HEIGHT]
    add eax, eax
    xor edx, edx
    mov ecx, 3
    div ecx
    test eax, eax
    mov edx, 1
    cmovz eax, edx
    mov rdi, [rbp+FL_LINES]
    mov ecx, [rdi+PA_LEN]
    mov rdi, [rdi+PA_DATA]
.Lcap_height:
    dec ecx
    mov rsi, [rdi+rcx*8]
    cmp [rsi+L_HEIGHT], eax
    jbe .Lcap_next
    mov [rsi+L_HEIGHT], eax
.Lcap_next:
    test ecx, ecx
    jnz .Lcap_height
    jmp .Llayout_done
.Lsentinel:
    mov dword ptr [rbp+FL_BLOCK], 0
    xor eax, eax
    xor edx, edx
    xor ecx, ecx
    mov edi, 1
    mov esi, -2
    call .Lappend
.Llayout_done:
    mov rax, [rbp+FL_LINES]
    add rsp, 40
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.size layout, .-layout

.section .rodata
.balign 16
.Ladd_one: .fill 16,1,1
.Lbelow:   .fill 16,1,34
