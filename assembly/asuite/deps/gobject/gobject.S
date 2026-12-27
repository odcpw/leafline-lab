/* Private GdkPixbuf / RsvgHandle base; see deps/abi/CONTRACT.md. */
.intel_syntax noprefix
.text
.globl g_object_unref
.type g_object_unref, @function
g_object_unref:
    .cfi_startproc
    test rdi, rdi
    jz .Lreturn
    test dil, 7                         /* naturally aligned base */
    jnz .Lreturn
    mov rdx, [rdi]                      /* immutable destructor(self) */
    test rdx, rdx
    jz .Lreturn

    /* Checked atomic fetch-sub. On contention CMPXCHG reloads EAX;
       never decrement a dead object or write into the padding. */
    mov eax, [rdi+8]
.Lrelease:
    test eax, eax
    jle .Lreturn
    lea ecx, [rax-1]
    lock cmpxchg dword ptr [rdi+8], ecx
    jne .Lrelease

    /* Only the 1 -> 0 owner may touch self again. The locked RMW
       orders prior releases before destruction; tail-call with RDI. */
    test ecx, ecx
    jnz .Lreturn
    jmp rdx
.Lreturn:
    ret
    .cfi_endproc
.size g_object_unref, .-g_object_unref
.section .note.GNU-stack,"",@progbits
