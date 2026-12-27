/* GRegex subset for the eight constant expressions in metadata.S. Compile
 * by exact pattern string, then run a linear recognizer on a validated UTF-8
 * subject. No allocation per character and no backtracking stack. */
.intel_syntax noprefix

.equ RX_REFS,  0
.equ RX_CODE,  8
.equ RX_SIZE, 16
.equ MI_RX,    0
.equ MI_STR,   8
.equ MI_COUNT,16
.equ MI_BEGIN,20
.equ MI_END,  24
.equ MI_SIZE, 48

.section .rodata
.Lre_blank:
    .asciz "(*UCP)\\A\\s++\\z"
.Lre_alpha:
    .asciz "\\p{Alphabetic}"
.Lre_unknown:
    .asciz "(*UCP)(?i)\\A\\s*+(?:unknown(?: author| title)?|author unknown|untitled(?: book| document)?|no (?:author|title)|n/a|none|null|-)?\\s*+\\z"
.Lre_id:
    .asciz "\\A(?:[a-z]{2,10}[0-9]{2,6}|[a-fA-F0-9]{32,64}|(?i:pg[0-9]++))\\z|(?i:\\.txt)\\z"
.Lre_name:
    .ascii "(?i)\\A(?!(?:.* )?(?:and|the|of|in|a|volume|book|chapter|part)(?: |\\z))"
    .asciz "[\\p{Alphabetic}.,’'-]++(?: [\\p{Alphabetic}.,’'-]++){1,6}\\z"
.Lre_gutenberg:
    .asciz "(?i)\\A(?:the )?project gutenberg (?:e-?book|e-?text) of (.+?), +by +(.+?)(?: +\\(#.*)?\\z"
.Lre_tags:
    .asciz "(*UCP)(?i)(?: *+[[(](?:pg|project gutenberg|epub|txt|v\\d++(?:\\.\\d++)*+|retail)[])])++\\z"
.Lre_inbox:
    .asciz "(?:\\A|/)firc(?:/+\\.)*/+inbox(?:/+\\.)*/+[^/]*\\z"

.p2align 2
.Ltable:
    .long .Lre_blank-.Ltable,     .Lblank-.Ltable
    .long .Lre_alpha-.Ltable,     .Lalpha-.Ltable
    .long .Lre_unknown-.Ltable,   .Lunknown-.Ltable
    .long .Lre_id-.Ltable,        .Lid-.Ltable
    .long .Lre_name-.Ltable,      .Lname-.Ltable
    .long .Lre_gutenberg-.Ltable, .Lgutenberg-.Ltable
    .long .Lre_tags-.Ltable,      .Ltags-.Ltable
    .long .Lre_inbox-.Ltable,     .Linbox-.Ltable
.equ TABLE_BYTES, .-.Ltable

/* Alternatives are ordered longest first where one prefixes another. */
.Lplaceholders:
    .asciz "unknown author", "unknown title", "unknown", "author unknown"
    .asciz "untitled book", "untitled document", "untitled"
    .asciz "no author", "no title", "n/a", "none", "null", "-", ""
.Lstopwords:
    .asciz "and", "the", "of", "in", "a", "volume", "book", "chapter", "part", ""
.Lprojects:
    .asciz "the project gutenberg e", "project gutenberg e", ""
.Leditions:
    .asciz "book of ", "text of ", ""
.Lby: .asciz "by "
.Lformats:
    .asciz "pg", "project gutenberg", "epub", "txt", "retail", ""

.text
/* rdi = expression; rax = private entry point, or NULL. */
.Llookup:
    test rdi,rdi
    jz .Lzero
    push rbx
    push r12
    push r13
    mov rbx,rdi
    lea r12,[rip+.Ltable]
    xor r13d,r13d
.Llookup_next:
    mov rdi,rbx
    movsxd rsi,dword ptr [r12+r13]
    add rsi,r12
    call strcmp@PLT
    test eax,eax
    jz .Llookup_hit
    add r13d,8
    cmp r13d,TABLE_BYTES
    jb .Llookup_next
    xor eax,eax
    jmp .Llookup_end
.Llookup_hit:
    movsxd rax,dword ptr [r12+r13+4]
    add rax,r12
.Llookup_end:
    pop r13
    pop r12
    pop rbx
    ret
.Lzero:
    xor eax,eax
    ret

.globl g_regex_new
.type g_regex_new,@function
g_regex_new:
    or esi,edx
    jnz .Lzero
    push rbx
    call .Llookup
    test rax,rax
    jz .Lnew_done
    mov rbx,rax
    mov edi,RX_SIZE
    call g_malloc@PLT
    mov dword ptr [rax+RX_REFS],1
    mov [rax+RX_CODE],rbx
.Lnew_done:
    pop rbx
    ret
.size g_regex_new,.-g_regex_new

.globl g_regex_unref
.type g_regex_unref,@function
g_regex_unref:
    test rdi,rdi
    jz .Lunref_done
    lock dec dword ptr [rdi+RX_REFS]
    jnz .Lunref_done
    jmp g_free@PLT
.Lunref_done:
    ret
.size g_regex_unref,.-g_regex_unref

.globl g_match_info_free
.type g_match_info_free,@function
g_match_info_free:
    test rdi,rdi
    jz .Lunref_done
    push rdi
    mov rdi,[rdi+MI_RX]
    call g_regex_unref@PLT
    pop rdi
    jmp g_free@PLT
.size g_match_info_free,.-g_match_info_free

.globl g_match_info_fetch_pos
.type g_match_info_fetch_pos,@function
g_match_info_fetch_pos:
    test rdi,rdi
    jz .Lzero
    cmp esi,[rdi+MI_COUNT]
    jae .Lzero
    mov esi,esi
    test rdx,rdx
    jz .Lfetch_end
    mov eax,[rdi+rsi*8+MI_BEGIN]
    mov [rdx],eax
.Lfetch_end:
    test rcx,rcx
    jz .Lfetch_ok
    mov eax,[rdi+rsi*8+MI_END]
    mov [rcx],eax
.Lfetch_ok:
    mov eax,1
    ret
.size g_match_info_fetch_pos,.-g_match_info_fetch_pos

.globl g_match_info_fetch
.type g_match_info_fetch,@function
g_match_info_fetch:
    test rdi,rdi
    jz .Lzero
    cmp esi,[rdi+MI_COUNT]
    jae .Lzero
    mov esi,esi
    mov eax,[rdi+rsi*8+MI_BEGIN]
    mov esi,[rdi+rsi*8+MI_END]
    sub esi,eax
    mov rdi,[rdi+MI_STR]
    add rdi,rax
    jmp g_strndup@PLT
.size g_match_info_fetch,.-g_match_info_fetch

.globl g_regex_match_simple
.type g_regex_match_simple,@function
g_regex_match_simple:
    or edx,ecx
    jnz .Lzero
    push rsi
    call .Llookup
    pop rsi
    test rax,rax
    jz .Lzero
    xor edi,edi
    xor ecx,ecx
    jmp .Lrun
.size g_regex_match_simple,.-g_regex_match_simple

.globl g_regex_match
.type g_regex_match,@function
g_regex_match:
    test rcx,rcx
    jz .Lmatch_args
    mov qword ptr [rcx],0
.Lmatch_args:
    test edx,edx
    jnz .Lzero
    test rdi,rdi
    jz .Lzero
    mov rax,[rdi+RX_CODE]
    jmp .Lrun
.size g_regex_match,.-g_regex_match

/* Common matcher frame. rbx..r12 = subject span, eax = byte length,
 * r13 = match info (or scratch). The expression bodies can freely use rbp,
 * r14 and r15. Every success includes group 0; its default extent is the
 * entire subject. The return to the caller uses a boolean, not the count. */
.type .Lrun,@function
.Lrun:
    test rsi,rsi
    jz .Lzero
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp,MI_SIZE+8
    mov r14,rax
    mov rbx,rsi
    mov r13,rsp
    test rcx,rcx
    jz .Lvalidate
    mov r15,rcx
    mov rbp,rdi
    mov edi,MI_SIZE
    call g_malloc@PLT
    mov r13,rax
    lock inc dword ptr [rbp+RX_REFS]
    mov [rax+MI_RX],rbp
    mov [rax+MI_STR],rbx
    mov [r15],rax
.Lvalidate:
    mov rdi,rbx
    mov rsi,-1
    lea rdx,[rsp+MI_SIZE]
    call g_utf8_validate@PLT
    test eax,eax
    jz .Lfail
    mov r12,[rsp+MI_SIZE]
    mov rax,r12
    sub rax,rbx
    cmp rax,0x7fffffff
    ja .Lfail
    mov dword ptr [r13+MI_BEGIN],0
    mov [r13+MI_END],eax
    jmp r14
.Lfail:
    xor eax,eax
    jmp .Lfinish
.Lsuccess:
    mov eax,1
.Lfinish:
    mov [r13+MI_COUNT],eax
    test eax,eax
    setnz al
    movzx eax,al
    add rsp,MI_SIZE+8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

/* One or more characters in PCRE's UCP whitespace class. */
.Lblank:
    cmp rbx,r12
    je .Lfail
    mov rdi,rbx
    jmp .Ltrailing_space

/* Empty or placeholder, surrounded by possessive whitespace runs. */
.Lunknown:
    mov rdi,rbx
    call .Lspace
    cmp rax,r12
    je .Lsuccess
    mov rdi,rax
    lea rsi,[rip+.Lplaceholders]
    call .Lwords
    test rax,rax
    jz .Lfail
    mov rdi,rax
.Ltrailing_space:
    call .Lspace
    cmp rax,r12
    je .Lsuccess
    jmp .Lfail

/* First Unicode Alphabetic scalar, not just a letter category. */
.Lalpha:
    mov r15,rbx
.Lalpha_loop:
    cmp r15,r12
    je .Lfail
    mov rdi,r15
    call .Lnext
    mov r14,rdx
    mov edi,eax
    call u_isUAlphabetic_78@PLT
    test al,al
    jnz .Lalpha_hit
    mov r15,r14
    jmp .Lalpha_loop
.Lalpha_hit:
    sub r15,rbx
    sub r14,rbx
    mov [r13+MI_BEGIN],r15d
    mov [r13+MI_END],r14d
    jmp .Lsuccess

/* Identifier alternatives. Only the final .txt branch is unanchored. No
 * non-ASCII scalar casefolds to p, g, t or x. */
.Lid:
    cmp eax,4
    jb .Lid_pg
    mov edx,[r12-4]
    or edx,0x20202000
    cmp edx,0x7478742e                 /* .txt */
    jne .Lid_pg
    sub eax,4
    mov [r13+MI_BEGIN],eax
    jmp .Lsuccess
.Lid_pg:
    cmp eax,3
    jb .Lfail
    movzx edx,word ptr [rbx]
    or edx,0x2020
    cmp edx,0x6770                     /* pg */
    jne .Lid_ranges
    movzx edx,byte ptr [rbx+2]
    sub edx,'0'
    cmp edx,9
    ja .Lid_ranges
    lea rdi,[rbx+2]
    jmp .Lid_digits
.Lid_ranges:
    mov rdi,rbx
    cmp eax,32
    jae .Lid_hex
    cmp eax,16
    ja .Lfail
.Lid_letters:
    movzx eax,byte ptr [rdi]
    sub eax,'a'
    cmp eax,25
    ja .Lid_letter_count
    inc rdi
    jmp .Lid_letters
.Lid_letter_count:
    mov rax,rdi
    sub rax,rbx
    sub eax,2
    cmp eax,8
    ja .Lfail
    mov rax,r12
    sub rax,rdi
    sub eax,2
    cmp eax,4
    ja .Lfail
.Lid_digits:
    movzx eax,byte ptr [rdi]
    sub eax,'0'
    cmp eax,9
    ja .Lfail
    inc rdi
    cmp rdi,r12
    jb .Lid_digits
    jmp .Lsuccess
.Lid_hex:
    cmp eax,64
    ja .Lfail
.Lid_hex_loop:
    movzx eax,byte ptr [rdi]
    lea edx,[rax-'0']
    cmp edx,9
    jbe .Lid_hex_next
    or eax,32
    sub eax,'a'
    cmp eax,5
    ja .Lfail
.Lid_hex_next:
    inc rdi
    cmp rdi,r12
    jb .Lid_hex_loop
    jmp .Lsuccess

/* 2..7 nonempty words separated by exactly one ASCII space. After each
 * validated word the negative lookahead reduces to full-word exclusion. */
.Lname:
    xor r14d,r14d
    mov r15,rbx
.Lname_word:
    mov rbp,r15
.Lname_char:
    mov rdi,r15
    call .Lnext
    test eax,eax
    jz .Lname_endword
    cmp eax,32
    je .Lname_endword
    mov r15,rdx
    cmp eax,'.'
    je .Lname_char
    cmp eax,','
    je .Lname_char
    cmp eax,0x2019
    je .Lname_char
    cmp eax,39
    je .Lname_char
    cmp eax,'-'
    je .Lname_char
    mov edi,eax
    call u_isUAlphabetic_78@PLT
    test al,al
    jnz .Lname_char
    jmp .Lfail
.Lname_endword:
    cmp r15,rbp
    je .Lfail
    mov rdi,rbp
    lea rsi,[rip+.Lstopwords]
    call .Lwords
    cmp rax,r15
    je .Lfail
    inc r14d
    cmp r15,r12
    je .Lname_count
    cmp r14d,7
    jae .Lfail
    inc r15
    jmp .Lname_word
.Lname_count:
    cmp r14d,2
    jae .Lsuccess
    jmp .Lfail

/* Project Gutenberg byline. All variable spans use dot without DOTALL,
 * so any GLib default newline anywhere in the line precludes a match. */
.Lgutenberg:
    mov rdi,rbx
    lea rsi,[rip+.Lprojects]
    call .Lwords
    test rax,rax
    jz .Lfail
    mov rdi,rax
    cmp byte ptr [rdi],'-'
    jne .Ledition
    inc rdi
.Ledition:
    lea rsi,[rip+.Leditions]
    call .Lwords
    test rax,rax
    jz .Lfail
    cmp rax,r12
    je .Lfail
    mov r14,rax
    mov rdi,rax
    sub rax,rbx
    mov [r13+MI_BEGIN+8],eax
.Lnewline_loop:
    call .Lnext
    lea ecx,[rax-10]
    cmp ecx,3
    jbe .Lfail
    cmp eax,0x85
    je .Lfail
    sub eax,0x2028
    cmp eax,1
    jbe .Lfail
    mov rdi,rdx
    cmp rdi,r12
    jb .Lnewline_loop

    /* A comma cannot occur inside a UTF-8 sequence. Skip at least one
     * byte for the required first scalar, then take the earliest delimiter. */
.Lcomma_next:
    inc r14
    cmp r14,r12
    jae .Lfail
    cmp byte ptr [r14],','
    jne .Lcomma_next
    cmp byte ptr [r14+1],32
    jne .Lcomma_next
    lea rdi,[r14+1]
.Lbefore_by:
    inc rdi
    cmp byte ptr [rdi],32
    je .Lbefore_by
    lea rsi,[rip+.Lby]
    call .Lliteral
    test rax,rax
    jz .Lcomma_next
    cmp rax,r12
    je .Lfail
    sub r14,rbx
    mov [r13+MI_END+8],r14d
    /* The literal consumes one post-by space. A greedy run must still
     * leave at least one character for the author, even if all are spaces. */
.Lafter_by:
    cmp byte ptr [rax],32
    jne .Lauthor
    inc rax
    cmp rax,r12
    jb .Lafter_by
    dec rax
.Lauthor:
    mov r14,rax
    sub rax,rbx
    mov [r13+MI_BEGIN+16],eax
    /* First space run followed by '(#' opens the optional suffix. */
.Lauthor_next:
    inc r14
.Lauthor_scan:
    cmp r14,r12
    je .Lauthor_end
    cmp byte ptr [r14],32
    jne .Lauthor_next
    mov r15,r14
.Lauthor_spaces:
    inc r14
    cmp byte ptr [r14],32
    je .Lauthor_spaces
    cmp byte ptr [r14],'('
    jne .Lauthor_scan
    cmp byte ptr [r14+1],'#'
    jne .Lauthor_next
    mov r14,r15
.Lauthor_end:
    sub r14,rbx
    mov [r13+MI_END+16],r14d
    mov eax,3
    jmp .Lfinish

/* Longest suffix of adjacent tags. r15 is the start of the current chain
 * including spaces. Never carry a chain over a stray byte or malformed tag.
 * Both opener and closer are classes: mismatched brackets are legal. */
.Ltags:
    mov r14,rbx
    mov r15,rbx
.Ltag_scan:
    cmp r14,r12
    je .Lfail
    mov al,[r14]
    cmp al,32
    je .Ltag_space
    cmp al,'['
    je .Ltag_open
    cmp al,'('
    je .Ltag_open
.Ltag_reset:
    inc r14
    mov r15,r14
    jmp .Ltag_scan
.Ltag_space:
    inc r14
    jmp .Ltag_scan
.Ltag_open:
    lea rbp,[r14+1]
    mov al,[rbp]
    or al,32
    cmp al,'v'
    je .Lversion_component
    mov rdi,rbp
    lea rsi,[rip+.Lformats]
    call .Lwords
    test rax,rax
    jz .Ltag_reset
    mov rbp,rax
    jmp .Ltag_close
.Lversion_component:
    inc rbp
.Lversion_digit:
    mov rdi,rbp
    call .Lnext
    mov rbp,rdx
    lea ecx,[rax-'0']
    cmp ecx,9
    jbe .Lversion_more
    cmp eax,128
    jb .Ltag_reset
    mov edi,eax
    call u_charType_78@PLT
    cmp al,9                          /* U_DECIMAL_DIGIT_NUMBER */
    jne .Ltag_reset
.Lversion_more:
    mov al,[rbp]
    cmp al,'.'
    je .Lversion_component
    cmp al,']'
    je .Ltag_valid
    cmp al,')'
    jne .Lversion_digit
.Ltag_valid:
    lea r14,[rbp+1]
    cmp r14,r12
    jne .Ltag_scan
    sub r15,rbx
    mov [r13+MI_BEGIN],r15d
    jmp .Lsuccess
.Ltag_close:
    cmp byte ptr [rbp],']'
    je .Ltag_valid
    cmp byte ptr [rbp],')'
    je .Ltag_valid
    jmp .Ltag_reset

/* Reverse anchored path scan. The final file component may be empty and
 * may itself be a dot. Only '/+.' components between directories collapse. */
.Linbox:
    mov rdi,r12
.Lfile:
    cmp rdi,rbx
    je .Lfail
    cmp byte ptr [rdi-1],'/'
    je .Linbox_sep
    dec rdi
    jmp .Lfile
.Linbox_sep:
    call .Ldirs
    mov rax,rdi
    sub rax,rbx
    cmp rax,10
    jb .Lfail
    cmp byte ptr [rdi-5],'i'
    jne .Lfail
    cmp dword ptr [rdi-4],0x786f626e    /* nbox */
    jne .Lfail
    sub rdi,5
    cmp byte ptr [rdi-1],'/'
    jne .Lfail
    call .Ldirs
    mov rax,rdi
    sub rax,rbx
    cmp rax,4
    jb .Lfail
    cmp dword ptr [rdi-4],0x63726966    /* firc */
    jne .Lfail
    sub eax,4
    jz .Lsuccess
    cmp byte ptr [rdi-5],'/'
    jne .Lfail
    dec eax
    mov [r13+MI_BEGIN],eax
    jmp .Lsuccess
.size .Lrun,.-.Lrun

/* Back up from just past a slash. rbx = lower bound, rdi = in/out. */
.Ldirs:
    dec rdi
    cmp rdi,rbx
    je .Ldirs_end
    cmp byte ptr [rdi-1],'/'
    je .Ldirs
    cmp byte ptr [rdi-1],'.'
    jne .Ldirs_end
    dec rdi
    cmp rdi,rbx
    je .Ldirs_end
    cmp byte ptr [rdi-1],'/'
    je .Ldirs
    inc rdi
.Ldirs_end:
    ret

/* rdi is at a scalar boundary in a validated C string. Return scalar in
 * eax, next pointer in rdx. Callers never advance past a zero scalar. */
.Lnext:
    movzx eax,byte ptr [rdi]
    lea rdx,[rdi+1]
    cmp eax,128
    jb .Lnext_done
    push rdi
    call g_utf8_get_char@PLT
    pop rdx
    add rdx,2
    cmp eax,0x800
    jb .Lnext_done
    inc rdx
    cmp eax,0x10000
    jb .Lnext_done
    inc rdx
.Lnext_done:
    ret

/* Skip PCRE2 UCP \s = horizontal and vertical whitespace. This includes
 * U+180E, unlike Unicode White_Space, and VT and NEL unlike GLib isspace. */
.Lspace:
    sub rsp,8
    jmp .Lspace_loop
.Lspace_next:
    mov rdi,rdx
.Lspace_loop:
    mov [rsp],rdi
    call .Lnext
    cmp eax,32
    je .Lspace_next
    lea ecx,[rax-9]
    cmp ecx,4
    jbe .Lspace_next
    cmp eax,0x85
    je .Lspace_next
    cmp eax,0xa0
    je .Lspace_next
    cmp eax,0x1680
    je .Lspace_next
    cmp eax,0x180e
    je .Lspace_next
    lea ecx,[rax-0x2000]
    cmp ecx,10
    jbe .Lspace_next
    cmp eax,0x2028
    je .Lspace_next
    cmp eax,0x2029
    je .Lspace_next
    cmp eax,0x202f
    je .Lspace_next
    cmp eax,0x205f
    je .Lspace_next
    cmp eax,0x3000
    je .Lspace_next
    pop rax
    ret

/* rdi = subject, rsi = double-NUL-terminated list of literals. */
.Lwords:
    push rbx
    push r12
    sub rsp,8
    mov rbx,rdi
    mov r12,rsi
.Lword_try:
    mov rdi,rbx
    mov rsi,r12
    call .Lliteral
    test rax,rax
    jnz .Lwords_done
.Lword_skip:
    cmp byte ptr [r12],0
    lea r12,[r12+1]
    jne .Lword_skip
    cmp byte ptr [r12],0
    jne .Lword_try
.Lwords_done:
    add rsp,8
    pop r12
    pop rbx
    ret

/* Caseless lower-ASCII literal prefix. Return the byte past it, or NULL.
 * Default Unicode simple folding handles e.g. the Kelvin sign for 'k'. */
.Lliteral:
    push rbx
    push r12
    sub rsp,8
    mov rbx,rdi
    mov r12,rsi
.Lliteral_next:
    mov rax,rbx
    cmp byte ptr [r12],0
    je .Lliteral_done
    movzx eax,byte ptr [rbx]
    cmp eax,128
    jae .Lliteral_unicode
    inc rbx
    lea ecx,[rax-'A']
    cmp ecx,25
    ja .Lliteral_cmp
    add eax,32
    jmp .Lliteral_cmp
.Lliteral_unicode:
    mov rdi,rbx
    call .Lnext
    mov rbx,rdx
    mov edi,eax
    xor esi,esi
    call u_foldCase_78@PLT
.Lliteral_cmp:
    movzx ecx,byte ptr [r12]
    cmp eax,ecx
    jne .Lliteral_no
    inc r12
    jmp .Lliteral_next
.Lliteral_no:
    xor eax,eax
.Lliteral_done:
    add rsp,8
    pop r12
    pop rbx
    ret

.section .note.GNU-stack,"",@progbits
