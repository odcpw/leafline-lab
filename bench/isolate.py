"""Local test process guard. Never relax a parent filter."""
import ctypes, os, struct, sys

def guard():
    # Test-only, Linux AMD64: AF_UNIX communication only. No network ioctls or io_uring.
    if sys.platform!='linux' or os.uname().machine!='x86_64':raise RuntimeError('Linux x86-64 only')
    prctl=ctypes.CDLL(None,use_errno=True).prctl
    def restrict(rows):
        buf=ctypes.create_string_buffer(b''.join(struct.pack('HBBI',*r) for r in rows))
        prog=ctypes.create_string_buffer(struct.pack('HP',len(rows),ctypes.addressof(buf)))
        if prctl(22,2,ctypes.byref(prog),0,0):raise RuntimeError('seccomp required')
    if prctl(38,1,0,0,0):raise RuntimeError('no_new_privs required')
    deny=(6,0,0,0x50001);allow=(6,0,0,0x7fff0000)
    restrict([(32,0,0,4),(21,1,0,0xc000003e),deny,(32,0,0,0),(53,0,1,0x40000000),deny,allow])
    restrict([(32,0,0,0),(21,1,0,41),(21,0,3,53),(32,0,0,16),(21,1,0,1),deny,allow])
    restrict([(32,0,0,0),(21,4,0,425),(21,0,4,16),(32,0,0,24),(84,0,0,0xff00),(21,0,1,0x8900),deny,allow])
