#include "Sources/Support/Promises.h"

#include <string>

#include "Sources/Support/Errors.h"

namespace wr {

namespace {

/// args: the resolve function and the value.
void resolveJob(Cx* ctx, std::span<const Local> args) {
    const Local argv[1] = {args[1]};
    ctx->call(args[0], ctx->undefined(), argv);
}

/// args: the reject function, the name and the message.
void rejectWithDOMExceptionJob(Cx* ctx, std::span<const Local> args) {
    const std::string name = ctx->toString(args[1]).utf8();
    const std::string message = ctx->toString(args[2]).utf8();
    Local error;
    try {
        ctx->throwDOMException(name.c_str(), message);
    } catch (const Thrown&) {
        error = ctx->takeException();
    }
    const Local argv[1] = {error};
    ctx->call(args[0], ctx->undefined(), argv);
}

} // namespace

void makePending(Cx* ctx, PlatformObject& owner, PromiseSlot& slot, bool handled) {
    PromiseCapability capability = ctx->newPromise();
    slot.promise.set(owner, capability.promise);
    slot.resolve.set(owner, capability.resolve);
    slot.reject.set(owner, capability.reject);
    slot.settled = false;
    if (handled) {
        ctx->markPromiseHandled(capability.promise);
    }
}

void makeResolved(Cx* ctx, PlatformObject& owner, PromiseSlot& slot, const Local& value) {
    makePending(ctx, owner, slot, false);
    resolveNow(ctx, slot, value);
}

void resolveNow(Cx* ctx, PromiseSlot& slot, const Local& value) {
    if (slot.settled) {
        return;
    }
    slot.settled = true;
    // Script reading `then` may replace the slot (cancel() makes a new finished promise): call a reference of our own.
    const Local resolve = slot.resolve.get(ctx);
    if (ctx->runsMicrotasksOnReturn()) {
        // JSC with no script on the stack runs a resolution's reactions as the call returns, inside the host's algorithm
        // (before "all timelines are updated"). The resolution waits for the runtime's checkpoint instead, where QuickJS
        // runs the reactions it queues now.
        const Local args[2] = {resolve, value};
        ctx->enqueueJob(resolveJob, args);
        return;
    }
    const Local argv[1] = {value};
    ctx->call(resolve, ctx->undefined(), argv);
}

void queueRejectWithDOMException(Cx* ctx, PromiseSlot& slot, const char* name, const char* message) {
    if (slot.settled) {
        return;
    }
    const Local args[3] = {slot.reject.get(ctx), ctx->string(String::fromUTF8(ctx, name)), ctx->string(String::fromUTF8(ctx, message))};
    ctx->markPromiseHandled(slot.promise.get(ctx));
    ctx->enqueueJob(rejectWithDOMExceptionJob, args);
    slot.settled = true;
}

} // namespace wr
