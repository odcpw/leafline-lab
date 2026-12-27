/* Eager, memory-backed ARGB32 for the reader's SVG path. The renderer
 * borrows the context target and surface prefix; the rest is private. */
.intel_syntax noprefix

.equ S_WIDTH,    0
.equ S_HEIGHT,   4
.equ S_STRIDE,   8
.equ S_FORMAT,   12
.equ S_DATA,     16
.equ S_REFS,     24
.equ S_SIZE,     32
.equ C_TARGET,   0
.equ C_SOURCE,   8
.equ C_REFS,     12
.equ C_SIZE,     16
.equ MAX_EDGE,   32767
.equ MAX_PIXELS, 16777216             /* art.S: ART_PIXELS */

.section .rodata
.balign 8
.Lone:       .double 1.0
.Lscale:     .double 65535.0
.Lhalf:      .double 0.5

/* Constructors, including OOM paths, must be chainable: art.S hands
 * cairo_create's result straight to the renderer. Nil objects never own
 * references and never expose writable storage. */
.balign 16
.Lnil_surface:
    .long 0, 0, 0, -1
    .quad 0, 0
.section .data.rel.ro.local,"aw",@progbits
.balign 16
.Lnil_context:
    .quad .Lnil_surface
    .long 0xff000000, 0

.text
.globl cairo_image_surface_create
.type cairo_image_surface_create,@function
cairo_image_surface_create:
    test edi, edi                    /* CAIRO_FORMAT_ARGB32 only */
    jnz .Lbad_surface
    cmp esi, MAX_EDGE                /* unsigned also rejects negatives */
    ja .Lbad_surface
    cmp edx, MAX_EDGE
    ja .Lbad_surface
    mov eax, esi
    imul eax, edx                    /* at most 32767^2 */
    cmp eax, MAX_PIXELS
    ja .Lbad_surface
    push rbx
    mov ebx, esi
    shl rdx, 32
    or rbx, rdx                      /* width, height */
    mov edi, 1
    lea esi, [rax*4+S_SIZE]
    call calloc@PLT                  /* transparent black; pixels follow header */
    mov rdx, rbx
    pop rbx
    test rax, rax
    jz .Lbad_surface
    mov [rax+S_WIDTH], rdx
    mov dword ptr [rax+S_REFS], 1
    test edx, edx
    jz .Lsurface_ready
    cmp dword ptr [rax+S_HEIGHT], 0
    je .Lsurface_ready               /* empty: data NULL, stride zero */
    shl edx, 2
    mov [rax+S_STRIDE], edx
    lea rdx, [rax+S_SIZE]
    mov [rax+S_DATA], rdx
.Lsurface_ready:
    ret
.Lbad_surface:
    lea rax, [rip+.Lnil_surface]
    ret
.size cairo_image_surface_create, .-cairo_image_surface_create

.globl cairo_surface_destroy
.type cairo_surface_destroy,@function
cairo_surface_destroy:
.Ldrop_surface:
    test rdi, rdi
    jz .Ldrop_done
    cmp dword ptr [rdi+S_REFS], 0
    je .Ldrop_done
    lock dec dword ptr [rdi+S_REFS]
    jz free@PLT
.Ldrop_done:
    ret
.size cairo_surface_destroy, .-cairo_surface_destroy

.globl cairo_create
.type cairo_create,@function
cairo_create:
    test rdi, rdi
    jz .Lbad_context
    mov eax, [rdi+S_REFS]
.Lretain:
    test eax, eax                    /* nil surface */
    jz .Lbad_context
    mov ecx, eax
    inc ecx
    jz .Lbad_context                 /* no wrap to zero */
    lock cmpxchg [rdi+S_REFS], ecx
    jne .Lretain
    push rbx
    mov rbx, rdi
    mov edi, C_SIZE
    call malloc@PLT
    test rax, rax
    jz .Lundo_ref
    mov [rax+C_TARGET], rbx
    mov dword ptr [rax+C_SOURCE], 0xff000000    /* default opaque black */
    mov dword ptr [rax+C_REFS], 1
    pop rbx
    ret
.Lundo_ref:
    mov rdi, rbx
    call .Ldrop_surface
    pop rbx
.Lbad_context:
    lea rax, [rip+.Lnil_context]
    ret
.size cairo_create, .-cairo_create

.globl cairo_destroy
.type cairo_destroy,@function
cairo_destroy:
    test rdi, rdi
    jz .Ldestroy_done
    cmp dword ptr [rdi+C_REFS], 0
    je .Ldestroy_done
    lock dec dword ptr [rdi+C_REFS]
    jnz .Ldestroy_done
    push qword ptr [rdi+C_TARGET]
    call free@PLT
    pop rdi
    jmp .Ldrop_surface
.Ldestroy_done:
    ret
.size cairo_destroy, .-cairo_destroy

/* Cairo's 16-bit solid color conversion, then the high byte, not
 * round(x * 255). SSE max with zero also maps NaNs to zero. */
.macro component fp, out
    maxsd \fp, xmm3
    minsd \fp, xmm4
    mulsd \fp, xmm5
    addsd \fp, xmm6
    cvttsd2si \out, \fp
    shr \out, 8
.endm

.globl cairo_set_source_rgb
.type cairo_set_source_rgb,@function
cairo_set_source_rgb:
    test rdi, rdi
    jz .Lsource_done
    cmp dword ptr [rdi+C_REFS], 0
    je .Lsource_done
    pxor xmm3, xmm3
    movsd xmm4, [rip+.Lone]
    movsd xmm5, [rip+.Lscale]
    movsd xmm6, [rip+.Lhalf]
    component xmm0, eax
    component xmm1, ecx
    component xmm2, edx
    shl eax, 16
    shl ecx, 8
    or eax, ecx
    or eax, edx
    or eax, 0xff000000
    mov [rdi+C_SOURCE], eax
.Lsource_done:
    ret
.size cairo_set_source_rgb, .-cairo_set_source_rgb

.globl cairo_paint
.type cairo_paint,@function
cairo_paint:
    test rdi, rdi
    jz .Lpaint_done
    mov rdx, [rdi+C_TARGET]
    mov eax, [rdi+C_SOURCE]
    mov rdi, [rdx+S_DATA]
    test rdi, rdi
    jz .Lpaint_done
    /* OVER with source alpha one is a full replacement. Every image
     * here is tightly packed, stride in bytes, four bytes per pixel. */
    mov ecx, [rdx+S_STRIDE]
    shr ecx, 2
    imul ecx, [rdx+S_HEIGHT]
    rep stosd
.Lpaint_done:
    ret
.size cairo_paint, .-cairo_paint

.globl cairo_surface_flush
.type cairo_surface_flush,@function
cairo_surface_flush:
    /* No queued drawing or shadow buffer. Complete stores (including
     * the renderer's direct writes) before the raw data is read. */
    mfence
    ret
.size cairo_surface_flush, .-cairo_surface_flush

.globl cairo_image_surface_get_data
.type cairo_image_surface_get_data,@function
cairo_image_surface_get_data:
    xor eax, eax
    test rdi, rdi
    jz .Ldata_done
    mov rax, [rdi+S_DATA]
.Ldata_done:
    ret
.size cairo_image_surface_get_data, .-cairo_image_surface_get_data

.globl cairo_image_surface_get_stride
.type cairo_image_surface_get_stride,@function
cairo_image_surface_get_stride:
    xor eax, eax
    test rdi, rdi
    jz .Lstride_done
    mov eax, [rdi+S_STRIDE]
.Lstride_done:
    ret
.size cairo_image_surface_get_stride, .-cairo_image_surface_get_stride

.section .note.GNU-stack,"",@progbits
