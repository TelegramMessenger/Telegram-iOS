#include "Sources/Host/CSSNamespace.h"

#include "Sources/Host/CSSSupports.h"
#include "Sources/Host/Encoding.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/Errors.h"

namespace wr {

namespace {

void appendHexEscape(Text16& out, uint32_t c) {
    const char* const digits = "0123456789abcdef";
    char hex[8];
    int n = 0;
    do {
        hex[n++] = digits[c & 0xF];
        c >>= 4;
    } while (c);
    out.push_back(u'\\');
    while (n) {
        out.push_back(char16_t(hex[--n]));
    }
    out.push_back(u' ');
}

/// CSSOM §2.1 "serialize an identifier", over UTF-16 units (a unit of a surrogate pair, or a lone one, is >= U+0080 and
/// stays as it is, which is what the code point rule gives).
Local escapeIdentifier(Cx* ctx, const String& ident) {
    const uint32_t length = ident.length();
    Text16 out{Allocator<char16_t>(ctx)};
    out.reserve(length);
    const char16_t first = length ? ident.at(0) : 0;
    for (uint32_t i = 0; i < length; i++) {
        const char16_t c = ident.at(i);
        const bool digit = c >= u'0' && c <= u'9';
        if (c == 0) {
            out.push_back(0xFFFD);
        } else if ((c >= 0x01 && c <= 0x1F) || c == 0x7F || (i == 0 && digit) || (i == 1 && digit && first == u'-')) {
            appendHexEscape(out, c);
        } else if (i == 0 && c == u'-' && length == 1) {
            out.push_back(u'\\');
            out.push_back(c);
        } else if (c >= 0x80 || c == u'-' || c == u'_' || digit || (c >= u'A' && c <= u'Z') || (c >= u'a' && c <= u'z')) {
            out.push_back(c);
        } else {
            out.push_back(u'\\');
            out.push_back(c);
        }
    }
    return ctx->string(String::fromUTF16(ctx, out.data(), out.size()));
}

Local escape(Cx* ctx, const Local&, std::span<const Local> args, int) {
    if (args.empty()) {
        throw TypeError{"CSS.escape: 1 argument required, but only 0 present."};
    }
    return escapeIdentifier(ctx, ctx->toString(args[0]));
}

/// WebIDL's overloads by argument count: supports(conditionText), supports(property, value).
Local supports(Cx* ctx, const Local&, std::span<const Local> args, int) {
    if (args.empty()) {
        throw TypeError{"CSS.supports: 1 argument required, but only 0 present."};
    }
    if (args.size() == 1) {
        return ctx->boolean(css::supportsCondition(ctx, ctx->toString(args[0])));
    }
    const String property = ctx->toString(args[0]);
    const String value = ctx->toString(args[1]);
    return ctx->boolean(css::supportsDeclarationText(ctx, property, value));
}

Local makeCSS(Cx* ctx) {
    const Local css = ctx->newObject();
    ctx->defineData(css, "escape", ctx->newFunction(escape, "escape", 1), Writable | Enumerable | Configurable);
    ctx->defineData(css, "supports", ctx->newFunction(supports, "supports", 1), Writable | Enumerable | Configurable);
    ctx->defineToStringTag(css, "CSS");
    return css;
}

} // namespace

void installCSSNamespace(Cx* ctx) {
    ctx->defineLazyGlobal("CSS", [](Cx* ctx, uintptr_t) -> Local { return makeCSS(ctx); });
}

} // namespace wr
