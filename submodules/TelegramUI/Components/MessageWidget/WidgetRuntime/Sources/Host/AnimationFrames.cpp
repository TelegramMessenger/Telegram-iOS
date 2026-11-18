#include "Sources/Host/AnimationFrames.h"

#include "Sources/Host/ErrorReporting.h"
#include "Sources/Host/EventLoop.h"
#include "Sources/Host/Timers.h"
#include "Sources/Support/Errors.h"

namespace wr {

AnimationFrames::AnimationFrames(Cx* ctx) : m_heap(&ctx->runtime().heap()), m_memory(&m_heap->memory()), m_entries(Allocator<Entry>(*m_memory)) {}

AnimationFrames::~AnimationFrames() {
    for (Entry& entry : m_entries) {
        entry.callback.clear(*m_heap);
    }
}

bool AnimationFrames::contains(Cx* ctx, uint32_t handle) {
    for (const Entry& entry : m_entries) {
        if (entry.handle == handle) {
            return true;
        }
    }
    return false;
}

uint32_t AnimationFrames::takeHandle(Cx* ctx) {
    for (;;) {
        uint32_t candidate = m_nextHandle;
        // Compared before it is incremented: the counter never passes UINT32_MAX, and never reaches 0.
        m_nextHandle = candidate == UINT32_MAX ? 1 : candidate + 1;
        if (!this->contains(ctx, candidate)) {
            return candidate;
        }
    }
}

uint32_t AnimationFrames::request(Cx* ctx, Callback callback) {
    if (this->liveCount() >= Timers::kMaxLive) {
        throw RangeError{"too many animation frame callbacks"};
    }
    uint32_t handle = this->takeHandle(ctx);
    m_entries.emplace_back();
    Entry& entry = m_entries.back();
    entry.handle = handle;
    entry.sequence = m_nextSequence++;
    entry.callback.set(*m_heap, callback);
    return handle;
}

void AnimationFrames::cancel(Cx* ctx, uint32_t handle) {
    for (size_t i = 0; i < m_entries.size(); i++) {
        if (m_entries[i].handle == handle) {
            m_entries[i].callback.clear(*m_heap);
            m_entries.erase(m_entries.begin() + long(i));
            return;
        }
    }
}

bool AnimationFrames::run(Cx* ctx, double timestamp) {
    if (m_entries.empty()) {
        return false;
    }
    // The callbacks present now; one requested while they run waits for the next frame, even when it was given the
    // handle of one an earlier callback canceled.
    Vector<uint64_t> present{Allocator<uint64_t>(*m_memory)};
    for (const Entry& entry : m_entries) {
        present.push_back(entry.sequence);
    }
    const Local now = ctx->number(timestamp);
    for (uint64_t sequence : present) {
        Local callback;
        bool found = false;
        for (size_t i = 0; i < m_entries.size(); i++) {
            if (m_entries[i].sequence == sequence) {
                callback = m_entries[i].callback.get(ctx);
                m_entries[i].callback.clear(*m_heap);
                m_entries.erase(m_entries.begin() + long(i));
                found = true;
                break;
            }
        }
        if (!found) {
            continue;   // canceled by an earlier callback of this frame
        }
        const Local argv[1] = {now};
        invokeWithReport(ctx, callback, ctx->undefined(), argv);
    }
    return true;
}

} // namespace wr
