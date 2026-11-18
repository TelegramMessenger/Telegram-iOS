// The runtime's own string storage (M1 Task 14, spec §6): a String's characters live in the runtime's memory account,
// latin1 or UTF-16 as the engine's were, shared by its copies, and independent of any engine value.
#include <string>

#include "Generated/Bindings.h"
#include "Sources/DOM/DOM.h"
#include "Sources/Engine/Atom.h"
#include "Sources/Engine/Memory.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Runtime/Host.h"
#include "Tests/DOMHarness.h"
#include "Tests/HostHarness.h"
#include "Tests/JSHarness.h"
#include "Tests/wr_test.h"

WR_TEST(stringIsChargedToTheAccount) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.ctx();
    wr::MemoryAccount& account = wr::memoryOf(cx);
    const size_t before = account.usedBytes();
    wr::String s = wr::String::fromUTF8(cx, std::string(10000, 'x'));
    CHECK(s.length() == 10000);
    CHECK(account.usedBytes() >= before + 10000);
}

WR_TEST(copiesShareStorage) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.ctx();
    wr::String a = wr::String::fromUTF8(cx, "shared text");
    const size_t afterOne = wr::memoryOf(cx).usedBytes();
    wr::String b = a;
    wr::String c;
    c = b;
    CHECK(a.view().latin1 == b.view().latin1 && b.view().latin1 == c.view().latin1);
    CHECK(wr::memoryOf(cx).usedBytes() == afterOne);
    CHECK(c.equalsASCII("shared text"));
}

WR_TEST(utf16OffsetsMatch) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.ctx();
    // "a😀b": the emoji is a surrogate pair, two UTF-16 units.
    wr::String s = wr::String::fromUTF8(cx, "a\xF0\x9F\x98\x80" "b");
    CHECK(s.length() == 4);
    CHECK(s.at(0) == u'a' && s.at(1) == 0xD83D && s.at(2) == 0xDE00 && s.at(3) == u'b');
    CHECK(s.substring(cx, 1, 3).utf8() == "\xF0\x9F\x98\x80");
    CHECK(s.substring(cx, 3, 4).equalsASCII("b"));
    // A lone surrogate survives a round trip through the engine.
    wr::String lone = cx->toString(cx->evaluate("'x\\uD800y'", "t.js", wr::ScriptKind::Classic));
    CHECK(lone.length() == 3 && lone.at(1) == 0xD800);
    cx->set(cx->globalObject(), "back", cx->string(lone));
    CHECK(env.eval("back === 'x\\uD800y'") == "true");
}

WR_TEST(outlivesItsJSValue) {
    wr_test::HostEnv env;
    wr::Cx* cx = env.ctx();
    env.eval("document.body.setAttribute('data-k', 'v'.repeat(3) + String(7)); 0");
    wr::Element* body = wr::DOMState::of(cx).document().body(cx);
    std::optional<wr::String> value = body->getAttribute(cx, wr::String::fromUTF8(cx, "data-k"));
    env.eval("document.body.removeAttribute('data-k'); 0");
    cx->collectGarbage();
    CHECK(value && value->equalsASCII("vvv7"));
}

// A conversion that keeps only a prefix copies only the prefix (spec §6 bounds the runtime's copies by what they keep).
// Under the strict 8 MiB heap, a 4 MiB string logged, described for an unhandled rejection, or in the default report
// must not stop the widget for memory: a loop of such calls is the CPU slice's to stop (MessageWidgetTests'
// LimitsTests.testLogLoopIsStoppedAtItsSlice).
WR_TEST(diagnosticsCopyOnlyWhatTheyKeep) {
    const size_t strictHeap = size_t(8) << 20;
    const std::string kept(wr::kMaxDiagnosticBytes, 'a');
    {
        wr_test::HostEnv env;
        env.runtime().setMemoryLimitForTesting(strictHeap);
        CHECK_EQ(env.eval("var s = 'a'.repeat(4 << 20); console.log(s); 'logged'"), std::string("logged"));
        CHECK(env.runtime().stopReason() == wr::StopReason::None);
        CHECK(env.host().hasLog(wr::LogLevel::Log, kept));
    }
    {
        wr_test::HostEnv env;
        env.runtime().setMemoryLimitForTesting(strictHeap);
        CHECK_EQ(env.eval("Promise.reject('a'.repeat(4 << 20)); 'rejected'"), std::string("rejected"));
        env.drain();
        CHECK(env.runtime().stopReason() == wr::StopReason::None);
        // JSC tracks no rejection, so it reports none (Tests/JSC/Expectations.md).
        if (env.ctx()->kind() == wr::EngineKind::QuickJS) {
            CHECK(env.host().diagnostics.size() == 1 && env.host().diagnostics[0].second == "Uncaught (in promise) " + kept);
        } else {
            CHECK(env.host().diagnostics.empty());
        }
    }
    {
        // The default report: no host extension.
        wr_test::TestHost host;
        wr_test::DOMEnv env(host);
        env.runtime().setMemoryLimitForTesting(strictHeap);
        bool aborted = false;
        try {
            CHECK(!env.runtime().runScript("throw 'a'.repeat(4 << 20)", "big.js", false));
        } catch (const wr::Aborted&) {
            aborted = true;
        }
        CHECK(!aborted);
        CHECK(env.runtime().stopReason() == wr::StopReason::None);
        CHECK(host.logs.size() == 1 && host.logs[0].second == "Uncaught " + kept);
    }
}

// A String made from a QuickJS string views that string's characters and holds a reference to it (String::borrow):
// it reads the same after script drops and rewrites its own copy and the freed memory is reused, and appending to the
// script's string never touches it (QuickJS appends in place only to a string nothing else references).
WR_TEST(aBorrowedStringOutlivesTheScriptsReferences) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* ctx = env.ctx();
    const wr::String shortHeld = ctx->toString(ctx->evaluate("globalThis.a = 'x'.repeat(8); a", "<value>", wr::ScriptKind::Classic));
    const wr::String longHeld = ctx->toString(ctx->evaluate("globalThis.b = 'ab'.repeat(5000); b", "<value>", wr::ScriptKind::Classic));
    env.eval("for (let i = 0; i < 100; i++) { a += 'y'; b += 'z'; } a = b = undefined; 1");
    ctx->collectGarbage();
    env.eval("globalThis.churn = []; for (let i = 0; i < 2000; i++) churn.push(String.fromCharCode(65 + i % 26).repeat(8 + i % 64)); 1");
    CHECK_EQ(shortHeld.utf8(), std::string(8, 'x'));
    std::string ab;
    for (int i = 0; i < 5000; i++) {
        ab += "ab";
    }
    CHECK_EQ(longHeld.utf8(), ab);
}
