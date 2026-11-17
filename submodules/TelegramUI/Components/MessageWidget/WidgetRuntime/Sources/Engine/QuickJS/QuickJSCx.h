// The QuickJS backend's engine context, and its handles to the QuickJS context and runtime behind it (qjs::raw,
// qjs::rawRuntime) for the backend's own files and tests.
#pragma once

#include <array>
#include <memory>
#include <vector>

#include "quickjs.h"
#include "Sources/Engine/AtomTable.h"
#include "Sources/Engine/Cx.h"
#include "Sources/Engine/Hooks.h"
#include "Sources/Engine/Materialize.h"
#include "Sources/Engine/Interfaces.h"
#include "Sources/Engine/QuickJS/QuickJSHeap.h"

namespace wr {

class QuickJSCx final : public Cx {
public:
    /// The engine for `runtime` (QuickJSEngine.cpp): the QuickJS runtime and context, one class per interface of
    /// `options.interfaces`, the [Global] interface's class for the global object (quickjs-ng change 6), lazy interface
    /// objects and prototypes (changes 3 and 4), the time and random hooks (7), the stop (8, 10), the memory hook (9),
    /// and no module loader. `hooks` outlives the context.
    static std::unique_ptr<QuickJSCx> create(Runtime& runtime, const EngineOptions& options, EngineHooks& hooks);
    ~QuickJSCx() override;
    EngineKind kind() const override { return EngineKind::QuickJS; }
    Glue glue() const override { return m_glue; }
    JSContext* context() const { return m_ctx; }
    const InterfaceTable& interfaces() const { return *m_table; }

    // The engine's state (QuickJSEngine.cpp).
    void setStopped() noexcept override { JS_SetStopped(m_rt); }
    void setMemoryLimit(size_t bytes) override { JS_SetMemoryLimit(m_rt, bytes); }
    void enterThread() override { JS_UpdateStackTop(m_rt); }
    void setRandomSeed(uint64_t seed) override { JS_SetRandomSeed(m_ctx, seed); }
    void pinHostClock() override {}
    HeapStatistics heapStatistics() override {
        JSMemoryUsage usage;
        JS_ComputeMemoryUsage(m_rt, &usage);
        return HeapStatistics{usage.obj_count, usage.malloc_count, usage.malloc_size};
    }
    uint64_t heapBytes() override {
        JSMemoryUsage usage;
        JS_ComputeMemoryUsage(m_rt, &usage);
        return usage.malloc_size > 0 ? uint64_t(usage.malloc_size) : 0;
    }

    // Interfaces (QuickJSEngine.cpp, QuickJSInterfaces.cpp).
    int interfaceOf(const Local& value) override;
    PlatformObject* payloadOf(const Local& value) override;
    Local interfaceObject(uint16_t iface) override;
    Local prototype(uint16_t iface) override;
    size_t materializedCount() const override { return m_materialized; }
    void defineInstanceMembers(const Local& object, uint16_t iface) override;
    void installGlobalMembers(uint16_t iface) override;
    void attachGlobalPayload(PlatformObject* payload) override;
    void defineLazyGlobal(const char* name, LazyGlobal make, uintptr_t data = 0) override;
    void setGlobal(const char* name, const Local& value, bool fixed) override;
    ExceptionKind exceptionKind(const Local& exception) override;
    PromiseState promiseState(const Local& value) override;
    Local promiseResult(const Local& promise) override;
    void markPromiseHandled(const Local& promise) override;

    /// The interface index of a platform object of this context, or -1.
    int interfaceOf(JSValueConst v) const;
    JSClassID classId(uint16_t iface) const { return m_firstClassId + iface; }
    /// Borrowed; made on first use. Throws Thrown.
    JSValueConst rawInterfaceObject(uint16_t iface);
    JSValueConst rawPrototype(uint16_t iface);
    /// The atom of entry `id` of the table's name list. Borrowed.
    /// The well-known @@iterator, taken when the context was made (a script cannot replace it). Borrowed.
    JSAtom iteratorSymbol() const { return m_iterator; }
    /// Built-in functions taken when the context was made, before any script ran: the host reads a DataView and walks a
    /// Map or a Set through these, so a script that redefines DataView.prototype's accessors or replaces Map.prototype's
    /// methods cannot change what it reads (V5a final review, C2 and C3). Number.prototype.valueOf,
    /// BigInt.prototype.valueOf and Date.prototype.getTime are ECMA-402's thisNumberValue, thisBigIntValue and
    /// thisTimeValue (V5b).
    using Intrinsic = wr::Intrinsic;
    /// Borrowed.
    JSValueConst rawIntrinsic(Intrinsic which) const { return m_intrinsics[size_t(which)]; }

    // The value API (QuickJSCxValueAPI.cpp).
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
    Local newFunction(NativeFunction function, const char* name, int length, int magic = 0) override;
    Local newClosure(NativeClosure function, const char* name, int length, const Local& data) override;
    Local newConstructor(NativeConstructor function, const char* name, int length) override;
    void attachAtomTable(std::unique_ptr<AtomTable> table) override;
    /// The QuickJS atom of a name of the runtime's table, made at first use and kept with the entry (borrowed).
    JSAtom propertyKey(AtomId id);
    /// The constructors newConstructor made, by the magic their trampoline is given.
    const std::vector<NativeConstructor>& constructors() const { return m_constructors; }
    Value newPlatformObject(uint16_t iface, PlatformObject* payload) override;
    ValueType typeOf(const Local& value) override;
    bool isFunction(const Local& value) override;
    bool isArray(const Local& value) override;
    bool isError(const Local& value) override;
    bool isProxy(const Local& value) override;
    bool isMap(const Local& value) override;
    bool isSet(const Local& value) override;
    bool strictEquals(const Local& a, const Local& b) override;
    double toNumber(const Local& value) override;
    bool toBoolean(const Local& value) override;
    String toString(const Local& value) override;
    String toStringPrefix(const Local& value, size_t maxUnits) override;
    int64_t toInt64(const Local& value) override;
    Local get(const Local& object, std::string_view name) override;
    Local get(const Local& object, uint32_t index) override;
    Local get(const Local& object, const Atom& key) override;
    Local get(const Local& object, const Local& key) override;
    void set(const Local& object, std::string_view name, const Local& value) override;
    void set(const Local& object, uint32_t index, const Local& value) override;
    void defineData(const Local& object, std::string_view name, const Local& value, uint8_t flags) override;
    void defineData(const Local& object, const Atom& key, const Local& value, uint8_t flags) override;
    void defineData(const Local& object, const Local& key, const Local& value, uint8_t flags) override;
    bool has(const Local& object, std::string_view name) override;
    bool has(const Local& object, const Atom& key) override;
    bool deleteProperty(const Local& object, std::string_view name) override;
    std::vector<String> ownStringKeys(const Local& object, bool enumerableOnly) override;
    void freeze(const Local& object) override;
    void defineToStringTag(const Local& object, std::string_view tag) override;
    Local prototypeOf(const Local& object) override;
    void setPrototypeOf(const Local& object, const Local& prototype) override;
    Local globalObject() override;
    Local iteratorMethod(const Local& object) override;
    Local proxyTarget(const Local& proxy) override;
    Local call(const Local& function, const Local& thisArg, std::span<const Local> args) override;
    Local callWithValues(const Local& function, const Local& thisArg, std::span<const Value> args) override;
    Local construct(const Local& constructor, std::span<const Local> args) override;
    Local jsonStringify(const Local& value) override;
    BufferSourceBytes bufferSourceBytes(const Local& value) override;
    Local newArrayBufferCopy(std::span<const uint8_t> bytes) override;
    Local newUint8ArrayCopy(std::span<const uint8_t> bytes) override;
    Local newUint8ClampedArray(size_t length) override;
    bool isUint8ClampedArray(const Local& value) override;
    std::optional<TypedArrayView> typedArray(const Local& value) override;
    Local newTypedArray(TypedArrayKind kind, const Local& buffer, size_t byteOffset, size_t length) override;
    bool isArrayBuffer(const Local& value) override;
    bool isDataView(const Local& value) override;
    bool isSymbol(const Local& value) override;
    bool isOrdinaryObject(const Local& value) override;
    std::optional<Local> ownDataProperty(const Local& object, std::string_view name) override;
    void forEachOwnKey(const Local& object, bool enumerableOnly, const std::function<bool(const Local& key)>& visit) override;
    Local intrinsic(Intrinsic which) override;
    Local wellKnownSymbol(WellKnownSymbol which) override;
    void defineConstructorLinks(const Local& constructor, const Local& prototype) override;
    void defineConstructorPrototype(const Local& constructor, const Local& prototype) override { this->defineData(constructor, "prototype", prototype, 0); }
    void defineAccessor(const Local& object, std::string_view name, const Local& getter, const Local& setter, uint8_t flags) override;
    void definePairIteration(const Local& prototype, uint16_t iface) override;
    std::optional<Local> cloneBuiltinObject(const Local& object) override;
    [[noreturn]] void throwError(ErrorKind kind, std::string_view message) override;
    [[noreturn]] void throwValue(const Local& value) override;
    [[noreturn]] void throwDOMException(const char* name, std::string_view message) override;
    Local takeException() override;
    bool hasException() const override;
    PromiseCapability newPromise() override;
    void enqueueJob(NativeJob job, std::span<const Local> args) override;
    bool hasPendingJobs() override;
    bool runsMicrotasksOnReturn() const override { return false; }
    bool runOneJob() override;
    Local evaluate(std::string_view source, const char* filename, ScriptKind kind) override;
    std::optional<ErrorLocation> errorLocation(const Local& error) override;
    void collectGarbage() override;

private:
    QuickJSCx(Runtime& runtime, const EngineOptions& options, EngineHooks& hooks);
    /// A value QuickJS handed over, or Thrown for its exception marker.
    Local wrap(JSValue owned);

    void materialize(uint16_t iface);
    /// The function of member `member` of `iface`, made once and kept: the method, the getter, or (`setter`) the
    /// setter, JS_UNDEFINED when the attribute has none. Borrowed. Throws Thrown.
    JSValueConst memberFunction(uint16_t iface, uint16_t member, bool setter);
    /// Defines member `member` of `iface` on `object` with `flags`: a method as a data property of its function, an
    /// attribute as an accessor of its getter and setter. Throws Thrown.
    void defineMember(JSValueConst object, uint16_t iface, uint16_t member, int flags);
    /// Defines the [LegacyUnforgeable] members of iface and its ancestors as own properties of `object`. One function
    /// per member serves every instance (WebIDL: the same getter for every object). Throws Thrown.
    void defineUnforgeableMembers(JSValueConst object, uint16_t iface);
    /// WebIDL "define the iteration methods" for a pair iterator (QuickJSPairIterators.cpp): entries, keys, values and
    /// forEach on `proto`, @@iterator the same function as entries, and the interface's iterator prototype ("<name>
    /// Iterator", inheriting %IteratorPrototype%, with next). Throws Thrown.
    void definePairIteration(uint16_t iface, JSValueConst proto);
    /// The pair iterator's source through the glue the context runs (QuickJS's or the value API's hooks).
    uint32_t pairLength(uint16_t iface, JSValueConst target);
    void pairAt(uint16_t iface, JSValueConst target, uint32_t index, JSValue* key, JSValue* value);
    /// The exotic methods of a value-API interface (QuickJSValueAPIExotic.cpp): QuickJS's calls made to its hooks.
    static const JSClassExoticMethods* valueAPIExotic(ExoticKind kind);
    static JSValue pairIteratorMethod(JSContext* jsctx, JSValueConst thisVal, int argc, JSValueConst* argv, int magic);
    static JSValue pairForEach(JSContext* jsctx, JSValueConst thisVal, int argc, JSValueConst* argv, int magic);
    static JSValue pairIteratorNext(JSContext* jsctx, JSValueConst thisVal, int argc, JSValueConst* argv, int magic);
    static JSValue hostAutoInit(JSContext* jsctx, JSValueConst obj, JSAtom prop, void* opaque);
    static JSValue classProtoInit(JSContext* jsctx, JSClassID classId);
    /// QuickJS's interrupt handler: the runtime's check (EngineHooks::check), exactly once per call.
    static int interrupt(JSContext* jsctx, void* opaque);
    static void trackRejection(JSContext* jsctx, JSValueConst promise, JSValueConst reason, bool isHandled, void* opaque) noexcept;
    /// QuickJS's hook for an allocation refused at the memory limit (quickjs-ng change 9). Whatever the refusal throws
    /// (QuickJS's out-of-memory error, built with the limit lifted) cannot be caught once the stop latched, and a
    /// promise propagates it rather than rejecting with it (change 10); the next interrupt poll, which the refusal makes
    /// the very next one, stops the widget. It runs inside the allocator: no allocation, no script.
    static void memoryLimitRefused(JSRuntime* rt, void* opaque) noexcept;
    /// QuickJS's module normalize hook, with no loader: every specifier of every import (static, or import()) is refused
    /// here, and counted. QuickJS calls it first (js_host_resolve_imported_module), before it looks the name up among
    /// the modules it keeps loaded, which would find an earlier module script by its URL. Throws QuickJS's own message,
    /// reading at most 200 bytes of the name; allocates only that error, runs no script and opens nothing.
    static char* refuseModule(JSContext* jsctx, const char* baseName, const char* name, void* opaque) noexcept;
    /// QuickJS's wall clock (Date).
    static double wallClock(void* opaque) noexcept;
    /// Whether `exception` is QuickJS's out-of-memory error. Reads its own `message` without running script or
    /// allocating.
    bool isOutOfMemory(JSValueConst exception);

    EngineHooks& m_hooks;
    const InterfaceTable* m_table;
    /// Which glue builds the interfaces (EngineOptions::glue): QuickJS's own, or the value API's through the neutral
    /// materializer.
    Glue m_glue = Glue::Engine;
    /// The neutral materializer, with the value-API glue.
    std::unique_ptr<Materializer> m_materializer;
    JSRuntime* m_rt = nullptr;
    JSContext* m_ctx = nullptr;
    std::unique_ptr<QuickJSHeap> m_heap;
    JSClassID m_firstClassId = 0;
    std::vector<JSValue> m_prototypes;
    std::vector<JSValue> m_interfaceObjects;
    std::vector<NativeConstructor> m_constructors;
    std::unique_ptr<AtomTable> m_atoms;
    /// The class of a plain object (isOrdinaryObject), taken at startup.
    JSClassID m_plainClass = 0;
    size_t m_materialized = 0;
    JSAtom m_toStringTag = JS_ATOM_NULL;
    JSAtom m_iterator = JS_ATOM_NULL;
    JSAtom m_unscopables = JS_ATOM_NULL;
    JSAtom m_message = JS_ATOM_NULL;
    JSValue m_arrayValues = JS_UNDEFINED;
    JSValue m_arrayKeys = JS_UNDEFINED;
    JSValue m_arrayEntries = JS_UNDEFINED;
    JSValue m_arrayForEach = JS_UNDEFINED;
    std::array<JSValue, size_t(Intrinsic::Count)> m_intrinsics{};
    /// %IteratorPrototype%, taken when the context was made; the class of pair iterator objects, and each
    /// pair-iterable interface's iterator prototype (JS_UNDEFINED until materialized).
    JSValue m_iteratorPrototype = JS_UNDEFINED;
    JSClassID m_pairIteratorClass = 0;
    std::vector<JSValue> m_pairIteratorPrototypes;
    int m_globalInterface = -1;
    std::vector<bool> m_hasUnforgeable;
    /// The index of each interface's first member in m_memberFunctions / 2.
    std::vector<uint32_t> m_memberBase;
    /// Every member's function(s), made on first use: two slots per member (the method or getter, then the setter).
    std::vector<JSValue> m_memberFunctions;
    std::vector<std::pair<LazyGlobal, uintptr_t>> m_lazyGlobals;
};

namespace qjs {

/// The tag of a host auto-init entry on the global that stands for a [Global] interface's operation
/// (installGlobalMembers), as opposed to an interface object's entry, whose opaque is the interface index + 1 (below
/// 2^15 + 1). The rest of the value is (iface << 16) | member.
inline constexpr uintptr_t kGlobalMemberTag = uintptr_t(1) << 31;
/// The tag of a host auto-init entry on the global that stands for a lazy global (QuickJSCx::defineLazyGlobal); the rest
/// of the value is its index.
inline constexpr uintptr_t kLazyGlobalTag = uintptr_t(1) << 32;
static_assert(sizeof(uintptr_t) == 8, "kLazyGlobalTag needs a 64-bit opaque");

/// The QuickJS context behind `cx`.
inline JSContext* raw(Cx* cx) { return static_cast<QuickJSCx*>(cx)->context(); }
/// The engine context of a QuickJS context a Runtime made: the context's opaque is its QuickJSCx.
inline Cx* cx(JSContext* ctx) { return static_cast<QuickJSCx*>(JS_GetContextOpaque(ctx)); }
inline JSRuntime* rawRuntime(Cx* cx) { return JS_GetRuntime(raw(cx)); }
/// The backend's context behind `cx`.
inline QuickJSCx& engine(Cx* cx) { return *static_cast<QuickJSCx*>(cx); }
/// The engine context of a QuickJS runtime a QuickJSCx made (its opaque).
inline QuickJSCx& engine(JSRuntime* rt) { return *static_cast<QuickJSCx*>(JS_GetRuntimeOpaque(rt)); }
inline JSValueConst intrinsic(Cx* cx, QuickJSCx::Intrinsic which) { return engine(cx).rawIntrinsic(which); }
/// A global data property, taking over `owned` (Cx::setGlobal): writable and configurable, or neither (fixed).
void setGlobal(Cx* cx, const char* name, JSValue owned);
void setFixedGlobal(Cx* cx, const char* name, JSValue owned);

} // namespace qjs
} // namespace wr

// Every backend file maps C++ exceptions to QuickJS ones (after the declarations above, which it uses).
#include "Sources/Engine/QuickJS/QuickJSErrors.h"
