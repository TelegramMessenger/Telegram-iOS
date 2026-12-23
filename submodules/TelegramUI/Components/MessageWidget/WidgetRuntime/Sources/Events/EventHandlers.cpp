#include "Sources/Events/EventHandlers.h"

#include <optional>
#include <string>

#include "Generated/Bindings.h"
#include "Sources/DOM/DOM.h"
#include "Sources/Events/Event.h"
#include "Sources/Host/EventHandlerAttributes.h"
#include "Sources/Host/HostState.h"
#include "Sources/Host/Window.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/Callbacks.h"

namespace wr {

EventHandlerEntry* EventHandlerMap::find(Cx* ctx, AtomId type) {
    for (EventHandlerEntry& entry : m_entries) {
        if (entry.type.id() == type) {
            return &entry;
        }
    }
    return nullptr;
}

EventHandlerEntry& EventHandlerMap::findOrAdd(Cx* ctx, AtomId type) {
    if (EventHandlerEntry* entry = this->find(ctx, type)) {
        return *entry;
    }
    // The entry first: growing the list can fail at the memory limit, and then nothing is held yet.
    m_entries.emplace_back();
    EventHandlerEntry& entry = m_entries.back();
    entry.type = ctx->atom(type);
    return entry;
}

void EventHandlerMap::trace(Tracer& t) const {
    for (const EventHandlerEntry& entry : m_entries) {
        entry.value.mark(t);
        entry.scopeElement.mark(t);
        entry.listener.mark(t);
    }
}

void EventHandlerMap::dispose(PlatformObject& owner) {
    for (EventHandlerEntry& entry : m_entries) {
        entry.type = Atom();
        entry.value.clear(owner);
        entry.scopeElement.clear(owner);
        entry.listener.clear(owner);
    }
    m_entries.clear();
}

namespace {

// The host state's answers, which a runtime without one (DOM-only: no Window) does not have (Ruling R4).
AtomId errorAtom(Cx* ctx) {
    HostState* host = HostState::find(ctx);
    return host ? host->eventHandlerAttributes().errorType() : kNullAtom;
}

bool isWindow(Cx* ctx, const EventTarget& target) {
    HostState* host = HostState::find(ctx);
    return host && &target == static_cast<const EventTarget*>(&host->window());
}

void clearValue(PlatformObject& owner, EventHandlerEntry& entry) {
    entry.value.clear(owner);
    entry.uncompiled = false;
    entry.scopeElement.clear(owner);
}

Value nullValue(Cx* ctx) {
    return ctx->null();
}

/// Whether `entry` still holds `body` uncompiled: the same string value, compared by identity (the engine's bits of a
/// string are its identity). `body` is held for the whole compilation, so no other string can take its place; a body
/// set again to this very value meanwhile matches too, and its text is the same.
bool holdsBody(const EventHandlerEntry* entry, const Value& body) {
    return entry && entry->uncompiled && entry->value.bits() == body.bits();
}

/// The factory's evaluation: a call into JS like callFunction's (Ruling R3), counted in Runtime::scriptDepth, its
/// exception through the fatal check (a stop throws Aborted there) and the cleanup after it when it is the outermost.
/// The one place compiling a body enters JS other than through callFunction, so it opens its own ScriptBoundary: a body
/// that closes the function early runs its code at native depth 0, as any script does, not inside the getter's frame.
CallResult evaluateFactory(Cx* ctx, const std::string& source, const std::string& filename) {
    Runtime& runtime = Runtime::from(ctx);
    Runtime::ScriptBoundary boundary(runtime);
    runtime.throwIfStopped();
    runtime.enterScript();
    Local result;
    try {
        result = ctx->evaluate(source, filename.c_str(), ScriptKind::Classic);
    } catch (const Thrown&) {
        return runtime.leaveScriptThrew(ctx);
    }
    return runtime.leaveScriptReturned(ctx, std::move(result));
}

/// HTML "getting the current value of the event handler", step 1: compiles `entry`'s uncompiled body (the entry is
/// read before any script runs). The body is the author's own script.
/// - An element's handler has the element and its node document as scopes, bound by a factory called with both, which
///   reads them through `arguments` so they add no name the body could see (Ruling 15). A Window's handler (a body's
///   window-reflecting one) has the global scope alone and the window's document, so its factory binds nothing.
/// - The function is anonymous and gets its name as a property's value (the object literal's SetFunctionName: not
///   writable, not enumerable, configurable). A named function expression would also bind the name in the body's
///   scope, and nothing is defined on a value an early-closing body chose (a proxy's trap would run uncounted).
/// - Compiling is a script entry (Ruling R3): the eval and the factory call each count as a call into JS, and every
///   exception passes the fatal check before it is reported, so a stop inside them stays a stop (Aborted).
/// - On a failure the value becomes null (the handler stays activated), then the error is reported, once: the next
///   read finds null.
Value compile(Cx* ctx, EventTarget& owner, AtomId type, const EventHandlerEntry& entry) {
    // Counted for the whole compilation: script that runs while it compiles cannot free what is read after it.
    Value ownerObject = owner.object(ctx);
    Value bodyValue = entry.value.get(ctx);
    bool windowHandler = isWindow(ctx, owner);
    Value elementObject = windowHandler ? Value() : Value(entry.scopeElement.get(ctx));
    Document& windowDocument = DOMState::of(ctx).document();
    Document& document = windowHandler ? windowDocument : entry.scopeElement.as<Element>(owner.heap())->nodeDocument();
    // "If element's node document is not fully active, return null": only the window's document compiles.
    if (&document != &windowDocument) {
        return nullValue(ctx);
    }
    Value documentObject = document.object(ctx);
    String body = ctx->toString(bodyValue);
    String url = document.URL(ctx);
    // Both are converted and copied into the source.
    const char* parameters = windowHandler && type == errorAtom(ctx) ? "event, source, lineno, colno, error" : "event";
    std::string name = "on" + ctx->atomToString(type).utf8();
    std::string source = std::string("(function () { ") + (windowHandler ? "" : "with (arguments[0]) with (arguments[1]) ") + "return { " +
                         name + ": function (" + parameters + ") {\n" + body.utf8() + "\n} }." + name + "; })";
    std::string filename = url.utf8();
    auto fail = [&](Value error) {
        if (EventHandlerEntry* again = owner.eventHandlers()->find(ctx, type); holdsBody(again, bodyValue)) {
            clearValue(owner, *again);
        }
        Runtime::from(ctx).reportException(ctx, std::move(error));
        return nullValue(ctx);
    };
    CallResult factory = evaluateFactory(ctx, source, filename);
    if (factory.status == CallStatus::Threw) {
        // A body that does not parse: its SyntaxError. The fatal check ran in leaveScript.
        return fail(std::move(factory.value));
    }
    Local scopes[2] = {documentObject, elementObject};
    CallResult made = callFunction(ctx, factory.value, ctx->undefined(), std::span<const Local>(scopes, windowHandler ? 0 : 2));
    // Only a body that closes the function early fails from here on (its own code ran).
    if (made.status == CallStatus::Threw) {
        // callFunction ran the fatal check.
        return fail(std::move(made.value));
    }
    if (!ctx->isFunction(made.value)) {
        // What HTML's parse of such a body would have reported.
        Value error = ctx->newError(ErrorKind::SyntaxError, "The event handler's body is not a function body.");
        Runtime::from(ctx).throwIfFatal(ctx, error);
        return fail(std::move(error));
    }
    // Script can have run while it compiled: a body that closes the function early (`}` … `{`) runs its own code in the
    // eval or the factory call (Ruling 15's accepted cost; QuickJS's own Function constructor has the same shape), and
    // the microtask checkpoint follows an outermost eval. So the entry is looked up again, and the function is stored
    // only over the body it was compiled from.
    if (EventHandlerEntry* again = owner.eventHandlers()->find(ctx, type); holdsBody(again, bodyValue)) {
        again->value.set(owner, made.value);
        again->uncompiled = false;
        again->scopeElement.clear(owner);
    }
    return std::move(made.value);
}

/// The current value: null, the callback object, or a just-compiled body.
Value currentValue(Cx* ctx, EventTarget& owner, AtomId type) {
    EventHandlerMap* map = owner.eventHandlers();
    EventHandlerEntry* entry = map ? map->find(ctx, type) : nullptr;
    if (!entry || entry->value.isUndefined()) {
        return nullValue(ctx);
    }
    if (entry->uncompiled) {
        return compile(ctx, owner, type, *entry);
    }
    return entry->value.get(ctx);
}

/// HTML's event handler processing algorithm, as the listener's callback: `this` is the event's current target (the
/// handler's owner, where the listener is), the one argument the event, the closure's data the handler's type.
Local processEventHandler(Cx* ctx, const Local& thisVal, std::span<const Local> args, const Local& data) {
    auto* target = unwrap<EventTarget>(ctx, thisVal, idl::kEventTarget);
    auto* event = args.empty() ? nullptr : unwrap<Event>(ctx, args[0], idl::kEvent);
    if (!target || !event) {
        return ctx->undefined();
    }
    // Held for the whole call: script the handler (or compiling it) runs cannot free them.
    Value targetObject = thisVal;
    Value eventObject = args[0];
    Atom type = ctx->atomFromValue(data);
    Value callback = currentValue(ctx, *target, type.id());
    // A non-callable object from [LegacyTreatNonObjectAsNull]: invoking it returns undefined (WebIDL).
    if (!ctx->isObject(callback) || !ctx->isFunction(callback)) {
        return ctx->undefined();
    }
    // "special error event handling": an ErrorEvent whose type is error, at the window.
    AtomId error = errorAtom(ctx);
    auto* errorEvent = unwrap<ErrorEvent>(ctx, args[0], idl::kErrorEvent);
    bool special = errorEvent && error != kNullAtom && event->typeAtom() == error && isWindow(ctx, *target);
    CallResult result;
    if (special) {
        Local handlerArgs[5] = {ctx->string(errorEvent->message(ctx)), ctx->string(errorEvent->filename(ctx)),
                                ctx->number(errorEvent->lineno(ctx)), ctx->number(errorEvent->colno(ctx)), errorEvent->error(ctx)};
        result = callFunction(ctx, callback, thisVal, handlerArgs);
    } else {
        Local handlerArgs[1] = {eventObject};
        result = callFunction(ctx, callback, thisVal, handlerArgs);
    }
    if (result.status == CallStatus::Threw) {
        // "rethrow": the listener's invocation reports it.
        ctx->throwValue(result.value);
    }
    // The window's onerror cancels with true, every other handler with false.
    if (ctx->isBoolean(result.value) && ctx->toBoolean(result.value) == special) {
        event->preventDefault(ctx);
    }
    return ctx->undefined();
}

/// HTML "activate an event handler": once, the processing function becomes a listener. It is added before the entry
/// records it, so a failure on the way (out of memory) leaves the handler not activated, for the next value to
/// activate: never a listener in the list the entry does not know, nor a recorded one that is not there. Adding a
/// listener runs no script, so `entry` stays valid.
void activate(Cx* ctx, EventTarget& owner, EventHandlerEntry& entry) {
    if (!entry.listener.isUndefined()) {
        return;
    }
    Local name = ctx->string(ctx->atomToString(entry.type.id()));
    Local fn = ctx->newClosure(&processEventHandler, "", 1, name);
    // DOM "add an event listener" (what addEventListener does, without its string conversions): the type is noted in
    // ListenedTypes, so an inline handler registers interest.
    owner.addListener(ctx, entry.type.id(), fn, false, std::nullopt, false);
    entry.listener.set(owner, fn);
}

} // namespace

EventTarget* eventHandlerOwner(Cx* ctx, EventTarget& target, AtomId type) {
    auto* element = unwrap<Element>(ctx, target.object(ctx), idl::kElement);
    if (!element) {
        return &target;
    }
    DOMState& dom = DOMState::of(ctx);
    if (!element->hasHTMLName(dom.name(Name::body)) && !element->hasHTMLName(dom.name(Name::frameset))) {
        return &target;
    }
    if (!isWindowReflectingEventHandler(ctx, type)) {
        return &target;
    }
    // "If eventTarget's node document is not an active document, then return null": only the window's document is one,
    // and only a runtime with the host state has a window.
    HostState* host = HostState::find(ctx);
    if (!host || &element->nodeDocument() != &dom.document()) {
        return nullptr;
    }
    return &host->window();
}

Value getEventHandler(Cx* ctx, EventTarget& target, AtomId type) {
    EventTarget* owner = eventHandlerOwner(ctx, target, type);
    if (!owner) {
        return ctx->null();
    }
    return currentValue(ctx, *owner, type);
}

void setEventHandler(Cx* ctx, EventTarget& target, AtomId type, const Local& value) {
    EventTarget* owner = eventHandlerOwner(ctx, target, type);
    if (!owner) {
        return;
    }
    if (!ctx->isObject(value)) {
        clearEventHandler(ctx, *owner, type);
        return;
    }
    EventHandlerEntry& entry = owner->ensureEventHandlers(ctx).findOrAdd(ctx, type);
    entry.value.set(*owner, value);
    entry.uncompiled = false;
    entry.scopeElement.clear(*owner);
    activate(ctx, *owner, entry);
}

void setEventHandlerBody(Cx* ctx, EventTarget& owner, AtomId type, const String& body, Element& scopeElement) {
    EventHandlerEntry& entry = owner.ensureEventHandlers(ctx).findOrAdd(ctx, type);
    entry.value.set(owner, ctx->string(body));
    entry.uncompiled = true;
    // An element's handler's scope; a Window's handler has none (compile).
    entry.scopeElement.set(owner, isWindow(ctx, owner) ? ctx->undefined() : scopeElement.object(ctx));
    activate(ctx, owner, entry);
}

void clearEventHandler(Cx* ctx, EventTarget& owner, AtomId type) {
    EventHandlerMap* map = owner.eventHandlers();
    EventHandlerEntry* entry = map ? map->find(ctx, type) : nullptr;
    if (!entry) {
        return;
    }
    clearValue(owner, *entry);
    if (entry->listener.isUndefined()) {
        return;
    }
    // Out of the list before the entry forgets it, as activate's order. Removing a listener runs no script, so `entry`
    // stays valid.
    Value listener = entry->listener.get(ctx);
    owner.removeListener(ctx, type, listener, false);
    entry->listener.clear(owner);
}

} // namespace wr
