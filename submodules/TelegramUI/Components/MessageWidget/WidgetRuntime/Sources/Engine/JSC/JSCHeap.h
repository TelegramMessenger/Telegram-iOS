// The JSC backend's heap (Sources/Engine/Heap.h) and memory account (Sources/Engine/Memory.h), and the encoding of
// JSC values in ValueBits (spec §5, D13-D15).
// - A ValueBits is the JSValueRef itself in word[0], never transformed, so a Local's bits on the stack are a pointer
//   JSC's conservative scan recognizes; undefined is all zero (its canonical ref, 0xa on 64 bits, maps to 0).
// - A root (Value, Root, a String's twin, an edge not yet adopted) is a JSValueProtect; a Local is nothing.
// - An edge to an object is no root: it is an entry of its owner's Map, which the owner's object holds in a JS private
//   field (no script sees or reaches it), so the target lives exactly as long as the owner's object and a collection
//   traces it in one pass. D13's WeakMap table (M0's `weakmap` mode) is the fallback for an object that cannot take a
//   field: an ephemeron per owner made a chain of N nested owners cost N passes over the table, 35 ms a collection at
//   the 1024-level nesting cap (Task 4 ruling). An edge to a string, symbol or BigInt stays protected: no cycle can run
//   through one, and a Map keys strings by content.
// - A platform object's finalizer only queues its payload; the payload is disposed and freed at the next reap, when JSC
//   may be called again (JSC calls finalizers during a collection, and on any thread). Its edges are then the edges of
//   a dead owner: their Map died with it, so releasing one touches nothing of JSC's but a protected primitive.
#pragma once

#include <JavaScriptCore/JavaScriptCore.h>

#include <atomic>
#include <cstdint>
#include <mutex>
#include <unordered_map>
#include <vector>

#include "Sources/Engine/Heap.h"
#include "Sources/Engine/Memory.h"
#include "Sources/Engine/Tracer.h"

namespace wr {

class EngineHooks;
class JSCCx;
class Runtime;

namespace jsc {

/// The JSValueRef of `bits`; nullptr for all zero (undefined: callers that pass it to JSC map it, jsc::value).
inline JSValueRef ref(const ValueBits& bits) {
    return reinterpret_cast<JSValueRef>(uintptr_t(bits.word[0]));
}

} // namespace jsc

/// The DOM's bytes (D15): malloc with the runtime's limit, JSC told of each allocation. The JS heap has no cap on JSC.
class JSCMemoryAccount final : public MemoryAccount {
public:
    JSCMemoryAccount(EngineHooks& hooks, size_t limit) : m_hooks(hooks), m_limit(limit) {}
    void* allocate(size_t bytes) override;
    void deallocate(void* p, size_t bytes) override;
    size_t usedBytes() const override { return m_used.load(std::memory_order_relaxed); }
    void reportExternalBytes(ptrdiff_t delta) override;
    void setLimit(size_t bytes) { m_limit = bytes; }
    /// The context JSC is told through; nullptr once the engine is going.
    void setContext(JSContextRef ctx) { m_ctx = ctx; }

private:
    EngineHooks& m_hooks;
    size_t m_limit;
    std::atomic<size_t> m_used{0};
    /// Bytes allocated and not yet reported to JSC (reportExternalBytes reports them a granule at a time).
    std::atomic<size_t> m_pendingReport{0};
    JSContextRef m_ctx = nullptr;
};

class JSCHeap final : public Heap {
public:
    JSCHeap(EngineHooks& hooks, size_t limit) : m_account(hooks, limit) {}
    ~JSCHeap();

    MemoryAccount& memory() override { return m_memoryForTesting ? *m_memoryForTesting : m_account; }
    void setMemoryForTesting(MemoryAccount* account) override { m_memoryForTesting = account; }
    PlatformObject* payloadOf(const ValueBits& bits) const override;
    void retain(const ValueBits& bits) override;
    void release(const ValueBits& bits) override;
    // A Local is no root: the native stack holds it, and JSC scans the stack.
    void retainLocal(const ValueBits&) override {}
    void releaseLocal(const ValueBits&) override {}
    void rootLocal(const ValueBits& bits) override { this->retain(bits); }
    void unrootToLocal(const ValueBits& bits) override { this->release(bits); }
    void adoptEdge(PlatformObject& owner, const ValueBits& bits) override;
    void releaseEdge(PlatformObject& owner, const ValueBits& bits) override;

    // The backend's.
    JSCMemoryAccount& account() { return m_account; }
    /// The context this heap is the heap of (a payload's way back to it: payload->heap()).
    JSCCx& owner() const { return *m_owner; }
    void setOwner(JSCCx& owner) { m_owner = &owner; }
    /// The context roots are protected in: set before any value of the context exists.
    void setContext(JSGlobalContextRef ctx);
    /// The realm's functions edges are registered through (each protected by the context, which outlives every use):
    /// `attachEdges(owner, map)` gives an owner's object its edges' Map (JSCRealm.cpp's AttachEdges).
    void start(JSObjectRef attachEdges, JSObjectRef mapConstructor, JSObjectRef mapSet, JSObjectRef mapDelete);
    /// The finalizer of `payload`'s object: queues it. Any thread; no JSC call.
    void finalized(PlatformObject* payload) noexcept;
    /// Disposes and frees every payload queued, counting each in `runtime`. Not inside a finalizer.
    void reap(Runtime& runtime);
    /// The engine goes: from now on nothing calls JSC (roots, edges and finalized payloads are its to drop).
    void shutDown();
    /// A stop latched: JSC may refuse any call from now on (its time limit is 0), so edges make no JSC call. An edge
    /// adopted from now on stays a root, uncounted; one released is deregistered from nothing (its Map entry stays,
    /// which keeps the target only as long as the owner).
    void setStopped() noexcept { m_stopped = true; }
    /// A named exotic object is a Proxy over the payload's own object (JSCRealm.cpp): its payload by the proxy.
    void registerProxy(JSValueRef proxy, PlatformObject* payload) { m_proxies[proxy] = payload; }
    PlatformObject* proxyPayload(JSValueRef value) const {
        auto found = m_proxies.find(value);
        return found == m_proxies.end() ? nullptr : found->second;
    }
    bool isShutDown() const { return m_shutDown; }

private:
    struct Edges {
        /// The owner's Map of its object edges, made with its first one.
        JSObjectRef map = nullptr;
        /// Its object was finalized: the Map and the targets may be gone.
        bool ownerDead = false;
        /// How often the owner holds each object (an edge registered once).
        std::unordered_map<JSValueRef, uint32_t> counts;
        /// Object edges adopted once stopped: roots, how many of each.
        std::unordered_map<JSValueRef, uint32_t> roots;
    };
    /// Calls a realm function: false when it failed (only a stop makes registration fail: the realm's Map and WeakMap
    /// were taken before any script ran).
    bool callRealm(JSObjectRef function, JSObjectRef self, size_t argc, const JSValueRef* argv);

    JSCMemoryAccount m_account;
    JSCCx* m_owner = nullptr;
    MemoryAccount* m_memoryForTesting = nullptr;
    JSGlobalContextRef m_ctx = nullptr;
    JSObjectRef m_attachEdges = nullptr;
    JSObjectRef m_mapConstructor = nullptr;
    JSObjectRef m_mapSet = nullptr;
    JSObjectRef m_mapDelete = nullptr;
    bool m_shutDown = false;
    bool m_stopped = false;
    std::unordered_map<PlatformObject*, Edges> m_edges;
    std::unordered_map<JSValueRef, PlatformObject*> m_proxies;
    std::mutex m_zombiesLock;
    std::vector<PlatformObject*> m_zombies;
};

/// Reports each edge of a payload just attached as an edge (newPlatformObject, attachGlobalPayload): its constructor
/// set them while they were roots.
class JSCAdoptingTracer final : public Tracer {
public:
    JSCAdoptingTracer(JSCHeap& heap, PlatformObject& owner) : m_heap(heap), m_owner(owner) {}
    void mark(const ValueBits& bits) override;

private:
    JSCHeap& m_heap;
    PlatformObject& m_owner;
};

} // namespace wr
