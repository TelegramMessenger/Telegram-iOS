// widget-sandbox v0.6.0's heavy boxes: Sources/Render/PaintPolicy (a port of paint-policy.ts) against the fixture every
// renderer's copy runs, packages/core/tests/fixtures/paint-policy.json (vendored as fixtures/paint-policy.json): its
// constants, shadows, boxes, display: none, animations' keyframes, messages, reports and the counter's cases.
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

#include "Sources/Render/PaintPolicy.h"
#include "Tests/wr_test.h"
#include "twidget/json.h"

using twidget::Json;
namespace paint = wr::paint;

namespace {

/// CHECK with what failed: the fixture names every entry.
#define CHECK_MSG(cond, what) \
    do { \
        if (!(cond)) { \
            wr_test::failures()++; \
            std::printf("  %s:%d: %s\n", __FILE__, __LINE__, std::string(what).c_str()); \
        } \
    } while (0)

std::optional<Json> fixture() {
    const char* path = std::getenv("WR_PAINT_POLICY_JSON");
    std::ifstream in(path ? path : "", std::ios::binary);
    std::stringstream s;
    s << in.rdbuf();
    return Json::parse(s.str());
}

std::string number(double value) {
    char buf[64];
    std::snprintf(buf, sizeof buf, "%g", value);
    return buf;
}

/// A fixture value as the computed value it stands for: a string as it is, a number as CSS would print it.
std::string cssValue(const Json& value) {
    return value.isNumber() ? number(value.asNumber()) : value.asString();
}

paint::Style styleOf(const Json& json) {
    paint::Style style;
    style.display = cssValue(json["display"]);
    style.content = cssValue(json["content"]);
    style.boxShadow = cssValue(json["boxShadow"]);
    style.filter = cssValue(json["filter"]);
    style.backdropFilter = cssValue(json["backdropFilter"]);
    style.opacity = cssValue(json["opacity"]);
    const std::string button = json["button"].asString();
    style.button = button == "disabled"  ? paint::Style::Button::Disabled
                   : button == "pressed" ? paint::Style::Button::Pressed
                                         : paint::Style::Button::None;
    return style;
}

std::vector<paint::Keyframe> keyframesOf(const Json& json) {
    std::vector<paint::Keyframe> out;
    for (const Json& frame : json.arr()) {
        paint::Keyframe keyframe;
        const Json& computed = frame["computedOffset"];
        const Json& offset = frame["offset"];
        if (computed.isNumber()) {
            keyframe.offset = computed.asNumber();
        } else if (offset.isNumber()) {
            keyframe.offset = offset.asNumber();
        }
        for (const auto& [name, value] : frame.obj()) {
            keyframe.values.push_back({name, value.isString() ? std::optional<std::string>(value.asString()) : std::nullopt});
        }
        out.push_back(std::move(keyframe));
    }
    return out;
}

std::string describe(const std::optional<paint::BoxPaint>& p) {
    return p ? std::string("{heavy ") + (p->heavy ? "1" : "0") + ", backdrop " + (p->backdrop ? "1" : "0") + "}" : "null";
}

std::optional<paint::BoxPaint> expectedPaint(const Json& expect) {
    if (expect.isNull()) {
        return std::nullopt;
    }
    return paint::BoxPaint{expect["heavy"].asBool(), expect["backdrop"].asBool()};
}

std::vector<std::string> keysOf(const Json& keys) {
    if (keys.isString()) {
        return {keys.asString()};
    }
    std::vector<std::string> out;
    for (const Json& key : keys.arr()) {
        out.push_back(key.asString());
    }
    return out;
}

} // namespace

WR_TEST(testThePaintPolicyMatchesItsFixture) {
    const std::optional<Json> json = fixture();
    CHECK(json.has_value());
    if (!json) {
        return;
    }
    CHECK_EQ(int((*json)["constants"]["PAINT_HEAVY_BOXES"].asNumber()), paint::kHeavyBoxes);
    CHECK_EQ(int((*json)["constants"]["PAINT_BACKDROP_BOXES"].asNumber()), paint::kBackdropBoxes);

    for (const Json& shadow : (*json)["shadows"].arr()) {
        const std::string value = shadow["value"].asString();
        CHECK_MSG(paint::boxShadowBlurred(value) == shadow["blurred"].asBool(), "shadows: blurred " + value);
        CHECK_MSG(paint::boxShadowWithoutBlur(value) == shadow["withoutBlur"].asString(),
                  "shadows: withoutBlur " + value + " -> " + paint::boxShadowWithoutBlur(value));
    }
    for (const Json& box : (*json)["boxes"].arr()) {
        const std::optional<paint::BoxPaint> got = paint::boxPaint(styleOf(box["style"]), box["pseudo"].asBool());
        CHECK_MSG(got == expectedPaint(box["expect"]), "boxes: " + box["name"].asString() + " -> " + describe(got));
    }
    for (const Json& entry : (*json)["hidesSubtree"].arr()) {
        CHECK_MSG(paint::hidesSubtree(entry["display"].asString()) == entry["expect"].asBool(), "hidesSubtree: " + entry["display"].asString());
    }
    for (const Json& animation : (*json)["animations"].arr()) {
        const std::optional<paint::BoxPaint> got = paint::animationPaint(keyframesOf(animation["keyframes"]));
        CHECK_MSG(got == expectedPaint(animation["expect"]), "animations: " + animation["name"].asString() + " -> " + describe(got));
    }
    for (const Json& message : (*json)["messages"].arr()) {
        const std::optional<paint::LimitCode> code = paint::codeNamed(message["code"].asString());
        CHECK_MSG(code && paint::limitMessage(*code, int(message["count"].asNumber())) == message["expect"].asString(),
                  "messages: " + message["code"].asString());
    }
    for (const Json& report : (*json)["reports"].arr()) {
        const Json& count = report["count"];
        const std::optional<paint::Verdict> got =
            paint::checkReport(report["code"].asString(), count.isNumber() ? std::optional<double>(count.asNumber()) : std::nullopt);
        const Json& expect = report["expect"];
        const std::optional<paint::Verdict> want =
            expect.isNull() ? std::nullopt
                            : std::optional<paint::Verdict>(paint::Verdict{*paint::codeNamed(expect["code"].asString()), int(expect["count"].asNumber())});
        CHECK_MSG(got == want, "reports: " + report["code"].asString() + " " + count.dump());
    }
    for (const Json& c : (*json)["cases"].arr()) {
        const std::string name = c["name"].asString();
        paint::Counter<std::string> counter;
        const auto& steps = c["steps"].arr();
        for (size_t i = 0; i < steps.size(); i++) {
            const Json& step = steps[i];
            const std::string where = name + ": step " + std::to_string(i);
            if (const Json* keys = step.find("set")) {
                const std::optional<paint::BoxPaint> p = paint::boxPaint(styleOf(step["style"]), step["pseudo"].asBool());
                for (const std::string& key : keysOf(*keys)) {
                    counter.setBox(key, p);
                }
            } else if (const Json* keys = step.find("remove")) {
                for (const std::string& key : keysOf(*keys)) {
                    counter.removeBox(key);
                }
            } else if (const Json* keys = step.find("start")) {
                const std::optional<paint::BoxPaint> p = paint::animationPaint(keyframesOf(step["keyframes"]));
                for (const std::string& key : keysOf(*keys)) {
                    if (p) {
                        counter.startAnimation(key, step["animation"].asString(), *p);
                    }
                }
            } else if (const Json* keys = step.find("end")) {
                for (const std::string& key : keysOf(*keys)) {
                    counter.endAnimation(key, step["animation"].asString());
                }
            } else if (const Json* check = step.find("check")) {
                const std::optional<paint::Verdict> verdict = counter.check();
                const Json& stop = (*check)["stop"];
                const std::optional<paint::Verdict> want =
                    stop.isNull() ? std::nullopt
                                  : std::optional<paint::Verdict>(paint::Verdict{*paint::codeNamed(stop["code"].asString()), int(stop["count"].asNumber())});
                CHECK_MSG(counter.heavy() == int((*check)["heavy"].asNumber()), where + ": heavy " + std::to_string(counter.heavy()));
                CHECK_MSG(counter.backdrop() == int((*check)["backdrop"].asNumber()), where + ": backdrop " + std::to_string(counter.backdrop()));
                CHECK_MSG(verdict == want, where + ": the verdict");
            } else {
                CHECK_MSG(false, where + ": an unknown step");
            }
        }
    }
}
