// The neutral materializer (Sources/Engine/Materialize.h) against QuickJS's own (QuickJSInterfaces.cpp): two runtimes in
// one process, one per glue, describe the same objects: the global, every interface object and prototype (own keys in
// order, each property's kind, attributes and value, functions by name and length, [[Prototype]]s), and instances of the
// exotic, unforgeable and iterable interfaces. A green suite alone would not show a key order or an attribute that
// differs (M1's request-error key order passed it).
#include <cstdio>
#include <sstream>
#include <string>
#include <vector>

#include "Tests/HostHarness.h"
#include "Tests/JSHarness.h"
#include "Tests/MaterializerDescribe.h"

namespace {

std::vector<std::string> lines(const std::string& text) {
    std::vector<std::string> out;
    std::istringstream in(text);
    std::string line;
    while (std::getline(in, line)) {
        out.push_back(line);
    }
    return out;
}

} // namespace

WR_TEST(testTheNeutralMaterializerMakesWhatQuickJSMakes) {
    std::string engine;
    std::string neutral;
    {
        wr_test::ScopedGlue glue(wr::Glue::Engine);
        wr_test::HostEnv env;
        CHECK(env.ctx()->glue() == wr::Glue::Engine);
        engine = env.eval(wr_test::kDescribeInterfaces);
    }
    {
        wr_test::ScopedGlue glue(wr::Glue::ValueAPI);
        wr_test::HostEnv env;
        CHECK(env.ctx()->glue() == wr::Glue::ValueAPI);
        neutral = env.eval(wr_test::kDescribeInterfaces);
    }
    const std::vector<std::string> a = lines(engine);
    const std::vector<std::string> b = lines(neutral);
    CHECK(a.size() > 2000);
    int shown = 0;
    for (size_t i = 0; i < std::max(a.size(), b.size()) && shown < 12; i++) {
        const std::string& x = i < a.size() ? a[i] : std::string("(none)");
        const std::string& y = i < b.size() ? b[i] : std::string("(none)");
        if (x != y) {
            wr_test::failures()++;
            shown++;
            std::printf("  line %zu:\n    QuickJS glue:   %s\n    value-API glue: %s\n", i, x.c_str(), y.c_str());
        }
    }
    if (a.size() != b.size()) {
        std::printf("  %zu lines against %zu\n", a.size(), b.size());
    }
}
