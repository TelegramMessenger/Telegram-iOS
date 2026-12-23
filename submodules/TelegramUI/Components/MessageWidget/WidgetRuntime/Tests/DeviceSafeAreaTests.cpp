// widget-sandbox bot-profile (733594c; sdk-v1 §2.17, §2.19): the device's edges as a second safe-area layer, under the
// client's chrome. TelegramWidget.safeAreaInset, frozen and the same object until a change; a change lays out at the call
// (--tg-safe-area-inset-*) and then, in one never-deferred task, gives a fresh object and fires safeAreaChanged once; an
// equal value is nothing; a change during the boot waits for its load. Always 0 in a bubble; on a page every side of both
// layers is the client's value, any finite number >= 0 (two decimals), the content corners 0. The UA layer pads the body
// by the sum of both layers on all four sides.
#include <cmath>
#include <cstdio>
#include <functional>
#include <limits>
#include <string>

#include "Sources/Host/EventLoop.h"
#include "Sources/Host/HostState.h"
#include "Sources/Runtime/Runtime.h"
#include "Tests/HostHarness.h"
#include "Tests/RenderHarness.h"

using wr::StepResult;
using wr_test::HostEnv;
using wr_test::RenderEnv;

namespace {

void checkEval(HostEnv& env, const std::string& code, const std::string& want) {
    const std::string got = env.eval(code);
    if (got != want) {
        std::printf("    %s\n    got  %s\n    want %s\n", code.c_str(), got.c_str(), want.c_str());
    }
    CHECK(got == want);
}

wr::SafeAreaInset device(double top, double right, double bottom, double left) {
    wr::SafeAreaInset area;
    area.top = top;
    area.right = right;
    area.bottom = bottom;
    area.left = left;
    return area;
}

void onPage(HostEnv& env) {
    twidget::WidgetContext context;
    context.surface = twidget::WidgetSurface::Profile;
    wr::HostState::of(env.ctx()).setContext(env.ctx(), context);
}

/// An unstyled page (the UA layer pads the body by both layers) that logs each event with what it then reads.
std::string page(const std::string& script = "") {
    return "<!doctype html><html><head></head><body><p>text</p><script>window.log = [];"
           "TelegramWidget.onEvent('safeAreaChanged', function () { log.push('changed:' + this.safeAreaInset.top + ':' +"
           " getComputedStyle(document.documentElement).getPropertyValue('--tg-safe-area-inset-top').trim()); });" +
           script + "</script></body></html>";
}

const char* const kInset = "JSON.stringify(TelegramWidget.safeAreaInset)";
const char* const kPaddings = "(cs => [cs.paddingTop, cs.paddingRight, cs.paddingBottom, cs.paddingLeft].join(' '))(getComputedStyle(document.body))";

} // namespace

/// A bubble has no device edges: whatever the host passes, the layer and its variables are 0 (and always set).
WR_TEST(testABubblesDeviceLayerIsZero) {
    RenderEnv env(page(), {}, true, [](HostEnv& env) {
        wr::HostState::of(env.ctx()).setInitialSafeArea(env.ctx(), device(47, 0, 34, 0));
    });
    checkEval(env.env(), kInset, "{\"top\":0,\"right\":0,\"bottom\":0,\"left\":0}");
    checkEval(env.env(), "getComputedStyle(document.documentElement).getPropertyValue('--tg-safe-area-inset-top').trim()", "0px");
    wr::HostState::of(env.ctx()).setSafeArea(env.ctx(), device(47, 0, 34, 0));
    env.env().drain();
    checkEval(env.env(), "log.join()", "");
}

/// A page has no ranges: any finite number >= 0 is kept (two decimals), anything else is 0, and the content corners 0. A
/// bubble's content layer keeps v0.4.0's ranges.
WR_TEST(testAPagesLayersHaveNoRanges) {
    RenderEnv env(page(), {}, true, [](HostEnv& env) {
        onPage(env);
        wr::HostState::of(env.ctx()).setInitialSafeArea(env.ctx(), device(47, std::nan(""), 2000, -1));
        wr::ContentSafeArea content;
        content.top = 100;
        content.bottom = 12.346;
        content.cornerLeft = 5;
        content.cornerRight = 7;
        content.left = std::numeric_limits<double>::infinity();
        wr::HostState::of(env.ctx()).setInitialContentSafeArea(env.ctx(), content);
    });
    checkEval(env.env(), kInset, "{\"top\":47,\"right\":0,\"bottom\":2000,\"left\":0}");
    checkEval(env.env(), "JSON.stringify(TelegramWidget.contentSafeAreaInset)",
              "{\"top\":100,\"right\":0,\"bottom\":12.35,\"left\":0,\"cornerLeft\":0,\"cornerRight\":0}");
    RenderEnv bubble(page(), {}, true, [](HostEnv& env) {
        wr::ContentSafeArea content;
        content.top = 100;
        wr::HostState::of(env.ctx()).setInitialContentSafeArea(env.ctx(), content);
    });
    checkEval(bubble.env(), "TelegramWidget.contentSafeAreaInset.top", "0");
}

/// The host's value before the boot is the boot's: in the object from the first script on, with no event.
WR_TEST(testTheInitialSafeAreaIsTheBootsWithNoEvent) {
    RenderEnv env(page("log.push('boot:' + TelegramWidget.safeAreaInset.top);"), {}, true, [](HostEnv& env) {
        onPage(env);
        wr::HostState::of(env.ctx()).setInitialSafeArea(env.ctx(), device(47, 0, 34, 0));
    });
    checkEval(env.env(), "log.join()", "boot:47");
    checkEval(env.env(), kInset, "{\"top\":47,\"right\":0,\"bottom\":34,\"left\":0}");
    checkEval(env.env(), "(a => Object.isFrozen(a) && a === TelegramWidget.safeAreaInset)(TelegramWidget.safeAreaInset)", "true");
}

/// A change: the variables at the call (the body's padding laid out), then one task with a fresh frozen object and one
/// event, the variables already set.
WR_TEST(testAChangeLaysOutAtTheCallThenFiresOnceInATask) {
    RenderEnv env(page("window.first = TelegramWidget.safeAreaInset;"), {}, true, onPage);
    const double before = env.render().documentHeight();
    wr::HostState::of(env.ctx()).setSafeArea(env.ctx(), device(47, 0, 34, 0));
    CHECK_EQ(env.render().documentHeight() - before, 81.0);
    checkEval(env.env(), "[TelegramWidget.safeAreaInset.top, TelegramWidget.safeAreaInset === first, log.length].join()", "0,true,0");
    env.env().drain();
    checkEval(env.env(), "log.join()", "changed:47:47px");
    checkEval(env.env(), "(a => [a.top, a.bottom, a === first, Object.isFrozen(a), a === TelegramWidget.safeAreaInset].join())"
                         "(TelegramWidget.safeAreaInset)",
              "47,34,false,true,true");
}

/// The same value again is nothing: no layout, no task, no event; nor is one equal once checked.
WR_TEST(testAnEqualChangeIsNothing) {
    RenderEnv env(page(), {}, true, onPage);
    wr::HostState& host = wr::HostState::of(env.ctx());
    host.setSafeArea(env.ctx(), device(47, 0, 34, 0));
    env.env().drain();
    host.setSafeArea(env.ctx(), device(47.001, 0, 34, 0));
    CHECK(!wr::EventLoop::of(env.ctx()).hasRunnableTask(env.env().host().now));
    env.env().drain();
    checkEval(env.env(), "log.join()", "changed:47:47px");
}

/// Upstream's inputs wait for its boot: a change while the boot's tasks run lays out at once, but the objects and the
/// events come after the load, in the order the host made them, with the content layer's.
WR_TEST(testAChangeDuringTheBootWaitsForTheLoad) {
    RenderEnv env(page("TelegramWidget.onEvent('safeAreaChanged', () => log.push('device:' + document.readyState));"
                       "TelegramWidget.onEvent('contentSafeAreaChanged', () => log.push('content:' + document.readyState));"),
                  {}, false, onPage);
    wr::HostState& host = wr::HostState::of(env.ctx());
    CHECK(env.env().step() == StepResult::Ran);
    const double before = env.render().documentHeight();
    host.setSafeArea(env.ctx(), device(47, 0, 34, 0));
    CHECK_EQ(env.render().documentHeight() - before, 81.0);
    wr::ContentSafeArea content;
    content.top = 56;
    host.setContentSafeArea(env.ctx(), content);
    checkEval(env.env(), "[TelegramWidget.safeAreaInset.top, TelegramWidget.contentSafeAreaInset.top, document.readyState].join()", "0,0,loading");
    env.env().drain();
    checkEval(env.env(), "log.join()", "changed:47:47px,device:complete,content:complete");
}

/// The client passes each layer on its own: one change of each fires each layer's event once.
WR_TEST(testBothLayersFireTheirOwnEvents) {
    RenderEnv env(page("TelegramWidget.onEvent('contentSafeAreaChanged', () => log.push('content'));"), {}, true, onPage);
    wr::HostState& host = wr::HostState::of(env.ctx());
    host.setSafeArea(env.ctx(), device(47, 0, 34, 0));
    wr::ContentSafeArea content;
    content.top = 56;
    host.setContentSafeArea(env.ctx(), content);
    env.env().drain();
    checkEval(env.env(), "log.join()", "changed:47:47px,content");
}

/// The UA layer pads an unstyled body by the sum of both layers on every side (a bubble: the band at the bottom).
WR_TEST(testTheUAPadsTheBodyByTheSumOnAllFourSides) {
    RenderEnv env(page(), {}, true, [](HostEnv& env) {
        onPage(env);
        wr::HostState::of(env.ctx()).setInitialSafeArea(env.ctx(), device(47, 10, 34, 10));
        wr::ContentSafeArea content;
        content.top = 56;
        content.bottom = 64;
        wr::HostState::of(env.ctx()).setInitialContentSafeArea(env.ctx(), content);
    });
    checkEval(env.env(), kPaddings, "103px 10px 98px 10px");
    RenderEnv bubble(page(), {}, true, [](HostEnv& env) {
        wr::ContentSafeArea band;
        band.bottom = 24;
        wr::HostState::of(env.ctx()).setInitialContentSafeArea(env.ctx(), band);
    });
    checkEval(bubble.env(), kPaddings, "0px 0px 24px 0px");
}
