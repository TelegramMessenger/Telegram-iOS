// The exotic methods of an interface run from the value-API glue (WebIDL 3.9): QuickJS's callbacks made to the
// interface's neutral hooks (Sources/Engine/ValueAPIGlue.h), exactly as Glue.h's IndexedExotic and NamedExotic do for
// the QuickJS glue. The hooks are found from the object's class: each interface has a class of its own.
#include <optional>
#include <string>
#include <vector>

#include "Sources/Engine/QuickJS/Glue.h"
#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Sources/Engine/QuickJS/QuickJSValues.h"
#include "Sources/Engine/ValueAPIGlue.h"
#include "Sources/Support/Errors.h"

namespace wr {

namespace {

const ExoticHooks& hooksOf(Cx* ctx, JSValueConst obj) {
    QuickJSCx& e = qjs::engine(ctx);
    const uint16_t iface = uint16_t(JS_GetClassID(obj) - e.classId(0));
    return *e.interfaces().valueAPI->interfaces[iface].exotic;
}

PlatformObject& payload(JSValueConst obj) {
    return *qjs::payloadOfKnown(obj);
}

/// Whether `prop` is an array index (a canonical decimal below 2^32 - 1): 1 with *out set, 0, or -1 with an exception
/// pending (IndexedExotic::index's rule).
int index(Cx* ctx, JSAtom prop, uint32_t* out) {
    JSValue key = JS_AtomToValue(wr::qjs::raw(ctx), prop);
    if (JS_IsException(key)) {
        return -1;
    }
    JSStringView view{nullptr, nullptr, 0};
    int result = 0;
    if (JS_GetStringView(key, &view) && view.length > 0 && view.length <= 10) {
        uint64_t value = 0;
        result = 1;
        for (uint32_t i = 0; i < view.length; i++) {
            const uint32_t c = view.latin1 ? view.latin1[i] : view.utf16[i];
            if (c < '0' || c > '9' || (i == 0 && c == '0' && view.length > 1)) {
                result = 0;
                break;
            }
            value = value * 10 + (c - '0');
        }
        if (result && value > 0xFFFFFFFEu) {
            result = 0;
        }
        if (result) {
            *out = uint32_t(value);
        }
    }
    JS_FreeValue(wr::qjs::raw(ctx), key);
    return result;
}

int indexedGetOwnProperty(JSContext* jsctx, JSPropertyDescriptor* desc, JSValueConst obj, JSAtom prop) {
    Cx* ctx = qjs::cx(jsctx);
    uint32_t i;
    const int isIndex = index(ctx, prop, &i);
    if (isIndex <= 0) {
        return isIndex;
    }
    try {
        const ExoticHooks& hooks = hooksOf(ctx, obj);
        if (i >= hooks.length(ctx, payload(obj))) {
            return 0;
        }
        if (desc) {
            const Local value = hooks.indexedValue(ctx, payload(obj), i);
            desc->flags = JS_PROP_ENUMERABLE | JS_PROP_CONFIGURABLE;
            desc->value = qjs::newRef(value);
            desc->getter = JS_UNDEFINED;
            desc->setter = JS_UNDEFINED;
        }
        return 1;
    } catch (...) {
        rethrowAsJS(ctx);
        return -1;
    }
}

int indexedGetOwnPropertyNames(JSContext* jsctx, JSPropertyEnum** tab, uint32_t* len, JSValueConst obj) {
    Cx* ctx = qjs::cx(jsctx);
    uint32_t n;
    try {
        n = hooksOf(ctx, obj).length(ctx, payload(obj));
    } catch (...) {
        rethrowAsJS(ctx);
        return -1;
    }
    auto* entries = static_cast<JSPropertyEnum*>(js_mallocz(wr::qjs::raw(ctx), sizeof(JSPropertyEnum) * (n ? n : 1)));
    if (!entries) {
        return -1;
    }
    for (uint32_t i = 0; i < n; i++) {
        entries[i].is_enumerable = true;
        entries[i].atom = JS_NewAtomUInt32(wr::qjs::raw(ctx), i);
    }
    *tab = entries;
    *len = n;
    return 0;
}

/// The property name as a string, or false for a symbol (NamedExotic::nameOf).
bool nameOf(Cx* ctx, JSAtom atom, String* out) {
    JSValue key = checked(ctx, JS_AtomToValue(wr::qjs::raw(ctx), atom));
    if (JS_IsSymbol(key)) {
        JS_FreeValue(wr::qjs::raw(ctx), key);
        return false;
    }
    *out = qjs::adoptString(ctx, key);
    return true;
}

int namedGetOwnProperty(JSContext* jsctx, JSPropertyDescriptor* desc, JSValueConst obj, JSAtom prop) {
    Cx* ctx = qjs::cx(jsctx);
    try {
        String name;
        if (!nameOf(ctx, prop, &name)) {
            return 0;
        }
        std::optional<String> value = hooksOf(ctx, obj).namedValue(ctx, payload(obj), name);
        if (!value) {
            return 0;
        }
        if (desc) {
            // WebIDL 3.9.6: writable with a named setter, enumerable without [LegacyUnenumerableNamedProperties].
            desc->flags = JS_PROP_ENUMERABLE | JS_PROP_WRITABLE | JS_PROP_CONFIGURABLE;
            desc->value = qjs::stringToJS(*value, ctx);
            desc->getter = JS_UNDEFINED;
            desc->setter = JS_UNDEFINED;
        }
        return 1;
    } catch (...) {
        rethrowAsJS(ctx);
        return -1;
    }
}

int namedGetOwnPropertyNames(JSContext* jsctx, JSPropertyEnum** tab, uint32_t* len, JSValueConst obj) {
    Cx* ctx = qjs::cx(jsctx);
    std::vector<String> names;
    try {
        names = hooksOf(ctx, obj).supportedNames(ctx, payload(obj));
    } catch (...) {
        rethrowAsJS(ctx);
        return -1;
    }
    auto* entries = static_cast<JSPropertyEnum*>(js_mallocz(wr::qjs::raw(ctx), sizeof(JSPropertyEnum) * (names.empty() ? 1 : names.size())));
    if (!entries) {
        return -1;
    }
    for (uint32_t i = 0; i < names.size(); i++) {
        JSValue text = qjs::stringToJS(names[i], ctx);
        JSAtom atom = JS_IsException(text) ? JS_ATOM_NULL : JS_ValueToAtom(wr::qjs::raw(ctx), text);
        JS_FreeValue(wr::qjs::raw(ctx), text);
        if (atom == JS_ATOM_NULL) {
            JS_FreePropertyEnum(wr::qjs::raw(ctx), entries, i);
            return -1;
        }
        entries[i].is_enumerable = true;
        entries[i].atom = atom;
    }
    *tab = entries;
    *len = uint32_t(names.size());
    return 0;
}

int namedDeleteProperty(JSContext* jsctx, JSValueConst obj, JSAtom prop) {
    Cx* ctx = qjs::cx(jsctx);
    try {
        String name;
        if (nameOf(ctx, prop, &name)) {
            hooksOf(ctx, obj).deleteNamed(ctx, payload(obj), name);
        }
        // Deleted, or an ordinary delete of a property the object does not have (QuickJS looked at its own ones).
        return 1;
    } catch (...) {
        rethrowAsJS(ctx);
        return -1;
    }
}

int namedDefineOwnProperty(JSContext* jsctx, JSValueConst obj, JSAtom prop, JSValueConst value, JSValueConst, JSValueConst, int flags) {
    Cx* ctx = qjs::cx(jsctx);
    try {
        String name;
        if (!nameOf(ctx, prop, &name)) {
            throw TypeError{"A symbol cannot be defined here."};
        }
        // WebIDL 3.9.3: only a data descriptor invokes the setter; anything else is refused.
        if ((flags & (JS_PROP_HAS_GET | JS_PROP_HAS_SET)) || !(flags & (JS_PROP_HAS_VALUE | JS_PROP_HAS_WRITABLE))) {
            if (flags & (JS_PROP_THROW | JS_PROP_THROW_STRICT)) {
                throw TypeError{"Only a string value can be defined here."};
            }
            return 0;
        }
        hooksOf(ctx, obj).setNamed(ctx, payload(obj), name, qjs::stringFromJS(ctx, value));
        return 1;
    } catch (...) {
        rethrowAsJS(ctx);
        return -1;
    }
}

int namedSetProperty(JSContext* jsctx, JSValueConst obj, JSAtom prop, JSValueConst value, JSValueConst receiver, int flags) {
    Cx* ctx = qjs::cx(jsctx);
    try {
        if (!JS_IsObject(receiver) || JS_VALUE_GET_PTR(receiver) != JS_VALUE_GET_PTR(obj)) {
            // A write through an object that inherits from the map makes the receiver an own data property.
            if (!JS_IsObject(receiver)) {
                if (flags & (JS_PROP_THROW | JS_PROP_THROW_STRICT)) {
                    throw TypeError{"The receiver is not an object."};
                }
                return 0;
            }
            return JS_DefinePropertyValue(wr::qjs::raw(ctx), receiver, prop, JS_DupValue(wr::qjs::raw(ctx), value), JS_PROP_C_W_E);
        }
        String name;
        if (!nameOf(ctx, prop, &name)) {
            throw TypeError{"A symbol cannot be set here."};
        }
        hooksOf(ctx, obj).setNamed(ctx, payload(obj), name, qjs::stringFromJS(ctx, value));
        return 1;
    } catch (...) {
        rethrowAsJS(ctx);
        return -1;
    }
}

constexpr JSClassExoticMethods kIndexed = {
    .get_own_property = indexedGetOwnProperty,
    .get_own_property_names = indexedGetOwnPropertyNames,
};

constexpr JSClassExoticMethods kNamed = {
    .get_own_property = namedGetOwnProperty,
    .get_own_property_names = namedGetOwnPropertyNames,
    .delete_property = namedDeleteProperty,
    .define_own_property = namedDefineOwnProperty,
    .set_property = namedSetProperty,
};

} // namespace

const JSClassExoticMethods* QuickJSCx::valueAPIExotic(ExoticKind kind) {
    switch (kind) {
    case ExoticKind::Indexed:
        return &kIndexed;
    case ExoticKind::Named:
        return &kNamed;
    case ExoticKind::None:
        break;
    }
    return nullptr;
}

} // namespace wr
