// The engine's heap as the runtime's values see it: what a finalizer, which has no context, releases through.
#pragma once

#include "Sources/Engine/Engine.h"

namespace wr {

/// One per Runtime, made by its backend.
class Heap {
public:
    Heap(const Heap&) = delete;
    Heap& operator=(const Heap&) = delete;
    /// One more reference to `bits` (a no-op where the engine counts nothing).
    virtual void retain(const ValueBits& bits) = 0;
    /// One reference fewer.
    virtual void release(const ValueBits& bits) = 0;

protected:
    Heap() = default;
    ~Heap() = default;
};

} // namespace wr
