#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Sources/Host/Inert.h"

#include "Sources/DOM/DOM.h"
#include "Sources/Host/Globals.h"
#include "Sources/Support/Errors.h"

namespace wr {

Value rejectedWithDOMException(Cx* ctx, const char* name, const char* message) {
    JS_ThrowDOMException(wr::qjs::raw(ctx), name, "%s", message);
    Value error = Value::adopt(ctx, JS_GetException(wr::qjs::raw(ctx)));
    JSValue resolving[2];
    Value promise = Value::adopt(ctx, JS_NewPromiseCapability(wr::qjs::raw(ctx), resolving));
    if (JS_IsException(promise.get())) {
        throw Thrown{};
    }
    Value resolve = Value::adopt(ctx, resolving[0]);
    Value reject = Value::adopt(ctx, resolving[1]);
    JSValueConst argv[1] = {error.get()};
    Value result = Value::adopt(ctx, JS_Call(wr::qjs::raw(ctx), reject.get(), JS_UNDEFINED, 1, argv));
    if (JS_IsException(result.get())) {
        throw Thrown{};
    }
    return promise;
}

void throwNetworkDisabled() {
    throw DOMError{"NetworkDisabledError", "Widgets have no network access."};
}

Value Window::fetch(Cx* ctx, std::vector<Value>) {
    return rejectedWithDOMException(ctx, "NetworkDisabledError", "Widgets have no network access.");
}

void Window::importScripts(Cx*, std::vector<Value>) {
    throwNetworkDisabled();
}

Value Element::requestFullscreen(Cx* ctx, std::vector<Value>) {
    return rejectedWithDOMException(ctx, "NotAllowedError", "A widget cannot go full screen.");
}

} // namespace wr
