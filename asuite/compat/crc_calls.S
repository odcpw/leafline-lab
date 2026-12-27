#include "compat/redirect.inc"
/* zlib's legacy third argument is unsigned int, not size_t. */
.globl __wrap_crc32
.type __wrap_crc32,@function
__wrap_crc32:
    mov edx,edx
    jmp az_crc32@PLT
.size __wrap_crc32,.-__wrap_crc32
redirect crc32_z,az_crc32
