/* Reader-only database API.  One outstanding statement per connection, as
 * used in store.S.  All state is per-connection; no process-wide lock state. */
.intel_syntax noprefix
.section .note.GNU-stack,"",@progbits

.macro enter5 n=0
  push rbx
  push r12
  push r13
  push r14
  push r15
  .if \n
    sub rsp,\n
  .endif
.endm
.macro leave5 n=0
  .if \n
    add rsp,\n
  .endif
  pop r15
  pop r14
  pop r13
  pop r12
  pop rbx
  ret
.endm
.macro public name
  .text
  .globl \name
  .type \name,@function
\name:
.endm
.macro endfn name
  .size \name,.-\name
.endm

.equ BUSY,5
.equ NOMEM,7
.equ IOERR,10
.equ CORRUPT,11
.equ FULL,13
.equ CANTOPEN,14
.equ TOOBIG,18
.equ CONSTRAINT,19
.equ MISMATCH,20
.equ MISUSE,21
.equ RANGE,25
.equ ROW,100
.equ DONE,101
.equ MAX_ROWS,1000000
.equ MAX_FILE,1073741824

/* Connection begins with the AedDB from deps/abi/sql.md. */
.equ VERSION,0
.equ CHANGE,8
.equ BOOKS,16
.equ MARKS,48
.equ PREFS,80
.equ ROOTS,112
.equ DB_SIZE,144
.equ FIRST,0
.equ LAST,8
.equ COUNT,16
.equ NEXT,0
.equ ROWID,8
.equ F,16
.equ D_FD,144
.equ D_DIR,148
.equ D_NAME,152
.equ D_PARENT,160
.equ D_WAIT,168
.equ D_TX,172               /* 0 idle, 1 immediate, 2 implicit select */
.equ D_REV,176
.equ D_IMG,184              /* last observed *committed* file contents */
.equ D_LEN,192
.equ D_STMT,200
.equ D_DIRTY,208
.equ D_CLOSED,212
.equ D_FATAL,216
.equ D_SIZE,224

/* Statement, retaining owned bindings over resets. */
.equ S_DB,0
.equ S_META,8
.equ S_RC,16
.equ S_STATE,20             /* 0 ready, 1 result, 2 done, 3 error */
.equ S_MASK,24
.equ S_BIND,32
.equ S_CUR,176
.equ S_DATA,184
.equ S_ROWS,192
.equ S_POS,200
.equ S_COUNT,208
.equ S_INDEX,216             /* primary key index across resets */
.equ S_CAP,224
.equ S_CACHE,232              /* last foreign key / insertion cursor */
.equ S_SIZE,240

#include "queries.inc"
#include "files.inc"
#include "rows.inc"
#include "statement.inc"
