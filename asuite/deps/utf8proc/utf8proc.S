/* Reader UTF-8, cell widths and extended grapheme clusters. SysV AMD64. */
.intel_syntax noprefix
.text

/* ssize_t iterate(const uint8_t *s, ssize_t available, int32_t *out)
 * A negative length permits up to four bytes. Even then, stop as soon as
 * a byte isn't a continuation (in particular at the string terminator). */
.globl utf8proc_iterate
.type utf8proc_iterate,@function
utf8proc_iterate:
    mov dword ptr [rdx], -1
    xor eax, eax
    test rsi, rsi
    jz .Liter_done
    movzx ecx, byte ptr [rdi]
    cmp ecx, 0x80
    jb .Lascii
    cmp ecx, 0xc2
    jb .Lbad
    cmp ecx, 0xe0
    jb .Ltwo
    cmp ecx, 0xf0
    jb .Lthree
    cmp ecx, 0xf5
    jae .Lbad
    mov eax, 4
    mov r8d, 0x10000
    and ecx, 7
    jmp .Ltail
.Lthree:
    mov eax, 3
    mov r8d, 0x800
    and ecx, 15
    jmp .Ltail
.Ltwo:
    mov eax, 2
    mov r8d, 0x80
    and ecx, 31
.Ltail:
    cmp rsi, rax                 /* unsigned: negative available is unbounded */
    jb .Lbad
    mov r9d, 1
.Lmore:
    movzx r10d, byte ptr [rdi+r9]
    sub r10d, 0x80
    cmp r10d, 63
    ja .Lbad
    shl ecx, 6
    or ecx, r10d
    inc r9d
    cmp r9d, eax
    jb .Lmore
    cmp ecx, r8d                 /* overlong */
    jb .Lbad
    cmp ecx, 0x10ffff
    ja .Lbad
    lea r9d, [rcx-0xd800]
    cmp r9d, 0x800               /* surrogate */
    jb .Lbad
    jmp .Lstore
.Lascii:
    inc eax
.Lstore:
    mov [rdx], ecx
.Liter_done:
    ret
.Lbad:
    mov rax, -3                  /* UTF8PROC_ERROR_INVALIDUTF8 */
    ret
.size utf8proc_iterate, .-utf8proc_iterate

/* utf8proc_property_t: 24 bytes, flags at 20, GCB (6) and InCB (2) at 21.
 * Look up a shared page of 256 property indices and return a stable pointer.
 * Internal entry clobbers only RAX, RCX, R8 and flags. */
.globl utf8proc_get_property
.type utf8proc_get_property,@function
utf8proc_get_property:
.Lproperty:
    mov eax, edi
    cmp eax, 0x10ffff
    ja .Lunknown
    movzx ecx, al
    shr eax, 8
    lea r8, [rip+.Ldirectory]
    movzx eax, byte ptr [r8+rax]
    shl eax, 8
    or eax, ecx
    movzx eax, word ptr [r8+rax*2+(.Lpages-.Ldirectory)]
    lea rax, [rax+rax*2]
    lea rax, [r8+rax*8+(.Lproperties-.Ldirectory)]
    ret
.Lunknown:
    lea rax, [rip+.Lproperties]
    ret
.size utf8proc_get_property, .-utf8proc_get_property

.globl utf8proc_charwidth
.type utf8proc_charwidth,@function
utf8proc_charwidth:
    sub rsp, 8
    call .Lproperty
    add rsp, 8
    movzx eax, byte ptr [rax+20]
    shr eax, 4
    and eax, 3
    ret
.size utf8proc_charwidth, .-utf8proc_charwidth

/* Grapheme break classes from the public ABI. */
.equ .Lother,       1
.equ .Lextend,      5
.equ .Lri,         11
.equ .Lzwj,        14
.equ .Lep,         19
.equ .Lep_zwj,     20           /* EP Extend* ZWJ */
.equ .Llinker,      1
.equ .Lconsonant,   2
.equ .Lincb_extend, 3

.globl utf8proc_grapheme_break
.type utf8proc_grapheme_break,@function
utf8proc_grapheme_break:
    xor edx, edx                /* legacy pairs: no history, no InCB rule */
    jmp .Lbreak
.size utf8proc_grapheme_break, .-utf8proc_grapheme_break

/* bool grapheme_break_stateful(int32_t left, int32_t right, int32_t *state)
 * The caller's word packs effective left GCB | (InCB << 8). Zero requests
 * initialization from the supplied left scalar. A nonzero state already
 * describes it, so only one new property lookup is needed in long runs. */
.globl utf8proc_grapheme_break_stateful
.type utf8proc_grapheme_break_stateful,@function
utf8proc_grapheme_break_stateful:
.Lbreak:
    sub rsp, 8
    test rdx, rdx
    jz .Lstart
    mov r9d, [rdx]
    test r9d, r9d
    jnz .Lright
.Lstart:
    call .Lproperty
    movzx r9d, byte ptr [rax+21]
    mov eax, r9d
    and r9d, 63
    and eax, 192
    shl eax, 2
    or r9d, eax
.Lright:
    mov edi, esi
    call .Lproperty
    add rsp, 8
    movzx ecx, byte ptr [rax+21]
    mov esi, ecx
    and ecx, 63                 /* right GCB */
    movzx edi, r9b              /* effective left GCB */
    test rdx, rdx
    jz .Lpair
    shr r9d, 8                  /* left InCB */
    shr esi, 6                  /* right InCB */
    mov r8d, ecx                /* next effective GCB */

    /* GB12/13: after joining a pair, restart the RI parity count. */
    cmp edi, .Lri
    jne .Lcheck_ep
    cmp ecx, .Lri
    jne .Lindic
    mov r8d, .Lother
    jmp .Lindic
.Lcheck_ep:
    /* GB11: carry EP across Extend*, then remember one following ZWJ. */
    cmp edi, .Lep
    jne .Lindic
    mov eax, .Lep
    cmp ecx, .Lextend
    cmove r8d, eax
    mov eax, .Lep_zwj
    cmp ecx, .Lzwj
    cmove r8d, eax
.Lindic:
    /* Unicode 18 GB9c: Linker Extend* × Consonant. Carry the linker
     * through InCB Extend even when the GCB history changes separately. */
    cmp r9d, .Llinker
    jne .Lcommit
    cmp esi, .Lconsonant
    je .Lconjunct
    cmp esi, .Lincb_extend
    cmove esi, r9d
.Lcommit:
    shl esi, 8
    or r8d, esi
    mov [rdx], r8d
.Lpair:
    /* Join masks are indexed by the left class, not by user state. */
    cmp edi, .Lep_zwj
    jbe .Lin_range
    mov edi, .Lother
.Lin_range:
    lea rax, [rip+.Ljoins]
    mov eax, [rax+rdi*4]
    bt eax, ecx
    setnc al
    movzx eax, al
    ret
.Lconjunct:
    or r8d, (.Lconsonant << 8)
    mov [rdx], r8d
    xor eax, eax
    ret
.size utf8proc_grapheme_break_stateful, .-utf8proc_grapheme_break_stateful

.section .rodata
.balign 16
/* UAX #29: bit j of row i suppresses a break before class j. Control
 * cases outrank the general suffix rule. Remaining unjoined pairs break. */
.equ .Lsuffix, (1<<.Lextend)|(1<<.Lzwj)|(1<<12)  /* GB9/9a: Extend, ZWJ, SpacingMark */
.Ljoins:
    .long 0                                 /* Start */
    .long .Lsuffix                          /* Other */
    .long (1<<3)                            /* GB3: CR × LF */
    .long 0, 0                              /* GB4/5: LF and Control */
    .long .Lsuffix                          /* Extend */
    .long .Lsuffix|(1<<6)|(1<<7)|(1<<9)|(1<<10) /* GB6: L × (L,V,LV,LVT) */
    .long .Lsuffix|(1<<7)|(1<<8)            /* GB7: V × (V,T) */
    .long .Lsuffix|(1<<8)                   /* GB8: T × T */
    .long .Lsuffix|(1<<7)|(1<<8)            /* GB7: LV × (V,T) */
    .long .Lsuffix|(1<<8)                   /* GB8: LVT × T */
    .long .Lsuffix|(1<<.Lri)                /* GB12/13: RI × RI */
    .long .Lsuffix                          /* SpacingMark */
    .long ~((1<<2)|(1<<3)|(1<<4))           /* GB9b: Prepend, except before controls */
    .long .Lsuffix                          /* ZWJ */
    .long .Lsuffix,.Lsuffix,.Lsuffix,.Lsuffix /* retired values 15..18 */
    .long .Lsuffix                          /* Extended_Pictographic */
    .long .Lsuffix|(1<<.Lep)                /* GB11: EP Extend* ZWJ × EP */

.balign 16
#include "properties.inc"

.section .note.GNU-stack,"",@progbits
