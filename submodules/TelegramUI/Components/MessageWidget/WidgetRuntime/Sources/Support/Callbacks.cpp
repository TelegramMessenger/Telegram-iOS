#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Sources/Support/Callbacks.h"

#include "Sources/Runtime/Runtime.h"

namespace wr {

template <> Callback Converter<Callback>::from(Cx* ctx, JSValueConst v, const ArgInfo& info) {
    if (!JS_IsFunction(wr::qjs::raw(ctx), v)) {
        throw TypeError{argumentMessage(info, "is not a function.")};
    }
    return Callback(Value::dup(ctx, v));
}

template <> CallbackInterface Converter<CallbackInterface>::from(Cx* ctx, JSValueConst v, const ArgInfo& info) {
    if (!JS_IsObject(v)) {
        throw TypeError{argumentMessage(info, "is not an object.")};
    }
    return CallbackInterface(Value::dup(ctx, v));
}

std::optional<LegacyCallback> Converter<std::optional<LegacyCallback>>::from(Cx* ctx, JSValueConst v, const ArgInfo&) {
    if (!JS_IsObject(v)) {
        return std::nullopt;
    }
    return LegacyCallback(Value::dup(ctx, v));
}

CallResult callFunction(Cx* ctx, JSValueConst fn, JSValueConst thisArg, int argc, JSValueConst* argv) {
    Runtime& runtime = Runtime::from(ctx);
    // Ruling 6: the JS this runs starts at native depth 0, so its binding calls are outermost again.
    Runtime::ScriptBoundary boundary(runtime);
    runtime.throwIfStopped();
    runtime.enterScript();
    JSValue result = JS_Call(wr::qjs::raw(ctx), fn, thisArg, argc, argv);
    return runtime.leaveScript(ctx, result);
}

CallResult callInterface(Cx* ctx, JSValueConst object, const char* name, JSValueConst thisArg, int argc, JSValueConst* argv) {
    Runtime& runtime = Runtime::from(ctx);
    // It calls JS_Call itself rather than through callFunction, so it opens its own boundary (the operation's Get too
    // runs at native depth 0).
    Runtime::ScriptBoundary boundary(runtime);
    runtime.throwIfStopped();
    runtime.enterScript();
    if (JS_IsFunction(wr::qjs::raw(ctx), object)) {
        return runtime.leaveScript(ctx, JS_Call(wr::qjs::raw(ctx), object, thisArg, argc, argv));
    }
    JSValue operation = JS_GetPropertyStr(wr::qjs::raw(ctx), object, name);
    if (JS_IsException(operation)) {
        return runtime.leaveScript(ctx, JS_EXCEPTION);
    }
    if (!JS_IsFunction(wr::qjs::raw(ctx), operation)) {
        JS_FreeValue(wr::qjs::raw(ctx), operation);
        JS_ThrowTypeError(wr::qjs::raw(ctx), "'%s' is not a function", name);
        return runtime.leaveScript(ctx, JS_EXCEPTION);
    }
    JSValue result = JS_Call(wr::qjs::raw(ctx), operation, object, argc, argv);
    JS_FreeValue(wr::qjs::raw(ctx), operation);
    return runtime.leaveScript(ctx, result);
}

void throwIfFatal(Cx* ctx, JSValueConst exception) {
    Runtime::from(ctx).throwIfFatal(ctx, exception);
}

void abortForCaughtException(Cx* ctx) {
    Runtime::from(ctx).abortForCaughtException(ctx);
}

} // namespace wr
