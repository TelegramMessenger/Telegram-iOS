// The value-API glue's helpers (M2; //build-system/WidgetIDL's `valueapi` back end): WebIDL's conversions and returns
// over Cx, for every engine. Each conversion gives what the QuickJS glue's gives (Sources/Engine/QuickJS/Glue.h), the
// integers computed from ToNumber by WebIDL's own arithmetic (never an engine's ToInt64, which another engine may
// wrap or saturate otherwise), pinned by Tests/QuickJS/NeutralGlueTests.cpp over an edge table.
#pragma once

#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <type_traits>
#include <variant>
#include <vector>

#include "Sources/Engine/Cx.h"
#include "Sources/Engine/Interfaces.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Engine/ValueAPIGlue.h"
#include "Sources/Support/Callbacks.h"
#include "Sources/Support/Errors.h"
#include "Sources/Support/PlatformObject.h"

namespace wr::va {

/// ECMA-262 ToInt32 / ToInt64-as-WebIDL (`long long`): ToNumber, the integer part, modulo 2^32 / 2^64, NaN and the
/// infinities 0. Can run script (valueOf).
int32_t toInt32(Cx* ctx, const Local& value);
int64_t toInt64(Cx* ctx, const Local& value);

template <class T>
struct Converter {
    static T from(Cx* ctx, const Local& v, const ArgInfo& info);
};

template <class T>
T convert(Cx* ctx, const Local& v, const ArgInfo& info) {
    return Converter<T>::from(ctx, v, info);
}

/// A variadic argument's values from `start` on.
template <class T>
std::vector<T> convertRest(Cx* ctx, std::span<const Local> args, size_t start, const ArgInfo& info) {
    std::vector<T> out;
    for (size_t i = start; i < args.size(); i++) {
        out.push_back(Converter<T>::from(ctx, args[i], ArgInfo{info.interface, info.member, int(i)}));
    }
    return out;
}

/// WebIDL 3.7.5 and 3.7.6: an undefined or null `this` is the realm's global object, so the brand check passes only
/// for an interface the global implements.
template <class Impl>
Impl& thisAs(Cx* ctx, const Local& thisArg, uint16_t iface, const char* member) {
    Impl* p = ctx->isNullish(thisArg) ? unwrap<Impl>(ctx, ctx->globalObject(), iface) : unwrap<Impl>(ctx, thisArg, iface);
    if (!p) {
        throw TypeError{std::string("Illegal invocation (") + member + ")"};
    }
    return *p;
}

template <> bool Converter<bool>::from(Cx*, const Local&, const ArgInfo&);
template <> int8_t Converter<int8_t>::from(Cx*, const Local&, const ArgInfo&);
template <> uint8_t Converter<uint8_t>::from(Cx*, const Local&, const ArgInfo&);
template <> int16_t Converter<int16_t>::from(Cx*, const Local&, const ArgInfo&);
template <> uint16_t Converter<uint16_t>::from(Cx*, const Local&, const ArgInfo&);
template <> int32_t Converter<int32_t>::from(Cx*, const Local&, const ArgInfo&);
template <> uint32_t Converter<uint32_t>::from(Cx*, const Local&, const ArgInfo&);
template <> int64_t Converter<int64_t>::from(Cx*, const Local&, const ArgInfo&);
template <> uint64_t Converter<uint64_t>::from(Cx*, const Local&, const ArgInfo&);
template <> double Converter<double>::from(Cx*, const Local&, const ArgInfo&);
template <> Unrestricted Converter<Unrestricted>::from(Cx*, const Local&, const ArgInfo&);
template <> String Converter<String>::from(Cx*, const Local&, const ArgInfo&);
template <> USVString Converter<USVString>::from(Cx*, const Local&, const ArgInfo&);
template <> LegacyNullToEmptyString Converter<LegacyNullToEmptyString>::from(Cx*, const Local&, const ArgInfo&);
template <> Value Converter<Value>::from(Cx*, const Local&, const ArgInfo&);
template <> Object Converter<Object>::from(Cx*, const Local&, const ArgInfo&);
template <> Callback Converter<Callback>::from(Cx*, const Local&, const ArgInfo&);
template <> CallbackInterface Converter<CallbackInterface>::from(Cx*, const Local&, const ArgInfo&);

/// [LegacyTreatNonObjectAsNull]: a non-object converts to null; any object is kept, callable or not.
template <>
struct Converter<std::optional<LegacyCallback>> {
    static std::optional<LegacyCallback> from(Cx* ctx, const Local& v, const ArgInfo& info);
};

template <class T>
struct Converter<T*> {
    static T* from(Cx* ctx, const Local& v, const ArgInfo& info) { return convertInterface<T>(ctx, v, InterfaceIndexOf<T>::value, info); }
};

template <class T>
struct Converter<OrNull<T>> {
    static OrNull<T> from(Cx* ctx, const Local& v, const ArgInfo& info) {
        if (ctx->isNullish(v)) {
            return OrNull<T>{};
        }
        return OrNull<T>{Converter<T*>::from(ctx, v, info)};
    }
};

template <class T>
struct Converter<std::optional<T>> {
    static std::optional<T> from(Cx* ctx, const Local& v, const ArgInfo& info) {
        if (ctx->isNullish(v)) {
            return std::nullopt;
        }
        return Converter<T>::from(ctx, v, info);
    }
};

// Returns: each WebIDL return type as a Local.
inline Local toLocal(Cx* ctx, bool v) { return ctx->boolean(v); }
inline Local toLocal(Cx* ctx, int8_t v) { return ctx->number(v); }
inline Local toLocal(Cx* ctx, uint8_t v) { return ctx->number(v); }
inline Local toLocal(Cx* ctx, int16_t v) { return ctx->number(v); }
inline Local toLocal(Cx* ctx, uint16_t v) { return ctx->number(v); }
inline Local toLocal(Cx* ctx, int32_t v) { return ctx->number(v); }
inline Local toLocal(Cx* ctx, uint32_t v) { return ctx->number(v); }
inline Local toLocal(Cx* ctx, int64_t v) { return ctx->number(double(v)); }
inline Local toLocal(Cx* ctx, uint64_t v) { return ctx->number(double(v)); }
inline Local toLocal(Cx* ctx, double v) { return ctx->number(v); }
inline Local toLocal(Cx* ctx, Unrestricted v) { return ctx->number(v.value); }
inline Local toLocal(Cx* ctx, const String& v) { return ctx->string(v); }
inline Local toLocal(Cx*, const Value& v) { return Local(v); }
inline Local toLocal(Cx*, Local v) { return v; }
// The templates call one another (an optional Ref, a sequence of optionals): all are declared before any is defined.
template <class T>
Local toLocal(Cx* ctx, const std::optional<T>& v);
template <class T, std::enable_if_t<std::is_base_of_v<PlatformObject, T>, int> = 0>
Local toLocal(Cx* ctx, T* p);
template <class T>
Local toLocal(Cx* ctx, const Ref<T>& r);
template <class T>
Local toLocal(Cx* ctx, const std::vector<T>& items);
template <class T>
Local toLocal(Cx* ctx, const std::optional<T>& v) {
    return v ? toLocal(ctx, *v) : ctx->null();
}
template <class T, std::enable_if_t<std::is_base_of_v<PlatformObject, T>, int>>
Local toLocal(Cx* ctx, T* p) {
    return p ? p->object(ctx) : ctx->null();
}
template <class T>
Local toLocal(Cx* ctx, const Ref<T>& r) {
    return r ? r->object(ctx) : ctx->null();
}
/// A sequence<T> return value: a new array.
template <class T>
Local toLocal(Cx* ctx, const std::vector<T>& items) {
    const Local array = ctx->newArray();
    for (uint32_t i = 0; i < items.size(); i++) {
        ctx->set(array, i, toLocal(ctx, items[i]));
    }
    return array;
}

/// The exotic hooks of an interface with an indexed getter: Impl provides `uint32_t length(Cx*)` and
/// `Value indexedValue(Cx*, uint32_t)`.
template <class Impl>
struct IndexedExoticHooks {
    static uint32_t length(Cx* ctx, PlatformObject& self) { return static_cast<Impl&>(self).length(ctx); }
    static Local indexedValue(Cx* ctx, PlatformObject& self, uint32_t index) { return Local(static_cast<Impl&>(self).indexedValue(ctx, index)); }
    static constexpr ExoticHooks hooks = {ExoticKind::Indexed, length, indexedValue, nullptr, nullptr, nullptr, nullptr};
};

/// The exotic hooks of an interface with named properties and no indexed getter: Impl provides
/// `std::vector<String> supportedNames(Cx*)`, `std::optional<String> namedValue(Cx*, const String&)`,
/// `void setNamed(Cx*, const String&, const String&)` and `bool deleteNamed(Cx*, const String&)`.
template <class Impl>
struct NamedExoticHooks {
    static std::vector<String> supportedNames(Cx* ctx, PlatformObject& self) { return static_cast<Impl&>(self).supportedNames(ctx); }
    static std::optional<String> namedValue(Cx* ctx, PlatformObject& self, const String& name) { return static_cast<Impl&>(self).namedValue(ctx, name); }
    static void setNamed(Cx* ctx, PlatformObject& self, const String& name, const String& value) { static_cast<Impl&>(self).setNamed(ctx, name, value); }
    static bool deleteNamed(Cx* ctx, PlatformObject& self, const String& name) { return static_cast<Impl&>(self).deleteNamed(ctx, name); }
    static constexpr ExoticHooks hooks = {ExoticKind::Named, nullptr, nullptr, supportedNames, namedValue, setNamed, deleteNamed};
};

/// WebIDL's "new target" step of a constructor: an object made for a subclass gets the subclass's prototype.
Local applyNewTarget(Cx* ctx, const Local& made, const Local& newTarget, uint16_t iface);
/// [Replaceable]'s setter (WebIDL 3.7.6): an own data property named `name` of `thisArg`, or of the global when it is
/// undefined or null, with `value`.
void replaceAttribute(Cx* ctx, const Local& thisArg, const char* name, const Local& value);

} // namespace wr::va
