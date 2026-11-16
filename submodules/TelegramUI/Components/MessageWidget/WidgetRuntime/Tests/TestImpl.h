// The test IDL's implementations (Tests/IDL/test.webidl).
#pragma once

#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include <optional>
#include <string>
#include <variant>
#include <vector>

#include "Generated/TestBindings.h"

namespace wr::testidl {

class TestBase : public wr::PlatformObject {
public:
    wr::String baseName(wr::Cx* ctx) { return wr::String::fromUTF8(ctx, "base"); }
};

class TestSample : public TestBase {
public:
    static wr::Ref<TestSample> construct(wr::Cx* ctx, wr::String label);
    uint32_t count(wr::Cx*) { return m_count; }
    std::optional<wr::String> label(wr::Cx* ctx);
    void setLabel(wr::Cx* ctx, std::optional<wr::String> value);
    wr::String text(wr::Cx* ctx);
    void setText(wr::Cx* ctx, wr::LegacyNullToEmptyString value);
    TestBase* find(wr::Cx* ctx, wr::String name, bool deep);
    void add(wr::Cx* ctx, std::vector<std::variant<TestSample*, wr::String>> items);
    wr::String describe(wr::Cx* ctx, std::variant<wr::String, TestOptions> options);
    void fail(wr::Cx* ctx, wr::String name);
    /// Which alternative of (DOMString or unrestricted double or boolean) the value converted to, and its value.
    wr::String primitiveKind(wr::Cx* ctx, std::variant<wr::String, wr::Unrestricted, bool> value);
    static double half(wr::Cx* ctx, wr::Unrestricted x) { return x.value / 2.0; }
    void dispose(JSRuntime* rt) override;

private:
    uint32_t m_count = 0;
    wr::Held m_label{JS_NULL};
    wr::Held m_text;
};

class TestList : public wr::PlatformObject {
public:
    static wr::Ref<TestList> make(wr::Cx* ctx, uint32_t count);
    /// A list whose length stops the widget as a stop does: an uncatchable "interrupted" error.
    static wr::Ref<TestList> makeInterrupting(wr::Cx* ctx, uint32_t count);
    uint32_t length(wr::Cx* ctx);
    TestSample* item(wr::Cx* ctx, uint32_t index);
    JSValue indexedValue(wr::Cx* ctx, uint32_t index) { return JS_DupValue(wr::qjs::raw(ctx), m_items[index].value); }
    void trace(JSRuntime* rt, JS_MarkFunc* mark) const override;
    void dispose(JSRuntime* rt) override;

private:
    std::vector<wr::Held> m_items;
    bool m_interrupting = false;
};

class TestPairs : public wr::PlatformObject {
public:
    static wr::Ref<TestPairs> construct(wr::Cx* ctx);
    void append(wr::Cx* ctx, wr::String key, int32_t value);
    void removeFirst(wr::Cx*);
    uint32_t iterationLength(wr::Cx*) const { return uint32_t(m_pairs.size()); }
    std::pair<wr::String, int32_t> iterationPair(wr::Cx* ctx, uint32_t index);

private:
    std::vector<std::pair<std::string, int32_t>> m_pairs;
};

class TestCallbacks : public wr::PlatformObject {
public:
    static wr::Ref<TestCallbacks> construct(wr::Cx* ctx);
    std::optional<wr::Callback> stored(wr::Cx* ctx);
    void setStored(wr::Cx* ctx, std::optional<wr::Callback> value);
    std::optional<wr::LegacyCallback> legacy(wr::Cx* ctx);
    void setLegacy(wr::Cx* ctx, std::optional<wr::LegacyCallback> value);
    bool listenerIsFunction(wr::Cx* ctx);
    wr::String invoke(wr::Cx* ctx, wr::Callback callback, wr::String value);
    wr::String handlerKind(wr::Cx* ctx, std::variant<wr::String, wr::Callback> handler);
    void listen(wr::Cx* ctx, wr::CallbackInterface listener);
    wr::Value detailOf(wr::Cx* ctx, TestDetailInit init);
    void trace(JSRuntime* rt, JS_MarkFunc* mark) const override;
    void dispose(JSRuntime* rt) override;

private:
    wr::HeldCallback m_stored;
    wr::HeldCallback m_legacy;
    wr::HeldCallback m_listener;
};

class TestTarget : public wr::PlatformObject {
public:
    TestTarget();
    static wr::Ref<TestTarget> construct(wr::Cx* ctx);
    wr::String serial(wr::Cx* ctx);
    wr::String stamp(wr::Cx* ctx) { return wr::String::fromUTF8(ctx, "stamped"); }
    wr::String handlerTypes(wr::Cx* ctx);
    /// The fixture's event handler storage (Task 12 makes the real one): [LegacyTreatNonObjectAsNull], by type.
    JSValue handler(wr::Cx* ctx, JSAtom type);
    void setHandler(wr::Cx* ctx, JSAtom type, JSValueConst value);
    void trace(JSRuntime* rt, JS_MarkFunc* mark) const override;
    void dispose(JSRuntime* rt) override;

private:
    struct Handler {
        wr::HeldAtom type;
        wr::HeldCallback callback;
    };
    std::vector<Handler> m_handlers;
    uint32_t m_serial;
};

class TestGlobal : public TestTarget {
public:
    ~TestGlobal() override { s_destroyed++; }
    TestGlobal* window(wr::Cx*) { return this; }
    TestGlobal* self(wr::Cx*) { return this; }
    uint32_t ticks(wr::Cx*) { return m_ticks; }
    uint32_t tick(wr::Cx*) { return ++m_ticks; }
    static int destroyed() { return s_destroyed; }

private:
    uint32_t m_ticks = 0;
    static inline int s_destroyed = 0;
};

class TestHidden : public wr::PlatformObject {};

/// Defines `makeList(n)` and `makeInterruptingList(n)` on the global.
void installTestGlobals(wr::Cx* ctx);
/// Makes the global a TestGlobal (wr::createGlobal) and installs its members (Runtime::installGlobalMembers).
void installTestGlobal(wr::Cx* ctx);

} // namespace wr::testidl

// The event handler hooks generated glue calls for the fixture's TestTarget (Task 12 declares the EventTarget& ones).
namespace wr {
JSValue getEventHandler(wr::Cx* ctx, testidl::TestTarget& target, JSAtom type);
void setEventHandler(wr::Cx* ctx, testidl::TestTarget& target, JSAtom type, JSValueConst value);
} // namespace wr
