// The engine's heap as the runtime's values see it: what a finalizer, which has no context, releases through.
#pragma once

#include "Sources/Engine/Engine.h"
#include "Sources/Engine/Memory.h"

namespace wr {

/// One per Runtime, made by its backend.
class Heap {
public:
    Heap(const Heap&) = delete;
    Heap& operator=(const Heap&) = delete;
    /// The account payloads and their containers allocate through.
    virtual MemoryAccount& memory() = 0;
    /// Puts `account` in the place of the engine's own (nullptr restores it). Tests only: what was allocated before
    /// the swap is freed through the account in place when it goes.
    virtual void setMemoryForTesting(MemoryAccount* account) = 0;
    /// The payload of a value known to be a live platform object of this heap's runtime (no reference taken).
    virtual PlatformObject* payloadOf(const ValueBits& bits) const = 0;
    /// One more root reference to `bits` (a Value's or a Root's; all zero, no value, is a no-op here and below).
    virtual void retain(const ValueBits& bits) = 0;
    /// One root reference fewer.
    virtual void release(const ValueBits& bits) = 0;
    /// One more, or one fewer, Local reference (D14): on QuickJS a counted one, as a root; on JSC none (the native stack
    /// holds the value, and JSC scans it).
    virtual void retainLocal(const ValueBits& bits) = 0;
    virtual void releaseLocal(const ValueBits& bits) = 0;
    /// A Local's reference becomes a root's (Value(Local&&); JSC protects the value), or a root's a Local's
    /// (Local(Value&&); JSC unprotects it).
    virtual void rootLocal(const ValueBits& bits) = 0;
    virtual void unrootToLocal(const ValueBits& bits) = 0;
    /// A root reference to `bits` becomes an edge of `owner` (Held): on QuickJS the counted reference moves as it is; an
    /// engine whose edges are not roots (JSC) unroots it and registers it with the owner. Only for an owner whose object
    /// exists: edges set before (in its constructor) are adopted at attach, by walking its trace().
    virtual void adoptEdge(PlatformObject& owner, const ValueBits& bits) = 0;
    /// The edge goes: its reference is dropped (and on JSC deregistered from the owner).
    virtual void releaseEdge(PlatformObject& owner, const ValueBits& bits) = 0;

protected:
    Heap() = default;
    ~Heap() = default;
};

} // namespace wr
