// AbortController and AbortSignal (V5a plan, Task 8; DOM §3.1–3.2).
#pragma once

#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include <optional>

#include "Sources/Events/EventTarget.h"
#include "Sources/Support/Bindings.h"

namespace wr {

class AbortSignal final : public EventTarget {
public:
    AbortSignal() = default;
    static Ref<AbortSignal> abort(Cx* ctx, std::optional<Value> reason);
    /// Aborted with a TimeoutError DOMException when the loop's time reaches now + `milliseconds` (a timer task).
    static Ref<AbortSignal> timeout(Cx* ctx, uint64_t milliseconds);
    bool aborted(Cx*) const { return m_aborted; }
    Value reason(Cx* ctx);
    void throwIfAborted(Cx* ctx);
    /// DOM's "signal abort": once; the reason (an AbortError DOMException when absent), then an abort event.
    void signalAbort(Cx* ctx, std::optional<Value> reason);
    void trace(JSRuntime* rt, JS_MarkFunc* mark) const override;
    void dispose(JSRuntime* rt) override;

private:
    bool m_aborted = false;
    Held m_reason;
};

class AbortController final : public PlatformObject {
public:
    AbortController() = default;
    static Ref<AbortController> construct(Cx* ctx);
    AbortSignal* signal(Cx*);
    void abort(Cx* ctx, std::optional<Value> reason);
    void trace(JSRuntime* rt, JS_MarkFunc* mark) const override;
    void dispose(JSRuntime* rt) override;

private:
    Held m_signal;
};

} // namespace wr
