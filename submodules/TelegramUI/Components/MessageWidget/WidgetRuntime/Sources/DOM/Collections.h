// The DOM's collections (https://dom.spec.whatwg.org/#interface-nodelist): NodeList (child lists, static lists,
// getElementsByName) and HTMLCollection (children, getElementsByTagName/TagNameNS/ClassName). A live collection holds
// its root (a counted, traced reference) and recomputes when the root's node document's version moved since it last
// looked; HTMLCollection has no named properties in M1a (M1a plan, ruling 3: namedItem is an ordinary method).
#pragma once

#include <span>

#include "Sources/Engine/Cx.h"
#include <vector>

#include "Sources/DOM/Element.h"

namespace wr {

class Document;

class NodeList : public PlatformObject {
public:
    virtual uint32_t length(Cx* ctx) = 0;
    virtual Node* item(Cx* ctx, uint32_t index) = 0;
    Value indexedValue(Cx* ctx, uint32_t index) {
        Node* n = this->item(ctx, index);
        return n ? n->object(ctx) : ctx->undefined();
    }
};

/// What a live collection last found. Its `Element*` views are valid exactly while the document they were found in is
/// still the root's node document at the version recorded: every change to a tree bumps its node document's version
/// (the three child-list writers, the attribute writers, character data, the mode, adopting a node into it), and an
/// unchanged tree keeps every node in it alive. The document is held, counted and traced: once the root has moved to
/// another document the old one could otherwise be freed and a new document made at its address, whose version counts
/// from its own start and can be driven by script to the recorded number.
class LiveElements {
public:
    explicit LiveElements(MemoryAccount& memory) : m_elements(Allocator<Element*>(memory)) {}
    /// The elements, if they are still the answer for `document`; else nullptr.
    const Vector<Element*>* current(const Document& document) const;
    /// Empties the answer for a new walk. Until record(), it is current for no document: a walk the memory limit stops
    /// is redone on the next read.
    Vector<Element*>& restart();
    /// The walk is complete: the elements are the answer for `document` at its version now.
    /// `owner` is the collection whose cache this is: the document is its edge.
    void record(Cx* ctx, PlatformObject& owner, Document& document);
    void trace(Tracer& t) const { m_documentRef.mark(t); }
    void clear(PlatformObject& owner);

private:
    Vector<Element*> m_elements;
    const Document* m_document = nullptr;
    Held m_documentRef;
    uint64_t m_version = 0;
};

/// Node.childNodes: live, over the root's children.
class ChildNodeList : public NodeList {
public:
    ChildNodeList(Cx* ctx, Node& root) : m_root(&root) { m_rootRef.set(*this, root.object(ctx)); }
    uint32_t length(Cx*) override { return uint32_t(m_root->childCount()); }
    Node* item(Cx*, uint32_t index) override { return index < m_root->childCount() ? m_root->childAt(index) : nullptr; }
    void trace(Tracer& t) const override { m_rootRef.mark(t); }
    void dispose() override { m_rootRef.clear(*this); }

private:
    Node* m_root;
    Held m_rootRef;
};

/// A static list (querySelectorAll): it holds its nodes.
class StaticNodeList : public NodeList {
public:
    explicit StaticNodeList(Cx* ctx) : m_items(Allocator<Held>(ctx)) {}
    static Ref<StaticNodeList> make(Cx* ctx, const std::vector<Node*>& nodes);
    uint32_t length(Cx*) override { return uint32_t(m_items.size()); }
    Node* item(Cx*, uint32_t index) override { return index < m_items.size() ? m_items[index].as<Node>(this->heap()) : nullptr; }
    void trace(Tracer& t) const override;
    void dispose() override;

private:
    Vector<Held> m_items;
};

/// Document.getElementsByName: live.
class NameNodeList : public NodeList {
public:
    NameNodeList(Cx* ctx, Document& document, const String& name);
    uint32_t length(Cx* ctx) override { return uint32_t(this->elements(ctx).size()); }
    Node* item(Cx* ctx, uint32_t index) override;
    void trace(Tracer& t) const override;
    void dispose() override;

private:
    const Vector<Element*>& elements(Cx* ctx);
    Node* m_root;
    Held m_rootRef;
    Held m_name;
    LiveElements m_cache;
};

class HTMLCollection : public PlatformObject {
public:
    enum class Kind : uint8_t { Children, TagName, TagNameNS, ClassName };
    HTMLCollection(Cx* ctx, Node& root, Kind kind);
    /// Filters (set once, after construction).
    void setQualifiedName(Cx* ctx, const String& qualifiedName);
    void setNamespaceAndLocalName(Cx* ctx, const std::optional<String>& ns, const String& localName);
    void setClassNames(Cx* ctx, const String& classNames);

    uint32_t length(Cx* ctx) { return uint32_t(this->elements(ctx).size()); }
    Element* item(Cx* ctx, uint32_t index);
    Element* namedItem(Cx* ctx, String name);
    Value indexedValue(Cx* ctx, uint32_t index) {
        Element* e = this->item(ctx, index);
        return e ? e->object(ctx) : ctx->undefined();
    }
    void trace(Tracer& t) const override;
    void dispose() override;

private:
    const Vector<Element*>& elements(Cx* ctx);
    /// Kind::ClassName reads its class names from m_classes in place.
    bool matches(Cx* ctx, Element& element) const;
    Node* m_root;
    Held m_rootRef;
    Kind m_kind;
    bool m_any = false;
    /// getElementsByTagName's name, and lowercased (for HTML elements in an HTML document): as atoms, which an unprefixed
    /// element's local name is compared with in O(1), and as strings, for a prefixed element's qualified name.
    Atom m_qualifiedNameAtom;
    Atom m_qualifiedNameLowerAtom;
    Held m_qualifiedName;
    Held m_qualifiedNameLower;
    bool m_anyNamespace = false;
    Namespace m_ns = Namespace::None;
    Atom m_otherNamespace;
    bool m_anyLocalName = false;
    Atom m_localName;
    /// Strings reach no object, so the collection holds them as plain counted values, not edges.
    Vector<String> m_classes;
    LiveElements m_cache;
};

/// A non-owning list of class-name strings to test, read in place: a parsed selector's std::vector<String> (one class
/// per Class simple), or an HTMLCollection's Vector<String> (getElementsByClassName, possibly many). Reading a class is
/// O(1) and copies nothing, so a recompute over a large class list allocates nothing.
class ClassNameList {
public:
    ClassNameList(const std::vector<String>& strings) : m_strings(strings) {}
    ClassNameList(const Vector<String>& strings) : m_strings(strings) {}
    bool empty() const { return m_strings.empty(); }
    size_t size() const { return m_strings.size(); }
    StringView view(size_t i) const { return m_strings[i].view(); }

private:
    std::span<const String> m_strings;
};

/// Whether `element`'s class attribute holds every class (ASCII case-insensitively in quirks mode). The value's tokens
/// are compared in place, and `classes` is read in place from either source (no copy).
bool elementHasClasses(Cx* ctx, Element& element, ClassNameList classes, bool quirks);

} // namespace wr
