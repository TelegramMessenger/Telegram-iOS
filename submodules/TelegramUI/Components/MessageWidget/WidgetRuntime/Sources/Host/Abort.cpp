#include "Sources/Host/Abort.h"

#include "Generated/Bindings.h"
#include "Sources/Events/Dispatch.h"
#include "Sources/Host/EventLoop.h"
#include "Sources/Host/Task.h"
#include "Sources/Support/Errors.h"

namespace wr {

namespace {

/// A new DOMException named `name`, as a value (thrown and taken back at once).
Value domException(Cx* ctx, const char* name, const char* message) {
    Local error;
    try {
        ctx->throwDOMException(name, message);
    } catch (const Thrown&) {
        error = ctx->takeException();
    }
    return error;
}

} // namespace

Ref<AbortSignal> AbortSignal::abort(Cx* ctx, std::optional<Value> reason) {
    Ref<AbortSignal> signal = create<AbortSignal>(ctx, idl::kAbortSignal);
    // A new signal has no listener: the event would reach nothing, so only the state is set.
    signal->m_aborted = true;
    Value value = reason && !ctx->isUndefined(*reason) ? std::move(*reason)
                                                           : domException(ctx, "AbortError", "signal is aborted without reason");
    signal->m_reason.set(*signal, std::move(value));
    return signal;
}

Ref<AbortSignal> AbortSignal::timeout(Cx* ctx, uint64_t milliseconds) {
    Ref<AbortSignal> signal = create<AbortSignal>(ctx, idl::kAbortSignal);
    EventLoop& loop = EventLoop::of(ctx);
    const double deadline = loop.currentTime() + double(milliseconds);
    // The task holds the signal until it runs.
    Value held = signal->object(ctx);
    loop.queueTaskAt(deadline, TaskSource::Timer, makeTask(ctx, [held = std::move(held)](Cx* ctx) {
        auto* target = static_cast<AbortSignal*>(ctx->payloadOf(held));
        target->signalAbort(ctx, domException(ctx, "TimeoutError", "signal timed out"));
    }), TaskKind::Timer);
    return signal;
}

Value AbortSignal::reason(Cx* ctx) {
    return m_reason.get(ctx);
}

void AbortSignal::throwIfAborted(Cx* ctx) {
    if (m_aborted) {
        ctx->throwValue(m_reason.get(ctx));
    }
}

void AbortSignal::signalAbort(Cx* ctx, std::optional<Value> reason) {
    if (m_aborted) {
        return;
    }
    m_aborted = true;
    Value value = reason && !ctx->isUndefined(*reason) ? std::move(*reason)
                                                           : domException(ctx, "AbortError", "signal is aborted without reason");
    m_reason.set(*this, std::move(value));
    Atom type = Atom::fromUTF8(ctx, "abort");
    fireEvent(ctx, *this, type.id());
}

void AbortSignal::trace(Tracer& t) const {
    m_reason.mark(t);
    EventTarget::trace(t);
}

void AbortSignal::dispose() {
    m_reason.clear(*this);
    EventTarget::dispose();
}

Ref<AbortController> AbortController::construct(Cx* ctx) {
    Ref<AbortController> controller = create<AbortController>(ctx, idl::kAbortController);
    controller->m_signal.set(*controller, create<AbortSignal>(ctx, idl::kAbortSignal)->object(ctx));
    return controller;
}

AbortSignal* AbortController::signal(Cx*) {
    return m_signal.as<AbortSignal>(this->heap());
}

void AbortController::abort(Cx* ctx, std::optional<Value> reason) {
    this->signal(ctx)->signalAbort(ctx, std::move(reason));
}

void AbortController::trace(Tracer& t) const {
    m_signal.mark(t);
}

void AbortController::dispose() {
    m_signal.clear(*this);
}

} // namespace wr
