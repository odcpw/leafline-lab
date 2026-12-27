/* Memory-only pull cursor for artwork preflight. The parser owns all
 * lexical decisions (including whether an element used the /> spelling).
 * A reader owns one complete DOM; walking it needs no further storage. */
.intel_syntax noprefix

/* Private reader. The current element remains selected while inspecting an
 * attribute. R_EVENT and R_DEPTH always refer to the underlying node. */
.equ R_DOC,        0
.equ R_NODE,       8
.equ R_ATTR,      16                 /* xmlAttr or xmlNs, borrowed */
.equ R_EVENT,     24
.equ R_DEPTH,     28
.equ R_STATE,     32                 /* 0 initial, 1 started, -1 error */
.equ R_NS_ATTR,   36
.equ R_BYTES,     40

/* libxml2 LP64 DOM prefix and node fields. */
.equ X_TYPE,       8
.equ X_NAME,      16
.equ X_CHILD,     24
.equ X_PARENT,    40
.equ X_NEXT,      48
.equ X_NS,        72
.equ X_CONTENT,   80
.equ X_PROPS,     88
.equ X_NSDEF,     96
.equ X_EXTRA,    118                 /* private parser: 1 for /> */
.equ NS_NEXT,      0
.equ NS_HREF,     16
.equ NS_PREFIX,   24

.section .rodata
.Lempty:    .asciz ""
.Ltext:     .asciz "#text"
.Lcdata:    .asciz "#cdata-section"
.Lcomment:  .asciz "#comment"
.Lxmlns:    .asciz "xmlns"
.Lxml_uri:  .asciz "http://www.w3.org/XML/1998/namespace"

.text
.Lnull:
    xor eax, eax
    ret
.Lerror:
    mov eax, -1
    ret

.globl xmlReaderForMemory
.type xmlReaderForMemory,@function
xmlReaderForMemory:
    test rdi, rdi
    jz .Lnull
    cmp esi, 8388608                 /* art.S: ART_BYTES; also rejects <0 */
    ja .Lnull
    push rbx
    /* No recovery, forced entity substitution, external loads or HUGE. */
    and r8d, 0x60                    /* NOERROR | NOWARNING */
    or r8d, 0x800800                 /* NO_XXE | NONET */
    call xmlReadMemory@PLT
    mov rbx, rax
    mov edi, 1
    mov esi, R_BYTES
    call calloc@PLT
    test rax, rax
    jz .Lno_reader
    /* Just like the pull API, expose a parse failure on the first Read. */
    mov [rax+R_DOC], rbx
    pop rbx
    ret
.Lno_reader:
    mov rdi, rbx
    call xmlFreeDoc@PLT
    pop rbx
    jmp .Lnull
.size xmlReaderForMemory,.-xmlReaderForMemory

.globl xmlFreeTextReader
.type xmlFreeTextReader,@function
xmlFreeTextReader:
    test rdi, rdi
    jz .Lfree_done
    push rdi
    mov rdi, [rdi+R_DOC]
    call xmlFreeDoc@PLT
    pop rdi
    jmp free@PLT
.Lfree_done:
    ret
.size xmlFreeTextReader,.-xmlFreeTextReader

/* Advance one event. Descend only through elements, never through a DTD
 * or an entity reference. With no sibling, emit the parent closing event;
 * on the next Read continue after that parent. */
.globl xmlTextReaderRead
.type xmlTextReaderRead,@function
xmlTextReaderRead:
    test rdi, rdi
    jz .Lerror
    mov eax, [rdi+R_STATE]
    test eax, eax
    js .Lerror
    jz .Lfirst
    mov qword ptr [rdi+R_ATTR], 0
    mov rdx, [rdi+R_NODE]
    test rdx, rdx
    jz .Lnull                        /* already at EOF */
    cmp dword ptr [rdi+R_EVENT], 1
    jne .Lafter
    mov rcx, [rdx+X_CHILD]
    test rcx, rcx
    jnz .Ldescend
    cmp word ptr [rdx+X_EXTRA], 1
    jne .Lend_element                /* <x></x> rather than <x/> */
.Lafter:
    mov rcx, [rdx+X_NEXT]
    test rcx, rcx
    jnz .Lvisit
    mov rdx, [rdx+X_PARENT]
    cmp rdx, [rdi+R_DOC]
    je .Leof
    test rdx, rdx
    jz .Lbroken
    sub dword ptr [rdi+R_DEPTH], 1
    jb .Lbroken
.Lend_element:
    mov ecx, 15
    jmp .Lemit
.Lfirst:
    mov rdx, [rdi+R_DOC]
    test rdx, rdx
    jz .Lbroken
    mov rcx, [rdx+X_CHILD]
    test rcx, rcx
    jz .Lbroken
    mov dword ptr [rdi+R_STATE], 1
    jmp .Lvisit
.Ldescend:
    inc dword ptr [rdi+R_DEPTH]
.Lvisit:
    mov rdx, rcx
    mov ecx, [rdx+X_TYPE]
    cmp ecx, 1                       /* element */
    je .Lemit
    cmp ecx, 3                       /* text */
    je .Lclassify_text
    cmp ecx, 4                       /* CDATA */
    je .Lemit
    cmp ecx, 5                       /* entity reference */
    je .Lemit
    cmp ecx, 7                       /* PI */
    je .Lemit
    cmp ecx, 8                       /* comment */
    je .Lemit
    cmp ecx, 14                      /* DOM DTD -> reader DOCUMENT_TYPE */
    jne .Lbroken
    mov ecx, 10
    jmp .Lemit
.Lclassify_text:
    mov rsi, [rdx+X_CONTENT]
    test rsi, rsi
    jz .Lblank
.Lspace:
    movzx eax, byte ptr [rsi]
    inc rsi
    test eax, eax
    jz .Lblank
    cmp eax, 32
    je .Lspace
    cmp eax, 13
    je .Lspace
    sub eax, 9
    cmp eax, 1
    jbe .Lspace
    jmp .Lemit
.Lblank:
    mov ecx, 14                      /* SIGNIFICANT_WHITESPACE */
.Lemit:
    mov [rdi+R_EVENT], ecx
    mov [rdi+R_NODE], rdx
    mov eax, 1
    ret
.Lbroken:
    mov dword ptr [rdi+R_STATE], -1
.Leof:
    mov qword ptr [rdi+R_NODE], 0
    mov qword ptr [rdi+R_EVENT], 0   /* also depth */
    mov eax, [rdi+R_STATE]
    sar eax, 31
    ret
.size xmlTextReaderRead,.-xmlTextReaderRead

.globl xmlTextReaderNodeType
.type xmlTextReaderNodeType,@function
xmlTextReaderNodeType:
    test rdi, rdi
    jz .Lerror
    mov eax, 2
    cmp qword ptr [rdi+R_ATTR], 0
    jne .Ltype_ret
    mov eax, [rdi+R_EVENT]
.Ltype_ret:
    ret
.size xmlTextReaderNodeType,.-xmlTextReaderNodeType

.globl xmlTextReaderDepth
.type xmlTextReaderDepth,@function
xmlTextReaderDepth:
    test rdi, rdi
    jz .Lerror
    mov eax, [rdi+R_DEPTH]
    cmp qword ptr [rdi+R_ATTR], 1
    sbb eax, -1                      /* add 1 iff attribute != NULL */
    ret
.size xmlTextReaderDepth,.-xmlTextReaderDepth

/* The reserved xml prefix is implicit in the reader API, even if a
 * document spells out the binding and the DOM retained it in nsDef.
 * Skip it consistently for counting, enumeration and xmlns lookup. */
.macro visible_decl reg
.Linspect\@:
    test \reg, \reg
    jz .Lvisible\@
    mov rsi, [\reg+NS_PREFIX]
    test rsi, rsi
    jz .Lvisible\@
    cmp byte ptr [rsi], 'x'
    jne .Lvisible\@
    cmp byte ptr [rsi+1], 'm'
    jne .Lvisible\@
    cmp byte ptr [rsi+2], 'l'
    jne .Lvisible\@
    cmp byte ptr [rsi+3], 0
    jne .Lvisible\@
    mov \reg, [\reg+NS_NEXT]
    jmp .Linspect\@
.Lvisible\@:
.endm

.globl xmlTextReaderAttributeCount
.type xmlTextReaderAttributeCount,@function
xmlTextReaderAttributeCount:
    test rdi, rdi
    jz .Lerror
    xor eax, eax
    cmp dword ptr [rdi+R_EVENT], 1
    jne .Lcount_ret
    cmp qword ptr [rdi+R_ATTR], 0
    jne .Lcount_ret
    mov rdx, [rdi+R_NODE]
    mov rcx, [rdx+X_NSDEF]
.Lcount_ns:
    visible_decl rcx
    test rcx, rcx
    jz .Lcount_props
    inc eax
    mov rcx, [rcx+NS_NEXT]
    jmp .Lcount_ns
.Lcount_props:
    mov rcx, [rdx+X_PROPS]
.Lcount_loop:
    test rcx, rcx
    jz .Lcount_ret
    inc eax
    mov rcx, [rcx+X_NEXT]
    jmp .Lcount_loop
.Lcount_ret:
    ret
.size xmlTextReaderAttributeCount,.-xmlTextReaderAttributeCount

/* Namespace declarations precede ordinary attributes. Retain the last
 * selection on exhaustion. Read() drops it and advances from the element. */
.globl xmlTextReaderMoveToNextAttribute
.type xmlTextReaderMoveToNextAttribute,@function
xmlTextReaderMoveToNextAttribute:
    test rdi, rdi
    jz .Lerror
    cmp dword ptr [rdi+R_STATE], 0
    jl .Lerror
    mov rdx, [rdi+R_NODE]
    test rdx, rdx
    jz .Lerror
    cmp dword ptr [rdx+X_TYPE], 1
    jne .Lnull
    mov rcx, [rdi+R_ATTR]
    test rcx, rcx
    jz .Lfirst_decl
    cmp dword ptr [rdi+R_NS_ATTR], 0
    je .Lnext_prop
    mov rcx, [rcx+NS_NEXT]
    jmp .Ldecl_or_prop
.Lfirst_decl:
    mov rcx, [rdx+X_NSDEF]
.Ldecl_or_prop:
    visible_decl rcx
    mov eax, 1
    test rcx, rcx
    jnz .Lselect_attr
    mov rcx, [rdx+X_PROPS]
    jmp .Lmaybe_prop
.Lnext_prop:
    mov rcx, [rcx+X_NEXT]
.Lmaybe_prop:
    xor eax, eax
    test rcx, rcx
    jz .Lmove_ret
.Lselect_attr:
    mov [rdi+R_NS_ATTR], eax
    mov [rdi+R_ATTR], rcx
    mov eax, 1
.Lmove_ret:
    ret
.size xmlTextReaderMoveToNextAttribute,.-xmlTextReaderMoveToNextAttribute

.globl xmlTextReaderConstLocalName
.type xmlTextReaderConstLocalName,@function
xmlTextReaderConstLocalName:
    test rdi, rdi
    jz .Lnull
    mov rdx, [rdi+R_ATTR]
    test rdx, rdx
    jz .Lnode_name
    cmp dword ptr [rdi+R_NS_ATTR], 0
    je .Llocal_name
    mov rax, [rdx+NS_PREFIX]
    lea rcx, [rip+.Lxmlns]
    test rax, rax
    cmovz rax, rcx
    ret
.Lnode_name:
    mov rdx, [rdi+R_NODE]
    test rdx, rdx
    jz .Lnull
    mov ecx, [rdx+X_TYPE]
    lea rax, [rip+.Ltext]
    cmp ecx, 3
    je .Lname_ret
    lea rax, [rip+.Lcdata]
    cmp ecx, 4
    je .Lname_ret
    lea rax, [rip+.Lcomment]
    cmp ecx, 8
    je .Lname_ret
    cmp ecx, 1
    je .Llocal_name
    mov rax, [rdx+X_NAME]            /* DTD, PI target, entity */
    ret
.Llocal_name:
    mov rax, [rdx+X_NAME]
    test rax, rax
    jz .Lname_ret
    cmp qword ptr [rdx+X_NS], 0
    jne .Lname_ret
    /* A publisher's unbound prefix remains in the DOM name. Do not let
     * it hide e.g. href, base, style or include from art.S preflight. */
    mov rcx, rax
.Lskip_prefix:
    mov dl, [rcx]
    inc rcx
    cmp dl, ':'
    cmove rax, rcx
    test dl, dl
    jnz .Lskip_prefix
.Lname_ret:
    ret
.size xmlTextReaderConstLocalName,.-xmlTextReaderConstLocalName

/* A private DOM property has a single decoded text child. Never silently
 * present a truncated attribute if given a split/entity-backed value. */
.type .Lprop_text,@function
.Lprop_text:
    mov rdx, [rdx+X_CHILD]
    lea rax, [rip+.Lempty]
    test rdx, rdx
    jz .Lprop_ret
    cmp dword ptr [rdx+X_TYPE], 3
    jne .Lnull
    cmp qword ptr [rdx+X_NEXT], 0
    jne .Lnull
    mov rcx, [rdx+X_CONTENT]
    test rcx, rcx
    cmovnz rax, rcx
.Lprop_ret:
    ret
.size .Lprop_text,.-.Lprop_text

.globl xmlTextReaderConstValue
.type xmlTextReaderConstValue,@function
xmlTextReaderConstValue:
    test rdi, rdi
    jz .Lnull
    mov rdx, [rdi+R_ATTR]
    test rdx, rdx
    jz .Lnode_value
    cmp dword ptr [rdi+R_NS_ATTR], 0
    je .Lprop_text
    mov rax, [rdx+NS_HREF]
    ret
.Lnode_value:
    mov rdx, [rdi+R_NODE]
    test rdx, rdx
    jz .Lnull
    mov ecx, [rdx+X_TYPE]
    sub ecx, 3
    cmp ecx, 1                       /* text or CDATA */
    jbe .Lcontent
    sub ecx, 4
    cmp ecx, 1                       /* PI or comment */
    ja .Lnull
.Lcontent:
    mov rax, [rdx+X_CONTENT]
    ret
.size xmlTextReaderConstValue,.-xmlTextReaderConstValue

/* Lookup a namespace declared *on this element*. rsi is an unterminated
 * prefix span, rdx its length; length zero selects the default declaration. */
.type .Ldecl,@function
.Ldecl:
    push rbx
    push r12
    push r13
    mov rbx, [rdi+X_NSDEF]
    mov r12, rsi
    mov r13, rdx
.Ldecl_loop:
    visible_decl rbx
    test rbx, rbx
    jz .Ldecl_ret
    mov rdi, [rbx+NS_PREFIX]
    test rdi, rdi
    jnz .Lprefixed_decl
    test r13, r13
    jz .Ldecl_ret
    jmp .Ldecl_next
.Lprefixed_decl:
    test r13, r13
    jz .Ldecl_next
    mov rsi, r12
    mov rdx, r13
    call strncmp@PLT
    test eax, eax
    jnz .Ldecl_next
    mov rcx, [rbx+NS_PREFIX]
    cmp byte ptr [rcx+r13], 0
    je .Ldecl_ret
.Ldecl_next:
    mov rbx, [rbx+NS_NEXT]
    jmp .Ldecl_loop
.Ldecl_ret:
    mov rax, rbx
    pop r13
    pop r12
    pop rbx
    ret
.size .Ldecl,.-.Ldecl

/* GetAttribute takes a QName, not merely a local name. Resolve the query
 * in element scope and compare by URI so aliases and shadowing work. An
 * unqualified query never borrows the element's default namespace. */
.globl xmlTextReaderGetAttribute
.type xmlTextReaderGetAttribute,@function
xmlTextReaderGetAttribute:
    test rdi, rdi
    jz .Lnull
    test rsi, rsi
    jz .Lnull
    cmp qword ptr [rdi+R_ATTR], 0
    jne .Lnull
    mov rax, [rdi+R_NODE]
    test rax, rax
    jz .Lnull
    cmp dword ptr [rax+X_TYPE], 1
    jne .Lnull
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r15, rdi
    mov rbx, rax
    mov r12, rsi                     /* name */
    xor r13d, r13d                   /* required URI or NULL */
    mov rdi, rsi
    mov esi, ':'
    call strchr@PLT
    test rax, rax
    jnz .Lqualified
    mov rdi, r12
    lea rsi, [rip+.Lxmlns]
    call strcmp@PLT
    test eax, eax
    jnz .Lfind_prop
    xor edx, edx                     /* default xmlns */
    jmp .Lget_decl
.Lqualified:
    mov r14, rax
    sub r14, r12                     /* prefix length */
    jz .Lmissing
    cmp byte ptr [rax+1], 0
    je .Lmissing
    cmp r14, 5
    jne .Lcheck_xml
    cmp dword ptr [r12], 0x6e6c6d78  /* xmln */
    jne .Lresolve
    cmp byte ptr [r12+4], 's'
    jne .Lresolve
    add r12, 6                       /* xmlns:prefix */
    mov rdi, r12
    call strlen@PLT
    mov rdx, rax
.Lget_decl:
    mov rdi, rbx
    mov rsi, r12
    call .Ldecl
    test rax, rax
    jz .Lmissing
    mov rax, [rax+NS_HREF]
    jmp .Lduplicate
.Lcheck_xml:
    cmp r14, 3
    jne .Lresolve
    cmp dword ptr [r12], 0x3a6c6d78  /* xml: */
    jne .Lresolve
    lea r13, [rip+.Lxml_uri]
    jmp .Lresolved
.Lresolve:
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r14
    call .Ldecl
    test rax, rax
    jnz .Lbinding
    mov rbx, [rbx+X_PARENT]
    test rbx, rbx
    jz .Lmissing
    cmp dword ptr [rbx+X_TYPE], 1
    je .Lresolve
    jmp .Lmissing
.Lbinding:
    mov r13, [rax+NS_HREF]
    test r13, r13
    jz .Lmissing
.Lresolved:
    lea r12, [r12+r14+1]
.Lfind_prop:
    mov rbx, [r15+R_NODE]
    mov rbx, [rbx+X_PROPS]
.Lfind_loop:
    test rbx, rbx
    jz .Lmissing
    mov rdi, [rbx+X_NAME]
    test rdi, rdi
    jz .Lfind_next
    mov rsi, r12
    call strcmp@PLT
    test eax, eax
    jnz .Lfind_next
    mov rdi, [rbx+X_NS]
    test r13, r13
    jnz .Lcheck_uri
    test rdi, rdi
    jz .Lfound
    jmp .Lfind_next
.Lcheck_uri:
    test rdi, rdi
    jz .Lfind_next
    mov rdi, [rdi+NS_HREF]
    test rdi, rdi
    jz .Lfind_next
    mov rsi, r13
    call strcmp@PLT
    test eax, eax
    jz .Lfound
.Lfind_next:
    mov rbx, [rbx+X_NEXT]
    jmp .Lfind_loop
.Lfound:
    mov rdx, rbx
    call .Lprop_text
.Lduplicate:
    test rax, rax
    jz .Lget_failed
    mov rdi, rax
    call strdup@PLT
    test rax, rax
    jnz .Lget_ret
.Lget_failed:
    mov dword ptr [r15+R_STATE], -1
.Lmissing:
    xor eax, eax
.Lget_ret:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size xmlTextReaderGetAttribute,.-xmlTextReaderGetAttribute

/* ReadString never advances the cursor. The DOM content operation joins
 * descendant text and CDATA in order without comments or processing
 * instructions. An element without any children instead returns NULL. */
.globl xmlTextReaderReadString
.type xmlTextReaderReadString,@function
xmlTextReaderReadString:
    test rdi, rdi
    jz .Lnull
    cmp qword ptr [rdi+R_ATTR], 0
    jne .Lnull
    mov rdx, [rdi+R_NODE]
    test rdx, rdx
    jz .Lnull
    cmp dword ptr [rdi+R_EVENT], 1
    jne .Lstring_data
    cmp qword ptr [rdx+X_CHILD], 0
    je .Lnull
    jmp .Lget_string
.Lstring_data:
    mov ecx, [rdx+X_TYPE]
    sub ecx, 3
    cmp ecx, 1
    ja .Lnull
.Lget_string:
    push rdi
    mov rdi, rdx
    call xmlNodeGetContent@PLT
    pop rdi
    test rax, rax
    jnz .Lstring_ret
    /* Do not allow allocation failure to silently skip a style check. */
    mov dword ptr [rdi+R_STATE], -1
.Lstring_ret:
    ret
.size xmlTextReaderReadString,.-xmlTextReaderReadString

.section .note.GNU-stack,"",@progbits
