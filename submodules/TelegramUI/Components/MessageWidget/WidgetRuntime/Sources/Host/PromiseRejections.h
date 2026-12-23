// HTML's promise rejection tracking (https://html.spec.whatwg.org/#the-hostpromiserejectiontracker-implementation):
// the about-to-be-notified rejected promises list, the outstanding rejected promises set, and the unhandledrejection
// and rejectionhandled events. The engine calls the tracker from inside itself (EngineHooks::promiseRejection): the
// tracker queues nothing, and every list it searches is bounded (M1b plan, Ruling 13). The events' tasks are queued at the microtask checkpoint (notify).
#pragma once

#include <cstdint>
#include <deque>

#include "Sources/Engine/Atom.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/Allocator.h"

namespace wr {

class PromiseRejections final : public PromiseRejectionTracker {
public:
    /// The about-to-be-notified list and the list being notified hold at most this many each.
    static constexpr size_t kMaxPending = 1024;
    /// The outstanding set: past it the oldest is evicted, and never gets rejectionhandled.
    static constexpr size_t kMaxOutstanding = 256;
    /// Outstanding rejections handled since the last checkpoint, each waiting for its rejectionhandled task. Past it a
    /// handled rejection is dropped as an evicted outstanding one is.
    static constexpr size_t kMaxHandledLater = kMaxOutstanding;

    explicit PromiseRejections(Cx* ctx);
    ~PromiseRejections() override;
    PromiseRejections(const PromiseRejections&) = delete;
    PromiseRejections& operator=(const PromiseRejections&) = delete;

    /// HostPromiseRejectionTracker: "reject" when `isHandled` is false, "handle" when true. Never throws and never runs
    /// script; a failed allocation stops the widget (StopReason::Memory). A rejection past kMaxPending is dropped, with
    /// one unhandled-rejection-dropped diagnostic per runtime. "Handle" of an outstanding rejection only records it:
    /// its rejectionhandled task is queued by the next notify().
    void track(Cx* ctx, const Local& promise, const Local& reason, bool isHandled) noexcept override;
    /// HTML "notify about rejected promises" (the end of a microtask checkpoint), with the rejectionhandled tasks the
    /// tracker deferred: queues one rejectionhandled task per outstanding rejection handled since the last call, then
    /// the task that fires unhandledrejection for the promises still unhandled when it runs. Linear in the rejections.
    /// Throws Thrown or std::bad_alloc at the memory limit, or what Host::diagnostic throws.
    void notify(Cx* ctx);

private:
    /// Copied between the lists by value: a Root has no destructor, so a copy transfers the references, and release()
    /// is the one place they go. Do not add a destructor.
    struct Rejection {
        uint64_t id = 0;
        uint64_t batch = 0;
        bool handled = false;
        Root promise; // roots: host state, never traced
        Root reason;
    };
    template <class T>
    using Deque = std::deque<T, Allocator<T>>;

    /// The notification task of `batch`: one pass from the front of m_notifying over the records notify() copied there
    /// (`batch` and any older one left behind).
    void fireUnhandled(Cx* ctx, uint64_t batch);
    /// The one unhandled-rejection-dropped diagnostic.
    void noteDropped(Cx* ctx);
    void release(Rejection& r);

    Heap* m_heap;
    MemoryAccount* m_memory;
    Vector<Rejection> m_aboutToBeNotified;
    /// Copied out of the list by notify(), waiting for their task, oldest batch first: the tracker marks one handled
    /// here. notify() appends while a notification task dispatches, and only that task removes, from the front.
    Deque<Rejection> m_notifying;
    Deque<Rejection> m_outstanding;
    /// Outstanding rejections the tracker saw handled, waiting for notify() to queue their rejectionhandled tasks.
    Vector<Rejection> m_handledLater;
    uint64_t m_nextId = 1;
    uint64_t m_nextBatch = 1;
    bool m_droppedReported = false;
};

} // namespace wr
