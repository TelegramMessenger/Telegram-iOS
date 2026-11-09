#include "Sources/Render/PaintLedger.h"

#include "Sources/DOM/DOM.h"

namespace wr {

void PaintLedger::forget(const Node& node, const std::function<void(const std::function<void(const Node&)>&)>& eachInSubtree) {
    eachInSubtree([&](const Node& n) {
        for (PseudoElement pseudo : {PseudoElement::None, PseudoElement::Before, PseudoElement::After}) {
            m_counter.removeBox(PaintBoxKey{&n, pseudo});
        }
        if (n.isElement()) {
            const Element* element = static_cast<const Element*>(&n);
            m_changed.erase(element);
            m_self.erase(element);
            std::erase_if(m_scriptedCounted, [&](const auto& entry) { return entry.second == element; });
        }
    });
}

void PaintLedger::animationStarted(const Element& element, const std::string& id, paint::BoxPaint paint) {
    // The caller passes only an element in the document (removal purges the ledger of it).
    m_counter.startAnimation(PaintBoxKey{static_cast<const Node*>(&element), PseudoElement::None}, id, paint);
    m_animationsChanged = true;
}

void PaintLedger::animationEnded(const Element& element, const std::string& id) {
    const PaintBoxKey key{static_cast<const Node*>(&element), PseudoElement::None};
    if (!m_counter.animating(key, id)) {
        return;
    }
    m_counter.endAnimation(key, id);
    // Its values were last read while the animation applied: read again.
    m_self.insert(&element);
    m_animationsChanged = true;
}

} // namespace wr
