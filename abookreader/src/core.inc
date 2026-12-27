/* Private helpers for the event loop, book controller, CLI and dialog code. */
#include "abi.inc"
.macro proc name
    .p2align 4
    .globl \name
    .type \name,@function
\name:
.endm
.macro enter3
    push rbx
    push r12
    push r13
.endm
.macro leave3
    pop r13
    pop r12
    pop rbx
    ret
.endm
.macro string name, text:vararg
    .pushsection .rodata
\name: .asciz "\text"
    .popsection
.endm
.macro branch val, label
    cmp ebx, \val
    je \label
.endm
.macro loadpa dest,arr,index
    mov \dest, qword ptr [\arr+PA_DATA]
    mov \dest, qword ptr [\dest+8*\index]
.endm
