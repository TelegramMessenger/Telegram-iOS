// AnimationEffect and KeyframeEffect (V5e plan, Task 2; Web Animations Level 1 §4.8–4.11 and §5, Level 2's time
// members and iterationComposite), with the reference's keyframe limits and property-name rules.
#pragma once

#include "Sources/Engine/Atom.h"
#include "Sources/Engine/Cx.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Support/PlatformObject.h"
#include <cstddef>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <variant>
#include <vector>

#include "Sources/Animation/Easing.h"
#include "Sources/Animation/Interpolation.h"
#include "Sources/Animation/Timing.h"
#include "Sources/Support/Allocator.h"

namespace wr {

class Animation;
class Element;

namespace idl {
struct KeyframeEffectOptions;
struct OptionalEffectTiming;
} // namespace idl

namespace animation {

/// The reference's limits (widget-sandbox v0.1.0, `processKeyframes`).
inline constexpr size_t kMaxKeyframes = 10000;
inline constexpr size_t kMaxKeyframeValues = 10000;
inline constexpr size_t kMaxKeyframeProperties = 512;
inline constexpr size_t kMaxKeyframeValueLength = 4096;
inline constexpr size_t kMaxPropertyKeyLength = 128;

/// The CSS name a keyframe property key animates (Global Constraints: `--custom` verbatim, camelCase letters
/// hyphenated, `cssFloat` → `float`, `webkitX` → `-webkit-x`), or nullopt when the key is not one an effect animates.
std::optional<std::string> keyframePropertyName(std::string_view key);
/// The key getKeyframes() writes for a CSS name: keyframePropertyName's inverse.
std::string keyframePropertyKey(std::string_view cssName);

/// One keyframe: what getKeyframes() reads back and the sampler interpolates. Its text lives in the JS heap.
struct Keyframe {
    explicit Keyframe(MemoryAccount& memory) : values(Allocator<std::pair<SharedText, SharedText>>(memory)) {}
    std::optional<double> offset;
    double computedOffset = 0;
    /// null: linear.
    std::shared_ptr<const Easing> easing;
    /// nullopt: auto (the effect's).
    std::optional<Composite> composite;
    /// (CSS name, value as given), in key order.
    Vector<std::pair<SharedText, SharedText>> values;
};

} // namespace animation

class AnimationEffect : public PlatformObject {
public:
    explicit AnimationEffect(animation::EffectTiming timing) : m_timing(std::move(timing)) {}
    void trace(Tracer& t) const override;
    void dispose() override;

    /// The timing as specified: `duration` "auto" kept, `easing` as its canonical text.
    Value getTiming(Cx* ctx);
    /// getTiming's members ("auto" duration as 0, "auto" fill as "none") and the computed ones at the animation's
    /// current time (null members without an animation).
    Value getComputedTiming(Cx* ctx);
    /// Merges the given members; a member that does not convert leaves the timing as it was.
    void updateTiming(Cx* ctx, const idl::OptionalEffectTiming& timing);

    const animation::EffectTiming& timing() const { return m_timing; }
    /// The animation the effect is associated with. Held (traced, like the animation's hold on the effect), so a script
    /// that keeps the effect and drops the animation never leaves this dangling.
    Animation* animation() const { return m_animation; }
    void setAnimation(Cx* ctx, Animation* animation);

protected:
    /// The effect's local time: its animation's current time, nullopt without one.
    std::optional<double> localTime() const;
    /// The animation plays forwards (its playback rate is not negative), or there is none.
    bool playingForwards() const;

    animation::EffectTiming m_timing;
    Held m_animationObject;
    Animation* m_animation = nullptr;
};

class KeyframeEffect final : public AnimationEffect {
public:
    KeyframeEffect(MemoryAccount& memory, animation::EffectTiming timing) : AnimationEffect(std::move(timing)), m_keyframes(Allocator<animation::Keyframe>(memory)) {}
    /// `new KeyframeEffect(target, keyframes, options)`, or `new KeyframeEffect(source)` when `target` is a
    /// KeyframeEffect and `keyframes` is absent (Level 1's two constructors, resolved here: the generator has no
    /// overloads).
    static Ref<KeyframeEffect> construct(Cx* ctx, Value target, std::optional<Value> keyframes,
                                         std::variant<Unrestricted, idl::KeyframeEffectOptions> options);
    void trace(Tracer& t) const override;
    void dispose() override;

    Element* target(Cx* ctx) const;
    void setTarget(Cx* ctx, OrNull<Element> target);
    std::optional<String> pseudoElement(Cx* ctx) const;
    void setPseudoElement(Cx* ctx, std::optional<String> pseudoElement);
    String composite(Cx* ctx) const;
    void setComposite(Cx* ctx, String composite);
    String iterationComposite(Cx* ctx) const;
    void setIterationComposite(Cx* ctx, String iterationComposite);
    std::vector<Object> getKeyframes(Cx* ctx);
    void setKeyframes(Cx* ctx, std::optional<Object> keyframes);

    /// A CSS animation's or transition's effect (V5f plan, Tasks 4 and 5): `frames` and `timing` as the style-change
    /// step made them, on `target`.
    static Ref<KeyframeEffect> makeForCSS(Cx* ctx, Element& target, Vector<animation::Keyframe> frames, animation::EffectTiming timing);
    /// The style changed them: the target is sampled again and the animation updated.
    void setForCSS(Cx* ctx, Vector<animation::Keyframe> frames, animation::EffectTiming timing);

    Element* targetElement() const;
    const Vector<animation::Keyframe>& keyframes() const { return m_keyframes; }
    animation::Composite compositeOperation() const { return m_composite; }
    bool accumulatesIterations() const { return m_accumulate; }
    /// A pseudo-element target, which renders nothing (Global Constraints).
    bool targetsPseudoElement() const { return m_pseudoElement != nullptr; }
    /// The pseudo-element as stored (`::before`), empty for the element itself; valid while the effect keeps it.
    std::string_view pseudoElementText() const { return m_pseudoElement ? std::string_view(*m_pseudoElement) : std::string_view(); }

private:
    /// What the effect renders changed: its target is sampled again at the next flush and its animation updated.
    void changed(Cx* ctx);

    Held m_target;
    Vector<animation::Keyframe> m_keyframes;
    animation::Composite m_composite = animation::Composite::Replace;
    bool m_accumulate = false;
    SharedText m_pseudoElement;
};

} // namespace wr
