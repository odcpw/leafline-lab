#include "compat/redirect.inc"
.globl __wrap_adler32
.type __wrap_adler32,@function
__wrap_adler32:
    mov edx,edx
    jmp az_adler32@PLT
.size __wrap_adler32,.-__wrap_adler32
redirect adler32_z,az_adler32
redirect compressBound,az_compressBound
redirect compressBound_z,az_compressBound
redirect compress,az_compress
redirect compress_z,az_compress
redirect compress2,az_compress2
redirect compress2_z,az_compress2
redirect uncompress,az_uncompress
redirect uncompress_z,az_uncompress
redirect uncompress2,az_uncompress2
redirect uncompress2_z,az_uncompress2
