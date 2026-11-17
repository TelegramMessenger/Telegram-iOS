#include "Sources/Support/Callbacks.h"

#include "Sources/Runtime/Runtime.h"

namespace wr {

namespace {

/// A call into JS: `invoke` makes the engine's call.
template <class Invoke>
CallResult callIntoScript(Cx* ctx, Invoke&& invoke) {
    Runtime& runtime = Runtime::from(ctx);
    // Ruling 6: the JS this runs starts at native depth 0, so its binding calls are outermost again.
    Runtime::ScriptBoundary boundary(runtime);
    runtime.throwIfStopped();
    runtime.enterScript();
    Local result;
    try {
        result = invoke();
    } catch (const Thrown&) {
        return runtime.leaveScriptThrew(ctx);
    }
    return runtime.leaveScriptReturned(ctx, std::move(result));
}

} // namespace

CallResult callFunction(Cx* ctx, const Local& fn, const Local& thisArg, std::span<const Local> args) {
    return callIntoScript(ctx, [&] { return ctx->call(fn, thisArg, args); });
}

CallResult callFunctionWithValues(Cx* ctx, const Local& fn, const Local& thisArg, std::span<const Value> args) {
    return callIntoScript(ctx, [&] { return ctx->callWithValues(fn, thisArg, args); });
}

CallResult callInterface(Cx* ctx, const Local& object, const char* name, const Local& thisArg, std::span<const Local> args) {
    Runtime& runtime = Runtime::from(ctx);
    Runtime::ScriptBoundary boundary(runtime);
    runtime.throwIfStopped();
    runtime.enterScript();
    Local result;
    try {
        if (ctx->isFunction(object)) {
            result = ctx->call(object, thisArg, args);
        } else {
            Local operation = ctx->get(object, name);
            if (!ctx->isFunction(operation)) {
                ctx->throwError(ErrorKind::TypeError, std::string("'") + name + "' is not a function");
            }
            result = ctx->call(operation, object, args);
        }
    } catch (const Thrown&) {
        return runtime.leaveScriptThrew(ctx);
    }
    return runtime.leaveScriptReturned(ctx, std::move(result));
}

void abortForCaughtException(Cx* ctx) {
    Runtime::from(ctx).abortForCaughtException(ctx);
}

} // namespace wr
