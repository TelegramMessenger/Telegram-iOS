// The value API (Sources/Engine/Cx.h) on QuickJS.
#include <array>
#include <cstring>
#include <string>
#include <vector>

#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/PlatformObject.h"
#include "Sources/Support/Errors.h"
#include "Sources/Engine/Atom.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Engine/QuickJS/QuickJSValues.h"

namespace wr {

namespace {

JSValueConst raw(const Local& v) { return qjs::raw(v); }

/// A new reference to `v` for QuickJS to take over.
JSValue dup(JSContext* ctx, const Local& v) { return JS_DupValue(ctx, qjs::raw(v)); }

/// The property key `name` (a new atom, freed by the holder).
struct Key {
    Key(JSContext* ctx, std::string_view name) : ctx(ctx), atom(JS_NewAtomLen(ctx, name.data(), name.size())) {
        if (atom == JS_ATOM_NULL) {
            throw Thrown{};
        }
    }
    ~Key() { JS_FreeAtom(ctx, atom); }
    Key(const Key&) = delete;
    Key& operator=(const Key&) = delete;
    JSContext* ctx;
    JSAtom atom;
};

template <class V>
std::vector<JSValueConst> argv(std::span<const V> args) {
    std::vector<JSValueConst> out;
    out.reserve(args.size());
    for (const V& a : args) {
        out.push_back(qjs::raw(a));
    }
    return out;
}

/// A function pointer in two int32 slots (a QuickJS function's data, a job's last arguments).
void packPointer(JSContext* ctx, const void* p, JSValue out[2]) {
    uint64_t bits = reinterpret_cast<uintptr_t>(p);
    out[0] = JS_NewInt32(ctx, int32_t(uint32_t(bits)));
    out[1] = JS_NewInt32(ctx, int32_t(uint32_t(bits >> 32)));
}
const void* unpackPointer(JSValueConst lo, JSValueConst hi) {
    uint64_t bits = uint64_t(uint32_t(JS_VALUE_GET_INT(lo))) | (uint64_t(uint32_t(JS_VALUE_GET_INT(hi))) << 32);
    return reinterpret_cast<const void*>(uintptr_t(bits));
}

/// A native's arguments as Locals (D14): on the stack for up to kStackArguments, past that in a vector, which only a
/// backend whose Locals are counted references may keep (LocalsOffStackAllowed).
class NativeArguments {
public:
    static constexpr int kStackArguments = 8;
    NativeArguments(Cx* ctx, int argc, JSValueConst* argv) {
        if (argc <= kStackArguments) {
            for (int i = 0; i < argc; i++) {
                m_stack[size_t(i)] = Local(qjs::dup(ctx, argv[i]));
            }
            m_span = std::span<const Local>(m_stack.data(), size_t(argc));
            return;
        }
        LocalsOffStackAllowed allowed;
        m_heap.reserve(size_t(argc));
        for (int i = 0; i < argc; i++) {
            m_heap.emplace_back(qjs::dup(ctx, argv[i]));
        }
        m_span = std::span<const Local>(m_heap.data(), m_heap.size());
    }
    NativeArguments(const NativeArguments&) = delete;
    NativeArguments& operator=(const NativeArguments&) = delete;
    std::span<const Local> span() const { return m_span; }

private:
    std::array<Local, kStackArguments> m_stack;
    std::vector<Local> m_heap;
    std::span<const Local> m_span;
};

JSValue nativeTrampoline(JSContext* jsctx, JSValueConst thisVal, int argc, JSValueConst* argv, int magic, JSValueConst* data) {
    Cx* ctx = qjs::cx(jsctx);
    auto function = reinterpret_cast<NativeFunction>(const_cast<void*>(unpackPointer(data[0], data[1])));
    return wr::glue(ctx, [&]() -> JSValue {
        const NativeArguments args(ctx, argc, argv);
        Local self(qjs::dup(ctx, thisVal));
        Local result = function(ctx, self, args.span(), magic);
        return qjs::newRef(result);
    });
}

JSValue closureTrampoline(JSContext* jsctx, JSValueConst thisVal, int argc, JSValueConst* argv, int, JSValueConst* data) {
    Cx* ctx = qjs::cx(jsctx);
    auto function = reinterpret_cast<NativeClosure>(const_cast<void*>(unpackPointer(data[0], data[1])));
    return wr::glue(ctx, [&]() -> JSValue {
        const NativeArguments args(ctx, argc, argv);
        Local self(qjs::dup(ctx, thisVal));
        Local own(qjs::dup(ctx, data[2]));
        Local result = function(ctx, self, args.span(), own);
        return qjs::release(result);
    });
}

JSValue jobTrampoline(JSContext* jsctx, int argc, JSValueConst* argv) {
    Cx* ctx = qjs::cx(jsctx);
    auto job = reinterpret_cast<NativeJob>(const_cast<void*>(unpackPointer(argv[argc - 2], argv[argc - 1])));
    return wr::glue(ctx, [&]() -> JSValue {
        const NativeArguments args(ctx, argc - 2, argv);
        job(ctx, args.span());
        return JS_UNDEFINED;
    });
}

JSValue constructorTrampoline(JSContext* jsctx, JSValueConst newTarget, int argc, JSValueConst* argv, int magic) {
    Cx* ctx = qjs::cx(jsctx);
    NativeConstructor function = static_cast<QuickJSCx*>(ctx)->constructors()[size_t(magic)];
    return wr::glue(ctx, [&]() -> JSValue {
        const NativeArguments args(ctx, argc, argv);
        Local target(qjs::dup(ctx, newTarget));
        Local result = function(ctx, target, args.span());
        return qjs::release(result);
    });
}

// A QuickJS backtrace's first frame with a location (moved from Host/ErrorReporting.cpp).

/// A flat string's code units, read in place.
struct Units {
    StringView view;
    uint32_t operator[](uint32_t i) const { return view.latin1 ? view.latin1[i] : view.utf16[i]; }
};

/// The decimal number in [begin, end): one to nine digits.
bool parseNumber(const Units& s, uint32_t begin, uint32_t end, uint32_t* out) {
    if (begin >= end || end - begin > 9) {
        return false;
    }
    uint32_t n = 0;
    for (uint32_t i = begin; i < end; i++) {
        uint32_t c = s[i];
        if (c < '0' || c > '9') {
            return false;
        }
        n = n * 10 + (c - '0');
    }
    *out = n;
    return true;
}

/// The last `c` in [begin, end), or UINT32_MAX.
uint32_t lastOf(const Units& s, uint32_t begin, uint32_t end, uint32_t c) {
    for (uint32_t i = end; i-- > begin;) {
        if (s[i] == c) {
            return i;
        }
    }
    return UINT32_MAX;
}

/// One line [begin, end) of a QuickJS backtrace: "    at f (file:12:7)", or "    at file:12:7" for a syntax error.
/// The filename's range [*fileBegin, *fileEnd) and the numbers, or false. Each unit is visited a bounded number of
/// times.
bool parseFrame(const Units& s, uint32_t begin, uint32_t end, uint32_t* fileBegin, uint32_t* fileEnd, uint32_t* lineno, uint32_t* colno) {
    static constexpr char kAt[] = "    at ";
    constexpr uint32_t kAtLength = sizeof(kAt) - 1;
    if (end - begin < kAtLength) {
        return false;
    }
    for (uint32_t i = 0; i < kAtLength; i++) {
        if (s[begin + i] != uint32_t(uint8_t(kAt[i]))) {
            return false;
        }
    }
    uint32_t restBegin = begin + kAtLength;
    uint32_t restEnd = end;
    if (restEnd > restBegin && s[restEnd - 1] == ')') {
        // "f (location)": the location follows the last " (".
        uint32_t open = UINT32_MAX;
        for (uint32_t i = restEnd - 1; i > restBegin; i--) {
            if (s[i] == '(' && s[i - 1] == ' ') {
                open = i;
                break;
            }
        }
        if (open == UINT32_MAX) {
            return false;
        }
        restBegin = open + 1;
        restEnd -= 1;
    }
    uint32_t colon2 = lastOf(s, restBegin, restEnd, ':');
    if (colon2 == UINT32_MAX || colon2 == restBegin) {
        return false;
    }
    uint32_t colon1 = lastOf(s, restBegin, colon2, ':');
    if (colon1 == UINT32_MAX) {
        return false;
    }
    if (!parseNumber(s, colon1 + 1, colon2, lineno) || !parseNumber(s, colon2 + 1, restEnd, colno)) {
        return false;
    }
    *fileBegin = restBegin;
    *fileEnd = colon1;
    return true;
}

} // namespace

Local QuickJSCx::wrap(JSValue owned) {
    if (JS_IsException(owned)) {
        throw Thrown{};
    }
    return qjs::adopt(this, owned);
}

Local QuickJSCx::undefined() { return qjs::adopt(this, JS_UNDEFINED); }
Local QuickJSCx::null() { return qjs::adopt(this, JS_NULL); }
Local QuickJSCx::boolean(bool value) { return qjs::adopt(this, JS_NewBool(m_ctx, value)); }
Local QuickJSCx::number(double value) { return qjs::adopt(this, JS_NewFloat64(m_ctx, value)); }
Local QuickJSCx::string(const String& value) { return wrap(qjs::stringToJS(value, this)); }
Local QuickJSCx::newObject() { return wrap(JS_NewObject(m_ctx)); }
Local QuickJSCx::newArray() { return wrap(JS_NewArray(m_ctx)); }

Local QuickJSCx::newError(ErrorKind kind, std::string_view message) {
    // QuickJS makes its errors by throwing them; the thrown one is taken back at once.
    try {
        this->throwError(kind, message);
    } catch (const Thrown&) {
    }
    return this->takeException();
}

Local QuickJSCx::newPlainError() { return wrap(JS_NewError(m_ctx)); }

Local QuickJSCx::newFunction(NativeFunction function, const char* name, int length, int magic) {
    JSValue data[2];
    packPointer(m_ctx, reinterpret_cast<const void*>(function), data);
    Local made = wrap(JS_NewCFunctionData(m_ctx, &nativeTrampoline, length, magic, 2, data));
    if (JS_DefinePropertyValueStr(m_ctx, qjs::raw(made), "name", JS_NewString(m_ctx, name), JS_PROP_CONFIGURABLE) < 0) {
        throw Thrown{};
    }
    return made;
}

Value QuickJSCx::newPlatformObject(uint16_t iface, PlatformObject* payload) {
    JSValue object = JS_NewObjectClass(m_ctx, qjs::classIdFor(this, iface));
    if (JS_IsException(object)) {
        throw Thrown{};
    }
    qjs::attachPayload(this, object, payload);
    return qjs::adopt(this, object);
}

Local QuickJSCx::newClosure(NativeClosure function, const char* name, int length, const Local& data) {
    JSValue slots[3];
    packPointer(m_ctx, reinterpret_cast<const void*>(function), slots);
    slots[2] = qjs::raw(data);
    Local made = wrap(JS_NewCFunctionData(m_ctx, &closureTrampoline, length, 0, 3, slots));
    if (JS_DefinePropertyValueStr(m_ctx, qjs::raw(made), "name", JS_NewString(m_ctx, name), JS_PROP_CONFIGURABLE) < 0) {
        throw Thrown{};
    }
    return made;
}

Local QuickJSCx::newConstructor(NativeConstructor function, const char* name, int length) {
    m_constructors.push_back(function);
    // JS_CFUNC_constructor_magic: QuickJS passes the new target where a function gets `this`.
    return wrap(JS_NewCFunctionMagic(m_ctx, reinterpret_cast<JSCFunctionMagic*>(&constructorTrampoline), name, length,
                                     JS_CFUNC_constructor_magic, int(m_constructors.size() - 1)));
}

void QuickJSCx::attachAtomTable(std::unique_ptr<AtomTable> table) {
    m_atoms = std::move(table);
    // The keys are the runtime's atoms, released through it: the context may already be gone.
    JSRuntime* rt = m_rt;
    m_atoms->setEngineKeyRelease([rt](uint32_t key) { JS_FreeAtomRT(rt, key); });
}

JSAtom QuickJSCx::propertyKey(AtomId id) {
    uint32_t key = m_atoms->engineKey(id);
    if (!key) {
        JSValue text = qjs::stringToJS(m_atoms->text(id), this);
        if (JS_IsException(text)) {
            throw Thrown{};
        }
        key = JS_ValueToAtom(m_ctx, text);
        JS_FreeValue(m_ctx, text);
        if (key == JS_ATOM_NULL) {
            throw Thrown{};
        }
        m_atoms->setEngineKey(id, key);
    }
    return key;
}

ValueType QuickJSCx::typeOf(const Local& value) {
    JSValueConst v = raw(value);
    if (JS_IsUndefined(v)) {
        return ValueType::Undefined;
    }
    if (JS_IsNull(v)) {
        return ValueType::Null;
    }
    if (JS_IsBool(v)) {
        return ValueType::Boolean;
    }
    if (JS_IsNumber(v)) {
        return ValueType::Number;
    }
    if (JS_IsString(v)) {
        return ValueType::String;
    }
    if (JS_IsSymbol(v)) {
        return ValueType::Symbol;
    }
    if (JS_IsBigInt(v)) {
        return ValueType::BigInt;
    }
    return ValueType::Object;
}

bool QuickJSCx::isFunction(const Local& value) { return JS_IsFunction(m_ctx, raw(value)); }
bool QuickJSCx::isArray(const Local& value) { return JS_IsArray(raw(value)); }
bool QuickJSCx::isError(const Local& value) { return JS_IsError(raw(value)); }
bool QuickJSCx::isProxy(const Local& value) { return JS_IsProxy(raw(value)); }
bool QuickJSCx::isMap(const Local& value) { return JS_IsMap(raw(value)); }
bool QuickJSCx::isSet(const Local& value) { return JS_IsSet(raw(value)); }
bool QuickJSCx::strictEquals(const Local& a, const Local& b) { return JS_IsStrictEqual(m_ctx, raw(a), raw(b)); }

double QuickJSCx::toNumber(const Local& value) {
    double out = 0;
    if (JS_ToFloat64(m_ctx, &out, raw(value)) < 0) {
        throw Thrown{};
    }
    return out;
}

bool QuickJSCx::toBoolean(const Local& value) {
    int out = JS_ToBool(m_ctx, raw(value));
    if (out < 0) {
        throw Thrown{};
    }
    return out != 0;
}

String QuickJSCx::toString(const Local& value) { return qjs::stringFromJS(this, raw(value)); }

String QuickJSCx::toStringPrefix(const Local& value, size_t maxUnits) { return qjs::stringPrefixFromJS(this, raw(value), maxUnits); }

int64_t QuickJSCx::toInt64(const Local& value) {
    int64_t out = 0;
    if (JS_ToInt64(m_ctx, &out, raw(value)) < 0) {
        throw Thrown{};
    }
    return out;
}

Local QuickJSCx::get(const Local& object, std::string_view name) {
    Key key(m_ctx, name);
    return wrap(JS_GetProperty(m_ctx, raw(object), key.atom));
}

Local QuickJSCx::get(const Local& object, uint32_t index) { return wrap(JS_GetPropertyUint32(m_ctx, raw(object), index)); }

Local QuickJSCx::get(const Local& object, const Atom& key) { return wrap(JS_GetProperty(m_ctx, raw(object), this->propertyKey(key.id()))); }

void QuickJSCx::set(const Local& object, std::string_view name, const Local& value) {
    Key key(m_ctx, name);
    if (JS_SetProperty(m_ctx, raw(object), key.atom, dup(m_ctx, value)) < 0) {
        throw Thrown{};
    }
}

void QuickJSCx::set(const Local& object, uint32_t index, const Local& value) {
    if (JS_SetPropertyUint32(m_ctx, raw(object), index, dup(m_ctx, value)) < 0) {
        throw Thrown{};
    }
}

void QuickJSCx::defineData(const Local& object, std::string_view name, const Local& value, uint8_t flags) {
    Key key(m_ctx, name);
    int attributes = ((flags & PropertyFlags::Writable) ? JS_PROP_WRITABLE : 0) | ((flags & PropertyFlags::Enumerable) ? JS_PROP_ENUMERABLE : 0) |
                     ((flags & PropertyFlags::Configurable) ? JS_PROP_CONFIGURABLE : 0) | JS_PROP_THROW;
    if (JS_DefinePropertyValue(m_ctx, raw(object), key.atom, dup(m_ctx, value), attributes) < 0) {
        throw Thrown{};
    }
}

void QuickJSCx::defineData(const Local& object, const Atom& key, const Local& value, uint8_t flags) {
    int attributes = ((flags & PropertyFlags::Writable) ? JS_PROP_WRITABLE : 0) | ((flags & PropertyFlags::Enumerable) ? JS_PROP_ENUMERABLE : 0) |
                     ((flags & PropertyFlags::Configurable) ? JS_PROP_CONFIGURABLE : 0) | JS_PROP_THROW;
    if (JS_DefinePropertyValue(m_ctx, raw(object), this->propertyKey(key.id()), dup(m_ctx, value), attributes) < 0) {
        throw Thrown{};
    }
}

std::optional<Local> QuickJSCx::ownDataProperty(const Local& object, std::string_view name) {
    Key key(m_ctx, name);
    JSPropertyDescriptor descriptor;
    const int own = JS_GetOwnProperty(m_ctx, &descriptor, raw(object), key.atom);
    if (own < 0) {
        throw Thrown{};
    }
    if (!own) {
        return std::nullopt;
    }
    Local value = qjs::adopt(this, descriptor.value);
    JS_FreeValue(m_ctx, descriptor.getter);
    JS_FreeValue(m_ctx, descriptor.setter);
    if (descriptor.flags & JS_PROP_GETSET) {
        return std::nullopt;
    }
    return value;
}

bool QuickJSCx::has(const Local& object, const Atom& key) {
    int out = JS_HasProperty(m_ctx, raw(object), this->propertyKey(key.id()));
    if (out < 0) {
        throw Thrown{};
    }
    return out != 0;
}

bool QuickJSCx::has(const Local& object, std::string_view name) {
    Key key(m_ctx, name);
    int out = JS_HasProperty(m_ctx, raw(object), key.atom);
    if (out < 0) {
        throw Thrown{};
    }
    return out != 0;
}

bool QuickJSCx::deleteProperty(const Local& object, std::string_view name) {
    Key key(m_ctx, name);
    int out = JS_DeleteProperty(m_ctx, raw(object), key.atom, 0);
    if (out < 0) {
        throw Thrown{};
    }
    return out != 0;
}

std::vector<String> QuickJSCx::ownStringKeys(const Local& object, bool enumerableOnly) {
    JSPropertyEnum* tab = nullptr;
    uint32_t length = 0;
    if (JS_GetOwnPropertyNames(m_ctx, &tab, &length, raw(object), JS_GPN_STRING_MASK | (enumerableOnly ? JS_GPN_ENUM_ONLY : 0)) < 0) {
        throw Thrown{};
    }
    std::vector<String> out;
    try {
        out.reserve(length);
        for (uint32_t i = 0; i < length; i++) {
            out.push_back(qjs::stringFromAtom(this, tab[i].atom));
        }
    } catch (...) {
        JS_FreePropertyEnum(m_ctx, tab, length);
        throw;
    }
    JS_FreePropertyEnum(m_ctx, tab, length);
    return out;
}

void QuickJSCx::forEachOwnKey(const Local& object, bool enumerableOnly, const std::function<bool(const Local& key)>& visit) {
    JSPropertyEnum* tab = nullptr;
    uint32_t length = 0;
    if (JS_GetOwnPropertyNames(m_ctx, &tab, &length, raw(object), JS_GPN_STRING_MASK | (enumerableOnly ? JS_GPN_ENUM_ONLY : 0)) < 0) {
        throw Thrown{};
    }
    // The snapshot holds its atoms until it is freed, whatever `visit` runs or throws.
    struct Snapshot {
        JSContext* ctx;
        JSPropertyEnum* tab;
        uint32_t length;
        ~Snapshot() { JS_FreePropertyEnum(ctx, tab, length); }
    } snapshot{m_ctx, tab, length};
    for (uint32_t i = 0; i < length; i++) {
        // A string atom's own string; an index atom a short new string (quickjs-ng has no public test for one).
        if (!visit(this->wrap(JS_AtomToValue(m_ctx, tab[i].atom)))) {
            return;
        }
    }
}

namespace {

/// ToPropertyKey(key) as a QuickJS atom, released with the scope.
struct ValueKey {
    ValueKey(JSContext* ctx, JSValueConst key) : ctx(ctx), atom(JS_ValueToAtom(ctx, key)) {
        if (atom == JS_ATOM_NULL) {
            throw Thrown{};
        }
    }
    ~ValueKey() { JS_FreeAtom(ctx, atom); }
    ValueKey(const ValueKey&) = delete;
    ValueKey& operator=(const ValueKey&) = delete;
    JSContext* ctx;
    JSAtom atom;
};

} // namespace

Local QuickJSCx::get(const Local& object, const Local& key) {
    ValueKey atom(m_ctx, raw(key));
    return wrap(JS_GetProperty(m_ctx, raw(object), atom.atom));
}

void QuickJSCx::defineData(const Local& object, const Local& key, const Local& value, uint8_t flags) {
    ValueKey atom(m_ctx, raw(key));
    int attributes = ((flags & PropertyFlags::Writable) ? JS_PROP_WRITABLE : 0) | ((flags & PropertyFlags::Enumerable) ? JS_PROP_ENUMERABLE : 0) |
                     ((flags & PropertyFlags::Configurable) ? JS_PROP_CONFIGURABLE : 0) | JS_PROP_THROW;
    if (JS_DefinePropertyValue(m_ctx, raw(object), atom.atom, dup(m_ctx, value), attributes) < 0) {
        throw Thrown{};
    }
}

void QuickJSCx::defineToStringTag(const Local& object, std::string_view tag) {
    // Defined at once, by the realm's own symbol: a function list would keep its entry and read it at first access.
    JSValue text = JS_NewStringLen(m_ctx, tag.data(), tag.size());
    if (JS_IsException(text) || JS_DefinePropertyValue(m_ctx, raw(object), m_toStringTag, text, JS_PROP_CONFIGURABLE | JS_PROP_THROW) < 0) {
        throw Thrown{};
    }
}

void QuickJSCx::freeze(const Local& object) {
    if (JS_FreezeObject(m_ctx, raw(object)) < 0) {
        throw Thrown{};
    }
}

Local QuickJSCx::prototypeOf(const Local& object) { return wrap(JS_GetPrototype(m_ctx, raw(object))); }
Local QuickJSCx::globalObject() { return wrap(JS_GetGlobalObject(m_ctx)); }
Local QuickJSCx::proxyTarget(const Local& proxy) { return wrap(JS_GetProxyTarget(m_ctx, raw(proxy))); }

Local QuickJSCx::iteratorMethod(const Local& object) {
    return wrap(JS_GetProperty(m_ctx, raw(object), m_iterator));
}

void QuickJSCx::setPrototypeOf(const Local& object, const Local& prototype) {
    if (JS_SetPrototype(m_ctx, raw(object), raw(prototype)) < 0) {
        throw Thrown{};
    }
}

Local QuickJSCx::call(const Local& function, const Local& thisArg, std::span<const Local> args) {
    std::vector<JSValueConst> v = argv(args);
    return wrap(JS_Call(m_ctx, raw(function), raw(thisArg), int(v.size()), v.data()));
}

Local QuickJSCx::callWithValues(const Local& function, const Local& thisArg, std::span<const Value> args) {
    std::vector<JSValueConst> v = argv(args);
    return wrap(JS_Call(m_ctx, raw(function), raw(thisArg), int(v.size()), v.data()));
}

Local QuickJSCx::construct(const Local& constructor, std::span<const Local> args) {
    std::vector<JSValueConst> v = argv(args);
    return wrap(JS_CallConstructor(m_ctx, raw(constructor), int(v.size()), v.data()));
}

Local QuickJSCx::jsonStringify(const Local& value) { return wrap(JS_JSONStringify(m_ctx, raw(value), JS_UNDEFINED, JS_UNDEFINED)); }

BufferSourceBytes QuickJSCx::bufferSourceBytes(const Local& value) {
    BufferSourceBytes out;
    JSValueConst v = raw(value);
    size_t offset = 0;
    size_t length = 0;
    Value buffer;
    if (JS_IsArrayBuffer(v)) {
        out.isBufferSource = true;
        size_t size = 0;
        uint8_t* data = JS_GetArrayBuffer(m_ctx, &size, v);
        if (!data) {
            // Detached: no bytes. The engine threw on the way; a stop's exception is left to stop the widget.
            if (this->runtime().stopReason() != StopReason::None) {
                throw Thrown{};
            }
            JS_FreeValue(m_ctx, JS_GetException(m_ctx));
            out.detached = true;
            return out;
        }
        out.bytes = std::span<uint8_t>(data, size);
        return out;
    }
    if (JS_GetTypedArrayType(v) >= 0) {
        size_t elementSize = 0;
        buffer = qjs::adopt(this, JS_GetTypedArrayBuffer(m_ctx, v, &offset, &length, &elementSize));
        if (JS_IsException(qjs::raw(buffer))) {
            throw Thrown{};
        }
    } else if (JS_IsDataView(v)) {
        // The view's own slots, through the accessors the runtime took at startup: DataView.prototype's are redefinable.
        auto slot = [&](Intrinsic getter) {
            return qjs::adopt(this, checked(this, JS_Call(m_ctx, this->rawIntrinsic(getter), v, 0, nullptr)));
        };
        buffer = slot(Intrinsic::DataViewBuffer);
        Value byteOffset = slot(Intrinsic::DataViewByteOffset);
        Value byteLength = slot(Intrinsic::DataViewByteLength);
        int64_t o = 0, l = 0;
        if (JS_ToInt64(m_ctx, &o, qjs::raw(byteOffset)) < 0 || JS_ToInt64(m_ctx, &l, qjs::raw(byteLength)) < 0) {
            throw Thrown{};
        }
        if (o < 0 || l < 0) {
            out.isBufferSource = true;
            out.rangeValid = false;
            return out;
        }
        offset = size_t(o);
        length = size_t(l);
    } else {
        return out;
    }
    out.isBufferSource = true;
    size_t size = 0;
    uint8_t* bytes = JS_GetArrayBuffer(m_ctx, &size, qjs::raw(buffer));
    if (!bytes) {
        throw Thrown{};
    }
    if (offset <= size && length <= size - offset) {
        out.bytes = std::span<uint8_t>(bytes + offset, length);
    }
    return out;
}

Local QuickJSCx::newArrayBufferCopy(std::span<const uint8_t> bytes) { return wrap(JS_NewArrayBufferCopy(m_ctx, bytes.data(), bytes.size())); }
Local QuickJSCx::newUint8ClampedArray(size_t length) {
    JSValue size = JS_NewInt64(m_ctx, int64_t(length));
    return wrap(JS_NewTypedArray(m_ctx, 1, &size, JS_TYPED_ARRAY_UINT8C));
}

bool QuickJSCx::isUint8ClampedArray(const Local& value) {
    return JS_IsObject(raw(value)) && JS_GetTypedArrayType(raw(value)) == JS_TYPED_ARRAY_UINT8C;
}

std::optional<TypedArrayView> QuickJSCx::typedArray(const Local& value) {
    if (!JS_IsObject(raw(value))) {
        return std::nullopt;
    }
    const int type = JS_GetTypedArrayType(raw(value));
    if (type < 0) {
        return std::nullopt;
    }
    TypedArrayView view;
    size_t byteLength = 0;
    view.kind = TypedArrayKind(type);
    view.buffer = wrap(JS_GetTypedArrayBuffer(m_ctx, raw(value), &view.byteOffset, &byteLength, &view.elementSize));
    view.length = view.elementSize ? byteLength / view.elementSize : 0;
    return view;
}

Local QuickJSCx::newTypedArray(TypedArrayKind kind, const Local& buffer, size_t byteOffset, size_t length) {
    JSValueConst argv[] = {raw(buffer), JS_NewInt64(m_ctx, int64_t(byteOffset)), JS_NewInt64(m_ctx, int64_t(length))};
    return wrap(JS_NewTypedArray(m_ctx, 3, argv, JSTypedArrayEnum(kind)));
}

bool QuickJSCx::isArrayBuffer(const Local& value) { return JS_IsArrayBuffer(raw(value)); }
bool QuickJSCx::isDataView(const Local& value) { return JS_IsDataView(raw(value)); }
bool QuickJSCx::isSymbol(const Local& value) { return JS_IsSymbol(raw(value)); }
bool QuickJSCx::isOrdinaryObject(const Local& value) { return JS_IsObject(raw(value)) && JS_GetClassID(raw(value)) == m_plainClass; }

Local QuickJSCx::intrinsic(Intrinsic which) { return qjs::dup(this, m_intrinsics[size_t(which)]); }

Local QuickJSCx::wellKnownSymbol(WellKnownSymbol which) {
    const JSAtom atom = which == WellKnownSymbol::Iterator ? m_iterator : which == WellKnownSymbol::ToStringTag ? m_toStringTag : m_unscopables;
    return wrap(JS_AtomToValue(m_ctx, atom));
}

void QuickJSCx::defineConstructorLinks(const Local& constructor, const Local& prototype) {
    if (JS_SetConstructor(m_ctx, raw(constructor), raw(prototype)) < 0) {
        throw Thrown{};
    }
}

void QuickJSCx::defineAccessor(const Local& object, std::string_view name, const Local& getter, const Local& setter, uint8_t flags) {
    Key key(m_ctx, name);
    const int attributes = ((flags & PropertyFlags::Enumerable) ? JS_PROP_ENUMERABLE : 0) | ((flags & PropertyFlags::Configurable) ? JS_PROP_CONFIGURABLE : 0);
    if (JS_DefinePropertyGetSet(m_ctx, raw(object), key.atom, dup(m_ctx, getter), dup(m_ctx, setter), attributes | JS_PROP_THROW) < 0) {
        throw Thrown{};
    }
}

Local QuickJSCx::newObjectWithPrototype(const Local& prototype) { return wrap(JS_NewObjectProto(m_ctx, raw(prototype))); }

std::optional<Local> QuickJSCx::cloneBuiltinObject(const Local& object) {
    // QuickJS's own serializer reads a Date's, a RegExp's and a wrapper's internal slots and runs no script for them;
    // every other class it refuses.
    size_t size = 0;
    uint8_t* bytes = JS_WriteObject(m_ctx, &size, raw(object), JS_WRITE_OBJ_REFERENCE);
    if (!bytes) {
        if (this->runtime().stopReason() != StopReason::None) {
            throw Thrown{};
        }
        JS_FreeValue(m_ctx, JS_GetException(m_ctx));
        return std::nullopt;
    }
    struct Bytes {
        JSContext* ctx;
        uint8_t* bytes;
        ~Bytes() { js_free(ctx, bytes); }
    } owned{m_ctx, bytes};
    return wrap(JS_ReadObject(m_ctx, bytes, size, JS_READ_OBJ_REFERENCE));
}

Local QuickJSCx::newUint8ArrayCopy(std::span<const uint8_t> bytes) { return wrap(JS_NewUint8ArrayCopy(m_ctx, bytes.data(), bytes.size())); }

void QuickJSCx::throwError(ErrorKind kind, std::string_view message) {
    const int n = int(message.size());
    const char* p = message.data();
    switch (kind) {
    case ErrorKind::Error:
        JS_ThrowPlainError(m_ctx, "%.*s", n, p);
        break;
    case ErrorKind::TypeError:
        JS_ThrowTypeError(m_ctx, "%.*s", n, p);
        break;
    case ErrorKind::RangeError:
        JS_ThrowRangeError(m_ctx, "%.*s", n, p);
        break;
    case ErrorKind::SyntaxError:
        JS_ThrowSyntaxError(m_ctx, "%.*s", n, p);
        break;
    case ErrorKind::ReferenceError:
        JS_ThrowReferenceError(m_ctx, "%.*s", n, p);
        break;
    }
    throw Thrown{};
}

void QuickJSCx::throwValue(const Local& value) {
    JS_Throw(m_ctx, dup(m_ctx, value));
    throw Thrown{};
}

void QuickJSCx::throwDOMException(const char* name, std::string_view message) {
    JS_ThrowDOMException(m_ctx, name, "%.*s", int(message.size()), message.data());
    throw Thrown{};
}

Local QuickJSCx::takeException() {
    JSValue exception = JS_GetException(m_ctx);
    // With nothing pending QuickJS answers its uninitialized marker, which no script may see.
    return qjs::adopt(this, JS_IsUninitialized(exception) ? JS_UNDEFINED : exception);
}
bool QuickJSCx::hasException() const { return JS_HasException(m_ctx); }

PromiseCapability QuickJSCx::newPromise() {
    JSValue resolving[2];
    Local promise = wrap(JS_NewPromiseCapability(m_ctx, resolving));
    return PromiseCapability{promise, qjs::adopt(this, resolving[0]), qjs::adopt(this, resolving[1])};
}

void QuickJSCx::enqueueJob(NativeJob job, std::span<const Local> args) {
    std::vector<JSValue> v;
    v.reserve(args.size() + 2);
    for (const Local& a : args) {
        v.push_back(qjs::raw(a));
    }
    JSValue pointer[2];
    packPointer(m_ctx, reinterpret_cast<const void*>(job), pointer);
    v.push_back(pointer[0]);
    v.push_back(pointer[1]);
    if (JS_EnqueueJob(m_ctx, &jobTrampoline, int(v.size()), v.data()) < 0) {
        throw Thrown{};
    }
}

bool QuickJSCx::hasPendingJobs() { return JS_IsJobPending(JS_GetRuntime(m_ctx)); }

bool QuickJSCx::runOneJob() {
    JSContext* jobContext = m_ctx;
    return JS_ExecutePendingJob(JS_GetRuntime(m_ctx), &jobContext) >= 0;
}

Local QuickJSCx::evaluate(std::string_view source, const char* filename, ScriptKind kind) {
    // QuickJS reads its input up to a terminating NUL.
    std::string text(source);
    return wrap(JS_Eval(m_ctx, text.c_str(), text.size(), filename, kind == ScriptKind::Module ? JS_EVAL_TYPE_MODULE : JS_EVAL_TYPE_GLOBAL));
}

std::optional<ErrorLocation> QuickJSCx::errorLocation(const Local& error) {
    if (!JS_IsError(raw(error))) {
        return std::nullopt;
    }
    Value stack = qjs::adopt(this, checked(this, JS_GetPropertyStr(m_ctx, raw(error), "stack")));
    if (!JS_IsString(qjs::raw(stack))) {
        return std::nullopt;
    }
    String text = qjs::stringFromJS(this, qjs::raw(stack));
    Units s{text.view()};
    uint32_t length = s.view.length;
    for (uint32_t start = 0; start < length;) {
        uint32_t end = start;
        while (end < length && s[end] != '\n') {
            end++;
        }
        uint32_t fileBegin = 0, fileEnd = 0, lineno = 0, colno = 0;
        if (parseFrame(s, start, end, &fileBegin, &fileEnd, &lineno, &colno)) {
            return ErrorLocation{text.substring(this, fileBegin, fileEnd), lineno, colno};
        }
        start = end + 1;
    }
    return std::nullopt;
}

void QuickJSCx::collectGarbage() { JS_RunGC(JS_GetRuntime(m_ctx)); }

} // namespace wr
