// The runtime's hooks over QuickJS's own fatal errors (RuntimeHookTests.cpp has the engine-neutral cases): QuickJS's
// out-of-memory error, and an uncatchable error that no latch made, which only the backend can leave pending.
#include <memory>
#include <string>

#include "Sources/DOM/DOM.h"
#include "Sources/Engine/QuickJS/Glue.h"
#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Sources/Support/Callbacks.h"
#include "Tests/DOMHarness.h"
#include "Tests/HostHarness.h"

namespace {

/// A Host-slot extension whose report leaves QuickJS's out-of-memory error pending and throws Thrown.
class OutOfMemoryInTheReport : public wr::RuntimeExtension {
public:
    void reportException(wr::Cx* ctx, wr::Value) override {
        JS_ThrowOutOfMemory(wr::qjs::raw(ctx));
        throw wr::Thrown{};
    }
};

/// globalThis.throwUncatchable(): a native that leaves an uncatchable error pending without latching anything, as
/// BindingTests' interrupting list does. Nothing in the runtime does that (its interrupt latches first), so an
/// uncatchable error with work left is an internal failure.
wr::Local throwUncatchable(wr::Cx* ctx, const wr::Local&, std::span<const wr::Local>, int) {
    JS_ThrowInternalError(wr::qjs::raw(ctx), "uncatchable");
    JSValue error = JS_GetException(wr::qjs::raw(ctx));
    JS_SetUncatchableError(wr::qjs::raw(ctx), error);
    JS_Throw(wr::qjs::raw(ctx), error);
    throw wr::Thrown{};
}

bool aborts(wr::Runtime& runtime, const char* code) {
    try {
        runtime.runScript(code, "<test>", false);
    } catch (const wr::Aborted&) {
        return true;
    }
    return false;
}

/// Whether wr::throwIfFatal(ctx, exception), the glue's form for a borrowed QuickJS exception, threw Aborted.
bool fatal(wr::Cx* ctx, JSValueConst exception) {
    try {
        wr::throwIfFatal(ctx, exception);
    } catch (const wr::Aborted&) {
        return true;
    }
    return false;
}

} // namespace

WR_TEST(testTheEnginesOutOfMemoryInTheReportIsMemory) {
    // A Thrown on the host's side of a call into JS is classified by its pending exception (PF5): QuickJS's out of
    // memory is Memory.
    wr_test::TestHost host;
    wr_test::DOMEnv env(host);
    env.runtime().setExtension(wr::ExtensionSlot::Host, std::make_unique<OutOfMemoryInTheReport>());
    bool aborted = false;
    try {
        env.runtime().runScript("throw 1", "<test>", false);
    } catch (const wr::Aborted&) {
        aborted = true;
    }
    CHECK(aborted);
    CHECK(env.runtime().stopReason() == wr::StopReason::Memory);
    CHECK_EQ(env.runtime().scriptDepth(), 0);
}

WR_TEST(testAnUncatchableErrorWithoutALatchIsInternal) {
    // One classifier serves every path that latches on an exception (PF5): out of memory is Memory, a stop latched at
    // the interrupt keeps its own reason, and any other uncatchable error is Internal.
    {
        // An exception a script's evaluation ends with (runScript).
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        wr::Cx* ctx = env.ctx();
        ctx->setGlobal("throwUncatchable", ctx->newFunction(throwUncatchable, "throwUncatchable", 0), false);
        CHECK(aborts(env.runtime(), "try { throwUncatchable() } catch (e) { globalThis.caught = true }"));
        CHECK(env.runtime().stopReason() == wr::StopReason::Internal);
        CHECK(ctx->isUndefined(ctx->get(ctx->globalObject(), "caught")));
        CHECK_EQ(env.runtime().scriptDepth(), 0);
    }
    {
        // A call's result (callFunction, leaveScript).
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        wr::Cx* ctx = env.ctx();
        ctx->setGlobal("throwUncatchable", ctx->newFunction(throwUncatchable, "throwUncatchable", 0), false);
        const wr::Local f = ctx->evaluate("(() => throwUncatchable())", "<value>", wr::ScriptKind::Classic);
        bool aborted = false;
        try {
            wr::callFunction(ctx, f, ctx->undefined(), {});
        } catch (const wr::Aborted&) {
            aborted = true;
        }
        CHECK(aborted);
        CHECK(env.runtime().stopReason() == wr::StopReason::Internal);
        CHECK_EQ(env.runtime().scriptDepth(), 0);
    }
    {
        // The default report's ToString (logUncaughtException): the thrown object's toString hits it.
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        wr::Cx* ctx = env.ctx();
        ctx->setGlobal("throwUncatchable", ctx->newFunction(throwUncatchable, "throwUncatchable", 0), false);
        CHECK(aborts(env.runtime(), "throw { toString() { throwUncatchable() } }"));
        CHECK(env.runtime().stopReason() == wr::StopReason::Internal);
        CHECK(host.logs.empty());
        CHECK_EQ(env.runtime().scriptDepth(), 0);
    }
}

WR_TEST(testThrowIfFatalLatchesTheEnginesFatalErrors) {
    {
        // QuickJS's out-of-memory error.
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        JS_ThrowOutOfMemory(wr::qjs::raw(env.ctx()));
        wr::Value oom = wr::qjs::adopt(env.ctx(), JS_GetException(wr::qjs::raw(env.ctx())));
        CHECK(fatal(env.ctx(), wr::qjs::raw(oom)));
        CHECK(env.runtime().stopReason() == wr::StopReason::Memory);
    }
    {
        // An uncatchable error with work left is an internal failure.
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        JS_ThrowInternalError(wr::qjs::raw(env.ctx()), "x");
        wr::Value error = wr::qjs::adopt(env.ctx(), JS_GetException(wr::qjs::raw(env.ctx())));
        JS_SetUncatchableError(wr::qjs::raw(env.ctx()), wr::qjs::raw(error));
        CHECK(fatal(env.ctx(), wr::qjs::raw(error)));
        CHECK(env.runtime().stopReason() == wr::StopReason::Internal);
    }
}
