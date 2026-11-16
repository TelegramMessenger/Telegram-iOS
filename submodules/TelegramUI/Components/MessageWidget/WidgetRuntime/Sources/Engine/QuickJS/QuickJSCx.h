// The QuickJS backend's engine context, and the escape hatches for runtime code still written against QuickJS (the
// files listed in QuickJSAllowed.txt): each use goes when its file moves onto the engine layer.
#pragma once

#include "quickjs.h"
#include "Sources/Engine/Cx.h"

namespace wr {

class QuickJSCx final : public Cx {
public:
    QuickJSCx(Runtime& runtime, JSContext* ctx) : Cx(runtime), m_ctx(ctx) {}
    EngineKind kind() const override { return EngineKind::QuickJS; }
    JSContext* context() const { return m_ctx; }

private:
    JSContext* m_ctx;
};

namespace qjs {

/// The QuickJS context behind `cx`.
inline JSContext* raw(Cx* cx) { return static_cast<QuickJSCx*>(cx)->context(); }
/// The engine context of a QuickJS context a Runtime made: the context's opaque is its QuickJSCx.
inline Cx* cx(JSContext* ctx) { return static_cast<QuickJSCx*>(JS_GetContextOpaque(ctx)); }
inline JSRuntime* rawRuntime(Cx* cx) { return JS_GetRuntime(raw(cx)); }

} // namespace qjs
} // namespace wr
