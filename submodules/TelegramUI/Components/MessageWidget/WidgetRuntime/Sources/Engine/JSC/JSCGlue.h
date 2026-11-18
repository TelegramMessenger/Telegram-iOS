// Where native code returns to JSC: a C++ exception becomes the JS exception JSC gets (the JSC backend's side of
// Sources/Support/Errors.h, as QuickJSErrors.h is QuickJS's).
#pragma once

#include <JavaScriptCore/JavaScriptCore.h>

#include "Sources/Engine/JSC/JSCCx.h"
#include "Sources/Support/Errors.h"

namespace wr {

/// The JS exception for the C++ exception being handled (call it only inside a catch block): Thrown is the pending
/// one; DOMError a DOMException; TypeError and RangeError their errors; Aborted, bad_alloc and any other C++ exception
/// stop the runtime (Memory, Internal) first.
JSValueRef rethrowAsJSC(JSCCx* cx) noexcept;

/// One binding call JSC is in (JSCCx::glueDepth).
class GlueDepth {
public:
    explicit GlueDepth(JSCCx* cx) : m_cx(cx) { m_cx->glueDepth()++; }
    ~GlueDepth() { m_cx->glueDepth()--; }
    GlueDepth(const GlueDepth&) = delete;
    GlueDepth& operator=(const GlueDepth&) = delete;

private:
    JSCCx* m_cx;
};

/// The native stack left on the calling thread, in bytes.
size_t nativeStackLeft() noexcept;
/// What a binding call needs left to start (JSCGlue.cpp): JSC lets script recurse to near the end of the thread's
/// stack, and a binding's own work calls back into JS (the realm's helpers, an error's construction), which would fail
/// there and turn a script's stack overflow into a stop.
constexpr size_t kBindingStackReserve = 256 * 1024;

/// A binding's body: counted as a native frame, every C++ exception mapped to the JS one JSC gets through `exception`
/// (and `failed` returned). The native-exit work (scripts the body inserted) runs before the result goes back to JS.
/// Every binding call is one of the places the runtime's check runs (JSCCx::checkIfDue). Once a stop latched, nothing
/// runs: the binding is refused with the stop's error ("no effect after the stop", spec §7), which script can catch
/// but which every later binding answers too, until the script returns to host code.
template <class R, class F>
R glue(JSCCx* cx, JSValueRef* exception, R failed, F&& body) noexcept {
    cx->checkIfDue();
    if (cx->isStopped()) {
        *exception = cx->interruptedError();
        return failed;
    }
    if (nativeStackLeft() < kBindingStackReserve) {
        // The script's stack overflow, as QuickJS throws one at its stack limit: a RangeError script can catch.
        *exception = cx->stackOverflowError();
        return failed;
    }
    GlueDepth depth(cx);
    try {
        NativeFrame frame(cx);
        R result = body();
        frame.leave();
        return result;
    } catch (...) {
        *exception = rethrowAsJSC(cx);
        return failed;
    }
}

} // namespace wr
