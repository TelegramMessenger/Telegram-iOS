// WebIDL pair iterators (V5a plan, Task 5; WebIDL §3.7.9 "Iterable declarations" and §3.7.10 "Default iterator
// objects"): an interface with `iterable<K, V>` gets entries, keys, values and forEach, and @@iterator is entries. An
// iterator object holds its target, its kind and an index, and each next() reads the target's list afresh, so a change
// to the list during the iteration is seen as WebIDL's index-based iterator sees it.
#include "Sources/Engine/Atom.h"
#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Sources/Engine/QuickJS/QuickJSValues.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"

#include "Sources/Engine/QuickJS/Glue.h"
#include "Sources/Support/Errors.h"

namespace wr {

namespace {

enum class PairKind : int { Keys = 0, Values = 1, Entries = 2 };

struct PairIteratorState {
    JSValue target;
    uint16_t iface;
    PairKind kind;
    uint32_t index;
};

// The class is the object's own: these run only on objects of the runtime's pair iterator class, whose ids differ
// between runtimes.
void finalizePairIterator(JSRuntime* rt, JSValueConst value) {
    JSClassID classId = 0;
    auto* state = static_cast<PairIteratorState*>(JS_GetAnyOpaque(value, &classId));
    if (state) {
        JS_FreeValueRT(rt, state->target);
        js_free_rt(rt, state);
    }
}

void markPairIterator(JSRuntime* rt, JSValueConst value, JS_MarkFunc* mark) {
    JSClassID classId = 0;
    auto* state = static_cast<PairIteratorState*>(JS_GetAnyOpaque(value, &classId));
    if (state) {
        JS_MarkValue(rt, state->target, mark);
    }
}

/// { value, done }, built with data properties so a widget's Object.prototype setters see nothing.
JSValue iteratorResult(Cx* ctx, JSValue value, bool done) {
    Value result = qjs::adopt(ctx, JS_NewObject(wr::qjs::raw(ctx)));
    if (JS_IsException(qjs::raw(result))) {
        JS_FreeValue(wr::qjs::raw(ctx), value);
        throw Thrown{};
    }
    if (JS_DefinePropertyValueStr(wr::qjs::raw(ctx), qjs::raw(result), "value", value, JS_PROP_C_W_E) < 0 ||
        JS_DefinePropertyValueStr(wr::qjs::raw(ctx), qjs::raw(result), "done", JS_NewBool(wr::qjs::raw(ctx), done), JS_PROP_C_W_E) < 0) {
        throw Thrown{};
    }
    return qjs::release(result);
}

} // namespace

void registerPairIteratorClass(JSRuntime* rt, JSClassID& id) {
    id = 0;
    JS_NewClassID(rt, &id);
    JSClassDef def{};
    def.class_name = "Iterator";
    def.finalizer = &finalizePairIterator;
    def.gc_mark = &markPairIterator;
    if (JS_NewClass(rt, id, &def) < 0) {
        throw std::bad_alloc();
    }
}

void QuickJSCx::definePairIteration(uint16_t iface, JSValueConst proto) {
    Cx* ctx = this;
    const InterfaceInfo& info = m_table->interfaces[iface];
    auto method = [&](const char* name, int length, JSCFunctionMagic* fn, int magic) {
        return checked(ctx, JS_NewCFunctionMagic(wr::qjs::raw(ctx), fn, name, length, JS_CFUNC_generic_magic, magic));
    };
    Value entries = qjs::adopt(ctx, method("entries", 0, &QuickJSCx::pairIteratorMethod, (int(iface) << 2) | int(PairKind::Entries)));
    check(ctx, JS_DefinePropertyValueStr(wr::qjs::raw(ctx), proto, "entries", JS_DupValue(wr::qjs::raw(ctx), qjs::raw(entries)), JS_PROP_C_W_E));
    check(ctx, JS_DefinePropertyValueStr(wr::qjs::raw(ctx), proto, "keys", method("keys", 0, &QuickJSCx::pairIteratorMethod, (int(iface) << 2) | int(PairKind::Keys)), JS_PROP_C_W_E));
    check(ctx, JS_DefinePropertyValueStr(wr::qjs::raw(ctx), proto, "values", method("values", 0, &QuickJSCx::pairIteratorMethod, (int(iface) << 2) | int(PairKind::Values)), JS_PROP_C_W_E));
    check(ctx, JS_DefinePropertyValueStr(wr::qjs::raw(ctx), proto, "forEach", method("forEach", 1, &QuickJSCx::pairForEach, iface), JS_PROP_C_W_E));
    check(ctx, JS_DefinePropertyValue(wr::qjs::raw(ctx), proto, m_iterator, qjs::release(entries), JS_PROP_WRITABLE | JS_PROP_CONFIGURABLE));
    // The interface's iterator prototype.
    Value iteratorProto = qjs::adopt(ctx, checked(ctx, JS_NewObjectProto(wr::qjs::raw(ctx), m_iteratorPrototype)));
    check(ctx, JS_DefinePropertyValueStr(wr::qjs::raw(ctx), qjs::raw(iteratorProto), "next", method("next", 0, &QuickJSCx::pairIteratorNext, iface), JS_PROP_C_W_E));
    const std::string tag = std::string(info.name) + " Iterator";
    check(ctx, JS_DefinePropertyValue(wr::qjs::raw(ctx), qjs::raw(iteratorProto), m_toStringTag, JS_NewString(wr::qjs::raw(ctx), tag.c_str()), JS_PROP_CONFIGURABLE));
    JS_FreeValue(wr::qjs::raw(ctx), m_pairIteratorPrototypes[iface]);
    m_pairIteratorPrototypes[iface] = qjs::release(iteratorProto);
}

JSValue QuickJSCx::pairIteratorMethod(JSContext* jsctx, JSValueConst thisVal, int, JSValueConst*, int magic) { [[maybe_unused]] Cx* ctx = qjs::cx(jsctx);
    return wr::glue(ctx, [&]() -> JSValue {
        QuickJSCx& runtime = qjs::engine(ctx);
        const uint16_t iface = uint16_t(magic >> 2);
        // The brand check: the adapter's thisAs throws a TypeError for anything that is not an instance.
        runtime.pairLength(iface, thisVal);
        Value iterator = qjs::adopt(ctx, checked(ctx, JS_NewObjectProtoClass(wr::qjs::raw(ctx), runtime.m_pairIteratorPrototypes[iface], runtime.m_pairIteratorClass)));
        auto* state = static_cast<PairIteratorState*>(js_mallocz(wr::qjs::raw(ctx), sizeof(PairIteratorState)));
        if (!state) {
            throw Thrown{};
        }
        state->target = JS_DupValue(wr::qjs::raw(ctx), thisVal);
        state->iface = iface;
        state->kind = PairKind(magic & 3);
        state->index = 0;
        JS_SetOpaque(qjs::raw(iterator), state);
        return qjs::release(iterator);
    });
}

JSValue QuickJSCx::pairForEach(JSContext* jsctx, JSValueConst thisVal, int argc, JSValueConst* argv, int magic) { [[maybe_unused]] Cx* ctx = qjs::cx(jsctx);
    return wr::glue(ctx, [&]() -> JSValue {
        QuickJSCx& runtime = qjs::engine(ctx);
        JSValueConst callback = argc > 0 ? argv[0] : JS_UNDEFINED;
        JSValueConst thisArg = argc > 1 ? argv[1] : JS_UNDEFINED;
        runtime.pairLength(uint16_t(magic), thisVal);
        if (!JS_IsFunction(wr::qjs::raw(ctx), callback)) {
            throw TypeError{"forEach: the callback is not a function."};
        }
        // WebIDL: the length is read again before every step.
        for (uint32_t i = 0; i < runtime.pairLength(uint16_t(magic), thisVal); i++) {
            JSValue key = JS_UNDEFINED, value = JS_UNDEFINED;
            runtime.pairAt(uint16_t(magic), thisVal, i, &key, &value);
            Value k = qjs::adopt(ctx, key), v = qjs::adopt(ctx, value);
            JSValueConst args[] = {qjs::raw(v), qjs::raw(k), thisVal};
            Value result = qjs::adopt(ctx, JS_Call(wr::qjs::raw(ctx), callback, thisArg, 3, args));
            if (JS_IsException(qjs::raw(result))) {
                throw Thrown{};
            }
        }
        return JS_UNDEFINED;
    });
}

JSValue QuickJSCx::pairIteratorNext(JSContext* jsctx, JSValueConst thisVal, int, JSValueConst*, int magic) { [[maybe_unused]] Cx* ctx = qjs::cx(jsctx);
    return wr::glue(ctx, [&]() -> JSValue {
        QuickJSCx& runtime = qjs::engine(ctx);
        auto* state = static_cast<PairIteratorState*>(JS_GetOpaque(thisVal, runtime.m_pairIteratorClass));
        if (!state || state->iface != uint16_t(magic)) {
            throw TypeError{std::string("next: not a ") + runtime.m_table->interfaces[magic].name + " iterator."};
        }
        // Keep the target alive across the adapters, whatever they run.
        Value target = qjs::dup(ctx, state->target);
        if (state->index >= runtime.pairLength(uint16_t(magic), qjs::raw(target))) {
            return iteratorResult(ctx, JS_UNDEFINED, true);
        }
        JSValue key = JS_UNDEFINED, value = JS_UNDEFINED;
        runtime.pairAt(uint16_t(magic), qjs::raw(target), state->index, &key, &value);
        state->index++;
        switch (state->kind) {
        case PairKind::Keys:
            JS_FreeValue(wr::qjs::raw(ctx), value);
            return iteratorResult(ctx, key, false);
        case PairKind::Values:
            JS_FreeValue(wr::qjs::raw(ctx), key);
            return iteratorResult(ctx, value, false);
        case PairKind::Entries: {
            Value k = qjs::adopt(ctx, key), v = qjs::adopt(ctx, value);
            Value pair = qjs::adopt(ctx, checked(ctx, JS_NewArray(wr::qjs::raw(ctx))));
            check(ctx, JS_DefinePropertyValueUint32(wr::qjs::raw(ctx), qjs::raw(pair), 0, qjs::release(k), JS_PROP_C_W_E));
            check(ctx, JS_DefinePropertyValueUint32(wr::qjs::raw(ctx), qjs::raw(pair), 1, qjs::release(v), JS_PROP_C_W_E));
            return iteratorResult(ctx, qjs::release(pair), false);
        }
        }
        return iteratorResult(ctx, JS_UNDEFINED, true);
    });
}

void QuickJSCx::definePairIteration(const Local& prototype, uint16_t iface) {
    this->definePairIteration(iface, qjs::raw(prototype));
}

uint32_t QuickJSCx::pairLength(uint16_t iface, JSValueConst target) {
    if (m_glue == Glue::ValueAPI) {
        const Local own = qjs::dup(this, target);
        return m_table->valueAPI->interfaces[iface].pairIteration->length(this, own);
    }
    return m_table->quickjs->interfaces[iface].pairIteration->length(this, target);
}

void QuickJSCx::pairAt(uint16_t iface, JSValueConst target, uint32_t index, JSValue* key, JSValue* value) {
    if (m_glue == Glue::ValueAPI) {
        const Local own = qjs::dup(this, target);
        Value k;
        Value v;
        m_table->valueAPI->interfaces[iface].pairIteration->pair(this, own, index, &k, &v);
        *key = qjs::newRef(k);
        *value = qjs::newRef(v);
        return;
    }
    m_table->quickjs->interfaces[iface].pairIteration->pair(this, target, index, key, value);
}

} // namespace wr
