#include "Sources/Engine/JSC/JSCHeap.h"

#include <sys/mman.h>

#include <cstdlib>

#include "Sources/Engine/Hooks.h"
#include "Sources/Engine/JSC/JSCPrivate.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/PlatformObject.h"

namespace wr {

void* JSCMemoryAccount::allocate(size_t bytes) {
    const size_t used = m_used.load(std::memory_order_relaxed);
    if (bytes > m_limit || used > m_limit - bytes) {
        m_hooks.memoryLimitHit();
        return nullptr;
    }
    void* p = std::malloc(bytes ? bytes : 1);
    if (!p) {
        m_hooks.memoryLimitHit();
        return nullptr;
    }
    m_used.fetch_add(bytes, std::memory_order_relaxed);
    return p;
}

void JSCMemoryAccount::deallocate(void* p, size_t bytes) {
    std::free(p);
    m_used.fetch_sub(bytes, std::memory_order_relaxed);
}

namespace {

/// Address space no one reads or writes: reserved once, read-only and never touched, so it costs no memory. The
/// ArrayBuffers that report the DOM's bytes to JSC are views of it.
constexpr size_t kReportRegionBytes = size_t(64) << 20;
/// Reported to JSC once this much is pending: an ArrayBuffer per allocation made 40,000 style writes take past a slice,
/// and JSC schedules collections on megabytes, so a quarter of one still tells it long before an 8 MiB account fills.
constexpr size_t kReportGranuleBytes = size_t(256) << 10;

void* reportRegion() {
    static void* const region = [] {
        void* p = mmap(nullptr, kReportRegionBytes, PROT_READ, MAP_PRIVATE | MAP_ANON, -1, 0);
        return p == MAP_FAILED ? nullptr : p;
    }();
    return region;
}

void keepRegion(void*, void*) {}

} // namespace

void JSCMemoryAccount::reportExternalBytes(ptrdiff_t delta) {
    // JSC learns of memory outside its heap only through what its objects hold: an ArrayBuffer of `delta` bytes, made
    // and dropped at once, counts as that much allocated (its collector schedules on it), as the DOM's bytes should
    // (spec D15). Public API only: a view of address space nothing touches. JSC has no way to take bytes back: it
    // learns of the drop when it collects the objects that held them.
    void* region = reportRegion();
    if (delta <= 0 || !m_ctx || !region) {
        return;
    }
    if (m_pendingReport.fetch_add(size_t(delta), std::memory_order_relaxed) + size_t(delta) < kReportGranuleBytes) {
        return;
    }
    for (size_t left = m_pendingReport.exchange(0, std::memory_order_relaxed); left > 0;) {
        const size_t bytes = left < kReportRegionBytes ? left : kReportRegionBytes;
        JSValueRef exception = nullptr;
        JSObjectMakeArrayBufferWithBytesNoCopy(m_ctx, region, bytes, &keepRegion, nullptr, &exception);
        if (exception) {
            return;
        }
        left -= bytes;
    }
}

JSCHeap::~JSCHeap() = default;

PlatformObject* JSCHeap::payloadOf(const ValueBits& bits) const {
    JSValueRef v = jsc::ref(bits);
    if (auto* payload = static_cast<PlatformObject*>(JSObjectGetPrivate(const_cast<JSObjectRef>(reinterpret_cast<const OpaqueJSValue*>(v))))) {
        return payload;
    }
    // A named exotic object is a Proxy, which has no private data.
    return this->proxyPayload(v);
}

void JSCHeap::retain(const ValueBits& bits) {
    if (JSValueRef v = jsc::ref(bits); v && !m_shutDown) {
        JSValueProtect(m_ctx, v);
    }
}

void JSCHeap::release(const ValueBits& bits) {
    if (JSValueRef v = jsc::ref(bits); v && !m_shutDown) {
        JSValueUnprotect(m_ctx, v);
    }
}

void JSCHeap::setContext(JSGlobalContextRef ctx) {
    m_ctx = ctx;
    m_account.setContext(ctx);
}

void JSCHeap::start(JSObjectRef attachEdges, JSObjectRef mapConstructor, JSObjectRef mapSet, JSObjectRef mapDelete) {
    m_attachEdges = attachEdges;
    m_mapConstructor = mapConstructor;
    m_mapSet = mapSet;
    m_mapDelete = mapDelete;
}

bool JSCHeap::callRealm(JSObjectRef function, JSObjectRef self, size_t argc, const JSValueRef* argv) {
    JSValueRef exception = nullptr;
    JSValueRef result = JSObjectCallAsFunction(m_ctx, function, self, argc, argv, &exception);
    return result && !exception;
}

void JSCHeap::adoptEdge(PlatformObject& owner, const ValueBits& bits) {
    JSValueRef v = jsc::ref(bits);
    if (!v || m_shutDown || !JSValueIsObject(m_ctx, v)) {
        // A primitive edge stays a root.
        return;
    }
    Edges& edges = m_edges[&owner];
    if (m_stopped) {
        // JSC may refuse the registration: the edge stays a root, counted apart so its release unprotects it.
        edges.roots[v]++;
        return;
    }
    auto [count, made] = edges.counts.try_emplace(v, 0);
    if (count->second == 0) {
        // Registered before the root goes: a collection the registration triggers finds the target either way.
        bool registered = true;
        if (!edges.map) {
            JSValueRef exception = nullptr;
            JSObjectRef map = JSObjectCallAsConstructor(m_ctx, m_mapConstructor, 0, nullptr, &exception);
            const JSValueRef entry[2] = {jsc::ref(owner.objectBits()), map};
            registered = map && !exception && this->callRealm(m_attachEdges, nullptr, 2, entry);
            if (registered) {
                edges.map = map;
            }
        }
        if (registered) {
            const JSValueRef entry[2] = {v, JSValueMakeBoolean(m_ctx, true)};
            registered = this->callRealm(m_mapSet, edges.map, 2, entry);
        }
        if (!registered) {
            // Only a stop gets here: the edge stays a root.
            edges.counts.erase(count);
            edges.roots[v]++;
            return;
        }
    }
    count->second++;
    JSValueUnprotect(m_ctx, v);
}

void JSCHeap::releaseEdge(PlatformObject& owner, const ValueBits& bits) {
    JSValueRef v = jsc::ref(bits);
    if (!v || m_shutDown) {
        return;
    }
    auto found = m_edges.find(&owner);
    if (found != m_edges.end()) {
        Edges& edges = found->second;
        if (auto root = edges.roots.find(v); root != edges.roots.end()) {
            // One of the edges adopted as roots (whichever Held goes, the protects and registrations stay balanced).
            if (--root->second == 0) {
                edges.roots.erase(root);
            }
            JSValueUnprotect(m_ctx, v);
            return;
        }
        auto count = edges.counts.find(v);
        if (count != edges.counts.end()) {
            // An object edge: deregistered with its last holder, unless the owner died (its Map with it) or a stop
            // latched (JSC may refuse the call; the entry then lives as long as the owner).
            if (--count->second == 0) {
                edges.counts.erase(count);
                if (!edges.ownerDead && !m_stopped) {
                    this->callRealm(m_mapDelete, edges.map, 1, &v);
                }
            }
            return;
        }
    }
    // A primitive edge: a root.
    JSValueUnprotect(m_ctx, v);
}

void JSCHeap::finalized(PlatformObject* payload) noexcept {
    std::lock_guard<std::mutex> lock(m_zombiesLock);
    m_zombies.push_back(payload);
}

void JSCHeap::reap(Runtime& runtime) {
    for (;;) {
        std::vector<PlatformObject*> zombies;
        {
            std::lock_guard<std::mutex> lock(m_zombiesLock);
            zombies.swap(m_zombies);
        }
        if (zombies.empty()) {
            return;
        }
        for (PlatformObject* payload : zombies) {
            if (auto found = m_edges.find(payload); found != m_edges.end()) {
                found->second.ownerDead = true;
            }
            payload->dispose();
            m_edges.erase(payload);
            // A proxy's entry, unless a new proxy at its address took it before this reap.
            if (auto proxy = m_proxies.find(jsc::ref(payload->objectBits())); proxy != m_proxies.end() && proxy->second == payload) {
                m_proxies.erase(proxy);
            }
            MemoryAccount& account = payload->heap().memory();
            const size_t bytes = payload->payloadBytes();
            payload->~PlatformObject();
            deallocateReported(account, payload, bytes);
            runtime.noteObjectFinalized();
        }
    }
}

void JSCHeap::shutDown() {
    m_shutDown = true;
    m_account.setContext(nullptr);
}

void JSCAdoptingTracer::mark(const ValueBits& bits) {
    m_heap.adoptEdge(m_owner, bits);
}

} // namespace wr
