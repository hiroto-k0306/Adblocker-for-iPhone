#!/usr/bin/env python3
"""Optional smoke test: compile bundled rules in WebKitGTK, without making any requests."""
import ctypes as C
from pathlib import Path
import sys, tempfile

w = C.CDLL("libwebkit2gtk-4.1.so.0")
glib = C.CDLL("libglib-2.0.so.0")
P = C.c_void_p
S = C.c_char_p
I = C.c_int

class Error(C.Structure):
    _fields_ = [("domain", C.c_uint32), ("code", I), ("message", S)]

def call(lib, name, ret, *args):
    f = getattr(lib, name)
    f.argtypes = args
    f.restype = ret
    return f

def compile_rules(data):
    loop = call(glib,"g_main_loop_new",P,P,I)(None,0)
    result = []
    with tempfile.TemporaryDirectory(prefix="nagi-") as directory:
        store = call(w,"webkit_user_content_filter_store_new",P,S)(directory.encode())
        b = call(glib,"g_bytes_new",P,S,C.c_size_t)(data,len(data))
        @C.CFUNCTYPE(None,P,P,P)
        def finish(store,res,ud):
            error = C.POINTER(Error)()
            compiled = call(w,"webkit_user_content_filter_store_save_finish",P,P,P,C.POINTER(C.POINTER(Error)))(store,res,C.byref(error))
            if not compiled and error:
                print(error.contents.message.decode(), file=sys.stderr)
            result.append(bool(compiled))
            call(glib,"g_main_loop_quit",None,P)(loop)
        call(w,"webkit_user_content_filter_store_save",None,P,S,P,P,P,P)(store,b"nagi",b,None,finish,None)
        call(glib,"g_main_loop_run",None,P)(loop)
    return result == [True]

if __name__ == "__main__":
    path = Path(__file__).resolve().parents[1] / "Extension" / "blockerList.json"
    print(f"WebKitGTK {w.webkit_get_major_version()}.{w.webkit_get_minor_version()}.{w.webkit_get_micro_version()}")
    if not compile_rules(path.read_bytes()):
        raise SystemExit("Failed to compile bundled list")
    print("PASS: compiled blockerList.json")
