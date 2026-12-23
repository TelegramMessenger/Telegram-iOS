#include "Sources/DOM/NamedNodeMap.h"

#include "Sources/DOM/DOM.h"

namespace wr {

Value NamedNodeMap::indexedValue(Cx* ctx, uint32_t index) {
    return m_element->attrAt(ctx, index)->object(ctx);
}

Ref<Attr> NamedNodeMap::removeNamedItem(Cx* ctx, String qualifiedName) {
    Attr* attr = m_element->getAttributeNode(ctx, std::move(qualifiedName));
    if (!attr) {
        throw DOMError{"NotFoundError", "No attribute has that name."};
    }
    return m_element->removeAttributeNode(ctx, attr);
}

Ref<Attr> NamedNodeMap::removeNamedItemNS(Cx* ctx, std::optional<String> ns, String localName) {
    Attr* attr = m_element->getAttributeNodeNS(ctx, std::move(ns), std::move(localName));
    if (!attr) {
        throw DOMError{"NotFoundError", "No attribute has that name."};
    }
    return m_element->removeAttributeNode(ctx, attr);
}

} // namespace wr
