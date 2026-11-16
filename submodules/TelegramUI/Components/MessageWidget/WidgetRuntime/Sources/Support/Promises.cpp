#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Sources/Support/Promises.h"

#include "Sources/Support/Errors.h"

namespace wr {

namespace {

/// argv: the reject function, the name and the message.
JSValue rejectWithDOMExceptionJob(JSContext* jsctx, int, JSValueConst* argv) { [[maybe_unused]] wr::Cx* ctx = wr::qjs::cx(jsctx);
    const char* name = JS_ToCString(wr::qjs::raw(ctx), argv[1]);
    const char* message = JS_ToCString(wr::qjs::raw(ctx), argv[2]);
    if (!name || !message) {
        JS_FreeCString(wr::qjs::raw(ctx), name);
        JS_FreeCString(wr::qjs::raw(ctx), message);
        return JS_EXCEPTION;
    }
    JS_ThrowDOMException(wr::qjs::raw(ctx), name, "%s", message);
    JS_FreeCString(wr::qjs::raw(ctx), name);
    JS_FreeCString(wr::qjs::raw(ctx), message);
    JSValue error = JS_GetException(wr::qjs::raw(ctx));
    JSValue result = JS_Call(wr::qjs::raw(ctx), argv[0], JS_UNDEFINED, 1, &error);
    JS_FreeValue(wr::qjs::raw(ctx), error);
    return result;
}

void enqueue(Cx* ctx, JSJobFunc* job, int argc, JSValueConst* argv) {
    if (JS_EnqueueJob(wr::qjs::raw(ctx), job, argc, argv) < 0) {
        throw Thrown{};
    }
}

} // namespace

void makePending(Cx* ctx, PlatformObject& owner, PromiseSlot& slot, bool handled) {
    JSValue resolving[2];
    JSValue promise = JS_NewPromiseCapability(wr::qjs::raw(ctx), resolving);
    if (JS_IsException(promise)) {
        throw Thrown{};
    }
    slot.promise.set(owner, promise);
    slot.resolve.set(owner, resolving[0]);
    slot.reject.set(owner, resolving[1]);
    slot.settled = false;
    if (handled) {
        JS_PromiseMarkAsHandled(wr::qjs::raw(ctx), slot.promise.value);
    }
}

void makeResolved(Cx* ctx, PlatformObject& owner, PromiseSlot& slot, JSValueConst value) {
    makePending(ctx, owner, slot, false);
    resolveNow(ctx, slot, value);
}

void resolveNow(Cx* ctx, PromiseSlot& slot, JSValueConst value) {
    if (slot.settled) {
        return;
    }
    slot.settled = true;
    // Script reading `then` may replace the slot (cancel() makes a new finished promise): call a reference of our own.
    Value resolve = Value::dup(ctx, slot.resolve.value);
    Value result = Value::adopt(ctx, JS_Call(wr::qjs::raw(ctx), resolve.get(), JS_UNDEFINED, 1, &value));
    if (JS_IsException(result.get())) {
        throw Thrown{};
    }
}

void queueRejectWithDOMException(Cx* ctx, PromiseSlot& slot, const char* name, const char* message) {
    if (slot.settled) {
        return;
    }
    Value nameValue = Value::adopt(ctx, JS_NewString(wr::qjs::raw(ctx), name));
    Value messageValue = Value::adopt(ctx, JS_NewString(wr::qjs::raw(ctx), message));
    if (JS_IsException(nameValue.get()) || JS_IsException(messageValue.get())) {
        throw Thrown{};
    }
    JS_PromiseMarkAsHandled(wr::qjs::raw(ctx), slot.promise.value);
    JSValueConst argv[3] = {slot.reject.value, nameValue.get(), messageValue.get()};
    enqueue(ctx, rejectWithDOMExceptionJob, 3, argv);
    slot.settled = true;
}

} // namespace wr
