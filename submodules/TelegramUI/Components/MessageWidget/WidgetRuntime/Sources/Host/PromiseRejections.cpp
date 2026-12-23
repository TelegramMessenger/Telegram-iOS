#include "Sources/Host/PromiseRejections.h"

#include <new>

#include "Generated/Bindings.h"
#include "Sources/Events/Dispatch.h"
#include "Sources/Events/Event.h"
#include "Sources/Host/ErrorReporting.h"
#include "Sources/Host/EventLoop.h"
#include "Sources/Host/HostState.h"
#include "Sources/Host/Window.h"
#include "Sources/Runtime/Runtime.h"

namespace wr {

namespace {

/// Fires a trusted PromiseRejectionEvent at the window; whether it was not canceled. Throws as dispatch does.
bool firePromiseRejectionEvent(Cx* ctx, const char* type, const Local& promise, const Local& reason, bool cancelable) {
    idl::PromiseRejectionEventInit init;
    init.cancelable = cancelable;
    init.promise = Object(promise);
    init.reason = Value(reason);
    Ref<PromiseRejectionEvent> event = PromiseRejectionEvent::construct(ctx, String::fromUTF8(ctx, type), std::move(init));
    event->setIsTrusted(true);
    // The window is the global object, alive for the context's life. Without one (G4) nothing handles the event.
    HostState* host = HostState::find(ctx);
    return host ? dispatch(ctx, *event, host->window()) : true;
}

/// The index of `promise`'s record in `list`, searched from the newest, or -1. A promise is an object, so its engine bits
/// are its identity: no script. Every list the tracker searches is capped (Ruling 13).
template <class List>
long indexOf(const List& list, const Local& promise) {
    for (size_t i = list.size(); i-- > 0;) {
        if (list[i].promise.bits() == promise.bits()) {
            return long(i);
        }
    }
    return -1;
}

static_assert(PromiseRejections::kMaxPending == 1024, "the dropped diagnostic's text names the cap");

} // namespace

PromiseRejections::PromiseRejections(Cx* ctx)
    : m_heap(&ctx->runtime().heap()), m_memory(&m_heap->memory()),
      m_aboutToBeNotified(Allocator<Rejection>(*m_memory)),
      m_notifying(Allocator<Rejection>(*m_memory)),
      m_outstanding(Allocator<Rejection>(*m_memory)),
      m_handledLater(Allocator<Rejection>(*m_memory)) {}

PromiseRejections::~PromiseRejections() {
    for (Rejection& r : m_aboutToBeNotified) {
        this->release(r);
    }
    for (Rejection& r : m_notifying) {
        this->release(r);
    }
    for (Rejection& r : m_outstanding) {
        this->release(r);
    }
    for (Rejection& r : m_handledLater) {
        this->release(r);
    }
}

void PromiseRejections::release(Rejection& r) {
    Heap& heap = *m_heap;
    r.promise.clear(heap);
    r.reason.clear(heap);
}

void PromiseRejections::noteDropped(Cx* ctx) {
    if (m_droppedReported) {
        return;
    }
    m_droppedReported = true;
    Runtime::from(ctx).host().diagnostic("unhandled-rejection-dropped", "more than 1024 rejections awaiting notification");
}

void PromiseRejections::track(Cx* ctx, const Local& promise, const Local& reason, bool isHandled) noexcept {
    try {
        if (!isHandled) {
            // "reject": append to the about-to-be-notified list.
            if (m_aboutToBeNotified.size() >= kMaxPending) {
                this->noteDropped(ctx);
                return;
            }
            m_aboutToBeNotified.emplace_back();
            Rejection& r = m_aboutToBeNotified.back();
            r.id = m_nextId++;
            r.promise.set(*m_heap, promise);
            r.reason.set(*m_heap, reason);
            return;
        }
        // "handle". Most often the newest record: a promise handled by the script that rejected it.
        if (long i = indexOf(m_aboutToBeNotified, promise); i >= 0) {
            this->release(m_aboutToBeNotified[size_t(i)]);
            m_aboutToBeNotified.erase(m_aboutToBeNotified.begin() + i);
            return;
        }
        if (long i = indexOf(m_notifying, promise); i >= 0) {
            // HTML's notification task checks [[PromiseIsHandled]] when it runs; QuickJS does not expose it, so the
            // tracker records it here.
            m_notifying[size_t(i)].handled = true;
            return;
        }
        long i = indexOf(m_outstanding, promise);
        if (i < 0) {
            return;
        }
        // HTML queues the rejectionhandled task here; the tracker queues nothing, so it waits for the next notify()
        // (R1).
        if (m_handledLater.size() >= kMaxHandledLater) {
            this->release(m_outstanding[size_t(i)]);
        } else {
            m_handledLater.push_back(m_outstanding[size_t(i)]);
        }
        m_outstanding.erase(m_outstanding.begin() + i);
    } catch (const Thrown&) {
        // Nothing here throws it: a pending exception can only be the stop the interrupt already latched.
    } catch (const std::bad_alloc&) {
        Runtime::from(ctx).stop(StopReason::Memory);
    } catch (...) {
        Runtime::from(ctx).stop(StopReason::Internal);
    }
}

void PromiseRejections::notify(Cx* ctx) {
    EventLoop& loop = EventLoop::of(ctx);
    // The rejectionhandled tasks the tracker deferred, one per record. A record's references go to its task once the
    // task is queued; on a throw, the records queued so far hold nothing, the rest still hold theirs, and the runtime is
    // stopped (the checkpoint latches), so the destructor's release is exact either way.
    for (Rejection& r : m_handledLater) {
        Value promise = r.promise.get(ctx);
        Value reason = r.reason.get(ctx);
        loop.queueTask(TaskSource::DOMManipulation, makeTask(ctx, [promise = std::move(promise), reason = std::move(reason)](Cx* ctx) {
            firePromiseRejectionEvent(ctx, "rejectionhandled", promise, reason, false);
        }));
        this->release(r);
    }
    m_handledLater.clear();

    // HTML "notify about rejected promises": the list's records move behind the list being notified, which holds at most
    // kMaxPending (a record past it is dropped), and one task notifies them. The same transfer rule as above.
    if (m_aboutToBeNotified.empty()) {
        return;
    }
    uint64_t batch = m_nextBatch++;
    bool moved = false;
    for (Rejection& r : m_aboutToBeNotified) {
        if (m_notifying.size() >= kMaxPending) {
            this->release(r);
            this->noteDropped(ctx);
            continue;
        }
        r.batch = batch;
        m_notifying.push_back(r);
        // The copy in m_notifying took the record's references (Root has no destructor): these bits go unreleased.
        r.promise.forgetBits();
        r.reason.forgetBits();
        moved = true;
    }
    m_aboutToBeNotified.clear();
    if (!moved) {
        return;
    }
    loop.queueTask(TaskSource::DOMManipulation, makeTask(ctx, [batch](Cx* ctx) {
        EventLoop::of(ctx).rejections().fireUnhandled(ctx, batch);
    }));
}

void PromiseRejections::fireUnhandled(Cx* ctx, uint64_t batch) {
    // One pass from the front. Only this task removes records, and tasks do not nest, so the record being dispatched
    // stays at the front while its listeners run; the checkpoint after each listener can append a later batch behind
    // it (a deque keeps the front's place), which the next notification task takes.
    while (!m_notifying.empty() && m_notifying.front().batch <= batch) {
        if (m_notifying.front().handled) {
            this->release(m_notifying.front());
            m_notifying.pop_front();
            continue;
        }
        uint64_t id = m_notifying.front().id;
        const Local promise = m_notifying.front().promise.get(ctx);
        const Local reason = m_notifying.front().reason.get(ctx);
        // A listener that handles the promise is recorded by the tracker, and decides below whether it joins the
        // outstanding set.
        bool notHandled = firePromiseRejectionEvent(ctx, "unhandledrejection", promise, reason, true);
        if (notHandled) {
            Runtime::from(ctx).host().diagnostic("unhandled-rejection", describeForHost(ctx, reason, "Uncaught (in promise) "));
        }
        if (m_notifying.empty() || m_notifying.front().id != id) {
            continue;
        }
        Rejection& r = m_notifying.front();
        if (r.handled) {
            this->release(r);
        } else {
            if (m_outstanding.size() >= kMaxOutstanding) {
                this->release(m_outstanding.front());
                m_outstanding.pop_front();
            }
            m_outstanding.push_back(r);
        }
        m_notifying.pop_front();
    }
}

} // namespace wr
