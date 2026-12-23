// The runtime's strings and atoms on QuickJS (Sources/Engine/String.h, Atom.h). QuickJS's heap is the runtime's account,
// so a String made from a QuickJS string views its characters (String::borrow, fork change 5 reads them in place) and
// holds a counted reference to it: a string script and the DOM share is one QuickJS string, as before the engine layer.
// A String C++ made is copied into a new QuickJS string the first time it crosses, which it then keeps as its twin.
#include "Sources/Engine/QuickJS/QuickJSValues.h"

#include <algorithm>

#include "Sources/Support/Errors.h"

namespace wr {

String qjs::stringFromJS(Cx* ctx, JSValueConst v) {
    return adoptString(ctx, checked(ctx, JS_ToString(raw(ctx), v)));
}

String qjs::adoptString(Cx* ctx, JSValue v) {
    Value owned = adopt(ctx, v);
    Value flat = adopt(ctx, checked(ctx, JS_FlattenString(raw(ctx), raw(owned))));
    StringView view;
    stringView(raw(flat), &view);
    return String::borrow(memoryOf(ctx), ctx->heap(), bits(raw(flat)), view);
}

String qjs::stringPrefixFromJS(Cx* ctx, JSValueConst v, size_t maxUnits) {
    Value owned = adopt(ctx, checked(ctx, JS_ToString(raw(ctx), v)));
    // A rope is flattened whole, as every conversion of one is (QuickJS's own cost, counted by its allocator).
    Value flat = adopt(ctx, checked(ctx, JS_FlattenString(raw(ctx), raw(owned))));
    StringView view;
    stringView(raw(flat), &view);
    if (view.length <= maxUnits) {
        return String::borrow(memoryOf(ctx), ctx->heap(), bits(raw(flat)), view);
    }
    view.length = uint32_t(maxUnits);
    return String::fromView(memoryOf(ctx), view);
}

String qjs::stringFromAtom(Cx* ctx, JSAtom atom) {
    return adoptString(ctx, checked(ctx, JS_AtomToString(raw(ctx), atom)));
}

JSValue qjs::stringToJS(const String& self, Cx* ctx) {
    if (const ValueBits* twin = self.engineTwin(ctx->heap())) {
        return JS_DupValue(raw(ctx), value(*twin));
    }
    JSValue made = makeJSString(self, ctx);
    if (!JS_IsException(made)) {
        self.setEngineTwin(ctx->heap(), bits(made));
    }
    return made;
}

JSValue qjs::makeJSString(const String& self, Cx* ctx) {
    const StringView v = self.view();
    if (v.utf16) {
        return JS_NewStringUTF16(raw(ctx), v.utf16, v.length);
    }
    // QuickJS makes an 8-bit string from UTF-8 whose code points all fit a byte: ASCII as it is, the rest re-encoded.
    bool ascii = true;
    for (uint32_t i = 0; i < v.length && ascii; i++) {
        ascii = v.latin1[i] < 0x80;
    }
    if (ascii) {
        return JS_NewStringLen(raw(ctx), reinterpret_cast<const char*>(v.latin1), v.length);
    }
    std::string utf8;
    utf8.reserve(size_t(v.length) * 2);
    for (uint32_t i = 0; i < v.length; i++) {
        const uint8_t c = v.latin1[i];
        if (c < 0x80) {
            utf8 += char(c);
        } else {
            utf8 += char(0xC0 | (c >> 6));
            utf8 += char(0x80 | (c & 0x3F));
        }
    }
    return JS_NewStringLen(raw(ctx), utf8.data(), utf8.size());
}


} // namespace wr
