/* Linux AMD64 SysV; all numeric fields are uint32 unless marked Q (64-bit).
 * Pointers are Q; UTF-8 strings are NUL-terminated; returned owned strings
 * are g_free-able; GPtrArray starts with { Q pointers; u32 length; }.
 * All spot/block/row/TOC/figure indices are ZERO based. */
.intel_syntax noprefix
.section .note.GNU-stack,"",@progbits
.text
.equ PA_DATA,0
.equ PA_LEN,8
/* Book: owned, all arrays initialized even if empty. */
.equ B_PATH,0     /* Q absolute */
.equ B_TITLE,8    /* Q */
.equ B_AUTHOR,16  /* Q */
.equ B_DESC,24    /* Q */
.equ B_CHS,32     /* Q GPtrArray Chapter* */
.equ B_TOC,40     /* Q GPtrArray Dest* */
.equ B_COVER,48   /* Q GBytes* encoded or NULL */
.equ B_ZIP,56     /* Q zip_t* or NULL */
.equ B_START,64   /* embedded Spot */
.equ B_SIZE,80
.equ C_TITLE,0    /* Q */
.equ C_BLOCKS,8   /* Q GPtrArray char*; at least 1 block; figure has its own block [alt text] */
.equ C_FIGS,16    /* Q GPtrArray Figure* in order */
.equ C_STYLES,24  /* Q GPtrArray Span* */
.equ C_ANCHORS,32 /* Q GHashTable g_str_hash/equal, owned char* id -> Spot* */
.equ C_PATH,40    /* Q zip document path, "" for TXT */
.equ C_FLAGS,48   /* bit 0 bodymatter; bit 1 frontmatter */
.equ C_SIZE,56
.equ F_PATH,0     /* Q archive image path or NULL */
.equ F_BYTES,8    /* Q GBytes* embedded or NULL */
.equ F_BLOCK,16
.equ F_W,20       /* cached pixel sizes, 0 unknown */
.equ F_H,24
.equ F_SIZE,32
.equ S_BLOCK,0
.equ S_FROM,4     /* inclusive byte */
.equ S_TO,8       /* exclusive byte */
.equ S_FLAGS,12   /* bit 0 bold; bit 1 italic; bit 2 heading */
.equ S_SIZE,16
.equ P_CH,0
.equ P_BLOCK,4
.equ P_OFF,8      /* byte within block */
.equ P_SIZE,12
.equ D_POS,0      /* embedded Spot */
.equ D_TITLE,16   /* Q */
.equ D_SIZE,24
/* Volume: owned by global volumes GPtrArray, ordered MRU. */
.equ V_ID,0       /* Q SQLite row id */
.equ V_PATH,8     /* Q */
.equ V_TITLE,16   /* Q */
.equ V_AUTHOR,24  /* Q */
.equ V_THUMB,32   /* Q cache path, "" if none */
.equ V_POS,40     /* embedded Spot */
.equ V_START,52   /* embedded Spot */
.equ V_PCT,64     /* actual percent */
.equ V_FIN,68     /* finished override */
.equ V_HIDE,72
.equ V_ADDED,80   /* Q monotonic added */
.equ V_STAMP,88   /* Q stat token */
.equ V_SIZE,96
/* Mark: bookmark if M_END=0, annotation otherwise. */
.equ M_POS,0
.equ M_END,12
.equ M_LABEL,16   /* Q */
.equ M_NOTE,24    /* Q */
.equ M_SIZE,32
/* Typeset/preferences, order identical to settings UI */
.equ T_WIDTH,0
.equ T_MARGIN,4
.equ T_GAP,8
.equ T_INDENT,12
.equ T_LEAD,16
.equ T_THEME,20
.equ T_GRID,24
.equ T_CATALOG,28
.equ T_FOCUS,32
.equ T_SIZE,36
/* Line: allocated by layout, no text copy */
.equ L_BLOCK,0
.equ L_FROM,4
.equ L_TO,8
.equ L_INDENT,12
.equ L_HEIGHT,16
.equ L_FIG,20     /* signed figure index; -1 text; -2 spacer */
.equ L_SIZE,24
/* Input: Unicode scalar or special. Ctrl codes returned raw 1..26, backspace=127; Escape 27; tab 9; Enter 13 */
.equ K_UP,0x110000
.equ K_DOWN,0x110001
.equ K_LEFT,0x110002
.equ K_RIGHT,0x110003
.equ K_HOME,0x110004
.equ K_END,0x110005
.equ K_PGUP,0x110006
.equ K_PGDN,0x110007
.equ K_DEL,0x110008
.equ K_BTAB,0x110009
.equ K_F1,0x11000a
.equ K_MENU,0x11000b
.equ K_MOUSE,0x11000c
.equ K_PASTE,0x11000d
.equ K_SIZE,0x11000e
.equ K_QUIT,0x11000f
.equ K_ESC,27
.equ K_TAB,9
.equ K_BS,127
.equ K_ENTER,13
/* screen styles: low 4 bits ink; bit4 panel bg; bit5 bold,6 italic,7 underline,8 selected */
.equ INK,0
.equ DIM,1
.equ ACCENT,2
.equ RULE,3
.equ PANEL,16
.equ BOLD,32
.equ ITALIC,64
.equ UNDER,128
.equ SEL,256
/* panels */
.equ READ,0
.equ CONTENTS,1
.equ MARKS,2
.equ NOTES,3
.equ FIND,4
.equ ALLFIND,5
.equ FILES,6
.equ PATHBOX,7
.equ NOTE,8
.equ SETTINGS,9
.equ HELP,10
.equ COMMANDS,11
.equ CONTEXT,12
.equ COVER,13
.equ PICTURE,14
.equ SHELF,20
.equ DETAIL,21
.equ SHELFMENU,22
.equ CONFIRM,23
/* hit testing main-owned zones, most recently added wins */
.equ Z_KEY,1       /* arg=key */
.equ Z_TOC,2       /* arg=TOC index */
.equ Z_LINE,3      /* arg=logical line index, zone starts after indent */
.equ Z_FIG,4       /* arg=figure index */
.equ Z_ITEM,5      /* arg=visible list item index */
.equ Z_MENU,6      /* arg=shelf menu item index */
.equ ID_SIDE,0x123456
.equ ID_VIEW,0x123457
.equ ID_GRID,0x130000
.equ ID_FIG,0x140000
/* Common panel option type (choices) */
.equ O_LABEL,0     /* Q owned display label required */
.equ O_HINT,8      /* Q owned nullable */
.equ O_PATH,16     /* Q owned nullable */
.equ O_ID,24       /* command key, mark index, folder boolean, etc */
.equ O_POS,28      /* embedded Spot */
.equ O_END,40      /* byte end */
.equ O_SIZE,48
.equ K_REMOVE,0x110020  /* remove current highlight */
.equ K_REVEAL,0x110021
.equ K_RESET,0x110022
.equ K_ROOT,0x110023
