// A task of the event loop: a move-only owner of its work, which lives in the runtime's memory account so a queued task
// counts toward the widget's memory limit (Global Constraints).
#pragma once

#include "Sources/Engine/Cx.h"
#include "Sources/Engine/Memory.h"
#include <cstddef>
#include <new>
#include <type_traits>
#include <utility>

#include "Sources/Support/Errors.h"

namespace wr {

class TaskBody {
public:
    virtual ~TaskBody() = default;
    virtual void run(Cx* ctx) = 0;
};

/// Destroying a Task destroys its body and what the body captured. Tasks are destroyed by the loop, after they run or
/// with HostState (which goes before the context), so a body may capture context-bound references (Ref, Value). Those
/// are counted references the loop holds as roots: no gc_mark reports them, so they live until the task is destroyed.
class Task {
public:
    Task() = default;
    /// Takes over `body`, `bytes` of `account`'s memory.
    Task(MemoryAccount& account, TaskBody* body, size_t bytes) noexcept : m_account(&account), m_body(body), m_bytes(bytes) {}
    Task(Task&& other) noexcept : m_account(other.m_account), m_body(other.m_body), m_bytes(other.m_bytes) { other.m_body = nullptr; }
    Task& operator=(Task&& other) noexcept {
        if (this != &other) {
            this->reset();
            m_account = other.m_account;
            m_body = other.m_body;
            m_bytes = other.m_bytes;
            other.m_body = nullptr;
        }
        return *this;
    }
    Task(const Task&) = delete;
    Task& operator=(const Task&) = delete;
    ~Task() { this->reset(); }

    explicit operator bool() const { return m_body != nullptr; }
    void run(Cx* ctx) { m_body->run(ctx); }

private:
    void reset() noexcept {
        if (m_body) {
            m_body->~TaskBody();
            deallocateReported(*m_account, m_body, m_bytes);
            m_body = nullptr;
        }
    }

    MemoryAccount* m_account = nullptr;
    TaskBody* m_body = nullptr;
    size_t m_bytes = 0;
};

/// A task that calls `f(ctx)`. Throws std::bad_alloc at the memory limit (the account has stopped the widget).
template <class F>
Task makeTask(Cx* ctx, F&& f) {
    using Fn = std::decay_t<F>;
    struct Body final : TaskBody {
        explicit Body(Fn&& fn) : fn(std::move(fn)) {}
        void run(Cx* ctx) override { fn(ctx); }
        Fn fn;
    };
    MemoryAccount& account = memoryOf(ctx);
    Body* body = makeInAccount<Body>(account, Fn(std::forward<F>(f)));
    return Task(account, body, sizeof(Body));
}

} // namespace wr
