#pragma once

#include "Sources/Engine/Cx.h"
#include "Sources/DOM/Namespaces.h"
#include "Sources/DOM/Node.h"

namespace wr {

class Attr;
class CSSStyleDeclaration;
class DOMStringMap;
class DOMTokenList;
class NamedNodeMap;

/// One entry of an element's attribute list: counted references the element releases. Its Attr object is made on
/// first request and then kept (traced); while it exists, the value lives here, not in the Attr.
struct Attribute {
    Atom localName;
    Namespace ns = Namespace::None;
    Atom otherNamespace;
    Atom prefix;
    /// The value, in the runtime's storage (spec §6).
    String value;
    Held node;
    /// The batch of this attribute's last counted change (Node::countsChange; limit.batch).
    uint64_t opBatch = 0;
    /// The batch it was added in (limit.batch: an inline style added in the current batch goes whole, as one change).
    uint64_t addedBatch = 0;
};

/// The parts of a qualified attribute name, validated (DOM "validate and extract" for an attribute).
struct AttributeName {
    Namespace ns = Namespace::None;
    Atom otherNamespace;
    Atom prefix;
    Atom localName;
};

/// DOM "validate and extract" with the attribute rules: throws InvalidCharacterError or NamespaceError.
AttributeName validateAndExtractAttributeName(Cx* ctx, const std::optional<String>& namespaceURI, const String& qualifiedName);

class Animation;
class DOMRect;
class DOMRectList;

namespace idl {
struct GetAnimationsOptions;
struct KeyframeAnimationOptions;
} // namespace idl

class Element : public Node {
public:
    /// The atoms are borrowed; the element keeps its own references.
    Element(Cx* ctx, Document& document, Namespace ns, AtomId localName, AtomId prefix, AtomId otherNamespace);

    Namespace ns() const { return m_ns; }
    AtomId localNameAtom() const { return m_localName.id(); }
    AtomId prefixAtom() const { return m_prefix.id(); }
    AtomId otherNamespaceAtom() const { return m_otherNamespace.id(); }
    bool isHTMLElement() const { return m_ns == Namespace::HTML; }
    bool hasHTMLName(AtomId name) const { return m_ns == Namespace::HTML && m_localName.id() == name; }

    // The attribute list (https://dom.spec.whatwg.org/#concept-element-attributes). Views: an entry is valid until the
    // list next changes.
    size_t attributeCount() const { return m_attributes.size(); }
    const Attribute& attributeAt(size_t i) const { return m_attributes[i]; }
    /// The index of the attribute `localName` in namespace `ns` (`otherNamespace` for Other), or -1.
    int findByNamespace(Cx* ctx, Namespace ns, AtomId otherNamespace, AtomId localName) const;
    /// DOM "get an attribute by name": the first attribute whose qualified name is `qualifiedName`, lowercased first
    /// for an HTML element in an HTML document; or -1.
    int findByQualifiedName(Cx* ctx, const String& qualifiedName) const;
    /// The index of `attr`'s entry, or -1 when it is not one of this element's.
    int indexOfAttr(Cx* ctx, const Attr& attr) const;
    /// The value of the null-namespace attribute `localName`, as reflection and the DOM's "get an attribute value"
    /// read it.
    std::optional<String> attributeValue(Cx* ctx, AtomId localName) const;
    bool hasAttributeAtom(Cx* ctx, AtomId localName) const { return this->findByNamespace(ctx, Namespace::None, kNullAtom, localName) >= 0; }
    /// DOM "set an attribute value" with no namespace and no prefix.
    void setAttributeValue(Cx* ctx, AtomId localName, const String& value);
    /// DOM "remove an attribute by namespace and local name" with no namespace.
    void removeAttributeAtom(Cx* ctx, AtomId localName);
    /// The Attr of the entry at `index`, made on first request.
    Attr* attrAt(Cx* ctx, size_t index);
    String qualifiedNameOf(Cx* ctx, const Attribute& attribute) const;

    // The DOM's "change", "append", "remove" and "replace" an attribute: the only writers of the list. Each tells the
    // document's mutation listeners and the DOM state's attribute listeners (attributeChanged, by local name and
    // namespace) and bumps the document's version.
    void changeAttribute(Cx* ctx, size_t index, const String& value);
    /// The atoms are borrowed. `node`, when given, is a detached Attr that becomes the entry's.
    void appendAttribute(Cx* ctx, Namespace ns, AtomId otherNamespace, AtomId prefix, AtomId localName, const String& value, Attr* node);
    /// The caller holds a Ref to the entry's Attr if it still needs it.
    void removeAttributeAt(Cx* ctx, size_t index);
    /// Replaces the entry at `index` (same namespace and local name) with the detached `attr`, prefix included. The
    /// caller holds a Ref to the old Attr if it still needs it.
    void replaceAttributeAt(Cx* ctx, size_t index, Attr& attr);

    // Element
    std::optional<String> namespaceURI(Cx* ctx) { return namespaceURIOf(ctx, m_ns, m_otherNamespace.id()); }
    std::optional<String> prefix(Cx* ctx);
    String localName(Cx* ctx) { return ctx->atomToString(m_localName.id()); }
    String tagName(Cx* ctx);
    String nodeName(Cx* ctx) override { return this->tagName(ctx); }
    String id(Cx* ctx);
    void setId(Cx* ctx, String value);
    String className(Cx* ctx);
    void setClassName(Cx* ctx, String value);
    DOMTokenList* classList(Cx* ctx);
    String slot(Cx* ctx);
    void setSlot(Cx* ctx, String value);
    bool hasAttributes(Cx*) { return !m_attributes.empty(); }
    NamedNodeMap* attributes(Cx* ctx);
    std::vector<String> getAttributeNames(Cx* ctx);
    std::optional<String> getAttribute(Cx* ctx, String qualifiedName);
    std::optional<String> getAttributeNS(Cx* ctx, std::optional<String> namespaceURI, String localName);
    void setAttribute(Cx* ctx, String qualifiedName, String value);
    void setAttributeNS(Cx* ctx, std::optional<String> namespaceURI, String qualifiedName, String value);
    void removeAttribute(Cx* ctx, String qualifiedName);
    void removeAttributeNS(Cx* ctx, std::optional<String> namespaceURI, String localName);
    bool toggleAttribute(Cx* ctx, String qualifiedName, std::optional<bool> force);
    bool hasAttribute(Cx* ctx, String qualifiedName) { return this->findByQualifiedName(ctx, qualifiedName) >= 0; }
    bool hasAttributeNS(Cx* ctx, std::optional<String> namespaceURI, String localName);
    Attr* getAttributeNode(Cx* ctx, String qualifiedName);
    Attr* getAttributeNodeNS(Cx* ctx, std::optional<String> namespaceURI, String localName);
    /// Returns the replaced Attr as a Ref: this call may release the element's last reference to it.
    Ref<Attr> setAttributeNode(Cx* ctx, Attr* attr);
    Ref<Attr> setAttributeNodeNS(Cx* ctx, Attr* attr) { return this->setAttributeNode(ctx, attr); }
    Ref<Attr> removeAttributeNode(Cx* ctx, Attr* attr);
    // Selectors (SelectorMembers.cpp): this element is :scope. Throw DOMError SyntaxError.
    Element* closest(Cx* ctx, String selectors);
    bool matches(Cx* ctx, String selectors);
    bool webkitMatchesSelector(Cx* ctx, String selectors) { return this->matches(ctx, std::move(selectors)); }
    /// SDK v1 §2.10 (Sources/Host/Inert.cpp): a promise rejected with NotAllowedError.
    Value requestFullscreen(Cx* ctx, std::vector<Value> arguments);
    // HTMLOrSVGOrMathMLElement (HTMLElement, SVGElement)
    DOMStringMap* dataset(Cx* ctx);
    // CSSOM's ElementCSSInlineStyle (HTMLElement, SVGElement): the declaration block over the style attribute.
    CSSStyleDeclaration* style(Cx* ctx);
    // DOM Parsing and Serialization (HTML) and DOM's legacy insertAdjacent* (MarkupMembers.cpp). Divergence: M1a has no
    // XML parser, so the setters and insertAdjacentHTML throw NotSupportedError where an element of an XML document
    // (`new Document()`) would have its markup parsed as XML; the getters serialize such an element as HTML. Divergence:
    // the setters and insertAdjacentHTML also throw NotSupportedError for markup longer than 1,048,576 UTF-16 units,
    // which browsers accept; it bounds the transient parse heap (MarkupMembers.cpp, Parser.cpp).
    String innerHTML(Cx* ctx);
    void setInnerHTML(Cx* ctx, LegacyNullToEmptyString value);
    String outerHTML(Cx* ctx);
    void setOuterHTML(Cx* ctx, LegacyNullToEmptyString value);
    void insertAdjacentHTML(Cx* ctx, String position, String string);
    Element* insertAdjacentElement(Cx* ctx, String where, Element* element);
    void insertAdjacentText(Cx* ctx, String where, String data);

    // CSSOM View's geometry (V3 plan, Task 3; Sources/DOM/Geometry.cpp). Each one is a layout query.
    Ref<DOMRectList> getClientRects(Cx* ctx);
    Ref<DOMRect> getBoundingClientRect(Cx* ctx);
    /// Pointer Events' capture (Sources/Events/Taps.cpp): the element takes a press's pointer events from the next one.
    void setPointerCapture(Cx* ctx, int32_t pointerId);
    void releasePointerCapture(Cx* ctx, int32_t pointerId);
    bool hasPointerCapture(Cx* ctx, int32_t pointerId);

    // Web Animations' Animatable (V5e plan, Task 3; Sources/Animation/Animatable.cpp).
    Ref<Animation> animate(Cx* ctx, std::optional<Object> keyframes, std::variant<Unrestricted, idl::KeyframeAnimationOptions> options);
    std::vector<Ref<Animation>> getAnimations(Cx* ctx, const idl::GetAnimationsOptions& options);
    int32_t clientTop(Cx* ctx);
    int32_t clientLeft(Cx* ctx);
    int32_t clientWidth(Cx* ctx);
    int32_t clientHeight(Cx* ctx);
    /// Nothing scrolls: the offsets read 0, and a write or a scroll call does nothing but count one operation of the
    /// batch, as upstream's shim sends it to the renderer (widget-sandbox v0.6.0, Runtime::addRendererCall).
    double scrollTop(Cx*) { return 0; }
    void setScrollTop(Cx* ctx, Unrestricted) { this->noteRendererCall(ctx); }
    double scrollLeft(Cx*) { return 0; }
    void setScrollLeft(Cx* ctx, Unrestricted) { this->noteRendererCall(ctx); }
    void scroll(Cx* ctx, std::optional<Value>, std::optional<Value>) { this->noteRendererCall(ctx); }
    void scrollTo(Cx* ctx, std::optional<Value>, std::optional<Value>) { this->noteRendererCall(ctx); }
    void scrollBy(Cx* ctx, std::optional<Value>, std::optional<Value>) { this->noteRendererCall(ctx); }
    /// One renderer call on this element (Runtime::addRendererCall).
    void noteRendererCall(Cx* ctx);
    int32_t scrollWidth(Cx* ctx);
    int32_t scrollHeight(Cx* ctx);

    Ref<Node> cloneShallow(Cx* ctx, Document& document) override;
    bool equalsShallow(Cx* ctx, Node& other) override;
    /// The attributes' Attr objects follow the element (DOM "adopt"). A subclass that overrides this calls it.
    void adoptedInto(Cx* ctx, Document& document) override;
    void trace(Tracer& t) const override;
    void dispose() override;

private:
    /// The first attribute whose qualified name is exactly `qualifiedName`, or -1.
    int findQualified(Cx* ctx, const String& qualifiedName) const;
    /// `name` lowercased when this is an HTML element in an HTML document (the attribute-name rule of the DOM).
    String attributeNameCase(Cx* ctx, const String& name) const;

    Namespace m_ns;
    Atom m_localName;
    Atom m_prefix;
    Atom m_otherNamespace;
    Vector<Attribute> m_attributes;
    // The [SameObject] objects, made on first request: counted references, traced.
    Held m_classList;
    Held m_attributeMap;
    Held m_dataset;
    Held m_style;
};

} // namespace wr
