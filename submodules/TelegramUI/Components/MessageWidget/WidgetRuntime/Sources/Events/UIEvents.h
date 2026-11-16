// The UI events taps dispatch (M1d plan, Task 2): UI Events' UIEvent, FocusEvent and MouseEvent, Pointer Events'
// PointerEvent, and Touch Events' Touch, TouchList and TouchEvent. Each holds what its constructor's dictionary or the
// tap that made it gave; the references it holds (view, related target, touch targets, touch lists) are counted,
// traced and released, as every payload's are.
#pragma once

#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include <cstdint>
#include <vector>

#include "Generated/Bindings.h"
#include "Sources/Events/Event.h"
#include "Sources/Support/Bindings.h"

namespace wr {

class EventTarget;
class Window;

class UIEvent : public Event {
public:
    explicit UIEvent(Cx* ctx) : Event(ctx) {}
    static Ref<UIEvent> construct(Cx* ctx, String type, idl::UIEventInit init);
    Window* view(Cx*);
    int32_t detail(Cx*) { return m_detail; }

    // Native
    void setView(Cx* ctx, Window* view);
    void setDetail(int32_t detail) { m_detail = detail; }
    void trace(JSRuntime* rt, JS_MarkFunc* mark) const override;
    void dispose(JSRuntime* rt) override;

private:
    Held m_view;
    int32_t m_detail = 0;
};

class FocusEvent : public UIEvent {
public:
    explicit FocusEvent(Cx* ctx) : UIEvent(ctx) {}
    static Ref<FocusEvent> construct(Cx* ctx, String type, idl::FocusEventInit init);
    EventTarget* relatedTarget(Cx*);

    // Native
    void setRelatedTarget(Cx* ctx, EventTarget* target);
    void trace(JSRuntime* rt, JS_MarkFunc* mark) const override;
    void dispose(JSRuntime* rt) override;

private:
    Held m_relatedTarget;
};

/// The modifier keys an event carries (EventModifierInit). A tap has none: iOS has no keyboard path into widgets.
struct Modifiers {
    bool ctrl = false;
    bool shift = false;
    bool alt = false;
    bool meta = false;
    /// UI Events' getModifierState for the four keys the dictionary sets; false for every other key.
    bool state(Cx* ctx, const String& key) const;
};

class MouseEvent : public UIEvent {
public:
    explicit MouseEvent(Cx* ctx) : UIEvent(ctx) {}
    static Ref<MouseEvent> construct(Cx* ctx, String type, idl::MouseEventInit init);
    double screenX(Cx*) { return m_screenX; }
    double screenY(Cx*) { return m_screenY; }
    double clientX(Cx*) { return m_clientX; }
    double clientY(Cx*) { return m_clientY; }
    /// The widget has no scroll viewport: page coordinates are client coordinates.
    double pageX(Cx*) { return m_clientX; }
    double pageY(Cx*) { return m_clientY; }
    double x(Cx*) { return m_clientX; }
    double y(Cx*) { return m_clientY; }
    /// Relative to the target's padding edge in CSSOM View. No layout query exists until M2, so the client point.
    double offsetX(Cx*) { return m_clientX; }
    double offsetY(Cx*) { return m_clientY; }
    bool ctrlKey(Cx*) { return m_modifiers.ctrl; }
    bool shiftKey(Cx*) { return m_modifiers.shift; }
    bool altKey(Cx*) { return m_modifiers.alt; }
    bool metaKey(Cx*) { return m_modifiers.meta; }
    int16_t button(Cx*) { return m_button; }
    uint16_t buttons(Cx*) { return m_buttons; }
    EventTarget* relatedTarget(Cx*);
    bool getModifierState(Cx* ctx, String key) { return m_modifiers.state(ctx, key); }
    double movementX(Cx*) { return m_movementX; }
    double movementY(Cx*) { return m_movementY; }

    // Native
    void setPoint(double x, double y) {
        m_screenX = m_clientX = x;
        m_screenY = m_clientY = y;
    }
    void setButtons(int16_t button, uint16_t buttons) {
        m_button = button;
        m_buttons = buttons;
    }
    void setMovement(double x, double y) {
        m_movementX = x;
        m_movementY = y;
    }
    /// DOM "dispatch": a click has activation behaviour to look for (Task 3).
    bool isActivationClick(Cx* ctx) const override;
    void trace(JSRuntime* rt, JS_MarkFunc* mark) const override;
    void dispose(JSRuntime* rt) override;

protected:
    void initMouse(Cx* ctx, const idl::MouseEventInit& init);

private:
    double m_screenX = 0;
    double m_screenY = 0;
    double m_clientX = 0;
    double m_clientY = 0;
    Modifiers m_modifiers;
    int16_t m_button = 0;
    uint16_t m_buttons = 0;
    double m_movementX = 0;
    double m_movementY = 0;
    Held m_relatedTarget;
};

class PointerEvent : public MouseEvent {
public:
    explicit PointerEvent(Cx* ctx) : MouseEvent(ctx) {}
    static Ref<PointerEvent> construct(Cx* ctx, String type, idl::PointerEventInit init);
    int32_t pointerId(Cx*) { return m_pointerId; }
    double width(Cx*) { return m_width; }
    double height(Cx*) { return m_height; }
    double pressure(Cx*) { return m_pressure; }
    double tangentialPressure(Cx*) { return m_tangentialPressure; }
    int32_t tiltX(Cx*) { return m_tiltX; }
    int32_t tiltY(Cx*) { return m_tiltY; }
    int32_t twist(Cx*) { return m_twist; }
    double altitudeAngle(Cx*) { return m_altitudeAngle; }
    double azimuthAngle(Cx*) { return m_azimuthAngle; }
    String pointerType(Cx* ctx);
    bool isPrimary(Cx*) { return m_isPrimary; }
    int32_t persistentDeviceId(Cx*) { return m_persistentDeviceId; }

    // Native: a touch pointer, as a tap makes it.
    /// A trusted pointer event's pointer: its id, whether it is primary, its pressure and its type ("touch", "pen",
    /// "mouse").
    void setPointer(Cx* ctx, int32_t pointerId, bool primary, double pressure, std::string_view pointerType);
    void trace(JSRuntime* rt, JS_MarkFunc* mark) const override;
    void dispose(JSRuntime* rt) override;

private:
    int32_t m_pointerId = 0;
    double m_width = 1;
    double m_height = 1;
    double m_pressure = 0;
    double m_tangentialPressure = 0;
    int32_t m_tiltX = 0;
    int32_t m_tiltY = 0;
    int32_t m_twist = 0;
    double m_altitudeAngle = 1.5707963267948966;
    double m_azimuthAngle = 0;
    Held m_pointerType;
    bool m_isPrimary = false;
    int32_t m_persistentDeviceId = 0;
};

class Touch : public PlatformObject {
public:
    explicit Touch(Cx*) {}
    static Ref<Touch> construct(Cx* ctx, idl::TouchInit init);
    /// A tap's touch point: `identifier` is the host's pointer id; client, page and screen points are the same.
    static Ref<Touch> make(Cx* ctx, int32_t identifier, EventTarget& target, double x, double y);
    int32_t identifier(Cx*) { return m_identifier; }
    EventTarget* target(Cx*);
    double screenX(Cx*) { return m_screenX; }
    double screenY(Cx*) { return m_screenY; }
    double clientX(Cx*) { return m_clientX; }
    double clientY(Cx*) { return m_clientY; }
    double pageX(Cx*) { return m_pageX; }
    double pageY(Cx*) { return m_pageY; }
    double radiusX(Cx*) { return m_radiusX; }
    double radiusY(Cx*) { return m_radiusY; }
    double rotationAngle(Cx*) { return m_rotationAngle; }
    double force(Cx*) { return m_force; }
    double altitudeAngle(Cx*) { return m_altitudeAngle; }
    double azimuthAngle(Cx*) { return m_azimuthAngle; }
    String touchType(Cx* ctx);
    void trace(JSRuntime* rt, JS_MarkFunc* mark) const override;
    void dispose(JSRuntime* rt) override;

private:
    int32_t m_identifier = 0;
    Held m_target;
    double m_screenX = 0;
    double m_screenY = 0;
    double m_clientX = 0;
    double m_clientY = 0;
    double m_pageX = 0;
    double m_pageY = 0;
    double m_radiusX = 0;
    double m_radiusY = 0;
    double m_rotationAngle = 0;
    double m_force = 0;
    double m_altitudeAngle = 0;
    double m_azimuthAngle = 0;
    bool m_stylus = false;
};

/// A fixed list of touches (a tap has at most one).
class TouchList : public PlatformObject {
public:
    explicit TouchList(Cx* ctx);
    static Ref<TouchList> make(Cx* ctx, Touch* touch);
    uint32_t length(Cx*) { return uint32_t(m_touches.size()); }
    Touch* item(Cx*, uint32_t index);
    JSValue indexedValue(Cx* ctx, uint32_t index);
    void trace(JSRuntime* rt, JS_MarkFunc* mark) const override;
    void dispose(JSRuntime* rt) override;

private:
    Vector<JSValue> m_touches;
};

class TouchEvent : public UIEvent {
public:
    explicit TouchEvent(Cx* ctx) : UIEvent(ctx) {}
    static Ref<TouchEvent> construct(Cx* ctx, String type, idl::TouchEventInit init);
    TouchList* touches(Cx* ctx);
    TouchList* targetTouches(Cx* ctx);
    TouchList* changedTouches(Cx* ctx);
    bool altKey(Cx*) { return m_modifiers.alt; }
    bool metaKey(Cx*) { return m_modifiers.meta; }
    bool ctrlKey(Cx*) { return m_modifiers.ctrl; }
    bool shiftKey(Cx*) { return m_modifiers.shift; }
    bool getModifierState(Cx* ctx, String key) { return m_modifiers.state(ctx, key); }

    // Native: the lists a tap's phase gives. `touches` and `targetTouches` hold the touch while it is down.
    void setLists(Cx* ctx, TouchList& touches, TouchList& targetTouches, TouchList& changedTouches);
    void trace(JSRuntime* rt, JS_MarkFunc* mark) const override;
    void dispose(JSRuntime* rt) override;

private:
    /// The lists, made empty on first read when nothing set them (a constructed event's).
    TouchList* list(Cx* ctx, Held& held);
    Held m_touches;
    Held m_targetTouches;
    Held m_changedTouches;
    Modifiers m_modifiers;
};

} // namespace wr
