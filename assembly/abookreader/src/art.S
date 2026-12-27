#include "abi.inc"

/* Borrowed GBytes in, owned GBytes or g_free-able paths out.  No mutable
 * global state: preflight, decoding and publication may run on a worker. */
.equ ART_BYTES,  8388608
.equ ART_EDGE,   8192
.equ ART_PIXELS, 16777216
.equ ART_PNG,    1
.equ ART_WEBP,   2
.equ ART_SVG,    3
.equ ART_JPEG,   4
.equ ART_GIF,    5
.equ ART_ANIM,   6
.equ ART_CMYK,   7

.section .rodata
.Lempty:    .asciz ""
.Lframe:    .asciz "<svg xmlns='http://www.w3.org/2000/svg' width='%u' height='%u'><image width='100%%' height='100%%' href='data:image/%s;base64,%s'/></svg>"
.Lgif_mime: .asciz "gif"
.Lweb_mime: .asciz "webp"
.Lcmyk:     .asciz "jpeg"
.Lsvg:      .asciz "svg"
.Lwidth:    .asciz "width"
.Lheight:   .asciz "height"
.Lviewbox:  .asciz "viewBox"
.Limage:    .asciz "image"
.Lfeimage:  .asciz "feImage"
.Lhref:     .asciz "href"
.Lbase:     .asciz "base"
.Linclude:  .asciz "include"
.Lstyle:    .asciz "style"
.Ldata:     .asciz "data:"
.Limgdata:  .asciz "data:image/"
.Lb64:      .asciz ";base64,"
.Limport:   .asciz "@import"
.Ldelim:    .asciz " \t\n\r,"
.Lapp:      .asciz "aebookreader"
.Lshelf:    .asciz "shelf"
.Lcovers:   .asciz "covers"
.Lfilename: .asciz "%s/%s.png"
.Ltemp:     .asciz ".XXXXXX"
.balign 8
.Lone:      .double 1.0
.Lhalf:     .double 0.5
.Llimit:    .double 8192.0
.Ldpi:      .double 96.0
.Lpt:       .double 1.3333333333333333
.Lpc:       .double 16.0
.Lcm:       .double 37.79527559055118
.Lmm:       .double 3.779527559055118
.balign 16
.Llower: .fill 16,1,32
.LalphaStart: .fill 16,1,128-'a'
.LalphaEnd: .fill 16,1,128+26
.LdigitStart: .fill 16,1,128-'0'
.LdigitEnd: .fill 16,1,128+10
.Lplus: .fill 16,1,'+'
.Lslash: .fill 16,1,'/'


.text
/* raster_probe(data, size, &{w,h}). No decoder allocation at probe time.
 * Accept only the four formats supported by the reader, not every format
 * registered on the host. All reads are bounded by the supplied byte count. */
.type .Lraster_probe,@function
.Lraster_probe:
    cmp rsi, 10
    jb .Lno_size
    mov r8, rdx
    mov rax, 0x0a1a0a0d474e5089
    cmp [rdi], rax
    je .Lprobe_png
    cmp word ptr [rdi], 0xd8ff
    je .Lprobe_jpeg
    cmp dword ptr [rdi], 0x38464947             /* GIF8 */
    je .Lprobe_gif
    cmp dword ptr [rdi], 0x46464952             /* RIFF */
    jne .Lno_size
    cmp rsi, 20
    jb .Lno_size
    cmp dword ptr [rdi+8], 0x50424557           /* WEBP */
    jne .Lno_size
    mov eax, [rdi+4]
    add rax, 8
    cmp rax, rsi
    ja .Lno_size
    push r8
    push rdi
    push rsi
    lea rcx, [rdx+4]
    call WebPGetInfo@PLT
    pop rsi
    pop rdi
    pop r8
    test eax, eax
    jz .Lno_size
    mov ecx, [r8]
    mov edx, [r8+4]
    mov eax, ART_WEBP
    cmp rsi, 30
    jb .Lcheck_wh
    cmp dword ptr [rdi+12], 0x58385056           /* VP8X */
    jne .Lcheck_wh
    test byte ptr [rdi+20], 2                    /* animation flag */
    jz .Lcheck_wh
    mov eax, ART_ANIM
    jmp .Lcheck_wh
.Lprobe_png:
    cmp rsi, 33
    jb .Lno_size
    mov rax, 0x524448490d000000                 /* 13, IHDR */
    cmp [rdi+8], rax
    jne .Lno_size
    mov ecx, [rdi+16]
    mov edx, [rdi+20]
    bswap ecx
    bswap edx
    mov eax, ART_PNG
    jmp .Lcheck_wh
.Lprobe_gif:
    cmp rsi, 13
    jb .Lno_size
    cmp word ptr [rdi+4], 0x6137
    je .Lgif_wh
    cmp word ptr [rdi+4], 0x6139
    jne .Lno_size
.Lgif_wh:
    movzx ecx, word ptr [rdi+6]
    movzx edx, word ptr [rdi+8]
    /* Enforce the logical screen on the first image descriptor too. An
     * individual frame can otherwise claim a far larger local raster. */
    lea r9, [rdi+rsi]
    movzx eax, byte ptr [rdi+10]
    add rdi, 13
    test al, 128
    jz .Lgif_block
    and eax, 7
    xchg eax, ecx
    mov esi, 6
    shl esi, cl
    xchg eax, ecx
    add rdi, rsi
.Lgif_block:
    cmp rdi, r9
    jae .Lno_size
    cmp byte ptr [rdi], 0x2c
    je .Lgif_descriptor
    cmp byte ptr [rdi], 0x21
    jne .Lno_size
    add rdi, 2
.Lgif_extension:
    cmp rdi, r9
    jae .Lno_size
    movzx eax, byte ptr [rdi]
    lea rdi, [rdi+rax+1]
    test eax, eax
    jnz .Lgif_extension
    jmp .Lgif_block
.Lgif_descriptor:
    sub r9, rdi
    cmp r9, 11
    jb .Lno_size
    movzx eax, word ptr [rdi+5]
    test eax, eax
    jz .Lno_size
    movzx esi, word ptr [rdi+1]
    add eax, esi
    cmp eax, ecx
    ja .Lno_size
    movzx eax, word ptr [rdi+7]
    test eax, eax
    jz .Lno_size
    movzx esi, word ptr [rdi+3]
    add eax, esi
    cmp eax, edx
    ja .Lno_size
    /* A partial frame would otherwise be indistinguishable from a fully
     * transparent illustration when painted by the SVG image decoder. */
    movzx eax, byte ptr [rdi+9]
    add rdi, 10
    sub r9, 10
    test al, 128
    jz .Lgif_lzw
    and eax, 7
    xchg eax, ecx
    mov esi, 6
    shl esi, cl
    xchg eax, ecx
    add rdi, rsi
    sub r9, rsi
    jb .Lno_size
.Lgif_lzw:
    cmp r9, 4
    jb .Lno_size
    movzx eax, byte ptr [rdi]
    sub eax, 2
    cmp eax, 6
    ja .Lno_size
    inc rdi
    dec r9
    cmp byte ptr [rdi], 0
    je .Lno_size
.Lgif_data:
    movzx eax, byte ptr [rdi]
    test eax, eax
    jz .Lgif_ready
    inc eax
    sub r9, rax
    jbe .Lno_size
    add rdi, rax
    jmp .Lgif_data
.Lgif_ready:
    mov eax, ART_GIF
    jmp .Lcheck_wh
.Lprobe_jpeg:
    add rdi, 2
    sub rsi, 2
.Ljpeg_marker:
    cmp rsi, 4
    jb .Lno_size
    cmp byte ptr [rdi], 0xff
    jne .Lno_size
    inc rdi
    dec rsi
    movzx eax, byte ptr [rdi]
    cmp al, 0xff                               /* marker fill */
    je .Ljpeg_marker
    inc rdi
    dec rsi
    movzx ecx, word ptr [rdi]
    rol cx, 8
    cmp ecx, 2
    jb .Lno_size
    cmp rcx, rsi
    ja .Lno_size
    cmp al, 0xc0
    jb .Lno_size
    cmp al, 0xc2                               /* baseline/extended/progressive */
    jbe .Ljpeg_wh
    cmp al, 0xda                               /* no SOF before SOS */
    je .Lno_size
    cmp al, 0xd9
    je .Lno_size
    add rdi, rcx
    sub rsi, rcx
    jmp .Ljpeg_marker
.Ljpeg_wh:
    cmp ecx, 11
    jb .Lno_size
    movzx eax, byte ptr [rdi+7]                 /* JPEG frame components */
    lea eax, [rax+rax*2+8]
    cmp ecx, eax
    jne .Lno_size
    movzx edx, word ptr [rdi+3]
    movzx ecx, word ptr [rdi+5]
    rol dx, 8
    rol cx, 8
    mov eax, ART_JPEG
    cmp byte ptr [rdi+7], 4
    jne .Lcheck_wh
    mov eax, ART_CMYK
.Lcheck_wh:
    lea esi, [rcx-1]
    cmp esi, ART_EDGE-1
    ja .Lno_size
    lea esi, [rdx-1]
    cmp esi, ART_EDGE-1
    ja .Lno_size
    mov esi, ecx
    imul esi, edx
    cmp esi, ART_PIXELS
    ja .Lno_size
    mov [r8], ecx
    mov [r8+4], edx
    ret
.Lno_size:
    xor eax, eax
    ret

/* xmlFree is an exported function pointer, not a function. */
.type .Lxml_free,@function
.Lxml_free:
    mov rax, qword ptr [rip+xmlFree@GOTPCREL]
    jmp qword ptr [rax]

/* One CSS pixel length. Missing or percentage lengths defer to the viewBox;
 * distinguish those from a malformed, negative, infinite or oversized size. */
.type .Lsvg_axis,@function
.Lsvg_axis:
    push rbx
    sub rsp, 16
    call xmlTextReaderGetAttribute@PLT
    mov rbx, rax
    test rax, rax
    jz .Laxis_return
    mov rdi, rbx
    call g_strchomp@PLT
    mov rdi, rbx
    mov rsi, rsp
    call g_ascii_strtod@PLT
    mov rdi, [rsp]
    cmp rdi, rbx
    je .Laxis_invalid
    pxor xmm1, xmm1
    ucomisd xmm0, xmm1
    jbe .Laxis_invalid
    cmp byte ptr [rdi], '%'
    je .Laxis_percent
    cmp byte ptr [rdi], 0
    je .Laxis_unit_ok
    movzx edx, word ptr [rdi]
    or edx, 0x2020
    add rdi, 2
    cmp edx, 0x7870                            /* px */
    je .Laxis_unit_ok
    lea rax, [rip+.Lpt]
    cmp edx, 0x7470                            /* pt */
    je .Laxis_scale
    lea rax, [rip+.Lpc]
    cmp edx, 0x6370                            /* pc */
    je .Laxis_scale
    lea rax, [rip+.Ldpi]
    cmp edx, 0x6e69                            /* in */
    je .Laxis_scale
    lea rax, [rip+.Lcm]
    cmp edx, 0x6d63                            /* cm */
    je .Laxis_scale
    lea rax, [rip+.Lmm]
    cmp edx, 0x6d6d                            /* mm */
    jne .Laxis_invalid
.Laxis_scale:
    mulsd xmm0, [rax]
.Laxis_unit_ok:
    movsd [rsp+8], xmm0
    call g_strchug@PLT
    cmp byte ptr [rax], 0
    jne .Laxis_invalid
    movsd xmm0, [rsp+8]
    call .Lpixel_count
    jmp .Laxis_free
.Laxis_percent:
    inc rdi
    call g_strchug@PLT
    cmp byte ptr [rax], 0
    jne .Laxis_invalid
    xor eax, eax
    jmp .Laxis_free
.Laxis_invalid:
    mov eax, -1
.Laxis_free:
    mov [rsp], eax
    mov rdi, rbx
    call .Lxml_free
    mov eax, [rsp]
.Laxis_return:
    add rsp, 16
    pop rbx
    ret

.type .Lpixel_count,@function
.Lpixel_count:
    mov eax, -1
    ucomisd xmm0, [rip+.Lone]
    jb .Lpixel_ret
    ucomisd xmm0, [rip+.Llimit]
    ja .Lpixel_ret
    addsd xmm0, [rip+.Lhalf]
    cvttsd2si eax, xmm0
.Lpixel_ret:
    ret

/* Read the SVG root only. In particular, art_size never expands image URLs
 * or allocates a renderer to reserve layout space for an illustration. */
.type .Lsvg_wh,@function
.Lsvg_wh:
    push rbx
    push r12
    push r13
    sub rsp, 32
    mov rbx, rdi
    mov r12, rsi
    call xmlTextReaderConstLocalName@PLT
    mov rdi, rax
    lea rsi, [rip+.Lsvg]
    call g_strcmp0@PLT
    test eax, eax
    jnz .Lwh_bad
    mov rdi, rbx
    lea rsi, [rip+.Lwidth]
    call .Lsvg_axis
    test eax, eax
    js .Lwh_bad
    mov [r12], eax
    mov rdi, rbx
    lea rsi, [rip+.Lheight]
    call .Lsvg_axis
    test eax, eax
    js .Lwh_bad
    mov [r12+4], eax
    mov rdi, rbx
    lea rsi, [rip+.Lviewbox]
    call xmlTextReaderGetAttribute@PLT
    test rax, rax
    jz .Lwh_done
    mov [rsp+8], rax
    mov rbx, rax
    xor r13d, r13d
.Lbox_loop:
    mov rdi, rbx
    lea rsi, [rip+.Ldelim]
    call strspn@PLT
    add rbx, rax
    mov rdi, rbx
    mov rsi, rsp
    call g_ascii_strtod@PLT
    cmp rbx, [rsp]
    je .Lbox_fail
    mov rbx, [rsp]
    movq rax, xmm0
    shr rax, 52
    and eax, 0x7ff
    cmp eax, 0x7ff                             /* NaN or infinity */
    je .Lbox_fail
    cmp r13d, 2
    jb .Lbox_next
    call .Lpixel_count
    test eax, eax
    js .Lbox_fail
    mov [rsp+r13*4+8], eax
.Lbox_next:
    inc r13d
    cmp r13d, 4
    jb .Lbox_loop
    mov rdi, rbx
    call g_strchug@PLT
    cmp byte ptr [rax], 0
    jne .Lbox_fail
    cmp dword ptr [r12], 0
    je .Lbox_apply
    cmp dword ptr [r12+4], 0
    jne .Lbox_free
.Lbox_apply:
    mov rax, [rsp+16]
    mov [r12], rax
.Lbox_free:
    mov rdi, [rsp+8]
    call .Lxml_free
.Lwh_done:
    cmp dword ptr [r12], 0
    je .Lwh_bad
    cmp dword ptr [r12+4], 0
    je .Lwh_bad
    mov eax, ART_SVG
    jmp .Lwh_return
.Lbox_fail:
    mov rdi, [rsp+8]
    call .Lxml_free
.Lwh_bad:
    xor eax, eax
.Lwh_return:
    add rsp, 32
    pop r13
    pop r12
    pop rbx
    ret

/* Raster-only data URI. Percent escapes would let a URI decoder see bytes
 * different from the ones passed to the raster probe. Reject those, and
 * nested SVG/XML, before handing any data to librsvg. Returns pixel count. */
.type .Lembedded,@function
.Lembedded:
    push rbx
    sub rsp, 16
    mov rbx, rdi
    lea rsi, [rip+.Limgdata]
    mov edx, 11
    call g_ascii_strncasecmp@PLT
    test eax, eax
    jne .Lembed_bad
    lea rdi, [rbx+11]
    mov esi, ';'
    call strchr@PLT
    test rax, rax
    jz .Lembed_bad
    lea rdx, [rbx+11]
    mov rcx, rax
    sub rcx, rdx
    cmp rcx, 3
    jb .Lembed_bad
    cmp rcx, 4
    ja .Lembed_bad
    mov edx, [rdx]
    or edx, 0x20202020
    mov ecx, ART_PNG
    cmp edx, 0x3b676e70                         /* png; */
    je .Lembed_type
    mov ecx, ART_GIF
    cmp edx, 0x3b666967                         /* gif; */
    je .Lembed_type
    mov ecx, ART_JPEG
    cmp edx, 0x3b67706a                         /* jpg; */
    je .Lembed_type
    cmp edx, 0x6765706a                         /* jpeg */
    je .Lembed_type
    mov ecx, ART_WEBP
    cmp edx, 0x70626577                         /* webp */
    jne .Lembed_bad
.Lembed_type:
    mov [rsp+4], ecx
    mov rbx, rax
    mov rdi, rax
    lea rsi, [rip+.Lb64]
    mov edx, 8
    call g_ascii_strncasecmp@PLT
    test eax, eax
    jnz .Lembed_bad
    add rbx, 8
    /* GLib skips invalid characters. Reject them here so the renderer
     * and the preflight must see exactly the same decoded image. */
 /* Check uninterrupted runs of 16 alphabet bytes. Never read beyond
  * the terminator. Fold case, bias ranges to -128 and compare signed. */
 mov rdi,rbx
 call strlen@PLT
 mov rdi,rbx
 movdqa xmm4,[rip+.LalphaEnd]
 movdqa xmm5,[rip+.LdigitEnd]
 movdqa xmm6,[rip+.Lplus]
 movdqa xmm7,[rip+.Lslash]
 cmp rax,16
 jb .Lurirest
.Luriblock:
 movdqu xmm0,[rdi]
 movdqa xmm1,xmm0
 por xmm1,[rip+.Llower]
 paddb xmm1,[rip+.LalphaStart]
 movdqa xmm2,xmm4
 pcmpgtb xmm2,xmm1
 movdqa xmm1,xmm0
 paddb xmm1,[rip+.LdigitStart]
 movdqa xmm3,xmm5
 pcmpgtb xmm3,xmm1
 por xmm2,xmm3
 movdqa xmm1,xmm0
 pcmpeqb xmm1,xmm6
 pcmpeqb xmm0,xmm7
 por xmm0,xmm1
 por xmm0,xmm2
 pmovmskb ecx,xmm0
 cmp ecx,65535
 jne .Lurirest
 add rdi,16
 sub rax,16
 cmp rax,16
 jae .Luriblock
.Lurirest:
 /* Whitespace and padding (including all that follows) use the
  * original grammar. The preceding count fits in the 12 MiB limit. */
 mov rcx,rdi
 sub rcx,rbx
    xor edx, edx
.Lb64_next:
    movzx eax, byte ptr [rdi]
    inc rdi
    test eax, eax
    jz .Lb64_done
    cmp eax, ' '
    je .Lb64_next
    lea esi, [rax-9]
    cmp esi, 4
    jbe .Lb64_next
    inc ecx
    cmp eax, '='
    je .Lb64_pad
    test edx, edx
    jnz .Lembed_bad
    cmp eax, '/'
    je .Lb64_next
    cmp eax, '+'
    je .Lb64_next
    lea esi, [rax-'0']
    cmp esi, 9
    jbe .Lb64_next
    or eax, 32
    sub eax, 'a'
    cmp eax, 25
    jbe .Lb64_next
    jmp .Lembed_bad
.Lb64_pad:
    inc edx
    cmp edx, 2
    jbe .Lb64_next
    jmp .Lembed_bad
.Lb64_done:
    test ecx, ecx
    jz .Lembed_bad
    test ecx, 3
    jnz .Lembed_bad
    mov rdi, rbx
    lea rsi, [rsp+8]
    call g_base64_decode@PLT
    test rax, rax
    jz .Lembed_bad
    mov rbx, rax
    mov rdi, rax
    mov rsi, [rsp+8]
    lea rdx, [rsp+8]
    call .Lraster_probe
    mov [rsp], eax
    mov rdi, rbx
    call g_free@PLT
    mov eax, [rsp]
    mov edx, ART_WEBP
    cmp eax, ART_ANIM
    cmove eax, edx
    mov edx, ART_JPEG
    cmp eax, ART_CMYK
    cmove eax, edx
    cmp eax, [rsp+4]                           /* actual type must match MIME */
    jne .Lembed_bad
    mov eax, [rsp+8]
    imul eax, [rsp+12]
    jmp .Lembed_return
.Lembed_bad:
    xor eax, eax
.Lembed_return:
    add rsp, 16
    pop rbx
    ret

/* Forbid CSS imports, escaped URLs and extra data: sources; ordinary local
 * paint servers, e.g. fill="url(#gradient)", remain available. */
.type .Lsafe_style,@function
.Lsafe_style:
    push rbx
    mov rbx, rdi
    mov esi, 92                                /* CSS escape */
    call strchr@PLT
    test rax, rax
    jnz .Lcss_bad
    mov rdi, rbx
    lea rsi, [rip+.Limport]
    call strcasestr@PLT
    test rax, rax
    jnz .Lcss_bad
    mov rdi, rbx
    lea rsi, [rip+.Ldata]
    call strcasestr@PLT
    test rax, rax
    sete al
    movzx eax, al
    pop rbx
    ret
.Lcss_bad:
    xor eax, eax
    pop rbx
    ret

/* svg_probe(data, len, &wh, rendering). A memory-only, non-expanding XML
 * reader walks the same document that the renderer will receive. No DTD,
 * external entities, processing instructions, XInclude or caller base URI. */
.type .Lsvg_probe,@function
.Lsvg_probe:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov r12, rdx
    mov r13d, ecx
    xor edx, edx
    xor ecx, ecx
    mov r8d, 0x800860                          /* NO_XXE | NONET | NOWARNING | NOERROR */
    call xmlReaderForMemory@PLT
    test rax, rax
    jz .Lxml_out
    mov rbx, rax
    xor r14d, r14d                              /* root seen */
    mov r15d, 65536                            /* nodes */
    mov dword ptr [rsp], 16000000              /* total embedded pixels */
    mov dword ptr [rsp+4], 16                  /* embedded images */
.Lxml_next:
    mov rdi, rbx
    call xmlTextReaderRead@PLT
    test eax, eax
    jz .Lxml_end
    js .Lxml_bad
    dec r15d
    js .Lxml_bad
    mov rdi, rbx
    call xmlTextReaderNodeType@PLT
    cmp eax, 10                                /* doctype */
    je .Lxml_bad
    cmp eax, 7                                 /* stylesheet PI */
    je .Lxml_bad
    cmp eax, 5                                 /* entity reference */
    je .Lxml_bad
    cmp eax, 1                                 /* start element */
    jne .Lxml_next
    test r14d, r14d
    jnz .Lxml_element
    mov rdi, rbx
    mov rsi, r12
    call .Lsvg_wh
    test eax, eax
    jz .Lxml_bad
    mov r14d, eax
    test r13d, r13d
    jz .Lxml_end                              /* only need the root's size */
.Lxml_element:
    mov rdi, rbx
    call xmlTextReaderDepth@PLT
    cmp eax, 128
    ja .Lxml_bad
    mov rdi, rbx
    call xmlTextReaderAttributeCount@PLT
    cmp eax, 256
    ja .Lxml_bad
    mov rdi, rbx
    call xmlTextReaderConstLocalName@PLT
    mov r12, rax
    mov rdi, rax
    lea rsi, [rip+.Linclude]
    call g_strcmp0@PLT
    test eax, eax
    jz .Lxml_bad
    mov rdi, r12
    lea rsi, [rip+.Limage]
    call g_strcmp0@PLT
    test eax, eax
    jz .Lxml_image
    mov rdi, r12
    lea rsi, [rip+.Lfeimage]
    call g_strcmp0@PLT
    test eax, eax
.Lxml_image:
    sete byte ptr [rsp+8]
    mov rdi, r12
    lea rsi, [rip+.Lstyle]
    call g_strcmp0@PLT
    test eax, eax
    jnz .Lxml_attr
    mov rdi, rbx
    call xmlTextReaderReadString@PLT
    test rax, rax
    jz .Lxml_attr
    mov r12, rax
    mov rdi, rax
    call .Lsafe_style
    mov r13d, eax
    mov rdi, r12
    call .Lxml_free
    test r13d, r13d
    jz .Lxml_bad
.Lxml_attr:
    mov rdi, rbx
    call xmlTextReaderMoveToNextAttribute@PLT
    test eax, eax
    js .Lxml_bad
    jz .Lxml_next
    mov rdi, rbx
    call xmlTextReaderConstLocalName@PLT
    mov r12, rax
    mov rdi, rax
    lea rsi, [rip+.Lbase]
    call g_strcmp0@PLT
    test eax, eax
    jz .Lxml_bad
    mov rdi, rbx
    call xmlTextReaderConstValue@PLT
    test rax, rax
    jz .Lxml_bad
    mov r13, rax
    mov rdi, r12
    lea rsi, [rip+.Lhref]
    call g_strcmp0@PLT
    test eax, eax
    jz .Lxml_href
    mov rdi, r13
    call .Lsafe_style
    test eax, eax
    jnz .Lxml_attr
    jmp .Lxml_bad
.Lxml_href:
    cmp byte ptr [r13], '#'
    je .Lxml_attr
    cmp byte ptr [rsp+8], 0
    je .Lxml_bad
    dec dword ptr [rsp+4]
    js .Lxml_bad
    mov rdi, r13
    call .Lembedded
    test eax, eax
    jz .Lxml_bad
    sub dword ptr [rsp], eax
    jns .Lxml_attr
.Lxml_bad:
    xor r14d, r14d
.Lxml_end:
    mov rdi, rbx
    call xmlFreeTextReader@PLT
    mov eax, r14d
.Lxml_out:
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* prepare(bytes, wh, rendering) -> format or 0 */
.type .Lprepare,@function
.Lprepare:
    test rdi, rdi
    jz .Lno_size
    push rbx
    push r12
    push r13
    sub rsp, 16
    mov r12, rsi
    mov r13d, edx
    mov rsi, rsp
    call g_bytes_get_data@PLT
    mov rbx, rax
    mov rsi, [rsp]
    lea rdx, [rsi-1]
    xor eax, eax
    cmp rdx, ART_BYTES-1
    ja .Lprepared
    mov rdi, rbx
    mov rdx, r12
    call .Lraster_probe
    test eax, eax
    jnz .Lprepared
    /* Don't offer a corrupt raster or compressed XML to the XML parser. */
    cmp byte ptr [rbx], '<'
    je .Ltry_svg
    cmp byte ptr [rbx], 0xef                   /* UTF-8 BOM */
    je .Ltry_svg
    cmp byte ptr [rbx], ' '
    ja .Lprepared
.Ltry_svg:
    mov rdi, rbx
    mov rsi, [rsp]
    mov rdx, r12
    mov ecx, r13d
    call .Lsvg_probe
.Lprepared:
    add rsp, 16
    pop r13
    pop r12
    pop rbx
    ret

.globl art_size
.type art_size,@function
art_size:
    test rsi, rsi
    jz .Lno_size
    test rdx, rdx
    jz .Lno_size
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rsi
    mov r12, rdx
    mov rsi, rsp
    xor edx, edx
    call .Lprepare
    xor edx, edx
    xor ecx, ecx
    test eax, eax
    cmovnz edx, [rsp]
    cmovnz ecx, [rsp+4]
    setnz al
    movzx eax, al
    mov [rbx], edx
    mov [r12], ecx
    add rsp, 8
    pop r12
    pop rbx
    ret
.size art_size, .-art_size

/* Fit a bounded source into a positive box, rounding the shorter axis.
 * Returns width in eax and height in edx, never zero or upscaled. */
.type .Lfit,@function
.Lfit:
    mov eax, [rdi]
    mov ecx, [rdi+4]
    cmp esi, eax
    cmova esi, eax
    cmp edx, ecx
    cmova edx, ecx
    mov r8d, eax
    imul r8d, edx
    mov r9d, ecx
    imul r9d, esi
    cmp r8d, r9d
    jb .Lby_height
    mov ecx, eax
    shr eax, 1
    add eax, r9d
    xor edx, edx
    div ecx
    mov edx, 1
    test eax, eax
    cmovnz edx, eax
    mov eax, esi
    ret
.Lby_height:
    mov esi, edx
    mov eax, ecx
    shr eax, 1
    add eax, r8d
    xor edx, edx
    div ecx
    test eax, eax
    jnz .Lfit_ok
    inc eax
.Lfit_ok:
    mov edx, esi
    ret

/* Render SVG directly at the requested size, with a white page underneath
 * publisher artwork and live type. No filename, base URI or unlimited flag. */
.type .Lrender_svg,@function
.Lrender_svg:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 48
    xor r15d, r15d
    mov r12d, esi
    mov r13d, edx
    mov [rsp+40],rcx
    test rcx,rcx
    jz .Lnew_svg
    mov rbx,[rcx]
    test rbx,rbx
    jnz .Lhave_svg
.Lnew_svg:
    lea rsi, [rsp+32]
    call g_bytes_get_data@PLT
    mov rdi, rax
    mov rsi, [rsp+32]
    xor edx, edx
    call rsvg_handle_new_from_data@PLT
    test rax, rax
    jz .Lsvg_return
    mov rbx, rax
    mov rcx,[rsp+40]
    test rcx,rcx
    jz .Lhave_svg
    mov [rcx],rbx
.Lhave_svg:
    mov rdi, rbx
    movsd xmm0, [rip+.Ldpi]
    call rsvg_handle_set_dpi@PLT
    pxor xmm0, xmm0
    movups [rsp], xmm0
    cvtsi2sd xmm0, r12d
    movsd [rsp+16], xmm0
    cvtsi2sd xmm0, r13d
    movsd [rsp+24], xmm0
    xor edi, edi                               /* CAIRO_FORMAT_ARGB32 */
    mov esi, r12d
    mov edx, r13d
    call cairo_image_surface_create@PLT
    mov r12, rax
    mov rdi, rax
    call cairo_create@PLT
    mov r13, rax
    mov rdi, rax
    movsd xmm0, [rip+.Lone]
    movapd xmm1, xmm0
    movapd xmm2, xmm0
    call cairo_set_source_rgb@PLT
    mov rdi, r13
    call cairo_paint@PLT
    mov rdi, rbx
    mov rsi, r13
    mov rdx, rsp
    mov rcx,[rsp+40]
    call reader_svg_render
    test eax, eax
    jz .Lsvg_cleanup
    /* Opaque white under the entire drawing means no unpremultiplication.
     * Cairo ARGB32 on this little-endian target has BGRA byte order. */
    mov rdi, r12
    call cairo_surface_flush@PLT
    mov rdi, r12
    call cairo_image_surface_get_data@PLT
    test rax, rax
    jz .Lsvg_cleanup
    mov r14, rax
    mov rdi, r12
    call cairo_image_surface_get_stride@PLT
    mov ecx, eax
    mov rdi, r14
    cvttsd2si esi, [rsp+16]
    cvttsd2si edx, [rsp+24]
    mov r8d, 19                                /* PNG_FORMAT_BGRA */
    call .Lwrite_png
    mov r15, rax
.Lsvg_cleanup:
    mov rdi, r13
    call cairo_destroy@PLT
    mov rdi, r12
    call cairo_surface_destroy@PLT
    cmp qword ptr [rsp+40],0
    jne .Lsvg_return
    mov rdi, rbx
    call g_object_unref@PLT
.Lsvg_return:
    mov rax, r15
    add rsp, 48
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* GdkPixbuf is used for RGBA storage and scaling only. Its optional image
 * loaders/savers may require a sandbox helper on PATH. Use memory codecs
 * directly, including in noninteractive inspection and on worker threads. */
.equ PI_VERSION,  8                           /* libpng png_image, 104 bytes */
.equ PI_WIDTH,   12
.equ PI_HEIGHT,  16
.equ PI_FORMAT,  20
.equ PI_FLAGS,   24
.equ PI_WARNING, 32

/* read_png(data, len, rgba, packed_wh) */
.type .Lread_png,@function
.Lread_png:
    push rbx
    push r12
    push r13
    sub rsp, 112
    mov rbx, rdx
    mov r12, rcx
    mov rdx, rsi
    mov rsi, rdi
    mov rdi, rsp
    mov ecx, 13
    xor eax, eax
    rep stosq
    mov dword ptr [rsp+PI_VERSION], 1
    mov rdi, rsp
    call png_image_begin_read_from_memory@PLT
    xor r13d, r13d
    test eax, eax
    jz .Lpng_free
    cmp [rsp+PI_WIDTH], r12
    jne .Lpng_free
    mov dword ptr [rsp+PI_FORMAT], 3            /* PNG_FORMAT_RGBA */
    mov rdi, rsp
    xor esi, esi
    mov rdx, rbx
    xor ecx, ecx                               /* tightly packed */
    xor r8d, r8d
    call png_image_finish_read@PLT
    test eax,eax
    jz .Lpng_free
    mov r13d,1                              /* decoded */
    cmp dword ptr [rsp+PI_WARNING],0
    jne .Lpng_free
    inc r13d                                /* decoded without warnings */
.Lpng_free:
    mov rdi, rsp
    call png_image_free@PLT
    mov eax, r13d
    add rsp, 112
    pop r13
    pop r12
    pop rbx
    ret

/* read_jpeg(data, len, rgba, scaled_wh, source_wh). Confirm the library
 * sees exactly the same dimensions as the marker walk before decompression. */
.type .Lread_jpeg,@function
.Lread_jpeg:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 48
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15, rcx
    mov [rsp+16], r8
    call tjInitDecompress@PLT
    test rax, rax
    jz .Ljpeg_ret
    mov rbx, rax
    mov rdi, rax
    mov rsi, r12
    mov rdx, r13
    lea rcx, [rsp+24]
    lea r8, [rsp+28]
    lea r9, [rsp+32]
    lea rax, [rsp+36]
    mov [rsp], rax
    call tjDecompressHeader3@PLT
    test eax, eax
    jnz .Ljpeg_fail
    mov rax, [rsp+16]
    cmp [rsp+24], rax
    jne .Ljpeg_fail
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    mov rcx, r14
    mov r8d, r15d
    xor r9d, r9d
    shr r15, 32
    mov [rsp], r15
    mov qword ptr [rsp+8], 7                   /* TJPF_RGBA */
    mov qword ptr [rsp+16], 32768              /* TJFLAG_LIMITSCANS */
    call tjDecompress2@PLT
    test eax, eax
    sete al
    movzx r12d, al
    jmp .Ljpeg_free
.Ljpeg_fail:
    xor r12d, r12d
.Ljpeg_free:
    mov rdi, rbx
    call tjDestroy@PLT
    mov eax, r12d
.Ljpeg_ret:
    add rsp, 48
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* Use librsvg's in-process decoder for the first GIF/animated WebP frame
 * and conversion of CMYK JPEG to RGB. Only a constant MIME string, base64
 * and two checked integers enter this fixed document. */
.type .Lfirst_frame,@function
.Lfirst_frame:
    push rbx
    push r12
    push r13
    mov r12, rdx
    mov r13d, ecx
    call g_base64_encode@PLT
    mov rbx, rax
    mov r8, rax
    lea rcx, [rip+.Lgif_mime]
    lea rdx, [rip+.Lweb_mime]
    cmp r13d, ART_ANIM
    cmove rcx, rdx
    lea rdx, [rip+.Lcmyk]
    cmp r13d, ART_CMYK
    cmove rcx, rdx
    mov esi, r12d
    shr r12, 32
    mov edx, r12d
    lea rdi, [rip+.Lframe]
    xor eax, eax
    call g_strdup_printf@PLT
    mov r12, rax
    mov rdi, rbx
    call g_free@PLT
    mov rdi, r12
    call strlen@PLT
    mov rdi, r12
    mov rsi, rax
    xor edx, edx
    call rsvg_handle_new_from_data@PLT
    mov rbx, rax
    mov rdi, r12
    call g_free@PLT
    xor r13d, r13d
    test rbx, rbx
    jz .Lgif_ret
    mov rdi, rbx
    xor esi, esi
    call rsvg_handle_get_pixbuf_and_error@PLT
    mov r13, rax
    mov rdi, rbx
    call g_object_unref@PLT
.Lgif_ret:
    mov rax, r13
    pop r13
    pop r12
    pop rbx
    ret

/* write_png(pixels, width, height, stride, format). Allocate once for a
 * conservative upper bound (raw + 25% + header), then release the slack. */
.type .Lwrite_png,@function
.Lwrite_png:
    push rbx
    push r12
    push r13
    sub rsp, 128
    mov rbx, rdi
    mov r13d, ecx
    lea rdi, [rsp+16]
    mov ecx, 13
    xor eax, eax
    rep stosq
    mov dword ptr [rsp+16+PI_VERSION], 1
    mov [rsp+16+PI_FORMAT], r8d
    mov dword ptr [rsp+16+PI_FLAGS], 2         /* PNG_IMAGE_FLAG_FAST */
    mov [rsp+16+PI_WIDTH], esi
    mov [rsp+16+PI_HEIGHT], edx
    lea eax, [rsi*4+1]
    imul eax, edx
    mov edi, eax
    shr eax, 2
    lea edi, [rdi+rax+512]
    mov [rsp+8], rdi
    call g_try_malloc@PLT
    test rax, rax
    jz .Lwrite_return
    mov r12, rax
    mov r9d, r13d
    mov r8, rbx
    xor ecx, ecx
    lea rdx, [rsp+8]
    mov rsi, r12
    lea rdi, [rsp+16]
    mov qword ptr [rsp], 0
    call png_image_write_to_memory@PLT
    mov rdi, r12
    test eax, eax
    jz .Lwrite_error
    mov rsi, [rsp+8]
    call g_realloc@PLT
    mov rdi, rax
    mov rsi, [rsp+8]
    call g_bytes_new_take@PLT
    jmp .Lwrite_return
.Lwrite_error:
    call g_free@PLT
    xor eax, eax
.Lwrite_return:
    add rsp, 128
    pop r13
    pop r12
    pop rbx
    ret

/* After a full warning-free decode, a plain unscaled 8-bit PNG is
 * already in Kitty's transfer format. Keep only RGB/RGBA, contiguous
 * IDAT data and the canonical final IEND. Any metadata, colour profile,
 * palette, animation, transparency chunk or trailing data requires a
 * fresh encode. The source and the original dimensions were verified
 * by .Lprobe_png and .Lread_png. */
.Lplain_png:
    cmp rsi,57                               /* signature, IHDR, IDAT, IEND */
    jb .Lnot_plain
    cmp byte ptr [rdi+24],8
    jne .Lnot_plain
    mov eax,[rdi+25]
    and eax,~4                               /* 2 = RGB, 6 = RGBA */
    cmp eax,2                                /* normal compression/filter, no interlace */
    jne .Lnot_plain
    lea rdx,[rdi+rsi-12]
    cmp dword ptr [rdx],0
    jne .Lnot_plain
    mov rax,0x826042ae444e4549               /* IEND plus fixed chunk CRC */
    cmp [rdx+4],rax
    jne .Lnot_plain
    add rdi,33
.Lidat:
    lea rax,[rdi+12]
    cmp rax,rdx
    ja .Lnot_plain
    cmp dword ptr [rdi+4],0x54414449
    jne .Lnot_plain
    mov ecx,[rdi]
    bswap ecx
    lea rdi,[rax+rcx]
    cmp rdi,rdx
    jb .Lidat
    sete al
    ret
.Lnot_plain:
    xor eax,eax
    ret

/* raster_png(bytes, w, h, kind, &wh, kitty). Request decoder-level scaling for
 * e.g. progressive JPEG thumbnails; verify the result before encoding. */
.type .Lraster_png,@function
.Lraster_png:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 48
    mov r12d, esi
    mov r13d, edx
    mov r14d, ecx
    xor r15d, r15d
    test r9d,r9d
    cmovne r9,rdi
    mov [rsp+32],r9
    mov rax, [r8]
    mov [rsp+16], rax                          /* source dimensions */
    mov rsi, rsp
    call g_bytes_get_data@PLT
    mov [rsp+8], rax
    cmp r14d, ART_GIF
    jb .Lraster_alloc
    mov rdi, rax
    mov rsi, [rsp]
    mov rdx, [rsp+16]
    mov ecx, r14d
    call .Lfirst_frame
    mov rbx, rax
    test rbx, rbx
    jz .Lraster_return
    mov rdi, rbx
    call gdk_pixbuf_get_has_alpha@PLT
    test eax, eax
    jz .Ldrop_pixels
    jmp .Lgot_pixels
.Lraster_alloc:
    mov ecx, [rsp+16]
    mov r8d, [rsp+20]
    cmp r14d, ART_JPEG
    jne .Lalloc_pixels
    mov edx, 3                                 /* IDCT reduction by 2, 4 or 8 */
.Ljpeg_reduce:
    lea eax, [rcx+1]
    shr eax, 1
    cmp eax, r12d
    jb .Lalloc_pixels
    lea esi, [r8+1]
    shr esi, 1
    cmp esi, r13d
    jb .Lalloc_pixels
    mov ecx, eax
    mov r8d, esi
    dec edx
    jnz .Ljpeg_reduce
.Lalloc_pixels:
    mov [rsp+24], ecx
    mov [rsp+28], r8d
    xor edi, edi
    mov esi, 1
    mov edx, 8
    call gdk_pixbuf_new@PLT
    test rax, rax
    jz .Lraster_return
    mov rbx, rax
    mov rdi, rbx
    call gdk_pixbuf_get_rowstride@PLT
    mov ecx, [rsp+24]
    shl ecx, 2
    cmp eax, ecx
    jne .Ldrop_pixels
    mov rdi, rbx
    call gdk_pixbuf_get_pixels@PLT
    mov rdi, [rsp+8]
    mov rsi, [rsp]
    mov rdx, rax
    mov rcx, [rsp+24]
    cmp r14d, ART_JPEG
    je .Ldecode_jpeg
    cmp r14d, ART_WEBP
    je .Ldecode_webp
    call .Lread_png
    test eax,eax
    jz .Ldrop_pixels
    test al,2
    jz .Lgot_pixels
    cmp qword ptr [rsp+32],0
    je .Lgot_pixels
    cmp [rsp+16],r12d
    jne .Lgot_pixels
    cmp [rsp+20],r13d
    jne .Lgot_pixels
    mov rdi,[rsp+8]
    mov rsi,[rsp]
    call .Lplain_png
    test al,al
    jz .Lgot_pixels
    mov rdi,[rsp+32]
    call g_bytes_ref@PLT
    mov r15,rax
    jmp .Ldrop_pixels
.Ldecode_jpeg:
    mov r8, [rsp+16]
    call .Lread_jpeg
    test eax,eax
    jz .Ldrop_pixels
    cmp qword ptr [rsp+32],0
    je .Lgot_pixels
    cmp [rsp+24],r12d
    jne .Lgot_pixels
    cmp [rsp+28],r13d
    jne .Lgot_pixels
    /* JPEG is opaque. For unscaled interactive transfers, compact the
     * disposable RGBA buffer to RGB before asking the same PNG writer
     * to compress it. Each store ends at or before the source pixel's
     * last byte. The next store replaces the extra byte. */
    mov rdi,rbx
    call gdk_pixbuf_get_pixels@PLT
    mov rdi,rax
    mov rsi,rax
    mov rdx,rax
    mov ecx,r12d
    imul ecx,r13d
.Lpack_rgb:
    mov eax,[rsi]
    mov [rdx],eax
    add rsi,4
    add rdx,3
    dec ecx
    jnz .Lpack_rgb
    mov esi,r12d
    mov edx,r13d
    lea ecx,[r12+r12*2]
    mov r8d,2                              /* PNG_FORMAT_RGB */
    call .Lwrite_png
    mov r15,rax
    jmp .Ldrop_pixels
.Ldecode_webp:
    shl ecx, 2
    mov r8d, ecx
    imul ecx, [rsp+28]
    call WebPDecodeRGBAInto@PLT
.Ldecoded:
    test rax, rax
    jz .Ldrop_pixels
.Lgot_pixels:
    mov rdi, rbx
    call gdk_pixbuf_get_width@PLT
    cmp eax, r12d
    jne .Lscale
    mov rdi, rbx
    call gdk_pixbuf_get_height@PLT
    cmp eax, r13d
    je .Lencode
.Lscale:
    mov rdi, rbx
    mov esi, r12d
    mov edx, r13d
    mov ecx, 2                                 /* GDK_INTERP_BILINEAR */
    call gdk_pixbuf_scale_simple@PLT
    mov r14, rax
    mov rdi, rbx
    call g_object_unref@PLT
    mov rbx, r14
    test rbx, rbx
    jz .Lraster_return
.Lencode:
    mov rdi, rbx
    call gdk_pixbuf_get_pixels@PLT
    mov r14, rax
    mov rdi, rbx
    call gdk_pixbuf_get_rowstride@PLT
    mov ecx, eax
    mov rdi, r14
    mov esi, r12d
    mov edx, r13d
    mov r8d, 3                                 /* PNG_FORMAT_RGBA */
    call .Lwrite_png
    mov r15, rax
.Ldrop_pixels:
    mov rdi, rbx
    call g_object_unref@PLT
.Lraster_return:
    mov rax, r15
    add rsp, 48
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

.globl art_kitty_png
.hidden art_kitty_png
.type art_kitty_png,@function
art_kitty_png:
    xor ecx,ecx
    mov r8d,1
    jmp .Lstart_png
.globl art_png
.type art_png,@function
art_png:
    xor ecx,ecx
.globl next_art_png
.hidden next_art_png
next_art_png:
    xor r8d,r8d
.Lstart_png:
    test esi, esi
    jle .Lno_size
    test edx, edx
    jle .Lno_size
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 24
    mov [rsp+8],rcx
    mov [rsp+16],r8d
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    test rcx,rcx
    jz .Lcheck_input
    cmp qword ptr [rcx],0
    je .Lcheck_input
    mov rax,[rcx+40]
    mov [rsp],rax
    mov eax,ART_SVG
    jmp .Lchecked_input
.Lcheck_input:
    mov rsi, rsp
    mov edx, 1
    call .Lprepare
.Lchecked_input:
    test eax, eax
    jz .Lpng_return
    mov r14d, eax
    mov esi, r12d
    mov edx, r13d
    cmp eax, ART_SVG
    jne .Lfit_png
    mov eax, 2400                              /* cap the vector canvas */
    cmp esi, eax
    cmova esi, eax
    cmp edx, eax
    cmova edx, eax
.Lfit_png:
    mov rdi, rsp
    call .Lfit
    mov rdi, rbx
    mov esi, eax
    cmp r14d, ART_SVG
    jne .Lmake_raster
    mov rcx,[rsp+8]
    test rcx,rcx
    jz .Lsingle_canvas
    mov rax,[rsp]
    mov [rcx+40],rax
.Lsingle_canvas:
    call .Lrender_svg
    jmp .Lpng_return
.Lmake_raster:
    mov ecx, r14d
    mov r8, rsp
    mov r9d,[rsp+16]
    call .Lraster_png
.Lpng_return:
    add rsp, 24
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size art_png, .-art_png

/* Build and verify one private directory under the trusted XDG cache root.
 * Reject a symlink or another user's directory even on a cache hit. */
.type .Lcache_dir,@function
.Lcache_dir:
    push rbx
    sub rsp, 144                               /* Linux x86-64 struct stat */
    xor edx, edx
    xor eax, eax
    call g_build_filename@PLT
    mov rbx, rax
    mov rdi, rax
    mov esi, 0700
    call mkdir@PLT                             /* EEXIST is fine, check below */
    mov rdi, rbx
    mov rsi, rsp
    call lstat@PLT
    test eax, eax
    jnz .Ldir_bad
    mov eax, [rsp+24]                          /* st_mode */
    and eax, 0170022
    cmp eax, 0040000                           /* directory, no group/other write */
    jne .Ldir_bad
    call geteuid@PLT
    cmp eax, [rsp+28]                          /* st_uid */
    jne .Ldir_bad
    mov rax, rbx
    jmp .Ldir_end
.Ldir_bad:
    mov rdi, rbx
    call g_free@PLT
    xor eax, eax
.Ldir_end:
    add rsp, 144
    pop rbx
    ret

/* Publish only a completely written, owner-only inode. Creating a fresh
 * file rather than inheriting an existing destination's mode also avoids
 * following a stale cache symlink. No fsync is needed for regenerable art. */
.type .Lpublish,@function
.Lpublish:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    lea rsi, [rip+.Ltemp]
    xor edx, edx
    xor eax, eax
    call g_strconcat@PLT
    mov r14, rax
    mov rdi, rax
    mov esi, 0x80000                           /* O_CLOEXEC */
    call mkostemp@PLT
    test eax, eax
    js .Lpublish_fail
    mov r15d, eax
    mov edi, eax
    mov esi, 0600
    call fchmod@PLT
    test eax, eax
    jnz .Lpublish_abort
.Lpublish_write:
    mov edi, r15d
    mov rsi, r12
    mov rdx, r13
    call write@PLT
    test rax, rax
    js .Lpublish_errno
    jz .Lpublish_abort
    add r12, rax
    sub r13, rax
    jnz .Lpublish_write
    mov edi, r15d
    call close@PLT
    test eax, eax
    jnz .Lpublish_unlink
    mov rdi, r14
    mov rsi, rbx
    call rename@PLT
    test eax, eax
    jnz .Lpublish_unlink
    mov ebx, 1
    jmp .Lpublish_end
.Lpublish_errno:
    call __errno_location@PLT
    cmp dword ptr [rax], 4                     /* EINTR */
    je .Lpublish_write
.Lpublish_abort:
    mov edi, r15d
    call close@PLT
.Lpublish_unlink:
    mov rdi, r14
    call unlink@PLT
.Lpublish_fail:
    xor ebx, ebx
.Lpublish_end:
    mov rdi, r14
    call g_free@PLT
    mov eax, ebx
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* cache(bytes, subdirectory, width, height). The cache key describes the
 * original bytes, not the filename. Only reuse private, regular PNG files.
 * Publish via a 0600 same-directory temporary and atomic rename, so readers
 * never observe a partial write and simultaneous producers need no lock. */
.type .Lcache,@function
.Lcache:
    test rdi, rdi
    jz .Lno_size
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 160
    mov [rsp+144],r8
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    mov r14d, ecx
    call g_bytes_get_size@PLT
    dec rax
    cmp rax, ART_BYTES-1
    ja .Lcache_bad
    call g_get_user_cache_dir@PLT
    test rax, rax
    jz .Lcache_bad
    cmp byte ptr [rax], '/'
    jne .Lcache_bad
    mov r15, rax
    mov rdi, rax
    mov esi, 0700
    call g_mkdir_with_parents@PLT
    test eax, eax
    jnz .Lcache_bad
    mov rdi, r15
    lea rsi, [rip+.Lapp]
    call .Lcache_dir
    test rax, rax
    jz .Lcache_bad
    mov r15, rax
    mov rdi, rax
    mov rsi, r12
    call .Lcache_dir
    mov r12, rax
    mov rdi, r15
    call g_free@PLT
    test r12, r12
    jz .Lcache_bad
    mov edi, 2                                 /* G_CHECKSUM_SHA256 */
    mov rsi, rbx
    call g_compute_checksum_for_bytes@PLT
    mov r15, rax
    lea rdi, [rip+.Lfilename]
    mov rsi, r12
    mov rdx, rax
    xor eax, eax
    call g_strdup_printf@PLT
    mov [rsp], rax
    mov rdi, r15
    call g_free@PLT
    mov rdi, r12
    call g_free@PLT
    mov r12, [rsp]
    mov rdi, r12
    mov rsi, rsp
    call lstat@PLT
    test eax, eax
    jnz .Lcache_build
    cmp dword ptr [rsp+24], 0100600            /* regular file, 0600 */
    jne .Lcache_build
    cmp qword ptr [rsp+16], 1                  /* st_nlink */
    jne .Lcache_build
    cmp qword ptr [rsp+48], 45                 /* IHDR + IEND */
    jb .Lcache_build
    cmp qword ptr [rsp+48], 81*1024*1024
    ja .Lcache_build
    call geteuid@PLT
    cmp eax, [rsp+28]
    jne .Lcache_build
    /* A truncated file is not a hit. Check both ends without decoding. */
    mov rdi, r12
    mov esi, 0xa0800                           /* CLOEXEC | NOFOLLOW | NONBLOCK */
    xor eax, eax
    call open@PLT
    test eax, eax
    js .Lcache_build
    mov r15d, eax
    mov edi, eax
    mov rsi, rsp
    mov edx, 33
    call read@PLT
    cmp rax, 33
    jne .Lcache_miss
    mov rdi, rsp
    mov esi, 33
    lea rdx, [rsp+56]
    call .Lraster_probe
    cmp eax, ART_PNG
    jne .Lcache_miss
    cmp [rsp+56], r13d
    ja .Lcache_miss
    cmp [rsp+60], r14d
    ja .Lcache_miss
    mov edi, r15d
    mov rsi, rsp
    mov edx, 12
    mov rcx, [rsp+48]
    sub rcx, 12
    call pread@PLT
    cmp rax, 12
    jne .Lcache_miss
    cmp dword ptr [rsp], 0
    jne .Lcache_miss
    mov rax, 0x826042ae444e4549                /* IEND and its CRC */
    cmp [rsp+4], rax
    jne .Lcache_miss
    mov edi, r15d
    call close@PLT
    jmp .Lcache_ok
.Lcache_miss:
    mov edi, r15d
    call close@PLT
.Lcache_build:
    mov rdi, rbx
    mov esi, r13d
    mov edx, r14d
    mov rcx,[rsp+144]
    call next_art_png
    test rax, rax
    jz .Lcache_free
    mov rbx, rax
    mov rdi, rax
    mov rsi, rsp
    call g_bytes_get_data@PLT
    mov rdi, r12
    mov rsi, rax
    mov rdx, [rsp]
    call .Lpublish
    mov r15d, eax
    mov rdi, rbx
    call g_bytes_unref@PLT
    test r15d, r15d
    jz .Lcache_free
.Lcache_ok:
    mov rax, r12
    jmp .Lcache_return
.Lcache_free:
    mov rdi, r12
    call g_free@PLT
.Lcache_bad:
    xor eax, eax
.Lcache_return:
    add rsp, 160
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

.globl thumb_save
.type thumb_save,@function
thumb_save:
    xor r8d,r8d
.globl next_thumb_save
.hidden next_thumb_save
next_thumb_save:
    sub rsp, 8
    lea rsi, [rip+.Lshelf]
    mov edx, 170
    mov ecx, 260
    call .Lcache
    add rsp, 8
    test rax, rax
    jnz .Lthumb_ret
    lea rdi, [rip+.Lempty]
    jmp g_strdup@PLT
.Lthumb_ret:
    ret
.size thumb_save, .-thumb_save

.globl art_export
.type art_export,@function
art_export:
    xor r8d,r8d
    lea rsi, [rip+.Lcovers]
    mov edx, ART_EDGE
    mov ecx, ART_EDGE
    jmp .Lcache
.size art_export, .-art_export
