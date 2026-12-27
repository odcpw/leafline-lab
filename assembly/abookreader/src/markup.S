#include "abi.inc"

/* XHTML -> reader model. All offsets into a paragraph are UTF-8 bytes,
 * measured while that paragraph is built. Nothing here owns the ZIP. */
.equ X_TYPE,8
.equ X_NAME,16
.equ X_CHILD,24
.equ X_NEXT,48
.equ X_TEXT,80
.equ G_LEN,8                      /* GString: char *str; gsize len */

/* Per-document state on the epub_chapter stack. */
.equ M_BOOK,0
.equ M_CH,8
.equ M_DOC,16
.equ M_RUN,24
.equ M_COVER,32
.equ M_SPACE,40
.equ M_FIRST,44                   /* first heading block or -1 */
.equ M_NODES,48
.equ M_ERR,52
/* Media quota passed by address to markup_node_image. The read budget is
 * shared by *all* inline fragments, including discarded or oversized ones. */
.equ M_MEDIA,56                   /* remaining serialized bytes (Q) */
.equ M_RAW,64                     /* remaining ZIP bytes (Q) */
.equ M_READS,72                   /* remaining ZIP read attempts */
.equ MK_SIZE,80

.macro frame locals=0
    push rbx
    push r12
    push r13
    push r14
    push r15
    .if \locals
    sub rsp, \locals
    .endif
.endm
.macro done locals=0
    .if \locals
    add rsp, \locals
    .endif
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.endm
.macro xml_drop reg
    mov rdi, \reg
    mov rax, qword ptr [rip+xmlFree@GOTPCREL]
    call qword ptr [rax]
.endm

.section .rodata
.Lutf8:     .asciz "UTF-8"
.Lentity:   .ascii "<!ENTITY"
.Lattlist:  .ascii "<!ATTLIST"
.Lid:       .asciz "id"
.Lname:     .asciz "name"
.Lhidden:   .asciz "hidden"
.Laria:     .asciz "aria-hidden"
.Ltrue:     .asciz "true"
.Letype:    .asciz "epub:type"
.Ltype:     .asciz "type"
.Limagemime:.asciz "image/"
.Lbody:     .asciz "bodymatter"
.Lchapter:  .asciz "chapter"
.Lfront:    .asciz "frontmatter"
.Lback:     .asciz "backmatter"
.Lws:       .asciz " \t\r\n"
.Lbullet:   .asciz "• "
.Lalt:      .asciz "alt"
.Laria_alt: .asciz "aria-label"
.Ltitle:    .asciz "title"
.Lcaption:  .asciz "[%s]"
.Lplate:    .asciz "[Illustration]"

/* Low 3 bits are the Span flags. Group blocks collapse to one heading. */
.equ T_GROUP,8
.equ T_HEAD,16
.equ T_SKIP,32
.equ T_TITLE,64
.equ T_MATTER,128
.equ T_BREAK,256
.equ T_CELL,512
.equ T_LIST,1024
.equ T_PIC,2048
.equ T_IMAGE,4096
.equ T_OBJECT,8192
.equ T_SVG,16384
.equ T_LINK,32768
.macro tag text,flags
    .short \flags
    .byte 1f - . - 1
    .asciz "\text"
1:
.endm
.Ltags:
    tag p,T_BREAK
    tag span,0
    tag i,2
    tag em,2
    tag b,1
    tag strong,1
    tag cite,2
    tag a,T_LINK
    tag div,T_BREAK
    tag br,T_BREAK
    tag hr,T_BREAK
    tag h1,T_BREAK+4
    tag h2,T_BREAK+4
    tag h3,T_BREAK+4
    tag h4,T_BREAK+4
    tag h5,T_BREAK+4
    tag h6,T_BREAK+4
    tag hgroup,T_BREAK+4+T_GROUP
    tag li,T_BREAK+T_LIST
    tag dt,T_BREAK
    tag dd,T_BREAK
    tag tr,T_BREAK
    tag td,T_CELL
    tag th,T_CELL
    tag section,T_BREAK+T_MATTER
    tag article,T_BREAK+T_MATTER
    tag body,T_MATTER
    tag main,T_BREAK
    tag aside,T_BREAK
    tag header,T_BREAK
    tag footer,T_BREAK
    tag pre,T_BREAK
    tag blockquote,T_BREAK
    tag address,T_BREAK
    tag caption,T_BREAK
    tag figure,T_BREAK
    tag figcaption,T_BREAK
    tag head,T_HEAD
    tag title,T_TITLE
    tag style,T_SKIP
    tag script,T_SKIP
    tag template,T_SKIP
    tag noscript,T_SKIP
    tag math,T_SKIP
    tag img,T_PIC
    tag image,T_PIC+T_IMAGE
    tag object,T_OBJECT
    tag svg,T_PIC+T_SVG
    .short 0
    .byte 0

.text
/* Valid UTF-8 in a bounded GBytes. Never expand declarations, load a DTD,
 * permit XInclude, use catalogs, or relax libxml's depth/size checks. Exclude
 * declarations that can multiply attribute/text work. Ordinary EPUB doctypes
 * are fine. HTML recovery is for chapters only; SVG is always XML. */
.globl markup_document
.hidden markup_document
.type markup_document,@function
markup_document:
    frame 16
    test rdi,rdi
    jz .Ldoc_none
    mov r14d,esi
    mov rsi,rsp
    call g_bytes_get_data@PLT
    mov rbx,rax
    mov r12,[rsp]
    test r12,r12
    jz .Ldoc_none
    cmp r12,8388608
    ja .Ldoc_none
    mov rdi,rbx
    mov rsi,r12
    xor edx,edx
    call g_utf8_validate@PLT
    test eax,eax
    jz .Ldoc_none
    mov rdi,rbx
    mov rsi,r12
    lea rdx,[rip+.Lentity]
    mov ecx,8
    call memmem@PLT
    test rax,rax
    jnz .Ldoc_none
    mov rdi,rbx
    mov rsi,r12
    lea rdx,[rip+.Lattlist]
    mov ecx,9
    call memmem@PLT
    test rax,rax
    jnz .Ldoc_none
    /* Bound the DOM even for an entry full of empty elements. */
    xor eax,eax
    xor ecx,ecx
.Ldoc_count:
    cmp byte ptr [rbx+rax], '<'
    jne .Ldoc_next
    inc ecx
    cmp ecx,250000
    ja .Ldoc_none
.Ldoc_next:
    inc rax
    cmp rax,r12
    jb .Ldoc_count
    mov rdi,rbx
    mov esi,r12d
    xor edx,edx
    lea rcx,[rip+.Lutf8]
    mov r8d,0x0aa00860     /* SKIP_IDS, NO_SYS_CATALOG, NO_XXE, IGNORE_ENC, NONET, quiet */
    call xmlReadMemory@PLT
    test rax,rax
    jnz .Ldoc_done
    test r14d,r14d
    jz .Ldoc_none
    mov rdi,rbx
    mov esi,r12d
    xor edx,edx
    lea rcx,[rip+.Lutf8]
    mov r8d,0x200860
    call htmlReadMemory@PLT
    jmp .Ldoc_done
.Ldoc_none:
    xor eax,eax
.Ldoc_done:
    done 16
.size markup_document,.-markup_document

/* Append into a GString, carrying a pending space across inline boundaries.
 * With ecx != 0 keep only lower-case alphanumerics (heading comparison).
 * Returns the pending-space bit, never a trailing space in the output. */
.type .Lappend,@function
.Lappend:
    frame
    mov rbx,rdi
    mov r12,rsi
    mov r13d,edx
    mov r14d,ecx
    test r12,r12
    jz .Lappend_end
.Lscalar:
    movzx r15d,byte ptr [r12]
    test r15d,r15d
    jz .Lappend_end
    cmp r15d,128
    jb .Ladvance
    mov rdi,r12
    call g_utf8_get_char@PLT
    mov r15d,eax
.Ladvance:
    inc r12
    movzx eax,byte ptr [r12]
    and eax,0xc0
    cmp eax,0x80
    je .Ladvance
    test r14d,r14d
    jnz .Lkey_char
    mov edi,r15d
    call g_unichar_isspace@PLT
    test eax,eax
    jnz .Lis_space
    cmp r15d,32
    jb .Lscalar
    lea eax,[r15-127]
    cmp eax,32
    jbe .Lscalar
    cmp r15d,0xfeff
    je .Lscalar
    lea eax,[r15-0x202a]
    cmp eax,4
    jbe .Lscalar
    test r13d,r13d
    jz .Lemit
    xor r13d,r13d
    cmp qword ptr [rbx+G_LEN],0
    je .Lemit
    mov rdi,rbx
    mov esi,32
    call g_string_append_c@PLT
    jmp .Lemit
.Lis_space:
    mov r13d,1
    jmp .Lscalar
.Lkey_char:
    mov edi,r15d
    call g_unichar_isalnum@PLT
    test eax,eax
    jz .Lscalar
    mov edi,r15d
    call g_unichar_tolower@PLT
    mov r15d,eax
.Lemit:
    mov rdi,rbx
    mov esi,r15d
    call g_string_append_unichar@PLT
    jmp .Lscalar
.Lappend_end:
    mov eax,r13d
    done

/* Return a cleaned owned string from nullable UTF-8; esi = key mode. */
.Lclean:
    frame
    mov rbx,rdi
    mov r12d,esi
    xor edi,edi
    call g_string_new@PLT
    mov r13,rax
    mov rdi,rax
    mov rsi,rbx
    xor edx,edx
    mov ecx,r12d
    call .Lappend
    mov rdi,r13
    xor esi,esi
    call g_string_free@PLT
    done

/* Flush the pending run only if it contains visible characters. */
.Lflush:
    frame
    mov rbx,rdi
    mov dword ptr [rbx+M_SPACE],0
    mov r12,[rbx+M_RUN]
    cmp qword ptr [r12+G_LEN],0
    je .Lflushed
    mov rdi,[r12]
    call g_strdup@PLT
    mov rsi,rax
    mov rdi,[rbx+M_CH]
    mov rdi,[rdi+C_BLOCKS]
    call g_ptr_array_add@PLT
    mov rdi,r12
    xor esi,esi
    call g_string_truncate@PLT
.Lflushed:
    done

/* State, UTF-8 text, effective styling. Spans do not overlap. */
.Ltext:
    frame
    mov rbx,rdi
    mov r12,[rbx+M_RUN]
    mov r13d,edx
    mov r14d,[r12+G_LEN]
    mov rdi,r12
    mov edx,[rbx+M_SPACE]
    xor ecx,ecx
    call .Lappend
    mov [rbx+M_SPACE],eax
    and r13d,7
    jz .Ltext_done
    mov r15d,[r12+G_LEN]
    cmp r15d,r14d
    je .Ltext_done
    mov edi,S_SIZE
    call g_malloc@PLT
    mov rsi,rax
    mov rdi,[rbx+M_CH]
    mov rcx,[rdi+C_BLOCKS]
    mov ecx,[rcx+PA_LEN]
    mov [rax+S_BLOCK],ecx
    mov [rax+S_FROM],r14d
    mov [rax+S_TO],r15d
    mov [rax+S_FLAGS],r13d
    test r13d,4
    jz .Lspan
    cmp dword ptr [rbx+M_FIRST],-1
    jne .Lspan
    mov [rbx+M_FIRST],ecx
.Lspan:
    mov rdi,[rdi+C_STYLES]
    call g_ptr_array_add@PLT
.Ltext_done:
    done

/* Store a block/byte target, not a transient pointer into libxml. */
.Lanchor:
    frame
    mov rbx,rdi
    mov r12,rsi
    mov r13d,edx
    mov rdi,r12
    lea rsi,[rip+.Lid]
    call xmlGetProp@PLT
    test rax,rax
    jnz .Lanchor_id
    test r13d,T_LINK
    jz .Lanchor_done
    mov rdi,r12
    lea rsi,[rip+.Lname]
    call xmlGetProp@PLT
    test rax,rax
    jz .Lanchor_done
.Lanchor_id:
    mov r12,rax
    mov rdi,rax
    call strlen@PLT
    test rax,rax
    jz .Lanchor_free
    cmp rax,4096
    ja .Lanchor_free
    mov rdi,r12
    call g_strdup@PLT
    mov r13,rax
    mov edi,P_SIZE
    call g_malloc0@PLT
    mov rdx,rax
    mov rsi,r13
    mov rdi,[rbx+M_CH]
    mov rcx,[rdi+C_BLOCKS]
    mov ecx,[rcx+PA_LEN]
    mov [rdx+P_BLOCK],ecx
    mov rcx,[rbx+M_RUN]
    mov ecx,[rcx+G_LEN]
    mov [rdx+P_OFF],ecx
    mov rdi,[rdi+C_ANCHORS]
    call g_hash_table_replace@PLT
.Lanchor_free:
    xml_drop r12
.Lanchor_done:
    done

/* EPUB structural vocabulary is a space-separated token list. */
.Lmatter:
    frame
    mov rbx,[rdi+M_CH]
    mov r12,rsi
    mov rdi,r12
    lea rsi,[rip+.Letype]
    call xmlGetProp@PLT
    test rax,rax
    jnz .Ltypes
    mov rdi,r12
    lea rsi,[rip+.Ltype]
    call xmlGetProp@PLT
    test rax,rax
    jz .Lmatter_done
.Ltypes:
    mov r12,rax
    mov rdi,rax
    lea rsi,[rip+.Lws]
    mov edx,64
    call g_strsplit_set@PLT
    mov r13,rax
    mov r14,rax
.Ltypes_loop:
    mov r15,[r14]
    test r15,r15
    jz .Ltypes_free
    add r14,8
    mov rdi,r15
    lea rsi,[rip+.Lbody]
    call strcmp@PLT
    test eax,eax
    jz .Lbody_bit
    mov rdi,r15
    lea rsi,[rip+.Lchapter]
    call strcmp@PLT
    test eax,eax
    jz .Lbody_bit
    mov rdi,r15
    lea rsi,[rip+.Lfront]
    call strcmp@PLT
    test eax,eax
    jz .Lfront_bit
    mov rdi,r15
    lea rsi,[rip+.Lback]
    call strcmp@PLT
    test eax,eax
    jnz .Ltypes_loop
.Lfront_bit:
    or dword ptr [rbx+C_FLAGS],2
    jmp .Ltypes_loop
.Lbody_bit:
    or dword ptr [rbx+C_FLAGS],1
    jmp .Ltypes_loop
.Ltypes_free:
    mov rdi,r13
    call g_strfreev@PLT
    xml_drop r12
.Lmatter_done:
    done

/* A title from navigation overrides <head><title>, which overrides the
 * first visible heading. Limit labels on a UTF-8 boundary. */
.Lset_title:
    frame
    mov rbx,[rdi+M_CH]
    mov rdi,[rbx+C_TITLE]
    cmp byte ptr [rdi],0
    jne .Ltitle_done
    mov rdi,rsi
    xor esi,esi
    call .Lclean
    mov r12,rax
    mov rdi,rax
    call strlen@PLT
    cmp rax,2048
    jbe .Ltitle_save
    lea rdi,[r12+2048]
.Ltitle_trim:
    movzx eax,byte ptr [rdi]
    and eax,0xc0
    cmp eax,0x80
    jne .Ltitle_cut
    dec rdi
    jmp .Ltitle_trim
.Ltitle_cut:
    mov byte ptr [rdi],0
.Ltitle_save:
    mov rdi,[rbx+C_TITLE]
    call g_free@PLT
    mov [rbx+C_TITLE],r12
.Ltitle_done:
    done

/* Pictures have their own block. Capture the ZIP key or bytes with the
 * exact same index, even when several <img> elements are adjacent. */
.Lpicture:
    frame
    mov rbx,rdi
    mov r12,rsi
    mov r13d,edx
    mov r14,[rbx+M_CH]
    mov rax,[r14+C_FIGS]
    cmp dword ptr [rax+PA_LEN],8192
    jae .Lpicture_limit
    xor ecx,ecx
    test r13d,T_IMAGE
    setnz cl
    test r13d,T_OBJECT
    jz .Lnot_object
    mov ecx,2
.Lnot_object:
    test r13d,T_SVG
    jz .Lpicture_read
    mov ecx,3
.Lpicture_read:
    mov rdi,[rbx+M_BOOK]
    mov rsi,[r14+C_PATH]
    mov rdx,r12
    lea r8,[rbx+M_MEDIA]
    call markup_node_image
    mov r15,rax
    test r15,r15
    jz .Lcaption_get
    mov rdi,[r15+F_PATH]
    test rdi,rdi
    jz .Lpicture_save
    mov rsi,[rbx+M_COVER]
    call strcmp@PLT
    test eax,eax
    jz .Lpicture_cover
.Lpicture_save:
    mov rax,[r14+C_BLOCKS]
    mov eax,[rax+PA_LEN]
    mov [r15+F_BLOCK],eax
    mov rdi,[r14+C_FIGS]
    mov rsi,r15
    call g_ptr_array_add@PLT
.Lcaption_get:
    mov rdi,r12
    lea rsi,[rip+.Lalt]
    call xmlGetProp@PLT
    test rax,rax
    jnz .Lcaption_text
    mov rdi,r12
    lea rsi,[rip+.Laria_alt]
    call xmlGetProp@PLT
    test rax,rax
    jnz .Lcaption_text
    test r13d,T_SVG
    jz .Lcaption_empty
    mov r12,[r12+X_CHILD]
.Lcaption_child:
    test r12,r12
    jz .Lcaption_empty
    cmp dword ptr [r12+X_TYPE],1
    jne .Lcaption_next
    mov rdi,[r12+X_NAME]
    lea rsi,[rip+.Ltitle]
    call g_ascii_strcasecmp@PLT
    test eax,eax
    jz .Lcaption_title
.Lcaption_next:
    mov r12,[r12+X_NEXT]
    jmp .Lcaption_child
.Lcaption_title:
    mov rdi,r12
    call xmlNodeGetContent@PLT
    test rax,rax
    jz .Lcaption_empty
.Lcaption_text:
    mov r12,rax
    mov rdi,rax
    xor esi,esi
    call .Lclean
    mov r13,rax
    xml_drop r12
    cmp byte ptr [r13],0
    je .Lcaption_free
    lea rdi,[rip+.Lcaption]
    mov rsi,r13
    xor eax,eax
    call g_strdup_printf@PLT
    mov r12,rax
    mov rdi,r13
    call g_free@PLT
    mov rsi,r12
    jmp .Lcaption_add
.Lcaption_free:
    mov rdi,r13
    call g_free@PLT
.Lcaption_empty:
    /* Keep the textual fallback (without an actionable Figure) even for
     * an unavailable source so saved paragraph positions stay stable. */
    lea rdi,[rip+.Lplate]
    call g_strdup@PLT
    mov rsi,rax
.Lcaption_add:
    mov rdi,[r14+C_BLOCKS]
    call g_ptr_array_add@PLT
.Lpicture_done:
    done
.Lpicture_cover:
    mov rdi,[r15+F_PATH]
    call g_free@PLT
    mov rdi,r15
    call g_free@PLT
    jmp .Lpicture_done
.Lpicture_limit:
    mov dword ptr [rbx+M_ERR],1
    jmp .Lpicture_done

/* rdi=state, esi=outer style, edx=tag flags. */
.Lboundary:
    test edx,T_CELL
    jnz .Lsoft
    test edx,T_BREAK+T_PIC
    jz .Lbound_done
    test edx,T_GROUP+T_PIC
    jnz .Lflush
    test esi,T_GROUP
    jz .Lflush
.Lsoft:
    mov dword ptr [rdi+M_SPACE],1
.Lbound_done:
    ret

/* DOM traversal: only element nodes introduce recursive frames. Never
 * follow entity reference or DTD children. Enter/leave use inherited style
 * bits, so empty tags and nested <strong><em> cannot unbalance a counter. */
.Lwalk:
    frame 16
    mov rbx,rdi
    mov r12,rsi
    mov r13d,edx
    mov r14d,ecx
    cmp r14d,256
    ja .Lwalk_limit
.Lnode:
    test r12,r12
    jz .Lwalk_done
    cmp dword ptr [rbx+M_ERR],0
    jne .Lwalk_done
    inc dword ptr [rbx+M_NODES]
    cmp dword ptr [rbx+M_NODES],250000
    ja .Lwalk_limit
    mov eax,[r12+X_TYPE]
    cmp eax,1
    je .Lelement
    cmp eax,3
    je .Lnode_text
    cmp eax,4
    jne .Lnext_node
.Lnode_text:
    test r13d,T_HEAD
    jnz .Lnext_node
    mov rdi,rbx
    mov rsi,[r12+X_TEXT]
    mov edx,r13d
    call .Ltext
    jmp .Lnext_node
.Lelement:
    lea r15,[rip+.Ltags]
.Ltag_find:
    cmp byte ptr [r15+2],0
    je .Ltag_match
    mov rdi,[r12+X_NAME]
    lea rsi,[r15+3]
    call g_ascii_strcasecmp@PLT
    test eax,eax
    jz .Ltag_match
    movzx eax,byte ptr [r15+2]
    lea r15,[r15+rax+3]
    jmp .Ltag_find
.Ltag_match:
    movzx r15d,word ptr [r15]
    test r15d,T_SKIP
    jnz .Lnext_node
    test r15d,T_TITLE
    jnz .Lwalk_title
    test r13d,T_HEAD
    jnz .Lnext_node
    mov rdi,r12
    lea rsi,[rip+.Lhidden]
    call xmlHasProp@PLT
    test rax,rax
    jnz .Lnext_node
    mov rdi,r12
    lea rsi,[rip+.Laria]
    call xmlGetProp@PLT
    test rax,rax
    jz .Lvisible
    mov [rsp],rax
    mov rdi,rax
    lea rsi,[rip+.Ltrue]
    call g_ascii_strcasecmp@PLT
    mov [rsp+8],eax
    xml_drop [rsp]
    cmp dword ptr [rsp+8],0
    jz .Lnext_node
.Lvisible:
    test r15d,T_MATTER
    jz .Lcheck_object
    mov rdi,rbx
    mov rsi,r12
    call .Lmatter
.Lcheck_object:
    test r15d,T_OBJECT
    jz .Lenter
    mov rdi,r12
    lea rsi,[rip+.Ltype]
    call xmlGetProp@PLT
    test rax,rax
    jz .Lenter
    mov [rsp],rax
    mov rdi,rax
    lea rsi,[rip+.Limagemime]
    mov edx,6
    call g_ascii_strncasecmp@PLT
    test eax,eax
    jnz .Lobject_free
    or r15d,T_PIC
.Lobject_free:
    xml_drop [rsp]
.Lenter:
    mov rdi,rbx
    mov esi,r13d
    mov edx,r15d
    call .Lboundary
    mov rdi,rbx
    mov rsi,r12
    mov edx,r15d
    call .Lanchor
    test r15d,T_PIC
    jnz .Lwalk_pic
    test r15d,T_LIST
    jz .Lchildren
    mov rdi,rbx
    lea rsi,[rip+.Lbullet]
    mov edx,r13d
    call .Ltext
.Lchildren:
    mov rsi,[r12+X_CHILD]
    test rsi,rsi
    jz .Lexit_node
    mov rdi,rbx
    mov edx,r15d
    and edx,31
    or edx,r13d
    lea ecx,[r14+1]
    call .Lwalk
.Lexit_node:
    mov rdi,rbx
    mov esi,r13d
    mov edx,r15d
    call .Lboundary
.Lnext_node:
    mov r12,[r12+X_NEXT]
    jmp .Lnode
.Lwalk_title:
    mov rax,[rbx+M_CH]
    mov rax,[rax+C_TITLE]
    cmp byte ptr [rax],0
    jne .Lnext_node
    mov rdi,r12
    call xmlNodeGetContent@PLT
    test rax,rax
    jz .Lnext_node
    mov r15,rax
    mov rdi,rbx
    mov rsi,rax
    call .Lset_title
    xml_drop r15
    jmp .Lnext_node
.Lwalk_pic:
    mov rdi,rbx
    mov rsi,r12
    mov edx,r15d
    call .Lpicture
    jmp .Lnext_node
.Lwalk_limit:
    mov dword ptr [rbx+M_ERR],1
.Lwalk_done:
    done 16

/* g_hash_table_foreach callback. The target of a removed title becomes the
 * new first block. Empty anchors after the final paragraph point to its end. */
.Ladjust_spot:
    mov eax,[rsi+P_BLOCK]
    sub eax,[rdx]
    jnc .Lspot_nonnegative
    xor eax,eax
    mov dword ptr [rsi+P_OFF],0
.Lspot_nonnegative:
    cmp eax,[rdx+4]
    jbe .Lspot_ok
    mov eax,[rdx+4]
    mov ecx,[rdx+8]
    mov [rsi+P_OFF],ecx
.Lspot_ok:
    mov [rsi+P_BLOCK],eax
    ret

/* Suppress the redundant chapter label while the anchor map is still live.
 * All parallel indices move together; remove discarded spans as one range. */
.Lfinish:
    frame 16
    mov rbx,rdi
    mov dword ptr [rsp],0
    mov r12,[rbx+M_CH]
    mov r13,[r12+C_BLOCKS]
    mov eax,[rbx+M_FIRST]
    cmp eax,[r13+PA_LEN]
    jae .Lhas_title
    mov rdx,[r13+PA_DATA]
    mov rsi,[rdx+rax*8]
    call .Lset_title
.Lhas_title:
    cmp dword ptr [r13+PA_LEN],2
    jb .Ladjust_anchors
    mov rax,[r12+C_FIGS]
    cmp dword ptr [rax+PA_LEN],0
    je .Lcheck_title
    mov rax,[rax+PA_DATA]
    mov rax,[rax]
    cmp dword ptr [rax+F_BLOCK],0
    je .Ladjust_anchors
.Lcheck_title:
    mov rax,[r13+PA_DATA]
    mov r14,[rax]
    mov rdi,r14
    mov rsi,[r12+C_TITLE]
    call strcmp@PLT
    test eax,eax
    jz .Ldrop_first
    cmp dword ptr [rbx+M_FIRST],0
    jne .Ladjust_anchors
    mov rdi,r14
    mov esi,1
    call .Lclean
    mov r14,rax
    mov rdi,[r12+C_TITLE]
    mov esi,1
    call .Lclean
    mov r15,rax
    mov rdi,r14
    mov rsi,r15
    call strcmp@PLT
    mov ebx,eax
    mov rdi,r14
    call g_free@PLT
    mov rdi,r15
    call g_free@PLT
    test ebx,ebx
    jnz .Ladjust_anchors
.Ldrop_first:
    mov dword ptr [rsp],1
    mov rdi,r13
    xor esi,esi
    call g_ptr_array_remove_index@PLT
    mov rdi,[r12+C_STYLES]
    mov rcx,[rdi+PA_DATA]
    xor edx,edx
    xor eax,eax
.Lstyle_index:
    cmp eax,[rdi+PA_LEN]
    jae .Lstyle_drop
    mov rsi,[rcx+rax*8]
    inc eax
    cmp dword ptr [rsi+S_BLOCK],0
    jne .Lstyle_dec
    inc edx
    jmp .Lstyle_index
.Lstyle_dec:
    dec dword ptr [rsi+S_BLOCK]
    jmp .Lstyle_index
.Lstyle_drop:
    test edx,edx
    jz .Lfig_indices
    xor esi,esi
    call g_ptr_array_remove_range@PLT
.Lfig_indices:
    mov rdi,[r12+C_FIGS]
    mov rcx,[rdi+PA_DATA]
    xor eax,eax
.Lfig_index:
    cmp eax,[rdi+PA_LEN]
    jae .Ladjust_anchors
    mov rsi,[rcx+rax*8]
    dec dword ptr [rsi+F_BLOCK]
    inc eax
    jmp .Lfig_index
.Ladjust_anchors:
    mov eax,[r13+PA_LEN]
    dec eax
    mov [rsp+4],eax
    mov rdi,[r13+PA_DATA]
    mov rdi,[rdi+rax*8]
    call strlen@PLT
    mov [rsp+8],eax
    mov rdi,[r12+C_ANCHORS]
    lea rsi,[rip+.Ladjust_spot]
    mov rdx,rsp
    call g_hash_table_foreach@PLT
    done 16

.globl epub_chapter
.type epub_chapter,@function
epub_chapter:
    frame MK_SIZE
    mov rbx,rsp
    mov [rbx+M_BOOK],rdi
    mov [rbx+M_COVER],r8
    mov dword ptr [rbx+M_SPACE],0
    mov dword ptr [rbx+M_FIRST],-1
    mov qword ptr [rbx+M_NODES],0
    mov qword ptr [rbx+M_MEDIA],16777216
    mov qword ptr [rbx+M_RAW],16777216
    mov dword ptr [rbx+M_READS],256
    mov r12,rsi
    mov r13,rcx
    mov rdi,rdx
    mov esi,1
    call markup_document
    test rax,rax
    jz .Lchapter_null
    mov [rbx+M_DOC],rax
    mov rdi,r12
    call chapter_new@PLT
    mov [rbx+M_CH],rax
    mov r14,rax
    mov rdi,rbx
    mov rsi,r13
    call .Lset_title
    xor edi,edi
    call g_string_new@PLT
    mov [rbx+M_RUN],rax
    mov rdi,[rbx+M_DOC]
    call xmlDocGetRootElement@PLT
    mov rsi,rax
    mov rdi,rbx
    xor edx,edx
    xor ecx,ecx
    call .Lwalk
    mov rdi,rbx
    call .Lflush
    mov rdi,[rbx+M_RUN]
    mov esi,1
    call g_string_free@PLT
    mov rdi,[rbx+M_DOC]
    call xmlFreeDoc@PLT
    cmp dword ptr [rbx+M_ERR],0
    jne .Lchapter_discard
    mov rax,[r14+C_BLOCKS]
    cmp dword ptr [rax+PA_LEN],0
    je .Lchapter_discard
    mov rdi,rbx
    call .Lfinish
    mov rax,r14
    jmp .Lchapter_return
.Lchapter_discard:
    mov rdi,r14
    call chapter_free@PLT
.Lchapter_null:
    xor eax,eax
.Lchapter_return:
    done MK_SIZE
.size epub_chapter,.-epub_chapter
