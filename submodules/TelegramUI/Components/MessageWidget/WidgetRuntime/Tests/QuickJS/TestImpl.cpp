#include "Tests/QuickJS/TestImpl.h"

#include <cctype>
#include <cstdio>

#include "Sources/Engine/QuickJS/Glue.h"
#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Sources/Engine/NeutralGlue.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/Errors.h"

namespace wr::testidl {

wr::Ref<TestSample> TestSample::construct(wr::Cx* ctx, wr::String label) {
    wr::Ref<TestSample> made = wr::create<TestSample>(ctx, kTestSample);
    made->setLabel(ctx, std::move(label));
    return made;
}

std::optional<wr::String> TestSample::label(wr::Cx* ctx) {
    if (m_label.isUndefined() || ctx->isNull(m_label.get(ctx))) {
        return std::nullopt;
    }
    return ctx->toString(m_label.get(ctx));
}

void TestSample::setLabel(wr::Cx* ctx, std::optional<wr::String> value) {
    m_label.set(*this, value ? wr::Value(ctx->string(*value)) : wr::Value(ctx->null()));
}

wr::String TestSample::text(wr::Cx* ctx) {
    return m_text.isUndefined() ? wr::String::fromUTF8(ctx, "") : ctx->toString(m_text.get(ctx));
}

void TestSample::setText(wr::Cx* ctx, wr::LegacyNullToEmptyString value) {
    m_text.set(*this, ctx->string(value));
}

TestBase* TestSample::find(wr::Cx* ctx, wr::String name, bool deep) {
    std::optional<wr::String> own = this->label(ctx);
    return (own && own->equals(ctx, name)) || deep ? this : nullptr;
}

void TestSample::add(wr::Cx* ctx, std::vector<std::variant<TestSample*, wr::String>> items) {
    m_count += uint32_t(items.size());
}

wr::String TestSample::primitiveKind(wr::Cx* ctx, std::variant<wr::String, wr::Unrestricted, bool> value) {
    if (const wr::String* s = std::get_if<wr::String>(&value)) {
        return wr::String::fromUTF8(ctx, "string:" + s->utf8());
    }
    if (const wr::Unrestricted* n = std::get_if<wr::Unrestricted>(&value)) {
        char buffer[32];
        std::snprintf(buffer, sizeof buffer, "number:%g", n->value);
        return wr::String::fromUTF8(ctx, buffer);
    }
    return wr::String::fromUTF8(ctx, std::get<bool>(value) ? "boolean:true" : "boolean:false");
}

wr::String TestSample::describe(wr::Cx* ctx, std::variant<wr::String, TestOptions> options) {
    std::string label = this->label(ctx).value_or(wr::String()).utf8();
    if (const wr::String* plain = std::get_if<wr::String>(&options)) {
        return wr::String::fromUTF8(ctx, plain->utf8() + ":" + label);
    }
    const TestOptions& o = std::get<TestOptions>(options);
    std::string out = o.prefix.utf8() + label;
    if (o.loud) {
        for (char& c : out) {
            c = char(std::toupper(static_cast<unsigned char>(c)));
        }
    }
    return wr::String::fromUTF8(ctx, out);
}

void TestSample::fail(wr::Cx* ctx, wr::String name) {
    throw wr::DOMError{"NotFoundError", "no " + name.utf8()};
}

void TestSample::dispose() {
    m_label.clear(*this);
    m_text.clear(*this);
}

wr::Ref<TestPairs> TestPairs::construct(wr::Cx* ctx) {
    return wr::create<TestPairs>(ctx, kTestPairs);
}

void TestPairs::append(wr::Cx*, wr::String key, int32_t value) {
    m_pairs.emplace_back(key.utf8(), value);
}

void TestPairs::removeFirst(wr::Cx*) {
    if (!m_pairs.empty()) {
        m_pairs.erase(m_pairs.begin());
    }
}

std::pair<wr::String, int32_t> TestPairs::iterationPair(wr::Cx* ctx, uint32_t index) {
    return {wr::String::fromUTF8(ctx, m_pairs[index].first), m_pairs[index].second};
}

wr::Ref<TestList> TestList::make(wr::Cx* ctx, uint32_t count) {
    wr::Ref<TestList> list = wr::create<TestList>(ctx, kTestList);
    for (uint32_t i = 0; i < count; i++) {
        wr::Ref<TestSample> sample = TestSample::construct(ctx, wr::String::fromUTF8(ctx, "item" + std::to_string(i)));
        wr::Held item;
        item.set(*list, wr::Value(sample->object(ctx)));
        list->m_items.push_back(item);
    }
    return list;
}

wr::Ref<TestList> TestList::makeInterrupting(wr::Cx* ctx, uint32_t count) {
    wr::Ref<TestList> list = make(ctx, count);
    list->m_interrupting = true;
    return list;
}

uint32_t TestList::length(wr::Cx* ctx) {
    if (m_interrupting && ctx->kind() != wr::EngineKind::QuickJS) {
        // A stop, as the runtime latches one: uncatchable from here on.
        wr::Runtime::from(ctx).stop(wr::StopReason::Internal);
        throw wr::Aborted{};
    }
    if (m_interrupting) {
        // What JS_ThrowInterrupted (quickjs.c) leaves pending when the runtime stops the widget.
        JS_ThrowInternalError(wr::qjs::raw(ctx), "interrupted");
        JSValue error = JS_GetException(wr::qjs::raw(ctx));
        JS_SetUncatchableError(wr::qjs::raw(ctx), error);
        JS_Throw(wr::qjs::raw(ctx), error);
        throw wr::Thrown{};
    }
    return uint32_t(m_items.size());
}

TestSample* TestList::item(wr::Cx* ctx, uint32_t index) {
    return index < m_items.size() ? m_items[index].as<TestSample>(this->heap()) : nullptr;
}

void TestList::trace(Tracer& t) const {
    for (const wr::Held& item : m_items) {
        item.mark(t);
    }
}

void TestList::dispose() {
    for (wr::Held& item : m_items) {
        item.clear(*this);
    }
}

wr::Ref<TestCallbacks> TestCallbacks::construct(wr::Cx* ctx) {
    return wr::create<TestCallbacks>(ctx, kTestCallbacks);
}

std::optional<wr::Callback> TestCallbacks::stored(wr::Cx* ctx) {
    if (m_stored.empty()) {
        return std::nullopt;
    }
    return wr::Callback(m_stored.get(ctx));
}

void TestCallbacks::setStored(wr::Cx* ctx, std::optional<wr::Callback> value) {
    m_stored.set(*this, value ? wr::Value(*value) : wr::Value(ctx->undefined()));
}

std::optional<wr::LegacyCallback> TestCallbacks::legacy(wr::Cx* ctx) {
    if (m_legacy.empty()) {
        return std::nullopt;
    }
    return wr::LegacyCallback(m_legacy.get(ctx));
}

void TestCallbacks::setLegacy(wr::Cx* ctx, std::optional<wr::LegacyCallback> value) {
    m_legacy.set(*this, value ? wr::Value(*value) : wr::Value(ctx->undefined()));
}

bool TestCallbacks::listenerIsFunction(wr::Cx* ctx) {
    return !m_listener.empty() && ctx->isFunction(m_listener.get(ctx));
}

wr::String TestCallbacks::invoke(wr::Cx* ctx, wr::Callback callback, wr::String value) {
    // A direct call: the fixture only needs to show that the converted value is the function that was passed.
    const wr::Local args[] = {ctx->string(value)};
    return ctx->toString(ctx->call(wr::Local(callback), ctx->undefined(), args));
}

wr::String TestCallbacks::handlerKind(wr::Cx* ctx, std::variant<wr::String, wr::Callback> handler) {
    if (std::holds_alternative<wr::Callback>(handler)) {
        return wr::String::fromUTF8(ctx, "function");
    }
    return wr::String::fromUTF8(ctx, "string:" + std::get<wr::String>(handler).utf8());
}

void TestCallbacks::listen(wr::Cx* ctx, wr::CallbackInterface listener) {
    m_listener.set(*this, listener);
}

wr::Value TestCallbacks::detailOf(wr::Cx* ctx, TestDetailInit init) {
    return init.detail;
}

void TestCallbacks::trace(Tracer& t) const {
    m_stored.mark(t);
    m_legacy.mark(t);
    m_listener.mark(t);
}

void TestCallbacks::dispose() {
    m_stored.clear(*this);
    m_legacy.clear(*this);
    m_listener.clear(*this);
}

static uint32_t s_nextSerial = 1;

TestTarget::TestTarget() : m_serial(s_nextSerial++) {}

wr::Ref<TestTarget> TestTarget::construct(wr::Cx* ctx) {
    return wr::create<TestTarget>(ctx, kTestTarget);
}

wr::String TestTarget::serial(wr::Cx* ctx) {
    return wr::String::fromUTF8(ctx, "s" + std::to_string(m_serial));
}

wr::String TestTarget::handlerTypes(wr::Cx* ctx) {
    std::string out;
    for (const Handler& h : m_handlers) {
        if (h.callback.empty()) {
            continue;
        }
        if (!out.empty()) {
            out += ",";
        }
        out += ctx->atomToString(h.type.id()).utf8();
    }
    return wr::String::fromUTF8(ctx, out);
}

wr::Value TestTarget::handler(wr::Cx* ctx, wr::AtomId type) {
    for (const Handler& h : m_handlers) {
        if (h.type.id() == type && !h.callback.empty()) {
            return h.callback.get(ctx);
        }
    }
    return ctx->null();
}

void TestTarget::setHandler(wr::Cx* ctx, wr::AtomId type, const wr::Local& value) {
    // [LegacyTreatNonObjectAsNull]: a non-object is null.
    wr::Value stored = ctx->isObject(value) ? wr::Value(value) : wr::Value(ctx->undefined());
    for (Handler& h : m_handlers) {
        if (h.type.id() == type) {
            h.callback.set(*this, stored);
            return;
        }
    }
    Handler h;
    h.type = ctx->atom(type);
    h.callback.set(*this, stored);
    m_handlers.push_back(std::move(h));
}

void TestTarget::trace(Tracer& t) const {
    for (const Handler& h : m_handlers) {
        h.callback.mark(t);
    }
}

void TestTarget::dispose() {
    for (Handler& h : m_handlers) {
        h.callback.clear(*this);
        h.type = wr::Atom();
    }
}

static wr::Local makeList(wr::Cx* ctx, const wr::Local&, std::span<const wr::Local> args, int) {
    uint32_t n = args.size() > 0 ? wr::va::convert<uint32_t>(ctx, args[0], wr::ArgInfo{"globalThis", "makeList", 0}) : 0;
    return TestList::make(ctx, n)->object(ctx);
}

static wr::Local makeInterruptingList(wr::Cx* ctx, const wr::Local&, std::span<const wr::Local> args, int) {
    uint32_t n = args.size() > 0 ? wr::va::convert<uint32_t>(ctx, args[0], wr::ArgInfo{"globalThis", "makeInterruptingList", 0}) : 0;
    return TestList::makeInterrupting(ctx, n)->object(ctx);
}

void installTestGlobals(wr::Cx* ctx) {
    ctx->setGlobal("makeList", ctx->newFunction(&makeList, "makeList", 1), false);
    ctx->setGlobal("makeInterruptingList", ctx->newFunction(&makeInterruptingList, "makeInterruptingList", 1), false);
}

void installTestGlobal(wr::Cx* ctx) {
    wr::createGlobal<TestGlobal>(ctx);
    ctx->installGlobalMembers(kTestGlobal);
}

} // namespace wr::testidl

namespace wr {

Value getEventHandler(wr::Cx* ctx, testidl::TestTarget& target, AtomId type) {
    return target.handler(ctx, type);
}

void setEventHandler(wr::Cx* ctx, testidl::TestTarget& target, AtomId type, const Local& value) {
    target.setHandler(ctx, type, value);
}

} // namespace wr
