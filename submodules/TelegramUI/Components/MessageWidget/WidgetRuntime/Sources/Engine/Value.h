// The values C++ holds (docs/superpowers/specs/2026-11-16-message-widgets-replaceable-js-engine-design.md, §5, D14).
// None names an engine's types: each is a context (or a heap) and the engine's bits, which only the context's backend
// reads, through its own escape hatches (Sources/Engine/QuickJS/QuickJSValues.h).
// - Value: a rooted reference (copying and destroying go through the context's heap), storable anywhere C++ keeps
//   one: the stack, a container, a task's capture.
// - Local: the value API's parameters, returns and temporaries (stack-only).
// - Held: an edge a payload holds, set and cleared with its owner and reported in the owner's trace.
// - Root: a value the runtime itself holds (host state), never traced, released with the runtime or when cleared.
#pragma once

#include <cstdint>
#include <span>
#include <utility>

#include "Sources/Engine/Cx.h"
#include "Sources/Engine/Engine.h"
#include "Sources/Engine/Heap.h"
#include "Sources/Engine/Tracer.h"

namespace wr {

class Local;

class Value {
public:
    Value() = default;
    Value(const Value& other) : m_cx(other.m_cx), m_bits(other.m_bits) {
        if (m_cx) {
            m_cx->heap().retain(m_bits);
        }
    }
    Value(Value&& other) noexcept : m_cx(other.m_cx), m_bits(other.m_bits) {
        other.m_cx = nullptr;
        other.m_bits = ValueBits{};
    }
    /// A rooted copy of a Local.
    Value(const Local& local);
    /// The Local's reference made a root (Heap::rootLocal).
    Value(Local&& local);
    Value& operator=(Value other) noexcept {
        std::swap(m_cx, other.m_cx);
        std::swap(m_bits, other.m_bits);
        return *this;
    }
    ~Value() {
        if (m_cx) {
            m_cx->heap().release(m_bits);
        }
    }
    Cx* context() const { return m_cx; }
    /// The engine's bits, the context's backend's to read.
    const ValueBits& bits() const { return m_bits; }
    /// Backends: takes over a root reference the engine made.
    static Value adoptBits(Cx* cx, const ValueBits& bits) {
        Value v;
        v.m_cx = cx;
        v.m_bits = bits;
        return v;
    }
    /// Backends: gives the root reference up.
    ValueBits releaseBits() {
        ValueBits b = m_bits;
        m_cx = nullptr;
        m_bits = ValueBits{};
        return b;
    }

private:
    Cx* m_cx = nullptr;
    ValueBits m_bits;
};

#if defined(WR_CHECK_LOCALS)
/// The check build's D14 check (--copt=-DWR_CHECK_LOCALS, Value.cpp): aborts, naming the address, when a Local is made
/// anywhere but the current thread's stack.
void checkLocalOnStack(const void* local) noexcept;
#endif

/// Backends whose Locals are counted references (QuickJS): while one is alive, Locals this thread makes may be off the
/// stack (a native's arguments past what fits there), and the check build does not check them.
class LocalsOffStackAllowed {
public:
#if defined(WR_CHECK_LOCALS)
    LocalsOffStackAllowed() noexcept;
    ~LocalsOffStackAllowed();
#else
    LocalsOffStackAllowed() noexcept {}
#endif
    LocalsOffStackAllowed(const LocalsOffStackAllowed&) = delete;
    LocalsOffStackAllowed& operator=(const LocalsOffStackAllowed&) = delete;
};

/// A value for one call (the engine layer's stack-only handle, design D14): the value API's parameters, returns and
/// temporaries. Never stored in a payload, a Root, a container or any other heap memory: an engine that scans only the
/// native stack sees it there and keeps no other reference (JSC: Heap::retainLocal does nothing). On QuickJS a counted
/// reference, as a Value is, so only the check build (WR_CHECK_LOCALS) catches one kept elsewhere. A Value made from a
/// Local is a root of its own; a Local made from a Value is not.
class Local {
public:
    Local() noexcept { this->checkPlace(); }
    Local(const Local& other) : m_cx(other.m_cx), m_bits(other.m_bits) {
        this->checkPlace();
        if (m_cx) {
            m_cx->heap().retainLocal(m_bits);
        }
    }
    Local(Local&& other) noexcept : m_cx(other.m_cx), m_bits(other.m_bits) {
        this->checkPlace();
        other.m_cx = nullptr;
        other.m_bits = ValueBits{};
    }
    Local(const Value& value) : m_cx(value.context()), m_bits(value.bits()) {
        this->checkPlace();
        if (m_cx) {
            m_cx->heap().retainLocal(m_bits);
        }
    }
    /// The Value's root reference made a Local's (Heap::unrootToLocal).
    Local(Value&& value) : m_cx(value.context()) {
        this->checkPlace();
        m_bits = value.releaseBits();
        if (m_cx) {
            m_cx->heap().unrootToLocal(m_bits);
        }
    }
    Local& operator=(Local other) noexcept {
        std::swap(m_cx, other.m_cx);
        std::swap(m_bits, other.m_bits);
        return *this;
    }
    ~Local() {
        if (m_cx) {
            m_cx->heap().releaseLocal(m_bits);
        }
    }
    Cx* context() const { return m_cx; }
    /// The engine's bits, the context's backend's to read.
    const ValueBits& bits() const { return m_bits; }
    /// Backends: takes over a Local reference (Heap::retainLocal's).
    static Local adoptBits(Cx* cx, const ValueBits& bits) {
        Local l;
        l.m_cx = cx;
        l.m_bits = bits;
        return l;
    }
    /// Backends: gives the Local reference up.
    ValueBits releaseBits() {
        ValueBits b = m_bits;
        m_cx = nullptr;
        m_bits = ValueBits{};
        return b;
    }

private:
    void checkPlace() const noexcept {
#if defined(WR_CHECK_LOCALS)
        checkLocalOnStack(this);
#endif
    }

    Cx* m_cx = nullptr;
    ValueBits m_bits;
};

inline Value::Value(const Local& local) : m_cx(local.context()), m_bits(local.bits()) {
    if (m_cx) {
        m_cx->heap().retain(m_bits);
    }
}

inline Value::Value(Local&& local) : m_cx(local.context()) {
    m_bits = local.releaseBits();
    if (m_cx) {
        m_cx->heap().rootLocal(m_bits);
    }
}

/// A new promise and its resolving functions (Cx::newPromise).
struct PromiseCapability {
    Local promise;
    Local resolve;
    Local reject;
};

/// What Cx::bufferSourceBytes read: whether the value is an ArrayBuffer or a view of one, whether a DataView's range
/// was valid, and the bytes (none for a detached buffer). The bytes stay valid while the buffer lives and nothing
/// detaches or resizes it.
struct BufferSourceBytes {
    bool isBufferSource = false;
    bool rangeValid = true;
    /// An ArrayBuffer that is detached (its bytes are none).
    bool detached = false;
    std::span<uint8_t> bytes;
};

/// What Cx::typedArray read: the kind, the buffer, and the view's place in it.
struct TypedArrayView {
    TypedArrayKind kind = TypedArrayKind::Uint8;
    Local buffer;
    size_t byteOffset = 0;
    /// In elements.
    size_t length = 0;
    size_t elementSize = 1;
};

/// WebIDL `object`.
class Object : public Value {
public:
    Object() = default;
    explicit Object(Value v) : Value(std::move(v)) {}
};

/// The heap of `owner`'s runtime (PlatformObject.cpp).
Heap& heapOf(PlatformObject& owner);
/// The heap of `owner`'s runtime once its object exists, else nullptr (PlatformObject.cpp).
Heap* attachedHeapOf(PlatformObject& owner);

/// An edge: a counted value a payload holds, set and cleared with that payload, its owner, and reported in the owner's
/// trace (PlatformObject::trace). An engine that keeps edges by registration learns of each one through its owner.
class Held {
public:
    /// Replaces the value with `value`'s reference, releasing the old one. A payload's constructor may set an edge
    /// before its object exists: the owner's heap is reached only to release an old value.
    void set(PlatformObject& owner, Value value) { this->adoptBits(owner, value.releaseBits()); }
    void clear(PlatformObject& owner) { this->adoptBits(owner, ValueBits{}); }
    void mark(Tracer& tracer) const { tracer.mark(m_bits); }
    bool isUndefined() const { return m_bits == ValueBits{}; }
    /// A new reference to the value, for a call.
    Local get(Cx* cx) const {
        cx->heap().retainLocal(m_bits);
        return Local::adoptBits(cx, m_bits);
    }
    const ValueBits& bits() const { return m_bits; }
    /// The payload of the platform object this edge holds (no reference taken), or nullptr when it holds nothing.
    template <class T>
    T* as(const Heap& heap) const {
        return this->isUndefined() ? nullptr : static_cast<T*>(heap.payloadOf(m_bits));
    }
    /// Nothing is released: the reference was handed on (backends), or these bits were copied from another edge
    /// without a reference of their own (an assignment of a struct that holds edges).
    void forgetBits() { m_bits = ValueBits{}; }
    /// Backends: takes over `owned` (a root reference) as an edge of `owner`, releasing the old edge. Until the owner's
    /// object exists (its constructor, or a payload that never got its object) its edges stay root references, which
    /// the backend adopts as edges at attach (walking the owner's trace()).
    void adoptBits(PlatformObject& owner, const ValueBits& owned) {
        ValueBits old = m_bits;
        m_bits = owned;
        if (Heap* heap = attachedHeapOf(owner)) {
            if (!(owned == ValueBits{})) {
                heap->adoptEdge(owner, owned);
            }
            if (!(old == ValueBits{})) {
                heap->releaseEdge(owner, old);
            }
        } else if (!(old == ValueBits{})) {
            heapOf(owner).release(old);
        }
    }

private:
    ValueBits m_bits;
};

/// A counted value the runtime itself holds (host state: timers, frame callbacks, rejections): a root, never traced,
/// released with the runtime or when cleared.
class Root {
public:
    void set(Heap& heap, Value value) { this->adoptBits(heap, value.releaseBits()); }
    void clear(Heap& heap) { this->adoptBits(heap, ValueBits{}); }
    bool isUndefined() const { return m_bits == ValueBits{}; }
    Local get(Cx* cx) const {
        cx->heap().retainLocal(m_bits);
        return Local::adoptBits(cx, m_bits);
    }
    const ValueBits& bits() const { return m_bits; }
    void forgetBits() { m_bits = ValueBits{}; }
    void adoptBits(Heap& heap, const ValueBits& owned) {
        ValueBits old = m_bits;
        m_bits = owned;
        heap.release(old);
    }

private:
    ValueBits m_bits;
};

} // namespace wr
