// widget-sandbox's VERSION.json (since v0.6.0; integration.md, "Pinning a release"): the release and the versions its glue and
// bundles share. This client ships no bundles, so there is no stamp to check; what can still mix two releases is a
// vendoring that took some files from one tag and some from another, which these checks catch: the vendored
// `twidget::version` (from the same tag's version.h) and the profile the runtime enforces must agree with VERSION.json.
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <string>

#include "Sources/Host/Profile.h"
#include "Tests/wr_test.h"
#include "twidget/json.h"
#include "twidget/sdk_policy.h"
#include "twidget/version.h"

namespace {

std::optional<twidget::Json> versionJSON() {
    const char* path = std::getenv("WR_VERSION_JSON");
    std::ifstream in(path ? path : "", std::ios::binary);
    std::stringstream s;
    s << in.rdbuf();
    return twidget::Json::parse(s.str());
}

} // namespace

WR_TEST(testTheVendoredVersionsAgree) {
    const std::optional<twidget::Json> json = versionJSON();
    CHECK(json.has_value());
    if (!json) {
        return;
    }
    CHECK_EQ((*json)["version"].asString(), std::string("0.6.5"));
    CHECK_EQ((*json)["version"].asString(), std::string(twidget::version::VERSION));
    CHECK_EQ(int((*json)["protocol"].asNumber(-1)), twidget::version::PROTOCOL);
    CHECK_EQ(int((*json)["profile"].asNumber(-1)), twidget::version::PROFILE);
    CHECK_EQ(int((*json)["sdk"].asNumber(-1)), twidget::version::SDK);
    CHECK_EQ(twidget::sdk::PROFILE_VERSION, twidget::version::PROFILE);
    CHECK_EQ(wr::profile::kVersion, twidget::version::PROFILE);
}
