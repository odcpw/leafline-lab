#include "abi.inc"

/* Embedded images, local image references, and SVG fragments. No URI in
 * the document is opened as a file or handed to a network client. */
.equ X_TYPE,8
.equ X_NAME,16
.equ X_CHILD,24
.equ X_NEXT,48
.equ X_DOC,64
.equ X_PROP,88
.equ IMG_LIMIT,8388608

.macro frame locals=0
    push rbx
    push r12
    push r13
    push r14
    push r15
    .if \locals
    sub rsp,\locals
    .endif
.endm
.macro done locals=0
    .if \locals
    add rsp,\locals
    .endif
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.endm
.macro xml_drop reg
    mov rdi,\reg
    mov rax,qword ptr [rip+xmlFree@GOTPCREL]
    call qword ptr [rax]
.endm

.section .rodata
.Ldata:     .asciz "data:image/"
.Lsvgdata:  .asciz "data:image/svg+xml"
.Lbase64:   .asciz ";base64"
.Lsrc:      .asciz "src"
.Lhref:     .asciz "href"
.Lxhref:    .asciz "xlink:href"
.Lpayload:  .asciz "data"
.Lsvg:      .asciz "svg"
.Limage:    .asciz "image"
.Lfeimage:  .asciz "feImage"
.Ltitle:    .asciz "title"
.Ldesc:     .asciz "desc"
.LsvgNS:    .asciz "http://www.w3.org/2000/svg"
.LlinkNS:   .asciz "http://www.w3.org/1999/xlink"
.Lxlink:    .asciz "xlink"
.Lxmlns:    .asciz "xmlns"
.LxmlnsX:   .asciz "xmlns:xlink"
.Lhtmlbox:  .asciz "viewbox"
.Lviewbox:  .asciz "viewBox"
.Lmime_jpg: .asciz "data:image/jpeg;base64,"
.Lmime_png: .asciz "data:image/png;base64,"
.Lmime_gif: .asciz "data:image/gif;base64,"
.Lmime_webp:.asciz "data:image/webp;base64,"
.Lmime_bmp: .asciz "data:image/bmp;base64,"
.Ljpg:      .asciz ".jpg"
.Ljpeg:     .asciz ".jpeg"
.Ljpe:      .asciz ".jpe"
.Lpng:      .asciz ".png"
.Lgif:      .asciz ".gif"
.Lwebp:     .asciz ".webp"
.Lbmp:      .asciz ".bmp"

.text
/* GBytes *data_image(const char *). Non-base64 URIs can contain binary
 * zero bytes. Validate the alphabet/padding before GLib's lenient decoder. */
.globl data_image
.type data_image,@function
data_image:
    frame 16
    mov rbx,rdi
    test rbx,rbx
    jz .Ldata_fail
    lea rsi,[rip+.Ldata]
    mov edx,11
    call g_ascii_strncasecmp@PLT
    test eax,eax
    jnz .Ldata_fail
    mov rdi,rbx
    mov esi,IMG_LIMIT+1
    call strnlen@PLT
    cmp rax,IMG_LIMIT
    ja .Ldata_fail
    lea rdi,[rbx+11]
    mov esi,','
    call strchr@PLT
    test rax,rax
    jz .Ldata_fail
    lea r12,[rax+1]
    cmp byte ptr [r12],0
    je .Ldata_fail
    lea rdi,[rax-7]
    lea rcx,[rbx+11]
    cmp rax,rcx
    jbe .Ldata_fail
    cmp rdi,rcx
    jbe .Ldata_percent
    lea rsi,[rip+.Lbase64]
    mov edx,7
    call g_ascii_strncasecmp@PLT
    test eax,eax
    jnz .Ldata_percent
    mov rdi,r12
    xor esi,esi                      /* number of nonspace bytes */
    xor edx,edx                      /* padding */
.Lb64char:
    movzx eax,byte ptr [rdi]
    inc rdi
    test eax,eax
    jz .Lb64end
    cmp eax,' '
    je .Lb64char
    lea ecx,[rax-9]
    cmp ecx,4
    jbe .Lb64char
    inc esi
    cmp eax,'='
    je .Lb64pad
    test edx,edx
    jnz .Ldata_fail
    cmp eax,'+'
    je .Lb64char
    cmp eax,'/'
    je .Lb64char
    lea ecx,[rax-'0']
    cmp ecx,9
    jbe .Lb64char
    or eax,32
    sub eax,'a'
    cmp eax,25
    jbe .Lb64char
    jmp .Ldata_fail
.Lb64pad:
    inc edx
    cmp edx,2
    jbe .Lb64char
    jmp .Ldata_fail
.Lb64end:
    test esi,esi
    jz .Ldata_fail
    test esi,3
    jnz .Ldata_fail
    mov rdi,r12
    mov rsi,rsp
    call g_base64_decode@PLT
    test rax,rax
    jz .Ldata_fail
    mov rdi,rax
    mov rsi,[rsp]
    call g_bytes_new_take@PLT
    jmp .Ldata_done
.Ldata_percent:
    mov rdi,r12
    mov rsi,-1
    xor edx,edx
    xor ecx,ecx
    call g_uri_unescape_bytes@PLT
    jmp .Ldata_done
.Ldata_fail:
    xor eax,eax
.Ldata_done:
    done 16
.size data_image,.-data_image

/* Local SVG dependencies are raster files only: never recursively unpack
 * an SVG, follow a chain of URIs, or infer a path outside the ZIP. */
.macro mime ext,prefix
    mov rdi,rbx
    lea rsi,[rip+\ext]
    call g_ascii_strcasecmp@PLT
    test eax,eax
    lea rax,[rip+\prefix]
    jz .Lmime_end
.endm
.Lmime:
    push rbx
    mov esi,'.'
    call strrchr@PLT
    mov rbx,rax
    test rbx,rbx
    jz .Lmime_end
    mime .Ljpg,.Lmime_jpg
    mime .Ljpeg,.Lmime_jpg
    mime .Lpng,.Lmime_png
    mime .Lgif,.Lmime_gif
    mime .Lwebp,.Lmime_webp
    mime .Ljpe,.Lmime_jpg
    mime .Lbmp,.Lmime_bmp
    xor eax,eax
.Lmime_end:
    pop rbx
    ret

/* Localizer state is private to this document. Charge repeated links and
 * unsuccessfully decoded resources as well as successful replacements. */
.equ SV_BOOK,0
.equ SV_BASE,8
.equ SV_READS,16
.equ SV_CHANGE,20
.equ SV_LEFT,24
.equ SV_QUOTA,32                  /* optional chapter-wide media quota */
.equ SV_SIZE,48
.equ Q_RAW,8
.equ Q_READS,16

/* Return an owned raster data URI or NULL. */
.Lraster:
    frame 16
    mov rbx,rdi
    cmp dword ptr [rbx+SV_READS],64
    jae .Lraster_none
    cmp qword ptr [rbx+SV_LEFT],0
    je .Lraster_none
    mov r15,[rbx+SV_QUOTA]
    test r15,r15
    jz .Lraster_book
    cmp qword ptr [r15+Q_RAW],0
    je .Lraster_none
    cmp dword ptr [r15+Q_READS],0
    je .Lraster_none
.Lraster_book:
    mov rax,[rbx+SV_BOOK]
    test rax,rax
    jz .Lraster_none
    cmp qword ptr [rax+B_ZIP],0
    je .Lraster_none
    mov rdi,[rbx+SV_BASE]
    call zip_resolve@PLT
    test rax,rax
    jz .Lraster_none
    mov r12,rax
    mov rdi,rax
    call .Lmime
    mov r13,rax
    test rax,rax
    jz .Lraster_path_end
    inc dword ptr [rbx+SV_READS]
    test r15,r15
    jz .Lraster_open
    dec dword ptr [r15+Q_READS]
.Lraster_open:
    mov rdi,[rbx+SV_BOOK]
    mov rdi,[rdi+B_ZIP]
    mov rsi,r12
    call zip_bytes@PLT
    mov r14,rax
    mov rdi,r12
    call g_free@PLT
    test r14,r14
    jz .Lraster_none
    mov rdi,r14
    mov rsi,rsp
    call g_bytes_get_data@PLT
    mov rdi,rax
    mov rsi,[rsp]
    test rsi,rsi
    jz .Lraster_over
    test r15,r15
    jz .Lraster_size
    sub [r15+Q_RAW],rsi
    jnc .Lraster_size
    mov qword ptr [r15+Q_RAW],0
    jmp .Lraster_over
.Lraster_size:
    cmp rsi,[rbx+SV_LEFT]
    ja .Lraster_over
    sub [rbx+SV_LEFT],rsi
    call g_base64_encode@PLT
    mov r15,rax
    mov rdi,r14
    call g_bytes_unref@PLT
    mov rdi,r13
    mov rsi,r15
    xor edx,edx
    xor eax,eax
    call g_strconcat@PLT
    mov r12,rax
    mov rdi,r15
    call g_free@PLT
    mov rax,r12
    jmp .Lraster_return
.Lraster_over:
    mov qword ptr [rbx+SV_LEFT],0
    mov rdi,r14
    call g_bytes_unref@PLT
    jmp .Lraster_none
.Lraster_path_end:
    mov rdi,r12
    call g_free@PLT
.Lraster_none:
    xor eax,eax
.Lraster_return:
    done 16

/* Visit one element and its descendants. Preserve internal fragment links,
 * data images, geometry, transforms and typography. Remove other URIs: even
 * an empty href is an invalid reference in the renderer's SVG preflight. */
.Lsvg_visit:
    frame
    mov rbx,rdi
    mov r12,rsi
    mov r13,[r12+X_PROP]
.Lsvg_attr:
    test r13,r13
    jz .Lsvg_children
    mov rdi,[r13+X_NAME]
    lea rsi,[rip+.Lhref]
    call g_ascii_strcasecmp@PLT
    test eax,eax
    jz .Lsvg_link
    mov rdi,[r13+X_NAME]
    lea rsi,[rip+.Lxhref]
    call g_ascii_strcasecmp@PLT
    test eax,eax
    jnz .Lsvg_next_attr
    /* A literal qualified name means the publisher omitted xmlns:xlink;
     * properly bound attributes arrive with local name "href". */
    or dword ptr [rbx+SV_CHANGE],2
.Lsvg_link:
    /* For a single text child xmlNodeGetContent returns a copy of this
     * exact string. A leading data:image/ or # is invariant to chomp;
     * no need to materialize a second, possibly multi-MiB string just
     * to decide to leave the original attribute intact. Other references
     * keep the original normalization and removal/localization logic. */
    mov rax,[r13+X_CHILD]
    test rax,rax
    jz .Lsvg_copy
    cmp qword ptr [rax+X_NEXT],0
    jne .Lsvg_copy
    cmp dword ptr [rax+X_TYPE],3
    jne .Lsvg_copy
    mov rdi,[rax+80]                /* xmlNode.content */
    test rdi,rdi
    jz .Lsvg_copy
    cmp byte ptr [rdi],'#'
    je .Lsvg_next_attr
    lea rsi,[rip+.Ldata]
    mov edx,11
    call g_ascii_strncasecmp@PLT
    test eax,eax
    jz .Lsvg_next_attr
.Lsvg_copy:
    mov rdi,r13
    call xmlNodeGetContent@PLT
    test rax,rax
    jz .Lsvg_next_attr
    mov r14,rax
    mov rdi,rax
    call g_strchug@PLT
    mov rdi,rax
    call g_strchomp@PLT
    cmp byte ptr [r14],'#'
    je .Lsvg_attr_free
    mov rdi,r14
    lea rsi,[rip+.Ldata]
    mov edx,11
    call g_ascii_strncasecmp@PLT
    test eax,eax
    jz .Lsvg_attr_free
    xor r15d,r15d
    mov rdi,[r12+X_NAME]
    lea rsi,[rip+.Limage]
    call g_ascii_strcasecmp@PLT
    test eax,eax
    jz .Lsvg_raster
    mov rdi,[r12+X_NAME]
    lea rsi,[rip+.Lfeimage]
    call g_ascii_strcasecmp@PLT
    test eax,eax
    jnz .Lsvg_replace
.Lsvg_raster:
    mov rdi,rbx
    mov rsi,r14
    call .Lraster
    mov r15,rax
.Lsvg_replace:
    or dword ptr [rbx+SV_CHANGE],1
    mov rdi,r13
    mov rsi,r15
    test rsi,rsi
    jz .Lsvg_remove
    call xmlNodeSetContent@PLT
    mov rdi,r15
    call g_free@PLT
.Lsvg_attr_free:
    xml_drop r14
.Lsvg_next_attr:
    mov r13,[r13+X_NEXT]
    jmp .Lsvg_attr
.Lsvg_remove:
    mov r13,[r13+X_NEXT]
    call xmlRemoveProp@PLT
    xml_drop r14
    jmp .Lsvg_attr
.Lsvg_children:
    mov r13,[r12+X_CHILD]
.Lsvg_child:
    test r13,r13
    jz .Lsvg_visited
    cmp dword ptr [r13+X_TYPE],1
    jne .Lsvg_sibling
    mov rdi,rbx
    mov rsi,r13
    call .Lsvg_visit
.Lsvg_sibling:
    mov r13,[r13+X_NEXT]
    jmp .Lsvg_child
.Lsvg_visited:
    done

/* Isolate a subtree using libxml's XML serializer, not an HTML string
 * scanner. An inline SVG can inherit its namespace(s) from the XHTML root. */
.Lserialize:
    frame
    mov rbx,rdi
    xor r15d,r15d
    call xmlBufferCreate@PLT
    mov r12,rax
    test rax,rax
    jz .Lserialize_done
    mov rdi,r12
    xor esi,esi
    mov rdx,rbx
    xor ecx,ecx
    xor r8d,r8d
    call xmlNodeDump@PLT
    test eax,eax
    js .Lserialize_free
    mov rdi,r12
    call xmlBufferLength@PLT
    mov r13d,eax
    test r13d,r13d
    jz .Lserialize_free
    cmp r13d,IMG_LIMIT
    ja .Lserialize_free
    mov rdi,r12
    call xmlBufferContent@PLT
    mov rdi,rax
    mov rsi,r13
    call g_bytes_new@PLT
    mov r15,rax
.Lserialize_free:
    mov rdi,r12
    call xmlBufferFree@PLT
.Lserialize_done:
    mov rax,r15
    done

.globl svg_localize
.type svg_localize,@function
svg_localize:
    xor ecx,ecx
.Llocalize:
    xor r8d,r8d
    jmp .Llocal_common

/* (book, member, bytes, owned_doc). Same quota-free path as svg_localize;
 * the package reader has already parsed the document with markup_document. */
.globl fast_localize_owned
.hidden fast_localize_owned
.type fast_localize_owned,@function
fast_localize_owned:
    mov r8,rcx
    xor ecx,ecx
.Llocal_common:
    frame SV_SIZE
    mov [rsp+SV_QUOTA],rcx
    mov [rsp+SV_BOOK],rdi
    mov [rsp+SV_BASE],rsi
    mov qword ptr [rsp+SV_READS],0
    mov qword ptr [rsp+SV_LEFT],IMG_LIMIT
    mov rbx,rdx
    xor r15d,r15d
    mov r12,r8
    test r8,r8
    jnz .Llocal_dom
    mov rdi,rbx
    xor esi,esi
    call markup_document
    mov r12,rax
    test rax,rax
    jz .Llocal_done
.Llocal_dom:
    mov rdi,r12
    call xmlDocGetRootElement@PLT
    mov r13,rax
    test rax,rax
    jz .Llocal_free
    mov rdi,[r13+X_NAME]
    lea rsi,[rip+.Lsvg]
    call g_ascii_strcasecmp@PLT
    test eax,eax
    jnz .Llocal_free
    mov rdi,rsp
    mov rsi,r13
    call .Lsvg_visit
    test dword ptr [rsp+SV_CHANGE],2
    jnz .Llocal_namespace
    cmp dword ptr [rsp+SV_CHANGE],0
    jne .Llocal_changed
    /* A standard SVG 1.1 doctype is harmless here but the art loader
     * rejects DTDs. Pass just the root, without any external subset. */
    mov rdi,r12
    call xmlGetIntSubset@PLT
    test rax,rax
    jnz .Llocal_changed
    mov rdi,rbx
    call g_bytes_ref@PLT
    jmp .Llocal_keep
.Llocal_namespace:
    mov rdi,r13
    lea rsi,[rip+.LlinkNS]
    lea rdx,[rip+.Lxlink]
    call xmlNewNs@PLT
.Llocal_changed:
    mov rdi,r13
    call .Lserialize
.Llocal_keep:
    mov r15,rax
.Llocal_free:
    mov rdi,r12
    call xmlFreeDoc@PLT
.Llocal_done:
    mov rax,r15
    done SV_SIZE
.size svg_localize,.-svg_localize

/* Return the only <image> in an otherwise empty viewport. Grouped artwork,
 * any overlay and multiple images all require preserving the complete SVG. */
.Lsimple_image:
    frame
    mov rbx,[rdi+X_CHILD]
    xor r12d,r12d
.Lsimple_loop:
    test rbx,rbx
    jz .Lsimple_end
    cmp dword ptr [rbx+X_TYPE],1
    jne .Lsimple_next
    mov rdi,[rbx+X_NAME]
    lea rsi,[rip+.Ltitle]
    call g_ascii_strcasecmp@PLT
    test eax,eax
    jz .Lsimple_next
    mov rdi,[rbx+X_NAME]
    lea rsi,[rip+.Ldesc]
    call g_ascii_strcasecmp@PLT
    test eax,eax
    jz .Lsimple_next
    test r12,r12
    jnz .Lcomplex
    mov rdi,[rbx+X_NAME]
    lea rsi,[rip+.Limage]
    call g_ascii_strcasecmp@PLT
    test eax,eax
    jnz .Lcomplex
    mov r12,rbx
.Lsimple_next:
    mov rbx,[rbx+X_NEXT]
    jmp .Lsimple_loop
.Lcomplex:
    xor r12d,r12d
.Lsimple_end:
    mov rax,r12
    done

.Limage_href:
    push rbx
    mov rbx,rdi
    lea rsi,[rip+.Lhref]
    call xmlGetProp@PLT
    test rax,rax
    jnz .Lhref_done
    mov rdi,rbx
    lea rsi,[rip+.Lxhref]
    call xmlGetProp@PLT
.Lhref_done:
    pop rbx
    ret

/* markup_node_image(book, member, node, kind, media_quota*)
 * kind: 0 img, 1 image, 2 object, 3 svg. A non-NULL result owns exactly
 * one of F_PATH, F_BYTES; caller records its paragraph and takes ownership. */
.globl markup_node_image
.hidden markup_node_image
.type markup_node_image,@function
markup_node_image:
    frame SV_SIZE
    mov [rsp+SV_QUOTA],r8
    mov [rsp+SV_BOOK],rdi
    mov [rsp+SV_BASE],rsi
    mov qword ptr [rsp+SV_READS],0
    mov qword ptr [rsp+SV_LEFT],IMG_LIMIT
    mov rbx,rdx
    mov r12d,ecx
    mov r13,r8
    mov rdi,rbx
    cmp ecx,3
    je .Linline
    cmp ecx,1
    je .Lhref_fetch
    lea rsi,[rip+.Lsrc]
    test ecx,ecx
    jz .Lget_source
    lea rsi,[rip+.Lpayload]
.Lget_source:
    call xmlGetProp@PLT
    jmp .Lsource
.Linline:
    call .Lsimple_image
    test rax,rax
    jz .Lfragment
    mov rdi,rax
.Lhref_fetch:
    call .Limage_href
.Lsource:
    test rax,rax
    jz .Limage_none
    mov r14,rax
    mov rdi,rax
    call g_strchug@PLT
    mov rdi,rax
    call g_strchomp@PLT
    cmp byte ptr [r14],0
    je .Lsource_drop
    mov rdi,r14
    lea rsi,[rip+.Ldata]
    mov edx,11
    call g_ascii_strncasecmp@PLT
    test eax,eax
    jz .Lembedded
    mov rdi,[rsp+SV_BASE]
    mov rsi,r14
    call zip_resolve@PLT
    mov r15,rax
    xml_drop r14
    test r15,r15
    jz .Limage_none
    mov rdi,r15
    mov rsi,[rsp+SV_BASE]
    call strcmp@PLT
    test eax,eax
    jz .Lself_link
    mov edi,F_SIZE
    call g_malloc0@PLT
    mov [rax+F_PATH],r15
    jmp .Limage_done
.Lself_link:
    mov rdi,r15
    call g_free@PLT
    jmp .Limage_none
.Lsource_drop:
    xml_drop r14
    jmp .Limage_none
.Lembedded:
    cmp r12d,3
    jne .Luri
    xml_drop r14
    jmp .Lfragment
.Luri:
    mov rdi,r14
    call data_image@PLT
    mov r15,rax
    test rax,rax
    jz .Lsource_drop
    mov rdi,r14
    lea rsi,[rip+.Lsvgdata]
    mov edx,18
    call g_ascii_strncasecmp@PLT
    mov r12d,eax
    xml_drop r14
    test r12d,r12d
    jnz .Limage_bytes
    mov rdi,[rsp+SV_BOOK]
    mov rsi,[rsp+SV_BASE]
    mov rdx,r15
    mov rcx,r13
    call .Llocalize
    mov r14,rax
    mov rdi,r15
    call g_bytes_unref@PLT
    mov r15,r14
    jmp .Limage_bytes
.Lfragment:
    /* In XML, xmlNewNs declines a duplicate declaration on this node.
     * In HTML recovery an xmlns declaration is an ordinary attribute:
     * do not add a second binding when isolating a stand-alone fragment. */
    mov rdi,rbx
    lea rsi,[rip+.Lxmlns]
    call xmlHasProp@PLT
    test rax,rax
    jnz .Lfragment_link
    mov rdi,rbx
    lea rsi,[rip+.LsvgNS]
    xor edx,edx
    call xmlNewNs@PLT
.Lfragment_link:
    mov rdi,rbx
    lea rsi,[rip+.LxmlnsX]
    call xmlHasProp@PLT
    test rax,rax
    jnz .Lfragment_clone
    mov rdi,rbx
    lea rsi,[rip+.LlinkNS]
    lea rdx,[rip+.Lxlink]
    call xmlNewNs@PLT
.Lfragment_clone:
    /* An isolated copy folds in *used* inherited namespace bindings, e.g.
     * a publisher's own prefix for xlink, epub:type, or a prefixed <svg>.
     * Do rewrites on this copy so localized rasters do not grow the DOM. */
    mov rdi,rbx
    mov rsi,[rbx+X_DOC]
    mov edx,1
    call xmlDocCopyNode@PLT
    mov rbx,rax
    test rbx,rbx
    jz .Limage_none
    /* HTML recovery lowercases the viewport attribute. SVG geometry and
     * the renderer's dimensions probe both need the XML spelling. */
    mov rax,[rbx+X_DOC]
    cmp dword ptr [rax+X_TYPE],13        /* XML_HTML_DOCUMENT_NODE */
    jne .Lfragment_visit
    mov rdi,rbx
    lea rsi,[rip+.Lhtmlbox]
    call xmlHasProp@PLT
    test rax,rax
    jz .Lfragment_visit
    mov rdi,rax
    lea rsi,[rip+.Lviewbox]
    call xmlNodeSetName@PLT
.Lfragment_visit:
    mov rdi,rsp
    mov rsi,rbx
    call .Lsvg_visit
    mov rdi,rbx
    call .Lserialize
    mov r15,rax
    mov rdi,rbx
    call xmlFreeNode@PLT
.Limage_bytes:
    test r15,r15
    jz .Limage_none
    mov rdi,r15
    call g_bytes_get_size@PLT
    test rax,rax
    jz .Lbytes_drop
    cmp rax,[r13]
    ja .Lbytes_drop
    sub [r13],rax
    mov edi,F_SIZE
    call g_malloc0@PLT
    mov [rax+F_BYTES],r15
    jmp .Limage_done
.Lbytes_drop:
    mov rdi,r15
    call g_bytes_unref@PLT
.Limage_none:
    xor eax,eax
.Limage_done:
    done SV_SIZE
.size markup_node_image,.-markup_node_image
