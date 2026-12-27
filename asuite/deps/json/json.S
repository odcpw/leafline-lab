/* json-c writer ABI used by inspect_book.  Values are private: a successful
 * add transfers the caller's reference.  There is no get in this interface,
 * so every owned value has a unique parent.  Parent + slot are a return path
 * for both the writer and destructor; neither recurses on input nesting. */
.intel_syntax noprefix

.equ J_INT,    3
.equ J_OBJECT, 4
.equ J_ARRAY,  5
.equ J_STRING, 6

.equ KIND,     0                   /* u32 */
.equ REFS,     4                   /* u32 */
.equ CACHE,    8                   /* this node's own serialized string */
.equ SPACE,   16                   /* cache allocation, including NUL */
.equ PARENT,  24
.equ SLOT,    32                   /* byte offset in parent's vector */
.equ DATA,    40                   /* i32, inline C string, or vector used bytes */
.equ ITEMS,   48                   /* container only */
.equ CAP,     56                   /* vector allocated bytes */
.equ HEADER,  64                   /* size of container */
.equ KEY,      0                   /* vector entries, key = NULL in arrays */
.equ VALUE,    8                   /* value = NULL represents JSON null */
.equ ENTRY,   16

.equ SPACED,   1
.equ PRETTY,   2
.equ TABS,     8
.equ NOSLASH, 16
.equ COLOR,   32
.equ OUT_MAX, 0x7ffffffe           /* fit json-c's signed printbuf incl. NUL */

.section .rodata
.Lnull:  .asciz "null"
.Lhex:   .ascii "0123456789abcdef"
/* Indexed by the raw C0 byte. Zero means use the six-byte Unicode escape. */
.Lshort:
    .zero 8
    .ascii "btn"
    .byte 0
    .ascii "fr"
    .zero 18

.text
/* Allocate rdi bytes, initialize the common prefix for kind esi. */
.Lnew:
    push rsi
    call malloc@PLT
    pop rsi
    test rax, rax
    jz .Lnew_ret
    mov [rax+KIND], esi
    mov dword ptr [rax+REFS], 1
    pxor xmm0, xmm0
    movdqu [rax+CACHE], xmm0
    movdqu [rax+PARENT], xmm0
.Lnew_ret:
    ret

.globl json_object_new_int
.type json_object_new_int,@function
json_object_new_int:
    push rdi
    mov edi, DATA+4
    mov esi, J_INT
    call .Lnew
    pop rdi
    test rax, rax
    jz .Lint_ret
    mov [rax+DATA], edi
.Lint_ret:
    ret
.size json_object_new_int,.-json_object_new_int

.globl json_object_new_object
.type json_object_new_object,@function
json_object_new_object:
    mov esi, J_OBJECT
    jmp .Lcontainer
.size json_object_new_object,.-json_object_new_object

.globl json_object_new_array
.type json_object_new_array,@function
json_object_new_array:
    mov esi, J_ARRAY
.Lcontainer:
    sub rsp, 8
    mov edi, HEADER
    call .Lnew
    add rsp, 8
    test rax, rax
    jz .Lcontainer_ret
    mov qword ptr [rax+DATA], 0
    mov qword ptr [rax+ITEMS], 0
    mov qword ptr [rax+CAP], 0
.Lcontainer_ret:
    ret
.size json_object_new_array,.-json_object_new_array

.globl json_object_new_string
.type json_object_new_string,@function
json_object_new_string:
    test rdi, rdi
    jz .Lno_string
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    call strlen@PLT
    cmp rax, OUT_MAX
    ja .Lstring_fail
    lea r12, [rax+1]
    lea rdi, [r12+DATA]
    mov esi, J_STRING
    call .Lnew
    test rax, rax
    jz .Lstring_ret
    lea rdi, [rax+DATA]
    mov rsi, rbx
    mov rcx, r12
    rep movsb
    jmp .Lstring_ret
.Lstring_fail:
    xor eax, eax
.Lstring_ret:
    add rsp, 8
    pop r12
    pop rbx
    ret
.Lno_string:
    xor eax, eax
    ret
.size json_object_new_string,.-json_object_new_string

.globl json_object_array_add
.type json_object_array_add,@function
json_object_array_add:
    mov rdx, rsi
    xor esi, esi
    mov ecx, J_ARRAY
    jmp .Ladd
.size json_object_array_add,.-json_object_array_add

.globl json_object_object_add
.type json_object_object_add,@function
json_object_object_add:
    test rsi, rsi
    jz .Lbad_add
    mov ecx, J_OBJECT
.Ladd:
    test rdi, rdi
    jz .Lbad_add
    cmp [rdi+KIND], ecx
    jne .Lbad_add
    test rdx, rdx
    jz .Ladd_ok
    cmp qword ptr [rdx+PARENT], 0   /* no second transfer or ownership loops */
    jne .Lbad_add
    cmp rdx, rdi
    je .Lbad_add
    mov eax, [rdx+KIND]
    sub eax, J_OBJECT
    cmp eax, J_ARRAY-J_OBJECT
    ja .Ladd_ok                     /* scalar */
    cmp qword ptr [rdx+DATA], 0
    je .Ladd_ok                     /* empty container can't be an ancestor */
    mov rax, [rdi+PARENT]
.Lancestor:
    test rax, rax
    jz .Ladd_ok
    cmp rax, rdx
    je .Lbad_add
    mov rax, [rax+PARENT]
    jmp .Lancestor
.Lbad_add:
    mov eax, -1
    ret

.Ladd_ok:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, [rbx+ITEMS]
    mov r15, [rbx+DATA]
    test r12, r12
    jz .Lappend
    /* The reader's objects are small, fixed sets of fields. Search the
     * insertion-order vector in place so replacement never changes order. */
    xor r15d, r15d
.Lfind:
    cmp r15, [rbx+DATA]
    je .Lappend
    mov rdi, [r14+r15+KEY]
    mov rsi, r12
    call strcmp@PLT
    test eax, eax
    jz .Lreplace
    add r15, ENTRY
    jmp .Lfind
.Lreplace:
    mov rdi, [r14+r15+VALUE]
    test rdi, rdi
    jz .Lattach
    mov qword ptr [rdi+PARENT], 0
    call .Lput
    jmp .Lattach
.Lappend:
    cmp r15, [rbx+CAP]
    jb .Lkey
    mov rsi, r15
    add rsi, rsi
    jo .Ladd_error
    jnz .Lgrow
    mov esi, 8*ENTRY
.Lgrow:
    mov rdi, r14
    mov r14, rsi
    call realloc@PLT
    test rax, rax
    jz .Ladd_error
    mov [rbx+CAP], r14
    mov [rbx+ITEMS], rax
    mov r14, rax
.Lkey:
    test r12, r12
    jz .Linsert
    mov rdi, r12
    call strdup@PLT
    test rax, rax
    jz .Ladd_error
    mov r12, rax
.Linsert:
    mov [r14+r15+KEY], r12
    add qword ptr [rbx+DATA], ENTRY
.Lattach:
    mov [r14+r15+VALUE], r13
    test r13, r13
    jz .Ladded
    mov [r13+PARENT], rbx
    mov [r13+SLOT], r15
.Ladded:
    xor eax, eax
    jmp .Ladd_ret
.Ladd_error:
    mov eax, -1
.Ladd_ret:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size json_object_object_add,.-json_object_object_add

/* Once a node's last reference is dropped, pop entries in reverse order.
 * A child being destroyed retains its parent link until just before free. */
.globl json_object_put
.type json_object_put,@function
json_object_put:
.Lput:
    xor eax, eax
    test rdi, rdi
    jz .Lput_ret
    cmp qword ptr [rdi+PARENT], 0
    jne .Lput_ret                   /* borrowed, not caller-owned */
    lock sub dword ptr [rdi+REFS], 1
    jnz .Lput_ret
    push rbx
    push r12
    push r13
    mov rbx, rdi
    /* json-c 0.19 reports 1 for a released nonempty container; it reports
     * 0 even on final release of scalars and empty containers. */
    xor r13d, r13d
.Ldrop:
    mov eax, [rbx+KIND]
    sub eax, J_OBJECT
    cmp eax, J_ARRAY-J_OBJECT
    ja .Ldrop_cache
.Lpop_entry:
    mov r12, [rbx+DATA]
    test r12, r12
    jz .Ldrop_vector
    mov r13d, 1
    sub r12, ENTRY
    mov [rbx+DATA], r12
    add r12, [rbx+ITEMS]
    mov rdi, [r12+KEY]
    test rdi, rdi
    jz .Ldrop_value
    call free@PLT
.Ldrop_value:
    mov r12, [r12+VALUE]
    test r12, r12
    jz .Lpop_entry
    lock sub dword ptr [r12+REFS], 1
    jz .Ldrop_child
    mov qword ptr [r12+PARENT], 0
    jmp .Lpop_entry
.Ldrop_child:
    mov rbx, r12
    jmp .Ldrop
.Ldrop_vector:
    mov rdi, [rbx+ITEMS]
    call free@PLT
.Ldrop_cache:
    mov rdi, [rbx+CACHE]
    test rdi, rdi
    jz .Ldrop_node
    call free@PLT
.Ldrop_node:
    mov r12, [rbx+PARENT]
    mov rdi, rbx
    call free@PLT
    mov rbx, r12
    test rbx, rbx
    jnz .Lpop_entry
    mov eax, r13d
    pop r13
    pop r12
    pop rbx
.Lput_ret:
    ret
.size json_object_put,.-json_object_put

/* Same traversal first measures and then writes into an exact-size cache.
 * The tree is read-only in both passes. r8 = buffer (NULL to count),
 * r15 = bytes so far, r13d = flags, r14 = indentation depth. */
.macro emit8 src
    test r8, r8
    jz .Lskip\@
    mov byte ptr [r8+r15], \src
.Lskip\@:
    inc r15
.endm
.macro emit32 src
    test r8, r8
    jz .Lskip\@
    mov dword ptr [r8+r15], \src
.Lskip\@:
    add r15, 4
.endm
/* ESC [ 0 ; 3 x m  ... ESC [ 0 m */
.macro color_on digit
    test r13b, COLOR
    jz .Lplain\@
    test r8, r8
    jz .Lcount\@
    mov dword ptr [r8+r15], 0x3b305b1b
    mov byte ptr [r8+r15+4], 51
    mov byte ptr [r8+r15+5], \digit
    mov byte ptr [r8+r15+6], 109
.Lcount\@:
    add r15, 7
.Lplain\@:
.endm
.macro color_off
    test r13b, COLOR
    jz .Lplain\@
    emit32 0x6d305b1b
.Lplain\@:
.endm

.globl json_object_to_json_string_ext
.type json_object_to_json_string_ext,@function
json_object_to_json_string_ext:
    test rdi, rdi
    jnz .Lnonnull
    lea rax, [rip+.Lnull]           /* even COLOR leaves a top-level null bare */
    ret
.Lnonnull:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov rbp, rdi                    /* subtree root, possibly itself owned */
    mov r13d, esi
    xor r8d, r8d
.Lpass:
    mov rbx, rbp                    /* current node */
    xor r14d, r14d
    xor r15d, r15d
.Lenter:
    cmp r15, OUT_MAX
    ja .Lwrite_error
    mov eax, [rbx+KIND]
    cmp eax, J_STRING
    je .Lstring_value
    cmp eax, J_INT
    je .Lint_value
    cmp eax, J_ARRAY
    je .Lopen_array
    cmp eax, J_OBJECT
    jne .Lwrite_error
    emit8 123                       /* { */
    jmp .Lopened
.Lopen_array:
    emit8 91                        /* [ */
.Lopened:
    cmp qword ptr [rbx+DATA], 0
    je .Lempty
    inc r14
    xor r12d, r12d                  /* entry byte offset */
.Lentry:
    call .Lgap
    mov rax, [rbx+ITEMS]
    mov rsi, [rax+r12+KEY]
    test rsi, rsi
    jz .Lvalue
    mov dl, 52                      /* color: key (blue) */
    call .Lquoted
    emit8 58                        /* : */
    test r13b, SPACED
    jz .Lvalue
    emit8 32
.Lvalue:
    mov rax, [rbx+ITEMS]
    mov rax, [rax+r12+VALUE]
    test rax, rax
    jz .Lnull_value
    mov rbx, rax
    jmp .Lenter
.Lnull_value:
    color_on 53                     /* magenta */
    emit32 0x6c6c756e               /* null */
    color_off
    jmp .Ladvance
.Lstring_value:
    lea rsi, [rbx+DATA]
    mov dl, 50                      /* color: string (green) */
    call .Lquoted
    jmp .Ldone
.Lint_value:
    mov eax, [rbx+DATA]
    call .Ldecimal
.Ldone:
    cmp rbx, rbp
    je .Lcomplete
    mov r12, [rbx+SLOT]
    mov rbx, [rbx+PARENT]
.Ladvance:
    cmp r15, OUT_MAX
    ja .Lwrite_error
    add r12, ENTRY
    cmp r12, [rbx+DATA]
    je .Llast
    emit8 44                        /* , */
    jmp .Lentry
.Llast:
    dec r14
    call .Lgap
    jmp .Lclose
.Lempty:
    test r13b, PRETTY
    jnz .Lclose                     /* pretty keeps [] and {} together */
    call .Lgap
.Lclose:
    mov al, 93                      /* ] */
    cmp dword ptr [rbx+KIND], J_ARRAY
    je .Lclosing
    mov al, 125                     /* } */
.Lclosing:
    emit8 al
    jmp .Ldone
.Lcomplete:
    cmp r15, OUT_MAX
    ja .Lwrite_error
    test r8, r8
    jnz .Lterminate
    inc r15
    cmp r15, [rbp+SPACE]
    jbe .Lcached
    mov rdi, [rbp+CACHE]
    mov rsi, r15
    call realloc@PLT
    test rax, rax
    jz .Lwrite_error
    mov [rbp+CACHE], rax
    mov [rbp+SPACE], r15
.Lcached:
    mov r8, [rbp+CACHE]
    jmp .Lpass
.Lterminate:
    mov byte ptr [r8+r15], 0
    mov rax, r8
    jmp .Lwrite_ret
.Lwrite_error:
    xor eax, eax
.Lwrite_ret:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.size json_object_to_json_string_ext,.-json_object_to_json_string_ext

/* Between members and before closing: pretty takes priority over spaced.
 * PRETTY_TAB selects the indent unit only when PRETTY itself is set. */
.Lgap:
    test r13b, PRETTY
    jnz .Lpretty
    test r13b, SPACED
    jz .Lgap_ret
    emit8 32
.Lgap_ret:
    ret
.Lpretty:
    emit8 10
    mov rcx, r14
    mov al, 9
    test r13b, TABS
    jnz .Lindent
    add rcx, rcx
    mov al, 32
.Lindent:
    lea rdi, [r8+r15]
    add r15, rcx
    test r8, r8
    jz .Lgap_ret
    rep stosb
    ret

/* eax = signed int. Convert unsigned magnitude (also handles INT_MIN),
 * backwards in the leaf red zone. No locale-dependent formatting. */
.Ldecimal:
    test eax, eax
    jns .Lunsigned
    emit8 45
    neg eax
.Lunsigned:
    mov rsi, rsp
    mov ecx, 10
.Ldigit:
    xor edx, edx
    div ecx
    add dl, 48
    dec rsi
    mov [rsi], dl
    test eax, eax
    jnz .Ldigit
    mov rcx, rsp
    sub rcx, rsi
    lea rdi, [r8+r15]
    add r15, rcx
    test r8, r8
    jz .Ldecimal_ret
    rep movsb
.Ldecimal_ret:
    ret

/* rsi = key or string, dl = ANSI foreground digit. Leave all bytes >= 0x80
 * untouched, including UTF-8. Only inspect one byte at a time up to NUL. */
.Lquoted:
    color_on dl
    emit8 34
    lea r9, [rip+.Lshort]
    lea r10, [rip+.Lhex]
.Lread_byte:
    movzx eax, byte ptr [rsi]
    inc rsi
    test eax, eax
    jz .Lend_quote
    cmp al, 32
    jb .Lcontrol
    cmp al, 34
    je .Lescape
    cmp al, 92
    je .Lescape
    cmp al, 47
    jne .Lraw
    test r13b, NOSLASH
    jz .Lescape
.Lraw:
    emit8 al
    jmp .Lread_byte
.Lcontrol:
    movzx edx, byte ptr [r9+rax]
    test edx, edx
    jz .Lunicode
    mov eax, edx
.Lescape:
    emit8 92
    emit8 al
    jmp .Lread_byte
.Lunicode:
    mov edx, eax
    shr edx, 4
    and eax, 15
    mov dl, [r10+rdx]
    mov al, [r10+rax]
    emit32 0x3030755c               /* backslash u 0 0 */
    emit8 dl
    emit8 al
    jmp .Lread_byte
.Lend_quote:
    emit8 34
    color_off
    ret

.section .note.GNU-stack,"",@progbits
