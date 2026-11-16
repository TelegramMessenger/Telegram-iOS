// DOM's Event and the M1b subclasses (HTML's ErrorEvent, PromiseRejectionEvent, PageTransitionEvent). The flags are
// DOM's ("stop propagation", "canceled", "initialized", "dispatch", …); the path is the invocation targets dispatch
// visits, counted and traced while it runs.
#pragma once

#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include <cstdint>
#include <vector>

#include "Generated/Bindings.h"
#include "Sources/Support/Allocator.h"
#include "Sources/Support/Bindings.h"

namespace wr {

class EventTarget;

/// HR-Time "current high resolution time": the host's monotonic clock minus the window's time origin (the raw clock in
/// a runtime with no window).
double currentHighResTime(Cx* ctx);

class Event : public PlatformObject {
public:
    enum Phase : uint16_t { None = 0, Capturing = 1, AtTarget = 2, Bubbling = 3 };

    explicit Event(Cx* ctx);

    // Event
    static Ref<Event> construct(Cx* ctx, String type, idl::EventInit init);
    String type(Cx* ctx);
    EventTarget* target(Cx*) { return this->targetNode(); }
    EventTarget* srcElement(Cx*) { return this->targetNode(); }
    EventTarget* currentTarget(Cx*);
    std::vector<EventTarget*> composedPath(Cx* ctx);
    uint16_t eventPhase(Cx*) { return m_phase; }
    void stopPropagation(Cx*) { m_stopPropagation = true; }
    bool cancelBubble(Cx*) { return m_stopPropagation; }
    void setCancelBubble(Cx*, bool value) {
        if (value) {
            m_stopPropagation = true;
        }
    }
    void stopImmediatePropagation(Cx*) {
        m_stopPropagation = true;
        m_stopImmediatePropagation = true;
    }
    bool bubbles(Cx*) { return m_bubbles; }
    bool cancelable(Cx*) { return m_cancelable; }
    bool returnValue(Cx*) { return !m_canceled; }
    void setReturnValue(Cx*, bool value) {
        if (!value) {
            this->setCanceledFlag();
        }
    }
    void preventDefault(Cx*) { this->setCanceledFlag(); }
    bool defaultPrevented(Cx*) { return m_canceled; }
    bool composed(Cx*) { return m_composed; }
    bool isTrusted(Cx*) { return m_isTrusted; }
    double timeStamp(Cx*) { return m_timeStamp; }
    void initEvent(Cx* ctx, String type, bool bubbles, bool cancelable);

    // Native (DOM's flags; dispatch is Sources/Events/Dispatch.h)
    JSAtom typeAtom() const { return m_type.atom; }
    void setTypeAtom(Cx* ctx, JSAtom type);
    /// DOM "initialize": the initialized flag set, the propagation and canceled flags cleared, isTrusted false, no
    /// target, and the type, bubbles and cancelable given.
    void initialize(Cx* ctx, JSAtom type, bool bubbles, bool cancelable);
    void setComposed(bool composed) { m_composed = composed; }
    bool initialized() const { return m_initialized; }
    void setInitialized(bool value) { m_initialized = value; }
    bool dispatching() const { return m_dispatching; }
    void setDispatching(bool value) { m_dispatching = value; }
    bool stopPropagationFlag() const { return m_stopPropagation; }
    bool stopImmediatePropagationFlag() const { return m_stopImmediatePropagation; }
    void clearPropagationFlags() {
        m_stopPropagation = false;
        m_stopImmediatePropagation = false;
    }
    bool canceledFlag() const { return m_canceled; }
    void setInPassiveListener(bool value) { m_inPassiveListener = value; }
    /// The one trusted-flag setter (fireEvent, reportTheException, boot).
    void setIsTrusted(bool value) { m_isTrusted = value; }
    void setPhase(uint16_t phase) { m_phase = phase; }
    EventTarget* targetNode() const;
    void setTarget(Cx* ctx, EventTarget* target);
    void setCurrentTarget(Cx* ctx, EventTarget* target);
    /// DOM "path", without shadow trees: the invocation targets, the target first.
    size_t pathSize() const { return m_path.size(); }
    EventTarget& pathAt(size_t index) const;
    void appendToPath(Cx* ctx, EventTarget& target);
    void clearPath(JSRuntime* rt);
    /// DOM "dispatch" step: a MouseEvent whose type is click (M1d) has activation behaviour to look for.
    virtual bool isActivationClick(Cx*) const { return false; }

    void trace(JSRuntime* rt, JS_MarkFunc* mark) const override;
    void dispose(JSRuntime* rt) override;

protected:
    /// The constructors' "inner event creation steps": initialized, and the dictionary's members.
    void constructWith(Cx* ctx, const String& type, bool bubbles, bool cancelable, bool composed);

private:
    void setCanceledFlag() {
        if (m_cancelable && !m_inPassiveListener) {
            m_canceled = true;
        }
    }

    HeldAtom m_type;
    Held m_target;
    Held m_currentTarget;
    Vector<JSValue> m_path;
    double m_timeStamp = 0;
    uint16_t m_phase = None;
    bool m_bubbles = false;
    bool m_cancelable = false;
    bool m_composed = false;
    bool m_isTrusted = false;
    bool m_initialized = false;
    bool m_dispatching = false;
    bool m_stopPropagation = false;
    bool m_stopImmediatePropagation = false;
    bool m_canceled = false;
    bool m_inPassiveListener = false;
};

class CustomEvent : public Event {
public:
    explicit CustomEvent(Cx* ctx) : Event(ctx) {}
    static Ref<CustomEvent> construct(Cx* ctx, String type, idl::CustomEventInit init);
    Value detail(Cx* ctx) { return Value::dup(ctx, m_detail.isUndefined() ? JS_NULL : m_detail.value); }
    void initCustomEvent(Cx* ctx, String type, bool bubbles, bool cancelable, Value detail);
    void trace(JSRuntime* rt, JS_MarkFunc* mark) const override;
    void dispose(JSRuntime* rt) override;

private:
    Held m_detail;
};

class ErrorEvent : public Event {
public:
    explicit ErrorEvent(Cx* ctx) : Event(ctx) {}
    static Ref<ErrorEvent> construct(Cx* ctx, String type, idl::ErrorEventInit init);
    String message(Cx* ctx) { return stringOf(ctx, m_message); }
    String filename(Cx* ctx) { return stringOf(ctx, m_filename); }
    uint32_t lineno(Cx*) { return m_lineno; }
    uint32_t colno(Cx*) { return m_colno; }
    Value error(Cx* ctx) { return Value::dup(ctx, m_error.value); }
    /// HTML "report the exception" (Task 9) fills these.
    void setDetails(Cx* ctx, const String& message, const String& filename, uint32_t lineno, uint32_t colno, JSValueConst error);
    void trace(JSRuntime* rt, JS_MarkFunc* mark) const override;
    void dispose(JSRuntime* rt) override;

private:
    static String stringOf(Cx* ctx, const Held& held) {
        return held.isUndefined() ? String::fromUTF8(ctx, "") : String::adopt(ctx, JS_DupValue(wr::qjs::raw(ctx), held.value));
    }
    Held m_message;
    Held m_filename;
    uint32_t m_lineno = 0;
    uint32_t m_colno = 0;
    Held m_error;
};

class PromiseRejectionEvent : public Event {
public:
    explicit PromiseRejectionEvent(Cx* ctx) : Event(ctx) {}
    static Ref<PromiseRejectionEvent> construct(Cx* ctx, String type, idl::PromiseRejectionEventInit init);
    Value promise(Cx* ctx) { return Value::dup(ctx, m_promise.value); }
    Value reason(Cx* ctx) { return Value::dup(ctx, m_reason.value); }
    /// HTML "notify about rejected promises" (Task 9) fills these.
    void setDetails(Cx* ctx, JSValueConst promise, JSValueConst reason);
    void trace(JSRuntime* rt, JS_MarkFunc* mark) const override;
    void dispose(JSRuntime* rt) override;

private:
    Held m_promise;
    Held m_reason;
};

class PageTransitionEvent : public Event {
public:
    explicit PageTransitionEvent(Cx* ctx) : Event(ctx) {}
    static Ref<PageTransitionEvent> construct(Cx* ctx, String type, idl::PageTransitionEventInit init);
    bool persisted(Cx*) { return m_persisted; }

private:
    bool m_persisted = false;
};

} // namespace wr
