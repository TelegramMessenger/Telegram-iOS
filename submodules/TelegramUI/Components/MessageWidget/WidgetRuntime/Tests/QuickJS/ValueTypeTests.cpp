// The neutral value types on QuickJS (M1 plan Task 4): Value counts through the context's heap, an Atom is copied with
// no context, a String's view is the engine's characters in place, and none of them names a QuickJS type.
#include <type_traits>

#include "Generated/Bindings.h"
#include "Sources/Engine/Atom.h"
#include "Sources/Engine/QuickJS/QuickJSValues.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Runtime/Runtime.h"
#include "Tests/JSHarness.h"
#include "Tests/wr_test.h"

static_assert(sizeof(wr::Value) == sizeof(void*) + sizeof(wr::ValueBits), "a Value is a context and the engine's bits");
static_assert(std::is_copy_constructible_v<wr::Atom> && !std::is_constructible_v<wr::Atom, wr::Cx*>,
              "an Atom is copied without a context");

WR_TEST(testValueCopiesAreCounted) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    wr::Value copy;
    {
        wr::Local made = cx->newObject();
        cx->set(made, "tag", cx->number(7));
        copy = made;
    }
    cx->collectGarbage();
    CHECK(cx->toNumber(cx->get(copy, "tag")) == 7);
    wr::Value moved = std::move(copy);
    CHECK(copy.context() == nullptr);
    CHECK(cx->toNumber(cx->get(moved, "tag")) == 7);
}

WR_TEST(testAtomCopyNeedsNoContext) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Atom kept;
    {
        wr::Cx* cx = env.runtime().context();
        wr::Atom a = wr::Atom::fromUTF8(cx, "an-atom-made-here");
        kept = a;
        CHECK(kept == a && !kept.isNull());
    }
    wr::Atom again = kept;
    CHECK(again == kept);
    CHECK(env.runtime().context()->atomToString(again.id()).utf8() == "an-atom-made-here");
}

WR_TEST(testStringViewMatchesTheEngine) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.runtime().context();
    wr::String latin1 = wr::String::fromUTF8(cx, "plain");
    wr::StringView a = latin1.view();
    CHECK(a.latin1 && !a.utf16 && a.length == 5 && a.latin1[4] == 'n');
    const char16_t units[] = {u'一', u'x'};
    wr::String wide = wr::String::fromUTF16(cx, units, 2);
    wr::StringView b = wide.view();
    CHECK(!b.latin1 && b.utf16 && b.length == 2 && b.utf16[0] == 0x4e00 && b.utf16[1] == 'x');
    wr::StringView none = wr::String().view();
    CHECK(!none.latin1 && !none.utf16 && none.length == 0);
}
