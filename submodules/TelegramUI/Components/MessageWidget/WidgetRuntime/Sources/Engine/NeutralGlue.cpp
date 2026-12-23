#include "Sources/Engine/NeutralGlue.h"

#include <cmath>
#include <string>

namespace wr::va {

namespace {

/// The integer part of `d` modulo 2^bits (32 or 64), as an unsigned number; NaN and the infinities 0. The remainder of
/// the magnitude is exact in a double (fmod is), and a negative number's is negated in unsigned arithmetic: adding 2^64
/// to a small negative remainder would round to 2^64 itself.
uint64_t moduloPowerOfTwo(double d, int bits) {
    if (!std::isfinite(d)) {
        return 0;
    }
    const double t = std::trunc(d);
    uint64_t u = uint64_t(std::fmod(std::fabs(t), std::ldexp(1.0, bits)));
    if (t < 0) {
        u = 0 - u;
    }
    return bits == 64 ? u : u & ((uint64_t(1) << bits) - 1);
}

} // namespace

int32_t toInt32(Cx* ctx, const Local& value) {
    return int32_t(uint32_t(moduloPowerOfTwo(ctx->toNumber(value), 32)));
}

int64_t toInt64(Cx* ctx, const Local& value) {
    return int64_t(moduloPowerOfTwo(ctx->toNumber(value), 64));
}

template <> bool Converter<bool>::from(Cx* ctx, const Local& v, const ArgInfo&) {
    return ctx->toBoolean(v);
}

template <> int8_t Converter<int8_t>::from(Cx* ctx, const Local& v, const ArgInfo&) { return int8_t(toInt32(ctx, v)); }
template <> uint8_t Converter<uint8_t>::from(Cx* ctx, const Local& v, const ArgInfo&) { return uint8_t(toInt32(ctx, v)); }
template <> int16_t Converter<int16_t>::from(Cx* ctx, const Local& v, const ArgInfo&) { return int16_t(toInt32(ctx, v)); }
template <> uint16_t Converter<uint16_t>::from(Cx* ctx, const Local& v, const ArgInfo&) { return uint16_t(toInt32(ctx, v)); }
template <> int32_t Converter<int32_t>::from(Cx* ctx, const Local& v, const ArgInfo&) { return toInt32(ctx, v); }
template <> uint32_t Converter<uint32_t>::from(Cx* ctx, const Local& v, const ArgInfo&) { return uint32_t(toInt32(ctx, v)); }
template <> int64_t Converter<int64_t>::from(Cx* ctx, const Local& v, const ArgInfo&) { return toInt64(ctx, v); }
template <> uint64_t Converter<uint64_t>::from(Cx* ctx, const Local& v, const ArgInfo&) { return uint64_t(toInt64(ctx, v)); }

template <> double Converter<double>::from(Cx* ctx, const Local& v, const ArgInfo& info) {
    const double r = ctx->toNumber(v);
    if (!std::isfinite(r)) {
        throw TypeError{argumentMessage(info, "is not a finite floating-point value.")};
    }
    return r;
}

template <> Unrestricted Converter<Unrestricted>::from(Cx* ctx, const Local& v, const ArgInfo&) {
    return Unrestricted{ctx->toNumber(v)};
}

template <> String Converter<String>::from(Cx* ctx, const Local& v, const ArgInfo&) {
    return ctx->toString(v);
}

template <> USVString Converter<USVString>::from(Cx* ctx, const Local& v, const ArgInfo&) {
    String s = ctx->toString(v);
    const StringView view = s.view();
    if (!view.utf16) {
        return USVString(std::move(s));
    }
    std::u16string out(reinterpret_cast<const char16_t*>(view.utf16), view.length);
    bool changed = false;
    for (size_t i = 0; i < out.size(); i++) {
        const char16_t c = out[i];
        if (c >= 0xD800 && c <= 0xDBFF && i + 1 < out.size() && out[i + 1] >= 0xDC00 && out[i + 1] <= 0xDFFF) {
            i++;
        } else if (c >= 0xD800 && c <= 0xDFFF) {
            out[i] = 0xFFFD;
            changed = true;
        }
    }
    return changed ? USVString(String::fromUTF16(ctx, out.data(), out.size())) : USVString(std::move(s));
}

template <> LegacyNullToEmptyString Converter<LegacyNullToEmptyString>::from(Cx* ctx, const Local& v, const ArgInfo&) {
    if (ctx->isNull(v)) {
        return LegacyNullToEmptyString(String());
    }
    return LegacyNullToEmptyString(ctx->toString(v));
}

template <> Value Converter<Value>::from(Cx*, const Local& v, const ArgInfo&) {
    return v;
}

template <> Object Converter<Object>::from(Cx* ctx, const Local& v, const ArgInfo& info) {
    if (!ctx->isObject(v)) {
        throw TypeError{argumentMessage(info, "is not an object.")};
    }
    return Object(v);
}

template <> Callback Converter<Callback>::from(Cx* ctx, const Local& v, const ArgInfo& info) {
    if (!ctx->isFunction(v)) {
        throw TypeError{argumentMessage(info, "is not a function.")};
    }
    return Callback(v);
}

template <> CallbackInterface Converter<CallbackInterface>::from(Cx* ctx, const Local& v, const ArgInfo& info) {
    if (!ctx->isObject(v)) {
        throw TypeError{argumentMessage(info, "is not an object.")};
    }
    return CallbackInterface(v);
}

std::optional<LegacyCallback> Converter<std::optional<LegacyCallback>>::from(Cx* ctx, const Local& v, const ArgInfo&) {
    if (!ctx->isObject(v)) {
        return std::nullopt;
    }
    return LegacyCallback(v);
}

Local applyNewTarget(Cx* ctx, const Local& made, const Local& newTarget, uint16_t iface) {
    if (ctx->isObject(newTarget) && !ctx->strictEquals(newTarget, ctx->interfaceObject(iface))) {
        const Local prototype = ctx->get(newTarget, "prototype");
        if (ctx->isObject(prototype)) {
            ctx->setPrototypeOf(made, prototype);
        }
    }
    return made;
}

void replaceAttribute(Cx* ctx, const Local& thisArg, const char* name, const Local& value) {
    const Local target = ctx->isNullish(thisArg) ? ctx->globalObject() : thisArg;
    if (!ctx->isObject(target)) {
        throw TypeError{std::string("Cannot set '") + name + "' on a value that is not an object."};
    }
    ctx->defineData(target, name, value, PropertyFlags::Writable | PropertyFlags::Enumerable | PropertyFlags::Configurable);
}

} // namespace wr::va
