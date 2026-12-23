// Making an interface (WebIDL "create an interface object" and "create an interface prototype object"), once, when a
// script reads it from the global or the first object of its class is created.
#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Sources/Engine/QuickJS/Glue.h"
#include "Sources/Support/Errors.h"
#include "Sources/Engine/Atom.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Engine/QuickJS/QuickJSValues.h"

#include <stdexcept>
#include <string>

namespace wr {

static JSValue illegalConstructor(JSContext* jsctx, JSValueConst, int, JSValueConst*) { [[maybe_unused]] wr::Cx* ctx = wr::qjs::cx(jsctx);
    return JS_ThrowTypeError(wr::qjs::raw(ctx), "Illegal constructor");
}

void QuickJSCx::materialize(uint16_t i) {
    if (!JS_IsUndefined(m_prototypes[i])) {
        return;
    }
    Cx* ctx = this;
    const InterfaceInfo& info = m_table->interfaces[i];
    if (m_materializer) {
        // The value-API glue: the neutral materializer makes the objects; the class's prototype is set here as below.
        Local parentPrototype;
        Local parentObject;
        if (info.parent >= 0) {
            this->materialize(uint16_t(info.parent));
            parentPrototype = qjs::dup(ctx, m_prototypes[info.parent]);
            parentObject = qjs::dup(ctx, m_interfaceObjects[info.parent]);
        }
        Materializer::Made made = m_materializer->make(i, parentPrototype, parentObject);
        m_prototypes[i] = qjs::newRef(made.prototype);
        m_interfaceObjects[i] = qjs::newRef(made.interfaceObject);
        m_materialized++;
        JS_SetClassProto(wr::qjs::raw(ctx), this->classId(i), JS_DupValue(wr::qjs::raw(ctx), m_prototypes[i]));
        return;
    }
    const QuickJSInterfaceGlue& glue = m_table->quickjs->interfaces[i];

    Value parentPrototype;
    Value parentObject;
    if (info.parent >= 0) {
        this->materialize(uint16_t(info.parent));
        parentPrototype = qjs::dup(ctx, m_prototypes[info.parent]);
        parentObject = qjs::dup(ctx, m_interfaceObjects[info.parent]);
    } else {
        Value plain = qjs::adopt(ctx, checked(ctx, JS_NewObject(wr::qjs::raw(ctx))));
        parentPrototype = qjs::adopt(ctx, checked(ctx, JS_GetPrototype(wr::qjs::raw(ctx), qjs::raw(plain))));
    }
    Value proto = qjs::adopt(ctx, checked(ctx, JS_NewObjectProto(wr::qjs::raw(ctx), qjs::raw(parentPrototype))));
    JSCFunction* constructor = glue.constructor ? glue.constructor : &illegalConstructor;
    Value object = qjs::adopt(ctx, checked(ctx, JS_NewCFunction2(wr::qjs::raw(ctx), constructor, info.name, info.constructorLength, JS_CFUNC_constructor, 0)));
    if (info.parent >= 0) {
        check(ctx, JS_SetPrototype(wr::qjs::raw(ctx), qjs::raw(object), qjs::raw(parentObject)));
    }
    // object.prototype (not writable, enumerable or configurable) and prototype.constructor (writable, configurable).
    check(ctx, JS_SetConstructor(wr::qjs::raw(ctx), qjs::raw(object), qjs::raw(proto)));

    Value unscopables;
    for (uint16_t m = 0; m < info.memberCount; m++) {
        const MemberDef& def = info.members[m];
        const QuickJSMemberGlue& fns = glue.members[m];
        // [LegacyUnforgeable] members are own properties of each instance (defineUnforgeableMembers), and a [Global]
        // interface's regular members own properties of the global (installGlobalMembers). Neither is on the
        // prototype. Constants and static members stay where they are.
        if (def.kind != MemberKind::Constant && !def.isStatic && (def.unforgeable || info.isGlobal)) {
            continue;
        }
        JSValueConst target = def.isStatic ? qjs::raw(object) : qjs::raw(proto);
        switch (def.kind) {
        case MemberKind::Constant:
            check(ctx, JS_DefinePropertyValueStr(wr::qjs::raw(ctx), qjs::raw(proto), def.name, JS_NewInt64(wr::qjs::raw(ctx), def.constValue), JS_PROP_ENUMERABLE));
            check(ctx, JS_DefinePropertyValueStr(wr::qjs::raw(ctx), qjs::raw(object), def.name, JS_NewInt64(wr::qjs::raw(ctx), def.constValue), JS_PROP_ENUMERABLE));
            break;
        case MemberKind::Method: {
            JSValue fn = checked(ctx, JS_NewCFunction2(wr::qjs::raw(ctx), fns.method, def.name, def.length, JS_CFUNC_generic, 0));
            check(ctx, JS_DefinePropertyValueStr(wr::qjs::raw(ctx), target, def.name, fn, JS_PROP_C_W_E));
            break;
        }
        case MemberKind::Attribute: {
            // Through QuickJS's function-type union, as JS_NewCFunctionMagic does: a cast between the signatures is
            // -Wcast-function-type-mismatch.
            JSCFunctionType getterType;
            getterType.getter = fns.getter;
            std::string getterName = std::string("get ") + def.name;
            JSValue getter = checked(ctx, JS_NewCFunction2(wr::qjs::raw(ctx), getterType.generic, getterName.c_str(), 0, JS_CFUNC_getter, 0));
            JSValue setter = JS_UNDEFINED;
            if (def.hasSetter) {
                JSCFunctionType setterType;
                setterType.setter = fns.setter;
                std::string setterName = std::string("set ") + def.name;
                setter = JS_NewCFunction2(wr::qjs::raw(ctx), setterType.generic, setterName.c_str(), 1, JS_CFUNC_setter, 0);
                if (JS_IsException(setter)) {
                    JS_FreeValue(wr::qjs::raw(ctx), getter);
                    throw Thrown{};
                }
            }
            JSAtom atom = JS_NewAtom(wr::qjs::raw(ctx), def.name);
            int status = JS_DefinePropertyGetSet(wr::qjs::raw(ctx), target, atom, getter, setter, JS_PROP_ENUMERABLE | JS_PROP_CONFIGURABLE);
            JS_FreeAtom(wr::qjs::raw(ctx), atom);
            check(ctx, status);
            break;
        }
        }
        if (def.unscopable) {
            if (!unscopables.context()) {
                unscopables = qjs::adopt(ctx, checked(ctx, JS_NewObjectProto(wr::qjs::raw(ctx), JS_NULL)));
            }
            check(ctx, JS_DefinePropertyValueStr(wr::qjs::raw(ctx), qjs::raw(unscopables), def.name, JS_TRUE, JS_PROP_C_W_E));
        }
    }
    if (unscopables.context()) {
        check(ctx, JS_DefinePropertyValue(wr::qjs::raw(ctx), qjs::raw(proto), m_unscopables, qjs::release(unscopables), JS_PROP_CONFIGURABLE));
    }
    check(ctx, JS_DefinePropertyValue(wr::qjs::raw(ctx), qjs::raw(proto), m_toStringTag, JS_NewString(wr::qjs::raw(ctx), info.name), JS_PROP_CONFIGURABLE));
    // WebIDL "define the iteration methods": @@iterator for indexed properties, the rest for a value iterator only (the
    // generator makes every value iterator indexed). The functions are Array.prototype's own, taken when the runtime
    // was made, before any script ran.
    if (info.indexedIterator) {
        check(ctx, JS_DefinePropertyValue(wr::qjs::raw(ctx), qjs::raw(proto), m_iterator, JS_DupValue(wr::qjs::raw(ctx), m_arrayValues), JS_PROP_WRITABLE | JS_PROP_CONFIGURABLE));
    }
    if (info.valueIterable) {
        check(ctx, JS_DefinePropertyValueStr(wr::qjs::raw(ctx), qjs::raw(proto), "entries", JS_DupValue(wr::qjs::raw(ctx), m_arrayEntries), JS_PROP_C_W_E));
        check(ctx, JS_DefinePropertyValueStr(wr::qjs::raw(ctx), qjs::raw(proto), "keys", JS_DupValue(wr::qjs::raw(ctx), m_arrayKeys), JS_PROP_C_W_E));
        check(ctx, JS_DefinePropertyValueStr(wr::qjs::raw(ctx), qjs::raw(proto), "values", JS_DupValue(wr::qjs::raw(ctx), m_arrayValues), JS_PROP_C_W_E));
        check(ctx, JS_DefinePropertyValueStr(wr::qjs::raw(ctx), qjs::raw(proto), "forEach", JS_DupValue(wr::qjs::raw(ctx), m_arrayForEach), JS_PROP_C_W_E));
    }

    if (info.pairIterable) {
        this->definePairIteration(i, qjs::raw(proto));
    }

    m_prototypes[i] = qjs::release(proto);
    m_interfaceObjects[i] = qjs::release(object);
    m_materialized++;
    // The class's prototype in this context (quickjs-ng change 4 then finds the slot set and keeps it).
    JS_SetClassProto(wr::qjs::raw(ctx), this->classId(i), JS_DupValue(wr::qjs::raw(ctx), m_prototypes[i]));
}

JSValueConst QuickJSCx::memberFunction(uint16_t iface, uint16_t member, bool setter) {
    size_t slot = (size_t(m_memberBase[iface]) + member) * 2 + (setter ? 1 : 0);
    JSValue& cached = m_memberFunctions[slot];
    if (!JS_IsUndefined(cached)) {
        return cached;
    }
    Cx* ctx = this;
    const MemberDef& def = m_table->interfaces[iface].members[member];
    const QuickJSMemberGlue& fns = m_table->quickjs->interfaces[iface].members[member];
    if (def.kind == MemberKind::Method) {
        cached = checked(ctx, JS_NewCFunction2(wr::qjs::raw(ctx), fns.method, def.name, def.length, JS_CFUNC_generic, 0));
    } else if (!setter) {
        JSCFunctionType getterType;
        getterType.getter = fns.getter;
        std::string name = std::string("get ") + def.name;
        cached = checked(ctx, JS_NewCFunction2(wr::qjs::raw(ctx), getterType.generic, name.c_str(), 0, JS_CFUNC_getter, 0));
    } else if (def.hasSetter) {
        JSCFunctionType setterType;
        setterType.setter = fns.setter;
        std::string name = std::string("set ") + def.name;
        cached = checked(ctx, JS_NewCFunction2(wr::qjs::raw(ctx), setterType.generic, name.c_str(), 1, JS_CFUNC_setter, 0));
    }
    return cached;
}

void QuickJSCx::defineMember(JSValueConst object, uint16_t iface, uint16_t member, int flags) {
    Cx* ctx = this;
    const MemberDef& def = m_table->interfaces[iface].members[member];
    // The functions first: making one can throw, and nothing is held yet.
    JSValueConst first = this->memberFunction(iface, member, false);
    JSValueConst second = def.kind == MemberKind::Attribute ? this->memberFunction(iface, member, true) : JS_UNDEFINED;
    JSAtom atom = JS_NewAtom(wr::qjs::raw(ctx), def.name);
    if (atom == JS_ATOM_NULL) {
        throw Thrown{};
    }
    int status;
    if (def.kind == MemberKind::Method) {
        status = JS_DefinePropertyValue(wr::qjs::raw(ctx), object, atom, JS_DupValue(wr::qjs::raw(ctx), first), flags);
    } else {
        status = JS_DefinePropertyGetSet(wr::qjs::raw(ctx), object, atom, JS_DupValue(wr::qjs::raw(ctx), first), JS_DupValue(wr::qjs::raw(ctx), second), flags);
    }
    JS_FreeAtom(wr::qjs::raw(ctx), atom);
    check(ctx, status);
}

void QuickJSCx::defineUnforgeableMembers(JSValueConst object, uint16_t iface) {
    for (int i = iface; i >= 0; i = m_table->interfaces[i].parent) {
        const InterfaceInfo& info = m_table->interfaces[i];
        for (uint16_t m = 0; m < info.memberCount; m++) {
            const MemberDef& def = info.members[m];
            if (!def.unforgeable || def.isStatic || def.kind == MemberKind::Constant) {
                continue;
            }
            // WebIDL: an unforgeable attribute is an enumerable, non-configurable accessor; an unforgeable operation
            // an enumerable, non-writable, non-configurable data property.
            this->defineMember(object, uint16_t(i), m, JS_PROP_ENUMERABLE);
        }
    }
}

void QuickJSCx::installGlobalMembers(uint16_t iface) {
    if (int(iface) != m_globalInterface) {
        throw std::logic_error("installGlobalMembers: not the table's [Global] interface");
    }
    Cx* ctx = this;
    const InterfaceInfo& info = m_table->interfaces[iface];
    this->materialize(iface);
    Value global = qjs::adopt(ctx, JS_GetGlobalObject(wr::qjs::raw(ctx)));
    check(ctx, JS_SetPrototype(wr::qjs::raw(ctx), qjs::raw(global), m_prototypes[iface]));
    // QuickJS gives the global its own @@toStringTag ("global"). It gives way too: the global's tag is its
    // interface's, from the prototype (Object.prototype.toString.call(window) is "[object Window]").
    check(ctx, JS_DeleteProperty(wr::qjs::raw(ctx), qjs::raw(global), m_toStringTag, 0));
    if (m_materializer) {
        m_materializer->installGlobalMembers(iface);
        return;
    }
    // Once, at setup, over the static table.
    for (uint16_t m = 0; m < info.memberCount; m++) {
        const MemberDef& def = info.members[m];
        if (def.kind == MemberKind::Constant || def.isStatic) {
            continue;
        }
        JSAtom atom = JS_NewAtom(wr::qjs::raw(ctx), def.name);
        if (atom == JS_ATOM_NULL) {
            throw Thrown{};
        }
        // An engine global of the same name (QuickJS's queueMicrotask and performance) gives way to the IDL member.
        int deleted = JS_DeleteProperty(wr::qjs::raw(ctx), qjs::raw(global), atom, 0);
        if (deleted <= 0) {
            JS_FreeAtom(wr::qjs::raw(ctx), atom);
            if (deleted < 0) {
                throw Thrown{};
            }
            throw std::logic_error(std::string("installGlobalMembers: cannot replace the global's ") + def.name);
        }
        if (def.kind == MemberKind::Method && !def.unforgeable) {
            // Lazy, like an interface object: the function is made the first time a script reads or describes it.
            int status = JS_DefineHostAutoInitProperty(wr::qjs::raw(ctx), qjs::raw(global), atom, reinterpret_cast<void*>(qjs::kGlobalMemberTag | (uintptr_t(iface) << 16) | m), JS_PROP_C_W_E);
            JS_FreeAtom(wr::qjs::raw(ctx), atom);
            check(ctx, status);
            continue;
        }
        JS_FreeAtom(wr::qjs::raw(ctx), atom);
        // An accessor cannot be lazy (an auto-init entry only becomes a data property), so attributes are made now.
        this->defineMember(qjs::raw(global), iface, m, def.unforgeable ? JS_PROP_ENUMERABLE : JS_PROP_ENUMERABLE | JS_PROP_CONFIGURABLE);
    }
    if (info.parent >= 0) {
        this->defineUnforgeableMembers(qjs::raw(global), uint16_t(info.parent));
    }
}

} // namespace wr
