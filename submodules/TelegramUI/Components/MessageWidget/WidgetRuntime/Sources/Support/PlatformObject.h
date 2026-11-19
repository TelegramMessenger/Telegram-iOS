// The payload behind every DOM object. The object owns its payload (allocated through the runtime's memory account); a
// payload holds counted references to other objects (Held), reports them in trace() and releases them in dispose(). A
// finalizer only releases: in a garbage cycle the other payloads may already be gone.
#pragma once

#include <cstdint>
#include <new>
#include <string>
#include <utility>

#include "Sources/Engine/Interfaces.h"
#include "Sources/Engine/Memory.h"
#include "Sources/Support/Errors.h"
#include "Sources/Engine/Value.h"

namespace wr {

template <class T>
class Ref;

class PlatformObject {
public:
    virtual ~PlatformObject() = default;
    /// The engine's bits of the object this payload belongs to. Not counted: the object owns the payload.
    const ValueBits& objectBits() const { return m_object; }
    /// The heap of the runtime this payload's object lives in.
    Heap& heap() const { return *m_heap; }
    /// The heap once the payload's object exists (attach), else nullptr: its constructor is still running.
    Heap* attachedHeap() const { return m_attached ? m_heap : nullptr; }
    /// A new reference to the payload's object, for a call.
    Local object(Cx* ctx) const {
        ctx->heap().retainLocal(m_object);
        return Local::adoptBits(ctx, m_object);
    }
    /// sizeof the payload's class (its finalizer gives it back to the memory account).
    size_t payloadBytes() const { return m_payloadBytes; }
    /// The interface its object was made as (newPlatformObject's), valid once attached.
    uint16_t interfaceIndex() const { return m_interface; }
    /// Backends: `object` (its bits), an object of interface `iface`, owns this payload from now on.
    void attach(const ValueBits& object, Heap& heap, uint16_t iface) {
        m_object = object;
        m_heap = &heap;
        m_attached = true;
        m_interface = iface;
    }
    /// Reports every edge (Held) this payload holds.
    virtual void trace(Tracer& tracer) const {}
    /// Clears every edge, as the payload's object goes (a finalizer: no context, and in a garbage cycle the other
    /// payloads may already be gone).
    virtual void dispose() {}

private:
    template <class T, class... A>
    friend T* constructPayload(Cx* ctx, A&&... args);
    ValueBits m_object;
    Heap* m_heap = nullptr;
    bool m_attached = false;
    uint16_t m_interface = 0;
    /// sizeof the payload's class, which its finalizer gives back to the memory account.
    uint32_t m_payloadBytes = 0;
};

/// One counted reference to a platform object.
template <class T>
class Ref {
public:
    Ref() = default;
    /// Takes over a reference the caller owns.
    static Ref adopt(Cx* ctx, T* p) {
        Ref r;
        r.m_ctx = ctx;
        r.m_ptr = p;
        return r;
    }
    /// Adds a reference.
    static Ref retain(Cx* ctx, T* p) {
        if (p) {
            ctx->heap().retain(p->objectBits());
        }
        return adopt(ctx, p);
    }
    Ref(const Ref& other) : m_ctx(other.m_ctx), m_ptr(other.m_ptr) {
        if (m_ptr) {
            m_ctx->heap().retain(m_ptr->objectBits());
        }
    }
    Ref(Ref&& other) noexcept : m_ctx(other.m_ctx), m_ptr(other.m_ptr) { other.m_ptr = nullptr; }
    template <class U>
    Ref(Ref<U>&& other) noexcept : m_ctx(other.context()), m_ptr(other.leak()) {}
    Ref& operator=(Ref other) noexcept {
        std::swap(m_ctx, other.m_ctx);
        std::swap(m_ptr, other.m_ptr);
        return *this;
    }
    ~Ref() {
        if (m_ptr) {
            m_ctx->heap().release(m_ptr->objectBits());
        }
    }
    T* get() const { return m_ptr; }
    T* operator->() const { return m_ptr; }
    T& operator*() const { return *m_ptr; }
    explicit operator bool() const { return m_ptr != nullptr; }
    Cx* context() const { return m_ctx; }
    /// Gives the reference up, as the payload.
    T* leak() {
        T* p = m_ptr;
        m_ptr = nullptr;
        return p;
    }

private:
    Cx* m_ctx = nullptr;
    T* m_ptr = nullptr;
};

/// The payload of `value` if it is a platform object of the context's runtime implementing `iface` (its interface or an
/// ancestor), else nullptr (PlatformObject.cpp).
PlatformObject* payloadImplementing(Cx* ctx, const Local& value, uint16_t iface);
template <class T>
T* unwrap(Cx* ctx, const Local& value, uint16_t iface) {
    return static_cast<T*>(payloadImplementing(ctx, value, iface));
}
/// WebIDL's conversion of `value` to the interface type `iface`, as the generated glue converts an argument: the
/// payload, or a TypeError naming the argument.
template <class T>
T* convertInterface(Cx* ctx, const Local& value, uint16_t iface, const ArgInfo& info) {
    if (T* p = unwrap<T>(ctx, value, iface)) {
        return p;
    }
    throw TypeError{argumentMessage(info, (std::string("is not of type '") + interfaceName(ctx, iface) + "'").c_str())};
}
/// Counts a new platform object in the context's runtime (Runtime.cpp; Runtime::liveObjects).
void noteCreated(Cx* ctx);
/// The heap of the context's runtime (PlatformObject.cpp).
Heap& heapOf(Cx* ctx);

/// A new T payload in the runtime's memory account, not yet any object's: its size and heap are set, so dispose()
/// can release what its constructor held. Throws std::bad_alloc when the account refuses it (a Memory stop).
template <class T, class... A>
T* constructPayload(Cx* ctx, A&&... args) {
    static_assert(sizeof(T) <= UINT32_MAX);
    MemoryAccount& account = memoryOf(ctx);
    void* memory = allocateReported(account, sizeof(T));
    if (!memory) {
        throw std::bad_alloc();
    }
    T* payload;
    try {
        payload = new (memory) T(std::forward<A>(args)...);
    } catch (...) {
        deallocateReported(account, memory, sizeof(T));
        throw;
    }
    payload->m_payloadBytes = uint32_t(sizeof(T));
    payload->m_heap = &heapOf(ctx);
    return payload;
}

/// Frees a payload constructPayload made that no object owns.
template <class T>
void destroyPayload(Cx* ctx, T* payload) noexcept {
    payload->dispose();
    payload->~T();
    deallocateReported(memoryOf(ctx), payload, sizeof(T));
}

/// Creates an object of interface `iface` with a new T payload. The caller owns the one reference. A payload the
/// memory account refuses throws std::bad_alloc, which stops the widget (Memory), as a container's growth does.
template <class T, class... A>
Ref<T> create(Cx* ctx, uint16_t iface, A&&... args) {
    T* payload = constructPayload<T>(ctx, std::forward<A>(args)...);
    Value object;
    try {
        object = ctx->newPlatformObject(iface, payload);
    } catch (...) {
        destroyPayload(ctx, payload);
        throw;
    }
    noteCreated(ctx);
    // From here the object owns its payload: freeing it runs the finalizer, which disposes the payload.
    ctx->defineInstanceMembers(object, iface);
    object.releaseBits();
    return Ref<T>::adopt(ctx, payload);
}

} // namespace wr
