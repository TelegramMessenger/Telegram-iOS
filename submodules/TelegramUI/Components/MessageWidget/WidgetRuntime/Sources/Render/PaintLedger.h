// widget-sandbox v0.6.0's heavy boxes in our renderer: what RenderTree counts with (paint::Counter, PaintPolicy.h) and
// what it has to count again. The count runs at the end of each flush that has work (RenderTree::countPaint), on the
// computed style: every box at the boot's build and after a change of the theme, width, safe area or reduced motion; else
// the subtrees of the elements the flush restyled (a patch's style change, a :hover or :active change) and the boxes
// whose rule-5 animation ended. An animation's start and end (CSS animations and transitions: their events, queued by
// AnimationState; a script animation while it runs: synced at each count) feed the counter directly. A frame that only
// moves animated values counts nothing (rule 5 holds those boxes already), as upstream's renderer counts "after each
// applied batch, when an animation of rule 5 starts or ends, and when the cascade changes without ops".
#pragma once

#include <cstdint>
#include <functional>
#include <map>
#include <string>
#include <unordered_set>

#include "Sources/Render/ComputedStyle.h"
#include "Sources/Render/PaintPolicy.h"

namespace wr {

class Element;
class Node;

struct PaintBoxKey {
    const Node* node = nullptr;
    PseudoElement pseudo = PseudoElement::None;
    bool operator==(const PaintBoxKey&) const = default;
};

struct PaintBoxKeyHash {
    size_t operator()(const PaintBoxKey& key) const { return std::hash<const Node*>{}(key.node) * 3 + size_t(key.pseudo); }
};

class PaintLedger {
public:
    /// Every box is counted again at the next count.
    void markAll() { m_all = true; }
    /// `element` and everything under it may have changed.
    void markChanged(const Element& element) { m_changed.insert(&element); }
    /// `element`'s own values may have changed (an animation of rule 5 ended: they were last read while it applied).
    void markSelf(const Element& element) { m_self.insert(&element); }
    /// Whether the next flush has to count.
    bool pending() const { return m_all || !m_changed.empty() || !m_self.empty() || m_animationsChanged; }

    /// `node` and its subtree left the document: their boxes and animations go, and nothing of theirs is counted again.
    void forget(const Node& node, const std::function<void(const std::function<void(const Node&)>&)>& eachInSubtree);

    /// An animation of rule 5 (its keyframes' paint::animationPaint) started on `element`; `id` names it ("a:" + name,
    /// "t:" + property, "w:" + sequence).
    void animationStarted(const Element& element, const std::string& id, paint::BoxPaint paint);
    void animationEnded(const Element& element, const std::string& id);

    paint::Counter<PaintBoxKey, PaintBoxKeyHash>& counter() { return m_counter; }
    /// The script animations counted now, by sequence, with their element.
    std::map<uint64_t, const Element*>& scripted() { return m_scriptedCounted; }

    /// Takes the work since the last count.
    bool takeAll() { return std::exchange(m_all, false); }
    std::unordered_set<const Element*> takeChanged() { return std::exchange(m_changed, {}); }
    std::unordered_set<const Element*> takeSelf() { return std::exchange(m_self, {}); }
    /// A count ran: the animations' starts and ends so far are in it.
    void counted() { m_animationsChanged = false; }

    /// Boxes whose values a count read (tests: an animation tick reads none).
    uint64_t boxesVisited() const { return m_visited; }
    void noteVisited() { m_visited++; }

private:
    paint::Counter<PaintBoxKey, PaintBoxKeyHash> m_counter;
    bool m_all = true;
    bool m_animationsChanged = false;
    std::unordered_set<const Element*> m_changed;
    std::unordered_set<const Element*> m_self;
    std::map<uint64_t, const Element*> m_scriptedCounted;
    uint64_t m_visited = 0;
};

} // namespace wr
