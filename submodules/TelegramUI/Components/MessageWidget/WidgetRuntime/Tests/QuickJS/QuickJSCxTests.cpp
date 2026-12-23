// The QuickJS backend's engine context (the engine layer, M1 plan Task 2).
#include "Generated/Bindings.h"
#include "Sources/Engine/QuickJS/QuickJSCx.h"
#include "Sources/Runtime/Runtime.h"
#include "Tests/JSHarness.h"
#include "Tests/wr_test.h"

WR_TEST(testContextRoundTrips) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    JSContext* raw = wr::qjs::raw(cx);
    CHECK(raw != nullptr);
    CHECK(wr::qjs::cx(raw) == cx);
    CHECK(cx->kind() == wr::EngineKind::QuickJS);
    CHECK(&wr::Runtime::from(cx) == &env.runtime());
    CHECK(&wr::qjs::cx(raw)->runtime() == &env.runtime());
    CHECK(&cx->runtime() == &env.runtime());
}
