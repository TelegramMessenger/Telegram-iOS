// The QuickJS backend's ways between the neutral value types (Sources/Engine/Value.h, String.h, Atom.h, and the platform
// objects' handles) and QuickJS's values and atoms. Only the backend (Sources/Engine/QuickJS/) and its tests
// (Tests/QuickJS/) use them: build-system/Make/QuickJSImportCheck.py fails any other file that does.
#pragma once

#include <type_traits>
#include <utility>

#include "quickjs.h"
#include "Sources/Engine/Atom.h"
#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Sources/Engine/QuickJS/QuickJSHeap.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Support/PlatformObject.h"

namespace wr::qjs {

// Values.
/// Borrowed. A const value, so that an assignment to it (which would change a copy) does not compile.
inline const JSValue raw(const Value& v) { return value(v.bits()); }
inline const JSValue raw(const Local& v) { return value(v.bits()); }
inline const JSValue raw(const Held& h) { return value(h.bits()); }
inline const JSValue raw(const Root& r) { return value(r.bits()); }
/// Takes over `v`.
inline Value adopt(Cx* cx, JSValue v) { return Value::adoptBits(cx, bits(v)); }
inline Value dup(Cx* cx, JSValueConst v) { return adopt(cx, JS_DupValue(raw(cx), v)); }
/// A new reference.
inline JSValue newRef(const Value& v) { return v.context() ? JS_DupValue(raw(v.context()), raw(v)) : JS_UNDEFINED; }
inline JSValue newRef(const Local& v) { return v.context() ? JS_DupValue(raw(v.context()), raw(v)) : JS_UNDEFINED; }
/// Gives the reference up.
inline JSValue release(Value& v) { return value(v.releaseBits()); }
inline JSValue release(Value&& v) { return value(v.releaseBits()); }
inline JSValue release(Local& v) { return value(v.releaseBits()); }
inline JSValue release(Local&& v) { return value(v.releaseBits()); }
/// Held::set / Root::set, taking over a QuickJS value.
inline void set(Held& h, PlatformObject& owner, JSValue owned) { h.adoptBits(owner, bits(owned)); }
inline void set(Root& r, Heap& heap, JSValue owned) { r.adoptBits(heap, bits(owned)); }
/// A new edge of `owner`, taking over `owned` (for a list of edges).
/// HeldCallback (Sources/Support/Callbacks.h): borrowed, and set taking over a QuickJS value (an edge of `owner`, or a
/// root through a heap).
template <class C, class = decltype(std::declval<std::remove_const_t<C>&>().held())>
inline const JSValue raw(const C& c) { return value(c.bits()); }
template <class C, class = decltype(std::declval<C&>().held())>
inline void set(C& c, PlatformObject& owner, JSValue owned) { c.held().adoptBits(owner, bits(owned)); }
template <class C, class = decltype(std::declval<C&>().held())>
inline void set(C& c, Heap& heap, JSValue owned) { reinterpret_cast<Root&>(c.held()).adoptBits(heap, bits(owned)); }
/// Drops the edge (or root) without releasing it: its reference was handed on.
inline void forget(Held& h) { h.forgetBits(); }
inline void forget(Root& r) { r.forgetBits(); }
inline Held held(PlatformObject& owner, JSValue owned) {
    Held h;
    h.adoptBits(owner, bits(owned));
    return h;
}

// Strings.
/// Borrowed; JS_UNDEFINED for the default String.
/// ToString(v), flattened. Throws Thrown.
String stringFromJS(Cx* cx, JSValueConst v);
/// ToString(v)'s first `maxUnits` code units (Cx::toStringPrefix): the whole string, with its twin, when it is no longer.
/// Throws Thrown.
String stringPrefixFromJS(Cx* cx, JSValueConst v, size_t maxUnits);
/// Takes over a string value, flattening a rope. Throws Thrown.
String adoptString(Cx* cx, JSValue v);
String stringFromAtom(Cx* cx, JSAtom atom);
/// A new reference ("" for the default).
JSValue stringToJS(const String& s, Cx* cx);
/// A new engine string of `s`'s characters (stringToJS without the twin).
JSValue makeJSString(const String& s, Cx* cx);
/// JS_GetStringView into the neutral view: false (and *out untouched) for a rope or a non-string.
inline bool stringView(JSValueConst v, StringView* out) {
    JSStringView w{nullptr, nullptr, 0};
    if (!JS_GetStringView(v, &w)) {
        return false;
    }
    *out = StringView{w.latin1, w.utf16, w.length};
    return true;
}

// Atoms.
/// A QuickJS atom a frame owns (the runtime's names are Atom, Sources/Engine/AtomTable.h).
struct OwnedAtom {
    OwnedAtom(JSContext* ctx, JSAtom atom) : ctx(ctx), atom(atom) {}
    ~OwnedAtom() { JS_FreeAtom(ctx, atom); }
    OwnedAtom(const OwnedAtom&) = delete;
    OwnedAtom& operator=(const OwnedAtom&) = delete;
    JSContext* ctx;
    JSAtom atom;
};

// Platform objects.
/// The class id of interface `iface` in the context's runtime.
JSClassID classIdFor(Cx* ctx, uint16_t iface);
/// Sets a new object's payload: the object owns it from now on.
void attachPayload(Cx* ctx, JSValue object, PlatformObject* payload);
/// The payload of an object known to be a live platform object of ours.
PlatformObject* payloadOfKnown(JSValueConst v);
/// The payload of `v` if it is a platform object of this runtime (any interface).
PlatformObject* payloadOf(Cx* ctx, JSValueConst v);
/// The payload of `v` if it is a platform object of this runtime implementing `iface` (its interface or an ancestor).
PlatformObject* payloadImplementing(Cx* ctx, JSValueConst v, uint16_t iface);
bool isPlatformObject(Cx* ctx, JSValueConst v);
/// The class hooks every interface's class shares.
void finalizePlatformObject(JSRuntime* rt, JSValueConst v);
void tracePlatformObject(JSRuntime* rt, JSValueConst v, JS_MarkFunc* mark);
/// The payload's object. Borrowed: the object owns the payload.
inline JSValueConst object(const PlatformObject& p) { return value(p.objectBits()); }
/// Gives the reference up, as the object value (JS_NULL when empty).
template <class T>
JSValue release(Ref<T>& r) {
    T* p = r.leak();
    return p ? object(*p) : JS_NULL;
}
template <class T>
JSValue release(Ref<T>&& r) {
    T* p = r.leak();
    return p ? object(*p) : JS_NULL;
}

} // namespace wr::qjs
