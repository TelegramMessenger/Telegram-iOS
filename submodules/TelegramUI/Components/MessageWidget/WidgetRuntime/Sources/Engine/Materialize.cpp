#include "Sources/Engine/Materialize.h"

#include <stdexcept>
#include <string>

#include "Sources/Support/Errors.h"

namespace wr {

namespace {

Local illegalConstructor(Cx* ctx, const Local&, std::span<const Local>) {
    ctx->throwError(ErrorKind::TypeError, "Illegal constructor");
}

constexpr uint8_t kAll = PropertyFlags::Writable | PropertyFlags::Enumerable | PropertyFlags::Configurable;

} // namespace

Materializer::Materializer(Cx* ctx, const InterfaceTable& table) : m_ctx(ctx), m_table(table), m_glue(*table.valueAPI) {
    uint32_t total = 0;
    for (uint16_t i = 0; i < table.count; i++) {
        m_memberBase.push_back(total);
        total += table.interfaces[i].memberCount;
    }
    m_functions.resize(size_t(total) * 2);
}

Local Materializer::memberFunction(uint16_t iface, uint16_t member, bool setter) {
    Value& cached = m_functions[(size_t(m_memberBase[iface]) + member) * 2 + (setter ? 1 : 0)];
    if (cached.context()) {
        return Local(cached);
    }
    const MemberDef& def = m_table.interfaces[iface].members[member];
    const ValueAPIMemberGlue& fns = m_glue.interfaces[iface].members[member];
    if (def.kind == MemberKind::Method) {
        cached = m_ctx->newFunction(fns.method, def.name, def.length);
    } else if (!setter) {
        cached = m_ctx->newFunction(fns.getter, (std::string("get ") + def.name).c_str(), 0);
    } else if (def.hasSetter) {
        cached = m_ctx->newFunction(fns.setter, (std::string("set ") + def.name).c_str(), 1);
    } else {
        return m_ctx->undefined();
    }
    return Local(cached);
}

void Materializer::defineMember(const Local& object, uint16_t iface, uint16_t member, uint8_t flags) {
    const MemberDef& def = m_table.interfaces[iface].members[member];
    // The functions first: making one can throw, and nothing is defined yet.
    const Local first = this->memberFunction(iface, member, false);
    if (def.kind == MemberKind::Method) {
        m_ctx->defineData(object, def.name, first, flags);
        return;
    }
    const Local second = this->memberFunction(iface, member, true);
    m_ctx->defineAccessor(object, def.name, first, second, flags);
}

Materializer::Made Materializer::make(uint16_t i, const Local& parentPrototype, const Local& parentInterfaceObject, const Local* prototypeObject) {
    Cx* ctx = m_ctx;
    const InterfaceInfo& info = m_table.interfaces[i];
    const ValueAPIInterfaceGlue& glue = m_glue.interfaces[i];

    const Local protoParent = info.parent >= 0 ? parentPrototype : ctx->intrinsic(Intrinsic::ObjectPrototype);
    Local proto;
    if (prototypeObject) {
        proto = *prototypeObject;
        ctx->setPrototypeOf(proto, protoParent);
    } else {
        proto = ctx->newObjectWithPrototype(protoParent);
    }
    const Local object = ctx->newConstructor(glue.constructor ? glue.constructor : &illegalConstructor, info.name, info.constructorLength);
    if (info.parent >= 0) {
        ctx->setPrototypeOf(object, parentInterfaceObject);
    }
    ctx->defineConstructorLinks(object, proto);

    Local unscopables;
    for (uint16_t m = 0; m < info.memberCount; m++) {
        const MemberDef& def = info.members[m];
        const ValueAPIMemberGlue& fns = glue.members[m];
        // [LegacyUnforgeable] members are own properties of each instance (defineUnforgeableMembers), and a [Global]
        // interface's regular members own properties of the global (installGlobalMembers). Neither is on the
        // prototype. Constants and static members stay where they are.
        if (def.kind != MemberKind::Constant && !def.isStatic && (def.unforgeable || info.isGlobal)) {
            continue;
        }
        const Local& target = def.isStatic ? object : proto;
        switch (def.kind) {
        case MemberKind::Constant:
            ctx->defineData(proto, def.name, ctx->number(double(def.constValue)), PropertyFlags::Enumerable);
            ctx->defineData(object, def.name, ctx->number(double(def.constValue)), PropertyFlags::Enumerable);
            break;
        case MemberKind::Method:
            ctx->defineData(target, def.name, ctx->newFunction(fns.method, def.name, def.length), kAll);
            break;
        case MemberKind::Attribute: {
            const Local getter = ctx->newFunction(fns.getter, (std::string("get ") + def.name).c_str(), 0);
            const Local setter = def.hasSetter ? ctx->newFunction(fns.setter, (std::string("set ") + def.name).c_str(), 1) : ctx->undefined();
            ctx->defineAccessor(target, def.name, getter, setter, PropertyFlags::Enumerable | PropertyFlags::Configurable);
            break;
        }
        }
        if (def.unscopable) {
            if (!unscopables.context()) {
                unscopables = ctx->newObjectWithPrototype(ctx->null());
            }
            ctx->defineData(unscopables, def.name, ctx->boolean(true), kAll);
        }
    }
    if (unscopables.context()) {
        ctx->defineData(proto, ctx->wellKnownSymbol(WellKnownSymbol::Unscopables), unscopables, PropertyFlags::Configurable);
    }
    ctx->defineData(proto, ctx->wellKnownSymbol(WellKnownSymbol::ToStringTag), ctx->string(String::fromUTF8(ctx, info.name)), PropertyFlags::Configurable);
    // WebIDL "define the iteration methods": @@iterator for indexed properties, the rest for a value iterator only (the
    // generator makes every value iterator indexed). Array.prototype's own, as they were before any script ran.
    if (info.indexedIterator) {
        ctx->defineData(proto, ctx->wellKnownSymbol(WellKnownSymbol::Iterator), ctx->intrinsic(Intrinsic::ArrayValues),
                        PropertyFlags::Writable | PropertyFlags::Configurable);
    }
    if (info.valueIterable) {
        ctx->defineData(proto, "entries", ctx->intrinsic(Intrinsic::ArrayEntries), kAll);
        ctx->defineData(proto, "keys", ctx->intrinsic(Intrinsic::ArrayKeys), kAll);
        ctx->defineData(proto, "values", ctx->intrinsic(Intrinsic::ArrayValues), kAll);
        ctx->defineData(proto, "forEach", ctx->intrinsic(Intrinsic::ArrayForEach), kAll);
    }
    if (info.pairIterable) {
        ctx->definePairIteration(proto, i);
    }
    return Made{Value(proto), Value(object)};
}

void Materializer::defineUnforgeableMembers(const Local& object, uint16_t iface) {
    for (int i = iface; i >= 0; i = m_table.interfaces[i].parent) {
        const InterfaceInfo& info = m_table.interfaces[i];
        for (uint16_t m = 0; m < info.memberCount; m++) {
            const MemberDef& def = info.members[m];
            if (!def.unforgeable || def.isStatic || def.kind == MemberKind::Constant) {
                continue;
            }
            // WebIDL: an unforgeable attribute is an enumerable, non-configurable accessor; an unforgeable operation
            // an enumerable, non-writable, non-configurable data property.
            this->defineMember(object, uint16_t(i), m, PropertyFlags::Enumerable);
        }
    }
}

void Materializer::installGlobalMembers(uint16_t iface) {
    Cx* ctx = m_ctx;
    const InterfaceInfo& info = m_table.interfaces[iface];
    const Local global = ctx->globalObject();
    for (uint16_t m = 0; m < info.memberCount; m++) {
        const MemberDef& def = info.members[m];
        if (def.kind == MemberKind::Constant || def.isStatic) {
            continue;
        }
        // An engine global of the same name (QuickJS's queueMicrotask and performance) gives way to the IDL member.
        if (!ctx->deleteProperty(global, def.name)) {
            throw std::logic_error(std::string("installGlobalMembers: cannot replace the global's ") + def.name);
        }
        if (def.kind == MemberKind::Method && !def.unforgeable) {
            ctx->defineData(global, def.name, this->memberFunction(iface, m, false), kAll);
            continue;
        }
        this->defineMember(global, iface, m, def.unforgeable ? PropertyFlags::Enumerable : PropertyFlags::Enumerable | PropertyFlags::Configurable);
    }
    if (info.parent >= 0) {
        this->defineUnforgeableMembers(global, uint16_t(info.parent));
    }
}

} // namespace wr
