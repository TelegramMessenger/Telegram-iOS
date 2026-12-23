// The QuickJS backend's heap and tracer, and the conversions between QuickJS values and ValueBits.
#pragma once

#include <cstring>

#include "quickjs.h"
#include "Sources/Engine/Heap.h"
#include "Sources/Engine/QuickJS/QuickJSMemory.h"
#include "Sources/Engine/Tracer.h"

namespace wr {

namespace qjs {

static_assert(sizeof(JSValue) == sizeof(ValueBits), "a JSValue is a union and a 64-bit tag");

/// The tag is stored XOR JS_TAG_UNDEFINED, so that undefined is all zero (ValueBits's "no value").
inline ValueBits bits(JSValueConst v) {
    ValueBits b;
    std::memcpy(&b, &v, sizeof b);
    b.word[1] ^= uint64_t(int64_t(JS_TAG_UNDEFINED));
    return b;
}
inline JSValue value(const ValueBits& b) {
    ValueBits c = b;
    c.word[1] ^= uint64_t(int64_t(JS_TAG_UNDEFINED));
    JSValue v;
    std::memcpy(&v, &c, sizeof v);
    return v;
}

} // namespace qjs

class QuickJSHeap final : public Heap {
public:
    explicit QuickJSHeap(JSRuntime* rt) : m_rt(rt), m_memory(rt) {}
    MemoryAccount& memory() override { return m_memoryForTesting ? *m_memoryForTesting : m_memory; }
    void setMemoryForTesting(MemoryAccount* account) override { m_memoryForTesting = account; }
    PlatformObject* payloadOf(const ValueBits& bits) const override;
    void adoptEdge(PlatformObject&, const ValueBits&) override {}
    void releaseEdge(PlatformObject&, const ValueBits& bits) override { JS_FreeValueRT(m_rt, qjs::value(bits)); }
    void retain(const ValueBits& bits) override { JS_DupValueRT(m_rt, qjs::value(bits)); }
    void release(const ValueBits& bits) override { JS_FreeValueRT(m_rt, qjs::value(bits)); }
    // A Local is a counted reference, as a root is.
    void retainLocal(const ValueBits& bits) override { JS_DupValueRT(m_rt, qjs::value(bits)); }
    void releaseLocal(const ValueBits& bits) override { JS_FreeValueRT(m_rt, qjs::value(bits)); }
    void rootLocal(const ValueBits&) override {}
    void unrootToLocal(const ValueBits&) override {}
    JSRuntime* runtime() const { return m_rt; }

private:
    JSRuntime* m_rt;
    QuickJSMemoryAccount m_memory;
    MemoryAccount* m_memoryForTesting = nullptr;
};

/// QuickJS's gc_mark callback as a Tracer.
class QuickJSTracer final : public Tracer {
public:
    QuickJSTracer(JSRuntime* rt, JS_MarkFunc* markFunc) : m_rt(rt), m_markFunc(markFunc) {}
    void mark(const ValueBits& bits) override { JS_MarkValue(m_rt, qjs::value(bits), m_markFunc); }

private:
    JSRuntime* m_rt;
    JS_MarkFunc* m_markFunc;
};

namespace qjs {

inline JSRuntime* rawRuntime(Heap& heap) { return static_cast<QuickJSHeap&>(heap).runtime(); }
/// The heap of a QuickJS runtime a QuickJSCx made (its opaque is the QuickJSCx).
Heap& heapOf(JSRuntime* rt);
/// Reports a raw QuickJS value (code still on QuickJS).
inline void mark(Tracer& tracer, JSValueConst v) { tracer.mark(bits(v)); }

} // namespace qjs
} // namespace wr
