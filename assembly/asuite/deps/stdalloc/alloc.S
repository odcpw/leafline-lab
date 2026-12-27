/* Linux x86-64 private reader heap. No brk or thread-library calls.
   Each bin owns a doubly linked list of slabs with free space. Full slabs
   only need to be reachable from their objects. One empty slab per bin is
   kept hot; other empty slabs and all dedicated maps go back to the kernel.

   Relative to a 16-byte aligned result p:
      p-16   slab address | cache offset (zero word for dedicated maps)
      p-8    exact requested length (next reusable slot while free)
   The live count pins the slab and its immutable bin pointer. All changes
   to the shared slab lists, live counts and shared slots are under that
   bin's lock. A lane's slots count as live until returned to the slab. */
.intel_syntax noprefix

.equ B_LOCK,    0
.equ B_CAP,     4
.equ B_HEAD,    8
.equ B_BYTES,  16
.equ B_SLOTS,  20
.equ B_CACHE,  24

.equ S_BIN,     0
.equ S_FREE,    8
.equ S_BUMP,   16
.equ S_LIVE,   24
.equ S_PREV,   32
.equ S_NEXT,   40
.equ SLAB,     48
.equ HEADER,   16
.equ LIMIT,    65536

/* A cache line per bin. Slabs are page multiples, at least 36 KiB and
   large enough for four slots. Their unused slots aren't faulted in. */
.macro bin cap
    .set .Lstride, (\cap)+HEADER
    .set .Lbytes, (SLAB+4*.Lstride+4095) & -4096
    .if .Lbytes < 36864
      .set .Lbytes, 36864
    .endif
    .long 0, (\cap)
    .quad 0
    .long .Lbytes, (.Lbytes-SLAB)/.Lstride
    .if (\cap) <= 8192
      .long (. - .Lbins - B_CACHE) / 8 + 8    /* byte offset into lane */
    .else
      .long 0
    .endif
    .zero 36
.endm
.data
.p2align 6
.Lbins:
.irp cap,16,32,48,64,80,96,112,128
    bin \cap
.endr
.irp step,32,64,128,256,512,1024,2048,4096,8192
    bin 5*\step
    bin 6*\step
    bin 7*\step
    bin 8*\step
.endr

/* Bounded lookaside lanes for the 32 smallest bins. Each has a permanent
   owner, identified by the TLS self pointer (unique among live threads),
   and a private LIFO per bin. If a new thread reuses the same TCB address
   after exit it safely inherits that cache; collisions bypass the cache.
   Each LIFO holds slots from ONE slab only. At worst 16*32 slabs pinned,
   irrespective of thread churn. Never dereference old thread pointers. */
.bss
.p2align 6
.Llanes:
    .zero 16 * 512

.text
/* Use 8 MiB regions as hints, not proof of identity. */
.macro lane
    mov rcx,qword ptr fs:0
    mov r8d,ecx
    shr r8d,14
    and r8d,0x1e00
    lea r9,[rip+.Llanes]
    add r8,r9
    cmp [r8],rcx
.endm

/* No syscalls or loops in the critical section. xchg takes the lock;
   aligned stores release it (x86 TSO). Only contenders spin/yield. */
.macro take
    mov eax,1
    xchg [rdx+B_LOCK],eax
    test eax,eax
    jz .Lgot\@
    sub rsp,8
    call .Lwait
    add rsp,8
.Lgot\@:
.endm
.macro drop
    mov dword ptr [rdx+B_LOCK],0
.endm

/* rdx bin; rsi newly nonfull slab. */
.macro prepend
    mov rcx,[rdx+B_HEAD]
    mov [rsi+S_NEXT],rcx
    mov qword ptr [rsi+S_PREV],0
    mov [rdx+B_HEAD],rsi
    test rcx,rcx
    jz .Lfirst\@
    mov [rcx+S_PREV],rsi
.Lfirst\@:
.endm

/* rsi bytes. Returns the raw result in rax; kernel clears the pages. */
.macro map
    xor edi,edi
    mov edx,3                         /* PROT_READ | PROT_WRITE */
    mov r10d,0x22                     /* MAP_PRIVATE | MAP_ANONYMOUS */
    mov r8,-1
    xor r9d,r9d
    mov eax,9                         /* mmap */
    syscall
.endm

.p2align 4
.globl malloc
.type malloc,@function
malloc:
.Lmalloc:
    lea rax,[rdi-1]
    cmp rax,127
    ja .Lclassify
    shr eax,4                         /* 1..128: linear, 16 bytes */
.Lbin:
    lane
    jne .Lclaim
    mov rdx,[r8+rax*8+8]
    test rdx,rdx
    jz .Lshared
    mov rcx,[rdx-8]
    mov [r8+rax*8+8],rcx
    mov [rdx-8],rdi
    mov rax,rdx
    ret

.Lclaim:
    cmp qword ptr [r8],0
    jne .Lshared
    mov r9d,eax
    xor eax,eax
    lock cmpxchg [r8],rcx
    mov eax,r9d
.Lshared:
    shl eax,6
    lea rdx,[rip+.Lbins]
    add rdx,rax
    take
    mov rsi,[rdx+B_HEAD]
    test rsi,rsi
    jz .Lnew_slab
    mov rax,[rsi+S_FREE]
    test rax,rax
    jz .Lbump
    mov rcx,[rax-8]
    mov [rsi+S_FREE],rcx
.Luse:
    mov [rax-8],rdi
    mov ecx,[rsi+S_LIVE]
    inc ecx
    mov [rsi+S_LIVE],ecx
    cmp ecx,[rdx+B_SLOTS]
    je .Lfull
    drop
    ret

.Lbump:
    mov rax,[rsi+S_BUMP]
    mov ecx,[rdx+B_CAP]
    lea rcx,[rax+rcx+HEADER]
    mov [rsi+S_BUMP],rcx
    mov r8d,[rdx+B_CACHE]              /* tag in page offset bits */
    or r8,rsi
    mov [rax-16],r8
    jmp .Luse

.Lfull:
    mov rcx,[rsi+S_NEXT]
    mov [rdx+B_HEAD],rcx
    test rcx,rcx
    jz .Llast
    mov qword ptr [rcx+S_PREV],0
.Llast:
    drop
    ret

.Lclassify:
    test rdi,rdi
    jz .Lzero_size
    cmp rdi,LIMIT
    ja .Lsingle
    /* Above 128: four bins per doubling. e = floor(log2(n-1)).
       Bin index is 8 + 4*(e-7) + (top three bits - 4). */
    bsr ecx,eax
    sub ecx,2
    shr eax,cl
    lea eax,[rax+rcx*4-16]
    cmp eax,32
    jae .Lshared
    jmp .Lbin
.Lzero_size:
    xor eax,eax
    jmp .Lbin

.Lnew_slab:
    drop
    push rdi
    push rdx
    mov esi,[rdx+B_BYTES]
    map
    pop rdx
    pop rdi
    cmp rax,-4095
    jae .Lsingle                       /* tight limit: try exact size */
    mov rsi,rax
    mov [rsi+S_BIN],rdx
    lea rcx,[rsi+SLAB+HEADER]
    mov [rsi+S_BUMP],rcx
    take
    prepend
    jmp .Lbump

.Lsingle:
    test rdi,rdi                       /* reject sizes > PTRDIFF_MAX */
    js .Loom
    lea rsi,[rdi+HEADER]
    map
    cmp rax,-4095
    jae .Loom
    sub rsi,HEADER
    mov [rax+8],rsi
    add rax,HEADER
    ret
.size malloc,.-malloc

.p2align 4
.globl free
.type free,@function
free:
.Lfree:
    test rdi,rdi
    jz .Lfree_done
    mov rsi,[rdi-16]
    mov eax,esi
    and eax,4095
    jz .Lput
    lane
    jne .Lput
    mov r9,[r8+rax]
    test r9,r9
    jz .Lsave
    cmp [r9-16],rsi
    jne .Lput
.Lsave:
    mov [rdi-8],r9
    mov [r8+rax],rdi
    ret

.Lput:
    and rsi,-4096
    jz .Lfree_map
    mov rdx,[rsi+S_BIN]
    take
    mov rcx,[rsi+S_FREE]
    mov [rdi-8],rcx
    mov [rsi+S_FREE],rdi
    mov eax,[rsi+S_LIVE]
    dec dword ptr [rsi+S_LIVE]
    jz .Lempty
    cmp eax,[rdx+B_SLOTS]
    je .Lwas_full
.Lrelease:
    drop
.Lfree_done:
    ret

.Lwas_full:
    prepend
    jmp .Lrelease

.Lempty:
    /* If this is the only slab in the list, keep it for reuse. */
    mov r8,[rsi+S_PREV]
    mov rcx,[rsi+S_NEXT]
    test r8,r8
    jz .Lempty_head
    mov [r8+S_NEXT],rcx
    test rcx,rcx
    jz .Lreclaim
    jmp .Lfix_prev
.Lempty_head:
    test rcx,rcx
    jz .Lrelease
    mov [rdx+B_HEAD],rcx
.Lfix_prev:
    mov [rcx+S_PREV],r8
.Lreclaim:
    drop
    mov rdi,rsi
    mov esi,[rdx+B_BYTES]
    jmp .Lunmap

.Lfree_map:
    mov rsi,[rdi-8]
    sub rdi,HEADER
    add rsi,HEADER
.Lunmap:
    mov eax,11                        /* munmap, preserve caller errno */
    syscall
    ret
.size free,.-free

.p2align 4
.globl calloc
.type calloc,@function
calloc:
    mov rax,rdi
    mul rsi
    jo .Loom
    mov rdi,rax
    cmp rdi,LIMIT
    ja .Lsingle                       /* already zero, keep pages lazy */
    sub rsp,8
    call .Lmalloc
    add rsp,8
    test rax,rax
    jz .Lcalloc_done
    mov rcx,[rax-8]
    mov rdi,rax
    mov rdx,rax
    xor eax,eax
    rep stosb
    mov rax,rdx
.Lcalloc_done:
    ret
.size calloc,.-calloc

.p2align 4
.globl realloc
.type realloc,@function
realloc:
    test rdi,rdi
    jz .Lfrom_null
    test rsi,rsi
    jz .Lto_zero
    js .Loom
    mov rdx,[rdi-16]
    and rdx,-4096
    jz .Lresize_map
    mov rax,[rdx+S_BIN]
    mov eax,[rax+B_CAP]
    cmp rsi,rax
    ja .Lmove
    /* Keep the slot unless shrinking by at least one size doubling. */
    cmp eax,16
    je .Lkeep
    shr eax,1
    cmp esi,eax
    jbe .Lmove
.Lkeep:
    mov [rdi-8],rsi
    mov rax,rdi
    ret

.Lfrom_null:
    mov rdi,rsi
    jmp .Lmalloc
.Lto_zero:
    sub rsp,8
    call .Lfree
    add rsp,8
    xor eax,eax
    ret

.Lmove:
    push rbx
    push r12
    push r13
    mov rbx,rdi
    mov r12,rsi
    mov rdi,rsi
    call .Lmalloc
    test rax,rax
    jz .Lmove_done                    /* old object still live */
    mov r13,rax
    mov rdi,rax
    mov rsi,rbx
    mov rcx,[rbx-8]
    cmp rcx,r12
    cmova rcx,r12
    rep movsb
    mov rdi,rbx
    call .Lfree
    mov rax,r13
.Lmove_done:
    pop r13
    pop r12
    pop rbx
    ret

.Lresize_map:
    cmp rsi,LIMIT
    jbe .Lmove
    mov r9,rsi
    lea rdx,[rsi+HEADER+4095]
    and rdx,-4096
    mov rcx,[rdi-8]
    add rcx,HEADER+4095
    and rcx,-4096
    cmp rdx,rcx
    je .Lkeep
    sub rdi,HEADER
    mov rsi,rcx
    mov r10d,1                        /* MREMAP_MAYMOVE */
    mov eax,25                        /* mremap */
    syscall
    cmp rax,-4095
    jae .Loom
    mov [rax+8],r9
    add rax,HEADER
    ret
.size realloc,.-realloc

.Loom:
    sub rsp,8
    call __errno_location@PLT
    add rsp,8
    mov dword ptr [rax],12            /* ENOMEM */
    xor eax,eax
    ret

/* Only called with no other lock held. Clobbers rax, rcx, r11. */
.Lwait:
    mov ecx,64
.Lspin:
    pause
    cmp dword ptr [rdx+B_LOCK],0
    je .Lretry
    dec ecx
    jnz .Lspin
    mov eax,24                        /* sched_yield */
    syscall
    jmp .Lwait
.Lretry:
    mov eax,1
    xchg [rdx+B_LOCK],eax
    test eax,eax
    jnz .Lwait
    ret

.section .note.GNU-stack,"",@progbits
