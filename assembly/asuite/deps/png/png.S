/* Memory PNG codec for the reader. SysV AMD64, libpng simplified image ABI.
 * All decoder state belongs to the image. Source bytes are borrowed only
 * for begin_read; it copies verified IDAT payloads into the control block. */
.intel_syntax noprefix

.equ I_version, 8
.equ I_width, 12
.equ I_height, 16
.equ I_format, 20
.equ I_flags, 24
.equ I_entries, 28
.equ I_error, 32
.equ I_message, 36

.equ MAX_EDGE, 8192
.equ MAX_PIXELS, 16777216
.equ MAX_FILE, 100663296

.equ K_IHDR, 0x52444849
.equ K_PLTE, 0x45544c50
.equ K_tRNS, 0x534e5274
.equ K_gAMA, 0x414d4167
.equ K_sRGB, 0x42475273
.equ K_sBIT, 0x54494273
.equ K_cHRM, 0x4d524863
.equ K_IDAT, 0x54414449
.equ K_IEND, 0x444e4549
.equ SIGNATURE, 0x0a1a0a0d474e5089

.section .rodata
.Largs:    .asciz "PNG: invalid image, format, buffer or stride"
.Lalloc:   .asciz "PNG: allocation failed"
.Lchunks:  .asciz "PNG: invalid signature, chunk or image dimensions"
.Lcrc:     .asciz "PNG: chunk CRC mismatch"
.Ldata:    .asciz "PNG: invalid compressed image, filter or palette index"
.Lsmall:   .asciz "PNG: output buffer too small"
.Lzfail:   .asciz "PNG: compression failed"

.text
.Lerror:
    test rdi, rdi
    jz .Lzero
    mov dword ptr [rdi+I_error], 2
    add rdi, I_message
1:  lodsb
    stosb
    test al, al
    jnz 1b
.Lzero:
    xor eax, eax
    ret

/* Validate a byte pixel/index layout. (image, base, signed stride)
 * -> rax = first row or NULL, rdx = signed pitch, ecx = pixel size.
 * Require |pitch| * height to fit PNG_IMAGE_BUFFER_SIZE. */
.Lrows:
    test rsi, rsi
    jz .Lzero
    mov ecx, [rdi+I_format]
    test ecx, ~0x3b
    jnz .Lzero
    test cl, 24
    jz 1f
    test cl, 2
    jz .Lzero
1:  test cl, 32
    jz 2f
    test cl, 1
    jz .Lzero
2:  test cl, 8
    jz 3f
    xor ecx, ecx
3:  and ecx, 3
    inc ecx
    mov eax, [rdi+I_width]
    mov r8d, [rdi+I_height]
    lea r9d, [rax-1]
    cmp r9d, MAX_EDGE-1
    ja .Lzero
    lea r9d, [r8-1]
    cmp r9d, MAX_EDGE-1
    ja .Lzero
    mov r9d, eax
    imul r9d, r8d
    cmp r9d, MAX_PIXELS
    ja .Lzero
    imul eax, ecx
    test edx, edx
    cmovz edx, eax
    movsxd rdx, edx
    mov r9d, edx
    neg r9d
    jo .Lzero
    cmovs r9d, edx
    cmp r9d, eax
    jb .Lzero
    imul r8, r9
    mov r10, r8
    shr r10, 32
    jnz .Lzero
    sub r8, r9
    mov rax, rsi
    add rsi, r8
    jc .Lzero
    test rdx, rdx
    cmovs rax, rsi
    ret

.globl png_image_free
.type png_image_free,@function
png_image_free:
    test rdi, rdi
    jz 1f
    mov rax, [rdi]
    test rax, rax
    jz 1f
    mov qword ptr [rdi], 0
    mov rdi, rax
    jmp free@PLT
1:  ret
.size png_image_free,.-png_image_free

#include "chunks.inc"
#include "read.inc"
#include "color.inc"
#include "write.inc"
#include "colormap.inc"
.section .note.GNU-stack,"",@progbits
