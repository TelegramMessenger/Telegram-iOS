#include "Sources/DOM/Collections.h"

#include "Generated/Bindings.h"
#include "Sources/DOM/DOM.h"

namespace wr {

const Vector<Element*>* LiveElements::current(const Document& document) const {
    return m_document == &document && m_version == document.version() ? &m_elements : nullptr;
}

Vector<Element*>& LiveElements::restart() {
    m_document = nullptr;
    m_elements.clear();
    return m_elements;
}

void LiveElements::record(Cx* ctx, PlatformObject& owner, Document& document) {
    m_documentRef.set(owner, document.object(ctx));
    m_document = &document;
    m_version = document.version();
}

void LiveElements::clear(PlatformObject& owner) {
    m_document = nullptr;
    m_elements.clear();
    m_documentRef.clear(owner);
}

Ref<StaticNodeList> StaticNodeList::make(Cx* ctx, const std::vector<Node*>& nodes) {
    Ref<StaticNodeList> list = create<StaticNodeList>(ctx, idl::kNodeList, ctx);
    // Room first: growing can fail at the memory limit (Allocator throws bad_alloc), and then nothing is held yet.
    list->m_items.reserve(nodes.size());
    for (Node* n : nodes) {
        list->m_items.emplace_back();
        list->m_items.back().set(*list, n->object(ctx));
    }
    return list;
}

void StaticNodeList::trace(Tracer& t) const {
    for (const Held& h : m_items) {
        h.mark(t);
    }
}

void StaticNodeList::dispose() {
    for (Held& h : m_items) {
        h.clear(*this);
    }
    m_items.clear();
}

NameNodeList::NameNodeList(Cx* ctx, Document& document, const String& name) : m_root(&document), m_cache(memoryOf(ctx)) {
    m_rootRef.set(*this, document.object(ctx));
    m_name.set(*this, ctx->string(name));
}

void NameNodeList::trace(Tracer& t) const {
    m_rootRef.mark(t);
    m_cache.trace(t);
}

void NameNodeList::dispose() {
    m_rootRef.clear(*this);
    m_name.clear(*this);
    m_cache.clear(*this);
}

Node* NameNodeList::item(Cx* ctx, uint32_t index) {
    const Vector<Element*>& e = this->elements(ctx);
    return index < e.size() ? e[index] : nullptr;
}

const Vector<Element*>& NameNodeList::elements(Cx* ctx) {
    Document& document = m_root->nodeDocument();
    if (const Vector<Element*>* cached = m_cache.current(document)) {
        return *cached;
    }
    Vector<Element*>& found = m_cache.restart();
    String name = ctx->toString(m_name.get(ctx));
    AtomId nameAtom = DOMState::of(ctx).name(Name::name);
    for (Node* n = m_root->nextInTreeOrder(m_root); n; n = n->nextInTreeOrder(m_root)) {
        if (n->isElement()) {
            auto* e = static_cast<Element*>(n);
            if (e->isHTMLElement()) {
                std::optional<String> value = e->attributeValue(ctx, nameAtom);
                if (value && value->equals(ctx, name)) {
                    found.push_back(e);
                }
            }
        }
    }
    m_cache.record(ctx, *this, document);
    return found;
}

HTMLCollection::HTMLCollection(Cx* ctx, Node& root, Kind kind)
    : m_root(&root), m_kind(kind), m_classes(Allocator<String>(ctx)), m_cache(memoryOf(ctx)) {
    m_rootRef.set(*this, root.object(ctx));
}

void HTMLCollection::trace(Tracer& t) const {
    m_rootRef.mark(t);
    m_cache.trace(t);
}

void HTMLCollection::dispose() {
    m_rootRef.clear(*this);
    m_qualifiedNameAtom = Atom();
    m_qualifiedNameLowerAtom = Atom();
    m_qualifiedName.clear(*this);
    m_qualifiedNameLower.clear(*this);
    m_otherNamespace = Atom();
    m_localName = Atom();
    m_classes.clear();
    m_cache.clear(*this);
}

void HTMLCollection::setQualifiedName(Cx* ctx, const String& qualifiedName) {
    m_any = qualifiedName.equalsASCII("*");
    String lower = asciiLowercase(ctx, qualifiedName);
    m_qualifiedName.set(*this, ctx->string(qualifiedName));
    m_qualifiedNameLower.set(*this, ctx->string(lower));
    m_qualifiedNameAtom = Atom::fromString(ctx, qualifiedName);
    m_qualifiedNameLowerAtom = Atom::fromString(ctx, lower);
}

void HTMLCollection::setNamespaceAndLocalName(Cx* ctx, const std::optional<String>& ns, const String& localName) {
    m_anyNamespace = ns && ns->equalsASCII("*");
    m_ns = m_anyNamespace ? Namespace::None : namespaceOf(ns);
    if (m_ns == Namespace::Other) {
        m_otherNamespace = Atom::fromString(ctx, *ns);
    }
    m_anyLocalName = localName.equalsASCII("*");
    m_localName = Atom::fromString(ctx, localName);
}

static char16_t unitOf(const StringView& v, uint32_t i) {
    return v.latin1 ? char16_t(v.latin1[i]) : char16_t(v.utf16[i]);
}

void HTMLCollection::setClassNames(Cx* ctx, const String& classNames) {
    // DOM's ordered set parser (orderedSetTokens: worst-case O(n log n)), then a counted substring for each class kept
    // only: a value repeating one class keeps it once, with no copy per repeat.
    Vector<TokenRange> classes = orderedSetTokens(ctx, classNames);
    m_classes.reserve(classes.size());
    for (const TokenRange& t : classes) {
        m_classes.push_back(classNames.substring(ctx, t.start, t.end));
    }
}

static char16_t asciiLower(char16_t c) {
    return c >= 'A' && c <= 'Z' ? char16_t(c + ('a' - 'A')) : c;
}

/// Whether `token` is `v`'s code units [start, end), ASCII case-insensitively when `fold`.
static bool tokenIs(Cx* ctx, const StringView& token, const StringView& v, uint32_t start, uint32_t end, bool fold) {
    if (token.length != end - start) {
        return false;
    }
    for (uint32_t i = 0; i < token.length; i++) {
        char16_t a = unitOf(token, i);
        char16_t b = unitOf(v, start + i);
        if (fold ? asciiLower(a) != asciiLower(b) : a != b) {
            return false;
        }
    }
    return true;
}

bool elementHasClasses(Cx* ctx, Element& element, ClassNameList classes, bool quirks) {
    std::optional<String> value = element.attributeValue(ctx, DOMState::of(ctx).name(Name::class_));
    if (!value) {
        return classes.empty();
    }
    // The value's tokens in place (DOM's ordered set parser without the copies): a walk per class wanted, which stops at
    // the first token that is that class. `value` holds the string the view reads; `classes` is read in place too.
    StringView v = value->view();
    for (size_t ci = 0; ci < classes.size(); ci++) {
        StringView w = classes.view(ci);
        bool found = false;
        uint32_t i = 0;
        while (!found && i < v.length) {
            while (i < v.length && isASCIIWhitespace(unitOf(v, i))) {
                i++;
            }
            uint32_t start = i;
            while (i < v.length && !isASCIIWhitespace(unitOf(v, i))) {
                i++;
            }
            if (i > start) {
                found = tokenIs(ctx, w, v, start, i, quirks);
            }
        }
        if (!found) {
            return false;
        }
    }
    return true;
}

bool HTMLCollection::matches(Cx* ctx, Element& element) const {
    switch (m_kind) {
    case Kind::Children:
        return true;
    case Kind::TagName: {
        if (m_any) {
            return true;
        }
        bool lower = element.isHTMLElement() && element.nodeDocument().isHTMLDocument();
        // An unprefixed element's qualified name is its local name: one atom to another (equal strings are one atom).
        if (element.prefixAtom() == kNullAtom) {
            return element.localNameAtom() == (lower ? m_qualifiedNameLowerAtom.id() : m_qualifiedNameAtom.id());
        }
        String name = ctx->toString((lower ? m_qualifiedNameLower : m_qualifiedName).get(ctx));
        return qualifiedNameIs(ctx, element.prefixAtom(), element.localNameAtom(), name);
    }
    case Kind::TagNameNS:
        if (!m_anyNamespace && (element.ns() != m_ns || (m_ns == Namespace::Other && element.otherNamespaceAtom() != m_otherNamespace.id()))) {
            return false;
        }
        return m_anyLocalName || element.localNameAtom() == m_localName.id();
    case Kind::ClassName:
        return elementHasClasses(ctx, element, m_classes, element.nodeDocument().mode() == DocumentMode::Quirks);
    }
    return false;
}

const Vector<Element*>& HTMLCollection::elements(Cx* ctx) {
    Document& document = m_root->nodeDocument();
    if (const Vector<Element*>* cached = m_cache.current(document)) {
        return *cached;
    }
    Vector<Element*>& found = m_cache.restart();
    if (m_kind == Kind::Children) {
        for (size_t i = 0; i < m_root->childCount(); i++) {
            if (m_root->childAt(i)->isElement()) {
                found.push_back(static_cast<Element*>(m_root->childAt(i)));
            }
        }
    } else if (m_kind != Kind::ClassName || !m_classes.empty()) {
        // No class names match nothing (DOM: "If classes is the empty set, return an empty HTMLCollection"). The class
        // list is read in place (no per-recompute copy).
        for (Node* n = m_root->nextInTreeOrder(m_root); n; n = n->nextInTreeOrder(m_root)) {
            if (n->isElement() && this->matches(ctx, *static_cast<Element*>(n))) {
                found.push_back(static_cast<Element*>(n));
            }
        }
    }
    m_cache.record(ctx, *this, document);
    return found;
}

Element* HTMLCollection::item(Cx* ctx, uint32_t index) {
    const Vector<Element*>& e = this->elements(ctx);
    return index < e.size() ? e[index] : nullptr;
}

Element* HTMLCollection::namedItem(Cx* ctx, String name) {
    if (name.empty()) {
        return nullptr;
    }
    DOMState& state = DOMState::of(ctx);
    for (Element* e : this->elements(ctx)) {
        std::optional<String> id = e->attributeValue(ctx, state.name(Name::id));
        if (id && id->equals(ctx, name)) {
            return e;
        }
        if (e->isHTMLElement()) {
            std::optional<String> n = e->attributeValue(ctx, state.name(Name::name));
            if (n && n->equals(ctx, name)) {
                return e;
            }
        }
    }
    return nullptr;
}

} // namespace wr
