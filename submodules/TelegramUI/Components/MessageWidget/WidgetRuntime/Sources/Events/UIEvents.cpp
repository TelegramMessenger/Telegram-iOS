#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Sources/Events/UIEvents.h"

#include "Generated/Bindings.h"
#include "Sources/DOM/DOM.h"
#include "Sources/Events/EventTarget.h"
#include "Sources/Host/Window.h"

namespace wr {

namespace {

// A counted reference to `payload`'s object in `held`, an edge of `owner`, or none.
void hold(Cx* ctx, PlatformObject& owner, Held& held, PlatformObject* payload) {
    held.set(owner, payload ? JS_DupValue(wr::qjs::raw(ctx), payload->object()) : JS_UNDEFINED);
}

template <class T>
T* heldPayload(const Held& held) {
    return held.isUndefined() ? nullptr : static_cast<T*>(payloadOfKnown(held.value));
}

} // namespace

// UIEvent

Ref<UIEvent> UIEvent::construct(Cx* ctx, String type, idl::UIEventInit init) {
    Ref<UIEvent> event = create<UIEvent>(ctx, idl::kUIEvent, ctx);
    event->constructWith(ctx, type, init.bubbles, init.cancelable, init.composed);
    event->setView(ctx, init.view);
    event->m_detail = init.detail;
    return event;
}

Window* UIEvent::view(Cx*) {
    return heldPayload<Window>(m_view);
}

void UIEvent::setView(Cx* ctx, Window* view) {
    hold(ctx, *this, m_view, view);
}

void UIEvent::trace(Tracer& t) const {
    m_view.mark(t);
    Event::trace(t);
}

void UIEvent::dispose() {
    [[maybe_unused]] JSRuntime* rt = qjs::rawRuntime(heap());
    m_view.clear(*this);
    Event::dispose();
}

// FocusEvent

Ref<FocusEvent> FocusEvent::construct(Cx* ctx, String type, idl::FocusEventInit init) {
    Ref<FocusEvent> event = create<FocusEvent>(ctx, idl::kFocusEvent, ctx);
    event->constructWith(ctx, type, init.bubbles, init.cancelable, init.composed);
    event->setView(ctx, init.view);
    event->setDetail(init.detail);
    event->setRelatedTarget(ctx, init.relatedTarget);
    return event;
}

EventTarget* FocusEvent::relatedTarget(Cx*) {
    return heldPayload<EventTarget>(m_relatedTarget);
}

void FocusEvent::setRelatedTarget(Cx* ctx, EventTarget* target) {
    hold(ctx, *this, m_relatedTarget, target);
}

void FocusEvent::trace(Tracer& t) const {
    m_relatedTarget.mark(t);
    UIEvent::trace(t);
}

void FocusEvent::dispose() {
    [[maybe_unused]] JSRuntime* rt = qjs::rawRuntime(heap());
    m_relatedTarget.clear(*this);
    UIEvent::dispose();
}

// Modifiers

bool Modifiers::state(Cx*, const String& key) const {
    return (key.equalsASCII("Control") && ctrl) || (key.equalsASCII("Shift") && shift) ||
           (key.equalsASCII("Alt") && alt) || (key.equalsASCII("Meta") && meta);
}

// MouseEvent

Ref<MouseEvent> MouseEvent::construct(Cx* ctx, String type, idl::MouseEventInit init) {
    Ref<MouseEvent> event = create<MouseEvent>(ctx, idl::kMouseEvent, ctx);
    event->constructWith(ctx, type, init.bubbles, init.cancelable, init.composed);
    event->initMouse(ctx, init);
    return event;
}

void MouseEvent::initMouse(Cx* ctx, const idl::MouseEventInit& init) {
    this->setView(ctx, init.view);
    this->setDetail(init.detail);
    m_screenX = init.screenX;
    m_screenY = init.screenY;
    m_clientX = init.clientX;
    m_clientY = init.clientY;
    m_modifiers = Modifiers{init.ctrlKey, init.shiftKey, init.altKey, init.metaKey};
    m_button = init.button;
    m_buttons = init.buttons;
    m_movementX = init.movementX;
    m_movementY = init.movementY;
    hold(ctx, *this, m_relatedTarget, init.relatedTarget);
}

EventTarget* MouseEvent::relatedTarget(Cx*) {
    return heldPayload<EventTarget>(m_relatedTarget);
}

bool MouseEvent::isActivationClick(Cx* ctx) const {
    return const_cast<MouseEvent*>(this)->type(ctx).equalsASCII("click");
}

void MouseEvent::trace(Tracer& t) const {
    m_relatedTarget.mark(t);
    UIEvent::trace(t);
}

void MouseEvent::dispose() {
    [[maybe_unused]] JSRuntime* rt = qjs::rawRuntime(heap());
    m_relatedTarget.clear(*this);
    UIEvent::dispose();
}

// PointerEvent

Ref<PointerEvent> PointerEvent::construct(Cx* ctx, String type, idl::PointerEventInit init) {
    Ref<PointerEvent> event = create<PointerEvent>(ctx, idl::kPointerEvent, ctx);
    event->constructWith(ctx, type, init.bubbles, init.cancelable, init.composed);
    idl::MouseEventInit mouse;
    mouse.view = init.view;
    mouse.detail = init.detail;
    mouse.screenX = init.screenX;
    mouse.screenY = init.screenY;
    mouse.clientX = init.clientX;
    mouse.clientY = init.clientY;
    mouse.ctrlKey = init.ctrlKey;
    mouse.shiftKey = init.shiftKey;
    mouse.altKey = init.altKey;
    mouse.metaKey = init.metaKey;
    mouse.button = init.button;
    mouse.buttons = init.buttons;
    mouse.relatedTarget = init.relatedTarget;
    event->initMouse(ctx, mouse);
    event->m_pointerId = init.pointerId;
    event->m_width = init.width;
    event->m_height = init.height;
    event->m_pressure = init.pressure;
    event->m_tangentialPressure = init.tangentialPressure;
    event->m_tiltX = init.tiltX;
    event->m_tiltY = init.tiltY;
    event->m_twist = init.twist;
    event->m_altitudeAngle = init.altitudeAngle;
    event->m_azimuthAngle = init.azimuthAngle;
    event->m_pointerType.set(*event, JS_DupValue(wr::qjs::raw(ctx), init.pointerType.value()));
    event->m_isPrimary = init.isPrimary;
    event->m_persistentDeviceId = init.persistentDeviceId;
    return event;
}

String PointerEvent::pointerType(Cx* ctx) {
    return m_pointerType.isUndefined() ? String::fromUTF8(ctx, "")
                                       : String::adopt(ctx, JS_DupValue(wr::qjs::raw(ctx), m_pointerType.value));
}

void PointerEvent::setPointer(Cx* ctx, int32_t pointerId, bool primary, double pressure, std::string_view pointerType) {
    m_pointerId = pointerId;
    m_isPrimary = primary;
    m_pressure = pressure;
    m_pointerType.set(*this, JS_NewStringLen(wr::qjs::raw(ctx), pointerType.data(), pointerType.size()));
}

void PointerEvent::trace(Tracer& t) const {
    m_pointerType.mark(t);
    MouseEvent::trace(t);
}

void PointerEvent::dispose() {
    [[maybe_unused]] JSRuntime* rt = qjs::rawRuntime(heap());
    m_pointerType.clear(*this);
    MouseEvent::dispose();
}

// Touch

Ref<Touch> Touch::construct(Cx* ctx, idl::TouchInit init) {
    Ref<Touch> touch = create<Touch>(ctx, idl::kTouch, ctx);
    touch->m_identifier = init.identifier;
    hold(ctx, *touch, touch->m_target, init.target);
    touch->m_screenX = init.screenX;
    touch->m_screenY = init.screenY;
    touch->m_clientX = init.clientX;
    touch->m_clientY = init.clientY;
    touch->m_pageX = init.pageX;
    touch->m_pageY = init.pageY;
    touch->m_radiusX = init.radiusX;
    touch->m_radiusY = init.radiusY;
    touch->m_rotationAngle = init.rotationAngle;
    touch->m_force = init.force;
    touch->m_altitudeAngle = init.altitudeAngle;
    touch->m_azimuthAngle = init.azimuthAngle;
    touch->m_stylus = init.touchType.equalsASCII("stylus");
    return touch;
}

Ref<Touch> Touch::make(Cx* ctx, int32_t identifier, EventTarget& target, double x, double y) {
    Ref<Touch> touch = create<Touch>(ctx, idl::kTouch, ctx);
    touch->m_identifier = identifier;
    hold(ctx, *touch, touch->m_target, &target);
    touch->m_screenX = touch->m_clientX = touch->m_pageX = x;
    touch->m_screenY = touch->m_clientY = touch->m_pageY = y;
    touch->m_force = 0.5;
    return touch;
}

EventTarget* Touch::target(Cx*) {
    return heldPayload<EventTarget>(m_target);
}

String Touch::touchType(Cx* ctx) {
    return String::fromUTF8(ctx, m_stylus ? "stylus" : "direct");
}

void Touch::trace(Tracer& t) const {
    m_target.mark(t);
}

void Touch::dispose() {
    [[maybe_unused]] JSRuntime* rt = qjs::rawRuntime(heap());
    m_target.clear(*this);
}

// TouchList

TouchList::TouchList(Cx* ctx) : m_touches(JSAllocator<Held>(JS_GetRuntime(wr::qjs::raw(ctx)))) {}

Ref<TouchList> TouchList::make(Cx* ctx, Touch* touch) {
    Ref<TouchList> list = create<TouchList>(ctx, idl::kTouchList, ctx);
    if (touch) {
        list->m_touches.push_back(Held{});
        list->m_touches.back().set(*list, JS_DupValue(wr::qjs::raw(ctx), touch->object()));
    }
    return list;
}

Touch* TouchList::item(Cx*, uint32_t index) {
    return index < m_touches.size() ? static_cast<Touch*>(payloadOfKnown(m_touches[index].value)) : nullptr;
}

JSValue TouchList::indexedValue(Cx* ctx, uint32_t index) {
    return index < m_touches.size() ? JS_DupValue(wr::qjs::raw(ctx), m_touches[index].value) : JS_UNDEFINED;
}

void TouchList::trace(Tracer& t) const {
    for (const Held& value : m_touches) {
        value.mark(t);
    }
}

void TouchList::dispose() {
    for (Held& value : m_touches) {
        value.clear(*this);
    }
    m_touches.clear();
}

// TouchEvent

Ref<TouchEvent> TouchEvent::construct(Cx* ctx, String type, idl::TouchEventInit init) {
    Ref<TouchEvent> event = create<TouchEvent>(ctx, idl::kTouchEvent, ctx);
    event->constructWith(ctx, type, init.bubbles, init.cancelable, init.composed);
    event->setView(ctx, init.view);
    event->setDetail(init.detail);
    event->m_modifiers = Modifiers{init.ctrlKey, init.shiftKey, init.altKey, init.metaKey};
    return event;
}

TouchList* TouchEvent::list(Cx* ctx, Held& held) {
    if (held.isUndefined()) {
        Ref<TouchList> empty = TouchList::make(ctx, nullptr);
        held.set(*this, empty.release());
    }
    return heldPayload<TouchList>(held);
}

TouchList* TouchEvent::touches(Cx* ctx) {
    return this->list(ctx, m_touches);
}

TouchList* TouchEvent::targetTouches(Cx* ctx) {
    return this->list(ctx, m_targetTouches);
}

TouchList* TouchEvent::changedTouches(Cx* ctx) {
    return this->list(ctx, m_changedTouches);
}

void TouchEvent::setLists(Cx* ctx, TouchList& touches, TouchList& targetTouches, TouchList& changedTouches) {
    hold(ctx, *this, m_touches, &touches);
    hold(ctx, *this, m_targetTouches, &targetTouches);
    hold(ctx, *this, m_changedTouches, &changedTouches);
}

void TouchEvent::trace(Tracer& t) const {
    m_touches.mark(t);
    m_targetTouches.mark(t);
    m_changedTouches.mark(t);
    UIEvent::trace(t);
}

void TouchEvent::dispose() {
    [[maybe_unused]] JSRuntime* rt = qjs::rawRuntime(heap());
    m_touches.clear(*this);
    m_targetTouches.clear(*this);
    m_changedTouches.clear(*this);
    UIEvent::dispose();
}

} // namespace wr
