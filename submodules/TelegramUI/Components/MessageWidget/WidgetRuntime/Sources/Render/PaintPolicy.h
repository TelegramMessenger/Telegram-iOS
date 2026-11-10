// widget-sandbox v0.6.0's heavy boxes (docs/decisions.md, "Heavy boxes: 16, of them 2 with backdrop-filter"): a port
// of packages/core/src/shared/paint-policy.ts, line for line, checked against its fixture
// (third-party/widget-sandbox/fixtures/paint-policy.json, PaintPolicyTests). Upstream has no C++ copy: every renderer
// counts on its own computed style, and a client's renderer implements this rule. Pure and side-effect free; the
// renderer's ledger (PaintLedger) feeds a Counter.
//
// A box is heavy when its computed style has a box-shadow layer with a blur radius above 0, a filter, a backdrop-filter
// or opacity below 1 (but the opacity of a `<button>` that is disabled or pressed: its own dimming), or while a running
// animation changes filter, backdrop-filter or opacity, or box-shadow through a blurred layer. At most kHeavyBoxes at
// once, of them at most kBackdropBoxes with backdrop-filter; past either the widget stops.
#pragma once

#include <algorithm>
#include <functional>
#include <map>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace wr::paint {

/// Heavy boxes a widget may have at once.
inline constexpr int kHeavyBoxes = 16;
/// Of them, boxes with backdrop-filter.
inline constexpr int kBackdropBoxes = 2;

enum class LimitCode : uint8_t { Paint, Backdrop };

/// "paint-limit" / "backdrop-limit": the diagnostic, and the code of a renderer's report.
std::string_view codeName(LimitCode code);
std::optional<LimitCode> codeNamed(std::string_view name);

/// The computed values a box is judged by (CSS serialisation; empty is the initial value).
struct Style {
    std::string display;
    /// ::before / ::after only: its `content`.
    std::string content;
    std::string boxShadow;
    std::string filter;
    std::string backdropFilter;
    std::string opacity;
    /// A `<button>` with the disabled attribute, or held down (:active): its opacity is its own dimming. Ignored for a
    /// pseudo-element.
    enum class Button : uint8_t { None, Disabled, Pressed } button = Button::None;
};

/// What one box adds: to the heavy count, and to the backdrop-filter count.
struct BoxPaint {
    bool heavy = false;
    bool backdrop = false;
    bool operator==(const BoxPaint&) const = default;
};

struct Verdict {
    LimitCode code;
    int count;
    bool operator==(const Verdict&) const = default;
};

/// Rule 1: whether a computed box-shadow has a layer with a blur radius above 0 (one of unknown size, a math function,
/// counts as blurred).
bool boxShadowBlurred(std::string_view value);
/// The layers of a box-shadow without the blurred ones ("none" when nothing is left): what a stopped widget keeps.
std::string boxShadowWithoutBlur(std::string_view value);
/// `display: none` on an element: neither it nor anything under it builds a box.
bool hidesSubtree(std::string_view display);

/// The box an element (or, with `pseudo`, its ::before / ::after) builds and what it adds, from its computed values;
/// nullopt when it builds none. Rules 1–4; a running animation (rule 5) is Counter's.
std::optional<BoxPaint> boxPaint(const Style& style, bool pseudo);

/// One keyframe as getKeyframes() gives it: its offset (computedOffset when the offset is implicit) and its properties,
/// CSS or camelCase names (a vendor prefix dropped), a value that is not a string being nullopt.
struct KeyframeValue {
    std::string property;
    std::optional<std::string> value;
};
struct Keyframe {
    std::optional<double> offset;
    std::vector<KeyframeValue> values;
};

/// Rule 5: what an animation with these keyframes adds to its box while it runs; nullopt when it changes none of filter,
/// backdrop-filter and opacity, and box-shadow only between layers without blur (every keyframe from offset 0 to 1 sets
/// it, none blurred).
std::optional<BoxPaint> animationPaint(const std::vector<Keyframe>& keyframes);

/// The reason a host stops the widget with, the same on every platform.
std::string limitMessage(LimitCode code, int count);

/// A renderer's limit report as the host takes it: a known code and a whole count from 0; nullopt otherwise.
std::optional<Verdict> checkReport(std::string_view code, std::optional<double> count);

/// The renderer's ledger of heavy boxes, by any key it gives a box (an element, and each of its pseudo-elements, a key
/// of its own): it keeps the two counts current as boxes change and animations start and end, and gives the verdict
/// before a frame is drawn. The first verdict sticks.
template <class Key, class Hash = std::hash<Key>>
class Counter {
public:
    int heavy() const { return m_heavy; }
    int backdrop() const { return m_backdrop; }
    int peakHeavy() const { return m_peakHeavy; }
    int peakBackdrop() const { return m_peakBackdrop; }

    /// The box's computed values (boxPaint), or nullopt: it builds no box now; its animations stay.
    void setBox(const Key& key, std::optional<BoxPaint> paint) {
        if (!paint && !m_boxes.contains(key)) {
            return;
        }
        this->update(key, [&](Box& box) { box.paint = paint; });
    }

    /// The box is not rendered (display: none on it or an ancestor), or its node left the document: its CSS animations
    /// are cancelled with it.
    void removeBox(const Key& key) {
        if (m_boxes.contains(key)) {
            this->update(key, [](Box& box) {
                box.paint.reset();
                box.animations.clear();
            });
        }
    }

    /// An animation of rule 5 started on the box; `id` tells it from the box's others.
    void startAnimation(const Key& key, const std::string& id, BoxPaint paint) {
        this->update(key, [&](Box& box) {
            Animation& animation = box.animations[id];
            animation.running++;
            animation.backdrop = animation.backdrop || paint.backdrop;
        });
    }

    /// That animation ended or was cancelled (an end without a start changes nothing).
    void endAnimation(const Key& key, const std::string& id) {
        auto found = m_boxes.find(key);
        if (found == m_boxes.end() || !found->second.animations.contains(id)) {
            return;
        }
        this->update(key, [&](Box& box) {
            auto animation = box.animations.find(id);
            if (--animation->second.running <= 0) {
                box.animations.erase(animation);
            }
        });
    }

    bool animating(const Key& key, const std::string& id) const {
        auto found = m_boxes.find(key);
        return found != m_boxes.end() && found->second.animations.contains(id);
    }

    /// The keys that hold a box or an animation now.
    template <class F>
    void forEachKey(F&& f) const {
        for (const auto& [key, box] : m_boxes) {
            f(key);
        }
    }

    /// The verdict before a frame is drawn: nullopt while both counts are within their limits; the first time one is
    /// past, paint-limit with the heavy count (checked first) or backdrop-limit with the backdrop count, and the same
    /// verdict from then on.
    std::optional<Verdict> check() {
        if (!m_stopped) {
            if (m_heavy > kHeavyBoxes) {
                m_stopped = Verdict{LimitCode::Paint, m_heavy};
            } else if (m_backdrop > kBackdropBoxes) {
                m_stopped = Verdict{LimitCode::Backdrop, m_backdrop};
            }
        }
        return m_stopped;
    }

private:
    struct Animation {
        int running = 0;
        bool backdrop = false;
    };
    struct Box {
        std::optional<BoxPaint> paint;
        std::map<std::string, Animation> animations;
    };

    static BoxPaint contribution(const Box* box) {
        if (!box || !box->paint) {
            return {};
        }
        BoxPaint out = *box->paint;
        for (const auto& [id, animation] : box->animations) {
            out.heavy = true;
            out.backdrop = out.backdrop || animation.backdrop;
        }
        return out;
    }

    template <class F>
    void update(const Key& key, F&& change) {
        auto found = m_boxes.find(key);
        const BoxPaint before = contribution(found == m_boxes.end() ? nullptr : &found->second);
        if (found == m_boxes.end()) {
            found = m_boxes.emplace(key, Box{}).first;
        }
        change(found->second);
        const BoxPaint after = contribution(&found->second);
        m_heavy += int(after.heavy) - int(before.heavy);
        m_backdrop += int(after.backdrop) - int(before.backdrop);
        if (!found->second.paint && found->second.animations.empty()) {
            m_boxes.erase(found);
        }
        m_peakHeavy = std::max(m_peakHeavy, m_heavy);
        m_peakBackdrop = std::max(m_peakBackdrop, m_backdrop);
    }

    std::unordered_map<Key, Box, Hash> m_boxes;
    int m_heavy = 0;
    int m_backdrop = 0;
    int m_peakHeavy = 0;
    int m_peakBackdrop = 0;
    std::optional<Verdict> m_stopped;
};

} // namespace wr::paint
