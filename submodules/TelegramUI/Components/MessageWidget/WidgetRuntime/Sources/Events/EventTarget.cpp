#include "Sources/Events/EventTarget.h"

#include <memory>
#include <new>

#include "Generated/Bindings.h"
#include "Sources/DOM/DOMState.h"
#include "Sources/Events/Dispatch.h"
#include "Sources/Events/Event.h"
#include "Sources/Events/EventHandlers.h"

namespace wr {

namespace {

/// The same object: a callback is always one (the converters require it), so equal bits of an object are the object.
bool sameObject(Cx* ctx, const ValueBits& held, const Local& callback) {
    return held == callback.bits() && ctx->isObject(callback);
}

bool matches(Cx* ctx, const EventListener& l, AtomId type, const Local& callback, bool capture) {
    return l.type.id() == type && l.capture == capture && sameObject(ctx, l.callback.bits(), callback);
}

} // namespace

ListenerRef::~ListenerRef() {
    if (!m_listener || --m_listener->refs > 0) {
        return;
    }
    // A removed listener a dispatch still holds is no longer its target's edge: the hold is a root until here.
    Heap& heap = *m_heap;
    m_listener->type = Atom();
    m_listener->callback.clear(heap);
    destroyInAccount(heap.memory(), m_listener);
}

Ref<EventTarget> EventTarget::construct(Cx* ctx) {
    return create<EventTarget>(ctx, idl::kEventTarget);
}

Vector<ListenerRef>& EventTarget::ensureListeners(Cx* ctx) {
    if (!m_listeners) {
        m_listeners = makeInAccount<Vector<ListenerRef>>(memoryOf(ctx), Allocator<ListenerRef>(ctx));
    }
    return *m_listeners;
}

EventHandlerMap& EventTarget::ensureEventHandlers(Cx* ctx) {
    if (!m_eventHandlers) {
        m_eventHandlers = makeInAccount<EventHandlerMap>(memoryOf(ctx), memoryOf(ctx));
    }
    return *m_eventHandlers;
}

void EventTarget::addEventListener(Cx* ctx, String type, std::optional<CallbackInterface> callback, std::variant<idl::AddEventListenerOptions, bool> options) {
    // DOM "flatten more".
    bool capture = false;
    std::optional<bool> passive;
    bool once = false;
    if (const bool* flag = std::get_if<bool>(&options)) {
        capture = *flag;
    } else {
        const idl::AddEventListenerOptions& o = std::get<idl::AddEventListenerOptions>(options);
        capture = o.capture;
        passive = o.passive;
        once = o.once;
    }
    if (!callback) {
        return;
    }
    Atom atom = Atom::fromString(ctx, type);
    this->addListener(ctx, atom.id(), *callback, capture, passive, once);
}

void EventTarget::removeEventListener(Cx* ctx, String type, std::optional<CallbackInterface> callback, std::variant<idl::EventListenerOptions, bool> options) {
    bool capture = std::holds_alternative<bool>(options) ? std::get<bool>(options) : std::get<idl::EventListenerOptions>(options).capture;
    if (!callback || !m_listeners) {
        return;
    }
    Atom atom = Atom::fromString(ctx, type);
    this->removeListener(ctx, atom.id(), *callback, capture);
}

void EventTarget::addListener(Cx* ctx, AtomId type, const Local& callback, bool capture, std::optional<bool> passive, bool once) {
    bool isPassive = passive ? *passive : this->defaultPassive(ctx, type);
    Vector<ListenerRef>& list = this->ensureListeners(ctx);
    for (const ListenerRef& l : list) {
        if (matches(ctx, *l, type, callback, capture)) {
            return;
        }
    }
    // Before the listener is made, so every listener in a list has its type noted (a failure past this point leaves a
    // noted type without a listener, which the never-shrinking set allows anyway).
    if (DOMState* dom = DOMState::find(ctx)) {
        dom->listenedTypes().note(ctx, type);
    }
    ListenerRef ref(ctx->heap(), makeInAccount<EventListener>(memoryOf(ctx)));
    ref->type = ctx->atom(type);
    ref->callback.set(*this, callback);
    ref->capture = capture;
    ref->passive = isPassive;
    ref->once = once;
    list.push_back(std::move(ref));
    this->listenersChanged(ctx);
}

void EventTarget::removeListener(Cx* ctx, AtomId type, const Local& callback, bool capture) {
    if (!m_listeners) {
        return;
    }
    for (size_t i = 0; i < m_listeners->size(); i++) {
        if (matches(ctx, *(*m_listeners)[i], type, callback, capture)) {
            this->removeListenerEntry(ctx, *(*m_listeners)[i]);
            return;
        }
    }
}

void EventTarget::removeListenerEntry(Cx* ctx, EventListener& listener) {
    listener.removed = true;
    if (!m_listeners) {
        return;
    }
    for (size_t i = 0; i < m_listeners->size(); i++) {
        if ((*m_listeners)[i].get() == &listener) {
            // The list's hold goes; the listener itself stays while a dispatch clone holds it.
            m_listeners->erase(m_listeners->begin() + ptrdiff_t(i));
            this->listenersChanged(ctx);
            return;
        }
    }
}

bool EventTarget::dispatchEvent(Cx* ctx, Event* event) {
    if (event->dispatching() || !event->initialized()) {
        throw DOMError{"InvalidStateError", "The event is already being dispatched or has not been initialized."};
    }
    event->setIsTrusted(false);
    return dispatch(ctx, *event, *this);
}

bool EventTarget::hasListenersFor(Cx* ctx, AtomId type) const {
    if (!m_listeners) {
        return false;
    }
    for (const ListenerRef& l : *m_listeners) {
        if (l->type.id() == type) {
            return true;
        }
    }
    return false;
}

void EventTarget::trace(Tracer& t) const {
    if (m_listeners) {
        for (const ListenerRef& l : *m_listeners) {
            l->callback.mark(t);
        }
    }
    if (m_eventHandlers) {
        m_eventHandlers->trace(t);
    }
}

void EventTarget::dispose() {
    if (m_listeners) {
        destroyInAccount(this->heap().memory(), m_listeners);
        m_listeners = nullptr;
    }
    if (m_eventHandlers) {
        m_eventHandlers->dispose(*this);
        destroyInAccount(this->heap().memory(), m_eventHandlers);
        m_eventHandlers = nullptr;
    }
}

} // namespace wr
