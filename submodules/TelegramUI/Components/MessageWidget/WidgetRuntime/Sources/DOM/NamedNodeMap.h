#pragma once

#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Sources/DOM/Element.h"

namespace wr {

/// An element's attribute list as Attr nodes (DOM's NamedNodeMap, `element.attributes`). It holds its element alive:
/// a counted, traced reference, as the element holds it.
class NamedNodeMap : public PlatformObject {
public:
    NamedNodeMap(Cx* ctx, Element& element) : m_element(&element) { m_elementRef.value = JS_DupValue(wr::qjs::raw(ctx), element.object()); }
    uint32_t length(Cx*) { return uint32_t(m_element->attributeCount()); }
    Attr* item(Cx* ctx, uint32_t index) { return index < m_element->attributeCount() ? m_element->attrAt(ctx, index) : nullptr; }
    /// For IndexedExotic: `index` is below length().
    JSValue indexedValue(Cx* ctx, uint32_t index);
    Attr* getNamedItem(Cx* ctx, String qualifiedName) { return m_element->getAttributeNode(ctx, std::move(qualifiedName)); }
    Attr* getNamedItemNS(Cx* ctx, std::optional<String> ns, String localName) { return m_element->getAttributeNodeNS(ctx, std::move(ns), std::move(localName)); }
    Ref<Attr> setNamedItem(Cx* ctx, Attr* attr) { return m_element->setAttributeNode(ctx, attr); }
    Ref<Attr> setNamedItemNS(Cx* ctx, Attr* attr) { return m_element->setAttributeNode(ctx, attr); }
    Ref<Attr> removeNamedItem(Cx* ctx, String qualifiedName);
    Ref<Attr> removeNamedItemNS(Cx* ctx, std::optional<String> ns, String localName);
    void trace(JSRuntime* rt, JS_MarkFunc* mark) const override { m_elementRef.mark(rt, mark); }
    void dispose(JSRuntime* rt) override { m_elementRef.clear(rt); }

private:
    Element* m_element;
    Held m_elementRef;
};

} // namespace wr
