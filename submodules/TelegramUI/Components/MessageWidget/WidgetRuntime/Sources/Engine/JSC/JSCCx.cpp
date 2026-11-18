// The JSC backend's engine: its context group and global context, the realm's functions, natives and the interfaces
// (made by the neutral materializer), and the mapping of C++ exceptions where native code returns to JSC.
#include "Sources/Engine/JSC/JSCCx.h"

#include <array>
#include <limits>
#include <iterator>
#include <cstdlib>
#include <map>
#include <mutex>
#include <ctime>
#include <cstdio>
#include <stdexcept>
#include <string>

#include "Sources/Engine/Atom.h"
#include "Sources/Engine/Engines.h"
#include "Sources/Engine/JSC/JSCGlue.h"
#include "Sources/Engine/JSC/JSCPrivate.h"
#include "Sources/Engine/JSC/JSCValues.h"
#include "Sources/Engine/String.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/Errors.h"
#include "Sources/Support/PlatformObject.h"

namespace wr {

namespace jsc {
extern const char* const kRealmScript;
} // namespace jsc

namespace {

/// How often JSC asks the runtime's check, in seconds of the thread's CPU (M0's 5 ms).
constexpr double kCheckSeconds = 0.005;

/// The intrinsics (Cx::intrinsic), in Intrinsic's order.
const char* const kIntrinsicsScript = R"JS((function () {
"use strict";
const getter = (o, n) => Object.getOwnPropertyDescriptor(o, n).get;
const next = (it) => Object.getPrototypeOf(it).next;
return [getter(DataView.prototype, "buffer"), getter(DataView.prototype, "byteOffset"), getter(DataView.prototype, "byteLength"),
    Map, Map.prototype.entries, Map.prototype.set, next(new Map().entries()),
    Set, Set.prototype.values, Set.prototype.add, next(new Set().values()),
    Number.prototype.valueOf, typeof BigInt === "function" ? BigInt.prototype.valueOf : undefined, Date.prototype.getTime,
    Object.prototype, Array.prototype.values, Array.prototype.keys, Array.prototype.entries, Array.prototype.forEach,
    Object.getPrototypeOf(Object.getPrototypeOf([][Symbol.iterator]()))];
})())JS";

JSStringRef makeJSString(const char* text) {
    return JSStringCreateWithUTF8CString(text);
}

/// Evaluates a script of ours (before any widget script) whose value is an array, into `out`.
template <size_t N>
void takeArray(JSCCx& e, const char* script, std::array<Value, N>& out) {
    JSStringRef source = makeJSString(script);
    JSValueRef exception = nullptr;
    JSValueRef result = JSEvaluateScript(e.context(), source, nullptr, nullptr, 1, &exception);
    JSStringRelease(source);
    if (exception || !result || !JSValueIsObject(e.context(), result)) {
        throw std::logic_error("the JSC backend's realm script failed");
    }
    JSObjectRef array = jsc::object(result);
    for (size_t i = 0; i < N; i++) {
        JSValueRef item = JSObjectGetPropertyAtIndex(e.context(), array, unsigned(i), &exception);
        if (exception) {
            throw std::logic_error("the JSC backend's realm script failed");
        }
        out[i] = Value(e.local(item));
    }
    JSValueRef length = JSObjectGetProperty(e.context(), array, e.nameKey("length"), nullptr);
    if (JSValueToNumber(e.context(), length, nullptr) != double(N)) {
        throw std::logic_error("the JSC backend's realm script has the wrong number of entries");
    }
}

/// JSCCx::Realm's enumerators, in order: the realm script's property names.
constexpr const char* kRealmNames[] = {
    "DefineData", "DefineAccessor", "DefineLazy", "MakeConstructor", "OwnDataProperty", "IsMap", "IsSet", "IsError",
    "IsDataView", "IsOrdinary", "IsPromise", "CloneBuiltin", "CallWithThis", "GetPrototypeOf", "SetPrototypeOf", "Freeze",
    "OwnKeys", "PropertyIsEnumerable", "PromiseThen", "MapConstructor", "MapSet", "MapDelete", "WeakMapConstructor",
    "WeakMapSet", "ArrayBufferConstructor", "DataViewBuffer", "DataViewByteOffset", "DataViewByteLength",
    "FunctionPrototype", "NotCloneable", "NoProperty", "ErrorConstructor", "TypeErrorConstructor", "RangeErrorConstructor",
    "SyntaxErrorConstructor", "ReferenceErrorConstructor", "DOMExceptionConstructor", "SymbolIterator",
    "SymbolToStringTag", "SymbolUnscopables", "LinkConstructor", "SeedRandom", "IterResult", "MakeNamedHandler",
    "MakeProxy", "QueueJob", "ArrayBufferDetached", "AttachEdges", "PinDate", "ToNumber", "MarkHandled",
};
static_assert(std::size(kRealmNames) == size_t(JSCCx::Realm::Count), "a name for every JSCCx::Realm");

/// The realm script's functions, each read by its enumerator's name: a missing one (ArrayBufferDetached aside, which
/// an older JSC lacks) is the script's bug.
void takeRealm(JSCCx& e, const char* script, std::array<Value, size_t(JSCCx::Realm::Count)>& out) {
    JSStringRef source = makeJSString(script);
    JSValueRef exception = nullptr;
    JSValueRef result = JSEvaluateScript(e.context(), source, nullptr, nullptr, 1, &exception);
    JSStringRelease(source);
    if (exception || !result || !JSValueIsObject(e.context(), result)) {
        throw std::logic_error("the JSC backend's realm script failed");
    }
    JSObjectRef realm = jsc::object(result);
    for (size_t i = 0; i < out.size(); i++) {
        JSStringRef name = makeJSString(kRealmNames[i]);
        const bool present = JSObjectHasProperty(e.context(), realm, name);
        JSValueRef item = JSObjectGetProperty(e.context(), realm, name, &exception);
        JSStringRelease(name);
        if (exception || (!present && JSCCx::Realm(i) != JSCCx::Realm::ArrayBufferDetached)) {
            throw std::logic_error(std::string("the JSC backend's realm script has no ") + kRealmNames[i]);
        }
        out[i] = Value(e.local(item));
    }
}

/// A native's arguments as Locals (D14): on the stack for up to kStackArguments, past that in a vector. JSC's own
/// argument storage (or the arguments object a constructor gets) keeps the values alive for the call, so the vector's
/// Locals need no root (LocalsOffStackAllowed).
class NativeArguments {
public:
    static constexpr size_t kStackArguments = 8;
    NativeArguments(JSCCx* cx, size_t argc, const JSValueRef* argv) {
        if (argc <= kStackArguments) {
            for (size_t i = 0; i < argc; i++) {
                m_stack[i] = cx->local(argv[i]);
            }
            m_span = std::span<const Local>(m_stack.data(), argc);
            return;
        }
        LocalsOffStackAllowed allowed;
        m_heap.reserve(argc);
        for (size_t i = 0; i < argc; i++) {
            m_heap.push_back(cx->local(argv[i]));
        }
        m_span = std::span<const Local>(m_heap.data(), m_heap.size());
    }
    /// The elements of an arguments object (a constructor's).
    NativeArguments(JSCCx* cx, JSObjectRef arguments) {
        JSValueRef exception = nullptr;
        const double length = JSValueToNumber(cx->context(), JSObjectGetProperty(cx->context(), arguments, cx->nameKey("length"), &exception), &exception);
        cx->check(exception);
        const size_t argc = size_t(length);
        if (argc <= kStackArguments) {
            for (size_t i = 0; i < argc; i++) {
                m_stack[i] = cx->checked(JSObjectGetPropertyAtIndex(cx->context(), arguments, unsigned(i), &exception), exception);
            }
            m_span = std::span<const Local>(m_stack.data(), argc);
            return;
        }
        LocalsOffStackAllowed allowed;
        m_heap.reserve(argc);
        for (size_t i = 0; i < argc; i++) {
            m_heap.push_back(cx->checked(JSObjectGetPropertyAtIndex(cx->context(), arguments, unsigned(i), &exception), exception));
        }
        m_span = std::span<const Local>(m_heap.data(), m_heap.size());
    }
    NativeArguments(const NativeArguments&) = delete;
    NativeArguments& operator=(const NativeArguments&) = delete;
    std::span<const Local> span() const { return m_span; }

private:
    std::array<Local, kStackArguments> m_stack;
    std::vector<Local> m_heap;
    std::span<const Local> m_span;
};

/// An error of the realm's constructor `which` with `message`, or a plain string when even that fails.
JSValueRef makeError(JSCCx* cx, JSCCx::Realm which, std::string_view message) {
    JSStringRef text = JSStringCreateWithUTF8CString(std::string(message).c_str());
    JSValueRef argument = JSValueMakeString(cx->context(), text);
    JSStringRelease(text);
    JSValueRef exception = nullptr;
    JSObjectRef error = JSObjectCallAsConstructor(cx->context(), cx->realm(which), 1, &argument, &exception);
    return error ? static_cast<JSValueRef>(error) : (exception ? exception : argument);
}

} // namespace

/// Makes the C++ exception being handled the JS exception to hand JSC, as QuickJS's rethrowAsJS does: Thrown is the
/// pending one; DOMError a DOMException; TypeError and RangeError their errors; Aborted, bad_alloc and any other C++
/// exception stop the runtime (Memory, Internal) first. Call it only inside a catch block.
JSValueRef rethrowAsJSC(JSCCx* cx) noexcept {
    try {
        throw;
    } catch (const Thrown&) {
        if (cx->hasException()) {
            const Local pending = cx->takeException();
            return jsc::raw(pending);
        }
        return makeError(cx, JSCCx::Realm::ErrorConstructor, "native error");
    } catch (const Aborted&) {
        return makeError(cx, JSCCx::Realm::ErrorConstructor, "interrupted");
    } catch (const DOMError& e) {
        JSStringRef message = JSStringCreateWithUTF8CString(e.message.c_str());
        JSStringRef name = JSStringCreateWithUTF8CString(e.name);
        const JSValueRef arguments[2] = {JSValueMakeString(cx->context(), message), JSValueMakeString(cx->context(), name)};
        JSStringRelease(message);
        JSStringRelease(name);
        JSValueRef exception = nullptr;
        JSObjectRef error = JSObjectCallAsConstructor(cx->context(), cx->realm(JSCCx::Realm::DOMExceptionConstructor), 2, arguments, &exception);
        return error ? static_cast<JSValueRef>(error) : exception;
    } catch (const TypeError& e) {
        return makeError(cx, JSCCx::Realm::TypeErrorConstructor, e.message);
    } catch (const RangeError& e) {
        return makeError(cx, JSCCx::Realm::RangeErrorConstructor, e.message);
    } catch (const std::bad_alloc&) {
        Runtime::from(cx).stop(StopReason::Memory);
        return makeError(cx, JSCCx::Realm::RangeErrorConstructor, "out of memory");
    } catch (const std::exception& e) {
        Runtime::from(cx).stop(StopReason::Internal);
        return makeError(cx, JSCCx::Realm::ErrorConstructor, std::string("native error: ") + e.what());
    } catch (...) {
        Runtime::from(cx).stop(StopReason::Internal);
        return makeError(cx, JSCCx::Realm::ErrorConstructor, "native error");
    }
}

namespace {

JSValueRef callNative(JSContextRef, JSObjectRef function, JSObjectRef thisObject, size_t argc, const JSValueRef argv[], JSValueRef* exception) {
    const JSCNative* native = static_cast<const JSCNative*>(JSObjectGetPrivate(function));
    JSCCx* cx = native->cx;
    switch (native->kind) {
    case JSCNative::Kind::Function:
        return glue<JSValueRef>(cx, exception, nullptr, [&]() -> JSValueRef {
            const NativeArguments args(cx, argc, argv);
            const Local self = cx->local(thisObject);
            const Local result = native->function(cx, self, args.span(), native->magic);
            return jsc::raw(result);
        });
    case JSCNative::Kind::Closure:
        return glue<JSValueRef>(cx, exception, nullptr, [&]() -> JSValueRef {
            const NativeArguments args(cx, argc, argv);
            const Local self = cx->local(thisObject);
            const Local own = cx->local(native->closureData);
            const Local result = native->closure(cx, self, args.span(), own);
            return jsc::raw(result);
        });
    case JSCNative::Kind::Constructor:
        // From the realm's wrapper (Realm::MakeConstructor): the new target, then the arguments object.
        return glue<JSValueRef>(cx, exception, nullptr, [&]() -> JSValueRef {
            const NativeArguments args(cx, jsc::object(argv[1]));
            const Local target = cx->local(argv[0]);
            const Local result = native->constructor(cx, target, args.span());
            return jsc::raw(result);
        });
    case JSCNative::Kind::LazyGlobal:
        return glue<JSValueRef>(cx, exception, nullptr, [&]() -> JSValueRef {
            const Local result = native->lazy(cx, native->data);
            return jsc::raw(result);
        });
    case JSCNative::Kind::LazyInterface:
        return glue<JSValueRef>(cx, exception, nullptr, [&]() -> JSValueRef {
            const Local result = cx->interfaceObject(native->iface);
            return jsc::raw(result);
        });
    case JSCNative::Kind::Job: {
        // A job never throws into JSC (its derived promise would be an unhandled rejection): its failure waits for the
        // runtime's checkpoint, which reports it (runOneJob). After a stop it runs nothing.
        if (cx->isStopped()) {
            return jsc::undefinedRef();
        }
        GlueDepth depth(cx);
        try {
            NativeFrame frame(cx);
            const NativeArguments args(cx, jsc::object(native->closureData));
            native->job(cx, args.span());
            frame.leave();
        } catch (...) {
            JSValueRef failure = rethrowAsJSC(cx);
            if (!cx->hooks().jobFailed(cx, cx->local(failure))) {
                cx->noteJobFailure(failure);
            }
        }
        return jsc::undefinedRef();
    }
    }
    return nullptr;
}

Local trackRejection(Cx* ctx, const Local&, std::span<const Local> args, int) {
    // JSC calls it once per rejection still unhandled when its microtasks drain; it never retracts one
    // (rejectionhandled: Tests/JSC/Expectations.md).
    const Local promise = args.size() > 0 ? args[0] : ctx->undefined();
    const Local reason = args.size() > 1 ? args[1] : ctx->undefined();
    jsc::engine(ctx).hooks().promiseRejection(ctx, promise, reason, false);
    return ctx->undefined();
}

void finalizeNative(JSObjectRef object) {
    delete static_cast<JSCNative*>(JSObjectGetPrivate(object));
}

void finalizePlatformObject(JSObjectRef object) {
    if (auto* payload = static_cast<PlatformObject*>(JSObjectGetPrivate(object))) {
        static_cast<JSCHeap&>(payload->heap()).finalized(payload);
    }
}

} // namespace

JSClassRef JSCCx::platformBaseClass() {
    // Every platform object's class has it as its parent: the brand (JSValueIsObjectOfClass), and the finalizer, which
    // queues the payload (JSCHeap). JSC calls the finalizer of each class in the chain, so only this one has it.
    static JSClassRef base = [] {
        JSClassDefinition d = kJSClassDefinitionEmpty;
        d.className = "PlatformObject";
        d.attributes = kJSClassAttributeNoAutomaticPrototype;
        d.finalize = &finalizePlatformObject;
        return JSClassCreate(&d);
    }();
    return base;
}

JSClassRef JSCCx::processClass(const std::string& name, ClassKind kind) {
    // JSC answers a callback object's @@toStringTag with its class's name, before its prototype's: each interface's
    // objects need a class named after it (Object.prototype.toString gives "[object HTMLDivElement]"). Classes are not
    // tied to a context, so the process makes each once and keeps it.
    static std::mutex lock;
    static std::map<std::pair<std::string, int>, JSClassRef> classes;
    std::lock_guard<std::mutex> guard(lock);
    JSClassRef& made = classes[{name, int(kind)}];
    if (made) {
        return made;
    }
    const char* className = classes.find({name, int(kind)})->first.first.c_str();
    JSClassDefinition d = kJSClassDefinitionEmpty;
    switch (kind) {
    case ClassKind::Platform:
        d.className = className;
        d.attributes = kJSClassAttributeNoAutomaticPrototype;
        d.parentClass = platformBaseClass();
        break;
    case ClassKind::Indexed:
        d = indexedClassDefinition();
        d.className = className;
        d.parentClass = platformBaseClass();
        break;
    case ClassKind::Global:
        // An automatic prototype: the [Global] interface's prototype object.
        d.className = className;
        d.parentClass = platformBaseClass();
        break;
    case ClassKind::Native:
        // Natives: callable objects whose private data says what they call ("[object Function]").
        d.className = className;
        d.attributes = kJSClassAttributeNoAutomaticPrototype;
        d.callAsFunction = &callNative;
        d.finalize = &finalizeNative;
        break;
    case ClassKind::PairIterator:
        // Its state the private data, its target held through the realm's WeakMap.
        d.className = className;
        d.attributes = kJSClassAttributeNoAutomaticPrototype;
        d.finalize = [](JSObjectRef object) { std::free(JSObjectGetPrivate(object)); };
        break;
    }
    made = JSClassCreate(&d);
    return made;
}

JSClassRef JSCCx::pairIteratorClass(uint16_t iface) {
    if (!m_pairIteratorClasses[iface]) {
        m_pairIteratorClasses[iface] = processClass(std::string(m_table->interfaces[iface].name) + " Iterator", ClassKind::PairIterator);
    }
    return m_pairIteratorClasses[iface];
}

std::unique_ptr<Cx> createJSCContext(Runtime& runtime, const EngineOptions& options, EngineHooks& hooks) {
    return JSCCx::create(runtime, options, hooks);
}

bool jscAvailable() {
    return jsc::privateFunctionsAvailable();
}

JSCCx::JSCCx(Runtime& runtime, const EngineOptions& options, EngineHooks& hooks) : Cx(runtime), m_hooks(hooks), m_table(options.interfaces) {}

std::unique_ptr<JSCCx> JSCCx::create(Runtime& runtime, const EngineOptions& options, EngineHooks& hooks) {
    if (!options.interfaces || (options.interfaces->count > 0 && !options.interfaces->valueAPI)) {
        throw std::invalid_argument("JSC needs an interface table with the value-API glue");
    }
    std::unique_ptr<JSCCx> e(new JSCCx(runtime, options, hooks));
    e->m_heap = std::make_unique<JSCHeap>(hooks, options.memoryLimitBytes);
    e->m_heap->setOwner(*e);
    e->setHeap(*e->m_heap);

    const InterfaceTable& table = *e->m_table;
    e->m_hasUnforgeable.assign(table.count, false);
    for (uint16_t i = 0; i < table.count; i++) {
        const InterfaceInfo& info = table.interfaces[i];
        if (info.isGlobal) {
            if (e->m_globalInterface >= 0) {
                throw std::logic_error("the table has two [Global] interfaces");
            }
            e->m_globalInterface = i;
        }
        if (info.parent >= int(i)) {
            throw std::logic_error("an interface comes before its parent in the table");
        }
        bool own = false;
        for (uint16_t m = 0; m < info.memberCount; m++) {
            own = own || info.members[m].unforgeable;
        }
        e->m_hasUnforgeable[i] = own || (info.parent >= 0 && e->m_hasUnforgeable[info.parent]);
    }

    e->m_platformClass = platformBaseClass();
    e->m_nativeClass = processClass("Function", ClassKind::Native);
    e->m_interfaceClasses.assign(table.count, nullptr);
    e->m_pairIteratorClasses.assign(table.count, nullptr);
    // WebIDL [Global] (QuickJS's fork change 6): the global is an object of a class whose parent is the platform
    // objects', so it carries its payload and passes brand checks, and whose automatic prototype is the only object its
    // immutable [[Prototype]] can be: the [Global] interface's prototype object.
    if (e->m_globalInterface >= 0) {
        e->m_globalClass = processClass(table.interfaces[e->m_globalInterface].name, ClassKind::Global);
    }

    e->m_group = JSContextGroupCreate();
    e->m_ctx = JSGlobalContextCreateInGroup(e->m_group, e->m_globalClass);
    if (!e->m_ctx) {
        throw std::bad_alloc();
    }
    // Roots are protected in the context: the heap has it before any value exists.
    e->m_heap->setContext(e->m_ctx);
    if (!jsc::undefinedRef()) {
        jsc::undefinedRef() = JSValueMakeUndefined(e->m_ctx);
    }
    JSObjectRef global = JSContextGetGlobalObject(e->m_ctx);
    e->m_global = Value(e->local(global));
    if (e->m_globalClass) {
        e->m_globalPrototype = Value(e->local(JSObjectGetPrototype(e->m_ctx, global)));
    }
    takeRealm(*e, jsc::kRealmScript, e->m_realm);
    if (failNextCreateForTesting) {
        failNextCreateForTesting = false;
        throw std::logic_error("the JSC backend's realm script failed (forced by a test)");
    }
    takeArray(*e, kIntrinsicsScript, e->m_intrinsics);
    {
        JSValueRef exception = nullptr;
        JSObjectRef edgeTable = JSObjectCallAsConstructor(e->m_ctx, e->realm(Realm::WeakMapConstructor), 0, nullptr, &exception);
        e->check(exception);
        e->m_edgeTable = Value(e->local(edgeTable));
        e->m_heap->start(e->realm(Realm::AttachEdges), e->realm(Realm::MapConstructor), e->realm(Realm::MapSet), e->realm(Realm::MapDelete));
    }

    e->m_prototypes.resize(table.count);
    e->m_interfaceObjects.resize(table.count);
    e->m_pairIteratorPrototypes.resize(table.count);
    if (table.count > 0) {
        e->m_materializer = std::make_unique<Materializer>(e.get(), table);
    }
    // The checks: the runtime's (EngineHooks::check) every kCheckSeconds of the thread's CPU; a stop sets the limit to
    // 0, so JSC terminates the script at its next check (M0 answer 6).
    JSContextGroupSetExecutionTimeLimit(e->m_group, kCheckSeconds, &JSCCx::shouldTerminate, e.get());
    // HostPromiseRejectionTracker's "reject" (EngineHooks::promiseRejection).
    {
        const Local tracker = e->newFunction(&trackRejection, "", 2, 0);
        JSValueRef exception = nullptr;
        JSGlobalContextSetUnhandledRejectionCallback(e->m_ctx, jsc::object(tracker), &exception);
        e->check(exception);
    }
    // One lazy entry per exposed interface (QuickJS's fork change 3): nothing is made until a script uses it.
    for (uint16_t i = 0; i < table.count; i++) {
        if (!table.interfaces[i].exposed) {
            continue;
        }
        auto* maker = new JSCNative{JSCNative::Kind::LazyInterface};
        maker->iface = i;
        JSObjectRef make = e->makeNative(maker, "", 0, false);
        JSStringRef name = makeJSString(table.interfaces[i].name);
        JSValueRef nameValue = JSValueMakeString(e->m_ctx, name);
        JSStringRelease(name);
        e->callRealm(Realm::DefineLazy, {global, nameValue, make});
    }
    return e;
}

JSCCx::~JSCCx() {
    // The materializer's shared member functions are roots.
    m_materializer.reset();
    if (m_ctx) {
        // From here nothing calls JSC: the context's release finalizes every object (their payloads queued), and the
        // queue is disposed with the engine gone. The roots left go with JSC's heap.
        m_heap->shutDown();
        // No limit (JSC's own "no time limit" is an infinite one), and no callback into this context from now on.
        JSContextGroupSetExecutionTimeLimit(m_group, std::numeric_limits<double>::infinity(), nullptr, nullptr);
        JSGlobalContextRelease(m_ctx);
        JSContextGroupRelease(m_group);
        m_heap->reap(this->runtime());
    }
    if (m_atoms) {
        m_atoms->shutDown();
        m_atoms.reset();
    }
    for (JSStringRef key : m_atomKeys) {
        if (key) {
            JSStringRelease(key);
        }
    }
    for (auto& [name, key] : m_names) {
        JSStringRelease(key);
    }
    // The classes are the process's (processClass), shared by every context.
}

namespace {

double threadCpuMs() {
    struct timespec t;
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t);
    return double(t.tv_sec) * 1000.0 + double(t.tv_nsec) / 1e6;
}

} // namespace

void JSCCx::checkAfterEntry() noexcept {
    if (m_glueDepth != 0 || m_stopped) {
        return;
    }
    const double now = threadCpuMs();
    const pthread_t self = pthread_self();
    if (m_lastCheckThread && pthread_equal(self, m_lastCheckThread) && now - m_lastCheckCpuMs < kCheckSeconds * 1000.0) {
        return;
    }
    m_lastCheckCpuMs = now;
    m_lastCheckThread = self;
    // A stop it latches refuses the next entry.
    m_hooks.check();
}

bool JSCCx::shouldTerminate(JSContextRef, void* context) {
    auto* e = static_cast<JSCCx*>(context);
    e->m_lastCheckCpuMs = threadCpuMs();
    e->m_lastCheckThread = pthread_self();
    if (e->m_stopped || e->m_hooks.check()) {
        return true;
    }
    JSContextGroupSetExecutionTimeLimit(e->m_group, kCheckSeconds, &JSCCx::shouldTerminate, e);
    return false;
}

void JSCCx::setStopped() noexcept {
    m_stopped = true;
    m_heap->setStopped();
    if (m_group) {
        // Terminated at JSC's next check (inside the callback too: it then answers true).
        JSContextGroupSetExecutionTimeLimit(m_group, 0, &JSCCx::shouldTerminate, this);
    }
}

JSValueRef JSCCx::interruptedError() {
    JSStringRef text = JSStringCreateWithUTF8CString("interrupted");
    JSValueRef argument = JSValueMakeString(m_ctx, text);
    JSStringRelease(text);
    JSValueRef exception = nullptr;
    JSObjectRef error = JSObjectCallAsConstructor(m_ctx, this->realm(Realm::ErrorConstructor), 1, &argument, &exception);
    return error ? static_cast<JSValueRef>(error) : (exception ? exception : argument);
}

JSValueRef JSCCx::stackOverflowError() {
    JSStringRef text = JSStringCreateWithUTF8CString("Maximum call stack size exceeded.");
    JSValueRef argument = JSValueMakeString(m_ctx, text);
    JSStringRelease(text);
    JSValueRef exception = nullptr;
    JSObjectRef error = JSObjectCallAsConstructor(m_ctx, this->realm(Realm::RangeErrorConstructor), 1, &argument, &exception);
    return error ? static_cast<JSValueRef>(error) : (exception ? exception : argument);
}

void JSCCx::refuseIfStopped() {
    if (m_stopped) {
        this->raise(this->interruptedError());
    }
}

Local JSCCx::entryResult(JSValueRef result, JSValueRef exception) {
    this->checkAfterEntry();
    if (m_stopped) {
        this->raise(exception ? exception : this->interruptedError());
    }
    return this->checked(result, exception);
}

bool JSCCx::runOneJob() {
    if (!m_failedJobs.empty()) {
        m_pending = std::move(m_failedJobs.front());
        m_failedJobs.pop_front();
        return false;
    }
    if (m_hostJobs.empty()) {
        return true;
    }
    HostJob job = std::move(m_hostJobs.front());
    m_hostJobs.pop_front();
    try {
        NativeFrame frame(this);
        std::vector<Local> args;
        {
            // Rooted by the job's Values for the call.
            LocalsOffStackAllowed allowed;
            args.reserve(job.args.size());
            for (const Value& a : job.args) {
                args.emplace_back(a);
            }
        }
        job.job(this, args);
        frame.leave();
        return true;
    } catch (...) {
        m_pending = Value(this->local(rethrowAsJSC(this)));
        return false;
    }
}

void JSCCx::enqueueJob(NativeJob job, std::span<const Local> args) {
    if (m_glueDepth == 0) {
        // No script on the stack: JSC would run a reaction queued now at once, inside the host's algorithm, where
        // QuickJS waits for the runtime's checkpoint. It waits here too.
        HostJob queued{job, {}};
        for (const Local& a : args) {
            queued.args.emplace_back(a);
        }
        m_hostJobs.push_back(std::move(queued));
        return;
    }
    std::vector<JSValueRef> argv;
    for (const Local& a : args) {
        argv.push_back(jsc::raw(a));
    }
    JSValueRef exception = nullptr;
    JSObjectRef list = JSObjectMakeArray(m_ctx, argv.size(), argv.data(), &exception);
    this->check(exception);
    auto* native = new JSCNative{JSCNative::Kind::Job};
    native->job = job;
    native->closureData = list;
    JSObjectRef function = this->makeNative(native, "", 0, false);
    this->holdFor(function, list);
    this->callRealm(Realm::QueueJob, {function});
}

Local JSCCx::local(JSValueRef v) {
    return Local::adoptBits(this, jsc::bits(v));
}

Local JSCCx::checked(JSValueRef v, JSValueRef exception) {
    if (exception) {
        this->raise(exception);
    }
    return this->local(v);
}

void JSCCx::raise(JSValueRef exception) {
    m_pending = Value(this->local(exception));
    throw Thrown{};
}

JSValueRef JSCCx::callRealm(Realm which, std::initializer_list<JSValueRef> args) {
    // After a stop the time limit is 0, so JSC terminates script at its next check, which its watchdog's timer decides:
    // these helpers too, which the host still calls as it builds (a teardown, a report). A call of the host's own, with
    // no script on the stack, gets the check period instead: the helper runs to its end, and widget script it reaches
    // (a proxy's trap, the microtasks JSC drains as the call returns) at most kCheckSeconds, a stop's reach on JSC
    // (Tests/JSC/Expectations.md), its bindings refused.
    const bool lift = m_stopped && m_glueDepth == 0 && m_group;
    if (lift) {
        JSContextGroupSetExecutionTimeLimit(m_group, kCheckSeconds, &JSCCx::shouldTerminate, this);
    }
    JSValueRef exception = nullptr;
    JSValueRef result = JSObjectCallAsFunction(m_ctx, this->realm(which), nullptr, args.size(), args.begin(), &exception);
    if (lift) {
        JSContextGroupSetExecutionTimeLimit(m_group, 0, &JSCCx::shouldTerminate, this);
    }
    this->check(exception);
    return result;
}

JSStringRef JSCCx::nameKey(std::string_view name) {
    std::string text(name);
    auto found = m_names.find(text);
    if (found != m_names.end()) {
        return found->second;
    }
    // The runtime's names come from its own literals: a few hundred, kept for the context's life.
    JSStringRef key = JSStringCreateWithUTF8CString(text.c_str());
    m_names.emplace(std::move(text), key);
    return key;
}

JSObjectRef JSCCx::makeNative(JSCNative* native, const char* name, int length, bool asFunction) {
    native->cx = this;
    JSObjectRef object = JSObjectMake(m_ctx, m_nativeClass, native);
    if (!asFunction) {
        return object;
    }
    // On a fresh object (its [[Prototype]] still Object.prototype, which has neither) these define, with a function's
    // attributes: not writable, not enumerable, configurable.
    JSStringRef text = JSStringCreateWithUTF8CString(name);
    JSValueRef exception = nullptr;
    JSObjectSetProperty(m_ctx, object, this->nameKey("name"), JSValueMakeString(m_ctx, text), kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontEnum, &exception);
    JSStringRelease(text);
    this->check(exception);
    JSObjectSetProperty(m_ctx, object, this->nameKey("length"), JSValueMakeNumber(m_ctx, length), kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontEnum, &exception);
    this->check(exception);
    JSObjectSetPrototype(m_ctx, object, this->realmValue(Realm::FunctionPrototype));
    return object;
}

Local JSCCx::newFunction(NativeFunction function, const char* name, int length, int magic) {
    auto* native = new JSCNative{JSCNative::Kind::Function};
    native->function = function;
    native->magic = magic;
    return this->local(this->makeNative(native, name, length));
}

Local JSCCx::newClosure(NativeClosure function, const char* name, int length, const Local& data) {
    auto* native = new JSCNative{JSCNative::Kind::Closure};
    native->closure = function;
    native->closureData = jsc::raw(data);
    JSObjectRef made = this->makeNative(native, name, length);
    // The data lives as long as the function: the realm's WeakMap holds it for the function (no root, no cycle).
    this->holdFor(made, native->closureData);
    return this->local(made);
}

Local JSCCx::newConstructor(NativeConstructor function, const char* name, int length) {
    auto* native = new JSCNative{JSCNative::Kind::Constructor};
    native->constructor = function;
    JSObjectRef construct = this->makeNative(native, "", 0, false);
    JSStringRef text = JSStringCreateWithUTF8CString(name);
    JSValueRef nameValue = JSValueMakeString(m_ctx, text);
    JSStringRelease(text);
    return this->local(this->callRealm(Realm::MakeConstructor, {construct, nameValue, JSValueMakeNumber(m_ctx, length)}));
}

void JSCCx::defineLazyGlobal(const char* name, LazyGlobal make, uintptr_t data) {
    auto* native = new JSCNative{JSCNative::Kind::LazyGlobal};
    native->lazy = make;
    native->data = data;
    JSObjectRef maker = this->makeNative(native, "", 0, false);
    JSStringRef text = JSStringCreateWithUTF8CString(name);
    JSValueRef nameValue = JSValueMakeString(m_ctx, text);
    JSStringRelease(text);
    this->callRealm(Realm::DefineLazy, {jsc::raw(m_global), nameValue, maker});
}

void JSCCx::setGlobal(const char* name, const Local& value, bool fixed) {
    this->defineData(Local(m_global), name, value, fixed ? 0 : PropertyFlags::Writable | PropertyFlags::Configurable);
}

const ExoticHooks* JSCCx::exoticHooks(uint16_t iface) const {
    return m_table->valueAPI ? m_table->valueAPI->interfaces[iface].exotic : nullptr;
}

JSClassRef JSCCx::classFor(uint16_t iface) {
    if (!m_interfaceClasses[iface]) {
        // A named exotic object's own object is an ordinary platform object: its Proxy does the rest.
        const ExoticHooks* hooks = this->exoticHooks(iface);
        const ClassKind kind = hooks && hooks->kind == ExoticKind::Indexed ? ClassKind::Indexed : ClassKind::Platform;
        m_interfaceClasses[iface] = processClass(m_table->interfaces[iface].name, kind);
    }
    return m_interfaceClasses[iface];
}

void JSCCx::holdFor(JSObjectRef holder, JSValueRef value) {
    JSValueRef exception = nullptr;
    const JSValueRef entry[2] = {holder, value};
    JSObjectCallAsFunction(m_ctx, this->realm(Realm::WeakMapSet), jsc::object(jsc::raw(m_edgeTable)), 2, entry, &exception);
    this->check(exception);
}

void JSCCx::materialize(uint16_t i) {
    if (m_prototypes[i].context()) {
        return;
    }
    const InterfaceInfo& info = m_table->interfaces[i];
    Local parentPrototype;
    Local parentObject;
    if (info.parent >= 0) {
        this->materialize(uint16_t(info.parent));
        parentPrototype = Local(m_prototypes[info.parent]);
        parentObject = Local(m_interfaceObjects[info.parent]);
    }
    Materializer::Made made;
    if (int(i) == m_globalInterface && m_globalPrototype.context()) {
        const Local own(m_globalPrototype);
        made = m_materializer->make(i, parentPrototype, parentObject, &own);
    } else {
        made = m_materializer->make(i, parentPrototype, parentObject);
    }
    m_prototypes[i] = std::move(made.prototype);
    m_interfaceObjects[i] = std::move(made.interfaceObject);
    m_materialized++;
}

JSObjectRef JSCCx::rawPrototype(uint16_t iface) {
    this->materialize(iface);
    return jsc::object(jsc::raw(m_prototypes[iface]));
}

Local JSCCx::interfaceObject(uint16_t iface) {
    this->materialize(iface);
    return Local(m_interfaceObjects[iface]);
}

Local JSCCx::prototype(uint16_t iface) {
    this->materialize(iface);
    return Local(m_prototypes[iface]);
}

int JSCCx::interfaceOf(const Local& value) {
    if (PlatformObject* payload = this->payloadOf(value)) {
        return int(payload->interfaceIndex());
    }
    // The global is an object of the [Global] interface's class before its payload is attached (createGlobal).
    return m_globalInterface >= 0 && jsc::raw(value) == jsc::raw(m_global) ? m_globalInterface : -1;
}

PlatformObject* JSCCx::payloadOf(const Local& value) {
    JSValueRef v = jsc::raw(value);
    // The brand first: natives, the realm's objects and the global of a table without [Global] carry other private data.
    if (!JSValueIsObjectOfClass(m_ctx, v, m_platformClass)) {
        // A named exotic object is its Proxy.
        return JSValueIsObject(m_ctx, v) ? m_heap->proxyPayload(v) : nullptr;
    }
    return static_cast<PlatformObject*>(JSObjectGetPrivate(jsc::object(v)));
}

void JSCCx::defineInstanceMembers(const Local& object, uint16_t iface) {
    if (m_hasUnforgeable[iface]) {
        m_materializer->defineUnforgeableMembers(object, iface);
    }
}

void JSCCx::installGlobalMembers(uint16_t iface) {
    if (int(iface) != m_globalInterface) {
        throw std::logic_error("installGlobalMembers: not the table's [Global] interface");
    }
    this->materialize(iface);
    m_materializer->installGlobalMembers(iface);
}

void JSCCx::attachGlobalPayload(PlatformObject* payload) {
    JSObjectRef global = jsc::object(jsc::raw(m_global));
    if (m_globalInterface < 0 || !JSObjectSetPrivate(global, payload)) {
        throw std::logic_error("attachGlobalPayload: the table has no [Global] interface");
    }
    payload->attach(m_global.bits(), this->heap(), uint16_t(m_globalInterface));
    JSCAdoptingTracer tracer(*m_heap, *payload);
    payload->trace(tracer);
}

Value JSCCx::newPlatformObject(uint16_t iface, PlatformObject* payload) {
    m_heap->reap(this->runtime());
    // The prototype first (it can throw): once JSObjectMake has run, the object owns the payload.
    JSObjectRef proto = this->rawPrototype(iface);
    const ExoticHooks* exotic = this->exoticHooks(iface);
    const bool named = exotic && exotic->kind == ExoticKind::Named;
    if (named && !m_namedHandler.context()) {
        m_namedHandler = Value(this->makeNamedHandler());
    }
    JSObjectRef object = JSObjectMake(m_ctx, this->classFor(iface), payload);
    JSValueProtect(m_ctx, object);
    Value result = Value::adoptBits(this, jsc::bits(object));
    JSObjectSetPrototype(m_ctx, object, proto);
    if (named) {
        // The object script sees is the Proxy; the payload stays the own object's (its finalizer's).
        JSValueRef exception = nullptr;
        const JSValueRef arguments[2] = {object, jsc::raw(m_namedHandler)};
        JSValueRef proxy = JSObjectCallAsFunction(m_ctx, this->realm(Realm::MakeProxy), nullptr, 2, arguments, &exception);
        if (exception) {
            // The caller frees the payload: the object no longer owns it.
            JSObjectSetPrivate(object, nullptr);
            this->raise(exception);
        }
        result = Value(this->local(proxy));
        m_heap->registerProxy(proxy, payload);
    }
    payload->attach(result.bits(), this->heap(), iface);
    // Edges its constructor set were roots until now.
    JSCAdoptingTracer tracer(*m_heap, *payload);
    payload->trace(tracer);
    return result;
}

void JSCCx::collectGarbage() {
#if defined(WR_JSC_SYNCHRONOUS_COLLECTION)
    JSSynchronousGarbageCollectForDebugging(m_ctx);
#else
    // Release builds (nothing there calls this but a test hook): the public request, which JSC may defer.
    JSGarbageCollect(m_ctx);
#endif
    m_heap->reap(this->runtime());
}

uint64_t JSCCx::heapBytes() {
    m_heap->reap(this->runtime());
    return m_heap->account().usedBytes();
}

HeapStatistics JSCCx::heapStatistics() {
    m_heap->reap(this->runtime());
    return HeapStatistics{int64_t(this->runtime().liveObjects()), 0, int64_t(m_heap->account().usedBytes())};
}

void JSCCx::attachAtomTable(std::unique_ptr<AtomTable> table) {
    m_atoms = std::move(table);
    m_atoms->setEngineKeyRelease([this](uint32_t key) {
        JSStringRelease(m_atomKeys[key - 1]);
        m_atomKeys[key - 1] = nullptr;
        m_freeAtomKeys.push_back(key);
    });
}

JSStringRef JSCCx::propertyKey(AtomId id) {
    uint32_t key = m_atoms->engineKey(id);
    if (!key) {
        const StringView view = m_atoms->text(id).view();
        std::u16string units;
        units.reserve(view.length);
        for (uint32_t i = 0; i < view.length; i++) {
            units.push_back(view.latin1 ? char16_t(view.latin1[i]) : char16_t(view.utf16[i]));
        }
        JSStringRef made = JSStringCreateWithCharacters(reinterpret_cast<const JSChar*>(units.data()), units.size());
        if (!m_freeAtomKeys.empty()) {
            key = m_freeAtomKeys.back();
            m_freeAtomKeys.pop_back();
            m_atomKeys[key - 1] = made;
        } else {
            m_atomKeys.push_back(made);
            key = uint32_t(m_atomKeys.size());
        }
        m_atoms->setEngineKey(id, key);
    }
    return m_atomKeys[key - 1];
}

} // namespace wr
