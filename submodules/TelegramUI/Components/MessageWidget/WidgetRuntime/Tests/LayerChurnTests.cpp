// The flush probe (RenderTree::FlushProbe) and the churn metric it feeds (Tests/LayerChurn.h): the layers a flush
// re-creates though their element did not change.
#include <cstdio>
#include <memory>
#include <set>
#include <string>
#include <vector>

#include <litehtml/document.h>

#include "Sources/Host/HostState.h"
#include "Sources/Render/RenderTree.h"
#include "Sources/Support/Errors.h"
#include "Tests/IncrementalEdits.h"
#include "Tests/LayerChurn.h"
#include "Tests/RenderHarness.h"

using wr_test::RenderEnv;

namespace {

struct RecordingProbe final : wr::RenderTree::FlushProbe {
    int before = 0;
    int after = 0;
    void beforeFlush(const wr::RenderTree&) override { before++; }
    void afterPublish(const wr::RenderTree&) override { after++; }
};

void run(RenderEnv& env, const std::string& script) {
    CHECK_EQ(env.env().eval("(() => { " + script + "; })(); 'ok'"), std::string("ok"));
}

// The NodeKey of the rendered element whose id is `id`, 0 when there is none.
wr::NodeKey keyOfId(RenderEnv& env, const char* id) {
    for (const auto& [node, entry] : env.render().publishedBuild().nodes) {
        if (entry.element && std::string(entry.element->get_attr("id", "")) == id) {
            return entry.key;
        }
    }
    return 0;
}

// The litehtml element of the rendered element whose id is `id`, null when there is none.
std::shared_ptr<litehtml::element> elementOfId(RenderEnv& env, const char* id) {
    for (const auto& [node, entry] : env.render().publishedBuild().nodes) {
        if (entry.element && std::string(entry.element->get_attr("id", "")) == id) {
            return entry.element;
        }
    }
    return nullptr;
}

// The live render items of the rendered elements whose ids are `ids`, in order (null for none). Held, so that an item
// made again cannot take a kept one's address.
std::vector<std::shared_ptr<litehtml::render_item>> itemsOf(RenderEnv& env, std::initializer_list<const char*> ids) {
    std::vector<std::shared_ptr<litehtml::render_item>> out;
    for (const char* id : ids) {
        std::shared_ptr<litehtml::render_item> item;
        for (const auto& [node, entry] : env.render().publishedBuild().nodes) {
            if (entry.element && std::string(entry.element->get_attr("id", "")) == id) {
                item = env.render().document()->live_item(*entry.element);
                break;
            }
        }
        CHECK(item != nullptr);
        out.push_back(std::move(item));
    }
    return out;
}

const char* const kList = "<!doctype html><body><ul id=l><li id=a>a</li><li id=b>b</li><li id=c>c</li></ul></body>";

// The churn of one script and flush on a fresh env of `page`, measured by a probe installed after the boot.
struct Measured {
    wr_test::ChurnProbe probe;
    std::set<wr::NodeKey> keys(RenderEnv& env, std::initializer_list<const char*> ids) {
        std::set<wr::NodeKey> out;
        for (const char* id : ids) {
            out.insert(keyOfId(env, id));
        }
        return out;
    }
};

} // namespace

// The probe is told before each flush after the boot that has a journal to apply, and after it published; a flush with
// nothing to apply tells it nothing, and one that stops the widget only before.
WR_TEST(testTheFlushProbeSeesEveryFlushAfterTheBoot) {
    RenderEnv env("<!doctype html><body><p id=p>t</p><p id=i title=abc>abc</p></body>");
    RecordingProbe probe;
    env.render().setFlushProbeForTesting(&probe);
    run(env, "document.getElementById('p').firstChild.data = 'u'");
    env.flush();
    CHECK_EQ(probe.before, 1);
    CHECK_EQ(probe.after, 1);
    env.flush();
    CHECK_EQ(probe.before, 1);
    CHECK_EQ(probe.after, 1);
    env.render().setPatchStepCapForTesting(0);
    run(env, "document.getElementById('i').setAttribute('title', 'abcdef')");
    try {
        env.flush();
    } catch (const wr::Aborted&) {
    }
    CHECK(env.env().runtime().stopReason() == wr::StopReason::Internal);
    CHECK_EQ(probe.before, 2);
    CHECK_EQ(probe.after, 1);
    env.render().setFlushProbeForTesting(nullptr);
}

// A block-level item appended to a list links its own render subtree (twidget edit 89): the list and its other items
// keep their render items and layers.
WR_TEST(testAppendingAListItemChurnsNothing) {
    RenderEnv env(kList);
    Measured m;
    const auto items = itemsOf(env, {"l", "a", "b", "c"});
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "const li = document.createElement('li'); li.textContent = 'd'; document.getElementById('l').append(li)");
    env.flush();
    CHECK_EQ(m.probe.flushes(), size_t(1));
    CHECK_EQ(m.probe.last().churned, size_t(0));
    CHECK_EQ(m.probe.last().removed, size_t(0));
    CHECK(m.probe.last().inserted > 0);
    CHECK(itemsOf(env, {"l", "a", "b", "c"}) == items);
    env.render().setFlushProbeForTesting(nullptr);
}

// A removed item's layers go (no churn: it renders no more); the rest keep theirs, and their render items.
WR_TEST(testRemovingAListItemChurnsNothing) {
    RenderEnv env(kList);
    Measured m;
    const auto items = itemsOf(env, {"l", "a", "c"});
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "document.getElementById('b').remove()");
    env.flush();
    CHECK_EQ(m.probe.last().churned, size_t(0));
    CHECK(m.probe.last().removed > 0);
    CHECK(itemsOf(env, {"l", "a", "c"}) == items);
    env.render().setFlushProbeForTesting(nullptr);
}

// A moved node keeps its NodeKey: within its parent with its entry (twidget edit 110), to another parent where the
// structure patch builds it again, as a node kept by a replaced document element does: the selectable text follows Text
// nodes by key, and the churn metric elements.
WR_TEST(testAMovedNodeKeepsItsKey) {
    RenderEnv env("<!doctype html><body><ul id=l><li id=a>a</li><li id=b>b</li><li id=c>c</li></ul><ul id=m></ul></body>");
    const wr::NodeKey before = keyOfId(env, "c");
    CHECK(before != 0);
    run(env, "const l = document.getElementById('l'); l.insertBefore(document.getElementById('c'), document.getElementById('a'))");
    env.flush();
    CHECK_EQ(keyOfId(env, "c"), before);
    run(env, "document.getElementById('m').append(document.getElementById('c'))");
    env.flush();
    CHECK_EQ(keyOfId(env, "c"), before);
}

// A node moved within its parent keeps its entry, its litehtml element, its render items and its layers (the design's
// Goal 4, twidget edit 110): no churn, nothing removed, its siblings' and its own render items the same.
WR_TEST(testMovingAListItemKeepsItsLayers) {
    RenderEnv env(kList);
    Measured m;
    const auto items = itemsOf(env, {"l", "a", "b", "c"});
    const std::weak_ptr<litehtml::element> c = elementOfId(env, "c");
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "const l = document.getElementById('l'); l.insertBefore(document.getElementById('c'), document.getElementById('a'))");
    env.flush();
    CHECK_EQ(m.probe.last().churned, size_t(0));
    CHECK_EQ(m.probe.last().removed, size_t(0));
    CHECK(itemsOf(env, {"l", "a", "b", "c"}) == items);
    CHECK(c.lock() == elementOfId(env, "c"));
    env.render().setFlushProbeForTesting(nullptr);
}

// 04-live-poll's re-sort: every option appended again in sorted order each tick, the order often unchanged: whether it
// changes or not, no churn, nothing removed, every option's render item kept.
WR_TEST(testAReSortKeepsEveryLayer) {
    RenderEnv env("<!doctype html><style>.opt{position:relative;border-radius:12px;overflow:hidden;border:1px solid #ccc;"
                  "margin-bottom:8px;background:#fff} .fill{position:absolute;left:0;top:0;bottom:0;background:#cfc}"
                  " .row{position:relative;display:flex}</style><body><div id=o>"
                  "<div class=opt id=a><div class=fill style='width:10%'></div><div class=row><span>a</span></div></div>"
                  "<div class=opt id=b><div class=fill style='width:20%'></div><div class=row><span>b</span></div></div>"
                  "<div class=opt id=c><div class=fill style='width:30%'></div><div class=row><span>c</span></div></div>"
                  "</div></body>");
    Measured m;
    const auto items = itemsOf(env, {"o", "a", "b", "c"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* order : {"['a','b','c']", "['c','a','b']", "['c','a','b']", "['b','c','a']"}) {
        run(env, std::string("const o = document.getElementById('o'); for (const id of ") + order +
                     ") o.appendChild(document.getElementById(id))");
        env.flush();
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK_EQ(m.probe.last().removed, size_t(0));
        CHECK(itemsOf(env, {"o", "a", "b", "c"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// An item inserted first into an ordered list numbers the others again in place: their markers are re-captured, their
// layers and render items kept.
WR_TEST(testInsertingIntoAnOrderedListChurnsNothing) {
    RenderEnv env("<!doctype html><body><ol id=l start=3><li id=a>a</li><li id=b>b</li><li id=c>c</li></ol></body>");
    Measured m;
    const auto items = itemsOf(env, {"l", "a", "b", "c"});
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "const li = document.createElement('li'); li.textContent = 'z'; document.getElementById('l').prepend(li)");
    env.flush();
    CHECK_EQ(m.probe.last().churned, size_t(0));
    CHECK_EQ(m.probe.last().removed, size_t(0));
    CHECK(itemsOf(env, {"l", "a", "b", "c"}) == items);
    env.render().setFlushProbeForTesting(nullptr);
}

// A child appended under <html> beside the body links under the root render item, which stays, as does the body's.
WR_TEST(testAnHtmlChildIsLinked) {
    RenderEnv env("<!doctype html><body id=y><p id=p>t</p></body>");
    Measured m;
    const std::shared_ptr<litehtml::render_item> root = env.render().document()->root_render();
    const auto items = itemsOf(env, {"y", "p"});
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "document.documentElement.append(document.createElement('div'))");
    env.flush();
    CHECK_EQ(m.probe.last().churned, size_t(0));
    CHECK_EQ(m.probe.last().removed, size_t(0));
    CHECK(env.render().document()->root_render() == root);
    CHECK(itemsOf(env, {"y", "p"}) == items);
    env.render().setFlushProbeForTesting(nullptr);
}

// An element whose outer box changes is excused with its subtree (the <span>); its sibling under the replaced boundary
// (a grid, whose children no link takes) is not.
WR_TEST(testABoxChangeExcusesItsSubtree) {
    RenderEnv env("<!doctype html><body><div style='display:grid'><div id=a>a</div><div id=b><span id=s>b</span></div>"
                  "</div></body>");
    Measured m;
    const std::set<wr::NodeKey> sibling = m.keys(env, {"a"});
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "document.getElementById('b').style.display = 'flex'");
    env.flush();
    CHECK(m.probe.last().removed > 0);
    CHECK(m.probe.last().churnedKeys == sibling);
    env.render().setFlushProbeForTesting(nullptr);
}

// The box rule alone excuses what is under a changed element: a <p> in a bordered wrapper (the wrapper has a key) and in
// a plain one (no layer of its own, so no key) is excused when the wrapper's display changes, its sibling (under a
// grid, whose children no link takes) is not.
WR_TEST(testABoxChangeExcusesAWrappersSubtree) {
    for (const char* wrapper : {"<div id=b style='border:1px solid'>", "<div id=b>"}) {
        RenderEnv env(std::string("<!doctype html><body><div style='display:grid'><div id=a>a</div>") + wrapper +
                      "<p id=p>b</p></div></div></body>");
        Measured m;
        const std::set<wr::NodeKey> sibling = m.keys(env, {"a"});
        env.render().setFlushProbeForTesting(&m.probe);
        run(env, "document.getElementById('b').style.display = 'flex'");
        env.flush();
        CHECK(m.probe.last().removed > 0);
        if (m.probe.last().churnedKeys != sibling) {
            std::printf("  %s: %zu churned elements, not only the sibling\n", wrapper, m.probe.last().churnedKeys.size());
        }
        CHECK(m.probe.last().churnedKeys == sibling);
        env.render().setFlushProbeForTesting(nullptr);
    }
}

// A change of an inline context's children excuses its runs (here re-created with the paragraph's boundary: a span
// holding a block inserted, which twidget edit 95 does not link).
WR_TEST(testAChildChangeExcusesItsInlineContext) {
    RenderEnv env("<!doctype html><body><p id=p>one <b>two</b></p><p id=q>q</p></body>");
    Measured m;
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "const s = document.createElement('span'); s.innerHTML = '<div>three</div>';"
             " document.getElementById('p').append(s)");
    env.flush();
    CHECK(m.probe.last().removed > 0);
    CHECK_EQ(m.probe.last().churned, size_t(0));
    env.render().setFlushProbeForTesting(nullptr);
}

// A restyle of an inline element is no change of its inline context's content: the line's runs re-created with the
// paragraph's boundary count.
WR_TEST(testARestyledInlineChurnsItsLine) {
    RenderEnv env("<!doctype html><body><p id=p>one <b id=b>two</b></p><p id=q>q</p></body>");
    Measured m;
    const std::set<wr::NodeKey> line = m.keys(env, {"p"});
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "document.getElementById('b').style.whiteSpace = 'pre'");
    env.flush();
    CHECK(m.probe.last().removed > 0);
    CHECK(m.probe.last().churnedKeys == line);
    env.render().setFlushProbeForTesting(nullptr);
}

// A layer that goes and is not made again (a background removed, a group that ends) is no churn.
WR_TEST(testADroppedLayerIsNotChurn) {
    const char* const cases[][2] = {
        {"<div id=d style='background:red'>text</div>", "document.getElementById('d').style.background = 'none'"},
        {"<div id=d style='opacity:.5'>text</div>", "document.getElementById('d').style.opacity = '1'"},
    };
    for (const auto& c : cases) {
        RenderEnv env(std::string("<!doctype html><body>") + c[0] + "</body>");
        Measured m;
        env.render().setFlushProbeForTesting(&m.probe);
        run(env, c[1]);
        env.flush();
        CHECK(m.probe.last().removed > 0);
        if (m.probe.last().churned != 0) {
            std::printf("  %s: %zu churned\n", c[1], m.probe.last().churned);
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        env.render().setFlushProbeForTesting(nullptr);
    }
}

// A change that renders nothing re-creates nothing.
WR_TEST(testAScriptChurnsNothing) {
    RenderEnv env(kList);
    Measured m;
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "const s = document.createElement('script'); s.textContent = '1'; document.body.append(s)");
    env.flush();
    CHECK_EQ(m.probe.last().removed, size_t(0));
    CHECK_EQ(m.probe.last().inserted, size_t(0));
    CHECK_EQ(m.probe.last().churned, size_t(0));
    env.render().setFlushProbeForTesting(nullptr);
}

// A flush that stops the widget adds nothing to the measure.
WR_TEST(testAStoppedFlushCountsNothing) {
    RenderEnv env(kList);
    Measured m;
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "const li = document.createElement('li'); li.textContent = 'd'; document.getElementById('l').append(li)");
    env.flush();
    CHECK_EQ(m.probe.flushes(), size_t(1));
    const size_t churned = m.probe.total().churned;
    const size_t removed = m.probe.total().removed;
    env.render().setPatchStepCapForTesting(0);
    run(env, "document.getElementById('a').setAttribute('title', 'abcdef')");
    try {
        env.flush();
    } catch (const wr::Aborted&) {
    }
    CHECK_EQ(m.probe.flushes(), size_t(1));
    CHECK_EQ(m.probe.total().churned, churned);
    CHECK_EQ(m.probe.total().removed, removed);
    env.render().setFlushProbeForTesting(nullptr);
}

// The churn is summed by the fork's reason for replacing render subtrees: a table cell outside a table is not linked
// (twidget edit 89's refusals), so the list is replaced and its other items' layers re-created under that reason.
WR_TEST(testChurnIsBucketedByReason) {
    RenderEnv env(kList);
    Measured m;
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "const td = document.createElement('td'); td.textContent = 'd'; document.getElementById('l').append(td)");
    env.flush();
    const char* const reason = "structure: insert: a table part outside a table";
    CHECK_EQ(m.probe.byReason().count(reason), size_t(1));
    CHECK(m.probe.total().churned > 0);
    if (m.probe.byReason().count(reason)) {
        CHECK_EQ(m.probe.byReason().at(reason).churned, m.probe.total().churned);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// A node moved to another parent is built again there: its re-created layers are counted apart, under "(moved)" (the
// design's Step 5), whatever the flush's reason.
WR_TEST(testAMoveIsBucketedAsMoved) {
    RenderEnv env("<!doctype html><body><ul id=l><li id=a>a</li><li id=b>b</li><li id=c>c</li></ul><ul id=m></ul></body>");
    Measured m;
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "document.getElementById('m').append(document.getElementById('c'))");
    env.flush();
    CHECK(m.probe.total().churned > 0);
    CHECK_EQ(m.probe.byReason().count("(moved)"), size_t(1));
    if (m.probe.byReason().count("(moved)")) {
        CHECK_EQ(m.probe.byReason().at("(moved)").churned, m.probe.total().churned);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// An element's own attribute change beside structure (a mixed journal) is set in place: it keeps its litehtml element,
// and it, the list and the other items keep their render items and layers.
WR_TEST(testAnOwnAttributeBesideStructureKeepsItsLayers) {
    RenderEnv env("<!doctype html><style>li{background:#eee} .k{color:#c00}</style><body><ul id=l><li id=a>a</li>"
                  "<li id=b>b</li><li id=c>c</li></ul></body>");
    Measured m;
    const auto items = itemsOf(env, {"l", "a", "b", "c"});
    const std::weak_ptr<litehtml::element> a = elementOfId(env, "a");
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "document.getElementById('a').className = 'k'; const li = document.createElement('li'); li.textContent = 'd';"
             " document.getElementById('l').append(li)");
    env.flush();
    CHECK_EQ(m.probe.last().churned, size_t(0));
    CHECK_EQ(m.probe.last().removed, size_t(0));
    CHECK(itemsOf(env, {"l", "a", "b", "c"}) == items);
    CHECK(a.lock() == elementOfId(env, "a"));
    env.render().setFlushProbeForTesting(nullptr);
}

// A box-changing restyle of a block child (hidden, shown, made a flex box) re-creates its own layers only: alone and
// beside structure in the same flush, every sibling keeps its layers (churn 0, twidget edit 92).
WR_TEST(testABoxChangingRestyleKeepsItsSiblingsLayers) {
    RenderEnv env("<!doctype html><style>#a{background:#fcc} #b{background:#cfc} #c{background:#ccf}</style><body id=y>"
                  "<div id=a>a</div><div id=b>b</div><div id=c>c</div></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "a", "c"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : {"document.getElementById('b').hidden = true", "document.getElementById('b').hidden = false",
                               "document.getElementById('b').style.display = 'flex'",
                               "document.getElementById('b').style.display = 'none';"
                               " document.body.append(document.createElement('div'))"}) {
        const size_t flushes = m.probe.flushes();
        run(env, script);
        env.flush();
        CHECK_EQ(m.probe.flushes(), flushes + 1);
        if (m.probe.last().churned != 0) {
            std::printf("  %s: %zu churned\n", script, m.probe.last().churned);
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK(itemsOf(env, {"y", "a", "c"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// A restyle of text metrics keeps every render item and layer (twidget edit 93): the restyled element's, its subtree's (an
// anonymous block holding its span included) and its siblings'.
WR_TEST(testATextRestyleKeepsEveryLayer) {
    RenderEnv env("<!doctype html><style>#a{background:#fcc} #c{background:#ccf} .big{font-size:24px}</style><body id=y>"
                  "<div id=a>a</div><div id=b style='font-size:14px'><span id=s>in</span><div id=k>blk</div></div>"
                  "<div id=c>c</div></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "a", "b", "s", "k", "c"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : {"document.getElementById('b').style.fontSize = '20px'",
                               "const b = document.getElementById('b'); b.style.fontSize = ''; b.className = 'big'",
                               "document.getElementById('s').style.fontSize = '30px'"}) {
        const size_t flushes = m.probe.flushes();
        run(env, script);
        env.flush();
        CHECK_EQ(m.probe.flushes(), flushes + 1);
        if (m.probe.last().removed != 0) {
            std::printf("  %s: %zu removed, %zu churned\n", script, m.probe.last().removed, m.probe.last().churned);
        }
        CHECK_EQ(m.probe.last().removed, size_t(0));
        CHECK(itemsOf(env, {"y", "a", "b", "s", "k", "c"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// A class whose rule starts an animation keeps every render item and layer (twidget edit 93: litehtml keeps an animation's
// properties only for the runtime), and the animation runs.
WR_TEST(testAnAnimationStartedByAClassKeepsTheLayers) {
    RenderEnv env("<!doctype html><style>@keyframes nudge{from{transform:translateX(0)}to{transform:translateX(40px)}}"
                  " .go{animation:nudge 1s linear} #a{background:#fcc;width:20px}</style><body id=y style='margin:0'>"
                  "<div id=a>a</div><div id=b>b</div></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "a", "b"});
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "document.getElementById('a').className = 'go'");
    env.flush();
    if (m.probe.last().removed != 0) {
        std::printf("  the class: %zu removed, %zu churned\n", m.probe.last().removed, m.probe.last().churned);
    }
    CHECK_EQ(m.probe.last().removed, size_t(0));
    CHECK(itemsOf(env, {"y", "a", "b"}) == items);
    env.env().frame(16);
    env.env().frame(500);
    CHECK(env.env().eval("Math.round(document.getElementById('a').getBoundingClientRect().x) > 0") == "true");
    CHECK_EQ(m.probe.total().churned, size_t(0));
    CHECK(itemsOf(env, {"y", "a", "b"}) == items);
    env.render().setFlushProbeForTesting(nullptr);
}

// A shape's attributes and style inside an <svg> keep every render item and layer (twidget edit 94: nothing inside an svg
// has a render item); the svg's box is captured again.
WR_TEST(testAnSvgShapesFrameKeepsEveryLayer) {
    RenderEnv env("<!doctype html><style>#a{background:#fcc} .on{fill:#0a0}</style><body id=y><div id=a>a</div>"
                  "<svg id=s width=60 height=40 viewBox='0 0 60 40'><circle id=c cx=10 cy=20 r=8 fill=red></circle>"
                  "<circle cx=40 cy=20 r=8 fill=blue></circle></svg><div id=b>b</div></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "a", "s", "b"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : {"const c = document.getElementById('c'); c.setAttribute('cx', '20'); c.setAttribute('stroke', 'black')",
                               "document.getElementById('c').style.r = '12px'",
                               "document.getElementById('c').classList.add('on')"}) {
        const size_t flushes = m.probe.flushes();
        run(env, script);
        env.flush();
        CHECK_EQ(m.probe.flushes(), flushes + 1);
        if (m.probe.last().removed != 0) {
            std::printf("  %s: %zu removed, %zu churned\n", script, m.probe.last().removed, m.probe.last().churned);
        }
        CHECK_EQ(m.probe.last().removed, size_t(0));
        CHECK(itemsOf(env, {"y", "a", "s", "b"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// Structure and text inside an <svg> keep every render item and layer (twidget edit 94): the svg's box is captured again.
WR_TEST(testAnSvgChildAppendedKeepsEveryLayer) {
    RenderEnv env("<!doctype html><style>#a{background:#fcc}</style><body id=y><div id=a>a</div>"
                  "<svg id=s width=60 height=40 viewBox='0 0 60 40'><circle cx=10 cy=20 r=8 fill=red></circle>"
                  "<text id=t x=2 y=38 font-size=8>label</text></svg><div id=b>b</div></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "a", "s", "b"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : {"const c = document.createElementNS('http://www.w3.org/2000/svg', 'circle');"
                               " c.setAttribute('cx', '40'); c.setAttribute('cy', '20'); c.setAttribute('r', '6');"
                               " document.getElementById('s').append(c)",
                               "document.getElementById('t').textContent = 'a longer label'",
                               "document.getElementById('s').firstElementChild.remove()"}) {
        const size_t flushes = m.probe.flushes();
        run(env, script);
        env.flush();
        CHECK_EQ(m.probe.flushes(), flushes + 1);
        if (m.probe.last().removed != 0) {
            std::printf("  %s: %zu removed, %zu churned\n", script, m.probe.last().removed, m.probe.last().churned);
        }
        CHECK_EQ(m.probe.last().removed, size_t(0));
        CHECK(itemsOf(env, {"y", "a", "s", "b"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// A parent whose own attributes and children change in one flush is set in place and reconciled: it and its items keep
// their render items and layers.
WR_TEST(testAParentsOwnAttributeBesideStructureKeepsItsLayers) {
    RenderEnv env("<!doctype html><style>li{background:#eee} .k{color:#c00}</style><body><ul id=l><li id=a>a</li>"
                  "<li id=b>b</li><li id=c>c</li></ul></body>");
    Measured m;
    const auto items = itemsOf(env, {"l", "a", "b", "c"});
    const std::weak_ptr<litehtml::element> l = elementOfId(env, "l");
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "const l = document.getElementById('l'); l.className = 'k'; const li = document.createElement('li');"
             " li.textContent = 'd'; l.append(li)");
    env.flush();
    CHECK_EQ(m.probe.last().churned, size_t(0));
    CHECK_EQ(m.probe.last().removed, size_t(0));
    CHECK(itemsOf(env, {"l", "a", "b", "c"}) == items);
    CHECK(l.lock() == elementOfId(env, "l"));
    env.render().setFlushProbeForTesting(nullptr);
}

// An animation frame journals its element's attributes (RenderTree::animatedStyleChanged); beside structure in the same
// flush the frame is set in place, and the animated element keeps its render items and layers.
WR_TEST(testAnAnimatedElementBesideStructureKeepsItsLayers) {
    RenderEnv env("<!doctype html><style>@keyframes f{from{background-color:#eee}to{background-color:#333}}"
                  " #a{animation:f 1s infinite} li{background:#eee}</style><body><ul id=l><li id=a>a</li>"
                  "<li id=b>b</li><li id=c>c</li></ul></body>");
    env.env().frame(16);
    Measured m;
    const auto items = itemsOf(env, {"l", "a", "b", "c"});
    const std::weak_ptr<litehtml::element> a = elementOfId(env, "a");
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "const li = document.createElement('li'); li.textContent = 'd'; document.getElementById('l').append(li)");
    env.env().frame(100);
    CHECK(m.probe.flushes() > 0);
    CHECK_EQ(m.probe.total().churned, size_t(0));
    CHECK(itemsOf(env, {"l", "a", "b", "c"}) == items);
    CHECK(a.lock() == elementOfId(env, "a"));
    env.render().setFlushProbeForTesting(nullptr);
}

// A Text's own change beside structure is replaced in place (twidget edit 16): its item keeps its render item, and so
// do the list and the other items, with their layers.
WR_TEST(testAnOwnTextBesideStructureKeepsItsLayers) {
    RenderEnv env("<!doctype html><style>li{background:#eee}</style><body><ul id=l><li id=a>a</li><li id=b>b</li>"
                  "<li id=c>c</li></ul></body>");
    Measured m;
    const auto items = itemsOf(env, {"l", "a", "b", "c"});
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "document.getElementById('a').firstChild.data = 'changed'; const li = document.createElement('li');"
             " li.textContent = 'd'; document.getElementById('l').append(li)");
    env.flush();
    CHECK_EQ(m.probe.last().churned, size_t(0));
    CHECK(itemsOf(env, {"l", "a", "b", "c"}) == items);
    env.render().setFlushProbeForTesting(nullptr);
}

// Under a sibling rule an appended item is linked and the reached siblings matched again in place (twidget edit 90): the
// list and its other items keep their render items and layers.
WR_TEST(testAppendingUnderSiblingSelectorsChurnsNothing) {
    RenderEnv env("<!doctype html><style>li + li{color:#c00}</style><body><ul id=l><li id=a>a</li><li id=b>b</li>"
                  "<li id=c>c</li></ul></body>");
    Measured m;
    const auto items = itemsOf(env, {"l", "a", "b", "c"});
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "const li = document.createElement('li'); li.textContent = 'd'; document.getElementById('l').append(li)");
    env.flush();
    CHECK_EQ(m.probe.last().churned, size_t(0));
    CHECK_EQ(m.probe.last().removed, size_t(0));
    CHECK(itemsOf(env, {"l", "a", "b", "c"}) == items);
    env.render().setFlushProbeForTesting(nullptr);
}

// Generated elements (::before, ::after, a form control's lh-* parts) are keyed by their owner and their slot: the key
// stays while the owner does, and their text pieces have none (selectable text skips them).
WR_TEST(testAPseudoElementHasItsOwnersKey) {
    RenderEnv env("<!doctype html><style>li::before{content:'\\2022';display:block;background:#eee}</style>"
                  "<body><ul id=l><li id=a>a</li><li id=b>b</li><li id=c>c</li></ul></body>");
    const auto beforeOf = [&](const char* id) -> litehtml::element::ptr {
        for (const auto& [node, entry] : env.render().publishedBuild().nodes) {
            if (entry.element && std::string(entry.element->get_attr("id", "")) == id) {
                const auto& kids = entry.element->children();
                return !kids.empty() && kids.front()->tag() == litehtml::__tag_before_ ? kids.front() : nullptr;
            }
        }
        return nullptr;
    };
    const auto a = beforeOf("a"), b = beforeOf("b"), c = beforeOf("c");
    CHECK(a && b && c);
    if (!a || !b || !c) {
        return;
    }
    const wr::NodeKey ka = env.render().keyOfForTesting(*a);
    const wr::NodeKey kb = env.render().keyOfForTesting(*b);
    const wr::NodeKey kc = env.render().keyOfForTesting(*c);
    CHECK(ka != 0 && kb != 0 && kc != 0);
    CHECK(ka != kb && kb != kc && ka != kc);
    CHECK_EQ(env.render().ownerKeyOfGenerated(ka), keyOfId(env, "a"));
    CHECK_EQ(env.render().ownerKeyOfGenerated(keyOfId(env, "a")), wr::NodeKey(0));
    CHECK(!a->children().empty());
    if (!a->children().empty()) {
        CHECK_EQ(env.render().keyOfForTesting(*a->children().front()), wr::NodeKey(0));
    }
    run(env, "document.getElementById('b').firstChild.data = 'bb'");
    env.flush();
    const auto again = beforeOf("a");
    CHECK(again != nullptr);
    if (again) {
        CHECK_EQ(env.render().keyOfForTesting(*again), ka);
    }
}

// Twidget edit 91: an item inserted at 1 under li + li matches b and c again to no change, and their ::before layers stay.
WR_TEST(testAnUnchangedReMatchKeepsPseudoLayers) {
    RenderEnv env("<!doctype html><style>li::before{content:'\\2022';display:block;background:#eee} li + li{color:#c00}"
                  "</style><body><ul id=l><li id=a>a</li><li id=b>b</li><li id=c>c</li></ul></body>");
    Measured m;
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "const li = document.createElement('li'); li.textContent = 'n'; const l = document.getElementById('l');"
             " l.insertBefore(li, l.children[1])");
    env.flush();
    CHECK_EQ(m.probe.last().churned, size_t(0));
    CHECK_EQ(m.probe.last().removed, size_t(0));
    env.render().setFlushProbeForTesting(nullptr);
}

// Twidget edit 98: a disc set spinning by a class on its card, its ::before and ::after positioned inside it (the ::after
// reading a custom property), keeps every layer frame after frame, through a colour set on it and its ::before dimmed by a
// rule.
WR_TEST(testASpinningDiscKeepsItsGeneratedLayers) {
    RenderEnv env("<!doctype html><style>@keyframes spin{to{transform:rotate(360deg)}}"
                  " .art{width:60px;height:60px;position:relative;background:#333;animation:spin 4s linear infinite;"
                  "animation-play-state:paused} .playing .art{animation-play-state:running}"
                  " .art::before{content:'';position:absolute;inset:30%;background:#f0a}"
                  " .art::after{content:'';position:absolute;inset:46%;background:var(--card)} .dim::before{opacity:.5}"
                  " :root{--card:#fff}</style>"
                  "<body id=y><div id=c><div id=a class=art></div><div id=b>b</div></div></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "c", "a", "b"});
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "document.getElementById('c').classList.add('playing')");
    env.flush();
    const size_t flushes = m.probe.flushes();
    for (double ms : {16.0, 250.0, 250.0, 500.0}) {
        env.env().frame(ms);
    }
    CHECK(m.probe.flushes() >= flushes + 3);
    CHECK(env.env().eval("getComputedStyle(document.getElementById('a')).transform") != "none");
    for (const char* script : {"document.getElementById('a').style.color = '#c00'",
                               "document.getElementById('a').classList.add('dim')"}) {
        run(env, script);
        env.flush();
    }
    if (m.probe.total().removed != 0) {
        std::printf("  %zu removed, %zu churned over %zu flushes\n", m.probe.total().removed, m.probe.total().churned,
                    m.probe.flushes());
    }
    CHECK_EQ(m.probe.total().removed, size_t(0));
    CHECK(itemsOf(env, {"y", "c", "a", "b"}) == items);
    env.render().setFlushProbeForTesting(nullptr);
}

// Twidget edit 102: a request button and its busy spinner swapped in a flex row (one hidden as the other shows) keep
// the row's other children's layers.
WR_TEST(testAFlexRowsChildShownAndHiddenKeepsItsSiblingsLayers) {
    RenderEnv env("<!doctype html><style>.row{display:flex;align-items:center} .grow{flex-grow:1}</style>"
                  "<body id=y><div class=row id=r><span id=m>POST</span><span class=grow id=e>/send</span>"
                  "<button id=t>Try it</button><span id=o hidden>busy</span></div><p id=p>after</p></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "r", "m", "e", "p"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (int i = 0; i < 3; i++) {
        run(env, "document.getElementById('t').hidden = true; document.getElementById('o').hidden = false");
        env.flush();
        run(env, "document.getElementById('t').hidden = false; document.getElementById('o').hidden = true");
        env.flush();
    }
    if (m.probe.total().churned != 0) {
        std::printf("  %zu removed, %zu churned over %zu flushes\n", m.probe.total().removed, m.probe.total().churned,
                    m.probe.flushes());
    }
    CHECK_EQ(m.probe.total().churned, size_t(0));
    CHECK(itemsOf(env, {"y", "r", "m", "e", "p"}) == items);
    env.render().setFlushProbeForTesting(nullptr);
}

// Twidget edit 101: an absolutely positioned row of a leaderboard hidden as the list shrinks and shown again keeps
// every other row's layers (edit 92 relinks it; edit 101 links an out-of-flow box restyled to another box).
WR_TEST(testAPositionedRowShownAndHiddenKeepsItsSiblingsLayers) {
    RenderEnv env("<!doctype html><style>#l{position:relative;height:90px}"
                  " .r{position:absolute;left:0;right:0;height:28px;background:#eef}</style>"
                  "<body id=y><div id=l><div class=r id=a style='top:0'>a</div>"
                  "<div class=r id=b style='top:30px'>b</div><div class=r id=c style='top:60px'>c</div></div>"
                  "<p id=p>after</p></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "l", "a", "b", "p"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (int i = 0; i < 3; i++) {
        run(env, "document.getElementById('c').hidden = true");
        env.flush();
        run(env, "document.getElementById('c').hidden = false");
        env.flush();
    }
    if (m.probe.total().churned != 0) {
        std::printf("  %zu removed, %zu churned over %zu flushes\n", m.probe.total().removed, m.probe.total().churned,
                    m.probe.flushes());
    }
    CHECK_EQ(m.probe.total().churned, size_t(0));
    CHECK(itemsOf(env, {"y", "l", "a", "b", "p"}) == items);
    env.render().setFlushProbeForTesting(nullptr);
}

// Twidget edit 101: the middle row of a leaderboard hidden and shown again keeps every other row's layers.
WR_TEST(testAMiddlePositionedRowShownAndHiddenKeepsItsSiblingsLayers) {
    RenderEnv env("<!doctype html><style>#l{position:relative;height:90px}"
                  " .r{position:absolute;left:0;right:0;height:28px;background:#eef}</style>"
                  "<body id=y><div id=l><div class=r id=a style='top:0'>a</div>"
                  "<div class=r id=b style='top:30px'>b</div><div class=r id=c style='top:60px'>c</div></div>"
                  "<p id=p>after</p></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "l", "a", "c", "p"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (int i = 0; i < 3; i++) {
        run(env, "document.getElementById('b').hidden = true");
        env.flush();
        run(env, "document.getElementById('b').hidden = false");
        env.flush();
    }
    CHECK_EQ(m.probe.total().churned, size_t(0));
    CHECK(itemsOf(env, {"y", "l", "a", "c", "p"}) == items);
    env.render().setFlushProbeForTesting(nullptr);
}

// Twidget edit 100: a note row inserted after a line row of a table and removed again, as a code review's comments are,
// keeps every other row's layers.
WR_TEST(testATableRowInsertedKeepsItsTablesLayers) {
    RenderEnv env("<!doctype html><style>td{padding:2px;border-bottom:1px solid #ccc} .nr td{background:#ffe}</style>"
                  "<body id=y><table id=t><tbody id=g><tr id=a><td id=a1>1</td><td id=a2>one</td></tr>"
                  "<tr id=b><td id=b1>2</td><td id=b2>two</td></tr><tr id=c><td id=c1>3</td><td id=c2>three</td></tr>"
                  "</tbody></table><p id=p>after</p></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "t", "a1", "a2", "b1", "b2", "c1", "c2", "p"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (int i = 0; i < 3; i++) {
        run(env, "document.getElementById('b').insertAdjacentHTML('afterend',"
                 " '<tr class=nr id=n><td colspan=2>a note</td></tr>')");
        env.flush();
        run(env, "document.getElementById('n').remove()");
        env.flush();
    }
    if (m.probe.total().churned != 0) {
        std::printf("  %zu removed, %zu churned over %zu flushes\n", m.probe.total().removed, m.probe.total().churned,
                    m.probe.flushes());
    }
    CHECK_EQ(m.probe.total().churned, size_t(0));
    CHECK(itemsOf(env, {"y", "t", "a1", "a2", "b1", "b2", "c1", "c2", "p"}) == items);
    env.render().setFlushProbeForTesting(nullptr);
}

// Twidget edit 99: a theme flip under the UA layer's blockquote, whose inline-start border reads the theme's accent,
// keeps every layer (the logical border renders nothing in litehtml, so the reader is kept and told).
WR_TEST(testAThemeFlipKeepsABlockquotesLayers) {
    RenderEnv env("<!doctype html><body id=y><blockquote id=q><p id=p>q</p></blockquote><p id=a>after</p></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "q", "p", "a"});
    env.render().setFlushProbeForTesting(&m.probe);
    const wr::Theme theme = env.render().options().theme == wr::Theme::Light ? wr::Theme::Dark : wr::Theme::Light;
    env.render().setTheme(env.ctx(), theme, wr_test::themeDeclarations(theme));
    env.flush();
    if (m.probe.total().churned != 0) {
        std::printf("  %zu removed, %zu churned over %zu flushes\n", m.probe.total().removed, m.probe.total().churned,
                    m.probe.flushes());
    }
    CHECK_EQ(m.probe.total().churned, size_t(0));
    CHECK(itemsOf(env, {"y", "q", "p", "a"}) == items);
    env.render().setFlushProbeForTesting(nullptr);
}

// A data attribute set beside the inline style it mirrors (12-fuzz's setCss: el.dataset.css, then el.style.cssText) keeps
// every render item and layer when the style changes only paint (twidget edit 103).
WR_TEST(testADataAttributeBesideAStyleKeepsEveryLayer) {
    RenderEnv env("<!doctype html><body id=y><p id=a>justify: <span id=d>center</span></p><p id=b>after</p></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "a", "d", "b"});
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "globalThis.setCss = (el, css) => { if (el.dataset.css !== css) { el.dataset.css = css; "
             "el.style.cssText = css; } }");
    for (const char* css : {"background-color: rgba(255,204,0,0.450)", "background-color: rgba(255,204,0,0.225)", "",
                            "color: #c00"}) {
        const size_t flushes = m.probe.flushes();
        run(env, std::string("setCss(document.getElementById('d'), '") + css + "')");
        env.flush();
        CHECK_EQ(m.probe.flushes(), flushes + 1);
        if (m.probe.last().churned != 0) {
            std::printf("  '%s': %zu removed, %zu churned\n", css, m.probe.last().removed, m.probe.last().churned);
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK(itemsOf(env, {"y", "a", "d", "b"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// 12-fuzz's highlight, a background with rounded corners set and cleared beside the data attribute that mirrors it, and
// an overflow clipper's corners keep every render item and layer (twidget edit 104).
WR_TEST(testAHighlightWithCornersKeepsEveryLayer) {
    RenderEnv env("<!doctype html><style>#c{overflow:hidden;height:40px;background:#eee}</style><body id=y>"
                  "<p id=a>justify: <span id=d>center</span></p><div id=c><div id=k>clipped</div></div></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "a", "d", "c", "k"});
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "globalThis.setCss = (el, css) => { if (el.dataset.css !== css) { el.dataset.css = css; "
             "el.style.cssText = css; } }");
    for (const char* script : {"setCss(document.getElementById('d'), 'background-color: rgba(255,204,0,0.450); "
                               "border-radius: 3px')",
                               "setCss(document.getElementById('d'), 'background-color: rgba(255,204,0,0.225); "
                               "border-radius: 3px')",
                               "setCss(document.getElementById('d'), '')",
                               "document.getElementById('c').style.borderRadius = '8px'",
                               "document.getElementById('c').style.borderRadius = '50%'"}) {
        const size_t flushes = m.probe.flushes();
        run(env, script);
        env.flush();
        CHECK_EQ(m.probe.flushes(), flushes + 1);
        if (m.probe.last().churned != 0) {
            std::printf("  %s: %zu removed, %zu churned\n", script, m.probe.last().removed, m.probe.last().churned);
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK(itemsOf(env, {"y", "a", "d", "c", "k"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// 06-dana-bare's colour wave: a custom property its root declares otherwise, read by its cells' transition delay, keeps
// every render item and layer (twidget edit 105), set, changed, removed and by a class.
WR_TEST(testACustomPropertyOnItsDeclarerKeepsEveryLayer) {
    RenderEnv env("<!doctype html><style>.hm{--dc:18ms;--wd:300ms} .cell{display:inline-block;width:20px;height:20px;"
                  "background:#ccc;transition:background-color var(--wd) ease calc(var(--c) * var(--dc))}</style>"
                  "<body id=y><div id=root class=hm><div id=a class=cell style='--c:1'></div>"
                  "<div id=b class=cell style='--c:2'></div></div><p id=p>after</p></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "root", "a", "b", "p"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : {"document.getElementById('root').style.setProperty('--dc', '13ms')",
                               "document.getElementById('root').style.setProperty('--dc', '18ms')",
                               "document.getElementById('root').style.removeProperty('--dc')",
                               "document.getElementById('root').classList.remove('hm')",
                               "document.getElementById('root').classList.add('hm')"}) {
        const size_t flushes = m.probe.flushes();
        run(env, script);
        env.flush();
        CHECK_EQ(m.probe.flushes(), flushes + 1);
        if (m.probe.last().churned != 0) {
            std::printf("  %s: %zu removed, %zu churned\n", script, m.probe.last().removed, m.probe.last().churned);
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK(itemsOf(env, {"y", "root", "a", "b", "p"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// 07-leo-bare's parameter rows: a cell holding text and a hidden block, shown with its text set and hidden again, flips
// the cell's formatting context (twidget edit 106): only the cell's own item is made again, no layer churns, and every
// other element keeps its render item.
WR_TEST(testACellsBlockShownKeepsItsTextsLayers) {
    RenderEnv env("<!doctype html><style>[hidden]{display:none !important} .more{font-size:11px;padding-top:3px}</style>"
                  "<body id=y><table id=t><tr id=r><td id=n>name</td><td id=c style='background:#eee'>Defaults to "
                  "<code id=k>text</code>. More words that wrap the cell.<div id=m class=more hidden></div></td></tr>"
                  "</table><p id=a>after</p></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "t", "n", "k", "a"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : {"const m = document.getElementById('m'); m.hidden = false; m.innerHTML = 'Example: 42'",
                               "document.getElementById('m').hidden = true",
                               "document.getElementById('m').hidden = false",
                               "document.getElementById('m').hidden = true"}) {
        const size_t flushes = m.probe.flushes();
        run(env, script);
        env.flush();
        CHECK_EQ(m.probe.flushes(), flushes + 1);
        if (m.probe.last().churned != 0) {
            std::printf("  %s: %zu removed, %zu churned\n", script, m.probe.last().removed, m.probe.last().churned);
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK(itemsOf(env, {"y", "t", "n", "k", "a"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// A disclosure's aria-expanded toggled under a paint-only rule, its title and role changed: attributes no element type
// reads keep every render item and layer (twidget edit 107).
WR_TEST(testSelectorOnlyAttributesKeepEveryLayer) {
    RenderEnv env("<!doctype html><style>[aria-expanded=true]{background:#fc0} [role=tab]{color:#c00}</style>"
                  "<body id=y><div id=d role=button aria-expanded=false title=open>toggle <b id=k>me</b></div>"
                  "<p id=a>after</p></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "d", "k", "a"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : {"document.getElementById('d').setAttribute('aria-expanded', 'true')",
                               "document.getElementById('d').title = 'close'",
                               "document.getElementById('d').setAttribute('role', 'tab')",
                               "document.getElementById('d').setAttribute('aria-expanded', 'false')",
                               "document.getElementById('d').removeAttribute('title')"}) {
        const size_t flushes = m.probe.flushes();
        run(env, script);
        env.flush();
        CHECK_EQ(m.probe.flushes(), flushes + 1);
        if (m.probe.last().churned != 0) {
            std::printf("  %s: %zu removed, %zu churned\n", script, m.probe.last().removed, m.probe.last().churned);
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK(itemsOf(env, {"y", "d", "k", "a"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// 09-filter-chips: its [hidden]{display:none} comes before .t{display:flex}, which wins, so a row's hidden toggled
// changes no box; the [hidden] rule it starts matching declares a display, judged by the box it leaves (twidget edit
// 108): every render item and layer kept.
WR_TEST(testAHiddenRowUnderAWinningRuleKeepsEveryLayer) {
    RenderEnv env("<!doctype html><style>[hidden]{display:none} .t{display:flex;padding:4px 0} .nm{flex-grow:1}</style>"
                  "<body id=y><div id=tasks><div id=a class=t><span class=nm>one</span><b>x</b></div>"
                  "<div id=b class=t><span class=nm>two</span><b>y</b></div></div><p id=p>after</p></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "tasks", "a", "b", "p"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : {"document.getElementById('a').hidden = true", "document.getElementById('b').hidden = true",
                               "document.getElementById('a').hidden = false",
                               "document.getElementById('b').hidden = false"}) {
        const size_t flushes = m.probe.flushes();
        run(env, script);
        env.flush();
        CHECK_EQ(m.probe.flushes(), flushes + 1);
        if (m.probe.last().churned != 0) {
            std::printf("  %s: %zu removed, %zu churned\n", script, m.probe.last().removed, m.probe.last().churned);
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK(itemsOf(env, {"y", "tasks", "a", "b", "p"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// 06-nora-bare: its board's intro class, which only a descendant rule names, added and removed, and a class that colours
// the table: the table keeps its render tree (twidget edit 111), its cells' spans are matched again, and no layer churns.
WR_TEST(testATableClassChangeKeepsEveryLayer) {
    RenderEnv env("<!doctype html><style>.ttt table{border-collapse:collapse} .ttt td{border:1px solid #ccc;width:30px}"
                  " .ttt table.intro td span.ghost{animation:g 420ms ease-in-out} .ttt table.lit{background-color:#eef}"
                  " @keyframes g{from{opacity:0}to{opacity:1}}</style>"
                  "<body id=y><div class=ttt><table id=t><tr><td id=c1><span class=ghost>x</span></td><td id=c2>o</td>"
                  "</tr><tr><td>a</td><td>b</td></tr></table></div><p id=p>after</p></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "t", "c1", "c2", "p"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : {"document.getElementById('t').classList.add('intro')",
                               "document.getElementById('t').classList.remove('intro')",
                               "document.getElementById('t').classList.add('lit')",
                               "document.getElementById('t').className = ''"}) {
        const size_t flushes = m.probe.flushes();
        const size_t churned = m.probe.total().churned;
        run(env, script);
        env.flush();
        // The ghost's animation starting or ending is a flush of its own.
        CHECK(m.probe.flushes() > flushes);
        if (m.probe.total().churned != churned) {
            std::printf("  %s: %zu churned\n", script, m.probe.total().churned - churned);
        }
        CHECK_EQ(m.probe.total().churned, churned);
        CHECK(itemsOf(env, {"y", "t", "c1", "c2", "p"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// A row moved out of its table into the body, which wraps it in an anonymous table (twidget edit 112): the body's other
// children inserted and removed keep every layer, the anonymous table's included, and every element its render item (a
// row has none of its own: its cell's).
WR_TEST(testABodyHoldingARowKeepsItsLayers) {
    RenderEnv env("<!doctype html><body id=y><p id=a>alpha</p><table><tr id=r><td id=d1>c1</td><td>c2</td></tr></table>"
                  "<div id=b>beta</div><p id=c>gamma</p></body>");
    run(env, "document.body.insertBefore(document.getElementById('r'), document.getElementById('b'))");
    env.flush();
    Measured m;
    const auto items = itemsOf(env, {"y", "a", "d1", "b"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : {"const d = document.createElement('div'); d.id = 'n'; d.textContent = 'new';"
                               " document.body.insertBefore(d, document.getElementById('a'))",
                               "document.getElementById('c').remove()", "document.getElementById('n').remove()",
                               "document.body.append(document.createElement('hr'))"}) {
        const size_t flushes = m.probe.flushes();
        run(env, script);
        env.flush();
        CHECK_EQ(m.probe.flushes(), flushes + 1);
        if (m.probe.last().churned != 0) {
            std::printf("  %s: %zu removed, %zu churned\n", script, m.probe.last().removed, m.probe.last().churned);
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK(itemsOf(env, {"y", "a", "d1", "b"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// A row group and a caption inserted into and removed from a table (twidget edit 113): the grid is made again in place,
// the kept cells keep their render items, and no layer of what stays churns.
WR_TEST(testATablesRowGroupsLinkAlone) {
    RenderEnv env("<!doctype html><body id=y><table id=t><thead><tr><td id=h1>head</td><td>h2</td></tr></thead>"
                  "<tbody id=g><tr><td id=b1>b1</td><td>b2</td></tr></tbody></table><p id=p>after</p></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "t", "h1", "b1", "p"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : {"const g = document.createElement('tbody'); g.id = 'n'; g.innerHTML = '<tr><td>n1</td><td>n2</td></tr>';"
                               " document.getElementById('t').append(g)",
                               "const c = document.createElement('caption'); c.id = 'c'; c.textContent = 'cap';"
                               " document.getElementById('t').prepend(c)",
                               "document.getElementById('n').remove()", "document.getElementById('c').remove()"}) {
        const size_t flushes = m.probe.flushes();
        run(env, script);
        env.flush();
        CHECK_EQ(m.probe.flushes(), flushes + 1);
        if (m.probe.last().churned != 0) {
            std::printf("  %s: %zu removed, %zu churned\n", script, m.probe.last().removed, m.probe.last().churned);
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK(itemsOf(env, {"y", "t", "h1", "b1", "p"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// table-sort's headers: a sort arrow (a th's ::after) toggled by the th's class, beside a cell's text in one flush too,
// and a counted ::before printing its row's number: each changed ::before or ::after is made again and linked alone
// (twidget edit 114), and no layer of anything else churns.
WR_TEST(testAChangedPseudoElementKeepsItsOwnersLayers) {
    RenderEnv env("<!doctype html><style>th.asc::after{content:' A'} th.desc::after{content:' D'}"
                  " ol{counter-reset:n} li{counter-increment:n} li::before{content:counter(n) '. '} li.hot::before{color:#c00}"
                  "</style><body id=y><table id=t><tr><th id=a class=asc>Name</th><th id=g>Age</th></tr>"
                  "<tr><td id=c1>x</td><td>1</td></tr></table><ol id=o><li id=l1>one</li><li id=l2>two</li></ol></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "t", "a", "g", "c1", "o", "l1", "l2"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : {"document.getElementById('a').className = 'desc'", "document.getElementById('a').className = ''",
                               "document.getElementById('g').className = 'asc'", "document.getElementById('l2').className = 'hot'",
                               // A cell's text and an arrow in one flush: the text replaced first opens the session.
                               "document.getElementById('c1').textContent = 'zz'; document.getElementById('a').className = 'asc'"}) {
        const size_t flushes = m.probe.flushes();
        run(env, script);
        env.flush();
        CHECK_EQ(m.probe.flushes(), flushes + 1);
        if (m.probe.last().churned != 0) {
            std::printf("  %s: %zu removed, %zu churned\n", script, m.probe.last().removed, m.probe.last().churned);
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK(itemsOf(env, {"y", "t", "a", "g", "c1", "o", "l1", "l2"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// A span inserted into and removed from a block context's run (twidget edit 109): the run's anonymous block is made
// again around its kept pieces, so no layer churns and every element keeps its render item.
WR_TEST(testARunsSpanInsertedKeepsItsTextsLayers) {
    RenderEnv env("<!doctype html><body id=y><div id=d style='background:#eee'>words <b id=k>bold</b> more"
                  "<div id=blk>block</div></div><p id=a>after</p></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "d", "k", "blk", "a"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : {"const s = document.createElement('span'); s.id = 's'; s.textContent = 'new ';"
                               " document.getElementById('d').insertBefore(s, document.getElementById('k'))",
                               "document.getElementById('s').remove()",
                               "document.getElementById('d').insertBefore(document.createTextNode(' tail'),"
                               " document.getElementById('blk'))"}) {
        const size_t flushes = m.probe.flushes();
        run(env, script);
        env.flush();
        CHECK_EQ(m.probe.flushes(), flushes + 1);
        if (m.probe.last().churned != 0) {
            std::printf("  %s: %zu removed, %zu churned\n", script, m.probe.last().removed, m.probe.last().churned);
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK(itemsOf(env, {"y", "d", "k", "blk", "a"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// A text change's new pieces join the mirror's tables, so a later change of paint order above them (a group that starts
// or changes) still finds what paints there and moves it in place: nothing is removed, the changes before the restyles
// included (a line a re-placement builds again keeps its runs).
WR_TEST(testARestyleAfterATextChangeKeepsEveryLayer) {
    struct Case {
        const char* page;
        std::vector<const char*> changes;
        std::vector<const char*> restyles;
    };
    const Case cases[] = {
        {"<!doctype html><body><div id=g><p id=p>hello world</p></div><div id=d>x</div></body>",
         {"document.getElementById('p').firstChild.data = 'one two three four'"},
         {"document.getElementById('g').style.opacity = '0.5'", "document.getElementById('g').style.opacity = '0.6'"}},
        {"<!doctype html><body><div id=g><div style='display:flex'><b id=b></b><span>x</span></div></div></body>",
         {"document.getElementById('b').textContent = 'Title'", "document.getElementById('b').textContent = 'Other title'"},
         {"document.getElementById('g').style.opacity = '0.5'"}},
        // In one flush with a re-placement (a box shown), whose walk builds the changed line again.
        {"<!doctype html><body><div id=g><p id=p>hello world</p></div><div id=v style='visibility:hidden'>v</div></body>",
         {"document.getElementById('p').firstChild.data = 'one two three four';"
          " document.getElementById('v').style.visibility = 'visible'"},
         {"document.getElementById('g').style.opacity = '0.5'"}},
    };
    for (const Case& c : cases) {
        RenderEnv env(c.page);
        Measured m;
        env.render().setFlushProbeForTesting(&m.probe);
        std::vector<const char*> scripts = c.changes;
        scripts.insert(scripts.end(), c.restyles.begin(), c.restyles.end());
        for (const char* script : scripts) {
            run(env, script);
            env.flush();
            if (m.probe.last().removed != 0) {
                std::printf("  %s: %zu removed, %zu churned\n", script, m.probe.last().removed, m.probe.last().churned);
            }
            CHECK_EQ(m.probe.last().removed, size_t(0));
        }
        env.render().setFlushProbeForTesting(nullptr);
    }
}

namespace {

// The flushes of `scripts` on `page` each re-create no layer, insert and remove at most a group's own Context, and keep
// the render items of `ids` (the mirror's own re-placement keeps the layers of the items it keeps).
void checkKeepsTheLayers(const char* page, std::initializer_list<const char*> ids, std::initializer_list<const char*> scripts) {
    RenderEnv env(page);
    Measured m;
    const auto items = itemsOf(env, ids);
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : scripts) {
        run(env, script);
        env.flush();
        const wr_test::LayerChurn& last = m.probe.last();
        if (last.churned != 0 || last.removed > 1 || last.inserted > 1) {
            std::printf("  %s: %zu removed, %zu inserted, %zu churned\n", script, last.removed, last.inserted, last.churned);
        }
        CHECK_EQ(last.churned, size_t(0));
        CHECK(last.removed <= 1);
        CHECK(last.inserted <= 1);
        CHECK(itemsOf(env, ids) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

} // namespace

// A block whose subtree opens contexts (an inline-block's, a positioned box's) starting, changing and ending a paint
// group: its nodes and its subtree's move into the group's Context and out again.
WR_TEST(testAGroupOnABlockHoldingContextsKeepsItsLayers) {
    checkKeepsTheLayers("<!doctype html><body><div id=g><p id=p>text <span id=ib style='display:inline-block;"
                        "background:#eee'>ib</span> more</p><div id=r style='position:relative;background:#cfc'>pos</div>"
                        "</div><div id=d>after</div></body>",
                        {"g", "p", "ib", "r", "d"},
                        {"document.getElementById('g').style.opacity = '0.5'",
                         "document.getElementById('g').style.opacity = '0.6'",
                         "document.getElementById('g').style.opacity = ''",
                         "document.getElementById('g').style.transform = 'translateX(4px)'",
                         "document.getElementById('g').style.transform = ''"});
}

// An inline element that becomes a paint group, and stops being one: its line keeps its runs, split around the group
// (the group, its own content and the run after it are new) and joined again (they go), and nothing is re-created.
WR_TEST(testAnInlineGroupKeepsItsLine) {
    RenderEnv env("<!doctype html><body><p id=p>a <span id=s style='background:#eee'>b</span> c</p></body>");
    Measured m;
    const auto items = itemsOf(env, {"p", "s"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : {"document.getElementById('s').style.opacity = '0.5'",
                               "document.getElementById('s').style.opacity = '0.6'",
                               "document.getElementById('s').style.opacity = ''"}) {
        run(env, script);
        env.flush();
        const wr_test::LayerChurn& last = m.probe.last();
        if (last.churned != 0) {
            std::printf("  %s: %zu removed, %zu inserted, %zu churned\n", script, last.removed, last.inserted, last.churned);
        }
        CHECK_EQ(last.churned, size_t(0));
        CHECK(itemsOf(env, {"p", "s"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// A float and an absolutely positioned box that become paint groups, and stop being ones.
WR_TEST(testAFloatAndAPositionedBoxBecomingGroupsKeepTheirLayers) {
    checkKeepsTheLayers("<!doctype html><body style='margin:0'><div id=f style='float:left;width:50px;background:#eee'>"
                        "float text</div><div id=a style='position:absolute;left:60px;top:0;background:#cfc'>abs</div>"
                        "<p id=p>para</p></body>",
                        {"f", "a", "p"},
                        {"document.getElementById('f').style.opacity = '0.5'",
                         "document.getElementById('f').style.transform = 'translateX(2px)'",
                         "document.getElementById('f').style.opacity = ''; document.getElementById('f').style.transform = ''",
                         "document.getElementById('a').style.opacity = '0.5'",
                         "document.getElementById('a').style.opacity = ''"});
}

// A descendant shown in the flush that starts its ancestor's group: its nodes are inserted, nothing is removed, and the
// others keep theirs.
WR_TEST(testADescendantShownWithAGroupInsertsOnlyItsNodes) {
    RenderEnv env("<!doctype html><body><div id=g><p id=a>a <span style='display:inline-block'>ib</span></p>"
                  "<p id=h style='visibility:hidden;background:#eee'>shown</p></div></body>");
    Measured m;
    const auto items = itemsOf(env, {"g", "a", "h"});
    env.render().setFlushProbeForTesting(&m.probe);
    run(env, "document.getElementById('g').style.opacity = '0.5'; document.getElementById('h').style.visibility = 'visible'");
    env.flush();
    if (m.probe.last().removed != 0 || m.probe.last().churned != 0) {
        std::printf("  %zu removed, %zu churned\n", m.probe.last().removed, m.probe.last().churned);
    }
    CHECK_EQ(m.probe.last().removed, size_t(0));
    CHECK_EQ(m.probe.last().churned, size_t(0));
    CHECK(itemsOf(env, {"g", "a", "h"}) == items);
    env.render().setFlushProbeForTesting(nullptr);
}

// Twidget edit 95: a text set on a decorated block whose content is inline unlinks its old pieces and links the new ones
// alone: the block's item and its Box layer are kept, nothing else is re-created, and only its line's runs change.
WR_TEST(testATextSetOnADecoratedBlockKeepsItsBox) {
    RenderEnv env("<!doctype html><style>#t{background:#eee;padding:2px} #k{background:#ccf}</style><body id=y>"
                  "<div id=t>first</div><div id=k>after</div></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "t", "k"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : {"document.getElementById('t').textContent = 'second'",
                               "document.getElementById('t').textContent = 'a third, longer text'",
                               "document.getElementById('t').textContent = ''"}) {
        run(env, script);
        env.flush();
        if (m.probe.last().churned != 0 || std::string(env.render().document()->rebuild_reason()) != "") {
            std::printf("  %s: %zu removed, %zu churned (%s)\n", script, m.probe.last().removed, m.probe.last().churned,
                        env.render().document()->rebuild_reason().c_str());
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK(env.render().document()->rebuild_reason().empty());
        CHECK(itemsOf(env, {"y", "t", "k"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// Twidget edit 95: a span appended to a line holding an inline-block links alone: the inline-block keeps its item and its
// layers, and nothing is re-created.
WR_TEST(testALineKeepsItsInlineBlockWhenASpanIsAppended) {
    RenderEnv env("<!doctype html><style>#ib{display:inline-block;background:#eee;width:20px}</style><body id=y>"
                  "<p id=p>text <span id=ib>ib</span> more</p></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "p", "ib"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : {"const s = document.createElement('span'); s.textContent = ' tail';"
                               " document.getElementById('p').append(s)",
                               "document.getElementById('p').lastChild.remove()"}) {
        run(env, script);
        env.flush();
        if (m.probe.last().churned != 0 || !env.render().document()->rebuild_reason().empty()) {
            std::printf("  %s: %zu removed, %zu churned (%s)\n", script, m.probe.last().removed, m.probe.last().churned,
                        env.render().document()->rebuild_reason().c_str());
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK(env.render().document()->rebuild_reason().empty());
        CHECK(itemsOf(env, {"y", "p", "ib"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// Twidget edit 96: absolutely positioned bits appended to a positioned root and the oldest removed, frame after frame (a
// confetti), link and unlink alone: the root's and its other children's items are kept and nothing is re-created.
WR_TEST(testConfettiKeepsItsSiblingsLayers) {
    RenderEnv env("<!doctype html><style>.bit{position:absolute;width:4px;height:4px;background:#c00}</style><body id=y>"
                  "<div id=root style='position:relative;height:100px'><p id=a>title</p><div id=b style='background:#eee'>"
                  "content</div></div></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "root", "a", "b"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (int frame = 0; frame < 10; frame++) {
        const std::string n = std::to_string(frame);
        run(env, "const root = document.getElementById('root'); const bit = document.createElement('i'); bit.className = 'bit';"
                 " bit.style.left = '" + n + "px'; bit.style.top = '" + n + "px'; root.append(bit);"
                 " const bits = root.querySelectorAll('.bit'); if (bits.length > 3) bits[0].remove()");
        env.flush();
        if (m.probe.last().churned != 0 || !env.render().document()->rebuild_reason().empty()) {
            std::printf("  frame %d: %zu removed, %zu churned (%s)\n", frame, m.probe.last().removed, m.probe.last().churned,
                        env.render().document()->rebuild_reason().c_str());
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK(env.render().document()->rebuild_reason().empty());
        CHECK(itemsOf(env, {"y", "root", "a", "b"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// Twidget edit 97: a counter in a hidden panel set every frame, in a document with an <svg>, replaces nothing: no layer
// is removed or re-created.
WR_TEST(testAHiddenCounterKeepsEveryLayer) {
    RenderEnv env("<!doctype html><body id=y><svg width=10 height=10><circle cx=5 cy=5 r=4 fill=red /></svg>"
                  "<p id=v style='background:#eee'>visible</p><div id=h style='display:none'><span id=c>0</span></div></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "v"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (int frame = 1; frame <= 5; frame++) {
        run(env, "document.getElementById('c').textContent = '" + std::to_string(frame * 7) + " items'");
        env.flush();
        if (m.probe.last().removed != 0 || !env.render().document()->rebuild_reason().empty()) {
            std::printf("  frame %d: %zu removed (%s)\n", frame, m.probe.last().removed,
                        env.render().document()->rebuild_reason().c_str());
        }
        CHECK_EQ(m.probe.last().removed, size_t(0));
        CHECK(env.render().document()->rebuild_reason().empty());
        CHECK(itemsOf(env, {"y", "v"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// Twidget edit 97: a list in a hidden panel whose items a script replaces every frame, in a document with an <svg>,
// replaces nothing visible: no layer is removed.
WR_TEST(testAHiddenListKeepsEveryLayer) {
    RenderEnv env("<!doctype html><body id=y><svg width=10 height=10><circle cx=5 cy=5 r=4 fill=red /></svg>"
                  "<p id=v style='background:#eee'>visible</p><div id=h style='display:none'><ul id=l><li>a</li></ul></div></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "v"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (int frame = 1; frame <= 4; frame++) {
        run(env, "document.getElementById('l').innerHTML = '<li>x" + std::to_string(frame) + "</li><li>y</li>'");
        env.flush();
        if (m.probe.last().removed != 0 || !env.render().document()->rebuild_reason().empty()) {
            std::printf("  frame %d: %zu removed (%s)\n", frame, m.probe.last().removed,
                        env.render().document()->rebuild_reason().c_str());
        }
        CHECK_EQ(m.probe.last().removed, size_t(0));
        CHECK(env.render().document()->rebuild_reason().empty());
        CHECK(itemsOf(env, {"y", "v"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// Twidget edit 117: five id-less star <svg>s put into a hidden rate panel every frame, in a document with an <svg>
// (01-order-status), replace nothing: no layer is removed.
WR_TEST(testStarsInAHiddenPanelKeepEveryLayer) {
    RenderEnv env("<!doctype html><body id=y><svg width=10 height=10><circle cx=5 cy=5 r=4 fill=red /></svg>"
                  "<p id=v style='background:#eee'>visible</p><div id=h style='display:none'><div id=r></div></div></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "v"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (int frame = 1; frame <= 4; frame++) {
        run(env, "let s = ''; for (let i = 0; i < 5; i++) s += '<svg width=12 height=12 viewBox=\"0 0 10 10\"><path d=\"M5 0L6 4L10 "
                 "4L7 6L8 10L5 7L2 10L3 6L0 4L4 4Z\" fill=\"' + (i < " + std::to_string(frame) +
                 " ? '#fc0' : '#ccc') + '\"/></svg>'; document.getElementById('r').innerHTML = s");
        env.flush();
        if (m.probe.last().removed != 0 || !env.render().document()->rebuild_reason().empty()) {
            std::printf("  frame %d: %zu removed (%s)\n", frame, m.probe.last().removed,
                        env.render().document()->rebuild_reason().c_str());
        }
        CHECK_EQ(m.probe.last().removed, size_t(0));
        CHECK(env.render().document()->rebuild_reason().empty());
        CHECK(itemsOf(env, {"y", "v"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// Twidget edit 117: a restyle in a hidden panel, in a document with an <svg>, keeps every layer: 02-ana-bare's gate
// badge shown and hidden in its hidden details view, 01-bot-bare's live marker in its hidden log (`[hidden]`: rule:
// display).
WR_TEST(testARestyleInAHiddenPanelKeepsEveryLayer) {
    RenderEnv env("<!doctype html><body id=y><svg width=10 height=10><circle cx=5 cy=5 r=4 fill=red /></svg>"
                  "<p id=v style='background:#eee'>visible</p><div id=h style='display:none'><b>gate <span id=g hidden>3</span>"
                  "</b><span><span id=l hidden>*</span> log</span></div></body>");
    Measured m;
    const auto items = itemsOf(env, {"y", "v"});
    env.render().setFlushProbeForTesting(&m.probe);
    for (int frame = 1; frame <= 6; frame++) {
        run(env, frame % 2 ? "const g = document.getElementById('g'); g.hidden = !g.hidden"
                           : "const l = document.getElementById('l'); l.hidden = !l.hidden");
        env.flush();
        if (m.probe.last().churned != 0 || !env.render().document()->rebuild_reason().empty()) {
            std::printf("  frame %d: %zu removed, %zu churned (%s)\n", frame, m.probe.last().removed, m.probe.last().churned,
                        env.render().document()->rebuild_reason().c_str());
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK(env.render().document()->rebuild_reason().empty());
        CHECK(itemsOf(env, {"y", "v"}) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// Twidget edit 118: 02-weekly-bare's stories, numbered by a counter in an absolute ::before (its own layers): a paint-only
// class on the last story, and a tap that hovers it, keep every layer. Its match in the session counts it once more
// (litehtml adds to the holder in place), so its print waits for the commit's counter run, which prints it as before.
WR_TEST(testACountedStoryKeepsItsMarkersLayers) {
    std::string html = "<!doctype html><style>body{margin:0} .d{counter-reset:story}"
                       " .s{counter-increment:story;position:relative;padding-left:54px;height:40px}"
                       " .s::before{content:'0' counter(story);position:absolute;left:14px;top:10px}"
                       " .s:hover{background-color:#eee} .s.k{background-color:#eee}</style><body id=y><div class=d id=d>";
    for (int i = 1; i <= 6; i++) html += "<div class=s id=s" + std::to_string(i) + ">story " + std::to_string(i) + "</div>";
    html += "</div></body>";
    RenderEnv env(html);
    const std::initializer_list<const char*> ids = {"y", "d", "s1", "s2", "s3", "s4", "s5", "s6"};
    Measured m;
    const auto items = itemsOf(env, ids);
    env.render().setFlushProbeForTesting(&m.probe);
    const auto check = [&](const char* what, size_t flushes) {
        CHECK_EQ(m.probe.flushes(), flushes + 1);
        if (m.probe.flushes() == flushes + 1 && m.probe.last().churned != 0) {
            std::printf("  %s: %zu removed, %zu churned (%s)\n", what, m.probe.last().removed, m.probe.last().churned,
                        env.render().document()->rebuild_reason().c_str());
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK(itemsOf(env, ids) == items);
    };
    for (const char* script : {"document.getElementById('s6').className = 's k'", "document.getElementById('s6').className = 's'"}) {
        const size_t flushes = m.probe.flushes();
        run(env, script);
        env.flush();
        check(script, flushes);
    }
    for (wr::PointerPhase phase : {wr::PointerPhase::Down, wr::PointerPhase::Up}) {
        const size_t flushes = m.probe.flushes();
        wr::HostState::of(env.ctx()).pointer(env.ctx(), phase, 20, 220, 1, true);
        env.env().drain();
        env.flush();
        check(phase == wr::PointerPhase::Down ? "a tap's down on the last story" : "a tap's up on the last story", flushes);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// Twidget edit 120: a ::before coming on a div whose first child a positional rule colours, then going: the div's children
// are matched again in place (paint only), and every layer is kept.
WR_TEST(testGeneratedContentMovingPositionsKeepsLayers) {
    RenderEnv env("<!doctype html><style>.w > div.k::before{content:'x'} .w > div > p:first-child{color:#c00}</style>"
                  "<body id=y><div class=w id=w><div id=a><p id=a1>a1</p><p id=a2>a2</p></div>"
                  "<div id=b><p id=b1>b1</p><p id=b2>b2</p></div></div></body>");
    const std::initializer_list<const char*> ids = {"y", "w", "a", "a1", "a2", "b", "b1", "b2"};
    Measured m;
    const auto items = itemsOf(env, ids);
    env.render().setFlushProbeForTesting(&m.probe);
    for (const char* script : {"document.getElementById('b').className = 'k'", "document.getElementById('b').className = ''"}) {
        const size_t flushes = m.probe.flushes();
        run(env, script);
        env.flush();
        CHECK_EQ(m.probe.flushes(), flushes + 1);
        if (m.probe.flushes() == flushes + 1 && m.probe.last().churned != 0) {
            std::printf("  %s: %zu removed, %zu churned (%s)\n", script, m.probe.last().removed, m.probe.last().churned,
                        env.render().document()->rebuild_reason().c_str());
        }
        CHECK_EQ(m.probe.last().churned, size_t(0));
        CHECK(itemsOf(env, ids) == items);
    }
    env.render().setFlushProbeForTesting(nullptr);
}

// Twidget edit 116: a child of an inline context or of an inline shown, hidden or swapped keeps every other element's
// layers: 07-weekly's verse lines (each line's English and CSS spans swapped by a class on the poem), 11-nora's pair of
// spans swapped inside a <span> by the same class, 02-guide's close chip shown and hidden among inline-block chips.
WR_TEST(testARelinkedInlineKeepsItsSiblingsLayers) {
    RenderEnv env("<!doctype html><style>.pm .ln{position:relative} .pm .cs{display:none} .pm.css .cs{display:inline}"
                  " .pm.css .en{display:none} .rh{border-radius:4px;padding:0 2px}"
                  " .ask{display:inline-block;padding:3px 12px;border:1px solid #2cb67d}</style>"
                  "<body id=y><div class=pm id=pm>"
                  "<div class=ln id=l1><span class=en><i>Content</i> sits within its <span class=rh>fair</span>,</span>"
                  "<span class=cs>.box { padding: 12px; }</span></div>"
                  "<div class=ln id=l2><span class=en>the <i>border</i> draws a line</span>"
                  "<span class=cs>.box { border: 1px solid; }</span></div>"
                  "<p class=ln id=n>x <span id=s><span class=en>English</span><span class=cs>CSS</span></span> y</p></div>"
                  "<div id=k><span class=ask id=a1>Show a table</span> <span class=ask id=a2>Show a card</span> "
                  "<span class=ask id=x hidden>x</span></div><p id=p>after</p></body>");
    Measured m;
    const std::initializer_list<const char*> kept = {"y", "pm", "l1", "l2", "n", "s", "k", "a1", "a2", "p"};
    const auto items = itemsOf(env, kept);
    env.render().setFlushProbeForTesting(&m.probe);
    for (int i = 0; i < 6; i++) {
        run(env, "document.getElementById('pm').classList.toggle('css')");
        env.flush();
        run(env, "const x = document.getElementById('x'); x.hidden = !x.hidden");
        env.flush();
    }
    if (m.probe.total().churned != 0) {
        std::printf("  %zu removed, %zu churned over %zu flushes (%s)\n", m.probe.total().removed, m.probe.total().churned,
                    m.probe.flushes(), env.render().document()->rebuild_reason().c_str());
    }
    CHECK_EQ(m.probe.total().churned, size_t(0));
    CHECK(itemsOf(env, kept) == items);
    env.render().setFlushProbeForTesting(nullptr);
}
