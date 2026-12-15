import ctypes
import errno
import os
import sys

stage, target = map(os.fsencode, sys.argv[1:])
libc = ctypes.CDLL(None, use_errno=True)
renameat2 = libc.renameat2
renameat2.argtypes = (ctypes.c_int, ctypes.c_char_p,
                      ctypes.c_int, ctypes.c_char_p, ctypes.c_uint)
renameat2.restype = ctypes.c_int
at_fdcwd = -100
rename_exchange = 2
rename_noreplace = 1
flags = rename_exchange if os.path.lexists(target) else rename_noreplace
if renameat2(at_fdcwd, stage, at_fdcwd, target, flags) != 0:
    error = ctypes.get_errno()
    print(f"atomic trust-lists replacement failed: {os.strerror(error)} "
          f"(errno {error})", file=sys.stderr)
    sys.exit(1)
