/* Private PCRE2-8 literal ABI for the reader. No regex syntax or backtracking.
 * Compile the literal into KMP entries {folded scalar, proper border length}.
 * All match state is per call; byte offsets always index the original subject.
 */
.intel_syntax noprefix

.equ LITERAL,        0x02000000
.equ UTF,            0x00080000
.equ CASELESS,       0x00000008
.equ ANCHORED,       0x80000000
.equ NO_UTF_CHECK,   0x40000000
.equ ENDANCHORED,    0x20000000
.equ MATCH_FLAGS,    ANCHORED | NO_UTF_CHECK | ENDANCHORED
.equ PATTERN_LIMIT,  32764              /* reader edit buffer: 8192 bytes */

/* Immutable code object in r14. Entry and index sizes are independent of
 * the 64-bit subject lengths and return offsets. */
.equ COUNT,          0
.equ FLAGS,          4
.equ KEY,            8
.equ BORDER,         12

.text
/* Non-ASCII UTF-8: first byte in eax, r12 < r13 (next byte, end).
 * Advance r12 only on success; return a scalar or a PCRE2_ERROR_UTF8_ERRn.
 * Check truncation before continuations, then check the scalar range. */
.type .Ldecode,@function
.Ldecode:
    cmp eax,0xc0
    jb .Lunexpected
    cmp eax,0xe0
    jb .Ltwo
    cmp eax,0xf0
    jb .Lthree
    cmp eax,0xf8
    jae .Lillegal
    and eax,7
    mov r8d,4
    jmp .Lwidth
.Lthree:
    and eax,15
    mov r8d,3
    jmp .Lwidth
.Ltwo:
    and eax,31
    mov r8d,2
.Lwidth:
    mov rcx,r13
    sub rcx,r12
    sub rcx,r8
    jb .Ltruncated
    mov edx,1
.Ltail:
    movzx ecx,byte ptr [r12+rdx]
    sub ecx,0x80
    cmp ecx,64
    jae .Lbad_tail
    shl eax,6
    or eax,ecx
    inc edx
    cmp edx,r8d
    jb .Ltail
    cmp edx,3
    jb .Lrange2
    ja .Lrange4
    cmp eax,0x800
    jb .Loverlong
    lea ecx,[rax-0xd800]
    cmp ecx,0x800
    jb .Lsurrogate
    jmp .Lscalar
.Lrange2:
    cmp eax,0x80
    jb .Loverlong
    jmp .Lscalar
.Lrange4:
    cmp eax,0x10000
    jb .Loverlong
    cmp eax,0x10ffff
    ja .Ltoo_high
.Lscalar:
    add r12,rdx
    ret
.Lunexpected:
    mov eax,-22
    ret
.Lillegal:
    cmp eax,0xfc
    jb .Lfive
    cmp eax,0xfe
    jb .Lsix
    mov eax,-23
    ret
.Lfive:
    mov eax,-13
    ret
.Lsix:
    mov eax,-14
    ret
.Ltruncated:
    lea eax,[rcx-2]
    ret
.Lbad_tail:
    mov eax,-7
    sub eax,edx
    ret
.Loverlong:
    mov eax,-15
    sub eax,edx
    ret
.Lsurrogate:
    mov eax,-16
    ret
.Ltoo_high:
    mov eax,-15
    ret
.size .Ldecode,.-.Ldecode

/* Decode one character. Simple folding never expands one scalar into many.
 * The fast ASCII path and ICU use the same locale-independent keys. */
.macro next_key error
    movzx eax,byte ptr [r12]
    test al,al
    js .Lunicode\@
    inc r12
    test byte ptr [r14+FLAGS],CASELESS
    jz .Lkey_done\@
    lea edx,[rax-'A']
    lea ecx,[rax+32]
    cmp edx,26
    cmovb eax,ecx
    jmp .Lkey_done\@
.Lunicode\@:
    call .Ldecode
    test eax,eax
    js \error
    test byte ptr [r14+FLAGS],CASELESS
    jz .Lkey_done\@
    mov edi,eax
    xor esi,esi
    call u_foldCase_78@PLT
.Lkey_done\@:
.endm

/* code *compile(bytes, length, options, int *err, size_t *offset, NULL) */
.globl pcre2_compile_8
.type pcre2_compile_8,@function
pcre2_compile_8:
    test r8,r8
    jz .Lno_offset
    mov qword ptr [r8],0
    test rcx,rcx
    jz .Lno_error
    mov dword ptr [rcx],116             /* NULL_PATTERN */
    test rdi,rdi
    jnz .Loptions
    test rsi,rsi                       /* NULL with zero length is empty */
    jnz .Lno_error
.Loptions:
    mov dword ptr [rcx],117             /* BAD_OPTIONS */
    test r9,r9
    jnz .Lno_error
    test edx,LITERAL
    jz .Lno_error
    mov dword ptr [rcx],192             /* BAD_LITERAL_OPTIONS */
    mov eax,edx
    and eax,0xffffffff ^ (MATCH_FLAGS | CASELESS)
    cmp eax,LITERAL | UTF
    jne .Lno_error
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,24
    mov [rsp],rcx
    mov [rsp+8],r8
    mov [rsp+16],edx
    mov rbp,rdi
    mov r12,rdi
    cmp rsi,-1
    jne .Lpat_length
    mov esi,PATTERN_LIMIT+1
    call strnlen@PLT
    mov rsi,rax
.Lpat_length:
    mov eax,120                        /* PATTERN_TOO_LARGE */
    cmp rsi,PATTERN_LIMIT
    ja .Lcompile_fail
    mov r13,rbp
    add r13,rsi
    jc .Lcompile_fail
    lea rdi,[rsi*8+KEY]                /* at most one entry per byte */
    call malloc@PLT
    mov r14,rax
    mov eax,121                        /* HEAP_FAILED */
    test r14,r14
    jz .Lcompile_fail
    mov eax,[rsp+16]
    mov [r14+FLAGS],eax
    xor r15d,r15d                      /* entries written */
    xor ebx,ebx                        /* border of current prefix */
.Lcompile_next:
    cmp r12,r13
    je .Lcompiled
    next_key .Lbad_pattern
    mov [r14+r15*8+KEY],eax
    test r15d,r15d
    jz .Lstore_border
.Lborder:
    cmp eax,[r14+rbx*8+KEY]
    je .Lextend_border
    test ebx,ebx
    jz .Lstore_border
    mov ebx,[r14+rbx*8+BORDER-8]
    jmp .Lborder
.Lextend_border:
    inc ebx
.Lstore_border:
    mov [r14+r15*8+BORDER],ebx
    inc r15d
    jmp .Lcompile_next
.Lcompiled:
    mov [r14+COUNT],r15d
    mov rcx,[rsp]
    mov dword ptr [rcx],100
    mov rax,r14
    jmp .Lcompile_return
.Lbad_pattern:
    sub r12,rbp
    mov rcx,[rsp+8]
    mov [rcx],r12
    mov ebx,eax
    mov rdi,r14
    call free@PLT
    mov eax,ebx
.Lcompile_fail:
    mov rcx,[rsp]
    mov [rcx],eax
    xor eax,eax
.Lcompile_return:
    add rsp,24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.Lno_offset:
    test rcx,rcx
    jz .Lno_error
    mov dword ptr [rcx],220             /* NULL_ERROROFFSET */
.Lno_error:
    xor eax,eax
    ret
.size pcre2_compile_8,.-pcre2_compile_8

/* int match(code, subject, length, start, options, data, NULL) */
.globl pcre2_match_8
.type pcre2_match_8,@function
pcre2_match_8:
    mov eax,-51                         /* NULL */
    test rdi,rdi
    jz .Linvalid_arg
    test r9,r9
    jz .Linvalid_arg
    test rsi,rsi
    jnz .Lmatch_flags
    test rdx,rdx
    jnz .Linvalid_arg
.Lmatch_flags:
    mov eax,-34                         /* BADOPTION */
    cmp qword ptr [rsp+8],0
    jne .Linvalid_arg
    test r8d,0xffffffff ^ MATCH_FLAGS
    jnz .Linvalid_arg
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,8
    mov rbp,r9                          /* ovector */
    mov rbx,rsi                         /* original subject */
    mov r14,rdi
    mov r12,rcx                         /* start byte offset */
    mov eax,[r14+FLAGS]
    and eax,ANCHORED | ENDANCHORED      /* compile NO_UTF_CHECK is local */
    or eax,r8d
    mov [rsp],eax
    cmp rdx,-1
    jne .Lsub_length
    mov rdi,rbx
    call strlen@PLT
    mov rdx,rax
.Lsub_length:
    mov eax,-33                         /* BADOFFSET */
    cmp r12,rdx
    ja .Lmatch_return
    mov r13,rbx
    add r13,rdx
    jc .Lmatch_return
    add r12,rbx
    cmp r12,r13
    je .Lscan_start
    cmp r12,rbx
    je .Lcheck_mode
    mov dl,[r12]
    and dl,0xc0
    mov eax,-36                         /* BADUTFOFFSET */
    cmp dl,0x80
    je .Lmatch_return
.Lcheck_mode:
    /* A checked call must reject a malformed suffix even after an early
     * match. search.S validates each block once, then sets NO_UTF_CHECK
     * to avoid rechecking the whole tail on every subsequent hit. */
    test dword ptr [rsp],NO_UTF_CHECK
    jnz .Lscan_start
    mov r15,r12
.Lvalidate:
    movzx eax,byte ptr [r12]
    test al,al
    js .Lvalidate_multibyte
    inc r12
    jmp .Lvalidate_next
.Lvalidate_multibyte:
    call .Ldecode
    test eax,eax
    js .Lmatch_return
.Lvalidate_next:
    cmp r12,r13
    jb .Lvalidate
    mov r12,r15
.Lscan_start:
    xor r15d,r15d                       /* length of matched prefix */
    cmp dword ptr [r14+COUNT],0
    je .Lempty
    test dword ptr [rsp],ANCHORED
    jnz .Lscan_next
.Lskip_ascii:
    /* KMP has no partial match: ASCII that cannot match the first
     * key can be skipped as a run. OR 32 is a *filter*, not a fold;
     * non-ASCII always goes through the full scalar path. */
    lea rax,[r12+16]
    cmp rax,r13
    ja .Lscan_next
    mov eax,[r14+KEY]
    or al,32
    movzx eax,al
    imul eax,eax,0x01010101
    movd xmm1,eax
    pshufd xmm1,xmm1,0
    mov eax,0x20202020
    movd xmm2,eax
    pshufd xmm2,xmm2,0
    cmp dword ptr [r14+COUNT],2
    jb .Lskip_vector
    mov eax,[r14+KEY+8]
    or al,32
    movzx eax,al
    imul eax,eax,0x01010101
    movd xmm3,eax
    pshufd xmm3,xmm3,0
.Lskip_pair:
    /* A mismatch at byte 2 also rejects an ASCII start. Keep the last
     * byte for the next load. Any high bit must go to the scalar path:
     * propagate it one lane back in case it begins the second key. */
    movdqu xmm0,[r12]
    pmovmskb eax,xmm0
    mov ecx,eax
    shr ecx,1
    or eax,ecx
    por xmm0,xmm2
    movdqa xmm4,xmm0
    pcmpeqb xmm0,xmm1
    pcmpeqb xmm4,xmm3
    psrldq xmm4,1
    pand xmm0,xmm4
    pmovmskb edx,xmm0
    or eax,edx
    jnz .Lskip_found
    add r12,15
    lea rax,[r12+16]
    cmp rax,r13
    jbe .Lskip_pair
    jmp .Lscan_next
.Lskip_vector:
    movdqu xmm0,[r12]
    pmovmskb eax,xmm0
    por xmm0,xmm2
    pcmpeqb xmm0,xmm1
    pmovmskb edx,xmm0
    or eax,edx
    jnz .Lskip_found
    add r12,16
    lea rax,[r12+16]
    cmp rax,r13
    jbe .Lskip_vector
    jmp .Lscan_next
.Lskip_found:
    bsf eax,eax
    add r12,rax
.Lscan_next:
    cmp r12,r13
    je .Lmiss
    next_key .Lmatch_return
.Lcompare:
    cmp eax,[r14+r15*8+KEY]
    je .Lextend
    test dword ptr [rsp],ANCHORED
    jnz .Lmiss
    test r15d,r15d
    jz .Lskip_ascii
    mov r15d,[r14+r15*8+BORDER-8]
    jmp .Lcompare
.Lextend:
    inc r15d
    cmp r15d,[r14+COUNT]
    jb .Lscan_next
    test dword ptr [rsp],ENDANCHORED
    jz .Lfound
    cmp r12,r13
    je .Lfound
    test dword ptr [rsp],ANCHORED
    jnz .Lmiss
    mov r15d,[r14+r15*8+BORDER-8]
    jmp .Lscan_next
.Lfound:
    /* A fold can change encoded length (K vs U+212A). Retrace just this
     * completed run of decoded scalars instead of retaining an offset map. */
    mov rcx,r12
.Lback:
    dec rcx
    mov al,[rcx]
    and al,0xc0
    cmp al,0x80
    je .Lback
    dec r15d
    jnz .Lback
    jmp .Lreport
.Lempty:
    test dword ptr [rsp],ENDANCHORED
    jz .Lempty_here
    cmp r12,r13
    je .Lempty_here
    test dword ptr [rsp],ANCHORED
    jnz .Lmiss
    mov r12,r13
.Lempty_here:
    mov rcx,r12
.Lreport:
    sub rcx,rbx
    sub r12,rbx
    mov [rbp],rcx
    mov [rbp+8],r12
    mov eax,1
    jmp .Lmatch_return
.Lmiss:
    mov eax,-1                          /* NOMATCH */
.Lmatch_return:
    add rsp,8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
.Linvalid_arg:
    ret
.size pcre2_match_8,.-pcre2_match_8

/* A literal has only the whole-match pair. The opaque match data is just
 * storage for the requested ovector (one to 65535 pairs as in PCRE2). */
.globl pcre2_match_data_create_8
.type pcre2_match_data_create_8,@function
pcre2_match_data_create_8:
    test rsi,rsi
    jnz .Lno_context
    mov eax,65535
    cmp edi,eax
    cmova edi,eax
    test edi,edi
    jnz .Lalloc_vector
    mov edi,1
.Lalloc_vector:
    mov esi,16
    jmp calloc@PLT
.Lno_context:
    xor eax,eax
    ret
.size pcre2_match_data_create_8,.-pcre2_match_data_create_8

.globl pcre2_get_ovector_pointer_8
.type pcre2_get_ovector_pointer_8,@function
pcre2_get_ovector_pointer_8:
    mov rax,rdi
    ret
.size pcre2_get_ovector_pointer_8,.-pcre2_get_ovector_pointer_8

.globl pcre2_match_data_free_8
.type pcre2_match_data_free_8,@function
pcre2_match_data_free_8:
    jmp free@PLT
.size pcre2_match_data_free_8,.-pcre2_match_data_free_8

.globl pcre2_code_free_8
.type pcre2_code_free_8,@function
pcre2_code_free_8:
    jmp free@PLT
.size pcre2_code_free_8,.-pcre2_code_free_8

.section .note.GNU-stack,"",@progbits
