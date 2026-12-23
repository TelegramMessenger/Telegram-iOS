// The JSC backend's ways between the neutral value types (Sources/Engine/Value.h) and JSC's values. Only the backend
// (Sources/Engine/JSC/) and its tests (Tests/JSC/) use them: build-system/Make/QuickJSImportCheck.py fails any other
// file that names JavaScriptCore.
#pragma once

#include <JavaScriptCore/JavaScriptCore.h>

#include "Sources/Engine/JSC/JSCCx.h"
#include "Sources/Engine/JSC/JSCHeap.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"

namespace wr::jsc {

/// JSC's undefined, a constant on 64 bits (an immediate): taken once, from the first context.
inline JSValueRef& undefinedRef() {
    static JSValueRef undefined = nullptr;
    return undefined;
}

/// The bits of `v`: the ref itself, undefined (and nullptr) as all zero.
inline ValueBits bits(JSValueRef v) {
    ValueBits b;
    b.word[0] = v == undefinedRef() ? 0 : uint64_t(reinterpret_cast<uintptr_t>(v));
    return b;
}

/// The JSValueRef `b` stands for (undefined for all zero), for JSC to take.
inline JSValueRef value(const ValueBits& b) {
    return b.word[0] ? ref(b) : undefinedRef();
}

inline JSValueRef raw(const Local& v) { return value(v.bits()); }
inline JSValueRef raw(const Value& v) { return value(v.bits()); }
/// For an object known to be one (JSC's API takes JSObjectRef).
inline JSObjectRef object(const Local& v) { return const_cast<JSObjectRef>(reinterpret_cast<const OpaqueJSValue*>(raw(v))); }
inline JSObjectRef object(JSValueRef v) { return const_cast<JSObjectRef>(reinterpret_cast<const OpaqueJSValue*>(v)); }

inline JSCCx& engine(Cx* cx) { return static_cast<JSCCx&>(*cx); }

/// A JSC string of `s`'s characters (ASCII without NUL through UTF-8, so JSC keeps it 8-bit; the rest as UTF-16). The
/// caller releases it.
JSStringRef makeJSString(const String& s);
/// The first `limit` units of a JSC string as the runtime's String, latin1 when every unit fits a byte.
String stringFrom(Cx* cx, JSStringRef js, size_t limit);

} // namespace wr::jsc
