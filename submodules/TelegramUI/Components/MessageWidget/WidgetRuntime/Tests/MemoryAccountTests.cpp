// The runtime's memory account (Sources/Engine/Memory.h, M1 plan Task 6): payloads and the containers inside them
// allocate through it, a refused allocation stops the widget, and every byte it hands out is reported to the engine.
#include <cstdint>

#include "Generated/Bindings.h"
#include "Sources/DOM/DOM.h"
#include "Sources/Engine/Memory.h"
#include "Sources/Runtime/Runtime.h"
#include "Tests/DOMHarness.h"
#include "Tests/wr_test.h"

namespace {

/// Forwards to the runtime's own account and records what is reported.
class RecordingAccount final : public wr::MemoryAccount {
public:
    explicit RecordingAccount(wr::MemoryAccount& inner) : m_inner(inner) {}
    void* allocate(size_t bytes) override { return m_inner.allocate(bytes); }
    void deallocate(void* p, size_t bytes) override { m_inner.deallocate(p, bytes); }
    size_t usedBytes() const override { return m_inner.usedBytes(); }
    void reportExternalBytes(ptrdiff_t delta) override {
        net += delta;
        if (delta > 0) {
            added += size_t(delta);
        }
        m_inner.reportExternalBytes(delta);
    }
    ptrdiff_t net = 0;
    size_t added = 0;

private:
    wr::MemoryAccount& m_inner;
};

} // namespace

WR_TEST(testRefusedAllocationLatchesMemoryStop) {
    wr_test::DOMEnv env;
    wr::Runtime& runtime = env.runtime();
    runtime.setMemoryLimitForTesting(runtime.memoryUsedForTesting() + (size_t(64) << 10));
    std::string result = env.eval("const d = document.createElement('div');"
                                  " for (let i = 0; i < 10000; i++) { d.appendChild(document.createTextNode('t')); } 'done'");
    CHECK(result == "ABORTED");
    CHECK(runtime.stopReason() == wr::StopReason::Memory);
    runtime.setMemoryLimitForTesting(wr::Runtime::Options().memoryLimitBytes);
}

WR_TEST(testAccountCountsPayloads) {
    wr_test::DOMEnv env;
    wr::MemoryAccount& memory = env.runtime().heap().memory();
    env.runtime().context()->collectGarbage();
    size_t before = memory.usedBytes();
    CHECK(env.eval("globalThis.kept = []; for (let i = 0; i < 100; i++) { kept.push(document.createElement('div')); } 'made'") ==
          "made");
    CHECK(memory.usedBytes() >= before + 100 * sizeof(wr::Element));
    CHECK(memory.usedBytes() == env.runtime().memoryUsedForTesting());
}

WR_TEST(testExternalBytesAreReported) {
    wr_test::DOMEnv env;
    wr::Runtime& runtime = env.runtime();
    RecordingAccount recording(runtime.heap().memory());
    runtime.setMemoryAccountForTesting(&recording);
    CHECK(env.eval("globalThis.kept = []; for (let i = 0; i < 100; i++) { kept.push(document.createElement('div')); }"
                   " kept = null; 'dropped'") == "dropped");
    runtime.context()->collectGarbage();
    runtime.context()->collectGarbage();
    CHECK(recording.added >= 100 * sizeof(wr::Element));
    CHECK(recording.net == 0);
    runtime.setMemoryAccountForTesting(nullptr);
}
