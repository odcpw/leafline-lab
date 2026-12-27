#include "abi.inc"

/* EPUB package reader. Only the outer filename is ever opened as a file.
 * All other names are relative to members of a read-only libzip archive.
 * Per-open state, including all temporary indexes, belongs to that call. */
.equ ENTRY_LIMIT, 8388608
.equ TEXT_LIMIT, 67108864
.equ ZIP_LIMIT, 134217728
.equ MAX_MEMBER, 2048

.macro frame name, bytes=0
.type \name,@function
\name:
    push rbx
    push r12
    push r13
    push r14
    push r15
.if \bytes
    sub rsp, \bytes
.endif
.endm
.macro done name, bytes=0
.if \bytes
    add rsp, \bytes
.endif
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size \name, .-\name
.endm
.macro release base, field, fn=g_free
    mov rdi, [\base+\field]
    test rdi, rdi
    jz .Lrel\@
    call \fn@PLT
.Lrel\@:
.endm

.section .rodata
.Lempty: .asciz ""
.Ltxt: .asciz ".txt"
.Lepub: .asciz ".epub"
.Lqhash: .asciz "?#"
.Lbad: .asciz ":\\"
.text

frame pkg_dest_free
    mov rbx, rdi
    release rbx, D_TITLE
    mov rdi, rbx
    call g_free@PLT
    done pkg_dest_free

frame pkg_figure_free
    mov rbx, rdi
    release rbx, F_PATH
    release rbx, F_BYTES, g_bytes_unref
    mov rdi, rbx
    call g_free@PLT
    done pkg_figure_free

.globl chapter_free
frame chapter_free
    mov rbx, rdi
    test rbx, rbx
    jz 1f
    release rbx, C_TITLE
    release rbx, C_PATH
    release rbx, C_BLOCKS, g_ptr_array_unref
    release rbx, C_FIGS, g_ptr_array_unref
    release rbx, C_STYLES, g_ptr_array_unref
    release rbx, C_ANCHORS, g_hash_table_unref
    mov rdi, rbx
    call g_free@PLT
1:  done chapter_free

/* rdx and rcx specify the destroy functions for keys and values. */
pkg_strmap:
    mov rdi, [rip+g_str_hash@GOTPCREL]
    mov rsi, [rip+g_str_equal@GOTPCREL]
    jmp g_hash_table_new_full@PLT

.globl chapter_new
frame chapter_new
    mov r12, rdi
    mov edi, C_SIZE
    call g_malloc0@PLT
    mov rbx, rax
    mov rdi, r12
    call g_strdup@PLT
    mov [rbx+C_PATH], rax
    lea rdi, [rip+.Lempty]
    call g_strdup@PLT
    mov [rbx+C_TITLE], rax
    mov rdi, [rip+g_free@GOTPCREL]
    call g_ptr_array_new_with_free_func@PLT
    mov [rbx+C_BLOCKS], rax
    lea rdi, [rip+pkg_figure_free]
    call g_ptr_array_new_with_free_func@PLT
    mov [rbx+C_FIGS], rax
    mov rdi, [rip+g_free@GOTPCREL]
    call g_ptr_array_new_with_free_func@PLT
    mov [rbx+C_STYLES], rax
    mov rdx, [rip+g_free@GOTPCREL]
    mov rcx, rdx
    call pkg_strmap
    mov [rbx+C_ANCHORS], rax
    mov rax, rbx
    done chapter_new

.globl book_free
frame book_free
    mov rbx, rdi
    test rbx, rbx
    jz 1f
    release rbx, B_PATH
    release rbx, B_TITLE
    release rbx, B_AUTHOR
    release rbx, B_DESC
    release rbx, B_CHS, g_ptr_array_unref
    release rbx, B_TOC, g_ptr_array_unref
    release rbx, B_COVER, g_bytes_unref
    release rbx, B_ZIP, zip_discard
    mov rdi, rbx
    call g_free@PLT
1:  done book_free

frame pkg_new
    mov r12, rdi
    mov edi, B_SIZE
    call g_malloc0@PLT
    mov rbx, rax
    mov rdi, r12
    call g_strdup@PLT
    mov [rbx+B_PATH], rax
    lea rdi, [rip+.Lempty]
    call g_strdup@PLT
    mov [rbx+B_TITLE], rax
    lea rdi, [rip+.Lempty]
    call g_strdup@PLT
    mov [rbx+B_AUTHOR], rax
    lea rdi, [rip+.Lempty]
    call g_strdup@PLT
    mov [rbx+B_DESC], rax
    mov rdi, [rip+chapter_free@GOTPCREL]
    call g_ptr_array_new_with_free_func@PLT
    mov [rbx+B_CHS], rax
    lea rdi, [rip+pkg_dest_free]
    call g_ptr_array_new_with_free_func@PLT
    mov [rbx+B_TOC], rax
    mov rax, rbx
    done pkg_new

/* Check the already-open file too. O_NONBLOCK prevents blocking on a FIFO
 * substituted between the initial stat and open. stat.st_mode=24, size=48. */
.globl book_open
.type book_open,@function
book_open:
    xor esi,esi                     /* sequential for scans & shelf search */
    jmp .Lwith_policy
.globl fast_open
.hidden fast_open
.type fast_open,@function
fast_open:
    mov esi,1
.Lwith_policy:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,144
    mov r15d,esi
    test rdi, rdi
    jz .Lopen_bad
    mov rbx, rdi
    mov esi, '.'
    call strrchr@PLT
    test rax, rax
    jz .Lopen_bad
    mov r12, rax
    mov rdi, rax
    lea rsi, [rip+.Ltxt]
    call g_ascii_strcasecmp@PLT
    mov r13d, ENTRY_LIMIT
    test eax, eax
    jz .Lopen_stat
    mov rdi, r12
    lea rsi, [rip+.Lepub]
    call g_ascii_strcasecmp@PLT
    test eax, eax
    jnz .Lopen_bad
    mov r13d, ZIP_LIMIT
.Lopen_stat:
    mov rdi, rbx
    mov rsi, rsp
    call stat@PLT
    test eax, eax
    jnz .Lopen_bad
    mov eax, [rsp+24]
    and eax, 0xf000
    cmp eax, 0x8000
    jne .Lopen_bad
    mov rdi, rbx
    mov esi, 0x80900
    xor eax, eax
    call open@PLT
    test eax, eax
    js .Lopen_bad
    mov r12d, eax
    mov edi, eax
    mov rsi, rsp
    call fstat@PLT
    test eax, eax
    jnz .Lopen_close
    mov eax, [rsp+24]
    and eax, 0xf000
    cmp eax, 0x8000
    jne .Lopen_close
    mov r14, [rsp+48]
    test r14, r14
    jz .Lopen_close
    cmp r14, r13
    ja .Lopen_close
    cmp r13d, ENTRY_LIMIT
    je .Lopen_txt
    mov edi, r12d
    mov esi, 20                     /* ZIP_RDONLY | ZIP_CHECKCONS */
    xor edx, edx
    call zip_fdopen@PLT
    test rax, rax
    jz .Lopen_close
    mov r12, rax                    /* archive now owns the descriptor */
    mov rdi, rbx
    call pkg_new
    mov rbx, rax
    mov [rbx+B_ZIP], r12
    mov rdi, r12
    xor esi, esi
    call zip_get_num_entries@PLT
    cmp rax, 65536
    ja .Lopen_free
    mov rdi, rbx
    mov esi, r15d
    call pkg_epub
    test eax, eax
    jz .Lopen_free
    mov rdi, rbx
    call metadata@PLT
    jmp .Lopen_ok
.Lopen_txt:
    lea rdi, [r14+1]
    call g_malloc@PLT
    mov r13, rax
    xor r15d, r15d
.Ltxt_more:
    mov edi, r12d
    lea rsi, [r13+r15]
    lea rdx, [r14+1]
    sub rdx, r15
    call read@PLT
    test rax, rax
    jns 1f
    call __errno_location@PLT
    cmp dword ptr [rax], 4         /* EINTR */
    je .Ltxt_more
    jmp .Ltxt_bad
1:  test rax, rax
    jz .Ltxt_read
    add r15, rax
    cmp r15, r14
    jbe .Ltxt_more
.Ltxt_bad:
    mov rdi, r13
    call g_free@PLT
.Lopen_close:
    mov edi, r12d
    call close@PLT
    jmp .Lopen_bad
.Ltxt_read:
    cmp r15, r14
    jne .Ltxt_bad
    mov byte ptr [r13+r14], 0
    mov rdi, r13
    mov rsi, r14
    xor edx, edx
    call g_utf8_validate@PLT         /* explicit length rejects embedded NUL */
    test eax, eax
    jz .Ltxt_bad
    mov edi, r12d
    call close@PLT
    mov rdi, rbx
    call pkg_new
    mov rbx, rax
    mov rdi, rax
    mov rsi, r13
    mov rdx, r14
    call txt_parse@PLT
    mov r12d, eax
    mov rdi, r13
    call g_free@PLT
    test r12d, r12d
    jnz .Lopen_ok
.Lopen_free:
    mov rdi, rbx
    call book_free@PLT
.Lopen_bad:
    xor ebx, ebx
.Lopen_ok:
    mov rax, rbx
    done book_open, 144

/* zip_stat_t on AMD64: u64 valid/name/index/size/compressed/mtime, u32 crc,
 * u16 method/encryption, u32 flags. Only EPUB's Store and Deflate are used.
 * Return false for encrypted, oversized or unreadable resources. */
frame pkg_zip_stat
    test rdi, rdi
    jz 2f
    test rsi, rsi
    jz 2f
    cmp byte ptr [rsi], 0
    je 2f
    mov rbx, rdx
    mov rcx, rdx
    xor edx, edx
    call zip_stat@PLT
    test eax, eax
    jnz 2f
    mov eax, [rbx]
    and eax, 0xe6
    cmp eax, 0xe6
    jne 2f
    cmp qword ptr [rbx+24], ENTRY_LIMIT
    ja 2f
    cmp word ptr [rbx+54], 0
    jne 2f
    cmp word ptr [rbx+52], 0
    je 1f
    cmp word ptr [rbx+52], 8
    jne 2f
1:  mov eax, 1
    jmp 3f
2:  xor eax, eax
3:  done pkg_zip_stat

.globl zip_bytes
frame zip_bytes, 64
    mov rbx, rdi
    mov rdx, rsp
    call pkg_zip_stat
    test eax, eax
    jz .Lzip_bad
    mov rdi, rbx
    mov rsi, [rsp+16]
    xor edx, edx
    /* Both backends verify the exact length and CRC before transfer.
     * ASuite reads the same length from its immutable directory. */
    mov rcx,[rsp+24]
    call reader_zip_take
    test rax,rax
    jz .Lzip_bad
    mov rdi,rax
    mov rsi,[rsp+24]
    call g_bytes_new_take@PLT
    jmp .Lzip_done
.Lzip_bad:
    xor eax, eax
.Lzip_done:
    done zip_bytes, 64

/* URI references are decoded exactly once, AFTER splitting off query/hash.
 * Compact the joined name in place. Never interpret a ZIP key on the host. */
.globl zip_resolve
frame zip_resolve
    mov rbx, rdi
    mov r12, rsi
    test rdi, rdi
    jz .Lpath_bad
    test rsi, rsi
    jz .Lpath_bad
    mov esi, MAX_MEMBER+1
    call strnlen@PLT
    cmp rax, MAX_MEMBER
    ja .Lpath_bad
    mov rdi, r12
    mov esi, 4097
    call strnlen@PLT
    dec rax
    cmp rax, 4095
    ja .Lpath_bad
    mov rdi, r12
    lea rsi, [rip+.Lqhash]
    call strcspn@PLT
    test rax, rax
    jz .Lpath_base
    lea rsi, [r12+rax]
    mov rdi, r12
    xor edx, edx
    call g_uri_unescape_segment@PLT
    test rax, rax
    jz .Lpath_bad
    mov r13, rax
    cmp byte ptr [r13], '/'
    je .Lpath_free
    mov rdi, rbx
    mov esi, '/'
    call strrchr@PLT
    test rax, rax
    jz .Lpath_check
    lea rsi, [rax+1]
    sub rsi, rbx
    mov rdi, rbx
    call g_strndup@PLT
    mov r14, rax
    mov rdi, rax
    mov rsi, r13
    xor edx, edx
    xor eax, eax
    call g_strconcat@PLT
    mov r15, rax
    mov rdi, r14
    call g_free@PLT
    mov rdi, r13
    call g_free@PLT
    mov r13, r15
    jmp .Lpath_check
.Lpath_base:
    mov rdi, rbx
    call g_strdup@PLT
    mov r13, rax
.Lpath_check:
    cmp byte ptr [r13], '/'
    je .Lpath_free
    mov rdi, r13
    mov rsi, -1
    xor edx, edx
    call g_utf8_validate@PLT
    test eax, eax
    jz .Lpath_free
    mov rdi, r13
    lea rsi, [rip+.Lbad]
    call strpbrk@PLT
    test rax, rax
    jnz .Lpath_free
    mov rsi, r13
    mov rdi, r13
.Lpath_next:
    cmp byte ptr [rsi], 0
    je .Lpath_end
    cmp byte ptr [rsi], '/'
    jne .Lpath_part
    inc rsi
    jmp .Lpath_next
.Lpath_part:
    cmp byte ptr [rsi], '.'
    jne .Lpath_copy
    mov al, [rsi+1]
    test al, al
    jz .Lpath_end
    cmp al, '/'
    jne .Lpath_parent
    add rsi, 2
    jmp .Lpath_next
.Lpath_parent:
    cmp al, '.'
    jne .Lpath_copy
    mov al, [rsi+2]
    test al, al
    jz .Lpath_pop
    cmp al, '/'
    jne .Lpath_copy
.Lpath_pop:
    add rsi, 2
    cmp rdi, r13
    je .Lpath_free
1:  dec rdi
    cmp rdi, r13
    je .Lpath_next
    cmp byte ptr [rdi], '/'
    jne 1b
    jmp .Lpath_next
.Lpath_copy:
    cmp rdi, r13
    je 1f
    mov byte ptr [rdi], '/'
    inc rdi
1:  mov al, [rsi]
    test al, al
    jz .Lpath_end
    cmp al, '/'
    je .Lpath_next
    cmp al, 32
    jb .Lpath_free
    cmp al, 127
    je .Lpath_free
    mov [rdi], al
    inc rsi
    inc rdi
    jmp 1b
.Lpath_end:
    mov byte ptr [rdi], 0
    sub rdi, r13
    dec rdi
    cmp rdi, MAX_MEMBER-1
    ja .Lpath_free
    mov rax, r13
    jmp .Lpath_ret
.Lpath_free:
    mov rdi, r13
    call g_free@PLT
.Lpath_bad:
    xor eax, eax
.Lpath_ret:
    done zip_resolve

/* libxml2 _xmlNode / _xmlAttr common prefix, then element-specific fields. */
.equ X_KIND,8
.equ X_NAME,16
.equ X_CHILD,24
.equ X_PARENT,40
.equ X_NEXT,48
.equ X_TEXT,80
.equ X_ATTR,88
/* XML: no network, no external entities, ignore encoding declarations, never
 * request DTD loading / validation, entity substitution, XInclude or HUGE. */
.equ XML_FLAGS, (1<<27)|(1<<25)|(1<<23)|(1<<21)|(1<<16)|(1<<11)|96
.equ HTML_FLAGS, (1<<21)|(1<<16)|(1<<11)|100

/* Temporary indexes and counters. The OPF document owns the manifest IDs;
 * item values own the paths. Nav/NCX/cover candidates borrow those paths. */
.equ PKG_BOOK,0
.equ PKG_OPF,8
.equ PKG_DOC,16
.equ PKG_ITEMS,24
.equ PKG_LABELS,32
.equ PKG_SEEN,40
.equ PKG_SPINE,48
.equ PKG_NAV,56
.equ PKG_NCX,64
.equ PKG_COVER,72
.equ PKG_GCOVER,80
.equ PKG_FALLBACK,88
.equ PKG_COVER_ID,96
.equ PKG_GUIDE,104                 /* owned pair: member and fragment */
.equ PKG_LAND,120                  /* owned pair: member and fragment */
.equ PKG_JACKET,136                /* owned; resolves wrapper to image */
.equ PKG_TEXT,144
.equ PKG_COUNT,148
.equ PKG_RANK,152
.equ PKG_BLOCKS,156
.equ PKG_FIGS,160
.equ PKG_STYLES,164
.equ PKG_ANCHORS,168
.equ PKG_EMBEDDED,172
.equ PKG_PARALLEL,176
.equ PKG_CACHED,180
.equ PKG_CACHE,192
.equ PKG_SIZE,PKG_CACHE+32*32

.equ I_PATH,0
.equ I_KIND,8                    /* 0 unsupported, 1 text, 2 image */
.equ I_SIZE,16
.equ N_TITLE,0
.equ N_FRAG,8
.equ N_SIZE,16

.section .rodata
.Lutf8: .asciz "UTF-8"
.Lentity: .asciz "<!ENTITY"
.Lattlist: .asciz "<!ATTLIST"
.Lcontainer: .asciz "META-INF/container.xml"
.Lrootfile: .asciz "rootfile"
.Lfullpath: .asciz "full-path"
.Lpackage: .asciz "package"
.Lmetadata: .asciz "metadata"
.Ltitle: .asciz "title"
.Lcreator: .asciz "creator"
.Ldesc: .asciz "description"
.Lcomma: .asciz ", "
.Lmeta: .asciz "meta"
.Lname: .asciz "name"
.Lcontent: .asciz "content"
.Litem: .asciz "item"
.Lid: .asciz "id"
.Lhref: .asciz "href"
.Lmedia: .asciz "media-type"
.Lprops: .asciz "properties"
.Lnav: .asciz "nav"
.Lncx_mime: .asciz "application/x-dtbncx+xml"
.Lhtml_mimes: .asciz "application/xhtml+xml\0text/html\0application/xml\0"
.Lhtml_ext: .asciz ".xhtml\0.html\0.htm\0.xht\0.xml\0"
.Limage_ext: .asciz ".jpg\0.jpeg\0.jpe\0.gif\0.png\0.webp\0.svg\0.bmp\0.avif\0"
.Limage_mime: .asciz "image/"
.Lcoverprop: .asciz "cover-image"
.Lcover: .asciz "cover"
.Lcoverdot: .asciz "cover."
.Lspine: .asciz "spine"
.Ltoc: .asciz "toc"
.Litemref: .asciz "itemref"
.Lidref: .asciz "idref"
.Llinear: .asciz "linear"
.Lno: .asciz "no"
.Lreference: .asciz "reference"
.Ltext: .asciz "text"
.Ltype: .asciz "type"
.Llandmarks: .asciz "landmarks"
.Lbody: .asciz "bodymatter"
.La: .asciz "a"
.Lpoint: .asciz "navPoint"
.Llabel: .asciz "navLabel"
.Lsrc: .asciz "src"
.Lill: .asciz "[Illustration]"
.Lsection: .asciz "Section %u"
.text

.macro attr node, key
    mov rdi, \node
    lea rsi, [rip+\key]
    call pkg_attr
.endm
.macro named node, tag, target
    mov rdi, [\node+X_NAME]
    lea rsi, [rip+\tag]
    call pkg_name_cmp
    test eax, eax
    jz \target
.endm
.macro has reg, key, target
    mov rdi, \reg
    lea rsi, [rip+\key]
    call pkg_has
    test eax, eax
    jnz \target
.endm

/* Libxml usually gives us local names. A publisher's undeclared prefix
 * (or HTML fallback) can leave a qualified name in the tree instead. */
pkg_name_cmp:
    mov rax, rdi
1:  mov dl, [rax]
    inc rax
    cmp dl, ':'
    cmove rdi, rax
    test dl, dl
    jnz 1b
    jmp g_ascii_strcasecmp@PLT

/* Borrow attribute text, or the empty string. */
frame pkg_attr
    mov rbx, [rdi+X_ATTR]
    mov r12, rsi
1:  test rbx, rbx
    jz 4f
    mov rdi, [rbx+X_NAME]
    mov rsi, r12
    call pkg_name_cmp
    test eax, eax
    jz 3f
    mov rbx, [rbx+X_NEXT]
    jmp 1b
3:  mov rax, [rbx+X_CHILD]
    test rax, rax
    jz 4f
    cmp dword ptr [rax+X_KIND], 3
    jne 4f
    mov rax, [rax+X_TEXT]
    test rax, rax
    jnz 5f
4:  lea rax, [rip+.Lempty]
5:  done pkg_attr

/* Preorder successor in the subtree bounded by rsi. Descent only through
 * elements: entity references, declarations and DTDs are never followed. */
pkg_next:
    cmp dword ptr [rdi+X_KIND], 1
    jne pkg_after
    mov rax, [rdi+X_CHILD]
    test rax, rax
    jnz 2f
pkg_after:
    xor eax, eax
1:  cmp rdi, rsi
    je 2f
    mov rax, [rdi+X_NEXT]
    test rax, rax
    jnz 2f
    mov rdi, [rdi+X_PARENT]
    test rdi, rdi
    jnz 1b
2:  ret

/* First matching element within subtree; edx nonzero for direct child. */
frame pkg_find
    mov rbx, rdi
    mov r12, rsi
    mov r13d, edx
    mov r14, rdi
    test edx, edx
    jz 1f
    mov r14, [rbx+X_CHILD]
1:  test r14, r14
    jz 4f
    cmp dword ptr [r14+X_KIND], 1
    jne 2f
    mov rdi, [r14+X_NAME]
    mov rsi, r12
    call pkg_name_cmp
    test eax, eax
    jz 4f
2:  test r13d, r13d
    jz 3f
    mov r14, [r14+X_NEXT]
    jmp 1b
3:  mov rdi, r14
    mov rsi, rbx
    call pkg_next
    mov r14, rax
    jmp 1b
4:  mov rax, r14
    done pkg_find

/* Attribute token, separated by XML whitespace, not a substring. */
pkg_has:
1:  mov al, [rdi]
    test al, al
    jz 5f
    cmp al, 32
    ja 2f
    inc rdi
    jmp 1b
2:  xor edx, edx
3:  mov al, [rdi+rdx]
    cmp al, 32
    jbe 6f
    cmp al, [rsi+rdx]
    jne 4f
    inc rdx
    jmp 3b
4:  cmp byte ptr [rdi], 32
    jbe 1b
    inc rdi
    jmp 4b
5:  xor eax, eax
    ret
6:  cmp byte ptr [rsi+rdx], 0
    jne 4b
    mov eax, 1
    ret

/* Match a double-NUL-terminated list, case insensitive. */
frame pkg_in
    mov rbx, rdi
    mov r12, rsi
1:  mov rdi, rbx
    mov rsi, r12
    call g_ascii_strcasecmp@PLT
    test eax, eax
    jz 2f
    mov rdi, r12
    call strlen@PLT
    lea r12, [r12+rax+1]
    cmp byte ptr [r12], 0
    jne 1b
    xor eax, eax
    jmp 3f
2:  mov eax, 1
3:  done pkg_in

/* Reject invalid UTF-8, NUL, entity declarations and pathological markup
 * density before building trees. Never read outside the GBytes length. */
frame pkg_valid, 16
    mov rsi, rsp
    call g_bytes_get_data@PLT
    mov rbx, rax
    mov rsi, [rsp]
    test rsi, rsi
    jz 3f
    mov rdi, rax
    xor edx, edx
    call g_utf8_validate@PLT
    test eax, eax
    jz 3f
    /* Count markup and inspect both declaration prefixes in one pass.
     * No overread at the end of the bounded span. Return the count in ecx. */
    mov rdx,[rsp]
    add rdx,rbx
    mov r9,[rip+.Lentity]
    mov r10,[rip+.Lattlist]
    xor ecx,ecx
    mov eax,0x3c3c3c3c
    movd xmm1,eax
    pshufd xmm1,xmm1,0
.Ldensity:
    lea r8,[rbx+16]
    cmp r8,rdx
    ja .Ldensity_tail
    movdqu xmm0,[rbx]
    pcmpeqb xmm0,xmm1
    pmovmskb eax,xmm0
    test eax,eax
    jnz .Ldensity_mask
.Ldensity_next:
    mov rbx,r8
    jmp .Ldensity
.Ldensity_mask:
    bsf edi,eax
    add rdi,rbx
    lea esi,[rax-1]
    and eax,esi
.Ldensity_check:
    inc ecx
    cmp ecx,250000
    ja 3f
    lea rsi,[rdi+8]
    cmp rsi,rdx
    ja .Ldensity_continue
    cmp [rdi],r9
    je 3f
    cmp [rdi],r10
    jne .Ldensity_continue
    cmp rsi,rdx
    je .Ldensity_continue
    cmp byte ptr [rsi],'T'
    je 3f
.Ldensity_continue:
    test eax,eax
    jnz .Ldensity_mask
    jmp .Ldensity_next
.Ldensity_tail:
    cmp rbx,rdx
    jae 2f
    lea r8,[rbx+1]
    cmp byte ptr [rbx],'<'
    jne .Ldensity_next
    xor eax,eax
    mov rdi,rbx
    jmp .Ldensity_check
3:  xor eax, eax
    jmp 4f
2:  mov eax, 1
4:  done pkg_valid, 16

/* (context, member) -> owned validated UTF-8 bytes, debited once. */
frame pkg_text
    mov rbx, rdi
    mov ecx,[rbx+PKG_CACHED]
    test ecx,ecx
    jz .Ltext_miss
    lea rdx,[rbx+PKG_CACHE]
.Ltext_check:
    cmp rsi,[rdx]
    je .Ltext_hit
    add rdx,32
    dec ecx
    jnz .Ltext_check
.Ltext_miss:
    mov rdi, [rdi+PKG_BOOK]
    mov rdi, [rdi+B_ZIP]
    call zip_bytes@PLT
    mov r12, rax
    test rax, rax
    jz 2f
    mov rdi, rax
    call g_bytes_get_size@PLT
    add [rbx+PKG_TEXT], eax
    cmp dword ptr [rbx+PKG_TEXT], TEXT_LIMIT
    ja 1f
    mov rdi, r12
    call pkg_valid
    test eax, eax
    jnz 2f
    jmp 1f
.Ltext_hit:
    mov r13,rdx
    mov r12,[rdx+8]
    mov qword ptr [rdx],0
    mov qword ptr [rdx+8],0
    mov rdi,r12
    call g_bytes_get_size@PLT
    add [rbx+PKG_TEXT],eax
    cmp dword ptr [rbx+PKG_TEXT],TEXT_LIMIT
    ja 1f
    /* Also return any prepared Chapter in rdx, transferring it exactly
     * once and only after charging the same number of source bytes. */
    mov rdx,[r13+24]
    mov qword ptr [r13+24],0
    jmp .Ltext_return
1:  mov rdi, r12
    call g_bytes_unref@PLT
    xor r12d, r12d
2:  xor edx,edx
.Ltext_return:
    mov rax, r12
    done pkg_text

/* (bytes, allow_html) -> document. Some publishers use legacy HTML or
 * multiple top-level nav elements, but the container and OPF must be XML. */
frame pkg_parse, 16
    mov r12d, esi
    mov rsi, rsp
    call g_bytes_get_data@PLT
    mov rbx, rax
    mov rdi, rax
    mov esi, [rsp]
    xor edx, edx
    lea rcx, [rip+.Lutf8]
    mov r8d, XML_FLAGS
    call xmlReadMemory@PLT
    test r12d, r12d
    jz 1f
    test rax, rax
    jz .Lparse_html
    /* Some libxml versions return only the first root when the epub
     * prefix is undeclared on sibling <nav> fragments. Read all siblings. */
    mov r13, rax
    mov rdi, rax
    call xmlDocGetRootElement@PLT
    test rax, rax
    jz .Lparse_keep
    named rax, .Lnav, .Lparse_fragment
.Lparse_keep:
    mov rax, r13
    jmp 1f
.Lparse_fragment:
    mov rdi, r13
    call xmlFreeDoc@PLT
.Lparse_html:
    mov rdi, rbx
    mov esi, [rsp]
    xor edx, edx
    lea rcx, [rip+.Lutf8]
    mov r8d, HTML_FLAGS
    call htmlReadMemory@PLT
1:  done pkg_parse, 16

frame pkg_document
    mov r12d, edx
    call pkg_text
    test rax, rax
    jz 1f
    mov rbx, rax
    mov rdi, rax
    mov esi, r12d
    call pkg_parse
    mov r12, rax
    mov rdi, rbx
    call g_bytes_unref@PLT
    mov rax, r12
1:  done pkg_document

/* Collapse Unicode whitespace and strip terminal controls in place. Limit
 * is in Unicode scalars, never bytes, so a truncation cannot split UTF-8. */
frame pkg_clean, 16
    mov rbx, rdi
    mov r12, rdi
    mov r13, rdi
    mov r14d, esi
    xor r15d, r15d
.Lclean_loop:
    test r14d, r14d
    jz .Lclean_end
    cmp byte ptr [r12], 0
    je .Lclean_end
    mov rdi, r12
    call g_utf8_get_char@PLT
    mov [rsp], eax
    mov edi, eax
    call g_unichar_isspace@PLT
    test eax, eax
    jnz .Lclean_space
    mov eax, [rsp]
    cmp eax, 32
    jb .Lclean_skip
    cmp eax, 0x85
    je .Lclean_space
    cmp eax, 0xad
    je .Lclean_skip
    cmp eax, 0x200b
    je .Lclean_skip
    cmp eax, 0x2060
    je .Lclean_skip
    lea ecx, [rax-127]
    cmp ecx, 32
    jbe .Lclean_skip
    cmp eax, 0xfeff
    je .Lclean_skip
    sub eax, 0x202a
    cmp eax, 4
    jbe .Lclean_skip
    test r15d, r15d
    jz 1f
    cmp r14d, 1
    je .Lclean_end
    mov byte ptr [r13], ' '
    inc r13
    dec r14d
    xor r15d, r15d
1:  dec r14d
2:  mov al, [r12]
    mov [r13], al
    inc r12
    inc r13
    mov al, [r12]
    and al, 0xc0
    cmp al, 0x80
    je 2b
    jmp .Lclean_loop
.Lclean_space:
    cmp rbx, r13
    setne r15b
.Lclean_skip:
    inc r12
    mov al, [r12]
    and al, 0xc0
    cmp al, 0x80
    je .Lclean_skip
    jmp .Lclean_loop
.Lclean_end:
    mov byte ptr [r13], 0
    mov rax, rbx
    done pkg_clean, 16

frame pkg_plain
    call xmlNodeGetContent@PLT
    mov rbx, rax
    lea rdi, [rip+.Lempty]
    test rax, rax
    cmovnz rdi, rax
    call g_strdup@PLT
    mov r12, rax
    test rbx, rbx
    jz 1f
    mov rdi, rbx
    mov rax, [rip+xmlFree@GOTPCREL]
    call [rax]
1:  mov rdi, r12
    mov esi, 512
    call pkg_clean
    done pkg_plain

/* dc:description contains escaped HTML. Leafline joins the text nodes with
 * one space even before punctuation, then cleans and caps at 3000 chars. */
frame pkg_description
    call xmlNodeGetContent@PLT
    mov rbx, rax
    test rax, rax
    jz .Ldesc_empty
    mov rdi, rax
    mov esi, 65536
    call pkg_clean
    mov rdi, rbx
    call strlen@PLT
    mov esi, eax
    mov rdi, rbx
    xor edx, edx
    lea rcx, [rip+.Lutf8]
    mov r8d, HTML_FLAGS
    call htmlReadMemory@PLT
    mov r12, rax
    mov rdi, rbx
    mov rax, [rip+xmlFree@GOTPCREL]
    call [rax]
    test r12, r12
    jz .Ldesc_empty
    xor edi, edi
    call g_string_new@PLT
    mov r13, rax
    mov rdi, r12
    call xmlDocGetRootElement@PLT
    mov r14, rax
    mov r15, rax
.Ldesc_loop:
    test r15, r15
    jz .Ldesc_end
    mov eax, [r15+X_KIND]
    sub eax, 3
    cmp eax, 1
    ja .Ldesc_next
    cmp qword ptr [r15+X_TEXT], 0
    je .Ldesc_next
    mov rdi, r13
    mov esi, ' '
    call g_string_append_c@PLT
    mov rdi, r13
    mov rsi, [r15+X_TEXT]
    call g_string_append@PLT
.Ldesc_next:
    mov rdi, r15
    mov rsi, r14
    call pkg_next
    mov r15, rax
    jmp .Ldesc_loop
.Ldesc_end:
    mov rdi, r12
    call xmlFreeDoc@PLT
    mov rdi, r13
    xor esi, esi
    call g_string_free@PLT
    mov rdi, rax
    mov esi, 3000
    call pkg_clean
    jmp 1f
.Ldesc_empty:
    lea rdi, [rip+.Lempty]
    call g_strdup@PLT
1:  done pkg_description

/* Fragment is deliberately independent of the key: %23 can name a file. */
frame pkg_fragment
    mov esi, '#'
    call strchr@PLT
    test rax, rax
    jz 1f
    lea rdi, [rax+1]
    xor esi, esi
    call g_uri_unescape_string@PLT
    test rax, rax
    jz 1f
    mov rbx, rax
    mov rdi, rax
    mov rsi, -1
    xor edx, edx
    call g_utf8_validate@PLT
    test eax, eax
    mov rax, rbx
    jnz 1f
    mov rdi, rbx
    call g_free@PLT
    xor eax, eax
1:  done pkg_fragment

frame pkg_target
    mov rbx, rdi
    mov r12, rdx
    mov rdi, rsi
    mov rsi, rdx
    call zip_resolve@PLT
    test rax, rax
    jz 1f
    mov r13, rax
    release rbx, 0
    release rbx, 8
    mov [rbx], r13
    mov rdi, r12
    call pkg_fragment
    mov [rbx+8], rax
1:  done pkg_target

/* Metadata text belongs to the book, not the package tree. */
frame pkg_fields
    mov rbx, rdi
    mov r12, [rbx+PKG_BOOK]
    mov r13, [rsi+X_CHILD]
.Lfield:
    test r13, r13
    jz .Lfield_end
    cmp dword ptr [r13+X_KIND], 1
    jne .Lfield_next
    named r13, .Ltitle, .Lfield_title
    named r13, .Lcreator, .Lfield_author
    named r13, .Ldesc, .Lfield_desc
    named r13, .Lmeta, .Lfield_meta
    jmp .Lfield_next
.Lfield_title:
    mov rax, [r12+B_TITLE]
    cmp byte ptr [rax], 0
    jne .Lfield_next
    mov rdi, r13
    call pkg_plain
    mov r14, rax
    mov rdi, rax
    call weak_title@PLT
    test eax, eax
    jnz .Lfield_free
    release r12, B_TITLE
    mov [r12+B_TITLE], r14
    jmp .Lfield_next
.Lfield_author:
    mov rdi, [r12+B_AUTHOR]
    call strlen@PLT
    cmp rax, 512
    jae .Lfield_next
    mov rdi, r13
    call pkg_plain
    mov r14, rax
    mov rdi, rax
    call weak_author@PLT
    test eax, eax
    jnz .Lfield_free
    mov rdi, [r12+B_AUTHOR]
    cmp byte ptr [rdi], 0
    je 1f
    lea rsi, [rip+.Lcomma]
    mov rdx, r14
    xor ecx, ecx
    xor eax, eax
    call g_strconcat@PLT
    mov r15, rax
    mov rdi, r14
    call g_free@PLT
    mov r14, r15
1:  release r12, B_AUTHOR
    mov [r12+B_AUTHOR], r14
    jmp .Lfield_next
.Lfield_desc:
    mov rax, [r12+B_DESC]
    cmp byte ptr [rax], 0
    jne .Lfield_next
    mov rdi, r13
    call pkg_description
    mov r14, rax
    release r12, B_DESC
    mov [r12+B_DESC], r14
    jmp .Lfield_next
.Lfield_meta:
    attr r13, .Lname
    has rax, .Lcover, 1f
    jmp .Lfield_next
1:  attr r13, .Lcontent
    mov [rbx+PKG_COVER_ID], rax
    jmp .Lfield_next
.Lfield_free:
    mov rdi, r14
    call g_free@PLT
.Lfield_next:
    mov r13, [r13+X_NEXT]
    jmp .Lfield
.Lfield_end:
    done pkg_fields

frame pkg_item_free
    mov rbx, rdi
    release rbx, I_PATH
    mov rdi, rbx
    call g_free@PLT
    done pkg_item_free

/* Determine the spine treatment from MIME, falling back to the extension
 * for incomplete manifests. Never render arbitrary binary data as text. */
frame pkg_kind
    mov rbx, rdi
    mov r12, rsi
    mov rdi, rsi
    lea rsi, [rip+.Limage_mime]
    call g_str_has_prefix@PLT
    test eax, eax
    jnz 2f
    mov rdi, r12
    lea rsi, [rip+.Lhtml_mimes]
    call pkg_in
    test eax, eax
    jnz 1f
    mov rdi, rbx
    mov esi, '.'
    call strrchr@PLT
    test rax, rax
    jz 3f
    mov rbx, rax
    mov rdi, rax
    lea rsi, [rip+.Lhtml_ext]
    call pkg_in
    test eax, eax
    jnz 1f
    mov rdi, rbx
    lea rsi, [rip+.Limage_ext]
    call pkg_in
    test eax, eax
    jz 3f
2:  mov eax, 2
    jmp 3f
1:  mov eax, 1
3:  done pkg_kind

frame pkg_item, 16
    mov rbx, rdi
    mov r12, rsi
    attr r12, .Lid
    cmp byte ptr [rax], 0
    je .Litem_end
    mov r13, rax
    mov rdi, [rbx+PKG_ITEMS]
    mov rsi, rax
    call g_hash_table_contains@PLT
    test eax, eax
    jnz .Litem_end
    attr r12, .Lhref
    mov rdi, [rbx+PKG_OPF]
    mov rsi, rax
    call zip_resolve@PLT
    test rax, rax
    jz .Litem_end
    mov r14, rax
    mov edi, I_SIZE
    call g_malloc0@PLT
    mov r15, rax
    mov [r15+I_PATH], r14
    attr r12, .Lmedia
    mov [rsp], rax
    mov rdi, r14
    mov rsi, rax
    call pkg_kind
    mov [r15+I_KIND], eax
    mov rdi, [rbx+PKG_ITEMS]
    mov rsi, r13
    mov rdx, r15
    call g_hash_table_insert@PLT
    mov rdi, [rsp]
    lea rsi, [rip+.Lncx_mime]
    call g_ascii_strcasecmp@PLT
    test eax, eax
    jnz 1f
    mov [rbx+PKG_NCX], r14
1:  attr r12, .Lprops
    mov r12, rax
    has r12, .Lnav, 2f
    jmp 3f
2:  mov [rbx+PKG_NAV], r14
3:  has r12, .Lcoverprop, .Litem_cover
    cmp dword ptr [r15+I_KIND], 2
    jne .Litem_end
    mov rdi, r13
    lea rsi, [rip+.Lcover]
    call g_ascii_strcasecmp@PLT
    test eax, eax
    jz .Litem_fallback
    mov rdi, r14
    lea rsi, [rip+.Lcoverdot]
    call strcasestr@PLT
    test rax, rax
    jz .Litem_end
.Litem_fallback:
    mov [rbx+PKG_FALLBACK], r14
    jmp .Litem_end
.Litem_cover:
    mov [rbx+PKG_COVER], r14
.Litem_end:
    done pkg_item, 16

frame pkg_reference
    mov rbx, rdi
    mov r12, rsi
    attr r12, .Lhref
    mov r13, rax
    attr r12, .Ltype
    mov r12, rax
    has r12, .Ltext, 1f
    has r12, .Lcover, 2f
    jmp 3f
1:  lea rdi, [rbx+PKG_GUIDE]
    mov rsi, [rbx+PKG_OPF]
    mov rdx, r13
    call pkg_target
    jmp 3f
2:  cmp qword ptr [rbx+PKG_GCOVER], 0
    jne 3f
    mov rdi, [rbx+PKG_OPF]
    mov rsi, r13
    call zip_resolve@PLT
    mov [rbx+PKG_GCOVER], rax
3:  done pkg_reference

frame pkg_opf
    mov rbx, rdi
    lea rsi, [rip+.Lcontainer]
    xor edx, edx
    call pkg_document
    test rax, rax
    jz .Lopf_bad
    mov r12, rax
    mov rdi, rax
    call xmlDocGetRootElement@PLT
    test rax, rax
    jz .Lopf_release
    mov rdi, rax
    lea rsi, [rip+.Lrootfile]
    xor edx, edx
    call pkg_find
    test rax, rax
    jz .Lopf_release
    attr rax, .Lfullpath
    lea rdi, [rip+.Lempty]
    mov rsi, rax
    call zip_resolve@PLT
    mov [rbx+PKG_OPF], rax
.Lopf_release:
    mov rdi, r12
    call xmlFreeDoc@PLT
    mov rsi, [rbx+PKG_OPF]
    test rsi, rsi
    jz .Lopf_bad
    mov rdi, rbx
    xor edx, edx
    call pkg_document
    mov [rbx+PKG_DOC], rax
    test rax, rax
    jz .Lopf_bad
    mov rdi, rax
    call xmlDocGetRootElement@PLT
    test rax, rax
    jz .Lopf_bad
    mov r12, rax
    named r12, .Lpackage, 1f
    jmp .Lopf_bad
1:  mov r13, r12
    xor r14d, r14d
.Lopf_loop:
    cmp dword ptr [r13+X_KIND], 1
    jne .Lopf_next
    named r13, .Litem, .Lopf_item
    named r13, .Lmetadata, .Lopf_meta
    named r13, .Lspine, .Lopf_spine
    named r13, .Lreference, .Lopf_reference
    jmp .Lopf_next
.Lopf_item:
    inc r14d
    cmp r14d, 16384
    ja .Lopf_bad
    mov rdi, rbx
    mov rsi, r13
    call pkg_item
    jmp .Lopf_next
.Lopf_meta:
    mov rdi, rbx
    mov rsi, r13
    call pkg_fields
    jmp .Lopf_next
.Lopf_spine:
    mov [rbx+PKG_SPINE], r13
    jmp .Lopf_next
.Lopf_reference:
    mov rdi, rbx
    mov rsi, r13
    call pkg_reference
.Lopf_next:
    mov rdi, r13
    mov rsi, r12
    call pkg_next
    mov r13, rax
    test rax, rax
    jnz .Lopf_loop
    mov r12, [rbx+PKG_SPINE]
    test r12, r12
    jz .Lopf_bad
    attr r12, .Ltoc
    mov rdi, [rbx+PKG_ITEMS]
    mov rsi, rax
    call g_hash_table_lookup@PLT
    test rax, rax
    jz 1f
    mov rax, [rax+I_PATH]
    mov [rbx+PKG_NCX], rax
1:  mov rsi, [rbx+PKG_COVER_ID]
    test rsi, rsi
    jz 2f
    mov rdi, [rbx+PKG_ITEMS]
    call g_hash_table_lookup@PLT
    test rax, rax
    jz 2f
    mov rax, [rax+I_PATH]
    mov [rbx+PKG_COVER], rax
2:  mov rdi, [rbx+PKG_COVER]
    test rdi, rdi
    cmovz rdi, [rbx+PKG_GCOVER]
    test rdi, rdi
    cmovz rdi, [rbx+PKG_FALLBACK]
    test rdi, rdi
    lea rax, [rip+.Lempty]
    cmovz rdi, rax
    call g_strdup@PLT
    mov [rbx+PKG_JACKET], rax
    mov eax, 1
    jmp .Lopf_end
.Lopf_bad:
    xor eax, eax
.Lopf_end:
    done pkg_opf

/* Navigation index. Group labels by resolved spine member. Keep original
 * label order even when several labels land on the same text position. */
frame pkg_label_free
    mov rbx, rdi
    release rbx, N_TITLE
    release rbx, N_FRAG
    mov rdi, rbx
    call g_free@PLT
    done pkg_label_free

frame pkg_label, 16
    mov rbx, rdi
    mov r12, rdx
    mov r13, rcx
    mov rdi, rsi
    mov rsi, rdx
    call zip_resolve@PLT
    test rax, rax
    jz .Llabel_end
    mov r14, rax
    mov rdi, r13
    call pkg_plain
    mov r13, rax
    cmp byte ptr [rax], 0
    jne .Llabel_find
    mov rdi, r13
    call g_free@PLT
    mov rdi, r14
    call g_free@PLT
    jmp .Llabel_end
.Llabel_find:
    mov rdi, [rbx+PKG_LABELS]
    mov rsi, r14
    call g_hash_table_lookup@PLT
    mov r15, rax
    test rax, rax
    jz .Llabel_new
    mov rdi, r14
    call g_free@PLT
    jmp .Llabel_add
.Llabel_new:
    lea rdi, [rip+pkg_label_free]
    call g_ptr_array_new_with_free_func@PLT
    mov r15, rax
    mov rdi, [rbx+PKG_LABELS]
    mov rsi, r14
    mov rdx, rax
    call g_hash_table_insert@PLT
.Llabel_add:
    inc dword ptr [rbx+PKG_COUNT]
    mov edi, N_SIZE
    call g_malloc0@PLT
    mov r14, rax
    mov [r14+N_TITLE], r13
    mov rdi, r12
    call pkg_fragment
    mov [r14+N_FRAG], rax
    mov rdi, r15
    mov rsi, r14
    call g_ptr_array_add@PLT
.Llabel_end:
    done pkg_label, 16

/* EPUB3 nav links. Only a bodymatter link *inside landmarks* is a start. */
frame pkg_nav_section
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    attr r13, .Ltype
    mov r14, rax
    xor r15d, r15d
    cmp byte ptr [rax], 0
    je .Lnav_toc
    has r14, .Ltoc, .Lnav_toc
    has r14, .Llandmarks, .Lnav_land
    jmp .Lnav_end
.Lnav_land:
    mov r15d, 1
.Lnav_toc:
    mov r14, r13
.Lnav_link_next:
    mov rdi, r14
    mov rsi, r13
    call pkg_next
.Lnav_check:
    mov r14, rax
    test rax, rax
    jz .Lnav_end
    cmp dword ptr [r14+X_KIND], 1
    jne .Lnav_link_next
    named r14, .La, .Lnav_link
    jmp .Lnav_link_next
.Lnav_link:
    test r15d, r15d
    jz .Lnav_label
    attr r14, .Ltype
    has rax, .Lbody, .Lnav_start
    jmp .Lnav_skip
.Lnav_start:
    attr r14, .Lhref
    lea rdi, [rbx+PKG_LAND]
    mov rsi, r12
    mov rdx, rax
    call pkg_target
    jmp .Lnav_skip
.Lnav_label:
    cmp dword ptr [rbx+PKG_COUNT], 16384
    jae .Lnav_end
    attr r14, .Lhref
    mov rdi, rbx
    mov rsi, r12
    mov rdx, rax
    mov rcx, r14
    call pkg_label
.Lnav_skip:
    mov rdi, r14
    mov rsi, r13
    call pkg_after
    jmp .Lnav_check
.Lnav_end:
    done pkg_nav_section

/* NCX labels and targets are direct children, in either order; nested
 * navPoints are handled later by the document's outer preorder traversal. */
frame pkg_ncx_point
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, r13
    lea rsi, [rip+.Llabel]
    mov edx, 1
    call pkg_find
    test rax, rax
    jz 1f
    mov r14, rax
    mov rdi, r13
    lea rsi, [rip+.Lcontent]
    mov edx, 1
    call pkg_find
    test rax, rax
    jz 1f
    attr rax, .Lsrc
    mov rdi, rbx
    mov rsi, r12
    mov rdx, rax
    mov rcx, r14
    call pkg_label
1:  done pkg_ncx_point

frame pkg_navigation
    test rsi, rsi
    jz .Ltoc_end
    mov rbx, rdi
    mov r12, rsi
    mov edx, 1
    call pkg_document
    test rax, rax
    jz .Ltoc_end
    mov r13, rax
    mov rdi, rax
    call xmlDocGetRootElement@PLT
    mov r14, rax
.Ltoc_loop:
    mov r15, rax
    test rax, rax
    jz .Ltoc_release
    cmp dword ptr [rbx+PKG_COUNT], 16384
    jae .Ltoc_release
    cmp dword ptr [r15+X_KIND], 1
    jne .Ltoc_next
    named r15, .Lnav, .Ltoc_section
    named r15, .Lpoint, .Ltoc_point
    jmp .Ltoc_next
.Ltoc_section:
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r15
    call pkg_nav_section
    mov rdi, r15
    mov rsi, r14
    call pkg_after
    jmp .Ltoc_loop
.Ltoc_point:
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r15
    call pkg_ncx_point
.Ltoc_next:
    mov rdi, r15
    mov rsi, r14
    call pkg_next
    jmp .Ltoc_loop
.Ltoc_release:
    mov rdi, r13
    call xmlFreeDoc@PLT
.Ltoc_end:
    done pkg_navigation

.section .rodata
.Lsvg: .asciz "svg"
.Limage: .asciz "image"
.Lviewport: .asciz "title\0desc\0metadata\0"
.Ldata: .asciz "data:image/"
.Ldatasvg: .asciz "data:image/svg+xml"
.text

/* Return the sole source of a bare SVG image viewport. If any other mark
 * could affect the artwork, keep the entire drawing, including its overlays. */
frame pkg_viewport
    /* Already checked by pkg_valid. Use the private XML-only parser with
     * the same no-network/no-DTD limits as the package's other XML. */
    xor esi, esi
    call pkg_parse
    mov rbx, rax
    xor r14d, r14d
    xor r15d, r15d
    test rbx, rbx
    jz .Lviewport_end
    mov rdi, rbx
    call xmlDocGetRootElement@PLT
    mov r12, rax
    test rax, rax
    jz .Lviewport_free
    named r12, .Lsvg, .Lviewport_start
    jmp .Lviewport_free
.Lviewport_start:
    mov r15d, 1
    mov r13, r12
.Lviewport_next:
    mov rdi, r13
    mov rsi, r12
    call pkg_next
    mov r13, rax
    test rax, rax
    jz .Lviewport_found
    cmp dword ptr [rax+X_KIND], 1
    jne .Lviewport_next
    named r13, .Limage, .Lviewport_image
    mov rdi, [r13+X_NAME]
    lea rsi, [rip+.Lviewport]
    call pkg_in
    test eax, eax
    jnz .Lviewport_next
.Lviewport_draw:
    xor r14d, r14d
    jmp .Lviewport_free
.Lviewport_image:
    test r14, r14
    jnz .Lviewport_draw
    attr r13, .Lhref
    mov r14, rax
    jmp .Lviewport_next
.Lviewport_found:
    mov rdi, r14
    call g_strdup@PLT
    mov r14, rax
.Lviewport_free:
    /* Complex artwork needs localization. Transfer this validated DOM to
     * the localizer instead of reparsing and reallocating large data URIs. */
    test r14, r14
    jnz .Lviewport_drop
    test r15d, r15d
    jz .Lviewport_drop
    mov rcx, rbx
    jmp .Lviewport_end
.Lviewport_drop:
    mov rdi, rbx
    call xmlFreeDoc@PLT
.Lviewport_end:
    mov rax, r14
    mov edx, r15d                   /* is the document actually an SVG? */
    done pkg_viewport

/* Load artwork through at most three members. XHTML jackets share the body
 * parser so inline SVG, data URIs, namespace inheritance and object/img work
 * the same as for plates. Update the optional jacket path for suppression. */
frame pkg_art, 32
    mov rbx, rdi
    mov [rsp], rdx
    mov dword ptr [rsp+8], 3
    mov rdi, rsi
    call g_strdup@PLT
    mov r12, rax
    xor r15d, r15d
.Lart_more:
    test r12, r12
    jz .Lart_end
    cmp byte ptr [r12], 0
    je .Lart_end
    dec dword ptr [rsp+8]
    js .Lart_end
    mov rdi, [rbx+B_ZIP]
    mov rsi, r12
    call zip_bytes@PLT
    mov r13, rax
    test rax, rax
    jz .Lart_end
    /* Extensions are not reliable for publisher artwork. Identify textual
     * wrappers even for extensionless keys. */
    mov rdi, r13
    lea rsi, [rsp+16]
    call g_bytes_get_data@PLT
    mov rcx, [rsp+16]
    lea r8, [rax+rcx]
    test rcx, rcx
    jz .Lart_release
    cmp rcx, 3
    jb 1f
    cmp byte ptr [rax], 0xef
    jne 1f
    cmp byte ptr [rax+1], 0xbb
    jne 1f
    cmp byte ptr [rax+2], 0xbf
    jne 1f
    add rax, 3
1:  cmp rax, r8
    jae .Lart_raster
    mov dl, [rax]
    test dl, dl
    jz .Lart_raster
    inc rax
    cmp dl, 32
    jbe 1b
    cmp dl, '<'
    je .Lart_svg
    jmp .Lart_raster
.Lart_html:
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    lea rcx, [rip+.Lempty]
    mov r8, rcx
    call epub_chapter@PLT
    mov [rsp+16], rax
    test rax, rax
    jz .Lart_release
    mov rcx, [rax+C_FIGS]
    xor r14d, r14d
    cmp dword ptr [rcx+PA_LEN], 0
    je .Lart_wrapper_free
    mov rcx, [rcx+PA_DATA]
    mov rcx, [rcx]
    mov rdi, [rcx+F_BYTES]
    test rdi, rdi
    jz .Lart_wrapper_path
    call g_bytes_ref@PLT
    mov r15, rax
    jmp .Lart_wrapper_free
.Lart_wrapper_path:
    mov rdi, [rcx+F_PATH]
    call g_strdup@PLT
    mov r14, rax
    test rax, rax
    jz .Lart_wrapper_free
    mov rcx, [rsp]
    test rcx, rcx
    jz .Lart_wrapper_free
    mov rdi, [rcx]
    call g_free@PLT
    mov rdi, r14
    call g_strdup@PLT
    mov rcx, [rsp]
    mov [rcx], rax
.Lart_wrapper_free:
    mov rdi, [rsp+16]
    call chapter_free@PLT
    jmp .Lart_again
.Lart_svg:
    mov rdi, r13
    call pkg_valid
    test eax, eax
    jz .Lart_release
    mov rdi, r13
    call pkg_viewport
    test edx, edx
    jz .Lart_html
    test rax, rax
    jz .Lart_localize
    mov r14, rax
    mov rdi, rax
    call g_strchug@PLT
    mov rdi, rax
    call g_strchomp@PLT
    mov rdi, r14
    lea rsi, [rip+.Ldata]
    mov edx, 11
    call g_ascii_strncasecmp@PLT
    test eax, eax
    jnz .Lart_path
    mov rdi, r14
    call data_image@PLT
    mov r15, rax
    test rax, rax
    jz .Lart_data_end
    mov rdi, r14
    lea rsi, [rip+.Ldatasvg]
    mov edx, 18
    call g_ascii_strncasecmp@PLT
    test eax, eax
    jnz .Lart_data_end
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r15
    call svg_localize@PLT
    mov rdi, r15
    mov r15, rax
    call g_bytes_unref@PLT
.Lart_data_end:
    mov rdi, r14
    call g_free@PLT
    jmp .Lart_release
.Lart_path:
    mov rdi, r12
    mov rsi, r14
    call zip_resolve@PLT
    mov [rsp+24], rax
    mov rdi, r14
    call g_free@PLT
    mov r14, [rsp+24]
.Lart_again:
    test r14, r14
    jz .Lart_release
    mov rdi, r13
    call g_bytes_unref@PLT
    mov rdi, r12
    call g_free@PLT
    mov r12, r14
    jmp .Lart_more
.Lart_localize:
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call fast_localize_owned@PLT
    mov r15, rax
.Lart_release:
    mov rdi, r13
    call g_bytes_unref@PLT
    jmp .Lart_end
.Lart_raster:
    mov r15, r13
.Lart_end:
    mov rdi, r12
    call g_free@PLT
    mov rax, r15
    done pkg_art, 32

.globl figure_data
.type figure_data,@function
figure_data:
    test rsi, rsi
    jz 2f
    mov rax, [rsi+F_BYTES]
    test rax, rax
    jz 1f
    mov rdi, rax
    jmp g_bytes_ref@PLT
1:  test rdi, rdi
    jz 2f
    mov rsi, [rsi+F_PATH]
    xor edx, edx
    jmp pkg_art
2:  xor eax, eax
    ret
.size figure_data, .-figure_data

.section .rodata
.Lchapter_file: .asciz "chapter"
.Lchapter_name: .asciz "chapter "
.Lprologue: .asciz "prologue"
.Lfront: .asciz "cover\0titlepage\0title page\0copyright\0imprint\0toc\0contents\0table of contents\0dedication\0"
.text

/* Choose a starting page only when strictly better than the previous one.
 * Explicit landmarks and guide references are allowed on nonlinear pages. */
frame pkg_rank
    mov rbx, rdi
    mov r12, rsi
    mov r13, [rsi+C_PATH]
    mov r14, [rsi+C_TITLE]
    mov r15d, edx
    mov rsi, [rbx+PKG_LAND]
    test rsi, rsi
    jz 1f
    mov rdi, r13
    call strcmp@PLT
    test eax, eax
    jz .Lrank_land
1:  mov rsi, [rbx+PKG_GUIDE]
    test rsi, rsi
    jz 2f
    mov rdi, r13
    call strcmp@PLT
    test eax, eax
    jz .Lrank_guide
2:  test r15d, r15d
    jz .Lrank_skip
    test dword ptr [r12+C_FLAGS], 1
    jnz .Lrank_body
    test dword ptr [r12+C_FLAGS], 2
    jnz .Lrank_skip
    mov rdi, r13
    mov esi, '/'
    call strrchr@PLT
    lea rdx, [rax+1]
    test rax, rax
    cmovnz r13, rdx
    mov rdi, r13
    lea rsi, [rip+.Lchapter_file]
    mov edx, 7
    call g_ascii_strncasecmp@PLT
    test eax, eax
    jz .Lrank_chapter
    mov rdi, r14
    lea rsi, [rip+.Lchapter_name]
    mov edx, 8
    call g_ascii_strncasecmp@PLT
    test eax, eax
    jz .Lrank_chapter
    mov rdi, r14
    lea rsi, [rip+.Lprologue]
    call g_ascii_strcasecmp@PLT
    test eax, eax
    jz .Lrank_chapter
    lea r12, [rip+.Lfront]
.Lrank_prefix:
    mov rdi, r12
    call strlen@PLT
    mov r15, rax
    mov rdi, r13
    mov rsi, r12
    mov rdx, r15
    call g_ascii_strncasecmp@PLT
    test eax, eax
    jz .Lrank_skip
    mov rdi, r14
    mov rsi, r12
    mov rdx, r15
    call g_ascii_strncasecmp@PLT
    test eax, eax
    jz .Lrank_skip
    lea r12, [r12+r15+1]
    cmp byte ptr [r12], 0
    jne .Lrank_prefix
    mov eax, 1
    jmp .Lrank_ordinary
.Lrank_skip:
    xor eax, eax
    jmp .Lrank_ordinary
.Lrank_body:
    mov eax, 3
    jmp .Lrank_ordinary
.Lrank_chapter:
    mov eax, 2
.Lrank_ordinary:
    xor edx, edx
    jmp .Lrank_end
.Lrank_guide:
    mov eax, 4
    mov rdx, [rbx+PKG_GUIDE+8]
    jmp .Lrank_end
.Lrank_land:
    mov eax, 5
    mov rdx, [rbx+PKG_LAND+8]
.Lrank_end:
    done pkg_rank

pkg_anchor_index:
    mov [rsi+P_CH], edx
    ret

/* Resolve into an embedded Spot. Markup adjusted all offsets and clamped
 * end-of-document anchors before returning the chapter. Missing anchors
 * deliberately fall back to the beginning of the chapter. */
frame pkg_locate
    mov rbx, rdi
    mov [rbx+P_CH], edx
    mov qword ptr [rbx+P_BLOCK], 0
    test rcx, rcx
    jz 1f
    cmp byte ptr [rcx], 0
    je 1f
    mov rdi, [rsi+C_ANCHORS]
    mov rsi, rcx
    call g_hash_table_lookup@PLT
    test rax, rax
    jz 1f
    mov rax, [rax+P_BLOCK]
    mov [rbx+P_BLOCK], rax
1:  done pkg_locate

/* GPtrArray's stable sort gives chapter, block, byte, then original order. */
pkg_dest_cmp:
    mov rdi, [rdi]
    mov rsi, [rsi]
    mov eax, [rdi+P_CH]
    sub eax, [rsi+P_CH]
    jnz 1f
    mov eax, [rdi+P_BLOCK]
    sub eax, [rsi+P_BLOCK]
    jnz 1f
    mov eax, [rdi+P_OFF]
    sub eax, [rsi+P_OFF]
1:  ret

frame pkg_destinations, 16
    mov rbx, rdi                   /* book */
    mov r12, rsi                   /* chapter */
    mov r13, rdx                   /* optional label array */
    mov r14d, ecx                  /* chapter index */
    xor r15d, r15d
.Ldest_more:
    mov edi, D_SIZE
    call g_malloc0@PLT
    mov [rsp], rax
    mov rdi, [r12+C_TITLE]
    mov qword ptr [rsp+8], 0
    test r13, r13
    jz .Ldest_emit
    mov rdx, [r13+PA_DATA]
    mov rdx, [rdx+r15*8]
    mov rdi, [rdx+N_TITLE]
    mov rax, [rdx+N_FRAG]
    mov [rsp+8], rax
.Ldest_emit:
    call g_strdup@PLT
    mov rdi, [rsp]
    mov [rdi+D_TITLE], rax
    mov rsi, r12
    mov edx, r14d
    mov rcx, [rsp+8]
    call pkg_locate
    mov rdi, [rbx+B_TOC]
    mov rsi, [rsp]
    call g_ptr_array_add@PLT
    test r13, r13
    jz .Ldest_end
    inc r15d
    cmp r15d, [r13+PA_LEN]
    jb .Ldest_more
.Ldest_end:
    done pkg_destinations, 16

/* Per-book limits apply even when most of a document's bytes were added by
 * SVG localization rather than present in its compressed XHTML member. */
.macro charge field, counter, cap
    mov rax, [r12+\field]
    mov eax, [rax+PA_LEN]
    add [rbx+\counter], eax
    cmp dword ptr [rbx+\counter], \cap
    ja .Lbudget_bad
.endm
frame pkg_budget
    mov rbx, rdi
    mov r12, rsi
    charge C_BLOCKS, PKG_BLOCKS, 250000
    charge C_STYLES, PKG_STYLES, 500000
    charge C_FIGS, PKG_FIGS, 8192
    mov rdi, [r12+C_ANCHORS]
    call g_hash_table_size@PLT
    add [rbx+PKG_ANCHORS], eax
    cmp dword ptr [rbx+PKG_ANCHORS], 500000
    ja .Lbudget_bad
    mov r13, [r12+C_FIGS]
    xor r14d, r14d
.Lbudget_more:
    cmp r14d, [r13+PA_LEN]
    jae .Lbudget_ok
    mov rax, [r13+PA_DATA]
    mov rax, [rax+r14*8]
    inc r14d
    mov rdi, [rax+F_BYTES]
    test rdi, rdi
    jz .Lbudget_more
    call g_bytes_get_size@PLT
    cmp rax, ENTRY_LIMIT
    ja .Lbudget_bad
    add [rbx+PKG_EMBEDDED], eax
    cmp dword ptr [rbx+PKG_EMBEDDED], TEXT_LIMIT
    jbe .Lbudget_more
.Lbudget_bad:
    xor eax, eax
    jmp .Lbudget_end
.Lbudget_ok:
    mov eax, 1
.Lbudget_end:
    done pkg_budget

/* Publish a nonempty chapter; ownership passes to the book on all paths. */
frame pkg_publish, 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov [rsp], ecx
    mov r14, [rbx+PKG_BOOK]
    mov rdi, [r14+B_CHS]
    mov r15d, [rdi+PA_LEN]
    call g_ptr_array_add@PLT
    mov rdi, rbx
    mov rsi, r12
    call pkg_budget
    test eax, eax
    jz .Lpublish_end
    mov rdi, [r12+C_TITLE]
    cmp byte ptr [rdi], 0
    jne .Lpublish_title
    call g_free@PLT
    lea rdi, [rip+.Lsection]
    lea esi, [r15+1]
    xor eax, eax
    call g_strdup_printf@PLT
    mov [r12+C_TITLE], rax
.Lpublish_title:
    mov rdi, [r12+C_ANCHORS]
    lea rsi, [rip+pkg_anchor_index]
    mov edx, r15d
    call g_hash_table_foreach@PLT
    mov rdi, r14
    mov rsi, r12
    mov rdx, r13
    mov ecx, r15d
    call pkg_destinations
    mov rdi, rbx
    mov rsi, r12
    mov edx, [rsp]
    call pkg_rank
    cmp eax, [rbx+PKG_RANK]
    jbe .Lpublish_ok
    mov [rbx+PKG_RANK], eax
    mov rcx, rdx
    lea rdi, [r14+B_START]
    mov rsi, r12
    mov edx, r15d
    call pkg_locate
.Lpublish_ok:
    mov eax, 1
.Lpublish_end:
    done pkg_publish, 16

/* A direct image spine item is independently reachable like a plate in a
 * paragraph. Keep the member reference lazy; art data is not retained. */
frame pkg_plate, 64
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, r12
    mov rsi, [rbx+PKG_JACKET]
    call strcmp@PLT
    test eax, eax
    jz .Lplate_skip
    mov rdi, [rbx+PKG_BOOK]
    mov rdi, [rdi+B_ZIP]
    mov rsi, r12
    mov rdx, rsp
    call pkg_zip_stat
    test eax, eax
    jz .Lplate_skip
    mov rdi, r12
    call chapter_new@PLT
    mov r14, rax
    release r14, C_TITLE
    mov rdi, r13
    call g_strdup@PLT
    mov [r14+C_TITLE], rax
    lea rdi, [rip+.Lill]
    call g_strdup@PLT
    mov rdi, [r14+C_BLOCKS]
    mov rsi, rax
    call g_ptr_array_add@PLT
    mov edi, F_SIZE
    call g_malloc0@PLT
    mov r15, rax
    mov rdi, r12
    call g_strdup@PLT
    mov [r15+F_PATH], rax
    mov rdi, [r14+C_FIGS]
    mov rsi, r15
    call g_ptr_array_add@PLT
    mov rax, r14
    jmp .Lplate_end
.Lplate_skip:
    xor eax, eax
.Lplate_end:
    done pkg_plate, 64

frame pkg_read_item, 32
    mov rbx, rdi
    mov r12, rsi
    attr r12, .Lidref
    mov rdi, [rbx+PKG_ITEMS]
    mov rsi, rax
    call g_hash_table_lookup@PLT
    test rax, rax
    jz .Lread_bad
    mov r13, [rax+I_PATH]
    mov eax, [rax+I_KIND]
    test eax, eax
    jz .Lread_skip
    mov [rsp], eax
    mov rdi, [rbx+PKG_SEEN]
    mov rsi, r13
    call g_hash_table_add@PLT
    test eax, eax
    jz .Lread_skip                 /* never repeatedly inflate a duplicate */
    mov rdi, [rbx+PKG_LABELS]
    mov rsi, r13
    call g_hash_table_lookup@PLT
    mov r14, rax
    lea r15, [rip+.Lempty]
    test r14, r14
    jz 1f
    mov rax, [r14+PA_DATA]
    mov rax, [rax]
    mov r15, [rax+N_TITLE]
1:  mov rdi, rbx
    mov rsi, r13
    cmp dword ptr [rsp], 2
    je .Lread_image
    call pkg_text
    test rax, rax
    jz .Lread_bad
    mov [rsp+8], rax
    test rdx,rdx
    jz .Lread_parse
    mov r15,rdx
    jmp .Lread_release
.Lread_parse:
    mov rdi, [rbx+PKG_BOOK]
    mov rsi, r13
    mov rdx, rax
    mov rcx, r15
    mov r8, [rbx+PKG_JACKET]
    call epub_chapter@PLT
    mov r15, rax
.Lread_release:
    mov rdi, [rsp+8]
    call g_bytes_unref@PLT
    jmp .Lread_add
.Lread_image:
    mov rdx, r15
    call pkg_plate
    mov r15, rax
.Lread_add:
    test r15, r15
    jz .Lread_skip
    /* An XHTML jacket can consist solely of a data URI or inline SVG,
     * in which case there was no separate image member to suppress. */
    mov rax, [rbx+PKG_BOOK]
    cmp qword ptr [rax+B_COVER], 0
    je .Lread_linear
    mov rax, [r15+C_BLOCKS]
    cmp dword ptr [rax+PA_LEN], 1
    jne .Lread_linear
    mov rax, [r15+C_FIGS]
    cmp dword ptr [rax+PA_LEN], 1
    jne .Lread_linear
    mov rdi, r13
    mov rsi, [rbx+PKG_JACKET]
    call strcmp@PLT
    test eax, eax
    jnz .Lread_linear
    mov rdi, r15
    call chapter_free@PLT
    jmp .Lread_skip
.Lread_linear:
    attr r12, .Llinear
    mov rdi, rax
    lea rsi, [rip+.Lno]
    call g_ascii_strcasecmp@PLT
    xor ecx, ecx
    test eax, eax
    setnz cl
    mov rdi, rbx
    mov rsi, r15
    mov rdx, r14
    call pkg_publish
    jmp .Lread_end
.Lread_skip:
    mov eax, 1
    jmp .Lread_end
.Lread_bad:
    xor eax, eax
.Lread_end:
    done pkg_read_item, 32

frame pkg_spine
    mov rbx, rdi
    mov r12, [rbx+PKG_SPINE]
    mov r12, [r12+X_CHILD]
    xor r13d, r13d
.Lspine_loop:
    test r12, r12
    jz .Lspine_finish
    cmp dword ptr [r12+X_KIND], 1
    jne .Lspine_next
    named r12, .Litemref, .Lspine_read
    jmp .Lspine_next
.Lspine_read:
    inc r13d
    cmp r13d, 8192
    ja .Lspine_bad
    mov rdi, rbx
    mov rsi, r12
    call pkg_read_item
    test eax, eax
    jz .Lspine_bad
.Lspine_next:
    mov r12, [r12+X_NEXT]
    jmp .Lspine_loop
.Lspine_finish:
    mov r12, [rbx+PKG_BOOK]
    mov rax, [r12+B_CHS]
    cmp dword ptr [rax+PA_LEN], 0
    je .Lspine_bad
    mov rdi, [r12+B_TOC]
    lea rsi, [rip+pkg_dest_cmp]
    call g_ptr_array_sort@PLT
    mov eax, 1
    jmp .Lspine_end
.Lspine_bad:
    xor eax, eax
.Lspine_end:
    done pkg_spine

#include "prefetch.inc"
frame pkg_epub, PKG_SIZE
    mov r12, rdi
    mov rbx, rsp
    mov rdi, rsp
    xor eax, eax
    mov ecx, PKG_SIZE/8
    rep stosq
    mov [rbx+PKG_BOOK], r12
    mov [rbx+PKG_PARALLEL],esi
    xor edx, edx
    lea rcx, [rip+pkg_item_free]
    call pkg_strmap
    mov [rbx+PKG_ITEMS], rax
    mov rdx, [rip+g_free@GOTPCREL]
    mov rcx, [rip+g_ptr_array_unref@GOTPCREL]
    call pkg_strmap
    mov [rbx+PKG_LABELS], rax
    xor edx, edx
    xor ecx, ecx
    call pkg_strmap
    mov [rbx+PKG_SEEN], rax
    mov rdi, rbx
    call pkg_opf
    test eax, eax
    jz .Lepub_end
    mov rdi, rbx
    mov rsi, [rbx+PKG_NAV]
    call pkg_navigation
    cmp dword ptr [rbx+PKG_COUNT], 0
    jne 1f
    mov rdi, rbx
    mov rsi, [rbx+PKG_NCX]
    call pkg_navigation
1:  mov rdi, rbx
    call pkg_prefetch
    mov r13,rax
    mov rdi, r12
    mov rsi, [rbx+PKG_JACKET]
    lea rdx, [rbx+PKG_JACKET]
    call pkg_art
    mov [r12+B_COVER], rax
    test r13,r13
    jz .Lspine_ready
    mov rdi,r13
    call g_thread_join@PLT
.Lspine_ready:
    mov rdi, rbx
    call pkg_spine
.Lepub_end:
    mov r12d, eax
    lea r13,[rbx+PKG_CACHE]
    mov r14d,[rbx+PKG_CACHED]
    test r14d,r14d
    jz .Lcache_released
.Lrelease_member:
    release r13, 8, g_bytes_unref
    release r13, 24, chapter_free
    add r13,32
    dec r14d
    jnz .Lrelease_member
.Lcache_released:
    release rbx, PKG_SEEN, g_hash_table_unref
    release rbx, PKG_LABELS, g_hash_table_unref
    release rbx, PKG_ITEMS, g_hash_table_unref
    release rbx, PKG_DOC, xmlFreeDoc
    release rbx, PKG_OPF
    release rbx, PKG_GCOVER
    release rbx, PKG_GUIDE
    release rbx, PKG_GUIDE+8
    release rbx, PKG_LAND
    release rbx, PKG_LAND+8
    release rbx, PKG_JACKET
    mov eax, r12d
    done pkg_epub, PKG_SIZE
