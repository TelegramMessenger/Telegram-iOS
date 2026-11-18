// The JSC backend's engine context (spec §4, §8; M2): one context group, its global context and the runtime's
// interfaces over the value-API glue, made by the neutral materializer. The realm's own functions the backend relies on
// are taken by a script run before any widget script (JSCRealm.cpp), so a widget that replaces a built-in changes
// nothing of ours. Its handles to JSC (jsc::raw, jsc::local) are for the backend's own files and tests (JSCValues.h).
#pragma once

#include <JavaScriptCore/JavaScriptCore.h>
#include <pthread.h>

#include <array>
#include <deque>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

#include "Sources/Engine/AtomTable.h"
#include "Sources/Engine/Cx.h"
#include "Sources/Engine/Hooks.h"
#include "Sources/Engine/Interfaces.h"
#include "Sources/Engine/JSC/JSCHeap.h"
#include "Sources/Engine/Materialize.h"
#include "Sources/Engine/Value.h"

namespace wr {

class JSCCx;

/// What a native JSC object stands for (its private data): the function or constructor it calls, or what a lazy global
/// makes. Freed by the object's finalizer.
struct JSCNative {
    enum class Kind : uint8_t { Function, Closure, Constructor, LazyGlobal, LazyInterface, Job };
    Kind kind;
    JSCCx* cx = nullptr;
    int magic = 0;
    uint16_t iface = 0;
    uintptr_t data = 0;
    NativeFunction function = nullptr;
    NativeClosure closure = nullptr;
    NativeConstructor constructor = nullptr;
    LazyGlobal lazy = nullptr;
    NativeJob job = nullptr;
    /// A closure's value: kept alive by the realm's WeakMap entry for the function, so not a root.
    JSValueRef closureData = nullptr;
};

class JSCCx final : public Cx {
public:
    /// Throws std::invalid_argument for a table without the value-API glue (JSC runs only that glue).
    static std::unique_ptr<JSCCx> create(Runtime& runtime, const EngineOptions& options, EngineHooks& hooks);
    /// Tests only: the next create fails after its realm script, as one an older JSC refused would.
    static inline bool failNextCreateForTesting = false;
    ~JSCCx() override;
    EngineKind kind() const override { return EngineKind::JSC; }
    Glue glue() const override { return Glue::ValueAPI; }
    JSGlobalContextRef context() const { return m_ctx; }
    JSCHeap& jscHeap() { return *m_heap; }
    EngineHooks& hooks() { return m_hooks; }

    // The engine's state.
    void setStopped() noexcept override;
    void setMemoryLimit(size_t bytes) override { m_heap->account().setLimit(bytes); }
    void enterThread() override {}
    void setRandomSeed(uint64_t seed) override;
    void pinHostClock() override;
    uint64_t heapBytes() override;
    HeapStatistics heapStatistics() override;

    // Interfaces.
    int interfaceOf(const Local& value) override;
    PlatformObject* payloadOf(const Local& value) override;
    Local interfaceObject(uint16_t iface) override;
    Local prototype(uint16_t iface) override;
    size_t materializedCount() const override { return m_materialized; }
    void defineInstanceMembers(const Local& object, uint16_t iface) override;
    void installGlobalMembers(uint16_t iface) override;
    void attachGlobalPayload(PlatformObject* payload) override;
    void defineLazyGlobal(const char* name, LazyGlobal make, uintptr_t data) override;
    void setGlobal(const char* name, const Local& value, bool fixed) override;

    // Values.
    Local undefined() override;
    Local null() override;
    Local boolean(bool value) override;
    Local number(double value) override;
    Local string(const String& value) override;
    Local newObject() override;
    Local newObjectWithPrototype(const Local& prototype) override;
    Local newArray() override;
    Local newError(ErrorKind kind, std::string_view message) override;
    Local newPlainError() override;
    Local newFunction(NativeFunction function, const char* name, int length, int magic) override;
    Local newClosure(NativeClosure function, const char* name, int length, const Local& data) override;
    Local newConstructor(NativeConstructor function, const char* name, int length) override;
    Value newPlatformObject(uint16_t iface, PlatformObject* payload) override;

    // Tests.
    ValueType typeOf(const Local& value) override;
    bool isFunction(const Local& value) override;
    bool isArray(const Local& value) override;
    bool isError(const Local& value) override;
    bool isProxy(const Local& value) override;
    bool isMap(const Local& value) override;
    bool isSet(const Local& value) override;
    bool isSymbol(const Local& value) override;
    bool isOrdinaryObject(const Local& value) override;
    bool strictEquals(const Local& a, const Local& b) override;

    // Conversions.
    double toNumber(const Local& value) override;
    bool toBoolean(const Local& value) override;
    String toString(const Local& value) override;
    String toStringPrefix(const Local& value, size_t maxUnits) override;
    int64_t toInt64(const Local& value) override;

    // Names and properties.
    void attachAtomTable(std::unique_ptr<AtomTable> table) override;
    Local get(const Local& object, std::string_view name) override;
    Local get(const Local& object, uint32_t index) override;
    Local get(const Local& object, const Atom& key) override;
    Local get(const Local& object, const Local& key) override;
    void set(const Local& object, std::string_view name, const Local& value) override;
    void set(const Local& object, uint32_t index, const Local& value) override;
    void defineData(const Local& object, std::string_view name, const Local& value, uint8_t flags) override;
    void defineData(const Local& object, const Atom& key, const Local& value, uint8_t flags) override;
    void defineData(const Local& object, const Local& key, const Local& value, uint8_t flags) override;
    std::optional<Local> ownDataProperty(const Local& object, std::string_view name) override;
    bool has(const Local& object, std::string_view name) override;
    bool has(const Local& object, const Atom& key) override;
    bool deleteProperty(const Local& object, std::string_view name) override;
    std::vector<String> ownStringKeys(const Local& object, bool enumerableOnly) override;
    void forEachOwnKey(const Local& object, bool enumerableOnly, const std::function<bool(const Local& key)>& visit) override;
    void freeze(const Local& object) override;
    void defineToStringTag(const Local& object, std::string_view tag) override;
    Local prototypeOf(const Local& object) override;
    void setPrototypeOf(const Local& object, const Local& prototype) override;
    Local globalObject() override;
    Local iteratorMethod(const Local& object) override;
    Local intrinsic(Intrinsic which) override;
    Local wellKnownSymbol(WellKnownSymbol which) override;
    void defineConstructorLinks(const Local& constructor, const Local& prototype) override;
    void defineConstructorPrototype(const Local& constructor, const Local& prototype) override;
    void defineAccessor(const Local& object, std::string_view name, const Local& getter, const Local& setter, uint8_t flags) override;
    void definePairIteration(const Local& prototype, uint16_t iface) override;
    std::optional<Local> cloneBuiltinObject(const Local& object) override;
    Local proxyTarget(const Local& proxy) override;

    // Calls.
    Local call(const Local& function, const Local& thisArg, std::span<const Local> args) override;
    Local callWithValues(const Local& function, const Local& thisArg, std::span<const Value> args) override;
    Local construct(const Local& constructor, std::span<const Local> args) override;
    Local jsonStringify(const Local& value) override;

    // Binary data.
    BufferSourceBytes bufferSourceBytes(const Local& value) override;
    Local newArrayBufferCopy(std::span<const uint8_t> bytes) override;
    Local newUint8ArrayCopy(std::span<const uint8_t> bytes) override;
    Local newUint8ClampedArray(size_t length) override;
    bool isUint8ClampedArray(const Local& value) override;
    std::optional<TypedArrayView> typedArray(const Local& value) override;
    Local newTypedArray(TypedArrayKind kind, const Local& buffer, size_t byteOffset, size_t length) override;
    bool isArrayBuffer(const Local& value) override;
    bool isDataView(const Local& value) override;

    // Exceptions.
    [[noreturn]] void throwError(ErrorKind kind, std::string_view message) override;
    [[noreturn]] void throwValue(const Local& value) override;
    [[noreturn]] void throwDOMException(const char* name, std::string_view message) override;
    Local takeException() override;
    bool hasException() const override { return m_pending.context() != nullptr; }
    ExceptionKind exceptionKind(const Local& exception) override;

    // Promises and jobs.
    PromiseCapability newPromise() override;
    PromiseState promiseState(const Local& value) override;
    Local promiseResult(const Local& promise) override;
    void markPromiseHandled(const Local& promise) override;
    void enqueueJob(NativeJob job, std::span<const Local> args) override;
    bool hasPendingJobs() override { return !m_hostJobs.empty() || !m_failedJobs.empty(); }
    bool runsMicrotasksOnReturn() const override { return m_glueDepth == 0; }
    bool runOneJob() override;

    // Scripts.
    Local evaluate(std::string_view source, const char* filename, ScriptKind kind) override;
    std::optional<ErrorLocation> errorLocation(const Local& error) override;
    void collectGarbage() override;

    // The backend's.
    /// A Local over `v` (nullptr: undefined).
    Local local(JSValueRef v);
    /// `v`, or Thrown with `exception` pending when JSC reported one.
    Local checked(JSValueRef v, JSValueRef exception);
    /// Makes `exception` pending and throws Thrown.
    [[noreturn]] void raise(JSValueRef exception);
    /// Throws Thrown when JSC reported `exception`.
    void check(JSValueRef exception) {
        if (exception) {
            this->raise(exception);
        }
    }
    /// The object `v` is, or a TypeError ("cannot convert to an object") for null and undefined; a primitive boxed.
    JSObjectRef toObject(const Local& v);
    /// The property key JSC knows a name of the runtime's table by (made at first use, released with the entry).
    JSStringRef propertyKey(AtomId id);
    /// A JSC string of `name` (cached: the runtime's names come from a fixed set of literals).
    JSStringRef nameKey(std::string_view name);
    /// Interface `iface`'s prototype, made on first use.
    JSObjectRef rawPrototype(uint16_t iface);
    /// The functions the realm took before any widget script (JSCRealm.cpp).
    enum class Realm : uint8_t {
        DefineData,
        DefineAccessor,
        DefineLazy,
        MakeConstructor,
        OwnDataProperty,
        IsMap,
        IsSet,
        IsError,
        IsDataView,
        IsOrdinary,
        IsPromise,
        CloneBuiltin,
        CallWithThis,
        GetPrototypeOf,
        SetPrototypeOf,
        Freeze,
        OwnKeys,
        PropertyIsEnumerable,
        PromiseThen,
        MapConstructor,
        MapSet,
        MapDelete,
        WeakMapConstructor,
        WeakMapSet,
        ArrayBufferConstructor,
        DataViewBuffer,
        DataViewByteOffset,
        DataViewByteLength,
        FunctionPrototype,
        NotCloneable,
        NoProperty,
        ErrorConstructor,
        TypeErrorConstructor,
        RangeErrorConstructor,
        SyntaxErrorConstructor,
        ReferenceErrorConstructor,
        DOMExceptionConstructor,
        SymbolIterator,
        SymbolToStringTag,
        SymbolUnscopables,
        LinkConstructor,
        SeedRandom,
        IterResult,
        MakeNamedHandler,
        MakeProxy,
        QueueJob,
        ArrayBufferDetached,
        AttachEdges,
        PinDate,
        ToNumber,
        Count
    };
    JSObjectRef realm(Realm which) const { return const_cast<JSObjectRef>(reinterpret_cast<const OpaqueJSValue*>(jsc::ref(m_realm[size_t(which)].bits()))); }
    JSValueRef realmValue(Realm which) const { return jsc::ref(m_realm[size_t(which)].bits()); }
    /// Calls a realm function with `self` (nullptr: undefined) and the arguments. Throws Thrown.
    JSValueRef callRealm(Realm which, std::initializer_list<JSValueRef> args);
    /// The native object for `native` (taken over): a function of the realm (Function.prototype, `name`, `length`), or,
    /// for one no script sees as such (a lazy global's maker), a bare callable.
    JSObjectRef makeNative(JSCNative* native, const char* name, int length, bool asFunction = true);
    /// Interface `iface`'s object made (the value-API materializer), its parents first.
    void materialize(uint16_t iface);
    /// The value-API glue's exotic hooks of interface `iface` (nullptr for an ordinary one).
    const ExoticHooks* exoticHooks(uint16_t iface) const;
    /// The pair iterator's parts (JSCPairIterators.cpp).
    JSClassRef pairIteratorClass(uint16_t iface);
    JSObjectRef pairIteratorPrototype(uint16_t iface) { return jsc_object(m_pairIteratorPrototypes[iface]); }
    const PairIterationHooks& pairHooks(uint16_t iface) const { return *m_table->valueAPI->interfaces[iface].pairIteration; }
    const InterfaceTable& table() const { return *m_table; }
    /// Keeps `value` alive as long as `holder` lives, with no root (the realm's WeakMap of edges).
    void holdFor(JSObjectRef holder, JSValueRef value);
    /// Whether a stop latched: every entry and every binding call is refused from then on.
    bool isStopped() const { return m_stopped; }
    /// An error for a refused entry or binding (the stop's): uncatchable to the host, as every exception once stopped
    /// is; script that gets it from a binding can catch it (JSC cannot terminate script).
    JSValueRef interruptedError();
    /// A RangeError for a binding refused at the end of the native stack (JSCGlue.h).
    JSValueRef stackOverflowError();
    /// Binding calls JSC is in (JSCGlue.h): 0 when no script is on the stack, where a native job waits for the runtime's
    /// checkpoint rather than running inside JSC's next drain.
    int& glueDepth() { return m_glueDepth; }
    /// The runtime's check (EngineHooks::check), when 5 ms of the thread's CPU passed since the last: as script calls a
    /// binding (JSCGlue.h) or a native job, and as an entry returns to host code. JSC's public API cannot interrupt
    /// script, so these are the only places a check runs: script that calls no binding and does not return is never
    /// checked (Tests/JSC/Expectations.md).
    void checkIfDue() noexcept;
    /// A native job that failed inside JSC's drain: reported at the runtime's checkpoint (runOneJob).
    void noteJobFailure(JSValueRef exception) { m_failedJobs.push_back(Value(this->local(exception))); }
    /// The indexed exotic class's callbacks (JSCExotic.cpp).
    static const JSClassDefinition& indexedClassDefinition();
    /// The traps a named exotic object's Proxy shares, over the natives of JSCExotic.cpp.
    Local makeNamedHandler();

private:
    JSCCx(Runtime& runtime, const EngineOptions& options, EngineHooks& hooks);
    /// An entry's result: once stopped, the stop's uncatchable error whatever JSC answered.
    Local entryResult(JSValueRef result, JSValueRef exception);
    void refuseIfStopped();
    /// A native job queued with no script on the stack, for the runtime's checkpoint.
    struct HostJob {
        NativeJob job;
        std::vector<Value> args;
    };
    static JSObjectRef jsc_object(const Value& v) { return const_cast<JSObjectRef>(reinterpret_cast<const OpaqueJSValue*>(jsc::ref(v.bits()))); }
    JSClassRef classFor(uint16_t iface);
    enum class ClassKind : uint8_t { Platform, Indexed, Global, Native, PairIterator };
    /// The process's class of `kind` named `name` (made once, never released).
    static JSClassRef processClass(const std::string& name, ClassKind kind);
    static JSClassRef platformBaseClass();

    EngineHooks& m_hooks;
    const InterfaceTable* m_table;
    std::unique_ptr<JSCHeap> m_heap;
    JSContextGroupRef m_group = nullptr;
    JSGlobalContextRef m_ctx = nullptr;
    JSClassRef m_platformClass = nullptr;
    JSClassRef m_globalClass = nullptr;
    JSClassRef m_nativeClass = nullptr;
    /// Each interface's (classFor) and its pair iterator's, made on first use.
    std::vector<JSClassRef> m_interfaceClasses;
    std::vector<JSClassRef> m_pairIteratorClasses;
    int m_globalInterface = -1;
    std::unique_ptr<AtomTable> m_atoms;
    std::vector<JSStringRef> m_atomKeys;
    std::vector<uint32_t> m_freeAtomKeys;
    std::unordered_map<std::string, JSStringRef> m_names;
    // Values (roots) go before the heap: declared after it.
    Value m_pending;
    Value m_global;
    /// The realm's WeakMap a closure's data and a pair iterator's target are held through (holdFor).
    Value m_edgeTable;
    /// The named exotic objects' Proxy handler (made with the first).
    Value m_namedHandler;
    /// The [Global] interface's prototype object: the global class's automatic prototype (JSC's global has an
    /// immutable [[Prototype]], so this is the only object that can be it).
    Value m_globalPrototype;
    std::array<Value, size_t(Realm::Count)> m_realm;
    std::array<Value, size_t(Intrinsic::Count)> m_intrinsics;
    std::vector<Value> m_prototypes;
    std::vector<Value> m_interfaceObjects;
    std::vector<Value> m_pairIteratorPrototypes;
    std::vector<bool> m_hasUnforgeable;
    size_t m_materialized = 0;
    std::unique_ptr<Materializer> m_materializer;
    bool m_stopped = false;
    int m_glueDepth = 0;
    /// checkIfDue's pacing: the uptime it last read the thread's CPU at, and the last check's CPU reading and thread.
    uint64_t m_lastProbeNs = 0;
    uint64_t m_lastCheckCpuNs = 0;
    pthread_t m_lastCheckThread = nullptr;
    bool m_checkedOnce = false;
    /// A seeded Math.random's state (setRandomSeed): QuickJS's xorshift64*.
    uint64_t m_randomState = 1;
    std::deque<HostJob> m_hostJobs;
    std::deque<Value> m_failedJobs;
};

} // namespace wr
