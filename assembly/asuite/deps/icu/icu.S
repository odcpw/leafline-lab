/* Scalar Unicode queries for the reader, ICU 78 C ABI. */
.intel_syntax noprefix

.section .rodata
#include "unicode.inc"

.text
/* For checked edi, produce eax=row number and rdx=table base. The 21
 * code-point bits split into a page number, a block and a position:
 * [20:9] -> shared page, [8:4] -> block offset, [3:0] -> row. */
.macro lookup_row
    mov eax, edi
    shr eax, 9
    lea rdx, [rip+.Lindex]
    movzx eax, byte ptr [rdx+rax]
    mov ecx, edi
    shr ecx, 4
    and ecx, 31
    shl eax, 5
    or eax, ecx
    movzx eax, word ptr [rdx+rax*2+(.Lpages-.Lindex)]
    mov ecx, edi
    and ecx, 15
    or eax, ecx
    movzx eax, byte ptr [rdx+rax+(.Lblocks-.Lindex)]
.endm

/* Simple case fold: exactly one output code point. Out-of-range UChar32
 * values are unchanged. ICU uses the low three option bits for the mode;
 * EXCLUDE_SPECIAL_I selects the Turkic column of the delta table. */
.p2align 4
.globl u_foldCase_78
.type u_foldCase_78, @function
u_foldCase_78:
    cmp edi, 128
    jae .Lnon_ascii
    test sil, 7
    jnz .Lfold_table
    lea ecx, [rdi-'A']
    lea eax, [rdi+32]
    cmp ecx, 'Z'-'A'
    cmova eax, edi
    ret
.Lnon_ascii:
    cmp edi, 0x10ffff
    ja .Lidentity
.Lfold_table:
    lookup_row
    test sil, 7
    jz .Lfold_default
    add rdx, 4
.Lfold_default:
    add edi, dword ptr [rdx+rax*8+(.Ldeltas-.Lindex)]
.Lidentity:
    mov eax, edi
    ret
.size u_foldCase_78, .-u_foldCase_78

/* Property row byte order: category, Word_Break, Alphabetic,
 * Extended_Pictographic. Narrow ABI returns are zero-extended. */
.p2align 4
.globl u_charType_78
.type u_charType_78, @function
u_charType_78:
.Lcategory:
    xor esi, esi
    jmp .Lproperty
.size u_charType_78, .-u_charType_78

.globl u_isUAlphabetic_78
.type u_isUAlphabetic_78, @function
u_isUAlphabetic_78:
.Lalphabetic:
    mov esi, 2
    jmp .Lproperty
.size u_isUAlphabetic_78, .-u_isUAlphabetic_78

.globl u_hasBinaryProperty_78
.type u_hasBinaryProperty_78, @function
u_hasBinaryProperty_78:
.Lbinary:
    test esi, esi                 /* UCHAR_ALPHABETIC */
    jz .Lalphabetic
    cmp esi, 64                   /* UCHAR_EXTENDED_PICTOGRAPHIC */
    jne .Lzero
    mov esi, 3
    jmp .Lproperty
.size u_hasBinaryProperty_78, .-u_hasBinaryProperty_78

.globl u_getIntPropertyValue_78
.type u_getIntPropertyValue_78, @function
u_getIntPropertyValue_78:
    cmp esi, 0x1014               /* UCHAR_WORD_BREAK */
    je .Lword_break
    cmp esi, 0x1005               /* UCHAR_GENERAL_CATEGORY */
    je .Lcategory
    cmp esi, 0x2000               /* UCHAR_GENERAL_CATEGORY_MASK */
    jne .Lbinary
    cmp edi, 0x10ffff
    ja .Lunassigned_mask
    lookup_row
    movzx ecx, byte ptr [rdx+rax*4+(.Lproperties-.Lindex)]
    mov eax, 1
    shl eax, cl
    ret
.Lunassigned_mask:
    mov eax, 1
    ret
.Lword_break:
    mov esi, 1
.Lproperty:
    cmp edi, 0x10ffff
    ja .Lzero
    lookup_row
    add rdx, rsi
    movzx eax, byte ptr [rdx+rax*4+(.Lproperties-.Lindex)]
    ret
.Lzero:
    xor eax, eax
    ret
.size u_getIntPropertyValue_78, .-u_getIntPropertyValue_78

.section .note.GNU-stack,"",@progbits
