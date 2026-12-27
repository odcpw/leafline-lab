/* Private reader pixbuf. Interleaved RGB[A] bytes; padding to 4 per row. */
.intel_syntax noprefix

.equ WIDTH,   16
.equ HEIGHT,  20
.equ STRIDE,  24
.equ ALPHA,   28
.equ DATA,    32
.equ MAX_SIDE,  8192
.equ MAX_AREA,  16777216

.section .rodata
.balign 8
.Lunit: .double 1.0
.Lhalf: .double 0.5
.Lphase: .double 0.0625
.Lfp: .double 65536.0

.text
.globl gdk_pixbuf_new
.type gdk_pixbuf_new,@function
gdk_pixbuf_new:
    /* Color space RGB, eight bits per channel. Match the reader's limits
       before using any dimension in a multiply or a fixed-point position. */
    test edi, edi
    jnz .Linvalid
    cmp edx, 8
    jne .Linvalid
    lea eax, [rcx-1]
    cmp eax, MAX_SIDE-1
    ja .Linvalid
    lea eax, [r8-1]
    cmp eax, MAX_SIDE-1
    ja .Linvalid
    mov eax, ecx
    imul eax, r8d
    cmp eax, MAX_AREA
    ja .Linvalid
    test esi, esi
    setne sil
    movzx esi, sil
    lea edx, [rsi+3]
    imul edx, ecx
    add edx, 3
    and edx, -4
    sub rsp, 24
    mov [rsp], ecx
    mov [rsp+4], r8d
    mov [rsp+8], edx
    mov [rsp+12], esi
    imul edx, r8d
    lea esi, [rdx+DATA]
    mov edi, 1
    call calloc@PLT
    test rax, rax
    jz .Lnew_done
    lea rcx, [rip+.Ldispose]
    mov [rax], rcx
    mov dword ptr [rax+8], 1
    movdqu xmm0, [rsp]
    movdqu [rax+WIDTH], xmm0
.Lnew_done:
    add rsp, 24
    ret
.Linvalid:
    xor eax, eax
    ret
.size gdk_pixbuf_new, .-gdk_pixbuf_new

.type .Ldispose,@function
.Ldispose:
    jmp free@PLT

.macro field name, offset
.globl gdk_pixbuf_get_\name
.type gdk_pixbuf_get_\name,@function
gdk_pixbuf_get_\name:
    test rdi, rdi
    jz .Linvalid
    mov eax, [rdi+\offset]
    ret
.size gdk_pixbuf_get_\name, .-gdk_pixbuf_get_\name
.endm
field width, WIDTH
field height, HEIGHT
field rowstride, STRIDE
field has_alpha, ALPHA

.globl gdk_pixbuf_get_pixels
.type gdk_pixbuf_get_pixels,@function
gdk_pixbuf_get_pixels:
    test rdi, rdi
    jz .Linvalid
    lea rax, [rdi+DATA]
    ret
.size gdk_pixbuf_get_pixels, .-gdk_pixbuf_get_pixels

.globl gdk_pixbuf_scale_simple
.type gdk_pixbuf_scale_simple,@function
gdk_pixbuf_scale_simple:
    test rdi, rdi
    jz .Linvalid
    cmp ecx, 2                       /* GDK_INTERP_BILINEAR */
    jne .Linvalid
    push rbx
    push r12
    sub rsp, 8
    mov r12, rdi
    mov ecx, esi
    mov r8d, edx
    mov esi, [rdi+ALPHA]
    xor edi, edi
    mov edx, 8
    call gdk_pixbuf_new@PLT
    mov rbx, rax
    test rax, rax
    jz .Lscale_return
    mov rdx, [r12+WIDTH]
    cmp rdx, [rbx+WIDTH]
    jne .Lscale_filter
    /* A copy is distinct and preserves colors even under zero alpha. */
    mov edx, [rbx+STRIDE]
    imul edx, [rbx+HEIGHT]
    lea rsi, [r12+DATA]
    lea rdi, [rbx+DATA]
    call memcpy@PLT
    jmp .Lscale_return
.Lscale_filter:
    cvtsi2sd xmm0, dword ptr [rbx+WIDTH]
    cvtsi2sd xmm1, dword ptr [rbx+HEIGHT]
    cvtsi2sd xmm2, dword ptr [r12+WIDTH]
    cvtsi2sd xmm3, dword ptr [r12+HEIGHT]
    divsd xmm0, xmm2
    divsd xmm1, xmm3
    mov rdi, r12
    mov rsi, rbx
    mov edx, 1
    call .Lsample
    test eax, eax
    jnz .Lscale_return
    mov rdi, rbx
    call free@PLT
    xor ebx, ebx
.Lscale_return:
    mov rax, rbx
    add rsp, 8
    pop r12
    pop rbx
    ret
.size gdk_pixbuf_scale_simple, .-gdk_pixbuf_scale_simple

/* Axis descriptor: n taps, advance and starting position in signed 16.16,
   scale and a pointer to an array of 16 phases of one-dimensional weights. */
.equ N,       0
.equ STEP,    4
.equ START,   8
.equ SCALE,  16
.equ COEF,   24

.type .Laxis,@function
.Laxis:
    movsd [rdi+SCALE], xmm0
    movsd xmm2, [rip+.Lfp]
    divsd xmm2, xmm0
    cvttsd2si ecx, xmm2
    mov [rdi+STEP], ecx
    /* For enlargement, point sample at the center of the destination
       pixel, with source pixel centers on integral coordinates. */
    shr ecx, 1
    xor eax, eax
    sub ecx, 32768
    cmovg ecx, eax
    mov [rdi+START], ecx
    movsd xmm2, [rip+.Lunit]
    divsd xmm2, xmm0
    addsd xmm2, [rip+.Lunit]
    cvttsd2si eax, xmm2
    cvtsi2sd xmm3, eax
    ucomisd xmm3, xmm2
    adc eax, 0                       /* ceil(1 + 1/scale) */
    mov [rdi+N], eax
    ret

/* A unit footprint produces linear interpolation. Widen it for reduction
   so that every covered source tile contributes in proportion to area. */
.type .Lphases,@function
.Lphases:
    movsd xmm4, [rip+.Lunit]
    minsd xmm4, [rdi+SCALE]
    movsd xmm5, [rip+.Lunit]
    divsd xmm5, xmm4
    pxor xmm6, xmm6
    mov rsi, [rdi+COEF]
    xor edx, edx
.Lphase_loop:
    cvtsi2sd xmm2, edx
    mulsd xmm2, [rip+.Lphase]
    movapd xmm3, xmm2
    addsd xmm3, xmm5                 /* footprint [xmm2,xmm3] */
    xor ecx, ecx
.Ltile:
    cvtsi2sd xmm0, ecx
    movapd xmm1, xmm0
    addsd xmm1, [rip+.Lunit]
    maxsd xmm0, xmm2
    minsd xmm1, xmm3
    subsd xmm1, xmm0
    maxsd xmm1, xmm6
    mulsd xmm1, xmm4
    movsd [rsi], xmm1
    add rsi, 8
    inc ecx
    cmp ecx, [rdi+N]
    jb .Ltile
    inc edx
    cmp edx, 16
    jb .Lphase_loop
    ret

/* Cartesian product of the phase tables. Round the *combined* weights,
   retaining 16 fractional bits. Reconcile the small residual from the tail
   of each kernel so the sum is always 65536, with no negative weights.
   rdi = X descriptor, rsi = Y descriptor, rdx = kernel storage. */
.type .Lkernels,@function
.Lkernels:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    mov r8, rdx
    mov r9, [rsi+COEF]
    mov r10d, [rdi+N]
    mov r11d, [rsi+N]
    mov r12d, 16
.Lky:
    mov rbx, [rdi+COEF]
    mov r13d, 16
.Lkx:
    mov r14, r8
    mov ebp, 65536
    xor esi, esi
.Lkernel_row:
    movsd xmm1, [r9+rsi*8]
    mulsd xmm1, [rip+.Lfp]
    xor ecx, ecx
.Lkernel_col:
    movsd xmm0, [rbx+rcx*8]
    mulsd xmm0, xmm1
    addsd xmm0, [rip+.Lhalf]
    cvttsd2si eax, xmm0
    mov [r8], eax
    sub ebp, eax
    add r8, 4
    inc ecx
    cmp ecx, r10d
    jb .Lkernel_col
    inc esi
    cmp esi, r11d
    jb .Lkernel_row
    test ebp, ebp
    jz .Lkernel_done
    js .Lsubtract
    add [r8-4], ebp
    jmp .Lkernel_done
.Lsubtract:
    neg ebp
    mov esi, 1
    /* Start with one portion whenever the mean tap suffices. Otherwise
       find the first feasible divisor in a single scan: floor(d/m) <= max
       iff m > floor(d/(max+1)). Avoid many scans on deep reductions. */
    mov eax, r8d
    sub eax, r14d
    imul eax, ebp
    cmp eax, 4*65536
    jbe .Lportion
    mov rcx, r8
    xor edx, edx
.Llargest:
    sub rcx, 4
    mov eax, [rcx]
    cmp edx, eax
    cmovb edx, eax
    cmp rcx, r14
    ja .Llargest
    lea esi, [rdx+1]
    mov eax, ebp
    xor edx, edx
    div esi
    lea esi, [rax+1]
.Lportion:
    mov eax, ebp
    xor edx, edx
    div esi
    inc esi
    test eax, eax
    jnz .Lportion_ok
    inc eax
.Lportion_ok:
    mov rcx, r8
.Lbackwards:
    sub rcx, 4
    cmp [rcx], eax
    jb .Lsmaller
    sub [rcx], eax
    sub ebp, eax
    jz .Lkernel_done
    cmp eax, ebp
    cmova eax, ebp
.Lsmaller:
    cmp rcx, r14
    ja .Lbackwards
    jmp .Lportion
.Lkernel_done:
    lea rbx, [rbx+r10*8]
    dec r13d
    jnz .Lkx
    lea r9, [r9+r11*8]
    dec r12d
    jnz .Lky
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

/* Each direct invocation has <=1000 taps, or comes from the second half
   of a split with at most ceil(1 + sqrt(MAX_SIDE)) = 92 per axis. A thin
   image in the first case can need as many as 500 source row pointers. */
.equ X,       0
.equ Y,      32
.equ TABLE,  64
.equ COUNT,  72
.equ YPOS,   76
.equ YBASE,  80
.equ XBOUND, 88
.equ XMAX,   92
.equ XOFF,   96
.equ ROWEND,104
.equ OUTEND, 112
.equ FRAME, 120

/* Accumulate two pairs of independent 32-bit sums in two 64-bit registers.
   Even premultiplied channels are bounded by 255*255*65536 < 2^32, hence
   a product cannot carry between the two fields. Horizontal edges use the
   same coefficients as the interior but clamp every source coordinate. */
.macro accumulate rgba, clipped
.if \clipped
    mov eax, ebp
    sar eax, 16
    add eax, [rsp+X+N]
    mov [rsp+XOFF], eax
.else
.if \rgba
    shl eax, 2
.else
    lea eax, [rax+rax*2]
.endif
    mov [rsp+XOFF], rax
.endif
.Linrow\@:
.if \clipped
    mov r10d, ebp
    sar r10d, 16
.else
    mov r10d, [rsp+X+N]
    mov rsi, [r11]
    add rsi, [rsp+XOFF]
.endif
.Ltap\@:
.if \clipped
    xor esi, esi
    cmp r10d, esi
    cmovg esi, r10d
    cmp esi, [rsp+XMAX]
    cmovg esi, [rsp+XMAX]
.if \rgba
    shl esi, 2
.else
    lea esi, [rsi+rsi*2]
.endif
    add rsi, [r11]
.endif
    movzx eax, byte ptr [rsi+1]
    shl rax, 32
    mov al, [rsi]
    movzx edx, byte ptr [rsi+2]
.if \rgba
    or rdx, r15
    movzx ecx, byte ptr [rsi+3]
    imul ecx, [rdi]
.else
    mov ecx, [rdi]
.endif
    imul rax, rcx
    imul rdx, rcx
    add r8, rax
    add r9, rdx
    add rdi, 4
.if \clipped
    inc r10d
    cmp r10d, [rsp+XOFF]
    jl .Ltap\@
.else
    add rsi, 3+\rgba
    dec r10d
    jnz .Ltap\@
.endif
    add r11, 8
    cmp r11, r14
    jb .Linrow\@
.endm

/* int sample(src,dst,may_split,scale_x,scale_y) */
.type .Lsample,@function
.Lsample:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, FRAME
    mov r12, rdi
    mov r13, rsi
    mov ebx, edx
    lea rdi, [rsp+X]
    call .Laxis
    lea rdi, [rsp+Y]
    movapd xmm0, xmm1
    call .Laxis
    imul eax, [rsp+X+N]
    mov [rsp+COUNT], eax
    cmp eax, 1000
    jbe .Ldirect
    test ebx, ebx
    jz .Ldirect
    /* Split coarse reductions at sqrt(scale). Round the intermediate
       raster dimensions, but not the ratios: pass two uses scale/sqrt,
       whose last bit can change a 16.16 advance. Only the first pass can
       split again; after two roots each axis is <=11 taps. */
    sqrtsd xmm0, [rsp+X+SCALE]
    sqrtsd xmm1, [rsp+Y+SCALE]
    /* No phase tables in the caller on this path; reuse their slots. */
    movsd [rsp+X+COEF], xmm0
    movsd [rsp+Y+COEF], xmm1
    cvtsi2sd xmm2, dword ptr [r12+WIDTH]
    cvtsi2sd xmm3, dword ptr [r12+HEIGHT]
    mulsd xmm2, xmm0
    mulsd xmm3, xmm1
    addsd xmm2, [rip+.Lhalf]
    addsd xmm3, [rip+.Lhalf]
    cvttsd2si ecx, xmm2
    cvttsd2si r8d, xmm3
    xor edi, edi
    mov esi, [r12+ALPHA]
    mov edx, 8
    call gdk_pixbuf_new@PLT
    test rax, rax
    jz .Lsample_done
    mov rbx, rax
    mov rdi, r12
    mov rsi, rbx
    mov edx, 1
    movsd xmm0, [rsp+X+COEF]
    movsd xmm1, [rsp+Y+COEF]
    call .Lsample
    test eax, eax
    jz .Ldrop_tmp
    mov rdi, rbx
    mov rsi, r13
    xor edx, edx
    movsd xmm0, [rsp+X+SCALE]
    movsd xmm1, [rsp+Y+SCALE]
    divsd xmm0, [rsp+X+COEF]
    divsd xmm1, [rsp+Y+COEF]
    call .Lsample
.Ldrop_tmp:
    mov ebp, eax
    mov rdi, rbx
    call free@PLT
    mov eax, ebp
    jmp .Lsample_done

.Ldirect:
    /* Allocate the row pointer vector just after the tables. */
    mov ebx, eax
    shl ebx, 10                      /* 16*16 kernels of COUNT dwords */
    mov ebp, [rsp+X+N]
    shl ebp, 7                       /* 16 phases of N doubles */
    add ebp, ebx
    mov edi, [rsp+Y+N]
    imul edi, edi, 136               /* phases + N row pointers */
    add edi, ebp
    call malloc@PLT
    test rax, rax
    jz .Lsample_done
    mov [rsp+TABLE], rax
    add rbx, rax
    add rbp, rax
    mov [rsp+X+COEF], rbx
    mov [rsp+Y+COEF], rbp
    lea rdi, [rsp+X]
    call .Lphases
    lea rdi, [rsp+Y]
    call .Lphases
    lea rdi, [rsp+X]
    lea rsi, [rsp+Y]
    mov rdx, [rsp+TABLE]
    call .Lkernels
    mov eax, [rsp+Y+N]
    shl eax, 7
    add rbp, rax
    mov [rsp+Y+COEF], rbp            /* row pointers replace phase pointer */
    mov eax, [rsp+Y+N]
    lea r14, [rbp+rax*8]
    mov eax, [r12+WIDTH]
    lea ecx, [rax-1]
    mov [rsp+XMAX], ecx
    inc eax
    sub eax, [rsp+X+N]
    xor ecx, ecx
    test eax, eax
    cmovs eax, ecx
    mov [rsp+XBOUND], eax
    mov eax, [rsp+Y+START]
    mov [rsp+YPOS], eax
    lea rbx, [r13+DATA]
    mov eax, [r13+STRIDE]
    imul eax, [r13+HEIGHT]
    add rax, rbx
    mov [rsp+OUTEND], rax
    mov r15, 0x100000000

.Loutrow:
    mov ebp, [rsp+YPOS]
    mov eax, ebp
    shr eax, 12
    and eax, 15
    shl eax, 4
    imul eax, [rsp+COUNT]
    mov rcx, [rsp+TABLE]
    lea rax, [rcx+rax*4]
    mov [rsp+YBASE], rax
    sar ebp, 16
    mov r11, [rsp+Y+COEF]
    mov ecx, [r12+HEIGHT]
    dec ecx
.Lsource_row:
    xor eax, eax
    cmp ebp, eax
    cmovg eax, ebp
    cmp eax, ecx
    cmovg eax, ecx
    imul eax, [r12+STRIDE]
    lea rax, [r12+DATA+rax]
    mov [r11], rax
    add r11, 8
    inc ebp
    cmp r11, r14
    jb .Lsource_row
    mov eax, [r13+WIDTH]
    mov ecx, [r13+ALPHA]
    add ecx, 3
    imul eax, ecx
    add rax, rbx
    mov [rsp+ROWEND], rax
    mov ebp, [rsp+X+START]

.Loutcol:
    mov eax, ebp
    shr eax, 12
    and eax, 15
    imul eax, [rsp+COUNT]
    mov rdi, [rsp+YBASE]
    lea rdi, [rdi+rax*4]
    mov r11, [rsp+Y+COEF]
    xor r8d, r8d
    xor r9d, r9d
    mov eax, ebp
    sar eax, 16
    cmp dword ptr [r12+ALPHA], 0
    je .Lrgb
    cmp eax, [rsp+XBOUND]
    jae .Lrgba_edge
    accumulate 1,0
    jmp .Lstraight
.Lrgba_edge:
    accumulate 1,1
.Lstraight:
    /* Convert back to straight RGBA. Alpha is truncated, and each color
       uses the reciprocal of the full (unrounded) weighted alpha. */
    mov rax, r9
    shr rax, 32
    jz .Ltransparent
    cvtsi2sd xmm1, eax
    movsd xmm0, [rip+.Lunit]
    divsd xmm0, xmm1
    shr eax, 16
    mov [rbx+3], al
    mov eax, r8d
    shr r8, 32
    mov edx, r9d
    cvtsi2sd xmm1, rax
    cvtsi2sd xmm2, r8
    cvtsi2sd xmm3, rdx
    mulsd xmm1, xmm0
    mulsd xmm2, xmm0
    mulsd xmm3, xmm0
    cvttsd2si eax, xmm1
    cvttsd2si ecx, xmm2
    cvttsd2si edx, xmm3
    mov [rbx], al
    mov [rbx+1], cl
    mov [rbx+2], dl
    add rbx, 4
    jmp .Lnext
.Ltransparent:
    mov dword ptr [rbx], 0
    add rbx, 4
    jmp .Lnext
.Lrgb:
    cmp eax, [rsp+XBOUND]
    jae .Lrgb_edge
    accumulate 0,0
    /* Interior RGB: round the 2x2 kernel, otherwise round up. */
    mov ecx, 65535
    mov edx, 32768
    cmp dword ptr [rsp+COUNT], 4
    cmove ecx, edx
    mov eax, r8d
    shr r8, 32
    add eax, ecx
    add r8d, ecx
    add r9d, ecx
    shr eax, 16
    shr r8d, 16
    shr r9d, 16
    jmp .Lrgb_store
.Lrgb_edge:
    accumulate 0,1
    /* Edge path emulates an opaque alpha of 255 with a 24-bit divisor. */
    imul eax, r8d, 255
    shr r8, 32
    imul r8d, r8d, 255
    imul r9d, r9d, 255
    add eax, 0xffffff
    add r8d, 0xffffff
    add r9d, 0xffffff
    shr eax, 24
    shr r8d, 24
    shr r9d, 24
.Lrgb_store:
    mov [rbx], al
    mov [rbx+1], r8b
    mov [rbx+2], r9b
    add rbx, 3
.Lnext:
    add ebp, [rsp+X+STEP]
    cmp rbx, [rsp+ROWEND]
    jb .Loutcol
    add rbx, 3
    and rbx, -4
    mov eax, [rsp+Y+STEP]
    add [rsp+YPOS], eax
    cmp rbx, [rsp+OUTEND]
    jb .Loutrow
    mov rdi, [rsp+TABLE]
    call free@PLT
    mov eax, 1
.Lsample_done:
    add rsp, FRAME
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

.section .note.GNU-stack,"",@progbits
