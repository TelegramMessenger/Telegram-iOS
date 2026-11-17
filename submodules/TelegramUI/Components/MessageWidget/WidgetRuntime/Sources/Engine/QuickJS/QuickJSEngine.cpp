// The QuickJS backend's engine: the runtime and context a widget runs in, made and torn down here, and the hooks that
// tie it to the widget's Runtime (Sources/Engine/Hooks.h). Moved from Runtime.cpp (M1 plan Task 8).
#include "Sources/Engine/QuickJS/QuickJSCx.h"

#include <cstring>
#include <stdexcept>
#include <string>

#include "Sources/Engine/Engines.h"
#include "Sources/Engine/QuickJS/Glue.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/Errors.h"
#include "Sources/Support/PlatformObject.h"
#include "Sources/Engine/QuickJS/QuickJSValues.h"
#include "Sources/Engine/Atom.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"

namespace wr {

void registerPairIteratorClass(JSRuntime* rt, JSClassID& id);

std::unique_ptr<Cx> createQuickJSContext(Runtime& runtime, const EngineOptions& options, EngineHooks& hooks) {
    return QuickJSCx::create(runtime, options, hooks);
}

JSClassID qjs::classIdFor(Cx* ctx, uint16_t iface) {
    return qjs::engine(ctx).classId(iface);
}

void qjs::attachPayload(Cx* ctx, JSValue object, PlatformObject* payload) {
    JS_SetOpaque(object, payload);
    payload->attach(bits(object), ctx->heap(), uint16_t(engine(ctx).interfaceOf(object)));
}

PlatformObject* qjs::payloadOfKnown(JSValueConst v) {
    JSClassID id;
    return static_cast<PlatformObject*>(JS_GetAnyOpaque(v, &id));
}

PlatformObject* qjs::payloadOf(Cx* ctx, JSValueConst v) {
    return engine(ctx).interfaceOf(v) >= 0 ? qjs::payloadOfKnown(v) : nullptr;
}

PlatformObject* qjs::payloadImplementing(Cx* ctx, JSValueConst v, uint16_t iface) {
    int index = engine(ctx).interfaceOf(v);
    return index >= 0 && ctx->runtime().implementsInterface(index, iface) ? qjs::payloadOfKnown(v) : nullptr;
}

bool qjs::isPlatformObject(Cx* ctx, JSValueConst v) {
    return engine(ctx).interfaceOf(v) >= 0;
}

QuickJSCx::QuickJSCx(Runtime& runtime, const EngineOptions& options, EngineHooks& hooks)
    : Cx(runtime), m_hooks(hooks), m_table(options.interfaces) {}

std::unique_ptr<QuickJSCx> QuickJSCx::create(Runtime& runtime, const EngineOptions& options, EngineHooks& hooks) {
    // A table with no interfaces (a runtime without the DOM, G4) needs no glue: every use of it is per interface.
    const bool valueAPI = options.glue == Glue::ValueAPI;
    if (!options.interfaces || (options.interfaces->count > 0 && (valueAPI ? !options.interfaces->valueAPI : !options.interfaces->quickjs))) {
        throw std::invalid_argument("QuickJS needs an interface table with the glue it is asked to run");
    }
    std::unique_ptr<QuickJSCx> e(new QuickJSCx(runtime, options, hooks));
    e->m_glue = options.glue;
    e->m_rt = JS_NewRuntime();
    if (!e->m_rt) {
        throw std::bad_alloc();
    }
    JS_SetRuntimeOpaque(e->m_rt, e.get());
    e->m_heap = std::make_unique<QuickJSHeap>(e->m_rt);
    e->setHeap(*e->m_heap);
    JS_SetMemoryLimit(e->m_rt, options.memoryLimitBytes);
    // An allocation refused at that limit latches the stop (quickjs-ng change 9).
    JS_SetMemoryLimitFunc(e->m_rt, &QuickJSCx::memoryLimitRefused, e.get());
    JS_SetMaxStackSize(e->m_rt, options.maxStackBytes);
    JS_SetHostAutoInitFunc(e->m_rt, &QuickJSCx::hostAutoInit);
    JS_SetClassProtoInitFunc(e->m_rt, &QuickJSCx::classProtoInit);
    // The latch, the slice's clocks and its layout-query time: every interrupt QuickJS makes asks (as upstream's
    // quickjs_context.cpp).
    JS_SetInterruptHandler(e->m_rt, &QuickJSCx::interrupt, e.get());
    // Date.now() and new Date() read the host's wall clock (quickjs-ng change 7).
    JS_SetWallClockFunc(e->m_rt, &QuickJSCx::wallClock, e.get());
    // No module loader: every import fails, before QuickJS's lookup among the loaded modules (refuseModule).
    JS_SetModuleLoaderFunc(e->m_rt, &QuickJSCx::refuseModule, nullptr, e.get());
    // HostPromiseRejectionTracker: the hooks' (EngineHooks::promiseRejection).
    JS_SetHostPromiseRejectionTracker(e->m_rt, &QuickJSCx::trackRejection, e.get());

    const InterfaceTable& table = *e->m_table;
    for (uint16_t i = 0; i < table.count; i++) {
        JSClassID id = 0;
        JS_NewClassID(e->m_rt, &id);
        if (i == 0) {
            e->m_firstClassId = id;
        } else if (id != e->m_firstClassId + i) {
            throw std::logic_error("class ids are not contiguous");
        }
        JSClassDef def{};
        def.class_name = table.interfaces[i].name;
        def.finalizer = &qjs::finalizePlatformObject;
        def.gc_mark = &qjs::tracePlatformObject;
        if (valueAPI) {
            const ExoticHooks* hooks = table.valueAPI->interfaces[i].exotic;
            def.exotic = hooks ? const_cast<JSClassExoticMethods*>(valueAPIExotic(hooks->kind)) : nullptr;
        } else {
            def.exotic = const_cast<JSClassExoticMethods*>(table.quickjs->interfaces[i].exotic);
        }
        if (JS_NewClass(e->m_rt, id, &def) < 0) {
            throw std::bad_alloc();
        }
    }
    e->m_prototypes.assign(table.count, JS_UNDEFINED);
    e->m_interfaceObjects.assign(table.count, JS_UNDEFINED);
    e->m_pairIteratorPrototypes.assign(table.count, JS_UNDEFINED);
    registerPairIteratorClass(e->m_rt, e->m_pairIteratorClass);

    if (table.count >= 0x8000) {
        throw std::logic_error("too many interfaces");
    }
    // WebIDL [Global] (quickjs-ng change 6): the global object is an instance of that interface's class, so it can
    // carry the payload (attachGlobalPayload) and pass brand checks. It must be set before the context exists.
    uint32_t memberTotal = 0;
    e->m_hasUnforgeable.assign(table.count, false);
    for (uint16_t i = 0; i < table.count; i++) {
        const InterfaceInfo& info = table.interfaces[i];
        if (info.isGlobal) {
            if (e->m_globalInterface >= 0) {
                throw std::logic_error("the table has two [Global] interfaces");
            }
            e->m_globalInterface = i;
        }
        e->m_memberBase.push_back(memberTotal);
        memberTotal += info.memberCount;
        bool own = false;
        for (uint16_t m = 0; m < info.memberCount; m++) {
            own = own || info.members[m].unforgeable;
        }
        // Parents come first in the table (the generator orders them so), so a parent's answer is already known.
        if (info.parent >= int(i)) {
            throw std::logic_error("an interface comes before its parent in the table");
        }
        e->m_hasUnforgeable[i] = own || (info.parent >= 0 && e->m_hasUnforgeable[info.parent]);
    }
    e->m_memberFunctions.assign(size_t(memberTotal) * 2, JS_UNDEFINED);
    if (e->m_globalInterface >= 0) {
        JS_SetGlobalObjectClass(e->m_rt, e->classId(uint16_t(e->m_globalInterface)));
    }

    if (valueAPI) {
        e->m_materializer = std::make_unique<Materializer>(e.get(), table);
    }
    e->m_ctx = JS_NewContext(e->m_rt);
    if (!e->m_ctx) {
        throw std::bad_alloc();
    }
    JS_SetContextOpaque(e->m_ctx, e.get());
    Cx* ctx = e.get();
    JSContext* c = e->m_ctx;
    JS_SetRandomSeed(c, options.randomSeed);
    e->m_message = JS_NewAtom(c, "message");

    Value global = qjs::adopt(ctx, JS_GetGlobalObject(c));
    {
        Value symbol = qjs::adopt(ctx, checked(ctx, JS_GetPropertyStr(c, qjs::raw(global), "Symbol")));
        auto wellKnown = [&](const char* name) {
            Value s = qjs::adopt(ctx, checked(ctx, JS_GetPropertyStr(c, qjs::raw(symbol), name)));
            return JS_ValueToAtom(c, qjs::raw(s));
        };
        e->m_toStringTag = wellKnown("toStringTag");
        e->m_iterator = wellKnown("iterator");
        e->m_unscopables = wellKnown("unscopables");
        Value array = qjs::adopt(ctx, checked(ctx, JS_GetPropertyStr(c, qjs::raw(global), "Array")));
        Value arrayProto = qjs::adopt(ctx, checked(ctx, JS_GetPropertyStr(c, qjs::raw(array), "prototype")));
        e->m_arrayValues = checked(ctx, JS_GetPropertyStr(c, qjs::raw(arrayProto), "values"));
        e->m_arrayKeys = checked(ctx, JS_GetPropertyStr(c, qjs::raw(arrayProto), "keys"));
        e->m_arrayEntries = checked(ctx, JS_GetPropertyStr(c, qjs::raw(arrayProto), "entries"));
        e->m_arrayForEach = checked(ctx, JS_GetPropertyStr(c, qjs::raw(arrayProto), "forEach"));
        // %IteratorPrototype%: the prototype of %ArrayIteratorPrototype%.
        Value empty = qjs::adopt(ctx, checked(ctx, JS_NewArray(c)));
        Value arrayIterator = qjs::adopt(ctx, checked(ctx, JS_Call(c, e->m_arrayValues, qjs::raw(empty), 0, nullptr)));
        Value arrayIteratorProto = qjs::adopt(ctx, checked(ctx, JS_GetPrototype(c, qjs::raw(arrayIterator))));
        e->m_iteratorPrototype = checked(ctx, JS_GetPrototype(c, qjs::raw(arrayIteratorProto)));

        e->m_plainClass = JS_GetClassID(qjs::raw(qjs::adopt(ctx, checked(ctx, JS_NewObject(c)))));
        using I = Intrinsic;
        e->m_intrinsics.fill(JS_UNDEFINED);
        auto prototypeOf = [&](const char* name, I constructor) {
            Value constructorValue = qjs::adopt(ctx, checked(ctx, JS_GetPropertyStr(c, qjs::raw(global), name)));
            if (constructor != I::Count) {
                e->m_intrinsics[size_t(constructor)] = JS_DupValue(c, qjs::raw(constructorValue));
            }
            return qjs::adopt(ctx, checked(ctx, JS_GetPropertyStr(c, qjs::raw(constructorValue), "prototype")));
        };
        auto take = [&](I which, JSValueConst object, const char* name) {
            e->m_intrinsics[size_t(which)] = checked(ctx, JS_GetPropertyStr(c, object, name));
        };
        auto takeGetter = [&](I which, JSValueConst proto, const char* name) {
            JSAtom atom = JS_NewAtom(c, name);
            JSPropertyDescriptor descriptor;
            const int own = JS_GetOwnProperty(c, &descriptor, proto, atom);
            JS_FreeAtom(c, atom);
            check(ctx, own);
            if (!own) {
                throw std::logic_error(std::string("the engine has no accessor DataView.prototype.") + name);
            }
            JS_FreeValue(c, descriptor.value);
            JS_FreeValue(c, descriptor.setter);
            e->m_intrinsics[size_t(which)] = descriptor.getter;
        };
        e->m_intrinsics[size_t(I::ArrayValues)] = JS_DupValue(c, e->m_arrayValues);
        e->m_intrinsics[size_t(I::ArrayKeys)] = JS_DupValue(c, e->m_arrayKeys);
        e->m_intrinsics[size_t(I::ArrayEntries)] = JS_DupValue(c, e->m_arrayEntries);
        e->m_intrinsics[size_t(I::ArrayForEach)] = JS_DupValue(c, e->m_arrayForEach);
        e->m_intrinsics[size_t(I::IteratorPrototype)] = JS_DupValue(c, e->m_iteratorPrototype);
        {
            Value plain = qjs::adopt(ctx, checked(ctx, JS_NewObject(c)));
            e->m_intrinsics[size_t(I::ObjectPrototype)] = checked(ctx, JS_GetPrototype(c, qjs::raw(plain)));
        }
        Value dataViewProto = prototypeOf("DataView", I::Count);
        takeGetter(I::DataViewBuffer, qjs::raw(dataViewProto), "buffer");
        takeGetter(I::DataViewByteOffset, qjs::raw(dataViewProto), "byteOffset");
        takeGetter(I::DataViewByteLength, qjs::raw(dataViewProto), "byteLength");
        // A collection's iterator `next`: the prototype of an iterator made from an empty one.
        auto takeIteratorNext = [&](I which, I constructor, I method) {
            JSValueConst undefined = JS_UNDEFINED;
            Value emptyCollection = qjs::adopt(ctx, checked(ctx, JS_CallConstructor(c, e->m_intrinsics[size_t(constructor)], 1, &undefined)));
            Value iterator = qjs::adopt(ctx, checked(ctx, JS_Call(c, e->m_intrinsics[size_t(method)], qjs::raw(emptyCollection), 0, nullptr)));
            Value iteratorProto = qjs::adopt(ctx, checked(ctx, JS_GetPrototype(c, qjs::raw(iterator))));
            take(which, qjs::raw(iteratorProto), "next");
        };
        Value mapProto = prototypeOf("Map", I::MapConstructor);
        take(I::MapEntries, qjs::raw(mapProto), "entries");
        take(I::MapSet, qjs::raw(mapProto), "set");
        takeIteratorNext(I::MapIteratorNext, I::MapConstructor, I::MapEntries);
        Value setProto = prototypeOf("Set", I::SetConstructor);
        take(I::SetValues, qjs::raw(setProto), "values");
        take(I::SetAdd, qjs::raw(setProto), "add");
        takeIteratorNext(I::SetIteratorNext, I::SetConstructor, I::SetValues);
        take(I::NumberValueOf, qjs::raw(prototypeOf("Number", I::Count)), "valueOf");
        take(I::BigIntValueOf, qjs::raw(prototypeOf("BigInt", I::Count)), "valueOf");
        take(I::DateGetTime, qjs::raw(prototypeOf("Date", I::Count)), "getTime");
    }
    for (uint16_t i = 0; i < table.reflectedCount; i++) {
    }
    // One auto-init entry per exposed interface (quickjs-ng change 3): nothing is built until a script uses it.
    for (uint16_t i = 0; i < table.count; i++) {
        if (!table.interfaces[i].exposed) {
            continue;
        }
        JSAtom name = JS_NewAtom(c, table.interfaces[i].name);
        int status = JS_DefineHostAutoInitProperty(c, qjs::raw(global), name, reinterpret_cast<void*>(uintptr_t(i) + 1), JS_PROP_WRITABLE | JS_PROP_CONFIGURABLE);
        JS_FreeAtom(c, name);
        check(ctx, status);
    }
    return e;
}

QuickJSCx::~QuickJSCx() {
    // The materializer's shared member functions are references into the context.
    m_materializer.reset();
    if (m_ctx) {
        for (JSValue& v : m_prototypes) {
            JS_FreeValue(m_ctx, v);
        }
        for (JSValue& v : m_interfaceObjects) {
            JS_FreeValue(m_ctx, v);
        }
        for (JSValue& v : m_pairIteratorPrototypes) {
            JS_FreeValue(m_ctx, v);
        }
        JS_FreeValue(m_ctx, m_iteratorPrototype);
        for (JSValue& v : m_memberFunctions) {
            JS_FreeValue(m_ctx, v);
        }
        JS_FreeAtom(m_ctx, m_toStringTag);
        JS_FreeAtom(m_ctx, m_iterator);
        JS_FreeAtom(m_ctx, m_unscopables);
        JS_FreeAtom(m_ctx, m_message);
        JS_FreeValue(m_ctx, m_arrayValues);
        JS_FreeValue(m_ctx, m_arrayKeys);
        JS_FreeValue(m_ctx, m_arrayEntries);
        JS_FreeValue(m_ctx, m_arrayForEach);
        for (JSValue& v : m_intrinsics) {
            JS_FreeValue(m_ctx, v);
        }
        JS_FreeContext(m_ctx);
    }
    if (m_rt) {
        // The finalizers run here, while the heap (and the account it hands out) still lives; the names they release go
        // to the table, which goes next, its text and keys before the heap.
        JS_RunGC(m_rt);
        // JS_FreeRuntime finalizes what is left too: the table shuts down first (its text and keys go while the heap
        // lives) and outlives it as an empty shell.
        if (m_atoms) {
            m_atoms->shutDown();
        }
        JS_FreeRuntime(m_rt);
        m_atoms.reset();
    }
}

int QuickJSCx::interfaceOf(JSValueConst v) const {
    JSClassID id = JS_GetClassID(v);
    if (id == JS_INVALID_CLASS_ID || id < m_firstClassId || id >= m_firstClassId + m_table->count) {
        return -1;
    }
    return int(id - m_firstClassId);
}

int QuickJSCx::interfaceOf(const Local& value) {
    return this->interfaceOf(qjs::raw(value));
}

PlatformObject* QuickJSCx::payloadOf(const Local& value) {
    return this->interfaceOf(qjs::raw(value)) >= 0 ? qjs::payloadOfKnown(qjs::raw(value)) : nullptr;
}

JSValueConst QuickJSCx::rawInterfaceObject(uint16_t iface) {
    this->materialize(iface);
    return m_interfaceObjects[iface];
}

JSValueConst QuickJSCx::rawPrototype(uint16_t iface) {
    this->materialize(iface);
    return m_prototypes[iface];
}

Local QuickJSCx::interfaceObject(uint16_t iface) {
    return qjs::dup(this, this->rawInterfaceObject(iface));
}

Local QuickJSCx::prototype(uint16_t iface) {
    return qjs::dup(this, this->rawPrototype(iface));
}

void QuickJSCx::defineInstanceMembers(const Local& object, uint16_t iface) {
    if (!m_hasUnforgeable[iface]) {
        return;
    }
    if (m_materializer) {
        m_materializer->defineUnforgeableMembers(object, iface);
        return;
    }
    this->defineUnforgeableMembers(qjs::raw(object), iface);
}

void QuickJSCx::attachGlobalPayload(PlatformObject* payload) {
    Value global = qjs::adopt(this, JS_GetGlobalObject(m_ctx));
    qjs::attachPayload(this, qjs::raw(global), payload);
}

void QuickJSCx::setGlobal(const char* name, const Local& value, bool fixed) {
    Value global = qjs::adopt(this, JS_GetGlobalObject(m_ctx));
    check(this, JS_DefinePropertyValueStr(m_ctx, qjs::raw(global), name, JS_DupValue(m_ctx, qjs::raw(value)), fixed ? 0 : JS_PROP_WRITABLE | JS_PROP_CONFIGURABLE));
}

void QuickJSCx::defineLazyGlobal(const char* name, LazyGlobal make, uintptr_t data) {
    m_lazyGlobals.emplace_back(make, data);
    Value global = qjs::adopt(this, JS_GetGlobalObject(m_ctx));
    JSAtom atom = JS_NewAtom(m_ctx, name);
    const int status = JS_DefineHostAutoInitProperty(m_ctx, qjs::raw(global), atom,
                                                     reinterpret_cast<void*>(qjs::kLazyGlobalTag | (m_lazyGlobals.size() - 1)),
                                                     JS_PROP_WRITABLE | JS_PROP_CONFIGURABLE);
    JS_FreeAtom(m_ctx, atom);
    check(this, status);
}

JSValue QuickJSCx::hostAutoInit(JSContext* jsctx, JSValueConst obj, JSAtom prop, void* opaque) {
    QuickJSCx& e = static_cast<QuickJSCx&>(*qjs::cx(jsctx));
    uintptr_t code = reinterpret_cast<uintptr_t>(opaque);
    try {
        if (code & qjs::kLazyGlobalTag) {
            const auto& [make, data] = e.m_lazyGlobals.at(size_t(code & ~qjs::kLazyGlobalTag));
            return qjs::newRef(make(&e, data));
        }
        if (code & qjs::kGlobalMemberTag) {
            // A [Global] interface's operation (installGlobalMembers): its shared function.
            uint16_t iface = uint16_t((code >> 16) & 0x7FFF);
            uint16_t member = uint16_t(code & 0xFFFF);
            return JS_DupValue(jsctx, e.memberFunction(iface, member, false));
        }
        uint16_t iface = uint16_t(code - 1);
        e.materialize(iface);
        return JS_DupValue(jsctx, e.m_interfaceObjects[iface]);
    } catch (...) {
        return rethrowAsJS(&e);
    }
}

JSValue QuickJSCx::classProtoInit(JSContext* jsctx, JSClassID classId) {
    QuickJSCx& e = static_cast<QuickJSCx&>(*qjs::cx(jsctx));
    if (classId < e.m_firstClassId || classId >= e.m_firstClassId + e.m_table->count) {
        return JS_NULL;
    }
    uint16_t iface = uint16_t(classId - e.m_firstClassId);
    try {
        e.materialize(iface);
    } catch (...) {
        return rethrowAsJS(&e);
    }
    return JS_DupValue(jsctx, e.m_prototypes[iface]);
}

void QuickJSCx::trackRejection(JSContext*, JSValueConst promise, JSValueConst reason, bool isHandled, void* opaque) noexcept {
    auto* e = static_cast<QuickJSCx*>(opaque);
    const Local p = qjs::dup(e, promise);
    const Local r = qjs::dup(e, reason);
    e->m_hooks.promiseRejection(e, p, r, isHandled);
}

int QuickJSCx::interrupt(JSContext*, void* opaque) {
    return static_cast<QuickJSCx*>(opaque)->m_hooks.check() ? 1 : 0;
}

char* QuickJSCx::refuseModule(JSContext* jsctx, const char*, const char* name, void* opaque) noexcept {
    static_cast<QuickJSCx*>(opaque)->m_hooks.moduleRefused();
    JS_ThrowReferenceError(jsctx, "could not load module '%.200s'", name);
    return nullptr;
}

void QuickJSCx::memoryLimitRefused(JSRuntime*, void* opaque) noexcept {
    static_cast<QuickJSCx*>(opaque)->m_hooks.memoryLimitHit();
}

double QuickJSCx::wallClock(void* opaque) noexcept {
    return static_cast<QuickJSCx*>(opaque)->m_hooks.wallClockMs();
}

bool QuickJSCx::isOutOfMemory(JSValueConst exception) {
    if (!JS_IsError(exception)) {
        return false;
    }
    JSPropertyDescriptor desc;
    int has = JS_GetOwnProperty(m_ctx, &desc, exception, m_message);
    if (has < 0) {
        // Even reading its own property failed: memory is gone.
        JS_FreeValue(m_ctx, JS_GetException(m_ctx));
        return true;
    }
    if (has == 0) {
        return false;
    }
    bool outOfMemory = false;
    JSStringView view{nullptr, nullptr, 0};
    static const char kText[] = "out of memory";
    if (!(desc.flags & JS_PROP_GETSET) && JS_IsString(desc.value) && JS_GetStringView(desc.value, &view) && view.latin1 &&
        view.length == sizeof(kText) - 1) {
        outOfMemory = std::memcmp(view.latin1, kText, sizeof(kText) - 1) == 0;
    }
    JS_FreeValue(m_ctx, desc.value);
    JS_FreeValue(m_ctx, desc.getter);
    JS_FreeValue(m_ctx, desc.setter);
    return outOfMemory;
}

ExceptionKind QuickJSCx::exceptionKind(const Local& exception) {
    if (this->isOutOfMemory(qjs::raw(exception))) {
        return ExceptionKind::OutOfMemory;
    }
    return JS_IsUncatchableError(qjs::raw(exception)) ? ExceptionKind::Uncatchable : ExceptionKind::Ordinary;
}

PromiseState QuickJSCx::promiseState(const Local& value) {
    if (!JS_IsPromise(qjs::raw(value))) {
        return PromiseState::NotAPromise;
    }
    switch (JS_PromiseState(m_ctx, qjs::raw(value))) {
    case JS_PROMISE_PENDING:
        return PromiseState::Pending;
    case JS_PROMISE_FULFILLED:
        return PromiseState::Fulfilled;
    case JS_PROMISE_REJECTED:
        return PromiseState::Rejected;
    default:
        return PromiseState::NotAPromise;
    }
}

Local QuickJSCx::promiseResult(const Local& promise) {
    return this->wrap(JS_PromiseResult(m_ctx, qjs::raw(promise)));
}

void QuickJSCx::markPromiseHandled(const Local& promise) {
    JS_PromiseMarkAsHandled(m_ctx, qjs::raw(promise));
}

void qjs::setGlobal(Cx* cx, const char* name, JSValue owned) {
    cx->setGlobal(name, qjs::adopt(cx, owned), false);
}

void qjs::setFixedGlobal(Cx* cx, const char* name, JSValue owned) {
    cx->setGlobal(name, qjs::adopt(cx, owned), true);
}

// Platform objects' class hooks (every interface's class shares them).

void qjs::finalizePlatformObject(JSRuntime* rt, JSValueConst v) {
    PlatformObject* payload = qjs::payloadOfKnown(v);
    if (!payload) {
        return;
    }
    payload->dispose();
    MemoryAccount& account = payload->heap().memory();
    const size_t bytes = payload->payloadBytes();
    payload->~PlatformObject();
    deallocateReported(account, payload, bytes);
    qjs::engine(rt).runtime().noteObjectFinalized();
}

void qjs::tracePlatformObject(JSRuntime* rt, JSValueConst v, JS_MarkFunc* mark) {
    if (PlatformObject* payload = qjs::payloadOfKnown(v)) {
        QuickJSTracer tracer(rt, mark);
        payload->trace(tracer);
    }
}

} // namespace wr
