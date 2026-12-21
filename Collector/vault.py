"""One local, non-synchronizing macOS Keychain item. No command-line secrets."""
from contextlib import ExitStack
import ctypes as c
import json
import sys

SERVICE = b"local.zeekr.ownerjournal.collector"
ACCOUNT = b"owner-session"
NOT_FOUND = -25300


class VaultError(Exception):
    pass


def _request(action, data=None):
    cf = c.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
    sec = c.CDLL("/System/Library/Frameworks/Security.framework/Security")
    ref, size, status = c.c_void_p, c.c_long, c.c_int32

    def bind(lib, name, result, *args):
        fn = getattr(lib, name)
        fn.argtypes, fn.restype = args, result
        return fn

    release = bind(cf, "CFRelease", None, ref)
    dictionary = bind(cf, "CFDictionaryCreateMutable", ref, ref, size, ref, ref)
    put = bind(cf, "CFDictionarySetValue", None, ref, ref, ref)
    string = bind(cf, "CFStringCreateWithCString", ref, ref, c.c_char_p, c.c_uint32)
    keys = c.addressof(c.c_byte.in_dll(cf, "kCFTypeDictionaryKeyCallBacks"))
    values = c.addressof(c.c_byte.in_dll(cf, "kCFTypeDictionaryValueCallBacks"))

    def key(name):
        return ref.in_dll(sec, name)

    with ExitStack() as stack:
        def own(value):
            if not value:
                raise VaultError()
            stack.callback(release, value)
            return value

        query = own(dictionary(None, 0, keys, values))
        put(query, key("kSecClass"), key("kSecClassGenericPassword"))
        put(query, key("kSecAttrService"), own(string(None, SERVICE, 0x08000100)))
        put(query, key("kSecAttrAccount"), own(string(None, ACCOUNT, 0x08000100)))
        put(query, key("kSecAttrSynchronizable"), ref.in_dll(cf, "kCFBooleanFalse"))
        if not sys.stdin.isatty():
            put(query, key("kSecUseAuthenticationUI"), key("kSecUseAuthenticationUIFail"))
        if action == "load":
            put(query, key("kSecReturnData"), ref.in_dll(cf, "kCFBooleanTrue"))
            item = ref()
            result = bind(sec, "SecItemCopyMatching", status, ref, c.POINTER(ref))(query, c.byref(item))
            if result == 0:
                own(item)
                length = bind(cf, "CFDataGetLength", size, ref)(item)
                ptr = bind(cf, "CFDataGetBytePtr", ref, ref)(item)
                if not ptr or length <= 0:
                    raise VaultError()
                return c.string_at(ptr, length)
        elif action == "save":
            value = own(bind(cf, "CFDataCreate", ref, ref, c.c_char_p, size)(None, data, len(data)))
            changes = own(dictionary(None, 0, keys, values))
            put(changes, key("kSecValueData"), value)
            result = bind(sec, "SecItemUpdate", status, ref, ref)(query, changes)
            if result == NOT_FOUND:
                put(query, key("kSecValueData"), value)
                result = bind(sec, "SecItemAdd", status, ref, ref)(query, None)
        elif action == "delete":
            result = bind(sec, "SecItemDelete", status, ref)(query)
        else:
            raise VaultError()
        if result != 0 and not (result == NOT_FOUND and action != "save"):
            raise VaultError()


def load() -> dict | None:
    raw = _request("load")
    if raw is None:
        return None
    try:
        obj = json.loads(raw)
    except (ValueError, RecursionError):
        raise VaultError() from None
    if not isinstance(obj, dict):
        raise VaultError()
    return obj


def save(obj: dict) -> None:
    if not isinstance(obj, dict):
        raise VaultError()
    try:
        data = json.dumps(obj, separators=(",", ":"), allow_nan=False).encode()
    except (TypeError, ValueError, RecursionError):
        raise VaultError() from None
    _request("save", data)


def delete() -> None:
    _request("delete")
