// One widget's engine context: what the runtime calls its engine through, the value API included (docs/superpowers/specs/
// 2026-11-16-message-widgets-replaceable-js-engine-design.md, §4). Every method that can fail throws Thrown with the
// engine's exception pending (Sources/Support/Errors.h); a stop shows as an exception no script catches.
#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <vector>

#include "Sources/Engine/Atom.h"
#include "Sources/Engine/Engine.h"

namespace wr {

class Atom;
class AtomTable;
class Heap;
class Local;
class PlatformObject;
class Value;
class String;
struct BufferSourceBytes;
struct ErrorLocation;
struct PromiseCapability;
struct TypedArrayView;

enum class ValueType : uint8_t { Undefined, Null, Boolean, Number, String, Symbol, BigInt, Object };
enum class ErrorKind : uint8_t { Error, TypeError, RangeError, SyntaxError, ReferenceError };
enum class ScriptKind : uint8_t { Classic, Module };
struct HeapStatistics {
    int64_t objects = 0;
    int64_t allocations = 0;
    int64_t bytes = 0;
};
/// A typed array's element type.
enum class TypedArrayKind : uint8_t { Uint8Clamped, Int8, Uint8, Int16, Uint16, Int32, Uint32, BigInt64, BigUint64, Float16, Float32, Float64 };
/// Built-in functions the engine took at startup, before any script ran: a widget that replaces the global or a
/// prototype's method does not change them (DataView's accessors, the collections' constructors and walks, valueOf and
/// getTime).
enum class Intrinsic : uint8_t {
    DataViewBuffer,
    DataViewByteOffset,
    DataViewByteLength,
    MapConstructor,
    MapEntries,
    MapSet,
    MapIteratorNext,
    SetConstructor,
    SetValues,
    SetAdd,
    SetIteratorNext,
    NumberValueOf,
    BigIntValueOf,
    DateGetTime,
    /// Object.prototype, the root interfaces' prototypes' prototype.
    ObjectPrototype,
    /// Array.prototype's iteration methods, which an indexed or value-iterable interface's prototype shares.
    ArrayValues,
    ArrayKeys,
    ArrayEntries,
    ArrayForEach,
    /// %IteratorPrototype%, a pair iterator prototype's prototype.
    IteratorPrototype,
    Count
};
/// The well-known symbols the bindings define properties with.
enum class WellKnownSymbol : uint8_t { Iterator, ToStringTag, Unscopables };
/// What an exception that reached C++ is (Runtime::classifyFatal): one a script can catch, the engine's out of memory,
/// or an error no script can catch (a stop's).
enum class ExceptionKind : uint8_t { Ordinary, OutOfMemory, Uncatchable };
enum class PromiseState : uint8_t { NotAPromise, Pending, Fulfilled, Rejected };
/// defineData's attributes.
enum PropertyFlags : uint8_t { Writable = 1, Enumerable = 2, Configurable = 4 };

/// A native function the engine calls: what it returns is the call's value; a C++ exception becomes a JS one. Every
/// backend calls it as a binding call (QuickJS: glue): inside a NativeFrame (Support/Errors.h) left normally when it
/// returns, so work queued for native exit (inserted scripts) runs then, and with its arguments on the stack (D14).
using NativeFunction = Local (*)(Cx* ctx, const Local& thisArg, std::span<const Local> args, int magic);
/// A native job (a microtask): a C++ exception becomes the job's failure.
using NativeJob = void (*)(Cx* ctx, std::span<const Local> args);
/// A native function with one value of its own (a closure's data), which the engine keeps alive with the function.
/// A native constructor, reached only through `new` (its new target); a plain call is a TypeError the engine throws.
using NativeConstructor = Local (*)(Cx* ctx, const Local& newTarget, std::span<const Local> args);
using NativeClosure = Local (*)(Cx* ctx, const Local& thisArg, std::span<const Local> args, const Local& data);
/// Makes a lazy global's value the first time a script reads or describes it (Cx::defineLazyGlobal), from the `data`
/// it was defined with.
using LazyGlobal = Local (*)(Cx* ctx, uintptr_t data);

/// One per Runtime, made by its backend and owned by the Runtime.
class Cx {
public:
    virtual ~Cx() = default;
    Cx(const Cx&) = delete;
    Cx& operator=(const Cx&) = delete;

    virtual EngineKind kind() const = 0;
    /// The glue this context built its interfaces from.
    virtual Glue glue() const = 0;
    Runtime& runtime() const { return *m_runtime; }
    /// The engine's heap, which payloads release their edges through and allocate from.
    Heap& heap() const { return *m_heap; }

    // The engine's state.
    /// Stops the engine for good, as a stop latches (Runtime::stop): no script runs and nothing can catch an exception
    /// from then on. Allocates nothing.
    virtual void setStopped() noexcept = 0;
    /// The engine's memory limit from now on (tests).
    virtual void setMemoryLimit(size_t bytes) = 0;
    /// Script runs on the calling thread from now on: the engine takes its stack bounds again (a widget's tasks run on
    /// whichever pool thread is free). Call before any script runs on a thread.
    virtual void enterThread() = 0;
    /// Seeds Math.random (a pinned self-test).
    virtual void setRandomSeed(uint64_t seed) = 0;
    /// Date reads the host's wall clock (EngineHooks::wallClockMs) from now on: tests and a pinned self-test. QuickJS's
    /// always does (quickjs-ng change 7); JSC's Date is its own (spec D5) until this.
    virtual void pinHostClock() = 0;
    /// The bytes the engine's heap holds, for statistics (may walk the heap).
    virtual uint64_t heapBytes() = 0;
    /// The engine heap's live objects, allocations and bytes, for tests that check nothing is left (may walk the heap).
    virtual HeapStatistics heapStatistics() = 0;

    // Interfaces (the table the context was made with).
    /// The interface index of a platform object of this context, or -1.
    virtual int interfaceOf(const Local& value) = 0;
    /// The payload of a platform object of this context (any interface), or nullptr.
    virtual PlatformObject* payloadOf(const Local& value) = 0;
    /// Made on first use.
    virtual Local interfaceObject(uint16_t iface) = 0;
    virtual Local prototype(uint16_t iface) = 0;
    /// Interfaces made so far (tests: the lazy interfaces).
    virtual size_t materializedCount() const = 0;
    /// A new object's per-instance members: the [LegacyUnforgeable] members of `iface` and its ancestors.
    virtual void defineInstanceMembers(const Local& object, uint16_t iface) = 0;
    /// WebIDL [Global]: the global object's prototype becomes `iface`'s, and `iface`'s regular members its own
    /// properties (operations lazily, attributes now, [LegacyUnforgeable] ones non-configurable, then the ancestors'
    /// [LegacyUnforgeable] members). An engine global of a member's name gives way. Once, after the global's payload.
    /// Throws std::logic_error when `iface` is not the table's [Global] interface.
    virtual void installGlobalMembers(uint16_t iface) = 0;
    /// Gives the global object (an instance of the [Global] interface's class) its payload, which it then owns.
    virtual void attachGlobalPayload(PlatformObject* payload) = 0;
    /// `name` on the global as a writable, configurable, non-enumerable data property that `make` makes the first time
    /// it is read or described.
    virtual void defineLazyGlobal(const char* name, LazyGlobal make, uintptr_t data = 0) = 0;
    /// A global data property: writable and configurable, or neither when `fixed`.
    virtual void setGlobal(const char* name, const Local& value, bool fixed) = 0;

    // Values.
    virtual Local undefined() = 0;
    virtual Local null() = 0;
    virtual Local boolean(bool value) = 0;
    virtual Local number(double value) = 0;
    virtual Local string(const String& value) = 0;
    virtual Local newObject() = 0;
    /// A new ordinary object whose [[Prototype]] is `prototype` (null for none).
    virtual Local newObjectWithPrototype(const Local& prototype) = 0;
    virtual Local newArray() = 0;
    /// A new error object of `kind`, not thrown.
    virtual Local newError(ErrorKind kind, std::string_view message) = 0;
    /// `new Error()`: an Error with no own message (nor, on QuickJS, a stack: it was never thrown).
    virtual Local newPlainError() = 0;
    virtual Local newFunction(NativeFunction function, const char* name, int length, int magic = 0) = 0;
    virtual Local newClosure(NativeClosure function, const char* name, int length, const Local& data) = 0;
    /// A constructor function (`new` reaches it with its new target; a plain call is the engine's TypeError), with no
    /// `prototype` property of its own.
    virtual Local newConstructor(NativeConstructor function, const char* name, int length) = 0;
    /// A new object of interface `iface` (its class, registered by the glue) that owns `payload` from now on. Rooted
    /// (design D14): a payload's new object is reachable from nothing yet.
    virtual Value newPlatformObject(uint16_t iface, PlatformObject* payload) = 0;

    // Tests.
    virtual ValueType typeOf(const Local& value) = 0;
    virtual bool isFunction(const Local& value) = 0;
    virtual bool isArray(const Local& value) = 0;
    virtual bool isError(const Local& value) = 0;
    virtual bool isProxy(const Local& value) = 0;
    virtual bool isMap(const Local& value) = 0;
    virtual bool isSet(const Local& value) = 0;
    virtual bool isSymbol(const Local& value) = 0;
    /// An object of the plain Object class: made by an object literal, `new Object` or a class without a built-in base;
    /// not an array, function, error, built-in with internal slots, proxy or platform object.
    virtual bool isOrdinaryObject(const Local& value) = 0;
    virtual bool strictEquals(const Local& a, const Local& b) = 0;
    bool isUndefined(const Local& value) { return this->typeOf(value) == ValueType::Undefined; }
    bool isNull(const Local& value) { return this->typeOf(value) == ValueType::Null; }
    bool isNullish(const Local& value) {
        ValueType t = this->typeOf(value);
        return t == ValueType::Undefined || t == ValueType::Null;
    }
    bool isObject(const Local& value) { return this->typeOf(value) == ValueType::Object; }
    bool isString(const Local& value) { return this->typeOf(value) == ValueType::String; }
    bool isNumber(const Local& value) { return this->typeOf(value) == ValueType::Number; }
    bool isBoolean(const Local& value) { return this->typeOf(value) == ValueType::Boolean; }

    // Conversions (they can run script: valueOf, toString, Symbol.toPrimitive).
    virtual double toNumber(const Local& value) = 0;
    virtual bool toBoolean(const Local& value) = 0;
    virtual String toString(const Local& value) = 0;
    /// ToString(value), of which only the first `maxUnits` UTF-16 code units are copied into the runtime's storage: for
    /// a caller that keeps a prefix (a diagnostic), so a long string costs it no copy of the rest. The cut can split a
    /// surrogate pair: ask for one unit more than the prefix can use (utf8Prefix(n) reads at most n + 1 units).
    virtual String toStringPrefix(const Local& value, size_t maxUnits) = 0;
    virtual int64_t toInt64(const Local& value) = 0;
    /// ECMA-262 ToLength(value): ToIntegerOrInfinity clamped to [0, 2^53 - 1], NaN 0 (an object's `length`). Where
    /// toInt64 wraps, this saturates: a length of Infinity or 2 ** 64 is long, not 0.
    int64_t toLength(const Local& value) {
        const double n = this->toNumber(value);
        if (!(n > 0)) {
            return 0;
        }
        constexpr double kMaxSafeInteger = 9007199254740991.0;
        return n >= kMaxSafeInteger ? int64_t(kMaxSafeInteger) : int64_t(n);
    }

    // Names (the engine's interned property keys; the runtime's own name table from M1 Task 15).
    /// ToPropertyKey(value) as a name. Throws Thrown.
    Atom atomFromValue(const Local& value);
    /// The name's string (a symbol's description for a symbol). Throws Thrown.
    String atomToString(AtomId atom);
    /// The name as a property key value (a string, or the symbol).
    Local atomToValue(AtomId atom);
    /// A counted name of a borrowed id.
    Atom atom(AtomId atom);
    /// The name the generated table's reflected-name entry `id` stands for (Runtime::tableAtom).
    AtomId tableAtom(uint16_t id);
    /// Backends: the runtime's name table (Sources/Engine/AtomTable.h), given once the engine exists. The engine owns
    /// it: payloads its last collection finalizes still release names, so it goes after them and before the engine's
    /// own memory. The backend keeps its property key per entry there.
    virtual void attachAtomTable(std::unique_ptr<AtomTable> table) = 0;

    // Properties (they can run script: getters, setters, proxies).
    virtual Local get(const Local& object, std::string_view name) = 0;
    virtual Local get(const Local& object, uint32_t index) = 0;
    virtual Local get(const Local& object, const Atom& key) = 0;
    /// object[key], the key by ToPropertyKey: a key forEachOwnKey gave.
    virtual Local get(const Local& object, const Local& key) = 0;
    virtual void set(const Local& object, std::string_view name, const Local& value) = 0;
    virtual void set(const Local& object, uint32_t index, const Local& value) = 0;
    virtual void defineData(const Local& object, std::string_view name, const Local& value, uint8_t flags) = 0;
    virtual void defineData(const Local& object, const Atom& key, const Local& value, uint8_t flags) = 0;
    virtual void defineData(const Local& object, const Local& key, const Local& value, uint8_t flags) = 0;
    /// The value of `object`'s own data property `name`; nullopt when it has none (absent, or an accessor). Runs no
    /// script (a proxy is not asked: callers reach ordinary objects).
    virtual std::optional<Local> ownDataProperty(const Local& object, std::string_view name) = 0;
    virtual bool has(const Local& object, std::string_view name) = 0;
    /// [[HasProperty]] (the prototype chain included) of a name.
    virtual bool has(const Local& object, const Atom& key) = 0;
    /// Whether the property is gone.
    virtual bool deleteProperty(const Local& object, std::string_view name) = 0;
    /// The own string-keyed property names, in the engine's order (integer indices first).
    virtual std::vector<String> ownStringKeys(const Local& object, bool enumerableOnly) = 0;
    /// Calls `visit` with each own string-keyed property key of `object` (only its enumerable ones when
    /// `enumerableOnly`), in [[OwnPropertyKeys]] order, from a snapshot the engine takes first: each key as a string (an
    /// array index as its digits). Script chooses these keys, so none becomes a name of the runtime's table (which would
    /// charge it for every one); get and defineData take them as they are. `visit` returns false to stop. Throws Thrown.
    virtual void forEachOwnKey(const Local& object, bool enumerableOnly, const std::function<bool(const Local& key)>& visit) = 0;
    virtual void freeze(const Local& object) = 0;
    /// object[Symbol.toStringTag] = tag: configurable only, as WebIDL gives a namespace or an interface's prototype.
    virtual void defineToStringTag(const Local& object, std::string_view tag) = 0;
    virtual Local prototypeOf(const Local& object) = 0;
    /// object.[[SetPrototypeOf]](prototype); a refusal (a non-extensible object, a cycle) throws a TypeError.
    virtual void setPrototypeOf(const Local& object, const Local& prototype) = 0;
    virtual Local globalObject() = 0;
    /// object[Symbol.iterator], by the realm's own symbol (captured at start: a script cannot replace it).
    virtual Local iteratorMethod(const Local& object) = 0;
    /// One of the functions the engine took at startup (Intrinsic).
    virtual Local intrinsic(Intrinsic which) = 0;
    virtual Local wellKnownSymbol(WellKnownSymbol which) = 0;
    /// WebIDL's links of an interface object and its prototype: constructor.prototype (not writable, enumerable or
    /// configurable) and prototype.constructor (writable and configurable, not enumerable).
    virtual void defineConstructorLinks(const Local& constructor, const Local& prototype) = 0;
    /// constructor.prototype alone (not writable, enumerable or configurable): a legacy factory function's, whose
    /// prototype is its interface's and keeps the interface as its constructor (Image). A constructor newConstructor made
    /// gets it so, whatever the engine makes it of.
    virtual void defineConstructorPrototype(const Local& constructor, const Local& prototype) = 0;
    /// An accessor property `name` of `object` with the functions `getter` and `setter` (undefined for none): the
    /// functions are the caller's, so instances can share them (WebIDL makes each once per realm).
    virtual void defineAccessor(const Local& object, std::string_view name, const Local& getter, const Local& setter, uint8_t flags) = 0;
    /// WebIDL's pair iterator (`iterable<K, V>`) for interface `iface`: entries, keys, values, forEach and @@iterator on
    /// `prototype`, and the interface's iterator prototype, over the glue's pair-iteration hooks.
    virtual void definePairIteration(const Local& prototype, uint16_t iface) = 0;
    /// The engine's own copy of a built-in object structuredClone has no rule for (a Date, a RegExp, a primitive
    /// wrapper), read from its internal slots without running script; nullopt (nothing pending) for an object it cannot
    /// copy: a function, a promise, a weak collection, a platform object. Throws Thrown only when the runtime stopped.
    virtual std::optional<Local> cloneBuiltinObject(const Local& object) = 0;
    virtual Local proxyTarget(const Local& proxy) = 0;

    // Calls.
    virtual Local call(const Local& function, const Local& thisArg, std::span<const Local> args) = 0;
    /// call with arguments the caller keeps rooted (D14: Values anywhere, however many: a timer's extra arguments), where
    /// a span of Locals would have to be on the stack.
    virtual Local callWithValues(const Local& function, const Local& thisArg, std::span<const Value> args) = 0;
    virtual Local construct(const Local& constructor, std::span<const Local> args) = 0;
    virtual Local jsonStringify(const Local& value) = 0;

    // Binary data.
    /// An ArrayBuffer's bytes (none when detached), a typed array's range, or a DataView's range (read through the
    /// accessors the runtime took at startup, not the redefinable ones).
    virtual BufferSourceBytes bufferSourceBytes(const Local& value) = 0;
    virtual Local newArrayBufferCopy(std::span<const uint8_t> bytes) = 0;
    virtual Local newUint8ArrayCopy(std::span<const uint8_t> bytes) = 0;
    /// A new zero-filled Uint8ClampedArray of `length` bytes.
    virtual Local newUint8ClampedArray(size_t length) = 0;
    virtual bool isUint8ClampedArray(const Local& value) = 0;
    /// A typed array's kind, place in its buffer and buffer; nullopt for anything else (a DataView included).
    virtual std::optional<TypedArrayView> typedArray(const Local& value) = 0;
    /// A new typed array of `kind` over `buffer` (an ArrayBuffer): `length` elements from `byteOffset`.
    virtual Local newTypedArray(TypedArrayKind kind, const Local& buffer, size_t byteOffset, size_t length) = 0;
    virtual bool isArrayBuffer(const Local& value) = 0;
    virtual bool isDataView(const Local& value) = 0;

    // Exceptions.
    [[noreturn]] virtual void throwError(ErrorKind kind, std::string_view message) = 0;
    [[noreturn]] virtual void throwValue(const Local& value) = 0;
    [[noreturn]] virtual void throwDOMException(const char* name, std::string_view message) = 0;
    /// The pending exception, which is then no longer pending (undefined when none is).
    virtual Local takeException() = 0;
    virtual bool hasException() const = 0;
    /// What `exception` is, read without running script or allocating.
    virtual ExceptionKind exceptionKind(const Local& exception) = 0;

    // Promises and jobs.
    virtual PromiseCapability newPromise() = 0;
    virtual PromiseState promiseState(const Local& value) = 0;
    /// A settled promise's value or reason.
    virtual Local promiseResult(const Local& promise) = 0;
    /// Handled from now on: its rejection is never reported as unhandled.
    virtual void markPromiseHandled(const Local& promise) = 0;
    virtual void enqueueJob(NativeJob job, std::span<const Local> args) = 0;
    virtual bool hasPendingJobs() = 0;
    /// Whether a call made now runs the microtasks it queues as it returns (JSC with no script on the stack: it drains
    /// as every outermost entry returns), rather than leaving them for the runtime's checkpoint (QuickJS, always).
    virtual bool runsMicrotasksOnReturn() const = 0;
    /// Runs one pending job: false when it threw, with its exception pending.
    virtual bool runOneJob() = 0;

    // Scripts.
    virtual Local evaluate(std::string_view source, const char* filename, ScriptKind kind) = 0;
    /// The location of an Error's first frame that has one, read from its `stack` (a JS-visible read), or nullopt.
    virtual std::optional<ErrorLocation> errorLocation(const Local& error) = 0;

    /// A full collection now (tests, and paths that must free memory before going on).
    virtual void collectGarbage() = 0;

protected:
    explicit Cx(Runtime& runtime) : m_runtime(&runtime) {}
    /// The backend's heap, set before any value of the context exists.
    void setHeap(Heap& heap) { m_heap = &heap; }

private:
    Runtime* m_runtime;
    Heap* m_heap = nullptr;
};

} // namespace wr
