// The exotic methods of an interface (WebIDL 3.9) on JSC, over the value-API glue's hooks (Sources/Engine/ValueAPIGlue.h),
// as QuickJSValueAPIExotic.cpp makes QuickJS's.
// - Indexed (the collections): class callbacks. JSC asks a class's callbacks before an object's own properties, and its
//   getProperty answers both [[Get]] and [[HasProperty]] when there is no hasProperty callback, so the two always agree
//   (M0's finding). What they cannot express is in Tests/JSC/Expectations.md: an index is described as neither
//   enumerable nor writable (Object.keys and for-in still list it, iteration reads it), and a refused [[Set]] is silent
//   in strict mode too.
// - Named (DOMStringMap): a Proxy over the platform object (JSCRealm.cpp's traps, the natives below), since a widget's
//   Object.entries(el.dataset) or {...el.dataset} reads the descriptors' enumerability.
#include <string>

#include "Sources/Engine/JSC/JSCCx.h"
#include "Sources/Engine/JSC/JSCGlue.h"
#include "Sources/Engine/JSC/JSCValues.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/ValueAPIGlue.h"
#include "Sources/Support/PlatformObject.h"

namespace wr {

namespace {

struct Exotic {
    JSCCx* cx = nullptr;
    PlatformObject* payload = nullptr;
    const ExoticHooks* hooks = nullptr;
};

/// The payload and hooks of an object of an exotic class (its class says it is a platform object).
Exotic exoticOf(JSObjectRef object) {
    Exotic e;
    e.payload = static_cast<PlatformObject*>(JSObjectGetPrivate(object));
    if (!e.payload || !e.payload->attachedHeap()) {
        return Exotic{};
    }
    e.cx = &static_cast<JSCHeap&>(e.payload->heap()).owner();
    e.hooks = e.cx->exoticHooks(e.payload->interfaceIndex());
    return e.hooks ? e : Exotic{};
}

/// Whether `name` is an array index (a canonical decimal below 2^32 - 1), read without copying more than a few bytes.
bool arrayIndex(JSStringRef name, uint32_t* out) {
    const size_t length = JSStringGetLength(name);
    if (length == 0 || length > 10) {
        return false;
    }
    char text[16];
    JSStringGetUTF8CString(name, text, sizeof text);
    uint64_t value = 0;
    for (size_t i = 0; i < length; i++) {
        const char c = text[i];
        if (c < '0' || c > '9' || (i == 0 && c == '0' && length > 1)) {
            return false;
        }
        value = value * 10 + uint64_t(c - '0');
    }
    if (value > 0xFFFFFFFEu) {
        return false;
    }
    *out = uint32_t(value);
    return true;
}

JSValueRef indexedGet(JSContextRef, JSObjectRef object, JSStringRef name, JSValueRef* exception) {
    uint32_t index = 0;
    if (!arrayIndex(name, &index)) {
        return nullptr;
    }
    const Exotic e = exoticOf(object);
    if (!e.cx) {
        return nullptr;
    }
    return glue<JSValueRef>(e.cx, exception, nullptr, [&]() -> JSValueRef {
        if (index >= e.hooks->length(e.cx, *e.payload)) {
            return nullptr;
        }
        const Local value = e.hooks->indexedValue(e.cx, *e.payload, index);
        return jsc::raw(value);
    });
}

bool indexedSet(JSContextRef, JSObjectRef object, JSStringRef name, JSValueRef, JSValueRef* exception) {
    uint32_t index = 0;
    if (!arrayIndex(name, &index)) {
        return false;
    }
    const Exotic e = exoticOf(object);
    if (!e.cx) {
        return false;
    }
    // A supported index has no setter: the write is refused (silently: JSC does not say whether the code is strict).
    return glue<bool>(e.cx, exception, true, [&]() { return index < e.hooks->length(e.cx, *e.payload); });
}

void indexedNames(JSContextRef, JSObjectRef object, JSPropertyNameAccumulatorRef names) {
    const Exotic e = exoticOf(object);
    if (!e.cx) {
        return;
    }
    JSValueRef ignored = nullptr;
    const uint32_t length = glue<uint32_t>(e.cx, &ignored, 0, [&]() { return e.hooks->length(e.cx, *e.payload); });
    for (uint32_t i = 0; i < length; i++) {
        JSStringRef name = JSStringCreateWithUTF8CString(std::to_string(i).c_str());
        JSPropertyNameAccumulatorAddName(names, name);
        JSStringRelease(name);
    }
}

/// The payload and hooks of a named exotic object's own object (a Proxy's target), the natives' first argument.
Exotic namedTarget(Cx* ctx, const Local& target) {
    JSCCx& e = jsc::engine(ctx);
    PlatformObject* payload = e.payloadOf(target);
    const ExoticHooks* hooks = payload ? e.exoticHooks(payload->interfaceIndex()) : nullptr;
    if (!hooks || hooks->kind != ExoticKind::Named) {
        throw TypeError{"not a named exotic object"};
    }
    return Exotic{&e, payload, hooks};
}

Local namedValue(Cx* ctx, const Local&, std::span<const Local> args, int) {
    const Exotic e = namedTarget(ctx, args[0]);
    const std::optional<String> value = e.hooks->namedValue(ctx, *e.payload, ctx->toString(args[1]));
    if (!value) {
        return e.cx->local(e.cx->realmValue(JSCCx::Realm::NoProperty));
    }
    return ctx->string(*value);
}

Local namedSet(Cx* ctx, const Local&, std::span<const Local> args, int) {
    const Exotic e = namedTarget(ctx, args[0]);
    e.hooks->setNamed(ctx, *e.payload, ctx->toString(args[1]), ctx->toString(args.size() > 2 ? args[2] : ctx->undefined()));
    return ctx->undefined();
}

Local namedDelete(Cx* ctx, const Local&, std::span<const Local> args, int) {
    const Exotic e = namedTarget(ctx, args[0]);
    return ctx->boolean(e.hooks->deleteNamed(ctx, *e.payload, ctx->toString(args[1])));
}

Local namedNames(Cx* ctx, const Local&, std::span<const Local> args, int) {
    const Exotic e = namedTarget(ctx, args[0]);
    const std::vector<String> names = e.hooks->supportedNames(ctx, *e.payload);
    const Local out = ctx->newArray();
    for (uint32_t i = 0; i < names.size(); i++) {
        ctx->set(out, i, ctx->string(names[i]));
    }
    return out;
}

JSClassDefinition makeIndexed() {
    JSClassDefinition d = kJSClassDefinitionEmpty;
    d.className = "PlatformObject";
    d.attributes = kJSClassAttributeNoAutomaticPrototype;
    d.getProperty = &indexedGet;
    d.setProperty = &indexedSet;
    d.getPropertyNames = &indexedNames;
    return d;
}

} // namespace

const JSClassDefinition& JSCCx::indexedClassDefinition() {
    static const JSClassDefinition d = makeIndexed();
    return d;
}

Local JSCCx::makeNamedHandler() {
    const Local value = this->newFunction(&namedValue, "", 2, 0);
    const Local set = this->newFunction(&namedSet, "", 3, 0);
    const Local deleteNamed = this->newFunction(&namedDelete, "", 2, 0);
    const Local names = this->newFunction(&namedNames, "", 1, 0);
    return this->local(this->callRealm(Realm::MakeNamedHandler, {jsc::raw(value), jsc::raw(set), jsc::raw(deleteNamed), jsc::raw(names)}));
}

} // namespace wr
