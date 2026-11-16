#pragma once

#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include <cstdint>
#include <functional>
#include <string>
#include <string_view>
#include <unordered_set>
#include <vector>

#include "Sources/DOM/Element.h"
#include "Sources/Support/Allocator.h"
#include "Sources/Render/ComputedStyle.h"

namespace wr {

/// CSSOM's CSSStyleDeclaration for an element's inline style (`element.style`). Its declarations are the element's
/// `style` attribute, parsed on every access, so they always agree with it whoever changed it; every change writes
/// the attribute back serialized (CSSOM "update style attribute for"), which the render tree restyles from as for any
/// attribute change. Values are kept as their text (trimmed, comments dropped): there is no CSS value parser here, so
/// a shorthand is not expanded into its longhands, nor a value normalized (IDL/README.md). A name is supported when it
/// is a custom property (`--*`) or in IDL/css-properties.txt.
class CSSStyleDeclaration : public PlatformObject {
public:
    struct Declaration {
        std::string name;
        std::string value;
        bool important = false;
    };

    CSSStyleDeclaration(Cx* ctx, Element& element)
        : m_element(&element), m_opsCounted(0, std::hash<uint64_t>(), std::equal_to<uint64_t>(), JSAllocator<uint64_t>(JS_GetRuntime(wr::qjs::raw(ctx)))) {
        m_elementRef.value = JS_DupValue(wr::qjs::raw(ctx), element.object());
    }
    /// getComputedStyle's declaration (V3 plan, Task 4): read-only (every write throws NoModificationAllowedError, its
    /// cssText is ""), its values those litehtml computed for the element or its `pseudo`-element, read after a layout
    /// query's flush at every access (Render/ComputedStyle.h). An element that is not rendered has none.
    struct Computed {
        PseudoElement pseudo = PseudoElement::None;
    };
    CSSStyleDeclaration(Cx* ctx, Element& element, Computed computed) : CSSStyleDeclaration(ctx, element) {
        m_computed = true;
        m_pseudo = computed.pseudo;
    }

    // CSSStyleDeclaration
    String cssText(Cx* ctx);
    void setCssText(Cx* ctx, LegacyNullToEmptyString text);
    uint32_t length(Cx* ctx);
    String item(Cx* ctx, uint32_t index);
    String getPropertyValue(Cx* ctx, String property);
    String getPropertyPriority(Cx* ctx, String property);
    void setProperty(Cx* ctx, String property, LegacyNullToEmptyString value, LegacyNullToEmptyString priority);
    String removeProperty(Cx* ctx, String property);
    String cssFloat(Cx* ctx);
    void setCssFloat(Cx* ctx, LegacyNullToEmptyString value);
    // CSSStyleProperties' attributes ([CSSProperty]), by the property's name.
    String propertyValue(Cx* ctx, JSAtom property);
    void setPropertyValue(Cx* ctx, JSAtom property, LegacyNullToEmptyString value);
    // The IndexedExotic contract.
    JSValue indexedValue(Cx* ctx, uint32_t index);

    void trace(Tracer& t) const override { m_elementRef.mark(t); }
    void dispose() override {
        [[maybe_unused]] JSRuntime* rt = qjs::rawRuntime(heap());
        m_elementRef.clear(*this);
        OpsCounted(0, std::hash<uint64_t>(), std::equal_to<uint64_t>(), JSAllocator<uint64_t>(rt)).swap(m_opsCounted);
    }

    /// CSS Syntax's declaration list for a style attribute: `name: value` up to each `;` outside strings, comments and
    /// brackets, `!important` read off the end, comments dropped. Kept: supported names (lower-cased but for custom
    /// properties) with a non-empty value and no other top-level `!`; of two declarations of one name, the later, at
    /// its place, unless only the earlier is important.
    static std::vector<Declaration> parse(Cx* ctx, std::string_view text);
    /// CSSOM's "serialize a CSS declaration block": `name: value;` (` !important` before the `;`), space-separated.
    static std::string serialize(Cx* ctx, const std::vector<Declaration>& declarations);
    /// Whether `name` (already lower-cased unless custom) is a custom property or in IDL/css-properties.txt.
    static bool isSupported(std::string_view name);

private:
    std::vector<Declaration> declarations(Cx* ctx);
    /// Writes the style attribute; `quietly`: its change counts no operation (the property's own count stands for it).
    void write(Cx* ctx, const std::vector<Declaration>& declarations, bool quietly = false);
    /// limit.batch (widget-sandbox v0.3.0): a property set or removed through the CSSOM is one operation per batch, as
    /// upstream's shim sends a `style` operation per changed property (capture.ts), once the element was inserted in an
    /// earlier batch (Node::countsChange).
    void countPropertyChange(Cx* ctx, const std::string& name);
    /// Whether the element's style attribute was there before the current batch: upstream's shim sends a new one whole,
    /// as one change of the attribute, and the properties of one it sent before one by one.
    bool styleSentBefore(Cx* ctx);
    /// CSSOM's "set a CSS declaration" on the block: in place when the property is there, appended otherwise.
    void set(Cx* ctx, std::string name, const String& value, bool important);
    std::string remove(Cx* ctx, const std::string& name);

    /// A computed value, or nullopt when the element is not rendered.
    std::optional<std::string> computedValue(Cx* ctx, const std::string& name);

    Element* m_element;
    Held m_elementRef;
    bool m_computed = false;
    PseudoElement m_pseudo = PseudoElement::None;
    /// The batch m_opsCounted is for, and the hashes of the property names counted in it: on the JS heap, so the
    /// widget's memory cap bounds them; cleared when a later batch counts.
    using OpsCounted = std::unordered_set<uint64_t, std::hash<uint64_t>, std::equal_to<uint64_t>, JSAllocator<uint64_t>>;
    uint64_t m_opsBatch = 0;
    OpsCounted m_opsCounted;
};

} // namespace wr
