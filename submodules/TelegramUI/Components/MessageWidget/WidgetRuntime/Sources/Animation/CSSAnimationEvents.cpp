#include "Sources/Animation/CSSAnimationEvents.h"

#include "Generated/Bindings.h"

namespace wr {

Ref<AnimationEvent> AnimationEvent::construct(Cx* ctx, String type, idl::AnimationEventInit init) {
    Ref<AnimationEvent> event = create<AnimationEvent>(ctx, idl::kAnimationEvent, ctx);
    event->constructWith(ctx, type, init.bubbles, init.cancelable, init.composed);
    MemoryAccount& memory = memoryOf(ctx);
    event->m_animationName = makeSharedText(memory, init.animationName.utf8());
    event->m_elapsedTime = init.elapsedTime;
    event->m_pseudoElement = makeSharedText(memory, init.pseudoElement.utf8());
    return event;
}

Ref<AnimationEvent> AnimationEvent::make(Cx* ctx, std::string_view type, std::string_view animationName, double elapsedSeconds) {
    Ref<AnimationEvent> event = create<AnimationEvent>(ctx, idl::kAnimationEvent, ctx);
    event->constructWith(ctx, String::fromUTF8(ctx, type), true, false, false);
    event->setIsTrusted(true);
    event->m_animationName = makeSharedText(ctx, animationName);
    event->m_elapsedTime = elapsedSeconds;
    return event;
}

Ref<TransitionEvent> TransitionEvent::construct(Cx* ctx, String type, idl::TransitionEventInit init) {
    Ref<TransitionEvent> event = create<TransitionEvent>(ctx, idl::kTransitionEvent, ctx);
    event->constructWith(ctx, type, init.bubbles, init.cancelable, init.composed);
    MemoryAccount& memory = memoryOf(ctx);
    event->m_propertyName = makeSharedText(memory, init.propertyName.utf8());
    event->m_elapsedTime = init.elapsedTime;
    event->m_pseudoElement = makeSharedText(memory, init.pseudoElement.utf8());
    return event;
}

Ref<TransitionEvent> TransitionEvent::make(Cx* ctx, std::string_view type, std::string_view propertyName, double elapsedSeconds) {
    Ref<TransitionEvent> event = create<TransitionEvent>(ctx, idl::kTransitionEvent, ctx);
    event->constructWith(ctx, String::fromUTF8(ctx, type), true, false, false);
    event->setIsTrusted(true);
    event->m_propertyName = makeSharedText(ctx, propertyName);
    event->m_elapsedTime = elapsedSeconds;
    return event;
}

} // namespace wr
