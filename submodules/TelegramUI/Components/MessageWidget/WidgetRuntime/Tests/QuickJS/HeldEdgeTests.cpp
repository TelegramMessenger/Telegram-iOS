// Payload edges, runtime roots and tracing behind the engine layer (M1 plan Task 3): a payload's JS references are
// edges its owner holds (Held, set and cleared with the owner) and reports to the engine's tracer; what the runtime
// itself holds is a root. Collections forced here with QuickJS's own call, so this file lives with the backend's tests.
#include <type_traits>

#include "Generated/Bindings.h"
#include "Sources/Engine/QuickJS/QuickJSHeap.h"
#include "Sources/Engine/QuickJS/QuickJSValues.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/PlatformObject.h"
#include "Tests/DOMHarness.h"
#include "Tests/wr_test.h"

static_assert(std::is_invocable_v<decltype(&wr::Held::clear), wr::Held&, wr::PlatformObject&>,
              "an edge is cleared by its owner");
static_assert(std::is_invocable_v<decltype(&wr::PlatformObject::trace), const wr::PlatformObject&, wr::Tracer&>,
              "a payload reports its edges to the engine's tracer");

WR_TEST(testCycleThroughHeldIsCollected) {
    wr_test::DOMEnv env;
    JSRuntime* rt = wr::qjs::rawRuntime(env.runtime().context());
    JS_RunGC(rt);
    size_t before = env.runtime().liveObjects();
    CHECK(env.eval("globalThis.keep = []; for (let i = 0; i < 500; i++) { const d = document.createElement('div');"
                   " const s = document.createElement('span'); d.appendChild(s);"
                   " s.addEventListener('x', () => d.tagName + s.tagName); keep.push(d); } 'made'") == "made");
    JS_RunGC(rt);
    CHECK(env.runtime().liveObjects() >= before + 1000);
    CHECK(env.eval("keep = null; 'dropped'") == "dropped");
    JS_RunGC(rt);
    JS_RunGC(rt);
    CHECK(env.runtime().liveObjects() <= before);
}

WR_TEST(testRootSurvivesCollection) {
    wr_test::DOMEnv env;
    CHECK(env.eval("globalThis.firstDiv = document.createElement('div').constructor; 'ok'") == "ok");
    JS_RunGC(wr::qjs::rawRuntime(env.runtime().context()));
    CHECK(env.eval("String(document.createElement('div').constructor === firstDiv && HTMLDivElement === firstDiv)") == "true");
}
