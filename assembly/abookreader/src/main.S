#include "core.inc"
.section .rodata
.Lusage:
.ascii "Leafline · x86-64 assembly edition\n\n"
.ascii "Usage: aebookreader [--library] [--sample | BOOK.epub | BOOK.txt]\n"
.ascii "       aebookreader --inspect BOOK\n"
.ascii "       aebookreader --preview COLSxROWS [BOOK]\n\n"
.ascii "With no argument, resume reading or open The Wind in the Willows.\n"
.asciz "?  shortcuts    Ctrl+K  commands    l  library    q  quit"
.Lversion: .asciz "aebookreader 0.1.0 · x86-64 assembly"
.Lbad: .asciz "aebookreader: expected a book or valid options; see --help\n"
.Lsize: .asciz "aebookreader: expected --preview COLSxROWS, from 24x8 to 400x150\n"
.Lcannot: .asciz "aebookreader: can't open this book (expected readable EPUB or UTF-8 TXT)\n"
.Lnotty: .asciz "aebookreader: open in a terminal, or use --preview 100x30\n"
.Lh: .asciz "-h"
.Lhelp: .asciz "--help"
.Lver: .asciz "--version"
.Lshelf: .asciz "--library"
.Lsample: .asciz "--sample"
.Linspect: .asciz "--inspect"
.Lprev: .asciz "--preview"
.Lstop: .asciz "--"
.Lfmt: .asciz "%3ux%3u%c"
.Lexe: .asciz "/proc/self/exe"
.Lasset: .asciz "assets/the-wind-in-the-willows.epub"
.Ltitle: .asciz "title"
.Lauthor: .asciz "author"
.Ldesc: .asciz "description"
.Lcover: .asciz "cover_path"
.Lchapters: .asciz "chapters"
.Lstart: .asciz "start"
.Lcontents: .asciz "contents"
.Lempty: .asciz ""
.bss
.align 8
sample_file: .zero 8
opt_inspect: .zero 4
literal: .zero 4
junk: .zero 1
.text
.macro option str,action
    mov rdi,rbx
    lea rsi,[rip+\str]
    call strcmp@PLT
    test eax,eax
    jz \action
.endm
proc main
    enter3
    mov r12d,edi
    mov r13,rsi
    mov edi,0x3f             /* owner-only by default */
    call umask@PLT
    mov edi,13
    mov esi,1
    call signal@PLT          /* SIGPIPE ignored */
    mov edi,6
    lea rsi,[rip+.Lempty]
    call setlocale@PLT
    call default_prefs
.Lparse:
    dec r12d
    jle .Largs
    add r13,8
    mov rbx,[r13]
    cmp byte ptr [rbx],0
    je .Linvalid
    cmp dword ptr [rip+literal],0
    jne .Lpath
    cmp byte ptr [rbx],45
    jne .Lpath
    option .Lh,.Lusage_out
    option .Lhelp,.Lusage_out
    option .Lver,.Lversion_out
    option .Lstop,.Lliteral
    option .Lshelf,.Llibrary
    option .Lsample,.Lsample_arg
    option .Linspect,.Linspect_arg
    option .Lprev,.Lpreview_arg
    jmp .Linvalid
.Lpath:
    cmp qword ptr [rip+arg_book],0
    jne .Linvalid
    mov [rip+arg_book],rbx
    jmp .Lparse
.Lliteral:
    mov dword ptr [rip+literal],1
    jmp .Lparse
.Llibrary:
    mov dword ptr [rip+arg_library],1
    jmp .Lparse
.Lsample_arg:
    mov dword ptr [rip+arg_sample],1
    jmp .Lparse
.Linspect_arg:
    mov dword ptr [rip+opt_inspect],1
    jmp .Lparse
.Lpreview_arg:
    dec r12d
    jle .Lsize_err
    add r13,8
    mov rdi,[r13]
    lea rsi,[rip+.Lfmt]
    lea rdx,[rip+cols]
    lea rcx,[rip+rows]
    lea r8,[rip+junk]
    xor eax,eax
    call sscanf@PLT
    cmp eax,2
    jne .Lsize_err
    mov eax,[rip+cols]
    sub eax,24
    cmp eax,376
    ja .Lsize_err
    mov eax,[rip+rows]
    sub eax,8
    cmp eax,142
    ja .Lsize_err
    mov dword ptr [rip+preview],1
    jmp .Lparse
.Largs:
    cmp dword ptr [rip+arg_sample],0
    je 1f
    cmp qword ptr [rip+arg_book],0
    jne .Linvalid
    call sample_path
    mov [rip+arg_book],rax
1:  cmp dword ptr [rip+opt_inspect],0
    je .Lnormal
    mov eax,[rip+arg_library]
    or eax,[rip+preview]
    jnz .Linvalid
    mov rdi,[rip+arg_book]
    test rdi,rdi
    jz .Linvalid
    call canonical_book
    test rax,rax
    jz .Lerror_open
    mov rdi,rax
    call inspect_book
    jmp .Lsuccess
.Lnormal:
    cmp dword ptr [rip+preview],0
    je .Linteractive
    cmp qword ptr [rip+arg_book],0
    jne 1f
    call sample_path
    mov [rip+arg_book],rax
1:  mov rdi,[rip+arg_book]
    call canonical_book
    test rax,rax
    jz .Lerror_open
    mov rdi,rax
    call preview_book
    jmp .Lsuccess
.Linteractive:
    xor edi,edi
    call isatty@PLT
    test eax,eax
    jz .Lerror_tty
    mov edi,1
    call isatty@PLT
    test eax,eax
    jz .Lerror_tty
    call interactive
    cmp eax,2
    je .Lerror_open
    cmp eax,3
    je .Lerror_tty
    mov ebx,eax
    jmp .Lfinish
.Lerror_tty:
    lea rsi,[rip+.Lnotty]
    jmp .Lerr
.Lerror_open:
    lea rsi,[rip+.Lcannot]
    jmp .Lerr
.Lsize_err:
    lea rsi,[rip+.Lsize]
    jmp .Lerr
.Linvalid:
    lea rsi,[rip+.Lbad]
.Lerr:
    mov edi,2
    xor eax,eax
    call dprintf@PLT
    mov ebx,1
    jmp .Lfinish
.Lversion_out:
    lea rdi,[rip+.Lversion]
    jmp .Lputs
.Lusage_out:
    lea rdi,[rip+.Lusage]
.Lputs:
    call puts@PLT
.Lsuccess:
    xor ebx,ebx
.Lfinish:
    mov rdi,[rip+sample_file]
    call free@PLT
    mov eax,ebx
    leave3

/* Resolve relative to the running binary, not the shell's working directory. */
proc sample_path
    mov rax,[rip+sample_file]
    test rax,rax
    jnz 2f
    enter3
    lea rdi,[rip+.Lexe]
    xor esi,esi
    call realpath@PLT
    mov rbx,rax
    test rax,rax
    jz 1f
    mov rdi,rbx
    call dirname@PLT
    mov rdi,rax
    call dirname@PLT
    mov rdi,rax
    lea rsi,[rip+.Lasset]
    xor edx,edx
    xor eax,eax
    call g_build_filename@PLT
    mov [rip+sample_file],rax
    mov rdi,rbx
    call free@PLT
    mov rax,[rip+sample_file]
    leave3
1:  lea rdi,[rip+.Lasset]
    call g_strdup@PLT
    mov [rip+sample_file],rax
    leave3
2:  ret

proc canonical_book
    push rbx
    xor esi,esi
    call realpath@PLT
    test rax,rax
    jz 1f
    mov rbx,rax
    mov rdi,rax
    mov rsi,-1
    xor edx,edx
    call g_utf8_validate@PLT
    test eax,eax
    jz 2f
    mov rdi,rbx
    cmp dword ptr [rip+preview],0
    jne .Lopen_preview
    call fast_open
    jmp 2f
.Lopen_preview:
    call book_open
2:  mov rdi,rbx
    mov rbx,rax
    call free@PLT
    mov rax,rbx
1:  pop rbx
    ret

.macro field key,ctor
    call json_object_new_\ctor@PLT
    mov rdx,rax
    mov rdi,r12
    lea rsi,[rip+\key]
    call json_object_object_add@PLT
.endm
.type inspect_book,@function
inspect_book:
    enter3
    push r14
    push r15
    mov rbx,rdi
    call json_object_new_object@PLT
    mov r12,rax
    mov rdi,[rbx+B_TITLE]
    field .Ltitle,string
    mov rdi,[rbx+B_AUTHOR]
    field .Lauthor,string
    mov rdi,[rbx+B_DESC]
    field .Ldesc,string
    mov rdi,[rbx+B_COVER]
    call thumb_save
    mov r13,rax
    mov rdi,rax
    field .Lcover,string
    mov rdi,r13
    call g_free@PLT
    mov r14,[rbx+B_CHS]
    mov edi,[r14+PA_LEN]
    field .Lchapters,int
    mov edi,[rbx+B_START+P_CH]
    field .Lstart,int
    call json_object_new_array@PLT
    mov r13,rax
    xor r15d,r15d
1:  cmp r15d,[r14+PA_LEN]
    jae 2f
    loadpa rax,r14,r15
    mov rdi,[rax+C_TITLE]
    call json_object_new_string@PLT
    mov rsi,rax
    mov rdi,r13
    call json_object_array_add@PLT
    inc r15d
    jmp 1b
2:  mov rdi,r12
    lea rsi,[rip+.Lcontents]
    mov rdx,r13
    call json_object_object_add@PLT
    mov rdi,r12
    mov esi,16                /* JSON_C_TO_STRING_NOSLASHESCAPE */
    call json_object_to_json_string_ext@PLT
    mov rdi,rax
    call puts@PLT
    mov rdi,r12
    call json_object_put@PLT
    mov rdi,rbx
    call book_free
    pop r15
    pop r14
    leave3
