// The bot's profile page (widget-sandbox bot-profile 733594c; sdk-v1 §2.19, §5.15): the geometry of each place
// (profile.json tables.surfaces), TelegramWidget.surface, a page's context and its resize anchor.
#include <cmath>
#include <cstdio>
#include <functional>
#include <limits>
#include <string>

#include "Sources/Host/HostState.h"
#include "Sources/Host/Profile.h"
#include "Tests/HostHarness.h"
#include "Tests/RenderHarness.h"

using wr_test::HostEnv;
using wr_test::RenderEnv;

namespace {

constexpr double kNoMaximum = std::numeric_limits<double>::infinity();

const char* const kPage = "<!doctype html><html><head></head><body><p>page</p></body></html>";

/// The host's context before the boot: the surface and the flags as given, with a viewer and the wallet.
twidget::WidgetContext pageContext(twidget::WidgetSurface surface, bool canQuery, const std::string& chatType = "") {
    twidget::WidgetContext context;
    context.surface = surface;
    context.canQuery = canQuery;
    context.backgroundQuery = canQuery;
    context.chatType = chatType;
    context.wallet = true;
    twidget::WidgetViewer viewer;
    viewer.id = 42;
    context.viewer = viewer;
    return context;
}

std::string evalIn(RenderEnv& env, const std::string& code) {
    const std::string got = env.env().eval(code);
    std::printf("    %s → %s\n", code.c_str(), got.c_str());
    return got;
}

void checkGeometry(const wr::profile::SurfaceGeometry& g, double minHeight, double maxHeight, bool viewport, bool resizeAnchor,
                   const double (&safeArea)[4], const double (&contentSafeArea)[6]) {
    CHECK_EQ(g.minHeight, minHeight);
    CHECK_EQ(g.maxHeight, maxHeight);
    CHECK(g.viewport == viewport);
    CHECK(g.resizeAnchor == resizeAnchor);
    for (int i = 0; i < 4; i++) {
        CHECK_EQ(g.safeArea[i], safeArea[i]);
    }
    for (int i = 0; i < 6; i++) {
        CHECK_EQ(g.contentSafeArea[i], contentSafeArea[i]);
    }
}

} // namespace

/// profile.json tables.surfaces: a bubble 50–600 with v0.4.0's content ranges and no device layer; a page at least the
/// viewport and at most 4000, no resize anchor, no maximum on any side of either layer (`null`), no corners.
WR_TEST(testTheSurfaceTableIsUpstreams) {
    checkGeometry(wr::profile::surfaceGeometry(twidget::WidgetSurface::Message), 50, 600, false, true, {0, 0, 0, 0},
                  {64, 64, 64, 64, 200, 200});
    checkGeometry(wr::profile::surfaceGeometry(twidget::WidgetSurface::Profile), 50, 4000, true, false,
                  {kNoMaximum, kNoMaximum, kNoMaximum, kNoMaximum}, {kNoMaximum, kNoMaximum, kNoMaximum, kNoMaximum, 0, 0});
}

/// A host that says nothing of the place shows a message's widget (sdk-v1 §2.19).
WR_TEST(testSurfaceIsMessageByDefault) {
    RenderEnv env(kPage);
    CHECK_EQ(evalIn(env, "TelegramWidget.surface"), std::string("message"));
}

WR_TEST(testSurfaceIsProfileOnAPage) {
    RenderEnv env(kPage, {}, true, [](HostEnv& env) {
        wr::HostState::of(env.ctx()).setContext(env.ctx(), pageContext(twidget::WidgetSurface::Profile, false));
    });
    CHECK_EQ(evalIn(env, "TelegramWidget.surface"), std::string("profile"));
    CHECK(wr::HostState::of(env.ctx()).isProfilePage());
}

/// A page is in no chat: no chat type whatever the host passes, after Start too.
WR_TEST(testAPageHasNoChatTypeWhateverTheHostPasses) {
    RenderEnv env(kPage, {}, true, [](HostEnv& env) {
        wr::HostState::of(env.ctx()).setContext(env.ctx(), pageContext(twidget::WidgetSurface::Profile, true, "private"));
    });
    CHECK_EQ(evalIn(env, "String(TelegramWidget.chatType === null)"), std::string("true"));
    // The same context in a bubble keeps its chat type.
    RenderEnv bubble(kPage, {}, true, [](HostEnv& env) {
        wr::HostState::of(env.ctx()).setContext(env.ctx(), pageContext(twidget::WidgetSurface::Message, true, "private"));
    });
    CHECK_EQ(evalIn(bubble, "TelegramWidget.chatType"), std::string("private"));
}

/// Before Start the server sends no flags: no requests, so no viewer and no wallet (sdk-v1 §2.19's table).
WR_TEST(testAPageBeforeStartHasNoViewerAndNoWallet) {
    RenderEnv env(kPage, {}, true, [](HostEnv& env) {
        wr::HostState::of(env.ctx()).setContext(env.ctx(), pageContext(twidget::WidgetSurface::Profile, false));
    });
    CHECK_EQ(evalIn(env, "String(TelegramWidget.viewer === null && TelegramWidget.wallet === null)"), std::string("true"));
}

/// A page grows downward from its top: setResizeAnchor still checks its argument and does nothing there.
WR_TEST(testAPageIgnoresTheResizeAnchor) {
    RenderEnv env(kPage, {}, true, [](HostEnv& env) {
        wr::HostState::of(env.ctx()).setContext(env.ctx(), pageContext(twidget::WidgetSurface::Profile, false));
    });
    CHECK_EQ(evalIn(env, "TelegramWidget.setResizeAnchor('bottom'); 'ok'"), std::string("ok"));
    CHECK(wr::HostState::of(env.ctx()).resizeAnchor() == wr::ResizeAnchor::Top);
    CHECK_EQ(evalIn(env, "try { TelegramWidget.setResizeAnchor('middle'); 'none' } catch (e) { e instanceof TypeError ? 'TypeError' : String(e) }"),
             std::string("TypeError"));
    // A bubble keeps the edge it asks for.
    RenderEnv bubble(kPage);
    CHECK_EQ(evalIn(bubble, "TelegramWidget.setResizeAnchor('bottom'); 'ok'"), std::string("ok"));
    CHECK(wr::HostState::of(bubble.ctx()).resizeAnchor() == wr::ResizeAnchor::Bottom);
}

namespace {

const char* const kViewport = "getComputedStyle(document.documentElement).getPropertyValue('--tg-viewport-height').trim()";

/// auto/47's hero: as tall as the viewport on a page, 200 px where there is no variable.
const char* const kHeroPage = "<!doctype html><html><head><style>html,body{margin:0;padding:0}"
                              "#hero{min-height:var(--tg-viewport-height,200px)}</style></head>"
                              "<body><div id=hero>hero</div></body></html>";

/// The host's viewport before the boot, on the surface given.
std::function<void(HostEnv&)> withViewport(twidget::WidgetSurface surface, double height) {
    return [surface, height](HostEnv& env) {
        wr::HostState& host = wr::HostState::of(env.ctx());
        host.setContext(env.ctx(), pageContext(surface, false));
        host.setInitialViewportHeight(env.ctx(), height);
    };
}

} // namespace

/// --tg-viewport-height is a page's alone: its whole area edge to edge, two decimals; never set in a bubble.
WR_TEST(testTheViewportVariableIsOnlyAPages) {
    RenderEnv bubble(kPage, {}, true, withViewport(twidget::WidgetSurface::Message, 844));
    CHECK_EQ(evalIn(bubble, kViewport), std::string(""));
    RenderEnv page(kPage, {}, true, withViewport(twidget::WidgetSurface::Profile, 844));
    CHECK_EQ(evalIn(page, kViewport), std::string("844px"));
    RenderEnv fraction(kPage, {}, true, withViewport(twidget::WidgetSurface::Profile, 844.567));
    CHECK_EQ(evalIn(fraction, kViewport), std::string("844.57px"));
}

/// A viewport outside 0 < h <= 4000 (the page ceiling), or not a finite number, is none.
WR_TEST(testAViewportOutOfRangeIsNone) {
    for (double height : {0.0, -1.0, 4000.01, std::nan("")}) {
        RenderEnv page(kPage, {}, true, withViewport(twidget::WidgetSurface::Profile, height));
        CHECK_EQ(evalIn(page, kViewport), std::string(""));
    }
    RenderEnv ceiling(kPage, {}, true, withViewport(twidget::WidgetSurface::Profile, 4000));
    CHECK_EQ(evalIn(ceiling, kViewport), std::string("4000px"));
}

/// auto/47: a hero of min-height: var(--tg-viewport-height, 200px) fills the screen on a page and is 200 px in a bubble.
WR_TEST(testAHeroOfTheViewportHeightFillsIt) {
    RenderEnv page(kHeroPage, {}, true, withViewport(twidget::WidgetSurface::Profile, 844));
    CHECK_EQ(evalIn(page, "document.getElementById('hero').getBoundingClientRect().height"), std::string("844"));
    RenderEnv bubble(kHeroPage, {}, true, withViewport(twidget::WidgetSurface::Message, 844));
    CHECK_EQ(evalIn(bubble, "document.getElementById('hero').getBoundingClientRect().height"), std::string("200"));
}

/// A new viewport (a rotation, a window resized) lays out at the call, with no event.
WR_TEST(testAViewportChangeLaysOutAtTheCall) {
    RenderEnv page(kHeroPage, {}, true, withViewport(twidget::WidgetSurface::Profile, 844));
    wr::HostState::of(page.ctx()).setViewportHeight(page.ctx(), 700);
    CHECK_EQ(evalIn(page, "document.getElementById('hero').getBoundingClientRect().height"), std::string("700"));
    CHECK_EQ(evalIn(page, kViewport), std::string("700px"));
}
