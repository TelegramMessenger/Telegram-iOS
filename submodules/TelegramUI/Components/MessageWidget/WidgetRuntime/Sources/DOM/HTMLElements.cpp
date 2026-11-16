#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Sources/DOM/HTMLElements.h"

#include <string>

#include "Sources/DOM/DOM.h"
#include "Sources/Events/Dispatch.h"
#include "Sources/Events/UIEvents.h"
#include "Sources/Events/UserActions.h"
#include "Sources/Host/HostState.h"
#include "Sources/Host/Window.h"

namespace wr {

void HTMLElement::click(Cx* ctx) {
    if (isDisabledControl(ctx, *this)) {
        return;
    }
    Ref<MouseEvent> event = create<MouseEvent>(ctx, idl::kMouseEvent, ctx);
    Atom atom = Atom::fromUTF8(ctx, "click");
    event->initialize(ctx, atom.get(), true, true);
    event->setComposed(true);
    if (HostState* host = HostState::find(ctx)) {
        event->setView(ctx, &host->window());
    }
    dispatch(ctx, *event, *this);
}

// Profile 1 has no focus (V4 plan, Task 8; RB §8.1): the sandbox's focus() and blur() are no-ops.
void HTMLElement::focus(Cx*) {}

void HTMLElement::blur(Cx*) {}

String HTMLDialogElement::returnValue(Cx* ctx) const {
    return m_returnValue.isUndefined() ? String::fromUTF8(ctx, "") : String::adopt(ctx, JS_DupValue(wr::qjs::raw(ctx), m_returnValue.value));
}

void HTMLDialogElement::setReturnValue(Cx* ctx, String value) {
    m_returnValue.set(*this, value.toJS(ctx));
}

void HTMLDialogElement::show(Cx* ctx) {
    Atom open = Atom::fromUTF8(ctx, "open");
    this->setAttributeValue(ctx, open.get(), String::fromUTF8(ctx, ""));
}

void HTMLDialogElement::showModal(Cx* ctx) {
    this->show(ctx);
}

void HTMLDialogElement::close(Cx* ctx, std::optional<String> returnValue) {
    if (returnValue) {
        this->setReturnValue(ctx, std::move(*returnValue));
    }
    Atom open = Atom::fromUTF8(ctx, "open");
    this->removeAttributeAtom(ctx, open.get());
    Atom type = Atom::fromUTF8(ctx, "close");
    fireEvent(ctx, *this, type.get());
}

void HTMLDialogElement::dispose() {
    [[maybe_unused]] JSRuntime* rt = qjs::rawRuntime(heap());
    m_returnValue.clear(*this);
    HTMLElement::dispose();
}

int32_t HTMLElement::tabIndex(Cx* ctx) {
    return tabIndexOf(ctx, *this);
}

void HTMLElement::setTabIndex(Cx* ctx, int32_t value) {
    Atom atom = Atom::fromUTF8(ctx, "tabindex");
    this->setAttributeValue(ctx, atom.get(), String::fromUTF8(ctx, std::to_string(value)));
}

bool HTMLElement::hasActivationBehavior(Cx* ctx) {
    return wr::hasActivationBehavior(ctx, *this);
}

void HTMLElement::legacyPreActivationBehavior(Cx* ctx) {
    legacyPreActivation(ctx, *this);
}

void HTMLElement::activationBehavior(Cx* ctx, Event& event) {
    runActivation(ctx, *this, event);
}

void HTMLElement::legacyCanceledActivationBehavior(Cx* ctx) {
    legacyCanceledActivation(ctx, *this);
}

void HTMLElement::saveActivation(Cx* ctx, bool checked, Element* previousRadio) {
    m_savedChecked = checked;
    m_savedRadio.set(*this, previousRadio ? JS_DupValue(wr::qjs::raw(ctx), previousRadio->object()) : JS_UNDEFINED);
}

Element* HTMLElement::savedRadio() const {
    return m_savedRadio.isUndefined() ? nullptr : static_cast<Element*>(payloadOfKnown(m_savedRadio.value));
}

void HTMLElement::clearActivation(Cx* ctx) {
    m_savedRadio.clear(*this);
}

void HTMLElement::trace(Tracer& t) const {
    m_savedRadio.mark(t);
    Element::trace(t);
}

void HTMLElement::dispose() {
    [[maybe_unused]] JSRuntime* rt = qjs::rawRuntime(heap());
    m_savedRadio.clear(*this);
    Element::dispose();
}

DocumentFragment* HTMLTemplateElement::content(Cx* ctx) {
    if (m_content.isUndefined()) {
        Document& owner = this->nodeDocument().templateContentsOwner(ctx);
        Ref<DocumentFragment> content = owner.createDocumentFragment(ctx);
        content->setHost(ctx, *this);
        m_content.set(*this, content.release());
    }
    return static_cast<DocumentFragment*>(payloadOfKnown(m_content.value));
}

// The copy's contents get copies of this one's children, in the copy's template contents owner document. Queued, not
// cloned here: cloning them here would recurse once per template nested in contents.
void HTMLTemplateElement::cloneSteps(Cx* ctx, Node& copy, bool subtree, CloneQueue& pending) {
    // Contents never asked for are empty: no need to make them, here or in the copy.
    if (!subtree || m_content.isUndefined()) {
        return;
    }
    auto* from = static_cast<DocumentFragment*>(payloadOfKnown(m_content.value));
    if (!from->firstChildNode()) {
        return;
    }
    DocumentFragment* to = static_cast<HTMLTemplateElement&>(copy).content(ctx);
    pending.emplace_back(Ref<Node>::retain(ctx, from), Ref<Node>::retain(ctx, to));
}

void HTMLTemplateElement::trace(Tracer& t) const {
    m_content.mark(t);
    HTMLElement::trace(t);
}

void HTMLTemplateElement::dispose() {
    [[maybe_unused]] JSRuntime* rt = qjs::rawRuntime(heap());
    m_content.clear(*this);
    HTMLElement::dispose();
}

String childTextContent(Cx* ctx, Node& node) {
    Vector<char16_t> out{JSAllocator<char16_t>(JS_GetRuntime(wr::qjs::raw(ctx)))};
    for (size_t i = 0; i < node.childCount(); i++) {
        Node* child = node.childAt(i);
        if (child->type() == NodeType::Text) {
            String data = static_cast<CharacterData*>(child)->dataString(ctx);
            appendCodeUnits(out, data);
        }
    }
    return String::fromUTF16(ctx, out.data(), out.size());
}

static Document* documentIn(const Held& held) {
    return held.isUndefined() ? nullptr : static_cast<Document*>(payloadOfKnown(held.value));
}

Document* HTMLScriptElement::parserDocument() const {
    return documentIn(m_parserDocument);
}

void HTMLScriptElement::setParserDocument(Cx* ctx, Document* document) {
    m_parserDocument.set(*this, document ? JS_DupValue(wr::qjs::raw(ctx), document->object()) : JS_UNDEFINED);
}

Document* HTMLScriptElement::preparationTimeDocument() const {
    return documentIn(m_preparationTimeDocument);
}

void HTMLScriptElement::setPreparationTimeDocument(Cx* ctx, Document& document) {
    m_preparationTimeDocument.set(*this, JS_DupValue(wr::qjs::raw(ctx), document.object()));
}

void HTMLScriptElement::setNullResult(JSRuntime* rt) {
    m_source.clear(*this);
    m_sourceURL.clear(*this);
    m_result = Result::Null;
}

void HTMLScriptElement::setResult(Cx* ctx, const String& source, const String& url) {
    m_source.set(*this, source.toJS(ctx));
    m_sourceURL.set(*this, url.toJS(ctx));
    m_result = Result::Ready;
}

String HTMLScriptElement::resultSource(Cx* ctx) const {
    return m_source.isUndefined() ? String() : String::adopt(ctx, JS_DupValue(wr::qjs::raw(ctx), m_source.value));
}

std::string HTMLScriptElement::resultURL(Cx* ctx) const {
    if (m_sourceURL.isUndefined()) {
        return std::string();
    }
    String url = String::adopt(ctx, JS_DupValue(wr::qjs::raw(ctx), m_sourceURL.value));
    return url.utf8();
}

// HTML: the async getter answers true while force async is set; the setter clears it and sets or removes the attribute.
bool HTMLScriptElement::async(Cx* ctx) {
    return m_forceAsync || this->hasAttributeAtom(ctx, DOMState::of(ctx).name(Name::async));
}

void HTMLScriptElement::setAsync(Cx* ctx, bool value) {
    m_forceAsync = false;
    JSAtom async = DOMState::of(ctx).name(Name::async);
    if (value) {
        this->setAttributeValue(ctx, async, String::fromUTF8(ctx, ""));
    } else {
        this->removeAttributeAtom(ctx, async);
    }
}

void HTMLScriptElement::setText(Cx* ctx, String value) {
    stringReplaceAll(ctx, value, *this);
}

// HTML's supports(type): "classic", "module", "importmap" and "speculationrules", case-sensitively, for what the user
// agent supports. Import maps and speculation rules are not supported here.
bool HTMLScriptElement::supports(Cx* ctx, String type) {
    return type.equalsASCII("classic") || type.equalsASCII("module");
}

void HTMLScriptElement::trace(Tracer& t) const {
    m_parserDocument.mark(t);
    m_preparationTimeDocument.mark(t);
    HTMLElement::trace(t);
}

void HTMLScriptElement::dispose() {
    [[maybe_unused]] JSRuntime* rt = qjs::rawRuntime(heap());
    m_parserDocument.clear(*this);
    m_preparationTimeDocument.clear(*this);
    m_source.clear(*this);
    m_sourceURL.clear(*this);
    HTMLElement::dispose();
}

} // namespace wr
