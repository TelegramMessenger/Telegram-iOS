// HTML's event handlers (https://html.spec.whatwg.org/#event-handler-attributes): each EventTarget's event handler
// map, the IDL attributes' getter and setter, content attribute bodies compiled lazily, and the event handler
// processing algorithm registered as a listener when a handler is activated.
#pragma once

#include "Sources/Engine/Atom.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Support/Allocator.h"
#include "Sources/Support/PlatformObject.h"

namespace wr {

class Element;
class EventTarget;

/// One handler of a target. The references are counted; EventHandlerMap::trace reports them.
struct EventHandlerEntry {
    Atom type;
    /// undefined: null. A JS string when `uncompiled`: the content attribute's body. Otherwise the callback object.
    Held value;
    bool uncompiled = false;
    /// For an element's handler, the element whose content attribute gave the uncompiled body: its scope, and whose node
    /// document must be the window's for it to compile. A Window's handler (a body's window-reflecting one) has none.
    Held scopeElement;
    /// Once activated: the event handler processing function, registered as a listener.
    Held listener;
};

/// A target's handlers, one entry per event type that ever had a value; an entry stays until the target is disposed.
/// An entry is valid until the next findOrAdd, so anything that can run script looks it up again afterwards.
class EventHandlerMap {
public:
    explicit EventHandlerMap(MemoryAccount& memory) : m_entries(Allocator<EventHandlerEntry>(memory)) {}
    EventHandlerEntry* find(Cx* ctx, AtomId type);
    /// Throws std::bad_alloc at the memory limit.
    EventHandlerEntry& findOrAdd(Cx* ctx, AtomId type);
    void trace(Tracer& t) const;
    /// Clears every entry's edges: `owner` is the event target whose map this is.
    void dispose(PlatformObject& owner);

private:
    Vector<EventHandlerEntry> m_entries;
};

// Each of these throws as a binding's body does (Thrown, std::bad_alloc), and Aborted when script it runs (compiling a
// body) stops the widget.
/// The IDL attribute's getter ("get the current value of the event handler", compiling a body): a new reference to
/// the callback object, or null.
Value getEventHandler(Cx* ctx, EventTarget& target, AtomId type);
/// The IDL attribute's setter ([LegacyTreatNonObjectAsNull]: a non-object deactivates).
void setEventHandler(Cx* ctx, EventTarget& target, AtomId type, const Local& value);
/// A content attribute's new body: stored uncompiled (with `scopeElement` as its scope, unless `owner` is the window),
/// then the handler is activated. Runs no script.
void setEventHandlerBody(Cx* ctx, EventTarget& owner, AtomId type, const String& body, Element& scopeElement);
/// HTML "deactivate an event handler": the value becomes null and the listener is removed. Runs no script.
void clearEventHandler(Cx* ctx, EventTarget& owner, AtomId type);
/// HTML "determine the target of an event handler": the target whose map holds `type`'s handler. That is the window for
/// a body (or frameset) element's window-reflecting handlers, and `target` otherwise. nullptr when such an element has
/// no window: its node document is not the window's, or the runtime has no host state (a DOM-only runtime).
EventTarget* eventHandlerOwner(Cx* ctx, EventTarget& target, AtomId type);

} // namespace wr
