// The runtime's own name table (M1 Task 15, spec §6): one per runtime, a counted entry per name, charged to the
// memory account; the engine keeps its own property key per name.
#include <new>
#include <string>
#include <vector>

#include "Generated/Bindings.h"
#include "Sources/Engine/Atom.h"
#include "Sources/Engine/AtomTable.h"
#include "Sources/Engine/Memory.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Runtime/Runtime.h"
#include "Tests/HostHarness.h"
#include "Tests/JSHarness.h"
#include "Tests/wr_test.h"

WR_TEST(sameNameSameId) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.ctx();
    wr::AtomTable& table = env.runtime().atoms();
    const size_t before = table.count();
    wr::Atom a = wr::Atom::fromUTF8(cx, "data-name");
    wr::Atom b = wr::Atom::fromString(cx, wr::String::fromUTF8(cx, "data-name"));
    wr::Atom c = wr::Atom::fromUTF8(cx, "data-other");
    CHECK(a.id() == b.id() && a.id() != c.id() && !a.isNull());
    CHECK(table.count() == before + 2);
    CHECK(cx->atomToString(a.id()).equalsASCII("data-name"));
    // A latin1 and a UTF-16 spelling of one name are one name.
    const char16_t units[] = {u'd', u'a', u't', u'a', u'-', u'n', u'a', u'm', u'e'};
    wr::Atom d = wr::Atom::fromString(cx, wr::String::fromUTF16(cx, units, 9));
    CHECK(d.id() == a.id());
    // A property read by name reaches the engine's own key.
    wr::Local o = cx->evaluate("({ 'data-name': 7 })", "t.js", wr::ScriptKind::Classic);
    CHECK(cx->toNumber(cx->get(o, a)) == 7);
}

WR_TEST(churnedNamesAreReleased) {
    wr_test::HostEnv env;
    wr::Cx* cx = env.ctx();
    wr::AtomTable& table = env.runtime().atoms();
    env.eval("for (let i = 0; i < 1000; i++) { document.body.setAttribute('w' + i, '1'); document.body.removeAttribute('w' + i); } 0");
    cx->collectGarbage();
    const size_t entries = table.count();
    const size_t bytes = wr::memoryOf(cx).usedBytes();
    env.eval("for (let i = 0; i < 100000; i++) { document.body.setAttribute('a' + i, '1'); document.body.removeAttribute('a' + i); } 0");
    cx->collectGarbage();
    CHECK(table.count() <= entries + entries / 100 + 1);
    CHECK(wr::memoryOf(cx).usedBytes() <= bytes + bytes / 100);
}

WR_TEST(namesAreCharged) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Cx* cx = env.ctx();
    env.runtime().setMemoryLimitForTesting(wr::memoryOf(cx).usedBytes() + (256 << 10));
    std::vector<wr::Atom> held;
    bool refused = false;
    try {
        for (int i = 0; i < 100000; i++) {
            held.push_back(wr::Atom::fromUTF8(cx, std::string(1000, 'n') + std::to_string(i)));
        }
    } catch (const std::bad_alloc&) {
        refused = true;
    }
    CHECK(refused);
    CHECK(env.runtime().stopReason() == wr::StopReason::Memory);
    held.clear();
}

// The interface table's names (reflected attributes, event handlers) are interned one by one, as first asked for: one
// refused at the memory limit leaves no half-made list behind, and the same name asked again comes back whole (the M1
// final review's minor 2: the eager list kept the entries made before a refusal and indexed past them).
WR_TEST(tableNamesAreInternedOnFirstUse) {
    wr_test::JSEnv env(wr::idl::kTable);
    wr::Runtime& runtime = env.runtime();
    const uint16_t last = uint16_t(wr::idl::kTable.reflectedCount - 1);
    runtime.setMemoryLimitForTesting(runtime.memoryUsedForTesting());
    bool refused = false;
    try {
        runtime.tableAtom(last);
    } catch (const std::bad_alloc&) {
        refused = true;
    }
    CHECK(refused);
    runtime.setMemoryLimitForTesting(wr::Runtime::Options().memoryLimitBytes);
    const size_t before = runtime.atoms().count();
    CHECK_EQ(env.ctx()->atomToString(runtime.tableAtom(last)).utf8(), std::string(wr::idl::kTable.reflectedNames[last]));
    CHECK_EQ(env.ctx()->atomToString(runtime.tableAtom(0)).utf8(), std::string(wr::idl::kTable.reflectedNames[0]));
    // Two names asked for, two made: not the whole list.
    CHECK(runtime.atoms().count() <= before + 2);
}
