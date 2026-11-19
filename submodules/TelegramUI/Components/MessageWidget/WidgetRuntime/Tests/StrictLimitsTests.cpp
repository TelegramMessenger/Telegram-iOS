// widget-sandbox v0.3.0, "Strict limits from the start": a counted cap passed stops the widget with upstream's reason
// (StopReason::Limit, Runtime::stopDetail), and the last published tree stays, as the bubble keeps its last render.
// The caps are judged on the render build, over what the renderer's copy holds (the plan's R-counting). Compat keeps
// the caps from before v0.3.0 and drops instead of stopping.
#include <pthread.h>

#include <string>

#include "Sources/Render/LayerTree.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/Errors.h"
#include "Tests/HostHarness.h"
#include "Tests/RenderHarness.h"

using wr_test::RenderEnv;

namespace {

std::string page(const std::string& head, const std::string& body) {
    return "<!doctype html><html><head>" + head + "</head><body>" + body +
           "<script>window.$ = id => document.getElementById(id);"
           "window.h = id => $(id).getBoundingClientRect().height;"
           "window.cs = id => getComputedStyle($(id)).color;</script></body></html>";
}

/// render().flush(); true when it stopped the widget.
bool flushStops(RenderEnv& env) {
    try {
        env.flush();
    } catch (const wr::Aborted&) {
        return true;
    }
    return false;
}

std::string treeDump(RenderEnv& env) {
    const auto tree = env.render().layerTree();
    return tree ? tree->dump() : std::string();
}

bool stoppedWith(RenderEnv& env, const std::string& detail) {
    const bool same = env.env().runtime().stopReason() == wr::StopReason::Limit && env.env().runtime().stopDetail() == detail;
    if (!same) {
        std::printf("    stopped %d with \"%s\", wanted \"%s\"\n", int(env.env().runtime().stopReason()),
                    env.env().runtime().stopDetail().c_str(), detail.c_str());
    }
    return same;
}

} // namespace

/// limit.text-node: 32,768 units render; 40,000 stop the widget, and the tree from before stays.
WR_TEST(testATextValueAtTheCapRendersAndOnePastItStops) {
    RenderEnv env(page("", "<div id=a style=\"white-space:nowrap;overflow:hidden;width:200px\">x</div>"));
    env.env().eval("$('a').firstChild.data = 'a'.repeat(32768); 1");
    CHECK(!flushStops(env));
    CHECK_EQ(env.env().eval("h('a') > 0"), std::string("true"));
    const std::string before = treeDump(env);
    env.env().eval("$('a').firstChild.data = 'a'.repeat(40000); 1");
    CHECK(flushStops(env));
    CHECK(stoppedWith(env, "Text limit exceeded: a text value of 40000 characters (max 32768)"));
    CHECK_EQ(treeDump(env), before);
}

/// A boot whose markup already passes a cap publishes nothing: the parse's flush stops it.
WR_TEST(testMarkupPastTheCapStopsTheBoot) {
    RenderEnv env(page("", "<div id=a>" + std::string(40000, 'b') + "</div>"));
    CHECK(stoppedWith(env, "Text limit exceeded: a text value of 40000 characters (max 32768)"));
    CHECK(env.render().layerTree() == nullptr);
}

/// limit.text-budget: two texts of 24,576 units fill the document's 49,152 exactly; one more unit stops the widget.
WR_TEST(testTheDocumentsTextPastItsBudgetStops) {
    RenderEnv env(page("", ""));
    env.env().eval("for (let i = 0; i < 2; i++) { const d = document.createElement('div'); d.id = 'd' + i;"
                   " d.textContent = 'a'.repeat(24576); document.body.append(d); } 1");
    CHECK(!flushStops(env));
    CHECK_EQ(env.env().eval("h('d0') > 0 && h('d1') > 0"), std::string("true"));
    const std::string before = treeDump(env);
    env.env().eval("const x = document.createElement('div'); x.textContent = 'x'; document.body.append(x); 1");
    CHECK(flushStops(env));
    CHECK(stoppedWith(env, "Text limit exceeded: the document's text is over 49152 characters"));
    CHECK_EQ(treeDump(env), before);
}

/// The complex-script budget still drops, and never stops: a widget in those scripts needs all of its budget.
WR_TEST(testComplexTextPastItsBudgetIsDroppedNotStopped) {
    RenderEnv env(page("", "<div id=a></div><div id=b></div>"));
    env.env().eval("$('a').textContent = '\xE6\xBC\xA2'.repeat(3000); $('b').textContent = '\xE5\xAD\x97'.repeat(6000); 1");
    CHECK(!flushStops(env));
    CHECK_EQ(env.env().eval("[h('a') > 0, h('b')].join()"), std::string("true,0"));
    CHECK(env.env().runtime().stopReason() == wr::StopReason::None);
}

/// widget-sandbox v0.6.0 (the tweb team's first finding): the document's totals are compared once the whole batch is
/// applied, never op by op. A 30 K subtree replaced by another in one task (`innerHTML`) never holds both texts, and two
/// sheets rewritten in one task are judged by what they hold at its end (300 + 100 rules, though the first written made
/// 500 with the other's old 200 for a moment). Our flush sees only the batch's end, so it always did.
WR_TEST(testTotalsAreJudgedAfterTheBatch) {
    std::string css200, css150, css300, css100;
    for (int i = 0; i < 300; i++) {
        const std::string rule = ".r" + std::to_string(i) + "{color:red}";
        css300 += rule;
        css200 += i < 200 ? rule : "";
        css150 += i < 150 ? rule : "";
        css100 += i < 100 ? rule : "";
    }
    RenderEnv env(page("<style id=s1>" + css200 + "</style><style id=s2>" + css150 + "</style>",
                       "<div id=a style=\"white-space:nowrap;overflow:hidden;width:200px\"></div>"));
    env.env().eval("$('a').innerHTML = '<p>' + 'a'.repeat(30000) + '</p>'; 1");
    CHECK(!flushStops(env));
    env.env().eval("$('a').innerHTML = '<p>' + 'b'.repeat(30000) + '</p>'; 1");
    CHECK(!flushStops(env));
    env.env().eval("$('s2').textContent = '" + css300 + "'; $('s1').textContent = '" + css100 + "'; 1");
    CHECK(!flushStops(env));
    CHECK(env.env().runtime().stopReason() == wr::StopReason::None);
}

/// The tweb team's second finding: a subtree in a complex script replaced in one task keeps its text, as the complex-script
/// budget (8,192 units) sees only the new text: 5,000 units replaced by 5,000 others render.
WR_TEST(testComplexTextReplacedInOneTaskIsKept) {
    RenderEnv env(page("", "<div id=a></div>"));
    env.env().eval("$('a').textContent = '\xE6\xBC\xA2'.repeat(5000); 1");
    CHECK(!flushStops(env));
    CHECK_EQ(env.env().eval("h('a') > 0"), std::string("true"));
    env.env().eval("$('a').replaceChildren(document.createTextNode('\xE5\xAD\x97'.repeat(5000))); 1");
    CHECK(!flushStops(env));
    CHECK_EQ(env.env().eval("h('a') > 0"), std::string("true"));
}

/// The tweb team's third finding: the cap of 64 live script animations counts script animations only; CSS animations a
/// script controls through getAnimations() stay the stylesheet's. 70 paused CSS animations beside 64 script ones post no
/// `animation-limit`; a 65th script animation does.
WR_TEST(testTheAnimationCapCountsScriptAnimationsOnly) {
    RenderEnv env(page("<style>@keyframes k{to{transform:scale(1.5)}} .a{animation:k 1s infinite}</style>", ""));
    auto limits = [&] {
        size_t n = 0;
        for (const auto& [kind, detail] : env.env().host().diagnostics) {
            n += kind == "animation-limit";
        }
        return n;
    };
    env.env().eval("for (let i = 0; i < 70; i++) { const d = document.createElement('div'); d.className = 'a'; document.body.append(d); }"
                   " for (const a of document.getAnimations()) a.pause();"
                   " for (let i = 0; i < 64; i++) { const d = document.createElement('div'); document.body.append(d);"
                   " d.animate([{transform: 'none'}, {transform: 'scale(2)'}], 1000); } 1");
    for (int i = 0; i < 3; i++) {
        env.env().frame(16);
    }
    CHECK_EQ(env.env().eval("String(document.getAnimations().length)"), std::string("134"));
    CHECK_EQ(limits(), size_t(0));
    env.env().eval("document.body.lastChild.animate([{left: '0px'}, {left: '9px'}], 1000); 1");
    for (int i = 0; i < 3; i++) {
        env.env().frame(16);
    }
    CHECK_EQ(limits(), size_t(1));
}

namespace {

/// The document's nodes as widget-sandbox v0.6.0 counts them: elements, Texts and Comments (not the doctype).
const char* const kCountNodes = "window.countNodes = () => { let c = 0; const walk = n => { for (const k of n.childNodes) {"
                                " if (k.nodeType === 1 || k.nodeType === 3 || k.nodeType === 8) { c++; walk(k); } } };"
                                " walk(document); return c; }; 1";

} // namespace

/// limit.nodes (widget-sandbox v0.6.0): at most 2000 nodes in the document once a batch is applied. A task that reaches
/// 2000 runs; one more stops the widget with upstream's reason, and the tree from before stays.
WR_TEST(test2000NodesRunAnd2001Stop) {
    RenderEnv env(page("", "<div id=box></div>"));
    env.env().eval(kCountNodes);
    env.env().eval("const need = 2000 - countNodes(); for (let i = 0; i < need; i++) $('box').appendChild(document.createElement('i')); 1");
    CHECK(!flushStops(env));
    CHECK_EQ(env.env().eval("String(countNodes())"), std::string("2000"));
    const std::string before = treeDump(env);
    env.env().eval("$('box').appendChild(document.createTextNode('x')); 1");
    CHECK(flushStops(env));
    CHECK(stoppedWith(env, "Node limit exceeded: 2001 nodes in the document (max 2000)"));
    CHECK_EQ(treeDump(env), before);
}

/// Moving nodes within the document changes nothing: 1900 nodes re-sorted in 50 tasks run (04-live-poll's per-tick
/// appendChild).
WR_TEST(testMovesDoNotCountTwice) {
    RenderEnv env(page("", "<div id=box></div>"));
    env.env().eval(kCountNodes);
    env.env().eval("const need = 1900 - countNodes(); for (let i = 0; i < need; i++) $('box').appendChild(document.createElement('i')); 1");
    CHECK(!flushStops(env));
    for (int t = 0; t < 50; t++) {
        env.env().eval("for (const e of [...$('box').children].reverse()) $('box').appendChild(e); 1");
        CHECK(!flushStops(env));
    }
    CHECK(env.env().runtime().stopReason() == wr::StopReason::None);
}

/// Nodes outside the document are no nodes of the document: 5000 elements in a detached div run; inserted, they stop.
WR_TEST(testDetachedNodesDoNotCount) {
    RenderEnv env(page("", ""));
    env.env().eval("window.held = document.createElement('div'); for (let i = 0; i < 5000; i++) held.appendChild(document.createElement('i')); 1");
    CHECK(!flushStops(env));
    env.env().eval("document.body.appendChild(held); 1");
    CHECK(flushStops(env));
    CHECK(env.env().runtime().stopReason() == wr::StopReason::Limit);
    CHECK(env.env().runtime().stopDetail().rfind("Node limit exceeded: ", 0) == 0);
}

/// The count is the batch's end: 1900 nodes replaced by 1900 others in one task (innerHTML) never hold both.
WR_TEST(testABatchThatRemovesAsMuchAsItAddsRuns) {
    RenderEnv env(page("", "<div id=box></div>"));
    env.env().eval("$('box').innerHTML = '<i></i>'.repeat(1900); 1");
    CHECK(!flushStops(env));
    env.env().eval("$('box').innerHTML = '<b></b>'.repeat(1900); 1");
    CHECK(!flushStops(env));
    CHECK(env.env().runtime().stopReason() == wr::StopReason::None);
}

/// A parsed document past the cap stops at the boot's build, before any script.
WR_TEST(testAParsedDocumentPastTheCapStops) {
    std::string body;
    for (int i = 0; i < 2100; i++) {
        body += "<i></i>";
    }
    RenderEnv env("<!doctype html><html><head></head><body>" + body + "</body></html>");
    CHECK(env.env().runtime().stopReason() == wr::StopReason::Limit);
    CHECK(env.env().runtime().stopDetail().rfind("Node limit exceeded: ", 0) == 0);
}

/// Nodes added where nothing renders count too (upstream counts every batch): under an element nested past the render's
/// depth (256) a batch journals nothing, and 1800 elements there stop the widget.
WR_TEST(testNodesWhereNothingRendersCount) {
    RenderEnv env(page("", ""));
    env.env().eval("{ let p = document.body; for (let i = 0; i < 300; i++) p = p.appendChild(document.createElement('div')); p.id = 'deepest'; } 1");
    CHECK(!flushStops(env));
    env.env().eval("for (let i = 0; i < 1800; i++) $('deepest').appendChild(document.createElement('i')); 1");
    CHECK(flushStops(env));
    CHECK(env.env().runtime().stopReason() == wr::StopReason::Limit);
    CHECK(env.env().runtime().stopDetail().rfind("Node limit exceeded: ", 0) == 0);
}

/// Compat counts no nodes (the stress kit's measuring runs).
WR_TEST(testCompatHasNoNodeCap) {
    wr_test::ScopedLimits compat(wr::Limits::compat());
    RenderEnv env(page("", "<div id=box></div>"));
    env.env().eval("for (let i = 0; i < 3000; i++) $('box').appendChild(document.createElement('i')); 1");
    CHECK(!flushStops(env));
    CHECK(env.env().runtime().stopReason() == wr::StopReason::None);
}

namespace {

/// A chain of `levels` divs under `parent` (an expression), each in the one before; the last gets id `deepest`.
std::string chain(const std::string& parent, int levels) {
    return "{ let p = " + parent + "; for (let i = 0; i < " + std::to_string(levels) +
           "; i++) p = p.appendChild(document.createElement('div')); p.id = 'deepest'; } 1";
}

// Runs `body` on a thread with a 512 KiB stack (a quarter of what a pool thread gives a widget's native code) and waits
// for it. AddressSanitizer's frames take several times as much, so an instrumented run gets the pool's 2 MiB.
#if defined(__has_feature)
#if __has_feature(address_sanitizer)
#define WR_STRICT_TEST_STACK (2 * 1024 * 1024)
#endif
#endif
#ifndef WR_STRICT_TEST_STACK
#define WR_STRICT_TEST_STACK (512 * 1024)
#endif
void runOnSmallStack(void (*body)()) {
    pthread_attr_t attributes;
    pthread_attr_init(&attributes);
    pthread_attr_setstacksize(&attributes, WR_STRICT_TEST_STACK);
    pthread_t thread;
    auto run = [](void* argument) -> void* {
        (*static_cast<void (**)()>(argument))();
        return nullptr;
    };
    const int status = pthread_create(&thread, &attributes, run, &body);
    pthread_attr_destroy(&attributes);
    CHECK_EQ(status, 0);
    if (status == 0) {
        pthread_join(thread, nullptr);
    }
}

} // namespace

/// limit.nesting (widget-sandbox v0.6.5): the document's nodes nest at most 1024 deep once a batch is applied, `<html>`
/// 1 and `<body>` 2. 1022 divs under the body run; one more stops the widget with upstream's reason, and the tree from
/// before stays.
WR_TEST(test1024LevelsRunAnd1025Stop) {
    RenderEnv env(page("", ""));
    env.env().eval(chain("document.body", 1022));
    CHECK(!flushStops(env));
    const std::string before = treeDump(env);
    env.env().eval("$('deepest').appendChild(document.createElement('div')); 1");
    CHECK(flushStops(env));
    CHECK(stoppedWith(env, "Nesting depth limit exceeded: 1025 levels (max 1024)"));
    CHECK_EQ(treeDump(env), before);
}

/// Every node counts a level, as upstream's validator counts every node of its mirror: a Text in the deepest of 1022 divs
/// is 1025 deep (corpus/attacks/deep-nesting ends its chain in one).
WR_TEST(testATextIsALevel) {
    RenderEnv env(page("", ""));
    env.env().eval(chain("document.body", 1022));
    CHECK(!flushStops(env));
    env.env().eval("$('deepest').append('deep'); 1");
    CHECK(flushStops(env));
    CHECK(stoppedWith(env, "Nesting depth limit exceeded: 1025 levels (max 1024)"));
}

/// The depth is the document's as the batch ends: a level past the cap removed in the same task runs.
WR_TEST(testTheDepthIsTheBatchEnd) {
    RenderEnv env(page("", ""));
    env.env().eval(chain("document.body", 1023) + "; $('deepest').remove(); 1");
    CHECK(!flushStops(env));
    CHECK(env.env().runtime().stopReason() == wr::StopReason::None);
}

/// A chain outside the document is no depth of the document: 1100 levels in a detached div run, and so does a chain made
/// in the document and taken out in the same task; inserted, the detached one stops.
WR_TEST(testADetachedChainDoesNotCount) {
    RenderEnv env(page("", ""));
    env.env().eval("window.held = document.createElement('div'); 1");
    env.env().eval(chain("held", 1100));
    CHECK(!flushStops(env));
    env.env().eval("{ const top = document.body.appendChild(document.createElement('div')); " + chain("top", 1100) +
                   "; top.remove(); } 1");
    CHECK(!flushStops(env));
    CHECK(env.env().runtime().stopReason() == wr::StopReason::None);
    env.env().eval("document.body.appendChild(held); 1");
    CHECK(flushStops(env));
    // <html>, <body>, the held div and its 1100.
    CHECK(stoppedWith(env, "Nesting depth limit exceeded: 1103 levels (max 1024)"));
}

/// Upstream's order: past both caps the node cap is the reason.
WR_TEST(testTheNodeCapComesFirst) {
    RenderEnv env(page("", "<div id=box></div>"));
    env.env().eval(chain("$('box')", 1100) + "; for (let i = 0; i < 1000; i++) $('box').appendChild(document.createElement('i')); 1");
    CHECK(flushStops(env));
    CHECK(env.env().runtime().stopReason() == wr::StopReason::Limit);
    CHECK(env.env().runtime().stopDetail().rfind("Node limit exceeded: ", 0) == 0);
}

/// Compat has no depth cap (the stress kit's measuring runs).
WR_TEST(testCompatHasNoDepthCap) {
    wr_test::ScopedLimits compat(wr::Limits::compat());
    RenderEnv env(page("", ""));
    env.env().eval(chain("document.body", 1500));
    CHECK(!flushStops(env));
    CHECK(env.env().runtime().stopReason() == wr::StopReason::None);
}

/// A deep document within the caps runs on a small stack (upstream's deep-dom.test.ts): 1024 levels built by script,
/// moved to another parent and removed, and a chain set through innerHTML, each flushed; the walks that count the caps
/// and the DOM's own do not recurse per level, and the renderer lays out the first 256 (render-limit `depth`).
WR_TEST(testADeepDocumentRunsOnASmallStack) {
    runOnSmallStack([] {
        RenderEnv env(page("", "<div id=r></div><div id=s></div>"));
        env.env().eval(chain("$('r')", 1020));
        CHECK(!flushStops(env));
        CHECK_EQ(env.env().eval("{ let d = 0; for (let n = $('deepest'); n; n = n.parentNode) d++; String(d) }"),
                 std::string("1024"));
        env.env().eval("$('s').appendChild($('r').firstChild); 1");
        CHECK(!flushStops(env));
        env.env().eval("$('s').textContent = 'gone'; 1");
        CHECK(!flushStops(env));
        env.env().eval("$('r').innerHTML = '<b>'.repeat(1019) + '<b id=deepest>x</b>' + '</b>'.repeat(1019); 1");
        CHECK(!flushStops(env));
        // The parse keeps 256 levels of what it builds (ParseLimits::maxDepth) and drops what is deeper, #deepest
        // with it: #r is 3 deep.
        CHECK_EQ(env.env().eval("{ let n = $('r'), d = 3; while (n.firstElementChild) { n = n.firstElementChild; d++; } d + ' ' + ($('deepest') === null) }"),
                 std::string("259 true"));
        CHECK(env.env().runtime().stopReason() == wr::StopReason::None);
    });
}

/// limit.attribute: a 6 K data-* attribute reaches the renderer (auto/19); one of 9,000 units stops the widget.
WR_TEST(testAnAttributePastTheCapStops) {
    RenderEnv env(page("<style>[data-big]{color:rgb(9,9,9)}</style>", "<p id=p>t</p>"));
    env.env().eval("$('p').setAttribute('data-big', 'z'.repeat(6144)); 1");
    CHECK(!flushStops(env));
    CHECK_EQ(env.env().eval("cs('p')"), std::string("rgb(9, 9, 9)"));
    const std::string before = treeDump(env);
    env.env().eval("$('p').setAttribute('data-x', 'x'.repeat(9000)); 1");
    CHECK(flushStops(env));
    CHECK(stoppedWith(env, "Attribute limit exceeded: a value of 9000 characters (max 8192)"));
    CHECK_EQ(treeDump(env), before);
}

/// The attribute cap is every attribute's, an inline style's and a src's included.
WR_TEST(testAnInlineStyleOrASourcePastTheCapStops) {
    {
        RenderEnv env(page("", "<p id=p>t</p>"));
        env.env().eval("$('p').setAttribute('style', 'color:red;/*' + 'x'.repeat(9000) + '*/'); 1");
        CHECK(flushStops(env));
        CHECK(stoppedWith(env, "Attribute limit exceeded: a value of 9014 characters (max 8192)"));
    }
    {
        RenderEnv env(page("", "<img id=i alt=''>"));
        env.env().eval("$('i').src = 'data:image/png;base64,' + 'A'.repeat(9000); 1");
        CHECK(flushStops(env));
        CHECK(stoppedWith(env, "Attribute limit exceeded: a value of 9022 characters (max 8192)"));
    }
}

/// A canvas string and Path2D data are text values too: past 32,768 units the call stops the widget.
WR_TEST(testACanvasStringOrPathDataPastTheCapStops) {
    {
        RenderEnv env(page("", "<canvas id=c></canvas>"));
        CHECK_EQ(env.env().eval("$('c').getContext('2d').fillText('a'.repeat(32768), 0, 10); 1"), std::string("1"));
        CHECK_EQ(env.env().eval("$('c').getContext('2d').fillText('a'.repeat(40000), 0, 10); 1"), std::string("ABORTED"));
        CHECK(stoppedWith(env, "Text limit exceeded: a text value of 40000 characters (max 32768)"));
    }
    {
        RenderEnv env(page("", ""));
        CHECK_EQ(env.env().eval("new Path2D('M0 0' + ' L1 1'.repeat(8000)); 1"), std::string("ABORTED"));
        CHECK(stoppedWith(env, "Text limit exceeded: a text value of 40004 characters (max 32768)"));
    }
}

/// Compat keeps the caps from before v0.3.0 and never stops on one: the stress kit's measuring runs.
WR_TEST(testCompatKeepsTheOldTextCapsAndDrops) {
    wr_test::ScopedLimits compat(wr::Limits::compat());
    RenderEnv env(page("<style>[data-x]{color:rgb(9,9,9)}</style>", "<div id=a>x</div><p id=p>t</p>"));
    env.env().eval("$('a').firstChild.data = 'a'.repeat(40000); $('p').setAttribute('data-x', 'x'.repeat(9000)); 1");
    CHECK(!flushStops(env));
    CHECK_EQ(env.env().eval("[h('a') > 0, cs('p')].join()"), std::string("true,rgb(9, 9, 9)"));
    env.env().eval("$('a').firstChild.data = 'a'.repeat(65537); 1");
    CHECK(!flushStops(env));
    CHECK_EQ(env.env().eval("h('a')"), std::string("0"));
    CHECK(env.env().runtime().stopReason() == wr::StopReason::None);
}

/// A text far past the cap on a tight heap still stops with the text Limit at the flush, never Memory: the DOM's hold on
/// the script's 5 MB string costs nothing more on QuickJS, where the heap is the account and a String made from an
/// engine string views it (spec §6, the M1 final review's I2). The heap gets 2 MiB of room over what holds the string
/// (a fixed limit is not exact: QuickJS charges a block's usable size, which the allocator's history changes).
WR_QUICKJS_ONLY(testAHugeTextStopsWithTheTextLimitNotMemory) {
    for (const char* set : {"$('a').firstChild.data = big; 1", "$('a').textContent = big; 1"}) {
        RenderEnv env(page("", "<div id=a>x</div>"));
        CHECK_EQ(env.env().eval("globalThis.big = 'a'.repeat(5000000); 1"), std::string("1"));
        env.env().runtime().setMemoryLimitForTesting(env.env().runtime().memoryUsedForTesting() + (size_t(2) << 20));
        CHECK_EQ(env.env().eval(set), std::string("1"));
        CHECK(flushStops(env));
        CHECK(stoppedWith(env, "Text limit exceeded: a text value of 5000000 characters (max 32768)"));
    }
}
