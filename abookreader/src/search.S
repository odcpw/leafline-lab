#include "abi.inc"
#include <unicode/uvernum.h>

/* FIND is synchronous; ALLFIND searches an owned snapshot, in shelf order.
 * Neither owns navigation. Only accepting a result replaces the hit ring,
 * so even a completed search followed by Esc never disturbs n/N. */
.equ LIMIT,500
.equ PCRE2_LITERAL,0x02000000
.equ PCRE2_UTF,0x00080000
.equ PCRE2_CASELESS,8
.equ PCRE2_NO_UTF_CHECK,0x40000000
.equ PCRE2_ANCHORED,0x80000000

/* Result prefix (16 bytes) also used for an active passage. */
.equ H_END,12
.equ H_LABEL,16
.equ H_HINT,24
.equ H_PATH,32                     /* borrowed from job.paths, NULL in FIND */
.equ H_SIZE,40

/* Exactly one writer produces each job's results, in order. All shared
 * counters/flags are aligned 32-bit values (mov = acquire/release on x86).
 * After publishing J_COUNT the writer never changes those result slots. */
.equ J_RAW,0
.equ J_TERM,8
.equ J_RE,16
.equ J_DATA,24
.equ J_PATHS,32
.equ J_THREAD,40
.equ J_CANCEL,48
.equ J_DONE,52
.equ J_COUNT,56
.equ J_SKIPPED,60
.equ J_USED,64                     /* main thread only */
.equ J_KEYS,68
.equ J_PREFIX,72
.equ J_RESULTS,80
.equ J_SIZE,J_RESULTS+LIMIT*H_SIZE

.bss
.balign 16
.globl hit_pos, hit_end, search_caption, search_info, annotation_mode
hit_pos:         .zero P_SIZE
hit_end:         .zero 4
search_caption:  .zero 512
search_info:     .zero 256
annotation_mode: .zero 4
.Lindex:         .zero 4
.Lcount:         .zero 4
.balign 8
.Lhits:          .zero 8
.Lterm:          .zero 8
.Lpending:       .zero 8
.Ldeadline:      .zero 8
.Lrunning:       .zero 8
.Lowner:         .zero 8            /* main-only identity of choices */

.section .rodata
.Lempty:         .asciz ""
.Ldots:          .asciz "…"
.Lhint:          .asciz "%.384s · %.384s"
.Lfind_prompt:   .asciz "Search every chapter   ·   Enter  Jump"
.Lall_prompt:    .asciz "Search the text of every book on your shelf"
.Lbusy:          .asciz "Searching every book…"
.Lprogress:      .asciz "Searching…   ·   %u matches"
.Lmatches:       .asciz "%u matches   ·   Enter  Jump"
.Lsingle:        .asciz "%u match   ·   Enter  Jump"
.Lcap:           .asciz "First 500 matches   ·   Enter  Jump"
.Lpartial:       .asciz "%u matches   ·   %u unavailable   ·   Enter  Jump"
.Lunavailable:   .asciz "Shelf search unavailable"
.Lmissing:       .asciz "Book no longer on shelf"
.Lstale:         .asciz "Book changed · search again"
.Lbad_mark:      .asciz "Annotation no longer in this book"
.Lcaption:       .asciz "%u/%u   %s"
.Lannotation:    .asciz "Annotation %u/%u"
.Lworker_name:   .asciz "ae-search"

.text
/* Simple substring predicate for shelf, palette and list filters. No offsets
 * escape here, so allow full case folding (e.g. Straße / STRASSE). */
.globl matches
.type matches,@function
matches:
    test rsi,rsi
    jz .Lyes
    cmp byte ptr [rsi],0
    je .Lyes
    xor eax,eax
    test rdi,rdi
    jz .Lmatches_out
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12,rsi
    xor r13d,r13d
    mov rsi,-1
    xor edx,edx
    call g_utf8_validate@PLT
    test eax,eax
    jz .Lmatched
    mov rdi,r12
    mov rsi,-1
    xor edx,edx
    call g_utf8_validate@PLT
    test eax,eax
    jz .Lmatched
    mov rdi,rbx
    mov rsi,-1
    call g_utf8_casefold@PLT
    mov rbx,rax
    mov rdi,r12
    mov rsi,-1
    call g_utf8_casefold@PLT
    mov r12,rax
    mov rdi,rbx
    mov rsi,rax
    call strstr@PLT
    test rax,rax
    setne r13b
    mov rdi,rbx
    call g_free@PLT
    mov rdi,r12
    call g_free@PLT
.Lmatched:
    mov eax,r13d
    pop r13
    pop r12
    pop rbx
.Lmatches_out:
    ret
.Lyes:
    mov eax,1
    ret
.size matches,.-matches

/* Long queries (e.g. a pasted passage) can have enormous repeated
 * prefixes. A plain literal interpreter might compare almost every byte of
 * the pattern at each start. Use a KMP prefilter for these, retaining PCRE2
 * as the final authority for a candidate's Unicode simple-fold match. */

/* Read one scalar of a validated UTF-8 string. Return folded key eax, next
 * byte rdx. Use ICU simple case folding (locale-independent, one scalar
 * in and one out), with an ASCII fast path for running text. */
.Lkey:
    movzx eax,byte ptr [rdi]
    lea rdx,[rdi+1]
    test al,al
    js .Lkey_unicode
    lea ecx,[rax-'A']
    cmp ecx,'Z'-'A'
    ja .Lkey_ret
    add eax,32
.Lkey_ret:
    ret
.Lkey_unicode:
    push rdi
    call g_utf8_get_char@PLT
    mov edi,eax
    xor esi,esi
    call U_ICU_ENTRY_POINT_RENAME(u_foldCase)@PLT
    pop rdx
.Lkey_skip:
    inc rdx
    mov cl,[rdx]
    and cl,0xc0
    cmp cl,0x80
    je .Lkey_skip
    ret

/* Entries: {key, length of longest proper prefix also a suffix}. */
.Lmake_prefix:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx,rdi
    mov r12,[rbx+J_TERM]
    mov rdi,r12
    call strlen@PLT
    cmp rax,24
    jbe .Lprefix_done
    mov rdi,rax
    mov esi,8
    call g_malloc_n@PLT
    mov [rbx+J_PREFIX],rax
    mov r15,rax
    xor r13d,r13d
    xor r14d,r14d
.Lprefix_next:
    mov rdi,r12
    call .Lkey
    mov r12,rdx
    mov [r15+r13*8],eax
    test r13d,r13d
    jz .Lprefix_set
.Lprefix_try:
    cmp eax,[r15+r14*8]
    je .Lprefix_extend
    test r14d,r14d
    jz .Lprefix_set
    mov r14d,[r15+r14*8-4]
    jmp .Lprefix_try
.Lprefix_extend:
    inc r14d
.Lprefix_set:
    mov [r15+r13*8+4],r14d
    inc r13d
    cmp byte ptr [r12],0
    jne .Lprefix_next
    mov [rbx+J_KEYS],r13d
.Lprefix_done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* long_match(job, subject, from). Retrace only completed literal matches
 * to obtain the original start byte without a paragraph-sized offset map. */
.Llong_match:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,16
    mov qword ptr [rsp],0
    mov rbx,rdi
    mov r12,rsi
    lea r13,[rsi+rdx]
    mov r14,[rbx+J_PREFIX]
    xor r15d,r15d
.Llong_next:
    cmp byte ptr [r13],0
    je .Llong_miss
    cmp dword ptr [rbx+J_CANCEL],0
    jne .Llong_miss
    mov rdi,r13
    call .Lkey
    mov r13,rdx
.Llong_try:
    cmp eax,[r14+r15*8]
    je .Llong_extend
    test r15d,r15d
    jz .Llong_next
    mov r15d,[r14+r15*8-4]
    jmp .Llong_try
.Llong_extend:
    inc r15d
    cmp r15d,[rbx+J_KEYS]
    jb .Llong_next
    mov rcx,r13
    mov edx,r15d
.Llong_back:
    dec rcx
    mov al,[rcx]
    and al,0xc0
    cmp al,0x80
    je .Llong_back
    dec edx
    jnz .Llong_back
    sub rcx,r12
    mov rdi,[rbx+J_RE]
    mov rsi,r12
    mov rdx,r13
    sub rdx,r12
    mov r8d,PCRE2_NO_UTF_CHECK|PCRE2_ANCHORED
    mov r9,[rbx+J_DATA]
    call pcre2_match_8@PLT
    test eax,eax
    jns .Llong_done
    mov r15d,[r14+r15*8-4]
    jmp .Llong_next
.Llong_miss:
    mov eax,-1
.Llong_done:
    add rsp,16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret


/* Return an owned, Unicode-trimmed term or NULL if blank/invalid. */
.Ltrim:
    push rbx
    push r12
    push r13
    mov rbx,rdi
    xor r12d,r12d
    mov rsi,-1
    xor edx,edx
    call g_utf8_validate@PLT
    test eax,eax
    jz .Ltrim_exit
.Ltrim_loop:
    cmp byte ptr [rbx],0
    je .Ltrim_copy
    mov rdi,rbx
    call g_utf8_get_char@PLT
    cmp eax,0x85
    je .Ltrim_space
    mov edi,eax
    call g_unichar_isspace@PLT
    test eax,eax
    jnz .Ltrim_space
    test r12,r12
    cmovz r12,rbx
    mov r13,rbx
.Ltrim_space:
    inc rbx
    mov al,[rbx]
    and al,0xc0
    cmp al,0x80
    je .Ltrim_space
    jmp .Ltrim_loop
.Ltrim_copy:
    xor eax,eax
    test r12,r12
    jz .Ltrim_exit
    /* r13 points at the first byte of the last non-space scalar. */
.Ltrim_end:
    inc r13
    mov al,[r13]
    and al,0xc0
    cmp al,0x80
    je .Ltrim_end
    mov rdi,r12
    mov rsi,r13
    sub rsi,r12
    call g_strndup@PLT
.Ltrim_exit:
    pop r13
    pop r12
    pop rbx
    ret

/* A literal compiled once per query. The regex language (including inline
 * options and backslashes) is disabled; ovector indexes are source bytes. */
.Lprepare:
    push rbx
    push r12
    push r13
    sub rsp,16
    mov r12,rdi
    call .Ltrim
    test rax,rax
    jz .Lprep_out
    mov r13,rax
    mov edi,J_SIZE
    call g_malloc0@PLT
    mov rbx,rax
    mov [rbx+J_TERM],r13
    mov rdi,r12
    call g_strdup@PLT
    mov [rbx+J_RAW],rax
    mov rdi,r13
    mov rsi,-1
    mov edx,PCRE2_LITERAL|PCRE2_UTF|PCRE2_CASELESS
    mov rcx,rsp
    lea r8,[rsp+8]
    xor r9d,r9d
    call pcre2_compile_8@PLT
    mov [rbx+J_RE],rax
    test rax,rax
    jz .Lprep_fail
    mov edi,1
    xor esi,esi
    call pcre2_match_data_create_8@PLT
    mov [rbx+J_DATA],rax
    test rax,rax
    jz .Lprep_fail
    mov rdi,rbx
    call .Lmake_prefix
    mov rax,rbx
    jmp .Lprep_out
.Lprep_fail:
    mov rdi,rbx
    call .Ljob_free
    xor eax,eax
.Lprep_out:
    add rsp,16
    pop r13
    pop r12
    pop rbx
    ret

/* Called only by main. A running job can be freed only after joining. */
.Ljob_free:
    test rdi,rdi
    jz .Lfree_ret
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov rdi,[rbx+J_THREAD]
    test rdi,rdi
    jz .Lfree_start
    call g_thread_join@PLT
.Lfree_start:
    lea r12,[rbx+J_RESULTS]
    mov r13d,[rbx+J_COUNT]
    test r13d,r13d
    jz .Lfree_fields
.Lfree_loop:
    mov rdi,[r12+H_LABEL]
    call g_free@PLT
    mov rdi,[r12+H_HINT]
    call g_free@PLT
    add r12,H_SIZE
    dec r13d
    jnz .Lfree_loop
.Lfree_fields:
    mov rdi,[rbx+J_PATHS]
    test rdi,rdi
    jz .Lfree_pattern
    call g_ptr_array_unref@PLT
.Lfree_pattern:
    mov rdi,[rbx+J_PREFIX]
    call g_free@PLT
    mov rdi,[rbx+J_DATA]
    call pcre2_match_data_free_8@PLT
    mov rdi,[rbx+J_RE]
    call pcre2_code_free_8@PLT
    mov rdi,[rbx+J_RAW]
    call g_free@PLT
    mov rdi,[rbx+J_TERM]
    call g_free@PLT
    mov rdi,rbx
    pop r13
    pop r12
    pop rbx
    jmp g_free@PLT
.Lfree_ret:
    ret

/* Cut text at the first invalid byte (a precision/size limit may bisect a
 * multibyte scalar). Argument is always a writable, NUL-terminated buffer. */
.Lfix_tail:
    sub rsp,24
    mov rsi,-1
    mov rdx,rsp
    call g_utf8_validate@PLT
    mov rax,[rsp]
    mov byte ptr [rax],0
    add rsp,24
    ret

/* Preview(s, len, at): work on a 640-byte window even if one block is a
 * whole novel. 18 cells of preceding context, 112 cells total, no partial
 * grapheme at either window edge. Input has already passed UTF validation. */
.Lpreview:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,656
    mov rbx,rsp
    xor r14d,r14d                 /* left edge clipped */
    xor r15d,r15d                 /* right edge clipped */
    mov eax,edx
    sub eax,128
    ja .Llo_clipped
    xor eax,eax
    jmp .Llo_ready
.Llo_clipped:
    mov r14d,1
.Llo_back:
    mov cl,[rdi+rax]
    and cl,0xc0
    cmp cl,0x80
    jne .Llo_ready
    dec eax
    jmp .Llo_back
.Llo_ready:
    mov r12d,edx
    sub r12d,eax                  /* at relative to window */
    add edx,512
    cmp edx,esi
    jb .Lhi_clipped
    mov edx,esi
    jmp .Lhi_ready
.Lhi_clipped:
    mov r15d,1
.Lhi_back:
    mov cl,[rdi+rdx]
    and cl,0xc0
    cmp cl,0x80
    jne .Lhi_ready
    dec edx
    jmp .Lhi_back
.Lhi_ready:
    sub edx,eax
    mov r13d,edx
    lea rsi,[rdi+rax]
    mov rdi,rbx
    call memcpy@PLT
    mov byte ptr [rbx+r13],0
    mov dword ptr [rsp+652],18
    /* Neutralize C0/DEL/C1 without changing the byte coordinates. */
    xor eax,eax
.Lsafe_loop:
    movzx edx,byte ptr [rbx+rax]
    cmp dl,32
    jb .Lblank
    cmp dl,127
    je .Lblank
    cmp dl,0xc2
    jne .Lsafe_next
    cmp byte ptr [rbx+rax+1],0xa0
    jae .Lsafe_next
    mov byte ptr [rbx+rax],32
    inc eax
.Lblank:
    mov byte ptr [rbx+rax],32
.Lsafe_next:
    inc eax
    cmp eax,r13d
    jb .Lsafe_loop
    test r15d,r15d
    jz .Lcontext
    mov rdi,rbx
    mov esi,r13d
    call prev_cluster@PLT
    mov r13d,eax
.Lcontext:
    test r12d,r12d
    jz .Lleft_ready
    mov rdi,rbx
    mov esi,r12d
    call prev_cluster@PLT
    cmp eax,r12d
    jae .Lleft_ready
    test eax,eax
    jnz .Lleft_width
    test r14d,r14d
    jnz .Lleft_ready
.Lleft_width:
    mov [rsp+648],eax
    lea rdi,[rbx+rax]
    mov esi,r12d
    sub esi,eax
    call cells_n@PLT
    /* A decreasing budget bounds backwards scans on combining sequences. */
    sub dword ptr [rsp+652],eax
    js .Lleft_ready
    mov r12d,[rsp+648]
    jmp .Lcontext
.Lleft_ready:
    cmp r12d,r13d
    jae .Lpreview_dots
    or r14d,r12d
    mov byte ptr [rbx+r13],0
    add rbx,r12
    mov rdi,rbx
    mov esi,112
    test r14d,r14d
    jz .Lpreview_fit
    dec esi
.Lpreview_fit:
    mov [rsp+648],esi
    sub esi,r15d
    call fit_bytes@PLT
    test r15d,r15d
    jnz .Lpreview_cut
    cmp byte ptr [rbx+rax],0
    je .Lpreview_copy
    mov r15d,1
    mov esi,[rsp+648]
    dec esi
    mov rdi,rbx
    call fit_bytes@PLT
.Lpreview_cut:
    mov byte ptr [rbx+rax],0
.Lpreview_copy:
    lea rdi,[rip+.Lempty]
    lea rdx,[rip+.Ldots]
    test r14d,r14d
    cmovnz rdi,rdx
    mov rsi,rbx
    lea rax,[rip+.Lempty]
    test r15d,r15d
    cmovz rdx,rax
    xor ecx,ecx
    xor eax,eax
    call g_strconcat@PLT
    jmp .Lpreview_out
.Lpreview_dots:
    lea rdi,[rip+.Ldots]
    call g_strdup@PLT
.Lpreview_out:
    add rsp,656
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* scan(job, book, path). path == -1 skips building display strings when
 * recomputing navigation after opening a shelf match. Limit hints as well as
 * excerpts; a malicious, enormous title must not be duplicated 500 times. */
.Lscan:
    test rsi,rsi
    jz .Lscan_ret
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,840
    mov rbx,rdi                   /* job */
    mov rbp,rsi                   /* book */
    mov [rsp+8],rdx               /* path, [rsp] reserved for pcre args */
    mov qword ptr [rsp],0
    xor r12d,r12d                 /* chapter */
.Lscan_ch:
    mov rax,[rbp+B_CHS]
    cmp r12d,[rax+PA_LEN]
    jae .Lscan_done
    mov rax,[rax+PA_DATA]
    mov rax,[rax+r12*8]
    mov [rsp+16],rax              /* chapter */
    mov rax,[rax+C_BLOCKS]
    mov [rsp+24],rax              /* blocks */
    xor r13d,r13d                 /* block */
.Lscan_block:
    cmp dword ptr [rbx+J_CANCEL],0
    jne .Lscan_done
    mov rax,[rsp+24]
    cmp r13d,[rax+PA_LEN]
    jae .Lscan_next_ch
    mov rax,[rax+PA_DATA]
    mov r14,[rax+r13*8]           /* text */
    cmp byte ptr [r14],0
    je .Lscan_next_block
    /* Validate once per block, not the entire remaining tail on each match. */
    mov rdi,r14
    mov rsi,-1
    lea rdx,[rsp+32]
    call g_utf8_validate@PLT
    test eax,eax
    jz .Lscan_next_block
    sub [rsp+32],r14              /* byte length */
    cmp qword ptr [rsp+32],0x7fffffff
    ja .Lscan_next_block
    xor ecx,ecx                   /* start offset */
.Lscan_match:
    cmp dword ptr [rbx+J_CANCEL],0
    jne .Lscan_done
    cmp dword ptr [rbx+J_COUNT],LIMIT
    jae .Lscan_done
    cmp qword ptr [rbx+J_PREFIX],0
    je .Lshort_match
    mov rdi,rbx
    mov rsi,r14
    mov rdx,rcx
    call .Llong_match
    jmp .Lcheck_match
.Lshort_match:
    mov rdi,[rbx+J_RE]
    mov rsi,r14
    mov rdx,[rsp+32]
    mov r8d,PCRE2_NO_UTF_CHECK
    mov r9,[rbx+J_DATA]
    call pcre2_match_8@PLT
.Lcheck_match:
    test eax,eax
    js .Lscan_next_block
    mov rdi,[rbx+J_DATA]
    call pcre2_get_ovector_pointer_8@PLT
    mov edx,[rax]
    mov ecx,[rax+8]
    cmp ecx,edx
    jbe .Lscan_next_block
    imul r15d,[rbx+J_COUNT],H_SIZE
    lea r15,[rbx+r15+J_RESULTS]
    mov [r15+P_CH],r12d
    mov [r15+P_BLOCK],r13d
    mov [r15+P_OFF],edx
    mov [r15+H_END],ecx
    cmp qword ptr [rsp+8],-1
    je .Lscan_publish
    mov rdi,r14
    mov esi,[rsp+32]
    call .Lpreview
    mov [r15+H_LABEL],rax
    mov rax,[rsp+16]
    mov rdi,[rax+C_TITLE]
    mov rax,[rsp+8]
    mov [r15+H_PATH],rax
    test rax,rax
    jnz .Lshelf_hint
    mov esi,384
    call g_strndup@PLT
    jmp .Lscan_hint
.Lshelf_hint:
    mov r8,rdi
    mov rcx,[rbp+B_TITLE]
    lea rdx,[rip+.Lhint]
    mov esi,792
    lea rdi,[rsp+48]
    xor eax,eax
    call g_snprintf@PLT
    lea rdi,[rsp+48]
    call g_strdup@PLT
.Lscan_hint:
    mov [r15+H_HINT],rax
    mov rdi,rax
    call .Lfix_tail
.Lscan_publish:
    mov ecx,[r15+H_END]           /* nonoverlapping matches */
    mov eax,[rbx+J_COUNT]
    inc eax
    mov [rbx+J_COUNT],eax
    cmp eax,LIMIT
    jae .Lscan_done
    cmp rcx,[rsp+32]
    jb .Lscan_match
.Lscan_next_block:
    inc r13d
    jmp .Lscan_block
.Lscan_next_ch:
    inc r12d
    jmp .Lscan_ch
.Lscan_done:
    add rsp,840
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
.Lscan_ret:
    ret

/* A single worker, one book at a time. No terminal, UI, db, Volume or
 * active Book pointers. Cancellation also checked inside the text scan. */
.Lworker:
    push rbx
    push r12
    push r13
    mov rbx,rdi
    xor r12d,r12d
.Lwork_next:
    cmp dword ptr [rbx+J_CANCEL],0
    jne .Lwork_done
    cmp dword ptr [rbx+J_COUNT],LIMIT
    jae .Lwork_done
    mov rax,[rbx+J_PATHS]
    cmp r12d,[rax+PA_LEN]
    jae .Lwork_done
    mov rax,[rax+PA_DATA]
    mov rdi,[rax+r12*8]
    call book_open@PLT
    test rax,rax
    jz .Lwork_skip
    mov r13,rax
    mov rdi,rbx
    mov rsi,rax
    mov rdx,[rbx+J_PATHS]
    mov rdx,[rdx+PA_DATA]
    mov rdx,[rdx+r12*8]
    call .Lscan
    mov rdi,r13
    call book_free@PLT
    jmp .Lwork_inc
.Lwork_skip:
    inc dword ptr [rbx+J_SKIPPED]
.Lwork_inc:
    inc r12d
    jmp .Lwork_next
.Lwork_done:
    mov dword ptr [rbx+J_DONE],1
    xor eax,eax
    pop r13
    pop r12
    pop rbx
    ret

/* Start only after typing settles. Snapshot paths, never Volume pointers. */
.Lstart:
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov rdi,[rip+g_free@GOTPCREL]
    call g_ptr_array_new_with_free_func@PLT
    mov [rbx+J_PATHS],rax
    mov r12,[rip+volumes]
    test r12,r12
    jz .Lstart_thread
    xor r13d,r13d
.Lpath_loop:
    cmp r13d,[r12+PA_LEN]
    jae .Lstart_thread
    mov rax,[r12+PA_DATA]
    mov rax,[rax+r13*8]
    inc r13d
    cmp dword ptr [rax+V_HIDE],0
    jne .Lpath_loop
    mov rdi,[rax+V_PATH]
    call g_strdup@PLT
    mov rsi,rax
    mov rdi,[rbx+J_PATHS]
    call g_ptr_array_add@PLT
    jmp .Lpath_loop
.Lstart_thread:
    lea rdi,[rip+.Lworker_name]
    lea rsi,[rip+.Lworker]
    mov rdx,rbx
    xor ecx,ecx
    call g_thread_try_new@PLT
    mov [rbx+J_THREAD],rax
    test rax,rax
    jz .Lstart_failed
    mov [rip+.Lrunning],rbx
    mov rax,[rip+choices]
    mov [rip+.Lowner],rax
    xor eax,eax
    jmp .Lstarted
.Lstart_failed:
    mov rdi,rbx
    call .Ljob_free
    lea rsi,[rip+.Lunavailable]
    call .Linfo
    mov eax,1
.Lstarted:
    pop r13
    pop r12
    pop rbx
    ret

/* Reject results for books removed, hidden or relocated while searching. */
.Lvisible:
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12,[rip+volumes]
    xor r13d,r13d
    test r12,r12
    jz .Lnot_visible
.Lvisible_loop:
    cmp r13d,[r12+PA_LEN]
    jae .Lnot_visible
    mov rax,[r12+PA_DATA]
    mov rax,[rax+r13*8]
    inc r13d
    cmp dword ptr [rax+V_HIDE],0
    jne .Lvisible_loop
    mov rdi,[rax+V_PATH]
    mov rsi,rbx
    call strcmp@PLT
    test eax,eax
    jnz .Lvisible_loop
    mov eax,1
    jmp .Lvis_out
.Lnot_visible:
    xor eax,eax
.Lvis_out:
    pop r13
    pop r12
    pop rbx
    ret

/* Copy newly published results to main's choices. A path's hits are
 * contiguous, so recheck shelf membership just once per book per batch. */
.Lpublish:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx,rdi
    mov r12d,[rbx+J_COUNT]
    xor r14d,r14d
    mov r15d,1
.Lpub_loop:
    mov eax,[rbx+J_USED]
    cmp eax,r12d
    jae .Lpub_out
    inc dword ptr [rbx+J_USED]
    imul r13d,eax,H_SIZE
    lea r13,[rbx+r13+J_RESULTS]
    mov rdi,[r13+H_PATH]
    cmp rdi,r14
    je .Lpub_check
    mov r14,rdi
    call .Lvisible
    mov r15d,eax
.Lpub_check:
    test r15d,r15d
    jz .Lpub_loop
    mov rdi,[r13+H_LABEL]
    mov rsi,[r13+H_HINT]
    xor edx,edx
    call choice_add@PLT
    movdqu xmm0,[r13]
    movdqu [rax+O_POS],xmm0
    test r14,r14
    jz .Lpub_loop
    mov r13,rax
    mov rdi,r14
    call g_strdup@PLT
    mov [r13+O_PATH],rax
    jmp .Lpub_loop
.Lpub_out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* update_info(busy, skipped). Preserve a still-valid selection as the
 * background worker appends matches. */
.Lupdate_info:
    mov rax,[rip+choices]
    mov ecx,[rax+PA_LEN]
    cmp [rip+selected],ecx
    jb .Linfo_count
    mov dword ptr [rip+selected],0
.Linfo_count:
    lea rdx,[rip+.Lprogress]
    test edi,edi
    jnz .Linfo_format
    lea rdx,[rip+.Lcap]
    cmp ecx,LIMIT
    jae .Linfo_format
    mov r8d,esi
    lea rdx,[rip+.Lpartial]
    test esi,esi
    jnz .Linfo_format
    lea rdx,[rip+.Lmatches]
    cmp ecx,1
    jne .Linfo_format
    lea rdx,[rip+.Lsingle]
.Linfo_format:
    lea rdi,[rip+search_info]
    mov esi,256
    xor eax,eax
    jmp g_snprintf@PLT
.Linfo:
    lea rdi,[rip+search_info]
    mov edx,256
    jmp g_strlcpy@PLT

.Lcancel:
    mov rax,[rip+.Lrunning]
    test rax,rax
    jz .Lcancel_pending
    mov dword ptr [rax+J_CANCEL],1
.Lcancel_pending:
    mov rdi,[rip+.Lpending]
    mov qword ptr [rip+.Lpending],0
    jmp .Ljob_free

.globl search_edit
.type search_edit,@function
search_edit:
    push rbx
    call .Lcancel
    call choices_clear@PLT
    lea rdi,[rip+edit]
    call .Lprepare
    mov rbx,rax
    cmp dword ptr [rip+panel],ALLFIND
    je .Ledit_shelf
    lea rsi,[rip+.Lfind_prompt]
    test rbx,rbx
    jz .Ledit_prompt
    mov rdi,rbx
    mov rsi,[rip+book]
    xor edx,edx
    call .Lscan
    mov rdi,rbx
    call .Lpublish
    mov rdi,rbx
    call .Ljob_free
    xor edi,edi
    xor esi,esi
    pop rbx
    jmp .Lupdate_info
.Ledit_shelf:
    lea rsi,[rip+.Lall_prompt]
    test rbx,rbx
    jz .Ledit_prompt
    mov [rip+.Lpending],rbx
    call g_get_monotonic_time@PLT
    add rax,120000
    mov [rip+.Ldeadline],rax
    lea rsi,[rip+.Lbusy]
.Ledit_prompt:
    pop rbx
    jmp .Linfo
.size search_edit,.-search_edit

/* Equal text alone is not enough: every edit cancels its predecessor even
 * on a quick change back. Also check raw input and panel on every poll. */
.Lis_current:
    cmp dword ptr [rip+panel],ALLFIND
    jne .Lobsolete
    mov rdi,[rdi+J_RAW]
    lea rsi,[rip+edit]
    jmp strcmp@PLT
.Lobsolete:
    mov eax,1
    ret

.globl search_tick
.type search_tick,@function
search_tick:
    push rbx
    mov rdi,[rip+.Lpending]
    test rdi,rdi
    jz .Ltick_running
    call .Lis_current
    test eax,eax
    jz .Ltick_running
    call .Lcancel
.Ltick_running:
    mov rbx,[rip+.Lrunning]
    test rbx,rbx
    jz .Ltick_pending
    cmp dword ptr [rbx+J_CANCEL],0
    jne .Ltick_cancelled
    /* Command, help and context overlays swap choices. Freeze publication
     * while a partially filled list is saved away. Returning must restore
     * that exact list and input; a subsequent search_edit always cancels. */
    mov rax,[rip+choices]
    cmp rax,[rip+.Lowner]
    je .Ltick_ours
    cmp dword ptr [rbx+J_USED],0
    je .Ltick_abandon
    mov eax,[rip+panel]
    sub eax,HELP
    cmp eax,CONTEXT-HELP
    jbe .Ltick_idle
    jmp .Ltick_abandon
.Ltick_ours:
    mov rdi,rbx
    call .Lis_current
    test eax,eax
    jnz .Ltick_abandon
    cmp dword ptr [rbx+J_DONE],0
    jne .Ltick_complete
    mov eax,[rbx+J_COUNT]
    cmp eax,[rbx+J_USED]
    je .Ltick_idle
    mov rdi,rbx
    call .Lpublish
    mov edi,1
    xor esi,esi
    call .Lupdate_info
    jmp .Ltick_changed
.Ltick_complete:
    mov rdi,rbx
    call .Lpublish
    xor edi,edi
    mov esi,[rbx+J_SKIPPED]
    call .Lupdate_info
    mov qword ptr [rip+.Lrunning],0
    mov rdi,rbx
    call .Ljob_free
.Ltick_changed:
    mov eax,1
    pop rbx
    ret
.Ltick_abandon:
    mov dword ptr [rbx+J_CANCEL],1
.Ltick_cancelled:
    cmp dword ptr [rbx+J_DONE],0
    je .Ltick_idle
    mov qword ptr [rip+.Lrunning],0
    mov rdi,rbx
    call .Ljob_free
.Ltick_pending:
    cmp qword ptr [rip+.Lpending],0
    je .Ltick_idle
    call g_get_monotonic_time@PLT
    cmp rax,[rip+.Ldeadline]
    jl .Ltick_idle
    mov rdi,[rip+.Lpending]
    mov qword ptr [rip+.Lpending],0
    pop rbx
    jmp .Lstart
.Ltick_idle:
    xor eax,eax
    pop rbx
    ret
.size search_tick,.-search_tick

.globl search_clear
.type search_clear,@function
search_clear:
    sub rsp,8
    call .Lcancel
    mov byte ptr [rip+search_info],0
    mov byte ptr [rip+search_caption],0
    pxor xmm0,xmm0
    movdqu [rip+hit_pos],xmm0
    mov dword ptr [rip+annotation_mode],0
    mov dword ptr [rip+.Lcount],0
    mov dword ptr [rip+.Lindex],0
    mov rdi,[rip+.Lterm]
    mov qword ptr [rip+.Lterm],0
    call g_free@PLT
    mov rdi,[rip+.Lhits]
    mov qword ptr [rip+.Lhits],0
    add rsp,8
    jmp g_free@PLT
.size search_clear,.-search_clear

.globl search_close
.type search_close,@function
search_close:
    sub rsp,8
    call search_clear
    mov rdi,[rip+.Lrunning]
    mov qword ptr [rip+.Lrunning],0
    add rsp,8
    jmp .Ljob_free
.size search_close,.-search_close

/* Follow index edi. goto_spot intentionally drops the old selection, so
 * restore the new exact byte span afterwards for bookmark, note and copy. */
.Lfollow:
    push rbx
    mov [rip+.Lindex],edi
    mov ebx,edi
    shl rbx,4
    add rbx,[rip+.Lhits]
    mov rdi,rbx
    mov esi,1
    call goto_spot@PLT
    movdqu xmm0,[rbx]
    movdqu [rip+hit_pos],xmm0
    movdqu [rip+selection],xmm0
    lea rdi,[rip+search_caption]
    mov esi,512
    lea rdx,[rip+.Lcaption]
    mov ecx,[rip+.Lindex]
    inc ecx
    mov r8d,[rip+.Lcount]
    mov r9,[rip+.Lterm]
    test r9,r9
    jnz .Lformat_caption
    lea rdx,[rip+.Lannotation]
.Lformat_caption:
    xor eax,eax
    call g_snprintf@PLT
    lea rdi,[rip+search_caption]
    call .Lfix_tail
    lea rdi,[rip+search_caption]
    pop rbx
    jmp notice@PLT

.globl search_next
.type search_next,@function
search_next:
    mov eax,[rip+.Lcount]
    test eax,eax
    jz .Lopen_find
    add edi,[rip+.Lindex]
    js .Lwrap_back
    cmp edi,eax
    jb .Lfollow
    xor edi,edi
    jmp .Lfollow
.Lwrap_back:
    lea edi,[rax-1]
    jmp .Lfollow
.Lopen_find:
    mov edi,FIND
    jmp open_panel@PLT
.size search_next,.-search_next

.globl search_accept
.type search_accept,@function
search_accept:
    test rdi,rdi
    jz .Laccept_ret
    push rbx
    push r12
    push r13
    sub rsp,16
    /* Snapshot everything before switch_path can clear options, search
     * state and the edit buffer. Never trust a cached index after a scan. */
    movdqu xmm0,[rdi+O_POS]
    movdqu [rsp],xmm0
    mov r12,[rdi+O_PATH]
    lea rdi,[rip+edit]
    call .Lprepare
    test rax,rax
    jz .Laccept_out
    mov rbx,rax
    test r12,r12
    jz .Lland
    mov rdi,r12
    call .Lvisible
    test eax,eax
    jz .Lno_volume
    mov rax,[rip+book]
    test rax,rax
    jz .Lswitch
    mov rdi,[rax+B_PATH]
    mov rsi,r12
    call strcmp@PLT
    test eax,eax
    jz .Lland
.Lswitch:
    mov rdi,r12
    call g_strdup@PLT
    mov r12,rax
    mov rdi,rax
    call switch_path@PLT
    mov r13d,eax
    mov rdi,r12
    call g_free@PLT
    test r13d,r13d
    jz .Laccept_free
.Lland:
    /* Build n/N for this book only, including any hits past the global
     * shelf cap. Verify the picked passage against the now open text. */
    mov rdi,rbx
    mov rsi,[rip+book]
    mov rdx,-1
    call .Lscan
    mov edi,[rbx+J_COUNT]
    mov esi,16
    call g_malloc_n@PLT
    mov r12,rax
    mov r13d,-1
    lea rdx,[rbx+J_RESULTS]
    xor ecx,ecx
.Lland_loop:
    cmp ecx,[rbx+J_COUNT]
    jae .Lland_check
    movdqu xmm0,[rdx]
    movdqu [rax],xmm0
    pcmpeqb xmm0,[rsp]
    pmovmskb esi,xmm0
    cmp esi,65535
    cmove r13d,ecx
    add rdx,H_SIZE
    add rax,16
    inc ecx
    jmp .Lland_loop
.Lland_check:
    test r13d,r13d
    js .Lland_stale
    call search_clear
    mov [rip+.Lhits],r12
    mov eax,[rbx+J_COUNT]
    mov [rip+.Lcount],eax
    mov rax,[rbx+J_TERM]
    mov [rip+.Lterm],rax
    mov qword ptr [rbx+J_TERM],0
    mov edi,r13d
    call .Lfollow
    jmp .Laccept_free
.Lland_stale:
    mov rdi,r12
    call g_free@PLT
    lea rdi,[rip+.Lstale]
    call notice@PLT
    jmp .Laccept_free
.Lno_volume:
    lea rdi,[rip+.Lmissing]
    call notice@PLT
.Laccept_free:
    mov rdi,rbx
    call .Ljob_free
.Laccept_out:
    add rsp,16
    pop r13
    pop r12
    pop rbx
.Laccept_ret:
    ret
.size search_accept,.-search_accept

/* Take a snapshot in marks order, not the (possibly filtered) options
 * order. Validate stored coordinates against the open book, including both
 * UTF-8 endpoints; never hand a stale out-of-bounds span to editing code. */
.globl annotation_hits
.type annotation_hits,@function
annotation_hits:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,32
    mov [rsp],edi                /* actual index in marks */
    mov dword ptr [rsp+4],-1     /* chosen index among annotations */
    mov rbx,[rip+marks]
    test rbx,rbx
    jz .Lnotes_out
    cmp edi,[rbx+PA_LEN]
    jae .Lnotes_out
    cmp qword ptr [rip+book],0
    je .Lnotes_out
    mov edi,[rbx+PA_LEN]
    mov esi,16
    call g_malloc_n@PLT
    mov r12,rax
    xor r13d,r13d
    xor r14d,r14d
    mov qword ptr [rsp+8],0     /* last block; reuse its length */
.Lnote_loop:
    cmp r13d,[rbx+PA_LEN]
    jae .Lnotes_done
    mov rax,[rbx+PA_DATA]
    mov r15,[rax+r13*8]
    mov eax,[r15+M_END]
    cmp eax,[r15+P_OFF]
    jbe .Lnote_next               /* excludes bookmarks as well */
    mov rax,[rip+book]
    mov rax,[rax+B_CHS]
    mov edx,[r15+P_CH]
    cmp edx,[rax+PA_LEN]
    jae .Lnote_next
    mov rax,[rax+PA_DATA]
    mov rax,[rax+rdx*8]
    mov rax,[rax+C_BLOCKS]
    mov edx,[r15+P_BLOCK]
    cmp edx,[rax+PA_LEN]
    jae .Lnote_next
    mov rax,[rax+PA_DATA]
    mov rdi,[rax+rdx*8]
    cmp rdi,[rsp+8]
    je .Lnote_bounds
    mov [rsp+8],rdi
    call strlen@PLT
    mov [rsp+16],rax
    mov rdi,[rsp+8]
.Lnote_bounds:
    mov edx,[r15+M_END]
    cmp rdx,[rsp+16]
    ja .Lnote_next
    mov al,[rdi+rdx]
    and al,0xc0
    cmp al,0x80
    je .Lnote_next
    mov edx,[r15+P_OFF]
    mov al,[rdi+rdx]
    and al,0xc0
    cmp al,0x80
    je .Lnote_next
    mov eax,r14d
    shl rax,4
    movdqu xmm0,[r15+M_POS]
    movdqu [r12+rax],xmm0
    cmp r13d,[rsp]
    jne .Lnote_count
    mov [rsp+4],r14d
.Lnote_count:
    inc r14d
.Lnote_next:
    inc r13d
    jmp .Lnote_loop
.Lnotes_done:
    cmp dword ptr [rsp+4],-1
    je .Lnotes_stale
    call search_clear
    mov dword ptr [rip+annotation_mode],1
    mov [rip+.Lhits],r12
    mov [rip+.Lcount],r14d
    mov edi,[rsp+4]
    call .Lfollow
    jmp .Lnotes_out
.Lnotes_stale:
    mov rdi,r12
    call g_free@PLT
    lea rdi,[rip+.Lbad_mark]
    call notice@PLT
.Lnotes_out:
    add rsp,32
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size annotation_hits,.-annotation_hits
