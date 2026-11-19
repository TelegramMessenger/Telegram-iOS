// C++ exceptions inside the runtime. Each backend maps them to its engine's exceptions where native code returns to
// script (QuickJS: Sources/Engine/QuickJS/QuickJSErrors.h).
#pragma once

#include <exception>
#include <new>
#include <string>

#include "Sources/Engine/Cx.h"


namespace wr {

/// A JS exception is already pending in the context.
struct Thrown {};
/// Becomes a DOMException named `name`.
struct DOMError {
    const char* name;
    std::string message;
};
struct TypeError {
    std::string message;
};
struct RangeError {
    std::string message;
};
/// An uncatchable stop: a CPU or layout-query limit, a counted cap, out of memory, or an internal C++ failure latched
/// the runtime (Runtime::stopReason). It unwinds every native frame up to the step boundary. Where it crosses back into
/// a script that called in (a binding), the backend turns it into its engine's uncatchable error, and the latch has
/// stopped the engine, so no try/catch can swallow it on the way out.
struct Aborted {};

/// One native frame (Ruling 6, mutation depth): a binding call or a MutationScope. Runtime::nativeDepth counts
/// them since the last call into JS. When the outermost one is left normally, the work an extension queued for
/// "native exit" runs: dynamically inserted scripts are prepared there, when no native algorithm is running.
/// Defined in Runtime.cpp.
class NativeFrame {
public:
    explicit NativeFrame(Cx* ctx);
    /// Leaves on the unwinding path without running anything (an exception is on its way out).
    ~NativeFrame();
    /// Leaves normally. At the outermost frame it runs the queued native-exit work, which can throw (Aborted, Thrown).
    void leave();
    NativeFrame(const NativeFrame&) = delete;
    NativeFrame& operator=(const NativeFrame&) = delete;

private:
    Cx* m_ctx;
    bool m_left = false;
};

} // namespace wr
