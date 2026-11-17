#include "Sources/Events/Event.h"

#include "Generated/Bindings.h"
#include "Sources/DOM/DOM.h"
#include "Sources/Events/EventTarget.h"
#include "Sources/Events/UIEvents.h"
#include "Sources/Host/HostState.h"
#include "Sources/Runtime/Runtime.h"

namespace wr {

double currentHighResTime(Cx* ctx) {
    double now = Runtime::from(ctx).host().monotonicNow();
    // Relative to the window's time origin once there is a window (HR-Time); the raw clock before.
    HostState* host = HostState::find(ctx);
    return host ? now - host->timeOrigin() : now;
}

Event::Event(Cx* ctx) : m_path(Allocator<Held>(ctx)), m_timeStamp(currentHighResTime(ctx)) {
    m_type = Atom::fromUTF8(ctx, "");
}

Ref<Event> Event::construct(Cx* ctx, String type, idl::EventInit init) {
    Ref<Event> event = create<Event>(ctx, idl::kEvent, ctx);
    event->constructWith(ctx, type, init.bubbles, init.cancelable, init.composed);
    return event;
}

void Event::constructWith(Cx* ctx, const String& type, bool bubbles, bool cancelable, bool composed) {
    m_type = Atom::fromString(ctx, type);
    m_initialized = true;
    m_bubbles = bubbles;
    m_cancelable = cancelable;
    m_composed = composed;
}

String Event::type(Cx* ctx) {
    return ctx->atomToString(m_type.id());
}

EventTarget* Event::targetNode() const {
    return m_target.as<EventTarget>(this->heap());
}

EventTarget* Event::currentTarget(Cx*) {
    return m_currentTarget.as<EventTarget>(this->heap());
}

std::vector<EventTarget*> Event::composedPath(Cx* ctx) {
    // Without shadow trees the composed path is the whole path, the target first; empty when not dispatching.
    std::vector<EventTarget*> out;
    out.reserve(m_path.size());
    for (size_t i = 0; i < m_path.size(); i++) {
        out.push_back(&this->pathAt(i));
    }
    return out;
}

void Event::initEvent(Cx* ctx, String type, bool bubbles, bool cancelable) {
    if (m_dispatching) {
        return;
    }
    Atom atom = Atom::fromString(ctx, type);
    this->initialize(ctx, atom.id(), bubbles, cancelable);
}

void Event::setTypeAtom(Cx* ctx, AtomId type) {
    m_type = ctx->atom(type);
}

void Event::initialize(Cx* ctx, AtomId type, bool bubbles, bool cancelable) {
    m_initialized = true;
    m_stopPropagation = false;
    m_stopImmediatePropagation = false;
    m_canceled = false;
    m_isTrusted = false;
    m_target.clear(*this);
    m_type = ctx->atom(type);
    m_bubbles = bubbles;
    m_cancelable = cancelable;
}

void Event::setTarget(Cx* ctx, EventTarget* target) {
    m_target.set(*this, target ? target->object(ctx) : ctx->undefined());
}

void Event::setCurrentTarget(Cx* ctx, EventTarget* target) {
    m_currentTarget.set(*this, target ? target->object(ctx) : ctx->undefined());
}

EventTarget& Event::pathAt(size_t index) const {
    return *m_path[index].as<EventTarget>(this->heap());
}

void Event::appendToPath(Cx* ctx, EventTarget& target) {
    // The slot first (it can fail at the memory limit), then the reference.
    m_path.push_back(Held{});
    m_path.back().set(*this, target.object(ctx));
}

void Event::clearPath() {
    for (Held& v : m_path) {
        v.clear(*this);
    }
    m_path.clear();
}

void Event::trace(Tracer& t) const {
    m_target.mark(t);
    m_currentTarget.mark(t);
    for (const Held& v : m_path) {
        v.mark(t);
    }
}

void Event::dispose() {
    m_type = Atom();
    m_target.clear(*this);
    m_currentTarget.clear(*this);
    this->clearPath();
}

Ref<CustomEvent> CustomEvent::construct(Cx* ctx, String type, idl::CustomEventInit init) {
    Ref<CustomEvent> event = create<CustomEvent>(ctx, idl::kCustomEvent, ctx);
    event->constructWith(ctx, type, init.bubbles, init.cancelable, init.composed);
    event->m_detail.set(*event, init.detail);
    return event;
}

void CustomEvent::initCustomEvent(Cx* ctx, String type, bool bubbles, bool cancelable, Value detail) {
    if (this->dispatching()) {
        return;
    }
    Atom atom = Atom::fromString(ctx, type);
    this->initialize(ctx, atom.id(), bubbles, cancelable);
    m_detail.set(*this, std::move(detail));
}

void CustomEvent::trace(Tracer& t) const {
    m_detail.mark(t);
    Event::trace(t);
}

void CustomEvent::dispose() {
    m_detail.clear(*this);
    Event::dispose();
}

Ref<ErrorEvent> ErrorEvent::construct(Cx* ctx, String type, idl::ErrorEventInit init) {
    Ref<ErrorEvent> event = create<ErrorEvent>(ctx, idl::kErrorEvent, ctx);
    event->constructWith(ctx, type, init.bubbles, init.cancelable, init.composed);
    event->setDetails(ctx, init.message, init.filename, init.lineno, init.colno, init.error ? Local(*init.error) : ctx->undefined());
    return event;
}

void ErrorEvent::setDetails(Cx* ctx, const String& message, const String& filename, uint32_t lineno, uint32_t colno, const Local& error) {
    m_message.set(*this, ctx->string(message));
    m_filename.set(*this, ctx->string(filename));
    m_lineno = lineno;
    m_colno = colno;
    m_error.set(*this, error);
}

void ErrorEvent::trace(Tracer& t) const {
    m_error.mark(t);
    Event::trace(t);
}

void ErrorEvent::dispose() {
    m_message.clear(*this);
    m_filename.clear(*this);
    m_error.clear(*this);
    Event::dispose();
}

Ref<PromiseRejectionEvent> PromiseRejectionEvent::construct(Cx* ctx, String type, idl::PromiseRejectionEventInit init) {
    Ref<PromiseRejectionEvent> event = create<PromiseRejectionEvent>(ctx, idl::kPromiseRejectionEvent, ctx);
    event->constructWith(ctx, type, init.bubbles, init.cancelable, init.composed);
    event->setDetails(ctx, init.promise, init.reason ? Local(*init.reason) : ctx->undefined());
    return event;
}

void PromiseRejectionEvent::setDetails(Cx* ctx, const Local& promise, const Local& reason) {
    m_promise.set(*this, promise);
    m_reason.set(*this, reason);
}

void PromiseRejectionEvent::trace(Tracer& t) const {
    m_promise.mark(t);
    m_reason.mark(t);
    Event::trace(t);
}

void PromiseRejectionEvent::dispose() {
    m_promise.clear(*this);
    m_reason.clear(*this);
    Event::dispose();
}

Ref<PageTransitionEvent> PageTransitionEvent::construct(Cx* ctx, String type, idl::PageTransitionEventInit init) {
    Ref<PageTransitionEvent> event = create<PageTransitionEvent>(ctx, idl::kPageTransitionEvent, ctx);
    event->constructWith(ctx, type, init.bubbles, init.cancelable, init.composed);
    event->m_persisted = init.persisted;
    return event;
}

// DOM's createEvent (Document.h declares it): an uninitialized event of the interface the legacy name maps to. DOM's
// table, for the interfaces the runtime has (the UI events since M1d, Task 2).
Ref<Event> Document::createEvent(Cx* ctx, String interface) {
    // Type "", a time stamp and isTrusted false come from the constructor; the initialized flag stays unset.
    if (interface.equalsIgnoringASCIICase("customevent")) {
        return create<CustomEvent>(ctx, idl::kCustomEvent, ctx);
    }
    if (interface.equalsIgnoringASCIICase("event") || interface.equalsIgnoringASCIICase("events") ||
        interface.equalsIgnoringASCIICase("htmlevents") || interface.equalsIgnoringASCIICase("svgevents")) {
        return create<Event>(ctx, idl::kEvent, ctx);
    }
    if (interface.equalsIgnoringASCIICase("focusevent")) {
        return create<FocusEvent>(ctx, idl::kFocusEvent, ctx);
    }
    if (interface.equalsIgnoringASCIICase("mouseevent") || interface.equalsIgnoringASCIICase("mouseevents")) {
        return create<MouseEvent>(ctx, idl::kMouseEvent, ctx);
    }
    if (interface.equalsIgnoringASCIICase("touchevent")) {
        return create<TouchEvent>(ctx, idl::kTouchEvent, ctx);
    }
    if (interface.equalsIgnoringASCIICase("uievent") || interface.equalsIgnoringASCIICase("uievents")) {
        return create<UIEvent>(ctx, idl::kUIEvent, ctx);
    }
    throw DOMError{"NotSupportedError", "The provided event type is not supported."};
}

} // namespace wr
