#include "Sources/Render/PaintPolicy.h"

#include <cmath>
#include <cstdlib>
#include <limits>

namespace wr::paint {

namespace {

bool isSpace(char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f' || c == '\v';
}

char lower(char c) {
    return c >= 'A' && c <= 'Z' ? char(c - 'A' + 'a') : c;
}

std::string_view trimmed(std::string_view text) {
    while (!text.empty() && isSpace(text.front())) {
        text.remove_prefix(1);
    }
    while (!text.empty() && isSpace(text.back())) {
        text.remove_suffix(1);
    }
    return text;
}

/// `word`: trimmed and lower-cased.
std::string word(std::string_view value) {
    std::string out(trimmed(value));
    for (char& c : out) {
        c = lower(c);
    }
    return out;
}

bool isNone(std::string_view value) {
    const std::string w = word(value);
    return w.empty() || w == "none";
}

/// The comma-separated layers of a list value, commas inside parentheses kept; trimmed, empty ones left out.
std::vector<std::string_view> layers(std::string_view value) {
    std::vector<std::string_view> out;
    int depth = 0;
    size_t from = 0;
    auto push = [&](size_t to) {
        const std::string_view layer = trimmed(value.substr(from, to - from));
        if (!layer.empty()) {
            out.push_back(layer);
        }
    };
    for (size_t i = 0; i < value.size(); i++) {
        const char c = value[i];
        if (c == '(') {
            depth++;
        } else if (c == ')') {
            depth = std::max(0, depth - 1);
        } else if (c == ',' && depth == 0) {
            push(i);
            from = i + 1;
        }
    }
    push(value.size());
    return out;
}

bool isDigit(char c) {
    return c >= '0' && c <= '9';
}

/// JavaScript's parseFloat on `text`: the longest prefix (after whitespace) that is a decimal literal, or NaN.
double parseFloatJS(std::string_view text) {
    size_t i = 0;
    while (i < text.size() && isSpace(text[i])) {
        i++;
    }
    const size_t start = i;
    if (i < text.size() && (text[i] == '+' || text[i] == '-')) {
        i++;
    }
    if (text.substr(i, 8) == "Infinity") {
        return text[start] == '-' ? -std::numeric_limits<double>::infinity() : std::numeric_limits<double>::infinity();
    }
    const size_t digitsStart = i;
    while (i < text.size() && isDigit(text[i])) {
        i++;
    }
    bool digits = i > digitsStart;
    if (i < text.size() && text[i] == '.') {
        size_t j = i + 1;
        while (j < text.size() && isDigit(text[j])) {
            j++;
        }
        if (j > i + 1 || digits) {
            digits = digits || j > i + 1;
            i = j;
        }
    }
    if (!digits) {
        return std::numeric_limits<double>::quiet_NaN();
    }
    if (i < text.size() && (text[i] == 'e' || text[i] == 'E')) {
        size_t j = i + 1;
        if (j < text.size() && (text[j] == '+' || text[j] == '-')) {
            j++;
        }
        const size_t exponentStart = j;
        while (j < text.size() && isDigit(text[j])) {
            j++;
        }
        if (j > exponentStart) {
            i = j;
        }
    }
    return std::strtod(std::string(text.substr(start, i - start)).c_str(), nullptr);
}

/// `/^[+-]?(\d+\.?\d*|\.\d+)(e[+-]?\d+)?[a-z%]*$/i`
bool isLength(std::string_view token) {
    size_t i = 0;
    if (i < token.size() && (token[i] == '+' || token[i] == '-')) {
        i++;
    }
    if (i < token.size() && isDigit(token[i])) {
        while (i < token.size() && isDigit(token[i])) {
            i++;
        }
        if (i < token.size() && token[i] == '.') {
            i++;
            while (i < token.size() && isDigit(token[i])) {
                i++;
            }
        }
    } else if (i + 1 < token.size() && token[i] == '.' && isDigit(token[i + 1])) {
        i++;
        while (i < token.size() && isDigit(token[i])) {
            i++;
        }
    } else {
        return false;
    }
    if (i < token.size() && lower(token[i]) == 'e') {
        size_t j = i + 1;
        if (j < token.size() && (token[j] == '+' || token[j] == '-')) {
            j++;
        }
        if (j < token.size() && isDigit(token[j])) {
            while (j < token.size() && isDigit(token[j])) {
                j++;
            }
            i = j;
        }
    }
    for (; i < token.size(); i++) {
        const char c = lower(token[i]);
        if (!((c >= 'a' && c <= 'z') || c == '%')) {
            return false;
        }
    }
    return true;
}

/// `/^(calc|min|max|clamp)$/i`
bool isMathFunction(std::string_view token) {
    const std::string w = word(token);
    return w == "calc" || w == "min" || w == "max" || w == "clamp";
}

/// The lengths of one shadow layer in order (offset x, offset y, blur, spread); NaN for a math function's.
std::vector<double> layerLengths(std::string_view layer) {
    std::vector<double> out;
    size_t i = 0;
    while (i < layer.size()) {
        if (isSpace(layer[i])) {
            i++;
            continue;
        }
        size_t j = i;
        while (j < layer.size() && !isSpace(layer[j]) && layer[j] != '(') {
            j++;
        }
        const std::string_view token = layer.substr(i, j - i);
        if (j < layer.size() && layer[j] == '(') {
            // A function: a colour (rgb(), color-mix(), …) is skipped, a math one is a length of unknown size.
            int depth = 0;
            size_t k = j;
            for (; k < layer.size(); k++) {
                if (layer[k] == '(') {
                    depth++;
                } else if (layer[k] == ')' && --depth == 0) {
                    k++;
                    break;
                }
            }
            if (isMathFunction(token)) {
                out.push_back(std::numeric_limits<double>::quiet_NaN());
            }
            i = k;
            continue;
        }
        if (isLength(token)) {
            out.push_back(parseFloatJS(token));
        }
        i = j;
    }
    return out;
}

/// Whether a layer's blur radius (its third length) is above 0; one of unknown size counts as blurred.
bool layerBlurred(std::string_view layer) {
    const std::vector<double> lengths = layerLengths(layer);
    return lengths.size() >= 3 && !(lengths[2] <= 0);
}

/// Rule 4: opacity below 1 (a percentage is a share; a value that is no number is 1).
bool transparent(std::string_view value) {
    const std::string w = word(value);
    if (w.empty()) {
        return false;
    }
    const double n = !w.empty() && w.back() == '%' ? parseFloatJS(w) / 100 : parseFloatJS(w);
    return n < 1;
}

/// A property name as CSS writes it: camelCase to kebab, lower-cased, a vendor prefix dropped.
std::string cssName(std::string_view name) {
    std::string out;
    for (char c : name) {
        if (c >= 'A' && c <= 'Z') {
            out += '-';
            out += lower(c);
        } else {
            out += lower(c);
        }
    }
    for (std::string_view prefix : {std::string_view("-webkit-"), std::string_view("-moz-"), std::string_view("-ms-"), std::string_view("-o-")}) {
        if (out.starts_with(prefix)) {
            return out.substr(prefix.size());
        }
    }
    return out;
}

bool isKeyframeMember(std::string_view property) {
    const std::string w = word(property);
    return w == "offset" || w == "computedoffset" || w == "easing" || w == "composite";
}

} // namespace

std::string_view codeName(LimitCode code) {
    return code == LimitCode::Backdrop ? "backdrop-limit" : "paint-limit";
}

std::optional<LimitCode> codeNamed(std::string_view name) {
    if (name == "paint-limit") {
        return LimitCode::Paint;
    }
    if (name == "backdrop-limit") {
        return LimitCode::Backdrop;
    }
    return std::nullopt;
}

bool boxShadowBlurred(std::string_view value) {
    if (isNone(value)) {
        return false;
    }
    for (std::string_view layer : layers(value)) {
        if (layerBlurred(layer)) {
            return true;
        }
    }
    return false;
}

std::string boxShadowWithoutBlur(std::string_view value) {
    if (isNone(value)) {
        return "none";
    }
    std::string kept;
    for (std::string_view layer : layers(value)) {
        if (!layerBlurred(layer)) {
            kept += kept.empty() ? "" : ", ";
            kept += layer;
        }
    }
    return kept.empty() ? "none" : kept;
}

bool hidesSubtree(std::string_view display) {
    return word(display) == "none";
}

std::optional<BoxPaint> boxPaint(const Style& style, bool pseudo) {
    const std::string display = word(style.display);
    if (display == "none" || (!pseudo && display == "contents")) {
        return std::nullopt;
    }
    if (pseudo) {
        const std::string content = word(style.content);
        if (content.empty() || content == "none" || content == "normal") {
            return std::nullopt;
        }
    }
    const bool backdrop = !isNone(style.backdropFilter);
    const bool dimmedButton = !pseudo && (style.button == Style::Button::Disabled || style.button == Style::Button::Pressed);
    const bool heavy = backdrop || !isNone(style.filter) || (!dimmedButton && transparent(style.opacity)) ||
                       boxShadowBlurred(style.boxShadow);
    return BoxPaint{heavy, backdrop};
}

std::optional<BoxPaint> animationPaint(const std::vector<Keyframe>& keyframes) {
    bool heavy = false, backdrop = false, shadow = false, shadowBlurred = false, shadowFirst = false, shadowLast = false;
    for (const Keyframe& keyframe : keyframes) {
        for (const KeyframeValue& value : keyframe.values) {
            if (isKeyframeMember(value.property)) {
                continue;
            }
            const std::string name = cssName(value.property);
            if (name == "backdrop-filter") {
                heavy = backdrop = true;
            } else if (name == "filter" || name == "opacity") {
                heavy = true;
            } else if (name == "box-shadow") {
                shadow = true;
                if (!value.value || boxShadowBlurred(*value.value)) {
                    shadowBlurred = true;
                }
                if (keyframe.offset == 0.0) {
                    shadowFirst = true;
                }
                if (keyframe.offset == 1.0) {
                    shadowLast = true;
                }
            }
        }
    }
    if (shadow && (shadowBlurred || !shadowFirst || !shadowLast)) {
        heavy = true;
    }
    return heavy ? std::optional<BoxPaint>(BoxPaint{heavy, backdrop}) : std::nullopt;
}

std::string limitMessage(LimitCode code, int count) {
    return code == LimitCode::Backdrop
               ? "Paint limit exceeded: " + std::to_string(count) + " boxes with backdrop-filter (max " + std::to_string(kBackdropBoxes) + ")"
               : "Paint limit exceeded: " + std::to_string(count) + " boxes with shadows, filters or transparency (max " +
                     std::to_string(kHeavyBoxes) + ")";
}

std::optional<Verdict> checkReport(std::string_view code, std::optional<double> count) {
    const std::optional<LimitCode> known = codeNamed(code);
    if (!known || !count || !std::isfinite(*count) || *count < 0) {
        return std::nullopt;
    }
    return Verdict{*known, int(std::floor(std::min(*count, double(std::numeric_limits<int>::max()))))};
}

} // namespace wr::paint
