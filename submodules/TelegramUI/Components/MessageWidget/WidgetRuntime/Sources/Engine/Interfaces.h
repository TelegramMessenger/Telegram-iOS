// The engine-neutral half of the generated bindings (//build-system/WidgetIDL): the interface table's metadata, which
// every engine's glue shares index for index (the glue itself, each engine's function table, is its backend's:
// Sources/Engine/QuickJS/Glue.h), and the argument types and messages every glue uses.
#pragma once

#include <cstdint>
#include <string>

namespace wr {

class Cx;
class Element;
class String;
struct QuickJSGlue;
struct ValueAPIGlue;

enum class MemberKind : uint8_t { Method, Attribute, Constant };

/// Which exotic-object contract an interface's instances follow (WebIDL 3.9): indexed properties (an indexed getter:
/// the impl's `length` and `indexedValue`), or named ones without an indexed getter (DOMStringMap: `supportedNames`,
/// `namedValue`, `setNamed`, `deleteNamed`).
enum class ExoticKind : uint8_t { None, Indexed, Named };

struct MemberDef {
    const char* name;
    MemberKind kind;
    /// An attribute with a setter (not readonly, [PutForwards] or [Replaceable]).
    bool hasSetter;
    int length;
    int64_t constValue;
    bool unscopable;
    bool isStatic;
    /// [LegacyUnforgeable]: an own, non-configurable property of every instance (Runtime::defineUnforgeableMembers)
    /// and of the global, never of the prototype.
    bool unforgeable;
};

struct InterfaceInfo {
    const char* name;
    int16_t parent;
    bool exposed;
    /// [Global]: the context's global object is an instance, and the regular members are its own properties
    /// (Runtime::installGlobalMembers), not the prototype's.
    bool isGlobal;
    const MemberDef* members;
    uint16_t memberCount;
    bool hasConstructor;
    int constructorLength;
    ExoticKind exotic;
    /// A value iterator (`iterable<T>`): entries, keys, values and forEach, Array.prototype's.
    bool valueIterable;
    /// Supports indexed properties (an indexed getter and an integer `length`): @@iterator, %Array.prototype.values%.
    bool indexedIterator;
    /// A pair iterator (`iterable<K, V>`): entries, keys, values, forEach and @@iterator over the impl's
    /// iterationLength(ctx) and iterationPair(ctx, index).
    bool pairIterable;
};

struct InterfaceTable {
    const InterfaceInfo* interfaces;
    uint16_t count;
    const char* const* reflectedNames;
    uint16_t reflectedCount;
    /// Each compiled-in glue: the function table, index for index with `interfaces` and their members. QuickJS's runs on
    /// QuickJS; the value API's (Sources/Engine/ValueAPIGlue.h) on any engine.
    const QuickJSGlue* quickjs;
    const ValueAPIGlue* valueAPI;
};

/// Specialized by generated headers: the table index of an impl type's interface.
template <class Impl>
struct InterfaceIndexOf;

struct ArgInfo {
    const char* interface;
    const char* member;
    int index;
};

/// "Failed to execute 'member' on 'Interface': parameter N <what>."
std::string argumentMessage(const ArgInfo& info, const char* what);
/// The name of the runtime's interface `iface` (Interfaces.cpp).
const char* interfaceName(Cx* ctx, uint16_t iface);
/// Throws TypeError when fewer than `required` arguments were passed.
void requireArguments(int argc, int required, const char* interface, const char* member);

struct Unrestricted {
    double value;
};

/// A nullable interface argument: an Impl* that may be null.
template <class T>
struct OrNull {
    T* ptr = nullptr;
    operator T*() const { return ptr; }
};

/// Content attribute reflection for [Reflect] (defined with Element). `id` indexes the table's reflectedNames.
namespace reflect {
String getString(Cx* ctx, Element& element, uint16_t id);
void setString(Cx* ctx, Element& element, uint16_t id, const String& value);
bool getBoolean(Cx* ctx, Element& element, uint16_t id);
void setBoolean(Cx* ctx, Element& element, uint16_t id, bool value);
int32_t getLong(Cx* ctx, Element& element, uint16_t id);
void setLong(Cx* ctx, Element& element, uint16_t id, int32_t value);
uint32_t getUnsignedLong(Cx* ctx, Element& element, uint16_t id);
void setUnsignedLong(Cx* ctx, Element& element, uint16_t id, uint32_t value);
} // namespace reflect

} // namespace wr
