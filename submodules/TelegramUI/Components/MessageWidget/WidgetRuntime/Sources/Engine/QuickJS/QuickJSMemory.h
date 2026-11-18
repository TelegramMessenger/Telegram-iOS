// The memory account on QuickJS: its own heap, so its one limit and fork change 9's hook see every byte.
#pragma once

#include "quickjs.h"
#include "Sources/Engine/Memory.h"

namespace wr {

class QuickJSMemoryAccount final : public MemoryAccount {
public:
    explicit QuickJSMemoryAccount(JSRuntime* rt) : m_rt(rt) {}
    void* allocate(size_t bytes) override;
    void deallocate(void* p, size_t bytes) override;
    /// QuickJS's malloc_size (JS_ComputeMemoryUsage, which walks the heap).
    size_t usedBytes() const override;
    void reportExternalBytes(ptrdiff_t) override {}

private:
    JSRuntime* m_rt;
};

} // namespace wr
