// The runtime's memory account (docs/superpowers/specs/2026-11-16-message-widgets-replaceable-js-engine-design.md, §4,
// D15): every payload and every container inside one allocates through it, so the DOM's bytes count toward the
// widget's memory limit whatever the engine.
#pragma once

#include <cstddef>
#include <new>

namespace wr {

class Cx;

class MemoryAccount {
public:
    virtual ~MemoryAccount() = default;
    /// `bytes` of memory, or nullptr when the account refuses them (the engine has then stopped the widget, Memory).
    virtual void* allocate(size_t bytes) = 0;
    /// Gives back what allocate(`bytes`) returned.
    virtual void deallocate(void* p, size_t bytes) = 0;
    /// What the engine's heap holds now, the DOM's bytes included (not cheap on every engine: tests and reports).
    virtual size_t usedBytes() const = 0;
    /// Tells the engine about `delta` bytes the DOM took (positive) or gave back (negative) that its heap cannot see. A
    /// no-op where the account is the engine's own heap (QuickJS).
    virtual void reportExternalBytes(ptrdiff_t delta) = 0;
};

/// The account of the context's runtime.
MemoryAccount& memoryOf(Cx* ctx);

/// allocate() and its report: what Allocator and create<T> call.
inline void* allocateReported(MemoryAccount& account, size_t bytes) {
    void* p = account.allocate(bytes);
    if (p) {
        account.reportExternalBytes(ptrdiff_t(bytes));
    }
    return p;
}

/// deallocate() and its report.
inline void deallocateReported(MemoryAccount& account, void* p, size_t bytes) noexcept {
    account.deallocate(p, bytes);
    account.reportExternalBytes(-ptrdiff_t(bytes));
}

/// A new T in the account's memory, reported; throws std::bad_alloc when refused. For native state a payload owns by
/// pointer (an event target's listener list), freed with destroyInAccount.
template <class T, class... A>
T* makeInAccount(MemoryAccount& account, A&&... args) {
    void* memory = allocateReported(account, sizeof(T));
    if (!memory) {
        throw std::bad_alloc();
    }
    try {
        return new (memory) T(static_cast<A&&>(args)...);
    } catch (...) {
        deallocateReported(account, memory, sizeof(T));
        throw;
    }
}

template <class T>
void destroyInAccount(MemoryAccount& account, T* p) noexcept {
    if (p) {
        p->~T();
        deallocateReported(account, p, sizeof(T));
    }
}

} // namespace wr
