// The value API (Sources/Engine/Cx.h) on JSC. What JSC's C API lacks (defining with attributes, brand checks, a clone of
// a built-in) goes through the realm's functions, taken before any widget script (JSCRealm.cpp).
#include <cmath>
#include <cstring>
#include <string>
#include <vector>

#include "Sources/Engine/Atom.h"
#include "Sources/Engine/JSC/JSCCx.h"
#include "Sources/Engine/JSC/JSCValues.h"
#include "Sources/Engine/String.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/Errors.h"

namespace wr {

JSStringRef jsc::makeJSString(const String& s) {
    const StringView v = s.view();
    if (v.length == 0) {
        return JSStringCreateWithUTF8CString("");
    }
    if (v.latin1) {
        bool ascii = true;
        for (uint32_t i = 0; i < v.length && ascii; i++) {
            ascii = v.latin1[i] != 0 && v.latin1[i] < 0x80;
        }
        if (ascii) {
            std::string text(reinterpret_cast<const char*>(v.latin1), v.length);
            return JSStringCreateWithUTF8CString(text.c_str());
        }
        std::vector<JSChar> units(v.latin1, v.latin1 + v.length);
        return JSStringCreateWithCharacters(units.data(), units.size());
    }
    return JSStringCreateWithCharacters(reinterpret_cast<const JSChar*>(v.utf16), v.length);
}

String jsc::stringFrom(Cx* cx, JSStringRef js, size_t limit) {
    const size_t length = std::min(JSStringGetLength(js), limit);
    if (length == 0) {
        return String();
    }
    const JSChar* units = JSStringGetCharactersPtr(js);
    bool latin1 = true;
    for (size_t i = 0; i < length && latin1; i++) {
        latin1 = units[i] <= 0xFF;
    }
    if (latin1) {
        std::vector<uint8_t> narrow(units, units + length);
        return String::fromView(memoryOf(cx), StringView{narrow.data(), nullptr, uint32_t(length)});
    }
    return String::fromView(memoryOf(cx), StringView{nullptr, reinterpret_cast<const uint16_t*>(units), uint32_t(length)});
}

namespace {

constexpr JSTypedArrayType kBigInt64Array = JSTypedArrayType(11);
constexpr JSTypedArrayType kBigUint64Array = JSTypedArrayType(12);

} // namespace

JSObjectRef JSCCx::toObject(const Local& v) {
    JSValueRef value = jsc::raw(v);
    if (JSValueIsObject(m_ctx, value)) {
        return jsc::object(value);
    }
    JSValueRef exception = nullptr;
    JSObjectRef boxed = JSValueToObject(m_ctx, value, &exception);
    this->check(exception);
    return boxed;
}

Local JSCCx::undefined() { return Local::adoptBits(this, ValueBits{}); }
Local JSCCx::null() { return this->local(JSValueMakeNull(m_ctx)); }
Local JSCCx::boolean(bool value) { return this->local(JSValueMakeBoolean(m_ctx, value)); }
Local JSCCx::number(double value) { return this->local(JSValueMakeNumber(m_ctx, value)); }

Local JSCCx::string(const String& value) {
    if (const ValueBits* twin = value.engineTwin(this->heap())) {
        return Local::adoptBits(this, *twin);
    }
    JSStringRef js = jsc::makeJSString(value);
    JSValueRef made = JSValueMakeString(m_ctx, js);
    JSStringRelease(js);
    value.setEngineTwin(this->heap(), jsc::bits(made));
    return this->local(made);
}

Local JSCCx::newObject() { return this->local(JSObjectMake(m_ctx, nullptr, nullptr)); }

Local JSCCx::newObjectWithPrototype(const Local& prototype) {
    JSObjectRef made = JSObjectMake(m_ctx, nullptr, nullptr);
    JSObjectSetPrototype(m_ctx, made, jsc::raw(prototype));
    return this->local(made);
}

Local JSCCx::newArray() {
    JSValueRef exception = nullptr;
    JSObjectRef made = JSObjectMakeArray(m_ctx, 0, nullptr, &exception);
    return this->checked(made, exception);
}

Local JSCCx::newError(ErrorKind kind, std::string_view message) {
    static constexpr Realm kConstructors[] = {Realm::ErrorConstructor, Realm::TypeErrorConstructor, Realm::RangeErrorConstructor,
                                              Realm::SyntaxErrorConstructor, Realm::ReferenceErrorConstructor};
    JSStringRef text = JSStringCreateWithUTF8CString(std::string(message).c_str());
    JSValueRef argument = JSValueMakeString(m_ctx, text);
    JSStringRelease(text);
    JSValueRef exception = nullptr;
    JSObjectRef error = JSObjectCallAsConstructor(m_ctx, this->realm(kConstructors[size_t(kind)]), 1, &argument, &exception);
    return this->checked(error, exception);
}

Local JSCCx::newPlainError() {
    JSValueRef exception = nullptr;
    JSObjectRef error = JSObjectCallAsConstructor(m_ctx, this->realm(Realm::ErrorConstructor), 0, nullptr, &exception);
    return this->checked(error, exception);
}

ValueType JSCCx::typeOf(const Local& value) {
    switch (JSValueGetType(m_ctx, jsc::raw(value))) {
    case kJSTypeUndefined:
        return ValueType::Undefined;
    case kJSTypeNull:
        return ValueType::Null;
    case kJSTypeBoolean:
        return ValueType::Boolean;
    case kJSTypeNumber:
        return ValueType::Number;
    case kJSTypeString:
        return ValueType::String;
    case kJSTypeSymbol:
        return ValueType::Symbol;
    case kJSTypeObject:
        return ValueType::Object;
    default:
        // kJSTypeBigInt (iOS 18, macOS 15): earlier systems report a BigInt as an object (D16).
        return ValueType::BigInt;
    }
}

bool JSCCx::isFunction(const Local& value) {
    JSValueRef v = jsc::raw(value);
    return JSValueIsObject(m_ctx, v) && JSObjectIsFunction(m_ctx, jsc::object(v));
}

bool JSCCx::isArray(const Local& value) { return JSValueIsArray(m_ctx, jsc::raw(value)); }

bool JSCCx::isError(const Local& value) {
    return JSValueIsObject(m_ctx, jsc::raw(value)) && JSValueToBoolean(m_ctx, this->callRealm(Realm::IsError, {jsc::raw(value)}));
}

// A proxy is not detectable through JSC's API (D10).
bool JSCCx::isProxy(const Local&) { return false; }
Local JSCCx::proxyTarget(const Local&) { return this->undefined(); }

bool JSCCx::isMap(const Local& value) {
    return JSValueIsObject(m_ctx, jsc::raw(value)) && JSValueToBoolean(m_ctx, this->callRealm(Realm::IsMap, {jsc::raw(value)}));
}

bool JSCCx::isSet(const Local& value) {
    return JSValueIsObject(m_ctx, jsc::raw(value)) && JSValueToBoolean(m_ctx, this->callRealm(Realm::IsSet, {jsc::raw(value)}));
}

bool JSCCx::isSymbol(const Local& value) { return JSValueIsSymbol(m_ctx, jsc::raw(value)); }

bool JSCCx::isOrdinaryObject(const Local& value) {
    JSValueRef v = jsc::raw(value);
    if (!JSValueIsObject(m_ctx, v) || JSValueIsObjectOfClass(m_ctx, v, m_platformClass) || JSObjectIsFunction(m_ctx, jsc::object(v)) ||
        JSValueIsArray(m_ctx, v) || JSValueIsDate(m_ctx, v) || JSValueGetTypedArrayType(m_ctx, v, nullptr) != kJSTypedArrayTypeNone) {
        return false;
    }
    return JSValueToBoolean(m_ctx, this->callRealm(Realm::IsOrdinary, {v}));
}

bool JSCCx::strictEquals(const Local& a, const Local& b) { return JSValueIsStrictEqual(m_ctx, jsc::raw(a), jsc::raw(b)); }

double JSCCx::toNumber(const Local& value) {
    // ECMA-262 ToNumber throws for a BigInt, as QuickJS's does, and JSC's API converts one, itself or what an object's
    // ToPrimitive gave (WebIDL's numeric types inherit the TypeError: an `id` of 10n is refused, not 10). An object
    // converts through the realm's unary plus.
    JSValueRef v = jsc::raw(value);
    if (!JSValueIsNumber(m_ctx, v)) {
        const ValueType type = this->typeOf(value);
        if (type == ValueType::BigInt) {
            this->throwError(ErrorKind::TypeError, "Cannot convert a BigInt value to a number");
        }
        if (type == ValueType::Object) {
            return JSValueToNumber(m_ctx, this->callRealm(Realm::ToNumber, {v}), nullptr);
        }
    }
    JSValueRef exception = nullptr;
    const double out = JSValueToNumber(m_ctx, jsc::raw(value), &exception);
    this->check(exception);
    return out;
}

bool JSCCx::toBoolean(const Local& value) { return JSValueToBoolean(m_ctx, jsc::raw(value)); }

String JSCCx::toString(const Local& value) {
    JSValueRef v = jsc::raw(value);
    JSValueRef exception = nullptr;
    JSStringRef js = JSValueToStringCopy(m_ctx, v, &exception);
    this->check(exception);
    String out;
    try {
        out = jsc::stringFrom(this, js, SIZE_MAX);
    } catch (...) {
        JSStringRelease(js);
        throw;
    }
    JSStringRelease(js);
    // The same string back to script is the same JSC string (String's twin).
    if (JSValueIsString(m_ctx, v)) {
        out.setEngineTwin(this->heap(), jsc::bits(v));
    }
    return out;
}

String JSCCx::toStringPrefix(const Local& value, size_t maxUnits) {
    JSValueRef v = jsc::raw(value);
    JSValueRef exception = nullptr;
    JSStringRef js = JSValueToStringCopy(m_ctx, v, &exception);
    this->check(exception);
    const bool whole = JSStringGetLength(js) <= maxUnits;
    String out;
    try {
        out = jsc::stringFrom(this, js, maxUnits);
    } catch (...) {
        JSStringRelease(js);
        throw;
    }
    JSStringRelease(js);
    if (whole && JSValueIsString(m_ctx, v)) {
        out.setEngineTwin(this->heap(), jsc::bits(v));
    }
    return out;
}

int64_t JSCCx::toInt64(const Local& value) {
    // QuickJS's JS_ToInt64: NaN and the infinities are 0, the rest truncated modulo 2^64.
    const double d = this->toNumber(value);
    if (!std::isfinite(d)) {
        return 0;
    }
    const double t = std::trunc(d);
    if (t >= -9223372036854775808.0 && t < 9223372036854775808.0) {
        return int64_t(t);
    }
    const double m = std::fmod(std::fabs(t), 18446744073709551616.0);
    const uint64_t magnitude = uint64_t(m);
    return int64_t(t < 0 ? (~magnitude + 1) : magnitude);
}

Local JSCCx::get(const Local& object, std::string_view name) {
    JSObjectRef o = this->toObject(object);
    JSValueRef exception = nullptr;
    JSValueRef result = JSObjectGetProperty(m_ctx, o, this->nameKey(name), &exception);
    return this->checked(result, exception);
}

Local JSCCx::get(const Local& object, uint32_t index) {
    JSObjectRef o = this->toObject(object);
    JSValueRef exception = nullptr;
    JSValueRef result = JSObjectGetPropertyAtIndex(m_ctx, o, index, &exception);
    return this->checked(result, exception);
}

Local JSCCx::get(const Local& object, const Atom& key) {
    JSObjectRef o = this->toObject(object);
    JSValueRef exception = nullptr;
    JSValueRef result = JSObjectGetProperty(m_ctx, o, this->propertyKey(key.id()), &exception);
    return this->checked(result, exception);
}

Local JSCCx::get(const Local& object, const Local& key) {
    JSObjectRef o = this->toObject(object);
    JSValueRef exception = nullptr;
    JSValueRef result = JSObjectGetPropertyForKey(m_ctx, o, jsc::raw(key), &exception);
    return this->checked(result, exception);
}

void JSCCx::set(const Local& object, std::string_view name, const Local& value) {
    JSObjectRef o = this->toObject(object);
    JSValueRef exception = nullptr;
    JSObjectSetProperty(m_ctx, o, this->nameKey(name), jsc::raw(value), kJSPropertyAttributeNone, &exception);
    this->check(exception);
}

void JSCCx::set(const Local& object, uint32_t index, const Local& value) {
    JSObjectRef o = this->toObject(object);
    JSValueRef exception = nullptr;
    JSObjectSetPropertyAtIndex(m_ctx, o, index, jsc::raw(value), &exception);
    this->check(exception);
}

void JSCCx::defineData(const Local& object, std::string_view name, const Local& value, uint8_t flags) {
    JSValueRef key = JSValueMakeString(m_ctx, this->nameKey(name));
    this->callRealm(Realm::DefineData, {jsc::raw(object), key, jsc::raw(value), JSValueMakeNumber(m_ctx, flags)});
}

void JSCCx::defineData(const Local& object, const Atom& key, const Local& value, uint8_t flags) {
    JSValueRef name = JSValueMakeString(m_ctx, this->propertyKey(key.id()));
    this->callRealm(Realm::DefineData, {jsc::raw(object), name, jsc::raw(value), JSValueMakeNumber(m_ctx, flags)});
}

void JSCCx::defineData(const Local& object, const Local& key, const Local& value, uint8_t flags) {
    this->callRealm(Realm::DefineData, {jsc::raw(object), jsc::raw(key), jsc::raw(value), JSValueMakeNumber(m_ctx, flags)});
}

std::optional<Local> JSCCx::ownDataProperty(const Local& object, std::string_view name) {
    JSValueRef key = JSValueMakeString(m_ctx, this->nameKey(name));
    JSValueRef result = this->callRealm(Realm::OwnDataProperty, {jsc::raw(object), key});
    if (result == this->realmValue(Realm::NoProperty)) {
        return std::nullopt;
    }
    return this->local(result);
}

bool JSCCx::has(const Local& object, std::string_view name) {
    JSObjectRef o = this->toObject(object);
    JSValueRef exception = nullptr;
    const bool out = JSObjectHasPropertyForKey(m_ctx, o, JSValueMakeString(m_ctx, this->nameKey(name)), &exception);
    this->check(exception);
    return out;
}

bool JSCCx::has(const Local& object, const Atom& key) {
    JSObjectRef o = this->toObject(object);
    JSValueRef exception = nullptr;
    const bool out = JSObjectHasPropertyForKey(m_ctx, o, JSValueMakeString(m_ctx, this->propertyKey(key.id())), &exception);
    this->check(exception);
    return out;
}

bool JSCCx::deleteProperty(const Local& object, std::string_view name) {
    JSObjectRef o = this->toObject(object);
    JSValueRef exception = nullptr;
    const bool out = JSObjectDeleteProperty(m_ctx, o, this->nameKey(name), &exception);
    this->check(exception);
    return out;
}

std::vector<String> JSCCx::ownStringKeys(const Local& object, bool enumerableOnly) {
    std::vector<String> out;
    this->forEachOwnKey(object, enumerableOnly, [&](const Local& key) {
        out.push_back(this->toString(key));
        return true;
    });
    return out;
}

void JSCCx::forEachOwnKey(const Local& object, bool enumerableOnly, const std::function<bool(const Local& key)>& visit) {
    // Reflect.ownKeys's snapshot: integer indices first, then strings in their order, then symbols (left out).
    const Local keys = this->local(this->callRealm(Realm::OwnKeys, {jsc::raw(object)}));
    JSObjectRef array = jsc::object(jsc::raw(keys));
    JSValueRef exception = nullptr;
    const double length = JSValueToNumber(m_ctx, JSObjectGetProperty(m_ctx, array, this->nameKey("length"), &exception), &exception);
    this->check(exception);
    JSObjectRef target = this->toObject(object);
    for (uint32_t i = 0; i < uint32_t(length); i++) {
        const Local key = this->checked(JSObjectGetPropertyAtIndex(m_ctx, array, i, &exception), exception);
        if (!JSValueIsString(m_ctx, jsc::raw(key))) {
            continue;
        }
        if (enumerableOnly) {
            const JSValueRef argument = jsc::raw(key);
            JSValueRef enumerable = JSObjectCallAsFunction(m_ctx, this->realm(Realm::PropertyIsEnumerable), target, 1, &argument, &exception);
            this->check(exception);
            if (!JSValueToBoolean(m_ctx, enumerable)) {
                continue;
            }
        }
        if (!visit(key)) {
            return;
        }
    }
}

void JSCCx::freeze(const Local& object) { this->callRealm(Realm::Freeze, {jsc::raw(object)}); }

void JSCCx::defineToStringTag(const Local& object, std::string_view tag) {
    const Local text = this->string(String::fromUTF8(this, tag));
    this->defineData(object, this->wellKnownSymbol(WellKnownSymbol::ToStringTag), text, PropertyFlags::Configurable);
}

Local JSCCx::prototypeOf(const Local& object) { return this->local(this->callRealm(Realm::GetPrototypeOf, {jsc::raw(object)})); }

void JSCCx::setPrototypeOf(const Local& object, const Local& prototype) {
    this->callRealm(Realm::SetPrototypeOf, {jsc::raw(object), jsc::raw(prototype)});
}

Local JSCCx::globalObject() { return Local(m_global); }

Local JSCCx::iteratorMethod(const Local& object) {
    JSObjectRef o = this->toObject(object);
    JSValueRef exception = nullptr;
    JSValueRef result = JSObjectGetPropertyForKey(m_ctx, o, this->realmValue(Realm::SymbolIterator), &exception);
    return this->checked(result, exception);
}

Local JSCCx::intrinsic(Intrinsic which) { return Local(m_intrinsics[size_t(which)]); }

Local JSCCx::wellKnownSymbol(WellKnownSymbol which) {
    switch (which) {
    case WellKnownSymbol::Iterator:
        return this->local(this->realmValue(Realm::SymbolIterator));
    case WellKnownSymbol::ToStringTag:
        return this->local(this->realmValue(Realm::SymbolToStringTag));
    case WellKnownSymbol::Unscopables:
        return this->local(this->realmValue(Realm::SymbolUnscopables));
    }
    return this->undefined();
}

void JSCCx::defineConstructorLinks(const Local& constructor, const Local& prototype) {
    this->callRealm(Realm::LinkConstructor, {jsc::raw(constructor), jsc::raw(prototype), JSValueMakeBoolean(m_ctx, true)});
}

void JSCCx::defineConstructorPrototype(const Local& constructor, const Local& prototype) {
    this->callRealm(Realm::LinkConstructor, {jsc::raw(constructor), jsc::raw(prototype), JSValueMakeBoolean(m_ctx, false)});
}

void JSCCx::pinHostClock() {
    const Local now = this->newFunction([](Cx* ctx, const Local&, std::span<const Local>, int) { return ctx->number(jsc::engine(ctx).hooks().wallClockMs()); },
                                        "now", 0, 0);
    this->callRealm(Realm::PinDate, {jsc::raw(now)});
}

void JSCCx::setRandomSeed(uint64_t seed) {
    // QuickJS's generator (JS_SetRandomSeed, js_math_random): xorshift64*, a draw its top 52 bits over 2^52, so a
    // seeded run draws the same numbers on either engine.
    m_randomState = seed ? seed : 1;
    const Local random = this->newFunction(
        [](Cx* ctx, const Local&, std::span<const Local>, int) {
            JSCCx& e = jsc::engine(ctx);
            uint64_t x = e.m_randomState;
            x ^= x >> 12;
            x ^= x << 25;
            x ^= x >> 27;
            e.m_randomState = x;
            return ctx->number(double((x * 0x2545F4914F6CDD1DULL) >> 12) * 0x1p-52);
        },
        "random", 0, 0);
    this->callRealm(Realm::SeedRandom, {jsc::raw(random)});
}

void JSCCx::defineAccessor(const Local& object, std::string_view name, const Local& getter, const Local& setter, uint8_t flags) {
    JSValueRef key = JSValueMakeString(m_ctx, this->nameKey(name));
    this->callRealm(Realm::DefineAccessor, {jsc::raw(object), key, jsc::raw(getter), jsc::raw(setter), JSValueMakeNumber(m_ctx, flags)});
}

std::optional<Local> JSCCx::cloneBuiltinObject(const Local& object) {
    JSValueRef result = this->callRealm(Realm::CloneBuiltin, {jsc::raw(object)});
    if (result == this->realmValue(Realm::NotCloneable)) {
        return std::nullopt;
    }
    return this->local(result);
}

namespace {

template <class V>
Local callAny(JSCCx* cx, const Local& function, const Local& thisArg, std::span<const V> args) {
    JSContextRef ctx = cx->context();
    if (cx->isStopped()) {
        cx->raise(cx->interruptedError());
    }
    JSValueRef f = jsc::raw(function);
    if (!JSValueIsObject(ctx, f) || !JSObjectIsFunction(ctx, jsc::object(f))) {
        cx->throwError(ErrorKind::TypeError, "not a function");
    }
    std::vector<JSValueRef> argv;
    argv.reserve(args.size());
    for (const V& a : args) {
        argv.push_back(jsc::raw(a));
    }
    JSValueRef self = jsc::raw(thisArg);
    JSValueRef exception = nullptr;
    if (JSValueIsObject(ctx, self)) {
        JSValueRef result = JSObjectCallAsFunction(ctx, jsc::object(f), jsc::object(self), argv.size(), argv.data(), &exception);
        cx->checkAfterEntry();
        if (cx->isStopped()) {
            cx->raise(exception ? exception : cx->interruptedError());
        }
        return cx->checked(result, exception);
    }
    // A primitive `this` (undefined included): JSC's API takes only an object, so through the realm's Reflect.apply.
    JSObjectRef list = JSObjectMakeArray(ctx, argv.size(), argv.data(), &exception);
    cx->check(exception);
    const JSValueRef arguments[3] = {f, self, list};
    JSValueRef result = JSObjectCallAsFunction(ctx, cx->realm(JSCCx::Realm::CallWithThis), nullptr, 3, arguments, &exception);
    cx->checkAfterEntry();
    if (cx->isStopped()) {
        cx->raise(exception ? exception : cx->interruptedError());
    }
    return cx->checked(result, exception);
}

} // namespace

Local JSCCx::call(const Local& function, const Local& thisArg, std::span<const Local> args) { return callAny(this, function, thisArg, args); }

Local JSCCx::callWithValues(const Local& function, const Local& thisArg, std::span<const Value> args) {
    return callAny(this, function, thisArg, args);
}

Local JSCCx::construct(const Local& constructor, std::span<const Local> args) {
    this->refuseIfStopped();
    JSValueRef c = jsc::raw(constructor);
    if (!JSValueIsObject(m_ctx, c) || !JSObjectIsConstructor(m_ctx, jsc::object(c))) {
        this->throwError(ErrorKind::TypeError, "not a constructor");
    }
    std::vector<JSValueRef> argv;
    argv.reserve(args.size());
    for (const Local& a : args) {
        argv.push_back(jsc::raw(a));
    }
    JSValueRef exception = nullptr;
    JSObjectRef result = JSObjectCallAsConstructor(m_ctx, jsc::object(c), argv.size(), argv.data(), &exception);
    return this->entryResult(result, exception);
}

Local JSCCx::jsonStringify(const Local& value) {
    JSValueRef exception = nullptr;
    JSStringRef text = JSValueCreateJSONString(m_ctx, jsc::raw(value), 0, &exception);
    this->check(exception);
    if (!text) {
        return this->undefined();
    }
    JSValueRef result = JSValueMakeString(m_ctx, text);
    JSStringRelease(text);
    return this->local(result);
}

BufferSourceBytes JSCCx::bufferSourceBytes(const Local& value) {
    BufferSourceBytes out;
    JSValueRef v = jsc::raw(value);
    if (!JSValueIsObject(m_ctx, v)) {
        return out;
    }
    JSValueRef exception = nullptr;
    const JSTypedArrayType type = JSValueGetTypedArrayType(m_ctx, v, &exception);
    this->check(exception);
    JSObjectRef o = jsc::object(v);
    if (type == kJSTypedArrayTypeArrayBuffer) {
        out.isBufferSource = true;
        void* bytes = JSObjectGetArrayBufferBytesPtr(m_ctx, o, &exception);
        this->check(exception);
        const size_t length = JSObjectGetArrayBufferByteLength(m_ctx, o, &exception);
        this->check(exception);
        // Detached by ArrayBuffer.prototype.detached where JSC has it; else by its bytes (none for a detached buffer, a
        // pointer for an empty live one).
        const JSValueRef detachedGetter = this->realmValue(Realm::ArrayBufferDetached);
        bool isDetached = bytes == nullptr;
        if (JSValueIsObject(m_ctx, detachedGetter)) {
            JSValueRef answer = JSObjectCallAsFunction(m_ctx, jsc::object(detachedGetter), o, 0, nullptr, &exception);
            this->check(exception);
            isDetached = JSValueToBoolean(m_ctx, answer);
        }
        if (isDetached) {
            out.detached = true;
            return out;
        }
        if (bytes) {
            out.bytes = std::span<uint8_t>(static_cast<uint8_t*>(bytes), length);
        }
        return out;
    }
    if (type != kJSTypedArrayTypeNone) {
        out.isBufferSource = true;
        // The pointer is the buffer's start: the view's offset is added here.
        auto* bytes = static_cast<uint8_t*>(JSObjectGetTypedArrayBytesPtr(m_ctx, o, &exception));
        this->check(exception);
        const size_t offset = JSObjectGetTypedArrayByteOffset(m_ctx, o, &exception);
        const size_t length = JSObjectGetTypedArrayByteLength(m_ctx, o, &exception);
        this->check(exception);
        if (bytes) {
            out.bytes = std::span<uint8_t>(bytes + offset, length);
        }
        return out;
    }
    if (!JSValueToBoolean(m_ctx, this->callRealm(Realm::IsDataView, {v}))) {
        return out;
    }
    // The view's own slots, through the accessors the runtime took at startup.
    out.isBufferSource = true;
    auto slot = [&](Intrinsic getter) {
        JSValueRef result = JSObjectCallAsFunction(m_ctx, jsc::object(jsc::raw(m_intrinsics[size_t(getter)])), o, 0, nullptr, &exception);
        return this->checked(result, exception);
    };
    const Local buffer = slot(Intrinsic::DataViewBuffer);
    const double byteOffset = this->toNumber(slot(Intrinsic::DataViewByteOffset));
    const double byteLength = this->toNumber(slot(Intrinsic::DataViewByteLength));
    if (byteOffset < 0 || byteLength < 0) {
        out.rangeValid = false;
        return out;
    }
    JSObjectRef b = jsc::object(jsc::raw(buffer));
    void* bytes = JSObjectGetArrayBufferBytesPtr(m_ctx, b, &exception);
    this->check(exception);
    const size_t size = JSObjectGetArrayBufferByteLength(m_ctx, b, &exception);
    this->check(exception);
    if (bytes && size_t(byteOffset) <= size && size_t(byteLength) <= size - size_t(byteOffset)) {
        out.bytes = std::span<uint8_t>(static_cast<uint8_t*>(bytes) + size_t(byteOffset), size_t(byteLength));
    }
    return out;
}

Local JSCCx::newArrayBufferCopy(std::span<const uint8_t> bytes) {
    JSValueRef exception = nullptr;
    JSValueRef size = JSValueMakeNumber(m_ctx, double(bytes.size()));
    JSObjectRef buffer = JSObjectCallAsConstructor(m_ctx, this->realm(Realm::ArrayBufferConstructor), 1, &size, &exception);
    const Local made = this->checked(buffer, exception);
    if (!bytes.empty()) {
        void* data = JSObjectGetArrayBufferBytesPtr(m_ctx, buffer, &exception);
        this->check(exception);
        std::memcpy(data, bytes.data(), bytes.size());
    }
    return made;
}

Local JSCCx::newUint8ArrayCopy(std::span<const uint8_t> bytes) {
    JSValueRef exception = nullptr;
    JSObjectRef array = JSObjectMakeTypedArray(m_ctx, kJSTypedArrayTypeUint8Array, bytes.size(), &exception);
    const Local made = this->checked(array, exception);
    if (!bytes.empty()) {
        void* data = JSObjectGetTypedArrayBytesPtr(m_ctx, array, &exception);
        this->check(exception);
        std::memcpy(data, bytes.data(), bytes.size());
    }
    return made;
}

Local JSCCx::newUint8ClampedArray(size_t length) {
    JSValueRef exception = nullptr;
    JSObjectRef array = JSObjectMakeTypedArray(m_ctx, kJSTypedArrayTypeUint8ClampedArray, length, &exception);
    return this->checked(array, exception);
}

bool JSCCx::isUint8ClampedArray(const Local& value) {
    return JSValueGetTypedArrayType(m_ctx, jsc::raw(value), nullptr) == kJSTypedArrayTypeUint8ClampedArray;
}

std::optional<TypedArrayView> JSCCx::typedArray(const Local& value) {
    const JSTypedArrayType type = JSValueGetTypedArrayType(m_ctx, jsc::raw(value), nullptr);
    TypedArrayView view;
    switch (type) {
    case kJSTypedArrayTypeInt8Array:
        view.kind = TypedArrayKind::Int8;
        view.elementSize = 1;
        break;
    case kJSTypedArrayTypeUint8Array:
        view.kind = TypedArrayKind::Uint8;
        view.elementSize = 1;
        break;
    case kJSTypedArrayTypeUint8ClampedArray:
        view.kind = TypedArrayKind::Uint8Clamped;
        view.elementSize = 1;
        break;
    case kJSTypedArrayTypeInt16Array:
        view.kind = TypedArrayKind::Int16;
        view.elementSize = 2;
        break;
    case kJSTypedArrayTypeUint16Array:
        view.kind = TypedArrayKind::Uint16;
        view.elementSize = 2;
        break;
    case kJSTypedArrayTypeInt32Array:
        view.kind = TypedArrayKind::Int32;
        view.elementSize = 4;
        break;
    case kJSTypedArrayTypeUint32Array:
        view.kind = TypedArrayKind::Uint32;
        view.elementSize = 4;
        break;
    case kJSTypedArrayTypeFloat32Array:
        view.kind = TypedArrayKind::Float32;
        view.elementSize = 4;
        break;
    case kJSTypedArrayTypeFloat64Array:
        view.kind = TypedArrayKind::Float64;
        view.elementSize = 8;
        break;
    default:
        if (type == kBigInt64Array || type == kBigUint64Array) {
            view.kind = type == kBigInt64Array ? TypedArrayKind::BigInt64 : TypedArrayKind::BigUint64;
            view.elementSize = 8;
            break;
        }
        // An ArrayBuffer, none, or a kind JSC's API does not name (Float16Array: D10).
        return std::nullopt;
    }
    JSObjectRef o = jsc::object(jsc::raw(value));
    JSValueRef exception = nullptr;
    view.buffer = this->checked(JSObjectGetTypedArrayBuffer(m_ctx, o, &exception), exception);
    view.byteOffset = JSObjectGetTypedArrayByteOffset(m_ctx, o, &exception);
    view.length = JSObjectGetTypedArrayLength(m_ctx, o, &exception);
    this->check(exception);
    return view;
}

Local JSCCx::newTypedArray(TypedArrayKind kind, const Local& buffer, size_t byteOffset, size_t length) {
    JSTypedArrayType type = kJSTypedArrayTypeNone;
    switch (kind) {
    case TypedArrayKind::Uint8Clamped:
        type = kJSTypedArrayTypeUint8ClampedArray;
        break;
    case TypedArrayKind::Int8:
        type = kJSTypedArrayTypeInt8Array;
        break;
    case TypedArrayKind::Uint8:
        type = kJSTypedArrayTypeUint8Array;
        break;
    case TypedArrayKind::Int16:
        type = kJSTypedArrayTypeInt16Array;
        break;
    case TypedArrayKind::Uint16:
        type = kJSTypedArrayTypeUint16Array;
        break;
    case TypedArrayKind::Int32:
        type = kJSTypedArrayTypeInt32Array;
        break;
    case TypedArrayKind::Uint32:
        type = kJSTypedArrayTypeUint32Array;
        break;
    case TypedArrayKind::BigInt64:
        type = kBigInt64Array;
        break;
    case TypedArrayKind::BigUint64:
        type = kBigUint64Array;
        break;
    case TypedArrayKind::Float32:
        type = kJSTypedArrayTypeFloat32Array;
        break;
    case TypedArrayKind::Float64:
        type = kJSTypedArrayTypeFloat64Array;
        break;
    case TypedArrayKind::Float16:
        this->throwError(ErrorKind::TypeError, "Float16Array is not supported here");
    }
    JSValueRef exception = nullptr;
    JSObjectRef made = JSObjectMakeTypedArrayWithArrayBufferAndOffset(m_ctx, type, jsc::object(jsc::raw(buffer)), byteOffset, length, &exception);
    return this->checked(made, exception);
}

bool JSCCx::isArrayBuffer(const Local& value) {
    return JSValueGetTypedArrayType(m_ctx, jsc::raw(value), nullptr) == kJSTypedArrayTypeArrayBuffer;
}

bool JSCCx::isDataView(const Local& value) {
    return JSValueIsObject(m_ctx, jsc::raw(value)) && JSValueToBoolean(m_ctx, this->callRealm(Realm::IsDataView, {jsc::raw(value)}));
}

void JSCCx::throwError(ErrorKind kind, std::string_view message) {
    const Local error = this->newError(kind, message);
    this->raise(jsc::raw(error));
}

void JSCCx::throwValue(const Local& value) { this->raise(jsc::raw(value)); }

void JSCCx::throwDOMException(const char* name, std::string_view message) {
    JSStringRef m = JSStringCreateWithUTF8CString(std::string(message).c_str());
    JSStringRef n = JSStringCreateWithUTF8CString(name);
    const JSValueRef arguments[2] = {JSValueMakeString(m_ctx, m), JSValueMakeString(m_ctx, n)};
    JSStringRelease(m);
    JSStringRelease(n);
    JSValueRef exception = nullptr;
    JSObjectRef error = JSObjectCallAsConstructor(m_ctx, this->realm(Realm::DOMExceptionConstructor), 2, arguments, &exception);
    this->raise(error ? static_cast<JSValueRef>(error) : exception);
}

Local JSCCx::takeException() {
    if (!m_pending.context()) {
        return this->undefined();
    }
    Value pending = std::move(m_pending);
    m_pending = Value();
    return Local(std::move(pending));
}

ExceptionKind JSCCx::exceptionKind(const Local&) {
    // Once stopped nothing can catch anything (JSC terminates the script at its next check); before, every exception
    // is a script's. The engine's own out-of-memory error is no stop here: the account's refusal latches Memory first.
    return m_stopped ? ExceptionKind::Uncatchable : ExceptionKind::Ordinary;
}

PromiseCapability JSCCx::newPromise() {
    JSObjectRef resolve = nullptr;
    JSObjectRef reject = nullptr;
    JSValueRef exception = nullptr;
    JSObjectRef promise = JSObjectMakeDeferredPromise(m_ctx, &resolve, &reject, &exception);
    this->check(exception);
    return PromiseCapability{this->local(promise), this->local(resolve), this->local(reject)};
}

PromiseState JSCCx::promiseState(const Local& value) {
    // JSC's API cannot read a promise's state; only a module's evaluation asks, and JSC's modules are no promises.
    if (JSValueIsObject(m_ctx, jsc::raw(value)) && JSValueToBoolean(m_ctx, this->callRealm(Realm::IsPromise, {jsc::raw(value)}))) {
        return PromiseState::Pending;
    }
    return PromiseState::NotAPromise;
}

Local JSCCx::promiseResult(const Local&) { return this->undefined(); }

void JSCCx::markPromiseHandled(const Local& promise) {
    // A reaction marks it handled; the rejection is passed to a reaction that drops it, so the derived promise
    // fulfills. Through the realm, so nothing a widget changed on Promise runs inside the host's algorithm.
    const Local drop = this->newFunction([](Cx* cx, const Local&, std::span<const Local>, int) { return cx->undefined(); }, "", 1, 0);
    this->callRealm(Realm::MarkHandled, {jsc::raw(promise), jsc::raw(drop)});
}

Local JSCCx::evaluate(std::string_view source, const char* filename, ScriptKind kind) {
    this->refuseIfStopped();
    m_heap->reap(this->runtime());
    std::string text(source);
    if (kind == ScriptKind::Module) {
        text = "\"use strict\";" + text;
    }
    // ASCII without NUL goes in as it is; anything else is decoded as QuickJS decodes it (WTF-8: a lone surrogate's
    // sequence is that unit), which JSC's UTF-8 decoder would refuse.
    bool ascii = true;
    for (char c : text) {
        ascii = ascii && c != 0 && uint8_t(c) < 0x80;
    }
    JSStringRef sourceText = ascii ? JSStringCreateWithUTF8CString(text.c_str()) : jsc::makeJSString(String::fromUTF8(this, text));
    JSStringRef url = JSStringCreateWithUTF8CString(filename ? filename : "");
    JSValueRef exception = nullptr;
    JSValueRef result = nullptr;
    if (kind == ScriptKind::Module) {
        // JSC's API has no module scripts: the source is a strict function's body, called with `this` undefined (an
        // `import` or `export` is a SyntaxError there; D10).
        JSObjectRef function = JSObjectMakeFunction(m_ctx, nullptr, 0, nullptr, sourceText, url, 1, &exception);
        if (!exception) {
            JSObjectRef list = JSObjectMakeArray(m_ctx, 0, nullptr, &exception);
            if (!exception) {
                JSValueRef arguments[3] = {function, jsc::undefinedRef(), list};
                result = JSObjectCallAsFunction(m_ctx, this->realm(Realm::CallWithThis), nullptr, 3, arguments, &exception);
            }
        }
    } else {
        result = JSEvaluateScript(m_ctx, sourceText, nullptr, url, 1, &exception);
    }
    JSStringRelease(sourceText);
    JSStringRelease(url);
    return this->entryResult(result, exception);
}

std::optional<ErrorLocation> JSCCx::errorLocation(const Local& error) {
    if (!this->isError(error)) {
        return std::nullopt;
    }
    const Local stack = this->get(error, "stack");
    if (!JSValueIsString(m_ctx, jsc::raw(stack))) {
        return std::nullopt;
    }
    // JSC's frames: "name@file:line:column", "file:line:column" for a frame of global code without a name, or
    // "name@[native code]".
    const String text = this->toString(stack);
    const StringView v = text.view();
    auto at = [&](uint32_t i) -> uint32_t { return v.latin1 ? v.latin1[i] : v.utf16[i]; };
    auto number = [&](uint32_t begin, uint32_t end, uint32_t* out) {
        if (begin >= end || end - begin > 9) {
            return false;
        }
        uint32_t n = 0;
        for (uint32_t i = begin; i < end; i++) {
            if (at(i) < '0' || at(i) > '9') {
                return false;
            }
            n = n * 10 + (at(i) - '0');
        }
        *out = n;
        return true;
    };
    for (uint32_t start = 0; start < v.length;) {
        uint32_t end = start;
        while (end < v.length && at(end) != '\n') {
            end++;
        }
        uint32_t colon2 = UINT32_MAX;
        uint32_t colon1 = UINT32_MAX;
        for (uint32_t i = end; i-- > start;) {
            if (at(i) == ':') {
                if (colon2 == UINT32_MAX) {
                    colon2 = i;
                } else {
                    colon1 = i;
                    break;
                }
            }
        }
        uint32_t lineno = 0;
        uint32_t colno = 0;
        if (colon1 != UINT32_MAX && number(colon1 + 1, colon2, &lineno) && number(colon2 + 1, end, &colno)) {
            uint32_t fileBegin = start;
            for (uint32_t i = start; i < colon1; i++) {
                if (at(i) == '@') {
                    fileBegin = i + 1;
                    break;
                }
            }
            return ErrorLocation{text.substring(this, fileBegin, colon1), lineno, colno};
        }
        start = end + 1;
    }
    return std::nullopt;
}

} // namespace wr
