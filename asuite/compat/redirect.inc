/* Link-time redirection: these wrapper names are only extracted from the
 * static archive if the application opts in with the matching --wrap flag.
 * Do not export or interpose unprefixed names in other libraries. */
.intel_syntax noprefix
.section .note.GNU-stack,"",@progbits
.text
.macro redirect symbol, impl
.globl __wrap_\symbol
.type __wrap_\symbol,@function
__wrap_\symbol:
    jmp \impl@PLT
.size __wrap_\symbol,.-__wrap_\symbol
.endm
