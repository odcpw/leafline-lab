/* Linux AMD64 freestanding entry, environment, locale and termination.
 * Before .Lrelocated only use PC-relative addresses, registers and the
 * kernel's stack. In particular the GOT may itself need relocating. */
.intel_syntax noprefix

.bss
.balign 64
.Linitial_thread:
    .zero 64                         /* fs:0 self, fs:8 errno, rest reserved */

.globl environ, __environ
.type environ,@object
.type __environ,@object
.balign 8
environ:
__environ:
.Lenv:
    .zero 8
.size environ,8
.size __environ,8

.text
.globl _start
.type _start,@function
_start:
    xor ebp,ebp
    mov esi,[rsp]                    /* argc */
    lea rdx,[rsp+8]                  /* argv */
    lea rdi,[rip+main]
    xor ecx,ecx                      /* no init/fini hooks or interpreter */
    xor r8d,r8d
    xor r9d,r9d
    mov rax,rsp
    and rsp,-16
    sub rsp,8
    push rax                         /* stack_end */
    call .Lstart_main
.size _start,.-_start

/* ELF64: __ehdr_start points to the program's own mapped ELF header.
 * _DYNAMIC is resolved by the static linker, absent for a plain ET_EXEC. */
.weak _DYNAMIC
.globl __libc_start_main
.type __libc_start_main,@function
__libc_start_main:
.Lstart_main:
    cld
    sub rsp,56                       /* aligned across calls, no return */
    mov [rsp],rdi                    /* main */
    mov [rsp+8],esi                  /* argc */
    mov [rsp+16],rdx                 /* argv */
    mov [rsp+24],rcx                 /* init */
    mov [rsp+32],r8                  /* fini */
    mov [rsp+40],r9                  /* rtld_fini */

    lea rax,[rip+__ehdr_start]
    cmp word ptr [rax+54],56         /* e_phentsize */
    jne .Lstartup_error
    movzx ecx,word ptr [rax+56]      /* e_phnum */
    add rax,[rax+32]                 /* e_phoff */
    xor r12d,r12d                    /* load bias, zero in fixed executables */
    xor r13d,r13d                    /* PT_GNU_RELRO */
    xor r14d,r14d                    /* PT_DYNAMIC */
.Lphdr:
    test ecx,ecx
    jz .Lhave_headers
    cmp dword ptr [rax],3            /* PT_INTERP: not our startup ABI */
    je .Lstartup_error
    cmp dword ptr [rax],0x6474e552
    cmove r13,rax
    cmp dword ptr [rax],2
    cmove r14,rax
    add rax,56
    dec ecx
    jmp .Lphdr
.Lhave_headers:
    test r14,r14
    jz .Lprotect
    lea rdi,[rip+_DYNAMIC]
    mov r12,rdi
    sub r12,[r14+16]                 /* runtime address - p_vaddr */
    mov rsi,[r14+40]                 /* bound tag walk by p_memsz */
    xor r8d,r8d                      /* DT_RELA */
    xor r9d,r9d                      /* DT_RELASZ */
    xor r10d,r10d                    /* DT_RELR */
    xor r11d,r11d                    /* DT_RELRSZ */
.Ldynamic:
    sub rsi,16
    jc .Lstartup_error
    mov rax,[rdi]
    mov rdx,[rdi+8]
    add rdi,16
    test rax,rax                     /* DT_NULL */
    jz .Lrela
    cmp rax,7
    cmove r8,rdx
    cmp rax,8
    cmove r9,rdx
    cmp rax,36
    cmove r10,rdx
    cmp rax,35
    cmove r11,rdx
    cmp rax,1                        /* DT_NEEDED */
    je .Lstartup_error
    cmp rax,17                       /* DT_REL */
    je .Lstartup_error
    cmp rax,22                       /* DT_TEXTREL */
    je .Lstartup_error
    cmp rax,23                       /* DT_JMPREL */
    je .Lstartup_error
    cmp rax,30                       /* DT_FLAGS */
    jne .Lrelaent
    test dl,4                        /* DF_TEXTREL */
    jnz .Lstartup_error
.Lrelaent:
    cmp rax,9                        /* DT_RELAENT */
    jne .Lrelrent
    cmp rdx,24
    jne .Lstartup_error
.Lrelrent:
    cmp rax,37                       /* DT_RELRENT */
    jne .Ldynamic
    cmp rdx,8
    jne .Lstartup_error
    jmp .Ldynamic

.Lrela:
    test r9,r9
    jz .Lrelr
    test r8,r8
    jz .Lstartup_error
    add r8,r12
.Lrela_entry:
    sub r9,24
    jc .Lstartup_error
    mov rax,[r8+8]                   /* ELF64_R_INFO(0,R_X86_64_RELATIVE) */
    test rax,rax                     /* R_X86_64_NONE */
    jz .Lrela_next
    cmp rax,8
    jne .Lstartup_error
    mov rdi,[r8]
    mov rax,[r8+16]
    add rax,r12
    mov [rdi+r12],rax                /* *(B + r_offset) = B + r_addend */
.Lrela_next:
    add r8,24
    test r9,r9
    jnz .Lrela_entry

/* With -z pack-relative-relocs the addend is stored in the target word.
 * An even entry selects one address. Odd entries encode the next 63 slots. */
.Lrelr:
    test r11,r11
    jz .Lprotect
    test r10,r10
    jz .Lstartup_error
    add r10,r12
    xor edi,edi
.Lrelr_entry:
    sub r11,8
    jc .Lstartup_error
    mov rax,[r10]
    add r10,8
    test al,1
    jnz .Lbitmap
    lea rdi,[rax+r12]
    add [rdi],r12
    add rdi,8
    jmp .Lrelr_next
.Lbitmap:
    test rdi,rdi
    jz .Lstartup_error
    shr rax,1
.Lbits:
    bsf rcx,rax
    jz .Lbits_done
    add [rdi+rcx*8],r12
    btr rax,rcx
    jmp .Lbits
.Lbits_done:
    add rdi,63*8
.Lrelr_next:
    test r11,r11
    jnz .Lrelr_entry

/* Seal the linker-designated range, excluding any partial writable tail. */
.Lprotect:
    test r13,r13
    jz .Lrelocated
    mov rdi,[r13+16]
    add rdi,r12
    mov rsi,[r13+40]
    add rsi,rdi
    and rdi,-4096
    and rsi,-4096
    sub rsi,rdi
    jz .Lrelocated
    mov edx,1                        /* PROT_READ */
    mov eax,10                       /* mprotect */
    syscall
    test rax,rax
    jnz .Lstartup_error

.Lrelocated:
    lea rsi,[rip+.Linitial_thread]
    mov [rsi],rsi
    mov edi,0x1002                   /* ARCH_SET_FS */
    mov eax,158                      /* arch_prctl */
    syscall
    test rax,rax
    jnz .Lstartup_error

    mov edi,[rsp+8]
    mov rsi,[rsp+16]
    lea rdx,[rsi+rdi*8+8]            /* argv + argc + 1 */
    mov [rip+.Lenv],rdx
    cmp qword ptr [rsp+24],0
    je .Lmain
    call [rsp+24]
    mov edi,[rsp+8]
    mov rsi,[rsp+16]
    mov rdx,[rip+.Lenv]
.Lmain:
    call [rsp]
    mov ebx,eax
    cmp qword ptr [rsp+32],0
    je .Lrtld_fini
    call [rsp+32]
.Lrtld_fini:
    cmp qword ptr [rsp+40],0
    je .Ldone
    call [rsp+40]
.Ldone:
    mov edi,ebx
    jmp .Lexit
.Lstartup_error:
    mov edi,127
    jmp .Lexit
.size __libc_start_main,.-__libc_start_main

/* The environment is borrowed, never copied. Match a whole nonempty key,
 * skipping malformed entries and returning even an empty value in place. */
.globl getenv
.type getenv,@function
getenv:
.Lgetenv:
    test rdi,rdi
    jz .Labsent
    cmp byte ptr [rdi],0
    je .Labsent
    mov rsi,[rip+.Lenv]
    test rsi,rsi
    jz .Labsent
.Lenv_next:
    mov rax,[rsi]
    add rsi,8
    test rax,rax
    jz .Labsent
    xor ecx,ecx
.Lenv_cmp:
    mov dl,[rdi+rcx]
    test dl,dl
    jz .Lenv_end
    cmp dl,'='
    je .Labsent
    cmp [rax+rcx],dl
    jne .Lenv_next
    inc rcx
    jmp .Lenv_cmp
.Lenv_end:
    cmp byte ptr [rax+rcx],'='
    jne .Lenv_next
    lea rax,[rax+rcx+1]
    ret
.Labsent:
    xor eax,eax
    ret
.size getenv,.-getenv

/* The reader's only locale distinction is C vs UTF-8 character encoding.
 * LC_ALL and LC_CTYPE address that single setting. C numeric conventions
 * are unchanged. Names returned to callers are immutable and canonical. */
.section .rodata
.Lall:   .asciz "LC_ALL"
.Lctype: .asciz "LC_CTYPE"
.Llang:  .asciz "LANG"
.LC:     .asciz "C"
.Lposix: .asciz "POSIX"
.Lutf:   .asciz "C.UTF-8"
.bss
.Lutf_mode: .zero 1
.text
.globl setlocale
.type setlocale,@function
setlocale:
    cmp edi,6                        /* LC_ALL */
    je .Llocale
    test edi,edi                     /* LC_CTYPE */
    jnz .Lbadlocale
.Llocale:
    test rsi,rsi
    jz .Lquery
    cmp byte ptr [rsi],0
    jne .Lparse
    sub rsp,8
    lea rdi,[rip+.Lall]
    call .Lgetenv
    test rax,rax
    jz .Ltry_ctype
    cmp byte ptr [rax],0
    jne .Lfound
.Ltry_ctype:
    lea rdi,[rip+.Lctype]
    call .Lgetenv
    test rax,rax
    jz .Ltry_lang
    cmp byte ptr [rax],0
    jne .Lfound
.Ltry_lang:
    lea rdi,[rip+.Llang]
    call .Lgetenv
    test rax,rax
    jz .Ldefault
    cmp byte ptr [rax],0
    jne .Lfound
.Ldefault:
    lea rax,[rip+.LC]
.Lfound:
    add rsp,8
    mov rsi,rax
.Lparse:
    cmp byte ptr [rsi],'C'
    je .Lis_c
    lea rdi,[rip+.Lposix]
    mov ecx,6
    repe cmpsb
    jne .Lbadlocale
    jmp .Lset_c
.Lis_c:
    cmp byte ptr [rsi+1],0
    jne .Lcodeset
.Lset_c:
    mov byte ptr [rip+.Lutf_mode],0
    jmp .Lreturn_c
.Lcodeset:
    cmp byte ptr [rsi+1],'.'
    jne .Lbadlocale
    lea rdi,[rip+.Lutf+2]
    add rsi,2
    mov ecx,3
.Lmatch_utf:
    mov al,[rsi]
    and al,0xdf
    cmp al,[rdi]
    jne .Lbadlocale
    inc rsi
    inc rdi
    dec ecx
    jnz .Lmatch_utf
    cmp byte ptr [rsi],'-'
    jne .Lmatch_8
    inc rsi
.Lmatch_8:
    cmp byte ptr [rsi],'8'
    jne .Lbadlocale
    cmp byte ptr [rsi+1],0
    jne .Lbadlocale
    mov byte ptr [rip+.Lutf_mode],1
    jmp .Lreturn_utf
.Lquery:
    cmp byte ptr [rip+.Lutf_mode],0
    jne .Lreturn_utf
.Lreturn_c:
    lea rax,[rip+.LC]
    ret
.Lreturn_utf:
    lea rax,[rip+.Lutf]
    ret
.Lbadlocale:
    xor eax,eax
    ret
.size setlocale,.-setlocale

/* No FILE streams or atexit callbacks exist in this freestanding ABI. */
.globl exit, _exit
.type exit,@function
.type _exit,@function
exit:
_exit:
.Lexit:
    mov eax,231                      /* exit_group */
    syscall
    mov eax,60                       /* fallback exit */
    syscall
    ud2
.size exit,.-exit
.size _exit,.-_exit

.section .rodata
.balign 8
.Labrt_mask: .quad 1 << (6-1)
.Ldfl:       .zero 32                /* kernel sigaction {SIG_DFL,0,0,0} */
.text
.globl abort
.type abort,@function
abort:
    sub rsp,8
    call .Lraise_abrt
    mov eax,13                       /* ignored/returned: reset disposition */
    mov edi,6
    lea rsi,[rip+.Ldfl]
    xor edx,edx
    mov r10d,8
    syscall
    call .Lraise_abrt
    mov edi,134                      /* signals not available */
    jmp .Lexit
.Lraise_abrt:
    mov eax,14                       /* rt_sigprocmask(SIG_UNBLOCK, ...) */
    mov edi,1
    lea rsi,[rip+.Labrt_mask]
    xor edx,edx
    mov r10d,8
    syscall
    mov eax,39                       /* getpid */
    syscall
    mov edi,eax
    mov eax,186                      /* gettid */
    syscall
    mov esi,eax
    mov edx,6                        /* SIGABRT */
    mov eax,234                      /* tgkill */
    syscall
    ret
.size abort,.-abort

.section .note.GNU-stack,"",@progbits
