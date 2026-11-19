#include "Sources/DOM/Attr.h"

#include "Generated/Bindings.h"
#include "Sources/DOM/DOM.h"

namespace wr {

Attr::Attr(Cx* ctx, Document& document, Namespace ns, AtomId otherNamespace, AtomId prefix, AtomId localName, String value)
    : Node(ctx, NodeType::Attribute, &document), m_ns(ns) {
    m_localName = ctx->atom(localName);
    if (prefix != kNullAtom) {
        m_prefix = ctx->atom(prefix);
    }
    if (otherNamespace != kNullAtom) {
        m_otherNamespace = ctx->atom(otherNamespace);
    }
    m_value = std::move(value);
}

void Attr::attachTo(Cx* ctx, Element& element) {
    m_owner = &element;
    m_ownerRef.set(*this, element.object(ctx));
    // DOM "append" and "replace an attribute": it is in its element's document.
    this->setNodeDocument(ctx, element.nodeDocument());
    // The entry holds the value now: a copy here would keep a value the element has since replaced.
    m_value = String();
}

void Attr::detach(String value) {
    m_value = std::move(value);
    m_owner = nullptr;
    m_ownerRef.clear(*this);
}

String Attr::currentValue(Cx* ctx) const {
    if (m_owner) {
        int i = m_owner->indexOfAttr(ctx, *this);
        if (i >= 0) {
            return m_owner->attributeAt(size_t(i)).value;
        }
    }
    return m_value;
}

void Attr::setValue(Cx* ctx, String value) {
    if (m_owner) {
        int i = m_owner->indexOfAttr(ctx, *this);
        if (i >= 0) {
            m_owner->changeAttribute(ctx, size_t(i), value);
            return;
        }
    }
    m_value = std::move(value);
}

std::optional<String> Attr::prefix(Cx* ctx) {
    if (m_prefix.id() == kNullAtom) {
        return std::nullopt;
    }
    return ctx->atomToString(m_prefix.id());
}

String Attr::name(Cx* ctx) {
    String local = ctx->atomToString(m_localName.id());
    if (m_prefix.id() == kNullAtom) {
        return local;
    }
    return ctx->atomToString(m_prefix.id()).concat(ctx, String::fromUTF8(ctx, ":")).concat(ctx, local);
}

Ref<Node> Attr::cloneShallow(Cx* ctx, Document& document) {
    return create<Attr>(ctx, idl::kAttr, ctx, document, m_ns, m_otherNamespace.id(), m_prefix.id(), m_localName.id(), this->currentValue(ctx));
}

bool Attr::equalsShallow(Cx* ctx, Node& other) {
    auto& o = static_cast<Attr&>(other);
    return m_ns == o.m_ns && m_otherNamespace.id() == o.m_otherNamespace.id() && m_localName.id() == o.m_localName.id() && this->currentValue(ctx).equals(ctx, o.currentValue(ctx));
}

void Attr::trace(Tracer& t) const {
    m_ownerRef.mark(t);
    Node::trace(t);
}

void Attr::dispose() {
    m_localName = Atom();
    m_prefix = Atom();
    m_otherNamespace = Atom();
    m_value = String();
    m_owner = nullptr;
    m_ownerRef.clear(*this);
    Node::dispose();
}

} // namespace wr
