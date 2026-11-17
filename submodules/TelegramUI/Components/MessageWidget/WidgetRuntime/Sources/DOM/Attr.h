#pragma once

#include "Sources/Engine/Cx.h"
#include "Sources/DOM/Namespaces.h"
#include "Sources/DOM/Node.h"

namespace wr {

class Element;

/// An attribute as a node (DOM's Attr). While it belongs to an element, its value lives in the element's entry and the
/// Attr holds a counted, traced reference to the element; on its own it keeps its value.
class Attr : public Node {
public:
    /// The atoms are borrowed; the Attr keeps its own references.
    Attr(Cx* ctx, Document& document, Namespace ns, AtomId otherNamespace, AtomId prefix, AtomId localName, String value);

    Namespace ns() const { return m_ns; }
    AtomId localNameAtom() const { return m_localName.id(); }
    AtomId prefixAtom() const { return m_prefix.id(); }
    AtomId otherNamespaceAtom() const { return m_otherNamespace.id(); }
    /// The element whose attribute it is (a view: the Attr holds the reference).
    Element* owner() const { return m_owner; }
    /// It is `element`'s from now on, in `element`'s document: its value lives in the element's entry.
    void attachTo(Cx* ctx, Element& element);
    /// Its element let it go: it holds `value` (its own reference). Releases nothing but the element, so the element
    /// may call it at any point of an edit.
    void detach(String value);
    String currentValue(Cx* ctx) const;

    // Attr
    std::optional<String> namespaceURI(Cx* ctx) { return namespaceURIOf(ctx, m_ns, m_otherNamespace.id()); }
    std::optional<String> prefix(Cx* ctx);
    String localName(Cx* ctx) { return ctx->atomToString(m_localName.id()); }
    String name(Cx* ctx);
    String value(Cx* ctx) { return this->currentValue(ctx); }
    /// DOM "set an existing attribute value".
    void setValue(Cx* ctx, String value);
    Element* ownerElement(Cx*) { return m_owner; }
    bool specified(Cx*) { return true; }
    String nodeName(Cx* ctx) override { return this->name(ctx); }

    Ref<Node> cloneShallow(Cx* ctx, Document& document) override;
    bool equalsShallow(Cx* ctx, Node& other) override;
    void trace(Tracer& t) const override;
    void dispose() override;

private:
    Namespace m_ns;
    Atom m_localName;
    Atom m_prefix;
    Atom m_otherNamespace;
    /// The value while it has no element (undefined while it has one).
    String m_value;
    Element* m_owner = nullptr;
    Held m_ownerRef;
};

} // namespace wr
