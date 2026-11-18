#include "Sources/DOM/TokenList.h"

#include "Sources/DOM/DOM.h"

namespace wr {

DOMTokenList::DOMTokenList(Cx* ctx, Element& element, AtomId attribute)
    : m_element(&element), m_tokens(Allocator<Held>(ctx)) {
    m_elementRef.set(*this, element.object(ctx));
    m_attribute = ctx->atom(attribute);
}

void DOMTokenList::clearTokens() {
    for (Held& t : m_tokens) {
        t.clear(*this);
    }
    m_tokens.clear();
}

void DOMTokenList::dispose() {
    m_elementRef.clear(*this);
    m_attribute = Atom();
    m_parsedFrom.reset();
    this->clearTokens();
}

static char16_t unitAt(const StringView& v, uint32_t i) {
    return v.latin1 ? char16_t(v.latin1[i]) : char16_t(v.utf16[i]);
}

/// Whether the string `token` is `v`'s code units [start, end).
static bool tokenIs(Cx* ctx, const Local& token, const StringView& v, uint32_t start, uint32_t end) {
    const String s = ctx->toString(token);
    const StringView t = s.view();
    if (t.length != end - start) {
        return false;
    }
    for (uint32_t i = 0; i < t.length; i++) {
        if (unitAt(t, i) != unitAt(v, start + i)) {
            return false;
        }
    }
    return true;
}

// The DOM's "ordered set parser": the tokens in order, each kept once. A token is cut out of the value only when it
// is new, so a value repeating one token does not allocate per repeat.
void DOMTokenList::parse(Cx* ctx, const String& value) {
    StringView v = value.view();
    // Every unit is read once by the scan.
    uint32_t i = 0;
    while (i < v.length) {
        while (i < v.length && isASCIIWhitespace(unitAt(v, i))) {
            i++;
        }
        uint32_t start = i;
        while (i < v.length && !isASCIIWhitespace(unitAt(v, i))) {
            i++;
        }
        if (i == start) {
            continue;
        }
        bool duplicate = false;
        for (const Held& t : m_tokens) {
            if (tokenIs(ctx, t.get(ctx), v, start, i)) {
                duplicate = true;
                break;
            }
        }
        if (!duplicate) {
            String token = value.substring(ctx, start, i);
            m_tokens.emplace_back();
            m_tokens.back().set(*this, ctx->string(token));
        }
    }
}

const Vector<Held>& DOMTokenList::tokens(Cx* ctx) {
    int i = m_element->findByNamespace(ctx, Namespace::None, kNullAtom, m_attribute.id());
    std::optional<String> current;
    if (i >= 0) {
        current = m_element->attributeAt(size_t(i)).value;
    }
    // The same stored value as last parsed (attribute values are replaced, never edited in place).
    const bool same = m_parsed && (!current ? !m_parsedFrom : m_parsedFrom && current->sharesBuffer(*m_parsedFrom));
    if (same) {
        return m_tokens;
    }
    // Not parsed until the parse below is complete: a parse the memory limit stops is redone on the next read.
    m_parsed = false;
    this->clearTokens();
    m_parsedFrom = current;
    if (current) {
        this->parse(ctx, *current);
    }
    m_parsed = true;
    return m_tokens;
}

std::optional<String> DOMTokenList::item(Cx* ctx, uint32_t index) {
    const Vector<Held>& t = this->tokens(ctx);
    if (index >= t.size()) {
        return std::nullopt;
    }
    return ctx->toString(t[index].get(ctx));
}

/// The DOM's "validation" of a token argument: SyntaxError when empty, InvalidCharacterError with ASCII whitespace.
static void checkNotEmpty(const String& token) {
    if (token.empty()) {
        throw DOMError{"SyntaxError", "The token is empty."};
    }
}

static void checkNoWhitespace(Cx* ctx, const String& token) {
    StringView v = token.view();
    for (uint32_t i = 0; i < v.length; i++) {
        if (isASCIIWhitespace(unitAt(v, i))) {
            throw DOMError{"InvalidCharacterError", "The token contains ASCII whitespace."};
        }
    }
}

static void validateToken(Cx* ctx, const String& token) {
    checkNotEmpty(token);
    checkNoWhitespace(ctx, token);
}

/// The index of `token` in `set`, or -1.
static int indexOf(Cx* ctx, const Vector<String>& set, const String& token) {
    for (size_t i = 0; i < set.size(); i++) {
        if (set[i].equals(ctx, token)) {
            return int(i);
        }
    }
    return -1;
}

Vector<String> DOMTokenList::copyOfTokens(Cx* ctx) {
    const Vector<Held>& tokens = this->tokens(ctx);
    Vector<String> set{Allocator<String>(ctx)};
    set.reserve(tokens.size());
    for (const Held& t : tokens) {
        set.push_back(ctx->toString(t.get(ctx)));
    }
    return set;
}

bool DOMTokenList::contains(Cx* ctx, String token) {
    const Vector<Held>& tokens = this->tokens(ctx);
    StringView v = token.view();
    for (const Held& t : tokens) {
        if (tokenIs(ctx, t.get(ctx), v, 0, v.length)) {
            return true;
        }
    }
    return false;
}

void DOMTokenList::update(Cx* ctx, const Vector<String>& set) {
    MemoryAccount& memory = memoryOf(ctx);
    // No attribute and an empty set leave it absent.
    if (set.empty() && !m_element->hasAttributeAtom(ctx, m_attribute.id())) {
        return;
    }
    // The ordered set serializer.
    Vector<char16_t> serialized{Allocator<char16_t>(memory)};
    for (size_t i = 0; i < set.size(); i++) {
        if (i) {
            serialized.push_back(u' ');
        }
        appendCodeUnits(serialized, set[i]);
    }
    String value = String::fromUTF16(ctx, serialized.data(), serialized.size());
    m_element->setAttributeValue(ctx, m_attribute.id(), value);
    // The attribute holds `value` itself (a reference to the same string), and its tokens are `set`: no other value
    // can match it, so the next read finds this set without parsing it back.
    Vector<Held> tokens{Allocator<Held>(memory)};
    tokens.reserve(set.size());
    m_parsed = false;
    for (const String& token : set) {
        tokens.emplace_back();
        tokens.back().set(*this, ctx->string(token));
    }
    this->clearTokens();
    m_tokens = std::move(tokens);
    m_parsedFrom = value;
    m_parsed = true;
}

void DOMTokenList::add(Cx* ctx, std::vector<String> tokens) {
    for (const String& token : tokens) {
        validateToken(ctx, token);
    }
    Vector<String> set = this->copyOfTokens(ctx);
    for (String& token : tokens) {
        if (indexOf(ctx, set, token) < 0) {
            set.push_back(std::move(token));
        }
    }
    this->update(ctx, set);
}

void DOMTokenList::remove(Cx* ctx, std::vector<String> tokens) {
    for (const String& token : tokens) {
        validateToken(ctx, token);
    }
    Vector<String> set = this->copyOfTokens(ctx);
    for (const String& token : tokens) {
        int i = indexOf(ctx, set, token);
        if (i >= 0) {
            set.erase(set.begin() + i);
        }
    }
    this->update(ctx, set);
}

bool DOMTokenList::toggle(Cx* ctx, String token, std::optional<bool> force) {
    validateToken(ctx, token);
    Vector<String> set = this->copyOfTokens(ctx);
    int i = indexOf(ctx, set, token);
    if (i >= 0) {
        if (!force || !*force) {
            set.erase(set.begin() + i);
            this->update(ctx, set);
            return false;
        }
        return true;
    }
    if (!force || *force) {
        set.push_back(token);
        this->update(ctx, set);
        return true;
    }
    return false;
}

bool DOMTokenList::replace(Cx* ctx, String token, String newToken) {
    checkNotEmpty(token);
    checkNotEmpty(newToken);
    checkNoWhitespace(ctx, token);
    checkNoWhitespace(ctx, newToken);
    Vector<String> set = this->copyOfTokens(ctx);
    if (indexOf(ctx, set, token) < 0) {
        return false;
    }
    // Infra's "replace" within an ordered set: the first instance of either becomes newToken, every other goes.
    Vector<String> replaced{Allocator<String>(ctx)};
    replaced.reserve(set.size());
    bool placed = false;
    for (String& t : set) {
        if (t.equals(ctx, token) || t.equals(ctx, newToken)) {
            if (!placed) {
                replaced.push_back(newToken);
                placed = true;
            }
        } else {
            replaced.push_back(std::move(t));
        }
    }
    this->update(ctx, replaced);
    return true;
}

bool DOMTokenList::supports(Cx*, String) {
    throw TypeError{"This attribute has no supported tokens."};
}

String DOMTokenList::value(Cx* ctx) {
    return m_element->attributeValue(ctx, m_attribute.id()).value_or(String());
}

void DOMTokenList::setValue(Cx* ctx, String value) {
    m_element->setAttributeValue(ctx, m_attribute.id(), value);
}

} // namespace wr
