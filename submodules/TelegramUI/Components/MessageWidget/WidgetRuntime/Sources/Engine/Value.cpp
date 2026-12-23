#include "Sources/Engine/Value.h"

#if defined(WR_CHECK_LOCALS)
#include <execinfo.h>
#include <pthread.h>
#include <unistd.h>

#include <cstdio>
#include <cstdlib>

namespace wr {

namespace {

/// This thread's stack: [low, high), looked up once per thread.
struct StackBounds {
    uintptr_t low = 0;
    uintptr_t high = 0;
};

const StackBounds& currentStack() noexcept {
    thread_local StackBounds bounds = [] {
        pthread_t self = pthread_self();
        const uintptr_t top = reinterpret_cast<uintptr_t>(pthread_get_stackaddr_np(self));
        return StackBounds{top - pthread_get_stacksize_np(self), top};
    }();
    return bounds;
}

thread_local int t_offStackAllowed = 0;

} // namespace

LocalsOffStackAllowed::LocalsOffStackAllowed() noexcept {
    t_offStackAllowed++;
}

LocalsOffStackAllowed::~LocalsOffStackAllowed() {
    t_offStackAllowed--;
}

void checkLocalOnStack(const void* local) noexcept {
    if (t_offStackAllowed > 0) {
        return;
    }
    const uintptr_t address = reinterpret_cast<uintptr_t>(local);
    const StackBounds& stack = currentStack();
    if (address < stack.low || address >= stack.high) {
        std::fprintf(stderr, "D14: a Local at %p is not on its thread's stack [%p, %p)\n", local, reinterpret_cast<void*>(stack.low),
                     reinterpret_cast<void*>(stack.high));
        void* frames[32];
        backtrace_symbols_fd(frames, backtrace(frames, 32), STDERR_FILENO);
        std::abort();
    }
}

} // namespace wr

#endif
