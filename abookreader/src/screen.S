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
.Lposition:   .asciz "\033[%u;%uH\033[0m"
.Lforeground: .asciz "\033[38;2;%u;%u;%um"
.Lbackground: .asciz "\033[48;2;%u;%u;%um"
.Lbold:       .asciz "\033[1m"
.Litalic:     .asciz "\033[3m"
.Lunderline:  .asciz "\033[4m"
.Lreverse:    .asciz "\033[7m"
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

/* Append one RGB SGR. edi packed RGB, rsi format. */
.Lsgr:
    movzx r8d,dil
    mov ecx,edi
    shr ecx,8
    and ecx,255
    mov edx,edi
    shr edx,16
    mov rdi,[rip+.Lwire]
    xor eax,eax
    jmp g_string_append_printf@PLT

/* Set cursor and all rendition state explicitly. An intervening Kitty run
 * or a previous italic span cannot leak state into the next draw. */
.Lcursor:
    push rbx
    mov ebx,edx
    lea ecx,[rdi+1]
    lea edx,[rsi+1]
    mov rdi,[rip+.Lwire]
    lea rsi,[rip+.Lposition]
    xor eax,eax
    call g_string_append_printf@PLT
    cmp dword ptr [rip+.Lpalette+MONO],0
    jne .Lmono_style
    mov edi,ebx
    call .Lbg
    mov edi,eax
    lea rsi,[rip+.Lbackground]
    call .Lsgr
    mov eax,ebx
    and eax,3
    /* Default selected rows are bold. A text selection is underlined
     * instead; explicit byline/progress inks keep their own styling. */
    test ebx,SEL
    jz .Lnormal_ink
    test ebx,UNDER|3
    jnz .Lnormal_ink
    or ebx,BOLD
.Lnormal_ink:
    lea rcx,[rip+.Lpalette]
    mov edi,[rcx+rax*4]
    lea rsi,[rip+.Lforeground]
    call .Lsgr
    jmp .Lattrs
.Lmono_style:
    test ebx,SEL
    jz .Lattrs
    mov rdi,[rip+.Lwire]
    lea rsi,[rip+.Lreverse]
    call g_string_append@PLT
.Lattrs:
    test ebx,BOLD
    jz .Lnot_bold
    mov rdi,[rip+.Lwire]
    lea rsi,[rip+.Lbold]
    call g_string_append@PLT
.Lnot_bold:
    test ebx,ITALIC
    jz .Lnot_italic
    mov rdi,[rip+.Lwire]
    lea rsi,[rip+.Litalic]
    call g_string_append@PLT
.Lnot_italic:
    test ebx,UNDER
    jz .Lcursor_done
    mov rdi,[rip+.Lwire]
    lea rsi,[rip+.Lunderline]
    call g_string_append@PLT
.Lcursor_done:
    pop rbx
    ret

.type begin_frame,@function
begin_frame:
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
    call .Lcursor
    mov rdi,[rip+.Lwire]
    lea rsi,[rip+.Lclear]
    add rsp,8
    jmp g_string_append@PLT
.size begin_frame,.-begin_frame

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
    call .Lcursor
    mov rdi,[rip+.Lwire]
    mov edx,r12d
    lea rsi,[rip+.Lspaces]
    test r15d,r15d
    jz .Lrect_append
    lea rsi,[rip+.Lrules]
    lea edx,[r12+r12*2]
.Lrect_append:
    call g_string_append_len@PLT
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
    mov rdi,rcx
    mov esi,RUN_BYTES
    cmp r9d,esi
    cmovb esi,r9d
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
    jns .Lgot_cluster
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
    mov edi,ebx
    mov esi,ebp
    mov edx,r13d
    call .Lcursor
    mov rdi,[rip+.Lwire]
    mov rsi,r14
    mov edx,r15d
    call g_string_append_len@PLT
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
    mov esi,[r12]
    add rsi,r13
    jmp .Ldump_append
.Ldump_space:
    lea rsi,[rip+.Lspaces]
    mov edx,1
    jmp .Ldump_append
.Ldump_rule:
    lea rsi,[rip+.Lrules]
    mov edx,3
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
