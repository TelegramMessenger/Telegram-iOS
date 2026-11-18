#include "Sources/Host/Inert.h"

#include "Sources/DOM/DOM.h"
#include "Sources/Host/Globals.h"
#include "Sources/Support/Errors.h"

namespace wr {

Value rejectedWithDOMException(Cx* ctx, const char* name, const char* message) {
    Local error;
    try {
        ctx->throwDOMException(name, message);
    } catch (const Thrown&) {
        error = ctx->takeException();
    }
    PromiseCapability capability = ctx->newPromise();
    const Local argv[1] = {error};
    ctx->call(capability.reject, ctx->undefined(), argv);
    return capability.promise;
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
