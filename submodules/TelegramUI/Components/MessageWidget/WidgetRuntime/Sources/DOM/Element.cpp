#include "Sources/DOM/Element.h"

#include "Generated/Bindings.h"
#include "Sources/DOM/DOM.h"

namespace wr {

Element::Element(Cx* ctx, Document& document, Namespace ns, AtomId localName, AtomId prefix, AtomId otherNamespace)
    : Node(ctx, NodeType::Element, &document), m_ns(ns), m_attributes(Allocator<Attribute>(ctx)) {
    m_localName = ctx->atom(localName);
    if (prefix != kNullAtom) {
        m_prefix = ctx->atom(prefix);
    }
    if (otherNamespace != kNullAtom) {
        m_otherNamespace = ctx->atom(otherNamespace);
    }
}

std::optional<String> Element::prefix(Cx* ctx) {
    if (m_prefix.id() == kNullAtom) {
        return std::nullopt;
    }
    return ctx->atomToString(m_prefix.id());
}

String Element::tagName(Cx* ctx) {
    String qualified = ctx->atomToString(m_localName.id());
    if (m_prefix.id() != kNullAtom) {
        qualified = ctx->atomToString(m_prefix.id()).concat(ctx, String::fromUTF8(ctx, ":")).concat(ctx, qualified);
    }
    if (m_ns == Namespace::HTML && this->nodeDocument().isHTMLDocument()) {
        return asciiUppercase(ctx, qualified);
    }
    return qualified;
}

// The DOM's attribute algorithms (https://dom.spec.whatwg.org/#concept-element-attributes).

static Attr* attrOf(const Element& owner, const Attribute& a) {
    return a.node.as<Attr>(owner.heap());
}

/// `owner` is the element whose attribute this is.
static void releaseAttribute(PlatformObject& owner, Attribute& a) {
    a.localName = Atom();
    a.otherNamespace = Atom();
    a.prefix = Atom();
    a.value = String();
    a.node.clear(owner);
}

/// DOM "handle attribute changes": the document's listeners (M1b's mutation records, M1c's render tree), then the DOM
/// state's attribute listeners, which hear every document's (HTML's event handler content attributes).
static void noteAttributeChange(Cx* ctx, Element& element, AtomId localName, Namespace ns, uint64_t& stamp) {
    // limit.batch (widget-sandbox v0.3.0): one operation per attribute per batch once the element was inserted in an
    // earlier one (Node::countsChange); before, its attributes travel with its making, as upstream's shim sends them.
    Runtime& runtime = Runtime::from(ctx);
    if (element.countsChange(runtime.batchSerial(), stamp)) {
        runtime.addOps(1);
    }
    Document& document = element.nodeDocument();
    document.noteMutation();
    document.forEachMutationListener([&](MutationListener& listener) { listener.attributeChanged(element, localName, ns); });
    DOMState::of(ctx).forEachAttributeListener([&](MutationListener& listener) { listener.attributeChanged(element, localName, ns); });
}

int Element::findByNamespace(Cx* ctx, Namespace ns, AtomId otherNamespace, AtomId localName) const {
    for (size_t i = 0; i < m_attributes.size(); i++) {
        const Attribute& a = m_attributes[i];
        if (a.localName.id() == localName && a.ns == ns && (ns != Namespace::Other || a.otherNamespace.id() == otherNamespace)) {
            return int(i);
        }
    }
    return -1;
}

int Element::findQualified(Cx* ctx, const String& qualifiedName) const {
    Atom asAtom = Atom::fromString(ctx, qualifiedName);
    // Only a name with a colon can be a prefixed attribute's qualified name.
    StringView v = qualifiedName.view();
    uint32_t scanned = 0;
    while (scanned < v.length && (v.latin1 ? v.latin1[scanned] : v.utf16[scanned]) != ':') {
        scanned++;
    }
    bool hasColon = scanned < v.length;
    for (size_t i = 0; i < m_attributes.size(); i++) {
        const Attribute& a = m_attributes[i];
        if (a.prefix.id() == kNullAtom ? a.localName.id() == asAtom.id() : hasColon && qualifiedNameIs(ctx, a.prefix.id(), a.localName.id(), qualifiedName)) {
            return int(i);
        }
    }
    return -1;
}

String Element::attributeNameCase(Cx* ctx, const String& name) const {
    return this->isHTMLElement() && this->nodeDocument().isHTMLDocument() ? asciiLowercase(ctx, name) : name;
}

int Element::findByQualifiedName(Cx* ctx, const String& qualifiedName) const {
    return this->findQualified(ctx, this->attributeNameCase(ctx, qualifiedName));
}

int Element::indexOfAttr(Cx* ctx, const Attr& attr) const {
    if (attr.owner() != this) {
        return -1;
    }
    for (size_t i = 0; i < m_attributes.size(); i++) {
        if (attrOf(*this, m_attributes[i]) == &attr) {
            return int(i);
        }
    }
    return -1;
}

std::optional<String> Element::attributeValue(Cx* ctx, AtomId localName) const {
    int i = this->findByNamespace(ctx, Namespace::None, kNullAtom, localName);
    if (i < 0) {
        return std::nullopt;
    }
    return m_attributes[size_t(i)].value;
}

void Element::noteRendererCall(Cx* ctx) {
    Runtime::from(ctx).addRendererCall(this->isConnected(ctx));
}

void Element::setAttributeValue(Cx* ctx, AtomId localName, const String& value) {
    int i = this->findByNamespace(ctx, Namespace::None, kNullAtom, localName);
    if (i < 0) {
        this->appendAttribute(ctx, Namespace::None, kNullAtom, kNullAtom, localName, value, nullptr);
    } else {
        this->changeAttribute(ctx, size_t(i), value);
    }
}

void Element::removeAttributeAtom(Cx* ctx, AtomId localName) {
    int i = this->findByNamespace(ctx, Namespace::None, kNullAtom, localName);
    if (i >= 0) {
        this->removeAttributeAt(ctx, size_t(i));
    }
}

String Element::qualifiedNameOf(Cx* ctx, const Attribute& attribute) const {
    String local = ctx->atomToString(attribute.localName.id());
    if (attribute.prefix.id() == kNullAtom) {
        return local;
    }
    return ctx->atomToString(attribute.prefix.id()).concat(ctx, String::fromUTF8(ctx, ":")).concat(ctx, local);
}

Attr* Element::attrAt(Cx* ctx, size_t index) {
    if (m_attributes[index].node.isUndefined()) {
        const Attribute& a = m_attributes[index];
        // Its value stays in the entry (attachTo). Nothing that runs meanwhile edits this list: creating allocates,
        // and a collection that starts only releases.
        Ref<Attr> attr = create<Attr>(ctx, idl::kAttr, ctx, this->nodeDocument(), a.ns, a.otherNamespace.id(), a.prefix.id(), a.localName.id(), String());
        attr->attachTo(ctx, *this);
        m_attributes[index].node.set(*this, attr->object(ctx));
    }
    return attrOf(*this, m_attributes[index]);
}

void Element::changeAttribute(Cx* ctx, size_t index, const String& value) {
    m_attributes[index].value = value;
    noteAttributeChange(ctx, *this, m_attributes[index].localName.id(), m_attributes[index].ns, m_attributes[index].opBatch);
}

void Element::appendAttribute(Cx* ctx, Namespace ns, AtomId otherNamespace, AtomId prefix, AtomId localName, const String& value, Attr* node) {
    // The entry first: growing the list can fail at the memory limit (Allocator throws bad_alloc), and then nothing
    // is held yet. The references are taken once it is in.
    m_attributes.emplace_back();
    Attribute& a = m_attributes.back();
    a.localName = ctx->atom(localName);
    a.ns = ns;
    if (otherNamespace != kNullAtom) {
        a.otherNamespace = ctx->atom(otherNamespace);
    }
    if (prefix != kNullAtom) {
        a.prefix = ctx->atom(prefix);
    }
    a.value = value;
    a.addedBatch = Runtime::from(ctx).batchSerial();
    if (node) {
        a.node.set(*this, node->object(ctx));
        node->attachTo(ctx, *this);
    }
    noteAttributeChange(ctx, *this, localName, ns, a.opBatch);
}

namespace {

/// Owns a removed entry's references until the end of the scope.
struct RemovedAttribute {
    PlatformObject& owner; // the element it was removed from
    Attribute entry;
    ~RemovedAttribute() { releaseAttribute(owner, entry); }
};

} // namespace

void Element::removeAttributeAt(Cx* ctx, size_t index) {
    // The later entries move up one.
    RemovedAttribute removed{*this, m_attributes[index]};
    m_attributes.erase(m_attributes.begin() + ptrdiff_t(index));
    if (Attr* attr = attrOf(*this, removed.entry)) {
        // The Attr takes the value; the entry's references (to the value and to the Attr) go with the entry.
        attr->detach(removed.entry.value);
    }
    noteAttributeChange(ctx, *this, removed.entry.localName.id(), removed.entry.ns, removed.entry.opBatch);
}

void Element::replaceAttributeAt(Cx* ctx, size_t index, Attr& attr) {
    Attribute& a = m_attributes[index];
    String value = attr.currentValue(ctx);
    if (Attr* old = attrOf(*this, a)) {
        old->detach(a.value);
    }
    // Releases the entry's old value (the old Attr holds its own reference now).
    a.value = std::move(value);
    a.prefix = attr.prefixAtom() == kNullAtom ? Atom() : ctx->atom(attr.prefixAtom());
    // Releases the old Attr: the caller holds it.
    a.node.set(*this, attr.object(ctx));
    attr.attachTo(ctx, *this);
    noteAttributeChange(ctx, *this, a.localName.id(), a.ns, a.opBatch);
}

void Element::trace(Tracer& t) const {
    for (const Attribute& a : m_attributes) {
        a.node.mark(t);
    }
    m_classList.mark(t);
    m_attributeMap.mark(t);
    m_dataset.mark(t);
    m_style.mark(t);
    Node::trace(t);
}

void Element::dispose() {
    for (Attribute& a : m_attributes) {
        releaseAttribute(*this, a);
    }
    m_attributes.clear();
    m_classList.clear(*this);
    m_attributeMap.clear(*this);
    m_dataset.clear(*this);
    m_style.clear(*this);
    m_localName = Atom();
    m_prefix = Atom();
    m_otherNamespace = Atom();
    Node::dispose();
}

void Element::adoptedInto(Cx* ctx, Document& document) {
    for (Attribute& a : m_attributes) {
        if (Attr* attr = attrOf(*this, a)) {
            attr->setNodeDocument(ctx, document);
        }
    }
    Node::adoptedInto(ctx, document);
}

Ref<Node> Element::cloneShallow(Cx* ctx, Document& document) {
    Ref<Element> copy = createElementNode(ctx, document, m_ns, m_localName.id(), m_prefix.id(), m_otherNamespace.id());
    for (const Attribute& a : m_attributes) {
        copy->appendAttribute(ctx, a.ns, a.otherNamespace.id(), a.prefix.id(), a.localName.id(), a.value, nullptr);
    }
    return copy;
}

bool Element::equalsShallow(Cx* ctx, Node& other) {
    auto& o = static_cast<Element&>(other);
    if (m_ns != o.m_ns || m_localName.id() != o.m_localName.id() || m_prefix.id() != o.m_prefix.id() || m_otherNamespace.id() != o.m_otherNamespace.id() || m_attributes.size() != o.m_attributes.size()) {
        return false;
    }
    for (const Attribute& a : m_attributes) {
        int j = o.findByNamespace(ctx, a.ns, a.otherNamespace.id(), a.localName.id());
        if (j < 0 || !a.value.equals(ctx, o.m_attributes[size_t(j)].value)) {
            return false;
        }
    }
    return true;
}

// Element's IDL members.

String Element::id(Cx* ctx) {
    return this->attributeValue(ctx, DOMState::of(ctx).name(Name::id)).value_or(String());
}

void Element::setId(Cx* ctx, String value) {
    this->setAttributeValue(ctx, DOMState::of(ctx).name(Name::id), value);
}

String Element::className(Cx* ctx) {
    return this->attributeValue(ctx, DOMState::of(ctx).name(Name::class_)).value_or(String());
}

void Element::setClassName(Cx* ctx, String value) {
    this->setAttributeValue(ctx, DOMState::of(ctx).name(Name::class_), value);
}

String Element::slot(Cx* ctx) {
    return this->attributeValue(ctx, DOMState::of(ctx).name(Name::slot)).value_or(String());
}

void Element::setSlot(Cx* ctx, String value) {
    this->setAttributeValue(ctx, DOMState::of(ctx).name(Name::slot), value);
}

DOMTokenList* Element::classList(Cx* ctx) {
    if (m_classList.isUndefined()) {
        m_classList.set(*this, create<DOMTokenList>(ctx, idl::kDOMTokenList, ctx, *this, DOMState::of(ctx).name(Name::class_))->object(ctx));
    }
    return m_classList.as<DOMTokenList>(this->heap());
}

NamedNodeMap* Element::attributes(Cx* ctx) {
    if (m_attributeMap.isUndefined()) {
        m_attributeMap.set(*this, create<NamedNodeMap>(ctx, idl::kNamedNodeMap, ctx, *this)->object(ctx));
    }
    return m_attributeMap.as<NamedNodeMap>(this->heap());
}

DOMStringMap* Element::dataset(Cx* ctx) {
    if (m_dataset.isUndefined()) {
        m_dataset.set(*this, create<DOMStringMap>(ctx, idl::kDOMStringMap, ctx, *this)->object(ctx));
    }
    return m_dataset.as<DOMStringMap>(this->heap());
}

CSSStyleDeclaration* Element::style(Cx* ctx) {
    if (m_style.isUndefined()) {
        m_style.set(*this, create<CSSStyleDeclaration>(ctx, idl::kCSSStyleDeclaration, ctx, *this)->object(ctx));
    }
    return m_style.as<CSSStyleDeclaration>(this->heap());
}

std::vector<String> Element::getAttributeNames(Cx* ctx) {
    std::vector<String> names;
    names.reserve(m_attributes.size());
    for (const Attribute& a : m_attributes) {
        names.push_back(this->qualifiedNameOf(ctx, a));
    }
    return names;
}

std::optional<String> Element::getAttribute(Cx* ctx, String qualifiedName) {
    int i = this->findByQualifiedName(ctx, qualifiedName);
    if (i < 0) {
        return std::nullopt;
    }
    return m_attributes[size_t(i)].value;
}

/// The atom of an Other namespace's URI (none for the namespaces the enum names).
static Atom otherNamespaceAtom(Cx* ctx, Namespace ns, const std::optional<String>& uri) {
    return ns == Namespace::Other ? Atom::fromString(ctx, *uri) : Atom();
}

/// DOM "get an attribute by namespace and local name".
static int findByNamespaceURI(Cx* ctx, const Element& element, const std::optional<String>& uri, const String& localName) {
    Namespace ns = namespaceOf(uri);
    Atom other = otherNamespaceAtom(ctx, ns, uri);
    Atom local = Atom::fromString(ctx, localName);
    return element.findByNamespace(ctx, ns, other.id(), local.id());
}

std::optional<String> Element::getAttributeNS(Cx* ctx, std::optional<String> uri, String localName) {
    int i = findByNamespaceURI(ctx, *this, uri, localName);
    if (i < 0) {
        return std::nullopt;
    }
    return m_attributes[size_t(i)].value;
}

[[noreturn]] static void invalidAttributeName(const String& name) {
    throw DOMError{"InvalidCharacterError", "'" + quotedForMessage(name) + "' is not a valid attribute name."};
}

void Element::setAttribute(Cx* ctx, String qualifiedName, String value) {
    if (!isValidAttributeLocalName(ctx, qualifiedName)) {
        invalidAttributeName(qualifiedName);
    }
    String name = this->attributeNameCase(ctx, qualifiedName);
    int i = this->findQualified(ctx, name);
    if (i < 0) {
        Atom local = Atom::fromString(ctx, name);
        this->appendAttribute(ctx, Namespace::None, kNullAtom, kNullAtom, local.id(), value, nullptr);
    } else {
        this->changeAttribute(ctx, size_t(i), value);
    }
}

AttributeName validateAndExtractAttributeName(Cx* ctx, const std::optional<String>& uri, const String& qualifiedName) {
    Namespace ns = namespaceOf(uri);
    std::optional<String> prefix;
    String localName = qualifiedName;
    // The colon is looked for once.
    for (uint32_t i = 0; i < qualifiedName.length(); i++) {
        if (qualifiedName.at(i) == ':') {
            prefix = qualifiedName.substring(ctx, 0, i);
            localName = qualifiedName.substring(ctx, i + 1, qualifiedName.length());
            if (!isValidNamespacePrefix(ctx, *prefix)) {
                throw DOMError{"InvalidCharacterError", "The qualified name provided ('" + quotedForMessage(qualifiedName) + "') has an invalid prefix."};
            }
            break;
        }
    }
    if (!isValidAttributeLocalName(ctx, localName)) {
        invalidAttributeName(qualifiedName);
    }
    if (prefix && ns == Namespace::None) {
        throw DOMError{"NamespaceError", "A prefix needs a namespace."};
    }
    if (prefix && prefix->equalsASCII("xml") && ns != Namespace::XML) {
        throw DOMError{"NamespaceError", "The prefix 'xml' needs the XML namespace."};
    }
    bool xmlnsName = qualifiedName.equalsASCII("xmlns") || (prefix && prefix->equalsASCII("xmlns"));
    if (xmlnsName != (ns == Namespace::XMLNS)) {
        throw DOMError{"NamespaceError", "'xmlns' and the XMLNS namespace go together."};
    }
    AttributeName name;
    name.ns = ns;
    name.otherNamespace = otherNamespaceAtom(ctx, ns, uri);
    if (prefix) {
        name.prefix = Atom::fromString(ctx, *prefix);
    }
    name.localName = Atom::fromString(ctx, localName);
    return name;
}

void Element::setAttributeNS(Cx* ctx, std::optional<String> uri, String qualifiedName, String value) {
    AttributeName name = validateAndExtractAttributeName(ctx, uri, qualifiedName);
    int i = this->findByNamespace(ctx, name.ns, name.otherNamespace.id(), name.localName.id());
    if (i < 0) {
        this->appendAttribute(ctx, name.ns, name.otherNamespace.id(), name.prefix.id(), name.localName.id(), value, nullptr);
    } else {
        this->changeAttribute(ctx, size_t(i), value);
    }
}

void Element::removeAttribute(Cx* ctx, String qualifiedName) {
    int i = this->findByQualifiedName(ctx, qualifiedName);
    if (i >= 0) {
        this->removeAttributeAt(ctx, size_t(i));
    }
}

void Element::removeAttributeNS(Cx* ctx, std::optional<String> uri, String localName) {
    int i = findByNamespaceURI(ctx, *this, uri, localName);
    if (i >= 0) {
        this->removeAttributeAt(ctx, size_t(i));
    }
}

bool Element::toggleAttribute(Cx* ctx, String qualifiedName, std::optional<bool> force) {
    if (!isValidAttributeLocalName(ctx, qualifiedName)) {
        invalidAttributeName(qualifiedName);
    }
    String name = this->attributeNameCase(ctx, qualifiedName);
    int i = this->findQualified(ctx, name);
    if (i < 0) {
        if (!force || *force) {
            Atom local = Atom::fromString(ctx, name);
            this->appendAttribute(ctx, Namespace::None, kNullAtom, kNullAtom, local.id(), String(), nullptr);
            return true;
        }
        return false;
    }
    if (!force || !*force) {
        this->removeAttributeAt(ctx, size_t(i));
        return false;
    }
    return true;
}

bool Element::hasAttributeNS(Cx* ctx, std::optional<String> uri, String localName) {
    return findByNamespaceURI(ctx, *this, uri, localName) >= 0;
}

Attr* Element::getAttributeNode(Cx* ctx, String qualifiedName) {
    int i = this->findByQualifiedName(ctx, qualifiedName);
    return i < 0 ? nullptr : this->attrAt(ctx, size_t(i));
}

Attr* Element::getAttributeNodeNS(Cx* ctx, std::optional<String> uri, String localName) {
    int i = findByNamespaceURI(ctx, *this, uri, localName);
    return i < 0 ? nullptr : this->attrAt(ctx, size_t(i));
}

// DOM "set an attribute".
Ref<Attr> Element::setAttributeNode(Cx* ctx, Attr* attr) {
    if (attr->owner() && attr->owner() != this) {
        throw DOMError{"InUseAttributeError", "The attribute is in use by another element."};
    }
    int i = this->findByNamespace(ctx, attr->ns(), attr->otherNamespaceAtom(), attr->localNameAtom());
    if (i >= 0 && attrOf(*this, m_attributes[size_t(i)]) == attr) {
        return Ref<Attr>::retain(ctx, attr);
    }
    if (i >= 0) {
        Ref<Attr> old = Ref<Attr>::retain(ctx, this->attrAt(ctx, size_t(i)));
        this->replaceAttributeAt(ctx, size_t(i), *attr);
        return old;
    }
    this->appendAttribute(ctx, attr->ns(), attr->otherNamespaceAtom(), attr->prefixAtom(), attr->localNameAtom(), attr->currentValue(ctx), attr);
    return Ref<Attr>();
}

Ref<Attr> Element::removeAttributeNode(Cx* ctx, Attr* attr) {
    int i = this->indexOfAttr(ctx, *attr);
    if (i < 0) {
        throw DOMError{"NotFoundError", "The attribute is not an attribute of this element."};
    }
    Ref<Attr> keep = Ref<Attr>::retain(ctx, attr);
    this->removeAttributeAt(ctx, size_t(i));
    return keep;
}

} // namespace wr
