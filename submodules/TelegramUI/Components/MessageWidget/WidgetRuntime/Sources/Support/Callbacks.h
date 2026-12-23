// WebIDL callback values: callback functions (Function, EventHandlerNonNull, FrameRequestCallback) and callback
// interfaces (EventListener), as conversions produce them, and HeldCallback, the storage payloads and host state keep
// them in. Calling one is callFunction/callInterface (Task 5).
#pragma once

#include <cassert>
#include <cstdint>
#include <optional>
#include <span>
#include <utility>

#include "Sources/Engine/Atom.h"
#include "Sources/Engine/Cx.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Support/Errors.h"
#include "Sources/Support/PlatformObject.h"

namespace wr {

/// A callback function value inside a call. The converter requires it to be callable.
class Callback : public Value {
public:
    Callback() = default;
    explicit Callback(Value v) : Value(std::move(v)) {}
};

/// A callback function under [LegacyTreatNonObjectAsNull] (HTML's EventHandlerNonNull): any object, callable or not.
/// It exists only nullable, Converter<std::optional<LegacyCallback>>: a non-object converts to null.
class LegacyCallback : public Callback {
public:
    LegacyCallback() = default;
    explicit LegacyCallback(Value v) : Callback(std::move(v)) {}
};

/// A callback interface value (EventListener): a function, or an object whose operation is read when it is called
/// (WebIDL "call a user object's operation"). The converter requires an object.
class CallbackInterface : public Value {
public:
    CallbackInterface() = default;
    explicit CallbackInterface(Value v) : Value(std::move(v)) {}
    bool isFunction(Cx* ctx) const { return ctx->isFunction(*this); }
};

/// A callback kept by a payload or by host state: one counted reference, an edge of its owner (or, set through a heap,
/// a root). It is released with the runtime (no context needed) and reported in trace(). It is move-only, so a list
/// of them can never release one value twice. Like Held, it has no destructor: its owner clears it in dispose(), or
/// before dropping it. Moving into a non-empty HeldCallback is a programming error (asserted), because it would leak
/// the value it overwrites.
class HeldCallback {
public:
    HeldCallback() = default;
    HeldCallback(HeldCallback&& other) noexcept : m_held(other.m_held) { other.m_held.forgetBits(); }
    HeldCallback& operator=(HeldCallback&& other) noexcept {
        if (this != &other) {
            assert(m_held.isUndefined() && "assigning over a held callback leaks it: clear it first");
            m_held = other.m_held;
            other.m_held.forgetBits();
        }
        return *this;
    }
    HeldCallback(const HeldCallback&) = delete;
    HeldCallback& operator=(const HeldCallback&) = delete;

    /// Replaces the value, releasing the old one: an edge of `owner`, or (with a heap) a root.
    void set(PlatformObject& owner, Value value) { m_held.set(owner, std::move(value)); }
    void set(Heap& heap, Value value) { this->asRoot().set(heap, std::move(value)); }
    void clear(PlatformObject& owner) { m_held.clear(owner); }
    void clear(Heap& heap) { this->asRoot().clear(heap); }
    void mark(Tracer& tracer) const { m_held.mark(tracer); }
    /// A new reference, for a call.
    Local get(Cx* ctx) const { return m_held.get(ctx); }
    const ValueBits& bits() const { return m_held.bits(); }
    bool empty() const { return m_held.isUndefined(); }
    /// Backends.
    Held& held() { return m_held; }

private:
    /// A Held and a Root have one representation (the engine's bits); the heap form treats the value as a root.
    Root& asRoot() { return reinterpret_cast<Root&>(m_held); }

    Held m_held;
};

enum class CallStatus : uint8_t { Returned, Threw };

/// What a call into JS gave back: its return value, or the (catchable) exception it threw. An uncatchable stop is never
/// a CallResult: the call throws Aborted instead.
struct CallResult {
    CallStatus status;
    Value value;
};

/// Calls `fn` with `thisArg` and the arguments. Counts as a call into JS (Runtime::scriptDepth); when it is the
/// outermost one the host's cleanup hook (the microtask checkpoint) runs before it returns. Throws Aborted when the
/// runtime is stopped or the call stops it. The arguments' span is backed by stack storage or rooted Values (design
/// D14), held for the whole call: a HeldCallback's value is called through a reference of the caller's own (script
/// the call runs can clear the callback).
CallResult callFunction(Cx* ctx, const Local& fn, const Local& thisArg, std::span<const Local> args);
/// callFunction with arguments the caller keeps rooted (Cx::callWithValues).
CallResult callFunctionWithValues(Cx* ctx, const Local& fn, const Local& thisArg, std::span<const Value> args);

/// WebIDL "call a user object's operation": a callable `object` is called with `thisArg`; otherwise its `name`
/// property is read (a JS-visible Get, the one WebIDL mandates, inside the same call) and called with the object as
/// `this`, a TypeError result when it is not callable. Counted and aborting as callFunction.
CallResult callInterface(Cx* ctx, const Local& object, const char* name, const Local& thisArg, std::span<const Local> args);

/// Inside a catch block, for a native path that may throw only Aborted (the report, the microtask checkpoint): latches
/// what the C++ exception being handled means and throws Aborted. Aborted passes on as it is; Thrown is classified by its
/// pending exception, a catchable one latching Internal; std::bad_alloc latches Memory; anything else Internal. Forwards
/// to Runtime::abortForCaughtException.
[[noreturn]] void abortForCaughtException(Cx* ctx);

} // namespace wr
