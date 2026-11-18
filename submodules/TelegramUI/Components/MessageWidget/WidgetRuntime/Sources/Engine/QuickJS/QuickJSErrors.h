// The QuickJS backend's side of Sources/Support/Errors.h: where native code returns to QuickJS, a C++ exception becomes
// the pending JS exception (rethrowAsJS, glue), and a QuickJS status becomes Thrown (checked, check).
#pragma once

#include "quickjs.h"
#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Sources/Support/Errors.h"

namespace wr {

/// Makes the C++ exception being handled the pending JS exception, and returns JS_EXCEPTION. Call it only inside a
/// catch block. Thrown leaves the exception already pending as it is (it may be the uncatchable interrupt of a stop
/// latched at a poll; on a stopped runtime nothing pending can be caught, quickjs-ng change 10);
/// DOMError becomes a DOMException, TypeError and RangeError their JS errors. Aborted, std::bad_alloc and any other
/// C++ exception stop the runtime for good (Memory for bad_alloc, Internal for the rest) and become an uncatchable
/// error. Every place C++ hands control back to QuickJS maps through this one function.
JSValue rethrowAsJS(Cx* ctx) noexcept;

/// Runs a binding's body: counts it as a native frame, and maps every C++ exception to a JS one.
/// Nothing escapes. The native-exit work (scripts the body inserted) runs before the result goes back to JS.
template <class F>
JSValue glue(Cx* ctx, F&& body) noexcept {
    try {
        NativeFrame frame(ctx);
        JSValue result = body();
        if (JS_IsException(result)) {
            // The body returned with a JS exception pending: leave on the unwinding path (the destructor). Queued
            // native-exit work stays queued for the next outermost frame left normally, or the task's end.
            return result;
        }
        try {
            frame.leave();
        } catch (...) {
            JS_FreeValue(wr::qjs::raw(ctx), result);
            throw;
        }
        return result;
    } catch (...) {
        return rethrowAsJS(ctx);
    }
}

/// Returns `v`, or throws Thrown when it is the exception marker.
inline JSValue checked(Cx* ctx, JSValue v) {
    if (JS_IsException(v)) {
        throw Thrown{};
    }
    return v;
}

/// Throws Thrown for a negative QuickJS status.
inline void check(Cx* ctx, int status) {
    if (status < 0) {
        throw Thrown{};
    }
}

} // namespace wr
