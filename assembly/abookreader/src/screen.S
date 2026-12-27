#include "abi.inc"

/* The interactive painter appends commands to wire in paint order, including
 * the gaps where the image painter inserts its own cursor-addressed runs.
 * The noninteractive painter composites graphemes in a grid instead; it never
 * writes terminal commands (not even reset or cursor visibility). */
.equ MAX_COLS,500
.equ MAX_ROWS,200
.equ RUN_BYTES,65536
.equ MAX_WIRE,16777216

.section .bss
.balign 8
.globl wire, uploads
.type wire,@object
.type uploads,@object
wire:
.Lwire:       .zero 8
.Llastend:    .zero 8
.Llastsgr:    .zero 4
.balign 8
uploads:
.Luploads:    .zero 8
.size wire,8
.size uploads,8
.Lcw:         .zero 4
.Lch:         .zero 4
.Lplain:      .zero 4
.balign 8
/* Ink, dim, accent, rule are directly indexed by the style's low bits. */
.equ FG_RGB,0
.equ DIM_RGB,4
.equ ACC_RGB,8
.equ RULE_RGB,12
.equ PAPER_RGB,16
.equ PANEL_RGB,20
.equ SEL_RGB,24
.equ MONO,28
.Lpalette:    .zero 32
/* Shared by the theme loader and draw_n; both run on the UI thread. */
.Lscratch:    .zero RUN_BYTES+1
/* One slot per distinct combination of ink / panel / attributes / selection.
 * Slot +60: byte length, zero if not built for this palette. UI thread only. */
.balign 64
.Lstyles:     .zero 128*64
.balign 8
/* Cell = {u32 byte offset in wire, i32 byte count}. Nonpositive counts:
 * 0 space, -1 wide continuation, -2 horizontal rule. Extra blank sentinel. */
.Lgrid:       .zero 8*(MAX_COLS*MAX_ROWS+1)

.section .rodata
.Lno_color:   .asciz "NO_COLOR"
.Lstate_env:  .asciz "XDG_STATE_HOME"
.Lhome_env:   .asciz "HOME"
.Lhome_path:  .ascii "/.local/state"
.Lstate_path: .asciz "/omarchy/current/theme/colors.toml"
.Lkey_bg:     .asciz "background"
.Lkey_fg:     .asciz "foreground"
.Lkey_accent: .asciz "accent"
.Lframe:      .asciz "\033[?2026h"
.Lclear:      .asciz "\033[2J"
.Lfinish:     .asciz "\033[0m\033[?2026l"
/* Decimal triplets, padded on the right, followed by their byte count.
 * All coordinates are clipped before this lookup; RGB channels fit too. */
.balign 4
.Ldecimal:
.set .Lnum,0
.rept MAX_COLS+1
  .if .Lnum < 10
    .byte '0'+.Lnum,0,0,1
  .elseif .Lnum < 100
    .byte '0'+.Lnum/10,'0'+.Lnum%10,0,2
  .else
    .byte '0'+.Lnum/100,'0'+.Lnum/10%10,'0'+.Lnum%10,3
  .endif
  .set .Lnum,.Lnum+1
.endr
.Lspaces:     .fill MAX_COLS,1,32
.Lrules:
.rept MAX_COLS
    .ascii "─"
.endr

.text
.globl screen_init, screen_done, theme_tick, bg_rgb
.globl begin_frame, present, draw, draw_n, fill, rule
.type screen_init,@function
screen_init:
    sub rsp,8
    mov edi,16384
    call g_string_sized_new@PLT
    mov [rip+.Lwire],rax
    mov edi,1024
    call g_string_sized_new@PLT
    mov [rip+.Luploads],rax
    add rsp,8
    jmp .Ltick
.size screen_init,.-screen_init

.type screen_done,@function
screen_done:
    sub rsp,8
    xor edi,edi
    xchg qword ptr [rip+.Lwire],rdi
    test rdi,rdi
    jz .Lfree_uploads
    mov esi,1
    call g_string_free@PLT
.Lfree_uploads:
    xor edi,edi
    xchg qword ptr [rip+.Luploads],rdi
    test rdi,rdi
    jz .Lfreed
    mov esi,1
    call g_string_free@PLT
.Lfreed:
    add rsp,8
    ret
.size screen_done,.-screen_done

/* Mix independently per channel, truncating exactly as in theme.blood.
 * edi = background, esi = foreground, edx = percent of foreground. */
.Lmix:
    mov r8d,edx
    mov r9d,100
    sub r9d,edx
    mov r10d,100
    xor r11d,r11d
    xor ecx,ecx
.Lmix_channel:
    movzx eax,dil
    imul eax,r9d
    movzx edx,sil
    imul edx,r8d
    add eax,edx
    xor edx,edx
    div r10d
    shl eax,cl
    or r11d,eax
    shr edi,8
    shr esi,8
    add ecx,8
    cmp ecx,24
    jb .Lmix_channel
    mov eax,r11d
    ret

/* Stage a full candidate palette before publishing. The initial load and
 * live reload follow the current theme symlink, not a cached target inode. */
.type theme_tick,@function
theme_tick:
.Ltick:
    sub rsp,40
    lea rdi,[rip+.Lno_color]
    call getenv@PLT
    test rax,rax
    jz .Lcolors
    cmp byte ptr [rax],0
    je .Lcolors
    pxor xmm0,xmm0
    movdqu [rsp],xmm0
    movdqu [rsp+16],xmm0
    mov dword ptr [rsp+MONO],1
    jmp .Lcompare
.Lcolors:
    mov dword ptr [rsp+MONO],0
    mov eax,[rip+prefs+T_THEME]
    cmp eax,1
    je .Lparchment
    cmp eax,2
    je .Lmidnight
    mov dword ptr [rsp+PAPER_RGB],0x111a17
    mov dword ptr [rsp+FG_RGB],0xe4e9dc
    mov dword ptr [rsp+ACC_RGB],0xafd2a4
    test eax,eax
    jnz .Lshades
    mov rdi,rsp
    call .Lread_theme
    jmp .Lshades
.Lparchment:
    mov dword ptr [rsp+PAPER_RGB],0xf4edda
    mov dword ptr [rsp+FG_RGB],0x302e26
    mov dword ptr [rsp+ACC_RGB],0x80522e
    jmp .Lshades
.Lmidnight:
    mov dword ptr [rsp+PAPER_RGB],0x101724
    mov dword ptr [rsp+FG_RGB],0xdce4ee
    mov dword ptr [rsp+ACC_RGB],0x8fbcdc
.Lshades:
    mov edi,[rsp+PAPER_RGB]
    mov esi,[rsp+FG_RGB]
    mov edx,6
    call .Lmix
    mov [rsp+PANEL_RGB],eax
    mov edi,[rsp+PAPER_RGB]
    mov esi,[rsp+FG_RGB]
    mov edx,68
    call .Lmix
    mov [rsp+DIM_RGB],eax
    mov edi,[rsp+PAPER_RGB]
    mov esi,[rsp+FG_RGB]
    mov edx,27
    call .Lmix
    mov [rsp+RULE_RGB],eax
    mov edi,[rsp+PAPER_RGB]
    mov esi,[rsp+ACC_RGB]
    mov edx,24
    call .Lmix
    mov [rsp+SEL_RGB],eax
.Lcompare:
    lea rdi,[rip+.Lpalette]
    mov rsi,rsp
    mov ecx,4
    xor eax,eax
    repe cmpsq
    je .Ltick_done
    lea rdi,[rip+.Lpalette]
    mov rsi,rsp
    mov ecx,4
    rep movsq
    lea rdi,[rip+.Lstyles]
    xor eax,eax
    mov ecx,128*64/8
    rep stosq
    mov eax,1
.Ltick_done:
    add rsp,40
    ret
.size theme_tick,.-theme_tick

/* open/fstat/read, not an unbounded config loader. Reject non-regular files,
 * overlong data (including growth after stat), embedded NUL and invalid UTF-8. */
.Lread_theme:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp,144                     /* Linux x86-64 struct stat */
    mov r12,rdi                     /* staging palette */
    lea rdi,[rip+.Lstate_env]
    call getenv@PLT
    lea rsi,[rip+.Lstate_path]
    test rax,rax
    jz .Ltheme_home
    cmp byte ptr [rax],'/'
    je .Ltheme_join
.Ltheme_home:
    lea rdi,[rip+.Lhome_env]
    call getenv@PLT
    lea rsi,[rip+.Lhome_path]
    test rax,rax
    jz .Lread_done
    cmp byte ptr [rax],'/'
    jne .Lread_done
.Ltheme_join:
    mov rdi,rax
    xor edx,edx
    xor eax,eax
    call g_strconcat@PLT
    mov r13,rax
    mov rdi,rax
    mov esi,0x80900                 /* CLOEXEC | NONBLOCK | NOCTTY | RDONLY */
    xor eax,eax
    call open@PLT
    mov ebx,eax
    mov rdi,r13
    call g_free@PLT
    test ebx,ebx
    js .Lread_done
    mov edi,ebx
    mov rsi,rsp
    call fstat@PLT
    test eax,eax
    jnz .Labort_read
    mov eax,[rsp+24]
    and eax,0xf000
    cmp eax,0x8000
    jne .Labort_read
    cmp qword ptr [rsp+48],RUN_BYTES
    ja .Labort_read
    lea r13,[rip+.Lscratch]
    xor r14d,r14d
.Lread_more:
    mov edi,ebx
    lea rsi,[r13+r14]
    mov edx,RUN_BYTES+1
    sub edx,r14d
    call read@PLT
    test rax,rax
    jz .Lread_ok
    js .Lread_error
    add r14,rax
    cmp r14,RUN_BYTES
    jbe .Lread_more
    jmp .Labort_read
.Lread_error:
    call __errno_location@PLT
    cmp dword ptr [rax],4           /* EINTR */
    je .Lread_more
.Labort_read:
    mov edi,ebx
    call close@PLT
    jmp .Lread_done
.Lread_ok:
    mov edi,ebx
    call close@PLT
    mov byte ptr [r13+r14],0
    mov rdi,r13
    mov rsi,r14
    xor edx,edx
    call g_utf8_validate@PLT
    test eax,eax
    jz .Lread_done
.Lline:
    mov rdi,r13
    mov esi,10
    call strchr@PLT
    mov r14,rax                     /* next line or NULL */
    test rax,rax
    jz .Lsplit_key
    mov byte ptr [rax],0
    inc r14
.Lsplit_key:
    mov rdi,r13
    mov esi,'='
    call strchr@PLT
    test rax,rax
    jz .Lnext_line
    mov byte ptr [rax],0
    lea r15,[rax+1]
    mov rdi,r13
    call g_strchug@PLT
    mov rdi,rax
    call g_strchomp@PLT
    mov rdi,r13
    lea rsi,[rip+.Lkey_bg]
    call strcmp@PLT
    mov ebx,PAPER_RGB
    test eax,eax
    jz .Lvalue
    mov rdi,r13
    lea rsi,[rip+.Lkey_fg]
    call strcmp@PLT
    mov ebx,FG_RGB
    test eax,eax
    jz .Lvalue
    mov rdi,r13
    lea rsi,[rip+.Lkey_accent]
    call strcmp@PLT
    mov ebx,ACC_RGB
    test eax,eax
    jnz .Lnext_line
.Lvalue:
    mov rdi,r15
    call .Lparse_rgb
    test eax,eax
    js .Lnext_line
    mov [r12+rbx],eax
.Lnext_line:
    mov r13,r14
    test r13,r13
    jnz .Lline
.Lread_done:
    add rsp,144
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

/* A six-digit literal, optional '#' and matched quotes, optional comment.
 * Stop at the first malformed byte. No input byte becomes an ANSI parameter. */
.Lparse_rgb:
    movzx edx,byte ptr [rdi]
    inc rdi
    cmp dl,32
    je .Lparse_rgb
    cmp dl,9
    je .Lparse_rgb
    xor r8d,r8d
    cmp dl,34
    je .Lquoted
    cmp dl,39
    jne .Lhash
.Lquoted:
    mov r8d,edx
    movzx edx,byte ptr [rdi]
    inc rdi
.Lhash:
    cmp dl,35
    je .Lhex_start
    dec rdi
.Lhex_start:
    mov ecx,6
    xor eax,eax
.Lhex:
    movzx edx,byte ptr [rdi]
    inc rdi
    sub edx,'0'
    cmp edx,9
    jbe .Lnibble
    or edx,32                       /* fold A..F after subtracting '0' */
    sub edx,'a'-'0'
    cmp edx,5
    ja .Lbad_rgb
    add edx,10
.Lnibble:
    shl eax,4
    or eax,edx
    dec ecx
    jnz .Lhex
    test r8d,r8d
    jz .Lrgb_end
    cmp [rdi],r8b
    jne .Lbad_rgb
    inc rdi
.Lrgb_end:
    movzx edx,byte ptr [rdi]
    inc rdi
    cmp dl,32
    je .Lrgb_end
    cmp dl,9
    je .Lrgb_end
    cmp dl,13
    je .Lrgb_end
    cmp dl,35
    je .Lgood_rgb
    test dl,dl
    je .Lgood_rgb
.Lbad_rgb:
    mov eax,-1
.Lgood_rgb:
    ret

.type bg_rgb,@function
bg_rgb:
.Lbg:
    mov eax,[rip+.Lpalette+PAPER_RGB]
    test edi,PANEL
    cmovnz eax,[rip+.Lpalette+PANEL_RGB]
    test edi,SEL
    cmovnz eax,[rip+.Lpalette+SEL_RGB]
    ret
.size bg_rgb,.-bg_rgb

/* Append a decimal parameter followed by one delimiter to rdi. Each
 * four-byte store fits in the padded destination, including the last. */
.macro param idx, delimiter
    mov eax,[r10+\idx*4]
    mov [rdi],eax
    shr eax,24
    mov byte ptr [rdi+rax],\delimiter
    lea rdi,[rdi+rax+1]
.endm

/* Append RGB channels from ecx after ESC [ 3 or ESC [ 4. */
.Lrgb:
    mov dword ptr [rdi+3],0x3b323b38   /* 8;2; */
    add rdi,7
    movzx edx,cx
    shr ecx,16
    param rcx,59
    movzx ecx,dh
    param rcx,59
    movzx ecx,dl
    param rcx,'m'
    ret

/* Build the complete SGR suffix on the first use of a style. At most
 * 4 reset + 2*19 RGB + 3*4 attributes = 54 bytes (mono is shorter). */
.Lmake_style:
    sub rsp,8
    mov rdi,r8
    mov dword ptr [rdi],0x6d305b1b    /* reset */
    add rdi,4
    lea rsi,[rip+.Lpalette]
    cmp dword ptr [rsi+MONO],0
    jne .Lmono_style
    mov ecx,[rsi+PAPER_RGB]
    test r9d,PANEL
    cmovnz ecx,[rsi+PANEL_RGB]
    test r9d,SEL
    cmovnz ecx,[rsi+SEL_RGB]
    mov dword ptr [rdi],0x00345b1b    /* ESC [ 4 */
    call .Lrgb
    mov eax,r9d
    and eax,3
    mov ecx,[rsi+rax*4]
    mov dword ptr [rdi],0x00335b1b    /* ESC [ 3 */
    call .Lrgb
    /* Default selected rows are bold. A text selection is underlined
     * instead; explicit byline/progress inks keep their own styling. */
    test r9d,SEL
    jz .Lattrs
    test r9d,UNDER|3
    jnz .Lattrs
    or r9d,BOLD
    jmp .Lattrs
.Lmono_style:
    test r9d,SEL
    jz .Lattrs
    mov dword ptr [rdi],0x6d375b1b    /* reverse */
    add rdi,4
.Lattrs:
    test r9d,BOLD
    jz .Lnot_bold
    mov dword ptr [rdi],0x6d315b1b
    add rdi,4
.Lnot_bold:
    test r9d,ITALIC
    jz .Lnot_italic
    mov dword ptr [rdi],0x6d335b1b
    add rdi,4
.Lnot_italic:
    test r9d,UNDER
    jz .Lstyle_done
    mov dword ptr [rdi],0x6d345b1b
    add rdi,4
.Lstyle_done:
    sub rdi,r8
    mov [r8+60],edi
    add rsp,8
    ret

/* One complete interactive command: x,y,style,bytes,count. bytes is
 * independent of wire. Use the GString's checked spare capacity for CUP
 * (<=10), a padded style (64), payload (<=65536) and NUL. Otherwise
 * fall back to the two ordinary appends, even at a Kitty-induced boundary. */
.Lcursor:
    sub rsp,104
    mov [rsp+80],rcx
    mov [rsp+88],r8
    mov r10,[rip+.Lwire]
    mov rax,[r10+8]                   /* length < MAX_WIRE */
    mov [rsp+72],rax
    lea rcx,[rax+r8+74]
    add rax,[r10]
    cmp rcx,[r10+16]
    cmovae rax,rsp
    mov [rsp+96],rax
    lea r10,[rip+.Ldecimal+4]          /* zero-based positions -> one-based */
    mov word ptr [rax],0x5b1b
    mov ecx,edi
    lea rdi,[rax+2]
    param rsi,59
    param rcx,'H'
    /* CUP preserves SGR. A Kitty placeholder can emit its own style
     * directly into the wire, so require an exact end-position match. */
    mov rax,[rsp+72]
    cmp rax,[rip+.Llastend]
    jne .Lneed_style
    cmp edx,[rip+.Llastsgr]
    je .Lwith_style
.Lneed_style:
    mov [rip+.Llastsgr],edx
    mov r11,rdi
    mov r9d,edx
    mov eax,edx
    and edx,3
    and eax,PANEL|BOLD|ITALIC|UNDER|SEL
    lea eax,[rax+rdx*4]               /* skip the two unused style bits */
    shl eax,4
    lea r8,[rip+.Lstyles]
    add r8,rax
    cmp dword ptr [r8+60],0
    jne .Lstyle_hit
    sub r10,4                          /* RGB components start at zero */
    call .Lmake_style
.Lstyle_hit:
    movdqa xmm0,[r8]
    movdqa xmm1,[r8+16]
    movdqa xmm2,[r8+32]
    movdqa xmm3,[r8+48]
    movdqu [r11],xmm0
    movdqu [r11+16],xmm1
    movdqu [r11+32],xmm2
    movdqu [r11+48],xmm3
    mov eax,[r8+60]
    lea rdi,[r11+rax]                 /* payload destination */
.Lwith_style:
    cmp [rsp+96],rsp
    je .Lgrow_wire
    mov rsi,[rsp+80]
    mov rdx,[rsp+88]
    mov rcx,[rip+.Lwire]
    lea rax,[rdi+rdx]
    mov byte ptr [rax],0
    sub rax,[rcx]
    mov [rcx+8],rax
    mov [rip+.Llastend],rax
    add rsp,104
    jmp memcpy@PLT
.Lgrow_wire:
    mov qword ptr [rip+.Llastend],-1
    mov rdx,rdi
    sub rdx,rsp
    mov rsi,rsp
    mov rdi,[rip+.Lwire]
    call g_string_append_len@PLT
    mov rdi,[rip+.Lwire]
    mov rsi,[rsp+80]
    mov rdx,[rsp+88]
    add rsp,104
    jmp g_string_append_len@PLT
.purgem param

.type begin_frame,@function
begin_frame:
    mov qword ptr [rip+.Llastend],-1
    sub rsp,8
    mov rdi,[rip+.Lwire]
    xor esi,esi
    call g_string_truncate@PLT
    mov rdi,[rip+.Luploads]
    xor esi,esi
    call g_string_truncate@PLT
    /* Snapshot dimensions once per frame, including across SIGWINCH. */
    xor edx,edx
    mov eax,[rip+cols]
    mov ecx,MAX_COLS
    cmp eax,ecx
    cmovg eax,ecx
    test eax,eax
    cmovs eax,edx
    mov [rip+.Lcw],eax
    mov ecx,[rip+rows]
    mov esi,MAX_ROWS
    cmp ecx,esi
    cmovg ecx,esi
    test ecx,ecx
    cmovs ecx,edx
    mov [rip+.Lch],ecx
    mov edx,[rip+preview]
    mov [rip+.Lplain],edx
    test edx,edx
    jz .Lansi_begin
    imul ecx,eax
    inc ecx
    lea rdi,[rip+.Lgrid]
    xor eax,eax
    rep stosq
    add rsp,8
    ret
.Lansi_begin:
    mov rdi,[rip+.Lwire]
    lea rsi,[rip+.Lframe]
    call g_string_append@PLT
    xor edi,edi
    xor esi,esi
    xor edx,edx
    lea rcx,[rip+.Lclear]
    mov r8d,4
    add rsp,8
    jmp .Lcursor
.size begin_frame,.-begin_frame

/* Keep the last interactive geometry. Start a synchronized update, but
 * don't reset the whole display or replay a page that hasn't changed. */
.globl fast_begin_delta
.hidden fast_begin_delta
.type fast_begin_delta,@function
fast_begin_delta:
    mov qword ptr [rip+.Llastend],-1
    sub rsp,8
    mov rdi,[rip+.Luploads]
    xor esi,esi
    call g_string_truncate@PLT
    mov rdi,[rip+.Lwire]
    xor esi,esi
    call g_string_truncate@PLT
    mov rdi,[rip+.Lwire]
    lea rsi,[rip+.Lframe]
    add rsp,8
    jmp g_string_append@PLT
.size fast_begin_delta,.-fast_begin_delta

/* Clear a clipped preview run at (edi,esi) of edx cells. Erasing ANY part of
 * a wide grapheme also erases the other half; return original start in rax. */
.Lerase:
    imul esi,[rip+.Lcw]
    add edi,esi
    lea rax,[rip+.Lgrid]
    lea rax,[rax+rdi*8]
    lea rcx,[rax+rdx*8]
    mov rdi,rax
.Lerase_left:
    cmp dword ptr [rdi+4],-1
    jne .Lerase_right
    sub rdi,8
    jmp .Lerase_left
.Lerase_right:
    cmp dword ptr [rcx+4],-1
    jne .Lerase_zero
    add rcx,8
    jmp .Lerase_right
.Lerase_zero:
    sub rcx,rdi
    shr ecx,3
    mov rdx,rax
    xor eax,eax
    rep stosq
    mov rax,rdx
    ret

/* Place a non-empty, clipped ASCII span: repair wide-cell edges once,
 * then install contiguous offset/one-byte entries. .Lerase uses only
 * rax,rcx,rdx,rdi,rsi. r8d is the wire offset. */
.Lascii_cells:
    sub rsp,8
    mov r9d,edx
    call .Lerase
    mov edx,r8d
    bts rdx,32
.Lascii_grid:
    mov [rax],rdx
    inc rdx
    add rax,8
    dec r9d
    jnz .Lascii_grid
    add rsp,8
    ret

.type rule,@function
rule:
    mov r8d,ecx
    mov ecx,1
    mov r9d,1
    jmp .Lrect
.size rule,.-rule
.type fill,@function
fill:
    xor r9d,r9d
.Lrect:
    test edx,edx
    jle .Lrect_empty
    test ecx,ecx
    jle .Lrect_empty
    /* Clip both ends independently; do not wrap on signed x+w or y+h. */
    movsxd rdi,edi
    movsxd rsi,esi
    mov edx,edx
    mov ecx,ecx
    add rdx,rdi
    add rcx,rsi
    mov eax,[rip+.Lcw]
    cmp rdx,rax
    cmovg rdx,rax
    mov eax,[rip+.Lch]
    cmp rcx,rax
    cmovg rcx,rax
    xor eax,eax
    test edi,edi
    cmovs edi,eax
    test esi,esi
    cmovs esi,eax
    sub edx,edi
    jle .Lrect_empty
    cmp esi,ecx
    jge .Lrect_empty
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp,8
    mov ebx,edi                     /* x */
    mov ebp,esi                     /* y */
    mov r12d,edx                    /* width */
    mov r13d,ecx                    /* end row */
    mov r14d,r8d                    /* style */
    mov r15d,r9d                    /* rule? */
.Lrect_row:
    mov edi,ebx
    mov esi,ebp
    cmp dword ptr [rip+.Lplain],0
    je .Lrect_ansi
    mov edx,r12d
    call .Lerase
    test r15d,r15d
    jz .Lrect_next
    mov rdi,rax
    mov rax,0xfffffffe00000000
    mov ecx,r12d
    rep stosq
    jmp .Lrect_next
.Lrect_ansi:
    mov rax,[rip+.Lwire]
    cmp qword ptr [rax+8],MAX_WIRE
    jae .Lrect_done
    mov edx,r14d
    mov r8d,r12d
    lea rcx,[rip+.Lspaces]
    test r15d,r15d
    jz .Lrect_append
    lea rcx,[rip+.Lrules]
    lea r8d,[r12+r12*2]
.Lrect_append:
    call .Lcursor
.Lrect_next:
    inc ebp
    cmp ebp,r13d
    jl .Lrect_row
.Lrect_done:
    add rsp,8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
.Lrect_empty:
    ret
.size fill,.-fill

/* Sanitize a potentially unterminated byte slice into scratch, NUL-terminate
 * it, and return the new byte count. No expansion. Replace C0, DEL and C1 by
 * one space each. Drop bidi overrides/isolates; preserve combining marks and
 * ZWJ. Invalid bytes (including raw C1) can never be copied to the terminal. */
.Lsanitize:
    push rbx
    push rbp
    push r12
    push r13
    sub rsp,8
    mov r12,rdi
    call strnlen@PLT
    lea r13,[r12+rax]
    lea rbx,[rip+.Lscratch]
    mov rbp,rbx
.Lsanitize_next:
    cmp r12,r13
    jae .Lsanitize_end
    movzx eax,byte ptr [r12]
    cmp al,128
    jae .Lnonascii
    inc r12
    cmp al,32
    jb .Lspace
    cmp al,127
    je .Lspace
.Lbyte:
    mov [rbp],al
    inc rbp
    jmp .Lsanitize_next
.Lspace:
    mov eax,32
    jmp .Lbyte
.Lnonascii:
    mov rdi,r12
    mov rsi,r13
    sub rsi,r12
    call g_utf8_get_char_validated@PLT
    cmp eax,-2                      /* draw_n cut off a partial scalar */
    je .Lsanitize_end
    cmp eax,-1
    je .Lbad_byte
    mov edx,eax
    mov rsi,r12
    mov ecx,2
    cmp eax,0x800
    jb .Lscalar
    inc ecx
    cmp eax,0x10000
    jb .Lscalar
    inc ecx
.Lscalar:
    add r12,rcx
    cmp edx,0x9f
    jbe .Lspace
    cmp edx,0x61c
    je .Lsanitize_next
    lea eax,[rdx-0x200e]
    cmp eax,1
    jbe .Lsanitize_next
    lea eax,[rdx-0x2028]
    cmp eax,1
    jbe .Lspace
    cmp eax,6
    jbe .Lsanitize_next
    lea eax,[rdx-0x2066]
    cmp eax,3
    jbe .Lsanitize_next
    mov rdi,rbp
    rep movsb
    mov rbp,rdi
    jmp .Lsanitize_next
.Lbad_byte:
    inc r12
    mov eax,'?'
    jmp .Lbyte
.Lsanitize_end:
    mov byte ptr [rbp],0
    mov rax,rbp
    sub rax,rbx
    add rsp,8
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

.type draw,@function
draw:
    mov r9d,RUN_BYTES
    jmp .Ldraw
.size draw,.-draw
.type draw_n,@function
draw_n:
.Ldraw:
    test rcx,rcx
    jz .Ldraw_empty
    test r9d,r9d
    jle .Ldraw_empty
    test edx,edx
    jle .Ldraw_empty
    cmp esi,[rip+.Lch]
    jae .Ldraw_empty
    mov eax,[rip+.Lcw]
    cmp edi,eax
    jge .Ldraw_empty
    movsxd rdi,edi
    mov edx,edx
    add rdx,rdi
    cmp rdx,rax
    cmovg rdx,rax
    test edx,edx
    jle .Ldraw_empty
    mov rax,[rip+.Lwire]
    cmp qword ptr [rax+8],MAX_WIRE
    jae .Ldraw_empty
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp,8
    mov ebx,edi                     /* current x */
    mov ebp,esi                     /* row */
    mov r12d,edx                    /* exclusive end column */
    mov r13d,r8d                    /* style */
    mov r14,rcx
    mov esi,RUN_BYTES
    cmp r9d,esi
    cmovb esi,r9d
    mov [rsp],esi
    /* A clean, simple span can be checked and fitted in one pass. Even
     * draw_n accepts early NUL, so issue no loads past it. Keep the copy
     * through scratch for wire aliases and for left-clipped runs. */
    test ebx,ebx
    js .Lnormal
    sub rcx,rax
    cmp rcx,24
    jb .Lnormal
    mov rcx,r14
    sub rcx,[rax]
    cmp rcx,[rax+16]
    jb .Lnormal
    xor r15d,r15d
    sub edx,ebx                       /* byte limit assuming ASCII */
.Lsimple_limit:
    cmp edx,esi
    cmova edx,esi
    lea ecx,[rdx-3]
    cmp r15d,ecx
    jge .Lsimple_ascii
.Lsimple_four:
    .rept 4
    movzx eax,byte ptr [r14+r15]
    sub eax,32
    cmp eax,94
    ja .Lsimple_other
    inc r15d
    .endr
    cmp r15d,ecx
    jl .Lsimple_four
    cmp r15d,edx
    jae .Lsimple_edge
.Lsimple_ascii:
    movzx eax,byte ptr [r14+r15]
    sub eax,32
    cmp eax,94
    ja .Lsimple_other
    inc r15d
    cmp r15d,edx
    jb .Lsimple_ascii
.Lsimple_edge:
    /* On clipping, one more ASCII byte (including NUL or a control
     * replaced with space) guarantees a break. Even a full line might
     * still take combining marks, selectors or zero-width clusters. */
    cmp r15d,esi
    jae .Lsimple_fit
    cmp byte ptr [r14+r15],0
    js .Lsimple_utf8
.Lsimple_fit:
    test r15d,r15d
    jz .Ldraw_done
    cmp dword ptr [rip+.Lplain],0
    je .Lemit_run
    /* Plain fast path contains only ASCII. */
    mov edi,ebx
    mov esi,ebp
    mov edx,r15d
    mov r8,[rip+.Lwire]
    mov r8d,[r8+8]
    call .Lascii_cells
    mov rdi,[rip+.Lwire]
    mov rsi,r14
    mov edx,r15d
    call g_string_append_len@PLT
    jmp .Ldraw_done
.Lsimple_other:
    add eax,32
    jz .Lsimple_fit
    cmp eax,128
    jb .Lnormal
.Lsimple_utf8:
    cmp dword ptr [rip+.Lplain],0
    jne .Lnormal
    /* Non-ASCII: require canonical UTF-8 and exclude all special cases
     * of .Lsanitize. Match only independent, positive-width graphemes:
     * utf8proc GCB=Other, InCB=None. All other classes restart on the
     * original path, so no guessed boundary survives a combining mark. */
    mov [rsp+4],edx
    lea rdi,[r14+r15]
    sub esi,r15d
    call g_utf8_get_char_validated@PLT
    cmp eax,0xa0
    jl .Lnormal
    cmp eax,0x61c
    je .Lnormal
    lea ecx,[rax-0x200e]
    cmp ecx,1
    jbe .Lnormal
    lea ecx,[rax-0x2028]
    cmp ecx,6
    jbe .Lnormal
    lea ecx,[rax-0x2066]
    cmp ecx,3
    jbe .Lnormal
    mov edi,eax
    call utf8proc_get_property@PLT
    movzx ecx,word ptr [rax+20]
    and ecx,0xff30                   /* GCB, InCB, width */
    mov edx,[rsp+4]
    cmp ecx,0x110
    je .Lsimple_one
    cmp ecx,0x120
    jne .Lnormal
    dec edx                          /* two-cell scalar */
.Lsimple_one:
    cmp r15d,edx                     /* no room; confirmed a break */
    jae .Lsimple_fit
    mov esi,[rsp]
    movzx eax,byte ptr [r14+r15]
    cmp eax,0xe0
    sbb ecx,ecx
    cmp eax,0xf0
    sbb ecx,0                        /* -2, -1, 0 */
    lea r15d,[r15+rcx+4]
    lea edx,[rdx+rcx+3]              /* UTF-8 byte count minus one cell */
    cmp r15d,edx
    jae .Lsimple_edge
    cmp r15d,esi
    jb .Lsimple_limit
    jmp .Lsimple_fit
.Lnormal:
    mov rdi,r14
    mov esi,[rsp]
    call .Lsanitize
    test eax,eax
    jz .Ldraw_done
    lea r14,[rip+.Lscratch]
    mov rdi,[rip+.Lwire]
    mov r15d,[rdi+8]                /* prospective start of preview bytes */
.Lwalk:
    cmp ebx,r12d
    jge .Lwalk_end
    cmp byte ptr [r14],0
    je .Lwalk_end
    /* ASCII fast path unless followed by a possible combining mark. */
    mov ecx,1
    mov eax,1
    cmp byte ptr [r14],0
    js .Lcomplex
    cmp byte ptr [r14+1],0
    js .Lcomplex
    test ebx,ebx
    js .Lgot_cluster
    cmp dword ptr [rip+.Lplain],0
    je .Ldraw_ansi
    /* In a sanitized preview, batch only ASCII bytes that are followed
     * by ASCII or NUL. Save a possible base for the grapheme scanner. */
    mov edx,r12d
    sub edx,ebx
.Lmore_ascii:
    cmp ecx,edx
    jae .Lpreview_span
    cmp byte ptr [r14+rcx],0
    je .Lpreview_span
    cmp byte ptr [r14+rcx+1],0
    js .Lpreview_span
    inc ecx
    jmp .Lmore_ascii
.Lpreview_span:
    mov edi,ebx
    mov esi,ebp
    mov edx,ecx
    mov r8d,r15d
    add ebx,ecx
    add r14,rcx
    add r15d,ecx
    call .Lascii_cells
    jmp .Lwalk
.Lcomplex:
    mov rdi,r14
    xor esi,esi
    call next_cluster@PLT
    test eax,eax
    jle .Lwalk_end
    mov [rsp],eax
    mov rdi,r14
    mov esi,eax
    call cells_n@PLT
    mov ecx,[rsp]
    test eax,eax
    jle .Lskip_cluster
.Lgot_cluster:
    lea edx,[rbx+rax]
    cmp edx,r12d
    jg .Lwalk_end
    test ebx,ebx
    js .Ladvance
    cmp dword ptr [rip+.Lplain],0
    je .Ldraw_ansi
    mov [rsp],ecx
    mov [rsp+4],eax
    mov edi,ebx
    mov esi,ebp
    mov edx,eax
    call .Lerase
    mov ecx,[rsp]
    mov [rax],r15d
    mov [rax+4],ecx
    mov edx,[rsp+4]
    add ebx,edx
    dec edx
    jz .Lskip_cluster
.Ltails:
    mov dword ptr [rax+rdx*8+4],-1
    dec edx
    jnz .Ltails
    jmp .Lskip_cluster
.Ladvance:
    add ebx,eax
.Lskip_cluster:
    add r14,rcx
    add r15d,ecx
    jmp .Lwalk
.Lwalk_end:
    /* Store the consumed prefix only; the grid holds offsets, never pointers
     * that a GString growth or the next use of scratch could invalidate. */
    cmp dword ptr [rip+.Lplain],0
    je .Ldraw_done
    lea rsi,[rip+.Lscratch]
    mov rdx,r14
    sub rdx,rsi
    jz .Ldraw_done
    mov rdi,[rip+.Lwire]
    call g_string_append_len@PLT
    jmp .Ldraw_done
.Ldraw_ansi:
    /* A run starts on a whole printable grapheme. Width and right clipping
     * come from the same grapheme implementation as layout and hit testing. */
    mov rdi,r14
    mov esi,r12d
    sub esi,ebx
    call fit_bytes@PLT
    test eax,eax
    jle .Ldraw_done
    mov r15d,eax
.Lemit_run:
    mov edi,ebx
    mov esi,ebp
    mov edx,r13d
    mov rcx,r14
    mov r8d,r15d
    call .Lcursor
.Ldraw_done:
    add rsp,8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
.Ldraw_empty:
    ret
.size draw_n,.-draw_n

/* Materialize a full preview (including empty rows and right padding) from
 * the final grid. The upload buffer is not used for graphics in this mode. */
.Ldump:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    lea r12,[rip+.Lgrid]
    mov rax,[rip+.Lwire]
    mov r13,[rax]
    mov r14,[rip+.Luploads]
    mov rdi,r14
    xor esi,esi
    call g_string_truncate@PLT
    mov ebp,[rip+.Lch]
    test ebp,ebp
    jz .Ldump_done
.Ldump_row:
    mov ebx,[rip+.Lcw]
    test ebx,ebx
    jz .Lnewline
.Ldump_cell:
    mov rdi,r14
    mov edx,[r12+4]
    test edx,edx
    jz .Ldump_space
    cmp edx,-1
    je .Ldump_next
    cmp edx,-2
    je .Ldump_rule
    /* Adjacent grid cells often still address one contiguous slice of
     * wire. Stop at any overwritten cell, continuation or row end. */
    mov esi,[r12]
.Ldump_text_more:
    cmp ebx,1
    je .Ldump_text
    lea eax,[rsi+rdx]
    cmp [r12+8],eax
    jne .Ldump_text
    mov ecx,[r12+12]
    test ecx,ecx
    jle .Ldump_text
    add edx,ecx
    add r12,8
    dec ebx
    jmp .Ldump_text_more
.Ldump_text:
    add rsi,r13
    jmp .Ldump_append
.Ldump_space:
    lea rsi,[rip+.Lspaces]
    mov ecx,1
    jmp .Ldump_repeat
.Ldump_rule:
    lea rsi,[rip+.Lrules]
    mov ecx,3
.Ldump_repeat:
    mov eax,edx
    mov edx,ecx
.Ldump_more:
    cmp ebx,1
    je .Ldump_append
    cmp [r12+12],eax
    jne .Ldump_append
    add edx,ecx
    add r12,8
    dec ebx
    jmp .Ldump_more
.Ldump_append:
    call g_string_append_len@PLT
.Ldump_next:
    add r12,8
    dec ebx
    jnz .Ldump_cell
.Lnewline:
    mov rdi,r14
    mov esi,10
    call g_string_append_c@PLT
    dec ebp
    jnz .Ldump_row
.Ldump_done:
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

/* One frame, normally one writev. Retry EINTR and short writes even if the
 * kernel split a frame inside a UTF-8 sequence or a base64 image upload. */
.type present,@function
present:
    push rbx
    push rbp
    sub rsp,40
    mov rbx,rsp
    mov ebp,1
    cmp dword ptr [rip+.Lplain],0
    je .Lansi_end
    call .Ldump
    jmp .Liov
.Lansi_end:
    mov rdi,[rip+.Lwire]
    lea rsi,[rip+.Lfinish]
    call g_string_append@PLT
    mov rax,[rip+.Lwire]
    movdqu xmm0,[rax]
    movdqu [rsp+16],xmm0
    inc ebp
.Liov:
    mov rax,[rip+.Luploads]
    movdqu xmm0,[rax]
    movdqu [rsp],xmm0
.Lsend:
    mov edi,1
    mov rsi,rbx
    mov edx,ebp
    call writev@PLT
    test rax,rax
    js .Lwrite_error
    jz .Lpresent_done
.Lconsume:
    cmp rax,[rbx+8]
    jb .Lshort
    sub rax,[rbx+8]
    add rbx,16
    dec ebp
    jnz .Lconsume
    jmp .Lpresent_done
.Lshort:
    add [rbx],rax
    sub [rbx+8],rax
    jmp .Lsend
.Lwrite_error:
    call __errno_location@PLT
    cmp dword ptr [rax],4
    je .Lsend
    cmp dword ptr [rax],11          /* EAGAIN on nonblocking stdout */
    jne .Lpresent_done
    mov dword ptr [rsp+32],1        /* struct pollfd: stdout, POLLOUT */
    mov dword ptr [rsp+36],4
    lea rdi,[rsp+32]
    mov esi,1
    mov edx,1000
    call poll@PLT
    test eax,eax
    jg .Lsend
.Lpresent_done:
    add rsp,40
    pop rbp
    pop rbx
    ret
.size present,.-present

/* EL, in exactly the INK colors used for ED, preserves unchanged controls
 * and the rail. Clear through status; footer covers itself separately. */
.pushsection .rodata
.Lerase_line: .ascii "\033[K"
.popsection
.text
.globl next_clear_page
.hidden next_clear_page
next_clear_page:
    push rbx
    mov ebx,[rip+body_y]
.Lturn_row:
    mov edi,[rip+rail]
    mov esi,ebx
    xor edx,edx
    lea rcx,[rip+.Lerase_line]
    mov r8d,3
    call .Lcursor
    inc ebx
    lea eax,[rbx+1]
    cmp eax,[rip+rows]
    jl .Lturn_row
    pop rbx
    ret
