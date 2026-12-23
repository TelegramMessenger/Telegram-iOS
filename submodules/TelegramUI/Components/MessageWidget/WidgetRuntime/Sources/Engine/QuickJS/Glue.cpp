#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Sources/Engine/QuickJS/Glue.h"

#include <cmath>

#include "Sources/Runtime/Runtime.h"

namespace wr {

AtomId tableAtom(Cx* ctx, uint16_t id) {
    return ctx->tableAtom(id);
}

void replaceAttribute(Cx* ctx, JSValueConst thisVal, const char* name, JSValueConst value) {
    Value target = JS_IsUndefined(thisVal) || JS_IsNull(thisVal) ? qjs::adopt(ctx, JS_GetGlobalObject(wr::qjs::raw(ctx))) : qjs::dup(ctx, thisVal);
    if (!JS_IsObject(qjs::raw(target))) {
        throw TypeError{std::string("Cannot set '") + name + "' on a value that is not an object."};
    }
    check(ctx, JS_DefinePropertyValueStr(wr::qjs::raw(ctx), qjs::raw(target), name, JS_DupValue(wr::qjs::raw(ctx), value), JS_PROP_C_W_E | JS_PROP_THROW));
}

template <> bool Converter<bool>::from(Cx* ctx, JSValueConst v, const ArgInfo&) {
    return JS_ToBool(wr::qjs::raw(ctx), v) == 1;
}

static int32_t toInt32(Cx* ctx, JSValueConst v) {
    int32_t r = 0;
    check(ctx, JS_ToInt32(wr::qjs::raw(ctx), &r, v));
    return r;
}

template <> int8_t Converter<int8_t>::from(Cx* ctx, JSValueConst v, const ArgInfo&) { return int8_t(toInt32(ctx, v)); }
template <> uint8_t Converter<uint8_t>::from(Cx* ctx, JSValueConst v, const ArgInfo&) { return uint8_t(toInt32(ctx, v)); }
template <> int16_t Converter<int16_t>::from(Cx* ctx, JSValueConst v, const ArgInfo&) { return int16_t(toInt32(ctx, v)); }
template <> uint16_t Converter<uint16_t>::from(Cx* ctx, JSValueConst v, const ArgInfo&) { return uint16_t(toInt32(ctx, v)); }
template <> int32_t Converter<int32_t>::from(Cx* ctx, JSValueConst v, const ArgInfo&) { return toInt32(ctx, v); }
template <> uint32_t Converter<uint32_t>::from(Cx* ctx, JSValueConst v, const ArgInfo&) { return uint32_t(toInt32(ctx, v)); }

template <> int64_t Converter<int64_t>::from(Cx* ctx, JSValueConst v, const ArgInfo&) {
    int64_t r = 0;
    check(ctx, JS_ToInt64(wr::qjs::raw(ctx), &r, v));
    return r;
}

template <> uint64_t Converter<uint64_t>::from(Cx* ctx, JSValueConst v, const ArgInfo&) {
    int64_t r = 0;
    check(ctx, JS_ToInt64(wr::qjs::raw(ctx), &r, v));
    return uint64_t(r);
}

template <> double Converter<double>::from(Cx* ctx, JSValueConst v, const ArgInfo& info) {
    double r = 0;
    check(ctx, JS_ToFloat64(wr::qjs::raw(ctx), &r, v));
    if (!std::isfinite(r)) {
        throw TypeError{argumentMessage(info, "is not a finite floating-point value.")};
    }
    return r;
}

template <> Unrestricted Converter<Unrestricted>::from(Cx* ctx, JSValueConst v, const ArgInfo&) {
    double r = 0;
    check(ctx, JS_ToFloat64(wr::qjs::raw(ctx), &r, v));
    return Unrestricted{r};
}

template <> String Converter<String>::from(Cx* ctx, JSValueConst v, const ArgInfo&) {
    return qjs::stringFromJS(ctx, v);
}

template <> USVString Converter<USVString>::from(Cx* ctx, JSValueConst v, const ArgInfo&) {
    String s = qjs::stringFromJS(ctx, v);
    StringView view = s.view();
    if (!view.utf16) {
        return USVString(std::move(s));
    }
    std::u16string out(reinterpret_cast<const char16_t*>(view.utf16), view.length);
    bool changed = false;
    for (size_t i = 0; i < out.size(); i++) {
        char16_t c = out[i];
        if (c >= 0xD800 && c <= 0xDBFF && i + 1 < out.size() && out[i + 1] >= 0xDC00 && out[i + 1] <= 0xDFFF) {
            i++;
        } else if (c >= 0xD800 && c <= 0xDFFF) {
            out[i] = 0xFFFD;
            changed = true;
        }
    }
    return changed ? USVString(String::fromUTF16(ctx, out.data(), out.size())) : USVString(std::move(s));
}

template <> LegacyNullToEmptyString Converter<LegacyNullToEmptyString>::from(Cx* ctx, JSValueConst v, const ArgInfo&) {
    if (JS_IsNull(v)) {
        return LegacyNullToEmptyString(String::fromUTF8(ctx, ""));
    }
    return LegacyNullToEmptyString(qjs::stringFromJS(ctx, v));
}

template <> Value Converter<Value>::from(Cx* ctx, JSValueConst v, const ArgInfo&) {
    return qjs::dup(ctx, v);
}

template <> Object Converter<Object>::from(Cx* ctx, JSValueConst v, const ArgInfo& info) {
    if (!JS_IsObject(v)) {
        throw TypeError{argumentMessage(info, "is not an object.")};
    }
    return Object(qjs::dup(ctx, v));
}

JSValue applyNewTarget(Cx* ctx, JSValue object, JSValueConst newTarget, uint16_t iface) {
    Value owned = qjs::adopt(ctx, object);
    JSValueConst own = qjs::engine(ctx).rawInterfaceObject(iface);
    if (JS_IsObject(newTarget) && JS_VALUE_GET_PTR(newTarget) != JS_VALUE_GET_PTR(own)) {
        Value proto = qjs::adopt(ctx, checked(ctx, JS_GetPropertyStr(wr::qjs::raw(ctx), newTarget, "prototype")));
        if (JS_IsObject(qjs::raw(proto))) {
            check(ctx, JS_SetPrototype(wr::qjs::raw(ctx), qjs::raw(owned), qjs::raw(proto)));
        }
    }
    return qjs::release(owned);
}

template <> Callback Converter<Callback>::from(Cx* ctx, JSValueConst v, const ArgInfo& info) {
    if (!JS_IsFunction(wr::qjs::raw(ctx), v)) {
        throw TypeError{argumentMessage(info, "is not a function.")};
    }
    return Callback(qjs::dup(ctx, v));
}

template <> CallbackInterface Converter<CallbackInterface>::from(Cx* ctx, JSValueConst v, const ArgInfo& info) {
    if (!JS_IsObject(v)) {
        throw TypeError{argumentMessage(info, "is not an object.")};
    }
    return CallbackInterface(qjs::dup(ctx, v));
}

std::optional<LegacyCallback> Converter<std::optional<LegacyCallback>>::from(Cx* ctx, JSValueConst v, const ArgInfo&) {
    if (!JS_IsObject(v)) {
        return std::nullopt;
    }
    return LegacyCallback(qjs::dup(ctx, v));
}

CallResult callFunction(Cx* ctx, JSValueConst fn, JSValueConst thisArg, int argc, JSValueConst* argv) {
    Runtime& runtime = Runtime::from(ctx);
    // Ruling 6: the JS this runs starts at native depth 0, so its binding calls are outermost again.
    Runtime::ScriptBoundary boundary(runtime);
    runtime.throwIfStopped();
    runtime.enterScript();
    JSValue result = JS_Call(wr::qjs::raw(ctx), fn, thisArg, argc, argv);
    return leaveScriptWith(ctx, result);
}

CallResult callInterface(Cx* ctx, JSValueConst object, const char* name, JSValueConst thisArg, int argc, JSValueConst* argv) {
    Runtime& runtime = Runtime::from(ctx);
    // It calls JS_Call itself rather than through callFunction, so it opens its own boundary (the operation's Get too
    // runs at native depth 0).
    Runtime::ScriptBoundary boundary(runtime);
    runtime.throwIfStopped();
    runtime.enterScript();
    if (JS_IsFunction(wr::qjs::raw(ctx), object)) {
        return leaveScriptWith(ctx, JS_Call(wr::qjs::raw(ctx), object, thisArg, argc, argv));
    }
    JSValue operation = JS_GetPropertyStr(wr::qjs::raw(ctx), object, name);
    if (JS_IsException(operation)) {
        return leaveScriptWith(ctx, JS_EXCEPTION);
    }
    if (!JS_IsFunction(wr::qjs::raw(ctx), operation)) {
        JS_FreeValue(wr::qjs::raw(ctx), operation);
        JS_ThrowTypeError(wr::qjs::raw(ctx), "'%s' is not a function", name);
        return leaveScriptWith(ctx, JS_EXCEPTION);
    }
    JSValue result = JS_Call(wr::qjs::raw(ctx), operation, object, argc, argv);
    JS_FreeValue(wr::qjs::raw(ctx), operation);
    return leaveScriptWith(ctx, result);
}

void throwIfFatal(Cx* ctx, JSValueConst exception) {
    Runtime::from(ctx).throwIfFatal(ctx, Local(qjs::dup(ctx, exception)));
}

CallResult leaveScriptWith(Cx* ctx, JSValue result) {
    Runtime& runtime = Runtime::from(ctx);
    if (JS_IsException(result)) {
        return runtime.leaveScriptThrew(ctx);
    }
    return runtime.leaveScriptReturned(ctx, qjs::adopt(ctx, result));
}

} // namespace wr
