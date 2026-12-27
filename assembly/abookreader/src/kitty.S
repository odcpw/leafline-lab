#include "abi.inc"

/* Kitty Unicode virtual placements. Uploads precede the frame; the cells are
 * emitted into the normal paint stream, so later overlays can cover them. */
.section .rodata
.Ldisable: .asciz "AEBOOKREADER_NO_IMAGES"
.Ltmux:    .asciz "TMUX"
.Lsty:     .asciz "STY"
.Lzellij:  .asciz "ZELLIJ"
.Lnocolor: .asciz "NO_COLOR"
.Lterm:    .asciz "TERM"
.Lprogram: .asciz "TERM_PROGRAM"
.Ldumb:    .asciz "dumb"
.Lscreen:  .asciz "screen"
.Lxtkitty: .ascii "xterm-"
.Lkitty:   .asciz "kitty"
.Lxtghost: .ascii "xterm-"
.Lghost:   .asciz "ghostty"
.Lempty:   .asciz ""
.Lappdir:  .asciz "aebookreader"
.Lshelf:   .asciz "shelf"
.Lpng:     .asciz ".png"

.Ldelete:  .asciz "\033_Ga=d,d=I,i=%u,q=2;\033\\"
.Lplace:   .asciz "\033_Ga=p,U=1,i=%u,p=1,c=%u,r=%u,q=2;\033\\"
.Lfirst:   .asciz "\033_Ga=t,f=100,t=d,i=%u,q=2,"
.Lmore:    .asciz "\033_G"
.Lchunk:   .asciz "m=%u;%s\033\\"
.Lcolors:  .asciz "\033[0;38;2;%u;%u;%u;48;2;%u;%u;%um"
.Lmove:    .asciz "\033[%u;%uH"
.Lreset:   .asciz "\033[0m"

/* First 128 entries in the protocol's Unicode 6 row/column diacritic table. */
.balign 2
.Lmarks:
    .short 0x305,0x30d,0x30e,0x310,0x312,0x33d,0x33e,0x33f
    .short 0x346,0x34a,0x34b,0x34c,0x350,0x351,0x352,0x357
    .short 0x35b,0x363,0x364,0x365,0x366,0x367,0x368,0x369
    .short 0x36a,0x36b,0x36c,0x36d,0x36e,0x36f,0x483,0x484
    .short 0x485,0x486,0x487,0x592,0x593,0x594,0x595,0x597
    .short 0x598,0x599,0x59c,0x59d,0x59e,0x59f,0x5a0,0x5a1
    .short 0x5a8,0x5a9,0x5ab,0x5ac,0x5af,0x5c4,0x610,0x611
    .short 0x612,0x613,0x614,0x615,0x616,0x617,0x657,0x658
    .short 0x659,0x65a,0x65b,0x65d,0x65e,0x6d6,0x6d7,0x6d8
    .short 0x6d9,0x6da,0x6db,0x6dc,0x6df,0x6e0,0x6e1,0x6e2
    .short 0x6e4,0x6e7,0x6e8,0x6eb,0x6ec,0x730,0x732,0x733
    .short 0x735,0x736,0x73a,0x73d,0x73f,0x740,0x741,0x743
    .short 0x745,0x747,0x749,0x74a,0x7eb,0x7ec,0x7ed,0x7ee
    .short 0x7ef,0x7f0,0x7f1,0x7f3,0x816,0x817,0x818,0x819
    .short 0x81b,0x81c,0x81d,0x81e,0x81f,0x820,0x821,0x822
    .short 0x823,0x825,0x826,0x827,0x829,0x82a,0x82b,0x82c
.equ NMARKS,(.-.Lmarks)/2

/* The terminal keeps the generated PNG. For the two persistent IDs use a
 * strong reference to the encoded source as key, so scrolling doesn't hash
 * a large cover on each frame. Potentially numerous transient IDs retain
 * only short strings (digest or absolute content-addressed cache path). */
.equ I_NEXT,0
.equ I_TOKEN,8
.equ I_ID,16
.equ I_USED,20
.equ I_PIXELS,24             /* pair: source width, height */
.equ I_BOX,32                /* pair: last requested width, height */
.equ I_SIZE,40
.bss
.balign 8
.Limages: .zero 8
.text

.globl inline_supported
.type inline_supported,@function
inline_supported:
    push rbx
    push r12
    sub rsp,8
.macro absent name
    lea rdi,[rip+\name]
    call getenv@PLT
    test rax,rax
    jnz .Loff
.endm
    absent .Ldisable
    absent .Ltmux
    absent .Lsty
    absent .Lzellij
    lea rdi,[rip+.Lnocolor]
    call getenv@PLT
    test rax,rax
    jz .Lcheck_term
    cmp byte ptr [rax],0
    jne .Loff
.Lcheck_term:
    lea rdi,[rip+.Lterm]
    call getenv@PLT
    lea rbx,[rip+.Lempty]
    test rax,rax
    cmovnz rbx,rax
    mov rdi,rbx
    lea rsi,[rip+.Ldumb]
    call strcmp@PLT
    test eax,eax
    jz .Loff
    /* Do not trust the outer TERM_PROGRAM through multiplexers. */
.macro not_mux name,len
    mov rdi,rbx
    lea rsi,[rip+\name]
    mov edx,\len
    call g_ascii_strncasecmp@PLT
    test eax,eax
    jz .Loff
.endm
    not_mux .Ltmux,4
    not_mux .Lscreen,6
    not_mux .Lzellij,6
    lea rdi,[rip+.Lprogram]
    call getenv@PLT
    test rax,rax
    jz .Lterm_name
    mov r12,rax
.macro program name,target
    mov rdi,r12
    lea rsi,[rip+\name]
    call g_ascii_strcasecmp@PLT
    test eax,eax
    jz \target
.endm
    program .Ltmux,.Loff
    program .Lscreen,.Loff
    program .Lzellij,.Loff
    program .Lghost,.Lon
    program .Lkitty,.Lon
.Lterm_name:
    mov rdi,rbx
    lea rsi,[rip+.Lxtghost]
    call strcmp@PLT
    test eax,eax
    jz .Lon
    mov rdi,rbx
    lea rsi,[rip+.Lxtkitty]
    call strcmp@PLT
    test eax,eax
    jnz .Loff
.Lon:
    mov eax,1
    jmp .Lcapability
.Loff:
    xor eax,eax
.Lcapability:
    add rsp,8
    pop r12
    pop rbx
    ret
.size inline_supported,.-inline_supported

.globl tiles_start
.type tiles_start,@function
tiles_start:
    mov rax,[rip+.Limages]
.Lstart_loop:
    test rax,rax
    jz .Lstart_done
    /* Rail and modal survive until replacement or shutdown. */
    mov edx,[rax+I_ID]
    sub edx,ID_SIDE
    cmp edx,ID_VIEW-ID_SIDE
    setbe byte ptr [rax+I_USED]
    mov rax,[rax+I_NEXT]
    jmp .Lstart_loop
.Lstart_done:
    ret
.size tiles_start,.-tiles_start

/* free_key(key, id): the two persistent IDs always hold GBytes. */
.Lfree_key:
    test rdi,rdi
    jz .Lno_key
    sub esi,ID_SIDE
    cmp esi,ID_VIEW-ID_SIDE
    jbe g_bytes_unref@PLT
    jmp g_free@PLT
.Lno_key:
    ret

/* sweep(GString *deletions, bool discard_all) */
.Lsweep:
    push rbx
    push r12
    push r13
    push r14
    sub rsp,8
    mov r12,rdi
    mov r13d,esi
    lea r14,[rip+.Limages]
.Lsweep_loop:
    mov rbx,[r14]
    test rbx,rbx
    jz .Lsweep_done
    test r13d,r13d
    jnz .Levict
    cmp byte ptr [rbx+I_USED],0
    je .Levict
    lea r14,[rbx+I_NEXT]
    jmp .Lsweep_loop
.Levict:
    mov rax,[rbx+I_NEXT]
    mov [r14],rax
    mov rdi,r12
    lea rsi,[rip+.Ldelete]
    mov edx,[rbx+I_ID]
    xor eax,eax
    call g_string_append_printf@PLT
    mov rdi,[rbx+I_TOKEN]
    mov esi,[rbx+I_ID]
    call .Lfree_key
    mov rdi,rbx
    call g_free@PLT
    jmp .Lsweep_loop
.Lsweep_done:
    add rsp,8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

.globl tiles_end
.type tiles_end,@function
tiles_end:
    mov rdi,[rip+uploads]
    test rdi,rdi
    jz .Lend_done
    cmp dword ptr [rip+native],0
    je .Lend_done
    xor esi,esi
    jmp .Lsweep
.Lend_done:
    ret
.size tiles_end,.-tiles_end

.globl tiles_done
.type tiles_done,@function
tiles_done:
    cmp qword ptr [rip+.Limages],0
    je .Ldone_ret
    push rbx
    push r12
    push r13
    xor edi,edi
    call g_string_new@PLT
    mov rbx,rax
    mov rdi,rax
    mov esi,1
    call .Lsweep
    mov r12,[rbx]
    mov r13,[rbx+8]
.Lflush:
    mov edi,1
    mov rsi,r12
    mov rdx,r13
    call write@PLT
    test rax,rax
    js .Lwrite_error
    jz .Lflushed
    add r12,rax
    sub r13,rax
    jnz .Lflush
    jmp .Lflushed
.Lwrite_error:
    call __errno_location@PLT
    cmp dword ptr [rax],4          /* EINTR */
    je .Lflush
.Lflushed:
    mov rdi,rbx
    mov esi,1
    call g_string_free@PLT
    pop r13
    pop r12
    pop rbx
.Ldone_ret:
    ret
.size tiles_done,.-tiles_done

/* Local box shared by tile, fit and paint. */
.equ R_X,0
.equ R_Y,4
.equ R_W,8
.equ R_H,12
.equ R_PW,16
.equ R_PH,20
.equ R_COLS,24
.equ R_ROWS,28
.equ R_LEFT,32
.equ R_TOP,36
.equ R_X0,40
.equ R_Y0,44
.equ R_X1,48
.equ R_Y1,52
.equ R_BYTES,56                 /* owned thumbnail, if loaded */
.equ R_PNG,64                   /* owned preview, if made */
.equ R_SIZE,80

.globl tile_file
.type tile_file,@function
tile_file:
    lea eax,[rsi-ID_SIDE]
    cmp eax,ID_VIEW-ID_SIDE
    jbe .Linvalid
    mov eax,1
    jmp .Ltile
.size tile_file,.-tile_file
.globl tile
.type tile,@function
tile:
    xor eax,eax
.Ltile:
    cmp dword ptr [rip+native],0
    je .Linvalid
    cmp dword ptr [rip+preview],0
    jne .Linvalid
    cmp qword ptr [rip+uploads],0
    je .Linvalid
    cmp qword ptr [rip+wire],0
    je .Linvalid
    test rdi,rdi
    jz .Linvalid
    lea r10d,[rsi-1]
    cmp r10d,0xfffffe
    ja .Linvalid
    test r8d,r8d
    jle .Linvalid
    test r9d,r9d
    jle .Linvalid
    cmp edx,[rip+cols]
    jge .Linvalid
    cmp ecx,[rip+rows]
    jge .Linvalid

    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,R_SIZE
    mov [rsp+R_X],edx
    mov [rsp+R_Y],ecx
    mov [rsp+R_W],r8d
    mov [rsp+R_H],r9d
    mov qword ptr [rsp+R_BYTES],0
    mov qword ptr [rsp+R_PNG],0
    mov r12,rdi
    mov r13d,esi
    xor r14d,r14d
    mov r15d,eax
    test eax,eax
    jz .Lmemory_key
    /* Cache paths are content-addressed and immutable. Avoid even opening
     * the thumbnail on a cursor-only redraw. */
    cmp byte ptr [rdi],'/'
    jne .Lfailure
    mov esi,4096
    call strnlen@PLT
    cmp eax,4096
    jae .Lfailure
    mov rdi,r12
    call g_strdup@PLT
    jmp .Llookup
.Lmemory_key:
    call g_bytes_get_size@PLT
    dec rax
    cmp rax,8*1024*1024-1         /* same input limit as art_size */
    ja .Lfailure
    lea eax,[r13-ID_SIDE]
    cmp eax,ID_VIEW-ID_SIDE
    ja .Ldigest
    mov rdi,r12
    call g_bytes_ref@PLT
    jmp .Llookup
.Ldigest:
    mov rsi,r12
    mov edi,2                     /* G_CHECKSUM_SHA256 */
    call g_compute_checksum_for_bytes@PLT
    test rax,rax
    jz .Lfailure
.Llookup:
    mov r14,rax
    mov rbx,[rip+.Limages]
.Llookup_loop:
    test rbx,rbx
    jz .Lnew_source
    cmp [rbx+I_ID],r13d
    je .Lfound
    mov rbx,[rbx+I_NEXT]
    jmp .Llookup_loop
.Lfound:
    mov rdi,[rbx+I_TOKEN]
    mov rsi,r14
    cmp rdi,rsi
    je .Lreuse
    lea eax,[r13-ID_SIDE]
    cmp eax,ID_VIEW-ID_SIDE
    ja .Lcompare_strings
    call g_bytes_equal@PLT
    test eax,eax
    jz .Lnew_source
    jmp .Lreuse
.Lcompare_strings:
    call strcmp@PLT
    test eax,eax
    jnz .Lnew_source
.Lreuse:
    mov rax,[rbx+I_PIXELS]
    mov [rsp+R_PW],rax
    mov rdi,rsp
    call .Lfit
    test eax,eax
    jz .Lfailure
    mov rax,[rsp+R_W]
    cmp [rbx+I_BOX],rax
    je .Ldraw
    jmp .Lreposition

.Lnew_source:
    test r15d,r15d
    jz .Lmeasure
    mov rdi,r12
    call .Lthumbnail
    test rax,rax
    jz .Lfailure
    mov r12,rax
    mov [rsp+R_BYTES],rax
.Lmeasure:
    mov rdi,r12
    lea rsi,[rsp+R_PW]
    lea rdx,[rsp+R_PH]
    call art_size@PLT
    test eax,eax
    jz .Lfailure
    mov rdi,rsp
    call .Lfit
    test eax,eax
    jz .Lfailure
    cmp r13d,ID_SIDE
    jne .Lencode_size
    mov rdi,r12
    call fast_side_png@PLT
    test rax,rax
    jnz .Lencoded
    mov rdi,r12
.Lencode_size:
    mov esi,256
    mov edx,384
    cmp r13d,ID_VIEW
    je .Llarge
    mov eax,r13d
    sub eax,ID_FIG
    cmp eax,0xffff
    ja .Lencode
.Llarge:
    mov rdi,r12
    call fullsize_png@PLT
    jmp .Lencoded
.Lencode:
    mov rdi,r12
    call art_png@PLT
.Lencoded:
    test rax,rax
    jz .Lfailure
    mov [rsp+R_PNG],rax
    mov rdi,rax
    call g_bytes_get_size@PLT
    test rax,rax
    jz .Lfailure
    cmp rax,16*1024*1024
    ja .Lfailure
    /* Bound aggregate packet staging even for many large illustrations.
     * 1.5*n+128 covers base64, packet delimiters and control headers. */
    mov rdi,[rip+uploads]
    mov rdx,rax
    shr rdx,1
    lea rax,[rax+rdx+128]
    add rax,[rdi+8]
    cmp rax,32*1024*1024
    ja .Lfailure

    /* Do not invalidate an existing placement until replacement succeeds. */
    test rbx,rbx
    jz .Lcreate
    lea rsi,[rip+.Ldelete]
    mov edx,r13d
    xor eax,eax
    call g_string_append_printf@PLT
    mov rdi,[rbx+I_TOKEN]
    mov esi,r13d
    call .Lfree_key
    jmp .Linstall
.Lcreate:
    mov edi,I_SIZE
    call g_malloc0@PLT
    mov rbx,rax
    mov rax,[rip+.Limages]
    mov [rbx+I_NEXT],rax
    mov [rbx+I_ID],r13d
    mov [rip+.Limages],rbx
.Linstall:
    mov [rbx+I_TOKEN],r14
    xor r14d,r14d
    mov rax,[rsp+R_PW]
    mov [rbx+I_PIXELS],rax
    mov rdi,[rsp+R_PNG]
    mov esi,r13d
    call .Lupload
.Lreposition:
    mov rax,[rsp+R_W]
    mov [rbx+I_BOX],rax
    mov rdi,[rip+uploads]
    lea rsi,[rip+.Lplace]
    mov edx,r13d
    mov ecx,[rsp+R_COLS]
    mov r8d,[rsp+R_ROWS]
    xor eax,eax
    call g_string_append_printf@PLT
.Ldraw:
    mov byte ptr [rbx+I_USED],1
    mov rdi,rsp
    mov esi,r13d
    call .Lpaint
    mov r15d,1
    jmp .Lcleanup
.Lfailure:
    xor r15d,r15d
.Lcleanup:
    mov rdi,r14
    mov esi,r13d
    call .Lfree_key
    mov rdi,[rsp+R_PNG]
    test rdi,rdi
    jz .Lrelease_file
    call g_bytes_unref@PLT
.Lrelease_file:
    mov rdi,[rsp+R_BYTES]
    test rdi,rdi
    jz .Lreturn
    call g_bytes_unref@PLT
.Lreturn:
    mov eax,r15d
    add rsp,R_SIZE
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.Linvalid:
    xor eax,eax
    ret
.size tile,.-tile

/* Aspect fit before clipping: cell height is twice its width. Compare cross
 * products in 64 bits, then round only the unconstrained dimension. */
.Lfit:
    mov eax,[rdi+R_PW]
    mov ecx,[rdi+R_PH]
    test eax,eax
    jz .Lhidden
    test ecx,ecx
    jz .Lhidden
    add rax,rax
    mov r8d,[rdi+R_W]
    mov r9d,[rdi+R_H]
    mov edx,NMARKS
    cmp r8d,edx
    cmova r8d,edx
    cmp r9d,edx
    cmova r9d,edx
    mov r10,rcx
    imul r10,r8                   /* box_width * pixel_height */
    mov r11,rax
    imul r11,r9                   /* box_height * (2 * pixel_width) */
    cmp r10,r11
    ja .Lheight_limited
    mov rcx,rax
    shr rax,1
    add rax,r10
    xor edx,edx
    div rcx
    test eax,eax
    mov r9d,1
    cmovnz r9d,eax
    jmp .Lclip
.Lheight_limited:
    mov rax,rcx
    shr rax,1
    add rax,r11
    xor edx,edx
    div rcx
    test eax,eax
    mov r8d,1
    cmovnz r8d,eax
.Lclip:
    mov [rdi+R_COLS],r8d
    mov [rdi+R_ROWS],r9d
    /* Keep the full placement dimensions. Only emit visible cells, with
     * coordinates relative to the original, centered placement. */
.macro clip_axis pos,span,n,origin,first,last,limit
    mov eax,[rdi+\span]
    sub eax,\n
    shr eax,1
    add eax,[rdi+\pos]
    mov [rdi+\origin],eax
    mov ecx,[rip+\limit]
    test ecx,ecx
    jle .Lhidden
    cmp eax,ecx
    jge .Lhidden
    mov edx,eax
    add edx,\n
    jle .Lhidden
    sub ecx,eax
    cmp ecx,\n
    cmovg ecx,\n
    mov [rdi+\last],ecx
    xor edx,edx
    neg eax
    cmovg edx,eax
    mov [rdi+\first],edx
.endm
    clip_axis R_X,R_W,r8d,R_LEFT,R_X0,R_X1,cols
    clip_axis R_Y,R_H,r9d,R_TOP,R_Y0,R_Y1,rows
    mov eax,1
    ret
.Lhidden:
    xor eax,eax
    ret

/* Encode bounded chunks, not a second full copy of the outgoing stream.
 * 3072 PNG bytes give 4096 base64 bytes; only the final packet can pad. */
.Lupload:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,16
    mov rbx,[rip+uploads]
    mov r15d,esi
    mov rsi,rsp
    call g_bytes_get_data@PLT
    mov r12,rax
    mov r13,[rsp]
    mov rdi,rbx
    lea rsi,[rip+.Lfirst]
    mov edx,r15d
    xor eax,eax
    call g_string_append_printf@PLT
    jmp .Lpacket
.Lcontinue:
    mov rdi,rbx
    lea rsi,[rip+.Lmore]
    call g_string_append@PLT
.Lpacket:
    mov r14d,3072
    cmp r13,r14
    cmovb r14,r13
    mov rdi,r12
    mov rsi,r14
    call g_base64_encode@PLT
    mov r15,rax
    mov rcx,rax
    mov rdi,rbx
    lea rsi,[rip+.Lchunk]
    xor edx,edx
    add r12,r14
    sub r13,r14
    setnz dl
    xor eax,eax
    call g_string_append_printf@PLT
    mov rdi,r15
    call g_free@PLT
    test r13,r13
    jnz .Lcontinue
    add rsp,16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* Every placeholder carries both marks. No reliance on a previous cell,
 * which may have been clipped or covered, or a stored cursor position. */
.Lpaint:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,16
    mov rbx,[rip+wire]
    mov r12,rdi
    mov r13d,esi
    sub esi,ID_FIG
    mov edi,PANEL
    cmp esi,0xffff
    ja .Lpanel_bg
    mov edi,INK
.Lpanel_bg:
    call bg_rgb@PLT
    movzx ecx,al
    mov [rsp+8],ecx
    movzx ecx,ah
    mov [rsp],ecx
    shr eax,16
    movzx r9d,al
    mov edx,r13d
    shr edx,16
    mov ecx,r13d
    shr ecx,8
    and ecx,255
    movzx r8d,r13b
    mov rdi,rbx
    lea rsi,[rip+.Lcolors]
    xor eax,eax
    call g_string_append_printf@PLT
    lea r15,[rip+.Lmarks]
    mov r13d,[r12+R_Y0]
.Lrow:
    mov r14d,[r12+R_X0]
    mov edx,[r12+R_TOP]
    lea edx,[rdx+r13+1]
    mov ecx,[r12+R_LEFT]
    lea ecx,[rcx+r14+1]
    mov rdi,rbx
    lea rsi,[rip+.Lmove]
    xor eax,eax
    call g_string_append_printf@PLT
.Lcell:
    mov rdi,rbx
    mov esi,0x10eeee
    call g_string_append_unichar@PLT
    mov rdi,rbx
    movzx esi,word ptr [r15+r13*2]
    call g_string_append_unichar@PLT
    mov rdi,rbx
    movzx esi,word ptr [r15+r14*2]
    call g_string_append_unichar@PLT
    inc r14d
    cmp r14d,[r12+R_X1]
    jb .Lcell
    inc r13d
    cmp r13d,[r12+R_Y1]
    jb .Lrow
    mov rdi,rbx
    lea rsi,[rip+.Lreset]
    call g_string_append@PLT
    add rsp,16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* Read a library thumbnail only from the local shelf cache. The path may
 * have come from an untrusted or moved database. Check its parent exactly,
 * open relative to the cache root without following symlinks, fstat the open
 * descriptor, and read at most 1 MiB. O_NONBLOCK keeps FIFOs from hanging. */
.equ DIR_FLAGS,0x290000           /* O_PATH | O_CLOEXEC | O_DIRECTORY */
.equ SUB_FLAGS,DIR_FLAGS|0x20000  /* + O_NOFOLLOW */
.equ PNG_FLAGS,0xa0900            /* O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK|O_NOCTTY */
.Lthumbnail:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,144                   /* struct stat (Linux x86-64) */
    mov r12,rdi
    call g_get_user_cache_dir@PLT
    test rax,rax
    jz .Lbad_file
    cmp byte ptr [rax],'/'
    jne .Lbad_file
    mov r13,rax
    mov rdi,rax
    lea rsi,[rip+.Lappdir]
    lea rdx,[rip+.Lshelf]
    xor ecx,ecx
    xor eax,eax
    call g_build_filename@PLT
    mov r14,rax
    mov rdi,r12
    mov rsi,rax
    call g_str_has_prefix@PLT
    mov ebx,eax
    mov rdi,r14
    call strlen@PLT
    add r12,rax
    mov rdi,r14
    call g_free@PLT
    test ebx,ebx
    jz .Lbad_file
    cmp byte ptr [r12],'/'
    jne .Lbad_file
    inc r12
    mov rdi,r12
    mov esi,'/'
    call strchr@PLT
    test rax,rax
    jnz .Lbad_file
    mov rdi,r12
    lea rsi,[rip+.Lpng]
    call g_str_has_suffix@PLT
    test eax,eax
    jz .Lbad_file
    mov rdi,r13
    mov esi,DIR_FLAGS
    xor eax,eax
    call open@PLT
    test eax,eax
    js .Lbad_file
    mov edi,eax
    lea rsi,[rip+.Lappdir]
    mov edx,SUB_FLAGS
    call .Lchild
    test eax,eax
    js .Lbad_file
    mov edi,eax
    lea rsi,[rip+.Lshelf]
    mov edx,SUB_FLAGS
    call .Lchild
    test eax,eax
    js .Lbad_file
    mov edi,eax
    mov rsi,r12
    mov edx,PNG_FLAGS
    call .Lchild
    test eax,eax
    js .Lbad_file
    mov ebx,eax
    mov edi,eax
    mov rsi,rsp
    call fstat@PLT
    test eax,eax
    jnz .Lclose_bad
    mov eax,[rsp+24]
    and eax,0xf000
    cmp eax,0x8000               /* S_ISREG */
    jne .Lclose_bad
    mov r13,[rsp+48]
    cmp r13,24
    jb .Lclose_bad
    cmp r13,1048576
    ja .Lclose_bad
    mov rdi,r13
    call g_malloc@PLT
    mov r14,rax
    xor r15d,r15d
.Lread_bytes:
    mov edi,ebx
    lea rsi,[r14+r15]
    mov rdx,r13
    sub rdx,r15
    call read@PLT
    test rax,rax
    js .Lread_error
    jz .Lfree_bad
    add r15,rax
    cmp r15,r13
    jb .Lread_bytes
    movabs rax,0x0a1a0a0d474e5089
    cmp [r14],rax
    jne .Lfree_bad
    mov edi,ebx
    call close@PLT
    mov rdi,r14
    mov rsi,r13
    call g_bytes_new_take@PLT
    jmp .Lfile_return
.Lread_error:
    call __errno_location@PLT
    cmp dword ptr [rax],4
    je .Lread_bytes
.Lfree_bad:
    mov rdi,r14
    call g_free@PLT
.Lclose_bad:
    mov edi,ebx
    call close@PLT
.Lbad_file:
    xor eax,eax
.Lfile_return:
    add rsp,144
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* Like openat, consuming the parent fd even if opening its child fails. */
.Lchild:
    sub rsp,8
    mov [rsp],edi
    xor eax,eax
    call openat@PLT
    mov edi,[rsp]
    mov [rsp],eax
    call close@PLT
    mov eax,[rsp]
    add rsp,8
    ret
