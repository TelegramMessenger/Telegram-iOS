// AnimationPlaybackEvent (V5e plan, Task 3; Web Animations Level 1 §6.5): finish, cancel and remove at an Animation.
#pragma once

#include "Sources/Engine/Atom.h"
#include "Sources/Engine/Cx.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Support/PlatformObject.h"
#include <optional>

#include "Sources/Events/Event.h"

namespace wr {

namespace idl {
struct AnimationPlaybackEventInit;
} // namespace idl

class AnimationPlaybackEvent final : public Event {
public:
    explicit AnimationPlaybackEvent(Cx* ctx) : Event(ctx) {}
    static Ref<AnimationPlaybackEvent> construct(Cx* ctx, String type, idl::AnimationPlaybackEventInit init);
    /// A trusted event the update step dispatches.
    static Ref<AnimationPlaybackEvent> make(Cx* ctx, AtomId type, std::optional<double> currentTime, std::optional<double> timelineTime);
    std::optional<double> currentTime(Cx*) const { return m_currentTime; }
    std::optional<double> timelineTime(Cx*) const { return m_timelineTime; }

private:
    std::optional<double> m_currentTime;
    std::optional<double> m_timelineTime;
};

} // namespace wr
