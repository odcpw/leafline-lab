#include "abi.inc"

/* The metadata scanner sees physical TXT lines or EPUB blocks. It never removes
 * a title page from the text: byte positions used by the reader stay intact.
 * Each invocation owns its own scanner and temporary strings (also on workers).
 */
.section .rodata
.Lempty:      .asciz ""
.Ltext:       .asciz "Text"
.Luntitled:   .asciz "Untitled book"
.Lendlines:   .asciz "\r\n"
.Lunder:      .asciz "_"
.Ldash:       .asciz " - "
              .asciz " – "
              .asciz " — "
              .byte 0
.Lbysep:      .asciz " by "
.Lstart:      .asciz "*** START"
.Ltitle:      .asciz "title"
.Lauthor:     .asciz "author"
.Lby:         .asciz "by "
.Lchapter:    .asciz "chapter "
.Lpunct:      .asciz ".:!?"

/* GRegex uses UTF-8 PCRE2. Only constant expressions are compiled. */
.Lblank_re:
    .asciz "(*UCP)\\A\\s++\\z"
.Lalpha_re:
    .asciz "\\p{Alphabetic}"
.Lunknown_re:
    .asciz "(*UCP)(?i)\\A\\s*+(?:unknown(?: author| title)?|author unknown|untitled(?: book| document)?|no (?:author|title)|n/a|none|null|-)?\\s*+\\z"
.Lid_re:
    .asciz "\\A(?:[a-z]{2,10}[0-9]{2,6}|[a-fA-F0-9]{32,64}|(?i:pg[0-9]++))\\z|(?i:\\.txt)\\z"
.Lname_re:
    .ascii "(?i)\\A(?!(?:.* )?(?:and|the|of|in|a|volume|book|chapter|part)(?: |\\z))"
    .asciz "[\\p{Alphabetic}.,’'-]++(?: [\\p{Alphabetic}.,’'-]++){1,6}\\z"
.Lgutenberg_re:
    .asciz "(?i)\\A(?:the )?project gutenberg (?:e-?book|e-?text) of (.+?), +by +(.+?)(?: +\\(#.*)?\\z"
.Ltags_re:
    .asciz "(*UCP)(?i)(?: *+[[(](?:pg|project gutenberg|epub|txt|v\\d++(?:\\.\\d++)*+|retail)[])])++\\z"
.Linbox_re:
    .asciz "(?:\\A|/)firc(?:/+\\.)*/+inbox(?:/+\\.)*/+[^/]*\\z"

.text
/* Clean a writable valid UTF-8 string in place. Return its new terminating
 * byte's address. The write cursor never overtakes the read cursor. r13d is
 * 0 at the beginning, 1 in a word, 2 while a separating space is pending. */
.type .Lclean,@function
.Lclean:
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12,rdi
    xor r13d,r13d
.Lclean_more:
    movzx eax,byte ptr [rbx]
    test eax,eax
    jz .Lclean_end
    cmp eax,128
    jae .Lclean_unicode
    cmp eax,32
    je .Lclean_ws
    jb .Lclean_low
    cmp eax,127
    je .Lclean_drop
.Lclean_keep:
    cmp r13d,2
    jne .Lclean_copy
    mov byte ptr [r12],32
    inc r12
.Lclean_copy:
    mov r13d,1
.Lclean_byte:
    mov al,[rbx]
    mov [r12],al
    inc rbx
    inc r12
    mov al,[rbx]
    and al,0xc0
    cmp al,0x80
    je .Lclean_byte
    jmp .Lclean_more
.Lclean_unicode:
    mov rdi,rbx
    call g_utf8_get_char@PLT
    cmp eax,0x85
    je .Lclean_ws
    cmp eax,0x9f
    jbe .Lclean_drop
    /* Keep the terminal-safe text convention of the Blood reader. */
    cmp eax,0xad
    je .Lclean_drop
    cmp eax,0xfeff
    je .Lclean_drop
    cmp eax,0x200b
    je .Lclean_drop
    cmp eax,0x2060
    je .Lclean_drop
    lea edx,[rax-0x202a]
    cmp edx,4
    jbe .Lclean_drop
    mov edi,eax
    call g_unichar_isspace@PLT
    test eax,eax
    jnz .Lclean_ws
    jmp .Lclean_keep
.Lclean_low:
    sub eax,9
    cmp eax,4
    ja .Lclean_drop
.Lclean_ws:
    test r13d,r13d
    jz .Lclean_drop
    mov r13d,2
.Lclean_drop:
    inc rbx
    mov al,[rbx]
    and al,0xc0
    cmp al,0x80
    je .Lclean_drop
    jmp .Lclean_more
.Lclean_end:
    mov byte ptr [r12],0
    mov rax,r12
    pop r13
    pop r12
    pop rbx
    ret

/* Placeholders apply to authors as well as titles. Legacy identifiers, hashes
 * and .txt names are title-specific; an ordinary numeric title is usable. */
.globl weak_author
.type weak_author,@function
weak_author:
    test rdi,rdi
    jz .Lweak_yes
    cmp byte ptr [rdi],0
    je .Lweak_yes
    push rdi
    mov rsi,-1
    xor edx,edx
    call g_utf8_validate@PLT
    pop rsi
    test eax,eax
    jz .Lweak_yes
    lea rdi,[rip+.Lunknown_re]
    xor edx,edx
    xor ecx,ecx
    jmp g_regex_match_simple@PLT
.Lweak_yes:
    mov eax,1
    ret
.size weak_author,.-weak_author

.globl weak_title
.type weak_title,@function
weak_title:
    push rbx
    mov rbx,rdi
    call weak_author@PLT
    test eax,eax
    jnz .Lweak_return
    mov rsi,rbx
    lea rdi,[rip+.Lid_re]
    xor edx,edx
    xor ecx,ecx
    call g_regex_match_simple@PLT
.Lweak_return:
    pop rbx
    ret
.size weak_title,.-weak_title

/* A byline or filename split needs stronger evidence than a labelled Author. */
.type .Lplausible,@function
.Lplausible:
    push rbx
    mov rbx,rdi
    call weak_author@PLT
    test eax,eax
    jnz .Lbad_name
    lea rdi,[rip+.Lname_re]
    mov rsi,rbx
    xor edx,edx
    xor ecx,ecx
    pop rbx
    jmp g_regex_match_simple@PLT
.Lbad_name:
    xor eax,eax
    pop rbx
    ret

/* capture(pattern, string) -> owned GMatchInfo or NULL. Match info holds a
 * reference to its regex, but borrows the input until g_match_info_free. */
.type .Lcapture,@function
.Lcapture:
    push rbx
    push r12
    sub rsp,8
    mov r12,rsi
    mov qword ptr [rsp],0
    xor esi,esi
    xor edx,edx
    xor ecx,ecx
    call g_regex_new@PLT
    test rax,rax
    jz .Lcapture_return
    mov rbx,rax
    mov rdi,rax
    mov rsi,r12
    xor edx,edx
    mov rcx,rsp
    call g_regex_match@PLT
    mov r12d,eax
    mov rdi,rbx
    call g_regex_unref@PLT
    mov rax,[rsp]
    test r12d,r12d
    jnz .Lcapture_return
    mov rdi,rax
    call g_match_info_free@PLT
    xor eax,eax
.Lcapture_return:
    add rsp,8
    pop r12
    pop rbx
    ret

/* key(text, alphabetic_regex). Unicode Alphabetic also includes vowel signs
 * not covered by GLib isalnum. Check these against one scalar at a time:
 * global replacement can repeatedly validate long, punctuated OPF strings.
 * Lowercase per codepoint, without locale-dependent case folding. */
.type .Lkey,@function
.Lkey:
    push rbx
    push r12
    push r13
    sub rsp,16
    mov [rsp+8],rsi
    mov rbx,rdi
    xor edi,edi
    call g_string_new@PLT
    mov r12,rax
.Lkey_loop:
    cmp byte ptr [rbx],0
    je .Lkey_end
    mov rdi,rbx
    call g_utf8_get_char@PLT
    mov r13d,eax
    mov edi,eax
    call g_unichar_isalnum@PLT
    test eax,eax
    jnz .Lkey_lower
    cmp r13d,128
    jb .Lkey_next
    mov qword ptr [rsp],0
    mov edi,r13d
    mov rsi,rsp
    call g_unichar_to_utf8@PLT
    mov rdi,[rsp+8]
    mov rsi,rsp
    xor edx,edx
    xor ecx,ecx
    call g_regex_match@PLT
    test eax,eax
    jz .Lkey_next
.Lkey_lower:
    mov edi,r13d
    call g_unichar_tolower@PLT
    mov esi,eax
    mov rdi,r12
    call g_string_append_unichar@PLT
    cmp r13d,0x130
    jne .Lkey_next
    mov rdi,r12
    mov esi,0x307
    call g_string_append_unichar@PLT
.Lkey_next:
    inc rbx
    mov al,[rbx]
    and al,0xc0
    cmp al,0x80
    je .Lkey_next
    jmp .Lkey_loop
.Lkey_end:
    mov rdi,r12
    xor esi,esi
    add rsp,16
    pop r13
    pop r12
    pop rbx
    jmp g_string_free@PLT

/* Comparison failures must never attach a byline to a different work. */
.type .Lsame,@function
.Lsame:
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12,rsi
    lea rdi,[rip+.Lalpha_re]
    xor esi,esi
    xor edx,edx
    xor ecx,ecx
    call g_regex_new@PLT
    test rax,rax
    jz .Lsame_return
    mov r13,rax
    mov rdi,rbx
    mov rsi,r13
    call .Lkey
    mov rbx,rax
    mov rdi,r12
    mov rsi,r13
    call .Lkey
    mov r12,rax
    mov rdi,r13
    call g_regex_unref@PLT
    xor r13d,r13d
    mov rdi,rbx
    mov rsi,r12
    call strcmp@PLT
    test eax,eax
    sete r13b
    mov rdi,rbx
    call g_free@PLT
    mov rdi,r12
    call g_free@PLT
    mov eax,r13d
.Lsame_return:
    pop r13
    pop r12
    pop rbx
    ret

/* fill(&{title,author}, work, writer). All source strings are borrowed;
 * a missing field is NULL or empty. Don't attach an author's name taken
 * from an advert or other different work. */
.type .Lfill,@function
.Lfill:
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12,rsi
    mov r13,rdx
    test rdx,rdx
    jz .Lfill_title
    mov rax,[rbx+8]
    test rax,rax
    jz .Lfill_check
    cmp byte ptr [rax],0
    jne .Lfill_title
.Lfill_check:
    mov rdi,[rbx]
    test rdi,rdi
    jz .Lfill_author
    cmp byte ptr [rdi],0
    je .Lfill_author
    test r12,r12
    jz .Lfill_author
    cmp byte ptr [r12],0
    je .Lfill_author
    mov rsi,r12
    call .Lsame
    test eax,eax
    jz .Lfill_done
.Lfill_author:
    mov rdi,[rbx+8]
    call g_free@PLT
    mov rdi,r13
    call g_strdup@PLT
    mov [rbx+8],rax
.Lfill_title:
    test r12,r12
    jz .Lfill_done
    mov rdi,[rbx]
    test rdi,rdi
    jz .Lfill_work
    cmp byte ptr [rdi],0
    jne .Lfill_done
.Lfill_work:
    call g_free@PLT
    mov rdi,r12
    call g_strdup@PLT
    mov [rbx],rax
.Lfill_done:
    pop r13
    pop r12
    pop rbx
    ret

/* Return a borrowed slice of the cleaned filename stem. Accept only a u32
 * transfer number and require either the fIRC inbox or a long numeric prefix
 * followed by a conventional author-title separator. The path is borrowed. */
.type .Ltransfer,@function
.Ltransfer:
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12,rsi
    mov r13,rdi
    cmp byte ptr [r13],'+'
    jne .Lid_start
    inc r13
.Lid_start:
    mov rdx,r13
    xor eax,eax
    mov ecx,0xffffffff
.Lid_digit:
    movzx edi,byte ptr [r13]
    sub edi,'0'
    cmp edi,9
    ja .Lid_end
    imul rax,rax,10
    add rax,rdi
    cmp rax,rcx
    ja .Lid_keep
    inc r13
    jmp .Lid_digit
.Lid_end:
    cmp r13,rdx
    je .Lid_keep
    cmp byte ptr [r13],'-'
    jne .Lid_keep
    cmp byte ptr [r13+1],32
    je .Lid_keep
    mov rax,r13
    sub rax,rbx
    inc r13
    cmp rax,6
    jb .Lid_inbox
    mov rdi,r13
    lea rsi,[rip+.Ldash]
    call strstr@PLT
    test rax,rax
    jnz .Lid_remove
.Lid_inbox:
    lea rdi,[rip+.Linbox_re]
    mov rsi,r12
    xor edx,edx
    xor ecx,ecx
    call g_regex_match_simple@PLT
    test eax,eax
    jz .Lid_keep
.Lid_remove:
    mov rbx,r13
.Lid_keep:
    mov rax,rbx
    pop r13
    pop r12
    pop rbx
    ret

/* Filename is a last resort. Keep storage for both halves alive through fill;
 * restore the separator when a split is rejected and try the next convention. */
.type .Lfilename,@function
.Lfilename:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,32
    lea rbx,[rdi+B_TITLE]
    mov rdi,[rdi+B_PATH]
    test rdi,rdi
    jz .Lfilename_end
    cmp byte ptr [rdi],0
    je .Lfilename_end
    mov rsi,-1
    call g_utf8_make_valid@PLT
    mov [rsp],rax
    mov rdi,rax
    call g_path_get_basename@PLT
    mov [rsp+8],rax
    mov r12,rax
    mov rdi,rax
    mov esi,'.'
    call strrchr@PLT
    cmp rax,r12
    jbe .Lstem
    mov byte ptr [rax],0
.Lstem:
    mov rdi,r12
    lea rsi,[rip+.Lunder]
    mov edx,32
    call g_strdelimit@PLT
    mov rdi,r12
    call .Lclean
    mov rdi,r12
    mov rsi,[rsp]
    call .Ltransfer
    mov r12,rax
    lea rdi,[rip+.Ltags_re]
    mov rsi,r12
    call .Lcapture
    test rax,rax
    jz .Lstem_split
    mov r13,rax
    mov rdi,rax
    xor esi,esi
    lea rdx,[rsp+16]
    lea rcx,[rsp+20]
    call g_match_info_fetch_pos@PLT
    mov r14d,eax
    mov rdi,r13
    call g_match_info_free@PLT
    test r14d,r14d
    jz .Lstem_split
    mov eax,[rsp+16]
    mov byte ptr [r12+rax],0
.Lstem_split:
    lea r13,[rip+.Ldash]
.Lsplit_try:
    cmp byte ptr [r13],0
    je .Lsplit_by
    mov rdi,r13
    call strlen@PLT
    lea r14,[r13+rax+1]
    mov [rsp+16],rax
    mov rdi,r12
    mov rsi,r13
    call strstr@PLT
    test rax,rax
    jz .Lsplit_next
    mov r15,rax
    add [rsp+16],rax
    mov byte ptr [r15],0
    mov rdi,r12
    mov rsi,[rbx]
    call .Lsame
    test eax,eax
    jnz .Lright_author
    mov rdi,[rsp+16]
    mov rsi,[rbx+8]
    call .Lsame
    test eax,eax
    jnz .Lright_author
    mov rdi,r12
    call .Lplausible
    test eax,eax
    jz .Lright_author
    mov rsi,[rsp+16]
    cmp byte ptr [rsi],0
    je .Lsplit_restore
    mov rdx,r12
    jmp .Lstem_fill
.Lright_author:
    mov rdi,[rsp+16]
    call .Lplausible
    test eax,eax
    jz .Lsplit_restore
    cmp byte ptr [r12],0
    je .Lsplit_restore
    mov rsi,r12
    mov rdx,[rsp+16]
    jmp .Lstem_fill
.Lsplit_restore:
    mov byte ptr [r15],32
.Lsplit_next:
    mov r13,r14
    jmp .Lsplit_try
.Lsplit_by:
    mov rdi,r12
    lea rsi,[rip+.Lbysep]
    call g_strrstr@PLT
    test rax,rax
    jz .Lstem_alone
    mov r15,rax
    lea rdi,[rax+4]
    call .Lplausible
    test eax,eax
    jz .Lstem_alone
    mov byte ptr [r15],0
    mov rsi,r12
    lea rdx,[r15+4]
    jmp .Lstem_fill
.Lstem_alone:
    mov rsi,r12
    xor edx,edx
.Lstem_fill:
    mov rdi,rbx
    call .Lfill
    mov rdi,[rsp+8]
    call g_free@PLT
    mov rdi,[rsp]
    call g_free@PLT
.Lfilename_end:
    add rsp,32
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* Scanner state, all five string slots owned or NULL. The labels are a
 * separate pair so they can be reconciled with a byline before the OPF. */
.equ M_TITLE,0
.equ M_AUTHOR,8
.equ M_WORK,16
.equ M_WRITER,24
.equ M_PREV,32
.equ M_LINES,40
.equ M_COUNT,44
.equ M_BUDGET,48
.equ M_SIZE,64

.type .Lfront_init,@function
.Lfront_init:
    xor eax,eax
    mov ecx,M_SIZE/8
    rep stosq
    mov dword ptr [rdi-M_SIZE+M_LINES],64
    mov dword ptr [rdi-M_SIZE+M_BUDGET],16384
    ret

.type .Lfront_free,@function
.Lfront_free:
    push rbx
    mov rbx,rdi
    mov rdi,[rbx+M_TITLE]
    call g_free@PLT
    mov rdi,[rbx+M_AUTHOR]
    call g_free@PLT
    mov rdi,[rbx+M_WORK]
    call g_free@PLT
    mov rdi,[rbx+M_WRITER]
    call g_free@PLT
    mov rdi,[rbx+M_PREV]
    pop rbx
    jmp g_free@PLT

/* Consume a cleaned line with its pre-normalization byte length. Count
 * physical lines before skipping blanks; byte budget and byline positions
 * count only nonblank lines. The 512-byte cap bounds all regex subjects. */
.type .Lfront_line,@function
.Lfront_line:
    cmp dword ptr [rdi+M_LINES],0
    je .Lfront_ret
    dec dword ptr [rdi+M_LINES]
    cmp byte ptr [rsi],0
    je .Lfront_ret
    cmp edx,[rdi+M_BUDGET]
    jbe .Lfront_charge
    mov dword ptr [rdi+M_LINES],0
.Lfront_ret:
    ret
.Lfront_charge:
    sub [rdi+M_BUDGET],edx
    inc dword ptr [rdi+M_COUNT]
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12,rsi
    cmp edx,512
    ja .Lforget_prev
    mov rdi,r12
    lea rsi,[rip+.Lstart]
    mov edx,9
    call strncmp@PLT
    test eax,eax
    jz .Lfront_stop
    /* clean() has already made each run of whitespace a single space. */
    mov rdi,r12
    lea rsi,[rip+.Ltitle]
    mov edx,5
    call g_ascii_strncasecmp@PLT
    test eax,eax
    jnz .Ltry_author
    lea r13,[r12+5]
    mov edx,M_TITLE
    jmp .Llabel
.Ltry_author:
    mov rdi,r12
    lea rsi,[rip+.Lauthor]
    mov edx,6
    call g_ascii_strncasecmp@PLT
    test eax,eax
    jnz .Ltry_byline
    lea r13,[r12+6]
    mov edx,M_AUTHOR
.Llabel:
    cmp qword ptr [rbx+rdx],0
    jne .Ltry_byline
    cmp byte ptr [r13],32
    jne .Lcolon
    inc r13
.Lcolon:
    cmp byte ptr [r13],':'
    jne .Ltry_byline
    inc r13
    cmp byte ptr [r13],32
    jne .Lvalue
    inc r13
.Lvalue:
    mov rdi,r13
    test edx,edx
    jnz .Lauthor_value
    call weak_title@PLT
    test eax,eax
    jnz .Ltry_byline
    mov rdi,r13
    call g_strdup@PLT
    mov [rbx+M_TITLE],rax
    cmp qword ptr [rbx+M_AUTHOR],0
    jne .Lfront_stop
    jmp .Ltry_byline
.Lauthor_value:
    call weak_author@PLT
    test eax,eax
    jnz .Ltry_byline
    mov rdi,r13
    call g_strdup@PLT
    mov [rbx+M_AUTHOR],rax
    cmp qword ptr [rbx+M_TITLE],0
    je .Ltry_byline
.Lfront_stop:
    mov dword ptr [rbx+M_LINES],0
    jmp .Lfront_done
.Ltry_byline:
    cmp dword ptr [rbx+M_COUNT],6
    ja .Lfront_done
    lea rdi,[rip+.Lgutenberg_re]
    mov rsi,r12
    call .Lcapture
    test rax,rax
    jz .Lsimple_byline
    mov r13,rax
    mov rdi,[rbx+M_WORK]
    call g_free@PLT
    mov rdi,[rbx+M_WRITER]
    call g_free@PLT
    mov rdi,r13
    mov esi,1
    call g_match_info_fetch@PLT
    mov [rbx+M_WORK],rax
    mov rdi,r13
    mov esi,2
    call g_match_info_fetch@PLT
    mov [rbx+M_WRITER],rax
    mov rdi,r13
    call g_match_info_free@PLT
    jmp .Lforget_prev
.Lsimple_byline:
    cmp dword ptr [rbx+M_COUNT],4
    ja .Lforget_prev
    cmp qword ptr [rbx+M_WORK],0
    jne .Lforget_prev
    mov r13,[rbx+M_PREV]
    test r13,r13
    jz .Lremember
    mov rdi,r12
    lea rsi,[rip+.Lby]
    mov edx,3
    call g_ascii_strncasecmp@PLT
    test eax,eax
    jnz .Lremember
    lea rdi,[r12+3]
    call .Lplausible
    test eax,eax
    jz .Lremember
    mov rdi,r13
    lea rsi,[rip+.Lchapter]
    mov edx,8
    call g_ascii_strncasecmp@PLT
    test eax,eax
    jz .Lremember
    mov rdi,r13
    call strlen@PLT
    movzx esi,byte ptr [r13+rax-1]
    lea rdi,[rip+.Lpunct]
    call strchr@PLT
    test rax,rax
    jnz .Lremember
    mov [rbx+M_WORK],r13
    mov qword ptr [rbx+M_PREV],0
    lea rdi,[r12+3]
    call g_strdup@PLT
    mov [rbx+M_WRITER],rax
    jmp .Lfront_done
.Lremember:
    mov rdi,r12
    call strlen@PLT
    cmp rax,150
    ja .Lforget_prev
    mov rdi,[rbx+M_PREV]
    call g_free@PLT
    mov rdi,r12
    call g_strdup@PLT
    mov [rbx+M_PREV],rax
    jmp .Lfront_done
.Lforget_prev:
    mov rdi,[rbx+M_PREV]
    call g_free@PLT
    mov qword ptr [rbx+M_PREV],0
.Lfront_done:
    pop r13
    pop r12
    pop rbx
    ret

/* Normalize book-owned OPF strings and clear only unusable fields. */
.type .Lprepare,@function
.Lprepare:
    push rbx
    mov rbx,rdi
    mov rdi,[rbx+B_TITLE]
    call .Lclean
    mov rdi,[rbx+B_TITLE]
    call weak_title@PLT
    test eax,eax
    jz .Lprepare_author
    mov rax,[rbx+B_TITLE]
    mov byte ptr [rax],0
.Lprepare_author:
    mov rdi,[rbx+B_AUTHOR]
    call .Lclean
    mov rdi,[rbx+B_AUTHOR]
    call weak_author@PLT
    test eax,eax
    jz .Lneeds
    mov rax,[rbx+B_AUTHOR]
    mov byte ptr [rax],0
.Lneeds:
    mov rax,[rbx+B_TITLE]
    cmp byte ptr [rax],0
    je .Lprepare_missing
    mov rax,[rbx+B_AUTHOR]
    cmp byte ptr [rax],0
    je .Lprepare_missing
    xor eax,eax
    pop rbx
    ret
.Lprepare_missing:
    mov eax,1
    pop rbx
    ret

/* Resolve a completed scan in confidence order; consumes the front strings. */
.type .Lresolve,@function
.Lresolve:
    push rbx
    push r12
    sub rsp,8
    mov rbx,rdi
    mov r12,rsi
    mov rdi,r12
    mov rsi,[r12+M_WORK]
    mov rdx,[r12+M_WRITER]
    call .Lfill
    lea rdi,[rbx+B_TITLE]
    mov rsi,[r12+M_TITLE]
    mov rdx,[r12+M_AUTHOR]
    call .Lfill
    mov rdi,r12
    call .Lfront_free
    mov rax,[rbx+B_TITLE]
    cmp byte ptr [rax],0
    je .Lresolve_file
    mov rax,[rbx+B_AUTHOR]
    cmp byte ptr [rax],0
    jne .Lresolve_return
.Lresolve_file:
    mov rdi,rbx
    call .Lfilename
    mov rdi,[rbx+B_TITLE]
    cmp byte ptr [rdi],0
    jne .Lresolve_return
    call g_free@PLT
    lea rdi,[rip+.Luntitled]
    call g_strdup@PLT
    mov [rbx+B_TITLE],rax
.Lresolve_return:
    add rsp,8
    pop r12
    pop rbx
    ret

/* void metadata(Book *book) — EPUB uses blocks across spine entries. Only
 * copy blocks eligible for labels (at most 512 bytes plus the terminator). */
.equ META_BUF,M_SIZE+8
.equ META_FRAME,M_SIZE+16+512
.globl metadata
.type metadata,@function
metadata:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,META_FRAME
    mov rbx,rdi
    call .Lprepare
    test eax,eax
    jz .Lmeta_return
    mov rdi,rsp
    call .Lfront_init
    xor r12d,r12d
.Lmeta_chapter:
    mov rax,[rbx+B_CHS]
    cmp r12d,[rax+PA_LEN]
    jae .Lmeta_resolve
    mov rax,[rax+PA_DATA]
    mov rax,[rax+r12*8]
    mov r13,[rax+C_BLOCKS]
    inc r12d
    xor r14d,r14d
.Lmeta_block:
    cmp dword ptr [rsp+M_LINES],0
    je .Lmeta_resolve
    cmp r14d,[r13+PA_LEN]
    jae .Lmeta_chapter
    mov rax,[r13+PA_DATA]
    mov r15,[rax+r14*8]
    inc r14d
    mov rdi,r15
    call strlen@PLT
    mov [rsp+M_SIZE],eax
    cmp rax,512
    ja .Lmeta_long
    lea rdi,[rsp+META_BUF]
    mov rsi,r15
    lea rdx,[rax+1]
    call memcpy@PLT
    mov r15,rax
    mov rdi,rax
    call .Lclean
    jmp .Lmeta_charge
.Lmeta_long:
    /* Long nonblank blocks consume the budget but cannot be metadata. */
    lea rdi,[rip+.Lblank_re]
    mov rsi,r15
    xor edx,edx
    xor ecx,ecx
    call g_regex_match_simple@PLT
    test eax,eax
    jz .Lmeta_charge
    lea r15,[rip+.Lempty]
.Lmeta_charge:
    mov rdi,rsp
    mov rsi,r15
    mov edx,[rsp+M_SIZE]
    call .Lfront_line
    jmp .Lmeta_block
.Lmeta_resolve:
    mov rdi,rbx
    mov rsi,rsp
    call .Lresolve
.Lmeta_return:
    add rsp,META_FRAME
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size metadata,.-metadata

/* Add an owned paragraph, or fail at the reader's block limit. */
.type .Lflush,@function
.Lflush:
    test rsi,rsi
    jz .Lflush_ok
    mov rdi,[rdi+C_BLOCKS]
    xor eax,eax
    cmp dword ptr [rdi+PA_LEN],250000
    jae .Lflush_return
    push rdi
    mov rdi,rsi
    call g_strdup@PLT
    mov rsi,rax
    mov rdi,[rsp]
    call g_ptr_array_add@PLT
    add rsp,8
.Lflush_ok:
    mov eax,1
.Lflush_return:
    ret

/* int txt_parse(Book *book, const char *text, size_t len).
 * Validate the bounded span before making our only scratch copy. Neither
 * strpbrk nor a Unicode operation ever reads past the caller's supplied span.
 * r13 = physical line, r14..r15 = joined paragraph in the same scratch buffer.
 * No changes to Book until we know there is at least one readable paragraph.
 */
.equ TXT_BASE,M_SIZE
.equ TXT_NEXT,M_SIZE+8
.equ TXT_END,M_SIZE+16
.equ TXT_LEN,M_SIZE+24
.globl txt_parse
.type txt_parse,@function
txt_parse:
    xor eax,eax
    test rdi,rdi
    jz .Ltxt_reject
    test rsi,rsi
    jz .Ltxt_reject
    lea rcx,[rdx-1]
    cmp rcx,8388607
    ja .Ltxt_reject
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,M_SIZE+32
    mov rbx,rdi
    mov r13,rsi
    mov r14,rdx
    mov rdi,rsi
    mov rsi,rdx
    xor edx,edx
    call g_utf8_validate@PLT
    test eax,eax
    jz .Ltxt_return
    mov rdi,r13
    mov rsi,r14
    call g_strndup@PLT
    mov [rsp+TXT_BASE],rax
    mov r13,rax
    mov rdi,rsp
    call .Lfront_init
    lea rdi,[rip+.Lempty]
    call chapter_new@PLT
    mov r12,rax
    test rax,rax
    jz .Ltxt_free_scratch
    xor r14d,r14d
    xor r15d,r15d
.Ltxt_bom:
    cmp byte ptr [r13],0xef
    jne .Ltxt_line
    cmp byte ptr [r13+1],0xbb
    jne .Ltxt_line
    cmp byte ptr [r13+2],0xbf
    jne .Ltxt_line
    add r13,3
    jmp .Ltxt_bom
.Ltxt_line:
    cmp byte ptr [r13],0
    je .Ltxt_last
    mov rdi,r13
    lea rsi,[rip+.Lendlines]
    call strpbrk@PLT
    test rax,rax
    jnz .Ltxt_break
    mov rdi,r13
    call strlen@PLT
    lea rdx,[r13+rax]
    jmp .Ltxt_span
.Ltxt_break:
    lea rdx,[rax+1]
    cmp byte ptr [rax],13
    jne .Ltxt_cut
    cmp byte ptr [rdx],10
    jne .Ltxt_cut
    inc rdx
.Ltxt_cut:
    mov byte ptr [rax],0
    sub rax,r13
.Ltxt_span:
    mov [rsp+TXT_NEXT],rdx
    mov [rsp+TXT_LEN],eax
    mov rdi,r13
    call .Lclean
    mov [rsp+TXT_END],rax
    cmp dword ptr [rsp+M_LINES],0
    je .Ltxt_paragraph
    mov rdi,rsp
    mov rsi,r13
    mov edx,[rsp+TXT_LEN]
    call .Lfront_line
.Ltxt_paragraph:
    mov rax,[rsp+TXT_END]
    cmp rax,r13
    je .Ltxt_blank
    test r14,r14
    jnz .Ltxt_append
    mov r14,r13
    mov r15,rax
    jmp .Ltxt_next
.Ltxt_append:
    /* The consumed newline guarantees space for this separator. memmove
     * includes the new NUL and may overlap if the line lost whitespace. */
    mov byte ptr [r15],32
    inc r15
    mov rdi,r15
    mov rsi,r13
    sub rax,r13
    add r15,rax
    lea rdx,[rax+1]
    call memmove@PLT
    jmp .Ltxt_next
.Ltxt_blank:
    mov rdi,r12
    mov rsi,r14
    call .Lflush
    test eax,eax
    jz .Ltxt_fail
    xor r14d,r14d
.Ltxt_next:
    mov r13,[rsp+TXT_NEXT]
    jmp .Ltxt_line
.Ltxt_last:
    mov rdi,r12
    mov rsi,r14
    call .Lflush
    test eax,eax
    jz .Ltxt_fail
    mov rax,[r12+C_BLOCKS]
    cmp dword ptr [rax+PA_LEN],0
    je .Ltxt_fail
    mov rdi,[rsp+TXT_BASE]
    call g_free@PLT
    mov rdi,[r12+C_TITLE]
    call g_free@PLT
    lea rdi,[rip+.Ltext]
    call g_strdup@PLT
    mov [r12+C_TITLE],rax
    mov rdi,[rbx+B_CHS]
    mov rsi,r12
    call g_ptr_array_add@PLT
    mov edi,D_SIZE
    call g_malloc0@PLT
    mov r13,rax
    lea rdi,[rip+.Ltext]
    call g_strdup@PLT
    mov [r13+D_TITLE],rax
    mov rdi,[rbx+B_TOC]
    mov rsi,r13
    call g_ptr_array_add@PLT
    mov rdi,rbx
    call .Lprepare
    mov rdi,rbx
    mov rsi,rsp
    call .Lresolve
    mov eax,1
    jmp .Ltxt_return
.Ltxt_fail:
    mov rdi,r12
    call chapter_free@PLT
.Ltxt_free_scratch:
    mov rdi,[rsp+TXT_BASE]
    call g_free@PLT
    mov rdi,rsp
    call .Lfront_free
    xor eax,eax
.Ltxt_return:
    add rsp,M_SIZE+32
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
.Ltxt_reject:
    ret
.size txt_parse,.-txt_parse
