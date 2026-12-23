// widget-sandbox v0.6.0's heavy boxes in our renderer (PaintLedger over Sources/Render/PaintPolicy): at most 16 heavy
// boxes at once, of them 2 with backdrop-filter, counted on the computed style after each batch, at an animation's start
// and end, and when the cascade changes without an operation (theme, width, :hover, :active); past either the widget
// stops with upstream's reason and the paint-limit / backdrop-limit diagnostic. The cases follow the conformance set's
// auto/37 (runs) and auto/38–43 (stop). Compat counts nothing.
#include <map>
#include <string>
#include <variant>
#include <vector>

#include "Sources/Host/HostState.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/Errors.h"
#include "Tests/HostHarness.h"
#include "Tests/IncrementalEdits.h"
#include "Tests/RenderHarness.h"

using wr::PointerPhase;
using wr_test::RenderEnv;

namespace {

const std::string kBoxStyle = ".bx i{display:inline-block;width:14px;height:14px;margin:3px;background:#4a90e2}";

std::string boxes(int count, const std::string& cls = "", const std::string& tag = "i") {
    std::string out;
    for (int i = 0; i < count; i++) {
        out += "<" + tag + (cls.empty() ? "" : " class=\"" + cls + "\"") + "></" + tag + ">";
    }
    return out;
}

std::string page(const std::string& css, const std::string& body) {
    return "<!doctype html><html><head><style>" + kBoxStyle + css + "</style></head><body>" + body +
           "<script>window.$ = id => document.getElementById(id);</script></body></html>";
}

bool flushStops(RenderEnv& env) {
    try {
        env.flush();
    } catch (const wr::Aborted&) {
        return true;
    }
    return env.env().runtime().stopReason() != wr::StopReason::None;
}

size_t diagnosticsOf(RenderEnv& env, const std::string& kind) {
    size_t n = 0;
    for (const auto& [k, detail] : env.env().host().diagnostics) {
        n += k == kind;
    }
    return n;
}

bool stoppedForPaint(RenderEnv& env, const std::string& reason, const std::string& diagnostic = "paint-limit") {
    const bool stopped = env.env().runtime().stopReason() == wr::StopReason::Limit && env.env().runtime().stopDetail() == reason &&
                         diagnosticsOf(env, diagnostic) == 1 && env.env().runtime().paintStopped();
    if (!stopped) {
        std::printf("    stopped %d: \"%s\" (%zu %s)\n", int(env.env().runtime().stopReason()), env.env().runtime().stopDetail().c_str(),
                    diagnosticsOf(env, diagnostic), diagnostic.c_str());
    }
    return stopped;
}

bool running(RenderEnv& env) {
    if (env.env().runtime().stopReason() != wr::StopReason::None) {
        std::printf("    stopped: \"%s\"\n", env.env().runtime().stopDetail().c_str());
        return false;
    }
    return true;
}

void frames(RenderEnv& env, int count) {
    for (int i = 0; i < count && env.env().runtime().stopReason() == wr::StopReason::None; i++) {
        env.env().frame(16);
    }
}

const std::string kSeventeen = "Paint limit exceeded: 17 boxes with shadows, filters or transparency (max 16)";

} // namespace

/// auto/38: 16 boxes with a blurred shadow run; a 17th heavy box (opacity .6) stops the widget at the batch that adds it.
WR_TEST(testSixteenHeavyBoxesRunAndSeventeenStop) {
    RenderEnv env(page(".h{box-shadow:0 2px 6px rgba(0,0,0,.4)}", "<div class=bx id=bx>" + boxes(16, "h") + "</div>"));
    CHECK(running(env));
    env.env().eval("const i = document.createElement('i'); i.style.opacity = '.6'; $('bx').append(i); 1");
    CHECK(flushStops(env));
    CHECK(stoppedForPaint(env, kSeventeen));
}

/// auto/37: what is not counted. 14 blurred shadows and 2 backdrops run beside 20 rings without blur, a display: none
/// subtree of filters, ten ::before without content, 20 inset pulses without blur and 20 disabled buttons.
WR_TEST(testWhatIsNotCounted) {
    RenderEnv env(page(".h{box-shadow:0 2px 6px rgba(0,0,0,.4)}"
                       ".bd b{display:inline-block;width:20px;height:20px;backdrop-filter:blur(3px)}"
                       ".r{box-shadow:0 0 0 2px #e67e22,inset 0 1px 0 #fff}"
                       ".off{display:none}.off i{filter:blur(2px)}"
                       ".n::before{content:none;opacity:.5}"
                       "@keyframes sp{0%,100%{box-shadow:inset 0 0 0 7px rgba(255,255,255,0)}50%{box-shadow:inset 0 0 0 7px rgba(255,255,255,.6)}}"
                       ".sp{animation:sp .8s linear infinite}",
                       "<div class=bx>" + boxes(14, "h") + "</div><div class=bd>" + boxes(2, "", "b") + "</div>"
                       "<div class=bx>" + boxes(20, "r") + "</div><div class=\"bx off\">" + boxes(20) + "</div>"
                       "<div class=bx>" + boxes(10, "n") + "</div><div class=bx>" + boxes(20, "sp") + "</div>"
                       "<div><button disabled>1</button><button disabled>2</button>"
                       "<button disabled>3</button><button disabled>4</button><button disabled>5</button><button disabled>6</button>"
                       "<button disabled>7</button><button disabled>8</button><button disabled>9</button><button disabled>10</button>"
                       "<button disabled>11</button><button disabled>12</button><button disabled>13</button><button disabled>14</button>"
                       "<button disabled>15</button><button disabled>16</button><button disabled>17</button><button disabled>18</button>"
                       "<button disabled>19</button><button disabled>20</button></div>"));
    frames(env, 60);
    CHECK(running(env));
}

/// The client's own dimming: 30 disabled buttons and 16 heavy boxes run; a pressed button (:active) runs; a disabled
/// button with a blurred shadow is heavy and stops the widget.
WR_TEST(testDisabledAndPressedButtonsAreNotHeavy) {
    std::string buttons = "<button>0</button>";
    for (int i = 1; i < 30; i++) {
        buttons += "<button disabled>" + std::to_string(i) + "</button>";
    }
    RenderEnv env(page(".h{box-shadow:0 2px 6px rgba(0,0,0,.4)} button{opacity:.5} button:enabled{opacity:1}"
                       " button:enabled:active{opacity:.7}",
                       "<div class=bx>" + boxes(16, "h") + "</div><div id=b>" + buttons + "</div>"));
    CHECK(running(env));
    // A press on the enabled button: :active, whose dimming (.7 while pressed) is no heavy box.
    const std::string at = env.env().eval("const r = $('b').children[0].getBoundingClientRect(); (r.x + 2) + ',' + (r.y + 2)");
    const double x = std::stod(at.substr(0, at.find(','))), y = std::stod(at.substr(at.find(',') + 1));
    wr::HostState::of(env.ctx()).pointer(env.ctx(), PointerPhase::Down, x, y, 1, true);
    env.env().drain();
    CHECK(!flushStops(env));
    CHECK(running(env));
    CHECK_EQ(env.env().eval("getComputedStyle($('b').children[0]).opacity"), std::string("0.7"));
    wr::HostState::of(env.ctx()).pointer(env.ctx(), PointerPhase::Up, x, y, 1, true);
    env.env().drain();
    CHECK(running(env));
    // A disabled button with a blurred shadow is heavy all the same: the 17th.
    env.env().eval("$('b').children[1].style.boxShadow = '0 2px 6px black'; 1");
    CHECK(flushStops(env));
    CHECK(stoppedForPaint(env, kSeventeen));
}

/// auto/39: a class change that makes the 17th box heavy stops the widget.
WR_TEST(testAClassChangeStops) {
    RenderEnv env(page(".f{filter:blur(1px)}", "<div class=bx id=bx>" + boxes(16, "f") + "<i id=x></i></div>"));
    CHECK(running(env));
    env.env().eval("$('x').className = 'f'; 1");
    CHECK(flushStops(env));
    CHECK(stoppedForPaint(env, kSeventeen));
}

/// auto/40: a CSS animation of opacity started on 17 boxes stops the widget once it starts (its animationstart),
/// heavy for the whole animation whatever the value.
WR_TEST(testACSSAnimationStops) {
    RenderEnv env(page("@keyframes p{to{opacity:.55}}.a i{animation:p 1.2s ease-in-out infinite alternate}",
                       "<div class=bx id=bx>" + boxes(17) + "</div>"));
    frames(env, 3);
    CHECK(running(env));
    env.env().eval("$('bx').className = 'bx a'; 1");
    frames(env, 10);
    CHECK(stoppedForPaint(env, kSeventeen));
}

/// auto/41: a Web Animation of filter on 17 boxes stops the widget while it runs; a paused one gives its box back.
WR_TEST(testAWebAnimationStops) {
    RenderEnv env(page("", "<div class=bx id=bx>" + boxes(17) + "</div>"));
    env.env().eval("window.anims = [...$('bx').children].map(i => i.animate([{filter: 'blur(0px)'}, {filter: 'blur(2px)'}],"
                   " {duration: 1000, iterations: Infinity})); anims[16].pause(); 1");
    frames(env, 5);
    CHECK(running(env));
    env.env().eval("anims[16].play(); 1");
    frames(env, 5);
    CHECK(stoppedForPaint(env, kSeventeen));
}

/// auto/42: a ::before is a box of its own: 16 heavy elements and one heavy ::before stop the widget.
WR_TEST(testABeforeStops) {
    RenderEnv env(page(".o{opacity:.8} .p::before{content:'';opacity:.5}", "<div class=bx id=bx>" + boxes(16, "o") + "<i id=x></i></div>"));
    CHECK(running(env));
    env.env().eval("$('x').className = 'p'; 1");
    CHECK(flushStops(env));
    CHECK(stoppedForPaint(env, kSeventeen));
}

/// auto/43: two boxes with backdrop-filter run; a third stops the widget with backdrop-limit.
WR_TEST(testABackdropStops) {
    RenderEnv env(page(".bd{backdrop-filter:blur(4px)}", "<div class=bx id=bx>" + boxes(2, "bd") + "<i id=x></i></div>"));
    CHECK(running(env));
    env.env().eval("$('x').className = 'bd'; 1");
    CHECK(flushStops(env));
    CHECK(stoppedForPaint(env, "Paint limit exceeded: 3 boxes with backdrop-filter (max 2)", "backdrop-limit"));
}

/// Rule 5 ends with the animation: 10 static heavy boxes and 6 transitions of box-shadow through a blur run (16); once
/// they end, 7 filter animations start and run (17 would stop if the transitions still counted).
WR_TEST(testAnEndedAnimationGivesItsBoxBack) {
    RenderEnv env(page(".s{opacity:.7} .m{transition:box-shadow .1s} .m.on{box-shadow:0 4px 12px rgba(0,0,0,.4)}",
                       "<div class=bx id=s>" + boxes(10, "s") + "</div><div class=bx id=m>" + boxes(7, "m") + "</div>"));
    env.env().eval("for (const i of [...$('m').children].slice(0, 6)) i.classList.add('on'); 1");
    frames(env, 3);
    CHECK(running(env));
    // The six shadows are now static and blurred: heavy by rule 1. Back to none, the transitions run and end.
    env.env().eval("for (const i of $('m').children) i.classList.remove('on'); 1");
    frames(env, 20);
    CHECK(running(env));
    env.env().eval("for (const i of $('m').children) i.animate([{filter: 'none'}, {filter: 'blur(1px)'}], {duration: 1000});"
                   " $('s').children[0].style.opacity = '1'; 1");
    frames(env, 3);
    CHECK(running(env));
}

/// The cascade changes without an operation and every box is counted again: 17 boxes that turn translucent in the dark
/// theme (prefers-color-scheme) stop the widget at the theme change, and 17 that do from a width of 400 at the width
/// change.
WR_TEST(testAThemeOrWidthChangeIsCounted) {
    {
        RenderEnv env(page("@media (prefers-color-scheme: dark) { .t { opacity: .85 } }", "<div class=bx>" + boxes(17, "t") + "</div>"));
        CHECK(running(env));
        env.render().setTheme(env.ctx(), wr::Theme::Dark, wr_test::themeDeclarations(wr::Theme::Dark));
        CHECK(flushStops(env));
        CHECK(stoppedForPaint(env, kSeventeen));
    }
    RenderEnv env(page("@media (min-width: 400px) { .t { opacity: .85 } }", "<div class=bx>" + boxes(17, "t") + "</div>"));
    CHECK(running(env));
    env.render().setWidth(env.ctx(), 420);
    CHECK(flushStops(env));
    CHECK(stoppedForPaint(env, kSeventeen));
}

/// Our renderer draws an <svg> as one replaced box (el_svg): the <svg> element is a box like any other and counts, while
/// the shapes inside it have no box and no computed style of their own here, so they count nothing (a divergence from
/// paint-policy.ts, where SVG elements count like HTML ones: the runtime record's v0.6.0 divergences).
WR_TEST(testAnSVGIsOneBox) {
    std::string rects;
    for (int i = 0; i < 20; i++) {
        rects += "<rect x=\"" + std::to_string(i * 6) + "\" y=\"0\" width=\"5\" height=\"5\" opacity=\".5\"/>";
    }
    RenderEnv env(page(".f{filter:blur(1px)}", "<div class=bx>" + boxes(16, "f") + "</div><svg id=s width=120 height=10>" + rects + "</svg>"));
    CHECK(running(env));
    env.env().eval("$('s').style.opacity = '.5'; 1");
    CHECK(flushStops(env));
    CHECK(stoppedForPaint(env, kSeventeen));
}

/// The final review's C1: nodes inserted and removed in one batch (two innerHTML writes, a toast added and dropped) are
/// gone from the DOM before the flush that would count them: they leave nothing in the ledger, which never reads them.
WR_TEST(testNodesInsertedAndRemovedInOneBatchLeaveNothing) {
    RenderEnv env(page(".h{box-shadow:0 2px 6px black}", "<div class=bx id=bx></div>"));
    for (int round = 0; round < 20; round++) {
        env.env().eval("$('bx').innerHTML = '<i class=h></i>'.repeat(20); $('bx').innerHTML = '<b></b>';"
                       " const t = document.createElement('i'); t.className = 'h'; document.body.append(t); t.remove(); 1");
        CHECK(!flushStops(env));
    }
    CHECK(running(env));
}

/// The final review's C1, its hostile path: a CSS animation taken from getAnimations(), its element removed, then played
/// again starts and ends on an element outside the document, which is then freed with the animation. The ledger keeps
/// nothing of it, so the next count reads no freed element (ASan catches the read; the test's own checks see a run).
WR_TEST(testAReplayedAnimationOfARemovedElementLeavesNothing) {
    RenderEnv env(page("@keyframes p{from{opacity:.5}to{opacity:1}} .a{animation:p 50ms}", "<div class=bx id=bx><i id=x class=a></i></div>"));
    frames(env, 2);
    env.env().eval("window.an = $('x').getAnimations()[0]; $('x').remove(); an.play(); 1");
    frames(env, 3);
    env.env().eval("window.an = null; 1");
    frames(env, 12);
    env.env().eval("$('bx').append(document.createElement('b')); 1");
    CHECK(!flushStops(env));
    CHECK(running(env));
}

/// The final review's I2: a box hidden by display: none and shown again keeps its running animations here (our CSS
/// animations run on through display: none, so no new animationstart comes): 16 boxes animating opacity (still 1, so
/// only rule 5 makes them heavy) are counted again once shown, and a 17th heavy box then stops the widget.
WR_TEST(testAShownAgainBoxKeepsItsAnimations) {
    RenderEnv env(page("@keyframes p{from{opacity:1}to{opacity:1}} .a{animation:p 10s infinite}",
                       "<div class=bx id=bx>" + boxes(16, "a") + "</div><i id=x></i>"));
    frames(env, 3);
    CHECK(running(env));
    env.env().eval("$('bx').style.display = 'none'; 1");
    frames(env, 3);
    env.env().eval("$('bx').style.display = ''; 1");
    frames(env, 3);
    CHECK(running(env));
    env.env().eval("$('x').style.filter = 'blur(1px)'; 1");
    CHECK(flushStops(env));
    CHECK(stoppedForPaint(env, kSeventeen));
}

/// The stress kit's measuring runs: compat counts nothing.
WR_TEST(testCompatCountsNothing) {
    wr_test::ScopedLimits compat(wr::Limits::compat());
    RenderEnv env(page(".h{box-shadow:0 2px 6px black}", "<div class=bx>" + boxes(40, "h") + "</div>"));
    frames(env, 3);
    CHECK(running(env));
}

/// An animated widget pays no recount per frame: after its start, an opacity animation on 10 boxes over 60 frames
/// visits no box (the ledger's scans count what they visit).
WR_TEST(testAFrameTickRecountsNothing) {
    RenderEnv env(page("@keyframes p{to{opacity:.5}}.a{animation:p 2s linear infinite}", "<div class=bx>" + boxes(10, "a") + "</div>"));
    frames(env, 5);
    const uint64_t visited = env.render().paintBoxesVisited();
    frames(env, 60);
    CHECK_EQ(env.render().paintBoxesVisited(), visited);
    CHECK(running(env));
}

/// A count takes all the work it was given: once a CSS animation of opacity has ended and been released, the ledger has
/// nothing left to count (an ended animation's change kept it pending for every later flush).
WR_TEST(testACountLeavesNothingPending) {
    RenderEnv env(page("@keyframes p{from{opacity:.5}to{opacity:1}} .a{animation:p 50ms}", "<div class=bx><i class=a></i></div>"));
    frames(env, 12);
    CHECK(running(env));
    CHECK_EQ(env.env().eval("document.getAnimations().length"), std::string("0"));
    CHECK(!env.render().paintLedger().pending());
}

/// A script animation's rule 5 ends with it, also when it was the last animation tracked: 16 boxes animating opacity by
/// script, all cancelled (and so released), leave a box with a filter the only heavy box, not the 17th.
WR_TEST(testACancelledWebAnimationGivesItsBoxBack) {
    RenderEnv env(page(".f{filter:blur(1px)}", "<div class=bx id=bx>" + boxes(16) + "</div><i id=x></i>"));
    env.env().eval("window.anims = [...$('bx').children].map(i => i.animate([{opacity: 1}, {opacity: .5}], {duration: 10000})); 1");
    frames(env, 5);
    CHECK(running(env));
    env.env().eval("for (const a of anims) a.cancel(); 1");
    frames(env, 5);
    CHECK_EQ(env.env().eval("document.getAnimations().length"), std::string("0"));
    env.env().eval("$('x').className = 'f'; 1");
    CHECK(!flushStops(env));
    CHECK(running(env));
}

/// What the style-change step's own script changes (a `then` getter, read while a CSS animation's ready promise is
/// resolved; the flush's second pass publishes it) is counted as a batch is: a 17th heavy box made there, by a class or
/// by an inline style, stops the widget.
WR_TEST(testTheStyleStepsOwnChangesAreCounted) {
    for (const bool inlineStyle : {false, true}) {
        RenderEnv env(page(".f{filter:blur(1px)} @keyframes t{to{transform:translateX(4px)}} .a{animation:t 1s}",
                           "<div class=bx>" + boxes(16, "f") + "<i id=x></i><i id=a></i></div>"));
        CHECK(running(env));
        env.env().eval(std::string("Object.defineProperty(Animation.prototype, 'then', {configurable: true, get() {"
                                   " if (this instanceof CSSAnimation && !window.once) { window.once = true; ") +
                       (inlineStyle ? "$('x').style.filter = 'blur(1px)';" : "$('x').className = 'f';") +
                       " } }}); $('a').className = 'a'; 1");
        frames(env, 3);
        if (env.env().runtime().stopReason() == wr::StopReason::None) {
            std::printf("    getter ran, #x's filter: %s\n", env.env().eval("window.once + ' ' + getComputedStyle($('x')).filter").c_str());
        }
        CHECK(stoppedForPaint(env, kSeventeen));
    }
}

/// A Text emptied in place (its data set to '') restyles its parent by :empty, with no attribute changed and no node
/// inserted: what the patch restyled is counted.
WR_TEST(testARestyleByEmptyIsCounted) {
    std::string items;
    for (int i = 0; i < 17; i++) {
        items += "<i class=e>t</i>";
    }
    RenderEnv env(page(".e:empty{filter:blur(1px)}", "<div class=bx id=bx>" + items + "</div>"));
    CHECK(running(env));
    env.env().eval("for (const i of $('bx').children) i.firstChild.data = ''; 1");
    const bool stopped = flushStops(env);
    if (!stopped) {
        std::printf("    filter after: %s\n", env.env().eval("getComputedStyle($('bx').children[0]).filter").c_str());
    }
    CHECK(stopped);
    CHECK(stoppedForPaint(env, kSeventeen));
}

namespace {

/// Each box shadow of `tree` by its colour (r.g.b): whether a ::before or an ::after drew it.
std::map<std::string, bool> shadowsByColor(const wr::LayerTree& tree) {
    std::map<std::string, bool> out;
    std::vector<const wr::Layer*> stack{&tree.root()};
    while (!stack.empty()) {
        const wr::Layer* layer = stack.back();
        stack.pop_back();
        for (const auto& entry : layer->entries) {
            if (const wr::PaintItem* item = std::get_if<wr::PaintItem>(&entry)) {
                if (item->kind == wr::PaintItem::Kind::BoxShadow) {
                    const auto& shadow = std::get<wr::BoxShadowItem>(item->payload).shadow;
                    out[std::to_string(int(shadow.color.red)) + '.' + std::to_string(int(shadow.color.green)) + '.' +
                        std::to_string(int(shadow.color.blue))] = shadow.generated;
                }
            } else {
                stack.push_back(std::get<std::unique_ptr<wr::Layer>>(entry).get());
            }
        }
    }
    return out;
}

} // namespace

/// The frame a paint stop freezes draws no pseudo-element's box shadow, as upstream's `::before, ::after { box-shadow:
/// none }`: each shadow in the published tree says whether a ::before or an ::after drew it (twidget edit 119), block
/// or inline, outset or inset, as the recorder's oracle says, and after a patch that restyles one.
WR_TEST(testAShadowSaysWhetherAPseudoElementDrewIt) {
    RenderEnv env(page(".s{box-shadow:0 0 0 2px rgb(255,0,0)} .s::before{content:'';display:block;height:4px;"
                       "box-shadow:0 0 0 1px rgb(0,0,255)} .s::after{content:'a';box-shadow:inset 0 0 0 1px rgb(0,255,0)}"
                       " .t::before{box-shadow:0 0 0 1px rgb(0,0,128)}",
                       "<div class=s id=s>x</div>"));
    const std::map<std::string, bool> expected{{"255.0.0", false}, {"0.0.255", true}, {"0.255.0", true}};
    CHECK(env.render().layerTree() && shadowsByColor(*env.render().layerTree()) == expected);
    CHECK(env.render().recordForTesting() && shadowsByColor(*env.render().recordForTesting()) == expected);
    env.env().eval("$('s').className = 's t'; 1");
    CHECK(!flushStops(env));
    const std::map<std::string, bool> patched{{"255.0.0", false}, {"0.0.128", true}, {"0.255.0", true}};
    CHECK(env.render().layerTree() && shadowsByColor(*env.render().layerTree()) == patched);
    CHECK(env.render().recordForTesting() && shadowsByColor(*env.render().recordForTesting()) == patched);
}
