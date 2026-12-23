// WebIDL pair iterators (`iterable<K, V>`, WebIDL §3.7.9, §3.7.10) on JSC, as QuickJSPairIterators.cpp makes them on
// QuickJS: entries, keys, values and forEach on the prototype, @@iterator the same function as entries, and an iterator
// prototype "<name> Iterator" inheriting %IteratorPrototype% with next. An iterator holds its target (through the
// realm's WeakMap: no root), its kind and an index; each next() reads the target's list afresh.
#include <cstdlib>
#include <string>

#include "Sources/Engine/JSC/JSCCx.h"
#include "Sources/Engine/JSC/JSCValues.h"
#include "Sources/Engine/ValueAPIGlue.h"
#include "Sources/Support/Errors.h"

namespace wr {

namespace {

enum class PairKind : int { Keys = 0, Values = 1, Entries = 2 };

struct PairIteratorState {
    JSValueRef target;
    uint16_t iface;
    PairKind kind;
    uint32_t index;
};

constexpr uint8_t kAll = PropertyFlags::Writable | PropertyFlags::Enumerable | PropertyFlags::Configurable;

Local pairMethod(Cx* ctx, const Local& thisArg, std::span<const Local>, int magic) {
    JSCCx& e = jsc::engine(ctx);
    const uint16_t iface = uint16_t(magic >> 2);
    // The brand check: the hook's thisAs throws a TypeError for anything that is not an instance.
    e.pairHooks(iface).length(ctx, thisArg);
    auto* state = static_cast<PairIteratorState*>(std::calloc(1, sizeof(PairIteratorState)));
    if (!state) {
        throw std::bad_alloc();
    }
    state->target = jsc::raw(thisArg);
    state->iface = iface;
    state->kind = PairKind(magic & 3);
    JSObjectRef iterator = JSObjectMake(e.context(), e.pairIteratorClass(iface), state);
    const Local made = e.local(iterator);
    JSObjectSetPrototype(e.context(), iterator, e.pairIteratorPrototype(iface));
    e.holdFor(iterator, state->target);
    return made;
}

Local pairForEach(Cx* ctx, const Local& thisArg, std::span<const Local> args, int magic) {
    JSCCx& e = jsc::engine(ctx);
    const uint16_t iface = uint16_t(magic);
    const PairIterationHooks& hooks = e.pairHooks(iface);
    const Local callback = args.size() > 0 ? args[0] : ctx->undefined();
    const Local self = args.size() > 1 ? args[1] : ctx->undefined();
    hooks.length(ctx, thisArg);
    if (!ctx->isFunction(callback)) {
        throw TypeError{"forEach: the callback is not a function."};
    }
    // WebIDL: the length is read again before every step.
    for (uint32_t i = 0; i < hooks.length(ctx, thisArg); i++) {
        Value key;
        Value value;
        hooks.pair(ctx, thisArg, i, &key, &value);
        const Local call[] = {Local(value), Local(key), thisArg};
        ctx->call(callback, self, call);
    }
    return ctx->undefined();
}

Local pairNext(Cx* ctx, const Local& thisArg, std::span<const Local>, int magic) {
    JSCCx& e = jsc::engine(ctx);
    const uint16_t iface = uint16_t(magic);
    JSValueRef self = jsc::raw(thisArg);
    auto* state = JSValueIsObjectOfClass(e.context(), self, e.pairIteratorClass(iface))
                      ? static_cast<PairIteratorState*>(JSObjectGetPrivate(jsc::object(self)))
                      : nullptr;
    if (!state || state->iface != iface) {
        throw TypeError{std::string("next: not a ") + e.table().interfaces[iface].name + " iterator."};
    }
    const PairIterationHooks& hooks = e.pairHooks(iface);
    const Local target = e.local(state->target);
    if (state->index >= hooks.length(ctx, target)) {
        return e.local(e.callRealm(JSCCx::Realm::IterResult, {jsc::undefinedRef(), JSValueMakeBoolean(e.context(), true)}));
    }
    Value key;
    Value value;
    hooks.pair(ctx, target, state->index, &key, &value);
    state->index++;
    JSValueRef result = nullptr;
    switch (state->kind) {
    case PairKind::Keys:
        result = jsc::raw(key);
        break;
    case PairKind::Values:
        result = jsc::raw(value);
        break;
    case PairKind::Entries: {
        const JSValueRef pair[2] = {jsc::raw(key), jsc::raw(value)};
        JSValueRef exception = nullptr;
        result = JSObjectMakeArray(e.context(), 2, pair, &exception);
        e.check(exception);
        break;
    }
    }
    return e.local(e.callRealm(JSCCx::Realm::IterResult, {result, JSValueMakeBoolean(e.context(), false)}));
}

} // namespace

void JSCCx::definePairIteration(const Local& prototype, uint16_t iface) {
    const Local entries = this->newFunction(&pairMethod, "entries", 0, (int(iface) << 2) | int(PairKind::Entries));
    this->defineData(prototype, "entries", entries, kAll);
    this->defineData(prototype, "keys", this->newFunction(&pairMethod, "keys", 0, (int(iface) << 2) | int(PairKind::Keys)), kAll);
    this->defineData(prototype, "values", this->newFunction(&pairMethod, "values", 0, (int(iface) << 2) | int(PairKind::Values)), kAll);
    this->defineData(prototype, "forEach", this->newFunction(&pairForEach, "forEach", 1, int(iface)), kAll);
    this->defineData(prototype, this->wellKnownSymbol(WellKnownSymbol::Iterator), entries, PropertyFlags::Writable | PropertyFlags::Configurable);
    const Local iteratorPrototype = this->newObjectWithPrototype(this->intrinsic(Intrinsic::IteratorPrototype));
    this->defineData(iteratorPrototype, "next", this->newFunction(&pairNext, "next", 0, int(iface)), kAll);
    this->defineToStringTag(iteratorPrototype, std::string(m_table->interfaces[iface].name) + " Iterator");
    m_pairIteratorPrototypes[iface] = Value(iteratorPrototype);
}

} // namespace wr
