#include "Sources/Host/StructuredClone.h"

#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>

#include "Sources/Support/Allocator.h"
#include "Sources/Support/Errors.h"

namespace wr {

namespace {

[[noreturn]] void dataCloneError(const char* message) {
    throw DOMError{"DataCloneError", message};
}

constexpr std::string_view kErrorNames[] = {"Error", "EvalError", "RangeError", "ReferenceError", "SyntaxError", "TypeError", "URIError"};

/// An object's engine bits are its identity (the memory map's key).
struct BitsHash {
    size_t operator()(const ValueBits& b) const { return std::hash<uint64_t>()(b.word[0] ^ (b.word[1] * 0x9E3779B97F4A7C15ull)); }
};

/// One clone: the memory map from each source object to its copy (references and cycles), and the depth.
class Cloner {
public:
    explicit Cloner(Cx* ctx) : m_ctx(ctx), m_memory(Allocator<std::pair<const ValueBits, Value>>(ctx)) {}

    Value clone(const Local& value) {
        Cx* ctx = m_ctx;
        if (ctx->isSymbol(value)) {
            dataCloneError("A symbol cannot be cloned.");
        }
        if (!ctx->isObject(value)) {
            return value;
        }
        const ValueBits key = value.bits();
        if (auto found = m_memory.find(key); found != m_memory.end()) {
            return found->second;
        }
        if (m_depth >= kMaxCloneDepth) {
            dataCloneError("The value is nested too deeply to clone.");
        }
        struct Depth {
            size_t& depth;
            explicit Depth(size_t& d) : depth(d) { depth++; }
            ~Depth() { depth--; }
        } depth(m_depth);
        if (ctx->isProxy(value) || ctx->isDataView(value)) {
            dataCloneError("The value cannot be cloned.");
        }
        if (ctx->isArray(value)) {
            const int64_t length = ctx->toLength(ctx->get(value, "length"));
            const Local copy = ctx->newArray();
            ctx->set(copy, "length", ctx->number(double(length)));
            this->remember(key, copy);
            this->copyProperties(value, copy);
            return copy;
        }
        if (ctx->isError(value)) {
            return this->cloneError(key, value);
        }
        if (ctx->isArrayBuffer(value)) {
            const BufferSourceBytes bytes = ctx->bufferSourceBytes(value);
            if (bytes.detached) {
                // HTML: a DataCloneError (the engine's own TypeError is not this one's, and is not left pending).
                dataCloneError("A detached ArrayBuffer cannot be cloned.");
            }
            const Local copy = ctx->newArrayBufferCopy(bytes.bytes);
            this->remember(key, copy);
            return copy;
        }
        if (std::optional<TypedArrayView> view = ctx->typedArray(value)) {
            const Value clonedBuffer = this->clone(view->buffer);
            const Local copy = ctx->newTypedArray(view->kind, clonedBuffer, view->byteOffset, view->length);
            this->remember(key, copy);
            return copy;
        }
        if (ctx->isOrdinaryObject(value)) {
            const Local copy = ctx->newObject();
            this->remember(key, copy);
            this->copyProperties(value, copy);
            return copy;
        }
        if (ctx->isMap(value) || ctx->isSet(value)) {
            return this->cloneCollection(key, value, ctx->isMap(value));
        }
        // Date, RegExp and the primitive wrappers: the engine's own copy, read from their internal slots (a widget's
        // overrides of their methods cannot change the clone) without running script. Every other class (functions,
        // promises, weak collections, platform objects) is one it refuses.
        std::optional<Local> copy = ctx->cloneBuiltinObject(value);
        if (!copy) {
            dataCloneError("The value cannot be cloned.");
        }
        this->remember(key, *copy);
        return *copy;
    }

private:
    void remember(const ValueBits& key, const Local& copy) { m_memory.emplace(key, Value(copy)); }

    /// HTML's Map and Set serialization: the entries copied first, so a script a later entry runs (a getter) cannot change
    /// which are cloned, then each key and value cloned like any value. Walked through the iterators the engine took at
    /// startup (Intrinsic): an iterator holds a reference to its record, so a source mutated mid-walk is safe (the
    /// engine's serializer held none, and a getter that cleared the map freed the record under it: V5a final review, C3).
    Value cloneCollection(const ValueBits& key, const Local& value, bool isMap) {
        Cx* ctx = m_ctx;
        const Local undefinedArgument[1] = {ctx->undefined()};
        const Local copy = ctx->construct(ctx->intrinsic(isMap ? Intrinsic::MapConstructor : Intrinsic::SetConstructor), undefinedArgument);
        this->remember(key, copy);
        const Local iterator = ctx->call(ctx->intrinsic(isMap ? Intrinsic::MapEntries : Intrinsic::SetValues), value, {});
        const Local next = ctx->intrinsic(isMap ? Intrinsic::MapIteratorNext : Intrinsic::SetIteratorNext);
        Vector<Value> entries{Allocator<Value>(ctx)};
        for (;;) {
            const Local result = ctx->call(next, iterator, {});
            if (ctx->toBoolean(ctx->get(result, "done"))) {
                break;
            }
            entries.push_back(ctx->get(result, "value"));
        }
        const Local add = ctx->intrinsic(isMap ? Intrinsic::MapSet : Intrinsic::SetAdd);
        for (const Value& entry : entries) {
            if (isMap) {
                // A fresh [key, value] array the iterator made: its elements are data properties.
                const Local pair = entry;
                const Value clonedKey = this->clone(ctx->get(pair, uint32_t(0)));
                const Value clonedValue = this->clone(ctx->get(pair, uint32_t(1)));
                const Local argv[2] = {clonedKey, clonedValue};
                ctx->call(add, copy, argv);
            } else {
                const Value cloned = this->clone(entry);
                const Local argv[1] = {cloned};
                ctx->call(add, copy, argv);
            }
        }
        return copy;
    }

    /// HTML's serialize of an ordinary object's own enumerable string-keyed properties, each read with [[Get]] (so a
    /// getter runs) and defined on the copy as a data property.
    void copyProperties(const Local& source, const Local& copy) {
        Cx* ctx = m_ctx;
        ctx->forEachOwnKey(source, true, [&](const Local& key) {
            const Value cloned = this->clone(ctx->get(source, key));
            ctx->defineData(copy, key, cloned, PropertyFlags::Writable | PropertyFlags::Enumerable | PropertyFlags::Configurable);
            return true;
        });
    }

    /// HTML's Error serialization: the name if it is one of the standard ones (else Error), and the message when it is
    /// an own data property, converted to a string. The message is defined on the copy as a JS string (QuickJS's error
    /// constructors format it through a 256-byte buffer, which cut a longer one and stopped at a NUL). EvalError and
    /// URIError have no ErrorKind and come back as Error.
    Value cloneError(const ValueBits& key, const Local& value) {
        Cx* ctx = m_ctx;
        std::string name = "Error";
        const Local nameValue = ctx->get(value, "name");
        if (ctx->isString(nameValue)) {
            const std::string candidate = ctx->toString(nameValue).utf8Prefix(32, nullptr);
            for (std::string_view known : kErrorNames) {
                if (candidate == known) {
                    name = candidate;
                }
            }
        }
        std::optional<Value> message;
        if (std::optional<Local> data = ctx->ownDataProperty(value, "message")) {
            message = Value(ctx->string(ctx->toString(*data)));
        }
        const ErrorKind kind = name == "TypeError"        ? ErrorKind::TypeError
                               : name == "RangeError"     ? ErrorKind::RangeError
                               : name == "ReferenceError" ? ErrorKind::ReferenceError
                               : name == "SyntaxError"    ? ErrorKind::SyntaxError
                                                          : ErrorKind::Error;
        const Local copy = ctx->newError(kind, "");
        if (message) {
            ctx->defineData(copy, "message", *message, PropertyFlags::Writable | PropertyFlags::Configurable);
        } else {
            ctx->deleteProperty(copy, "message");
        }
        this->remember(key, copy);
        return copy;
    }

    Cx* m_ctx;
    size_t m_depth = 0;
    std::unordered_map<ValueBits, Value, BitsHash, std::equal_to<ValueBits>, Allocator<std::pair<const ValueBits, Value>>> m_memory;
};

} // namespace

Value structuredCloneValue(Cx* ctx, const Local& value) {
    Cloner cloner(ctx);
    return cloner.clone(value);
}

} // namespace wr
