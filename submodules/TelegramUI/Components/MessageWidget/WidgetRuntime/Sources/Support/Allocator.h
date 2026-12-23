// Containers inside DOM payloads allocate through the runtime's memory account (Sources/Engine/Memory.h), so they count
// toward the widget's memory limit and the engine is told about them.
#pragma once

#include <cstddef>
#include <memory>
#include <new>
#include <string>
#include <string_view>
#include <type_traits>
#include <vector>

#include "Sources/Engine/Memory.h"
#include "Sources/Engine/Value.h"

namespace wr {

class Heap;

template <class T>
class Allocator {
    // D14: a Local lives on the stack only (an engine that scans only the native stack sees it there); a container of
    // the account's holds Values.
    static_assert(!std::is_base_of_v<Local, T>, "a container of the memory account cannot hold Locals: keep Values");

public:
    using value_type = T;

    explicit Allocator(MemoryAccount& account) noexcept : m_account(&account) {}
    explicit Allocator(Cx* ctx) noexcept : m_account(&memoryOf(ctx)) {}
    template <class U>
    Allocator(const Allocator<U>& other) noexcept : m_account(&other.account()) {}

    T* allocate(size_t n) {
        void* p = allocateReported(*m_account, n * sizeof(T));
        if (!p) {
            throw std::bad_alloc();
        }
        return static_cast<T*>(p);
    }

    void deallocate(T* p, size_t n) noexcept { deallocateReported(*m_account, p, n * sizeof(T)); }

    MemoryAccount& account() const noexcept { return *m_account; }

    template <class U>
    bool operator==(const Allocator<U>& other) const noexcept {
        return m_account == &other.account();
    }

private:
    MemoryAccount* m_account;
};

template <class T>
using Vector = std::vector<T, Allocator<T>>;

/// Text in the runtime's memory (`Text` is the DOM's text node).
using HeapText = std::basic_string<char, std::char_traits<char>, Allocator<char>>;
/// Immutable text in the runtime's memory that copies share: a saved canvas state copies the pointer, not the text.
using SharedText = std::shared_ptr<const HeapText>;

inline SharedText makeSharedText(MemoryAccount& account, std::string_view text) {
    return std::allocate_shared<HeapText>(Allocator<HeapText>(account), text, Allocator<char>(account));
}
inline SharedText makeSharedText(Cx* ctx, std::string_view text) { return makeSharedText(memoryOf(ctx), text); }

/// The text, or `fallback` where there is none.
inline std::string_view textOr(const SharedText& text, std::string_view fallback) {
    return text ? std::string_view(*text) : fallback;
}

} // namespace wr
