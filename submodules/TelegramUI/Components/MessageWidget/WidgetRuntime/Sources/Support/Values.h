// Values C++ owns. Value, String and Atom hold a context and are for code running in a call. Held and HeldAtom are
// what payloads store: they are released with the runtime, because a finalizer has no context.
#pragma once

#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>
#include <utility>

#include "quickjs.h"
#include "Sources/Engine/QuickJS/QuickJSHeap.h"

namespace wr {

class Value {
public:
    Value() = default;
    static Value adopt(Cx* ctx, JSValue v) {
        Value r;
        r.m_ctx = ctx;
        r.m_value = v;
        return r;
    }
    static Value dup(Cx* ctx, JSValueConst v) { return adopt(ctx, JS_DupValue(wr::qjs::raw(ctx), v)); }
    Value(const Value& other) : m_ctx(other.m_ctx), m_value(other.m_ctx ? JS_DupValue(wr::qjs::raw(other.m_ctx), other.m_value) : JS_UNDEFINED) {}
    Value(Value&& other) noexcept : m_ctx(other.m_ctx), m_value(other.m_value) {
        other.m_ctx = nullptr;
        other.m_value = JS_UNDEFINED;
    }
    Value& operator=(Value other) noexcept {
        std::swap(m_ctx, other.m_ctx);
        std::swap(m_value, other.m_value);
        return *this;
    }
    ~Value() {
        if (m_ctx) {
            JS_FreeValue(wr::qjs::raw(m_ctx), m_value);
        }
    }
    JSValueConst get() const { return m_value; }
    Cx* context() const { return m_ctx; }
    /// A new reference, for handing to QuickJS.
    JSValue newRef() const { return m_ctx ? JS_DupValue(wr::qjs::raw(m_ctx), m_value) : JS_UNDEFINED; }
    /// Gives the reference up.
    JSValue release() {
        JSValue v = m_value;
        m_ctx = nullptr;
        m_value = JS_UNDEFINED;
        return v;
    }

private:
    Cx* m_ctx = nullptr;
    JSValue m_value = JS_UNDEFINED;
};

/// WebIDL `object`.
class Object : public Value {
public:
    Object() = default;
    explicit Object(Value v) : Value(std::move(v)) {}
};

/// A flat QuickJS string. A default String is "" with no value.
class String {
public:
    String() = default;
    /// ToString(v), flattened. Throws Thrown.
    static String fromJS(Cx* ctx, JSValueConst v);
    /// Takes over a string value, flattening a rope. Throws Thrown.
    static String adopt(Cx* ctx, JSValue v);
    static String fromUTF8(Cx* ctx, std::string_view utf8);
    static String fromUTF16(Cx* ctx, const char16_t* units, size_t length);
    static String fromAtom(Cx* ctx, JSAtom atom);

    uint32_t length() const { return JS_GetStringLength(m_value.get()); }
    bool empty() const { return this->length() == 0; }
    char16_t at(uint32_t index) const;
    /// The characters, without copying ({nullptr, nullptr, 0} for the default).
    JSStringView view() const;
    /// Compares the characters (strings of different lengths compare nothing).
    bool equals(Cx* ctx, const String& other) const;
    bool equalsASCII(std::string_view ascii) const;
    bool equalsIgnoringASCIICase(std::string_view ascii) const;
    String substring(Cx* ctx, uint32_t start, uint32_t end) const;
    String concat(Cx* ctx, const String& other) const;
    /// UTF-8; a lone surrogate becomes its 3-byte WTF-8 sequence.
    std::string utf8() const { return this->utf8Prefix(SIZE_MAX, nullptr); }
    /// UTF-8 for the HTML parser: a lone surrogate becomes one U+FFFD (EF BF BD) rather than WTF-8, which gumbo would
    /// reject byte by byte into three U+FFFD. Same byte count as utf8() for every character (a lone surrogate is three
    /// bytes either way).
    std::string utf8ForParse() const { return this->utf8Prefix(SIZE_MAX, nullptr, true); }
    /// The longest prefix of utf8() that is at most `maxBytes` and ends at a character boundary, converting only that
    /// much; *cut (when given) says whether anything was left out. `replaceLoneSurrogates` makes a lone surrogate one
    /// U+FFFD (for the parser) rather than WTF-8.
    std::string utf8Prefix(size_t maxBytes, bool* cut, bool replaceLoneSurrogates = false) const;
    /// A new reference ("" for the default).
    JSValue toJS(Cx* ctx) const;
    JSValueConst value() const { return m_value.get(); }

private:
    Value m_value;
};

/// WebIDL USVString: lone surrogates became U+FFFD on conversion.
class USVString : public String {
public:
    USVString() = default;
    explicit USVString(String s) : String(std::move(s)) {}
};

/// [LegacyNullToEmptyString] DOMString: null converted to "".
class LegacyNullToEmptyString : public String {
public:
    LegacyNullToEmptyString() = default;
    explicit LegacyNullToEmptyString(String s) : String(std::move(s)) {}
};

class Atom {
public:
    Atom() = default;
    static Atom adopt(Cx* ctx, JSAtom atom) {
        Atom r;
        r.m_ctx = ctx;
        r.m_atom = atom;
        return r;
    }
    static Atom dup(Cx* ctx, JSAtom atom) { return adopt(ctx, JS_DupAtom(wr::qjs::raw(ctx), atom)); }
    /// Throws Thrown.
    static Atom fromString(Cx* ctx, const String& s);
    static Atom fromUTF8(Cx* ctx, std::string_view utf8);
    Atom(const Atom& other) : m_ctx(other.m_ctx), m_atom(other.m_ctx ? JS_DupAtom(wr::qjs::raw(other.m_ctx), other.m_atom) : JS_ATOM_NULL) {}
    Atom(Atom&& other) noexcept : m_ctx(other.m_ctx), m_atom(other.m_atom) {
        other.m_ctx = nullptr;
        other.m_atom = JS_ATOM_NULL;
    }
    Atom& operator=(Atom other) noexcept {
        std::swap(m_ctx, other.m_ctx);
        std::swap(m_atom, other.m_atom);
        return *this;
    }
    ~Atom() {
        if (m_ctx) {
            JS_FreeAtom(wr::qjs::raw(m_ctx), m_atom);
        }
    }
    JSAtom get() const { return m_atom; }
    JSAtom release() {
        JSAtom a = m_atom;
        m_ctx = nullptr;
        m_atom = JS_ATOM_NULL;
        return a;
    }
    bool operator==(const Atom& other) const { return m_atom == other.m_atom; }

private:
    Cx* m_ctx = nullptr;
    JSAtom m_atom = JS_ATOM_NULL;
};

/// The heap of `owner`'s runtime (PlatformObject.cpp).
Heap& heapOf(PlatformObject& owner);

/// An edge: a counted value a payload holds, set and cleared with that payload, its owner, and reported in the owner's
/// trace (PlatformObject::trace). An engine that keeps edges by registration learns of each one through its owner.
struct Held {
    JSValue value = JS_UNDEFINED;
    /// Replaces the value, taking over `owned` and releasing the old one. A payload's constructor may set an edge before
    /// its object exists (create<T> attaches it after): the owner's heap is reached only to release an old value.
    void set(PlatformObject& owner, JSValue owned) {
        JSValue old = value;
        value = owned;
        if (!JS_IsUndefined(old)) {
            JS_FreeValueRT(qjs::rawRuntime(heapOf(owner)), old);
        }
    }
    void clear(PlatformObject& owner) { set(owner, JS_UNDEFINED); }
    void mark(Tracer& tracer) const { qjs::mark(tracer, value); }
    bool isUndefined() const { return JS_IsUndefined(value); }
};

/// A counted value the runtime itself holds (host state: timers, frame callbacks, rejections): a root, never traced,
/// released with the runtime or when cleared.
struct Root {
    JSValue value = JS_UNDEFINED;
    /// Replaces the value, taking over `owned` and releasing the old one.
    void set(Heap& heap, JSValue owned) {
        JSValue old = value;
        value = owned;
        JS_FreeValueRT(qjs::rawRuntime(heap), old);
    }
    void clear(Heap& heap) { set(heap, JS_UNDEFINED); }
    bool isUndefined() const { return JS_IsUndefined(value); }
};

/// A counted atom stored in a payload or in host state. Atoms are no edges (nothing traces them).
struct HeldAtom {
    JSAtom atom = JS_ATOM_NULL;
    void set(Heap& heap, JSAtom owned) {
        JSAtom old = atom;
        atom = owned;
        if (old != JS_ATOM_NULL) {
            JS_FreeAtomRT(qjs::rawRuntime(heap), old);
        }
    }
    void set(PlatformObject& owner, JSAtom owned) {
        if (atom == JS_ATOM_NULL) {
            atom = owned; // nothing to release: the owner may still be under construction (Held::set)
            return;
        }
        set(heapOf(owner), owned);
    }
    void clear(Heap& heap) { set(heap, JS_ATOM_NULL); }
    void clear(PlatformObject& owner) { set(owner, JS_ATOM_NULL); }
};

} // namespace wr
