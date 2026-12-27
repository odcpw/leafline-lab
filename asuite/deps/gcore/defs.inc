.intel_syntax noprefix
.section .note.GNU-stack,"",@progbits
.text

.macro fn name
    .p2align 4
    .globl \name
    .type \name,@function
\name:
.endm
.macro endfn name
    .size \name,.-\name
.endm

/* May be reached at any stack depth. Non-try GLib allocation is fatal. */
.macro fatal
    and rsp,-16
    call abort@PLT
    ud2
.endm
