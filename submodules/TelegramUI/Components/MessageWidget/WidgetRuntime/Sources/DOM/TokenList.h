#pragma once

#include "Sources/Engine/Cx.h"
#include <vector>

#include "Sources/DOM/Element.h"

namespace wr {

/// DOMTokenList over one of an element's null-namespace attributes (`class` for classList). The token set is parsed
/// from the attribute's value and kept while the attribute holds that same value: the list keeps a reference to the
/// value it parsed, so a later value cannot reuse its address. The list's own writes keep the set they wrote rather
/// than parse it back.
class DOMTokenList : public PlatformObject {
public:
    /// `attribute` is borrowed.
    DOMTokenList(Cx* ctx, Element& element, AtomId attribute);
    uint32_t length(Cx* ctx) { return uint32_t(this->tokens(ctx).size()); }
    std::optional<String> item(Cx* ctx, uint32_t index);
    /// For IndexedExotic: `index` is below length().
    Value indexedValue(Cx* ctx, uint32_t index) { return this->tokens(ctx)[index].get(ctx); }
    bool contains(Cx* ctx, String token);
    void add(Cx* ctx, std::vector<String> tokens);
    void remove(Cx* ctx, std::vector<String> tokens);
    bool toggle(Cx* ctx, String token, std::optional<bool> force);
    bool replace(Cx* ctx, String token, String newToken);
    bool supports(Cx* ctx, String token);
    String value(Cx* ctx);
    void setValue(Cx* ctx, String value);
    void trace(Tracer& t) const override { m_elementRef.mark(t); }
    void dispose() override;

private:
    /// The token set of the attribute's current value.
    const Vector<Held>& tokens(Cx* ctx);
    void parse(Cx* ctx, const String& value);
    void clearTokens();
    /// The token set as Strings, to edit.
    Vector<String> copyOfTokens(Cx* ctx);
    /// The DOM's "update steps": the attribute becomes `set` serialized, and `set` the token set of that value.
    void update(Cx* ctx, const Vector<String>& set);

    Element* m_element;
    Held m_elementRef;
    Atom m_attribute;
    /// The value the tokens were parsed from (nullopt for no attribute), while m_parsed: the attribute's own String, so
    /// the same stored value shares its buffer.
    std::optional<String> m_parsedFrom;
    bool m_parsed = false;
    Vector<Held> m_tokens;
};

} // namespace wr
