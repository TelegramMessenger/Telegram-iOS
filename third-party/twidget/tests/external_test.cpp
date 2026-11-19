// Host test of twidget edit 12 (VENDOR.md): building a litehtml document from an external DOM (create_element,
// append_text, insert_child, external_element_allowed, finalize_from_external_root) and the master CSS in C++.
#include "test_container.h"

#include <litehtml/telegram_master_css.h>

#include <litehtml/render_inline_context.h>
#include <litehtml/render_item.h>

#include <malloc/malloc.h>

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <functional>
#include <map>
#include <set>
#include <sstream>

static int failures = 0;

using litehtml::element;

// Records every vector path with what decides its pixels, so an SVG's drawing can be compared.
struct PathContainer : litehtml_test::TestContainer {
    std::vector<std::string> paths;
    void draw_path(litehtml::uint_ptr, const litehtml::vector_path& path) override {
        std::ostringstream out;
        out << "path ops=" << path.ops.size() << " pts=" << path.points.size() << " fill=" << path.fill
            << " color=" << int(path.fill_color.red) << ',' << int(path.fill_color.green) << ',' << int(path.fill_color.blue)
            << " gradient.type=" << path.fill_gradient.type << " stops=" << path.fill_gradient.stops.size();
        for (const auto& stop : path.fill_gradient.stops)
            out << " [" << stop.first << ' ' << int(stop.second.red) << ',' << int(stop.second.green) << ',' << int(stop.second.blue) << ']';
        paths.push_back(out.str());
    }
};

// A container that counts sanitizer_limit reports by kind.
struct LimitContainer : litehtml_test::TestContainer {
    std::vector<std::string> limits;
    void sanitizer_limit(const char* what) override { limits.push_back(what); }
};

static element::ptr make(const litehtml::document::ptr& doc, const char* tag, const litehtml::string_map& attrs = {}) {
    return doc->create_element(tag, attrs);
}

static void add(const litehtml::document::ptr& doc, const element::ptr& parent, const element::ptr& child) {
    doc->insert_child(parent, parent->children().size(), child);
}

static void text(const litehtml::document::ptr& doc, const element::ptr& parent, const char* t) {
    std::vector<element::ptr> pieces;
    doc->append_text(parent, t, pieces);
}

// One line per element below `el`, in tree order: tag, x, y, width, height. A <style>'s text is one piece when
// built externally and split when parsed, so its pieces are not dumped.
static void dump(const element::ptr& el, int depth, std::ostringstream& out) {
    auto pos = el->get_placement();
    out << std::string(depth, ' ') << el->get_tagName() << ' ' << float(pos.x) << ' ' << float(pos.y) << ' '
        << float(pos.width) << ' ' << float(pos.height) << '\n';
    if (el->tag() == litehtml::_style_) return;
    for (const auto& child : el->children()) dump(child, depth + 1, out);
}

static std::string dump_of(const litehtml::document::ptr& doc) {
    std::ostringstream out;
    dump(doc->root(), 0, out);
    return out.str();
}

static int count_elements(const element::ptr& el) {
    int n = 1;
    for (const auto& child : el->children()) n += count_elements(child);
    return n;
}

static std::string draws(const litehtml_test::TestContainer& c) {
    std::string s;
    for (const auto& call : c.calls) s += call.kind + ",";
    return s;
}

static void testExternalBuildMatchesParse() {
    const char* html =
        "<html><head><style>p{color:red} .a b{font-weight:bold}</style></head><body><p class=a>Hello <b>big</b>  world</p>"
        "<ul><li>x</li><li>y</li></ul></body></html>";
    litehtml_test::TestContainer external;
    auto doc = std::make_shared<litehtml::document>(&external);
    doc->set_document_mode(litehtml::no_quirks_mode);
    auto root = make(doc, "html");
    auto head = make(doc, "head");
    auto style = make(doc, "style");
    text(doc, style, "p{color:red} .a b{font-weight:bold}");
    add(doc, head, style);
    add(doc, root, head);
    auto body = make(doc, "body");
    auto p = make(doc, "p", {{"class", "a"}});
    text(doc, p, "Hello ");
    auto b = make(doc, "b");
    text(doc, b, "big");
    add(doc, p, b);
    text(doc, p, "  world");
    add(doc, body, p);
    auto ul = make(doc, "ul");
    for (const char* t : {"x", "y"}) {
        auto li = make(doc, "li");
        text(doc, li, t);
        add(doc, ul, li);
    }
    add(doc, body, ul);
    add(doc, root, body);
    doc->finalize_from_external_root(root, litehtml::telegram_master_css());
    doc->render(litehtml::pixel_t(300.0f));

    litehtml_test::TestContainer parsed;
    auto reference = litehtml::document::createFromString(litehtml::estring(html), &parsed, litehtml::telegram_master_css());
    reference->render(litehtml::pixel_t(300.0f));

    CHECK(dump_of(doc) == dump_of(reference));
    CHECK(dump_of(doc).find("p ") != std::string::npos);
    CHECK(float(doc->height()) > 0.0f && float(doc->height()) == float(reference->height()));
}

static void testExternalSvgMatchesParse() {
    // No doctype: the parse of this markup is in quirks mode, so the builder sets the same.
    const char* html =
        "<svg viewBox=\"0 0 20 20\" width=20 height=20><defs><linearGradient id=g><stop offset=0 stop-color=red /></linearGradient></defs>"
        "<rect width=10 height=10 fill=\"url(#g)\"/></svg>";
    PathContainer external;
    auto doc = std::make_shared<litehtml::document>(&external);
    doc->set_document_mode(litehtml::quirks_mode);
    auto root = make(doc, "html");
    auto head = make(doc, "head");
    add(doc, root, head);
    auto body = make(doc, "body");
    auto svg = make(doc, "svg", {{"viewBox", "0 0 20 20"}, {"width", "20"}, {"height", "20"}});
    auto defs = make(doc, "defs");
    auto grad = make(doc, "linearGradient", {{"id", "g"}});
    add(doc, grad, make(doc, "stop", {{"offset", "0"}, {"stop-color", "red"}}));
    add(doc, defs, grad);
    add(doc, svg, defs);
    add(doc, svg, make(doc, "rect", {{"width", "10"}, {"height", "10"}, {"fill", "url(#g)"}}));
    add(doc, body, svg);
    add(doc, root, body);
    doc->finalize_from_external_root(root, litehtml::telegram_master_css());
    doc->render(litehtml::pixel_t(300.0f));
    litehtml::position clip(0, 0, 300, 300);
    doc->draw(1, 0, 0, &clip);

    PathContainer parsed;
    auto reference = litehtml::document::createFromString(litehtml::estring(std::string("<html><head></head><body>") + html + "</body></html>"),
                                                          &parsed, litehtml::telegram_master_css());
    reference->render(litehtml::pixel_t(300.0f));
    reference->draw(1, 0, 0, &clip);

    CHECK(dump_of(doc) == dump_of(reference));
    CHECK(!external.paths.empty());
    CHECK(external.paths == parsed.paths);
    CHECK(!external.paths.empty() && external.paths[0].find("stops=1") != std::string::npos);
    CHECK(draws(external) == draws(parsed));
}

static void testInsertChildAtEveryIndex() {
    litehtml_test::TestContainer c;
    auto doc = std::make_shared<litehtml::document>(&c);
    auto parent = make(doc, "div");
    auto a = make(doc, "a"), b = make(doc, "b"), i = make(doc, "i"), u = make(doc, "u");
    doc->insert_child(parent, 0, a);   // [a]
    doc->insert_child(parent, 1, b);   // [a b]
    doc->insert_child(parent, 1, i);   // [a i b]
    doc->insert_child(parent, 0, u);   // [u a i b]
    auto s = make(doc, "s");
    doc->insert_child(parent, 4, s);   // [u a i b s]
    const std::vector<element::ptr> expected = {u, a, i, b, s};
    CHECK(parent->children().size() == expected.size());
    size_t k = 0;
    for (const auto& child : parent->children()) {
        CHECK(k < expected.size() && child == expected[k]);
        CHECK(child->parent() == parent);
        k++;
    }
}

// Twidget edit 83: accepts_child and accepts_text answer exactly what appendChild links, so a caller can ask before it
// makes (and counts) anything.
static void testAcceptsChildMatchesAppendChild() {
    litehtml_test::TestContainer c;
    auto doc = std::make_shared<litehtml::document>(&c);
    for (const char* parentTag : {"div", "table", "style", "script", "p"}) {
        for (const char* childTag : {"tbody", "thead", "tfoot", "caption", "tr", "td", "div"}) {
            auto parent = make(doc, parentTag);
            auto child = make(doc, childTag);
            const bool asked = parent->accepts_child(child->tag());
            const bool linked = parent->appendChild(child);
            if (asked != linked) std::printf("  %s under %s: asked %d, linked %d\n", childTag, parentTag, asked, linked);
            CHECK(asked == linked);
        }
        auto parent = make(doc, parentTag);
        std::vector<element::ptr> pieces;
        doc->make_text_pieces(parent, "x", pieces);
        CHECK(pieces.size() == 1);
        const bool asked = parent->accepts_text();
        const bool linked = !pieces.empty() && parent->appendChild(pieces.front());
        if (asked != linked) std::printf("  text under %s: asked %d, linked %d\n", parentTag, asked, linked);
        CHECK(asked == linked);
    }
}

static void testRemoveChildRepointsHover() {
    litehtml_test::TestContainer c;
    auto doc = litehtml::document::createFromString(
        litehtml::estring("<body style='margin:0'><div id=d style='width:100px;height:50px'><p id=p style='margin:0;width:100px;height:50px'>hi</p></div></body>"),
        &c, litehtml::telegram_master_css());
    doc->render(litehtml::pixel_t(300.0f));
    auto d = doc->root()->select_one("#d");
    auto p = doc->root()->select_one("#p");
    CHECK(d && p);
    doc->on_mouse_over(litehtml::pixel_t(5.0f), litehtml::pixel_t(5.0f), litehtml::pixel_t(5.0f), litehtml::pixel_t(5.0f), [](const litehtml::position&) {});
    CHECK(doc->get_over_element() == p);
    doc->remove_child(p);
    CHECK(doc->get_over_element() == d);
    CHECK(p->parent() == nullptr);
    CHECK(d->children().empty());
}

static void testTextPiecesFollowTheCap() {
    LimitContainer c;
    auto doc = std::make_shared<litehtml::document>(&c);
    auto parent = make(doc, "p");
    std::vector<element::ptr> pieces;
    bool all = true;
    for (int n = 0; n < 10000; n++) all = doc->append_text(parent, "w", pieces) && all;
    CHECK(all);
    CHECK(pieces.size() == 10000);
    CHECK(c.limits.empty());
    CHECK(!doc->append_text(parent, "w", pieces));
    CHECK(pieces.size() == 10000);
    CHECK(c.limits.size() == 1 && c.limits[0] == "text");
}

// Telegram (VENDOR.md edit 16): text patched in place. A document html > body > [p "before", <tag> text, p "after"],
// built externally; `target` gets the <tag>.
static litehtml::document::ptr textDocument(litehtml_test::TestContainer& c, const char* tag, const char* t,
                                             element::ptr& target) {
    auto doc = std::make_shared<litehtml::document>(&c);
    doc->set_document_mode(litehtml::no_quirks_mode);
    auto root = make(doc, "html");
    auto body = make(doc, "body");
    auto before = make(doc, "p");
    text(doc, before, "before");
    add(doc, body, before);
    target = make(doc, tag);
    if (*t) text(doc, target, t);
    add(doc, body, target);
    auto after = make(doc, "p");
    text(doc, after, "after text here");
    add(doc, body, after);
    add(doc, root, body);
    doc->finalize_from_external_root(root, litehtml::telegram_master_css());
    doc->render(litehtml::pixel_t(120.0f));
    return doc;
}

static std::string drawn(litehtml_test::TestContainer& c, const litehtml::document::ptr& doc) {
    c.calls.clear();
    litehtml::position clip(0, 0, 1000, 1000);
    doc->draw(0, 0, 0, &clip);
    return draws(c);
}

static void patchedMatchesFresh(const char* tag, const char* before, const char* after) {
    litehtml_test::TestContainer c, fresh;
    element::ptr target, expected;
    auto doc = textDocument(c, tag, before, target);
    auto reference = textDocument(fresh, tag, after, expected);
    std::vector<element::ptr> pieces;
    const size_t count = target->children().size();
    CHECK(doc->replace_text(target, 0, count, after, pieces));
    CHECK(pieces.size() == expected->children().size());
    for (const auto& piece : pieces) CHECK(piece->parent() == target);
    CHECK(target->children().size() == pieces.size());
    doc->commit_patch();
    doc->render(litehtml::pixel_t(120.0f));
    CHECK(dump_of(doc) == dump_of(reference));
    CHECK(float(doc->height()) == float(reference->height()));
    CHECK(drawn(c, doc) == drawn(fresh, reference));
}

// VENDOR.md edit 16: a <button> never reads its children's text (el_button draws its bezel around them), so text inside one
// is replaced in place as anywhere else.
static void testButtonTextIsReplacedInPlace() {
    patchedMatchesFresh("button", "go", "a much longer label");
    patchedMatchesFresh("button", "one two three", "x");
}

static void testReplaceTextMatchesFresh() {
    patchedMatchesFresh("p", "hello world", "other thing");            // the same piece count
    patchedMatchesFresh("p", "hello world", "one two three four five six seven eight nine ten");   // more words, wraps
    patchedMatchesFresh("p", "one two three four five six seven eight nine ten", "hi");          // fewer words
    patchedMatchesFresh("p", "hello world", "   ");                    // whitespace only
    patchedMatchesFresh("p", "   ", "now words again");
    patchedMatchesFresh("pre", "a  b\n  c", "line one\n    line two\nthree");  // inside pre
    patchedMatchesFresh("li", "item", "a longer item text for the list");
    patchedMatchesFresh("div", "x", "y");
    // Several replacements in one session, then one commit.
    litehtml_test::TestContainer c, fresh;
    element::ptr target, expected;
    auto doc = textDocument(c, "p", "alpha beta", target);
    auto reference = textDocument(fresh, "p", "gamma delta epsilon", expected);
    std::vector<element::ptr> first, second;
    CHECK(doc->replace_text(target, 0, target->children().size(), "alpha beta gamma", first));
    CHECK(doc->replace_text(target, 0, first.size(), "gamma delta epsilon", second));
    doc->commit_patch();
    doc->render(litehtml::pixel_t(120.0f));
    CHECK(dump_of(doc) == dump_of(reference));
    // Nothing collected: commit_patch changes nothing.
    const std::string before = dump_of(doc);
    doc->commit_patch();
    doc->render(litehtml::pixel_t(120.0f));
    CHECK(dump_of(doc) == before);
}

// A <p> of text, a <b> and more text: the first run is not all of its parent's content, so the render tree is rebuilt.
static litehtml::document::ptr mixedDocument(litehtml_test::TestContainer& c, const char* first, element::ptr& target) {
    auto doc = std::make_shared<litehtml::document>(&c);
    doc->set_document_mode(litehtml::no_quirks_mode);
    auto root = make(doc, "html");
    auto body = make(doc, "body");
    target = make(doc, "p");
    text(doc, target, first);
    auto b = make(doc, "b");
    text(doc, b, "bold");
    add(doc, target, b);
    text(doc, target, " tail words here");
    add(doc, body, target);
    auto after = make(doc, "p");
    text(doc, after, "after");
    add(doc, body, after);
    add(doc, root, body);
    doc->finalize_from_external_root(root, litehtml::telegram_master_css());
    doc->render(litehtml::pixel_t(120.0f));
    return doc;
}

static void testReplaceTextBesideElements() {
    for (const char* after : {"one two three four five six seven", "x", "  "}) {
        litehtml_test::TestContainer c, fresh;
        element::ptr target, expected;
        auto doc = mixedDocument(c, "lead words", target);
        auto reference = mixedDocument(fresh, after, expected);
        // The leading run: "lead words" is three pieces.
        std::vector<element::ptr> pieces;
        CHECK(doc->replace_text(target, 0, 3, after, pieces));
        doc->commit_patch();
        doc->render(litehtml::pixel_t(120.0f));
        CHECK(dump_of(doc) == dump_of(reference));
        CHECK(drawn(c, doc) == drawn(fresh, reference));
    }
}

static void testReplaceTextRefusals() {
    {
        // A <style>'s text is a sheet, not content.
        litehtml_test::TestContainer c;
        auto doc = std::make_shared<litehtml::document>(&c);
        doc->set_document_mode(litehtml::no_quirks_mode);
        auto root = make(doc, "html");
        auto head = make(doc, "head");
        auto style = make(doc, "style");
        text(doc, style, "p{color:red}");
        add(doc, head, style);
        add(doc, root, head);
        auto body = make(doc, "body");
        auto p = make(doc, "p");
        text(doc, p, "x");
        add(doc, body, p);
        add(doc, root, body);
        doc->finalize_from_external_root(root, litehtml::telegram_master_css());
        doc->render(litehtml::pixel_t(120.0f));
        const std::string before = dump_of(doc);
        std::vector<element::ptr> pieces;
        CHECK(!doc->replace_text(style, 0, 1, "p{color:blue}", pieces));
        CHECK(pieces.empty());
        CHECK(!doc->can_replace_text(style, 0, 1, "p{color:blue}"));
        CHECK(std::string(doc->refusal()) == "a parent whose children an element reads"); // edit 76
        doc->commit_patch();
        doc->render(litehtml::pixel_t(120.0f));
        CHECK(dump_of(doc) == before);
        // Not a run of text pieces, and out of range.
        CHECK(!doc->replace_text(body, 0, 1, "y", pieces));
        CHECK(!doc->replace_text(p, 0, 2, "y", pieces));
        CHECK(!doc->replace_text(p, 2, 0, "y", pieces));
        CHECK(!doc->replace_text(nullptr, 0, 0, "y", pieces));
        CHECK(doc->replace_text(p, 0, 1, "z", pieces));
        doc->commit_patch();
    }
    {
        // Generated content and drawing that read their text: a select's label, an svg's text.
        litehtml_test::TestContainer c;
        auto doc = std::make_shared<litehtml::document>(&c);
        doc->set_document_mode(litehtml::no_quirks_mode);
        auto root = make(doc, "html");
        auto body = make(doc, "body");
        auto select = make(doc, "select");
        auto option = make(doc, "option");
        text(doc, option, "one");
        add(doc, select, option);
        add(doc, body, select);
        add(doc, root, body);
        doc->finalize_from_external_root(root, litehtml::telegram_master_css());
        doc->render(litehtml::pixel_t(120.0f));
        std::vector<element::ptr> pieces;
        CHECK(!doc->can_replace_text(option, 0, 1, "two"));
        CHECK(std::string(doc->refusal()) == "a parent whose children an element reads"); // edit 76
        CHECK(!doc->replace_text(option, 0, 1, "two", pieces));
        CHECK(pieces.empty());
    }
    {
        // The text cap: a replacement that would pass it changes nothing; one that fits does not.
        LimitContainer c;
        auto doc = std::make_shared<litehtml::document>(&c);
        doc->set_document_mode(litehtml::no_quirks_mode);
        auto root = make(doc, "html");
        auto body = make(doc, "body");
        auto p = make(doc, "p");
        std::vector<element::ptr> built;
        for (int n = 0; n < 9999; n++) doc->append_text(p, "w", built);
        add(doc, body, p);
        auto q = make(doc, "p");
        text(doc, q, "a");
        add(doc, body, q);
        add(doc, root, body);
        doc->finalize_from_external_root(root, litehtml::telegram_master_css());
        std::vector<element::ptr> pieces;
        CHECK(doc->text_elements() == 10000);
        CHECK(!doc->can_replace_text(q, 0, 1, "a b"));       // 3 pieces for 1: 10002
        CHECK(std::string(doc->refusal()) == "the text-piece cap"); // edit 76: WidgetRuntime walks the cut there
        CHECK(!doc->replace_text(q, 0, 1, "a b", pieces));
        CHECK(pieces.empty() && q->children().size() == 1);
        int growth = 0;
        CHECK(doc->can_replace_text(q, 0, 1, "b", 0, &growth) && growth == 0);
        CHECK(doc->can_replace_text(q, 0, 1, "", 0, &growth) && growth == -1);
        // pending_growth counts replacements planned and not made.
        CHECK(!doc->can_replace_text(q, 0, 1, "b", 1));
        CHECK(doc->replace_text(q, 0, 1, "b", pieces));
        // The session counts what it made, not what it replaced: the old piece is still alive.
        CHECK(doc->replace_text(q, 0, 1, "c", pieces));
        CHECK(!doc->replace_text(q, 0, 1, "c d", pieces));
        doc->commit_patch();
        CHECK(doc->text_elements() == 10000);
    }
}

static void testReplaceTextRepointsHover() {
    litehtml_test::TestContainer c;
    auto doc = litehtml::document::createFromString(
        litehtml::estring("<body style='margin:0'><div id=d style='width:100px;height:50px'>hello</div></body>"), &c,
        litehtml::telegram_master_css());
    doc->render(litehtml::pixel_t(300.0f));
    auto d = doc->root()->select_one("#d");
    CHECK(d && !d->children().empty());
    doc->on_mouse_over(litehtml::pixel_t(2.0f), litehtml::pixel_t(2.0f), litehtml::pixel_t(2.0f), litehtml::pixel_t(2.0f), [](const litehtml::position&) {});
    auto over = doc->get_over_element();
    CHECK(over);
    std::vector<element::ptr> pieces;
    CHECK(doc->replace_text(d, 0, d->children().size(), "bye now", pieces));
    doc->commit_patch();
    CHECK(doc->get_over_element() == over || doc->get_over_element() == d);
    for (const auto& piece : pieces) CHECK(doc->get_over_element() != piece);
}

// Telegram (VENDOR.md edit 17): attributes patched in place. A container that records what is painted with its
// colors and boxes, and gives two data URLs two sizes.
// Fonts whose metrics and glyph widths follow their size, weight, style, family and letter spacing, so that a kept render
// tree that did not measure a restyled text again differs from a fresh build (edit 93's tests).
static bool scaledFonts = false;

struct PaintContainer : litehtml_test::TestContainer {
    std::vector<std::string> log;
    std::vector<std::string> limits;
    std::string rootDeclarations;  // the root declarations structureDocument sets (edit 26)
    litehtml::uint_ptr create_font(const litehtml::font_description& descr, const litehtml::document* doc,
                                   litehtml::font_metrics* fm) override {
        const litehtml::uint_ptr font = TestContainer::create_font(descr, doc, fm);
        if (scaledFonts && fm) {
            const float size = float(descr.size);
            fm->ascent = litehtml::pixel_t(size * 0.75f);
            fm->descent = litehtml::pixel_t(size * 0.25f);
            fm->height = litehtml::pixel_t(size * 1.25f);
            fm->x_height = litehtml::pixel_t(size * 0.5f);
            fm->ch_width = litehtml::pixel_t(size * 0.5f);
        }
        return font;
    }
    litehtml::pixel_t text_width(const char* text, litehtml::uint_ptr font) override {
        if (!scaledFonts || font == 0 || font > fonts.size()) return TestContainer::text_width(text, font);
        const litehtml::font_description& d = fonts[font - 1];
        float glyph = float(d.size) * 0.5f;
        if (d.weight >= 600) glyph *= 1.25f;
        if (d.style == litehtml::font_style_italic) glyph *= 1.1f;
        if (d.family.find("serif") == 0) glyph *= 0.9f;
        const float n = float(std::string(text).size());
        return litehtml::pixel_t(n * (glyph + d.letter_spacing));
    }
    void sanitizer_limit(const char* what) override { limits.push_back(what); }
    void get_image_size(const char* url, const char*, litehtml::size& sz) override {
        const std::string u = url ? url : "";
        sz.width = u == "data:b" ? 30 : (u == "data:a" ? 10 : 0);
        sz.height = u == "data:b" ? 20 : (u == "data:a" ? 10 : 0);
    }
    static std::string box(const litehtml::position& p) {
        std::ostringstream out;
        out << float(p.x) << ',' << float(p.y) << ',' << float(p.width) << ',' << float(p.height);
        return out.str();
    }
    static std::string color(const litehtml::web_color& c) {
        std::ostringstream out;
        out << int(c.red) << '.' << int(c.green) << '.' << int(c.blue) << '.' << int(c.alpha);
        return out.str();
    }
    // A paint's corner radii, after what it paints; nothing for square corners.
    static std::string radii(const litehtml::border_radiuses& r) {
        const float corners[] = {float(r.top_left_x),     float(r.top_left_y),     float(r.top_right_x),
                                 float(r.top_right_y),    float(r.bottom_right_x), float(r.bottom_right_y),
                                 float(r.bottom_left_x),  float(r.bottom_left_y)};
        if (std::all_of(std::begin(corners), std::end(corners), [](float v) { return v == 0; })) return "";
        std::ostringstream out;
        out << " r=" << float(r.top_left_x) << ',' << float(r.top_left_y) << ',' << float(r.top_right_x) << ','
            << float(r.top_right_y) << ',' << float(r.bottom_right_x) << ',' << float(r.bottom_right_y) << ','
            << float(r.bottom_left_x) << ',' << float(r.bottom_left_y);
        return out.str();
    }
    void draw_solid_fill(litehtml::uint_ptr, const litehtml::background_layer& l, const litehtml::web_color& c) override {
        log.push_back("fill " + box(l.border_box) + ' ' + color(c) + radii(l.border_radius));
    }
    void draw_text(litehtml::uint_ptr, const char* t, litehtml::uint_ptr, litehtml::web_color c, const litehtml::position& p) override {
        log.push_back(std::string("text ") + t + ' ' + box(p) + ' ' + color(c));
    }
    void draw_image(litehtml::uint_ptr, const litehtml::background_layer& l, const std::string& url, const std::string&) override {
        log.push_back("image " + url + ' ' + box(l.border_box));
    }
    void draw_borders(litehtml::uint_ptr, const litehtml::borders& b, const litehtml::position& p, bool) override {
        log.push_back("borders " + box(p) + radii(b.radius));
    }
    void set_clip(const litehtml::position& p, const litehtml::border_radiuses& r) override {
        log.push_back("clip " + box(p) + radii(r));
    }
    void del_clip() override { log.push_back("unclip"); }
    // A path's points by their count and sum, so that a moved or resized shape paints differently, and its stroke.
    void draw_path(litehtml::uint_ptr, const litehtml::vector_path& path) override {
        double sum = 0;
        for (float v : path.points) sum += v;
        char text[64];
        std::snprintf(text, sizeof(text), " sum=%.2f stroke=%d ", sum, int(path.stroke));
        log.push_back("path fill=" + std::to_string(path.fill) + ' ' + color(path.fill_color) + " pts=" + std::to_string(path.points.size()) +
                      text + color(path.stroke_color) + " w=" + std::to_string(path.stroke_width));
    }
    void draw_box_shadow(litehtml::uint_ptr, const litehtml::position& p, const litehtml::border_radiuses& r,
                         const litehtml::shadow_paint& shadow) override {
        log.push_back("shadow " + box(p) + ' ' + color(shadow.color) + (shadow.generated ? " generated" : "") +
                      radii(r));
    }
};

static const char* beforeText = "before";   // the paragraph before the target
static int fillerWords = 0;   // a paragraph of this many words before the target, to put the text pieces near their cap

// html > [head > style(sheet)] body > p "before", <tag attrs> (an svg > <tag> for "circle"), p "after text here".
static litehtml::document::ptr attrDocument(PaintContainer& c, const char* sheet, const char* tag,
                                            const litehtml::string_map& attrs, element::ptr& target) {
    auto doc = std::make_shared<litehtml::document>(&c);
    doc->set_document_mode(litehtml::no_quirks_mode);
    auto root = make(doc, "html");
    if (*sheet) {
        auto head = make(doc, "head");
        auto style = make(doc, "style");
        text(doc, style, sheet);
        add(doc, head, style);
        add(doc, root, head);
    }
    const std::string name = tag;
    auto body = make(doc, "body", name == "body" ? attrs : litehtml::string_map());
    auto before = make(doc, "p");
    text(doc, before, beforeText);
    add(doc, body, before);
    if (fillerWords > 0) {
        auto filler = make(doc, "p");
        std::string words;
        for (int n = 0; n < fillerWords; n++) words += n ? " w" : "w";
        text(doc, filler, words.c_str());
        add(doc, body, filler);
    }
    target = name == "body" ? body : make(doc, name == "a+span" ? "a" : tag, attrs);
    if (name == "body") {
        text(doc, body, "box text");
    } else if (name == "a+span") {
        auto span = make(doc, "span");
        text(doc, span, "inner text");
        add(doc, target, span);
        add(doc, body, target);
    } else if (name == "svg") {
        auto circle = make(doc, "circle", {{"cx", "20"}, {"cy", "20"}, {"r", "10"}, {"fill", "red"}});
        add(doc, target, circle);
        add(doc, body, target);
    } else if (name == "circle") {
        auto svg = make(doc, "svg", {{"width", "40"}, {"height", "40"}, {"viewBox", "0 0 40 40"}});
        add(doc, svg, target);
        add(doc, body, svg);
    } else {
        if (name != "input" && name != "img") text(doc, target, name == "a" ? "link text" : "box text");
        add(doc, body, target);
    }
    auto after = make(doc, "p");
    text(doc, after, "after text here");
    add(doc, body, after);
    add(doc, root, body);
    doc->finalize_from_external_root(root, litehtml::telegram_master_css());
    doc->render(litehtml::pixel_t(160.0f));
    return doc;
}

static std::string painted(PaintContainer& c, const litehtml::document::ptr& doc) {
    c.log.clear();
    litehtml::position clip(0, 0, 1000, 1000);
    doc->draw(0, 0, 0, &clip);
    std::string s;
    for (const auto& line : c.log) s += line + '\n';
    return s;
}

// The patched document equals one built with the final attributes: positions, height and everything painted.
static void attributePatchedMatchesFresh(const char* sheet, const char* tag, litehtml::string_map before, const char* name,
                                         const char* value) {
    PaintContainer c, fresh;
    element::ptr target, expected;
    auto doc = attrDocument(c, sheet, tag, before, target);
    auto after = before;
    if (value) after[name] = value; else after.erase(name);
    auto reference = attrDocument(fresh, sheet, tag, after, expected);
    CHECK(doc->can_set_element_attribute(target, name, value));
    CHECK(doc->set_element_attribute(target, name, value));
    doc->commit_patch();
    doc->render(litehtml::pixel_t(160.0f));
    const bool same = dump_of(doc) == dump_of(reference) && float(doc->height()) == float(reference->height()) &&
                      painted(c, doc) == painted(fresh, reference);
    if (!same) std::printf("  differs: <%s> %s=%s\n", tag, name, value ? value : "(removed)");
    CHECK(dump_of(doc) == dump_of(reference));
    CHECK(float(doc->height()) == float(reference->height()));
    CHECK(painted(c, doc) == painted(fresh, reference));
    if (doc->style_bytes_charged() != reference->style_bytes_charged())
        std::printf("  style bytes %zu, a fresh document's %zu: <%s> %s=%s\n", doc->style_bytes_charged(),
                    reference->style_bytes_charged(), tag, name, value ? value : "(removed)");
    CHECK(doc->style_bytes_charged() == reference->style_bytes_charged());
}

static void testSetAttributeMatchesFresh() {
    const char* sheet = ".a{color:#c00;background:#00f;padding:2px} .b{color:#0a0;font-weight:bold} .c{background:#fc0}"
                        "#x{background:#ccc;padding:4px} #y{background:#fc0;padding:12px;margin:3px}"
                        "[hidden]{display:none} a:link{color:#909} input:checked{outline:1px solid #f00}";
    // A class toggle (added, swapped, removed) and an id change.
    attributePatchedMatchesFresh(sheet, "p", {}, "class", "a");
    // A <br>'s attributes (el_break): what a rule reads of it, a block one included, and its inline style.
    {
        const char* brSheet = ".v{display:block;height:4px;background:#00f} #k{border:1px solid #000}";
        attributePatchedMatchesFresh(brSheet, "br", {}, "class", "v");
        attributePatchedMatchesFresh(brSheet, "br", {{"class", "v"}}, "class", nullptr);
        attributePatchedMatchesFresh(brSheet, "br", {}, "id", "k");
        attributePatchedMatchesFresh(brSheet, "br", {}, "style", "display:block;height:3px");
    }
    // Edit 31.5: matched again in place, an element with text is still not :empty.
    attributePatchedMatchesFresh("span:empty{padding:9px} p:not(:empty){margin:7px} .k{color:#c00}", "span", {}, "class", "k");
    attributePatchedMatchesFresh("span:empty{padding:9px} p:not(:empty){margin:7px} .k{color:#c00}", "p", {}, "class", "k");
    attributePatchedMatchesFresh(sheet, "div", {{"class", "a"}}, "class", "b");
    attributePatchedMatchesFresh(sheet, "div", {{"class", "a"}}, "class", "a c");
    attributePatchedMatchesFresh(sheet, "div", {{"class", "b"}}, "class", nullptr);
    attributePatchedMatchesFresh(sheet, "div", {{"id", "x"}}, "id", "y");
    attributePatchedMatchesFresh(sheet, "div", {}, "id", "x");
    // Inline style: a local change and a background-only one.
    attributePatchedMatchesFresh(sheet, "div", {{"style", "color:#c00"}}, "style", "color:#00c;padding:6px");
    attributePatchedMatchesFresh(sheet, "div", {{"style", "background:#f00"}}, "style", "background:#0f0");
    attributePatchedMatchesFresh(sheet, "div", {}, "style", "background:#0f0;width:50px");
    attributePatchedMatchesFresh(sheet, "div", {{"style", "color:#c00"}}, "style", nullptr);
    // hidden.
    attributePatchedMatchesFresh(sheet, "div", {}, "hidden", "");
    attributePatchedMatchesFresh(sheet, "div", {{"hidden", ""}}, "hidden", nullptr);
    // A checkbox's checked and a text input's value.
    attributePatchedMatchesFresh(sheet, "input", {{"type", "checkbox"}}, "checked", "");
    attributePatchedMatchesFresh(sheet, "input", {{"type", "checkbox"}, {"checked", ""}}, "checked", nullptr);
    attributePatchedMatchesFresh(sheet, "input", {{"type", "text"}, {"value", "ab"}}, "value", "abcdef");
    attributePatchedMatchesFresh(sheet, "input", {{"type", "text"}, {"value", "ab"}}, "value", nullptr);
    attributePatchedMatchesFresh(sheet, "input", {{"type", "text"}, {"value", "ab"}}, "placeholder", "hint");
    attributePatchedMatchesFresh(sheet, "input", {{"type", "text"}, {"value", "ab"}}, "type", "number");
    // img src between two data URLs; an anchor's href; an svg shape's fill.
    attributePatchedMatchesFresh(sheet, "img", {{"src", "data:a"}}, "src", "data:b");
    attributePatchedMatchesFresh(sheet, "a", {{"href", "x"}}, "href", "y");
    attributePatchedMatchesFresh(sheet, "a", {{"href", "x"}}, "href", nullptr);
    attributePatchedMatchesFresh(sheet, "a", {}, "href", "x");
    attributePatchedMatchesFresh(sheet, "circle", {{"cx", "20"}, {"cy", "20"}, {"r", "10"}, {"fill", "red"}}, "fill", "blue");
    attributePatchedMatchesFresh(sheet, "circle", {{"cx", "20"}, {"cy", "20"}, {"r", "10"}}, "r", "15");
    // A <button>'s class and disabled (it reads disabled again when restyled).
    attributePatchedMatchesFresh(".on{background:#cfc}", "button", {}, "class", "on");
    attributePatchedMatchesFresh("", "button", {}, "disabled", "");
    attributePatchedMatchesFresh("", "button", {{"disabled", ""}}, "disabled", nullptr);
    // Several changes in one session, then one commit; the same attribute twice.
    {
        PaintContainer c, fresh;
        element::ptr target, expected;
        auto doc = attrDocument(c, sheet, "div", {{"class", "a"}}, target);
        auto reference = attrDocument(fresh, sheet, "div", {{"class", "b"}, {"id", "y"}, {"style", "width:60px"}}, expected);
        CHECK(doc->set_element_attribute(target, "id", "x"));
        CHECK(doc->set_element_attribute(target, "class", "b"));
        CHECK(doc->set_element_attribute(target, "id", "y"));
        CHECK(doc->set_element_attribute(target, "style", "width:60px"));
        doc->commit_patch();
        doc->render(litehtml::pixel_t(160.0f));
        CHECK(dump_of(doc) == dump_of(reference));
        CHECK(painted(c, doc) == painted(fresh, reference));
    }
    // Setting what is already there changes nothing.
    {
        PaintContainer c;
        element::ptr target;
        auto doc = attrDocument(c, sheet, "div", {{"class", "a"}}, target);
        const std::string before = dump_of(doc);
        CHECK(doc->set_element_attribute(target, "class", "a"));
        CHECK(doc->set_element_attribute(target, "id", nullptr));
        doc->commit_patch();
        doc->render(litehtml::pixel_t(160.0f));
        CHECK(dump_of(doc) == before);
    }
}

static void attributeRefused(const char* sheet, const char* tag, litehtml::string_map attrs, const char* name, const char* value) {
    PaintContainer c;
    element::ptr target;
    auto doc = attrDocument(c, sheet, tag, attrs, target);
    const std::string before = dump_of(doc);
    const std::string paint = painted(c, doc);
    if (doc->can_set_element_attribute(target, name, value)) std::printf("  accepted: <%s> %s\n", tag, name);
    CHECK(!doc->can_set_element_attribute(target, name, value));
    CHECK(!doc->set_element_attribute(target, name, value));
    doc->commit_patch();
    doc->render(litehtml::pixel_t(160.0f));
    CHECK(dump_of(doc) == before);
    CHECK(painted(c, doc) == paint);
}

// Telegram (VENDOR.md edit 17), fix round 1.
static void testSetAttributeFixRound() {
    // I1: :link in an ancestor position names href, so an href change reaches the span (edit 77), either way.
    attributePatchedMatchesFresh("a:link span{color:#c00} span{color:#00c}", "a+span", {}, "href", "x");
    attributePatchedMatchesFresh("a:link span{color:#c00} span{color:#00c}", "a+span", {{"href", "x"}}, "href", nullptr);
    attributePatchedMatchesFresh("a:link span{color:#c00} span{color:#00c}", "a+span", {{"href", "x"}}, "href", "y");
    // ... while a class on the anchor, which no selector names, still patches, and the span follows the anchor.
    attributePatchedMatchesFresh("a:link span{color:#c00} span{color:#00c} .k{font-weight:bold}", "a+span", {{"href", "x"}}, "class", "k");

    // I4: href x -> y -> x -> y, one commit each: :link must survive the memo (match epoch).
    {
        PaintContainer c, fresh;
        element::ptr target, expected;
        const char* sheet = "a:link{color:#909} a{color:#090}";
        auto doc = attrDocument(c, sheet, "a", {{"href", "x"}}, target);
        auto reference = attrDocument(fresh, sheet, "a", {{"href", "y"}}, expected);
        for (const char* href : {"y", "x", "y"}) {
            CHECK(doc->set_element_attribute(target, "href", href));
            doc->commit_patch();
            doc->render(litehtml::pixel_t(160.0f));
        }
        CHECK(doc->root()->select_one("a:link") != nullptr);
        CHECK(dump_of(doc) == dump_of(reference));
        CHECK(painted(c, doc) == painted(fresh, reference));
    }

    // I3: one re-match for a whole attribute map.
    {
        PaintContainer c, fresh;
        element::ptr target, expected;
        const char* sheet = ".a{color:#c00} .b{color:#0a0;padding:3px} #y{background:#fc0}";
        auto doc = attrDocument(c, sheet, "div", {{"class", "a"}}, target);
        auto reference = attrDocument(fresh, sheet, "div", {{"class", "b"}, {"id", "y"}, {"style", "width:60px"}, {"data-x", "1"}}, expected);
        CHECK(doc->attribute_rematches() == 0);
        CHECK(doc->set_element_attributes(target, {{"class", "b"}, {"id", "y"}, {"style", "width:60px"}, {"data-x", "1"}}));
        CHECK(doc->attribute_rematches() == 1);
        doc->commit_patch();
        doc->render(litehtml::pixel_t(160.0f));
        CHECK(dump_of(doc) == dump_of(reference));
        CHECK(painted(c, doc) == painted(fresh, reference));
        // The same map again: nothing to do.
        CHECK(doc->set_element_attributes(target, {{"class", "b"}, {"id", "y"}, {"style", "width:60px"}, {"data-x", "1"}}));
        CHECK(doc->attribute_rematches() == 1);
        // The single-attribute form is one re-match each.
        CHECK(doc->set_element_attribute(target, "class", "a"));
        CHECK(doc->set_element_attribute(target, "data-x", "2"));
        CHECK(doc->attribute_rematches() == 3);
        doc->commit_patch();
    }

    // The svg element itself, body's style, a mixed-case and a prefixed attribute.
    attributePatchedMatchesFresh("", "svg", {{"width", "40"}, {"height", "40"}, {"viewBox", "0 0 40 40"}}, "width", "60");
    attributePatchedMatchesFresh("", "svg", {{"width", "40"}, {"height", "40"}, {"viewBox", "0 0 40 40"}}, "viewBox", "0 0 20 20");
    attributePatchedMatchesFresh("", "svg", {{"width", "40"}, {"height", "40"}, {"viewBox", "0 0 40 40"}}, "viewBox", nullptr);
    attributePatchedMatchesFresh("", "body", {{"style", "margin:0"}}, "style", "margin:10px;background:#eee");
    attributePatchedMatchesFresh("", "body", {}, "style", "margin:0;color:#c00");
    attributePatchedMatchesFresh("", "circle", {{"cx", "20"}, {"cy", "20"}, {"r", "10"}}, "xlink:title", "t");
    attributePatchedMatchesFresh("", "circle", {{"cx", "20"}, {"cy", "20"}, {"r", "10"}, {"Fill", "red"}}, "Fill", "blue");

    // I2, under edit 84: with a ::before or ::after rule with content, a patch is made at the caps too: near one the commit
    // replays the style pass in a build's order, so the patched document equals a fresh build, which makes pseudo-element
    // content after all text, in document order. The shapes that got past a byte bound: function name case and spacing,
    // and a second element's rule whose content overlaps in a fresh build.
    {
        const char* sheets[] = {
            ".x::before{content:\"a b c d\"} .x{color:#c00}",
            ".x::before{content:ATTR(title)} .z::before{content:\"q\"}",
            ".x::before{content:attr (title)} .z::before{content:\"q\"}",
            "[title]::before{content:attr(title)} .k::before{content:attr(title)} .x::before{content:\"a b c d\"}",
            ".x:after{content:\"a b c d\"}",
        };
        const litehtml::string_map title = {{"title", "t t t t t t t t t t"}};
        int compared = 0, capped = 0;
        for (const char* sheet : sheets) {
            for (int words : {0, 4000, 4990, 5004}) {
                fillerWords = words;
                PaintContainer c, fresh, textFresh;
                element::ptr target, expected, textExpected;
                auto doc = attrDocument(c, sheet, "div", title, target);
                litehtml::string_map classed = title;
                classed["class"] = "x";
                auto reference = attrDocument(fresh, sheet, "div", classed, expected);
                beforeText = "other words";
                auto textReference = attrDocument(textFresh, sheet, "div", classed, textExpected);
                beforeText = "before";
                CHECK(doc->pseudo_content_possible());
                auto p = doc->root()->select_one("p");
                CHECK(doc->set_element_attribute(target, "class", "x"));
                doc->commit_patch();
                doc->render(litehtml::pixel_t(160.0f));
                CHECK(dump_of(doc) == dump_of(reference));
                CHECK(painted(c, doc) == painted(fresh, reference));
                CHECK(doc->text_elements() == reference->text_elements());
                CHECK(doc->text_limited() == reference->text_limited() && doc->pseudo_limited() == reference->pseudo_limited());
                // Then a text patch (edit 16), unless the document's own text is at the cap: a fresh build cuts the filler
                // after it, which is the caller's walk to find (WidgetRuntime's RenderCut), not the fork's.
                std::vector<element::ptr> pieces;
                if (doc->document_text_pieces() + 2 > litehtml::document::max_text_elements) {
                    CHECK(!doc->can_replace_text(p, 0, p->children().size(), "other words"));
                    continue;
                }
                CHECK(doc->can_replace_text(p, 0, p->children().size(), "other words"));
                CHECK(doc->replace_text(p, 0, p->children().size(), "other words", pieces));
                doc->commit_patch();
                doc->render(litehtml::pixel_t(160.0f));
                CHECK(dump_of(doc) == dump_of(textReference));
                CHECK(painted(c, doc) == painted(textFresh, textReference));
                CHECK(doc->text_elements() == textReference->text_elements());
                capped += textReference->text_limited() ? 1 : 0;
                compared++;
            }
        }
        CHECK(compared > 0);
        CHECK(capped > 0);
        fillerWords = 0;
        // What is not content does not count: a pseudo-element rule without `content`, with `content:none`, and content
        // on a real element; and then patches work near the cap and equal a fresh build, limits included.
        for (const char* sheet : {".x::before{color:#c00}", ".x::before{content:none}", ".x{color:#c00;content:\"abc\"}",
                                  ".x::first-line{color:#c00}"}) {
            int accepted = 0;
            for (int words = 4950; words <= 5010; words += 7) {
                fillerWords = words;
                PaintContainer c, fresh;
                element::ptr target, expected;
                auto doc = attrDocument(c, sheet, "div", {}, target);
                auto reference = attrDocument(fresh, sheet, "div", {{"class", "x"}}, expected);
                CHECK(!doc->pseudo_content_possible());
                if (!doc->set_element_attribute(target, "class", "x")) continue;
                accepted++;
                doc->commit_patch();
                doc->render(litehtml::pixel_t(160.0f));
                CHECK(dump_of(doc) == dump_of(reference));
                CHECK(painted(c, doc) == painted(fresh, reference));
                CHECK(c.limits == fresh.limits);
                CHECK(doc->text_elements() == reference->text_elements());
            }
            CHECK(accepted > 0);
        }
        fillerWords = 0;
        // The master sheet's own rules: summary::before declares content, so a document with a <summary> is refused and
        // one without is not.
        {
            PaintContainer c;
            element::ptr target;
            auto without = attrDocument(c, "", "div", {}, target);
            CHECK(!without->pseudo_content_possible());
            CHECK(without->can_set_element_attribute(target, "class", "x"));
            auto doc = std::make_shared<litehtml::document>(&c);
            doc->set_document_mode(litehtml::no_quirks_mode);
            auto root = make(doc, "html");
            auto body = make(doc, "body");
            auto details = make(doc, "details");
            auto summary = make(doc, "summary");
            text(doc, summary, "sum");
            add(doc, details, summary);
            auto p = make(doc, "p");
            text(doc, p, "text");
            add(doc, details, p);
            add(doc, body, details);
            add(doc, root, body);
            doc->finalize_from_external_root(root, litehtml::telegram_master_css());
            doc->render(litehtml::pixel_t(160.0f));
            CHECK(doc->pseudo_content_possible());
            CHECK(doc->can_set_element_attribute(p, "class", "x"));
            CHECK(doc->can_replace_text(p, 0, 1, "other"));
        }
    }

    // A control makes its lh-* parts when it is matched again, and a build makes them between the master and author passes
    // (edit 84: the commit's replay makes them there too). type text -> range in one patch, then a text patch near the
    // cap: each equals a fresh build with the same text.
    {
        const char* sheet = "lh-range-thumb::before{content:\"B1 B2 B3 B4 B5 B6 B7 B8 B9 B10 B11 B12 B13 B14 B15 B16 B17 B18 B19 B20\"}"
                            " input lh-range-thumb::before{content:\"q\"}";
        const char* newText = "n1 n2 n3 n4 n5 n6 n7 n8 n9 n10 n11 n12 n13 n14 n15 n16 n17 n18 n19 n20";
        int typed = 0, texted = 0;
        for (int words = 4900; words <= 5010; words += 3) {
            fillerWords = words;
            PaintContainer c, fresh;
            element::ptr target, expected;
            auto doc = attrDocument(c, sheet, "input", {{"type", "text"}}, target);
            beforeText = newText;
            auto reference = attrDocument(fresh, sheet, "input", {{"type", "range"}}, expected);
            beforeText = "before";
            if (doc->set_element_attribute(target, "type", "range")) {
                typed++;
                doc->commit_patch();
            }
            auto p = doc->root()->select_one("p");
            if (p && doc->can_replace_text(p, 0, p->children().size(), newText)) {
                texted++;
                std::vector<element::ptr> pieces;
                CHECK(doc->replace_text(p, 0, p->children().size(), newText, pieces));
                doc->commit_patch();
                doc->render(litehtml::pixel_t(160.0f));
                const bool same = dump_of(doc) == dump_of(reference) && painted(c, doc) == painted(fresh, reference) &&
                                  doc->text_elements() == reference->text_elements() &&
                                  doc->text_limited() == reference->text_limited();
                if (!same) {
                    std::printf("  range then text differs at %d filler words: pieces %d/%d limited %d/%d replays %llu\n", words,
                                doc->text_elements(), reference->text_elements(), doc->text_limited(), reference->text_limited(),
                                (unsigned long long)doc->generated_replays());
                    std::istringstream a(dump_of(doc)), b(dump_of(reference));
                    std::string la, lb;
                    int line = 0, shown = 0;
                    while (std::getline(a, la) && std::getline(b, lb) && shown < 6) {
                        line++;
                        if (la != lb) { std::printf("    line %d: [%s] vs [%s]\n", line, la.c_str(), lb.c_str()); shown++; }
                    }
                }                CHECK(same);
            }
        }
        fillerWords = 0;
        std::printf("  range shape: %d type patches, %d text patches accepted\n", typed, texted);
        // Every type change patches; a text past the document's own cap is refused here (the caller's walk cuts the filler
        // after it, as a build does), and every other one patches.
        CHECK(typed == 37 && texted > 20);
    }

    // The table-cell cap: a span change past 200,000 cells is made (edit 84: the commit recounts the cells from the root,
    // cutting them as a build does); each equals a fresh build.
    {
        auto build = [](PaintContainer& c, const char* bspan, element::ptr& b) {
            auto doc = std::make_shared<litehtml::document>(&c);
            doc->set_document_mode(litehtml::no_quirks_mode);
            auto root = make(doc, "html");
            auto body = make(doc, "body");
            auto table = make(doc, "table");
            auto tr = make(doc, "tr");
            auto a = make(doc, "td", {{"colspan", "1000"}, {"rowspan", "199"}});
            text(doc, a, "a");
            b = make(doc, "td", {{"colspan", bspan}});
            text(doc, b, "b");
            auto tbody = make(doc, "tbody");
            add(doc, tr, a);
            add(doc, tr, b);
            add(doc, tbody, tr);
            add(doc, table, tbody);
            add(doc, body, table);
            add(doc, root, body);
            doc->finalize_from_external_root(root, litehtml::telegram_master_css());
            doc->render(litehtml::pixel_t(160.0f));
            return doc;
        };
        PaintContainer c;
        element::ptr b;
        auto doc = build(c, "1", b);
        CHECK(doc->table_cells() == 199001);
        CHECK(doc->can_set_element_attribute(b, "colspan", "2"));         // 199,001 + 1
        CHECK(doc->can_set_element_attribute(b, "colspan", "1000"));      // 200,000 exactly
        CHECK(doc->can_set_element_attribute(b, "rowspan", "2"));         // 199,002
        litehtml::string_map big = {{"colspan", "1000"}, {"rowspan", "2"}};
        CHECK(doc->can_set_element_attributes(b, big));                   // 2,000 cells: past the cap
        // Pending cells are threaded through.
        litehtml::document::attribute_growth pending;
        CHECK(doc->can_set_element_attributes(b, {{"colspan", "500"}}, &pending) && pending.cells == 499);
        CHECK(doc->can_set_element_attributes(b, {{"colspan", "1000"}}, &pending) && pending.cells == 499 + 999);
        // An accepted change equals a fresh build.
        PaintContainer fresh;
        element::ptr expected;
        auto reference = build(fresh, "3", expected);
        CHECK(doc->set_element_attribute(b, "colspan", "3"));
        doc->commit_patch();
        doc->render(litehtml::pixel_t(160.0f));
        CHECK(dump_of(doc) == dump_of(reference));
        CHECK(painted(c, doc) == painted(fresh, reference));
        CHECK(c.limits == fresh.limits);
        // Past the cap, equal to a fresh build that cuts there.
        PaintContainer freshPast;
        auto built = [&] {
            auto d = std::make_shared<litehtml::document>(&freshPast);
            d->set_document_mode(litehtml::no_quirks_mode);
            auto root = make(d, "html");
            auto body = make(d, "body");
            auto table = make(d, "table");
            auto tr = make(d, "tr");
            auto a = make(d, "td", {{"colspan", "1000"}, {"rowspan", "199"}});
            text(d, a, "a");
            auto bb = make(d, "td", {{"colspan", "1000"}, {"rowspan", "2"}});
            text(d, bb, "b");
            auto tbody = make(d, "tbody");
            add(d, tr, a);
            add(d, tr, bb);
            add(d, tbody, tr);
            add(d, table, tbody);
            add(d, body, table);
            add(d, root, body);
            d->finalize_from_external_root(root, litehtml::telegram_master_css());
            d->render(litehtml::pixel_t(160.0f));
            return d;
        }();
        CHECK(doc->set_element_attributes(b, big));
        doc->commit_patch();
        doc->render(litehtml::pixel_t(160.0f));
        CHECK(dump_of(doc) == dump_of(built));
        CHECK(painted(c, doc) == painted(freshPast, built));
        CHECK(doc->table_cells() == built->table_cells());
    }
}

// Telegram (VENDOR.md edit 18): litehtml's get_font answered no font for size 0 and left the metrics as they were, so an
// element restyled to font-size 0 kept its old line height where a fresh one has none.
static void testFontSizeZeroMatchesFresh() {
    attributePatchedMatchesFresh("", "div", {}, "style", "font-size:0");
    attributePatchedMatchesFresh("", "div", {}, "style", "font-size:0;line-height:0");
    attributePatchedMatchesFresh("", "div", {{"style", "font-size:0"}}, "style", "font-size:4px");
    attributePatchedMatchesFresh(".z{font-size:0}", "div", {}, "class", "z");
}

static void testSetAttributeRefusals() {
    // A class, an id and an attribute name in a selector's ancestor position reach what they name (edit 77).
    attributePatchedMatchesFresh(".on p{color:#c00}", "div", {}, "class", "on");
    attributePatchedMatchesFresh(".on p{color:#c00}", "div", {{"class", "on"}}, "class", nullptr);
    attributePatchedMatchesFresh("#x p{color:#c00}", "div", {}, "id", "x");
    attributePatchedMatchesFresh("[hidden] p{color:#c00}", "div", {}, "hidden", "");
    // Sibling combinators anywhere in the sheets. (A positional pseudo-class reads an element's place, which no
    // attribute changes: VENDOR.md edit 42.)
    attributePatchedMatchesFresh("p:nth-child(2){color:#c00}", "div", {}, "class", "z");
    attributePatchedMatchesFresh("p:first-child{color:#c00}", "div", {}, "id", "z");
    attributePatchedMatchesFresh("div + p{color:#c00}", "div", {}, "class", "z");
    // Counters (edit 78: they run again in a build's order).
    attributePatchedMatchesFresh("p{counter-increment:n}", "div", {}, "class", "z");
    // An option inside a select (and the select itself, which is not restylable in place).
    {
        PaintContainer c;
        auto doc = std::make_shared<litehtml::document>(&c);
        doc->set_document_mode(litehtml::no_quirks_mode);
        auto root = make(doc, "html");
        auto body = make(doc, "body");
        auto select = make(doc, "select");
        auto one = make(doc, "option");
        text(doc, one, "one");
        auto two = make(doc, "option");
        text(doc, two, "two");
        add(doc, select, one);
        add(doc, select, two);
        add(doc, body, select);
        add(doc, root, body);
        doc->finalize_from_external_root(root, litehtml::telegram_master_css());
        doc->render(litehtml::pixel_t(160.0f));
        const std::string before = dump_of(doc);
        CHECK(!doc->can_set_element_attribute(two, "selected", ""));
        CHECK(!doc->set_element_attribute(two, "selected", ""));
        CHECK(!doc->set_element_attribute(select, "class", "x"));
        CHECK(!doc->set_element_attribute(select, "disabled", ""));
        doc->commit_patch();
        doc->render(litehtml::pixel_t(160.0f));
        CHECK(dump_of(doc) == before);
    }
    // An inline style touching a counter, going in or out; a custom property or var().
    attributePatchedMatchesFresh("", "div", {}, "style", "counter-reset:n");
    attributePatchedMatchesFresh("", "div", {{"style", "counter-reset:n"}}, "style", "color:red");
    attributePatchedMatchesFresh("", "div", {{"style", "counter-reset:n"}}, "style", nullptr);
    attributePatchedMatchesFresh("", "div", {}, "style", "--x:1");
    attributePatchedMatchesFresh("", "div", {}, "style", "color:var(--x, #c00)");
    attributePatchedMatchesFresh("", "div", {{"style", "--x:1"}}, "style", "color:red");
    attributePatchedMatchesFresh("", "div", {{"style", "--x:1"}}, "style", nullptr);
    // An element no one patches in place: a textarea; and one that is not in the document.
    attributeRefused("", "textarea", {}, "placeholder", "hint");
    {
        PaintContainer c;
        element::ptr target;
        auto doc = attrDocument(c, "", "div", {}, target);
        auto loose = make(doc, "div");
        CHECK(!doc->can_set_element_attribute(loose, "class", "a"));
        CHECK(!doc->set_element_attribute(loose, "class", "a"));
        CHECK(!doc->set_element_attribute(nullptr, "class", "a"));
        CHECK(!doc->set_element_attribute(target, nullptr, "a"));
        CHECK(!doc->set_element_attribute(target, "", "a"));
    }
}

static void testBuildCapsMatchCreateNode() {
    {
        LimitContainer c;
        auto doc = std::make_shared<litehtml::document>(&c);
        CHECK(doc->external_element_allowed(255));
        CHECK(!c.limits.empty() == false);
        CHECK(!doc->external_element_allowed(256));
        CHECK(c.limits.size() == 1 && c.limits[0] == "depth");
    }
    {
        LimitContainer c;
        auto doc = std::make_shared<litehtml::document>(&c);
        bool all = true;
        for (int n = 0; n < 20000; n++) all = doc->external_element_allowed(1) && all;
        CHECK(all);
        CHECK(c.limits.empty());
        CHECK(!doc->external_element_allowed(1));
        CHECK(c.limits.size() == 1 && c.limits[0] == "elements");
    }
    // Hostile shapes: the same element counts as the parse.
    auto build = [](LimitContainer& c, const std::function<void(const litehtml::document::ptr&, const element::ptr&, int&)>& fill) {
        auto doc = std::make_shared<litehtml::document>(&c);
        doc->set_document_mode(litehtml::no_quirks_mode);
        int n = 0;
        auto root = make(doc, "html");
        doc->external_element_allowed(0);
        auto head = make(doc, "head");
        doc->external_element_allowed(1);
        add(doc, root, head);
        auto body = make(doc, "body");
        doc->external_element_allowed(1);
        add(doc, root, body);
        fill(doc, body, n);
        doc->finalize_from_external_root(root, litehtml::telegram_master_css());
        return doc;
    };
    {
        LimitContainer ext, par;
        auto doc = build(ext, [](const litehtml::document::ptr& d, const element::ptr& body, int&) {
            element::ptr parent = body;
            for (int depth = 2; depth < 302; depth++) {
                if (!d->external_element_allowed(depth)) break;
                auto el = make(d, "div");
                add(d, parent, el);
                parent = el;
            }
        });
        std::string markup = "<html><head></head><body>";
        for (int n = 0; n < 300; n++) markup += "<div>";
        auto reference = litehtml::document::createFromString(litehtml::estring(markup), &par, litehtml::telegram_master_css());
        CHECK(count_elements(doc->root()) == count_elements(reference->root()));
        CHECK(!ext.limits.empty() && ext.limits[0] == "depth");
        CHECK(!par.limits.empty() && par.limits[0] == "depth");
    }
    {
        LimitContainer ext, par;
        auto doc = build(ext, [](const litehtml::document::ptr& d, const element::ptr& body, int&) {
            for (int n = 0; n < 20001; n++) {
                if (!d->external_element_allowed(2)) continue;
                add(d, body, make(d, "span"));
            }
        });
        std::string markup = "<html><head></head><body>";
        for (int n = 0; n < 20001; n++) markup += "<span></span>";
        auto reference = litehtml::document::createFromString(litehtml::estring(markup), &par, litehtml::telegram_master_css());
        CHECK(count_elements(doc->root()) == count_elements(reference->root()));
        CHECK(count_elements(doc->root()) == 20000);
        CHECK(!ext.limits.empty() && ext.limits[0] == "elements");
        CHECK(!par.limits.empty() && par.limits[0] == "elements");
    }
}

static void testMasterCssIsTwidgets() {
    const std::string& css = litehtml::telegram_master_css();
    CHECK(css.find("a:link { cursor: pointer; }") != std::string::npos);
    CHECK(css.find("[hidden], template, datalist { display: none; }") != std::string::npos);
    const std::string base = litehtml::master_css;
    const size_t link = base.find("a:link");
    CHECK(link != std::string::npos);
    CHECK(css.compare(0, link, base, 0, link) == 0);
}

// Telegram (VENDOR.md edit 18): structure patched in place. A document is described by specs, so the patched one can be
// compared with one built afresh from the final description.
struct Spec {
    std::string tag;               // empty: a text
    litehtml::string_map attrs;
    std::string text;              // a text's data, or an element's single text child when not empty
    std::vector<Spec> kids;
    bool hover = false;            // :hover set before the document is finalized, as WidgetRuntime's build sets it
};

static Spec el(const char* tag, const char* t = "", litehtml::string_map attrs = {}, std::vector<Spec> kids = {}) {
    return Spec{tag, std::move(attrs), t, std::move(kids)};
}

static Spec txt(const char* t) {
    return Spec{"", {}, t, {}};
}

// A detached element subtree for `spec` (an element spec), built as WidgetRuntime builds one: its text through
// make_text_pieces, which asks the cap nothing (can_insert_subtree counts the pieces).
static void pieces(const litehtml::document::ptr& doc, const element::ptr& parent, const std::string& t) {
    std::vector<element::ptr> made;
    doc->make_text_pieces(parent, t.c_str(), made);
    for (const auto& piece : made) add(doc, parent, piece);
}

static element::ptr build(const litehtml::document::ptr& doc, const Spec& spec) {
    auto e = make(doc, spec.tag.c_str(), spec.attrs);
    if (spec.hover) e->set_pseudo_class(litehtml::_hover_, true);
    if (!spec.text.empty()) pieces(doc, e, spec.text);
    for (const Spec& kid : spec.kids) {
        if (kid.tag.empty()) pieces(doc, e, kid.text);
        else add(doc, e, build(doc, kid));
    }
    return e;
}

// html > [head > style(sheet)...] body(style=margin:0, kids): a <style> for each of `sheets`, an empty one holding no
// text. `body` gets the body.
static element::ptr structureRoot(const litehtml::document::ptr& doc, const std::vector<std::string>& sheets,
                                  const std::vector<Spec>& kids, element::ptr& body) {
    auto root = make(doc, "html");
    auto head = make(doc, "head");
    for (const std::string& sheet : sheets) {
        auto style = make(doc, "style");
        if (!sheet.empty()) text(doc, style, sheet.c_str());
        add(doc, head, style);
    }
    add(doc, root, head);
    body = make(doc, "body", {{"style", "margin:0"}});
    for (const Spec& kid : kids) {
        if (kid.tag.empty()) text(doc, body, kid.text.c_str());
        else add(doc, body, build(doc, kid));
    }
    add(doc, root, body);
    return root;
}

static litehtml::document::ptr structureDocument(PaintContainer& c, const std::vector<std::string>& sheets,
                                                 const std::vector<Spec>& kids, element::ptr& body, bool render = true) {
    auto doc = std::make_shared<litehtml::document>(&c);
    doc->set_document_mode(litehtml::no_quirks_mode);
    auto root = structureRoot(doc, sheets, kids, body);
    if (!c.rootDeclarations.empty()) doc->set_root_declarations(c.rootDeclarations);
    doc->finalize_from_external_root(root, litehtml::telegram_master_css());
    if (render) doc->render(litehtml::pixel_t(200.0f));
    return doc;
}

// html > [head > style(sheet)] body(style=margin:0, kids), the <style> only when `sheet` is not empty.
static litehtml::document::ptr structureDocument(PaintContainer& c, const char* sheet, const std::vector<Spec>& kids,
                                                 element::ptr& body, bool render = true) {
    return structureDocument(c, *sheet ? std::vector<std::string>{sheet} : std::vector<std::string>{}, kids, body, render);
}

// The caps the document's content has reached (edit 84: what a fresh build of it reports; a patched document's container
// has heard every cap its history reached, a replay's again).
static std::string capsReached(const litehtml::document::ptr& doc) {
    return std::string(doc->text_limited() ? "text " : "") + (doc->pseudo_limited() ? "elements " : "") +
           (doc->style_bytes_limited() ? "style-bytes " : "") + (doc->table_limited() ? "table" : "");
}

// Commits and lays out `doc`, then compares it with a document built afresh from `kids`: placements, height, everything
// painted, the text-piece count and the limits reported.
static void structureMatchesFresh(PaintContainer& c, const litehtml::document::ptr& doc,
                                  const std::vector<std::string>& sheets, const std::vector<Spec>& kids, const char* what,
                                  int width = 300, int reduced = 0, int scheme = 0) {
    doc->commit_patch();
    doc->render(litehtml::pixel_t(200.0f));
    PaintContainer fresh;
    fresh.width = width;
    fresh.reduced = reduced;
    fresh.scheme = scheme;
    fresh.rootDeclarations = c.rootDeclarations;
    element::ptr body;
    auto reference = structureDocument(fresh, sheets, kids, body);
    const bool same = dump_of(doc) == dump_of(reference) && float(doc->height()) == float(reference->height()) &&
                      painted(c, doc) == painted(fresh, reference) && doc->text_elements() == reference->text_elements() &&
                      capsReached(doc) == capsReached(reference);
    if (!same) std::printf("  structure differs after: %s\n%s---\n%s", what, dump_of(doc).c_str(), dump_of(reference).c_str());
    CHECK(dump_of(doc) == dump_of(reference));
    CHECK(float(doc->height()) == float(reference->height()));
    CHECK(painted(c, doc) == painted(fresh, reference));
    CHECK(doc->text_elements() == reference->text_elements());
    CHECK(capsReached(doc) == capsReached(reference));
    if (doc->style_bytes_charged() != reference->style_bytes_charged())
        std::printf("  style bytes %zu, a fresh document's %zu after: %s\n", doc->style_bytes_charged(),
                    reference->style_bytes_charged(), what);
    CHECK(doc->style_bytes_charged() == reference->style_bytes_charged());
}

static void structureMatchesFresh(PaintContainer& c, const litehtml::document::ptr& doc, const char* sheet,
                                  const std::vector<Spec>& kids, const char* what, int width = 300, int reduced = 0,
                                  int scheme = 0) {
    structureMatchesFresh(c, doc, *sheet ? std::vector<std::string>{sheet} : std::vector<std::string>{}, kids, what, width,
                          reduced, scheme);
}

// structureMatchesFresh against a document built with :hover set on the elements whose ids are `ids`.
static void pseudoMatchesFresh(PaintContainer& c, const litehtml::document::ptr& doc, const char* sheet,
                               std::vector<Spec> kids, const std::vector<std::string>& ids, const char* what) {
    std::vector<Spec*> stack;
    for (Spec& kid : kids) stack.push_back(&kid);
    while (!stack.empty()) {
        Spec* spec = stack.back();
        stack.pop_back();
        auto found = spec->attrs.find("id");
        if (found != spec->attrs.end() && std::find(ids.begin(), ids.end(), found->second) != ids.end()) spec->hover = true;
        for (Spec& kid : spec->kids) stack.push_back(&kid);
    }
    structureMatchesFresh(c, doc, sheet, kids, what);
}

// A parent's children but its ::before and ::after removed and `subtrees` inserted between them, as removals and
// insertions (what WidgetRuntime makes of new children); true when each was taken.
static bool replaceKids(const litehtml::document::ptr& doc, const element::ptr& parent, const std::vector<element::ptr>& subtrees) {
    bool taken = true;
    {
        const litehtml::elements_list children = parent->children();
        for (const auto& child : children) {
            if (child->tag() != litehtml::__tag_before_ && child->tag() != litehtml::__tag_after_) taken = doc->remove_subtree(child) && taken;
        }
    }
    size_t index = 0;
    for (const auto& child : parent->children()) {
        if (child->tag() != litehtml::__tag_before_) break;
        index++;
    }
    for (const auto& subtree : subtrees) taken = doc->insert_subtree(parent, index++, subtree) && taken;
    return taken;
}

static element::ptr childAt(const element::ptr& parent, size_t index) {
    auto it = parent->children().begin();
    std::advance(it, index);
    return *it;
}

// VENDOR.md edit 42: a rule positional in its subject alone lets an insertion or a removal through, and the commit
// matches the parent's other element children again, so the result is a fresh document's; a parent the rule cannot reach
// (its children's tags) is left alone.
static void testSubjectPositionsMatchSiblingsAgain() {
    const char* sheet = "p:first-child{color:#00c} p:last-child{color:#0c0} p:nth-child(2n){background:#eee}"
                        " body>:first-child{margin-top:7px} li:first-child{color:#c00}";
    std::vector<Spec> kids = {el("p", "one"), el("p", "two"), el("div", "", {}, {el("span", "s")}), el("p", "three")};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, sheet, kids, body);
    CHECK(doc->insert_subtree(body, 0, build(doc, el("p", "new first"))));
    kids.insert(kids.begin(), el("p", "new first"));
    structureMatchesFresh(c, doc, sheet, kids, "insert at 0 under positions");
    CHECK(doc->insert_subtree(body, body->children().size(), build(doc, el("p", "new last"))));
    kids.push_back(el("p", "new last"));
    structureMatchesFresh(c, doc, sheet, kids, "append under positions");
    CHECK(doc->remove_subtree(childAt(body, 0)));
    kids.erase(kids.begin());
    structureMatchesFresh(c, doc, sheet, kids, "remove the first under positions");
    // Into the div: no rule's subject is a span, and the div is no body.
    auto div = childAt(body, 2);
    CHECK(!doc->positions_reach(div));
    CHECK(doc->insert_subtree(div, 0, build(doc, el("span", "t"))));
    kids[2].kids.insert(kids[2].kids.begin(), el("span", "t"));
    structureMatchesFresh(c, doc, sheet, kids, "insert where no position reaches");
    CHECK(doc->positions_reach(body));
}

static void testInsertRemoveMatchesFresh() {
    const char* sheet = ".a{color:#c00;background:#00f} p{margin:2px} li{color:#0a0} td{padding:3px;border:1px solid #000}"
                        " .n{font-weight:bold;background:#fc0} b{color:#090} .box p{color:#00c}";
    std::vector<Spec> kids = {
        el("p", "one", {{"class", "a"}}),
        el("div", "", {}, {txt("two "), el("b", "bold")}),
        el("p", "three"),
        el("ul", "", {}, {el("li", "x"), el("li", "y")}),
        el("table", "", {}, {el("tbody", "", {}, {el("tr", "", {}, {el("td", "c1")})})}),
        el("div", "", {{"class", "box"}}),
    };
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, sheet, kids, body);
    // Append.
    CHECK(doc->insert_subtree(body, body->children().size(), build(doc, el("p", "appended", {{"class", "n"}}))));
    kids.push_back(el("p", "appended", {{"class", "n"}}));
    structureMatchesFresh(c, doc, sheet, kids, "append");
    // insertBefore at 0.
    CHECK(doc->insert_subtree(body, 0, build(doc, el("div", "first", {{"class", "a"}}))));
    kids.insert(kids.begin(), el("div", "first", {{"class", "a"}}));
    structureMatchesFresh(c, doc, sheet, kids, "insert at 0");
    // Remove the middle child (p "three", now at index 3).
    CHECK(doc->remove_subtree(childAt(body, 3)));
    kids.erase(kids.begin() + 3);
    structureMatchesFresh(c, doc, sheet, kids, "remove the middle child");
    // A move: the <b> out of the div into the .box, where `.box p` does not reach it, and a p into the .box, where it
    // does; one session.
    auto div = childAt(body, 2);
    CHECK(doc->remove_subtree(childAt(div, 2)));   // div: [two, space, b]... the b is after "two" and its space
    kids[2].kids.pop_back();
    auto box = childAt(body, 5);
    CHECK(doc->insert_subtree(box, 0, build(doc, el("b", "bold"))));
    CHECK(doc->remove_subtree(childAt(body, 0)));
    CHECK(doc->insert_subtree(box, 1, build(doc, el("div", "first", {{"class", "a"}}))));
    CHECK(doc->insert_subtree(box, 2, build(doc, el("p", "in box"))));
    kids[5].kids = {el("b", "bold"), el("div", "first", {{"class", "a"}}), el("p", "in box")};
    kids.erase(kids.begin());
    structureMatchesFresh(c, doc, sheet, kids, "move between parents");
    // A table row, and a list item (whose list_index layout writes again).
    auto tbody = childAt(childAt(body, 3), 0);
    CHECK(doc->insert_subtree(tbody, tbody->children().size(), build(doc, el("tr", "", {}, {el("td", "c2"), el("td", "c3")}))));
    kids[3].kids[0].kids.push_back(el("tr", "", {}, {el("td", "c2"), el("td", "c3")}));
    auto ul = childAt(body, 2);
    CHECK(doc->insert_subtree(ul, 0, build(doc, el("li", "w"))));
    kids[2].kids.insert(kids[2].kids.begin(), el("li", "w"));
    structureMatchesFresh(c, doc, sheet, kids, "table row and list item");
    // A text inserted directly, as pieces, and a text removed.
    std::vector<element::ptr> pieces;
    auto first = childAt(body, 1);   // the div holding "two "
    doc->make_text_pieces(first, " more words", pieces);
    CHECK(pieces.size() == 4);
    for (size_t i = 0; i < pieces.size(); i++) CHECK(pieces[i]->parent() == nullptr && doc->insert_subtree(first, first->children().size(), pieces[i]));
    kids[1].kids.push_back(txt(" more words"));
    structureMatchesFresh(c, doc, sheet, kids, "text pieces inserted");
    CHECK(doc->remove_subtree(childAt(first, 0)));   // "two"
    CHECK(doc->remove_subtree(childAt(first, 0)));   // " "
    kids[1].kids.erase(kids[1].kids.begin());
    structureMatchesFresh(c, doc, sheet, kids, "text pieces removed");
}

// Every refusal answers false, changes nothing (the dump and the piece count) and reports no limit.
static void structureRefused(const char* what, const litehtml::document::ptr& doc, PaintContainer& c, const std::function<bool()>& ask,
                             const std::function<bool()>& apply) {
    const std::string before = dump_of(doc);
    const int pieces = doc->text_elements();
    const bool asked = ask(), applied = apply();
    if (asked || applied) std::printf("  accepted: %s\n", what);
    CHECK(!asked);
    CHECK(!applied);
    CHECK(dump_of(doc) == before);
    CHECK(doc->text_elements() == pieces);
    CHECK(c.limits.empty());
}

// VENDOR.md edits 16 and 18: a <button> reads nothing of its children, so structure inside one is patched in place.
static void testStructureInsideAButton() {
    const char* sheet = "";
    std::vector<Spec> kids = {el("button", "go", {{"id", "b"}}), el("p", "after")};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, sheet, kids, body);
    auto button = doc->root()->select_one("#b");
    CHECK(button != nullptr);
    if (!button) return;
    auto span = build(doc, el("span", "s"));
    CHECK(doc->can_insert_subtree(button, button->children().size(), span));
    CHECK(doc->insert_subtree(button, button->children().size(), span));
    kids[0].kids.push_back(el("span", "s"));
    structureMatchesFresh(c, doc, sheet, kids, "a span into a button");
}

static void testStructureRefusals() {
    const std::vector<Spec> kids = {el("p", "one"), el("select", "", {}, {el("option", "o")}), el("div", "two"),
                                    el("svg", "", {{"width", "20"}, {"height", "20"}}), el("button", "b")};
    const std::vector<Spec> plain = {el("p", "one"), el("div", "two")};
    // `path` picks the parent from the body down (empty: the body).
    auto refuseInsert = [&](const char* what, const char* sheet, std::vector<size_t> path, const Spec& spec,
                            const std::vector<Spec>* children = nullptr) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, children ? *children : kids, body);
        auto parent = body;
        for (size_t index : path) parent = childAt(parent, index);
        auto sub = build(doc, spec);
        const int before = doc->text_elements();   // the subtree's pieces are alive
        structureRefused(what, doc, c, [&] { return doc->can_insert_subtree(parent, 0, sub); },
                         [&] { return doc->insert_subtree(parent, 0, sub); });
        CHECK(sub->parent() == nullptr);
        CHECK(doc->text_elements() == before);
    };
    auto refuseRemove = [&](const char* what, const char* sheet, size_t index, const std::vector<Spec>* children = nullptr) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, children ? *children : kids, body);
        auto victim = childAt(body, index);
        structureRefused(what, doc, c, [&] { return doc->can_remove_subtree(victim); }, [&] { return doc->remove_subtree(victim); });
        CHECK(victim->parent() == body);
    };
    // Document-level elements, inserted or removed.
    refuseInsert("a div holding a <select>", "", {}, el("div", "", {}, {el("select")}));
    refuseInsert("a <body>", "", {}, el("body", "x"));
    refuseRemove("the <select>", "", 1);
    // Inside <select> and a form control (an svg replaces itself: testStructureInsideAnSvg).
    refuseInsert("an <option> into the <select>", "", {1}, el("option", "p"));
    refuseInsert("a span into the <option>", "", {1, 0}, el("span", "p"));
    // What the parent's own appendChild refuses: a <table> takes tbody, thead, tfoot and caption only.
    const std::vector<Spec> table = {el("table", "", {}, {el("tbody", "", {}, {el("tr", "", {}, {el("td", "c")})})})};
    refuseInsert("a tr into the table", "", {0}, el("tr", "", {}, {el("td", "d")}), &table);
    // A form control's parts' content, brought by the subtree, is no refusal (edit 84: the commit's replay makes it where a
    // build does).
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "lh-range-thumb::after{content:'x'}", plain, body);
        CHECK(doc->insert_subtree(body, 0, build(doc, el("input", "", {{"type", "range"}}))));
        std::vector<Spec> next = plain;
        next.insert(next.begin(), el("input", "", {{"type", "range"}}));
        structureMatchesFresh(c, doc, "lh-range-thumb::after{content:'x'}", next, "an input with an lh-* part rule");
    }
    // The same sheets let what they do not reach through.
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", table, body);
        CHECK(doc->can_insert_subtree(childAt(body, 0), 1, build(doc, el("tbody", "", {}, {el("tr", "", {}, {el("td", "d")})}))));
        CHECK(doc->can_insert_subtree(childAt(body, 0), 0, build(doc, el("caption", "c"))));
    }
    for (const char* sheet : {"q::before{content:'x'}", "p::before{content:'x'}", "lh-range-thumb::after{content:'x'}",
                              "p::before{color:red}", "p{counter-increment:x}", "div{counter-increment:x}"}) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, plain, body);
        auto sub = build(doc, el("div", "", {}, {el("p", "x"), el("span", "y")}));
        CHECK(doc->can_insert_subtree(body, 1, sub));
        CHECK(doc->can_remove_subtree(childAt(body, 1)));
    }
    // The parent, the subtree and the index.
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", kids, body);
        auto attached = childAt(body, 0);
        structureRefused("an attached subtree", doc, c, [&] { return doc->can_insert_subtree(body, 0, attached); },
                         [&] { return doc->insert_subtree(body, 0, attached); });
        auto detached = build(doc, el("div"));
        auto sub = build(doc, el("p", "x"));
        structureRefused("a detached parent", doc, c, [&] { return doc->can_insert_subtree(detached, 0, sub); },
                         [&] { return doc->insert_subtree(detached, 0, sub); });
        structureRefused("an index past the end", doc, c, [&] { return doc->can_insert_subtree(body, 99, sub); },
                         [&] { return doc->insert_subtree(body, 99, sub); });
        PaintContainer cs;
        element::ptr bodys;
        auto styled = structureDocument(cs, "p{color:#000}", kids, bodys);
        auto style = childAt(childAt(styled->root(), 0), 0);
        CHECK(style->tag() == litehtml::_style_);
        std::vector<element::ptr> sheetText;
        styled->make_text_pieces(style, "div{color:red}", sheetText);
        CHECK(sheetText.size() == 1);
        structureRefused("a <style>'s text", styled, cs, [&] { return styled->can_insert_subtree(style, 1, sheetText[0]); },
                         [&] { return styled->insert_subtree(style, 1, sheetText[0]); });
        structureRefused("the root", doc, c, [&] { return doc->can_remove_subtree(doc->root()); },
                         [&] { return doc->remove_subtree(doc->root()); });
        structureRefused("a detached element", doc, c, [&] { return doc->can_remove_subtree(sub); },
                         [&] { return doc->remove_subtree(sub); });
        // A form control's generated part.
        PaintContainer ci;
        element::ptr bodyi;
        auto withInput = structureDocument(ci, "", {el("input", "", {{"type", "range"}})}, bodyi);
        auto input = childAt(bodyi, 0);
        CHECK(!input->children().empty());
        structureRefused("an lh-* part", withInput, ci, [&] { return withInput->can_remove_subtree(childAt(input, 0)); },
                         [&] { return withInput->remove_subtree(childAt(input, 0)); });
    }
}

// 5,000 words: 9,999 text pieces, a document's text cap less one.
static std::string capWords() {
    std::string words;
    for (int n = 0; n < 5000; n++) words += n ? " w" : "w";
    return words;
}

// VENDOR.md edits 18 and 19: structure beside ::before/::after content is patched; the content of what a patch inserts
// is made by the commit's match, in the inserted element's place, as a fresh build makes it.
static void testStructureBesidePseudoContent() {
    const char* sheet = "p::before{content:'x'} p{margin:1px}";
    const std::vector<Spec> base = {el("p", "one"), el("div", "two"), el("p", "three")};
    {
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> kids = base;
        auto doc = structureDocument(c, sheet, kids, body);
        auto sub = build(doc, el("p", "new"));
        CHECK(doc->can_insert_subtree(body, 1, sub));
        CHECK(doc->insert_subtree(body, 1, sub));
        kids.insert(kids.begin() + 1, el("p", "new"));
        structureMatchesFresh(c, doc, sheet, kids, "a <p> inserted beside ::before content");
    }
    {
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> kids = base;
        auto doc = structureDocument(c, sheet, kids, body);
        CHECK(doc->can_remove_subtree(childAt(body, 0)));
        CHECK(doc->remove_subtree(childAt(body, 0)));
        kids.erase(kids.begin());
        structureMatchesFresh(c, doc, sheet, kids, "a <p> removed beside ::before content");
    }
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, base, body);
        const std::vector<Spec> kids = {el("div", "a"), el("p", "b"), el("p", "c")};
        std::vector<element::ptr> built;
        for (const Spec& kid : kids) built.push_back(build(doc, kid));
        CHECK(replaceKids(doc, body, built));
        structureMatchesFresh(c, doc, sheet, kids, "the body's children replaced beside ::before content");
    }
    {
        // The master sheet's summary::before, brought by the subtree into a document with no <summary>.
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> kids = base;
        auto doc = structureDocument(c, sheet, kids, body);
        const Spec details = el("details", "", {}, {el("summary", "s"), el("p", "d")});
        auto sub = build(doc, details);
        CHECK(doc->can_insert_subtree(body, 2, sub));
        CHECK(doc->insert_subtree(body, 2, sub));
        kids.insert(kids.begin() + 2, details);
        structureMatchesFresh(c, doc, sheet, kids, "a <summary> inserted (the master sheet's ::before)");
    }
    {
        const char* words = "p::before{content:'a b c'}";
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> kids = base;
        auto doc = structureDocument(c, words, kids, body);
        auto sub = build(doc, el("p", "new"));
        CHECK(doc->can_insert_subtree(body, 3, sub));
        CHECK(doc->insert_subtree(body, 3, sub));
        kids.push_back(el("p", "new"));
        structureMatchesFresh(c, doc, words, kids, "a <p> inserted under several-piece ::before content");
    }
}

// The caps: depth, elements, text pieces and table cells. What is accepted equals a fresh build, limits included.
static void testStructureCaps() {
    // Depth: body > 250 nested divs; an element at depth 256 is refused.
    {
        PaintContainer c;
        element::ptr body;
        Spec chain = el("div", "deep");
        for (int n = 0; n < 249; n++) chain = el("div", "", {}, {chain});
        std::vector<Spec> kids = {chain};
        auto doc = structureDocument(c, "", kids, body);
        element::ptr deepest = body;   // depth 1
        while (!deepest->children().empty() && deepest->children().front()->tag() == litehtml::_div_) deepest = deepest->children().front();
        int depth = 0;
        for (auto p = deepest->parent(); p; p = p->parent()) depth++;
        CHECK(depth == 251);
        // Children of `deepest` are at depth 252: a subtree four levels deep reaches 255, five reaches 256.
        Spec four = el("i", "", {}, {el("i", "", {}, {el("i", "", {}, {el("i", "x")})})});
        Spec five = el("i", "", {}, {four});
        auto sub = build(doc, five);
        structureRefused("depth 256", doc, c, [&] { return doc->can_insert_subtree(deepest, 0, sub); },
                         [&] { return doc->insert_subtree(deepest, 0, sub); });
        CHECK(doc->insert_subtree(deepest, 0, build(doc, four)));
        doc->commit_patch();
        doc->render(litehtml::pixel_t(200.0f));
        CHECK(c.limits.empty());
    }
    // Elements: 19,995 counted by external_element_allowed, then insertions of 6 and 5 elements.
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", {}, body, false);
        for (int n = 0; n < 19995; n++) CHECK(doc->external_element_allowed(2));
        auto six = build(doc, el("div", "", {}, {el("i"), el("i"), el("i"), el("i"), el("i")}));
        structureRefused("past max_build_elements", doc, c, [&] { return doc->can_insert_subtree(body, 0, six); },
                         [&] { return doc->insert_subtree(body, 0, six); });
        litehtml::document::structure_growth growth;
        CHECK(doc->can_remove_subtree(childAt(doc->root(), 0), nullptr) == false);   // head: a document-level element
        auto five = build(doc, el("div", "", {}, {el("i"), el("i"), el("i"), el("i")}));
        CHECK(doc->can_insert_subtree(body, 0, five, &growth));
        CHECK(growth.elements == 5);
        CHECK(!doc->can_insert_subtree(body, 0, five, &growth));   // twice is past the cap
        CHECK(doc->insert_subtree(body, 0, five));
        CHECK(!doc->can_insert_subtree(body, 0, build(doc, el("i"))));
        CHECK(doc->remove_subtree(five));
        CHECK(doc->can_insert_subtree(body, 0, build(doc, el("i"))));
        doc->commit_patch();
    }
    // Text pieces: 9,990 in a paragraph, a 4-piece one beside it; then 13 pieces more.
    {
        std::string words;
        for (int n = 0; n < 4995; n++) words += n ? " w" : "w";   // 9,989 pieces
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> kids = {el("p", words.c_str()), el("p", "a b")};
        auto doc = structureDocument(c, "", kids, body);
        const int base = doc->text_elements();
        CHECK(base == 9989 + 3);
        auto big = build(doc, el("p", "1 2 3 4 5 6 7"));   // 13 pieces: 10,005 alive
        structureRefused("past the text cap", doc, c, [&] { return doc->can_insert_subtree(body, 2, big); },
                         [&] { return doc->insert_subtree(body, 2, big); });
        litehtml::document::structure_growth growth;
        CHECK(doc->can_remove_subtree(childAt(body, 1), &growth));
        CHECK(growth.released == 3);
        CHECK(!doc->can_insert_subtree(body, 2, big, nullptr));
        CHECK(!doc->can_insert_subtree(body, 2, big, &growth));   // 10,005 alive, 3 to be released: 10,002 > 10,000
        CHECK(growth.released == 3);
        big.reset();
        auto fits = build(doc, el("p", "1 2 3 4 5"));   // 9 pieces: 9,992 + 9 - 3 = 9,998
        CHECK(doc->remove_subtree(childAt(body, 1)));
        CHECK(doc->insert_subtree(body, 1, fits));
        kids[1] = el("p", "1 2 3 4 5");
        structureMatchesFresh(c, doc, "", kids, "near the text cap");
    }
    // Table cells: one td of 1000 x 199 cells is 199,000; 1000 x 200 passes the cap with the table's own cell.
    {
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> kids = {el("table", "", {}, {el("tbody", "", {}, {el("tr", "", {}, {el("td", "c")})})})};
        auto doc = structureDocument(c, "", kids, body);
        CHECK(doc->table_cells() == 1);
        auto tr = childAt(childAt(childAt(body, 0), 0), 0);
        // Past the cap: inserted, and the replacement cuts the cells as a build does (edit 84).
        auto wide = build(doc, el("td", "w", {{"colspan", "1000"}, {"rowspan", "200"}}));
        CHECK(doc->can_insert_subtree(tr, 1, wide));
        CHECK(doc->insert_subtree(tr, 1, wide));
        kids[0].kids[0].kids[0].kids.push_back(el("td", "w", {{"colspan", "1000"}, {"rowspan", "200"}}));
        structureMatchesFresh(c, doc, "", kids, "past the cell cap");
        CHECK(doc->remove_subtree(wide));
        wide.reset();   // the piece count compares what the documents hold
        kids[0].kids[0].kids[0].kids.pop_back();
        CHECK(doc->insert_subtree(tr, 1, build(doc, el("td", "w", {{"colspan", "1000"}, {"rowspan", "199"}}))));
        kids[0].kids[0].kids[0].kids.push_back(el("td", "w", {{"colspan", "1000"}, {"rowspan", "199"}}));
        structureMatchesFresh(c, doc, "", kids, "near the cell cap");
        CHECK(doc->table_cells() == 199001);
    }
}

// Under sibling combinators and positional pseudo-classes, insert_subtree and remove_subtree are taken, the siblings a rule
// can reach matched again in place (edit 90): an item whose box does not change keeps its render item, one whose box the
// match changes is a seed. New children keep the generated content where it is.
static void testStructureUnderPositionalSelectorsMatchesFresh() {
    const char* sheet = "li:nth-child(2n){color:#f00;background:#eee} li + li{margin-top:3px} .x ~ li{font-weight:bold}"
                        " li:last-child{background:#0f0} li:first-child span{color:#00f}";
    std::vector<Spec> kids = {el("ul", "", {}, {el("li", "", {}, {el("span", "a")}), el("li", "b", {{"class", "x"}}), el("li", "c")})};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, sheet, kids, body);
    CHECK(doc->structure_reaches_siblings());
    auto ul = childAt(body, 0);
    CHECK(doc->can_insert_subtree(ul, 0, build(doc, el("li", "n"))));
    CHECK(doc->can_remove_subtree(childAt(ul, 0)));
    std::vector<Spec> next = {el("li", "n"), el("li", "", {}, {el("span", "a")}), el("li", "b", {{"class", "x"}}), el("li", "c"),
                              el("li", "", {}, {el("span", "d")})};
    std::vector<element::ptr> built;
    for (const Spec& spec : next) built.push_back(build(doc, spec));
    CHECK(replaceKids(doc, ul, built));
    built.clear();   // the piece count compares what the documents hold
    kids[0].kids = next;
    structureMatchesFresh(c, doc, sheet, kids, "new children under positional selectors");
    // Down to one item, then none.
    CHECK(replaceKids(doc, ul, {build(doc, el("li", "only"))}));
    kids[0].kids = {el("li", "only")};
    structureMatchesFresh(c, doc, sheet, kids, "one item left");
    CHECK(replaceKids(doc, ul, {}));
    kids[0].kids = {};
    structureMatchesFresh(c, doc, sheet, kids, "no item left");
    // And under counters (edit 78).
    const char* countedSheet = "ol{counter-reset:n} li{counter-increment:n} li::before{content:counter(n) '. '}";
    std::vector<Spec> countedKids = {el("ol", "", {}, {el("li", "a"), el("li", "b"), el("li", "c")})};
    PaintContainer cc;
    element::ptr body2;
    auto counted = structureDocument(cc, countedSheet, countedKids, body2);
    CHECK(replaceKids(counted, childAt(body2, 0), {build(counted, el("li", "x")), build(counted, el("li", "y"))}));
    countedKids[0].kids = {el("li", "x"), el("li", "y")};
    structureMatchesFresh(cc, counted, countedSheet, countedKids, "an ordered list's items replaced");
}

// Telegram (VENDOR.md edit 18): one selector-step budget per session. A document of `divs` divs under a sheet of `rules`
// `div` rules, the last of which colours them, built inside a session; `used` gets the steps the build took.
static litehtml::document::ptr stepDocument(PaintContainer& c, int rules, int divs, element::ptr& body, int64_t& used,
                                            int64_t limit = litehtml::document::default_selector_steps) {
    std::string sheet;
    for (int i = 0; i < rules - 1; i++) sheet += "div{margin-left:0}";
    sheet += "div{color:#ff0000}";
    auto doc = std::make_shared<litehtml::document>(&c);
    doc->set_document_mode(litehtml::no_quirks_mode);
    auto root = make(doc, "html");
    auto head = make(doc, "head");
    auto style = make(doc, "style");
    text(doc, style, sheet.c_str());
    add(doc, head, style);
    add(doc, root, head);
    body = make(doc, "body");
    for (int i = 0; i < divs; i++) add(doc, body, build(doc, el("div", "x")));
    add(doc, root, body);
    doc->begin_selector_steps(limit);
    doc->finalize_from_external_root(root, litehtml::telegram_master_css());
    used = doc->end_selector_steps();
    doc->render(litehtml::pixel_t(300.0f));
    return doc;
}

static int coloured(const element::ptr& parent) {
    int n = 0;
    for (const auto& child : parent->children()) n += child->css().get_color().red == 255;
    return n;
}

static void testSelectorStepsAreOneBudgetPerSession() {
    // One div's steps, measured in a session of its own.
    int64_t perDiv = 0;
    {
        PaintContainer c;
        element::ptr body;
        int64_t used = 0;
        auto doc = stepDocument(c, 1000, 0, body, used);
        auto div = build(doc, el("div", "x"));
        doc->begin_selector_steps();
        CHECK(doc->insert_subtree(body, 0, div));
        doc->commit_patch();
        perDiv = doc->end_selector_steps();
        CHECK(perDiv >= 1000);
        CHECK(div->css().get_color().red == 255);
    }
    // Two roots and three sheets share one session: a limit of a div and a half colours the first and not the second.
    // (Without the edit each outermost pass had 4,000,000 steps of its own, and both were coloured.)
    {
        PaintContainer c;
        element::ptr body;
        int64_t used = 0;
        auto doc = stepDocument(c, 1000, 0, body, used);
        auto first = build(doc, el("div", "x")), second = build(doc, el("div", "y"));
        doc->begin_selector_steps(perDiv + perDiv / 2);
        CHECK(doc->insert_subtree(body, 0, first));
        CHECK(doc->insert_subtree(body, 1, second));
        doc->commit_patch();
        const int64_t shared = doc->end_selector_steps();
        CHECK(shared > perDiv + perDiv / 2);   // cut
        CHECK(first->css().get_color().red == 255);
        CHECK(second->css().get_color().red != 255);
    }
    // The reviewer's parity probe: 1,000 rules, 4,099 divs. A fresh build in a session passes 4,000,000 steps and leaves
    // the last divs uncoloured; a patch that matched in a session of its own would colour an appended div. A session
    // limited to what the build left colours nothing, as the fresh build of the final document does not colour its last
    // div.
    {
        PaintContainer c;
        element::ptr body;
        int64_t used = 0;
        auto doc = stepDocument(c, 1000, 4099, body, used);
        CHECK(used > litehtml::document::default_selector_steps);
        const int built = coloured(body);
        CHECK(built < 4099 && built > 3900);
        auto div = build(doc, el("div", "last"));
        doc->begin_selector_steps(std::max<int64_t>(0, litehtml::document::default_selector_steps - used));
        CHECK(doc->insert_subtree(body, body->children().size(), div));
        doc->commit_patch();
        doc->end_selector_steps();
        PaintContainer cf;
        element::ptr bodyf;
        int64_t usedf = 0;
        stepDocument(cf, 1000, 4100, bodyf, usedf);
        CHECK(coloured(bodyf) == built);
        CHECK(bodyf->children().back()->css().get_color().red != 255);
        CHECK(div->css().get_color().red != 255);
        // A patch session the caller opened no budget for opens its own (4,000,000): the appended div is coloured. A cut
        // boot's first commit replays the style pass uncut (note_match_cut, testACutBootReplaysAtItsFirstCommit).
        auto again = build(doc, el("div", "own session"));
        CHECK(doc->insert_subtree(body, body->children().size(), again));
        doc->commit_patch();
        CHECK(again->css().get_color().red == 255);
    }
    // The reviewer's work probe: 300 roots in one patch session under a 16,000-selector rule share its 4,000,000 steps
    // (250 roots' worth), where each outermost pass had 4,000,000 of its own before the edit (and all 300 were coloured,
    // at 300 times the work).
    {
        std::string sheet;
        for (int i = 0; i < 15999; i++) sheet += "div,";
        sheet += "div{color:#ff0000}";
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet.c_str(), {}, body);
        std::vector<element::ptr> roots;
        for (int i = 0; i < 300; i++) {
            roots.push_back(build(doc, el("div", "x")));
            CHECK(doc->insert_subtree(body, body->children().size(), roots.back()));
        }
        doc->commit_patch();
        const int red = coloured(body);
        if (red > 251) std::printf("  %d of 300 roots coloured in one patch session\n", red);
        CHECK(red >= 249 && red <= 251);
        CHECK(doc->selector_steps_used() == 0);   // the session closed with the commit
    }
    // A session counts only its own document's matching: another document parsed on the thread while it is open (it
    // opens none of its own) counts into it nothing, and still matches with litehtml's own budget.
    {
        PaintContainer ca;
        element::ptr bodyA;
        int64_t used = 0;
        auto a = stepDocument(ca, 10, 0, bodyA, used);
        a->begin_selector_steps(1000000);
        litehtml_test::TestContainer legacy;
        auto parsed = litehtml::document::createFromString(litehtml::estring("<style>p{color:red}</style><p>a</p><p>b</p>"), &legacy,
                                                           litehtml::telegram_master_css());
        CHECK(parsed->root()->select_one("p")->css().get_color().red == 255);
        CHECK(a->selector_steps_used() == 0);
        CHECK(a->end_selector_steps() == 0);
    }
}

// Telegram (VENDOR.md edit 84): a boot whose matching litehtml's budget cut (note_match_cut) replays the style pass at
// its first commit, whatever the session changed, within the replay's limit: the patched document is matched as an uncut
// build's. The mark goes with that replay: the next commit replays nothing.
static void testACutBootReplaysAtItsFirstCommit() {
    PaintContainer c;
    element::ptr body;
    int64_t used = 0;
    auto doc = stepDocument(c, 1000, 4099, body, used);
    CHECK(used > litehtml::document::default_selector_steps);
    CHECK(coloured(body) < 4099);
    doc->note_match_cut();
    const uint64_t replays = doc->generated_replays();
    // A text replaced by the same text: it matches nothing.
    element::ptr first = body->children().front();
    std::vector<element::ptr> pieces;
    doc->begin_selector_steps(int64_t(1) << 60);
    CHECK(doc->replace_text(first, 0, first->children().size(), "x", pieces));
    doc->commit_patch();
    doc->end_selector_steps();
    doc->render(litehtml::pixel_t(300.0f));
    CHECK(doc->generated_replays() == replays + 1);
    CHECK(coloured(body) == 4099);
    PaintContainer cf;
    element::ptr bodyf;
    int64_t usedf = 0;
    auto fresh = stepDocument(cf, 1000, 4099, bodyf, usedf, int64_t(1) << 60);
    CHECK(dump_of(doc) == dump_of(fresh));
    CHECK(painted(c, doc) == painted(cf, fresh));
    doc->begin_selector_steps(int64_t(1) << 60);
    CHECK(doc->replace_text(first, 0, first->children().size(), "x", pieces));
    doc->commit_patch();
    doc->end_selector_steps();
    CHECK(doc->generated_replays() == replays + 1);
}

// Telegram (VENDOR.md edit 18): a table's rows are placed once per layout. render_item_table shifted each row down by
// its top captions with +=, and nothing else places a row, so every layout of a kept render tree (a text or attribute
// patch's) moved the cells' placements down again.
static void testTableRowsArePlacedOncePerLayout() {
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, "", {el("table", "", {}, {el("caption", "cap"), el("tbody", "", {}, {el("tr", "", {}, {el("td", "a")})})}),
                                         el("p", "p")}, body);
    const std::string once = dump_of(doc);
    for (int n = 0; n < 3; n++) {
        doc->invalidate_layout_cache();
        doc->render(litehtml::pixel_t(200.0f));
    }
    if (dump_of(doc) != once) std::printf("  table rows moved:\n%s---\n%s", once.c_str(), dump_of(doc).c_str());
    CHECK(dump_of(doc) == once);
}

// Telegram (VENDOR.md edit 18), Ruling E22: the filter loop's bound. A ::before/::after rule creates pseudo-elements for
// the tag it names, or for every tag (`*` with more than the pseudo-element), unless its content is none, and they are
// matched against every rule too; a form control's lh-* parts count with it (with their pseudo-elements when a rule can
// make those); and generated elements are their owner's weight, so a matched tree has the bound it had before matching.
static void testMatchingBoundCountsPseudoElementsAndParts() {
    struct Case {
        const char* sheet;
        size_t div, p, input;
    };
    const Case cases[] = {
        {"", 1, 1, 4},
        {"div::before{color:red}", 3, 1, 4},
        {"div::before{content:none} p::after{content:none}", 1, 1, 4},
        {"*::before{color:red}", 1, 1, 4},
        {".x::after{color:red}", 3, 3, 12},
        {"lh-input-text::before{color:red}", 1, 1, 10},
    };
    for (const Case& k : cases) {
        PaintContainer c;
        element::ptr body;
        const std::vector<Spec> kids = {el("div", "d", {{"class", "x"}}), el("p", "p"), el("input", "", {{"value", "v"}}),
                                        el("input", "", {{"type", "number"}})};
        auto doc = structureDocument(c, k.sheet, kids, body);
        const auto creators = doc->pseudo_element_creators();
        CHECK(litehtml::document::matching_weight(*childAt(body, 0), creators) == k.div);
        CHECK(litehtml::document::matching_weight(*childAt(body, 1), creators) == k.p);
        CHECK(litehtml::document::matching_weight(*childAt(body, 2), creators) == k.input);
        // The matched inputs hold their parts (a number input two), and the matched div its ::after where `.x` made one.
        CHECK(!childAt(body, 2)->children().empty());
        CHECK(childAt(body, 3)->children().size() == 2);
        // Matched or not, the same bound.
        for (size_t i = 0; i < kids.size(); i++) {
            const size_t fresh = litehtml::document::matching_bound(build(doc, kids[i]), creators);
            const size_t matched = litehtml::document::matching_bound(childAt(body, i), creators);
            if (fresh != matched) std::printf("  bound %zu fresh, %zu matched: %s, child %zu\n", fresh, matched, k.sheet, i);
            CHECK(fresh == matched);
        }
    }
    // The master sheet's summary::before creates for a summary only.
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, "", {el("summary", "s"), el("div", "d")}, body);
    const auto creators = doc->pseudo_element_creators();
    CHECK(creators.creatable(childAt(body, 0)->tag()));
    CHECK(!creators.creatable(childAt(body, 1)->tag()));
    CHECK(!creators.every && !creators.parts);
}

// Telegram (VENDOR.md edit 20): the paint walk. Logs every container call drawing makes, and, during a walk, which visit's
// paint made it (-1: the traversal's own call).
struct WalkContainer : litehtml_test::TestContainer {
    struct Call {
        std::string what;
        int visit = -1;
    };
    std::vector<Call> log;
    int current = -1;
    void note(const char* what) { log.push_back({what, current}); }
    void draw_text(litehtml::uint_ptr, const char*, litehtml::uint_ptr, litehtml::web_color, const litehtml::position&) override { note("text"); }
    void draw_list_marker(litehtml::uint_ptr, const litehtml::list_marker&) override { note("marker"); }
    void draw_image(litehtml::uint_ptr, const litehtml::background_layer&, const std::string&, const std::string&) override { note("image"); }
    void draw_solid_fill(litehtml::uint_ptr, const litehtml::background_layer&, const litehtml::web_color&) override { note("fill"); }
    void draw_linear_gradient(litehtml::uint_ptr, const litehtml::background_layer&, const litehtml::background_layer::linear_gradient&) override { note("linear"); }
    void draw_radial_gradient(litehtml::uint_ptr, const litehtml::background_layer&, const litehtml::background_layer::radial_gradient&) override { note("radial"); }
    void draw_conic_gradient(litehtml::uint_ptr, const litehtml::background_layer&, const litehtml::background_layer::conic_gradient&) override { note("conic"); }
    void draw_borders(litehtml::uint_ptr, const litehtml::borders&, const litehtml::position&, bool) override { note("borders"); }
    void draw_box_shadow(litehtml::uint_ptr, const litehtml::position&, const litehtml::border_radiuses&, const litehtml::shadow_paint&) override { note("shadow"); }
    void draw_path(litehtml::uint_ptr, const litehtml::vector_path&) override { note("path"); }
    void draw_backdrop(litehtml::uint_ptr, const litehtml::filter_paint&) override { note("backdrop"); }
    void set_clip(const litehtml::position&, const litehtml::border_radiuses&) override { note("set-clip"); }
    void del_clip() override { note("del-clip"); }
    void suspend_clips() override { note("suspend"); }
    void resume_clips() override { note("resume"); }
    void set_clip_path(const litehtml::vector_path&) override { note("clip-path"); }
    void begin_group(litehtml::uint_ptr, const litehtml::paint_group&) override { note("group"); }
    void end_group(litehtml::uint_ptr) override { note("end-group"); }
    void draw_filtered(litehtml::uint_ptr hdc, const litehtml::filter_paint&, const std::function<void(litehtml::uint_ptr)>& paint) override {
        note("filter(");
        paint(hdc);
        note(")filter");
    }
    void draw_isolated(litehtml::uint_ptr hdc, const litehtml::position&, const std::function<void(litehtml::uint_ptr)>& paint) override {
        note("isolated(");
        paint(hdc);
        note(")isolated");
    }
    bool draw_cached(litehtml::uint_ptr, const litehtml::position&, uint64_t, const std::function<void(litehtml::uint_ptr)>&) override { return false; }
};

// Visits in order; runs each visit's paint when `paint` is set, attributing what it draws to the visit.
struct LogVisitor : litehtml::paint_visitor {
    WalkContainer& container;
    bool paint;
    std::vector<const litehtml::render_item*> visited;
    int contexts = 0, open = 0, passes = 0;
    LogVisitor(WalkContainer& c, bool p) : container(c), paint(p) {}
    void open_context(const std::shared_ptr<litehtml::render_item>&, litehtml::paint_context) override { contexts++; open++; }
    void close_context() noexcept override { open--; }
    void open_pass(const std::shared_ptr<litehtml::render_item>&, litehtml::draw_flag, int) override { passes++; }
    void close_pass() noexcept override {}
    void paint_element(const std::shared_ptr<litehtml::render_item>& item, litehtml::draw_flag, litehtml::pixel_t, litehtml::pixel_t,
                       const std::function<void()>& draw) override {
        visited.push_back(item.get());
        if (!paint) return;
        const int saved = container.current;
        container.current = int(visited.size()) - 1;
        draw();
        container.current = saved;
    }
};

// Task 4's fixture (WidgetRuntime's LayerTreeTests): one of every paint call and layer kind.
static const char* const kEveryKind =
    "<div style='border:1px solid red'>text</div>"
    "<div style='background-color:#00ff00;height:10px'></div>"
    "<div style='background-image:linear-gradient(red,blue);height:10px'></div>"
    "<div style='background-image:radial-gradient(red,blue);height:10px'></div>"
    "<div style='background-image:conic-gradient(red,blue);height:10px'></div>"
    "<div style='box-shadow:2px 3px 4px 1px black;height:10px'></div>"
    "<div style='opacity:.5'>half</div>"
    "<div style='transform:rotate(10deg)'>turned</div>"
    "<div style='overflow:hidden;border-radius:4px;height:20px'>clipped</div>"
    "<div style='filter:blur(2px)'>blurred</div>"
    "<div style='backdrop-filter:blur(3px);height:10px'></div>"
    "<div style='clip-path:circle(5px);height:10px'>c</div>"
    "<div style='position:fixed;left:0;top:0'>fixed</div>"
    "<svg width=20 height=20><rect width=10 height=10 fill=red /></svg>"
    "<ul><li>item</li></ul>"
    "<p style='text-shadow:3px 4px 2px red'>shadowed</p>"
    "<svg width=20 height=20><line x1=0 y1=5 x2=10 y2=5 stroke=blue stroke-width=2 /></svg>"
    "<svg width=20 height=20><path d='M0 10 C0 0 10 0 10 10' fill='#00ff00' /></svg>"
    "<img src='data:image/png;base64,AAAA'>";

static bool isPaintCall(const std::string& what) {
    return what != "set-clip" && what != "del-clip" && what != "suspend" && what != "resume" && what != "clip-path" &&
           what != "group" && what != "end-group" && what != "filter(" && what != ")filter" && what != "backdrop";
}

// walk_paint_order is draw(): with every visit painted it makes draw()'s calls in draw()'s order; without, only the
// traversal's own calls, which paint nothing. Each render item is visited once, and every paint call comes from a visit.
static void testWalkVisitsWhatDrawPaints() {
    for (const std::string html : {std::string(kEveryKind), std::string("<p>a <span style='background:red'>b</span> <b>c</b></p>"
                                                                       "<div style='float:left;overflow:hidden'>f <i>g</i></div>"
                                                                       "<div style='position:relative;z-index:-1'>n</div>"
                                                                       "<div style='position:absolute;z-index:2'>z</div>"
                                                                       "<p>x <span style='display:inline-block;background:#00f'>ib</span> y</p>"
                                                                       "<table><tr><td style='background:#ff0'>cell</td></tr></table>")}) {
        WalkContainer drawn;
        auto doc = litehtml_test::layout(drawn, html, 300);
        doc->draw(0, 0, 0, nullptr);
        const auto expected = drawn.log;

        WalkContainer painted;
        auto doc2 = litehtml_test::layout(painted, html, 300);
        LogVisitor visitor(painted, true);
        litehtml::walk_paint_order(*doc2, visitor, 0, 0, 0);
        CHECK(visitor.open == 0 && visitor.contexts > 1 && visitor.passes > 3);
        CHECK(painted.log.size() == expected.size());
        bool same = painted.log.size() == expected.size();
        for (size_t i = 0; same && i < expected.size(); i++) same = painted.log[i].what == expected[i].what;
        CHECK(same);
        if (!same) {
            std::printf("  walk differs from draw:\n");
            for (size_t i = 0; i < std::max(expected.size(), painted.log.size()); i++)
                std::printf("    %s | %s\n", i < expected.size() ? expected[i].what.c_str() : "-", i < painted.log.size() ? painted.log[i].what.c_str() : "-");
        }
        // Every paint call is a visit's, in visit order; the traversal's own calls are not.
        int last = -1;
        bool attributed = true, ordered = true;
        for (const auto& call : painted.log) {
            if (isPaintCall(call.what) && call.visit < 0) attributed = false;
            if (call.what == "backdrop" && call.visit >= 0) attributed = false;
            if (call.visit >= 0) {
                if (call.visit < last) ordered = false;
                last = call.visit;
            }
        }
        CHECK(attributed);
        CHECK(ordered);
        // Each render item's own paint happens once.
        CHECK(std::set<const litehtml::render_item*>(visitor.visited.begin(), visitor.visited.end()).size() == visitor.visited.size());
        CHECK(!visitor.visited.empty() && visitor.visited.front() == doc2->root_render().get());

        // Without painting, the traversal's own calls alone, in the same order, and the same visits.
        WalkContainer bare;
        auto doc3 = litehtml_test::layout(bare, html, 300);
        LogVisitor quiet(bare, false);
        litehtml::walk_paint_order(*doc3, quiet, 0, 0, 0);
        std::vector<std::string> own;
        for (const auto& call : painted.log)
            if (call.visit < 0) own.push_back(call.what);
        std::vector<std::string> walked;
        for (const auto& call : bare.log) walked.push_back(call.what);
        CHECK(walked == own);
        CHECK(quiet.visited.size() == visitor.visited.size());
        // A walk changes nothing draw() then does.
        WalkContainer again;
        auto doc4 = litehtml_test::layout(again, html, 300);
        LogVisitor walk(again, false);
        litehtml::walk_paint_order(*doc4, walk, 0, 0, 0);
        again.log.clear();
        doc4->draw(0, 0, 0, nullptr);
        bool unchanged = again.log.size() == expected.size();
        for (size_t i = 0; unchanged && i < expected.size(); i++) unchanged = again.log[i].what == expected[i].what;
        CHECK(unchanged);
    }
}

// Every render item of `doc`, kept alive so no address is reused while a test compares them.
static std::vector<std::shared_ptr<litehtml::render_item>> renderItems(const litehtml::document::ptr& doc) {
    std::vector<std::shared_ptr<litehtml::render_item>> out;
    std::vector<std::shared_ptr<litehtml::render_item>> stack{doc->root_render()};
    while (!stack.empty()) {
        auto item = stack.back();
        stack.pop_back();
        if (!item) continue;
        out.push_back(item);
        for (const auto& child : item->children()) stack.push_back(child);
    }
    return out;
}

struct RecordingObserver : litehtml::render_observer {
    std::set<const litehtml::render_item*> added, removed, texts;
    std::map<const litehtml::render_item*, unsigned> geometry;
    std::vector<std::pair<const litehtml::element*, bool>> restyled;
    // subtree_replaced's (old, new).
    std::vector<std::pair<const litehtml::render_item*, const litehtml::render_item*>> replaced;
    // subtree_linked's and subtree_unlinked's items (edit 89).
    std::vector<const litehtml::render_item*> linked, unlinked;
    void item_added(const std::shared_ptr<litehtml::render_item>& item) override { added.insert(item.get()); }
    void item_removed(const litehtml::render_item* item) override { removed.insert(item); }
    void item_geometry_changed(const litehtml::render_item* item, unsigned what) override { geometry[item] |= what; }
    void element_restyled(const litehtml::element* el, bool paint_order) override { restyled.push_back({el, paint_order}); }
    void text_replaced(const litehtml::render_item* inline_context) override { texts.insert(inline_context); }
    void subtree_replaced(const litehtml::render_item* old_item, const std::shared_ptr<litehtml::render_item>& new_item) override {
        replaced.push_back({old_item, new_item.get()});
    }
    void subtree_linked(const std::shared_ptr<litehtml::render_item>& item) override { linked.push_back(item.get()); }
    void subtree_unlinked(const litehtml::render_item* item) override { unlinked.push_back(item); }
    void clear() {
        added.clear(), removed.clear(), texts.clear(), geometry.clear(), restyled.clear(), replaced.clear();
        linked.clear(), unlinked.clear();
    }
};

struct Geometry {
    litehtml::position pos;
    litehtml::margins padding, borders;
    std::vector<litehtml::position> boxes;
};

static std::map<const litehtml::render_item*, Geometry> geometryOf(const std::vector<std::shared_ptr<litehtml::render_item>>& items) {
    std::map<const litehtml::render_item*, Geometry> out;
    for (const auto& item : items) {
        Geometry g;
        g.pos = item->pos();
        g.padding = item->get_paddings();
        g.borders = item->get_borders();
        item->for_inline_boxes([&](const litehtml::position& box, bool, bool) {
            g.boxes.push_back(box);
            return true;
        });
        out[item.get()] = g;
    }
    return out;
}

static bool samePos(const litehtml::position& a, const litehtml::position& b) {
    return a.x == b.x && a.y == b.y && a.width == b.width && a.height == b.height;
}

static bool sameMargins(const litehtml::margins& a, const litehtml::margins& b) {
    return a.left == b.left && a.right == b.right && a.top == b.top && a.bottom == b.bottom;
}

// The inline context an inline-level item is laid out in, or null.
static const litehtml::render_item* inlineContextOf(const litehtml::render_item* item) {
    for (auto p = item->parent(); p; p = p->parent()) {
        if (dynamic_cast<const litehtml::render_item_inline_context*>(p.get())) return p.get();
        if (!p->src_el()->is_inline() || p->src_el()->is_inline_box()) return nullptr;
    }
    return nullptr;
}

// What the observer was told matches what changed: the render items added and removed are exactly the difference of
// the trees, every box that layout moved or resized is reported (an inline item's through its inline context's reflow),
// and every report is a real change. The test compares; the fork never does outside the write site.
static void checkReports(const litehtml::document::ptr& doc, RecordingObserver& observer,
                         const std::vector<std::shared_ptr<litehtml::render_item>>& before,
                         const std::map<const litehtml::render_item*, Geometry>& was, const char* what) {
    const auto after = renderItems(doc);
    std::set<const litehtml::render_item*> a, b;
    for (const auto& item : before) a.insert(item.get());
    for (const auto& item : after) b.insert(item.get());
    std::set<const litehtml::render_item*> gone, came;
    for (const auto* item : a)
        if (!b.count(item)) gone.insert(item);
    for (const auto* item : b)
        if (!a.count(item)) came.insert(item);
    const bool exact = gone == observer.removed && came == observer.added;
    if (!exact) std::printf("  %s: %zu gone / %zu reported removed, %zu came / %zu reported added\n", what, gone.size(),
                            observer.removed.size(), came.size(), observer.added.size());
    CHECK(exact);
    const auto now = geometryOf(after);
    for (const auto& [item, g] : now) {
        auto old = was.find(item);
        if (old == was.end()) continue;
        const bool moved = !(old->second.pos.x == g.pos.x && old->second.pos.y == g.pos.y);
        const bool resized = !(old->second.pos.width == g.pos.width && old->second.pos.height == g.pos.height) ||
                             !sameMargins(old->second.padding, g.padding) || !sameMargins(old->second.borders, g.borders);
        const bool boxes = old->second.boxes.size() != g.boxes.size() ||
                           !std::equal(g.boxes.begin(), g.boxes.end(), old->second.boxes.begin(), samePos);
        auto reported = observer.geometry.find(item);
        const unsigned bits = reported == observer.geometry.end() ? 0 : reported->second;
        const litehtml::render_item* context = inlineContextOf(item);
        const unsigned contextBits = context && observer.geometry.count(context) ? observer.geometry.at(context) : 0;
        const bool covered = (moved || resized || boxes) == false ||
                             ((!moved || (bits & litehtml::render_observer::moved)) && (!resized || (bits & litehtml::render_observer::resized))) ||
                             (contextBits & litehtml::render_observer::reflowed);
        if (!covered) std::printf("  %s: an unreported change (moved %d resized %d boxes %d)\n", what, moved, resized, boxes);
        CHECK(covered);
        // Nothing unchanged is reported moved or resized.
        CHECK(!(bits & litehtml::render_observer::moved) || moved);
        CHECK(!(bits & litehtml::render_observer::resized) || resized);
    }
}

static void testObserverReportsEveryRenderTreeChange() {
    const char* sheet = ".a{color:#c00} .b{color:#00c;background-color:#eee} .o{opacity:.5} p{margin:0}";
    // A text patch the render tree survives: the paragraph's pieces are replaced, it re-flows onto two lines, and the
    // paragraph after it moves.
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, {el("p", "short"), el("p", "after"), el("div", "x", {{"class", "a"}})}, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        const auto before = renderItems(doc);
        const auto was = geometryOf(before);
        auto p = childAt(body, 0);
        std::vector<element::ptr> made;
        CHECK(doc->replace_text(p, 0, p->children().size(), "a much longer text that has to wrap here", made));
        doc->commit_patch();
        doc->render(litehtml::pixel_t(200.0f));
        CHECK(observer.texts.size() == 1 && observer.texts.count(p->get_render_item().get()));
        CHECK(!observer.added.empty() && !observer.removed.empty());
        checkReports(doc, observer, before, was, "text patch");
        auto after = childAt(body, 1)->get_render_item().get();
        CHECK(observer.geometry.count(after) && (observer.geometry.at(after) & litehtml::render_observer::moved));
        CHECK(observer.geometry.count(p->get_render_item().get()));
        // The paragraph before nothing changed above is not reported.
        doc->set_render_observer(nullptr);
    }
    // A neutral class change: the tree is kept, nothing is added or removed, the element is reported restyled, with
    // paint order when the change is opacity.
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, {el("p", "one"), el("div", "x", {{"class", "a"}}), el("p", "two")}, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        const auto before = renderItems(doc);
        const auto was = geometryOf(before);
        auto div = childAt(body, 1);
        CHECK(doc->set_element_attribute(div, "class", "b"));
        doc->commit_patch();
        doc->render(litehtml::pixel_t(200.0f));
        CHECK(observer.restyled.size() == 1 && observer.restyled[0].first == div.get() && !observer.restyled[0].second);
        checkReports(doc, observer, before, was, "class patch");
        CHECK(observer.added.empty() && observer.removed.empty());
        observer.clear();
        const auto before2 = renderItems(doc);
        const auto was2 = geometryOf(before2);
        CHECK(doc->set_element_attribute(div, "class", "b o"));
        doc->commit_patch();
        doc->render(litehtml::pixel_t(200.0f));
        CHECK(observer.restyled.size() == 1 && observer.restyled[0].first == div.get() && observer.restyled[0].second);
        checkReports(doc, observer, before2, was2, "opacity class patch");
        doc->set_render_observer(nullptr);
    }
    // A block appended to the body is linked (edit 89: subtree_linked), and a block made inline is linked and unlinked
    // (edit 109: its run's anonymous block made again); neither gives per-item reports.
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, {el("p", "one"), el("div", "x")}, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        CHECK(doc->insert_subtree(body, body->children().size(), build(doc, el("p", "appended"))));
        doc->commit_patch();
        doc->render(litehtml::pixel_t(200.0f));
        CHECK(observer.replaced.empty() && observer.linked.size() == 1);
        CHECK(observer.added.empty() && observer.removed.empty());
        observer.clear();
        CHECK(doc->set_element_attribute(childAt(body, 1), "style", "display:inline"));
        doc->commit_patch();
        doc->render(litehtml::pixel_t(200.0f));
        CHECK(observer.replaced.empty() && !observer.linked.empty() && !observer.unlinked.empty());
        doc->set_render_observer(nullptr);
    }
    // Edit 63: a style patch of a box's geometry alone keeps the render tree, and the layout reports every box it moved
    // or resized, the ones after it included.
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, {el("p", "one"), el("div", "x"), el("p", "two")}, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        const auto before = renderItems(doc);
        const auto was = geometryOf(before);
        CHECK(doc->set_element_attribute(childAt(body, 1), "style", "padding:4px"));
        doc->commit_patch();
        doc->render(litehtml::pixel_t(200.0f));
        checkReports(doc, observer, before, was, "padding style patch");
        doc->set_render_observer(nullptr);
    }
}


// Telegram (VENDOR.md edit 21): the style-byte budget.
static size_t heap_in_use() {
    malloc_statistics_t stats{};
    malloc_zone_statistics(nullptr, &stats);
    return stats.size_in_use;
}

static std::string many_elements(int n) {
    std::string out = "<body style='margin:0'>";
    for (int i = 0; i < n; i++) out += "<b></b>";
    return out + "</body>";
}

static void testStyleBytesAreBudgeted() {
    const int kElements = 9000;
    const std::string body = many_elements(kElements);
    size_t baseline = 0;
    {
        LimitContainer c;
        const size_t before = heap_in_use();
        auto doc = litehtml::document::createFromString(litehtml::estring("<style></style>" + body), &c, litehtml::telegram_master_css());
        doc->render(litehtml::pixel_t(300.0f));
        baseline = heap_in_use() - before;
        CHECK(c.limits.empty());
        CHECK(doc->style_bytes_charged() == 0);
    }
    {
        LimitContainer c;
        const size_t before = heap_in_use();
        auto doc = litehtml::document::createFromString(
            litehtml::estring("<style>* { --x: " + std::string(16 * 1024, 'x') + " }</style>" + body), &c,
            litehtml::telegram_master_css());
        doc->render(litehtml::pixel_t(300.0f));
        const size_t grown = heap_in_use() - before;
        const double over = double(grown) - double(baseline);
        std::printf("style budget: 16 KiB --x on * over %d elements: +%.1f MB over the baseline, %zu bytes charged\n", kElements,
                    over / 1048576, doc->style_bytes_charged());
        CHECK(std::count(c.limits.begin(), c.limits.end(), std::string("style-bytes")) == 1);
        CHECK(over < 2.0 * double(litehtml::document::max_style_bytes));
        CHECK(doc->style_bytes_charged() <= litehtml::document::max_style_bytes);
        CHECK(count_elements(doc->root()) > kElements);
        CHECK(!dump_of(doc).empty());
    }
    // A plainly styled document of the same size is not cut.
    {
        LimitContainer c;
        auto doc = litehtml::document::createFromString(litehtml::estring("<style>b { color: red; font-family: A, B, C }</style>" + body), &c,
                                                        litehtml::telegram_master_css());
        doc->render(litehtml::pixel_t(300.0f));
        CHECK(c.limits.empty());
    }
}

static void testStyleBudgetIsDeterministic() {
    const std::string html = "<style>* { --x: " + std::string(16 * 1024, 'x') + " } b { width: 3px; height: 3px; display: block }</style>" +
                             many_elements(3000);
    std::string dumps[2];
    size_t charged[2];
    for (int i = 0; i < 2; i++) {
        LimitContainer c;
        auto doc = litehtml::document::createFromString(litehtml::estring(html), &c, litehtml::telegram_master_css());
        doc->render(litehtml::pixel_t(300.0f));
        CHECK(std::count(c.limits.begin(), c.limits.end(), std::string("style-bytes")) == 1);
        dumps[i]   = dump_of(doc);
        charged[i] = doc->style_bytes_charged();
    }
    CHECK(dumps[0] == dumps[1]);
    CHECK(charged[0] == charged[1]);
}

// Telegram (VENDOR.md edit 21, Ruling E47): a var() splice copies the property's value onto the element, and is charged.
static std::string repeated(const std::string& unit, size_t bytes) {
    std::string out;
    while (out.size() < bytes) out += unit;
    return out;
}

static void testVarSplicesAreBudgeted() {
    const int kElements = 9000;
    const std::string ff = repeated("aa,", 16 * 1024);
    const std::string ct = repeated("\"a\" ", 16 * 1024);
    const std::string tr = repeated("color 1s,", 16 * 1024);
    std::string chain = ":root{--a0:" + ff + "}";
    for (int i = 1; i <= 10; i++)
        chain += ":root{--a" + std::to_string(i) + ":var(--a" + std::to_string(i - 1) + ") var(--a" + std::to_string(i - 1) + ")}";
    struct Case { const char* name; std::string css; std::string element; std::string baselineCss = ""; };
    const Case cases[] = {
        {"--y:var(--x)", ":root{--x:" + ff + "} *{--y:var(--x)}", "<b></b>"},
        {"transition:var(--x)", ":root{--x:" + tr + "} *{transition:var(--x)}", "<b></b>"},
        {"font-family:var(--x)", ":root{--x:" + ff + "} *{font-family:var(--x)}", "<b></b>"},
        {"::before content:var(--x)", ":root{--x:" + ct + "} b::before{content:var(--x)}", "<b></b>", "b::before{content:\"a\"}"},
        {"inline style --y:var(--x)", ":root{--x:" + ff + "}", "<b style='--y:var(--x)'></b>"},
        {"10-level doubling chain", chain + "*{--z:var(--a10)}", "<b></b>"},
    };
    for (const Case& k : cases) {
        std::string body = "<body style='margin:0'>";
        for (int i = 0; i < kElements; i++) body += k.element;
        body += "</body>";
        size_t baseline = 0;
        {
            LimitContainer c;
            const size_t before = heap_in_use();
            auto doc = litehtml::document::createFromString(litehtml::estring("<style>" + k.baselineCss + "</style>" + body), &c, litehtml::telegram_master_css());
            doc->render(litehtml::pixel_t(300.0f));
            baseline = heap_in_use() - before;
        }
        LimitContainer c;
        const size_t before = heap_in_use();
        auto doc = litehtml::document::createFromString(litehtml::estring("<style>" + k.css + "</style>" + body), &c,
                                                        litehtml::telegram_master_css());
        doc->render(litehtml::pixel_t(300.0f));
        const double over = double(heap_in_use() - before) - double(baseline);
        std::printf("var budget: %-28s +%.1f MB over the baseline, %zu charged\n", k.name, over / 1048576, doc->style_bytes_charged());
        const auto posts = std::count(c.limits.begin(), c.limits.end(), std::string("style-bytes"));
        // Edit 203: the doubling chain is past 16,384 tokens at --a1 (--a0 is 10,923), so --a1 to --a10 and --z are
        // invalid at computed-value time and nothing is spliced onto the elements: the budget is not reached.
        const long expected = std::string(k.name) == "10-level doubling chain" ? 0 : 1;
        if (posts != expected) std::printf("  %s: style-bytes posted %ld times\n", k.name, long(posts));
        CHECK(posts == expected);
        CHECK(over < 2.0 * double(litehtml::document::max_style_bytes));
        CHECK(!dump_of(doc).empty());
    }
}

// Ruling E48: a document past the budget keeps its fixed-size declarations, and a refresh (a width change) after the limit
// equals a rebuild at the new width.
static void testRefreshAfterTheLimitEqualsARebuild() {
    const std::string big(16 * 1024, 'x');
    std::string body = "<body style='margin:0'>";
    for (int i = 0; i < 3000; i++) body += "<b></b>";
    body += "</body>";
    const std::string css = "<style>*{--x:" + big + "} b{display:block;width:30px;height:3px} @media (max-width:250px){ b{width:7px} }</style>";
    LimitContainer c;
    c.width = 300;
    auto doc = litehtml::document::createFromString(litehtml::estring(css + body), &c, litehtml::telegram_master_css());
    doc->render(litehtml::pixel_t(300.0f));
    CHECK(doc->style_bytes_limited());
    // Past the budget the fixed-size declarations still apply: every b is 30 wide.
    const std::string at300 = dump_of(doc);
    size_t p = 0, thirties = 0;
    while ((p = at300.find(" 30 3\n", p)) != std::string::npos) { thirties++; p++; }
    CHECK(thirties == 3000);
    c.width = 200;
    CHECK(doc->viewport_changed());
    doc->render(litehtml::pixel_t(200.0f));
    const std::string refreshed = dump_of(doc);
    LimitContainer c2;
    c2.width = 200;
    auto fresh = litehtml::document::createFromString(litehtml::estring(css + body), &c2, litehtml::telegram_master_css());
    fresh->render(litehtml::pixel_t(200.0f));
    CHECK(refreshed == dump_of(fresh));
    CHECK(doc->style_bytes_charged() == fresh->style_bytes_charged());
    size_t sevens = 0;
    p = 0;
    while ((p = refreshed.find(" 7 3\n", p)) != std::string::npos) { sevens++; p++; }
    std::printf("refresh after the limit: %zu of 3000 b are 7 wide after the width change\n", sevens);
    CHECK(sevens == 3000);
}

// Ruling E50: an inherited string is copied into every descendant's computed style, so a long one is cut (a URL dropped).
static void testInheritedStringsAreBounded() {
    const int kElements = 9000;
    const std::string a(16 * 1024, 'a');
    // `bullet`: the list's image URL, kept and charged instead (edit 60, testInheritedUrlsAreSharedAndCharged).
    struct Case { const char* name; std::string css; bool bullet = false; };
    const Case cases[] = {
        {"cursor", "html{cursor:" + a + "}"},
        {"cursor url", "html{cursor:url(" + a + "),auto}"},
        {"text-emphasis-style", "html{text-emphasis-style:\"" + a + "\"}"},
        {"text-emphasis shorthand", "html{text-emphasis:\"" + a + "\" red}"},
        {"font-variant-numeric", "html{font-variant-numeric:" + a + "}"},
        {"list-style-image", "html{list-style-image:url(" + a + ")}", true},
        {"list-style shorthand", "html{list-style:url(" + a + ")}", true},
        {"font-family", "html{font-family:" + a + "}"},
        {"font shorthand", "html{font:12px " + a + "}"},
        // An unresolved var() leaves a token list, not a string: the element declares no string, so it inherits (cut).
        {"cursor var(--nope)", "html{cursor:" + a + "} *{cursor:var(--nope)}"},
        {"text-emphasis-style var(--nope)", "html{text-emphasis-style:\"" + a + "\"} *{text-emphasis-style:var(--nope)}"},
        {"font-variant-numeric var(--nope)", "html{font-variant-numeric:" + a + "} *{font-variant-numeric:var(--nope)}"},
        {"list-style-image var(--nope)", "html{list-style-image:url(" + a + ")} *{list-style-image:var(--nope)}", true},
    };
    const std::string body = many_elements(kElements);
    size_t baseline = 0;
    {
        LimitContainer c;
        const size_t before = heap_in_use();
        auto doc = litehtml::document::createFromString(litehtml::estring("<style></style>" + body), &c, litehtml::telegram_master_css());
        doc->render(litehtml::pixel_t(300.0f));
        baseline = heap_in_use() - before;
    }
    for (const Case& k : cases) {
        LimitContainer c;
        const size_t before = heap_in_use();
        auto doc = litehtml::document::createFromString(litehtml::estring("<style>" + k.css + "</style>" + body), &c,
                                                        litehtml::telegram_master_css());
        doc->render(litehtml::pixel_t(300.0f));
        const double over = double(heap_in_use() - before) - double(baseline);
        std::printf("inherited string: %-26s +%.1f MB over the baseline\n", k.name, over / 1048576);
        CHECK(over < 2.0 * double(litehtml::document::max_style_bytes));
        auto b = doc->root()->select_one("b");
        CHECK(b != nullptr);
        if (b) {
            CHECK(b->css().get_cursor().size() <= 1024);
            if (!k.bullet)
                CHECK(b->css().get_list_style_image().size() <= 1024);
            CHECK(b->css().get_text_emphasis_style().size() <= 1024);
            CHECK(b->css().font_family().size() <= 1024);
        }
    }
    // A short value is unchanged, and a URL under the cap still loads as written.
    {
        LimitContainer c;
        auto doc = litehtml::document::createFromString(
            litehtml::estring("<style>html{cursor:pointer;list-style-image:url(a.png);text-emphasis-style:filled;font-family:Foo,Bar}</style>" + many_elements(3)),
            &c, litehtml::telegram_master_css());
        doc->render(litehtml::pixel_t(300.0f));
        auto b = doc->root()->select_one("b");
        CHECK(b != nullptr);
        if (b) {
            CHECK(b->css().get_cursor() == "pointer");
            CHECK(b->css().get_list_style_image() == "a.png");
            CHECK(b->css().get_text_emphasis_style() == "filled");
            CHECK(b->css().font_family() == "Foo,Bar" || b->css().font_family() == "Foo, Bar");
        }
    }
}

// Edit 60: an inherited URL over 1 KiB (an image bullet set on a list) is kept: the elements holding it share one
// string, and each list item among them (only a marker reads the URL) is charged its length to the style budget, given
// back when it is computed again. Past half the budget an item falls back to no image, and the budget does not latch.
static void testInheritedUrlsAreSharedAndCharged() {
    const std::string url = "data:image/png;base64," + std::string(16 * 1024, 'A');
    const std::string css = "<style>html{list-style:url(" + url + ")} b{display:list-item}</style>";
    {
        LimitContainer c;
        auto doc = litehtml::document::createFromString(litehtml::estring(css + many_elements(100)), &c,
                                                        litehtml::telegram_master_css());
        doc->render(litehtml::pixel_t(300.0f));
        const litehtml::elements_list bs = doc->root()->select_all("b");
        CHECK(bs.size() == 100);
        if (bs.size() == 100) {
            CHECK(bs.front()->css().get_list_style_image() == url);
            CHECK(&bs.front()->css().get_list_style_image() == &bs.back()->css().get_list_style_image());
        }
        CHECK(c.limits.empty());
        const size_t charged = doc->style_bytes_charged();
        // html's own declaration and the 100 <b>s, which are list items; head and body hold the string uncharged.
        if (charged < 101 * url.size() || charged >= 102 * url.size()) std::printf("inherited url: %zu bytes charged\n", charged);
        CHECK(charged >= 101 * url.size() && charged < 102 * url.size());
        CHECK(doc->root()->select_one("body")->css().get_list_style_image() == url);
        doc->root()->compute_styles();
        CHECK(doc->style_bytes_charged() == charged);
        doc->refresh_all_styles();
        doc->root()->compute_styles();
        CHECK(doc->style_bytes_charged() == charged);
    }
    {
        const std::string body = many_elements(9000);
        LimitContainer c;
        auto doc = litehtml::document::createFromString(litehtml::estring(css + body), &c, litehtml::telegram_master_css());
        doc->render(litehtml::pixel_t(300.0f));
        CHECK(c.limits.empty() && !doc->style_bytes_limited());
        CHECK(doc->style_bytes_charged() <= litehtml::document::max_style_bytes / 2);
        const litehtml::elements_list bs = doc->root()->select_all("b");
        // One shared string: the copies cost a pointer each. (A heap reading moves by megabytes with what earlier tests
        // allocated, so the sharing itself is checked.)
        const char* shared = nullptr;
        size_t holders = 0;
        bool one = true;
        for (const auto& b : bs) {
            const std::string& image = b->css().get_list_style_image();
            if (image.empty()) continue;
            holders++;
            shared = shared ? shared : image.data();
            one = one && image.data() == shared;
        }
        std::printf("inherited url over 9000 elements: %zu list items hold it, %zu bytes charged\n", holders,
                    doc->style_bytes_charged());
        CHECK(holders > 1 && one);
        CHECK(!bs.empty() && bs.front()->css().get_list_style_image() == url);
        CHECK(!bs.empty() && bs.back()->css().get_list_style_image().empty());
    }
}

// Edits 74, 89: after the boot the render tree is never re-created: a block inserted into the body is linked in place
// (subtree_linked) and a viewport change replaces a render subtree in place (subtree_replaced).
static void testAfterTheBootSubtreesAreReplaced() {
    const char* sheet = "@media (max-width:260px){p{display:none}}";
    std::vector<Spec> kids = {el("p", "one"), el("div", "two")};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, sheet, kids, body);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    CHECK(doc->insert_subtree(body, 0, build(doc, el("p", "new"))));
    kids.insert(kids.begin(), el("p", "new"));
    structureMatchesFresh(c, doc, sheet, kids, "an insert");
    CHECK(observer.replaced.empty() && observer.linked.size() == 1);
    observer.clear();
    c.width = 250;
    CHECK(doc->viewport_changed());
    structureMatchesFresh(c, doc, sheet, kids, "a media query flipped", 250);
    CHECK(observer.replaced.size() == 1);
    CHECK(!observer.replaced.empty() && observer.replaced[0].second == doc->root_render().get());
    // The replaced items leave their elements: an element answers its new item, not the old one, nor null once the old
    // one is gone.
    CHECK(doc->root()->get_render_item() == doc->root_render());
    doc->set_render_observer(nullptr);
}

// Edit 74: a patch replaces the render subtree of its nearest boundary, and keeps every render item outside it; edit 89:
// a block inserted into a block links alone, so its parent keeps its item too.
static element::ptr byId(const element::ptr& root, const char* id) {
    const char* own = root->get_attr("id");
    if (own && std::strcmp(own, id) == 0) return root;
    for (const auto& child : root->children()) {
        if (auto found = byId(child, id)) return found;
    }
    return nullptr;
}

static bool inTree(const litehtml::document::ptr& doc, const std::shared_ptr<litehtml::render_item>& item) {
    auto top = item;
    while (top && top->parent()) top = top->parent();
    return top && top == doc->root_render();
}

static void reasonIs(const litehtml::document::ptr& doc, const std::string& expected, const char* what);

// What the boundary is: the element whose new item subtree_replaced reported, "root", or "" for no replacement.
static std::string replacedAt(const litehtml::document::ptr& doc, const RecordingObserver& observer) {
    if (observer.replaced.empty()) return "";
    const litehtml::render_item* item = observer.replaced.back().second;
    if (item == doc->root_render().get()) return "root";
    const char* id = item->src_el()->get_attr("id");
    return id ? id : "?";
}

static void testStructurePatchKeepsTheTreeOutsideItsBoundary() {
    std::vector<Spec> kids = {el("div", "", {{"id", "a"}}, {el("p", "a")}), el("div", "", {{"id", "b"}}, {el("p", "b")})};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, "", kids, body);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    auto a = byId(body, "a"), b = byId(body, "b");
    // Held, so that an item made again cannot take a kept one's address.
    const std::shared_ptr<litehtml::render_item> root = doc->root_render();
    const std::shared_ptr<litehtml::render_item> aItem = doc->live_item(*a), bItem = doc->live_item(*b);
    CHECK(aItem != nullptr && bItem != nullptr);
    CHECK(doc->insert_subtree(b, 1, build(doc, el("p", "new"))));
    kids[1].kids.push_back(el("p", "new"));
    structureMatchesFresh(c, doc, "", kids, "an insert into #b");
    CHECK(doc->root_render() == root);
    CHECK(doc->live_item(*a) == aItem);
    CHECK(doc->live_item(*b) == bItem);
    CHECK(observer.replaced.empty() && observer.linked.size() == 1);
    doc->set_render_observer(nullptr);
}

// WidgetRuntime's structure flush replaces a kept Text's pieces in the session of its insertions and removals, after
// them (RenderTree::flushStructure). In another parent the run is replaced in place and its inline context kept; in its
// own parent, whose children the session changed, the parent is a seed (edit 74). Each equals a fresh build.
static void testReplaceTextBesideStructure() {
    {
        std::vector<Spec> kids = {el("div", "", {{"id", "a"}}, {el("p", "one two", {{"id", "t"}})}),
                                  el("div", "", {{"id", "b"}}, {el("p", "x")})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", kids, body);
        auto t = byId(body, "t"), b = byId(body, "b");
        // Held, so that an item made again cannot take the kept one's address.
        const std::shared_ptr<litehtml::render_item> tItem = doc->live_item(*t);
        CHECK(tItem != nullptr);
        CHECK(doc->remove_subtree(b->children().front()));
        CHECK(doc->insert_subtree(b, 0, build(doc, el("p", "y"))));
        std::vector<element::ptr> made;
        CHECK(doc->replace_text(t, 0, t->children().size(), "three four five", made));
        kids[1].kids = {el("p", "y")};
        kids[0].kids[0].text = "three four five";
        structureMatchesFresh(c, doc, "", kids, "a text beside structure in another parent");
        CHECK(doc->live_item(*t) == tItem);
    }
    {
        // An insertion before the run, at its first piece's place.
        std::vector<Spec> kids = {el("p", "", {{"id", "t"}}, {txt("one "), el("b", "x")})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", kids, body);
        auto t = byId(body, "t");
        CHECK(doc->insert_subtree(t, 0, build(doc, el("span", "s"))));
        std::vector<element::ptr> made;
        CHECK(doc->replace_text(t, 1, 2, "uno dos", made));
        kids[0].kids = {el("span", "s"), txt("uno dos"), el("b", "x")};
        structureMatchesFresh(c, doc, "", kids, "a text after an insertion before it");
    }
    {
        // Its sibling removed.
        std::vector<Spec> kids = {el("p", "", {{"id", "t"}}, {txt("one "), el("b", "x", {{"id", "x"}})})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", kids, body);
        auto t = byId(body, "t");
        CHECK(doc->remove_subtree(byId(body, "x")));
        std::vector<element::ptr> made;
        CHECK(doc->replace_text(t, 0, 2, "uno dos", made));
        kids[0].kids = {txt("uno dos")};
        structureMatchesFresh(c, doc, "", kids, "a text beside its removed sibling");
    }
}

static void testReplacementBoundaries() {
    struct Case {
        const char* name;
        const char* sheet;
        std::vector<Spec> kids;
        // Patches the document and the specs alike; true when the patch was taken.
        std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&, PaintContainer&)> patch;
        const char* boundary;
        int width;
    };
    std::vector<Case> cases = {
        // Edit 95: an inline-block inside a <span> stands alone while what it holds splits nothing.
        {"a dir inside an inline-block inside a <span>", "",
         {el("p", "", {{"id", "p"}}, {txt("t "), el("span", "", {}, {el("span", "", {{"id", "ib"}, {"style", "display:inline-block"}},
                                                                      {el("b", "x", {{"id", "x"}})})})})},
         [](auto doc, auto body, auto& kids, auto&) {
             kids[0].kids[1].kids[0].kids[0].attrs["dir"] = "rtl";
             return doc->set_element_attribute(byId(body, "x"), "dir", "rtl");
         },
         "ib", 300},
        // A caption fix_tables_layout does not wrap: no anonymous table, nothing split.
        {"a caption into an inline-block inside a <span>", "",
         {el("p", "", {{"id", "p"}}, {txt("t "), el("span", "", {}, {el("span", "a", {{"id", "ib"}, {"style", "display:inline-block"}})})})},
         [](auto doc, auto body, auto& kids, auto&) {
             kids[0].kids[1].kids[0].kids.push_back(el("caption", "c"));
             auto ib = byId(body, "ib");
             return doc->insert_subtree(ib, ib->children().size(), build(doc, el("caption", "c")));
         },
         "ib", 300},
        {"a <div> inside a <span> inside #p", "",
         {el("p", "", {{"id", "p"}}, {txt("t "), el("span", "", {{"id", "s"}}, {el("b", "x")})})},
         [](auto doc, auto body, auto& kids, auto&) {
             kids[0].kids[1].kids.push_back(el("div", "y"));
             return doc->insert_subtree(byId(body, "s"), 1, build(doc, el("div", "y")));
         },
         "p", 300},
        // Edit 109: a block made inline joins a run, made again in its own anonymous block, replacing nothing.
        {"a <div> made inline inside #s", "",
         {el("section", "", {{"id", "s"}}, {el("div", "d", {{"id", "d"}}), el("p", "after")})},
         [](auto doc, auto body, auto& kids, auto&) {
             kids[0].kids[0].attrs["style"] = "display:inline";
             return doc->set_element_attribute(byId(body, "d"), "style", "display:inline");
         },
         "", 300},
        // Edit 100: a row appended to a row group links alone, replacing nothing.
        {"a row appended to a <tbody> in #t", "",
         {el("table", "", {{"id", "t"}}, {el("tbody", "", {{"id", "b"}}, {el("tr", "", {}, {el("td", "c1")})})})},
         [](auto doc, auto body, auto& kids, auto&) {
             kids[0].kids[0].kids.push_back(el("tr", "", {}, {el("td", "c2")}));
             return doc->insert_subtree(byId(body, "b"), 1, build(doc, el("tr", "", {}, {el("td", "c2")})));
         },
         "", 300},
        // Edit 94: inside an <svg> nothing has a render item, so a shape's change replaces nothing.
        {"a circle's cx in #g", "",
         {el("svg", "", {{"id", "g"}, {"width", "40"}, {"height", "40"}},
             {el("circle", "", {{"id", "c"}, {"cx", "20"}, {"cy", "20"}, {"r", "10"}})})},
         [](auto doc, auto body, auto& kids, auto&) {
             kids[0].kids[0].attrs["cx"] = "25";
             return doc->set_element_attribute(byId(body, "c"), "cx", "25");
         },
         "", 300},
        {"a <p> appended under display:none", "",
         {el("div", "", {{"id", "h"}, {"style", "display:none"}}, {el("p", "x")}), el("p", "shown")},
         [](auto doc, auto body, auto& kids, auto&) {
             kids[0].kids.push_back(el("p", "y"));
             return doc->insert_subtree(byId(body, "h"), 1, build(doc, el("p", "y")));
         },
         "", 300},
        // Nor in a hidden svg, which a <use> or url(#…) anywhere can draw (the mirror captures every svg again).
        {"a circle in a hidden svg", "",
         {el("div", "", {{"id", "w"}}, {el("svg", "", {{"style", "display:none"}}, {el("circle", "", {{"id", "c"}, {"r", "4"}})})}),
          el("p", "after")},
         [](auto doc, auto body, auto& kids, auto&) {
             kids[0].kids[0].kids[0].attrs["r"] = "9";
             return doc->set_element_attribute(byId(body, "c"), "r", "9");
         },
         "", 300},
        // A replaced element displayed as a table part is held by the table's grid: the table is the boundary.
        {"an img displayed as a table cell", "",
         {el("div", "", {{"id", "t"}, {"style", "display:table"}},
             {el("div", "", {{"style", "display:table-row"}},
                 {el("img", "", {{"id", "i"}, {"style", "display:table-cell"}, {"src", "data:a"}})})})},
         [](auto doc, auto body, auto& kids, auto&) {
             kids[0].kids[0].kids[0].attrs["src"] = "data:b";
             return doc->set_element_attribute(byId(body, "i"), "src", "data:b");
         },
         "t", 300},
        // A flex item that is not a block box (compute_flex blockifies the others, not inline-grid) sits in an anonymous
        // block made from it, which inherits its style and is not in its subtree: the flex container is the boundary.
        {"an inline-grid flex item's white-space", ".big{white-space:pre}",
         {el("div", "", {{"id", "f"}, {"style", "display:flex;flex-direction:column"}},
             {el("span", "k", {{"id", "k"}, {"style", "display:inline-grid;height:20px"}})})},
         [](auto doc, auto body, auto& kids, auto&) {
             kids[0].kids[0].attrs["class"] = "big";
             return doc->set_element_attribute(byId(body, "k"), "class", "big");
         },
         "f", 300},
        // A document with an <svg> keeps a seed under an element that renders nothing when an element bearing an id
        // moves into, out of, or under it: a <use> or url(#…) resolves the id to the first bearer (edit 97); an id-less
        // <svg> there is drawn by nothing (edit 117).
        {"an <svg> holding a <circle id=c> under display:none beside an svg", "",
         {el("div", "", {{"id", "w"}}, {el("div", "", {{"id", "h"}, {"style", "display:none"}}, {el("p", "x")})}),
          el("svg", "", {{"width", "10"}, {"height", "10"}})},
         [](auto doc, auto body, auto& kids, auto&) {
             kids[0].kids[0].kids.push_back(el("svg", "", {}, {el("circle", "", {{"id", "c"}, {"r", "2"}})}));
             return doc->insert_subtree(byId(body, "h"), 1,
                                        build(doc, el("svg", "", {}, {el("circle", "", {{"id", "c"}, {"r", "2"}})})));
         },
         "w", 300},
        {"an <svg> under display:none beside an svg", "",
         {el("div", "", {{"id", "w"}}, {el("div", "", {{"id", "h"}, {"style", "display:none"}}, {el("p", "x")})}),
          el("svg", "", {{"width", "10"}, {"height", "10"}})},
         [](auto doc, auto body, auto& kids, auto&) {
             kids[0].kids[0].kids.push_back(el("svg", "", {}, {el("circle", "", {{"r", "2"}})}));
             return doc->insert_subtree(byId(body, "h"), 1, build(doc, el("svg", "", {}, {el("circle", "", {{"r", "2"}})})));
         },
         "", 300},
        // Edit 97: HTML under display:none is drawn by nothing, by reference or not: nothing is replaced.
        {"a <p> under display:none beside an svg", "",
         {el("div", "", {{"id", "w"}}, {el("div", "", {{"id", "h"}, {"style", "display:none"}}, {el("p", "x")})}),
          el("svg", "", {{"width", "10"}, {"height", "10"}})},
         [](auto doc, auto body, auto& kids, auto&) {
             kids[0].kids[0].kids.push_back(el("p", "y"));
             return doc->insert_subtree(byId(body, "h"), 1, build(doc, el("p", "y")));
         },
         "", 300},
        {"a media query flipped", "@media (max-width:260px){p{display:none}}", {el("p", "one"), el("div", "two")},
         [](auto doc, auto, auto&, PaintContainer& c) {
             c.width = 250;
             return doc->viewport_changed();
         },
         "root", 250},
    };
    for (Case& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, k.sheet, k.kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        CHECK(k.patch(doc, body, k.kids, c));
        structureMatchesFresh(c, doc, k.sheet, k.kids, k.name, k.width);
        const std::string at = replacedAt(doc, observer);
        if (at != k.boundary) std::printf("  %s: replaced at \"%s\", want \"%s\"\n", k.name, at.c_str(), k.boundary);
        CHECK(at == k.boundary);
        CHECK(*k.boundary || doc->rebuild_reason().empty());
        doc->set_render_observer(nullptr);
    }
}

static void testReplacedItemsLeaveTheirElements() {
    std::vector<Spec> kids = {el("div", "", {{"id", "a"}}, {el("p", "a")}),
                              el("div", "", {{"id", "b"}}, {el("p", "b one"), el("p", "", {}, {txt("b "), el("i", "two")})})};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, "", kids, body);
    auto b = byId(body, "b");
    CHECK(doc->insert_subtree(b, 0, build(doc, el("p", "new"))));
    doc->commit_patch();
    const auto everyElement = [&](const char* when) {
        std::vector<element::ptr> pending{b};
        while (!pending.empty()) {
            auto e = pending.back();
            pending.pop_back();
            auto item = e->get_render_item();
            if (!item || !inTree(doc, item)) std::printf("  %s: an element of #b answers %s\n", when, item ? "an old item" : "no item");
            CHECK(item && inTree(doc, item));
            for (const auto& child : e->children()) pending.push_back(child);
        }
    };
    everyElement("before the layout");
    doc->render(litehtml::pixel_t(200.0f));
    everyElement("after the layout");
    CHECK(b->get_render_item() == doc->live_item(*b));
}

static void testReplacementGivesBackTableCells() {
    std::vector<Spec> rows;
    for (int r = 0; r < 3; r++) rows.push_back(el("tr", "", {}, {el("td", "1"), el("td", "2"), el("td", "3"), el("td", "4")}));
    std::vector<Spec> kids = {el("div", "", {{"id", "w"}}, {el("table", "", {{"id", "t"}}, {el("tbody", "", {}, rows)})}),
                              el("p", "after")};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, "", kids, body);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    const int before = doc->table_cells();
    CHECK(doc->remove_subtree(byId(body, "t")));
    kids[0].kids.clear();
    structureMatchesFresh(c, doc, "", kids, "a table removed");
    CHECK(doc->table_cells() == before - 12);
    CHECK(replacedAt(doc, observer) == "w");
    doc->set_render_observer(nullptr);
}

// A table in an inline-grid flex item is made twice (the flex wrapper inits the item again) and takes its cells twice,
// as a fresh build does: a replacement gives all of them back, so the count does not drift.
static void testReplacementGivesBackTableCellsUnderFlex() {
    std::vector<Spec> rows;
    for (int r = 0; r < 3; r++) rows.push_back(el("tr", "", {}, {el("td", "1"), el("td", "2"), el("td", "3"), el("td", "4")}));
    std::vector<Spec> kids = {el("div", "", {{"id", "row"}, {"style", "display:flex"}},
                                 {el("div", "", {{"style", "display:inline-grid"}}, {el("table", "", {}, {el("tbody", "", {}, rows)})})}),
                              el("p", "after")};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, "", kids, body);
    const int before = doc->table_cells();
    for (int round = 0; round < 3; round++) {
        auto row = byId(body, "row");
        CHECK(doc->insert_subtree(row, row->children().size(), build(doc, el("p", "in"))));
        kids[0].kids.push_back(el("p", "in"));
        structureMatchesFresh(c, doc, "", kids, "a paragraph into the flex row");
        CHECK(doc->remove_subtree(childAt(row, row->children().size() - 1)));
        kids[0].kids.pop_back();
        structureMatchesFresh(c, doc, "", kids, "the paragraph out of the flex row");
    }
    if (doc->table_cells() != before) std::printf("  table cells %d, %d at the boot\n", doc->table_cells(), before);
    CHECK(doc->table_cells() == before);
}

// The boundary walk and the splice are linear in what they touch (review C1): a session that seeds a thousand siblings
// under a 200-deep chain walks each ancestor once, not once per pair of boundaries.
static void testReplacementWalksAreLinear() {
    std::vector<Spec> leaves;
    for (int n = 0; n < 1000; n++) leaves.push_back(el("div", "l"));
    Spec chain = el("div", "", {{"id", "deep"}}, leaves);
    for (int d = 0; d < 200; d++) chain = el("div", "", {}, {chain});
    std::vector<Spec> kids = {chain};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, "", kids, body);
    auto deep = byId(body, "deep");
    const uint64_t walked = doc->replacement_steps();
    // A lang is refused (edit 73; edits 103 and 107 keep the selector-only attributes), so each leaf is a seed of its own.
    for (const auto& leaf : deep->children()) CHECK(doc->set_element_attribute(leaf, "lang", "en"));
    doc->commit_patch();
    const uint64_t steps = doc->replacement_steps() - walked;
    std::printf("  replacement steps for 1000 seeds under 200 ancestors: %llu\n", (unsigned long long)steps);
    CHECK(steps <= 20000);
}

// Edit 92: a thousand siblings under a 200-deep chain whose boxes one session changes are relinked with each ancestor
// walked once, not once per sibling.
static void testRelinkWalksAreLinear() {
    std::vector<Spec> leaves;
    for (int n = 0; n < 1000; n++) leaves.push_back(el("div", "l"));
    Spec chain = el("div", "", {{"id", "deep"}}, leaves);
    for (int d = 0; d < 200; d++) chain = el("div", "", {}, {chain});
    std::vector<Spec> kids = {chain};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, "", kids, body);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    auto deep = byId(body, "deep");
    const uint64_t walked = doc->replacement_steps();
    for (const auto& leaf : deep->children()) CHECK(doc->set_element_attribute(leaf, "style", "display:flex"));
    doc->commit_patch();
    const uint64_t steps = doc->replacement_steps() - walked;
    std::printf("  replacement steps for 1000 relinked siblings under 200 ancestors: %llu\n", (unsigned long long)steps);
    CHECK(observer.replaced.empty() && observer.linked.size() == 1000 && observer.unlinked.size() == 1000);
    // Edit 121's check that each restyled sibling is in the document adds two steps a sibling (the chain walked once).
    CHECK(steps <= 24000);
    doc->set_render_observer(nullptr);
}

// Edit 116: nested spans each relinked by one class, every one a link parent inside another's relinked child, plan in
// steps linear in their number whatever their depth: holds_block_box keeps each element's answer for the commit. Two
// shapes: every span positioned (each links), and the innermost made a block as well (each refuses, the paragraph made
// again). The same number of elements 64 and 256 deep.
static void testNestedRelinkedInlinesAreLinear() {
    const auto steps = [](int depth, int width, bool block) {
        Spec inner = el("span", "x", {{"id", "x"}, {"class", "n"}});
        for (int d = 1; d < depth; d++) {
            std::vector<Spec> kids;
            for (int n = 0; n < width; n++) kids.push_back(el("i", "w"));
            kids.push_back(inner);
            inner = el("span", "", {{"class", "n"}}, kids);
        }
        std::vector<Spec> kids = {el("div", "", {{"id", "w"}}, {el("p", "", {{"id", "p"}}, {txt("a "), inner})})};
        const char* sheet = block ? ".on .n{position:relative} .on #x{display:block}" : ".on .n{position:relative}";
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        const uint64_t walked = doc->replacement_steps();
        CHECK(doc->set_element_attribute(byId(body, "w"), "class", "on"));
        doc->commit_patch();
        return doc->replacement_steps() - walked;
    };
    for (bool block : {false, true}) {
        const uint64_t shallow = steps(64, 300, block), deep = steps(256, 75, block);
        std::printf("  replacement steps for nested relinked spans (%s), 64 and 256 deep: %llu, %llu\n",
                    block ? "the innermost a block" : "each positioned", (unsigned long long)shallow,
                    (unsigned long long)deep);
        CHECK(deep <= shallow * 3 / 2);
    }
}

// Edit 116: spans of one inline context, each made an inline-block by one commit, plan and link in steps linear in their
// number (the commit's walk over their ancestors is edit 92's, testRelinkWalksAreLinear).
static void testRelinkedInlineStepsAreLinear() {
    const auto steps = [](int count) {
        std::vector<Spec> spans;
        for (int n = 0; n < count; n++) spans.push_back(el("span", "s"));
        std::vector<Spec> kids = {el("p", "", {{"id", "deep"}}, spans)};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        auto deep = byId(body, "deep");
        const uint64_t walked = doc->replacement_steps();
        for (const auto& span : deep->children()) CHECK(doc->set_element_attribute(span, "style", "display:inline-block"));
        doc->commit_patch();
        const uint64_t taken = doc->replacement_steps() - walked;
        CHECK(observer.replaced.empty() && observer.linked.size() == size_t(count) &&
              observer.unlinked.size() == size_t(count));
        doc->set_render_observer(nullptr);
        return taken;
    };
    const uint64_t thousand = steps(1000), twice = steps(2000);
    std::printf("  replacement steps for 1000 and 2000 relinked spans: %llu, %llu\n",
                (unsigned long long)thousand, (unsigned long long)twice);
    CHECK(twice <= thousand * 22 / 10);
}

// Edit 108: a thousand siblings under a 200-deep chain restyled to the box they have are checked at the commit with each
// ancestor walked once, not once per sibling.
static void testBoxChecksAreLinear() {
    std::vector<Spec> leaves;
    for (int n = 0; n < 1000; n++) leaves.push_back(el("div", "l"));
    Spec chain = el("div", "", {{"id", "deep"}}, leaves);
    for (int d = 0; d < 200; d++) chain = el("div", "", {}, {chain});
    std::vector<Spec> kids = {chain};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, "", kids, body);
    auto deep = byId(body, "deep");
    const uint64_t walked = doc->replacement_steps();
    for (const auto& leaf : deep->children()) CHECK(doc->set_element_attribute(leaf, "style", "display:block"));
    doc->commit_patch();
    const uint64_t steps = doc->replacement_steps() - walked;
    std::printf("  replacement steps for 1000 box checks under 200 ancestors: %llu\n", (unsigned long long)steps);
    CHECK(doc->rebuild_reason().empty());
    CHECK(steps <= 20000);
}

// The spec whose id is `id` among `kids` and their descendants, or null.
static Spec* specOf(std::vector<Spec>& kids, const char* id) {
    for (Spec& kid : kids) {
        auto found = kid.attrs.find("id");
        if (found != kid.attrs.end() && found->second == id) return &kid;
        if (Spec* inner = specOf(kid.kids, id)) return inner;
    }
    return nullptr;
}

// Sets `b`'s attribute `attr` (its spec's too) to `value` (null: removes it), commits and checks the patch against a fresh
// build: with `kept`, every render item of the document the same object and nothing replaced, linked or unlinked; else
// replaced under `reason`.
static void restyleB(const char* what, const char* sheet, std::vector<Spec> kids, const char* value, bool kept,
                     const char* reason = "", const char* attr = "style") {
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, sheet, kids, body);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    auto b = byId(body, "b");
    CHECK(b != nullptr);
    if (!b) return;
    // Held, so that an item made again cannot take a kept one's address; not when replaced, since an old item holds its
    // element and the text pieces count while alive.
    std::vector<std::shared_ptr<litehtml::render_item>> before = renderItems(doc);
    std::set<const litehtml::render_item*> was, is;
    for (const auto& item : before) was.insert(item.get());
    if (!kept) before.clear();
    if (value) specOf(kids, "b")->attrs[attr] = value;
    else specOf(kids, "b")->attrs.erase(attr);
    CHECK(doc->set_element_attribute(b, attr, value));
    structureMatchesFresh(c, doc, sheet, kids, what);
    for (const auto& item : renderItems(doc)) is.insert(item.get());
    if (kept != (observer.replaced.empty() && was == is) || doc->rebuild_reason() != reason)
        std::printf("  %s: %zu replaced, %zu linked, %zu unlinked, items %s (%s)\n", what, observer.replaced.size(),
                    observer.linked.size(), observer.unlinked.size(), was == is ? "kept" : "made again",
                    doc->rebuild_reason().c_str());
    CHECK(doc->rebuild_reason() == reason);
    if (kept) {
        CHECK(observer.replaced.empty() && observer.linked.empty() && observer.unlinked.empty());
        CHECK(was == is);
    } else {
        CHECK(!observer.replaced.empty());
    }
    doc->set_render_observer(nullptr);
}

// Edit 114: sets `target`'s attribute `attr` (its spec's too) to `value` (null: removes it), commits and checks the patch
// against a fresh build: nothing replaced, every element's render item the same object but the generated ones, `linked`
// subtrees told linked and `unlinked` unlinked (b's ::before and ::after made again), and no reason.
static void pseudoRemadeB(const char* what, const char* sheet, std::vector<Spec> kids, const char* value, size_t linked,
                          size_t unlinked, const char* attr = "class", const char* target = "b") {
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, sheet, kids, body);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    auto at = byId(body, target);
    CHECK(at != nullptr);
    if (!at) return;
    const auto generated = [](const element& el) {
        return el.tag() == litehtml::__tag_before_ || el.tag() == litehtml::__tag_after_;
    };
    // Held, so that an item made again cannot take a kept one's address.
    std::map<const element*, std::shared_ptr<litehtml::render_item>> before;
    std::vector<element::ptr> stack{body};
    while (!stack.empty()) {
        const element::ptr el = stack.back();
        stack.pop_back();
        if (generated(*el)) continue;
        if (auto item = doc->live_item(*el)) before[el.get()] = item;
        for (const auto& child : el->children()) stack.push_back(child);
    }
    if (value) specOf(kids, target)->attrs[attr] = value;
    else specOf(kids, target)->attrs.erase(attr);
    CHECK(doc->set_element_attribute(at, attr, value));
    structureMatchesFresh(c, doc, sheet, kids, what);
    bool kept = true;
    for (const auto& [el, item] : before)
        if (doc->live_item(*el) != item) kept = false;
    if (!observer.replaced.empty() || !kept || observer.linked.size() != linked || observer.unlinked.size() != unlinked ||
        !doc->rebuild_reason().empty())
        std::printf("  %s: %zu replaced, %zu linked, %zu unlinked, items %s (%s)\n", what, observer.replaced.size(),
                    observer.linked.size(), observer.unlinked.size(), kept ? "kept" : "made again",
                    doc->rebuild_reason().c_str());
    CHECK(observer.replaced.empty());
    CHECK(kept);
    CHECK(observer.linked.size() == linked);
    CHECK(observer.unlinked.size() == unlinked);
    CHECK(doc->rebuild_reason().empty());
    doc->set_render_observer(nullptr);
}

// Edit 114: an element whose ::before or ::after comes, goes or prints otherwise (or whose rule changes a property no kept
// set holds) keeps its own render tree: the new generated elements are linked as fresh children and the old ones' items
// unlinked; one that prints and matches as before is put back (edit 98), and outside the session's window, or inside an
// <svg>, the element is replaced as before.
static void testAChangedPseudoElementLinksAlone() {
    const auto page = [](litehtml::string_map attrs = {}) {
        attrs["id"] = "b";
        return std::vector<Spec>{el("div", "t", attrs), el("p", "after")};
    };
    pseudoRemadeB("a ::after's content changed on a block", "#b::after{content:'a'} #b.k::after{content:'bb'}", page(), "k",
                  1, 1);
    pseudoRemadeB("a ::before appearing", "#b.k::before{content:'x'}", page(), "k", 1, 0);
    pseudoRemadeB("a ::before going", "#b::before{content:'x'} #b.k::before{content:none}", page(), "k", 0, 1);
    // In a block formatting context (an inline context's container would flip, edit 106, its item made again).
    const auto blocky = [] {
        return std::vector<Spec>{el("div", "", {{"id", "b"}}, {el("div", "inner")}), el("p", "after")};
    };
    pseudoRemadeB("a ::before made a block", "#b::before{content:'x'} #b.k::before{display:block}", blocky(), "k", 1, 1);
    pseudoRemadeB("a ::before made absolute", "#b{position:relative} #b::before{content:'x'} #b.k::before{position:absolute;top:0}",
                  blocky(), "k", 1, 1);
    pseudoRemadeB("a colour on a ::before, put back", "#b::before{content:'x'} #b.k::before{color:#c00}", page(), "k", 0, 0);
    const Spec head = el("tr", "", {}, {el("th", "Name", {{"id", "b"}, {"class", "asc"}}), el("th", "Age")});
    pseudoRemadeB("a sort arrow on a th", "th.asc::after{content:' A'} th.desc::after{content:' D'}",
                  {el("table", "", {}, {el("thead", "", {}, {head}), el("tbody", "", {}, {el("tr", "", {}, {el("td", "x"), el("td", "1")})})})},
                  "desc", 1, 1);
    pseudoRemadeB("a ::after on a span in a paragraph", "#b.k::after{content:'!'}",
                  {el("p", "", {}, {txt("words "), el("span", "s", {{"id", "b"}}), txt(" more")}), el("p", "after")}, "k", 1, 0);
    pseudoRemadeB("a ::after on a flex item", "#f{display:flex} #b::after{content:'a'} #b.k::after{content:'bb'}",
                  {el("div", "", {{"id", "f"}}, {el("div", "one", {{"id", "b"}}), el("div", "two")})}, "k", 1, 1);
    pseudoRemadeB("an ancestor's class naming a ::after", ".on #b::after{content:'!'}",
                  {el("div", "", {{"id", "p"}}, {el("div", "t", {{"id", "b"}}), el("div", "u")})}, "on", 1, 0, "class", "p");
    // A session a text replacement opened (the runtime replaces text before it sets attributes) has the window too.
    {
        const char* sheet = "#b::after{content:'a'} #b.k::after{content:'bb'}";
        std::vector<Spec> kids = {el("div", "one", {{"id", "t"}}), el("div", "t", {{"id", "b"}})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        auto t = byId(body, "t");
        std::vector<element::ptr> pieces;
        CHECK(doc->replace_text(t, 0, t->children().size(), "two", pieces));
        specOf(kids, "t")->text = "two";
        CHECK(doc->set_element_attribute(byId(body, "b"), "class", "k"));
        specOf(kids, "b")->attrs["class"] = "k";
        structureMatchesFresh(c, doc, sheet, kids, "a ::after made again after a text replacement");
        if (!observer.replaced.empty() || !doc->rebuild_reason().empty())
            std::printf("  a ::after after a text replacement: %zu replaced (%s)\n", observer.replaced.size(),
                        doc->rebuild_reason().c_str());
        CHECK(observer.replaced.empty());
        CHECK(doc->rebuild_reason().empty());
        doc->set_render_observer(nullptr);
    }
    // A positional ::before the commit matches again after an insertion (edit 42), inside the window: the old first item's
    // goes and the new first item's comes, linked alone.
    {
        const char* sheet = "li:first-child::before{content:'1 '}";
        std::vector<Spec> kids = {el("ul", "", {{"id", "u"}}, {el("li", "a", {{"id", "a"}}), el("li", "b")})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        CHECK(doc->insert_subtree(byId(body, "u"), 0, build(doc, el("li", "n"))));
        kids[0].kids.insert(kids[0].kids.begin(), el("li", "n"));
        structureMatchesFresh(c, doc, sheet, kids, "a positional ::before after an insertion");
        if (!observer.replaced.empty() || !doc->rebuild_reason().empty())
            std::printf("  a positional ::before: %zu replaced (%s)\n", observer.replaced.size(), doc->rebuild_reason().c_str());
        CHECK(observer.replaced.empty());
        CHECK(doc->rebuild_reason().empty());
        doc->set_render_observer(nullptr);
    }
}

// Edit 93: a restyle of text metrics keeps every render item, and the patch equals a fresh build: an inline item's
// outlines, an anonymous box's inherited style and a table's grid and spacing are read again.
static void testATextRestyleKeepsTheTree() {
    scaledFonts = true;
    struct Case {
        const char* name;
        std::vector<Spec> kids;
        const char* style; // b's new inline style
        const char* sheet = "";
    };
    const litehtml::string_map small = {{"id", "b"}, {"style", "font-size:14px"}};
    const char* big = "font-size:21px";
    // A line height every element computes from its own font size, as WidgetRuntime's UA layer sets one.
    const char* ratio = "body{line-height:1.35}";
    std::vector<Case> cases = {
        {"a block holding an anonymous block", {el("div", "", small, {el("span", "inline"), el("div", "block")})}, big},
        // The anonymous block inherits the indent, computed from the font size.
        {"an anonymous block's inherited indent",
         {el("div", "", {{"id", "b"}, {"style", "font-size:14px;text-indent:1em"}}, {el("span", "inline"), el("div", "block")})},
         "font-size:21px;text-indent:1em"},
        // A flex item that stays inline-level (an inline-grid) sits in an anonymous block made from it, above its item.
        {"an inline-grid flex item's inherited indent",
         {el("div", "", {{"style", "display:flex"}},
             {el("span", "s", {{"id", "b"}, {"style", "display:inline-grid;font-size:14px;text-indent:1em"}}), el("div", "d")})},
         "display:inline-grid;font-size:21px;text-indent:1em"},
        {"inline padding in em",
         {el("div", "", small, {txt("x"), el("span", "s", {{"style", "padding:0 1em;border-left:0.5em solid"}})})}, big},
        {"a span itself",
         {el("p", "", {}, {txt("x "), el("span", "y", {{"id", "b"}, {"style", "padding:0 0.5em"}}), txt(" z")})},
         "padding:0 0.5em;font-size:21px"},
        {"an inline-block in a cell",
         {el("table", "", {},
             {el("tbody", "", {},
                 {el("tr", "", {}, {el("td", "", {}, {el("span", "m", {{"id", "b"}, {"style", "display:inline-block;font-size:1px"}})})})})})},
         "display:inline-block;font-size:10px"},
        {"a table in em",
         {el("div", "", small,
             {el("table", "", {{"style", "border-spacing:1em"}},
                 {el("tbody", "", {}, {el("tr", "", {}, {el("td", "c", {{"style", "border:0.2em solid;width:3em"}})})})})})},
         big},
        {"a cell itself",
         {el("table", "", {},
             {el("tbody", "", {},
                 {el("tr", "", {}, {el("td", "c", {{"id", "b"}, {"style", "border:0.3em solid;font-size:14px"}}), el("td", "d")})})})},
         "border:0.3em solid;font-size:21px"},
        // A table's rows and row groups are no element's registered items (render_item_table::init inits only the cells
        // and captions); text straight in a row group sits in an anonymous row and cell made from it, whose line height
        // a smaller font no longer reaches.
        {"a row group holding text",
         {el("table", "", {},
             {el("thead", "two words", {{"id", "b"}, {"style", "font-size:21px"}}),
              el("tbody", "", {}, {el("tr", "", {}, {el("td", "c")})})})},
         "font-size:14px", ratio},
        {"a row in em", {el("table", "", {}, {el("tbody", "", {}, {el("tr", "", {{"id", "b"}, {"style", "font-size:14px;height:3em"}},
                                                                    {el("td", "c")})})})},
         "font-size:21px;height:3em"},
        {"a flex item", {el("div", "", {{"style", "display:flex"}}, {el("span", "s", small), el("div", "d")})}, big},
        {"an inline split by a block",
         {el("div", "", {}, {el("span", "", small, {txt("a"), el("div", "block"), txt("b")})})}, big},
        {"a cell's width",
         {el("table", "", {},
             {el("tbody", "", {}, {el("tr", "", {}, {el("td", "c", {{"id", "b"}, {"style", "width:30px"}}), el("td", "d")})})})},
         "width:60px"},
    };
    for (Case& k : cases) restyleB(k.name, k.sheet, k.kids, k.style, true);
    scaledFonts = false;
}

// Edit 93: each text property set and removed, as an inline style and as a class whose rule declares it, on a block
// holding an anonymous block, a span and a cell: kept, and equal to a fresh build.
static void testEveryTextPropertyKeepsTheTree() {
    scaledFonts = true;
    const char* const declarations[] = {
        "font-family:serif", "font-style:italic", "font-weight:bold", "font:italic bold 18px serif", "line-height:2",
        "letter-spacing:2px", "word-spacing:4px", "text-align:center", "text-indent:1em", "text-transform:uppercase",
        "text-decoration:underline", "text-decoration-line:line-through", "text-decoration-style:dotted",
        "text-decoration-thickness:3px", "vertical-align:top"};
    const auto shapes = [](litehtml::string_map b) {
        b["id"] = "b";
        return std::vector<std::vector<Spec>>{
            {el("div", "", b, {el("span", "two words"), el("div", "block")}), el("p", "after")},
            {el("p", "", {}, {txt("x "), el("span", "two words", b), txt(" z")})},
            {el("table", "", {}, {el("tbody", "", {}, {el("tr", "", {}, {el("td", "two words", b), el("td", "d")})})})}};
    };
    for (const char* declaration : declarations) {
        const std::string named = std::string(".k{") + declaration + "}";
        const std::string ratio = "body{line-height:1.35} " + named;
        for (int shape = 0; shape < 3; shape++) {
            const std::string what = std::string(declaration) + " on shape " + std::to_string(shape);
            restyleB((what + ", set").c_str(), ratio.c_str(), shapes({})[shape], declaration, true);
            restyleB((what + ", removed").c_str(), ratio.c_str(), shapes({{"style", declaration}})[shape], "", true);
            restyleB((what + ", by a class").c_str(), ratio.c_str(), shapes({})[shape], "k", true, "", "class");
            restyleB((what + ", by a class removed").c_str(), ratio.c_str(), shapes({{"class", "k"}})[shape], "", true, "",
                     "class");
        }
    }
    scaledFonts = false;
}

// Edit 93: an animation's or a transition's properties (litehtml keeps them only for the runtime) and the background
// shorthand's longhands (read only to paint) restyled, inline and by a class: kept, and equal to a fresh build.
static void testAnUnrenderedRestyleKeepsTheTree() {
    const char* const keyframes = "@keyframes spin{to{opacity:.5}} ";
    const char* const declarations[] = {
        "animation:spin 1s linear infinite", "animation-name:spin", "animation-duration:2s",
        "animation-timing-function:ease-in", "animation-delay:1s", "animation-iteration-count:3",
        "animation-direction:reverse", "animation-fill-mode:both", "animation-play-state:paused",
        "transition:opacity .2s", "transition-property:opacity", "transition-duration:1s",
        "transition-timing-function:linear", "transition-delay:1s",
        "background:#fc0 url(data:b) no-repeat center / cover fixed", "background-attachment:fixed",
        "background-clip:content-box", "background-origin:content-box", "background-size:cover"};
    for (const char* declaration : declarations) {
        const std::string sheet = std::string(keyframes) + ".k{" + declaration + "}";
        const auto kids = [](litehtml::string_map b) {
            b["id"] = "b";
            return std::vector<Spec>{el("div", "", b, {el("span", "two words"), el("div", "block")}), el("p", "after")};
        };
        const std::string what = declaration;
        restyleB((what + ", set").c_str(), sheet.c_str(), kids({}), declaration, true);
        restyleB((what + ", removed").c_str(), sheet.c_str(), kids({{"style", declaration}}), "", true);
        restyleB((what + ", by a class").c_str(), sheet.c_str(), kids({}), "k", true, "", "class");
        restyleB((what + ", by a class removed").c_str(), sheet.c_str(), kids({{"class", "k"}}), "", true, "", "class");
    }
}

// Edit 93: an inline box's margins, padding and borders, and any box's border widths and styles, restyled: kept (the
// items read their outlines again, and a table its cells' borders), and equal to a fresh build.
static void testAGeometryRestyleOfAnInlineKeepsTheTree() {
    struct Case {
        const char* name;
        const char* before; // b's inline style
        const char* after;
        int shape;          // 0: a span in a line, 1: a block, 2: a cell
    };
    const std::vector<Case> cases = {
        {"a span's padding", "", "padding:0 6px", 0},
        {"a span's margin", "", "margin:0 4px", 0},
        {"a span's border", "", "border-left:3px solid", 0},
        {"a span's border width", "border:1px solid", "border:1px solid;border-width:3px", 0},
        {"a block's border width", "border-style:solid;border-width:1px", "border-style:solid;border-width:2px", 1},
        {"a block's border style", "border:2px solid", "border:2px none", 1},
        {"a block's bottom border width", "border-bottom-style:solid", "border-bottom-style:solid;border-bottom-width:4px", 1},
        {"a cell's border", "border:1px solid", "border:3px solid", 2},
        {"a cell's border style", "border-style:solid", "border-style:dotted;border-top-style:none", 2},
    };
    const auto shapes = [](litehtml::string_map b) {
        b["id"] = "b";
        return std::vector<std::vector<Spec>>{
            {el("p", "", {}, {txt("x "), el("span", "two words", b), txt(" z")}), el("p", "after")},
            {el("div", "", b, {el("span", "two words"), el("div", "block")}), el("p", "after")},
            {el("table", "", {}, {el("tbody", "", {}, {el("tr", "", {}, {el("td", "two words", b), el("td", "d")})})})}};
    };
    for (const Case& k : cases) {
        litehtml::string_map was;
        if (*k.before) was["style"] = k.before;
        restyleB((std::string(k.name) + ", set").c_str(), "", shapes(was)[k.shape], k.after, true);
        restyleB((std::string(k.name) + ", undone").c_str(), "", shapes({{"style", k.after}})[k.shape], k.before, true);
    }
}

// Edit 93: a block inside an inline is split out of it (render_item_block::init, split_inlines): its item, and what is
// under it, sit beside the inline's items, under none of them, and are read again all the same.
static void testWhatASplitInlineHoldsIsReadAgain() {
    scaledFonts = true;
    const litehtml::string_map small = {{"id", "b"}, {"style", "font-size:14px"}};
    const char* big = "font-size:21px";
    const auto split = [&](Spec block) {
        return std::vector<Spec>{el("div", "", {}, {el("span", "", small, {txt("a"), std::move(block), txt("b")})})};
    };
    restyleB("the block's em top border", "", split(el("div", "block", {{"style", "border-top:1em solid"}})), big, true);
    restyleB("a span's em padding in the block", "",
             split(el("div", "", {}, {txt("q "), el("span", "x", {{"style", "padding:0 1em"}}), txt(" r")})), big, true);
    restyleB("an anonymous block in the block", "",
             split(el("div", "", {{"style", "text-indent:1em"}}, {el("span", "in"), el("div", "blk")})), big, true);
    restyleB("a table in the block", "",
             split(el("div", "", {},
                      {el("table", "", {{"style", "border-spacing:1em"}},
                          {el("tbody", "", {}, {el("tr", "", {}, {el("td", "c", {{"style", "border:0.2em solid;width:3em"}})})})})})),
             big, true);
    restyleB("the split span's own em outlines", "",
             {el("div", "", {}, {el("span", "", {{"id", "b"}, {"style", "font-size:14px;padding:0 1em;border-left:0.5em solid"}},
                                    {txt("a"), el("div", "block"), txt("b")})})},
             "font-size:21px;padding:0 1em;border-left:0.5em solid", true);
    restyleB("a nested split", "",
             {el("div", "", {}, {el("span", "", small, {el("em", "", {}, {txt("a"), el("div", "block", {{"style", "border-top:1em solid"}}), txt("b")})})})},
             big, true);
    // A card: a span holding a block whose text and paragraph sit in an anonymous block of the split-out block.
    const auto card = [] {
        return std::vector<Spec>{el("div", "", {}, {el("span", "", {{"id", "b"}}, {el("div", "", {}, {txt("Title"), el("p", "body")})})})};
    };
    restyleB("a card's text-align", "", card(), "text-align:center", true);
    restyleB("a card's line-height", "body{line-height:1.35}", card(), "line-height:3", true);
    scaledFonts = false;
}

// Edit 93: a cell restyled beside one whose padding is a percentage: the grid reads each cell's borders from its style,
// and leaves the other cells' outlines as their layout left them (a measure answered from its cache restores none).
static void testACellRestyledBesideAPercentPaddedCell() {
    scaledFonts = true;
    restyleB("a cell beside a percent-padded cell", "",
             {el("table", "", {},
                 {el("tbody", "", {},
                     {el("tr", "", {},
                         {el("td", "c", {{"id", "b"}, {"style", "font-size:14px"}}),
                          el("td", "d", {{"style", "width:40px;padding:0 10%;border-left:5px solid"}})})})})},
             "font-size:21px", true);
    // A span in a cell, which reaches no grid: the cells are measured again, each from its cache.
    restyleB("a span in a cell beside a percent-padded cell", "",
             {el("table", "", {},
                 {el("tbody", "", {},
                     {el("tr", "", {},
                         {el("td", "", {}, {el("span", "c", {{"id", "b"}, {"style", "font-size:14px"}})}),
                          el("td", "d", {{"style", "width:40px;padding:0 10%;border-left:5px solid"}})})})})},
             "font-size:21px", true);
    restyleB("a span's colour in a cell beside a percent-padded cell", "",
             {el("table", "", {},
                 {el("tbody", "", {},
                     {el("tr", "", {},
                         {el("td", "", {}, {el("span", "c", {{"id", "b"}})}),
                          el("td", "d", {{"style", "width:40px;padding:0 10%;border-left:5px solid"}})})})})},
             "color:#c00", true);
    scaledFonts = false;
}

// body > p, an <svg> holding `shape` (its id b) beside a circle and a <text>, p.
static std::vector<Spec> svgKids(Spec shape) {
    return {el("p", "before"),
            el("svg", "", {{"width", "40"}, {"height", "40"}, {"viewBox", "0 0 40 40"}},
               {std::move(shape), el("circle", "", {{"cx", "30"}, {"cy", "30"}, {"r", "4"}, {"fill", "blue"}}),
                el("text", "label", {{"x", "2"}, {"y", "12"}, {"font-size", "8"}})}),
            el("p", "after")};
}

// Edit 94: an element inside an <svg> has no render item (the svg is one leaf, whose painter reads the DOM below it): any
// change of its attributes or style keeps the tree, and the patch equals a fresh build.
static void testAnSvgShapesChangeKeepsTheTree() {
    const auto circle = [](litehtml::string_map extra = {}) {
        litehtml::string_map attrs = {{"id", "b"}, {"cx", "20"}, {"cy", "20"}, {"r", "10"}, {"fill", "red"}};
        for (const auto& [k, v] : extra) attrs[k] = v;
        return el("circle", "", attrs);
    };
    const char* sheet = ".k{display:none} .f{fill:#0a0;stroke:#00f;stroke-width:3px} .t{font-size:14px}";
    struct Case {
        const char* name;
        Spec shape;
        const char* attr;
        const char* value;
    };
    const std::vector<Case> cases = {
        {"a circle's cx", circle(), "cx", "12"},
        {"a circle's r", circle(), "r", "6"},
        {"a circle's fill", circle(), "fill", "green"},
        {"a circle's stroke", circle({{"stroke-width", "2"}}), "stroke", "black"},
        {"a circle's stroke-dasharray", circle({{"stroke", "black"}}), "stroke-dasharray", "2 1"},
        {"a circle's transform", circle(), "transform", "translate(3,2)"},
        {"a circle's inline r", circle(), "style", "r:15px"},
        {"a circle hidden by a class", circle(), "class", "k"},
        {"a circle painted by a class", circle(), "class", "f"},
        {"a polyline's points", el("polyline", "", {{"id", "b"}, {"points", "0,0 10,10"}, {"stroke", "black"}}), "points",
         "0,0 10,10 20,0"},
        {"a path's d", el("path", "", {{"id", "b"}, {"d", "M0 0 L10 10"}, {"stroke", "black"}}), "d", "M0 0 L10 10 L20 0 Z"},
        {"a text's font-size", el("text", "big", {{"id", "b"}, {"x", "2"}, {"y", "30"}, {"font-size", "8"}}), "font-size", "16"},
        {"a text's class", el("text", "big", {{"id", "b"}, {"x", "2"}, {"y", "30"}}), "class", "t"},
    };
    for (const Case& k : cases) restyleB(k.name, sheet, svgKids(k.shape), k.value, true, "", k.attr);
}

// body > p, an <svg> (id b, `attrs` beside its size) holding a circle without a fill, p.
static std::vector<Spec> svgSelf(litehtml::string_map attrs = {}) {
    litehtml::string_map svg = {{"id", "b"}, {"width", "40"}, {"height", "40"}, {"viewBox", "0 0 40 40"}};
    for (const auto& [k, v] : attrs) svg[k] = v;
    return {el("p", "before"), el("svg", "", svg, {el("circle", "", {{"cx", "20"}, {"cy", "20"}, {"r", "10"}})}), el("p", "after")};
}

// Edit 94: the <svg> element's own attributes are read by layout (its size: width and height map to its style, its
// intrinsic size reads them and the viewBox), by its painter and by matching: kept, and equal to a fresh build.
static void testAnSvgsOwnAttributesKeepTheTree() {
    const char* sheet = ".o{opacity:.5;fill:#0a0}";
    restyleB("an svg's width", sheet, svgSelf(), "60", true, "", "width");
    restyleB("an svg's height", sheet, svgSelf(), "20", true, "", "height");
    restyleB("an svg's width removed", sheet, svgSelf(), nullptr, true, "", "width");
    restyleB("an svg's viewBox", sheet, svgSelf(), "0 0 20 20", true, "", "viewBox");
    restyleB("an svg's preserveAspectRatio", sheet, svgSelf(), "none", true, "", "preserveAspectRatio");
    restyleB("an svg's fill", sheet, svgSelf(), "green", true, "", "fill");
    restyleB("an svg's paint-only class", sheet, svgSelf(), "o", true, "", "class");
}

// Edit 94: an attribute of the <svg> that changes its box links it alone (edits 92, 109: hidden, its run made again
// without it; made absolute, a block-level child of its own).
static void testAnSvgsOwnBoxChangeLinksAlone() {
    const char* sheet = ".abs{position:absolute}";
    for (const auto& [what, attr, value] : {std::tuple<const char*, const char*, const char*>{"an svg hidden", "hidden", ""},
                                            {"an svg made absolute", "class", "abs"}}) {
        std::vector<Spec> kids = svgSelf();
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        specOf(kids, "b")->attrs[attr] = value;
        CHECK(doc->set_element_attribute(byId(body, "b"), attr, value));
        structureMatchesFresh(c, doc, sheet, kids, what);
        CHECK(observer.replaced.empty() && !observer.linked.empty() && !observer.unlinked.empty());
        CHECK(doc->rebuild_reason().empty());
        doc->set_render_observer(nullptr);
    }
}

// Edit 94: structure inside an <svg>, and text there (replaced as structure or by replace_text), changes no render item:
// nothing is replaced or linked, the patch equals a fresh build, and the svg holding the change is told restyled (its
// painter draws the DOM below it; a <use> anywhere draws a hidden one's symbols).
static void testStructureInsideAnSvgKeepsTheTree() {
    struct Case {
        const char* name;
        std::vector<Spec> kids;
        const char* svg; // the id of the svg told restyled
        std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)> patch;
    };
    const auto circle = [](const char* cx) { return el("circle", "", {{"cx", cx}, {"cy", "10"}, {"r", "4"}, {"fill", "red"}}); };
    const auto box = [&](std::vector<Spec> inside) {
        return std::vector<Spec>{el("p", "before"),
                                 el("svg", "", {{"id", "s"}, {"width", "40"}, {"height", "40"}, {"viewBox", "0 0 40 40"}}, inside),
                                 el("p", "after")};
    };
    std::vector<Case> cases = {
        {"a circle appended to an svg", box({circle("10")}), "s",
         [&](auto doc, auto body, auto& kids) {
             kids[1].kids.push_back(circle("30"));
             return doc->insert_subtree(byId(body, "s"), 1, build(doc, circle("30")));
         }},
        {"a circle removed from an svg", box({circle("10"), el("circle", "", {{"id", "c"}, {"cx", "30"}, {"cy", "10"}, {"r", "4"}})}), "s",
         [&](auto doc, auto body, auto& kids) {
             kids[1].kids.pop_back();
             return doc->remove_subtree(byId(body, "c"));
         }},
        {"an svg's children replaced", box({circle("10"), circle("20")}), "s",
         [&](auto doc, auto body, auto& kids) {
             const Spec rect = el("rect", "", {{"x", "2"}, {"y", "2"}, {"width", "9"}, {"height", "5"}, {"fill", "blue"}});
             kids[1].kids = {rect};
             return replaceKids(doc, byId(body, "s"), {build(doc, rect)});
         }},
        {"a circle inserted into a g", box({el("g", "", {{"id", "g"}}, {circle("10")})}), "s",
         [&](auto doc, auto body, auto& kids) {
             kids[1].kids[0].kids.push_back(circle("30"));
             return doc->insert_subtree(byId(body, "g"), 1, build(doc, circle("30")));
         }},
        {"a text's words replaced", box({el("text", "old words", {{"id", "t"}, {"x", "2"}, {"y", "20"}})}), "s",
         [&](auto doc, auto body, auto& kids) {
             kids[1].kids[0].text = "new longer words";
             const element::ptr t = byId(body, "t");
             std::vector<element::ptr> made;
             doc->make_text_pieces(t, "new longer words", made);
             bool taken = true;
             const litehtml::elements_list old = t->children();
             for (const auto& piece : old) taken = doc->remove_subtree(piece) && taken;
             for (size_t i = 0; i < made.size(); i++) taken = doc->insert_subtree(t, i, made[i]) && taken;
             return taken;
         }},
        {"a text's data replaced", box({el("text", "old words", {{"id", "t"}, {"x", "2"}, {"y", "20"}})}), "s",
         [&](auto doc, auto body, auto& kids) {
             kids[1].kids[0].text = "new longer words";
             const element::ptr t = byId(body, "t");
             std::vector<element::ptr> pieces;
             return doc->replace_text(t, 0, t->children().size(), "new longer words", pieces);
         }},
        // A hidden sprite sheet whose symbol another svg's <use> draws.
        {"a hidden sprite's symbol grown",
         {el("div", "", {}, {el("svg", "", {{"id", "h"}, {"style", "display:none"}},
                                {el("symbol", "", {{"id", "sym"}, {"viewBox", "0 0 20 20"}}, {circle("10")})})}),
          el("svg", "", {{"width", "40"}, {"height", "40"}}, {el("use", "", {{"href", "#sym"}, {"width", "20"}, {"height", "20"}})})},
         "h",
         [&](auto doc, auto body, auto& kids) {
             const Spec rect = el("rect", "", {{"width", "6"}, {"height", "6"}, {"fill", "blue"}});
             kids[0].kids[0].kids[0].kids.push_back(rect);
             return doc->insert_subtree(byId(body, "sym"), 1, build(doc, rect));
         }},
    };
    for (Case& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", k.kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        const std::vector<std::shared_ptr<litehtml::render_item>> before = renderItems(doc);
        std::set<const litehtml::render_item*> was, is;
        for (const auto& item : before) was.insert(item.get());
        const element::ptr svg = byId(body, k.svg);
        CHECK(k.patch(doc, body, k.kids));
        structureMatchesFresh(c, doc, "", k.kids, k.name);
        for (const auto& item : renderItems(doc)) is.insert(item.get());
        bool told = false;
        for (const auto& [restyled, order] : observer.restyled) told = told || restyled == svg.get();
        if (!observer.replaced.empty() || !observer.linked.empty() || was != is || !told)
            std::printf("  %s: %zu replaced, %zu linked, items %s, svg %s (%s)\n", k.name, observer.replaced.size(),
                        observer.linked.size(), was == is ? "kept" : "made again", told ? "told" : "not told",
                        doc->rebuild_reason().c_str());
        CHECK(observer.replaced.empty() && observer.linked.empty() && observer.unlinked.empty());
        CHECK(was == is);
        CHECK(doc->rebuild_reason().empty());
        CHECK(told);
        doc->set_render_observer(nullptr);
    }
}

// Edit 94: inside an <svg>, an element the attribute path never re-reads (an <a>) and one holding a ::before still
// replace under their reasons; a shape's paint-only class tells no paint-order change (it has no item); and an svg inside
// a subtree the commit replaced or linked is not told restyled (its items are new).
static void testInsideAnSvgRefusalsAndReports() {
    const auto svg = [](Spec inside) {
        return std::vector<Spec>{el("p", "before"), el("svg", "", {{"width", "40"}, {"height", "40"}}, {std::move(inside)}),
                                 el("p", "after")};
    };
    restyleB("an <a> inside an svg", "",
             svg(el("a", "", {{"id", "b"}, {"href", "#x"}}, {el("circle", "", {{"cx", "10"}, {"cy", "10"}, {"r", "4"}})})), "#y",
             false, "element: a", "href");
    restyleB("a ::before holder inside an svg", ".q::before{content:'X'}",
             svg(el("text", "label", {{"id", "b"}, {"x", "2"}, {"y", "20"}})), "q", false, "pseudo-element children", "class");
    {
        std::vector<Spec> kids = svg(el("circle", "", {{"id", "b"}, {"cx", "10"}, {"cy", "10"}, {"r", "4"}}));
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, ".o{opacity:.5}", kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        const element::ptr b = byId(body, "b");
        specOf(kids, "b")->attrs["class"] = "o";
        CHECK(doc->set_element_attribute(b, "class", "o"));
        structureMatchesFresh(c, doc, ".o{opacity:.5}", kids, "a shape's opacity class");
        bool told = false, order = false;
        for (const auto& [el, paint_order] : observer.restyled) {
            if (el != b.get()) continue;
            told = true;
            order = order || paint_order;
        }
        if (!told || order) std::printf("  a shape's opacity class: told %d, paint order %d\n", int(told), int(order));
        CHECK(told && !order);
        doc->set_render_observer(nullptr);
    }
    struct Case {
        const char* name;
        std::vector<Spec> kids;
        std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)> patch;
    };
    const auto text = [] { return el("svg", "", {{"id", "s"}, {"width", "40"}, {"height", "40"}}, {el("text", "old words", {{"id", "t"}, {"x", "2"}, {"y", "20"}})}); };
    const auto words = [](const litehtml::document::ptr& doc, const element::ptr& body) {
        const element::ptr t = byId(body, "t");
        std::vector<element::ptr> pieces;
        return t && doc->replace_text(t, 0, t->children().size(), "new words", pieces);
    };
    std::vector<Case> cases = {
        {"an svg's text beside its parent replaced", {el("div", "", {{"id", "d"}}, {text()}), el("p", "after")},
         [&](auto doc, auto body, auto& kids) {
             kids[0].attrs["style"] = "display:inline";
             kids[0].kids[0].kids[0].text = "new words";
             return words(doc, body) && doc->set_element_attribute(byId(body, "d"), "style", "display:inline");
         }},
        {"an inserted svg's text", {el("div", "", {{"id", "d"}}, {el("p", "x")}), el("p", "after")},
         [&](auto doc, auto body, auto& kids) {
             kids[0].kids.push_back(text());
             kids[0].kids.back().kids[0].text = "new words";
             return doc->insert_subtree(byId(body, "d"), 1, build(doc, text())) && words(doc, body);
         }},
    };
    for (Case& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", k.kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        CHECK(k.patch(doc, body, k.kids));
        structureMatchesFresh(c, doc, "", k.kids, k.name);
        const element::ptr s = byId(body, "s");
        bool told = false;
        for (const auto& [el, order] : observer.restyled) told = told || el == s.get();
        if (told || (observer.replaced.empty() && observer.linked.empty()))
            std::printf("  %s: told %d, %zu replaced, %zu linked\n", k.name, int(told), observer.replaced.size(), observer.linked.size());
        CHECK(!told);
        CHECK(!observer.replaced.empty() || !observer.linked.empty());
        doc->set_render_observer(nullptr);
    }
}

// Edit 93: what a text restyle does not take replaces as before (edit 74), under its own reason.
static void testTextRestyleRefusals() {
    scaledFonts = true;
    const litehtml::string_map small = {{"id", "b"}, {"style", "font-size:14px"}};
    restyleB("white-space beside font-size", "", {el("div", "", small, {el("span", "s"), el("div", "d")}), el("p", "after")},
             "font-size:21px;white-space:pre", false, "property: white-space");
    scaledFonts = false;
}

// A replacement that moves the table-cell cap's cut makes the root's replacement too: the observer hears the root's
// alone, as edit 74's event order says (Step 2's review, M1). An element with large spans becomes a cell by its class:
// the spans did not change, so can_set_element_attributes lets it through, and its cell passes the cap.
static void testACapCrossingReplacementReportsTheRootAlone() {
    const char* sheet = ".cell{display:table-cell}";
    std::vector<Spec> kids = {el("div", "", {{"id", "w"}}, {el("div", "x", {{"id", "c"}, {"colspan", "1000"}, {"rowspan", "1000"}})})};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, sheet, kids, body);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    CHECK(doc->set_element_attribute(byId(body, "c"), "class", "cell"));
    kids[0].kids[0].attrs["class"] = "cell";
    structureMatchesFresh(c, doc, sheet, kids, "a cell past the cap by its class");
    if (observer.replaced.size() != 1) std::printf("  %zu replacements reported\n", observer.replaced.size());
    CHECK(observer.replaced.size() == 1 && observer.replaced[0].second == doc->root_render().get());
    CHECK(std::count(c.limits.begin(), c.limits.end(), std::string("table")) == 1);
    doc->set_render_observer(nullptr);
}

// A document a build cut at the table-cell cap: any replacement is the root's, which counts the cells in tree order as
// a build does.
static void testReplacementAtTheTableCellCap() {
    std::vector<Spec> kids = {
        el("div", "", {{"id", "w"}}, {el("p", "w")}),
        el("table", "", {}, {el("tbody", "", {}, {el("tr", "", {}, {el("td", "a", {{"colspan", "1000"}, {"rowspan", "199"}})})})}),
        el("table", "", {}, {el("tbody", "", {}, {el("tr", "", {}, {el("td", "b", {{"colspan", "1000"}, {"rowspan", "2"}})})})}),
    };
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, "", kids, body);
    CHECK(std::count(c.limits.begin(), c.limits.end(), std::string("table")) == 1);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    CHECK(doc->insert_subtree(byId(body, "w"), 1, build(doc, el("p", "new"))));
    kids[0].kids.push_back(el("p", "new"));
    structureMatchesFresh(c, doc, "", kids, "an insert beside tables cut at the cap");
    CHECK(replacedAt(doc, observer) == "root");
    reasonIs(doc, "structure: insert: at the table-cell cap", "an insert beside tables cut at the cap");
    doc->set_render_observer(nullptr);
}

// Review Focus 1: an inline-block in a line of text is its own boundary; its line points at the old item until the next
// layout, which places the new one.
static void testAnInlineBoxInALineIsReplacedInPlace() {
    const char* sheet = ".big{white-space:pre}";
    std::vector<Spec> kids = {el("p", "", {{"id", "p"}},
                                 {txt("text "), el("span", "k", {{"id", "k"}, {"style", "display:inline-block"}}), txt(" more text")})};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, sheet, kids, body);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    CHECK(doc->set_element_attribute(byId(body, "k"), "class", "big"));
    kids[0].kids[1].attrs["class"] = "big";
    structureMatchesFresh(c, doc, sheet, kids, "an inline-block's white-space");
    CHECK(replacedAt(doc, observer) == "k");
    doc->set_render_observer(nullptr);
}

// Review Focus 2: a positioned descendant beside a linked block (edit 89), whose containing block is outside its parent.
static void testAPositionedDescendantFollowsItsContainingBlock() {
    std::vector<Spec> kids = {el("div", "", {{"style", "position:relative;padding:10px"}},
                                 {el("div", "", {{"id", "b"}},
                                     {el("span", "abs", {{"id", "a"}, {"style", "position:absolute;left:5px;top:7px"}})})})};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, "", kids, body);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    CHECK(doc->insert_subtree(byId(body, "b"), 1, build(doc, el("p", "new"))));
    kids[0].kids[0].kids.push_back(el("p", "new"));
    structureMatchesFresh(c, doc, "", kids, "a block appended beside a positioned span");
    CHECK(observer.replaced.empty() && observer.linked.size() == 1);
    auto span = byId(body, "a");
    const litehtml::position box = span->get_render_item()->get_placement();
    const litehtml::pixel_t x = box.x + 1, y = box.y + 1;
    auto hit = doc->root_render()->get_element_by_point(x, y, x, y, nullptr);
    bool onSpan = false;
    for (auto e = hit; e; e = e->parent()) onSpan = onSpan || e == span;
    CHECK(onSpan);
    doc->set_render_observer(nullptr);
}

// Review Focus 3: an item inserted into or removed from an ordered list numbers the items after it again.
static void testListItemsAreNumberedAgain() {
    std::vector<Spec> kids = {el("ol", "", {{"id", "o"}, {"start", "3"}},
                                 {el("li", "one"), el("li", "two"), el("li", "three"), el("li", "four")})};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, "", kids, body);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    auto list = byId(body, "o");
    CHECK(doc->insert_subtree(list, 1, build(doc, el("li", "inserted"))));
    kids[0].kids.insert(kids[0].kids.begin() + 1, el("li", "inserted"));
    structureMatchesFresh(c, doc, "", kids, "an item inserted");
    CHECK(observer.replaced.empty() && observer.linked.size() == 1);
    observer.clear();
    CHECK(doc->remove_subtree(childAt(list, 2)));
    kids[0].kids.erase(kids[0].kids.begin() + 2);
    structureMatchesFresh(c, doc, "", kids, "an item removed");
    CHECK(observer.replaced.empty() && observer.unlinked.size() == 1);
    doc->set_render_observer(nullptr);
}

// Review Focus 4: seeds in one session. Text replaced in place beside a block linked into its parent (edit 89); two
// seeds whose boundaries nest (inline content inserted beside blocks, which is not linked) give one replacement, the
// outer one.
static void testSeedsInOneSession() {
    {
        std::vector<Spec> kids = {el("div", "", {{"id", "w"}}, {el("p", "old text", {{"id", "t"}})})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        auto t = byId(body, "t");
        std::vector<element::ptr> made;
        CHECK(doc->replace_text(t, 0, t->children().size(), "new words here", made));
        CHECK(doc->insert_subtree(byId(body, "w"), 1, build(doc, el("p", "appended"))));
        kids[0].kids[0].text = "new words here";
        kids[0].kids.push_back(el("p", "appended"));
        structureMatchesFresh(c, doc, "", kids, "text then structure in one session");
        CHECK(observer.replaced.empty() && observer.linked.size() == 1);
        doc->set_render_observer(nullptr);
    }
    {
        std::vector<Spec> kids = {el("div", "", {{"id", "w"}}, {el("div", "", {{"id", "x"}}, {el("p", "x")}), el("p", "w")})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        // Table cells outside a table, which no link takes (edits 89, 109).
        CHECK(doc->insert_subtree(byId(body, "x"), 1, build(doc, el("td", "into x"))));
        CHECK(doc->insert_subtree(byId(body, "w"), 0, build(doc, el("td", "into w"))));
        kids[0].kids[0].kids.push_back(el("td", "into x"));
        kids[0].kids.insert(kids[0].kids.begin(), el("td", "into w"));
        structureMatchesFresh(c, doc, "", kids, "nested seeds");
        CHECK(observer.replaced.size() == 1 && replacedAt(doc, observer) == "w");
        doc->set_render_observer(nullptr);
    }
}

// Edit 73: why a commit_patch, media_changed or viewport_changed re-created the render tree; "" when it kept it.
static void reasonIs(const litehtml::document::ptr& doc, const std::string& expected, const char* what) {
    if (doc->rebuild_reason() != expected)
        std::printf("  %s: rebuild reason \"%s\", want \"%s\"\n", what, doc->rebuild_reason().c_str(), expected.c_str());
    CHECK(doc->rebuild_reason() == expected);
}

static void testRebuildReasonsNameTheChange() {
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", {el("p", "one"), el("p", "two")}, body);
        // Edit 89: a block linked or unlinked replaces nothing.
        CHECK(doc->insert_subtree(body, 0, build(doc, el("p", "new"))));
        doc->commit_patch();
        reasonIs(doc, "", "a block inserted");
        CHECK(doc->remove_subtree(childAt(body, 0)));
        doc->commit_patch();
        reasonIs(doc, "", "a block removed");
        CHECK(doc->insert_subtree(body, 1, build(doc, el("span", "s"))));
        doc->commit_patch();
        // Edit 109: a span between blocks is a run of its own, its anonymous block linked and unlinked.
        reasonIs(doc, "", "a span inserted between blocks");
        CHECK(doc->remove_subtree(childAt(body, 1)));
        doc->commit_patch();
        reasonIs(doc, "", "a span removed from between blocks");
    }
    const auto attribute = [](const char* sheet, const char* tag, litehtml::string_map attrs, const char* name, const char* value,
                              const char* expected, const char* what) {
        PaintContainer c;
        element::ptr target;
        auto doc = attrDocument(c, sheet, tag, attrs, target);
        CHECK(doc->set_element_attribute(target, name, value));
        doc->commit_patch();
        reasonIs(doc, expected, what);
    };
    attribute("", "div", {}, "dir", "rtl", "attribute: dir", "a block's dir");
    // Edit 92: a block hidden is unlinked alone, replacing nothing; made inline, it joins a run (edit 109).
    attribute("", "div", {}, "style", "display:none", "", "a block hidden");
    attribute("", "div", {}, "style", "display:inline", "", "an inline display");
    // Edit 101: a block made absolutely positioned links alone.
    attribute(".abs{position:absolute}", "div", {}, "class", "abs", "", "a class whose rule positions");
    // Edit 98: beside a ::before that prints as it did, a paint-only class keeps the tree and the ::before.
    attribute("div::before{content:'x'} .k{color:#c00}", "div", {}, "class", "k", "", "beside ::before");
    attribute("", "div", {}, "style", "color:#c00", "", "a paint-only inline style");
    // Two rules start matching, three properties neither paint-only nor geometry-only: the smallest name, whatever
    // order the rules come in (their selectors' addresses), a box property among them (edit 108).
    attribute(".a{white-space:pre} .b{list-style-type:square;float:none}", "div", {}, "class", "a b", "rule: float",
              "two rules");
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "@media (max-width:260px){p{display:none}}", {el("p", "one")}, body);
        c.width = 250;
        doc->viewport_changed();
        reasonIs(doc, "media", "a media query flipped");
    }
}

// The index of `parent`'s first child whose tag is `tag`.
static size_t indexOfTag(const element::ptr& parent, const char* tag) {
    size_t index = 0;
    for (const auto& child : parent->children()) {
        if (child->get_tagName() && std::strcmp(child->get_tagName(), tag) == 0) return index;
        index++;
    }
    return index;
}

// Edit 89: a block-level child inserted into or removed from a block formatting context is linked or unlinked alone:
// nothing is replaced, the parent and every other child keep their render items, an unlinked item is the removed
// element's own, and the patch equals a fresh build.
static void testBlockChildrenLinkAndUnlink() {
    struct Case {
        const char* name;
        std::vector<Spec> kids;
        const char* parent; // its id; "" for the body
        // Patches the document and the specs alike; true when the patch was taken. `removed` gets each element it
        // removes, before it removes it.
        std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&, std::vector<element::ptr>&)> patch;
        size_t linked, unlinked;
    };
    std::vector<Case> cases = {
        {"a <p> between two <div>s of the body", {el("div", "a"), el("div", "b")}, "",
         [](auto doc, auto parent, auto& kids, auto&) {
             kids.insert(kids.begin() + 1, el("p", "new"));
             return doc->insert_subtree(parent, 1, build(doc, el("p", "new")));
         },
         1, 0},
        {"an <li> appended to a <ul> whose items newlines separate",
         {el("ul", "", {{"id", "u"}}, {txt("\n"), el("li", "a"), txt("\n"), el("li", "b"), txt("\n")})}, "u",
         [](auto doc, auto parent, auto& kids, auto&) {
             kids[0].kids.push_back(el("li", "c"));
             return doc->insert_subtree(parent, parent->children().size(), build(doc, el("li", "c")));
         },
         1, 0},
        {"a <p> after an inline run's end, before a block",
         {el("div", "", {{"id", "d"}}, {txt("one "), el("i", "two"), el("p", "x")})}, "d",
         [](auto doc, auto parent, auto& kids, auto&) {
             kids[0].kids.insert(kids[0].kids.begin() + 2, el("p", "new"));
             return doc->insert_subtree(parent, indexOfTag(parent, "p"), build(doc, el("p", "new")));
         },
         1, 0},
        {"a hidden <img> between two <div>s (an image makes an item whatever its display)", {el("div", "a"), el("div", "b")}, "",
         [](auto doc, auto parent, auto& kids, auto&) {
             kids.insert(kids.begin() + 1, el("img", "", {{"style", "display:none"}}));
             return doc->insert_subtree(parent, 1, build(doc, el("img", "", {{"style", "display:none"}})));
         },
         1, 0},
        {"the middle <div> of three removed", {el("div", "a"), el("div", "m", {{"id", "m"}}), el("div", "c")}, "",
         [](auto doc, auto parent, auto& kids, auto& removed) {
             kids.erase(kids.begin() + 1);
             removed.push_back(byId(parent, "m"));
             return doc->remove_subtree(removed.back());
         },
         0, 1},
        {"a <ul>'s items replaced", {el("ul", "", {{"id", "u"}}, {el("li", "a"), el("li", "b")})}, "u",
         [](auto doc, auto parent, auto& kids, auto& removed) {
             kids[0].kids = {el("li", "x"), el("li", "y"), el("li", "z")};
             for (const auto& child : parent->children()) removed.push_back(child);
             return replaceKids(doc, parent, {build(doc, el("li", "x")), build(doc, el("li", "y")), build(doc, el("li", "z"))});
         },
         3, 2},
        {"a <p> appended beside a float",
         {el("div", "", {{"id", "d"}}, {el("div", "f", {{"style", "float:left;width:20px"}}), el("p", "a")})}, "d",
         [](auto doc, auto parent, auto& kids, auto&) {
             kids[0].kids.push_back(el("p", "b"));
             return doc->insert_subtree(parent, parent->children().size(), build(doc, el("p", "b")));
         },
         1, 0},
    };
    for (Case& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", k.kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        auto parent = *k.parent ? byId(body, k.parent) : body;
        CHECK(parent != nullptr);
        if (!parent) continue;
        // Held, so that an item made again cannot take a kept one's address.
        const std::shared_ptr<litehtml::render_item> parentItem = doc->live_item(*parent);
        std::map<const element*, std::shared_ptr<litehtml::render_item>> before;
        for (const auto& child : parent->children()) before[child.get()] = doc->live_item(*child);
        std::vector<element::ptr> removed;
        CHECK(k.patch(doc, parent, k.kids, removed));
        // The removed elements let go (their pieces count while alive), their former items kept by address only.
        std::set<const litehtml::render_item*> formerItems;
        for (const auto& gone : removed) {
            auto was = before.find(gone.get());
            if (was == before.end()) continue;
            if (was->second) formerItems.insert(was->second.get());
            before.erase(was);
        }
        removed.clear();
        structureMatchesFresh(c, doc, "", k.kids, k.name);
        if (!observer.replaced.empty() || observer.linked.size() != k.linked || observer.unlinked.size() != k.unlinked)
            std::printf("  %s: %zu replaced, %zu linked, %zu unlinked (%s)\n", k.name, observer.replaced.size(),
                        observer.linked.size(), observer.unlinked.size(), doc->rebuild_reason().c_str());
        CHECK(observer.replaced.empty());
        CHECK(observer.linked.size() == k.linked);
        CHECK(observer.unlinked.size() == k.unlinked);
        CHECK(doc->rebuild_reason().empty());
        CHECK(doc->live_item(*parent) == parentItem);
        for (const auto& child : parent->children()) {
            auto kept = before.find(child.get());
            if (kept != before.end()) CHECK(doc->live_item(*child) == kept->second);
        }
        const std::set<const litehtml::render_item*> unlinked(observer.unlinked.begin(), observer.unlinked.end());
        CHECK(unlinked == formerItems);
        doc->set_render_observer(nullptr);
    }
}

// `text`'s pieces inserted into `parent` from `index`, as WidgetRuntime inserts a Text; true when each was taken.
static bool insertText(const litehtml::document::ptr& doc, const element::ptr& parent, size_t index, const char* text) {
    std::vector<element::ptr> made;
    doc->make_text_pieces(parent, text, made);
    bool taken = !made.empty();
    for (size_t i = 0; i < made.size(); i++) taken = doc->insert_subtree(parent, index + i, made[i]) && taken;
    return taken;
}

// A structural patch linked or unlinked alone (edits 89, 95, 96): `patch` changes the document and the specs alike (true when
// taken), `removed` getting each element it removes before it does; nothing is replaced, `linked`/`unlinked` items are
// reported, the parent and every other child keep their render items, an unlinked item is the removed element's own, and
// the patch equals a fresh build.
struct LinkCase {
    const char* name;
    std::vector<Spec> kids;
    const char* parent; // its id
    std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&, std::vector<element::ptr>&)> patch;
    size_t linked, unlinked;
    const char* sheet = "";
};

static void linksAlone(std::vector<LinkCase>& cases) {
    for (LinkCase& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, k.sheet, k.kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        auto parent = byId(body, k.parent);
        CHECK(parent != nullptr);
        if (!parent) continue;
        // Held, so that an item made again cannot take a kept one's address.
        const std::shared_ptr<litehtml::render_item> parentItem = doc->live_item(*parent);
        std::map<const element*, std::shared_ptr<litehtml::render_item>> before;
        for (const auto& child : parent->children()) before[child.get()] = doc->live_item(*child);
        std::vector<element::ptr> removed;
        CHECK(k.patch(doc, parent, k.kids, removed));
        std::set<const litehtml::render_item*> formerItems;
        for (const auto& gone : removed) {
            auto was = before.find(gone.get());
            if (was == before.end()) continue;
            if (was->second) formerItems.insert(was->second.get());
            before.erase(was);
        }
        removed.clear();
        structureMatchesFresh(c, doc, k.sheet, k.kids, k.name);
        if (!observer.replaced.empty() || observer.linked.size() != k.linked || observer.unlinked.size() != k.unlinked)
            std::printf("  %s: %zu replaced, %zu linked, %zu unlinked (%s)\n", k.name, observer.replaced.size(),
                        observer.linked.size(), observer.unlinked.size(), doc->rebuild_reason().c_str());
        CHECK(observer.replaced.empty());
        CHECK(observer.linked.size() == k.linked);
        CHECK(observer.unlinked.size() == k.unlinked);
        CHECK(doc->rebuild_reason().empty());
        CHECK(doc->live_item(*parent) == parentItem);
        for (const auto& child : parent->children()) {
            auto kept = before.find(child.get());
            if (kept != before.end()) CHECK(doc->live_item(*child) == kept->second);
        }
        const std::set<const litehtml::render_item*> unlinked(observer.unlinked.begin(), observer.unlinked.end());
        CHECK(unlinked == formerItems);
        doc->set_render_observer(nullptr);
    }
}

// Edit 95: a child inserted into or removed from an element whose render item is an inline context (a paragraph, a block
// holding only inline content) is linked or unlinked alone, as edit 89 links a block-level child (linksAlone), its lines
// laid out again.
static void testInlineChildrenLinkAndUnlink() {
    std::vector<LinkCase> cases = {
        {"a <b> appended to a <p>", {el("p", "one", {{"id", "p"}})}, "p",
         [](auto doc, auto parent, auto& kids, auto&) {
             kids[0].kids.push_back(el("b", "x"));
             return doc->insert_subtree(parent, parent->children().size(), build(doc, el("b", "x")));
         },
         1, 0},
        {"a text inserted between two spans of a <p>", {el("p", "", {{"id", "p"}}, {el("span", "a"), el("span", "b")})}, "p",
         [](auto doc, auto parent, auto& kids, auto&) {
             kids[0].kids.insert(kids[0].kids.begin() + 1, txt("mid"));
             return insertText(doc, parent, 1, "mid");
         },
         1, 0},
        {"a <span> removed from the middle of a <p>",
         {el("p", "", {{"id", "p"}}, {txt("a "), el("span", "b", {{"id", "s"}}), txt(" c")})}, "p",
         [](auto doc, auto parent, auto& kids, auto& removed) {
             kids[0].kids.erase(kids[0].kids.begin() + 1);
             removed.push_back(byId(parent, "s"));
             return doc->remove_subtree(removed.back());
         },
         0, 1},
        {"a decorated <div>'s text replaced", {el("div", "old words", {{"id", "d"}, {"style", "background:#eee"}})}, "d",
         [](auto doc, auto parent, auto& kids, auto& removed) {
             kids[0].text = "new";
             bool taken = true;
             const litehtml::elements_list old = parent->children();
             for (const auto& piece : old) {
                 removed.push_back(piece);
                 taken = doc->remove_subtree(piece) && taken;
             }
             return insertText(doc, parent, 0, "new") && taken;
         },
         1, 3},
        {"an inline-block appended to a <p>", {el("p", "one", {{"id", "p"}})}, "p",
         [](auto doc, auto parent, auto& kids, auto&) {
             kids[0].kids.push_back(el("span", "ib", {{"style", "display:inline-block;background:#eee"}}));
             return doc->insert_subtree(parent, parent->children().size(),
                                        build(doc, el("span", "ib", {{"style", "display:inline-block;background:#eee"}})));
         },
         1, 0},
        {"an <img> removed from a <p>",
         {el("p", "", {{"id", "p"}}, {txt("a "), el("img", "", {{"id", "i"}, {"style", "width:10px;height:10px"}}), txt(" b")})},
         "p",
         [](auto doc, auto parent, auto& kids, auto& removed) {
             kids[0].kids.erase(kids[0].kids.begin() + 1);
             removed.push_back(byId(parent, "i"));
             return doc->remove_subtree(removed.back());
         },
         0, 1},
        {"a <b> inserted beside white space", {el("div", "", {{"id", "d"}}, {txt(" "), el("i", "x"), txt(" ")})}, "d",
         [](auto doc, auto parent, auto& kids, auto&) {
             kids[0].kids.insert(kids[0].kids.begin() + 1, el("b", "y"));
             return doc->insert_subtree(parent, 1, build(doc, el("b", "y")));
         },
         1, 0},
        {"the last child but white space removed",
         {el("div", "", {{"id", "d"}}, {txt(" "), el("i", "b", {{"id", "i"}}), txt(" ")})}, "d",
         [](auto doc, auto parent, auto& kids, auto& removed) {
             kids[0].kids.erase(kids[0].kids.begin() + 1);
             removed.push_back(byId(parent, "i"));
             return doc->remove_subtree(removed.back());
         },
         0, 1},
        {"a <span> appended beside a float",
         {el("p", "", {{"id", "p"}}, {el("span", "f", {{"style", "float:left;width:20px"}}), txt(" text")})}, "p",
         [](auto doc, auto parent, auto& kids, auto&) {
             kids[0].kids.push_back(el("span", "x"));
             return doc->insert_subtree(parent, parent->children().size(), build(doc, el("span", "x")));
         },
         1, 0},
        // An inline's own children (its render item a render_item_inline inside the paragraph's inline context).
        {"a <b> appended to a <span> inside a <p>", {el("p", "", {{"id", "p"}}, {txt("t "), el("span", "a", {{"id", "s"}})})},
         "s",
         [](auto doc, auto parent, auto& kids, auto&) {
             kids[0].kids[1].kids.push_back(el("b", "x"));
             return doc->insert_subtree(parent, parent->children().size(), build(doc, el("b", "x")));
         },
         1, 0},
        {"a text removed from a <span>", {el("p", "", {{"id", "p"}}, {el("span", "", {{"id", "s"}}, {txt("x"), el("i", "y")})})},
         "s",
         [](auto doc, auto parent, auto& kids, auto& removed) {
             kids[0].kids[0].kids.erase(kids[0].kids[0].kids.begin());
             removed.push_back(parent->children().front());
             return doc->remove_subtree(removed.back());
         },
         0, 1},
        {"a <span>'s text replaced", {el("p", "", {{"id", "p"}}, {txt("a "), el("span", "old words", {{"id", "s"}})})}, "s",
         [](auto doc, auto parent, auto& kids, auto& removed) {
             kids[0].kids[1].text = "new";
             bool taken = true;
             const litehtml::elements_list old = parent->children();
             for (const auto& piece : old) {
                 removed.push_back(piece);
                 taken = doc->remove_subtree(piece) && taken;
             }
             return insertText(doc, parent, 0, "new") && taken;
         },
         1, 3},
    };
    linksAlone(cases);
}

// Edit 96: a floated, absolutely or fixed positioned child inserted or removed links or unlinks alone (linksAlone): its
// containing block lays it out, its formatting context root places it, and the document's height follows.
static void testOutOfFlowChildrenLinkAndUnlink() {
    const char* const bit = "position:absolute;left:5px;top:5px;width:4px;height:4px;background:#c00";
    std::vector<LinkCase> cases = {
        {"an absolutely positioned box appended to a positioned container", {el("div", "", {{"id", "r"}, {"style", "position:relative;height:60px"}}, {el("p", "a")})}, "r",
         [&](auto doc, auto parent, auto& kids, auto&) {
             kids[0].kids.push_back(el("div", "", {{"style", bit}}));
             return doc->insert_subtree(parent, parent->children().size(), build(doc, el("div", "", {{"style", bit}})));
         },
         1, 0},
        {"an absolutely positioned box removed",
         {el("div", "", {{"id", "r"}, {"style", "position:relative;height:60px"}}, {el("p", "a"), el("div", "", {{"id", "b"}, {"style", bit}})})}, "r",
         [](auto doc, auto parent, auto& kids, auto& removed) {
             kids[0].kids.pop_back();
             removed.push_back(byId(parent, "b"));
             return doc->remove_subtree(removed.back());
         },
         0, 1},
        {"a float inserted before two paragraphs",
         {el("div", "", {{"id", "d"}}, {el("p", "one two three four five six"), el("p", "seven")})}, "d",
         [](auto doc, auto parent, auto& kids, auto&) {
             const Spec f = el("div", "f", {{"style", "float:left;width:40px;height:30px;background:#eee"}});
             kids[0].kids.insert(kids[0].kids.begin(), f);
             return doc->insert_subtree(parent, 0, build(doc, f));
         },
         1, 0},
        {"a float removed from before two paragraphs",
         {el("div", "", {{"id", "d"}}, {el("div", "f", {{"id", "f"}, {"style", "float:left;width:40px;height:30px"}}), el("p", "one two three four five six"),
                                        el("p", "seven")})},
         "d",
         [](auto doc, auto parent, auto& kids, auto& removed) {
             kids[0].kids.erase(kids[0].kids.begin());
             removed.push_back(byId(parent, "f"));
             return doc->remove_subtree(removed.back());
         },
         0, 1},
        {"a float appended to a <p>", {el("p", "some text that wraps around the float", {{"id", "p"}})}, "p",
         [](auto doc, auto parent, auto& kids, auto&) {
             const Spec f = el("span", "f", {{"style", "float:right;width:20px;height:20px;background:#eee"}});
             kids[0].kids.push_back(f);
             return doc->insert_subtree(parent, parent->children().size(), build(doc, f));
         },
         1, 0},
        {"a float removed from a <p>",
         {el("p", "", {{"id", "p"}}, {txt("text "), el("span", "f", {{"id", "f"}, {"style", "float:right;width:20px;height:20px"}}), txt(" more")})}, "p",
         [](auto doc, auto parent, auto& kids, auto& removed) {
             kids[0].kids.erase(kids[0].kids.begin() + 1);
             removed.push_back(byId(parent, "f"));
             return doc->remove_subtree(removed.back());
         },
         0, 1},
        {"a fixed box appended", {el("div", "", {{"id", "w"}}, {el("p", "w")})}, "w",
         [](auto doc, auto parent, auto& kids, auto&) {
             const Spec f = el("div", "fx", {{"style", "position:fixed;left:0;top:0;width:10px;height:10px;background:#ccf"}});
             kids[0].kids.push_back(f);
             return doc->insert_subtree(parent, parent->children().size(), build(doc, f));
         },
         1, 0},
        {"a positioned box with a z-index holding a positioned child inserted",
         {el("div", "", {{"id", "r"}, {"style", "position:relative;height:40px"}}, {el("p", "x")})}, "r",
         [](auto doc, auto parent, auto& kids, auto&) {
             const Spec box = el("div", "", {{"style", "position:absolute;z-index:2;left:2px;top:2px"}},
                                 {el("span", "in", {{"style", "position:relative;top:1px"}})});
             kids[0].kids.push_back(box);
             return doc->insert_subtree(parent, parent->children().size(), build(doc, box));
         },
         1, 0},
        {"an absolutely positioned box under a contain:size block (a relayout boundary), its containing block above",
         {el("div", "", {{"id", "r"}, {"style", "position:relative"}},
             {el("div", "", {{"id", "c"}, {"style", "contain:size;display:flow-root;width:100px;height:40px"}}, {el("p", "x")})})},
         "c",
         [](auto doc, auto parent, auto& kids, auto&) {
             const Spec box = el("div", "", {{"style", "position:absolute;left:110px;top:0;width:4px;height:4px;background:#c00"}});
             kids[0].kids[0].kids.push_back(box);
             return doc->insert_subtree(parent, parent->children().size(), build(doc, box));
         },
         1, 0},
        // Laid out because the refetched positioned lists mark its ancestors out of flow (m_out_of_flow), which no
        // relayout boundary or layout cache skips: its first layout is the flow pass's, at its static position.
        {"an auto-sized absolutely positioned box at its static position under a contain:size block, its containing block above",
         {el("div", "", {{"id", "r"}, {"style", "position:relative"}},
             {el("div", "", {{"id", "c"}, {"style", "contain:size;display:flow-root;width:100px;height:40px"}}, {el("p", "x")})})},
         "c",
         [](auto doc, auto parent, auto& kids, auto&) {
             const Spec box = el("div", "auto sized words", {{"style", "position:absolute;background:#c00"}});
             kids[0].kids[0].kids.push_back(box);
             return doc->insert_subtree(parent, parent->children().size(), build(doc, box));
         },
         1, 0},
        {"an absolutely positioned box removed beside a sibling's insertion",
         {el("div", "", {{"id", "r"}, {"style", "position:relative;height:60px"}}, {el("p", "a"), el("div", "", {{"id", "b"}, {"style", bit}})})}, "r",
         [](auto doc, auto parent, auto& kids, auto& removed) {
             kids[0].kids.erase(kids[0].kids.begin() + 1);
             kids[0].kids.insert(kids[0].kids.begin(), el("p", "new"));
             removed.push_back(byId(parent, "b"));
             const bool gone = doc->remove_subtree(removed.back());
             return doc->insert_subtree(parent, 0, build(doc, el("p", "new"))) && gone;
         },
         1, 1},
    };
    linksAlone(cases);
}

// Edits 97, 117: a change under what renders nothing (a display:none panel) in a document with an <svg> replaces nothing
// when no id reaches it, as in a document without one: the svg painter draws only SVG-named elements, and by reference
// only through an id. One under an SVG-named element bearing an id (a <text id=s> in HTML), or bringing or taking an
// element bearing an id, is seeded as before, a <use> being able to draw it or to resolve the id otherwise.
static void testChangesInWhatRendersNothing() {
    struct Case {
        const char* name;
        Spec hidden; // the display:none panel's content
        std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)> patch;
        bool replaces;
        const char* panel = "display:none"; // the panel's style
    };
    const auto page = [](const Spec& hidden, const char* panel) {
        return std::vector<Spec>{el("svg", "", {{"width", "10"}, {"height", "10"}}, {el("circle", "", {{"id", "dot"}, {"cx", "5"}, {"cy", "5"}, {"r", "4"}})}),
                                 el("p", "visible"), el("div", "", {{"id", "h"}, {"style", panel}}, {hidden})};
    };
    // Edit 117: five id-less stars (01-order-status's rate panel).
    std::vector<Spec> points;
    for (int n = 0; n < 5; n++) points.push_back(el("polygon", "", {{"points", "5,0 6,4 10,4 7,6 8,10 5,7 2,10 3,6 0,4 4,4"}}));
    const Spec stars = el("svg", "", {{"width", "50"}, {"height", "10"}}, points);
    const Spec icon = el("svg", "", {{"width", "10"}, {"height", "10"}}, {el("circle", "", {{"r", "3"}})});
    const auto replaceFirstText = [](auto doc, auto body, auto& kids) {
        kids[2].kids[0].text = "new";
        const element::ptr s = byId(body, "h")->children().front();
        std::vector<element::ptr> pieces;
        return doc->replace_text(s, 0, s->children().size(), "new", pieces);
    };
    std::vector<Case> cases = {
        {"a hidden span's text replaced", el("span", "old words", {{"id", "s"}}),
         [](auto doc, auto body, auto& kids) {
             kids[2].kids[0].text = "new";
             const element::ptr s = byId(body, "s");
             std::vector<element::ptr> pieces;
             return doc->replace_text(s, 0, s->children().size(), "new", pieces);
         },
         false},
        {"a <b> appended to a hidden span", el("span", "old words", {{"id", "s"}}),
         [](auto doc, auto body, auto& kids) {
             kids[2].kids[0].kids.push_back(el("b", "x"));
             const element::ptr s = byId(body, "s");
             return doc->insert_subtree(s, s->children().size(), build(doc, el("b", "x")));
         },
         false},
        {"a hidden span removed", el("span", "old words"),
         [](auto doc, auto body, auto& kids) {
             kids[2].kids.clear();
             return doc->remove_subtree(byId(body, "h")->children().front());
         },
         false},
        // A <use> or a url(#…) paint resolves an id to the first element bearing it: an element with an id inserted or
        // removed can change what they draw though it is drawn by nothing (here the svg's <circle id=dot>).
        {"a <span id=dot> inserted into the hidden panel, before the svg's circle", el("span", "old words"),
         [](auto doc, auto body, auto& kids) {
             kids[2].kids.push_back(el("span", "", {{"id", "dot"}}));
             const element::ptr h = byId(body, "h");
             return doc->insert_subtree(h, h->children().size(), build(doc, el("span", "", {{"id", "dot"}})));
         },
         true},
        {"a <span id=dot> removed from the hidden panel", el("span", "", {{"id", "dot"}}),
         [](auto doc, auto body, auto& kids) {
             kids[2].kids.clear();
             return doc->remove_subtree(byId(body, "h")->children().front());
         },
         true},
        {"an <svg> inserted into the hidden panel (its content can be drawn by reference)", el("span", "old words", {{"id", "s"}}),
         [](auto doc, auto body, auto& kids) {
             const Spec svg = el("svg", "", {{"width", "10"}, {"height", "10"}}, {el("circle", "", {{"id", "dot"}, {"r", "3"}})});
             kids[2].kids.push_back(svg);
             const element::ptr h = byId(body, "h");
             return doc->insert_subtree(h, h->children().size(), build(doc, svg));
         },
         true},
        {"a hidden <svg> removed", el("svg", "", {{"id", "s"}, {"width", "10"}, {"height", "10"}}, {el("circle", "", {{"r", "3"}})}),
         [](auto doc, auto body, auto& kids) {
             kids[2].kids.clear();
             return doc->remove_subtree(byId(body, "s"));
         },
         true},
        {"a hidden <text>'s text replaced (a <use> can draw it)", el("text", "old words", {{"id", "s"}}),
         [](auto doc, auto body, auto& kids) {
             kids[2].kids[0].text = "new";
             const element::ptr s = byId(body, "s");
             std::vector<element::ptr> pieces;
             return doc->replace_text(s, 0, s->children().size(), "new", pieces);
         },
         true},
        // Edit 117: an <svg> reaches what renders nothing only through an id: SVG-named content without one, under no
        // SVG-named element bearing one, is drawn by nothing.
        {"an id-less <svg> of five stars inserted into the hidden panel", el("span", "old words"),
         [&](auto doc, auto body, auto& kids) {
             kids[2].kids.push_back(stars);
             const element::ptr h = byId(body, "h");
             return doc->insert_subtree(h, h->children().size(), build(doc, stars));
         },
         false},
        {"an id-less <svg> removed from the hidden panel", icon,
         [](auto doc, auto body, auto& kids) {
             kids[2].kids.clear();
             return doc->remove_subtree(byId(body, "h")->children().front());
         },
         false},
        {"an id-less <svg> moved within the hidden panel", el("span", "", {{"id", "m"}}, {el("b", "a"), icon}),
         [](auto doc, auto body, auto& kids) {
             std::swap(kids[2].kids[0].kids[0], kids[2].kids[0].kids[1]);
             const element::ptr m = byId(body, "m");
             std::vector<element::ptr> moved;
             return doc->move_children(m, {m->children().back(), m->children().front()}, &moved);
         },
         false},
        {"an id-less <svg> inserted under an id-less <g> in the hidden panel", el("g"),
         [&](auto doc, auto body, auto& kids) {
             kids[2].kids[0].kids.push_back(icon);
             const element::ptr g = byId(body, "h")->children().front();
             return doc->insert_subtree(g, g->children().size(), build(doc, icon));
         },
         false},
        {"an id-less <text>'s text replaced in the hidden panel", el("text", "old words"), replaceFirstText, false},
        {"an id-less <text> hidden itself, its text replaced", el("text", "old words", {{"style", "display:none"}}),
         replaceFirstText, false, ""},
        {"an id-less <circle> inserted under an <a id=x> (a <use> can draw it as a group)", el("a", "", {{"id", "x"}}),
         [](auto doc, auto body, auto& kids) {
             const Spec circle = el("circle", "", {{"r", "3"}});
             kids[2].kids[0].kids.push_back(circle);
             const element::ptr x = byId(body, "x");
             return doc->insert_subtree(x, x->children().size(), build(doc, circle));
         },
         true},
        {"an id taken off a hidden <span id=dot> that the session then removes", el("span", "x", {{"id", "dot"}}),
         [](auto doc, auto body, auto& kids) {
             kids[2].kids.clear();
             const element::ptr dot = byId(body, "h")->children().front(); // the svg's circle is the first #dot
             const bool taken = doc->set_element_attribute(dot, "id", nullptr);
             return doc->remove_subtree(dot) && taken;
         },
         true},
        {"an id-less <path> inserted under an HTML-parsed <symbol id=s> (a <use> can draw it)", el("symbol", "", {{"id", "s"}}),
         [](auto doc, auto body, auto& kids) {
             const Spec path = el("path", "", {{"d", "M0 0L8 8"}});
             kids[2].kids[0].kids.push_back(path);
             const element::ptr s = byId(body, "s");
             return doc->insert_subtree(s, s->children().size(), build(doc, path));
         },
         true},
    };
    for (Case& k : cases) {
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> kids = page(k.hidden, k.panel);
        auto doc = structureDocument(c, "", kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        CHECK(k.patch(doc, body, kids));
        structureMatchesFresh(c, doc, "", kids, k.name);
        const bool replaced = !observer.replaced.empty();
        if (replaced != k.replaces)
            std::printf("  %s: %s (%s)\n", k.name, replaced ? "replaced" : "nothing replaced", doc->rebuild_reason().c_str());
        CHECK(replaced == k.replaces);
        CHECK(k.replaces || doc->rebuild_reason().empty());
        doc->set_render_observer(nullptr);
    }
}

// Edit 117: a change under a display:none ancestor (as the commit styled it), in a document that has had an <svg>,
// reaches a painter only through an id. Each case's outcome: "" (nothing replaced, linked or unlinked, every live item
// kept, no reason, the restyle told), "linked" (relinked by its parent, edit 92) or the reason its seed replaces a
// visible boundary under; each equal to a fresh build, painted output included.
struct HiddenCase {
    const char* name;
    const char* sheet;
    std::vector<Spec> kids;
    std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)> patch;
    const char* outcome;
};

static void hiddenCasesHold(std::vector<HiddenCase>& cases) {
    for (HiddenCase& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, k.sheet, k.kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        std::map<const element*, std::shared_ptr<litehtml::render_item>> before;
        std::vector<element::ptr> stack{body};
        while (!stack.empty()) {
            const element::ptr at = stack.back();
            stack.pop_back();
            if (auto item = doc->live_item(*at)) before[at.get()] = item;
            for (const auto& child : at->children()) stack.push_back(child);
        }
        CHECK(k.patch(doc, body, k.kids));
        structureMatchesFresh(c, doc, k.sheet, k.kids, k.name);
        bool kept = true;
        for (const auto& [at, item] : before)
            if (doc->live_item(*at) != item) kept = false;
        const bool linked = !observer.linked.empty() || !observer.unlinked.empty();
        std::string outcome = !observer.replaced.empty() ? doc->rebuild_reason() : linked ? "linked" : "";
        if (outcome.empty() && (!kept || !doc->rebuild_reason().empty() || observer.restyled.empty()))
            outcome = std::string("items ") + (kept ? "kept" : "made again") + ", " +
                      std::to_string(observer.restyled.size()) + " told (" + doc->rebuild_reason() + ")";
        if (outcome != k.outcome)
            std::printf("  %s: \"%s\" (%zu replaced, %zu linked, %zu unlinked), want \"%s\"\n", k.name, outcome.c_str(),
                        observer.replaced.size(), observer.linked.size(), observer.unlinked.size(), k.outcome);
        CHECK(outcome == k.outcome);
        doc->set_render_observer(nullptr);
    }
}

// A visible <svg> (the document has had one), its <circle id=dot> drawn again by a <use>.
static Spec drawnDot() {
    return el("svg", "", {{"width", "20"}, {"height", "10"}},
              {el("circle", "", {{"id", "dot"}, {"cx", "5"}, {"cy", "5"}, {"r", "4"}, {"fill", "#c00"}}),
               el("use", "", {{"href", "#dot"}, {"x", "10"}})});
}

// The hidden panel div#h{display:none} holding `hidden`, first (an id in it is the first bearer in tree order), then a
// paragraph and the visible svg.
static std::vector<Spec> hiddenPage(std::vector<Spec> hidden) {
    return {el("div", "", {{"id", "h"}, {"style", "display:none"}}, std::move(hidden)), el("p", "visible"), drawnDot()};
}

// `id`'s `name` attribute set (null: removed), its spec's too.
static auto setAttr(const char* id, const char* name, const char* value) {
    return [=](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
        Spec* spec = specOf(kids, id);
        if (value) spec->attrs[name] = value;
        else spec->attrs.erase(name);
        return doc->set_element_attribute(byId(body, id), name, value);
    };
}

// Each patch in order.
static auto inTurn(std::vector<std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)>> patches) {
    return [=](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
        bool taken = true;
        for (const auto& patch : patches) taken = patch(doc, body, kids) && taken;
        return taken;
    };
}

static void testHiddenRestylesReplaceNothing() {
    std::vector<Spec> ten;
    std::vector<std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)>> shown;
    static const char* ids[] = {"l0", "l1", "l2", "l3", "l4", "l5", "l6", "l7", "l8", "l9"};
    for (const char* id : ids) {
        ten.push_back(el("span", "x", {{"id", id}, {"style", "display:none"}}));
        shown.push_back(setAttr(id, "style", nullptr));
    }
    // The panel's id-less <svg> icon, by its holder's id (it has none of its own).
    const auto icon = [](const char* style) {
        litehtml::string_map attrs{{"width", "8"}, {"height", "8"}};
        if (style) attrs["style"] = style;
        return el("svg", "", attrs, {el("path", "", {{"d", "M0 0L8 8"}, {"stroke", "#000"}})});
    };
    const auto iconStyled = [](const char* style) {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
            Spec& spec = specOf(kids, "icons")->kids[0];
            if (style) spec.attrs["style"] = style;
            else spec.attrs.erase("style");
            return doc->set_element_attribute(byId(body, "icons")->children().front(), "style", style);
        };
    };
    std::vector<HiddenCase> cases = {
        {"02-ana-bare: a badge shown in a <b> in the panel", "",
         hiddenPage({el("b", "", {}, {txt("gate "), el("span", "3", {{"id", "badge"}, {"style", "display:none"}})})}),
         setAttr("badge", "style", nullptr), ""},
        {"01-bot-bare: a live marker shown in a <span> in the panel", "",
         hiddenPage({el("span", "", {}, {el("span", "*", {{"id", "live"}, {"style", "display:none"}}), txt(" log")})}),
         setAttr("live", "style", nullptr), ""},
        {"06-music-player: a theme class whose rule declares color-scheme on <i>s in the panel", ".dark i{color-scheme:dark}",
         {el("div", "", {{"id", "t"}}, hiddenPage({el("div", "", {{"id", "list"}}, {el("i", "a"), el("i", "b"), el("i", "c")})}))},
         setAttr("t", "class", "dark"), ""},
        {"04-shop-bare: a checkout button shown in the panel", "",
         hiddenPage({el("div", "", {}, {el("button", "Pay", {{"id", "checkout"}, {"style", "display:none"}})})}),
         setAttr("checkout", "style", nullptr), ""},
        {"an id-less <svg> icon shown in the panel", "",
         hiddenPage({el("span", "", {{"id", "icons"}}, {icon("display:none")})}), iconStyled(nullptr), ""},
        {"an id-less <svg> icon hidden in the panel", "",
         hiddenPage({el("span", "", {{"id", "icons"}}, {icon(nullptr)})}), iconStyled("display:none"), ""},
        {"a box change two levels down in the panel", "",
         hiddenPage({el("div", "", {}, {el("div", "", {}, {el("span", "x", {{"id", "deep"}, {"style", "display:none"}})})})}),
         setAttr("deep", "style", "display:block"), ""},
        {"ten siblings in the panel shown in one session", "", hiddenPage({el("div", "", {{"id", "list"}}, ten)}),
         inTurn(shown), ""},
    };
    hiddenCasesHold(cases);
}

static void testHiddenRestylesReachedByAnIdAreSeeded() {
    // The panel's first span, by the panel (it has no id of its own yet).
    const auto firstGivenId = [](const char* panel, const char* id) {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
            specOf(kids, panel)->kids[0].attrs["id"] = id;
            return doc->set_element_attribute(byId(body, panel)->children().front(), "id", id);
        };
    };
    // A gradient a visible rect fills with, an SVG-named id-bearer below its hidden holder.
    const Spec gradient = el("svg", "", {{"width", "0"}, {"height", "0"}},
                             {el("linearGradient", "", {{"id", "g"}},
                                 {el("stop", "", {{"offset", "0"}, {"stop-color", "#c00"}}),
                                  el("stop", "", {{"offset", "1"}, {"stop-color", "#00c"}})})});
    const Spec filled = el("svg", "", {{"width", "20"}, {"height", "10"}},
                           {el("rect", "", {{"width", "20"}, {"height", "10"}, {"fill", "url(#g)"}})});
    std::vector<HiddenCase> cases = {
        {"a <span> in the panel given id=dot (the <use> draws it, not the circle)", "", hiddenPage({el("span", "x")}),
         firstGivenId("h", "dot"), "attribute: id"},
        {"a <span id=dot> in the panel losing its id (the <use> draws the circle again)", "",
         hiddenPage({el("span", "x", {{"id", "dot"}})}), setAttr("dot", "id", nullptr), "attribute: id"},
        {"a <span id=dot> in the panel renamed", "", hiddenPage({el("span", "x", {{"id", "dot"}})}),
         setAttr("dot", "id", "dash"), "attribute: id"},
        {"the same id in two panels", "",
         {el("div", "", {{"id", "h"}, {"style", "display:none"}}, {el("span", "x")}),
          el("div", "", {{"id", "h2"}, {"style", "display:none"}}, {el("span", "y", {{"id", "dot"}})}), el("p", "visible"),
          drawnDot()},
         firstGivenId("h", "dot"), "attribute: id"},
        {"a hidden holder of a <linearGradient id=g> a visible rect fills with, made a block", "",
         hiddenPage({el("span", "", {{"id", "k"}, {"style", "color:#c00"}}, {gradient}), filled}),
         setAttr("k", "style", "display:block;color:#00c"), "property: display"},
        // An <a> is a group the svg painter draws, its SVG-named children with it (el_svg.cpp).
        {"a circle under an <a id=x> a visible <use> draws, shown", "",
         {el("div", "", {{"id", "h"}, {"style", "display:none"}},
             {el("a", "", {{"id", "x"}},
                 {el("circle", "", {{"cx", "5"}, {"cy", "5"}, {"r", "4"}, {"fill", "#c00"}, {"style", "display:none"}})})}),
          el("p", "visible"), el("svg", "", {{"width", "20"}, {"height", "10"}}, {el("use", "", {{"href", "#x"}, {"x", "10"}})})},
         [](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
             specOf(kids, "x")->kids[0].attrs.erase("style");
             return doc->set_element_attribute(byId(body, "x")->children().front(), "style", nullptr);
         },
         "property: display"},
        {"an <a id=x> a visible <use> draws, hidden", "",
         {el("div", "", {{"id", "h"}, {"style", "display:none"}},
             {el("a", "", {{"id", "x"}}, {el("circle", "", {{"cx", "5"}, {"cy", "5"}, {"r", "4"}, {"fill", "#c00"}})})}),
          el("p", "visible"), el("svg", "", {{"width", "20"}, {"height", "10"}}, {el("use", "", {{"href", "#x"}, {"x", "10"}})})},
         setAttr("x", "style", "display:none"), "element: a"},
        {"an <svg id=s> in the panel shown", "",
         hiddenPage({el("svg", "", {{"id", "s"}, {"width", "8"}, {"height", "8"}, {"style", "display:none"}},
                        {el("circle", "", {{"r", "3"}})})}),
         setAttr("s", "style", nullptr), "property: display"},
        {"a seed dropped and one kept by its id in one session", "",
         hiddenPage({el("span", "3", {{"id", "badge"}, {"style", "display:none"}}), el("span", "x", {{"id", "s"}})}),
         inTurn({setAttr("badge", "style", nullptr), setAttr("s", "id", "dot")}), "attribute: id"},
        {"the panel shown in the session that shows a badge in it", "",
         hiddenPage({el("span", "3", {{"id", "badge"}, {"style", "display:none"}})}),
         inTurn({setAttr("badge", "style", nullptr), setAttr("h", "style", nullptr)}), "linked"},
        {"the panel hidden in the session that shows a badge in it", "",
         {el("div", "", {{"id", "h"}}, {el("span", "3", {{"id", "badge"}, {"style", "display:none"}})}), el("p", "visible"),
          drawnDot()},
         inTurn({setAttr("badge", "style", nullptr), setAttr("h", "style", "display:none")}), "linked"},
        {"the panel hidden by a wrapper's class in the session that shows a badge in it", ".off #h{display:none}",
         {el("div", "", {{"id", "w"}},
             {el("div", "", {{"id", "h"}}, {el("span", "3", {{"id", "badge"}, {"style", "display:none"}})}), el("p", "visible"),
              drawnDot()})},
         inTurn({setAttr("badge", "style", nullptr), setAttr("w", "class", "off")}), "linked"},
        {"a badge shown in a visibility:hidden panel (it renders)", "",
         {el("div", "", {{"id", "h"}, {"style", "visibility:hidden"}},
             {el("b", "", {}, {txt("gate "), el("span", "3", {{"id", "badge"}, {"style", "display:none"}})})}),
          el("p", "visible"), drawnDot()},
         setAttr("badge", "style", nullptr), "linked"},
    };
    hiddenCasesHold(cases);
}

// Edit 117: the commit's reach tests keep their answers, so 1,000 sibling seeds in one hidden panel, and a chain of
// nested hidden seeds 256 deep (every element in it a seed, as many as in one 64 deep), plan in steps linear in what
// they hold.
static void testHiddenRestyleChecksAreLinear() {
    const auto siblings = [](int count) {
        std::vector<Spec> spans;
        for (int n = 0; n < count; n++) spans.push_back(el("span", "s", {{"style", "display:none"}}));
        std::vector<Spec> kids = hiddenPage({el("div", "", {{"id", "list"}}, spans)});
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", kids, body);
        const uint64_t walked = doc->replacement_steps();
        for (const auto& span : byId(body, "list")->children()) CHECK(doc->set_element_attribute(span, "style", nullptr));
        doc->commit_patch();
        CHECK(doc->rebuild_reason().empty());
        return doc->replacement_steps() - walked;
    };
    const uint64_t thousand = siblings(1000), twice = siblings(2000);
    std::printf("  replacement steps for 1000 and 2000 hidden seeds: %llu, %llu\n", (unsigned long long)thousand,
                (unsigned long long)twice);
    CHECK(twice <= thousand * 22 / 10);
    const auto nested = [](int depth, int width) {
        Spec inner = el("span", "x", {{"class", "n"}});
        for (int d = 1; d < depth; d++) {
            std::vector<Spec> kids;
            for (int n = 0; n < width; n++) kids.push_back(el("i", "w"));
            kids.push_back(inner);
            inner = el("span", "", {{"class", "n"}}, kids);
        }
        std::vector<Spec> kids = hiddenPage({inner});
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", kids, body);
        // Each element given a refused property in tree order (a descendant rule would cost the selector budget depth
        // steps an element, and the replay past it restyles the document as a build's).
        std::vector<element::ptr> chain, pending{byId(body, "h")->children().front()};
        while (!pending.empty()) {
            const element::ptr at = pending.back();
            pending.pop_back();
            if (!at->is_text()) chain.push_back(at);
            for (auto it = at->children().rbegin(); it != at->children().rend(); ++it) pending.push_back(*it);
        }
        const uint64_t walked = doc->replacement_steps();
        for (const auto& at : chain) CHECK(doc->set_element_attribute(at, "style", "color-scheme:dark"));
        doc->commit_patch();
        if (!doc->rebuild_reason().empty()) std::printf("  %d deep: %s\n", depth, doc->rebuild_reason().c_str());
        CHECK(doc->rebuild_reason().empty());
        return doc->replacement_steps() - walked;
    };
    const uint64_t shallow = nested(64, 300), deep = nested(256, 75);
    std::printf("  replacement steps for nested hidden seeds, 64 and 256 deep: %llu, %llu\n", (unsigned long long)shallow,
                (unsigned long long)deep);
    CHECK(deep <= shallow * 3 / 2);
}

// Edit 95's edges, each equal to a fresh build and linked ("") or refused by its reason: an inline-level box holding a
// block put where an inline's split reaches it (a fresh build splits the inline, render_item::split_inlines; the
// boundary is above the inline, edit 74), a closed <details> (its content not made), and a space a change leaves first
// on a line (skipped by line_box::add_item, with a fresh one's place).
static void testInlineEdgesMatchAFreshBuild() {
    struct Case {
        const char* name;
        const char* sheet;
        std::vector<Spec> kids;
        std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)> patch;
        const char* reason;
    };
    const Spec blockInInlineBlock = el("span", "", {{"style", "display:inline-block"}}, {el("div", "x")});
    std::vector<Case> cases = {
        {"an inline-block holding a <div> into a <span>", "", {el("p", "", {{"id", "p"}}, {txt("t "), el("span", "a", {{"id", "s"}})})},
         [&](auto doc, auto body, auto& kids) {
             kids[0].kids[1].kids.push_back(blockInInlineBlock);
             auto s = byId(body, "s");
             return doc->insert_subtree(s, s->children().size(), build(doc, blockInInlineBlock));
         },
         "structure: insert: an inline holding blocks"},
        {"an inline-table holding a <div> into a <span>", "", {el("p", "", {{"id", "p"}}, {txt("t "), el("span", "a", {{"id", "s"}})})},
         [](auto doc, auto body, auto& kids) {
             const Spec table = el("span", "", {{"style", "display:inline-table"}},
                                   {el("span", "", {{"style", "display:table-cell"}}, {el("div", "x")})});
             kids[0].kids[1].kids.push_back(table);
             auto s = byId(body, "s");
             return doc->insert_subtree(s, s->children().size(), build(doc, table));
         },
         "structure: insert: an inline holding blocks"},
        {"an inline-table of rows into a <span> (its parts are a table's)", "",
         {el("p", "", {{"id", "p"}}, {txt("t "), el("span", "a", {{"id", "s"}})})},
         [](auto doc, auto body, auto& kids) {
             const Spec table = el("span", "", {{"style", "display:inline-table"}},
                                   {el("span", "", {{"style", "display:table-row"}}, {el("span", "c", {{"style", "display:table-cell"}})})});
             kids[0].kids[1].kids.push_back(table);
             auto s = byId(body, "s");
             return doc->insert_subtree(s, s->children().size(), build(doc, table));
         },
         ""},
        {"a row inside a <b> inside an inline-table into a <span>", "",
         {el("p", "", {{"id", "p"}}, {txt("t "), el("span", "a", {{"id", "s"}})})},
         [](auto doc, auto body, auto& kids) {
             const Spec table = el("span", "", {{"style", "display:inline-table"}},
                                   {el("b", "", {}, {el("span", "c", {{"style", "display:table-row"}})})});
             kids[0].kids[1].kids.push_back(table);
             auto s = byId(body, "s");
             return doc->insert_subtree(s, s->children().size(), build(doc, table));
         },
         "structure: insert: an inline holding blocks"},
        {"an inline-block holding a <div> into an inline-block inside a <span>", "",
         {el("p", "", {{"id", "p"}}, {txt("t "), el("span", "", {}, {el("span", "a", {{"id", "ib"}, {"style", "display:inline-block"}})})})},
         [&](auto doc, auto body, auto& kids) {
             kids[0].kids[1].kids[0].kids.push_back(blockInInlineBlock);
             auto ib = byId(body, "ib");
             return doc->insert_subtree(ib, ib->children().size(), build(doc, blockInInlineBlock));
         },
         "structure: insert: an inline holding blocks"},
        {"a table row into an inline-block inside a <span> (wrapped in an anonymous table)", "",
         {el("p", "", {{"id", "p"}}, {txt("t "), el("span", "", {}, {el("span", "a", {{"id", "ib"}, {"style", "display:inline-block"}})})})},
         [](auto doc, auto body, auto& kids) {
             const Spec row = el("tr", "", {}, {el("td", "c")});
             kids[0].kids[1].kids[0].kids.push_back(row);
             auto ib = byId(body, "ib");
             return doc->insert_subtree(ib, ib->children().size(), build(doc, row));
         },
         "structure: insert: a table part outside a table"},
        {"a <div> into an inline-block inside a <span>", "",
         {el("p", "", {{"id", "p"}}, {txt("t "), el("span", "", {}, {el("span", "a", {{"id", "ib"}, {"style", "display:inline-block"}})})})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids[1].kids[0].kids.push_back(el("div", "x"));
             auto ib = byId(body, "ib");
             return doc->insert_subtree(ib, ib->children().size(), build(doc, el("div", "x")));
         },
         "structure: insert: an inline holding blocks"},
        {"a text into a closed <details>", "", {el("details", "", {{"id", "d"}})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids.push_back(txt("hello world"));
             return insertText(doc, byId(body, "d"), 0, "hello world");
         },
         "structure: insert: in a closed details"},
        {"a text beside a closed <details>' inline summary", "summary{display:inline}", {el("details", "", {{"id", "d"}}, {el("summary", "s")})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids.push_back(txt("hidden"));
             auto d = byId(body, "d");
             return insertText(doc, d, d->children().size(), "hidden");
         },
         "structure: insert: in a closed details"},
        {"the element before a space removed", "", {el("div", "", {{"id", "d"}}, {el("i", "b", {{"id", "i"}}), txt(" c")})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids.erase(kids[0].kids.begin());
             return doc->remove_subtree(byId(body, "i"));
         },
         ""},
        {"a text and an element before a space removed", "", {el("div", "", {{"id", "d"}}, {txt("a"), el("i", "b", {{"id", "i"}}), txt(" c")})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids.erase(kids[0].kids.begin(), kids[0].kids.begin() + 2);
             auto d = byId(body, "d");
             const bool taken = doc->remove_subtree(d->children().front());
             return doc->remove_subtree(byId(body, "i")) && taken;
         },
         ""},
        {"a word inserted that wraps a space to a line's start", "", {el("div", "", {{"id", "d"}, {"style", "width:60px"}}, {txt("aaa bbb ccc")})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids.insert(kids[0].kids.begin(), el("b", "zzzz"));
             return doc->insert_subtree(byId(body, "d"), 0, build(doc, el("b", "zzzz")));
         },
         ""},
    };
    for (Case& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, k.sheet, k.kids, body);
        CHECK(k.patch(doc, body, k.kids));
        doc->commit_patch();
        if (doc->rebuild_reason() != k.reason)
            std::printf("  %s: reason \"%s\", want \"%s\"\n", k.name, doc->rebuild_reason().c_str(), k.reason);
        CHECK(doc->rebuild_reason() == k.reason);
        structureMatchesFresh(c, doc, k.sheet, k.kids, k.name);
    }
}

// Edit 89: what is not linked yet is replaced as before (edit 74), under a reason naming the case.
static void testStructureRefusalsNameTheirCase() {
    struct Case {
        const char* name;
        std::vector<Spec> kids;
        std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)> patch;
        const char* reason;
        const char* boundary;
    };
    // Each (id, style) of `styles` set, the specs' too.
    const auto styled = [](std::vector<std::pair<const char*, const char*>> styles) {
        return [=](auto doc, auto body, auto& kids) {
            bool taken = true;
            for (const auto& [id, style] : styles) {
                specOf(kids, id)->attrs["style"] = style;
                taken = doc->set_element_attribute(byId(body, id), "style", style) && taken;
            }
            return taken;
        };
    };
    // `made` appended to `id`'s children, the spec's too.
    const auto appended = [](const char* id, Spec made) {
        return [=](auto doc, auto body, auto& kids) {
            specOf(kids, id)->kids.push_back(made);
            const element::ptr parent = byId(body, id);
            return doc->insert_subtree(parent, parent->children().size(), build(doc, made));
        };
    };
    // A float under a <span>, holding a span (x); and an image beside it in the <span>.
    const auto floated = [](bool image) {
        std::vector<Spec> outer = {txt("b "), el("span", "", {{"id", "f"}, {"style", "float:left;width:12px;height:12px"}},
                                                 {el("span", "t", {{"id", "x"}})}),
                                   txt(" c")};
        if (image) outer.push_back(el("img", "", {{"id", "m"}, {"src", "data:a"}}));
        return std::vector<Spec>{el("p", "", {{"id", "q"}}, {txt("a "), el("span", "", {}, outer)})};
    };
    // An inline-flex inside a <b> (an inline whose split steps into it), holding a hidden span (x).
    const std::vector<Spec> inlineFlex = {
        el("p", "", {{"id", "q"}},
           {txt("a "), el("b", "", {},
                          {el("span", "", {{"id", "c"}, {"style", "display:inline-flex"}},
                              {el("span", "x y", {{"id", "x"}, {"style", "display:none"}})}),
                           txt(" c")})})};
    std::vector<Case> cases = {
        // Edit 116: split_inlines steps into a float and into an inline-flex, so what comes to hold a block box there
        // splits the inline above: the float is no boundary, a flex item made there is no link (its items are
        // blockified); the paragraph is made again.
        {"a block made in a float under a <span>", floated(false), styled({{"x", "display:block"}}), "property: display",
         "q"},
        {"an absolute box made in a float under a <span>", floated(false), styled({{"x", "position:absolute"}}),
         "property: position", "q"},
        {"a block made in a float under a <span>, an image beside made relative", floated(true),
         styled({{"x", "display:block"}, {"m", "position:relative"}}), "property: display", "q"},
        {"a flex item shown in an inline-flex inside a <b>", inlineFlex, styled({{"x", "display:inline-block;padding:2px"}}),
         "property: display", "q"},
        {"a span into an inline-flex inside a <b>", inlineFlex, appended("c", el("span", "n")),
         "structure: insert: an inline holding blocks", "q"},
        // (A floated flex container already holding a flex item is split from the start: several render items.)
        {"a span into an empty floated flex container inside a <span>",
         {el("p", "", {{"id", "q"}},
             {txt("a "), el("span", "", {}, {txt("b "), el("span", "", {{"id", "c"}, {"style", "display:flex;float:left"}})})})},
         appended("c", el("span", "n")), "structure: insert: an inline holding blocks", "q"},
        {"a row holding a block into an inline-table inside a <b>",
         {el("p", "", {{"id", "q"}},
             {txt("a "), el("b", "", {},
                            {el("span", "", {{"style", "display:inline-table"}},
                                {el("span", "", {{"id", "g"}, {"style", "display:table-row-group"}},
                                    {el("span", "", {{"style", "display:table-row"}},
                                        {el("span", "c", {{"style", "display:table-cell"}})})})}),
                             txt(" d")})})},
         appended("g", el("span", "", {{"style", "display:table-row"}},
                          {el("span", "", {{"style", "display:table-cell"}}, {el("div", "x")})})),
         "structure: insert: an inline holding blocks", "q"},
        // Edit 95: an inline context's child links unless the change makes it another item or splits an inline.
        {"a <span> holding a <div> into a <p>", {el("p", "one", {{"id", "p"}})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids.push_back(el("span", "", {}, {el("div", "x")}));
             auto p = byId(body, "p");
             return doc->insert_subtree(p, p->children().size(), build(doc, el("span", "", {}, {el("div", "x")})));
         },
         "structure: insert: an inline holding blocks", "p"},
        {"a <div> into a <span> inside a <p>", {el("p", "", {{"id", "p"}}, {el("span", "s", {{"id", "s"}})})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids[0].kids.push_back(el("div", "x"));
             auto span = byId(body, "s");
             return doc->insert_subtree(span, span->children().size(), build(doc, el("div", "x")));
         },
         "structure: insert: an inline holding blocks", "p"},
        {"a <div> into a grid", {el("div", "", {{"id", "g"}, {"style", "display:grid"}}, {el("div", "a")})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids.push_back(el("div", "b"));
             return doc->insert_subtree(byId(body, "g"), 1, build(doc, el("div", "b")));
         },
         "structure: insert: in a grid", "g"},
        {"a <p> into a closed <details>", {el("details", "", {{"id", "s"}}, {el("summary", "s"), el("p", "a")})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids.push_back(el("p", "b"));
             return doc->insert_subtree(byId(body, "s"), byId(body, "s")->children().size(), build(doc, el("p", "b")));
         },
         "structure: insert: in a closed details", "s"},
        {"an <svg> holding a <circle id=c> under display:none beside an svg",
         {el("div", "", {{"id", "w"}}, {el("div", "", {{"id", "h"}, {"style", "display:none"}}, {el("p", "x")})}),
          el("svg", "", {{"width", "10"}, {"height", "10"}})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids[0].kids.push_back(el("svg", "", {}, {el("circle", "", {{"id", "c"}, {"r", "2"}})}));
             return doc->insert_subtree(byId(body, "h"), 1,
                                        build(doc, el("svg", "", {}, {el("circle", "", {{"id", "c"}, {"r", "2"}})})));
         },
         "structure: insert: renders nothing", "w"},
        // Edit 117: an id-less <svg> there is drawn by nothing: nothing is replaced.
        {"an <svg> under display:none beside an svg",
         {el("div", "", {{"id", "w"}}, {el("div", "", {{"id", "h"}, {"style", "display:none"}}, {el("p", "x")})}),
          el("svg", "", {{"width", "10"}, {"height", "10"}})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids[0].kids.push_back(el("svg", "", {}, {el("circle", "", {{"r", "2"}})}));
             return doc->insert_subtree(byId(body, "h"), 1, build(doc, el("svg", "", {}, {el("circle", "", {{"r", "2"}})})));
         },
         "", ""},
        {"a <p> into an inline holding a block",
         {el("div", "", {{"id", "d"}}, {el("span", "", {{"id", "s"}}, {el("div", "x")}), el("p", "y")})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids[0].kids.push_back(el("p", "z"));
             auto span = byId(body, "s");
             return doc->insert_subtree(span, span->children().size(), build(doc, el("p", "z")));
         },
         "structure: insert: several render items", "d"},
        {"a <tr> into a block", {el("div", "", {{"id", "d"}}, {el("p", "a")})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids.push_back(el("tr", "", {}, {el("td", "c")}));
             return doc->insert_subtree(byId(body, "d"), 1, build(doc, el("tr", "", {}, {el("td", "c")})));
         },
         "structure: insert: a table part outside a table", "d"},
        // Edit 112: a block context keeps an anonymous table only while the run it wraps is unchanged.
        {"a <p> between two <tr>s in a block",
         {el("div", "", {{"id", "d"}}, {el("tr", "", {}, {el("td", "c")}), el("tr", "", {}, {el("td", "e")})})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids.insert(kids[0].kids.begin() + 1, el("p", "z"));
             return doc->insert_subtree(byId(body, "d"), 1, build(doc, el("p", "z")));
         },
         "structure: insert: a table part outside a table", "d"},
        {"a <tr> beside a <tr> in a block", {el("div", "", {{"id", "d"}}, {el("p", "a"), el("tr", "", {}, {el("td", "c")})})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids.push_back(el("tr", "", {}, {el("td", "e")}));
             return doc->insert_subtree(byId(body, "d"), 2, build(doc, el("tr", "", {}, {el("td", "e")})));
         },
         "structure: insert: a table part outside a table", "d"},
        {"white space beside a <tr> in a block",
         {el("div", "", {{"id", "d"}}, {el("p", "a"), el("tr", "", {}, {el("td", "c")}), el("p", "b")})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids.insert(kids[0].kids.begin() + 2, txt(" "));
             auto d = byId(body, "d");
             std::vector<element::ptr> pieces;
             doc->make_text_pieces(d, " ", pieces);
             return pieces.size() == 1 && doc->insert_subtree(d, 2, pieces[0]);
         },
         "structure: insert: a table part outside a table", "d"},
        {"a <tr> removed from a block",
         {el("div", "", {{"id", "d"}}, {el("p", "a"), el("tr", "", {{"id", "r"}}, {el("td", "c")}), el("p", "b")})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids.erase(kids[0].kids.begin() + 1);
             return doc->remove_subtree(byId(body, "r"));
         },
         "structure: remove: a table part outside a table", "d"},
        {"a <tr> moved in a block",
         {el("div", "", {{"id", "d"}},
             {el("p", "a", {{"id", "a"}}), el("tr", "", {{"id", "r"}}, {el("td", "c")}), el("p", "b", {{"id", "b"}})})},
         [](auto doc, auto body, auto& kids) {
             std::swap(kids[0].kids[0], kids[0].kids[1]);
             std::vector<element::ptr> moved;
             return doc->move_children(byId(body, "d"), {byId(body, "r"), byId(body, "a"), byId(body, "b")}, &moved);
         },
         "structure: move: a table part outside a table", "d"},
        // Edit 113: a table links its row groups and captions, not a child a fix wraps in an anonymous row group.
        {"a <tbody> displayed as a block into a table",
         {el("table", "", {{"id", "t"}}, {el("tbody", "", {}, {el("tr", "", {}, {el("td", "c")})})})},
         [](auto doc, auto body, auto& kids) {
             const Spec block = el("tbody", "", {{"style", "display:block"}}, {el("tr", "", {}, {el("td", "e")})});
             kids[0].kids.push_back(block);
             return doc->insert_subtree(byId(body, "t"), 1, build(doc, block));
         },
         "structure: insert: in a table", "t"},
        {"a <tbody> displayed as a header group into a table",
         {el("table", "", {{"id", "t"}}, {el("tbody", "", {}, {el("tr", "", {}, {el("td", "c")})})})},
         [](auto doc, auto body, auto& kids) {
             const Spec header = el("tbody", "", {{"style", "display:table-header-group"}}, {el("tr", "", {}, {el("td", "h")})});
             kids[0].kids.insert(kids[0].kids.begin(), header);
             return doc->insert_subtree(byId(body, "t"), 0, build(doc, header));
         },
         "structure: insert: in a table", "t"},
        {"a <tbody> displayed as a footer group into a table",
         {el("table", "", {{"id", "t"}}, {el("tbody", "", {}, {el("tr", "", {}, {el("td", "c")})})})},
         [](auto doc, auto body, auto& kids) {
             const Spec footer = el("tbody", "", {{"style", "display:table-footer-group"}}, {el("tr", "", {}, {el("td", "f")})});
             kids[0].kids.push_back(footer);
             return doc->insert_subtree(byId(body, "t"), 1, build(doc, footer));
         },
         "structure: insert: in a table", "t"},
        {"a <p> beside an inline holding a block",
         {el("div", "", {{"id", "d"}}, {el("span", "", {}, {el("div", "x")}), el("p", "y")})},
         [](auto doc, auto body, auto& kids) {
             kids[0].kids.push_back(el("p", "z"));
             auto d = byId(body, "d");
             return doc->insert_subtree(d, d->children().size(), build(doc, el("p", "z")));
         },
         "structure: insert: an inline holding blocks", "d"},
    };
    for (Case& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", k.kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        CHECK(k.patch(doc, body, k.kids));
        structureMatchesFresh(c, doc, "", k.kids, k.name);
        reasonIs(doc, k.reason, k.name);
        const std::string at = replacedAt(doc, observer);
        if (at != k.boundary) std::printf("  %s: replaced at \"%s\", want \"%s\"\n", k.name, at.c_str(), k.boundary);
        CHECK(at == k.boundary);
        CHECK(observer.linked.empty() && observer.unlinked.empty());
        doc->set_render_observer(nullptr);
    }
}

// Edit 92: a block-level child of a block formatting context whose outer box a restyle changes, or that starts or stops
// rendering, is unlinked and linked alone: the parent and its other children keep their render items, nothing is
// replaced, and the patch equals a fresh build.
// Edit 101: a box made absolute and static again in one session beside an insertion equals a fresh build (its first
// restyle's seed survives, since its final box is its first and no relink takes it, and replaces its own subtree).
static void testABoxPositionedAndStaticAgainBesideAnInsertion() {
    std::vector<Spec> kids = {el("div", "a"), el("div", "b", {{"id", "b"}}), el("div", "c")};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, "", kids, body);
    const element::ptr b = byId(body, "b");
    CHECK(doc->set_element_attribute(b, "style", "position:absolute;top:0"));
    CHECK(doc->set_element_attribute(b, "style", nullptr));
    CHECK(doc->insert_subtree(body, 0, build(doc, el("div", "n"))));
    kids.insert(kids.begin(), el("div", "n"));
    structureMatchesFresh(c, doc, "", kids, "made absolute and static again beside an insertion");
}

static void testABoxChangingRestyleLinksAlone() {
    struct Case {
        const char* name;
        std::vector<Spec> kids;
        const char* parent; // its id; "" for the body
        const char* style;  // `b`'s new inline style; null for none
        size_t linked, unlinked;
        const char* lastIndex; // the list_index of the last <li> (id y) after, or null
    };
    const std::vector<Spec> three = {el("div", "a"), el("div", "b", {{"id", "b"}}), el("div", "c")};
    const auto withB = [](const char* style) {
        return std::vector<Spec>{el("div", "a"), el("div", "b", {{"id", "b"}, {"style", style}}), el("div", "c")};
    };
    const std::vector<Spec> floated = withB("float:left;width:20px");
    const std::vector<Spec> positioned = withB("position:absolute;top:0");
    const auto absList = [](const std::string& more) {
        const std::string b = "position:absolute;top:20px" + more;
        return std::vector<Spec>{el("div", "", {{"id", "p"}, {"style", "position:relative;height:60px"}},
                                    {el("div", "a", {{"style", "position:absolute;top:0"}}),
                                     el("div", "b", {{"id", "b"}, {"style", b}}),
                                     el("div", "c", {{"style", "position:absolute;top:40px"}})})};
    };
    std::vector<Case> cases = {
        {"hidden", three, "", "display:none", 0, 1, nullptr},
        {"shown", {el("div", "a"), el("div", "b", {{"id", "b"}, {"style", "display:none"}}), el("div", "c")}, "", nullptr, 1,
         0, nullptr},
        {"block to flex", three, "", "display:flex", 1, 1, nullptr},
        // An image (a canvas, an svg) makes an item whatever its display, as a fresh build does.
        {"a block image hidden",
         {el("div", "a"), el("img", "", {{"id", "b"}, {"style", "display:block;width:20px;height:10px"}}), el("div", "c")}, "",
         "display:none;width:20px;height:10px", 1, 1, nullptr},
        {"into a list",
         {el("ol", "", {{"id", "o"}}, {el("li", "x"), el("div", "b", {{"id", "b"}}), el("li", "y", {{"id", "y"}})})}, "o",
         "display:list-item", 1, 1, "3"},
        {"out of a list",
         {el("ol", "", {{"id", "o"}}, {el("li", "x"), el("li", "b", {{"id", "b"}}), el("li", "y", {{"id", "y"}})})}, "o",
         "display:block", 1, 1, "2"},
        // Edit 101: a float or an out-of-flow box, before or after, links as edit 96's fresh and removed ones do.
        {"into a float", three, "", "float:left", 1, 1, nullptr},
        {"out of a float", floated, "", nullptr, 1, 1, nullptr},
        {"into absolute", three, "", "position:absolute", 1, 1, nullptr},
        {"a float hidden", floated, "", "display:none;width:20px", 0, 1, nullptr},
        {"an absolute box made static", positioned, "", "top:0", 1, 1, nullptr},
        {"an absolute row hidden in a positioned list", absList(""), "p", "position:absolute;top:20px;display:none", 0,
         1, nullptr},
        {"an absolute row shown in a positioned list", absList(";display:none"), "p", "position:absolute;top:20px", 1,
         0, nullptr},
        {"a float shown beside wrapping text",
         {el("div", "", {{"id", "p"}},
             {el("div", "f", {{"id", "b"}, {"style", "float:left;width:30px;height:30px;display:none"}}),
              el("p", "words that wrap around the float when it shows")})},
         "p", "float:left;width:30px;height:30px", 1, 0, nullptr},
        {"a z-indexed box holding a positioned child shown",
         {el("div", "", {{"id", "p"}, {"style", "position:relative;height:50px"}},
             {el("div", "a"), el("div", "", {{"id", "b"}, {"style", "position:absolute;z-index:2;display:none"}},
                                 {el("span", "s", {{"style", "position:absolute;top:4px"}})})})},
         "p", "position:absolute;z-index:2", 1, 0, nullptr},
        {"an absolute box shown under a contain:size block",
         {el("div", "", {{"style", "position:relative"}},
             {el("div", "", {{"id", "p"}, {"style", "display:flow-root;contain:size;height:40px"}},
                 {el("div", "a"),
                  el("div", "b", {{"id", "b"}, {"style", "position:absolute;bottom:0;display:none"}})})})},
         "p", "position:absolute;bottom:0", 1, 0, nullptr},
        {"a fixed box shown in a transformed parent",
         {el("div", "", {{"id", "p"}, {"style", "transform:translateX(5px)"}},
             {el("div", "a"), el("div", "b", {{"id", "b"}, {"style", "position:fixed;top:2px;display:none"}})})},
         "p", "position:fixed;top:2px", 1, 0, nullptr},
        {"an absolute box hidden under a contain:size block",
         {el("div", "", {{"style", "position:relative"}},
             {el("div", "", {{"id", "p"}, {"style", "display:flow-root;contain:size;height:40px"}},
                 {el("div", "a"), el("div", "b", {{"id", "b"}, {"style", "position:absolute;bottom:0"}})})})},
         "p", "position:absolute;bottom:0;display:none", 0, 1, nullptr},
        {"a float hidden beside wrapping text",
         {el("div", "", {{"id", "p"}},
             {el("div", "f", {{"id", "b"}, {"style", "float:left;width:30px;height:30px"}}),
              el("p", "words that wrap around the float while it shows")})},
         "p", "float:left;width:30px;height:30px;display:none", 0, 1, nullptr},
        {"a fixed box hidden in a transformed parent",
         {el("div", "", {{"id", "p"}, {"style", "transform:translateX(5px)"}},
             {el("div", "a"), el("div", "b", {{"id", "b"}, {"style", "position:fixed;top:2px"}})})},
         "p", "position:fixed;top:2px;display:none", 0, 1, nullptr},
    };
    for (Case& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", k.kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        auto parent = *k.parent ? byId(body, k.parent) : body;
        auto b = byId(body, "b");
        CHECK(parent != nullptr && b != nullptr);
        if (!parent || !b) continue;
        // Held, so that an item made again cannot take a kept one's address.
        const std::shared_ptr<litehtml::render_item> parentItem = doc->live_item(*parent);
        std::map<const element*, std::shared_ptr<litehtml::render_item>> before;
        for (const auto& child : parent->children()) before[child.get()] = doc->live_item(*child);
        const std::shared_ptr<litehtml::render_item> former = before[b.get()];
        before.erase(b.get());
        Spec* spec = specOf(k.kids, "b");
        if (k.style) spec->attrs["style"] = k.style;
        else spec->attrs.erase("style");
        CHECK(doc->set_element_attribute(b, "style", k.style));
        structureMatchesFresh(c, doc, "", k.kids, k.name);
        if (!observer.replaced.empty() || observer.linked.size() != k.linked || observer.unlinked.size() != k.unlinked)
            std::printf("  %s: %zu replaced, %zu linked, %zu unlinked (%s)\n", k.name, observer.replaced.size(),
                        observer.linked.size(), observer.unlinked.size(), doc->rebuild_reason().c_str());
        CHECK(observer.replaced.empty());
        CHECK(observer.linked.size() == k.linked);
        CHECK(observer.unlinked.size() == k.unlinked);
        CHECK(doc->rebuild_reason().empty());
        CHECK(doc->live_item(*parent) == parentItem);
        for (const auto& child : parent->children()) {
            auto kept = before.find(child.get());
            if (kept != before.end()) CHECK(doc->live_item(*child) == kept->second);
        }
        if (former) CHECK(observer.unlinked.size() == 1 && observer.unlinked[0] == former.get());
        if (k.lastIndex) {
            auto y = byId(body, "y");
            CHECK(std::string(y->get_attr("list_index", "")) == k.lastIndex);
            bool told = false;
            for (const auto& [restyled, order] : observer.restyled) told = told || restyled == y.get();
            CHECK(told);
        }
        doc->set_render_observer(nullptr);
    }
}

// Edit 92: what the link does not take walks to its boundary as before (edit 74), under the restyle's own reason: a block
// made inline holding a block box, which split_inlines would split (a block made inline otherwise joins a run, edit 109).
static void testBoxChangingRestyleRefusals() {
    struct Case {
        const char* name;
        std::vector<Spec> kids;
        const char* style; // `b`'s new inline style; null for none
        const char* reason;
        const char* boundary; // the replaced element's id; "" for the body
    };
    const std::vector<Spec> three = {el("div", "a"), el("div", "b", {{"id", "b"}}), el("div", "c")};
    std::vector<Case> cases = {
        {"into an inline holding a block", {el("div", "a"), el("div", "", {{"id", "b"}}, {el("div", "inner")}), el("div", "c")},
         "display:inline", "property: display", ""},
        // Edit 116: an inline context's or an inline's relinked child that a build splits an inline around, as a fresh
        // one (edit 95): the <p> is made again.
        {"a span holding a block shown in a <p>",
         {el("div", "", {}, {el("p", "", {{"id", "q"}}, {txt("a "), el("span", "", {{"id", "b"}, {"style", "display:none"}}, {el("div", "x")})})})},
         nullptr, "property: display", "q"},
        {"an inline-block holding a block shown in a <span>",
         {el("p", "", {{"id", "q"}},
             {txt("a "), el("span", "", {}, {el("span", "", {{"id", "b"}, {"style", "display:none"}}, {el("div", "x")})})})},
         "display:inline-block", "property: display", "q"},
        {"a span in a <span> made a block",
         {el("p", "", {{"id", "q"}}, {txt("a "), el("span", "", {}, {el("span", "x", {{"id", "b"}})})})}, "display:block",
         "property: display", "q"},
    };
    for (Case& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", k.kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        auto b = byId(body, "b");
        CHECK(b != nullptr);
        if (!b) continue;
        Spec* spec = specOf(k.kids, "b");
        if (k.style) spec->attrs["style"] = k.style;
        else spec->attrs.erase("style");
        CHECK(doc->set_element_attribute(b, "style", k.style));
        structureMatchesFresh(c, doc, "", k.kids, k.name);
        reasonIs(doc, k.reason, k.name);
        const element::ptr boundary = *k.boundary ? byId(body, k.boundary) : body;
        const bool at = observer.replaced.size() == 1 && observer.replaced[0].second &&
                        observer.replaced[0].second->src_el() == boundary;
        if (!at) std::printf("  %s: %zu replaced, not at the boundary\n", k.name, observer.replaced.size());
        CHECK(at);
        CHECK(observer.linked.empty() && observer.unlinked.empty());
        doc->set_render_observer(nullptr);
    }
    // The body's own box changing replaces the root, as before: the root's children are not offered for a link.
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", three, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        CHECK(doc->set_element_attribute(body, "style", "margin:0;display:flex"));
        doc->commit_patch();
        doc->render(litehtml::pixel_t(200.0f));
        reasonIs(doc, "property: display", "the body made a flex box");
        CHECK(replacedAt(doc, observer) == "root");
        CHECK(observer.linked.empty() && observer.unlinked.empty());
        doc->set_render_observer(nullptr);
    }
}

// Edit 92: a relinked element takes every change of its subtree: a seed inside it and its own children's changes leave
// no replacement or link inside it, and a commit that also replaces elsewhere names a seed it replaced.
static void testARelinkedElementTakesItsSubtree() {
    struct Case {
        const char* name;
        std::vector<Spec> kids;
        // Patches the document and the specs alike; true when every change was taken.
        std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)> patch;
        size_t linked, unlinked;
        const char* replaced; // the replaced element's id, "" for none
        const char* reason;
        std::vector<const char*> keep;   // the ids of elements whose render items are kept
        std::vector<const char*> untold; // the ids of elements element_restyled must leave out
    };
    const auto restyle = [](const litehtml::document::ptr& doc, const element::ptr& body, Spec& spec, const char* id,
                            const char* style) {
        spec.attrs["style"] = style;
        return doc->set_element_attribute(byId(body, id), "style", style);
    };
    std::vector<Case> cases = {
        {"a seed inside it",
         {el("div", "a", {{"id", "a"}}), el("div", "", {{"id", "b"}}, {el("span", "b", {{"id", "s"}})}), el("div", "c", {{"id", "c"}})},
         [&](auto doc, auto body, auto& kids) {
             return restyle(doc, body, kids[1], "b", "display:flex") &&
                    restyle(doc, body, kids[1].kids[0], "s", "white-space:pre");
         },
         1, 1, "", "", {"a", "c"}},
        {"hidden with a seed inside",
         {el("div", "a", {{"id", "a"}}), el("div", "", {{"id", "b"}}, {el("span", "b", {{"id", "s"}})}), el("div", "c", {{"id", "c"}})},
         [&](auto doc, auto body, auto& kids) {
             return restyle(doc, body, kids[1], "b", "display:none") &&
                    restyle(doc, body, kids[1].kids[0], "s", "white-space:pre");
         },
         0, 1, "", "", {"a", "c"}, {"b", "s"}},
        {"its own children changed",
         {el("div", "a", {{"id", "a"}}), el("div", "", {{"id", "b"}}, {el("p", "b")}), el("div", "c", {{"id", "c"}})},
         [&](auto doc, auto body, auto& kids) {
             kids[1].kids.push_back(el("p", "new"));
             return doc->insert_subtree(byId(body, "b"), 1, build(doc, el("p", "new"))) &&
                    restyle(doc, body, kids[1], "b", "display:flex");
         },
         1, 1, "", "", {"a", "c"}},
        {"a replacement elsewhere",
         {el("div", "a", {{"id", "a"}}), el("div", "b", {{"id", "b"}}), el("div", "c", {{"id", "c"}}),
          el("p", "", {{"id", "q"}}, {txt("q "), el("span", "t", {{"id", "t"}})})},
         [&](auto doc, auto body, auto& kids) {
             return restyle(doc, body, kids[1], "b", "display:none") &&
                    restyle(doc, body, kids[3].kids[1], "t", "white-space:pre");
         },
         0, 1, "q", "property: white-space", {"a", "c"}},
        {"beside a sibling inserted",
         {el("div", "a", {{"id", "a"}}), el("div", "b", {{"id", "b"}}), el("div", "c", {{"id", "c"}})},
         [&](auto doc, auto body, auto& kids) {
             if (!restyle(doc, body, kids[1], "b", "display:flex")) return false;
             kids.insert(kids.begin() + 1, el("div", "n"));
             return doc->insert_subtree(body, 1, build(doc, el("div", "n")));
         },
         2, 1, "", "", {"a", "c"}},
        {"under a replaced parent",
         {el("div", "a", {{"id", "a"}}), el("div", "", {{"id", "w"}}, {el("div", "b", {{"id", "b"}}), el("div", "c", {{"id", "c"}})})},
         [&](auto doc, auto body, auto& kids) {
             return restyle(doc, body, kids[1].kids[0], "b", "display:flex") &&
                    restyle(doc, body, kids[1], "w", "white-space:pre");
         },
         0, 0, "w", "property: white-space", {"a"}},
        {"nested",
         {el("div", "a", {{"id", "a"}}), el("div", "", {{"id", "p"}}, {el("div", "e", {{"id", "e"}}), el("div", "f")}),
          el("div", "c", {{"id", "c"}})},
         [&](auto doc, auto body, auto& kids) {
             return restyle(doc, body, kids[1].kids[0], "e", "display:flex") &&
                    restyle(doc, body, kids[1], "p", "display:flex");
         },
         1, 1, "", "", {"a", "c"}},
    };
    for (Case& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", k.kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        std::vector<std::pair<element::ptr, std::shared_ptr<litehtml::render_item>>> kept;
        for (const char* id : k.keep) {
            if (auto e = byId(body, id)) kept.push_back({e, doc->live_item(*e)});
        }
        CHECK(k.patch(doc, body, k.kids));
        structureMatchesFresh(c, doc, "", k.kids, k.name);
        const std::string at = replacedAt(doc, observer);
        if (observer.linked.size() != k.linked || observer.unlinked.size() != k.unlinked || at != k.replaced)
            std::printf("  %s: %zu replaced (at \"%s\"), %zu linked, %zu unlinked (%s)\n", k.name, observer.replaced.size(),
                        at.c_str(), observer.linked.size(), observer.unlinked.size(), doc->rebuild_reason().c_str());
        CHECK(observer.linked.size() == k.linked);
        CHECK(observer.unlinked.size() == k.unlinked);
        CHECK(observer.replaced.size() == (*k.replaced ? 1u : 0u));
        CHECK(at == k.replaced);
        reasonIs(doc, k.reason, k.name);
        for (const auto& [e, item] : kept) CHECK(doc->live_item(*e) == item);
        for (const char* id : k.untold) {
            const element::ptr e = byId(body, id);
            bool told = false;
            for (const auto& [restyled, order] : observer.restyled) told = told || restyled == e.get();
            if (told) std::printf("  %s: %s told restyled\n", k.name, id);
            CHECK(!told);
        }
        doc->set_render_observer(nullptr);
    }
}

// Edits 89, 42: a positional rule the insertion moves matches the parent's other children again with the check a kept
// parent needs. A sibling whose box it changes (made a block out of a run: edits 92, 109) links beside the link; one
// whose geometry it changes keeps its item and is restyled beside the link.
static void testAPositionalChangeBesideALink() {
    {
        const char* sheet = ".x:first-child{display:inline}";
        std::vector<Spec> kids = {el("div", "", {{"id", "d"}}, {el("p", "a", {{"class", "x"}}), el("p", "b")})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        CHECK(doc->insert_subtree(byId(body, "d"), 0, build(doc, el("p", "new"))));
        kids[0].kids.insert(kids[0].kids.begin(), el("p", "new"));
        structureMatchesFresh(c, doc, sheet, kids, "an inline that is no longer first");
        CHECK(observer.replaced.empty() && !observer.linked.empty());
        doc->set_render_observer(nullptr);
    }
    {
        const char* sheet = "p:first-child{margin-top:30px}";
        std::vector<Spec> kids = {el("div", "", {{"id", "d"}}, {el("p", "a", {{"id", "a"}}), el("p", "b")})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        auto a = byId(body, "a");
        const std::shared_ptr<litehtml::render_item> aItem = doc->live_item(*a);
        CHECK(doc->insert_subtree(byId(body, "d"), 0, build(doc, el("p", "new"))));
        kids[0].kids.insert(kids[0].kids.begin(), el("p", "new"));
        structureMatchesFresh(c, doc, sheet, kids, "a margin that is no longer first");
        CHECK(observer.replaced.empty() && observer.linked.size() == 1);
        CHECK(doc->live_item(*a) == aItem);
        CHECK(std::any_of(observer.restyled.begin(), observer.restyled.end(), [&](const auto& r) { return r.first == a.get(); }));
        doc->set_render_observer(nullptr);
    }
}

// Edit 89: a linked table takes its cells and an unlinked one gives them back, as a replaced one does.
static void testALinkedTableTakesAndGivesBackItsCells() {
    std::vector<Spec> rows;
    for (int r = 0; r < 3; r++) rows.push_back(el("tr", "", {}, {el("td", "1"), el("td", "2"), el("td", "3"), el("td", "4")}));
    const Spec table = el("table", "", {{"id", "t"}}, {el("tbody", "", {}, rows)});
    std::vector<Spec> kids = {el("div", "", {{"id", "w"}}, {el("p", "a")})};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, "", kids, body);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    const int before = doc->table_cells();
    CHECK(doc->insert_subtree(byId(body, "w"), 1, build(doc, table)));
    kids[0].kids.push_back(table);
    structureMatchesFresh(c, doc, "", kids, "a table linked");
    CHECK(observer.replaced.empty() && observer.linked.size() == 1);
    CHECK(doc->table_cells() == before + 12);
    observer.clear();
    CHECK(doc->remove_subtree(byId(body, "t")));
    kids[0].kids.pop_back();
    structureMatchesFresh(c, doc, "", kids, "a table unlinked");
    CHECK(observer.replaced.empty() && observer.unlinked.size() == 1);
    CHECK(doc->table_cells() == before);
    doc->set_render_observer(nullptr);
}

// Edit 89 beside edit 74 in one session: a sibling's own replacement and a link into its parent both happen; a seed
// inside the linked subtree makes the parent the boundary, and the link goes with it.
static void testALinkBesideAReplacement() {
    const char* sheet = ".big{white-space:pre}";
    {
        std::vector<Spec> kids = {el("div", "", {{"id", "w"}}, {el("div", "", {{"id", "a"}}, {el("p", "a")}), el("p", "w")})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        CHECK(doc->set_element_attribute(byId(body, "a"), "class", "big"));
        CHECK(doc->insert_subtree(byId(body, "w"), 2, build(doc, el("p", "new"))));
        kids[0].kids[0].attrs["class"] = "big";
        kids[0].kids.push_back(el("p", "new"));
        structureMatchesFresh(c, doc, sheet, kids, "a sibling replaced beside a link");
        CHECK(observer.replaced.size() == 1 && replacedAt(doc, observer) == "a");
        CHECK(observer.linked.size() == 1);
        doc->set_render_observer(nullptr);
    }
    {
        std::vector<Spec> kids = {el("div", "", {{"id", "w"}}, {el("div", "", {{"id", "a"}}, {el("p", "a")}), el("p", "w")})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        CHECK(doc->insert_subtree(byId(body, "w"), 2, build(doc, el("p", "new", {{"id", "n"}}))));
        CHECK(doc->set_element_attribute(byId(body, "n"), "class", "big"));
        kids[0].kids.push_back(el("p", "new", {{"id", "n"}, {"class", "big"}}));
        structureMatchesFresh(c, doc, sheet, kids, "a seed inside a linked subtree");
        CHECK(replacedAt(doc, observer) == "w");
        CHECK(observer.linked.empty());
        doc->set_render_observer(nullptr);
    }
}

// VENDOR.md edit 75: a pseudo-class change restyles what it reaches (the element; its descendants when a rule names the
// class in a compound that is not its subject; its later siblings' subtrees when the sheets have sibling combinators),
// keeping the render tree where every rule that started or stopped matching is neutral and replacing it (or, edit 92,
// relinking an element whose box it changed) where one is not, as a document built with the class set lays out and
// paints.
static void testPseudoClassStateRematchesItsReach() {
    struct Case {
        const char* sheet;
        std::vector<Spec> kids;
        bool neutral;
        const char* what;
    };
    const Case cases[] = {
        {"p:hover{color:#c00}", {el("p", "one", {{"id", "t"}}), el("p", "two")}, true, "a paint-only rule on the element"},
        {".card:hover .x{display:none}",
         {el("div", "", {{"id", "t"}, {"class", "card"}}, {el("span", "x", {{"class", "x"}}), txt(" y")}), el("p", "after")},
         false, "a rule on a descendant"},
        {"a:hover + .tip{display:block} .tip{display:none}",
         {el("a", "link", {{"id", "t"}}), el("div", "tip", {{"class", "tip"}}), el("p", "after")}, false,
         "a rule on the next sibling"},
        {"#t:hover::before{content:'>'}", {el("p", "one", {{"id", "t"}}), el("p", "two")}, false, "pseudo-element content"},
        {"#t:hover{background-color:#eee}", {el("table", "", {{"id", "t"}}, {el("tr", "", {}, {el("td", "c")})}), el("p", "after")},
         true, "a table, which has no attribute patch"},
        {"p:nth-last-child(1 of :not(:hover)){color:#c00}", {el("p", "one"), el("p", "two", {{"id", "t"}})}, true,
         "an earlier sibling, by an nth-last-child of a list naming the class"},
    };
    const std::vector<std::pair<litehtml::string_id, bool>> hover{{litehtml::_hover_, true}};
    for (const Case& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, k.sheet, k.kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        auto t = doc->root()->select_one("#t");
        CHECK(t != nullptr);
        if (!t) continue;
        CHECK(doc->can_set_pseudo_classes({{t, hover}}));
        CHECK(doc->set_pseudo_classes({{t, hover}}));
        pseudoMatchesFresh(c, doc, k.sheet, k.kids, {"t"}, k.what);
        CHECK(t->has_pseudo_class(litehtml::_hover_));
        const bool kept = observer.replaced.empty() && observer.linked.empty() && observer.unlinked.empty();
        if (kept != k.neutral)
            std::printf("  replacements %zu, links %zu after: %s (%s)\n", observer.replaced.size(), observer.linked.size(),
                        k.what, doc->rebuild_reason().c_str());
        CHECK(kept == k.neutral);
        doc->set_render_observer(nullptr);
    }
    // Only what the flip can change is matched again: :hover set on an element no rule's match depends on (as a tap's
    // chain sets it on <body>) leaves it alone, its ::before content and its render tree untouched, nothing restyled.
    {
        const char* sheet = "p:hover{color:#c00} body::before{content:'b'}";
        std::vector<Spec> kids = {el("p", "one", {{"id", "t"}}), el("p", "two")};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        CHECK(doc->set_pseudo_classes({{body, hover}}));
        doc->commit_patch();
        doc->render(litehtml::pixel_t(200.0f));
        CHECK(body->has_pseudo_class(litehtml::_hover_));
        CHECK(observer.replaced.empty());
        CHECK(observer.restyled.empty());
        doc->set_render_observer(nullptr);
    }
    // A tap's chain in one call: nested flips that each reach their subtree visit each element once, and the result is
    // a document built with every class set.
    {
        const char* sheet = ".c:hover .x{display:none} .c:hover{color:#c00}";
        std::vector<Spec> kids = {
            el("div", "", {{"id", "o"}, {"class", "c"}},
               {el("div", "", {{"id", "i"}, {"class", "c"}}, {el("span", "x", {{"class", "x"}}), txt(" y")}),
                el("span", "z", {{"class", "x"}})}),
            el("p", "after")};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        auto o = doc->root()->select_one("#o");
        auto i = doc->root()->select_one("#i");
        CHECK(o && i);
        if (o && i) {
            const std::vector<litehtml::document::pseudo_flip> chain{{i, hover}, {o, hover}};
            uint64_t nodes = 0;
            std::vector<element::ptr> stack{o};
            while (!stack.empty()) {
                element::ptr next = stack.back();
                stack.pop_back();
                nodes++;
                for (const auto& child : next->children()) stack.push_back(child);
            }
            const uint64_t steps = doc->predicate_steps();
            const auto reach = doc->pseudo_reach(chain);
            // #o's subtree's nodes once each, and #i once more, where the walk from #o meets it.
            CHECK(reach.size() == 4);
            if (doc->predicate_steps() - steps != nodes + 1) std::printf("  steps %llu, nodes %llu\n", (unsigned long long)(doc->predicate_steps() - steps), (unsigned long long)nodes);
            CHECK(doc->predicate_steps() - steps == nodes + 1);
            CHECK(doc->set_pseudo_classes(chain));
            pseudoMatchesFresh(c, doc, sheet, kids, {"o", "i"}, "a chain of two");
        }
    }
    // A link's :link stays one entry per sheet, as a fresh document's (el_anchor::apply_stylesheet adds it at each match).
    {
        const char* sheet = "a:hover{color:#c00}";
        std::vector<Spec> kids = {el("a", "link", {{"id", "t"}, {"href", "#"}}), el("p", "after")};
        auto links = [](const element::ptr& e) {
            int count = 0;
            while (e->set_pseudo_class(litehtml::_link_, false)) count++;
            return count;
        };
        PaintContainer fresh;
        element::ptr freshBody;
        auto reference = structureDocument(fresh, sheet, kids, freshBody);
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        auto t = doc->root()->select_one("#t");
        CHECK(t != nullptr);
        if (t) {
            for (int round = 0; round < 3; round++) {
                CHECK(doc->set_pseudo_classes({{t, hover}}));
                CHECK(doc->set_pseudo_classes({{t, {{litehtml::_hover_, false}}}}));
            }
            const int expected = links(reference->root()->select_one("#t"));
            const int got = links(t);
            if (got != expected) std::printf("  :link entries %d, a fresh document's %d\n", got, expected);
            CHECK(expected > 0);
            CHECK(got == expected);
        }
    }
    // Counters reach the elements after it (edit 78: they run again in a build's order).
    {
        const char* sheet = "#t:hover{counter-increment:n} p::after{content:counter(n)}";
        const std::vector<Spec> kids = {el("p", "one", {{"id", "t"}}), el("p", "two")};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        auto t = doc->root()->select_one("#t");
        CHECK(t && doc->can_set_pseudo_classes({{t, hover}}));
        CHECK(t && doc->set_pseudo_classes({{t, hover}}));
        pseudoMatchesFresh(c, doc, sheet, kids, {"t"}, "a hover incrementing a counter the next element reads");
    }
}

// VENDOR.md edit 78: counters are made in a build's order, so a change that touches a counted element (one declaring
// counter-reset or counter-increment, holding counter values, or with ::before/::after content reading a counter) runs
// every counted element's match again in a build's pass order, as a document built with the change counts.
static void testCountersRunAgainInBuildOrder() {
    const char* sheet = "ol{counter-reset:n} li{counter-increment:n} li::before{content:counter(n) '. '} li:hover{color:#c00}"
                        " li.skip{counter-increment:none}";
    const auto list = [] {
        return std::vector<Spec>{el("ol", "", {}, {el("li", "a", {{"id", "l1"}}), el("li", "b", {{"id", "l2"}}),
                                                   el("li", "c", {{"id", "l3"}}), el("li", "d", {{"id", "l4"}})})};
    };
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, list(), body);
        CHECK(doc->set_pseudo_classes({{doc->root()->select_one("#l2"), {{litehtml::_hover_, true}}}}));
        pseudoMatchesFresh(c, doc, sheet, list(), {"l2"}, "a hover on a numbered item");
    }
    {
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> kids = list();
        auto doc = structureDocument(c, sheet, kids, body);
        CHECK(doc->set_element_attribute(doc->root()->select_one("#l2"), "class", "skip"));
        kids[0].kids[1].attrs["class"] = "skip";
        structureMatchesFresh(c, doc, sheet, kids, "an item that stops counting");
    }
    {
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> kids = list();
        auto doc = structureDocument(c, sheet, kids, body);
        auto ol = childAt(body, 0);
        CHECK(doc->insert_subtree(ol, 0, build(doc, el("li", "z"))));
        kids[0].kids.insert(kids[0].kids.begin(), el("li", "z"));
        structureMatchesFresh(c, doc, sheet, kids, "an item inserted first");
    }
    {
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> kids = list();
        auto doc = structureDocument(c, sheet, kids, body);
        CHECK(doc->remove_subtree(doc->root()->select_one("#l3")));
        kids[0].kids.erase(kids[0].kids.begin() + 2);
        structureMatchesFresh(c, doc, sheet, kids, "the third item removed");
    }
    {
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> kids = list();
        auto doc = structureDocument(c, sheet, kids, body);
        auto ol = childAt(body, 0);
        CHECK(doc->remove_subtree(doc->root()->select_one("#l1")));
        CHECK(doc->insert_subtree(ol, ol->children().size(), build(doc, el("li", "a", {{"id", "l1"}}))));
        std::rotate(kids[0].kids.begin(), kids[0].kids.begin() + 1, kids[0].kids.end());
        structureMatchesFresh(c, doc, sheet, kids, "the first item moved last");
    }
    // The rules a build applies to the ::before/::after themselves (`*`, `li > *`), each in a build's place: an ::after
    // after its owner's descendants.
    struct Case {
        const char* sheet;
        std::vector<Spec> kids;
        const char* what;
    };
    const std::vector<Spec> nested = {el("ol", "", {}, {el("li", "a", {{"id", "l1"}}),
                                                         el("li", "", {{"id", "l2"}}, {txt("b"), el("ol", "", {}, {el("li", "c"), el("li", "d")})}),
                                                         el("li", "e")})};
    const Case cases[] = {
        {"ol{counter-reset:n} li{counter-increment:n} li::before{content:counter(n) '. '} li > *{color:#c00}"
         " li:hover{background:#eee}",
         list(), "a rule on li > * reaching the ::before"},
        {"*{padding:0} ol{counter-reset:n} li{counter-increment:n} li::before{content:counter(n) '. ';padding:0 9px}"
         " li:hover{color:#c00}",
         list(), "a * reset over the ::before's padding"},
        {"ol{counter-reset:n} li{counter-increment:n} li::after{counter-increment:n;content:counter(n)} *{margin:0}"
         " li:hover{color:#c00}",
         nested, "an ::after that counts, reached by * after its owner's descendants"},
        // A pseudo-element that counts and reads nothing (its owner is counted).
        {"body{counter-reset:n} div::before{counter-increment:n;content:'-'} p::after{content:counter(n)}"
         " p:hover{color:#c00}",
         {el("div", "d"), el("p", "p", {{"id", "l2"}}), el("div", "d"), el("p", "q")}, "a ::before that counts"},
    };
    for (const Case& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, k.sheet, k.kids, body);
        CHECK(doc->set_pseudo_classes({{doc->root()->select_one("#l2"), {{litehtml::_hover_, true}}}}));
        pseudoMatchesFresh(c, doc, k.sheet, k.kids, {"l2"}, k.what);
    }
    {
        // Inserting an element whose ::before counts.
        const char* sheet = "body{counter-reset:n} div::before{counter-increment:n;content:'-'} p::after{content:counter(n)}";
        std::vector<Spec> kids = {el("div", "d"), el("p", "p"), el("p", "q")};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        CHECK(doc->insert_subtree(body, 2, build(doc, el("div", "e"))));
        kids.insert(kids.begin() + 2, el("div", "e"));
        structureMatchesFresh(c, doc, sheet, kids, "an element whose ::before counts inserted");
    }
}

// VENDOR.md edit 79: the same sheets parse to the same sorted rules at any viewport, so an environment change pairs them
// by position; a rule whose parse folded a viewport unit is marked.
static void testEnvironmentParsesPairUp() {
    const char* sheet = "div{width:50vw} p{color:#c00} @media (min-width:250px){p{margin:1px}} li{font-size:2vmin}"
                        " .a b{padding:1vh}";
    PaintContainer narrow, wide;
    narrow.width = 200;
    wide.width = 400;
    element::ptr b1, b2;
    auto d1 = structureDocument(narrow, sheet, {el("p", "p")}, b1);
    auto d2 = structureDocument(wide, sheet, {el("p", "p")}, b2);
    const std::pair<const litehtml::css*, const litehtml::css*> sheets[] = {{&d1->master_css(), &d2->master_css()},
                                                                         {&d1->author_css(), &d2->author_css()}};
    for (const auto& [a, b] : sheets) {
        CHECK(a->selectors().size() == b->selectors().size());
        for (size_t i = 0; i < a->selectors().size() && i < b->selectors().size(); i++) {
            const auto& x = a->selectors()[i];
            const auto& y = b->selectors()[i];
            CHECK(x->m_specificity == y->m_specificity);
            CHECK(x->m_right.m_tag == y->m_right.m_tag);
            CHECK(x->m_style->environment() == y->m_style->environment());
        }
    }
    int marked = 0;
    for (const auto& sel : d1->author_css().selectors()) marked += (sel->m_style->environment() & litehtml::environment_viewport) ? 1 : 0;
    CHECK(marked == 3);
}

// VENDOR.md edit 79: a width or reduced-motion change patches the document in place: the users of rules whose media
// lists flip are matched again and the elements whose style resolved a viewport unit restyled, as a build at the new
// values makes them.
static void testEnvironmentChangesMatchFresh() {
    struct Case {
        const char* sheet;
        std::vector<Spec> kids;
        int fromWidth, toWidth, fromReduced, toReduced;
        bool paintOnly;
        const char* what;
    };
    const std::vector<Spec> list = {el("p", "p"),
                                    el("ol", "", {}, {el("li", "a", {{"class", "a"}}), el("li", "b"), el("li", "c")})};
    const char* breakpoint = "@media (max-width:250px){li.a{display:none}} @media (min-width:250px){p::before{content:'*'}}"
                             " ol{counter-reset:n} li{counter-increment:n} li::before{content:counter(n)}";
    const Case cases[] = {
        {breakpoint, list, 200, 300, 0, 0, false, "a breakpoint over ::before content and counters, widening"},
        {breakpoint, list, 300, 200, 0, 0, false, "a breakpoint over ::before content and counters, narrowing"},
        {"div{width:50vw;font-size:4vw}", {el("div", "d"), el("p", "p")}, 200, 300, 0, 0, false, "viewport units"},
        {"@media (min-width:250px){li{counter-increment:n}} ol{counter-reset:n} li::before{content:counter(n)}", list, 200,
         300, 0, 0, false, "counters under a media rule"},
        {"@media (prefers-reduced-motion:reduce){p{color:#c00;padding:2px}}", list, 300, 300, 0, 1, false,
         "reduced motion"},
        {"@media (prefers-reduced-motion:reduce){p{color:#c00}}", list, 300, 300, 0, 1, true, "reduced motion, paint only"},
    };
    for (const Case& k : cases) {
        PaintContainer c;
        c.width = k.fromWidth;
        c.reduced = k.fromReduced;
        element::ptr body;
        auto doc = structureDocument(c, k.sheet, k.kids, body);
        c.width = k.toWidth;
        c.reduced = k.toReduced;
        CHECK(doc->environment_changed());
        doc->commit_patch();
        if (k.paintOnly && !doc->rebuild_reason().empty()) std::printf("  %s: replaced (%s)\n", k.what, doc->rebuild_reason().c_str());
        CHECK(!k.paintOnly || doc->rebuild_reason().empty());
        structureMatchesFresh(c, doc, k.sheet, k.kids, k.what, k.toWidth, k.toReduced);
    }
}

// VENDOR.md edit 80: the same sheets parse to the same sorted rules under either scheme, so a scheme change pairs them by
// position; a rule whose parse resolved light-dark() or a color-scheme naming both is marked.
static void testSchemeParsesPairUp() {
    const char* sheet = "p{color:light-dark(#000001,#000002)} div{color-scheme:light dark} span{color-scheme:dark}"
                        " @media (prefers-color-scheme:dark){p{margin:1px}} li{color:#c00} .a b{background:light-dark(red,blue)}";
    PaintContainer light, dark;
    dark.scheme = 1;
    element::ptr b1, b2;
    auto d1 = structureDocument(light, sheet, {el("p", "p")}, b1);
    auto d2 = structureDocument(dark, sheet, {el("p", "p")}, b2);
    const std::pair<const litehtml::css*, const litehtml::css*> sheets[] = {{&d1->master_css(), &d2->master_css()},
                                                                         {&d1->author_css(), &d2->author_css()}};
    for (const auto& [a, b] : sheets) {
        CHECK(a->selectors().size() == b->selectors().size());
        for (size_t i = 0; i < a->selectors().size() && i < b->selectors().size(); i++) {
            const auto& x = a->selectors()[i];
            const auto& y = b->selectors()[i];
            CHECK(x->m_specificity == y->m_specificity);
            CHECK(x->m_right.m_tag == y->m_right.m_tag);
            CHECK(x->m_style->environment() == y->m_style->environment());
        }
    }
    int marked = 0;
    for (const auto& sel : d1->author_css().selectors()) marked += (sel->m_style->environment() & litehtml::environment_scheme) ? 1 : 0;
    CHECK(marked == 3);
}

// VENDOR.md edit 80: a scheme change, with new root declarations or not, patches the document in place as a build under
// the new scheme makes it.
static void testSchemeChangeMatchesFresh() {
    struct Case {
        const char* sheet;
        std::vector<Spec> kids;
        const char* fromDeclarations;
        const char* toDeclarations;
        bool paintOnly;
        const char* what;
    };
    const std::vector<Spec> para = {el("p", "p"), el("div", "", {}, {el("p", "inner")})};
    const Case cases[] = {
        {"p{color:light-dark(#000001,#000002)}", para, "", "", true, "light-dark() in a sheet"},
        {"", {el("p", "p", {{"style", "color:light-dark(#000001,#000002)"}})}, "", "", true, "an inline light-dark()"},
        {"div{color:light-dark(#000001,#000002)}", para, "", "", true, "light-dark() inherited"},
        {"@media (prefers-color-scheme:dark){p{display:none}}", para, "", "", false, "a prefers-color-scheme rule"},
        {"div{color-scheme:light dark}", {el("div", "", {}, {el("input", "", {{"value", "v"}})})}, "", "", false,
         "a color-scheme naming both over an <input>"},
        {":root{--k:light-dark(#000001,#000002)} p{color:var(--k)}", para, "", "", true, "light-dark() through var()"},
        {"p{color:var(--tg-theme-text-color)}", para, "--tg-theme-text-color:#000001", "--tg-theme-text-color:#000002",
         true, "root declarations read through var()"},
        {"p{margin:1px}", para, "color:light-dark(#000001,#000002)", "color:light-dark(#000001,#000002)", true,
         "a light-dark() in unchanged root declarations"},
        // Final review I2: a property kept as tokens resolves light-dark() at compute or at draw.
        {"p{box-shadow:0 2px 3px light-dark(#000001,#000002)}", para, "", "", true, "light-dark() in a box-shadow"},
    };
    for (const Case& k : cases) {
        PaintContainer c;
        c.rootDeclarations = k.fromDeclarations;
        element::ptr body;
        auto doc = structureDocument(c, k.sheet, k.kids, body);
        const std::string before = painted(c, doc);
        c.scheme = 1;
        c.rootDeclarations = k.toDeclarations;
        CHECK(doc->change_root_declarations(k.toDeclarations) == (std::string(k.fromDeclarations) != k.toDeclarations));
        CHECK(doc->environment_changed());
        doc->commit_patch();
        if (k.paintOnly && !doc->rebuild_reason().empty()) std::printf("  %s: replaced (%s)\n", k.what, doc->rebuild_reason().c_str());
        CHECK(!k.paintOnly || doc->rebuild_reason().empty());
        structureMatchesFresh(c, doc, k.sheet, k.kids, k.what, 300, 0, 1);
        // The case reads the scheme: a dark build differs from the light one.
        PaintContainer fresh;
        fresh.scheme = 1;
        fresh.rootDeclarations = k.toDeclarations;
        element::ptr b;
        auto reference = structureDocument(fresh, k.sheet, k.kids, b);
        if (painted(fresh, reference) == before) std::printf("  %s: the scheme changes nothing painted\n", k.what);
        CHECK(painted(fresh, reference) != before);
    }
}

// VENDOR.md edit 80 (final review I2): an SVG paint resolves light-dark() at draw, from a rule's tokens or a presentation
// attribute, so a scheme change restyles the shape (the render observer hears it, and repaints it): a fresh draw is right
// either way, what was painted before is not.
static void testSchemeChangeRestylesSvgPaint() {
    const char* sheet = "rect{fill:light-dark(#000003,#000004)}";
    const std::vector<Spec> kids = {el("svg", "", {{"width", "40"}, {"height", "20"}},
                                       {el("circle", "", {{"cx", "10"}, {"cy", "10"}, {"r", "5"}, {"fill", "light-dark(#000001,#000002)"}}),
                                        el("rect", "", {{"x", "20"}, {"y", "5"}, {"width", "10"}, {"height", "10"}})})};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, sheet, kids, body);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    c.scheme = 1;
    CHECK(doc->environment_changed());
    doc->commit_patch();
    doc->render(litehtml::pixel_t(200.0f));
    auto svg = childAt(body, 0);
    auto restyled = [&](const element::ptr& el) {
        for (const auto& [e, order] : observer.restyled)
            for (const litehtml::element* p = el.get(); p; p = p->parent().get())
                if (e == p) return true;
        return false;
    };
    if (!restyled(childAt(svg, 0))) std::printf("  the circle (a fill attribute) was not restyled\n");
    if (!restyled(childAt(svg, 1))) std::printf("  the rect (a fill rule) was not restyled\n");
    CHECK(restyled(childAt(svg, 0)));
    CHECK(restyled(childAt(svg, 1)));
    doc->set_render_observer(nullptr);
    structureMatchesFresh(c, doc, sheet, kids, "light-dark() in SVG paint", 300, 0, 1);
}

// VENDOR.md edits 79, 80: a rule an environment change replaced (a copy holding the new parse's style) is replaced again
// by the next one, and nothing holds the first copy then but what matched it: a match again keeps it alive while it
// compares, and the indexes derived from the sheets are made again, so nothing reads it after (AddressSanitizer).
static void testEnvironmentChangesTwiceKeepNoFreedRule() {
    const char* sheet = "p{color:light-dark(#000001,#000002)} p:hover{background:light-dark(#000003,#000004)}";
    const std::vector<Spec> kids = {el("p", "p", {{"id", "p"}}), el("div", "d")};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, sheet, kids, body);
    auto p = doc->root()->select_one("#p");
    CHECK(p != nullptr);
    if (!p) return;
    const litehtml::string_id hover = litehtml::_hover_;
    for (int round = 0; round < 4; round++) {
        c.scheme = 1 - c.scheme;
        CHECK(doc->environment_changed());
        doc->commit_patch();
        // A hover flip reads the sheets' indexes (selector_scope), made from the rules as they are now.
        CHECK(doc->set_pseudo_classes({{p, {{hover, round % 2 == 0}}}}));
        doc->commit_patch();
    }
    CHECK(doc->set_pseudo_classes({{p, {{hover, false}}}}));
    structureMatchesFresh(c, doc, sheet, kids, "four scheme changes with hover flips between", 300, 0, c.scheme);
}

// VENDOR.md edit 81 (final review I1): a sheet change that leaves the applied texts as they were (a <style> set to its own
// text, an empty one emptied) parses nothing: a sheet with @media skips the parse cache, so a parse would be the whole
// author sheets' again, which the runtime charges only when the applied texts change.
static void testUnchangedSheetsParseNothing() {
    struct Counting : PaintContainer {
        int lists = 0;
        void sanitize_selector_list(std::vector<litehtml::css_token_vector>&) override { lists++; }
    };
    const std::string sheet = "@media (min-width:1px){p{color:#c00}} b{color:#00c}";
    const std::vector<Spec> kids = {el("p", "p"), el("b", "b")};
    Counting c;
    element::ptr body;
    auto doc = structureDocument(c, std::vector<std::string>{sheet, ""}, kids, body);
    const int parsed = c.lists;
    std::vector<element::ptr> made;
    CHECK(doc->replace_style_text(childAt(childAt(doc->root(), 0), 0), sheet, made));
    CHECK(doc->replace_style_text(childAt(childAt(doc->root(), 0), 1), "", made));
    doc->commit_patch();
    if (c.lists != parsed) std::printf("  %d selector lists parsed again\n", c.lists - parsed);
    CHECK(c.lists == parsed);
    structureMatchesFresh(c, doc, std::vector<std::string>{sheet, ""}, kids, "unchanged sheets");
}

// VENDOR.md edits 77, 81: a class change beside a sheet change in one session: the commit applies the sheets (which
// makes the sheet-derived indexes again) and then matches the class change's reach by the rules naming the class, as a
// build with both makes the document.
static void testAClassChangeBesideASheetChangeMatchesFresh() {
    std::vector<Spec> kids = {el("div", "", {{"id", "d"}}, {el("p", "p"), el("p", "q")}), el("b", "b")};
    const std::vector<std::string> before = {".k p{color:#c00}", "b{color:#00c}"};
    const std::vector<std::string> after = {".k p{color:#c00}", "b{color:#0c0}"};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, before, kids, body);
    std::vector<element::ptr> made;
    CHECK(doc->replace_style_text(childAt(childAt(doc->root(), 0), 1), after[1], made));
    CHECK(doc->set_element_attribute(childAt(body, 0), "class", "k"));
    kids[0].attrs["class"] = "k";
    structureMatchesFresh(c, doc, after, kids, "a class change beside a sheet change");
}

// VENDOR.md edit 81 (final review C1): a new rule's tests against the elements count every step select takes into the
// session, and stop at its limit, as a build's matching does: a sibling chain that never matches recurses over every
// earlier sibling, so counting one step per test let one sheet edit run unbounded in the commit.
static void testSheetTestsCountIntoTheSession() {
    std::vector<Spec> kids;
    for (int n = 0; n < 60; n++) kids.push_back(el("i", "i", {{"class", "a"}}));
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, std::vector<std::string>{"i{color:#c00}"}, kids, body);
    constexpr int64_t limit = 20000;
    doc->begin_selector_steps(limit);
    // A sheet of its own: the first keeps its rules, so only the new rule's tests run (nothing holds a lost rule).
    CHECK(doc->insert_subtree(childAt(doc->root(), 0), 1, build(doc, el("style", ".z~.a~.a~.a~.a{color:#00c}"))));
    doc->commit_patch();
    const int64_t used = doc->end_selector_steps();
    if (used <= limit) std::printf("  %lld steps counted under a %lld limit\n", (long long)used, (long long)limit);
    CHECK(used > limit);
    {
        // A class change beside a sheet change: the commit's attribute reach tests the rules naming the class against the
        // reach (here a kept sheet's chain), in a counted pass too.
        PaintContainer c2;
        element::ptr body2;
        const std::vector<Spec> held = {el("div", "", {{"id", "d"}}, kids)};
        auto doc2 = structureDocument(c2, std::vector<std::string>{".k .z~.a~.a~.a~.a{color:#00c}", "b{color:#c00}"}, held, body2);
        doc2->begin_selector_steps(limit);
        std::vector<element::ptr> made2;
        CHECK(doc2->replace_style_text(childAt(childAt(doc2->root(), 0), 1), "b{color:#0c0}", made2));
        CHECK(doc2->set_element_attribute(childAt(body2, 0), "class", "k"));
        doc2->commit_patch();
        const int64_t used2 = doc2->end_selector_steps();
        if (used2 <= limit) std::printf("  %lld steps counted under a %lld limit beside a class change\n", (long long)used2, (long long)limit);
        CHECK(used2 > limit);
    }
    {
        // A state flip with no sheet change (edit 75): the rules naming the state tested over its reach, counted too.
        PaintContainer c3;
        element::ptr body3;
        auto doc3 = structureDocument(c3, std::vector<std::string>{".z~.a:hover~.a~.a~.a{color:#00c}"}, kids, body3);
        doc3->begin_selector_steps(limit);
        CHECK(doc3->set_pseudo_classes({{childAt(body3, 0), {{litehtml::_hover_, true}}}}));
        doc3->commit_patch();
        const int64_t used3 = doc3->end_selector_steps();
        if (used3 <= limit) std::printf("  %lld steps counted under a %lld limit for a state flip\n", (long long)used3, (long long)limit);
        CHECK(used3 > limit);
    }
}

// VENDOR.md edit 81: a <style>'s text changed, a <style> inserted or removed: the sheets change in place, as a build with
// the new sheets makes the document.
static void testSheetChangesMatchFresh() {
    const std::vector<Spec> kids = {el("p", "p", {{"class", "a b"}}), el("ol", "", {}, {el("li", "a"), el("li", "b")})};
    const char* counters = "li{counter-increment:n} li::before{content:counter(n)}";
    struct TextCase {
        std::string from, to;
        bool paintOnly;
        const char* what;
    };
    const TextCase texts[] = {
        {"p{color:#c00}", "p{color:#c00} .a{display:none}", false, "a rule added"},
        {"p{color:#c00} .a{display:none}", "p{color:#c00}", false, "a rule removed"},
        {".a{color:#c00} .b{color:#00c}", ".b{color:#00c} .a{color:#c00}", true, "two equal rules swapped"},
        {"p{color:#c00}", "p{color:#00c}", true, "a colour changed"},
        {"p{color:#c00}", "@media (min-width:100px){p{display:none}} p{color:#c00}", false, "an @media block added"},
        {"p{color:#c00}", std::string("p{color:#c00} ") + counters, false, "counters added"},
        {std::string("p{color:#c00} ") + counters, "p{color:#c00}", false, "counters removed"},
        {"p{color:#c00}", "", false, "a sheet emptied"},
        {"", "p::before{content:'x'}", false, "an empty sheet filled"},
    };
    for (const TextCase& k : texts) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, std::vector<std::string>{k.from}, kids, body);
        auto style = childAt(childAt(doc->root(), 0), 0);
        std::vector<element::ptr> made;
        CHECK(doc->replace_style_text(style, k.to, made));
        doc->commit_patch();
        if (k.paintOnly && !doc->rebuild_reason().empty()) std::printf("  %s: replaced (%s)\n", k.what, doc->rebuild_reason().c_str());
        CHECK(!k.paintOnly || doc->rebuild_reason().empty());
        structureMatchesFresh(c, doc, std::vector<std::string>{k.to}, kids, k.what);
    }
    {
        // A second <style> inserted before the first and after it, then removed; and a sheet in the body changed.
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> withBody = kids;
        withBody.insert(withBody.begin(), el("style", "li{color:#00c}"));
        auto doc = structureDocument(c, std::vector<std::string>{"p{color:#c00}"}, withBody, body);
        auto head = childAt(doc->root(), 0);
        CHECK(doc->insert_subtree(head, 0, build(doc, el("style", "p{color:#00c;padding:1px}"))));
        structureMatchesFresh(c, doc, std::vector<std::string>{"p{color:#00c;padding:1px}", "p{color:#c00}"}, withBody,
                              "a <style> inserted before the first");
        CHECK(doc->insert_subtree(head, 2, build(doc, el("style", "p{color:#0c0}"))));
        structureMatchesFresh(c, doc,
                              std::vector<std::string>{"p{color:#00c;padding:1px}", "p{color:#c00}", "p{color:#0c0}"},
                              withBody, "a <style> inserted after it");
        CHECK(doc->remove_subtree(childAt(head, 0)));
        CHECK(doc->remove_subtree(childAt(head, 1)));
        structureMatchesFresh(c, doc, std::vector<std::string>{"p{color:#c00}"}, withBody, "both removed");
        std::vector<element::ptr> made;
        CHECK(doc->replace_style_text(childAt(body, 0), "li{color:#0c0;margin:2px}", made));
        CHECK(made.size() == 1);
        withBody[0] = el("style", "li{color:#0c0;margin:2px}");
        structureMatchesFresh(c, doc, std::vector<std::string>{"p{color:#c00}"}, withBody, "a sheet in the body changed");
        CHECK(doc->insert_subtree(body, 1, build(doc, el("div", "", {}, {el("style", counters), el("i", "i")}))));
        withBody.insert(withBody.begin() + 1, el("div", "", {}, {el("style", counters), el("i", "i")}));
        structureMatchesFresh(c, doc, std::vector<std::string>{"p{color:#c00}"}, withBody, "a subtree holding a <style>");
        CHECK(doc->remove_subtree(childAt(body, 1)));
        withBody.erase(withBody.begin() + 1);
        structureMatchesFresh(c, doc, std::vector<std::string>{"p{color:#c00}"}, withBody, "the subtree removed");
    }
}

// VENDOR.md edit 82: the document element replaced in place: the old tree goes as a removal does, the new one is styled
// fresh with its sheets and the root declarations, as a build of the new tree makes the document.
static void testRootReplacementMatchesFresh() {
    const std::vector<Spec> kids = {el("p", "p", {{"class", "a"}}), el("ol", "", {}, {el("li", "a"), el("li", "b")})};
    const std::vector<std::string> sheets = {
        ":root{--k:#c00} p{color:var(--k)} li{counter-increment:n} li::before{content:counter(n)}"};
    const std::vector<Spec> next = {el("p", "new", {{"class", "a"}}),
                                    el("ul", "", {}, {el("li", "x"), el("li", "y"), el("li", "z")}), el("div", "d")};
    PaintContainer c;
    c.rootDeclarations = "--tg:#00c;color:var(--tg)";
    element::ptr body;
    auto doc = structureDocument(c, std::vector<std::string>{"p{color:#0c0}"}, kids, body);
    element::ptr nextBody;
    auto root = structureRoot(doc, sheets, next, nextBody);
    CHECK(doc->can_replace_root(root));
    CHECK(doc->replace_root(root));
    doc->commit_patch();
    CHECK(doc->root() == root);
    // The old tree's pieces count while anything holds them.
    body.reset();
    structureMatchesFresh(c, doc, sheets, next, "the document element replaced");
    // And by a tree with no sheet: the old tree's goes with it.
    auto bare = structureRoot(doc, {}, kids, body);
    CHECK(doc->replace_root(bare));
    doc->commit_patch();
    root.reset();
    nextBody.reset();
    structureMatchesFresh(c, doc, std::vector<std::string>{}, kids, "replaced by a tree with no sheet");
    // A root already in the document, or one with a parent, is refused.
    CHECK(!doc->can_replace_root(bare));
    CHECK(!doc->can_replace_root(childAt(bare, 1)));
}

// VENDOR.md edit 76: a predicate that refuses names why (document::refusal()).
static void testRefusalsSayWhy() {
    auto said = [](const litehtml::document::ptr& doc, const char* want, const char* what) {
        const std::string got = doc->refusal();
        if (got != want) std::printf("  %s: refused for \"%s\", want \"%s\"\n", what, got.c_str(), want);
        CHECK(got == want);
    };
    {
        // Counters refuse nothing (edit 78).
        const char* sheet = "li{counter-increment:n} li::before{content:counter(n)}";
        std::vector<Spec> kids = {el("div", "d", {{"id", "d"}}), el("ul", "", {}, {el("li", "a")})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        auto d = doc->root()->select_one("#d");
        CHECK(d && doc->set_element_attribute(d, "class", "x"));
        kids[0].attrs["class"] = "x";
        structureMatchesFresh(c, doc, sheet, kids, "a class beside counters");
    }
    {
        PaintContainer c;
        element::ptr body;
        // Edit 84: an insertion beside ::before content at the text cap is made, and the commit's replay cuts as a build.
        // The document's own text is under the cap (cutting it is the caller's walk): 9,997 pieces, the sheet's and "p".
        std::string words;
        for (int n = 0; n < 4999; n++) words += n ? " w" : "w";
        std::vector<Spec> kids = {el("p", words.c_str()), el("p", "p")};
        auto doc = structureDocument(c, "p::before{content:'x'}", kids, body);
        CHECK(doc->text_limited());
        CHECK(doc->insert_subtree(body, 0, build(doc, el("p", "new"))));
        kids.insert(kids.begin(), el("p", "new"));
        structureMatchesFresh(c, doc, "p::before{content:'x'}", kids, "an insertion beside ::before content at the text cap");
    }
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "p{color:#c00}", {el("p", "p")}, body);
        CHECK(!doc->can_insert_subtree(body, 0, build(doc, el("body", "b"))));
        said(doc, "a document-level element", "a <body> inserted");
        CHECK(!doc->can_remove_subtree(doc->root()));
        said(doc, "an invalid subtree", "the root removed");
    }
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "td{padding:1px}",
                                     {el("table", "", {}, {el("tbody", "", {}, {el("tr", "", {}, {el("td", "c", {{"id", "td"}})})})})},
                                     body);
        auto td = doc->root()->select_one("#td");
        CHECK(td != nullptr);
        if (td) {
            litehtml::string_map attrs = std::static_pointer_cast<litehtml::html_tag>(td)->attributes();
            attrs["colspan"] = "1000";
            attrs["rowspan"] = "1000";
            CHECK(doc->can_set_element_attributes(td, attrs)); // edit 84: the commit's recount cuts the cells
        }
    }
    {
        const char* sheet = "#t:hover{counter-increment:n} p::before{content:counter(n)}";
        const std::vector<Spec> kids = {el("p", "one", {{"id", "t"}}), el("p", "two")};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        auto t = doc->root()->select_one("#t");
        CHECK(t && doc->set_pseudo_classes({{t, {{litehtml::_hover_, true}}}}));
        pseudoMatchesFresh(c, doc, sheet, kids, {"t"}, "a hover beside counters");
    }
    // The caps are no refusal (edit 84): elements counted up to 19,995 (the external build counts its own nowhere) beside
    // the 4 pseudo-elements, one short of the cap, which the hover's reach (a <p>, two pseudo-elements) would pass.
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "p::before{content:'x'} p::after{content:'y'} p:hover{color:#c00}",
                                     {el("p", "one", {{"id", "t"}}), el("p", "two")}, body);
        for (int n = 0; n < 19995; n++) CHECK(doc->external_element_allowed(2));
        auto t = doc->root()->select_one("#t");
        CHECK(t && doc->can_set_pseudo_classes({{t, {{litehtml::_hover_, true}}}}));
        CHECK(!doc->pseudo_limited());
    }
    {
        PaintContainer c;
        element::ptr body;
        const char* sheet = "p::before{content:'x'} p:hover{color:#c00}";
        const std::vector<Spec> kids = {el("p", capWords().c_str()), el("p", "p", {{"id", "t"}})};
        auto doc = structureDocument(c, sheet, kids, body);
        CHECK(doc->text_limited());
        auto t = doc->root()->select_one("#t");
        CHECK(t && doc->set_pseudo_classes({{t, {{litehtml::_hover_, true}}}}));
        pseudoMatchesFresh(c, doc, sheet, kids, {"t"}, "a hover beside ::before content at the text cap");
    }
}

// VENDOR.md edit 21: a patched document holds the style bytes a fresh build of it holds, whatever patched it and however
// often: what leaves the tree and what is styled again gives back what it held.
static void testStyleBytesFollowPatches() {
    const char* families = "p{font-family:'A Long Family Name', 'Another Family Name', serif}";
    auto paragraphs = [] {
        return std::vector<Spec>{el("p", "one", {{"id", "a"}}), el("p", "two", {{"id", "b"}}), el("p", "three")};
    };
    {
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> kids = paragraphs();
        auto doc = structureDocument(c, families, kids, body);
        CHECK(doc->style_bytes_charged() > 0);
        CHECK(doc->remove_subtree(doc->root()->select_one("#b")));
        kids.erase(kids.begin() + 1);
        structureMatchesFresh(c, doc, families, kids, "a removal");
    }
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, families, paragraphs(), body);
        CHECK(replaceKids(doc, body, {build(doc, el("p", "new"))}));
        structureMatchesFresh(c, doc, families, {el("p", "new")}, "new children");
    }
    const char* vars = ":root{--k:#c00; --f:'A Long Family Name', serif} p{color:var(--k);font-family:var(--f)} .x{padding:1px}";
    auto wrapped = [](const char* cls) {
        litehtml::string_map attrs{{"id", "w"}};
        if (*cls) attrs["class"] = cls;
        return std::vector<Spec>{el("div", "", attrs, {el("p", "one"), el("p", "two")})};
    };
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, vars, wrapped(""), body);
        CHECK(doc->set_element_attribute(doc->root()->select_one("#w"), "class", "x"));
        structureMatchesFresh(c, doc, vars, wrapped("x"), "a class restyling var() splices below it");
    }
    const char* inherited = "#w{font-family:'A Long Family Name', 'Another Family Name', serif} .x{padding:1px}";
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, inherited, wrapped(""), body);
        CHECK(doc->set_element_attribute(doc->root()->select_one("#w"), "class", "x"));
        structureMatchesFresh(c, doc, inherited, wrapped("x"), "a class restyling an inherited string below it");
    }
    {
        const char* hover = "#t:hover{font-family:'A Long Family Name', serif}";
        std::vector<Spec> kids = {el("p", "one", {{"id", "t"}}), el("p", "two")};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, hover, kids, body);
        CHECK(doc->set_pseudo_classes({{doc->root()->select_one("#t"), {{litehtml::_hover_, true}}}}));
        pseudoMatchesFresh(c, doc, hover, kids, {"t"}, "a hover flip");
    }
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, vars, wrapped(""), body);
        auto w = doc->root()->select_one("#w");
        for (int i = 0; i < 500; i++) {
            CHECK(doc->set_element_attribute(w, "class", i % 2 == 0 ? "x" : nullptr));
            doc->commit_patch();
        }
        structureMatchesFresh(c, doc, vars, wrapped(""), "500 class toggles over var() splices");
    }
    // An inline style's var() is spliced again at every restyle (the style attribute is added again): what it held is
    // given back first.
    {
        const char* sheet = ":root{--f:'A Long Family Name', 'Another Family Name', serif} .x{padding:1px}";
        auto inline_var = [](const char* cls) {
            litehtml::string_map attrs{{"id", "w"}};
            if (*cls) attrs["class"] = cls;
            return std::vector<Spec>{el("div", "", attrs, {el("p", "one", {{"style", "font-family:var(--f)"}})})};
        };
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, inline_var(""), body);
        auto w = doc->root()->select_one("#w");
        for (int i = 0; i < 6; i++) {
            CHECK(doc->set_element_attribute(w, "class", i % 2 == 0 ? "x" : nullptr));
            doc->commit_patch();
        }
        structureMatchesFresh(c, doc, sheet, inline_var(""), "restyles of an inline var()");
    }
    // A ::before one rule makes and a content:none rule drops gives back what it held.
    {
        const char* sheet = "p::before{content:'x';font-family:'A Long Family Name', serif} p.off::before{content:none}";
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, {el("p", "x", {{"id", "p"}})}, body);
        auto p = doc->root()->select_one("#p");
        for (int i = 0; i < 100; i++) {
            CHECK(doc->set_element_attribute(p, "class", i % 2 == 0 ? "off" : nullptr));
            doc->commit_patch();
        }
        structureMatchesFresh(c, doc, sheet, {el("p", "x", {{"id", "p"}})}, "100 toggles of a content:none rule");
    }
}

// The animated style (edit 27) for "style": the same declarations as a second inline style; nothing for another attribute.
static const char* animated_attr(const char* attr) {
    return std::string(attr) == "style" ? litehtml::animated_style_attribute : nullptr;
}

// VENDOR.md edit 17: an inline style with custom properties and var() is patched. A restyle substitutes no var() again
// (subst_vars replaces them in the style), so the commit matches again the var() readers below an element whose custom
// properties may have changed, whether they were declared inline or by :hover.
static void testCustomPropertiesInInlineStyle() {
    const char* sheet = "p{color:var(--k, #000)} .dark{--k:#fff} #w:hover{--k:#0a0}";
    auto page = [](const char* attr, const char* parent, const char* child) {
        litehtml::string_map w{{"id", "w"}}, p{{"id", "p"}};
        if (*parent) w[attr] = parent;
        if (*child) p[attr] = child;
        return std::vector<Spec>{el("div", "", w, {el("p", "one", p), el("span", "two")})};
    };
    struct Case {
        const char* id;
        const char* attr;
        const char* parentBefore;
        const char* childBefore;
        const char* value;
        const char* what;
    };
    const Case cases[] = {
        {"w", "style", "--k:#c00", "", "--k:#00f", "a parent's custom property under a child's var()"},
        {"p", "style", "--k:#00f", "", "color:var(--k, #c00)", "a child's var() in its own style"},
        {"p", "style", "", "", "--g:3px;padding:var(--g)", "a custom property and its var() on one element"},
        {"p", "style", "", "", "--d:none;display:var(--d, block)", "a display from a var() (a replacement)"},
    };
    for (const Case& k : cases) {
        for (const char* attr : {k.attr, animated_attr(k.attr)}) {
            if (!attr) continue;
            PaintContainer c;
            element::ptr body;
            auto doc = structureDocument(c, sheet, page(attr, k.parentBefore, k.childBefore), body);
            auto target = doc->root()->select_one(std::string("#") + k.id);
            CHECK(target != nullptr);
            if (!target) continue;
            const bool set = doc->set_element_attribute(target, attr, k.value);
            if (!set) std::printf("  refused (%s): %s\n", doc->refusal(), k.what);
            CHECK(set);
            const bool parent = std::string(k.id) == "w";
            const std::string what = std::string(k.what) + (std::string(attr) == k.attr ? "" : " (animated)");
            structureMatchesFresh(c, doc, sheet,
                                  page(attr, parent ? k.value : k.parentBefore, parent ? k.childBefore : k.value),
                                  what.c_str());
        }
    }
    // A hover that sets the custom property.
    {
        std::vector<Spec> kids = page("style", "", "");
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        CHECK(doc->set_pseudo_classes({{doc->root()->select_one("#w"), {{litehtml::_hover_, true}}}}));
        pseudoMatchesFresh(c, doc, sheet, kids, {"w"}, "a hover declaring the parent's custom property");
    }
    // A paint-only hover on an element declaring a custom property, whose readers have ::before content: the commit
    // matches the readers again, and their render subtrees are replaced (alone, and beside a structure change).
    for (const bool structure : {false, true}) {
        const char* content = "p{color:var(--k, #000)} p::before{content:'*'} #w:hover{outline:1px solid #f0f}";
        std::vector<Spec> kids = page("style", "--k:#c00", "");
        kids.push_back(el("div", "x", {{"id", "d"}}));
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, content, kids, body);
        CHECK(doc->set_pseudo_classes({{doc->root()->select_one("#w"), {{litehtml::_hover_, true}}}}));
        if (structure) {
            auto d = doc->root()->select_one("#d");
            CHECK(doc->insert_subtree(d, d->children().size(), build(doc, el("b", "y"))));
            kids.back().kids.push_back(el("b", "y"));
        }
        pseudoMatchesFresh(c, doc, content, kids, {"w"},
                           structure ? "a hover beside a structure change, over readers with ::before content"
                                     : "a hover over readers with ::before content");
    }
}

// VENDOR.md edit 77: an attribute change whose names a rule reads beyond the element (in an ancestor position, or with
// sibling selectors in the sheets) matches again what they reach, each element whose match by a rule naming a changed
// name differs, as a document built with the change.
static void testAttributeChangeRematchesItsReach() {
    struct Case {
        const char* sheet;
        std::vector<Spec> before;
        const char* name;
        const char* value;
        std::vector<Spec> after;
        const char* what;
    };
    const Case cases[] = {
        {".a p{display:none}", {el("div", "", {{"id", "t"}}, {el("p", "x"), el("span", "y")})}, "class", "a",
         {el("div", "", {{"id", "t"}, {"class", "a"}}, {el("p", "x"), el("span", "y")})}, "a class an ancestor position names"},
        {".x + .y{color:#0a0}", {el("p", "one", {{"id", "t"}}), el("p", "two", {{"class", "y"}})}, "class", "x",
         {el("p", "one", {{"id", "t"}, {"class", "x"}}), el("p", "two", {{"class", "y"}})}, "the next sibling"},
        {"p:nth-last-child(1 of .k){color:#c00}", {el("p", "one", {{"class", "k"}}), el("p", "two", {{"id", "t"}})}, "class",
         "k", {el("p", "one", {{"class", "k"}}), el("p", "two", {{"id", "t"}, {"class", "k"}})}, "an earlier sibling"},
        {"[data-k] span{padding:1px}", {el("div", "", {{"id", "t"}}, {el("span", "s")})}, "data-k", "1",
         {el("div", "", {{"id", "t"}, {"data-k", "1"}}, {el("span", "s")})}, "an attribute an ancestor position names"},
        {"#k1 li{margin:3px}", {el("ul", "", {{"id", "t"}}, {el("li", "a")})}, "id", "k1",
         {el("ul", "", {{"id", "k1"}}, {el("li", "a")})}, "an id an ancestor position names"},
        {"a:link span{color:#00f} span{color:#000}", {el("a", "", {{"id", "t"}, {"href", "#"}}, {el("span", "s")})}, "href",
         nullptr, {el("a", "", {{"id", "t"}}, {el("span", "s")})}, "an href under a:link"},
        {"details[open] p{color:#c00}", {el("details", "", {{"id", "t"}}, {el("summary", "s"), el("p", "p")})}, "open", "",
         {el("details", "", {{"id", "t"}, {"open", ""}}, {el("summary", "s"), el("p", "p")})}, "details[open]"},
        {".big p{display:flex}", {el("div", "", {{"id", "t"}}, {el("p", "", {}, {el("span", "a"), el("span", "b")})})}, "class",
         "big", {el("div", "", {{"id", "t"}, {"class", "big"}}, {el("p", "", {}, {el("span", "a"), el("span", "b")})})},
         "a descendant's display flips"},
        {".dark{--k:#fff} p{color:var(--k, #000)}", {el("div", "", {{"id", "t"}}, {el("p", "x")})}, "class", "dark",
         {el("div", "", {{"id", "t"}, {"class", "dark"}}, {el("p", "x")})}, "a class declaring a custom property"},
    };
    for (const Case& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, k.sheet, k.before, body);
        auto t = doc->root()->select_one("#t");
        CHECK(t != nullptr);
        if (!t) continue;
        const bool set = doc->set_element_attribute(t, k.name, k.value);
        if (!set) std::printf("  refused (%s): %s\n", doc->refusal(), k.what);
        CHECK(set);
        structureMatchesFresh(c, doc, k.sheet, k.after, k.what);
    }
    // An attribute change and a pseudo-class flip in one session that one rule reads together.
    {
        const char* sheet = ".open:hover .x{display:none}";
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, {el("div", "", {{"id", "t"}}, {el("span", "x", {{"class", "x"}}), txt(" y")})},
                                     body);
        auto t = doc->root()->select_one("#t");
        CHECK(t && doc->set_element_attribute(t, "class", "open"));
        CHECK(t && doc->set_pseudo_classes({{t, {{litehtml::_hover_, true}}}}));
        pseudoMatchesFresh(c, doc, sheet, {el("div", "", {{"id", "t"}, {"class", "open"}}, {el("span", "x", {{"class", "x"}}), txt(" y")})},
                           {"t"}, "a class and a hover one rule reads together");
    }
    // Many siblings changed in one session under a sibling selector reach their parent's children once; a changed name
    // no rule names reaches nothing.
    {
        const char* sheet = ".x + .y{color:#0a0}";
        std::vector<Spec> kids;
        for (int n = 0; n < 200; n++) kids.push_back(el("i", "i"));
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        std::vector<litehtml::string_map> wanted(body->children().size());
        std::vector<std::pair<element::ptr, const litehtml::string_map*>> changes, unnamed;
        std::vector<litehtml::string_map> data(body->children().size());
        size_t at = 0;
        for (const auto& child : body->children()) {
            auto tag = std::dynamic_pointer_cast<litehtml::html_tag>(child);
            if (!tag) { at++; continue; }
            wanted[at] = tag->attributes();
            wanted[at]["class"] = "x";
            data[at] = tag->attributes();
            data[at]["data-q"] = "1";
            changes.emplace_back(child, &wanted[at]);
            unnamed.emplace_back(child, &data[at]);
            at++;
        }
        uint64_t steps = doc->predicate_steps();
        doc->attribute_reach(changes);
        const uint64_t walked = doc->predicate_steps() - steps;
        const uint64_t nodes = 2 * kids.size() + 1;   // the <i>s, their texts, the body
        if (walked > 2 * nodes) std::printf("  %llu steps for %zu sibling changes over %llu nodes\n", (unsigned long long)walked, changes.size(), (unsigned long long)nodes);
        CHECK(walked <= 2 * nodes);
        steps = doc->predicate_steps();
        CHECK(doc->attribute_reach(unnamed).empty());
        CHECK(doc->predicate_steps() - steps <= nodes);
    }
    // Nested changes reach once: each element of the outer subtree visited once, and the inner one once more.
    {
        const char* sheet = ".a p{color:#c00}";
        std::vector<Spec> kids = {el("div", "", {{"id", "o"}}, {el("div", "", {{"id", "i"}}, {el("p", "x"), txt(" y")}), el("span", "z")})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        auto o = doc->root()->select_one("#o");
        auto i = doc->root()->select_one("#i");
        CHECK(o && i);
        if (o && i) {
            uint64_t nodes = 0;
            std::vector<element::ptr> stack{o};
            while (!stack.empty()) {
                element::ptr next = stack.back();
                stack.pop_back();
                nodes++;
                for (const auto& child : next->children()) stack.push_back(child);
            }
            litehtml::string_map wantedI = std::static_pointer_cast<litehtml::html_tag>(i)->attributes();
            litehtml::string_map wantedO = std::static_pointer_cast<litehtml::html_tag>(o)->attributes();
            wantedI["class"] = "a";
            wantedO["class"] = "a";
            const uint64_t steps = doc->predicate_steps();
            doc->attribute_reach({{i, &wantedI}, {o, &wantedO}});
            // Each change a step (its names compared), #o's subtree's nodes once each, and #i once more.
            if (doc->predicate_steps() - steps != nodes + 3) std::printf("  steps %llu, nodes %llu\n", (unsigned long long)(doc->predicate_steps() - steps), (unsigned long long)nodes);
            CHECK(doc->predicate_steps() - steps == nodes + 3);
            CHECK(doc->set_element_attribute(i, "class", "a"));
            CHECK(doc->set_element_attribute(o, "class", "a"));
            structureMatchesFresh(c, doc, sheet,
                                  {el("div", "", {{"id", "o"}, {"class", "a"}},
                                      {el("div", "", {{"id", "i"}, {"class", "a"}}, {el("p", "x"), txt(" y")}), el("span", "z")})},
                                  "two nested classes in one session");
        }
    }
}

// VENDOR.md edit 17: a <table>'s presentational attributes (parse_attributes maps them to styles) and a class that
// changes its display are patched, each as a document built with it.
static void testTableAttributesMatchFresh() {
    auto table = [](const litehtml::string_map& attrs) {
        litehtml::string_map with = attrs;
        with["id"] = "t";
        return std::vector<Spec>{el("table", "", with, {el("tbody", "", {}, {el("tr", "", {}, {el("td", "c")})})}), el("p", "after")};
    };
    const char* tableSheet = ".t{display:block}";
    const std::pair<const char*, const char*> changes[] = {
        {"border", "2"}, {"bgcolor", "#ccc"}, {"width", "120"}, {"cellspacing", "4"}, {"class", "t"}};
    for (const auto& [name, value] : changes) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, tableSheet, table({}), body);
        const bool set = doc->set_element_attribute(doc->root()->select_one("#t"), name, value);
        if (!set) std::printf("  refused (%s): a table's %s\n", doc->refusal(), name);
        CHECK(set);
        structureMatchesFresh(c, doc, tableSheet, table({{name, value}}), name);
    }
}

// VENDOR.md edits 16, 18, 94: structure and text inside an <svg>, which paints its subtree itself (its render item an
// image), change no render item: each equals a document built with the change, and nothing is replaced or linked.
static void testStructureInsideAnSvg() {
    auto svg = [](std::vector<Spec> shapes) {
        return std::vector<Spec>{el("svg", "", {{"id", "s"}, {"width", "40"}, {"height", "40"}, {"viewBox", "0 0 40 40"}}, std::move(shapes)),
                                 el("p", "after")};
    };
    auto circle = [](const char* id, const char* cx) {
        return el("circle", "", {{"id", id}, {"cx", cx}, {"cy", "10"}, {"r", "5"}, {"fill", "red"}});
    };
    auto rect = [] { return el("rect", "", {{"x", "20"}, {"y", "20"}, {"width", "5"}, {"height", "5"}, {"fill", "blue"}}); };
    auto label = [](const char* text) { return el("text", "", {{"id", "tx"}, {"x", "2"}, {"y", "35"}}, {txt(text)}); };
    struct Case {
        std::vector<Spec> before;
        std::function<bool(const litehtml::document::ptr&)> change;
        std::vector<Spec> after;
        const char* what;
    };
    const Case cases[] = {
        {svg({circle("a", "10")}),
         [&](const litehtml::document::ptr& doc) { return doc->insert_subtree(doc->root()->select_one("#s"), 0, build(doc, circle("b", "30"))); },
         svg({circle("b", "30"), circle("a", "10")}), "a circle inserted"},
        {svg({circle("a", "10"), circle("b", "30")}),
         [&](const litehtml::document::ptr& doc) { return doc->remove_subtree(doc->root()->select_one("#b")); },
         svg({circle("a", "10")}), "a circle removed"},
        {svg({circle("a", "10")}),
         [&](const litehtml::document::ptr& doc) {
             return doc->insert_subtree(doc->root()->select_one("#s"), 1, build(doc, el("g", "", {{"id", "g"}}, {rect()})));
         },
         svg({circle("a", "10"), el("g", "", {{"id", "g"}}, {rect()})}), "a <g> with a <rect> inserted"},
        {svg({el("g", "", {{"id", "g"}}, {rect()})}),
         [&](const litehtml::document::ptr& doc) {
             return replaceKids(doc, doc->root()->select_one("#g"), {build(doc, circle("a", "10")), build(doc, rect())});
         },
         svg({el("g", "", {{"id", "g"}}, {circle("a", "10"), rect()})}), "a <g>'s new children"},
        {svg({label("hi")}),
         [&](const litehtml::document::ptr& doc) {
             auto text = doc->root()->select_one("#tx");
             std::vector<element::ptr> pieces;
             return text && doc->replace_text(text, 0, text->children().size(), "bye now", pieces);
         },
         svg({label("bye now")}), "an svg <text>'s data"},
        {svg({el("use", "", {{"href", "#c"}})}),
         [&](const litehtml::document::ptr& doc) { return doc->insert_subtree(doc->root()->select_one("#s"), 0, build(doc, circle("c", "20"))); },
         svg({circle("c", "20"), el("use", "", {{"href", "#c"}})}), "a <use>'s target inserted"},
    };
    for (const Case& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", k.before, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        const bool changed = k.change(doc);
        if (!changed) std::printf("  refused (%s): %s\n", doc->refusal(), k.what);
        CHECK(changed);
        structureMatchesFresh(c, doc, "", k.after, k.what);
        CHECK(observer.replaced.empty() && observer.linked.empty() && observer.unlinked.empty());
        doc->set_render_observer(nullptr);
    }
}

// VENDOR.md edit 17: a ::before or ::after that reads var() follows its ancestors' custom properties, though its owner
// reads none: the owner is matched again (its subtree replaced here, by the custom property's change above it).
static void testPseudoElementsReadingVar() {
    const char* sheet = ".dark{--k:#c00} #w:hover{--k:#0a0} p::before{content:'B';color:var(--k,#000)}";
    auto page = [](const litehtml::string_map& attrs) {
        litehtml::string_map w = attrs;
        w["id"] = "w";
        return std::vector<Spec>{el("div", "", w, {el("p", "x")})};
    };
    const std::pair<const char*, const char*> changes[] = {{"class", "dark"}, {"style", "--k:#00f"}};
    for (const auto& [name, value] : changes) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, page({}), body);
        CHECK(doc->set_element_attribute(doc->root()->select_one("#w"), name, value));
        structureMatchesFresh(c, doc, sheet, page({{name, value}}), name);
    }
    {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, page({}), body);
        CHECK(doc->set_pseudo_classes({{doc->root()->select_one("#w"), {{litehtml::_hover_, true}}}}));
        pseudoMatchesFresh(c, doc, sheet, page({}), {"w"}, "a hover declaring the custom property a ::before reads");
    }
}

// Twidget edit 84: a document built as WidgetRuntime builds one: every element counted by external_element_allowed, its
// text through append_text (which asks the piece cap), then finalized and laid out.
static void countedKid(const litehtml::document::ptr& doc, const element::ptr& parent, const Spec& spec, int depth) {
    if (!doc->external_element_allowed(depth)) return;
    auto e = make(doc, spec.tag.c_str(), spec.attrs);
    add(doc, parent, e);
    if (!spec.text.empty()) text(doc, e, spec.text.c_str());
    for (const Spec& kid : spec.kids) {
        if (kid.tag.empty()) text(doc, e, kid.text.c_str());
        else countedKid(doc, e, kid, depth + 1);
    }
}

static litehtml::document::ptr countedDocument(PaintContainer& c, const std::vector<std::string>& sheets,
                                               const std::vector<Spec>& kids) {
    auto doc = std::make_shared<litehtml::document>(&c);
    doc->set_document_mode(litehtml::no_quirks_mode);
    doc->external_element_allowed(0);
    auto root = make(doc, "html");
    doc->external_element_allowed(1);
    auto head = make(doc, "head");
    add(doc, root, head);
    for (const std::string& sheet : sheets) {
        doc->external_element_allowed(2);
        auto style = make(doc, "style");
        add(doc, head, style);
        if (!sheet.empty()) text(doc, style, sheet.c_str());
    }
    doc->external_element_allowed(1);
    auto body = make(doc, "body", {{"style", "margin:0"}});
    add(doc, root, body);
    for (const Spec& kid : kids) {
        if (kid.tag.empty()) text(doc, body, kid.text.c_str());
        else countedKid(doc, body, kid, 2);
    }
    doc->finalize_from_external_root(root, litehtml::telegram_master_css());
    doc->render(litehtml::pixel_t(200.0f));
    return doc;
}

// Commits and lays out `doc`, then compares it with countedDocument(kids): placements, height, everything painted, and
// litehtml's counts and caps (pieces, elements, pseudo-elements, style bytes, and which caps were reached).
static bool replayMatchesFresh(PaintContainer& c, const litehtml::document::ptr& doc, const std::vector<std::string>& sheets,
                               const std::vector<Spec>& kids, const std::string& what) {
    doc->commit_patch();
    doc->render(litehtml::pixel_t(200.0f));
    PaintContainer fresh;
    auto reference = countedDocument(fresh, sheets, kids);
    const bool same = dump_of(doc) == dump_of(reference) && float(doc->height()) == float(reference->height()) &&
                      painted(c, doc) == painted(fresh, reference) && doc->text_elements() == reference->text_elements() &&
                      doc->build_elements() == reference->build_elements() &&
                      doc->pseudo_elements() == reference->pseudo_elements() &&
                      doc->style_bytes_charged() == reference->style_bytes_charged() &&
                      doc->text_limited() == reference->text_limited() && doc->pseudo_limited() == reference->pseudo_limited() &&
                      doc->style_bytes_limited() == reference->style_bytes_limited();
    if (!same) {
        std::printf("  differs from a build after %s: pieces %d/%d, elements %d/%d, pseudo %d/%d, style bytes %zu/%zu, "
                    "limited %d%d%d/%d%d%d, dump %s, painted %s\n",
                    what.c_str(), doc->text_elements(), reference->text_elements(), doc->build_elements(),
                    reference->build_elements(), doc->pseudo_elements(), reference->pseudo_elements(),
                    doc->style_bytes_charged(), reference->style_bytes_charged(), doc->text_limited(), doc->pseudo_limited(),
                    doc->style_bytes_limited(), reference->text_limited(), reference->pseudo_limited(),
                    reference->style_bytes_limited(), dump_of(doc) == dump_of(reference) ? "same" : "differs",
                    painted(c, doc) == painted(fresh, reference) ? "same" : "differs");
    }
    CHECK(same);
    return same;
}

// The range of `parent`'s text pieces (its generated children aside), for replace_text.
static std::pair<size_t, size_t> textRange(const element::ptr& parent) {
    size_t first = 0, count = 0, at = 0;
    for (const auto& child : parent->children()) {
        if (child->is_text()) {
            if (count == 0) first = at;
            count++;
        }
        at++;
    }
    return {first, count};
}

static std::string words(int n, const char* word = "w") {
    std::string out;
    for (int i = 0; i < n; i++) {
        if (i) out += ' ';
        out += word;
    }
    return out;
}

// Twidget edit 84 (Review Focus 2): one element matched by two ::before content rules at the text-piece cap. A build
// makes the second rule's content while the first's is alive, so the cap cuts it short; a text patch that moves the
// document text near the cap is followed by the replay, which cuts it where a build does.
static void testTwoContentRulesAtTheCapReplayAsABuild() {
    const std::vector<std::string> sheets = {"p.a::before{content:\"a1 a2\"} p.b::before{content:\"b1 b2 b3\"}"};
    const std::string filler = words(4993);
    auto kids = [&](const char* span) {
        return std::vector<Spec>{el("p", filler.c_str()), el("p", "x", {{"class", "a b"}}), el("span", span, {{"id", "s"}})};
    };
    PaintContainer c;
    auto doc = countedDocument(c, sheets, kids("s"));
    CHECK(!doc->text_limited());
    auto span = doc->root()->select_one("#s");
    const uint64_t replays = doc->generated_replays();
    std::vector<element::ptr> made;
    CHECK(doc->can_replace_text(span, 0, span->children().size(), "s t u v"));
    CHECK(doc->replace_text(span, 0, span->children().size(), "s t u v", made));
    replayMatchesFresh(c, doc, sheets, kids("s t u v"), "two content rules at the cap");
    CHECK(doc->text_limited());
    CHECK(doc->generated_replays() == replays + 1);
}

// Twidget edit 84: near a cap a patch is followed by the replay of the style pass in a build's order, so the generated
// content (::before, ::after, a form control's parts) is cut where a fresh build cuts it, whatever the patch's order.
static void testReplayFollowsBuildOrder() {
    // The text-piece cap: words inserted before ::before content, removed, and a text grown under it.
    {
        const std::vector<std::string> sheets = {"p::before{content:\"c1 c2 c3\"}"};
        const std::string filler = words(4980);
        std::vector<Spec> kids = {el("div", filler.c_str()), el("p", "one", {{"id", "one"}}), el("p", "two"), el("p", "three")};
        PaintContainer c;
        auto doc = countedDocument(c, sheets, kids);
        element::ptr body = doc->root()->select_one("body");
        auto inserted = build(doc, el("p", "a b c d", {{"id", "new"}}));
        CHECK(doc->can_insert_subtree(body, 0, inserted));
        CHECK(doc->insert_subtree(body, 0, inserted));
        inserted.reset();   // the piece counts compare what the documents hold
        kids.insert(kids.begin(), el("p", "a b c d", {{"id", "new"}}));
        replayMatchesFresh(c, doc, sheets, kids, "words inserted before the content");
        CHECK(doc->can_remove_subtree(doc->root()->select_one("#new")));
        CHECK(doc->remove_subtree(doc->root()->select_one("#new")));
        kids.erase(kids.begin());
        replayMatchesFresh(c, doc, sheets, kids, "the words removed");
        auto one = doc->root()->select_one("#one");
        std::vector<element::ptr> made;
        const auto [first, count] = textRange(one);
        CHECK(doc->replace_text(one, first, count, "one more words here", made));
        kids[1] = el("p", "one more words here", {{"id", "one"}});
        replayMatchesFresh(c, doc, sheets, kids, "a text grown under the content");
    }
    // The pseudo-element cap (edit 19): <i>s with two pseudo-elements each, 15 short of 20,000; three more fit and three
    // more cross it, and their removal brings back what was cut.
    {
        const std::vector<std::string> sheets = {"i::before,i::after{content:''}"};
        std::vector<Spec> is;
        for (int n = 0; n < 6660; n++) is.push_back(el("i"));
        std::vector<Spec> kids = {el("div", "", {{"id", "d"}}, is)};
        PaintContainer c;
        auto doc = countedDocument(c, sheets, kids);
        CHECK(!doc->pseudo_limited());
        auto d = doc->root()->select_one("#d");
        for (int round = 0; round < 2; round++) {
            for (int n = 0; n < 3; n++) {
                auto i = build(doc, el("i", "", {{"class", "added"}}));
                CHECK(doc->insert_subtree(d, 0, i));
                kids[0].kids.insert(kids[0].kids.begin(), el("i", "", {{"class", "added"}}));
            }
            replayMatchesFresh(c, doc, sheets, kids, round ? "past the pseudo-element cap" : "up to the pseudo-element cap");
        }
        CHECK(doc->pseudo_limited());
        for (int n = 0; n < 6; n++) {
            CHECK(doc->remove_subtree(doc->root()->select_one("i.added")));
            kids[0].kids.erase(kids[0].kids.begin());
        }
        replayMatchesFresh(c, doc, sheets, kids, "back under the pseudo-element cap");
        CHECK(!doc->pseudo_limited());
    }
    // A form control's parts (lh-*), made between the master and author passes, with content on one of them: an input's
    // type changed to range, then a text grown before it, near the text-piece cap.
    {
        const std::vector<std::string> sheets = {
            "lh-range-thumb::before{content:\"B1 B2 B3 B4 B5 B6 B7 B8 B9 B10\"} p::after{content:\"q1 q2\"}"};
        for (int fill : {4980, 4990, 4996}) {
            const std::string filler = words(fill);
            auto kids = [&](const char* type, const char* text) {
                return std::vector<Spec>{el("p", text, {{"id", "p"}}), el("div", filler.c_str()),
                                         el("input", "", {{"id", "in"}, {"type", type}}), el("p", "after")};
            };
            PaintContainer c;
            auto doc = countedDocument(c, sheets, kids("text", "a"));
            CHECK(doc->set_element_attribute(doc->root()->select_one("#in"), "type", "range"));
            replayMatchesFresh(c, doc, sheets, kids("range", "a"), "an input made a range at " + std::to_string(fill));
            auto p = doc->root()->select_one("#p");
            std::vector<element::ptr> made;
            const auto [first, count] = textRange(p);
            CHECK(doc->replace_text(p, first, count, "a b c", made));
            replayMatchesFresh(c, doc, sheets, kids("range", "a b c"), "a text grown before it at " + std::to_string(fill));
        }
    }
    // Counters read by content at the cap: an item inserted first renumbers every item after it.
    {
        const std::vector<std::string> sheets = {"ol{counter-reset:n} li{counter-increment:n} li::before{content:counter(n) \". \"}"};
        const std::string filler = words(4960);
        std::vector<Spec> items;
        for (int n = 0; n < 12; n++) items.push_back(el("li", "item"));
        std::vector<Spec> kids = {el("p", filler.c_str()), el("ol", "", {{"id", "ol"}}, items)};
        PaintContainer c;
        auto doc = countedDocument(c, sheets, kids);
        auto ol = doc->root()->select_one("#ol");
        auto li = build(doc, el("li", "first"));
        CHECK(doc->insert_subtree(ol, 0, li));
        kids[1].kids.insert(kids[1].kids.begin(), el("li", "first"));
        replayMatchesFresh(c, doc, sheets, kids, "an item inserted first, counters read by content at the cap");
    }
}

// Twidget edit 84 (Review Focus 3): a class that pushes the style bytes past 16 MiB, then its removal. The replay charges
// from zero in a build's order: the same elements lose their declarations as in a fresh build.
static void testStyleBytesReplayFromZero() {
    const std::string big(24000, 'a');
    // The class's declaration is larger than one element's, so it passes the budget whatever room is left.
    const std::vector<std::string> sheets = {"*{--big:" + big + "} .x{--more:" + std::string(30000, 'b') + "}"};
    auto kids = [](int elements, const char* cls) {
        std::vector<Spec> is;
        for (int n = 0; n < elements; n++) is.push_back(el("i"));
        litehtml::string_map attrs{{"id", "t"}};
        if (*cls) attrs["class"] = cls;
        return std::vector<Spec>{el("p", "target", attrs), el("div", "", {}, is)};
    };
    // Sized from a probe: the elements that leave room for three more of the --big declarations.
    int elements = 0;
    {
        PaintContainer probe;
        auto none = countedDocument(probe, sheets, kids(0, ""));
        PaintContainer probe2;
        auto hundred = countedDocument(probe2, sheets, kids(100, ""));
        const size_t perElement = (hundred->style_bytes_charged() - none->style_bytes_charged()) / 100;
        elements = int((litehtml::document::max_style_bytes - none->style_bytes_charged()) / perElement);
    }
    PaintContainer c;
    auto doc = countedDocument(c, sheets, kids(elements, ""));
    CHECK(!doc->style_bytes_limited());
    auto count = [&c] { return std::count(c.limits.begin(), c.limits.end(), std::string("style-bytes")); };
    CHECK(doc->set_element_attribute(doc->root()->select_one("#t"), "class", "x"));
    replayMatchesFresh(c, doc, sheets, kids(elements, "x"), "a class past the style budget");
    CHECK(doc->style_bytes_limited());
    // The container hears the cap each time a pass reaches it (the commit's own, the replay's); the caller posts a kind
    // once each time it is newly reached. Going back under reports nothing.
    const auto reported = count();
    CHECK(reported >= 1);
    CHECK(doc->set_element_attribute(doc->root()->select_one("#t"), "class", nullptr));
    replayMatchesFresh(c, doc, sheets, kids(elements, ""), "the class removed");
    CHECK(!doc->style_bytes_limited());
    CHECK(count() == reported);
}

// Twidget edit 84: a re-match whose generated content comes out equal changes nothing the cut reads, so no replay runs.
static void testPaintOnlyChangeDoesNotReplay() {
    const std::vector<std::string> sheets = {"p.a::before{content:\"a1 a2\"} p.b::before{content:\"b1 b2 b3\"}"};
    const std::string filler = words(4993);
    std::vector<Spec> kids = {el("p", filler.c_str()), el("p", "x", {{"class", "a b"}, {"id", "x"}}),
                              el("span", "s t u v", {{"id", "s"}})};
    PaintContainer c;
    auto doc = countedDocument(c, sheets, kids);
    CHECK(doc->text_limited());
    const uint64_t replays = doc->generated_replays();
    CHECK(doc->set_element_attribute(doc->root()->select_one("#x"), "style", "color:#c00"));
    kids[1].attrs["style"] = "color:#c00";
    replayMatchesFresh(c, doc, sheets, kids, "a paint-only change beside content at the cap");
    CHECK(doc->generated_replays() == replays);
}

// Edit 84: a build's master pass gives every <summary> its triangle before the author pass drops the .x ones, so a build
// holds them all at once. Near the text-piece cap that peak, not the content left after the author pass, decides where
// a build cuts: a text that brings the document text 50 short of the cap cuts the plain summaries' triangles.
static void testMasterContentCountsAtTheTextCap() {
    const std::vector<std::string> sheets = {"summary.x::before{content:none}"};
    auto kids = [&](int fill) {
        std::vector<Spec> k;
        k.push_back(el("p", words(fill).c_str(), {{"id", "p"}}));
        for (int n = 0; n < 100; n++) k.push_back(el("summary", "s", {{"class", "x"}}));
        for (int n = 0; n < 10; n++) k.push_back(el("summary", "t"));
        return k;
    };
    PaintContainer c;
    auto doc = countedDocument(c, sheets, kids(1000));
    CHECK(!doc->text_limited());
    const int fill = 1000 + (litehtml::document::max_text_elements - 50 - doc->document_text_pieces()) / 2;
    auto p = doc->root()->select_one("#p");
    const auto [first, count] = textRange(p);
    std::vector<element::ptr> made;
    CHECK(doc->can_replace_text(p, first, count, words(fill).c_str()));
    CHECK(doc->replace_text(p, first, count, words(fill).c_str(), made));
    made.clear();
    replayMatchesFresh(c, doc, sheets, kids(fill), "a text near the cap beside master content an author rule drops");
}

// The same at the pseudo-element cap: the master pass's triangles count toward 20,000 with the elements until the author
// pass drops them, so elements inserted near the cap cut the plain summaries' triangles in a build.
static void testMasterContentCountsAtThePseudoCap() {
    const std::vector<std::string> sheets = {"summary.x::before{content:none}"};
    // html, head, the <style>, body, the div and 110 summaries: the master pass's peak 20 short of 20,000.
    const int is = litehtml::document::max_external_elements - 20 - 110 - 115;
    std::vector<Spec> filler;
    for (int n = 0; n < is; n++) filler.push_back(el("i"));
    std::vector<Spec> kids = {el("div", "", {{"id", "d"}}, filler)};
    for (int n = 0; n < 100; n++) kids.push_back(el("summary", "s", {{"class", "x"}}));
    for (int n = 0; n < 10; n++) kids.push_back(el("summary", "t"));
    PaintContainer c;
    auto doc = countedDocument(c, sheets, kids);
    CHECK(!doc->pseudo_limited());
    auto d = doc->root()->select_one("#d");
    for (int n = 0; n < 30; n++) {
        CHECK(doc->insert_subtree(d, 0, build(doc, el("i", "", {{"class", "added"}}))));
        kids[0].kids.insert(kids[0].kids.begin(), el("i", "", {{"class", "added"}}));
    }
    replayMatchesFresh(c, doc, sheets, kids, "elements inserted near the cap beside master content an author rule drops");
}

// Edit 42: whether a subject positional rule reaches a parent's children is asked once per parent in a session, however
// many of its children the session removes: a cut that moves removes thousands under one parent in one patch.
static void testPositionParentsAreAskedOncePerSession() {
    for (const char* tag : {"li", "p"}) {
        const std::vector<std::string> sheets = {"li:first-child{color:#c00}"};
        std::vector<Spec> items;
        for (int n = 0; n < 2000; n++) items.push_back(el(tag, "x"));
        std::vector<Spec> kids = {el("ol", "", {{"id", "o"}}, items)};
        PaintContainer c;
        auto doc = countedDocument(c, sheets, kids);
        auto o = doc->root()->select_one("#o");
        const uint64_t before = doc->position_scans();
        {
            const litehtml::elements_list children = o->children();
            for (const auto& child : children) {
                if (!child->is_text()) CHECK(doc->remove_subtree(child));
            }
        }
        const uint64_t scans = doc->position_scans() - before;
        if (scans > 4000) std::printf("  %s: %llu children scanned for 2,000 removals\n", tag, (unsigned long long)scans);
        CHECK(scans <= 4000);
        kids[0].kids.clear();
        replayMatchesFresh(c, doc, sheets, kids, std::string("every ") + tag + " removed");
    }
    // A parent no rule reached is asked again once an element a rule names goes in: the second <li> inserted before the
    // first in one session takes :first-child from it.
    const std::vector<std::string> sheets = {"li:first-child{color:#c00}"};
    std::vector<Spec> kids = {el("ol", "", {{"id", "o"}})};
    PaintContainer c;
    auto doc = countedDocument(c, sheets, kids);
    auto o = doc->root()->select_one("#o");
    CHECK(doc->insert_subtree(o, 0, build(doc, el("li", "a"))));
    CHECK(doc->insert_subtree(o, 0, build(doc, el("li", "b"))));
    kids[0].kids = {el("li", "b"), el("li", "a")};
    replayMatchesFresh(c, doc, sheets, kids, "two <li>s inserted in one session");
}

// Edit 84: the replay's walks visit each node a bounded number of times, whatever the depth: an element whose ::after
// waits for its subtree is found without climbing from every element below it. Spines 200 deep with a leaf after each
// level's child are the shape where climbing costs the depth at every leaf.
static void testReplayWalksAreLinear() {
    const std::vector<std::string> sheets = {"s::before{content:'x'}"};
    std::function<Spec(int)> spine = [&](int level) {
        return level == 0 ? el("i") : el("i", "", {}, {spine(level - 1), el("u")});
    };
    auto kids = [&](int fill) {
        std::vector<Spec> k = {el("p", words(fill).c_str(), {{"id", "p"}}), el("s")};
        for (int n = 0; n < 15; n++) k.push_back(spine(200));
        return k;
    };
    PaintContainer c;
    auto doc = countedDocument(c, sheets, kids(1000));
    // The document's text grown to the cap: the ::before's piece is past it, and the commit replays.
    const int fill = 1000 + (litehtml::document::max_text_elements + 1 - doc->document_text_pieces()) / 2;
    auto p = doc->root()->select_one("#p");
    const auto [first, count] = textRange(p);
    std::vector<element::ptr> made;
    const uint64_t replays = doc->generated_replays();
    CHECK(doc->replace_text(p, first, count, words(fill).c_str(), made));
    made.clear();
    replayMatchesFresh(c, doc, sheets, kids(fill), "a word near the cap beside deep spines");
    CHECK(doc->generated_replays() == replays + 1);
    // The tree's nodes: its elements and its text pieces.
    const int64_t elements = doc->build_elements();
    const int64_t nodes = elements + doc->text_elements();
    if (doc->last_replay_visits() > 20 * nodes)
        std::printf("  the replay visited %lld nodes for %lld in the tree\n", (long long)doc->last_replay_visits(),
                    (long long)nodes);
    CHECK(doc->last_replay_visits() <= 20 * nodes);
    CHECK(doc->last_replay_weight() >= elements);
}

// Edit 85: fix_tables_layout's list of tabular render items is let go once the anonymous table boxes are made. Kept, it
// held the items a later init() replaced, and with them the text pieces under them: a <p> in a <div> straight under a
// <tr> (no <table>) kept its replaced text alive, one piece more than a fresh build counts.
static void testFixedTablesHoldNoReplacedText() {
    const std::vector<std::string> sheets = {".box{padding:2px;border:1px solid #000} .x{color:#c00}"};
    auto kids = [&](const char* inner) {
        return std::vector<Spec>{el("tbody", "", {}, {el("tr", "", {}, {el("td", "tb", {{"class", "x"}}),
                                                                          el("div", "", {{"class", "box"}}, {el("p", inner, {{"id", "p"}}), el("span", "s")})})}),
                                 el("q", "quote")};
    };
    PaintContainer c;
    auto doc = countedDocument(c, sheets, kids("inner"));
    auto p = doc->root()->select_one("#p");
    const auto [first, count] = textRange(p);
    std::vector<element::ptr> made;
    CHECK(doc->replace_text(p, first, count, "two words", made));
    made.clear();
    replayMatchesFresh(c, doc, sheets, kids("two words"), "a text in a <p> in a <div> straight under a <tr>");
}

// Edit 86: an inline-flex or inline-grid paints its children in its own stacking context, as an inline-block does, and
// the block and float passes do not reach them again: a block child is filled once and its shadow drawn once (a
// translucent one composited twice before), and a hit test at its centre finds it.
static void testAnInlineFlexPaintsItsChildrenOnce() {
    for (const char* display : {"inline-flex", "inline-grid"}) {
        const std::string sheet = std::string(".f{display:") + display + "} .b{display:block;width:20px;height:10px;"
                                  "background:#00aa00;box-shadow:0 0 0 1px rgba(0,0,0,.1)}";
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet.c_str(), {el("p", "", {}, {el("span", "", {{"class", "f"}}, {el("div", "", {{"class", "b"}, {"id", "b"}})})})}, body);
        const std::string paint = painted(c, doc);
        size_t fills = 0, shadows = 0;
        for (size_t at = paint.find("fill "); at != std::string::npos; at = paint.find("fill ", at + 1)) {
            fills += paint.compare(paint.find(' ', paint.find(' ', at) + 1) + 1, 10, "0.170.0.25") == 0;
        }
        for (size_t at = paint.find("shadow "); at != std::string::npos; at = paint.find("shadow ", at + 1)) shadows++;
        if (fills != 1 || shadows != 1) std::printf("  %s: %zu fills, %zu shadows\n%s", display, fills, shadows, paint.c_str());
        CHECK(fills == 1);
        CHECK(shadows == 1);
        auto b = doc->root()->select_one("#b");
        CHECK(b != nullptr);
        if (b) {
            const litehtml::position place = b->get_placement();
            const float x = float(place.x) + float(place.width) / 2, y = float(place.y) + float(place.height) / 2;
            CHECK(doc->root_render()->get_element_by_point(x, y, x, y, nullptr) == b);
        }
    }
}

// Edit 119: a box shadow says whether a `::before` or an `::after` drew it (shadow_paint::generated), block-level or
// inline, outset or inset; its element's own shadow does not.
static void testAPseudoElementsShadowSaysSo() {
    const char* sheet = ".s{box-shadow:0 0 0 2px #ff0000} .s::before{content:'';display:block;height:4px;"
                        "box-shadow:0 0 0 1px #0000ff} .s::after{content:'a';box-shadow:inset 0 0 0 1px #00ff00}";
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, sheet, {el("div", "x", {{"class", "s"}})}, body);
    const std::string paint = painted(c, doc);
    std::map<std::string, std::string> shadows;
    std::istringstream lines(paint);
    for (std::string line; std::getline(lines, line);) {
        if (line.rfind("shadow ", 0) != 0) continue;
        const size_t colorAt = line.find(' ', 7) + 1;
        const size_t colorEnd = line.find(' ', colorAt);
        shadows[line.substr(colorAt, colorEnd - colorAt)] = colorEnd == std::string::npos ? "" : line.substr(colorEnd + 1);
    }
    if (shadows.size() != 3) std::printf("  %zu shadows\n%s", shadows.size(), paint.c_str());
    CHECK(shadows.size() == 3);
    CHECK(shadows.count("255.0.0.255") && shadows["255.0.0.255"].empty());
    CHECK(shadows.count("0.0.255.255") && shadows["0.0.255.255"] == "generated");
    CHECK(shadows.count("0.255.0.255") && shadows["0.255.0.255"] == "generated");
}

// Edit 87: a positioned box is filed under its nearest transformed or contained ancestor (add_positioned), so a restyle
// that keeps the render tree and the positions but makes a transform or `contain` appear or go fetches the positioned
// lists again: kept, the box stayed on the list of an ancestor that no longer paints it, and nothing painted it.
static void testATransformGoingKeepsPositionedPaint() {
    const char* sheet = ".t{transform:translateX(5px)} .c{contain:paint} .r{position:absolute;left:2px;top:2px;width:10px;"
                        "height:10px;background:#0000ff}";
    for (const char* holder : {"t", "c"}) {
        std::vector<Spec> kids = {el("div", "", {{"id", "d"}, {"class", holder}}, {el("div", "", {{"class", "r"}})}),
                                  el("p", "after")};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        auto d = doc->root()->select_one("#d");
        CHECK(d && doc->set_element_attribute(d, "class", ""));
        kids[0].attrs["class"] = "";
        structureMatchesFresh(c, doc, sheet, kids, (std::string("the ") + holder + " holder's class removed").c_str());
        CHECK(painted(c, doc).find("0.0.255.255") != std::string::npos);
        // And back.
        CHECK(d && doc->set_element_attribute(d, "class", holder));
        kids[0].attrs["class"] = holder;
        structureMatchesFresh(c, doc, sheet, kids, (std::string("the ") + holder + " holder's class back").c_str());
    }
}

// Edit 88: structure beside :empty patches. A parent whose emptiness an insertion or a removal flips is matched again at
// the commit, its own rules and content (:empty, :not(:empty)::before), and with sibling combinators in the sheets its
// later siblings' subtrees (.e:empty + p), whose boxes and content a rule can change, and the var() readers below it
// follow.
// Edit 90: sessions of insertions and removals under positional and sibling selectors, each equal to a fresh build: an
// item whose box does not change keeps its render item, one whose box the match changes is a seed.
static void testStructureSessionsUnderPositionalSelectors() {
    // Backgrounds as background-color: the shorthand declares background-attachment, which apply_retag does not call
    // paint-only, so an item a rule starts or stops colouring would be replaced for that alone.
    const char* sheet = "li:nth-child(2n){color:#f00;background-color:#eee} li + li{margin-top:3px} .x ~ li{font-weight:bold}"
                        " li:last-child{background-color:#0f0} li:first-child span{color:#00f}";
    struct Session {
        const char* name;
        const char* extra; // appended to the sheet
        std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)> patch;
        const char* boundary; // "": nothing replaced, every item that stays keeps its render item
    };
    const std::vector<Session> sessions = {
        {"an item inserted first", "",
         [](auto doc, auto list, auto& items) {
             items.insert(items.begin(), el("li", "n"));
             return doc->insert_subtree(list, 0, build(doc, el("li", "n")));
         },
         ""},
        {"an item inserted between the second and third", "",
         [](auto doc, auto list, auto& items) {
             items.insert(items.begin() + 2, el("li", "n"));
             return doc->insert_subtree(list, 2, build(doc, el("li", "n")));
         },
         ""},
        {"an item appended", "",
         [](auto doc, auto list, auto& items) {
             items.push_back(el("li", "n"));
             return doc->insert_subtree(list, list->children().size(), build(doc, el("li", "n")));
         },
         ""},
        {"the first removed", "",
         [](auto doc, auto list, auto& items) {
             items.erase(items.begin());
             return doc->remove_subtree(childAt(list, 0));
         },
         ""},
        {"the last removed", "",
         [](auto doc, auto list, auto& items) {
             items.pop_back();
             return doc->remove_subtree(childAt(list, list->children().size() - 1));
         },
         ""},
        {"the first removed and one appended", "",
         [](auto doc, auto list, auto& items) {
             items.erase(items.begin());
             items.push_back(el("li", "n"));
             return doc->remove_subtree(childAt(list, 0)) &&
                    doc->insert_subtree(list, list->children().size(), build(doc, el("li", "n")));
         },
         ""},
        {"a .y inserted before the last floats it", " .y + li{float:left;width:20px}",
         [](auto doc, auto list, auto& items) {
             items.insert(items.begin() + 2, el("li", "y", {{"class", "y"}}));
             return doc->insert_subtree(list, 2, build(doc, el("li", "y", {{"class", "y"}})));
         },
         ""}, // edit 101: the floated sibling links alone
    };
    for (const Session& session : sessions) {
        const std::string sessionSheet = std::string(sheet) + session.extra;
        std::vector<Spec> items = {el("li", "", {}, {el("span", "a")}), el("li", "b", {{"class", "x"}}), el("li", "c")};
        std::vector<Spec> page = {el("ul", "", {{"id", "u"}}, items)};
        PaintContainer pc;
        element::ptr pageBody;
        auto patched = structureDocument(pc, sessionSheet.c_str(), page, pageBody);
        RecordingObserver observer;
        patched->set_render_observer(&observer);
        auto list = byId(pageBody, "u");
        // Held, so that an item made again cannot take a kept one's address.
        std::map<const element*, std::shared_ptr<litehtml::render_item>> held;
        std::set<const element*> floatedBefore;
        for (const auto& child : list->children()) {
            held[child.get()] = patched->live_item(*child);
            if (child->is_float()) floatedBefore.insert(child.get());
        }
        const std::shared_ptr<litehtml::render_item> listItem = patched->live_item(*list);
        CHECK(session.patch(patched, list, page[0].kids));
        // The removed items let go (their pieces count while alive).
        for (auto it = held.begin(); it != held.end();) it = it->first->parent() == list ? std::next(it) : held.erase(it);
        structureMatchesFresh(pc, patched, sessionSheet.c_str(), page, session.name);
        const std::string at = replacedAt(patched, observer);
        if (at != session.boundary)
            std::printf("  %s: replaced at \"%s\", want \"%s\" (%s)\n", session.name, at.c_str(), session.boundary,
                        patched->rebuild_reason().c_str());
        CHECK(at == session.boundary);
        if (!*session.boundary) {
            CHECK(patched->live_item(*list) == listItem);
            for (const auto& child : list->children()) {
                auto kept = held.find(child.get());
                // A sibling the session floated is relinked (edits 92, 101): made afresh.
                const bool relinked = child->is_float() && !floatedBefore.count(child.get());
                if (kept != held.end() && !relinked) CHECK(patched->live_item(*child) == kept->second);
            }
        }
        patched->set_render_observer(nullptr);
    }
}

// Edit 90: what a structure change under sibling and positional selectors matches again (take_restyled): the parent's
// element children from the first one the session changed, and their subtrees (rules that read preceding siblings only),
// or every child when a rule reads following siblings outside its subject.
static void testSiblingReachFollowsTheSelectors() {
    const auto restyledIds = [](const litehtml::document::ptr& doc) {
        std::set<std::string> ids;
        for (const auto& el : doc->take_restyled()) {
            const char* id = el->get_attr("id");
            if (id) ids.insert(id);
        }
        return ids;
    };
    struct Session {
        const char* name;
        const char* sheet;
        bool bold; // each item holds a <b id=b<item>>
        std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)> patch;
        std::set<std::string> restyled; // of the ids a, b, c, ba, bb, bc
    };
    const std::vector<Session> sessions = {
        {"an append under li + li", "li + li{color:#c00}", false,
         [](auto doc, auto list, auto& items) {
             items.push_back(el("li", "n"));
             return doc->insert_subtree(list, list->children().size(), build(doc, el("li", "n")));
         },
         {}},
        {"an insert at 1 under li + li", "li + li{color:#c00}", false,
         [](auto doc, auto list, auto& items) {
             items.insert(items.begin() + 1, el("li", "n"));
             return doc->insert_subtree(list, 1, build(doc, el("li", "n")));
         },
         {"b", "c"}},
        {"the first removed and one appended under li + li", "li + li{color:#c00}", false,
         [](auto doc, auto list, auto& items) {
             items.erase(items.begin());
             items.push_back(el("li", "n"));
             return doc->remove_subtree(childAt(list, 0)) &&
                    doc->insert_subtree(list, list->children().size(), build(doc, el("li", "n")));
         },
         {"b", "c"}},
        {"an append under li:last-child b", "li:last-child b{color:#c00}", true,
         [](auto doc, auto list, auto& items) {
             items.push_back(el("li", "n"));
             return doc->insert_subtree(list, list->children().size(), build(doc, el("li", "n")));
         },
         {"a", "b", "c", "ba", "bb", "bc"}},
    };
    for (const Session& session : sessions) {
        std::vector<Spec> items;
        for (const char* id : {"a", "b", "c"}) {
            if (session.bold)
                items.push_back(el("li", "", {{"id", id}}, {el("b", id, {{"id", std::string("b") + id}})}));
            else
                items.push_back(el("li", id, {{"id", id}}));
        }
        std::vector<Spec> page = {el("ul", "", {{"id", "u"}}, items)};
        PaintContainer pc;
        element::ptr pageBody;
        auto patched = structureDocument(pc, session.sheet, page, pageBody);
        RecordingObserver observer;
        patched->set_render_observer(&observer);
        CHECK(session.patch(patched, byId(pageBody, "u"), page[0].kids));
        patched->commit_patch();
        std::set<std::string> got = restyledIds(patched);
        structureMatchesFresh(pc, patched, session.sheet, page, session.name);
        std::set<std::string> wanted = session.restyled;
        // Only the items and their <b>s are asked about.
        const std::set<std::string> asked = {"a", "b", "c", "ba", "bb", "bc"};
        for (auto it = got.begin(); it != got.end();) it = asked.count(*it) ? std::next(it) : got.erase(it);
        if (got != wanted) {
            std::printf("  %s: restyled", session.name);
            for (const auto& id : got) std::printf(" %s", id.c_str());
            std::printf("\n");
        }
        CHECK(got == wanted);
        patched->set_render_observer(nullptr);
    }
}

// Edit 90: an element the commit matches again whose match changed nothing (no rule started or stopped matching, its
// declarations the same) is restyled but not reported to the render observer: it paints as it did. One whose match
// changed is reported.
static void testAnUnchangedReachIsNotReported() {
    const auto reported = [](const RecordingObserver& observer) {
        std::set<std::string> ids;
        for (const auto& [el, order] : observer.restyled) {
            const char* id = el->get_attr("id");
            if (id) ids.insert(id);
        }
        return ids;
    };
    struct Case {
        const char* sheet;
        std::set<std::string> wanted;
    };
    // An item inserted at 1: under li + li, b and c match as they did; under li:nth-child(2n) b, the <b>s of b and c
    // change parity.
    const std::vector<Case> cases = {{"li + li{color:#c00}", {}}, {"li:nth-child(2n) b{color:#c00}", {"bb", "bc"}}};
    for (const Case& k : cases) {
        std::vector<Spec> items;
        for (const char* id : {"a", "b", "c"}) items.push_back(el("li", "", {{"id", id}}, {el("b", id, {{"id", std::string("b") + id}})}));
        std::vector<Spec> page = {el("ul", "", {{"id", "u"}}, items)};
        PaintContainer pc;
        element::ptr pageBody;
        auto doc = structureDocument(pc, k.sheet, page, pageBody);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        CHECK(doc->insert_subtree(byId(pageBody, "u"), 1, build(doc, el("li", "n"))));
        page[0].kids.insert(page[0].kids.begin() + 1, el("li", "n"));
        structureMatchesFresh(pc, doc, k.sheet, page, k.sheet);
        const std::set<std::string> got = reported(observer);
        if (got != k.wanted) {
            std::printf("  %s: reported", k.sheet);
            for (const auto& id : got) std::printf(" %s", id.c_str());
            std::printf("\n");
        }
        CHECK(got == k.wanted);
        doc->set_render_observer(nullptr);
    }
}

// Edit 90: an element matched earlier in the session (an attribute no rule names set before a removal) is matched again by
// the reach: what it matches then may have changed with the structure.
static void testASessionsEarlierMatchIsMatchedAgainByTheReach() {
    const char* sheet = "li + li{color:#c00}";
    const auto list = [] {
        return std::vector<Spec>{el("ul", "", {{"id", "u"}}, {el("li", "a", {{"id", "a"}}), el("li", "b", {{"id", "b"}}), el("li", "c", {{"id", "c"}})})};
    };
    {
        std::vector<Spec> kids = list();
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        CHECK(doc->set_element_attribute(byId(body, "b"), "data-x", "1"));
        CHECK(doc->remove_subtree(byId(body, "a")));
        kids[0].kids[1].attrs["data-x"] = "1";
        kids[0].kids.erase(kids[0].kids.begin());
        structureMatchesFresh(c, doc, sheet, kids, "an attribute on b, then a removed");
    }
    {
        std::vector<Spec> kids = list();
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        CHECK(doc->set_element_attribute(byId(body, "a"), "data-x", "1"));
        CHECK(doc->insert_subtree(byId(body, "u"), 0, build(doc, el("li", "n"))));
        kids[0].kids[0].attrs["data-x"] = "1";
        kids[0].kids.insert(kids[0].kids.begin(), el("li", "n"));
        structureMatchesFresh(c, doc, sheet, kids, "an attribute on a, then an item inserted first");
    }
}

// Edit 88 with edit 90: an :empty flip reaches the flipped element's earlier siblings too when a backward positional
// pseudo-class has an `of S` list (:nth-last-child(1 of .e:empty) counts the following siblings S matches).
static void testAnEmptyFlipReachesEarlierSiblingsThroughOfS() {
    struct Case {
        const char* name;
        const char* sheet;
        std::vector<Spec> kids;
        bool fill; // into #d2: a span inserted, or its span removed
    };
    const std::vector<Case> cases = {
        {"a later sibling fills, in the subject", "div{height:5px} div:nth-last-child(1 of .e:empty){background-color:#c00}",
         {el("div", "", {{"class", "e"}, {"id", "d1"}}), el("div", "", {{"class", "e"}, {"id", "d2"}}), el("p", "x")}, true},
        {"a later sibling fills, outside the subject", "p{margin:0} div{height:5px} div:nth-last-child(1 of .e:empty) + p{color:#c00}",
         {el("div", "", {{"class", "e"}, {"id", "d1"}}), el("p", "x", {{"id", "p1"}}), el("div", "", {{"class", "e"}, {"id", "d2"}}),
          el("p", "y")},
         true},
        {"a later sibling empties", "div{height:5px} div:nth-last-child(1 of .e:empty){background-color:#c00}",
         {el("div", "", {{"class", "e"}, {"id", "d1"}}), el("div", "", {{"class", "e"}, {"id", "d2"}}, {el("span", "s")}), el("p", "x")},
         false},
    };
    for (const Case& k : cases) {
        std::vector<Spec> kids = k.kids;
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, k.sheet, kids, body);
        auto d2 = byId(body, "d2");
        for (Spec& kid : kids) {
            if (kid.attrs.count("id") && kid.attrs.at("id") == "d2") kid.kids = k.fill ? std::vector<Spec>{el("span", "s")} : std::vector<Spec>{};
        }
        CHECK(k.fill ? doc->insert_subtree(d2, 0, build(doc, el("span", "s"))) : doc->remove_subtree(childAt(d2, 0)));
        structureMatchesFresh(c, doc, k.sheet, kids, k.name);
    }
}

// Edits 88, 89: an empty parent holding a block-level ::before is a block formatting context, so blocks inserted into it
// could link; the flip of its :empty answer matches it again with the check a kept parent needs, and one whose box or
// more than its paint the flip changes is replaced, never linked into.
static void testAnEmptyParentsFlipBesideALink() {
    const char* const sheets[] = {
        ".e:empty::before{content:'';display:block;height:10px} .e:not(:empty){display:flex}",
        ".e:empty::before{content:'';display:block;height:10px} .e:not(:empty){display:grid;grid-template-columns:40px 40px}",
        ".e:empty::before{content:'';display:block;height:10px} .e:not(:empty){display:none}",
        ".e:empty::before{content:'';display:block;height:10px} .e:not(:empty){float:left;width:60px}",
        ".e:empty::before{content:'';display:block;height:10px} .e:not(:empty){font-size:30px;padding:1em}",
    };
    for (const char* sheet : sheets) {
        std::vector<Spec> kids = {el("div", "", {{"class", "e"}, {"id", "e"}}), el("p", "after")};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        auto e = byId(body, "e");
        CHECK(e != nullptr);
        if (!e) continue;
        CHECK(doc->insert_subtree(e, e->children().size(), build(doc, el("p", "one"))));
        CHECK(doc->insert_subtree(e, e->children().size(), build(doc, el("p", "two"))));
        kids[0].kids = {el("p", "one"), el("p", "two")};
        structureMatchesFresh(c, doc, sheet, kids, sheet);
    }
}

static void testStructureBesideEmptyMatchesFresh() {
    const char* const sheets[] = {
        ".e:empty{outline:1px solid #f00}",
        ".e:not(:empty)::before{content:'x'}",
        ".e:empty + p{color:#c00}",
        ".e:empty{--c:#00f} .e:not(:empty){--c:#0a0} .e span{color:var(--c, #000)}",
        ".e:empty + p{display:none}",
        ".e:empty + p::before{content:'x'}",
        ".e:not(:empty) + p{float:left;width:20px}",
    };
    for (const char* sheet : sheets) {
        for (const bool asText : {false, true}) {
            std::vector<Spec> kids = {el("div", "", {{"class", "e"}, {"id", "e"}}), el("p", "after")};
            PaintContainer c;
            element::ptr body;
            auto doc = structureDocument(c, sheet, kids, body);
            auto e = doc->root()->select_one("#e");
            if (!e) {
                CHECK(e != nullptr);
                continue;
            }
            const std::string what = std::string(sheet) + (asText ? ", a Text" : ", an element");
            std::vector<element::ptr> made;
            if (asText) {
                doc->make_text_pieces(e, "t", made);
                kids[0].kids = {Spec{"", {}, "t"}};
            } else {
                made.push_back(build(doc, el("span", "s")));
                kids[0].kids = {el("span", "s")};
            }
            for (const auto& piece : made) CHECK(doc->insert_subtree(e, e->children().size(), piece));
            made.clear();
            structureMatchesFresh(c, doc, sheet, kids, (what + " gained").c_str());
            {
                const litehtml::elements_list children = e->children();
                for (const auto& child : children) {
                    if (child->tag() != litehtml::__tag_before_ && child->tag() != litehtml::__tag_after_) CHECK(doc->remove_subtree(child));
                }
            }
            kids[0].kids.clear();
            structureMatchesFresh(c, doc, sheet, kids, (what + " lost").c_str());
        }
    }
}

// The ::before or the ::after (`tag`) of `owner`, or none.
static element::ptr pseudoOf(const element::ptr& owner, litehtml::string_id tag) {
    if (!owner) return nullptr;
    for (const auto& child : owner->children()) {
        if (child->tag() == tag) return child;
    }
    return nullptr;
}

// Edit 91: a match that changes nothing keeps its owner's ::before, the same element with the same render item. An item
// inserted at 1 under li + li: b and c match as they did.
static void testAnUnchangedPseudoElementKeepsItsIdentity() {
    const char* sheet = "li::before{content:'•'} li + li{color:#c00}";
    std::vector<Spec> page = {
        el("ul", "", {{"id", "u"}}, {el("li", "a", {{"id", "a"}}), el("li", "b", {{"id", "b"}}), el("li", "c", {{"id", "c"}})})};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, sheet, page, body);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    // Weak, so that what is made again lets go (its pieces count while alive) and cannot take a kept one's address.
    std::map<std::string, std::pair<std::weak_ptr<element>, std::weak_ptr<litehtml::render_item>>> before;
    for (const char* id : {"a", "b", "c"}) {
        const element::ptr pseudo = pseudoOf(byId(body, id), litehtml::__tag_before_);
        CHECK(pseudo != nullptr);
        if (pseudo) before[id] = {pseudo, doc->live_item(*pseudo)};
    }
    CHECK(doc->insert_subtree(byId(body, "u"), 1, build(doc, el("li", "n"))));
    page[0].kids.insert(page[0].kids.begin() + 1, el("li", "n"));
    structureMatchesFresh(c, doc, sheet, page, "an item inserted at 1 beside ::before content");
    if (!observer.replaced.empty())
        std::printf("  %zu replaced (%s)\n", observer.replaced.size(), doc->rebuild_reason().c_str());
    CHECK(observer.replaced.empty());
    for (const char* id : {"b", "c"}) {
        const element::ptr pseudo = pseudoOf(byId(body, id), litehtml::__tag_before_);
        const element::ptr was = before[id].first.lock();
        const std::shared_ptr<litehtml::render_item> item = before[id].second.lock();
        if (!pseudo || pseudo != was) std::printf("  %s: its ::before made again\n", id);
        CHECK(pseudo && pseudo == was);
        CHECK(pseudo && item && doc->live_item(*pseudo) == item);
    }
    doc->set_render_observer(nullptr);
}

// Edit 91: generated content is kept only when the match changes nothing and it prints as it did; otherwise it is made
// again, appears or goes, as a fresh build has it.
static void testGeneratedContentFollowsItsPrint() {
    enum class Outcome { kept, madeAgain, appears, goes };
    struct Case {
        const char* name;
        const char* sheet;
        const char* list; // the list's tag
        std::vector<litehtml::string_map> items; // a, b, c's attributes, their ids added
        std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)> patch;
        litehtml::string_id side;
        Outcome outcome;
    };
    const auto itemSpec = [](const char* id, litehtml::string_map attrs) {
        attrs["id"] = id;
        return el("li", id, attrs);
    };
    const std::vector<Case> cases = {
        {"an item inserted first under counters", "ol{counter-reset:n} li{counter-increment:n} li::before{content:counter(n)}",
         "ol", {{}, {}, {}},
         [](auto doc, auto body, auto& page) {
             page[0].kids.insert(page[0].kids.begin(), el("li", "n"));
             return doc->insert_subtree(byId(body, "u"), 0, build(doc, el("li", "n")));
         },
         litehtml::__tag_before_, Outcome::madeAgain},
        {"b's data-x set under attr()", "li::after{content:attr(data-x)}", "ul",
         {{{"data-x", "1"}}, {{"data-x", "1"}}, {{"data-x", "1"}}},
         [](auto doc, auto body, auto& page) {
             page[0].kids[1].attrs["data-x"] = "2";
             return doc->set_element_attribute(byId(body, "b"), "data-x", "2");
         },
         litehtml::__tag_after_, Outcome::madeAgain},
        {"class on added to b", "li.on::before{content:'+'}", "ul", {{}, {}, {}},
         [](auto doc, auto body, auto& page) {
             page[0].kids[1].attrs["class"] = "on";
             return doc->set_element_attribute(byId(body, "b"), "class", "on");
         },
         litehtml::__tag_before_, Outcome::appears},
        {"class on taken from b", "li.on::before{content:'+'}", "ul", {{}, {{"class", "on"}}, {}},
         [](auto doc, auto body, auto& page) {
             page[0].kids[1].attrs["class"] = "";
             return doc->set_element_attribute(byId(body, "b"), "class", "");
         },
         litehtml::__tag_before_, Outcome::goes},
        {"an item appended under :first-child", "li:first-child{color:#c00} li::before{content:'•'}", "ul", {{}, {}, {}},
         [](auto doc, auto body, auto& page) {
             page[0].kids.push_back(el("li", "n"));
             const element::ptr list = byId(body, "u");
             return doc->insert_subtree(list, list->children().size(), build(doc, el("li", "n")));
         },
         litehtml::__tag_before_, Outcome::kept},
    };
    for (const Case& k : cases) {
        std::vector<Spec> page = {el(k.list, "", {{"id", "u"}},
                                     {itemSpec("a", k.items[0]), itemSpec("b", k.items[1]), itemSpec("c", k.items[2])})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, k.sheet, page, body);
        // Weak, so that what is made again lets go (its pieces count while alive).
        const std::weak_ptr<element> was = pseudoOf(byId(body, "b"), k.side);
        const bool had = !was.expired();
        CHECK(k.patch(doc, body, page));
        structureMatchesFresh(c, doc, k.sheet, page, k.name);
        const element::ptr now = pseudoOf(byId(body, "b"), k.side);
        const bool same = now && now == was.lock();
        bool wanted = false;
        switch (k.outcome) {
        case Outcome::kept: wanted = had && same; break;
        case Outcome::madeAgain: wanted = had && now && !same; break;
        case Outcome::appears: wanted = !had && now; break;
        case Outcome::goes: wanted = had && !now; break;
        }
        if (!wanted) std::printf("  %s: b's generated content %s, %s now, the same: %d\n", k.name, had ? "was" : "was none",
                                 now ? "one" : "none", int(same));
        CHECK(wanted);
    }
}

// Edit 98: a restyle that keeps its element's tree keeps the element's ::before and ::after, the same elements with the
// same render items, when they print as they did; the generated boxes take what the restyle changed (an inherited colour,
// an em padding, an inset against a new width, their own rule's background or opacity). A box change, a content rule, a
// var() reader or a print that changed in the same session refuses.
static void testAKeptRestyleKeepsGeneratedContent() {
    const std::string generated = "#b{position:relative;width:60px;height:40px} "
                                  "#b::before{content:'*';position:absolute;inset:30%;background:#0a0} "
                                  "#b::after{content:'x';padding:.5em}";
    const auto page = [] { return std::vector<Spec>{el("div", "t", {{"id", "b"}}), el("p", "after")}; };
    const auto with = [&generated](const char* more) { return generated + " " + more; };
    restyleB("a paint-only inline style", generated.c_str(), page(), "color:#c00", true);
    restyleB("an animated transform", generated.c_str(), page(), "transform:rotate(10deg)", true, "",
             litehtml::animated_style_attribute);
    restyleB("a geometry inline style", generated.c_str(), page(), "width:80px", true);
    scaledFonts = true;
    restyleB("a text property by class", with(".big{font-size:21px}").c_str(), page(), "big", true, "", "class");
    scaledFonts = false;
    restyleB("a ::before rule's background", with(".on::before{background:#00c}").c_str(), page(), "on", true, "", "class");
    restyleB("a ::before rule's opacity", with(".on::before{opacity:.5}").c_str(), page(), "on", true, "", "class");
    // Edit 114: a ::before's or ::after's rule declaring what a put-back cannot keep makes that one again, linked alone
    // (the other goes back); an ::after made a block also gets the run before it a new anonymous block (edit 109).
    pseudoRemadeB("a ::before rule's content", with(".on::before{content:'+'}").c_str(), page(), "on", 1, 1);
    restyleB("a box rule edit 92 refuses", with(".on{display:inline}").c_str(), page(), "on", false, "rule: display", "class");
    pseudoRemadeB("an ::after rule's box", with(".on::after{display:block}").c_str(), page(), "on", 2, 1);
    restyleB("a var() reader", with("#b::after{color:var(--c, #333)} .k{color:#c00}").c_str(), page(), "k", true, "",
             "class");
    restyleB("an inherited custom property's reader", with("body{--c:#00c} #b::after{color:var(--c)} .k{color:#c00}").c_str(),
             page(), "k", true, "", "class");
    // The custom property a ::after reads changed above it in the same session: what holds it replaces, the reader in it.
    {
        const std::string sheet = with("#b::after{color:var(--c)} .k{color:#c00}");
        std::vector<Spec> kids = {el("div", "", {{"id", "w"}, {"style", "--c:#00c"}}, {el("div", "t", {{"id", "b"}})})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet.c_str(), kids, body);
        CHECK(doc->set_element_attribute(byId(body, "w"), "style", "--c:#0a0"));
        CHECK(doc->set_element_attribute(byId(body, "b"), "class", "k"));
        kids[0].attrs["style"] = "--c:#0a0";
        specOf(kids, "b")->attrs["class"] = "k";
        structureMatchesFresh(c, doc, sheet.c_str(), kids, "a custom property changed above a kept reader");
    }
    // The same elements, not only the same items.
    {
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> kids = page();
        auto doc = structureDocument(c, generated.c_str(), kids, body);
        const element::ptr b = byId(body, "b");
        const std::weak_ptr<element> before = pseudoOf(b, litehtml::__tag_before_), after = pseudoOf(b, litehtml::__tag_after_);
        for (const char* angle : {"rotate(10deg)", "rotate(20deg)", "rotate(30deg)"}) {
            const std::string value = std::string("transform:") + angle;
            specOf(kids, "b")->attrs[litehtml::animated_style_attribute] = value;
            CHECK(doc->set_element_attribute(b, litehtml::animated_style_attribute, value.c_str()));
            structureMatchesFresh(c, doc, generated.c_str(), kids, "frames of an animated transform");
            CHECK(doc->rebuild_reason().empty());
        }
        CHECK(pseudoOf(b, litehtml::__tag_before_) == before.lock() && before.lock());
        CHECK(pseudoOf(b, litehtml::__tag_after_) == after.lock() && after.lock());
    }
    // A paint-only class beside an insertion that renumbers the counters: the class's rule counts b's counter again
    // (litehtml increments a counter once per matched rule, as a fresh build does), so its ::before prints otherwise
    // and is made again, linked alone (edit 114).
    {
        const char* sheet = "ol{counter-reset:n} li{counter-increment:n} li::before{content:counter(n)} .k{color:#c00}";
        std::vector<Spec> kids = {el("ol", "", {{"id", "u"}}, {el("li", "a", {{"id", "a"}}), el("li", "b", {{"id", "b"}})})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        const std::weak_ptr<element> was = pseudoOf(byId(body, "b"), litehtml::__tag_before_);
        CHECK(doc->insert_subtree(byId(body, "u"), 0, build(doc, el("li", "n"))));
        CHECK(doc->set_element_attribute(byId(body, "b"), "class", "k"));
        kids[0].kids.insert(kids[0].kids.begin(), el("li", "n"));
        specOf(kids, "b")->attrs["class"] = "k";
        structureMatchesFresh(c, doc, sheet, kids, "a paint-only class beside a renumbering");
        const element::ptr now = pseudoOf(byId(body, "b"), litehtml::__tag_before_);
        CHECK(now && now != was.lock());
        if (!doc->rebuild_reason().empty()) std::printf("  a renumbering beside a class: %s\n", doc->rebuild_reason().c_str());
        CHECK(doc->rebuild_reason().empty());
    }
}

// Edit 99: when the root's declarations change (a theme, edit 80), what an element or its ::before or ::after reads
// through var() is checked as a kept restyle's properties are: a box property makes the element a seed (`var():
// <property>`; edit 92 relinks one whose own box changed where it can), a paint-order one tells the observer so,
// anything else keeps the tree; each equal to a fresh build. A
// reader matched earlier in the session (its match forgot that it read var()) is checked too, and a custom property a
// declarer chains is its readers' to check, not the declarer's.
static void testVarReadsUnderAChangedRootDeclaration() {
    enum class Classed { no, before, after };
    // reason empty: kept, b told restyled with `order`; "linked": its box changed and edit 92 relinks it alone; else
    // replaced under it.
    const auto check = [](const char* what, const char* sheet, litehtml::string_map attrs, const char* before,
                          const char* after, Classed classed, const char* reason, bool order = false) {
        attrs["id"] = "b";
        std::vector<Spec> kids = {el("div", "t", attrs), el("p", "after")};
        PaintContainer c;
        c.rootDeclarations = before;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        const element::ptr b = byId(body, "b");
        const std::weak_ptr<element> was = pseudoOf(b, litehtml::__tag_before_);
        const auto setClass = [&] {
            CHECK(doc->set_element_attribute(b, "class", "k"));
            specOf(kids, "b")->attrs["class"] = "k";
        };
        if (classed == Classed::before) setClass();
        CHECK(doc->change_root_declarations(after));
        if (classed == Classed::after) setClass();
        c.rootDeclarations = after;
        structureMatchesFresh(c, doc, sheet, kids, what);
        int told = -1;
        for (const auto& [e, o] : observer.restyled)
            if (e == b.get()) told = std::max(told, int(o));
        const bool linked = std::string(reason) == "linked";
        const std::string want = linked ? "" : reason;
        if (doc->rebuild_reason() != want || (!*reason && (told != int(order) || !observer.replaced.empty())))
            std::printf("  %s: %zu replaced (%s), told %d\n", what, observer.replaced.size(),
                        doc->rebuild_reason().c_str(), told);
        CHECK(doc->rebuild_reason() == want);
        if (linked) {
            CHECK(observer.replaced.empty() && (!observer.linked.empty() || !observer.unlinked.empty()));
        } else if (*reason) {
            CHECK(!observer.replaced.empty());
        } else {
            CHECK(observer.replaced.empty());
            CHECK(told == int(order));
            CHECK(pseudoOf(b, litehtml::__tag_before_) == was.lock());
        }
        doc->set_render_observer(nullptr);
    };
    check("an element's display", "#b{display:var(--d)}", {}, "--d:block", "--d:none", Classed::no, "linked");
    check("an element's display in its style", "", {{"style", "display:var(--d)"}}, "--d:block", "--d:none",
          Classed::no, "linked");
    check("an element's position", "#b{position:var(--p);top:3px}", {}, "--p:static", "--p:absolute", Classed::no,
          "linked");
    check("an element's opacity", "#b{opacity:var(--o)}", {}, "--o:1", "--o:0.5", Classed::no, "", true);
    check("an element's colour", "#b{color:var(--c)}", {}, "--c:#00c", "--c:#c00", Classed::no, "", false);
    check("a paint-only class, then an element's display", "#b{display:var(--d)} .k{color:#c00}", {}, "--d:block",
          "--d:none", Classed::before, "linked");
    check("an element's display made inline, which joins a run (edit 109)", "#b{display:var(--d)}", {}, "--d:block",
          "--d:inline", Classed::no, "linked");
    check("a ::before's colour", "#b::before{content:'*';color:var(--k)}", {}, "--k:#00c", "--k:#c00", Classed::no, "");
    check("a ::before's display", "#b::before{content:'*';display:var(--d)}", {}, "--d:block", "--d:none", Classed::no,
          "var(): display");
    check("a ::before's position", "#b{position:relative} #b::before{content:'*';position:var(--p);top:2px}", {},
          "--p:static", "--p:absolute", Classed::no, "var(): position");
    check("a ::before's opacity",
          "#b{position:relative} #b::before{content:'';position:absolute;inset:2px;background:#0a0;opacity:var(--o)}",
          {}, "--o:1", "--o:0.5", Classed::no, "", true);
    check("a paint-only class, then a ::before's display", "#b::before{content:'*';display:var(--d)} .k{color:#c00}",
          {}, "--d:block", "--d:none", Classed::before, "var(): display");
    check("a ::before's display, then a paint-only class", "#b::before{content:'*';display:var(--d)} .k{color:#c00}",
          {}, "--d:block", "--d:none", Classed::after, "var(): display");
    check("a ::before's display through a custom property the owner chains",
          "#b{--k2:var(--d)} #b::before{content:'*';display:var(--k2)} .k{color:#c00}", {}, "--d:block", "--d:none",
          Classed::before, "var(): display");
    check("a ::before's colour through a custom property the owner chains",
          "#b{--k2:var(--c)} #b::before{content:'*';color:var(--k2)}", {}, "--c:#00c", "--c:#c00", Classed::no, "");
    // Only what reads a custom property the change changed is judged: a list-style-type (no kept restyle takes one)
    // read through a variable the change leaves stays, beside a changed one; a display read through a custom property
    // the root chains from a changed one is judged.
    check("a list-style-type through a variable the change leaves", "#b{list-style-type:var(--r);color:var(--c)}", {},
          "--r:square;--c:#00c", "--r:square;--c:#c00", Classed::no, "", false);
    check("a display through a custom property the root chains", ":root{--k2:var(--d)} #b{display:var(--k2)}", {},
          "--d:block", "--d:none", Classed::no, "linked");
    check("a list-style-type through a variable whose fallback the change changes",
          "#b{list-style-type:var(--r, var(--q))}", {}, "--q:square", "--q:circle", Classed::no,
          "var(): list-style-type");
    // Custom property names keep their case (CSS compares them so).
    check("a ::before's display through a mixed-case custom property the owner chains",
          "#b{--K2:var(--d)} #b::before{content:'*';display:var(--K2)}", {}, "--d:block", "--d:none", Classed::no,
          "var(): display");
    check("a display through a mixed-case custom property the root chains",
          ":root{--K2:var(--d)} #b{display:var(--K2)}", {}, "--d:block", "--d:none", Classed::no, "linked");
    check("a ::before's display through a mixed-case custom property its owner's style chains",
          "#b::before{content:'*';display:var(--K2)}", {{"style", "--K2:var(--d)"}}, "--d:block", "--d:none",
          Classed::no, "var(): display");
    check("a ::before's opacity through a mixed-case custom property the owner chains",
          "#b{position:relative;--O:var(--o)} #b::before{content:'';position:absolute;inset:2px;background:#0a0;"
          "opacity:var(--O)}",
          {}, "--o:1", "--o:0.5", Classed::no, "", true);
    // Properties litehtml reads only at paint or not at all keep the tree: the UA layer's blockquote border, an accent
    // colour, a flex shorthand (its longhands are geometry).
    check("a logical border through a changed variable", "#b{border-inline-start:3px solid var(--a)}", {},
          "--a:#3390ec", "--a:#8774e1", Classed::no, "", false);
    check("an accent colour through a changed variable", "#b{accent-color:var(--a)}", {}, "--a:#3390ec", "--a:#8774e1",
          Classed::no, "", false);
    check("a flex shorthand through a changed variable", "#b{flex:var(--f)}", {}, "--f:1", "--f:2", Classed::no, "",
          false);
}

// Edit 99: the logical box properties, which litehtml parses into nothing, render nothing, and an accent colour, which
// only a form control's paint reads, is paint-only: a class setting either keeps every render item.
static void testLogicalBoxPropertiesAndAccentColourKeepTheTree() {
    const auto page = [] { return std::vector<Spec>{el("div", "t", {{"id", "b"}}), el("p", "after")}; };
    restyleB("a logical border by class", ".on{border-inline-start:3px solid #c00}", page(), "on", true, "", "class");
    restyleB("logical margins and padding by class",
             ".on{margin-inline:4px;padding-block-start:2px;inset-inline-end:1px}", page(), "on", true, "", "class");
    restyleB("an accent colour by class", ".on{accent-color:#c00}", page(), "on", true, "", "class");
}

// Edit 103: a data attribute reaches the render only through the rules that match on it, which the re-match compares,
// and attr() in generated content, whose print the put-back compares (edit 98): set, changed or removed, it keeps every
// render item unless one of those changes something a kept restyle would not.
static void testADataAttributeKeepsTheTree() {
    const auto page = [](litehtml::string_map attrs = {}) {
        attrs["id"] = "b";
        return std::vector<Spec>{el("div", "t", attrs), el("p", "after")};
    };
    restyleB("a data attribute set", "", page(), "1", true, "", "data-x");
    restyleB("a data attribute changed", "", page({{"data-x", "1"}}), "2", true, "", "data-x");
    restyleB("a data attribute removed", "", page({{"data-x", "1"}}), nullptr, true, "", "data-x");
    restyleB("a paint-only rule on a data attribute", "[data-x=a]{color:#c00;background:#fc0}", page(), "a", true, "",
             "data-x");
    restyleB("a geometry rule on a data attribute", "[data-x=a]{padding:3px;width:50px}", page({{"data-x", "b"}}), "a",
             true, "", "data-x");
    const Spec row = el("tr", "", {}, {el("td", "t", {{"id", "b"}}), el("td", "u")});
    restyleB("a table cell's data attribute", "[data-x=a] {color:#c00}",
             {el("table", "", {}, {el("tbody", "", {}, {row})})}, "a", true, "", "data-x");
    // The host's direction marker (data-tg-dir) works through such a rule: direction is no kept property.
    restyleB("a direction rule on a data attribute", "[data-x=rtl]{direction:rtl}", page(), "rtl", false,
             "rule: direction", "data-x");
    // Edit 114: the ::before prints otherwise and is made again, linked alone.
    pseudoRemadeB("attr() printing the data attribute", "#b::before{content:attr(data-x)}", page({{"data-x", "1"}}), "2",
                  1, 1, "data-x");
    restyleB("attr() printing another attribute", "#b::before{content:attr(data-y)}",
             page({{"data-x", "1"}, {"data-y", "y"}}), "2", true, "", "data-x");
    restyleB("another attribute beside", "", page({{"title", "t"}}), "1", true, "", "data-x");

    // One change of several attributes (WidgetRuntime's attribute plan sets the element's whole map): a data attribute
    // beside its inline style, as 12-fuzz's setCss writes them, and beside a class.
    {
        const char* sheet = ".on{color:#0a0}";
        std::vector<Spec> kids = page({{"data-css", "color:#c00"}, {"style", "color:#c00"}});
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        std::vector<std::shared_ptr<litehtml::render_item>> before = renderItems(doc);
        const litehtml::string_map wanted = {{"id", "b"}, {"data-css", "background:#fc0"}, {"style", "background:#fc0"},
                                             {"class", "on"}};
        specOf(kids, "b")->attrs = wanted;
        CHECK(doc->set_element_attributes(byId(body, "b"), wanted));
        structureMatchesFresh(c, doc, sheet, kids, "a data attribute beside a style and a class");
        CHECK(observer.replaced.empty() && observer.linked.empty() && observer.unlinked.empty());
        CHECK(renderItems(doc) == before);
        CHECK(doc->rebuild_reason().empty());
        doc->set_render_observer(nullptr);
    }
    // A rule on it that hides the element: unlinked alone (edit 92), as a class's would be.
    {
        const char* sheet = "[data-x=a]{display:none}";
        std::vector<Spec> kids = page();
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        specOf(kids, "b")->attrs["data-x"] = "a";
        CHECK(doc->set_element_attribute(byId(body, "b"), "data-x", "a"));
        structureMatchesFresh(c, doc, sheet, kids, "a data attribute's rule hiding its element");
        if (!observer.replaced.empty() || observer.unlinked.size() != 1)
            std::printf("  a data attribute's rule hiding its element: %zu replaced, %zu unlinked (%s)\n",
                        observer.replaced.size(), observer.unlinked.size(), doc->rebuild_reason().c_str());
        CHECK(observer.replaced.empty());
        CHECK(observer.unlinked.size() == 1);
        CHECK(doc->rebuild_reason().empty());
        doc->set_render_observer(nullptr);
    }
}

// Edit 107: the attributes the runtime passes on that no element type reads by name (hidden, title, role, alt,
// datetime, reversed, span, aria-*) reach the render only through the rules that match on them and attr(), as a data
// attribute does (edit 103).
static void testSelectorOnlyAttributesKeepTheTree() {
    const auto page = [](litehtml::string_map attrs = {}) {
        attrs["id"] = "b";
        return std::vector<Spec>{el("div", "t", attrs), el("p", "after")};
    };
    for (const char* attr : {"title", "role", "alt", "datetime", "reversed", "span", "aria-expanded"}) {
        const std::string name = std::string(attr) + " ";
        restyleB((name + "set").c_str(), "", page(), "1", true, "", attr);
        restyleB((name + "changed").c_str(), "", page({{attr, "1"}}), "2", true, "", attr);
        restyleB((name + "removed").c_str(), "", page({{attr, "1"}}), nullptr, true, "", attr);
    }
    // The master sheet's [hidden]{display:none} hides one set (linked alone, below); its value changed keeps it hidden.
    restyleB("hidden changed", "", page({{"hidden", "1"}}), "2", true, "", "hidden");
    // 09-filter-chips: an author rule after [hidden] wins, so hidden changes no box (edit 108 keeps that tree).
    restyleB("a paint rule on a role", "[role=button]{background:#fc0}", page(), "button", true, "", "role");
    pseudoRemadeB("attr() printing a title", "#b::before{content:attr(title)}", page({{"title", "a"}}), "b", 1, 1,
                  "title");
    // The others still refuse.
    restyleB("lang", "", page(), "en", false, "attribute: lang", "lang");
    restyleB("dir", "", page(), "rtl", false, "attribute: dir", "dir");
    // A rule on one that hides the element: unlinked alone (edit 92).
    {
        const char* sheet = "[hidden]{display:none}";
        std::vector<Spec> kids = page();
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        specOf(kids, "b")->attrs["hidden"] = "";
        CHECK(doc->set_element_attribute(byId(body, "b"), "hidden", ""));
        structureMatchesFresh(c, doc, sheet, kids, "hidden under [hidden]{display:none}");
        CHECK(observer.replaced.empty());
        CHECK(observer.unlinked.size() == 1);
        CHECK(doc->rebuild_reason().empty());
        doc->set_render_observer(nullptr);
    }
    // A sibling's rule on one (edit 77's reach): as a class's.
    {
        const char* sheet = "[aria-expanded=true] + p{color:#c00;padding:4px}";
        std::vector<Spec> kids = page();
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        specOf(kids, "b")->attrs["aria-expanded"] = "true";
        CHECK(doc->set_element_attribute(byId(body, "b"), "aria-expanded", "true"));
        structureMatchesFresh(c, doc, sheet, kids, "a sibling's rule on aria-expanded");
        CHECK(doc->rebuild_reason().empty());
    }
}

// Edit 108: a restyle whose only refused properties are the outer box's (display, float, position) keeps the tree when
// the box comes out as it was, and is a seed when it changes (edit 92 relinking it alone where it can).
static void testABoxPropertyRestyledToTheSameBoxKeepsTheTree() {
    const auto page = [](litehtml::string_map attrs = {}) {
        attrs["id"] = "b";
        return std::vector<Spec>{el("div", "t", attrs), el("p", "after")};
    };
    restyleB("display:block set on a block", "", page(), "display:block", true);
    restyleB("display:block removed", "", page({{"style", "display:block"}}), "", true);
    restyleB("position:static set", "", page(), "position:static", true);
    restyleB("float:none set", "", page(), "float:none", true);
    restyleB("a class whose rule declares the display it has", ".k{display:block;color:#c00}", page(), "k", true, "",
             "class");
    // 09-filter-chips: the [hidden] rule starts matching under a winning author rule.
    restyleB("hidden under a rule that wins", "[hidden]{display:none} #b{display:block;color:#c00}", page(), "", true, "",
             "hidden");
    // A change of box is a seed as before (made inline, it joins a run: edit 109); beside a list style, which refuses
    // here, under the first refused property (edit 73), the display.
    restyleB("beside a list style", "", page(), "display:block;list-style-type:square", false, "property: display");
    // display:flex on a block: another item, relinked alone (edit 92).
    {
        std::vector<Spec> kids = page();
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        specOf(kids, "b")->attrs["style"] = "display:flex";
        CHECK(doc->set_element_attribute(byId(body, "b"), "style", "display:flex"));
        structureMatchesFresh(c, doc, "", kids, "display:flex on a block");
        CHECK(observer.replaced.empty());
        CHECK(!observer.linked.empty() && !observer.unlinked.empty());
        CHECK(doc->rebuild_reason().empty());
        doc->set_render_observer(nullptr);
    }
}

// Edit 111: a <table>'s attribute patch keeps its render tree on any element's terms (its parse_attributes maps into its
// own style, which the match makes again; read_grid re-reads what init took of it), each equal to a fresh build: a
// property no kept set holds, a changed presentational attribute and a changed box refuse as for any element.
static void testATableRestyleKeepsItsTree() {
    const auto page = [](litehtml::string_map attrs = {}) {
        attrs["id"] = "b";
        const auto row = [](const char* a, const char* b) { return el("tr", "", {}, {el("td", a), el("td", b)}); };
        return std::vector<Spec>{
            el("table", "", attrs, {el("caption", "cap"), el("tbody", "", {}, {row("a", "b"), row("c", "d")})}),
            el("p", "after")};
    };
    restyleB("a background by a class", ".k{background-color:#fc0}", page(), "k", true, "", "class");
    restyleB("a width under a fixed layout", "#b{table-layout:fixed} .k{width:200px}", page(), "k", true, "", "class");
    restyleB("a collapsed table's border", "#b{border-collapse:collapse} td{border:1px solid #000} .k{border:3px solid #c00}",
             page(), "k", true, "", "class");
    restyleB("a font size under em spacing", "#b{border-spacing:1em}", page(), "font-size:20px", true);
    restyleB("an inline color", "", page(), "color:#c00", true);
    restyleB("a data attribute", "", page(), "1", true, "", "data-x");
    restyleB("a class only a descendant rule names", ".k td{color:#c00}", page(), "k", true, "", "class");
    // The top captions' offset, which layout writes only while they have height, laid out again at none.
    restyleB("a caption made empty by the table's font size", "#b{background:#eee} .k{font-size:0}", page(), "k", true, "",
             "class");
    restyleB("a caption made empty by a descendant rule", "#b{background:#eee} .k caption{height:0}", page(), "k", true, "",
             "class");
    restyleB("border-collapse by a class", ".k{border-collapse:collapse}", page(), "k", false, "rule: border-collapse",
             "class");
    // litehtml stores border-spacing as its -litehtml-border-spacing-x and -y halves, the rule's declarations.
    restyleB("border-spacing by a class", ".k{border-spacing:4px}", page(), "k", false,
             "rule: -litehtml-border-spacing-x", "class");
    restyleB("table-layout by a class", ".k{table-layout:fixed}", page(), "k", false, "rule: table-layout", "class");
    restyleB("the border attribute", "", page(), "2", false, "attribute: border", "border");
    // display:block by a class: another item, relinked alone (edit 92).
    {
        std::vector<Spec> kids = page();
        const char* sheet = ".k{display:block}";
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        specOf(kids, "b")->attrs["class"] = "k";
        CHECK(doc->set_element_attribute(byId(body, "b"), "class", "k"));
        structureMatchesFresh(c, doc, sheet, kids, "a table made a block");
        CHECK(observer.replaced.empty());
        CHECK(!observer.linked.empty() && !observer.unlinked.empty());
        CHECK(doc->rebuild_reason().empty());
        doc->set_render_observer(nullptr);
    }
}

// Edit 104: only paint reads a corner radius (a background's, the borders', a shadow's, an overflow clip's and a
// backdrop's corners), so a change of one keeps every render item, inline or by a rule (whose shorthand is stored as
// its corners' -x and -y halves), and paints as a fresh build.
static void testACornerRadiusKeepsTheTree() {
    const auto page = [](litehtml::string_map attrs = {}) {
        attrs["id"] = "b";
        return std::vector<Spec>{el("div", "t", attrs), el("p", "after")};
    };
    const char* sheet = "#b{background:#fc0;border:2px solid #c00;box-shadow:0 0 0 1px #00c}";
    restyleB("a radius set", sheet, page(), "border-radius:4px", true);
    restyleB("a radius changed", sheet, page({{"style", "border-radius:4px"}}), "border-radius:12px 3px", true);
    restyleB("a radius removed", sheet, page({{"style", "border-radius:4px"}}), "", true);
    restyleB("a corner's radius", sheet, page(), "border-top-left-radius:6px 2px", true);
    restyleB("a percentage radius", sheet, page(), "border-radius:50%", true);
    restyleB("a radius by a class", ".r{border-radius:5px}", page({{"style", "background:#fc0"}}), "r", true, "", "class");
    restyleB("a radius by a class removed", ".r{border-radius:5px}", page({{"style", "background:#fc0"}, {"class", "r"}}),
             "", true, "", "class");
    // An overflow clip's corners, over a block and an inline-block child.
    restyleB("a clipping box's radius", "#b{overflow:hidden;height:30px;background:#eee} #b i{display:inline-block}",
             {el("div", "", {{"id", "b"}}, {el("div", "inner"), el("i", "ib")}), el("p", "after")}, "border-radius:9px",
             true);
    const Spec row = el("tr", "", {}, {el("td", "t", {{"id", "b"}, {"style", "background:#fc0"}}), el("td", "u")});
    restyleB("a table cell's radius", "", {el("table", "", {}, {el("tbody", "", {}, {row})})},
             "background:#fc0;border-radius:4px", true);
}

// Edit 105: a custom property an element declares otherwise is read only through the var()s that name it: edit 17's
// reach matches its readers again and edit 99's judge checks each reader's properties that name it, so the declarer
// keeps its tree, and so does every reader whose properties are kept ones; each equal to a fresh build.
static void testADeclarersCustomPropertyKeepsTheTree() {
    // reason empty: every render item kept, nothing replaced, linked or unlinked; "linked": a reader's own box changed
    // and edit 92 links it alone; else replaced under it.
    const auto check = [](const char* what, const char* sheet, litehtml::string_map attrs, const char* attr,
                          const char* value, const char* reason, litehtml::string_map reader = {}) {
        attrs["id"] = "b";
        reader["id"] = "r";
        // Two blocks, so that one hidden leaves a block formatting context, linked alone (a flip is edit 106's).
        std::vector<Spec> kids = {el("div", "", attrs, {el("div", "reader", reader), el("div", "in", {{"id", "s"}})}),
                                  el("p", "after")};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        // Held, so that an item made again cannot take a kept one's address; not when replaced (its pieces count).
        std::vector<std::shared_ptr<litehtml::render_item>> before = renderItems(doc);
        std::set<const litehtml::render_item*> was, is;
        for (const auto& item : before) was.insert(item.get());
        if (*reason) before.clear();
        if (value) specOf(kids, "b")->attrs[attr] = value;
        else specOf(kids, "b")->attrs.erase(attr);
        CHECK(doc->set_element_attribute(byId(body, "b"), attr, value));
        structureMatchesFresh(c, doc, sheet, kids, what);
        for (const auto& item : renderItems(doc)) is.insert(item.get());
        const bool linked = std::string(reason) == "linked";
        const std::string want = linked ? "" : reason;
        const bool kept = !*reason && observer.replaced.empty() && observer.linked.empty() &&
                          observer.unlinked.empty() && was == is;
        if (doc->rebuild_reason() != want || (!*reason && !kept))
            std::printf("  %s: %zu replaced, %zu linked, %zu unlinked, items %s (%s)\n", what,
                        observer.replaced.size(), observer.linked.size(), observer.unlinked.size(),
                        was == is ? "kept" : "made again", doc->rebuild_reason().c_str());
        CHECK(doc->rebuild_reason() == want);
        if (linked) {
            CHECK(observer.replaced.empty() && (!observer.linked.empty() || !observer.unlinked.empty()));
        } else if (*reason) {
            CHECK(!observer.replaced.empty());
        } else {
            CHECK(kept);
        }
        doc->set_render_observer(nullptr);
    };
    const char* readers = "#r{color:var(--x,#000);width:var(--w,100px);transition:color var(--t,1s) ease}";
    check("set inline", readers, {}, "style", "--x:#c00;--w:60px;--t:2s", "");
    check("changed inline", readers, {{"style", "--x:#00c;--w:80px"}}, "style", "--x:#c00;--w:60px", "");
    check("removed inline", readers, {{"style", "--x:#c00;--w:60px"}}, "style", nullptr, "");
    check("by a class", ".k{--x:#c00;--w:60px} #r{color:var(--x,#000);width:var(--w,100px)}", {}, "class", "k", "");
    check("by a class removed", ".k{--x:#c00} #r{color:var(--x,#000)}", {{"class", "k"}}, "class", "", "");
    check("the declarer's own read", "#b{color:var(--x,#000);padding:var(--p,0)}", {}, "style", "--x:#c00;--p:3px", "");
    check("a reader's display below", "#r{display:var(--d,block)}", {}, "style", "--d:none", "linked");
    check("a reader made inline", "#r{display:var(--d,block)}", {}, "style", "--d:inline", "linked");
    check("a reader's ::before's content", "#r::before{content:var(--t,'a')}", {}, "style", "--t:'b'",
          "var(): content");
    check("the declarer's ::before's content", "#b::before{content:var(--t,'a')}", {}, "style", "--t:'b'",
          "var(): content");
    // Judged by name, as edit 99 judges: a child that declares it again reads its own value (the change shadowed),
    // and its colour is kept, as its sibling's, which reads the changed one.
    check("a child declaring it again, and its sibling", "#r{--x:#0a0;color:var(--x)} #s{color:var(--x,#000)}", {},
          "style", "--x:#c00", "");
    // A function name in any case (CSS's), in a reader's inline style and in the declarer's own.
    check("an upper-case VAR( in a reader's style", "", {}, "style", "--d:none", "linked",
          {{"style", "display:VAR(--d,block)"}});
    check("a Var( in the declarer's own style", "", {{"style", "--d:block;display:Var(--d)"}}, "style",
          "--d:none;display:Var(--d)", "linked");
    check("a chain under a display", "#r{--k2:var(--d,block);display:var(--k2)}", {}, "style", "--d:none", "linked");
    check("mixed case", "#r{color:var(--X,#000);display:var(--D,block)}", {}, "style", "--X:#c00;--D:none", "linked");
    check("mixed case by a class", ".k{--D:none} #r{display:var(--D,block)}", {}, "class", "k", "linked");
    // Beside another property in one style, that property decides as before.
    check("beside a list style", readers, {}, "style", "--x:#c00;list-style-type:square", "property: list-style-type");
}

// Edit 109: in a block formatting context, a run of inline children that changes (a child inserted, removed, or
// restyled into or out of it) gets a new anonymous block around its kept items: nothing is replaced, the parent's item
// and every element's that has one before and after stay, and the patch equals a fresh build; with `counts`, the
// subtrees told linked and unlinked are the case's.
static void runsRemadeAlone(std::vector<LinkCase>& cases, bool counts = false) {
    for (LinkCase& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, k.sheet, k.kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        auto parent = byId(body, k.parent);
        CHECK(parent != nullptr);
        if (!parent) continue;
        const std::shared_ptr<litehtml::render_item> parentItem = doc->live_item(*parent);
        // Held, so that an item made again cannot take a kept one's address.
        std::map<const element*, std::shared_ptr<litehtml::render_item>> before;
        std::vector<element::ptr> stack{body};
        while (!stack.empty()) {
            const element::ptr at = stack.back();
            stack.pop_back();
            if (auto item = doc->live_item(*at)) before[at.get()] = item;
            for (const auto& child : at->children()) stack.push_back(child);
        }
        std::vector<element::ptr> removed;
        CHECK(k.patch(doc, parent, k.kids, removed));
        // A restyled element (relinked: made again, edit 92) and its subtree are left out of the comparison.
        for (const auto& made : removed) {
            std::vector<element::ptr> again{made};
            while (!again.empty()) {
                const element::ptr at = again.back();
                again.pop_back();
                before.erase(at.get());
                for (const auto& child : at->children()) again.push_back(child);
            }
        }
        removed.clear();
        // A removed element's items let go (their text pieces count while alive).
        for (auto it = before.begin(); it != before.end();) {
            const element* at = it->first;
            while (at && at->parent()) at = at->parent().get();
            it = at == doc->root().get() ? std::next(it) : before.erase(it);
        }
        structureMatchesFresh(c, doc, k.sheet, k.kids, k.name);
        bool kept = true;
        stack = {body};
        while (!stack.empty()) {
            const element::ptr at = stack.back();
            stack.pop_back();
            auto was = before.find(at.get());
            if (was != before.end())
                if (auto now = doc->live_item(*at); now && now != was->second) kept = false;
            for (const auto& child : at->children()) stack.push_back(child);
        }
        if (!observer.replaced.empty() || !kept || !doc->rebuild_reason().empty())
            std::printf("  %s: %zu replaced, %zu linked, %zu unlinked, items %s (%s)\n", k.name, observer.replaced.size(),
                        observer.linked.size(), observer.unlinked.size(), kept ? "kept" : "made again",
                        doc->rebuild_reason().c_str());
        CHECK(observer.replaced.empty());
        CHECK(kept);
        CHECK(doc->rebuild_reason().empty());
        CHECK(doc->live_item(*parent) == parentItem);
        if (counts && (observer.linked.size() != k.linked || observer.unlinked.size() != k.unlinked))
            std::printf("  %s: %zu linked, %zu unlinked, not %zu and %zu\n", k.name, observer.linked.size(),
                        observer.unlinked.size(), k.linked, k.unlinked);
        CHECK(!counts || (observer.linked.size() == k.linked && observer.unlinked.size() == k.unlinked));
        doc->set_render_observer(nullptr);
    }
}

static void testABlockContextsRunsRemadeAlone() {
    const auto inserted = [](size_t at, Spec made) {
        return [=](auto doc, auto parent, auto& kids, auto&) {
            kids[0].kids.insert(kids[0].kids.begin() + at, made);
            return doc->insert_subtree(parent, at, build(doc, made));
        };
    };
    const auto removed = [](const char* id) {
        return [=](auto doc, auto parent, auto& kids, auto& gone) {
            auto& list = kids[0].kids;
            for (auto it = list.begin(); it != list.end(); ++it) {
                auto found = it->attrs.find("id");
                if (found != it->attrs.end() && found->second == id) {
                    list.erase(it);
                    break;
                }
            }
            gone.push_back(byId(parent, id));
            return doc->remove_subtree(byId(parent, id));
        };
    };
    const auto styled = [](const char* id, const char* style) {
        return [=](auto doc, auto parent, auto& kids, auto& made) {
            specOf(kids, id)->attrs["style"] = style;
            made.push_back(byId(parent, id));
            return doc->set_element_attribute(byId(parent, id), "style", style);
        };
    };
    std::vector<LinkCase> cases = {
        {"a span inserted into a run", {el("div", "", {{"id", "p"}}, {el("span", "one "), el("b", "two"), el("div", "blk")})},
         "p", inserted(1, el("span", "new ")), 0, 0},
        {"a span removed from a run",
         {el("div", "", {{"id", "p"}}, {el("span", "a ", {{"id", "x"}}), el("span", "b"), el("div", "blk")})}, "p",
         removed("x"), 0, 0},
        {"a block inserted in a run's middle",
         {el("div", "", {{"id", "p"}}, {el("span", "a "), el("span", "b"), el("div", "blk")})}, "p",
         inserted(1, el("div", "mid")), 0, 0},
        {"a block removed between two runs",
         {el("div", "", {{"id", "p"}}, {el("span", "a "), el("div", "mid", {{"id", "x"}}), el("span", "b"), el("div", "blk")})},
         "p", removed("x"), 0, 0},
        {"a block made inline between two runs",
         {el("div", "", {{"id", "p"}}, {el("span", "a "), el("div", "mid", {{"id", "x"}}), el("span", "b"), el("div", "blk")})},
         "p", styled("x", "display:inline"), 0, 0},
        {"an inline made a block in a run",
         {el("div", "", {{"id", "p"}}, {el("span", "a "), el("span", "mid", {{"id", "x"}}), el("span", "b"), el("div", "blk")})},
         "p", styled("x", "display:block"), 0, 0},
        {"a run left with white space alone",
         {el("div", "", {{"id", "p"}}, {el("span", " "), el("span", "a", {{"id", "x"}}), el("span", " "), el("div", "blk")})},
         "p", removed("x"), 0, 0},
        {"a span inserted between two blocks", {el("div", "", {{"id", "p"}}, {el("div", "a"), el("div", "b")})}, "p",
         inserted(1, el("span", "s")), 0, 0},
        {"a removal that joins a space to a run",
         {el("div", "", {{"id", "p"}}, {el("span", "one"), el("p", "x", {{"id", "x"}}), el("span", " "), el("p", "y")})},
         "p", removed("x"), 0, 0},
        {"a block made inline among blocks", {el("div", "", {{"id", "p"}}, {el("div", "a"), el("div", "b", {{"id", "x"}}), el("div", "c")})},
         "p", styled("x", "display:inline"), 0, 0},
        {"an inline made an inline-block in a run",
         {el("div", "", {{"id", "p"}}, {el("div", "a"), txt("x"), el("span", "b", {{"id", "x"}}), el("div", "c")})}, "p",
         styled("x", "display:inline-block"), 0, 0},
        {"a run beside an inline-block and an image",
         {el("div", "", {{"id", "p"}},
             {el("span", "a "), el("span", "ib", {{"style", "display:inline-block"}}), el("img", "", {{"src", "data:a"}}),
              el("div", "blk")})},
         "p", inserted(3, el("b", "new")), 0, 0},
    };
    runsRemadeAlone(cases);
}

// Edit 112: a block formatting context holding a table part outside a table (fix_table_parent wraps each run of them,
// with the white space beside and between them, in an anonymous table) links its other children alone, keeping the
// anonymous table while the run it wraps is unchanged: nothing is replaced, every element's item and the parent's kept,
// and the patch equals a fresh build.
static void testAnUnchangedTableRunKeepsItsAnonymousTable() {
    const auto inserted = [](size_t at, Spec made) {
        return [=](auto doc, auto parent, auto& kids, auto&) {
            kids[0].kids.insert(kids[0].kids.begin() + at, made);
            return doc->insert_subtree(parent, at, build(doc, made));
        };
    };
    const auto removedB = [](auto doc, auto parent, auto& kids, auto& gone) {
        kids[0].kids.pop_back();
        gone.push_back(byId(parent, "x"));
        return doc->remove_subtree(byId(parent, "x"));
    };
    const auto row = [](const char* a) { return el("tr", "", {}, {el("td", a), el("td", "r2")}); };
    const auto page = [](std::vector<Spec> kids) { return std::vector<Spec>{el("div", "", {{"id", "p"}}, std::move(kids))}; };
    const auto around = [&](Spec part) { return page({el("p", "a"), part, el("p", "b", {{"id", "x"}})}); };
    std::vector<LinkCase> cases = {
        {"a block inserted before a row", around(row("r1")), "p", inserted(0, el("div", "new")), 0, 0},
        {"a block inserted after a row", around(row("r1")), "p", inserted(2, el("div", "new")), 0, 0},
        {"a block appended beside a row", around(row("r1")), "p", inserted(3, el("div", "new")), 0, 0},
        {"a block removed beside a row", around(row("r1")), "p", removedB, 0, 0},
        {"an inline appended beside a row", around(row("r1")), "p", inserted(3, el("b", "bold")), 0, 0},
        {"a block inserted beside a table-cell div", around(el("div", "cell", {{"style", "display:table-cell"}})), "p",
         inserted(0, el("div", "new")), 0, 0},
        {"a block inserted beside a tbody", around(el("tbody", "", {}, {row("r1")})), "p", inserted(3, el("div", "new")), 0,
         0},
        {"a block inserted beside a run with white space",
         page({el("p", "a"), txt(" "), row("r1"), txt(" "), row("r3"), txt(" "), el("p", "b")}), "p",
         inserted(0, el("div", "new")), 0, 0},
        {"a block appended after two runs", page({row("r1"), el("p", "a"), row("r3"), el("p", "b")}), "p",
         inserted(4, el("div", "new")), 0, 0},
        {"a block inserted beside a cell and a row", page({el("p", "a"), el("td", "c"), row("r1"), el("p", "b")}), "p",
         inserted(0, el("div", "new")), 0, 0},
        {"a <p> inserted before a <tr>", page({el("p", "a"), row("r1")}), "p", inserted(0, el("p", "z")), 0, 0},
    };
    runsRemadeAlone(cases);
}

// Edit 110: a parent's children reordered (a node moved within its parent) keep their render items: nothing is replaced,
// every element's item before and after stays, the children that moved (off a longest run kept in order) are told
// linked, none unlinked but the anonymous blocks of runs made again, and the patch equals a fresh build.
static void testAMovedChildKeepsItsItems() {
    // `ids`: the parent's children in their new order (every child names an id).
    const auto ordered = [](std::vector<const char*> ids) {
        return [=](auto doc, auto parent, auto& kids, auto&) {
            Spec* holder = specOf(kids, parent->get_attr("id"));
            std::vector<Spec> specs;
            std::vector<element::ptr> order;
            for (const char* id : ids) {
                for (const Spec& s : holder->kids) {
                    auto found = s.attrs.find("id");
                    if (found != s.attrs.end() && found->second == id) specs.push_back(s);
                }
                order.push_back(byId(parent, id));
            }
            holder->kids = specs;
            std::vector<element::ptr> moved;
            return doc->move_children(parent, order, &moved);
        };
    };
    const auto blocks = [](std::vector<const char*> ids, const char* tag = "div") {
        std::vector<Spec> list;
        for (const char* id : ids) list.push_back(el(tag, id, {{"id", id}}));
        return list;
    };
    std::vector<LinkCase> cases = {
        {"a block moved first to last", {el("div", "", {{"id", "p"}}, blocks({"a", "b", "c"}))}, "p", ordered({"b", "c", "a"}),
         1, 0},
        {"a block moved last to first", {el("div", "", {{"id", "p"}}, blocks({"a", "b", "c"}))}, "p", ordered({"c", "a", "b"}),
         1, 0},
        {"a block moved to the middle", {el("div", "", {{"id", "p"}}, blocks({"a", "b", "c", "d"}))}, "p",
         ordered({"a", "d", "b", "c"}), 1, 0},
        // 04-live-poll: every option appended again in the order it has.
        {"every child appended again in its order", {el("div", "", {{"id", "p"}}, blocks({"a", "b", "c"}))}, "p",
         ordered({"a", "b", "c"}), 0, 0},
        {"a re-sort", {el("div", "", {{"id", "p"}}, blocks({"a", "b", "c", "d"}))}, "p", ordered({"d", "b", "a", "c"}), 2, 0},
        {"a list item moved", {el("ul", "", {{"id", "p"}}, blocks({"a", "b", "c"}, "li"))}, "p", ordered({"c", "a", "b"}), 1, 0},
        {"a flex item moved", {el("div", "", {{"id", "p"}, {"style", "display:flex"}}, blocks({"a", "b", "c"}))}, "p",
         ordered({"b", "c", "a"}), 1, 0},
        {"a span moved in an inline context", {el("p", "", {{"id", "p"}}, blocks({"a", "b", "c"}, "span"))}, "p",
         ordered({"b", "c", "a"}), 1, 0},
        // A run's pieces in another order: its anonymous block made again around them (edit 109).
        {"a span moved within a run",
         {el("div", "", {{"id", "p"}}, {el("span", "a", {{"id", "a"}}), el("span", "b", {{"id", "b"}}), el("div", "k", {{"id", "k"}})})},
         "p", ordered({"b", "a", "k"}), 1, 1},
        // A run moved whole past the blocks: its anonymous block kept, told linked with it.
        {"a run moved past two blocks",
         {el("div", "", {{"id", "p"}}, {el("span", "a", {{"id", "a"}}), el("div", "b", {{"id", "b"}}), el("div", "c", {{"id", "c"}})})},
         "p", ordered({"b", "c", "a"}), 1, 0},
        // Two runs joined: both anonymous blocks dropped, one made around the kept spans.
        {"a span moved across a block into a run",
         {el("div", "", {{"id", "p"}},
             {el("span", "a", {{"id", "a"}}), el("div", "b", {{"id", "b"}}), el("div", "c", {{"id", "c"}}), el("span", "d", {{"id", "d"}})})},
         "p", ordered({"b", "c", "a", "d"}), 1, 2},
        {"a child holding a float and a positioned box",
         {el("div", "", {{"id", "p"}, {"style", "position:relative"}},
             {el("div", "", {{"id", "a"}}, {el("span", "f", {{"style", "float:left"}}), el("span", "x", {{"style", "position:absolute"}})}),
              el("div", "b", {{"id", "b"}}), el("div", "c", {{"id", "c"}})})},
         "p", ordered({"b", "c", "a"}), 1, 0},
        // Matched again where a positional rule reaches (edit 90): a paint-only change keeps the item.
        {"a child moved under a :first-child rule", {el("div", "", {{"id", "p"}}, blocks({"a", "b", "c"}))}, "p",
         ordered({"c", "a", "b"}), 1, 0, "div > div:first-child{color:#c00}"},
        {"a child moved under a + rule", {el("div", "", {{"id", "p"}}, blocks({"a", "b", "c"}))}, "p", ordered({"c", "a", "b"}),
         1, 0, "#a + div{background:#eee}"},
        {"a child moved under an :nth-child rule", {el("div", "", {{"id", "p"}}, blocks({"a", "b", "c"}))}, "p",
         ordered({"b", "c", "a"}), 1, 0, "div > div:nth-child(2n){border:1px solid}"},
        // A row moved in its row group: the table's grid made again (edit 100).
        {"a row moved in a tbody",
         {el("table", "", {},
             {el("tbody", "", {{"id", "p"}},
                 {el("tr", "", {{"id", "a"}}, {el("td", "a")}), el("tr", "", {{"id", "b"}}, {el("td", "b")}),
                  el("tr", "", {{"id", "c"}}, {el("td", "c")})})})},
         "p", ordered({"c", "a", "b"}), 1, 0},
    };
    runsRemadeAlone(cases, true);
    // A child whose box a positional rule changes is relinked (edit 92): told linked as made, its old item unlinked.
    {
        std::vector<LinkCase> relinked = {
            {"a child made the first, a flex box by a rule", {el("div", "", {{"id", "p"}}, blocks({"a", "b", "c"}))}, "p",
             [&](auto doc, auto parent, auto& kids, auto& made) {
                 made.push_back(byId(parent, "c"));
                 made.push_back(byId(parent, "a"));
                 return ordered({"c", "a", "b"})(doc, parent, kids, made);
             },
             2, 2, "#p > div:first-child{display:flex}"},
        };
        runsRemadeAlone(relinked, true);
    }
    // Counters run again in a build's order (edit 78): the moved children's markers print their new numbers.
    {
        const char* sheet = "#p{counter-reset:n} #p > div{counter-increment:n} #p > div::before{content:counter(n) '. '}";
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> kids = {el("div", "", {{"id", "p"}}, blocks({"a", "b", "c"}))};
        auto doc = structureDocument(c, sheet, kids, body);
        std::vector<element::ptr> removed;
        CHECK(ordered({"c", "b", "a"})(doc, byId(body, "p"), kids, removed));
        structureMatchesFresh(c, doc, sheet, kids, "moved children counting");
    }
    // A Text's pieces moved among elements: the run made again around them.
    {
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> kids = {el("div", "", {{"id", "p"}}, {txt("one "), el("b", "two", {{"id", "b"}}), el("div", "k"), txt("three")})};
        auto doc = structureDocument(c, "", kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        auto parent = byId(body, "p");
        const auto bItem = doc->live_item(*byId(body, "b"));
        std::vector<element::ptr> children(parent->children().begin(), parent->children().end());
        // one, ' ', b, k, three → three, b, k, one, ' '
        std::vector<element::ptr> order = {children[4], children[2], children[3], children[0], children[1]};
        std::vector<element::ptr> moved;
        CHECK(doc->move_children(parent, order, &moved));
        kids[0].kids = {txt("three"), el("b", "two", {{"id", "b"}}), el("div", "k"), txt("one ")};
        structureMatchesFresh(c, doc, "", kids, "a Text moved among elements");
        CHECK(observer.replaced.empty() && doc->rebuild_reason().empty());
        CHECK(doc->live_item(*byId(body, "b")) == bItem);
        doc->set_render_observer(nullptr);
    }
}

// Edit 110: a reorder near the text-piece or the pseudo-element cap moves generated content in a build's order: the
// commit replays the style pass (edit 84) and cuts where a fresh build of the new order cuts.
static void testAReorderAtTheGeneratedCapsCutsInABuildsOrder() {
    const auto orderOf = [](const element::ptr& parent, std::vector<const char*> ids) {
        std::vector<element::ptr> out;
        for (const char* id : ids) out.push_back(byId(parent, id));
        return out;
    };
    const auto reordered = [](const std::vector<Spec>& specs, std::vector<const char*> ids) {
        std::vector<Spec> out;
        for (const char* id : ids)
            for (const Spec& s : specs)
                if (auto found = s.attrs.find("id"); found != s.attrs.end() && found->second == id) out.push_back(s);
        return out;
    };
    for (int fill : {4994, 4996}) {
        const std::vector<std::string> sheets = {"p.a::before{content:\"a1 a2 a3 a4\"} p.b::before{content:\"b1\"}"};
        const std::string filler = words(fill);
        std::vector<Spec> kids = {el("div", filler.c_str(), {{"id", "f"}}), el("p", "x", {{"class", "a"}, {"id", "a"}}),
                                  el("p", "y", {{"class", "b"}, {"id", "b"}})};
        PaintContainer c;
        auto doc = countedDocument(c, sheets, kids);
        element::ptr body = doc->root()->select_one("body");
        CHECK(doc->move_children(body, orderOf(body, {"f", "b", "a"})));
        replayMatchesFresh(c, doc, sheets, reordered(kids, {"f", "b", "a"}), "a reorder at the text-piece cap");
    }
    for (int n : {6660, 6664}) {
        const std::vector<std::string> sheets = {"i::before,i::after{content:''} u::before{content:'u'} s::before,s::after{content:'s'}"};
        std::vector<Spec> is;
        for (int k = 0; k < n; k++) is.push_back(el("i"));
        std::vector<Spec> kids = {el("div", "", {{"id", "f"}}, is), el("u", "x", {{"id", "a"}}), el("s", "y", {{"id", "b"}})};
        PaintContainer c;
        auto doc = countedDocument(c, sheets, kids);
        element::ptr body = doc->root()->select_one("body");
        CHECK(doc->move_children(body, orderOf(body, {"f", "b", "a"})));
        replayMatchesFresh(c, doc, sheets, reordered(kids, {"f", "b", "a"}), "a reorder at the pseudo-element cap");
    }
}

// Edit 118: applies `change` (which patches the document and updates `kids` to match, a hovered spec's `hover` too),
// commits and compares with a fresh build; then nothing replaced and no reason, every element's render item the same
// object, the ::before of each id in `kept` the same element with the same item, and of each id in `remade` a new one,
// linked alone (as many subtrees told linked and unlinked). The old ::before elements and their items are held weakly: a
// strong reference keeps their text pieces alive, and the counts then differ from a fresh build's.
static void printWaitsB(const char* what, const char* sheet, std::vector<Spec> kids,
                        const std::function<void(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)>& change,
                        const std::vector<std::string>& kept, const std::vector<std::string>& remade) {
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, sheet, kids, body);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    const auto generated = [](const element& el) {
        return el.tag() == litehtml::__tag_before_ || el.tag() == litehtml::__tag_after_;
    };
    std::map<const element*, std::shared_ptr<litehtml::render_item>> before;
    std::vector<element::ptr> stack{body};
    while (!stack.empty()) {
        const element::ptr el = stack.back();
        stack.pop_back();
        if (generated(*el)) continue;
        if (auto item = doc->live_item(*el)) before[el.get()] = item;
        for (const auto& child : el->children()) stack.push_back(child);
    }
    struct Held {
        std::string id;
        std::weak_ptr<element> el;
        std::weak_ptr<litehtml::render_item> item;
    };
    std::vector<Held> held;
    for (const auto* ids : {&kept, &remade}) {
        for (const std::string& id : *ids) {
            const element::ptr made = pseudoOf(byId(body, id.c_str()), litehtml::__tag_before_);
            CHECK(made && doc->live_item(*made));
            held.push_back({id, made, made ? doc->live_item(*made) : nullptr});
        }
    }
    change(doc, body, kids);
    structureMatchesFresh(c, doc, sheet, kids, what);
    bool itemsKept = true;
    for (const auto& [el, item] : before)
        if (doc->live_item(*el) != item) itemsKept = false;
    std::string wrong;
    for (size_t i = 0; i < held.size(); i++) {
        const element::ptr now = pseudoOf(byId(body, held[i].id.c_str()), litehtml::__tag_before_);
        const bool same = now && now == held[i].el.lock() && doc->live_item(*now) == held[i].item.lock();
        if (i < kept.size() && !same) wrong += " " + held[i].id + " made again";
        if (i >= kept.size() && (!now || now == held[i].el.lock())) wrong += " " + held[i].id + " not made again";
    }
    if (!observer.replaced.empty() || !itemsKept || observer.linked.size() != remade.size() ||
        observer.unlinked.size() != remade.size() || !doc->rebuild_reason().empty() || !wrong.empty())
        std::printf("  %s: %zu replaced, %zu linked, %zu unlinked, items %s,%s (%s)\n", what, observer.replaced.size(),
                    observer.linked.size(), observer.unlinked.size(), itemsKept ? "kept" : "made again", wrong.c_str(),
                    doc->rebuild_reason().c_str());
    CHECK(observer.replaced.empty());
    CHECK(itemsKept);
    CHECK(observer.linked.size() == remade.size());
    CHECK(observer.unlinked.size() == remade.size());
    CHECK(doc->rebuild_reason().empty());
    CHECK(wrong.empty());
    doc->set_render_observer(nullptr);
}

// Edit 118: litehtml adds to a counter's holder in place, so after a build the holder holds the last count, and a counted
// element matched again in a session counts once more and prints another number. Its ::before or ::after, matched as
// before, waits for the commit's counter run, whose match prints it as a build does: kept when the print is the same,
// made again (linked alone) when the run renumbers it. A rule that starts matching a counted element counts it again
// (handle_counter_properties after every add_style, as a build does), so the later ones renumber and are made again. What
// comes, goes or changes its box is decided in the session as before, and each case equals a fresh build.
static void testACountedPrintWaitsForTheRun() {
    const char* storySheet = ".d{counter-reset:story} .s{counter-increment:story;position:relative;padding-left:54px;"
                             "min-height:64px} .s::before{content:'0' counter(story);position:absolute;left:14px;top:10px}"
                             " .s:hover{background-color:#eee} .s.k{background-color:#eee}";
    const auto stories = [] {
        std::vector<Spec> list;
        for (int i = 1; i <= 6; i++) {
            const std::string id = "s" + std::to_string(i);
            list.push_back(el("div", ("story " + id).c_str(), {{"class", "s"}, {"id", id}}));
        }
        return std::vector<Spec>{el("div", "", {{"class", "d"}, {"id", "d"}}, list)};
    };
    using Change = std::function<void(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)>;
    const auto hover = [](const char* id) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
            CHECK(doc->set_pseudo_classes({{byId(body, id), {{litehtml::_hover_, true}}}}));
            specOf(kids, id)->hover = true;
        };
    };
    const auto classed = [](const char* id, const char* value) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
            CHECK(doc->set_element_attribute(byId(body, id), "class", value));
            specOf(kids, id)->attrs["class"] = value;
        };
    };
    const std::vector<std::string> all = {"s1", "s2", "s3", "s4", "s5", "s6"};
    const std::vector<std::string> first = {"s1", "s2", "s3"}, later = {"s4", "s5", "s6"};
    // The wait: 02-weekly-bare's stories, hovered and classed.
    printWaitsB("the last story hovered", storySheet, stories(), hover("s6"), all, {});
    printWaitsB("a middle story hovered", storySheet, stories(), hover("s3"), first, later);
    printWaitsB("a paint-only class on the last story", storySheet, stories(), classed("s6", "s k"), all, {});
    printWaitsB("a paint-only class on a middle story", storySheet, stories(), classed("s3", "s k"), first, later);
    const auto three = [](const char* tag) {
        return std::vector<Spec>{el("div", "", {{"class", "w"}, {"id", "w"}},
                                    {el(tag, "a", {{"class", "i"}, {"id", "a"}}), el(tag, "b", {{"class", "i"}, {"id", "b"}}),
                                     el(tag, "c", {{"class", "i"}, {"id", "c"}})})};
    };
    printWaitsB("a ::before rule's colour on a counted item",
                ".w{counter-reset:n} .i{counter-increment:n} .i::before{content:counter(n) '. '} .i.k::before{color:#c00}",
                three("div"), classed("b", "i k"), {"a", "b", "c"}, {});
    // The guards. A ::before made a block on a counted owner (in a block formatting context): forced, made again once.
    {
        std::vector<Spec> kids = {el("div", "", {{"class", "w"}, {"id", "w"}},
                                     {el("div", "a", {{"class", "i"}, {"id", "a"}}),
                                      el("div", "", {{"class", "i"}, {"id", "b"}}, {el("div", "inner")}),
                                      el("div", "c", {{"class", "i"}, {"id", "c"}})})};
        printWaitsB("a ::before made a block on a counted owner",
                    ".w{counter-reset:n} .i{counter-increment:n} .i::before{content:counter(n)} .i.k::before{display:block}",
                    kids, classed("b", "i k"), {"a", "c"}, {"b"});
    }
    // A ::before coming on a counted owner whose first child a positional rule matches, with a sibling combinator in the
    // sheets: the session notes the owner, so edit 90's sibling reach matches its children again (litehtml counts a
    // ::before among them for :first-child).
    {
        const char* sheet = ".w{counter-reset:n} .w > div{counter-increment:n} .w > div.k::before{content:counter(n)}"
                            " .w > div > p:first-child{color:#c00} .w > div + div{color:#00c}";
        std::vector<Spec> kids = {el("div", "", {{"class", "w"}, {"id", "w"}},
                                     {el("div", "", {{"id", "a"}}, {el("p", "x")}), el("div", "", {{"id", "b"}}, {el("p", "y")}),
                                      el("div", "", {{"id", "c"}}, {el("p", "z")})})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        classed("b", "k")(doc, body, kids);
        structureMatchesFresh(c, doc, sheet, kids, "a ::before coming on a counted owner beside :first-child");
        if (!observer.replaced.empty() || !doc->rebuild_reason().empty())
            std::printf("  a ::before coming beside :first-child: %zu replaced (%s)\n", observer.replaced.size(),
                        doc->rebuild_reason().c_str());
        CHECK(pseudoOf(byId(body, "b"), litehtml::__tag_before_) != nullptr);
        CHECK(observer.replaced.empty());
        doc->set_render_observer(nullptr);
    }
    // An owner that stops counting while its ::before's attr() changes: no kept set holds counter-increment, so the
    // restyle refuses before any wait; the print is a build's.
    {
        const char* sheet = ".w{counter-reset:n} .i{counter-increment:n} .i::before{content:attr(data-t)}"
                            " .i.off{counter-increment:none}";
        std::vector<Spec> kids = three("div");
        for (Spec& kid : kids[0].kids) kid.attrs["data-t"] = "t" + kid.attrs["id"];
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        classed("b", "i off")(doc, body, kids);
        CHECK(doc->set_element_attribute(byId(body, "b"), "data-t", "x"));
        specOf(kids, "b")->attrs["data-t"] = "x";
        structureMatchesFresh(c, doc, sheet, kids, "an owner that stops counting while its attr() changes");
        std::string printed;
        if (const element::ptr made = pseudoOf(byId(body, "b"), litehtml::__tag_before_)) made->get_text(printed);
        std::printf("  an owner that stops counting: prints \"%s\" (%s)\n", printed.c_str(), doc->rebuild_reason().c_str());
        CHECK(printed == "x");
    }
    // A classed story removed, and the stories reordered after a story's class, in the same session.
    {
        std::vector<Spec> kids = stories();
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, storySheet, kids, body);
        classed("s3", "s k")(doc, body, kids);
        CHECK(doc->remove_subtree(byId(body, "s3")));
        kids[0].kids.erase(kids[0].kids.begin() + 2);
        structureMatchesFresh(c, doc, storySheet, kids, "a classed story removed");
    }
    {
        std::vector<Spec> kids = stories();
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, storySheet, kids, body);
        classed("s2", "s k")(doc, body, kids);
        const element::ptr d = byId(body, "d");
        std::vector<element::ptr> order;
        for (const char* id : {"s6", "s5", "s4", "s3", "s2", "s1"}) order.push_back(byId(body, id));
        std::vector<element::ptr> moved;
        CHECK(doc->move_children(d, order, &moved));
        std::reverse(kids[0].kids.begin(), kids[0].kids.end());
        structureMatchesFresh(c, doc, storySheet, kids, "the stories reordered after a story's class");
    }
    // At the text-piece cap: a class on the last story, under and past the cap, equal to a build, counts and caps too.
    for (int fill : {4968, 4970, 4972, 4974, 4975, 4976, 4977, 4978, 4980, 4984}) {
        const std::vector<std::string> sheets = {storySheet};
        const std::string filler = words(fill);
        std::vector<Spec> kids = stories();
        kids.insert(kids.begin(), el("div", filler.c_str(), {{"id", "f"}}));
        PaintContainer c;
        auto doc = countedDocument(c, sheets, kids);
        element::ptr body = doc->root()->select_one("body");
        CHECK(doc->set_element_attribute(byId(body, "s6"), "class", "s k"));
        specOf(kids, "s6")->attrs["class"] = "s k";
        replayMatchesFresh(c, doc, sheets, kids, "a class on the last story at the cap (" + std::to_string(fill) + " words)");
    }
}

// Edit 120: a patch whose ::before or ::after comes or goes, made after a build or in the session's or the commit's own
// matches, then equal to a fresh build, nothing replaced, and every element still in the document keeping its render
// item (the positional styles here change paint only).
static void positionsFollowB(const char* what, const char* sheet, std::vector<Spec> kids,
                             const std::function<void(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)>& change) {
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, sheet, kids, body);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    // Weakly held: a removed element's item held strongly keeps its text pieces alive (text_elements() then differs).
    std::vector<std::pair<std::weak_ptr<element>, std::weak_ptr<litehtml::render_item>>> before;
    std::vector<element::ptr> stack{body};
    while (!stack.empty()) {
        const element::ptr el = stack.back();
        stack.pop_back();
        if (el->tag() == litehtml::__tag_before_ || el->tag() == litehtml::__tag_after_) continue;
        if (auto item = doc->live_item(*el)) before.emplace_back(el, item);
        for (const auto& child : el->children()) stack.push_back(child);
    }
    change(doc, body, kids);
    structureMatchesFresh(c, doc, sheet, kids, what);
    size_t madeAgain = 0;
    for (const auto& [weak, item] : before) {
        const element::ptr el = weak.lock();
        element::ptr top = el;
        while (top && top != body) top = top->parent();
        if (el && top == body && doc->live_item(*el) != item.lock()) madeAgain++;
    }
    if (!observer.replaced.empty() || madeAgain || !doc->rebuild_reason().empty())
        std::printf("  %s: %zu replaced, %zu items made again (%s)\n", what, observer.replaced.size(), madeAgain,
                    doc->rebuild_reason().c_str());
    CHECK(observer.replaced.empty());
    CHECK(madeAgain == 0);
    CHECK(doc->rebuild_reason().empty());
    doc->set_render_observer(nullptr);
}

// Edit 120: litehtml counts a ::before and an ::after among their owner's children (is_nth_child, is_nth_last_child), so
// one that comes or goes moves the owner's element children's places. Under rules positional in their subject alone
// (edit 42) the owner is a position parent then, and the commit matches its children again: noted in the session, or in
// the commit's own matches (a removal making a <p> first gives it its :first-child ::before; an insertion flipping a
// :not(:empty) ::before), whose fresh children are matched too.
static void testPositionsFollowGeneratedContent() {
    using Kids = std::vector<Spec>;
    using Change = std::function<void(const litehtml::document::ptr&, const element::ptr&, Kids&)>;
    const auto classed = [](const char* id, const char* value) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            CHECK(doc->set_element_attribute(byId(body, id), "class", value));
            specOf(kids, id)->attrs["class"] = value;
        };
    };
    const auto three = [](const char* bClass) {
        litehtml::string_map b = {{"id", "b"}};
        if (*bClass) b["class"] = bClass;
        return Kids{el("div", "", {{"class", "w"}, {"id", "w"}},
                       {el("div", "", {{"id", "a"}}, {el("p", "x"), el("p", "x2")}),
                        el("div", "", b, {el("p", "y"), el("p", "y2")}),
                        el("div", "", {{"id", "c"}}, {el("p", "z"), el("p", "z2")})})};
    };
    const char* first = ".w > div.k::before{content:'x'} .w > div > p:first-child{color:#c00}";
    positionsFollowB("a ::before coming beside p:first-child", first, three(""), classed("b", "k"));
    positionsFollowB("a ::before going beside p:first-child", first, three("k"), classed("b", ""));
    positionsFollowB("an ::after coming beside p:last-child",
                     ".w > div.k::after{content:'x'} .w > div > p:last-child{color:#c00}", three(""), classed("b", "k"));
    positionsFollowB("a ::before coming beside p:nth-child(2)",
                     ".w > div.k::before{content:'x'} .w > div > p:nth-child(2){color:#c00}", three(""), classed("b", "k"));
    positionsFollowB("a ::before coming beside a descendant p:first-child",
                     ".w div.k::before{content:'x'} .w div p:first-child{color:#c00}", three(""), classed("b", "k"));
    positionsFollowB("a ::before coming beside p:only-child",
                     ".w > div.k::before{content:'x'} .w > div > p:only-child{color:#c00}",
                     Kids{el("div", "", {{"class", "w"}, {"id", "w"}}, {el("div", "", {{"id", "b"}}, {el("p", "y")})})},
                     classed("b", "k"));
    positionsFollowB("a ::before coming by :hover beside p:first-child",
                     ".w > div:hover::before{content:'x'} .w > div > p:first-child{color:#c00}", three(""),
                     [](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
                         CHECK(doc->set_pseudo_classes({{byId(body, "b"), {{litehtml::_hover_, true}}}}));
                         specOf(kids, "b")->hover = true;
                     });
    positionsFollowB("an ::after going beside p:nth-last-child(2)",
                     ".w > div.k::after{content:'x'} .w > div > p:nth-last-child(2){color:#c00}",
                     Kids{el("div", "", {{"class", "w"}, {"id", "w"}},
                             {el("div", "", {{"id", "b"}, {"class", "k"}}, {el("p", "y"), el("p", "y2"), el("p", "y3")})})},
                     classed("b", ""));
    // In the commit: a removal makes p#b first, edit 42's match gives it its ::before, which shifts its spans.
    const char* nested = "p:first-child::before{content:'>'} p > span:first-child{color:#c00}";
    positionsFollowB("a removal making a <p> first, its ::before coming in the commit", nested,
                     Kids{el("div", "", {{"id", "w"}}, {el("p", "a", {{"id", "a"}}),
                                                        el("p", "", {{"id", "b"}}, {el("span", "s1"), el("span", "s2")})})},
                     [](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
                         CHECK(doc->remove_subtree(byId(body, "a")));
                         auto& w = specOf(kids, "w")->kids;
                         w.erase(w.begin());
                     });
    // In the commit: an insertion into an empty div flips its :not(:empty) ::before, after the fresh <p> was styled. The
    // div's formatting context flips too (edit 106: a new item of the other kind), so it is compared with a build only.
    {
        const char* sheet = "div:not(:empty)::before{content:'-'} div > p:first-child{color:#c00}";
        Kids kids{el("div", "", {{"id", "w"}})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        CHECK(doc->insert_subtree(byId(body, "w"), 0, build(doc, el("p", "new"))));
        specOf(kids, "w")->kids.push_back(el("p", "new"));
        structureMatchesFresh(c, doc, sheet, kids, "an insertion bringing a :not(:empty) ::before, the fresh <p> matched again");
    }
    // Both: a span inserted into p#b (styled first, as a session note's fresh child), then p#a removed.
    positionsFollowB("a fresh span under a <p> whose ::before comes in the commit", nested,
                     Kids{el("div", "", {{"id", "w"}}, {el("p", "a", {{"id", "a"}}),
                                                        el("p", "", {{"id", "b"}}, {el("span", "s1")})})},
                     [](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
                         CHECK(doc->insert_subtree(byId(body, "b"), 0, build(doc, el("span", "s0"))));
                         auto& b = specOf(kids, "b")->kids;
                         b.insert(b.begin(), el("span", "s0"));
                         CHECK(doc->remove_subtree(byId(body, "a")));
                         auto& w = specOf(kids, "w")->kids;
                         w.erase(w.begin());
                     });
    // Guards. Both mechanisms in one sheet: edit 90's reach (a sibling combinator) runs beside the position parents.
    positionsFollowB("a ::before coming beside p:first-child and a sibling combinator",
                     ".w > div.k::before{content:'x'} .w > div > p:first-child{color:#c00} .w > div + div{color:#00c}",
                     three(""), classed("b", "k"));
    // A removal emptying a div whose :empty ::before then comes: nothing of another parent moves.
    positionsFollowB("a removal bringing an :empty ::before", "div:empty::before{content:'-'} div > p:first-child{color:#c00}",
                     Kids{el("div", "", {{"id", "w"}}, {el("span", "s", {{"id", "s"}})}),
                          el("div", "", {{"id", "v"}}, {el("p", "v")})},
                     [](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
                         CHECK(doc->remove_subtree(byId(body, "s")));
                         specOf(kids, "w")->kids.clear();
                     });
    // A ::before or ::after there all along (the author pass made it) beside a positional rule a flip starts matching:
    // the candidates differing_matches tests, a match outside any sheet's pass, count every child; the match in place,
    // the author sheet's pass, counts the author-made one. A clearfix ::after, a decorative overlay ::before.
    positionsFollowB("a class flip beside a ::before there all along, p:nth-child(2)",
                     ".w > div::before{content:'x'} .w.on > div > p:nth-child(2){color:#c00}", three(""), classed("w", "w on"));
    positionsFollowB("a class flip beside an ::after there all along, p:nth-last-child(2)",
                     ".w > div::after{content:'x'} .w.on > div > p:nth-last-child(2){color:#c00}", three(""),
                     classed("w", "w on"));
    positionsFollowB("a clearfix ::after, a class on the list, :not(:last-child)",
                     ".list::after{content:'';display:table;clear:both} .list.x > div:not(:last-child){color:#00c}",
                     Kids{el("div", "", {{"class", "list"}, {"id", "l"}}, {el("div", "i1"), el("div", "i2"), el("div", "i3")})},
                     classed("l", "list x"));
    const char* overlay = ".card{position:relative} .card::before{content:'';position:absolute;left:0;top:0;width:4px;"
                          "height:4px;background:#0c0}";
    positionsFollowB("an overlay ::before, a class on the card, :not(:first-child)",
                     (std::string(overlay) + " .card.on > :not(:first-child){color:#c00}").c_str(),
                     Kids{el("div", "", {{"class", "card"}, {"id", "k"}}, {el("p", "title"), el("p", "body")})},
                     classed("k", "card on"));
    positionsFollowB("an overlay ::before, the card hovered, p:nth-child(2)",
                     (std::string(overlay) + " .card:hover > p:nth-child(2){color:#c00}").c_str(),
                     Kids{el("div", "", {{"class", "card"}, {"id", "k"}}, {el("p", "title"), el("p", "body")})},
                     [](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
                         CHECK(doc->set_pseudo_classes({{byId(body, "k"), {{litehtml::_hover_, true}}}}));
                         specOf(kids, "k")->hover = true;
                     });
    // Edit 90's reach (a sibling combinator) makes x's ::before go or come after the drains matched its children (a child
    // of x removed): a third drain takes x's note.
    for (bool coming : {false, true}) {
        const char* sheet = ".w > div + div::before{content:'>'} .w > div > p:nth-child(2){color:#c00}";
        Spec x = el("div", "", {{"id", "x"}}, {el("p", "x1"), el("p", "x2"), el("span", "s", {{"id", "s"}})});
        Kids kids{el("div", "", {{"class", "w"}, {"id", "w"}},
                     coming ? std::vector<Spec>{x} : std::vector<Spec>{el("div", "", {{"id", "a"}}, {el("p", "a1")}), x})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        CHECK(doc->remove_subtree(byId(body, "s")));
        specOf(kids, "x")->kids.pop_back();
        auto& w = specOf(kids, "w")->kids;
        if (coming) {
            CHECK(doc->insert_subtree(byId(body, "w"), 0, build(doc, el("div", "n"))));
            w.insert(w.begin(), el("div", "n"));
        } else {
            CHECK(doc->remove_subtree(byId(body, "a")));
            w.erase(w.begin());
        }
        structureMatchesFresh(c, doc, sheet, kids, coming ? "edit 90's reach bringing x's ::before after the drains"
                                                          : "edit 90's reach taking x's ::before after the drains");
    }
    // Replaced, so equal to a fresh build only: an insertion taking an :empty ::before away, and a var() read making a
    // ::before come and go (`var(): content`).
    {
        const char* sheet = "div:empty::before{content:'-'} div > p:first-child{color:#c00}";
        Kids kids{el("div", "", {{"id", "w"}})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        CHECK(doc->insert_subtree(byId(body, "w"), 0, build(doc, el("p", "new"))));
        specOf(kids, "w")->kids.push_back(el("p", "new"));
        structureMatchesFresh(c, doc, sheet, kids, "an insertion taking an :empty ::before away");
    }
    for (const char* sheet : {".w{--c:none} .w.on{--c:'x'} .i::before{content:var(--c)} .w > div > p:first-child{color:#c00}",
                              ".w{--c:'x'} .w.on{--c:none} .i::before{content:var(--c)} .w > div > p:first-child{color:#c00}"}) {
        Kids kids{el("div", "", {{"class", "w"}, {"id", "w"}},
                     {el("div", "", {{"id", "a"}, {"class", "i"}}, {el("p", "x"), el("p", "x2")}),
                      el("div", "", {{"id", "b"}, {"class", "i"}}, {el("p", "y"), el("p", "y2")})})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        classed("w", "w on")(doc, body, kids);
        structureMatchesFresh(c, doc, sheet, kids, "a var() read making a ::before come or go");
    }
}

// Edit 121: an element the session matched (a style set, a hover, a class taken off) and then removed, itself or with
// an ancestor, gave its style charges back when it left (release_style_charges); the commit neither restyles it nor
// matches it again, so they stay given back: equal to a fresh build, style bytes included. One removed and inserted
// again in the session is in the document and is restyled.
static void testARemovedElementChargesNoStyleBytes() {
    using Kids = std::vector<Spec>;
    using Change = std::function<void(const litehtml::document::ptr&, const element::ptr&, Kids&)>;
    const auto same = [](const char* what, const char* sheet, Kids kids, const Change& change) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        change(doc, body, kids);
        structureMatchesFresh(c, doc, sheet, kids, what);
    };
    const auto two = [] {
        return Kids{el("div", "", {{"class", "w"}, {"id", "w"}},
                       {el("p", "one", {{"class", "i"}, {"id", "a"}}), el("p", "two", {{"class", "i"}, {"id", "b"}})})};
    };
    const auto styled = [](const char* style, bool remove) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            CHECK(doc->set_element_attribute(byId(body, "a"), "style", style));
            if (remove) {
                CHECK(doc->remove_subtree(byId(body, "a")));
                auto& w = specOf(kids, "w")->kids;
                w.erase(w.begin());
            } else {
                specOf(kids, "a")->attrs["style"] = style;
            }
        };
    };
    const char* reader = ".i::before{content:'a';color:var(--c,#000)}";
    same("a var() reader's ::before styled then removed", reader, two(), styled("color:#00c", true));
    same("a var() reader styled then removed", ".i{color:var(--c,#000)}", two(), styled("background-color:#00c", true));
    same("a var() reader hovered then removed", ".i::before{content:'a';color:var(--c,#000)} .i:hover{color:#c00}", two(),
         [](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
             CHECK(doc->set_pseudo_classes({{byId(body, "a"), {{litehtml::_hover_, true}}}}));
             CHECK(doc->remove_subtree(byId(body, "a")));
             auto& w = specOf(kids, "w")->kids;
             w.erase(w.begin());
         });
    // Two levels down: the styled reader inside an ancestor the session removes.
    same("a var() reader styled, its grandparent removed", reader,
         Kids{el("div", "", {{"class", "w"}, {"id", "w"}},
                 {el("div", "", {{"id", "g"}}, {el("div", "", {{"id", "h"}}, {el("p", "one", {{"class", "i"}, {"id", "a"}})})}),
                  el("p", "two", {{"class", "i"}, {"id", "b"}})})},
         [](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
             CHECK(doc->set_element_attribute(byId(body, "a"), "style", "color:#00c"));
             CHECK(doc->remove_subtree(byId(body, "g")));
             auto& w = specOf(kids, "w")->kids;
             w.erase(w.begin());
         });
    // A class taken off a child whose parent the session then removes, under rules reading positions and siblings: the
    // change's reach (the child and its later sibling) is out of the document.
    const char* boxes = ".i{display:inline-block} .i::before{content:'x'}";
    const char* positions = " .i:first-child{color:#00c} .i:nth-child(2n){background-color:#ffe} .i + .i{margin-top:1px}";
    const auto nest = [] {
        return Kids{el("div", "", {{"class", "w"}, {"id", "w"}},
                       {el("div", "it", {{"class", "i"}, {"id", "a"}},
                           {el("div", "", {{"class", "w"}, {"id", "w2"}},
                               {el("div", "b", {{"class", "i"}, {"id", "b"}}), el("div", "c", {{"class", "i"}, {"id", "c"}})})}),
                        el("div", "d", {{"class", "i"}, {"id", "d"}})})};
    };
    const auto classOffThenParentRemoved = [](bool putBack, bool hoverBetween = false) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            CHECK(doc->set_element_attribute(byId(body, "b"), "class", ""));
            specOf(kids, "b")->attrs.erase("class");
            const element::ptr w2 = byId(body, "w2");
            CHECK(doc->remove_subtree(w2));
            if (hoverBetween) {
                CHECK(doc->set_pseudo_classes({{byId(body, "d"), {{litehtml::_hover_, true}}}}));
                specOf(kids, "d")->hover = true;
            }
            if (putBack) {
                const element::ptr a = byId(body, "a");
                CHECK(doc->insert_subtree(a, a->children().size(), w2));
            } else {
                specOf(kids, "a")->kids.clear();
            }
        };
    };
    same("a class taken off, its parent removed, under positional and sibling rules",
         (std::string(boxes) + positions).c_str(), nest(), classOffThenParentRemoved(false));
    // Guards: no var(); no positional rules; no removal; a removal alone; removed and inserted again in the session.
    same("a plain reader styled then removed", ".i{color:#000}", two(), styled("background-color:#00c", true));
    same("a class taken off, its parent removed, no positional rules", boxes, nest(), classOffThenParentRemoved(false));
    same("a var() reader styled", reader, two(), styled("color:#00c", false));
    same("a var() reader removed", reader, two(), [](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
        CHECK(doc->remove_subtree(byId(body, "a")));
        auto& w = specOf(kids, "w")->kids;
        w.erase(w.begin());
    });
    // Removed and inserted again in the session: in the document at the commit, so restyled (its new style painted; the
    // dump, paint and pieces compared). Its style bytes are an older drift, left as it was: removal gave its charges back
    // but kept its declarations, so styling it again charges no growth (1,232 against a build's 1,936 here); so is a
    // positional ::before or ::after such an element held (VENDOR.md edit 121).
    {
        PaintContainer c;
        element::ptr body;
        Kids kids = two();
        auto doc = structureDocument(c, reader, kids, body);
        const element::ptr a = byId(body, "a");
        CHECK(doc->set_element_attribute(a, "style", "color:#00c"));
        CHECK(doc->remove_subtree(a));
        const element::ptr w = byId(body, "w");
        CHECK(doc->insert_subtree(w, w->children().size(), a));
        auto& kidsOfW = specOf(kids, "w")->kids;
        Spec moved = kidsOfW.front();
        moved.attrs["style"] = "color:#00c";
        kidsOfW.erase(kidsOfW.begin());
        kidsOfW.push_back(moved);
        doc->commit_patch();
        doc->render(litehtml::pixel_t(200.0f));
        PaintContainer fresh;
        element::ptr freshBody;
        auto reference = structureDocument(fresh, reader, kids, freshBody);
        const bool same = dump_of(doc) == dump_of(reference) && painted(c, doc) == painted(fresh, reference) &&
                          doc->text_elements() == reference->text_elements();
        if (!same) std::printf("  a var() reader styled, removed and inserted again: not a build's\n%s---\n%s", dump_of(doc).c_str(),
                               dump_of(reference).c_str());
        CHECK(same);
    }
    same("a class taken off, its parent removed and inserted again, under positional and sibling rules",
         (std::string(boxes) + positions).c_str(), nest(), classOffThenParentRemoved(true));
    // A pseudo-class flipped while the parent is out matches the session's attribute changes so far over their reach first
    // (set_pseudo_classes): the change on b, out of the document then, waits for the commit's, where b is in it again.
    same("a class taken off, its parent removed, a hover elsewhere, the parent inserted again",
         (std::string(boxes) + positions + " .i:hover{color:#c00}").c_str(), nest(), classOffThenParentRemoved(true, true));
    // Near the style budget: 400 readers whose ::before splices a long --c, the build just under max_style_bytes; 20 of
    // them styled and removed in one session cut nothing a build does not (their splices are not charged again).
    {
        const auto page = [](size_t valueBytes, std::string& sheet) {
            sheet = std::string(".w{--c:") + std::string(valueBytes, 'a') + "} .i::before{content:'a';color:var(--c,#000)}";
            Kids list;
            for (int i = 0; i < 400; i++)
                list.push_back(el("p", "x", {{"class", "i"}, {"id", ("r" + std::to_string(i)).c_str()}}));
            return Kids{el("div", "", {{"class", "w"}, {"id", "w"}}, list)};
        };
        std::string sheet;
        // The build's charge is linear in --c's length (a fixed part and a part per byte): two builds well under the
        // budget give both, and --c is sized for 90% of it.
        const auto charged = [&](size_t valueBytes) {
            PaintContainer probe;
            element::ptr body;
            Kids kids = page(valueBytes, sheet);
            return double(structureDocument(probe, sheet.c_str(), kids, body)->style_bytes_charged());
        };
        const double small = charged(1000), large = charged(2000);
        const double perByte = (large - small) / 1000.0;
        const size_t valueBytes =
            size_t((0.90 * double(litehtml::document::max_style_bytes) - (small - perByte * 1000.0)) / perByte);
        PaintContainer c;
        element::ptr body;
        Kids kids = page(valueBytes, sheet);
        auto doc = structureDocument(c, sheet.c_str(), kids, body);
        if (doc->style_bytes_limited() || doc->style_bytes_charged() < litehtml::document::max_style_bytes / 10 * 8)
            std::printf("  near the budget: %zu charged by the build (--c %zu bytes)\n", doc->style_bytes_charged(), valueBytes);
        CHECK(!doc->style_bytes_limited());
        CHECK(doc->style_bytes_charged() >= litehtml::document::max_style_bytes / 10 * 8);
        auto& list = specOf(kids, "w")->kids;
        for (int i = 0; i < 20; i++) {
            const std::string id = "r" + std::to_string(i);
            CHECK(doc->set_element_attribute(byId(body, id.c_str()), "style", "color:#00c"));
            CHECK(doc->remove_subtree(byId(body, id.c_str())));
        }
        list.erase(list.begin(), list.begin() + 20);
        structureMatchesFresh(c, doc, sheet.c_str(), kids, "20 var() readers styled and removed near the style budget");
    }
    // Linear: 1,000 elements under a 100-deep chain (margin-less blocks, as testRelinkWalksAreLinear's), each one's class
    // changed in one session; the commit's ancestor walks, memoized, step through each chain element once, not once each.
    {
        const char* sheet = ".i.k{color:#c00}";
        Kids list;
        for (int i = 0; i < 1000; i++)
            list.push_back(el("div", "x", {{"class", "i"}, {"id", ("p" + std::to_string(i)).c_str()}}));
        Spec chain = el("div", "", {{"id", "deep"}}, list);
        for (int depth = 0; depth < 100; depth++)
            chain = el("div", "", {}, {chain});
        Kids kids{chain};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        for (int i = 0; i < 1000; i++) {
            const std::string id = "p" + std::to_string(i);
            CHECK(doc->set_element_attribute(byId(body, id.c_str()), "class", "i k"));
            specOf(kids, id.c_str())->attrs["class"] = "i k";
        }
        const uint64_t walked = doc->replacement_steps();
        structureMatchesFresh(c, doc, sheet, kids, "1,000 elements under a 100-deep chain");
        const uint64_t steps = doc->replacement_steps() - walked;
        if (steps >= 1000 * 12) std::printf("  1,000 elements under a 100-deep chain: %llu steps\n", (unsigned long long)steps);
        CHECK(steps < 1000 * 12);
    }
}

// Edit 114: under the text-piece cap a ::before made again links alone; past it (4,996 filler words and the new content's
// four pieces cross 5,000) the commit replays the style pass in a build's order (edit 84), the ::before the session made is
// the replay's no longer, and its owner is replaced as before. Each equal to a build.
static void testAPseudoElementRemadeAtTheCapIsReplayed() {
    for (int fill : {4994, 4996}) {
        const std::vector<std::string> sheets = {"p::before{content:\"a1\"} p.k::before{content:\"a1 a2 a3 a4\"}"};
        const std::string filler = words(fill);
        std::vector<Spec> kids = {el("div", filler.c_str(), {{"id", "f"}}), el("p", "x", {{"id", "b"}})};
        PaintContainer c;
        auto doc = countedDocument(c, sheets, kids);
        element::ptr body = doc->root()->select_one("body");
        CHECK(doc->set_element_attribute(byId(body, "b"), "class", "k"));
        specOf(kids, "b")->attrs["class"] = "k";
        replayMatchesFresh(c, doc, sheets, kids, "a ::before made again at the text-piece cap");
        const std::string want = fill == 4996 ? "pseudo-element children" : "";
        if (doc->rebuild_reason() != want)
            std::printf("  a ::before made again at the cap (%d): \"%s\"\n", fill, doc->rebuild_reason().c_str());
        CHECK(doc->rebuild_reason() == want);
    }
}

// Edit 121: what the session removed, itself or with an ancestor, is no seed of the commit's. Matched and then taken out
// with its parent, an element keeps its old render item under its old ancestors' until the commit; were it a seed, its
// boundary would be that item, made again under a parent another boundary's replacement releases, and the new item's
// layout marks would walk the released items back into the layout's lists (read by the next layout after it frees them).
// Two ways such an element is a seed: at the text-piece cap the replay makes every owner of a ::before the session made
// again one (edit 84), and a match that keeps no tree (a white-space change) makes its element one at once. Nothing
// replaced is out of the document, and the result is a build's.
static void testWhatTheSessionRemovedIsNoSeed() {
    // Hears each replacement while its old subtree is alive: whether the old item's element is in the document.
    struct Replacements : RecordingObserver {
        element::ptr root;
        int detached = 0;
        void subtree_replaced(const litehtml::render_item* old_item, const std::shared_ptr<litehtml::render_item>& new_item) override {
            RecordingObserver::subtree_replaced(old_item, new_item);
            element::ptr el = old_item->src_el();
            while (el && el != root) el = el->parent();
            if (!el) detached++;
        }
    };
    const auto session = [](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
        CHECK(doc->set_element_attribute(byId(body, "y"), "class", "o k"));
        CHECK(doc->set_element_attribute(byId(body, "x"), "class", "o k"));
        CHECK(doc->remove_subtree(byId(body, "p")));
        specOf(kids, "x")->attrs["class"] = "o k";
        specOf(kids, "x")->kids.clear();
    };
    const auto nest = [](const char* filler) {
        std::vector<Spec> kids;
        if (*filler) kids.push_back(el("div", filler, {{"id", "f"}}));
        kids.push_back(el("div", "x", {{"class", "o"}, {"id", "x"}},
                          {el("div", "", {{"id", "p"}}, {el("div", "y", {{"class", "o"}, {"id", "y"}})})}));
        return kids;
    };
    {
        const std::vector<std::string> sheets = {".o::before{content:\"a1\"} .o.k::before{content:\"a1 a2 a3 a4\"}"};
        const std::string filler = words(4996);
        std::vector<Spec> kids = nest(filler.c_str());
        PaintContainer c;
        auto doc = countedDocument(c, sheets, kids);
        Replacements seen;
        seen.root = doc->root();
        doc->set_render_observer(&seen);
        element::ptr body = doc->root()->select_one("body");
        session(doc, body, kids);
        replayMatchesFresh(c, doc, sheets, kids, "an owner remade and taken out with its parent at the text-piece cap");
        if (doc->rebuild_reason() != "pseudo-element children" || seen.detached != 0 || seen.replaced.empty())
            std::printf("  an owner remade and taken out at the cap: \"%s\", %zu replaced, %d out of the document\n",
                        doc->rebuild_reason().c_str(), seen.replaced.size(), seen.detached);
        CHECK(doc->rebuild_reason() == "pseudo-element children"); // the replay ran
        CHECK(!seen.replaced.empty());
        CHECK(seen.detached == 0);
        doc->set_render_observer(nullptr);
    }
    {
        const char* sheet = ".o.k{white-space:pre}";
        std::vector<Spec> kids = nest("");
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        Replacements seen;
        seen.root = doc->root();
        doc->set_render_observer(&seen);
        session(doc, body, kids);
        structureMatchesFresh(c, doc, sheet, kids, "a match keeping no tree, then its parent taken out");
        if (seen.detached != 0 || seen.replaced.empty())
            std::printf("  a match keeping no tree, then taken out: \"%s\", %zu replaced, %d out of the document\n",
                        doc->rebuild_reason().c_str(), seen.replaced.size(), seen.detached);
        CHECK(!seen.replaced.empty());
        CHECK(seen.detached == 0);
        doc->set_render_observer(nullptr);
    }
}

// Edit 122: an element matched again in place has its children set aside while it is matched (rematch), and the
// ::before and ::after the match makes are matched then; litehtml counts them among the element's children, so a
// positional or sibling rule reads their places in the order the match puts the children back, as a build's pass reads
// them: an ::after after the <p>, never alone. Each equal to a build.
static void testAMatchInPlaceCountsTheChildrenSetAside() {
    using Kids = std::vector<Spec>;
    const auto owner = [](int paragraphs) {
        Kids ps;
        for (int i = 0; i < paragraphs; i++) ps.push_back(el("p", "x", {{"id", ("x" + std::to_string(i)).c_str()}}));
        return Kids{el("div", "", {{"class", "e"}, {"id", "o"}}, ps)};
    };
    const auto classed = [](const char* sheet, const char* what, Kids kids) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        CHECK(doc->set_element_attribute(byId(body, "o"), "class", "e z"));
        specOf(kids, "o")->attrs["class"] = "e z";
        structureMatchesFresh(c, doc, sheet, kids, what);
    };
    const struct {
        const char* sheet;
        const char* what;
    } sheets[] = {
        {".e::after{content:'a'} div > *:first-child{color:#c00}", "an ::after against :first-child"},
        {".e::before{content:'b'} div > *:last-child{color:#c00}", "a ::before against :last-child"},
        {".e::after{content:'a'} div > :only-child{color:#c00}", "an ::after against :only-child"},
        {".e::after{content:'a'} div > :nth-child(2){color:#c00}", "an ::after against :nth-child(2)"},
        {".e::before{content:'b'} div > :nth-last-child(2){color:#c00}", "a ::before against :nth-last-child(2)"},
        {".e::after{content:'a'} div > p + *{color:#c00}", "an ::after against p + *"},
        {".e::after{content:'a'} div > p ~ *{color:#c00}", "an ::after against p ~ *"},
        {".e.z::after{content:'a'} div > *:first-child{color:#c00}", "an ::after the class brings, against :first-child"},
        // Review Focus 2: through the `of S` list.
        {".e::after{content:'a'} div > :nth-child(2 of *){color:#c00}", "an ::after against :nth-child(2 of *)"},
        // Guards: no positional rule; no generated content; a ::before that is the first child in a build too.
        {".e::after{content:'a'} div > *{color:#c00}", "an ::after, no positional rule"},
        {"div > *:first-child{color:#c00}", "no generated content"},
        {".e::before{content:'b'} div > *:first-child{color:#c00}", "a ::before against :first-child"},
    };
    for (const auto& k : sheets) classed(k.sheet, k.what, owner(1));
    // Review Focus 1: 20 <p>, more than the 16 past which a build's sibling lookups use an index (an index a match in
    // place never enters).
    classed(".e::after{content:'a'} div > p + *{color:#c00}", "an ::after after 20 <p> against p + *", owner(20));
    // A hover matches the owner in place too.
    {
        const char* sheet = ".e::after{content:'a'} .e:hover{color:#00c} div > *:first-child{color:#c00}";
        Kids kids = owner(1);
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        CHECK(doc->set_pseudo_classes({{byId(body, "o"), {{litehtml::_hover_, true}}}}));
        specOf(kids, "o")->hover = true;
        structureMatchesFresh(c, doc, sheet, kids, "a hovered owner's ::after against :first-child");
    }
}

// Edit 123: the commit styles the subtrees the session inserted first; a ::before or ::after that comes or goes later in
// the commit (edit 88's matches, edit 90's reach, the drains) moves the fresh children of its owner, whose subtrees were
// matched with the old places. Each such subtree is matched again, whole and in tree order, after the var() readers: a
// rule positional outside its subject (p:first-child > span) reads the final places. Each equal to a build.
static void testAFreshSubtreeMovedInTheCommitIsMatchedAgain() {
    using Kids = std::vector<Spec>;
    using Change = std::function<void(const litehtml::document::ptr&, const element::ptr&, Kids&)>;
    const auto same = [](const char* what, const char* sheet, Kids kids, const Change& change) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        change(doc, body, kids);
        structureMatchesFresh(c, doc, sheet, kids, what);
    };
    const auto into = [](const char* parent, size_t at, Spec s) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            CHECK(doc->insert_subtree(byId(body, parent), at, build(doc, s)));
            auto& list = specOf(kids, parent)->kids;
            list.insert(list.begin() + long(at), s);
        };
    };
    // At the end of the parent's children, before an ::after, as WidgetRuntime inserts without an anchor (endIndex).
    const auto atEnd = [](const char* parent, Spec s) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            const element::ptr into = byId(body, parent);
            const auto& children = into->children();
            const size_t end = children.size() - (!children.empty() && children.back()->tag() == litehtml::__tag_after_ ? 1 : 0);
            CHECK(doc->insert_subtree(into, end, build(doc, s)));
            specOf(kids, parent)->kids.push_back(s);
        };
    };
    const auto both = [](Change a, Change b) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            a(doc, body, kids);
            b(doc, body, kids);
        };
    };
    const auto classOf = [](const char* id, const char* cls) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            CHECK(doc->set_element_attribute(byId(body, id), "class", cls));
            specOf(kids, id)->attrs["class"] = cls;
        };
    };
    const auto empty = [] { return Kids{el("div", "", {{"class", "o"}, {"id", "o"}})}; };
    const auto inW = [] { return Kids{el("div", "", {{"class", "w"}, {"id", "w"}}, {el("div", "", {{"class", "o"}, {"id", "o"}})})}; };
    const Spec pSpan = el("p", "", {{"id", "p"}}, {el("span", "s", {{"id", "s"}})});
    // Edit 88 brings the ::before: a rule positional outside its subject, through a child and a descendant combinator.
    same("a fresh p > span under a :not(:empty)::before, p:first-child > span",
         ".o:not(:empty)::before{content:'-'} .o > p:first-child > span{color:#c00}", empty(), into("o", 0, pSpan));
    same("a fresh p > b > span under a :not(:empty)::before, p:first-child span",
         ".o:not(:empty)::before{content:'-'} .o > p:first-child span{color:#c00}", empty(),
         into("o", 0, el("p", "", {{"id", "p"}}, {el("b", "", {{"id", "bb"}}, {el("span", "s", {{"id", "s"}})})})));
    // A var() reader's ::before exists from the build whatever --c is (content:var() makes the element), so the
    // readers' match after the commit's last drain moves nothing: a guard, the p inserted after the ::before as
    // WidgetRuntime inserts it.
    same("a fresh p > span after a var() reader's ::before, p:first-child > span",
         ".w{--c:none} .w.on{--c:'x'} .o::before{content:var(--c)} .o > p:first-child > span{color:#c00}", inW(),
         both(atEnd("o", pSpan), classOf("w", "w on")));
    same("a fresh p after a var() reader's ::before, p:first-child",
         ".w{--c:none} .w.on{--c:'x'} .o::before{content:var(--c)} .o > p:first-child{color:#c00}", inW(),
         both(atEnd("o", pSpan), classOf("w", "w on")));
    // Edit 90's reach brings it: .a inserted before .o.
    same("a fresh p > span under a ::before edit 90's reach brings (.a + .o)",
         ".a + .o::before{content:'-'} .o > p:first-child > span{color:#c00}",
         Kids{el("div", "x", {{"id", "x"}}), el("div", "", {{"class", "o"}, {"id", "o"}})},
         both(into("o", 0, pSpan), [](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
             Spec a = el("div", "a", {{"class", "a"}, {"id", "a"}});
             CHECK(doc->insert_subtree(body, 1, build(doc, a)));
             kids.insert(kids.begin() + 1, a);
         }));
    // Review Focus 4: the walk's match of the div drops the div's own ::before, which makes the p first again.
    same("a nested move: the fresh div loses its ::before, its p first again",
         ".o:not(:empty)::before{content:'-'} .o > div:first-child::before{content:'*'} .o > div > p:first-child > span{color:#c00}",
         empty(), into("o", 0, el("div", "", {{"id", "d"}}, {pSpan})));
    // A kept child between the moved owner and the fresh subtree: a rule positional outside its subject reads the kept
    // child's place through it (edit 90's reach or the drain matches the kept .k; the fresh p > span below is the
    // walk's).
    const auto keptK = [] {
        return Kids{el("div", "x", {{"id", "x"}}),
                    el("div", "", {{"class", "o"}, {"id", "o"}}, {el("div", "", {{"class", "k"}, {"id", "k"}})})};
    };
    const Change aBeforeO = [](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
        Spec a = el("div", "a", {{"class", "a"}, {"id", "a"}});
        CHECK(doc->insert_subtree(body, 1, build(doc, a)));
        kids.insert(kids.begin() + 1, a);
    };
    same("a fresh p > span in a kept .k, edit 90's reach bringing the owner's ::before, .k:first-child > p > span",
         ".a + .o::before{content:'-'} .o > .k:first-child > p > span{color:#c00}", keptK(),
         both(into("k", 0, pSpan), aBeforeO));
    same("a fresh p > span in a kept .k, edit 90's reach bringing the owner's ::before, .k:first-child span",
         ".a + .o::before{content:'-'} .o > .k:first-child span{color:#c00}", keptK(), both(into("k", 0, pSpan), aBeforeO));
    same("a fresh p > span in a kept .k, the drain taking the owner's ::before, .k:first-child > p > span",
         ".w > .o:first-child::before{content:'-'} .o > .k:first-child > p > span{color:#c00}",
         Kids{el("div", "", {{"class", "w"}, {"id", "w"}},
                 {el("div", "", {{"class", "o"}, {"id", "o"}}, {el("div", "", {{"class", "k"}, {"id", "k"}})})})},
         both(into("k", 0, pSpan), into("w", 0, el("i", "i", {{"id", "i"}}))));
    // Review Focus 5: a <div> of 1,000 <p> under the moved owner, each element matched once.
    {
        const char* sheet = ".o:not(:empty)::before{content:'-'} .o > div:first-child p{color:#c00}";
        Kids ps;
        for (int i = 0; i < 1000; i++) ps.push_back(el("p", "x", {{"id", ("p" + std::to_string(i)).c_str()}}));
        Kids kids = empty();
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        into("o", 0, el("div", "", {{"id", "d"}}, ps))(doc, body, kids);
        const uint64_t before = doc->replacement_steps();
        structureMatchesFresh(c, doc, sheet, kids, "a fresh div of 1,000 <p> under a :not(:empty)::before");
        const uint64_t steps = doc->replacement_steps() - before;
        if (steps >= 1000 * 4) std::printf("  a fresh div of 1,000 <p> moved in the commit: %llu steps\n", (unsigned long long)steps);
        CHECK(steps < 1000 * 4);
    }
    // Guards: the class brings the ::before in the session (before the fresh styling); a rule positional in its subject
    // alone under edit 88 (the drain matches the fresh p).
    same("a fresh p > span, the class bringing the ::before in the session",
         ".o.k::before{content:'-'} .o > p:first-child > span{color:#c00}", empty(),
         both(into("o", 0, pSpan), classOf("o", "o k")));
    same("a fresh p under a :not(:empty)::before, p:first-child", ".o:not(:empty)::before{content:'-'} .o > p:first-child{color:#c00}",
         empty(), into("o", 0, pSpan));
}

// Edit 124: a ::before's or an ::after's own match (a rule matching it as an element: div > :first-child, p + *) is made
// only when its owner is matched, which remakes it. A child inserted, removed or moved under the owner, or a flipped
// sibling before the ::after (edit 88), changes what such a rule answers; the owner is matched again when a rule with a
// type-less subject reads its generated content's place. Each equal to a build.
static void testAnOwnerWhoseChildrenChangeMatchesItsGeneratedContent() {
    using Kids = std::vector<Spec>;
    using Change = std::function<void(const litehtml::document::ptr&, const element::ptr&, Kids&)>;
    const auto same = [](const char* what, const char* sheet, Kids kids, const Change& change) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        change(doc, body, kids);
        structureMatchesFresh(c, doc, sheet, kids, what);
    };
    // Before the parent's ::after, as WidgetRuntime inserts without an anchor.
    const auto atEnd = [](const char* parent, Spec s) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            const element::ptr into = byId(body, parent);
            const auto& children = into->children();
            const size_t end = children.size() - (!children.empty() && children.back()->tag() == litehtml::__tag_after_ ? 1 : 0);
            CHECK(doc->insert_subtree(into, end, build(doc, s)));
            specOf(kids, parent)->kids.push_back(s);
        };
    };
    const auto removed = [](const char* parent, const char* id) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            CHECK(doc->remove_subtree(byId(body, id)));
            auto& list = specOf(kids, parent)->kids;
            list.erase(std::remove_if(list.begin(), list.end(), [&](const Spec& s) {
                auto found = s.attrs.find("id");
                return found != s.attrs.end() && found->second == id;
            }), list.end());
        };
    };
    const auto both = [](Change a, Change b) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            a(doc, body, kids);
            b(doc, body, kids);
        };
    };
    // .w > .o, with `inO` under .o and `afterO` after it.
    const auto tree = [](Kids inO, Kids afterO = {}) {
        Kids w{el("div", "", {{"class", "o"}, {"id", "o"}}, std::move(inO))};
        for (auto& e : afterO) w.push_back(e);
        return Kids{el("div", "", {{"class", "w"}, {"id", "w"}}, w)};
    };
    const auto P = [](const char* tag, const char* id, const char* cls = "") {
        litehtml::string_map a{{"id", id}};
        if (*cls) a["class"] = cls;
        return el(tag, "x", a);
    };
    const Spec n = P("p", "n");
    // A child inserted, removed or moved under the owner.
    same("S1 a p into an empty owner, its ::after against :first-child", ".o::after{content:'a'} div > :first-child{color:#c00}",
         tree({}), atEnd("o", n));
    same("S2 the owner's only p removed, its ::before against :last-child",
         ".o::before{content:'b'} div > :last-child{color:#c00}", tree({P("p", "x")}), removed("o", "x"));
    same("S3 the owner's only p removed, its ::after against :only-child",
         ".o::after{content:'a'} div > :only-child{color:#c00}", tree({P("p", "x")}), removed("o", "x"));
    same("S4 a p appended after a span, the ::after against p + *", ".o::after{content:'a'} div > p + *{color:#c00}",
         tree({P("span", "x")}), atEnd("o", n));
    same("S5 a p appended, the ::after against :nth-child(2)", ".o::after{content:'a'} div > :nth-child(2){color:#c00}",
         tree({P("p", "x")}), atEnd("o", n));
    same("S9 a p into an empty owner, a block ::after against :first-child's margin",
         ".o::after{content:'a';display:block} div > :first-child{margin-top:3px}", tree({}), atEnd("o", n));
    same("S12 [p, span] reordered to [span, p], the ::after against p + *", ".o::after{content:'a'} div > p + *{color:#c00}",
         tree({P("p", "x0"), P("span", "x1")}), [](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
             CHECK(doc->move_children(byId(body, "o"), {byId(body, "x1"), byId(body, "x0")}));
             auto& list = specOf(kids, "o")->kids;
             std::swap(list[0], list[1]);
         });
    // Edit 88's flip reaches the parent's ::after.
    same("E1 .o no longer :empty, .w's ::after against .o:not(:empty) + *",
         ".w::after{content:'a'} .o:not(:empty) + *{color:#00c}", tree({}), atEnd("o", n));
    same("E2 .o :empty again, .w's ::after against .o:empty ~ *", ".w::after{content:'a'} .o:empty ~ *{color:#00c}",
         tree({P("p", "x")}), removed("o", "x"));
    // The bound: 1,000 <p> under the owner, one appended.
    {
        const char* sheet = ".o::after{content:'a'} div > :nth-child(1001){color:#c00}";
        Kids ps;
        for (int i = 0; i < 1000; i++) ps.push_back(P("p", ("x" + std::to_string(i)).c_str()));
        Kids kids{el("div", "", {{"class", "o"}, {"id", "o"}}, ps)};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        const uint64_t before = doc->replacement_steps();
        atEnd("o", n)(doc, body, kids);
        structureMatchesFresh(c, doc, sheet, kids, "B1 a p appended to 1,000, the ::after against :nth-child(1001)");
        const uint64_t steps = doc->replacement_steps() - before;
        if (steps >= 16000) std::printf("  a p appended to 1,000 under an ::after: %llu steps\n", (unsigned long long)steps);
        CHECK(steps < 16000);
    }
    // Guards: a ::after that :first-of-type always matches; the owner moved by an insertion before it (edit 90's walk
    // matches it); a real next sibling; no rule for a <div> parent (the gate is false).
    same("S7 a p into an empty owner, its ::after against :first-of-type",
         ".o::after{content:'a'} div > :first-of-type{color:#c00}", tree({}), atEnd("o", n));
    same("S8 a b before the owner p.k, its ::after against p:first-child > *",
         ".k::after{content:'a'} div > p:first-child > *{color:#c00}", tree({P("p", "x", "k")}),
         [](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
             Spec b = el("b", "x", {{"id", "b"}});
             CHECK(doc->insert_subtree(byId(body, "o"), 0, build(doc, b)));
             auto& list = specOf(kids, "o")->kids;
             list.insert(list.begin(), b);
         });
    same("E3 .o no longer :empty, a real next sibling against .o:not(:empty) + *", ".o:not(:empty) + *{color:#00c}",
         tree({}, {P("p", "y")}), atEnd("o", n));
    same("S13 a p into an empty div owner, section > :first-child", ".o::after{content:'a'} section > :first-child{color:#c00}",
         tree({}), atEnd("o", n));
    // Review Focus 1: edit 88 brings the ::after and matches the owner; the structure step skips it.
    same("RF1 a p into an empty owner whose :not(:empty)::after comes",
         ".o:not(:empty)::after{content:'a'} div > :first-child{color:#c00} div > :last-child{padding-left:1px}", tree({}),
         atEnd("o", n));
    // Review Focus 2: the owner taken out later in the session.
    same("RF2 a p into the owner, then .w removed", ".o::after{content:'a'} div > :first-child{color:#c00}", tree({}),
         both(atEnd("o", n), [](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
             CHECK(doc->remove_subtree(byId(body, "w")));
             kids.clear();
         }));
    // Review Focus 3: a fresh owner, its child inserted in the same session.
    same("RF3 a fresh owner, then a p into it", ".o::after{content:'a'} div > :first-child{color:#c00}", tree({}),
         both(atEnd("w", el("div", "", {{"class", "o"}, {"id", "f"}})), atEnd("f", n)));
    // Review Focus 4 and 5: a counted owner; a var() reader.
    same("RF4 a p into an empty counted owner", ".o{counter-increment:c} .o::after{content:counter(c)} div > :first-child{color:#c00}",
         tree({}), atEnd("o", n));
    same("RF5 a p into an empty owner whose ::after reads var()",
         ".w{--c:'v'} .o::after{content:var(--c)} div > :first-child{color:#c00}", tree({}), atEnd("o", n));
    // A sibling combinator inside :is(), :where() or :not() in the subject reads the place too.
    same("G1 a p appended after a span, the ::after against div > :is(span + *)",
         ".o::after{content:'a'} div > :is(span + *){color:#c00}", tree({P("span", "x")}), atEnd("o", n));
    same("G2 a p appended after a span, the ::after against div > :where(span + *)",
         ".o::after{content:'a'} div > :where(span + *){color:#c00}", tree({P("span", "x")}), atEnd("o", n));
    same("G3 a p appended after a span, the ::after against .o > :not(span + *)",
         ".o::after{content:'a'} .o > :not(span + *){color:#c00}", tree({P("span", "x")}), atEnd("o", n));
    same("G4 a p into an empty owner, its ::after against .o > :is(p ~ *)", ".o::after{content:'a'} .o > :is(p ~ *){color:#c00}",
         tree({}), atEnd("o", n));
    same("J4 .o no longer :empty, .w's ::after against :is(.o:not(:empty) + *)",
         ".w::after{content:'a'} :is(.o:not(:empty) + *){color:#00c}", tree({}), atEnd("o", n));
    // The owner edit 88's walk takes, its ::after unchanged, is still walked whole by edit 90's reach when its own
    // parent's children changed too: its span leaves div:first-child's reach.
    same("an owner edit 88's walk takes, its parent's children changed: its subtree walked",
         ".w::after{content:'a'} .o:empty{padding:1px} .q + *{color:#00c} div > div:first-child span{color:#c00}",
         Kids{el("div", "", {{"id", "g"}},
                 {el("div", "", {{"class", "w"}, {"id", "w"}},
                     {el("p", "", {{"class", "a"}, {"id", "a"}}, {el("span", "s", {{"id", "s"}})}),
                      el("div", "", {{"class", "o"}, {"id", "o"}})}),
                  el("div", "b", {{"id", "b"}})})},
         both(atEnd("o", n), [](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
             Spec i = el("i", "i", {{"id", "i"}});
             CHECK(doc->insert_subtree(byId(body, "g"), 0, build(doc, i)));
             auto& list = specOf(kids, "g")->kids;
             list.insert(list.begin(), i);
         }));
}

// Edit 125: an attribute's or a pseudo-class's reach compares each candidate's ::before and ::after with it (a rule
// matching them as elements: .w.on > div > *, p:hover + *), so an owner whose own match is unchanged is matched again when
// its generated content's is not; a sibling rule's reach takes the parent of a ::before or an ::after. Each equal to a
// build.
static void testAReachComparesGeneratedContent() {
    using Kids = std::vector<Spec>;
    using Change = std::function<void(const litehtml::document::ptr&, const element::ptr&, Kids&)>;
    const auto same = [](const char* what, const char* sheet, Kids kids, const Change& change) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        change(doc, body, kids);
        structureMatchesFresh(c, doc, sheet, kids, what);
    };
    const auto classOf = [](const char* id, const char* cls) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            CHECK(doc->set_element_attribute(byId(body, id), "class", cls));
            specOf(kids, id)->attrs["class"] = cls;
        };
    };
    const auto hover = [](const char* id) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            CHECK(doc->set_pseudo_classes({{byId(body, id), {{litehtml::_hover_, true}}}}));
            specOf(kids, id)->hover = true;
        };
    };
    const auto dataX = [](const char* id) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            CHECK(doc->set_element_attribute(byId(body, id), "data-x", "1"));
            specOf(kids, id)->attrs["data-x"] = "1";
        };
    };
    // .w > .o, with `inO` under .o.
    const auto tree = [](Kids inO) {
        return Kids{el("div", "", {{"class", "w"}, {"id", "w"}}, {el("div", "", {{"class", "o"}, {"id", "o"}}, std::move(inO))})};
    };
    const auto P = [](const char* tag, const char* id, const char* cls = "") {
        litehtml::string_map a{{"id", id}};
        if (*cls) a["class"] = cls;
        return el(tag, "x", a);
    };
    // An ancestor's class or hover, or a class on the owner's sibling, reaching the owner's ::after.
    same("R1 a class on .w, .w.on > div > *:first-of-type", ".o::after{content:'a'} .w.on > div > *:first-of-type{color:#00c}",
         tree({P("b", "x0"), P("b", "x1")}), classOf("w", "w on"));
    same("R2 a class on .w, .w.on .o > *", ".o::after{content:'a'} .w.on .o > *{color:#00c}", tree({P("p", "x")}),
         classOf("w", "w on"));
    same("R3 hover on the owner, div:hover > *", ".o::after{content:'a'} div:hover > *{color:#00c}", tree({P("p", "x")}),
         hover("o"));
    same("R4 hover on .w, .w:hover > div > *", ".o::after{content:'a'} .w:hover > div > *{color:#00c}", tree({P("p", "x")}),
         hover("w"));
    same("R6 a class on an outer .t, .t.on > div > div > *", ".o::after{content:'a'} .t.on > div > div > *{color:#00c}",
         Kids{el("div", "", {{"class", "t"}, {"id", "t"}}, tree({P("p", "x")}))}, classOf("t", "t on"));
    same("R9 a class on the owner's sibling, .a.on + div > *", ".o::after{content:'a'} .a.on + div > *{color:#00c}",
         Kids{el("div", "", {{"class", "w"}, {"id", "w"}},
                 {el("div", "", {{"class", "a"}, {"id", "a"}}), el("div", "", {{"class", "o"}, {"id", "o"}}, {P("p", "x")})})},
         classOf("a", "a on"));
    same("R10 a class on .w, .w.on > div > :last-child{display:block}",
         ".o::after{content:'a'} .w.on > div > :last-child{display:block}", tree({P("span", "x")}), classOf("w", "w on"));
    // A sibling rule's reach from a real child to the ::after.
    same("R12 a class on the owner's p, .a.on ~ *", ".o::after{content:'a'} .a.on ~ *{color:#00c}", tree({P("p", "x", "a")}),
         classOf("x", "a on"));
    same("R13 hover on the owner's p, p:hover + *", ".o::after{content:'a'} p:hover + *{color:#00c}", tree({P("p", "x")}),
         hover("x"));
    same("R15 a class on the owner's p, .on + * beside a ::before", ".o::before{content:'b'} .o::after{content:'a'} .on + *{color:#00c}",
         tree({P("p", "x")}), classOf("x", "on"));
    // The bound: 1,000 owners under .w, a class on .w.
    {
        const char* sheet = ".o::after{content:'a'} .w.on > div > *:last-child{color:#00c}";
        Kids owners;
        for (int i = 0; i < 1000; i++)
            owners.push_back(el("div", "", {{"class", "o"}, {"id", ("o" + std::to_string(i)).c_str()}},
                                {P("p", ("x" + std::to_string(i)).c_str())}));
        Kids kids{el("div", "", {{"class", "w"}, {"id", "w"}}, owners)};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        const uint64_t before = doc->replacement_steps();
        classOf("w", "w on")(doc, body, kids);
        structureMatchesFresh(c, doc, sheet, kids, "B2 a class on .w over 1,000 owners, .w.on > div > *:last-child");
        const uint64_t steps = doc->replacement_steps() - before;
        if (steps >= 64000) std::printf("  a class over 1,000 owners with an ::after: %llu steps\n", (unsigned long long)steps);
        CHECK(steps < 64000);
    }
    // Guards: an attribute or a class on the owner itself (recorded, matched whatever its match); no generated content;
    // the owner's own match changes; :nth-child(2 of .on).
    same("R5 data-x on the owner, [data-x] > *", ".o::after{content:'a'} [data-x] > *{color:#00c}", tree({P("p", "x")}),
         dataX("o"));
    same("R7 a class on .w, no generated content", ".w.on > div > *:first-of-type{color:#00c}", tree({P("b", "x0"), P("b", "x1")}),
         classOf("w", "w on"));
    same("R8 a class on the owner, .o.on > *", ".o::after{content:'a'} .o.on > *{color:#00c}", tree({P("p", "x")}),
         classOf("o", "o on"));
    same("R11 a class on .w bringing the owner's ::before", ".w.on .o::before{content:'b'} .w > div > *:first-child{color:#00c}",
         tree({P("p", "x")}), classOf("w", "w on"));
    same("R14 a class on the owner's p, :nth-child(2 of .on)", ".o::after{content:'a'} .o > :nth-child(2 of .on){color:#00c}",
         tree({P("p", "x", "a")}), classOf("x", "on"));
}

// Edit 126: set_element_attributes matches the element at once, with the other elements' attributes of that moment; the
// commit compares the reach under two states only (every recorded element's attributes before the session and after
// it). An element set before a later change whose names reach others is matched again at the commit, with the final
// attributes: a change that nets to nothing (.w toggled) has no reach, and a rule reading two changed elements can answer
// otherwise in between. Each equal to a build.
static void testAMatchAtTheSetIsMadeAgainAfterALaterChange() {
    using Kids = std::vector<Spec>;
    using Change = std::function<void(const litehtml::document::ptr&, const element::ptr&, Kids&)>;
    const auto same = [](const char* what, const char* sheet, Kids kids, const Change& change) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        change(doc, body, kids);
        structureMatchesFresh(c, doc, sheet, kids, what);
    };
    const auto seq = [](std::vector<Change> changes) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            for (const auto& change : changes) change(doc, body, kids);
        };
    };
    const auto cls = [](const char* id, const char* value) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            CHECK(doc->set_element_attribute(byId(body, id), "class", value));
            specOf(kids, id)->attrs["class"] = value;
        };
    };
    const auto hover = [](const char* id) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            CHECK(doc->set_pseudo_classes({{byId(body, id), {{litehtml::_hover_, true}}}}));
            specOf(kids, id)->hover = true;
        };
    };
    const auto removed = [](const char* parent, const char* id) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            CHECK(doc->remove_subtree(byId(body, id)));
            auto& list = specOf(kids, parent)->kids;
            list.erase(std::remove_if(list.begin(), list.end(), [&](const Spec& s) {
                auto found = s.attrs.find("id");
                return found != s.attrs.end() && found->second == id;
            }), list.end());
        };
    };
    const auto P = [](const char* tag, const char* id, const char* klass = "") {
        litehtml::string_map a{{"id", id}};
        if (*klass) a["class"] = klass;
        return el(tag, "x", a);
    };
    // .a > .b > <x>
    const auto abx = [](Spec x) {
        return Kids{el("div", "", {{"class", "a"}, {"id", "a"}}, {el("div", "", {{"class", "b"}, {"id", "b"}}, {x})})};
    };
    const Spec px = P("p", "x");
    const Change aXb = seq({cls("a", "a on"), cls("x", "k"), cls("b", "b on")});
    // Failing cases.
    same("A1 .w on, x k, .w off: the toggle nets to nothing", ".w.on .k::after{content:'o'}",
         Kids{el("div", "", {{"class", "w"}, {"id", "w"}}, {el("div", "", {{"class", "o"}, {"id", "o"}}, {P("p", "x", "e")})})},
         seq({cls("w", "w on"), cls("x", "k"), cls("w", "w")}));
    same("A2 a on, x k, b on (a script's order)", ".a.on > .b:not(.on) .k{color:#c00}", abx(px), aXb);
    same("A3 a on, x k, b on, an ::after", ".a.on > .b:not(.on) .k::after{content:'o'}", abx(px), aXb);
    same("A10 .w off, x k e, .w on", ".e::after{content:'a'} .w.on > div > p:first-of-type{padding-left:2px}",
         Kids{el("div", "", {{"class", "w on"}, {"id", "w"}}, {el("div", "", {{"id", "d"}}, {P("p", "x"), P("span", "y")})})},
         seq({cls("w", "w"), cls("x", "k e"), cls("w", "w on")}));
    same("RF1 x set before and after a's change, b after both", ".a.on > .b:not(.on) .k{color:#c00} .k.j{font-weight:bold}",
         abx(px), seq({cls("x", "k"), cls("a", "a on"), cls("x", "k j"), cls("b", "b on")}));
    // The bound: 1,000 <p> set, then an ancestor class no item rule reads.
    {
        const char* sheet = ".k{color:#c00} .w.on > div{padding-left:1px}";
        Kids owners;
        for (int i = 0; i < 1000; i++)
            owners.push_back(el("div", "", {{"class", "o"}, {"id", ("o" + std::to_string(i)).c_str()}},
                                {P("p", ("x" + std::to_string(i)).c_str())}));
        Kids kids{el("div", "", {{"class", "w"}, {"id", "w"}}, owners)};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        const uint64_t before = doc->replacement_steps();
        for (int i = 0; i < 1000; i++) cls(("x" + std::to_string(i)).c_str(), "k")(doc, body, kids);
        cls("w", "w on")(doc, body, kids);
        structureMatchesFresh(c, doc, sheet, kids, "1,000 <p> set, then an ancestor class");
        const uint64_t steps = doc->replacement_steps() - before;
        if (steps >= 20000) std::printf("  1,000 <p> set, then an ancestor class: %llu steps\n", (unsigned long long)steps);
        CHECK(steps < 20000);
    }
    // Guards: x set first or last; x's own change reaching others; x removed later; a sibling chain; a hover between;
    // x's match making its ::before go or come under a positional rule on its children.
    same("A4 x k, a on, b on", ".a.on > .b:not(.on) .k{color:#c00}", abx(px),
         seq({cls("x", "k"), cls("a", "a on"), cls("b", "b on")}));
    same("A5 a on, b on, x k", ".a.on > .b:not(.on) .k{color:#c00}", abx(px),
         seq({cls("a", "a on"), cls("b", "b on"), cls("x", "k")}));
    same("A6 x's own change reaching others", ".a.on > .b:not(.on) .k{color:#c00} .k > i{color:#00c}", abx(px), aXb);
    same("A7 x removed later", ".a.on > .b:not(.on) .k{color:#c00}", abx(px), seq({aXb, removed("b", "x")}));
    same("A8 a sibling chain", ".a.on ~ .b:not(.on) ~ .k{color:#c00}",
         Kids{el("p", "a", {{"class", "a"}, {"id", "a"}}), el("p", "b", {{"class", "b"}, {"id", "b"}}), P("p", "x")}, aXb);
    same("A9 a hover between x and b", ".a.on > .b:not(.on) .k{color:#c00} p:hover{color:#00c}", abx(px),
         seq({cls("a", "a on"), cls("x", "k"), hover("x"), cls("b", "b on")}));
    const Spec dx = el("div", "", {{"id", "x"}}, {el("span", "s", {{"id", "s"}})});
    same("RF2 x's ::before goes", ".a.on > .b:not(.on) .k::before{content:'b'} .k > :first-child{color:#c00}", abx(dx), aXb);
    same("RF2b x's ::before comes", ".a.on > .b.on .k::before{content:'b'} .k > :first-child{color:#c00}", abx(dx), aXb);
    // Review Focus 3: a sheet change in the same session.
    {
        const std::string sheet = ".a.on > .b:not(.on) .k{color:#c00}";
        const std::string next = sheet + " p{margin:1px}";
        Kids kids = abx(px);
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet.c_str(), kids, body);
        std::vector<element::ptr> made;
        CHECK(doc->replace_style_text(childAt(childAt(doc->root(), 0), 0), next, made));
        aXb(doc, body, kids);
        structureMatchesFresh(c, doc, next.c_str(), kids, "RF3 a, x, b beside a sheet change");
    }
}

// Edit 127: the commit styles the subtrees the session inserted after the attribute reach (edit 18), and a pseudo-class
// flip matches its reach at once: a reach taking an inserted subtree matched it unstyled, with no ::before on its root
// yet, so a rule positional in its subject answered as if its first real child were first, and the styling then
// recorded its rules again. rematch_reach leaves such a subtree to its styling. Each equal to a build.
static void testAReachLeavesAFreshSubtreeToItsStyling() {
    using Kids = std::vector<Spec>;
    using Change = std::function<void(const litehtml::document::ptr&, const element::ptr&, Kids&)>;
    const auto same = [](const char* what, const char* sheet, Kids kids, const Change& change) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        change(doc, body, kids);
        structureMatchesFresh(c, doc, sheet, kids, what);
    };
    const auto seq = [](std::vector<Change> changes) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            for (const auto& change : changes) change(doc, body, kids);
        };
    };
    const auto cls = [](const char* id, const char* value) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            CHECK(doc->set_element_attribute(byId(body, id), "class", value));
            specOf(kids, id)->attrs["class"] = value;
        };
    };
    const auto hover = [](const char* id) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            CHECK(doc->set_pseudo_classes({{byId(body, id), {{litehtml::_hover_, true}}}}));
            specOf(kids, id)->hover = true;
        };
    };
    const auto into = [](const char* parent, size_t at, Spec s) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            CHECK(doc->insert_subtree(byId(body, parent), at, build(doc, s)));
            auto& list = specOf(kids, parent)->kids;
            list.insert(list.begin() + long(at), s);
        };
    };
    const auto removed = [](const char* parent, const char* id) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            CHECK(doc->remove_subtree(byId(body, id)));
            auto& list = specOf(kids, parent)->kids;
            list.erase(std::remove_if(list.begin(), list.end(), [&](const Spec& s) {
                auto found = s.attrs.find("id");
                return found != s.attrs.end() && found->second == id;
            }), list.end());
        };
    };
    // .w > .o, and a div.v > [span, p] inserted as .w's first child.
    const auto tree = [] {
        return Kids{el("div", "", {{"class", "w"}, {"id", "w"}}, {el("div", "", {{"class", "o"}, {"id", "o"}})})};
    };
    const Spec v = el("div", "", {{"class", "v"}, {"id", "n"}}, {el("span", "s", {{"id", "s"}}), el("p", "p", {{"id", "q"}})});
    const char* const plain = ".v::before{content:'v'} .w.on > div > :first-child{color:#0c0}";
    // Failing cases.
    same("B1 a var() ::before, the insert then .w on",
         ".w{--c:none} .w.on{--c:'v'} .v::before{content:var(--c)} .w.on > div > :first-child{color:#0c0}", tree(),
         seq({into("w", 0, v), cls("w", "w on")}));
    same("B2 a ::before, the insert then .w on", plain, tree(), seq({into("w", 0, v), cls("w", "w on")}));
    same("B4 .w on, then the insert", plain, tree(), seq({cls("w", "w on"), into("w", 0, v)}));
    same("B5 the insert, then a hover on .w", ".v::before{content:'v'} .w:hover > div > :first-child{color:#0c0}", tree(),
         seq({into("w", 0, v), hover("w")}));
    same("B6 the insert, .w on, then a hover elsewhere", ".v::before{content:'v'} .w.on > div > :first-child{color:#0c0} p:hover{color:#00c}",
         tree(), seq({into("w", 0, v), cls("w", "w on"), hover("o")}));
    // The bound: 1,000 owners beside the inserted subtree.
    {
        Kids owners;
        for (int i = 0; i < 1000; i++)
            owners.push_back(el("div", "", {{"class", "o"}, {"id", ("o" + std::to_string(i)).c_str()}},
                                {el("p", "x", {{"id", ("x" + std::to_string(i)).c_str()}})}));
        Kids kids{el("div", "", {{"class", "w"}, {"id", "w"}}, owners)};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, plain, kids, body);
        const uint64_t replacement = doc->replacement_steps(), predicate = doc->predicate_steps();
        seq({into("w", 0, v), cls("w", "w on")})(doc, body, kids);
        structureMatchesFresh(c, doc, plain, kids, "a subtree inserted beside 1,000 owners, .w on");
        const uint64_t r = doc->replacement_steps() - replacement, p = doc->predicate_steps() - predicate;
        if (r >= 30000 || p >= 8000)
            std::printf("  a subtree inserted beside 1,000 owners: %llu replacement, %llu predicate steps\n",
                        (unsigned long long)r, (unsigned long long)p);
        CHECK(r < 30000);
        CHECK(p < 8000);
    }
    // Guards: no generated content; the subtree removed again; the reach matching its parent, whose ::before comes.
    same("B3 no generated content", ".w.on span{color:#0c0}", tree(), seq({into("w", 0, v), cls("w", "w on")}));
    same("RF4 the subtree removed again", plain, tree(), seq({into("w", 0, v), cls("w", "w on"), removed("w", "n")}));
    same("RF5 its parent's ::before comes with the reach", ".w.on > div::before{content:'b'} .w.on > div > :first-child{color:#0c0}",
         tree(), seq({into("o", 0, el("div", "", {{"id", "n"}}, {el("span", "s", {{"id", "s"}})})), cls("w", "w on")}));
}

// Edits 126, 127 (the review): an <input> matched again by a reach (its own value or class set before a later reaching
// change, or a reach over it) makes its lh-* parts once: rematch_reach removes the old ones first, as
// set_element_attributes does (parse_attributes would not see them with the children swapped out), and matches it
// unchecked. Each equal to a build.
static void testARematchedInputMakesItsPartsOnce() {
    using Kids = std::vector<Spec>;
    using Change = std::function<void(const litehtml::document::ptr&, const element::ptr&, Kids&)>;
    const auto same = [](const char* what, const char* sheet, const Change& change) {
        Kids kids{el("div", "", {{"class", "w"}, {"id", "w"}},
                     {el("div", "", {{"id", "d"}}, {el("input", "", {{"id", "x"}, {"value", "a"}})})})};
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, sheet, kids, body);
        change(doc, body, kids);
        structureMatchesFresh(c, doc, sheet, kids, what);
    };
    const auto attr = [](const char* id, const char* name, const char* value) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            CHECK(doc->set_element_attribute(byId(body, id), name, value));
            specOf(kids, id)->attrs[name] = value;
        };
    };
    const auto seq = [](std::vector<Change> changes) -> Change {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, Kids& kids) {
            for (const auto& change : changes) change(doc, body, kids);
        };
    };
    same("G1 the input's value set, then .w on", ".w.on > div{padding-left:1px}",
         seq({attr("x", "value", "b"), attr("w", "class", "w on")}));
    same("G2 the input's class set, then .w on", ".w.on > div{padding-left:1px} .k{color:#c00}",
         seq({attr("x", "class", "k"), attr("w", "class", "w on")}));
    same("G3 a reach over the input", ".w.on input{color:#c00}", attr("w", "class", "w on"));
    // Guard: the value set, no reaching change.
    same("G4 the input's value set alone", ".w > div{padding-left:1px}", attr("x", "value", "b"));
}

// Edit 115: a match whose second content rule hits the text-piece cap and whose first rule's content its element then
// keeps (add_style restores it) changes no print and no count, yet the cap latched during it: the commit replays the
// style pass in a build's order, which makes the earlier element's content first, and the patch cuts where a build cuts.
static void testAContentRuleCutInAMatchReplays() {
    const std::vector<std::pair<int, const char*>> cases = {
        {4990, "a1"}, {4992, "a1"}, {4994, "a1 a2 a3 a4 a5 a6"}, {4995, "a1 a2 a3 a4 a5 a6"}};
    for (const auto& [fill, grown] : cases) {
        const std::vector<std::string> sheets = {std::string("p.a::before{content:\"a1 a2 a3 a4\"} p.a.s::before{content:\"") +
                                                 grown + "\"} p.b::before{content:\"b1 b2 b3 b4\"}"};
        const std::string filler = words(fill);
        std::vector<Spec> kids = {el("div", filler.c_str(), {{"id", "f"}}), el("p", "x", {{"id", "a"}, {"class", "a"}}),
                                  el("p", "y", {{"id", "b"}, {"class", "b"}})};
        PaintContainer c;
        auto doc = countedDocument(c, sheets, kids);
        element::ptr body = doc->root()->select_one("body");
        CHECK(doc->set_element_attribute(byId(body, "a"), "class", "a s"));
        specOf(kids, "a")->attrs["class"] = "a s";
        replayMatchesFresh(c, doc, sheets, kids,
                           "a content rule cut in a match (" + std::to_string(fill) + " words, " + grown + ")");
    }
}

// Edit 115: what a cap cut in the session differently from a build replays the style pass, each equal to a build: content
// grown through attr() and through counters() (the element's rules unchanged, matched again by its attribute and by the
// counter run), the pseudo-element cap in the commit's styling of an inserted element, a class adding an ::after at the
// pseudo-element cap, and a content rule cut on an unchecked element (an <a>, replaced).
static void testGrownContentCutAtACapReplays() {
    const auto setA = [](const char* id, const char* name, const char* value) {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
            specOf(kids, id)->attrs[name] = value;
            return doc->set_element_attribute(byId(body, id), name, value);
        };
    };
    const auto check = [](const std::string& what, const std::vector<std::string>& sheets, std::vector<Spec> kids,
                          const std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)>& change) {
        PaintContainer c;
        auto doc = countedDocument(c, sheets, kids);
        element::ptr body = doc->root()->select_one("body");
        CHECK(change(doc, body, kids));
        replayMatchesFresh(c, doc, sheets, kids, what);
    };
    for (const auto& [from, to, fills] : std::vector<std::tuple<const char*, const char*, std::vector<int>>>{
             {"a1 a2 a3", "a1 a2 a3 a4 a5", {4993, 4994, 4995, 4996}}, {"a1", "a1 a2 a3 a4", {4995, 4996}}}) {
        for (int fill : fills) {
            const std::vector<std::string> sheets = {"p.a::before{content:attr(data-t)} p.b::before{content:\"b1 b2 b3 b4\"}"};
            check(std::string("attr() grown from ") + from + " at " + std::to_string(fill), sheets,
                  {el("div", words(fill).c_str(), {{"id", "f"}}), el("p", "x", {{"id", "a"}, {"class", "a"}, {"data-t", from}}),
                   el("p", "y", {{"id", "b"}, {"class", "b"}})},
                  setA("a", "data-t", to));
        }
    }
    for (int fill : {4995, 4996}) {
        const std::vector<std::string> sheets = {"body{counter-reset:c} div.q{counter-reset:e} div.r{counter-reset:c} "
                                                 "p.a::before{content:counters(c,\" \")} p.b::before{content:\"b1 b2 b3 b4\"}"};
        check("counters() nesting through an ancestor's class at " + std::to_string(fill), sheets,
              {el("div", words(fill).c_str(), {{"id", "f"}}),
               el("div", "", {{"id", "w"}, {"class", "q"}}, {el("p", "x", {{"id", "a"}, {"class", "a"}})}),
               el("p", "y", {{"id", "b"}, {"class", "b"}})},
              setA("w", "class", "r"));
    }
    const auto fillers = [](int k) {
        std::vector<Spec> is;
        for (int n = 0; n < k; n++) is.push_back(el("i"));
        return el("div", "", {{"id", "f"}}, is);
    };
    for (int k : {19991, 19992, 19993}) {
        const std::vector<std::string> sheets = {"p.a::before{content:\"a\"} p.b::before{content:\"b\"}"};
        check("an inserted element's ::before at the pseudo-element cap, " + std::to_string(k) + " fillers", sheets,
              {fillers(k), el("p", "", {{"id", "c"}}), el("p", "", {{"id", "b"}, {"class", "b"}})},
              [](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
                  const bool removed = doc->remove_subtree(byId(body, "c"));
                  const bool inserted = doc->insert_subtree(body, 1, build(doc, el("p", "", {{"id", "d"}, {"class", "a"}})));
                  kids[1] = el("p", "", {{"id", "d"}, {"class", "a"}});
                  return removed && inserted;
              });
    }
    {
        const std::vector<std::string> sheets = {"p.a::before{content:\"a\"} p.a.s::after{content:\"z\"} p.b::before{content:\"b\"}"};
        check("a class adding an ::after at the pseudo-element cap", sheets,
              {fillers(19991), el("p", "", {{"id", "a"}, {"class", "a"}}), el("p", "", {{"id", "b"}, {"class", "b"}})},
              setA("a", "class", "a s"));
    }
    for (int fill : {4992, 4993, 4994, 4995}) {
        const std::vector<std::string> sheets = {"a.a::before{content:\"a1 a2 a3 a4\"} a.a.s::before{content:\"a1\"} "
                                                 "p.b::before{content:\"b1 b2 b3 b4\"}"};
        check("a content rule cut on an <a> at " + std::to_string(fill), sheets,
              {el("div", words(fill).c_str(), {{"id", "f"}}), el("a", "x", {{"id", "a"}, {"class", "a"}}),
               el("p", "y", {{"id", "b"}, {"class", "b"}})},
              setA("a", "class", "a s"));
    }
}

// Edit 110: what move_children refuses, changing nothing.
static void testMoveRefusals() {
    PaintContainer c;
    element::ptr body;
    std::vector<Spec> kids = {el("select", "", {{"id", "s"}}, {el("option", "a"), el("option", "b")}),
                              el("div", "", {{"id", "p"}}, {el("div", "a", {{"id", "a"}}), el("div", "b", {{"id", "b"}})})};
    auto doc = structureDocument(c, "#p::before{content:'x'}", kids, body);
    auto select = byId(body, "s");
    std::vector<element::ptr> options(select->children().begin(), select->children().end());
    CHECK(!doc->can_move_children(select));
    CHECK(!doc->move_children(select, {options[1], options[0]}));
    CHECK(!doc->can_move_children(doc->root()));
    auto parent = byId(body, "p");
    auto a = byId(body, "a"), b = byId(body, "b");
    // Not a permutation of the children but the ::before: refused.
    CHECK(!doc->move_children(parent, {a, a}));
    CHECK(!doc->move_children(parent, {b}));
    CHECK(!doc->move_children(parent, {b, a, parent->children().front()}));
    // A generated element's children: refused.
    CHECK(!doc->can_move_children(parent->children().front()));
    CHECK(byId(body, "p")->children().back() == b);
    doc->commit_patch();
    CHECK(doc->rebuild_reason().empty());
}

// Edit 110: a thousand children reversed under one parent: the reorder and its link each step through every child once.
static void testReorderWalksAreLinear() {
    std::vector<Spec> leaves;
    for (int n = 0; n < 1000; n++) leaves.push_back(el("div", "l"));
    std::vector<Spec> kids = {el("div", "", {{"id", "p"}}, leaves)};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, "", kids, body);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    auto parent = byId(body, "p");
    std::vector<element::ptr> order(parent->children().rbegin(), parent->children().rend());
    const uint64_t walked = doc->replacement_steps();
    std::vector<element::ptr> moved;
    CHECK(doc->move_children(parent, order, &moved));
    doc->commit_patch();
    const uint64_t steps = doc->replacement_steps() - walked;
    std::printf("  replacement steps for 1000 children reversed: %llu\n", (unsigned long long)steps);
    CHECK(moved.size() == 999);
    CHECK(observer.replaced.empty() && observer.linked.size() == 999 && observer.unlinked.empty());
    CHECK(steps <= 20000);
    doc->set_render_observer(nullptr);
}

// Edit 112: a thousand anonymous tables in one block context, a block inserted before them: each table read and placed
// with its run walked once, not once per table.
static void testTableRunWalksAreLinear() {
    std::vector<Spec> runs;
    for (int n = 0; n < 1000; n++) {
        runs.push_back(el("tr", "", {}, {el("td", "c")}));
        runs.push_back(el("p", "b"));
    }
    std::vector<Spec> kids = {el("div", "", {{"id", "p"}}, runs)};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, "", kids, body);
    RecordingObserver observer;
    doc->set_render_observer(&observer);
    auto parent = byId(body, "p");
    const uint64_t walked = doc->replacement_steps();
    CHECK(doc->insert_subtree(parent, 0, build(doc, el("div", "new"))));
    doc->commit_patch();
    const uint64_t steps = doc->replacement_steps() - walked;
    std::printf("  replacement steps for a block beside 1000 table runs: %llu\n", (unsigned long long)steps);
    CHECK(observer.replaced.empty() && observer.linked.size() == 1);
    CHECK(steps <= 40000);
    doc->set_render_observer(nullptr);
}

// Edit 106: a block container whose formatting context a session flips (a block-level child appears among inline
// content, or the last one goes) gets a new item of the other kind, and nothing else is made again: the observer hears
// one replacement, the containers' (`parents`), every element with an item before and after keeps it, and the patch
// equals a fresh build.
struct FlipCase {
    const char* name;
    std::vector<Spec> kids;
    std::vector<const char*> parents; // their ids
    std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)> patch;
    const char* sheet = "";
    std::vector<const char*> relinked = {}; // their ids: restyled to another box, made again with their subtrees (edit 116)
};

static void flipsAlone(std::vector<FlipCase>& cases) {
    for (FlipCase& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, k.sheet, k.kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        // The containers' items by address only (holding one keeps what it holds alive); every other element's held, so
        // that an item made again cannot take a kept one's address.
        std::set<const litehtml::render_item*> containers;
        std::vector<element::ptr> parents;
        for (const char* id : k.parents) {
            const element::ptr p = byId(body, id);
            CHECK(p && doc->live_item(*p));
            if (!p) continue;
            parents.push_back(p);
            containers.insert(doc->live_item(*p).get());
        }
        std::map<const element*, std::shared_ptr<litehtml::render_item>> before;
        std::vector<element::ptr> stack{body};
        while (!stack.empty()) {
            const element::ptr at = stack.back();
            stack.pop_back();
            if (std::find(parents.begin(), parents.end(), at) == parents.end())
                if (auto item = doc->live_item(*at)) before[at.get()] = item;
            for (const auto& child : at->children()) stack.push_back(child);
        }
        CHECK(k.patch(doc, body, k.kids));
        // A relinked element and its subtree are made again (edits 92, 116): left out of the comparison.
        for (const char* id : k.relinked) {
            std::vector<element::ptr> again{byId(body, id)};
            while (!again.empty()) {
                const element::ptr at = again.back();
                again.pop_back();
                if (!at) continue;
                before.erase(at.get());
                for (const auto& child : at->children()) again.push_back(child);
            }
        }
        // A removed element's item lets go (its text pieces count while alive).
        for (auto it = before.begin(); it != before.end();) {
            const element* at = it->first;
            while (at && at->parent()) at = at->parent().get();
            it = at == doc->root().get() ? std::next(it) : before.erase(it);
        }
        structureMatchesFresh(c, doc, k.sheet, k.kids, k.name);
        std::set<const litehtml::render_item*> replaced, made;
        for (const auto& [old, fresh] : observer.replaced) replaced.insert(old);
        for (const auto& p : parents) made.insert(doc->live_item(*p).get());
        bool kept = true;
        stack = {body};
        while (!stack.empty()) {
            const element::ptr at = stack.back();
            stack.pop_back();
            auto was = before.find(at.get());
            if (was != before.end())
                if (auto now = doc->live_item(*at); now && now != was->second) kept = false;
            for (const auto& child : at->children()) stack.push_back(child);
        }
        const bool fresh = std::none_of(made.begin(), made.end(), [&](auto item) { return containers.count(item); });
        if (replaced != containers || !observer.linked.empty() || !observer.unlinked.empty() || !kept || !fresh ||
            !doc->rebuild_reason().empty())
            std::printf("  %s: %zu replaced (%s), %zu linked, %zu unlinked, descendants %s (%s)\n", k.name,
                        observer.replaced.size(), replaced == containers ? "the containers" : "others",
                        observer.linked.size(), observer.unlinked.size(), kept ? "kept" : "made again",
                        doc->rebuild_reason().c_str());
        CHECK(replaced == containers);
        CHECK(observer.linked.empty() && observer.unlinked.empty());
        CHECK(kept);
        CHECK(fresh);
        CHECK(doc->rebuild_reason().empty());
        doc->set_render_observer(nullptr);
    }
}

static void testAFormattingContextFlipKeepsItsChildren() {
    // A container holding inline content of every kind: text, a <b>, an inline-block, an image.
    const auto inlines = [] {
        return std::vector<Spec>{el("b", "bold"), el("span", "ib", {{"style", "display:inline-block"}}),
                                 el("img", "", {{"src", "data:a"}})};
    };
    const auto holding = [&](const char* tag, litehtml::string_map attrs, std::vector<Spec> extra) {
        std::vector<Spec> kids = inlines();
        kids.insert(kids.begin(), el("span", "words "));
        for (auto& e : extra) kids.push_back(e);
        return el(tag, "", attrs, kids);
    };
    const auto set = [](const char* id, const char* style) {
        return [=](auto doc, auto body, auto& page) {
            specOf(page, id)->attrs["style"] = style;
            return doc->set_element_attribute(byId(body, id), "style", style);
        };
    };
    std::vector<FlipCase> cases = {
        {"a block inserted among inline content", {holding("div", {{"id", "p"}}, {}), el("p", "after")}, {"p"},
         [](auto doc, auto body, auto& page) {
             specOf(page, "p")->kids.push_back(el("div", "blk"));
             const element::ptr p = byId(body, "p");
             return doc->insert_subtree(p, p->children().size(), build(doc, el("div", "blk")));
         }},
        {"a block shown among inline content",
         {holding("div", {{"id", "p"}}, {el("div", "more", {{"id", "m"}, {"style", "display:none"}})}), el("p", "after")},
         {"p"}, set("m", "")},
        {"the last block removed",
         {holding("div", {{"id", "p"}}, {el("div", "blk", {{"id", "m"}})}), el("p", "after")}, {"p"},
         [](auto doc, auto body, auto& page) {
             auto& kids = specOf(page, "p")->kids;
             kids.pop_back();
             return doc->remove_subtree(byId(body, "m"));
         }},
        {"the last block hidden", {holding("div", {{"id", "p"}}, {el("div", "blk", {{"id", "m"}})}), el("p", "after")},
         {"p"}, set("m", "display:none")},
        // 07-leo-bare: a cell holding text and a hidden block shown.
        {"a cell's block shown",
         {el("table", "", {},
             {el("tbody", "", {},
                 {el("tr", "", {},
                     {holding("td", {{"id", "p"}}, {el("div", "more", {{"id", "m"}, {"style", "display:none"}})}),
                      el("td", "n")})})})},
         {"p"}, set("m", "")},
        {"a cell's block hidden",
         {el("table", "", {},
             {el("tbody", "", {},
                 {el("tr", "", {}, {holding("td", {{"id", "p"}}, {el("div", "more", {{"id", "m"}})}), el("td", "n")})})})},
         {"p"}, set("m", "display:none")},
        // A floated list item is no block-level child, so it is kept through a flip; it is numbered again as a link
        // numbers a kept one.
        {"a floated list item numbered again, its sibling removed",
         {el("ol", "", {{"id", "p"}}, {el("li", "x", {{"id", "x"}}), el("li", "a", {{"style", "float:left"}}), el("span", " text")})},
         {"p"},
         [](auto doc, auto body, auto& page) {
             auto& kids = specOf(page, "p")->kids;
             kids.erase(kids.begin());
             return doc->remove_subtree(byId(body, "x"));
         }},
        {"a floated list item numbered again, a sibling inserted first",
         {el("ol", "", {{"id", "p"}, {"style", "list-style-type:lower-alpha"}},
             {el("li", "a", {{"style", "float:left"}}), el("span", " text")})},
         {"p"},
         [](auto doc, auto body, auto& page) {
             auto& kids = specOf(page, "p")->kids;
             kids.insert(kids.begin(), el("li", "x"));
             return doc->insert_subtree(byId(body, "p"), 0, build(doc, el("li", "x")));
         }},
        // A caption, which the table's grid holds as a cell's row does.
        {"a caption's block shown",
         {el("table", "", {},
             {holding("caption", {{"id", "p"}}, {el("div", "more", {{"id", "m"}, {"style", "display:none"}})}),
              el("tbody", "", {}, {el("tr", "", {}, {el("td", "c")})})})},
         {"p"}, set("m", "")},
        // 09-filter-chips: every row hidden leaves white space, which a block context drops and an inline one holds.
        {"every block hidden among white space",
         {el("div", "", {{"id", "p"}}, {el("span", " "), el("div", "a", {{"id", "a"}}), el("span", " "),
                                         el("div", "b", {{"id", "b"}}), el("span", " ")}),
          el("p", "after")},
         {"p"},
         [](auto doc, auto body, auto& page) {
             specOf(page, "a")->attrs["style"] = "display:none";
             specOf(page, "b")->attrs["style"] = "display:none";
             return doc->set_element_attribute(byId(body, "a"), "style", "display:none") &&
                    doc->set_element_attribute(byId(body, "b"), "style", "display:none");
         }},
        {"every block shown again among white space",
         {el("div", "", {{"id", "p"}}, {el("span", " "), el("div", "a", {{"id", "a"}, {"style", "display:none"}}),
                                         el("span", " "), el("div", "b", {{"id", "b"}, {"style", "display:none"}})}),
          el("p", "after")},
         {"p"},
         [](auto doc, auto body, auto& page) {
             specOf(page, "a")->attrs["style"] = "";
             specOf(page, "b")->attrs["style"] = "";
             return doc->set_element_attribute(byId(body, "a"), "style", "") &&
                    doc->set_element_attribute(byId(body, "b"), "style", "");
         }},
        // A float is no block-level child (an absolutely positioned one is, and keeps a block context).
        {"a float beside",
         {holding("div", {{"id", "p"}}, {el("span", "f", {{"style", "float:left"}}), el("div", "blk", {{"id", "m"}})}),
          el("p", "after")},
         {"p"}, set("m", "display:none")},
        {"a list item", {el("ul", "", {}, {holding("li", {{"id", "p"}}, {el("div", "more", {{"id", "m"}, {"style", "display:none"}})})})},
         {"p"}, set("m", "")},
        {"a flex item",
         {el("div", "", {{"style", "display:flex"}},
             {holding("div", {{"id", "p"}}, {el("div", "more", {{"id", "m"}, {"style", "display:none"}})}), el("div", "x")})},
         {"p"}, set("m", "")},
        {"an inline-block",
         {el("p", "", {},
             {el("span", "t "),
              holding("span", {{"id", "p"}, {"style", "display:inline-block"}},
                      {el("div", "more", {{"id", "m"}, {"style", "display:none"}})}),
              el("span", " u")})},
         {"p"}, set("m", "")},
        {"white-space: pre", {holding("div", {{"id", "p"}, {"style", "white-space:pre"}}, {el("div", "blk", {{"id", "m"}})})},
         {"p"}, set("m", "display:none")},
        {"both ways in one session",
         {holding("div", {{"id", "p"}}, {el("div", "blk", {{"id", "m"}})}),
          holding("div", {{"id", "q"}}, {el("div", "more", {{"id", "n"}, {"style", "display:none"}})})},
         {"p", "q"},
         [](auto doc, auto body, auto& page) {
             specOf(page, "m")->attrs["style"] = "display:none";
             specOf(page, "n")->attrs["style"] = "";
             return doc->set_element_attribute(byId(body, "m"), "style", "display:none") &&
                    doc->set_element_attribute(byId(body, "n"), "style", "");
         }},
    };
    flipsAlone(cases);
}

// Edit 106: the cells a commit flips make their table's grid again once, after the links, not once a cell (an
// "expand all" over a long table).
static void testCellFlipsMakeTheGridOnce() {
    std::vector<Spec> rows;
    for (int n = 0; n < 60; n++) {
        const std::string id = "m" + std::to_string(n);
        rows.push_back(el("tr", "", {}, {el("td", "words ", {}, {el("div", "more", {{"id", id}, {"style", "display:none"}})}),
                                          el("td", "n")}));
    }
    std::vector<Spec> kids = {el("table", "", {}, {el("tbody", "", {}, rows)})};
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, "", kids, body);
    const uint64_t regrids = doc->table_regrids();
    for (int n = 0; n < 60; n++) {
        const std::string id = "m" + std::to_string(n);
        specOf(kids, id.c_str())->attrs["style"] = "";
        CHECK(doc->set_element_attribute(byId(body, id.c_str()), "style", ""));
    }
    structureMatchesFresh(c, doc, "", kids, "every cell's block shown");
    if (doc->table_regrids() - regrids != 1)
        std::printf("  every cell's block shown: %llu grids made\n", (unsigned long long)(doc->table_regrids() - regrids));
    CHECK(doc->table_regrids() - regrids == 1);
    CHECK(doc->rebuild_reason().empty());
}

// Edit 116: a child of an inline context or of an inline whose outer box a restyle changes (shown, hidden, made an
// inline-block, floated) is unlinked and made again alone, as edit 92 relinks a block-level child: nothing is replaced,
// the parent's item and every other element's are kept, and the patch equals a fresh build (runsRemadeAlone, the
// relinked elements and their subtrees left out of the kept check).
static void testARelinkedInlineLinksAlone() {
    // Each id's inline style set (null: removed), its spec's too.
    const auto styled = [](std::vector<std::pair<const char*, const char*>> styles) {
        return [=](auto doc, auto, auto& kids, auto& relinked) {
            const element::ptr root = doc->root();
            bool taken = true;
            for (const auto& [id, style] : styles) {
                Spec* spec = specOf(kids, id);
                if (style) spec->attrs["style"] = style;
                else spec->attrs.erase("style");
                const element::ptr at = byId(root, id);
                relinked.push_back(at);
                taken = doc->set_element_attribute(at, "style", style) && taken;
            }
            return taken;
        };
    };
    // `id`'s class set (null: removed), its spec's too; `relinked` the elements whose box it changes.
    const auto classed = [](const char* id, const char* cls, std::vector<const char*> relinked) {
        return [=](auto doc, auto, auto& kids, auto& made) {
            const element::ptr root = doc->root();
            if (cls) specOf(kids, id)->attrs["class"] = cls;
            else specOf(kids, id)->attrs.erase("class");
            for (const char* r : relinked) made.push_back(byId(root, r));
            return doc->set_element_attribute(byId(root, id), "class", cls);
        };
    };
    // 07-weekly: each verse line holds its English and its CSS, a class on the poem swapping them.
    const char* swap = "#p{position:relative} .cs{display:none} .on .cs{display:inline} .on .en{display:none}";
    const auto verse = [](litehtml::string_map poem) {
        return std::vector<Spec>{el("div", "", poem,
                                    {el("div", "", {{"id", "p"}},
                                        {el("span", "", {{"id", "e"}, {"class", "en"}},
                                            {txt("a "), el("i", "b"), txt(" "), el("span", "c")}),
                                         el("span", "d", {{"id", "s"}, {"class", "cs"}})})})};
    };
    // 11-nora: the two spans inside a <span>.
    const auto pair = [](litehtml::string_map poem) {
        return std::vector<Spec>{el("p", "", poem,
                                    {txt("x "), el("span", "", {{"id", "p"}},
                                                   {el("span", "a", {{"id", "e"}, {"class", "en"}}),
                                                    el("span", "d", {{"id", "s"}, {"class", "cs"}})})})};
    };
    // 02-guide: inline-block chips, the last one shown and hidden.
    const char* chips = ".c{display:inline-block;padding:2px 8px;margin:2px}";
    const auto chipRow = [](litehtml::string_map last) {
        last["id"] = "b";
        last["class"] = "c";
        return std::vector<Spec>{el("div", "", {{"id", "p"}},
                                    {el("span", "a", {{"class", "c"}}), txt(" "), el("span", "b", {{"class", "c"}}), txt(" "),
                                     el("span", "x", last)})};
    };
    const auto line = [](Spec b) { return std::vector<Spec>{el("p", "", {{"id", "p"}}, {txt("one "), b, txt(" three")})}; };
    const auto span = [](const char* style, const char* cls = nullptr) {
        litehtml::string_map attrs{{"id", "b"}};
        if (style) attrs["style"] = style;
        if (cls) attrs["class"] = cls;
        return el("span", "two", attrs);
    };
    const char* floatBox = "float:left;width:30px;height:30px";
    const auto floatLine = [](const char* style) {
        return std::vector<Spec>{el("p", "", {{"id", "p"}},
                                    {el("span", "", {{"id", "b"}, {"style", style}}),
                                     txt("words that wrap around the float when it shows")})};
    };
    const auto narrow = [](const char* before, const char* style, const char* after) {
        litehtml::string_map attrs{{"id", "b"}};
        if (style) attrs["style"] = style;
        return std::vector<Spec>{el("p", "", {{"id", "p"}, {"style", "width:40px"}},
                                    {txt(before), el("span", "bb", attrs), txt(after)})};
    };
    std::vector<LinkCase> cases = {
        {"07-weekly's spans swapped by a class", verse({{"id", "w"}}), "p", classed("w", "on", {"e", "s"}), 1, 1, swap},
        {"07-weekly's spans swapped back", verse({{"id", "w"}, {"class", "on"}}), "p", classed("w", nullptr, {"e", "s"}), 1, 1,
         swap},
        {"11-nora's spans swapped in a <span>", pair({{"id", "w"}}), "p", classed("w", "on", {"e", "s"}), 1, 1, swap},
        {"02-guide's chip shown", chipRow({{"style", "display:none"}}), "p", styled({{"b", nullptr}}), 1, 0, chips},
        {"02-guide's chip hidden", chipRow({}), "p", styled({{"b", "display:none"}}), 0, 1, chips},
        {"a <b> made an inline-block", line(el("b", "two", {{"id", "b"}})), "p", styled({{"b", "display:inline-block"}}), 1, 1},
        {"an inline-block made inline", line(el("b", "two", {{"id", "b"}, {"style", "display:inline-block"}})), "p",
         styled({{"b", nullptr}}), 1, 1},
        {"a span hidden between spaces", line(span(nullptr)), "p", styled({{"b", "display:none"}}), 0, 1},
        {"a span shown between spaces", line(span("display:none")), "p", styled({{"b", nullptr}}), 1, 0},
        {"an inline-table shown",
         line(el("span", "", {{"id", "b"}, {"style", "display:none"}},
                 {el("span", "", {{"style", "display:table-row"}}, {el("span", "c", {{"style", "display:table-cell"}})})})),
         "p", styled({{"b", "display:inline-table"}}), 1, 0},
        {"an inline-flex shown",
         line(el("span", "", {{"id", "b"}, {"style", "display:none"}}, {el("span", "x"), el("span", "y")})), "p",
         styled({{"b", "display:inline-flex"}}), 1, 0},
        {"a float shown in a <p>", floatLine("float:left;width:30px;height:30px;display:none"), "p",
         styled({{"b", floatBox}}), 1, 0},
        {"a float hidden in a <p>", floatLine(floatBox), "p", styled({{"b", "float:left;width:30px;height:30px;display:none"}}),
         0, 1},
        {"a relatively positioned span shown", line(span("position:relative;top:2px;display:none")), "p",
         styled({{"b", "position:relative;top:2px"}}), 1, 0},
        {"a relatively positioned span hidden", line(span("position:relative;top:2px")), "p",
         styled({{"b", "position:relative;top:2px;display:none"}}), 0, 1},
        {"a z-indexed span shown", line(span("position:relative;z-index:1;display:none")), "p",
         styled({{"b", "position:relative;z-index:1"}}), 1, 0},
        {"a z-indexed span hidden", line(span("position:relative;z-index:1")), "p",
         styled({{"b", "position:relative;z-index:1;display:none"}}), 0, 1},
        {"an opacity span shown", line(span("opacity:.5;display:none")), "p", styled({{"b", "opacity:.5"}}), 1, 0},
        {"an opacity span hidden", line(span("opacity:.5")), "p", styled({{"b", "opacity:.5;display:none"}}), 0, 1},
        {"a span first on a line hidden", narrow("aaaa ", nullptr, " cc"), "p", styled({{"b", "display:none"}}), 0, 1},
        {"a span first on a line shown", narrow("aaaa ", "display:none", " cc"), "p", styled({{"b", nullptr}}), 1, 0},
        {"a span hidden at a wrap", narrow("a ", nullptr, " cccccccc dd"), "p", styled({{"b", "display:none"}}), 0, 1},
        {"a span shown at a wrap", narrow("a ", "display:none", " cccccccc dd"), "p", styled({{"b", nullptr}}), 1, 0},
        {"a span with a ::before shown", line(span("display:none", "k")), "p", styled({{"b", nullptr}}), 1, 0,
         ".k::before{content:\"x\"}"},
        {"a span shown as its ::before changes",
         {el("div", "", {{"id", "w"}}, {el("p", "", {{"id", "p"}}, {txt("one "), span(nullptr, "k"), txt(" three")})})}, "p",
         classed("w", "on", {"b"}), 1, 0,
         ".k{display:none} .on .k{display:inline} .k::before{content:\"x\"} .on .k::before{content:\"y\"}"},
        {"two contexts' spans hidden",
         {el("div", "", {},
             {el("p", "", {{"id", "p"}}, {txt("a "), el("span", "b", {{"id", "b"}})}),
              el("p", "", {}, {txt("c "), el("span", "d", {{"id", "d"}})})})},
         "p", styled({{"b", "display:none"}, {"d", "display:none"}}), 0, 2},
        {"a span shown inside a span shown",
         {el("p", "", {{"id", "p"}},
             {txt("a "), el("span", "", {{"id", "b"}, {"style", "display:none"}},
                            {txt("x "), el("span", "y", {{"id", "c"}, {"style", "display:none"}})})})},
         "p", styled({{"b", nullptr}, {"c", nullptr}}), 1, 0},
        {"a span shown in a table cell",
         {el("table", "", {},
             {el("tbody", "", {},
                 {el("tr", "", {},
                     {el("td", "", {{"id", "p"}}, {txt("ab"), el("span", " wider text", {{"id", "b"}, {"style", "display:none"}})}),
                      el("td", "n")})})})},
         "p", styled({{"b", nullptr}}), 1, 0},
        {"a span shown in a <button>",
         {el("button", "", {{"id", "p"}}, {txt("ok"), el("span", " more", {{"id", "b"}, {"style", "display:none"}})})}, "p",
         styled({{"b", nullptr}}), 1, 0},
        {"a span shown in a list item",
         {el("ul", "", {}, {el("li", "", {{"id", "p"}}, {txt("a "), el("span", "b", {{"id", "b"}, {"style", "display:none"}})})})},
         "p", styled({{"b", nullptr}}), 1, 0},
        {"a span shown in an inline-block in a <p>",
         {el("p", "", {},
             {txt("a "), el("span", "", {{"id", "p"}, {"style", "display:inline-block"}},
                            {txt("x "), el("span", "y", {{"id", "b"}, {"style", "display:none"}})})})},
         "p", styled({{"b", nullptr}}), 1, 0},
    };
    runsRemadeAlone(cases, true);
    // A span shown beside a <b> inserted, a span removed and two kept spans reordered in one session: the shown and the
    // inserted children are linked, and so is the kept child the reorder moved (edit 110); the removed one unlinked.
    std::vector<LinkCase> mixed = {
        {"a span shown beside an insertion, a removal and a move",
         {el("p", "", {{"id", "p"}},
             {el("span", "a", {{"id", "a"}}), el("span", "b", {{"id", "b"}, {"style", "display:none"}}),
              el("span", "c", {{"id", "c"}}), el("span", "d", {{"id", "d"}}), el("span", "e", {{"id", "e"}})})},
         "p",
         [](auto doc, auto parent, auto& kids, auto& made) {
             const element::ptr root = doc->root();
             auto& list = specOf(kids, "p")->kids;
             specOf(kids, "b")->attrs.erase("style");
             made.push_back(byId(root, "b"));
             bool taken = doc->set_element_attribute(byId(root, "b"), "style", nullptr);
             list.push_back(el("b", "i"));
             taken = doc->insert_subtree(parent, parent->children().size(), build(doc, el("b", "i"))) && taken;
             const element::ptr e = byId(root, "e");
             made.push_back(e);
             list.erase(list.begin() + 4);
             taken = doc->remove_subtree(e) && taken;
             std::swap(list[2], list[3]);
             std::vector<element::ptr> order(parent->children().begin(), parent->children().end());
             std::swap(order[2], order[3]);
             std::vector<element::ptr> moved;
             return doc->move_children(parent, order, &moved) && taken;
         },
         3, 1},
    };
    runsRemadeAlone(mixed, true);
}

// Edit 116: a relinked inline child of a container whose formatting context flips is made again in the new item
// (plan_flip), its old item a render child or a piece of an anonymous block: the containers' items replaced, every
// other element's kept (flipsAlone, the relinked ones aside), equal to a fresh build.
static void testARelinkedInlineFlipsItsParent() {
    const auto set = [](std::vector<std::pair<const char*, const char*>> styles) {
        return [=](auto doc, auto body, auto& page) {
            bool taken = true;
            for (const auto& [id, style] : styles) {
                specOf(page, id)->attrs["style"] = style;
                taken = doc->set_element_attribute(byId(body, id), "style", style) && taken;
            }
            return taken;
        };
    };
    std::vector<FlipCase> cases = {
        {"the last block made inline",
         {el("div", "", {{"id", "p"}}, {txt("a "), el("div", "blk", {{"id", "m"}})}), el("p", "after")}, {"p"},
         set({{"m", "display:inline"}}), "", {"m"}},
        {"an inline shown with a block",
         {el("div", "", {{"id", "p"}},
             {el("span", "a"), el("span", "s", {{"id", "s"}, {"style", "display:none"}}),
              el("div", "blk", {{"id", "m"}, {"style", "display:none"}})}),
          el("p", "after")},
         {"p"}, set({{"s", ""}, {"m", ""}}), "", {"s", "m"}},
        {"a block made inline as the other is hidden",
         {el("div", "", {{"id", "p"}}, {el("span", "a"), el("div", "blk", {{"id", "m"}}), el("p", "c", {{"id", "q"}})}),
          el("p", "after")},
         {"p"}, set({{"m", "display:inline"}, {"q", "display:none"}}), "", {"m", "q"}},
        {"a run's piece made an inline-block as the last block is hidden",
         {el("div", "", {{"id", "p"}}, {el("span", "a", {{"id", "s"}}), txt(" t "), el("div", "blk", {{"id", "m"}})}),
          el("p", "after")},
         {"p"}, set({{"s", "display:inline-block"}, {"m", "display:none"}}), "", {"s", "m"}},
    };
    flipsAlone(cases);
}

// Edit 100: a row inserted into or removed from a row group of a rendered table links or unlinks its own render
// subtree: nothing is replaced, the tables' items and every kept cell's item stay the same objects, and the patch
// equals a fresh build (the grid made again in place: spans, collapsed borders, anonymous cells as a build makes them).
struct TableLinkCase {
    const char* name;
    std::vector<Spec> kids;
    std::vector<const char*> tables; // their ids
    std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)> patch;
    size_t linked, unlinked;
    const char* sheet = "";
    const char* madeAgain = ""; // a row whose cells are made afresh (put back where it was taken out)
};

static void tableLinksAlone(std::vector<TableLinkCase>& cases) {
    for (TableLinkCase& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, k.sheet, k.kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        // Held, so that an item made again cannot take a kept one's address.
        std::vector<std::pair<element::ptr, std::shared_ptr<litehtml::render_item>>> tables, cells;
        for (const char* id : k.tables) {
            const element::ptr table = byId(body, id);
            CHECK(table && doc->live_item(*table));
            if (!table) continue;
            tables.emplace_back(table, doc->live_item(*table));
            std::vector<element::ptr> stack{table};
            while (!stack.empty()) {
                element::ptr at = stack.back();
                stack.pop_back();
                if (at->tag() == litehtml::_td_ || at->tag() == litehtml::_th_)
                    cells.emplace_back(at, doc->live_item(*at));
                for (const auto& child : at->children()) stack.push_back(child);
            }
        }
        CHECK(k.patch(doc, body, k.kids));
        // A removed cell's item lets go (its text pieces count while alive).
        const auto inDocument = [&doc](element::ptr at) {
            while (at && at->parent()) at = at->parent();
            return at == doc->root();
        };
        const auto madeAgain = [&k](const element::ptr& cell) {
            const element::ptr row = cell->parent();
            return *k.madeAgain && row && std::string(row->get_attr("id", "")) == k.madeAgain;
        };
        cells.erase(std::remove_if(cells.begin(), cells.end(),
                                   [&](const auto& kept) { return !inDocument(kept.first) || madeAgain(kept.first); }),
                    cells.end());
        structureMatchesFresh(c, doc, k.sheet, k.kids, k.name);
        if (!observer.replaced.empty() || observer.linked.size() != k.linked || observer.unlinked.size() != k.unlinked)
            std::printf("  %s: %zu replaced, %zu linked, %zu unlinked (%s)\n", k.name, observer.replaced.size(),
                        observer.linked.size(), observer.unlinked.size(), doc->rebuild_reason().c_str());
        CHECK(observer.replaced.empty());
        CHECK(observer.linked.size() == k.linked);
        CHECK(observer.unlinked.size() == k.unlinked);
        CHECK(doc->rebuild_reason().empty());
        for (const auto& [table, item] : tables) CHECK(doc->live_item(*table) == item);
        for (const auto& [cell, item] : cells) CHECK(doc->live_item(*cell) == item);
        doc->set_render_observer(nullptr);
    }
}

static void testTableRowsLinkAndUnlink() {
    const auto row = [](const char* id, std::vector<Spec> cells = {}) {
        const std::string one = std::string(id) + "1", two = std::string(id) + "2";
        if (cells.empty()) cells = {el("td", one.c_str()), el("td", two.c_str())};
        return el("tr", "", {{"id", id}}, cells);
    };
    const auto table = [](const char* id, std::vector<Spec> groups) { return el("table", "", {{"id", id}}, groups); };
    const auto body3 = [&] {
        return std::vector<Spec>{table("t", {el("tbody", "", {{"id", "g"}}, {row("a"), row("b"), row("c")})}),
                                 el("p", "after")};
    };
    const auto insertRow = [row](const char* group, size_t index, const char* id, std::vector<Spec> cells = {}) {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
            Spec* g = specOf(kids, group);
            g->kids.insert(g->kids.begin() + index, row(id, cells));
            return doc->insert_subtree(byId(body, group), index, build(doc, row(id, cells)));
        };
    };
    const auto removeRow = [](const char* group, const char* id) {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
            Spec* g = specOf(kids, group);
            for (auto it = g->kids.begin(); it != g->kids.end(); ++it) {
                auto found = it->attrs.find("id");
                if (found != it->attrs.end() && found->second == id) {
                    g->kids.erase(it);
                    break;
                }
            }
            return doc->remove_subtree(byId(body, id));
        };
    };
    const auto both = [](auto first, auto second) {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
            const bool a = first(doc, body, kids);
            return second(doc, body, kids) && a;
        };
    };
    const Spec spanRow = row("a", {el("td", "a1", {{"rowspan", "3"}}), el("td", "a2")});
    std::vector<Spec> spanned = {table("t", {el("tbody", "", {{"id", "g"}}, {spanRow, row("b"), row("c")})})};
    std::vector<Spec> grouped = {table("t", {el("thead", "", {{"id", "h"}}, {row("a")}),
                                             el("tbody", "", {{"id", "g"}}, {row("b"), row("c")}),
                                             el("tfoot", "", {{"id", "f"}}, {row("d")})})};
    const char* percentSheet = "td.p{width:40px;padding:0 10%;border-left:5px solid #000}";
    const Spec percentRow = row("a", {el("td", "c"), el("td", "d", {{"class", "p"}})});
    std::vector<Spec> percent = {table("t", {el("tbody", "", {{"id", "g"}}, {percentRow, row("b")})})};
    const auto nested = [&] { return el("td", "", {}, {table("v", {el("tbody", "", {}, {row("x")})})}); };
    std::vector<Spec> nestedRemoved = {
        table("t", {el("tbody", "", {{"id", "g"}}, {row("a"), row("n", {el("td", "n1"), nested()}), row("b")})})};
    std::vector<Spec> twoTables = {table("t", {el("tbody", "", {{"id", "g"}}, {row("a"), row("b")})}),
                                   table("u", {el("tbody", "", {{"id", "k"}}, {row("c"), row("d")})})};
    std::vector<TableLinkCase> cases = {
        {"a row inserted first", body3(), {"t"}, insertRow("g", 0, "n"), 1, 0},
        {"a row inserted in the middle", body3(), {"t"}, insertRow("g", 1, "n"), 1, 0},
        {"a row inserted last", body3(), {"t"}, insertRow("g", 3, "n"), 1, 0},
        {"a row removed", body3(), {"t"}, removeRow("g", "b"), 0, 1},
        {"a row inserted into a thead", grouped, {"t"}, insertRow("h", 1, "n"), 1, 0},
        {"a row inserted into a tfoot", grouped, {"t"}, insertRow("f", 0, "n"), 1, 0},
        {"a row inserted under a rowspan", spanned, {"t"}, insertRow("g", 1, "n"), 1, 0},
        {"a row removed from under a rowspan", spanned, {"t"}, removeRow("g", "b"), 0, 1},
        {"a row inserted between collapsed borders", body3(), {"t"}, insertRow("g", 1, "n"), 1, 0,
         "table{border-collapse:collapse} td{border:2px solid #000} #n td{border-color:#c00;border-width:4px}"},
        {"a row holding a text and a div beside a cell", body3(), {"t"},
         insertRow("g", 1, "n", {el("td", "n1"), el("", "words"), el("div", "d")}), 1, 0},
        {"two rows inserted and one removed across row groups", grouped, {"t"},
         both(both(insertRow("h", 0, "n"), insertRow("g", 1, "m")), removeRow("g", "c")), 2, 1},
        {"a row inserted into each of two tables", twoTables, {"t", "u"},
         both(insertRow("g", 1, "n"), insertRow("k", 0, "m")), 2, 0},
        // The same element taken out and put back last: its old item unlinked, a new one made.
        {"a row removed and inserted again last", body3(), {"t"},
         [](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
             Spec* g = specOf(kids, "g");
             std::rotate(g->kids.begin() + 1, g->kids.begin() + 2, g->kids.end());
             const element::ptr b = byId(body, "b");
             const bool removed = doc->remove_subtree(b);
             const element::ptr group = byId(body, "g");
             return doc->insert_subtree(group, group->children().size(), b) && removed;
         },
         1, 1, "", "b"},
        // A kept cell whose padding is a percentage reads its outlines again (restart_percent_cells), as a first
        // layout does.
        {"a row inserted beside a percent-padded cell", percent, {"t"}, insertRow("g", 1, "n"), 1, 0, percentSheet},
        {"a row removed beside a percent-padded cell", percent, {"t"}, removeRow("g", "b"), 0, 1, percentSheet},
        {"a row holding a table inserted", body3(), {"t"},
         insertRow("g", 1, "n", {el("td", "n1"), nested()}), 1, 0},
        {"a row holding a table removed", nestedRemoved, {"t"}, removeRow("g", "n"), 0, 1},
    };
    tableLinksAlone(cases);
    // What a row group's link does not take keeps its seed.
    using Patch = std::function<bool(const litehtml::document::ptr&, const element::ptr&, std::vector<Spec>&)>;
    const auto refused = [](const char* what, std::vector<Spec> kids, Patch patch, const char* reason) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, "", kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        CHECK(patch(doc, body, kids));
        structureMatchesFresh(c, doc, "", kids, what);
        if (observer.replaced.empty() || doc->rebuild_reason() != reason)
            std::printf("  %s: %zu replaced (%s)\n", what, observer.replaced.size(), doc->rebuild_reason().c_str());
        CHECK(!observer.replaced.empty());
        CHECK(doc->rebuild_reason() == reason);
        doc->set_render_observer(nullptr);
    };
    refused("a div inserted into a tbody", body3(),
            [](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
                specOf(kids, "g")->kids.insert(specOf(kids, "g")->kids.begin() + 1, el("div", "x"));
                return doc->insert_subtree(byId(body, "g"), 1, build(doc, el("div", "x")));
            },
            "structure: insert: a row group holding what is not a row");
    // An author's table-header-group is wrapped in an anonymous row group (fix_table_children), so it is found under no
    // table's item.
    refused("a row inserted into a table-header-group",
            {table("t", {el("tbody", "", {{"id", "g"}, {"style", "display:table-header-group"}},
                            {row("a"), row("b")})})},
            [row](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
                specOf(kids, "g")->kids.push_back(row("n"));
                const element::ptr g = byId(body, "g");
                return doc->insert_subtree(g, g->children().size(), build(doc, row("n")));
            },
            "structure: insert: in a table");
    // A text straight in a row group is wrapped in an anonymous row, whose element is no child of the group.
    refused("a row inserted beside an anonymous row",
            {table("t", {el("tbody", "", {{"id", "g"}}, {row("a"), el("", "words"), row("c")})})},
            [row](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
                specOf(kids, "g")->kids.push_back(row("n"));
                const element::ptr g = byId(body, "g");
                return doc->insert_subtree(g, g->children().size(), build(doc, row("n")));
            },
            "structure: insert: a row group holding what is not a row");
    refused("a row crossing the table-cell cap", body3(),
            [row](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
                const Spec big = row("n", {el("td", "n1", {{"colspan", "1000"}, {"rowspan", "1000"}})});
                specOf(kids, "g")->kids.push_back(big);
                const element::ptr g = byId(body, "g");
                return doc->insert_subtree(g, g->children().size(), build(doc, big));
            },
            "");
}

// Edit 113: a row group or a caption inserted into or removed from a rendered table, and white space among a row
// group's rows, link or unlink their own render subtree: nothing is replaced, the table's item and every kept cell's
// stay the same objects, and the patch equals a fresh build (the grid made again in place, a fresh caption inited).
static void testATablesRowGroupsAndCaptionsLinkAlone() {
    const auto row = [](const char* id) {
        const std::string one = std::string(id) + "1", two = std::string(id) + "2";
        return el("tr", "", {{"id", id}}, {el("td", one.c_str()), el("td", two.c_str())});
    };
    const auto table = [](std::vector<Spec> children) {
        return std::vector<Spec>{el("table", "", {{"id", "t"}}, std::move(children)), el("p", "after")};
    };
    const auto grouped = [&] {
        return table({el("thead", "", {{"id", "h"}}, {row("a")}), el("tbody", "", {{"id", "g"}}, {row("b"), row("c")})});
    };
    const auto insertChild = [](size_t index, Spec made) {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
            Spec* t = specOf(kids, "t");
            t->kids.insert(t->kids.begin() + index, made);
            return doc->insert_subtree(byId(body, "t"), index, build(doc, made));
        };
    };
    const auto removeChild = [](const char* id) {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
            Spec* t = specOf(kids, "t");
            for (auto it = t->kids.begin(); it != t->kids.end(); ++it) {
                auto found = it->attrs.find("id");
                if (found != it->attrs.end() && found->second == id) {
                    t->kids.erase(it);
                    break;
                }
            }
            return doc->remove_subtree(byId(body, id));
        };
    };
    const auto both = [](auto first, auto second) {
        return [=](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
            const bool a = first(doc, body, kids);
            return second(doc, body, kids) && a;
        };
    };
    const Spec fresh = el("tbody", "", {{"id", "n"}}, {row("x")});
    const Spec caption = el("caption", "cap", {{"id", "c"}});
    const auto spaced = [&] { return table({el("tbody", "", {{"id", "g"}}, {row("b"), txt(" "), row("c")})}); };
    std::vector<TableLinkCase> cases = {
        {"a row group inserted first", grouped(), {"t"}, insertChild(0, fresh), 1, 0},
        {"a row group inserted between groups", grouped(), {"t"}, insertChild(1, fresh), 1, 0},
        {"a row group appended", grouped(), {"t"}, insertChild(2, fresh), 1, 0},
        {"a thead inserted before a tbody", table({el("tbody", "", {{"id", "g"}}, {row("b")})}), {"t"},
         insertChild(0, el("thead", "", {{"id", "n"}}, {row("x")})), 1, 0},
        {"a row group removed", grouped(), {"t"}, removeChild("g"), 0, 1},
        {"a caption inserted", grouped(), {"t"}, insertChild(0, caption), 1, 0},
        {"a caption removed", table({caption, el("tbody", "", {{"id", "g"}}, {row("b")})}), {"t"}, removeChild("c"), 0, 1},
        {"a bottom caption inserted", grouped(), {"t"}, insertChild(2, caption), 1, 0, "caption{caption-side:bottom}"},
        {"a row group and a caption in one flush", grouped(), {"t"}, both(insertChild(2, fresh), insertChild(0, caption)),
         2, 0},
        {"a row group holding a loose block inserted", grouped(), {"t"},
         insertChild(2, el("tbody", "", {{"id", "n"}}, {row("x"), el("div", "loose")})), 1, 0},
        {"white space inserted between a group's rows", table({el("tbody", "", {{"id", "g"}}, {row("b"), row("c")})}),
         {"t"},
         [](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
             Spec* g = specOf(kids, "g");
             g->kids.insert(g->kids.begin() + 1, txt(" "));
             auto group = byId(body, "g");
             std::vector<element::ptr> pieces;
             doc->make_text_pieces(group, " ", pieces);
             return pieces.size() == 1 && doc->insert_subtree(group, 1, pieces[0]);
         },
         1, 0},
        {"white space removed between a group's rows", spaced(), {"t"},
         [](const litehtml::document::ptr& doc, const element::ptr& body, std::vector<Spec>& kids) {
             Spec* g = specOf(kids, "g");
             g->kids.erase(g->kids.begin() + 1);
             auto group = byId(body, "g");
             auto it = group->children().begin();
             std::advance(it, 1);
             return doc->remove_subtree(*it);
         },
         0, 1},
    };
    tableLinksAlone(cases);
}

// Edit 102: a child inserted into, removed from or restyled to another box under a flex container links or unlinks its
// own flex item: nothing is replaced, the container's item and every other child's kept, and the patch equals a fresh
// build. An element that is no block box is wrapped in an anonymous block (render_item_flex::init), made with it and
// unlinked with it.
static void flexLinksAlone(std::vector<LinkCase>& cases) {
    for (LinkCase& k : cases) {
        PaintContainer c;
        element::ptr body;
        auto doc = structureDocument(c, k.sheet, k.kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        auto parent = byId(body, k.parent);
        CHECK(parent != nullptr);
        if (!parent) continue;
        // Held, so that an item made again cannot take a kept one's address.
        const std::shared_ptr<litehtml::render_item> parentItem = doc->live_item(*parent);
        std::map<const element*, std::shared_ptr<litehtml::render_item>> before;
        for (const auto& child : parent->children()) before[child.get()] = doc->live_item(*child);
        std::vector<element::ptr> removed;
        CHECK(k.patch(doc, parent, k.kids, removed));
        // A removed (or restyled) child's flex item: its own, or the anonymous block wrapping it.
        std::set<const litehtml::render_item*> formerItems;
        for (const auto& gone : removed) {
            auto was = before.find(gone.get());
            if (was == before.end()) continue;
            if (was->second) {
                const auto up = was->second->parent();
                formerItems.insert(up && up != parentItem ? up.get() : was->second.get());
            }
            before.erase(was);
        }
        removed.clear();
        structureMatchesFresh(c, doc, k.sheet, k.kids, k.name);
        if (!observer.replaced.empty() || observer.linked.size() != k.linked || observer.unlinked.size() != k.unlinked)
            std::printf("  %s: %zu replaced, %zu linked, %zu unlinked (%s)\n", k.name, observer.replaced.size(),
                        observer.linked.size(), observer.unlinked.size(), doc->rebuild_reason().c_str());
        CHECK(observer.replaced.empty());
        CHECK(observer.linked.size() == k.linked);
        CHECK(observer.unlinked.size() == k.unlinked);
        CHECK(doc->rebuild_reason().empty());
        CHECK(doc->live_item(*parent) == parentItem);
        for (const auto& child : parent->children()) {
            auto kept = before.find(child.get());
            if (kept != before.end()) CHECK(doc->live_item(*child) == kept->second);
        }
        const std::set<const litehtml::render_item*> unlinked(observer.unlinked.begin(), observer.unlinked.end());
        CHECK(unlinked == formerItems);
        doc->set_render_observer(nullptr);
    }
}

static void testFlexChildrenLinkAndUnlink() {
    const auto row = [](std::vector<Spec> kids, const char* style = "display:flex") {
        return std::vector<Spec>{el("div", "", {{"id", "f"}, {"style", style}}, std::move(kids)), el("p", "after")};
    };
    const auto three = [&] {
        return row({el("div", "a", {{"id", "a"}}), el("div", "b", {{"id", "b"}}), el("div", "c")});
    };
    const auto insertAt = [](size_t index, Spec spec) {
        return [=](const litehtml::document::ptr& doc, const element::ptr& parent, std::vector<Spec>& kids,
                   std::vector<element::ptr>&) {
            kids[0].kids.insert(kids[0].kids.begin() + index, spec);
            return doc->insert_subtree(parent, index, build(doc, spec));
        };
    };
    const auto removeAt = [](size_t index) {
        return [=](const litehtml::document::ptr& doc, const element::ptr& parent, std::vector<Spec>& kids,
                   std::vector<element::ptr>& removed) {
            kids[0].kids.erase(kids[0].kids.begin() + index);
            removed.push_back(childAt(parent, index));
            return doc->remove_subtree(childAt(parent, index));
        };
    };
    const auto restyle = [](const char* id, const char* style) {
        return [=](const litehtml::document::ptr& doc, const element::ptr& parent, std::vector<Spec>& kids,
                   std::vector<element::ptr>& removed) {
            Spec* spec = specOf(kids, id);
            if (style) spec->attrs["style"] = style;
            else spec->attrs.erase("style");
            const element::ptr e = byId(parent, id);
            removed.push_back(e);
            return doc->set_element_attribute(e, "style", style);
        };
    };
    std::vector<LinkCase> cases = {
        {"a block inserted first", three(), "f", insertAt(0, el("div", "n")), 1, 0},
        {"a block inserted last", three(), "f", insertAt(3, el("div", "n")), 1, 0},
        {"a block removed", three(), "f", removeAt(1), 0, 1},
        {"a span inserted", three(), "f", insertAt(1, el("span", "n")), 1, 0},
        {"a span removed", row({el("div", "a"), el("span", "s"), el("div", "c")}), "f", removeAt(1), 0, 1},
        {"a button inserted", three(), "f", insertAt(2, el("button", "go")), 1, 0},
        {"a block hidden", three(), "f", restyle("b", "display:none"), 0, 1},
        {"a block shown",
         row({el("div", "a", {{"id", "a"}}), el("div", "b", {{"id", "b"}, {"style", "display:none"}}), el("div", "c")}),
         "f", restyle("b", nullptr), 1, 0},
        // A flex item is blockified (an inline or inline-block computes block) but for an inline-grid, which init
        // wraps.
        {"an inline-grid inserted", three(), "f", insertAt(1, el("div", "n", {{"style", "display:inline-grid"}})), 1,
         0},
        {"an inline-grid removed",
         row({el("div", "a"), el("div", "g", {{"style", "display:inline-grid"}}), el("div", "c")}), "f", removeAt(1), 0,
         1},
        {"a block made an inline-grid", three(), "f", restyle("b", "display:inline-grid"), 1, 1},
        {"an inline-grid made a block",
         row({el("div", "a"), el("div", "g", {{"id", "g"}, {"style", "display:inline-grid"}}), el("div", "c")}), "f",
         restyle("g", "display:block"), 1, 1},
        {"a block inserted before an ordered child",
         row({el("div", "a"), el("div", "b", {{"style", "order:-1"}}), el("div", "c")}), "f",
         insertAt(0, el("div", "n")), 1, 0},
        {"a block inserted into a wrapping row",
         row({el("div", "a", {{"style", "width:60px"}}), el("div", "b", {{"style", "width:60px"}})},
             "display:flex;flex-wrap:wrap;width:150px"),
         "f", insertAt(1, el("div", "n", {{"style", "width:60px"}})), 1, 0},
        {"an absolute child shown",
         row({el("div", "a"), el("div", "b", {{"id", "b"}, {"style", "position:absolute;top:0;display:none"}})},
             "display:flex;position:relative"),
         "f", restyle("b", "position:absolute;top:0"), 1, 0},
        // The text is two pieces (a word and a space), so the block is appended after the DOM's last child.
        {"a block inserted beside a text run", row({el("", "words "), el("div", "a")}), "f",
         [](const litehtml::document::ptr& doc, const element::ptr& parent, std::vector<Spec>& kids,
            std::vector<element::ptr>&) {
             kids[0].kids.push_back(el("div", "n"));
             return doc->insert_subtree(parent, parent->children().size(), build(doc, el("div", "n")));
         },
         1, 0},
    };
    flexLinksAlone(cases);
    // A table part fix_tables_layout wraps in an anonymous table, which init then makes a flex item: refused as
    // plan_link refuses it (a caption, which is not wrapped, links).
    const auto refusedTablePart = [&](const char* what, const char* style, const char* reason, bool restyled) {
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> kids = three();
        auto doc = structureDocument(c, "", kids, body);
        RecordingObserver observer;
        doc->set_render_observer(&observer);
        const element::ptr f = byId(body, "f");
        if (restyled) {
            specOf(kids, "b")->attrs["style"] = style;
            CHECK(doc->set_element_attribute(byId(body, "b"), "style", style));
        } else {
            const Spec part = el("div", "t", {{"style", style}});
            kids[0].kids.insert(kids[0].kids.begin() + 1, part);
            CHECK(doc->insert_subtree(f, 1, build(doc, part)));
        }
        structureMatchesFresh(c, doc, "", kids, what);
        reasonIs(doc, reason, what);
        CHECK(!observer.replaced.empty());
        doc->set_render_observer(nullptr);
    };
    const char* outside = "structure: insert: a table part outside a table";
    refusedTablePart("a table-cell inserted", "display:table-cell", outside, false);
    refusedTablePart("a table-row inserted", "display:table-row", outside, false);
    refusedTablePart("a table-row-group inserted", "display:table-row-group", outside, false);
    refusedTablePart("a block restyled to a table-cell", "display:table-cell", "property: display", true);
    std::vector<LinkCase> more = {
        {"a caption inserted", three(), "f", insertAt(1, el("div", "t", {{"style", "display:table-caption"}})), 1, 0},
        // An image makes an item whatever its display (el_image), and a hidden one is no block box: wrapped.
        {"a hidden image inserted", three(), "f",
         insertAt(1, el("img", "", {{"style", "display:none;width:10px;height:10px"}})), 1, 0},
        // Under white-space: pre a run of spaces alone is kept (init drops trailing spaces only after another piece).
        {"a block appended beside a pre run of spaces",
         row({el("", "   "), el("div", "a")}, "display:flex;white-space:pre"), "f",
         [](const litehtml::document::ptr& doc, const element::ptr& parent, std::vector<Spec>& kids,
            std::vector<element::ptr>&) {
             kids[0].kids.push_back(el("div", "n"));
             return doc->insert_subtree(parent, parent->children().size(), build(doc, el("div", "n")));
         },
         1, 0},
    };
    flexLinksAlone(more);
    {
        PaintContainer c;
        element::ptr body;
        std::vector<Spec> kids = row({el("div", "a"), el("div", "b")});
        auto doc = structureDocument(c, "", kids, body);
        const element::ptr f = byId(body, "f");
        CHECK(insertText(doc, f, 1, "more words"));
        kids[0].kids.insert(kids[0].kids.begin() + 1, el("", "more words"));
        structureMatchesFresh(c, doc, "", kids, "text inserted into a flex container");
        reasonIs(doc, "structure: insert: text in a flex container", "text inserted into a flex container");
    }
}

// Edit 91: a match that keeps an element's ::before needs no style room beside it, since the old one's charges are given
// back before the match charges the new one, as before. Room for one more item and its ::before, not two: an item
// inserted at 1 under li + li (b and c matched again) replays nothing and replaces nothing for the budget.
static void testAKeptPseudoElementNeedsNoStyleRoom() {
    const std::vector<std::string> sheets = {"li::before{content:'x';--pad:" + std::string(20000, 'p') +
                                             "} li + li{color:#c00} i{--fill:" + std::string(4000, 'f') + "}"};
    auto kids = [](int fill, bool inserted) {
        std::vector<Spec> items = {el("li", "a", {{"id", "a"}}), el("li", "b", {{"id", "b"}}), el("li", "c", {{"id", "c"}})};
        if (inserted) items.insert(items.begin() + 1, el("li", "n"));
        std::vector<Spec> is;
        for (int n = 0; n < fill; n++) is.push_back(el("i"));
        return std::vector<Spec>{el("ul", "", {{"id", "u"}}, items), el("div", "", {}, is)};
    };
    // Sized from probes: what an <i> and what an item with its ::before charge.
    size_t base = 0, perFill = 0, perItem = 0;
    {
        PaintContainer p0, p1, p2;
        element::ptr body;
        auto none = structureDocument(p0, sheets, kids(0, false), body);
        auto filled = structureDocument(p1, sheets, kids(100, false), body);
        auto more = structureDocument(p2, sheets, kids(0, true), body);
        base = none->style_bytes_charged();
        perFill = (filled->style_bytes_charged() - base) / 100;
        perItem = more->style_bytes_charged() - base;
    }
    const int fill = int((litehtml::document::max_style_bytes - base - perItem * 3 / 2) / perFill);
    PaintContainer c;
    element::ptr body;
    auto doc = structureDocument(c, sheets, kids(fill, false), body);
    CHECK(!doc->style_bytes_limited());
    const std::weak_ptr<element> was = pseudoOf(byId(body, "b"), litehtml::__tag_before_);
    const uint64_t replays = doc->generated_replays();
    CHECK(doc->insert_subtree(byId(body, "u"), 1, build(doc, el("li", "n"))));
    structureMatchesFresh(c, doc, sheets, kids(fill, true), "an item inserted at 1 with room for one ::before");
    if (doc->generated_replays() != replays || doc->style_bytes_limited())
        std::printf("  %llu replays, limited %d (%s)\n", (unsigned long long)(doc->generated_replays() - replays),
                    int(doc->style_bytes_limited()), doc->rebuild_reason().c_str());
    CHECK(doc->generated_replays() == replays);
    CHECK(!doc->style_bytes_limited());
    CHECK(doc->rebuild_reason() != "the style budget");
    const element::ptr now = pseudoOf(byId(body, "b"), litehtml::__tag_before_);
    CHECK(now && now == was.lock());
}

int main() {
    testExternalBuildMatchesParse();
    testExternalSvgMatchesParse();
    testInsertChildAtEveryIndex();
    testAcceptsChildMatchesAppendChild();
    testRemoveChildRepointsHover();
    testTextPiecesFollowTheCap();
    testReplaceTextMatchesFresh();
    testReplaceTextBesideElements();
    testReplaceTextRefusals();
    testReplaceTextRepointsHover();
    testSetAttributeMatchesFresh();
    testSetAttributeRefusals();
    testSetAttributeFixRound();
    testBuildCapsMatchCreateNode();
    testMasterCssIsTwidgets();
    testInsertRemoveMatchesFresh();
    testSubjectPositionsMatchSiblingsAgain();
    testStructureRefusals();
    testStructureBesidePseudoContent();
    testStructureCaps();
    testStructureUnderPositionalSelectorsMatchesFresh();
    testSelectorStepsAreOneBudgetPerSession();
    testACutBootReplaysAtItsFirstCommit();
    testTableRowsArePlacedOncePerLayout();
    testMatchingBoundCountsPseudoElementsAndParts();
    testFontSizeZeroMatchesFresh();
    testWalkVisitsWhatDrawPaints();
    testObserverReportsEveryRenderTreeChange();
    testStyleBytesAreBudgeted();
    testRebuildReasonsNameTheChange();
    testAfterTheBootSubtreesAreReplaced();
    testStructurePatchKeepsTheTreeOutsideItsBoundary();
    testReplacementBoundaries();
    testReplacedItemsLeaveTheirElements();
    testReplacementGivesBackTableCells();
    testReplacementGivesBackTableCellsUnderFlex();
    testReplacementWalksAreLinear();
    testRelinkWalksAreLinear();
    testRelinkedInlineStepsAreLinear();
    testNestedRelinkedInlinesAreLinear();
    testBoxChecksAreLinear();
    testATextRestyleKeepsTheTree();
    testEveryTextPropertyKeepsTheTree();
    testAnUnrenderedRestyleKeepsTheTree();
    testAGeometryRestyleOfAnInlineKeepsTheTree();
    testWhatASplitInlineHoldsIsReadAgain();
    testACellRestyledBesideAPercentPaddedCell();
    testTextRestyleRefusals();
    testAnSvgShapesChangeKeepsTheTree();
    testAnSvgsOwnAttributesKeepTheTree();
    testAnSvgsOwnBoxChangeLinksAlone();
    testStructureInsideAnSvgKeepsTheTree();
    testInsideAnSvgRefusalsAndReports();
    testPseudoClassStateRematchesItsReach();
    testCountersRunAgainInBuildOrder();
    testEnvironmentParsesPairUp();
    testEnvironmentChangesMatchFresh();
    testSchemeParsesPairUp();
    testSchemeChangeMatchesFresh();
    testSchemeChangeRestylesSvgPaint();
    testEnvironmentChangesTwiceKeepNoFreedRule();
    testSheetChangesMatchFresh();
    testUnchangedSheetsParseNothing();
    testAClassChangeBesideASheetChangeMatchesFresh();
    testSheetTestsCountIntoTheSession();
    testRootReplacementMatchesFresh();
    testRefusalsSayWhy();
    testStyleBytesFollowPatches();
    testCustomPropertiesInInlineStyle();
    testAttributeChangeRematchesItsReach();
    testTableAttributesMatchFresh();
    testStructureInsideAnSvg();
    testPseudoElementsReadingVar();
    testButtonTextIsReplacedInPlace();
    testStructureInsideAButton();
    testReplacementAtTheTableCellCap();
    testACapCrossingReplacementReportsTheRootAlone();
    testAnInlineBoxInALineIsReplacedInPlace();
    testAPositionedDescendantFollowsItsContainingBlock();
    testListItemsAreNumberedAgain();
    testSeedsInOneSession();
    testBlockChildrenLinkAndUnlink();
    testInlineChildrenLinkAndUnlink();
    testInlineEdgesMatchAFreshBuild();
    testOutOfFlowChildrenLinkAndUnlink();
    testChangesInWhatRendersNothing();
    testHiddenRestylesReplaceNothing();
    testHiddenRestylesReachedByAnIdAreSeeded();
    testHiddenRestyleChecksAreLinear();
    testAnUnchangedTableRunKeepsItsAnonymousTable();
    testStructureRefusalsNameTheirCase();
    testABoxChangingRestyleLinksAlone();
    testABoxPositionedAndStaticAgainBesideAnInsertion();
    testBoxChangingRestyleRefusals();
    testARelinkedElementTakesItsSubtree();
    testAPositionalChangeBesideALink();
    testALinkedTableTakesAndGivesBackItsCells();
    testALinkBesideAReplacement();
    testAnEmptyParentsFlipBesideALink();
    testStructureSessionsUnderPositionalSelectors();
    testSiblingReachFollowsTheSelectors();
    testAnUnchangedReachIsNotReported();
    testASessionsEarlierMatchIsMatchedAgainByTheReach();
    testAnEmptyFlipReachesEarlierSiblingsThroughOfS();
    testStyleBudgetIsDeterministic();
    testVarSplicesAreBudgeted();
    testInheritedStringsAreBounded();
    testInheritedUrlsAreSharedAndCharged();
    testRefreshAfterTheLimitEqualsARebuild();
    testTwoContentRulesAtTheCapReplayAsABuild();
    testReplayFollowsBuildOrder();
    testStyleBytesReplayFromZero();
    testPaintOnlyChangeDoesNotReplay();
    testMasterContentCountsAtTheTextCap();
    testMasterContentCountsAtThePseudoCap();
    testPositionParentsAreAskedOncePerSession();
    testReplayWalksAreLinear();
    testFixedTablesHoldNoReplacedText();
    testAnInlineFlexPaintsItsChildrenOnce();
    testAPseudoElementsShadowSaysSo();
    testATransformGoingKeepsPositionedPaint();
    testStructureBesideEmptyMatchesFresh();
    testAnUnchangedPseudoElementKeepsItsIdentity();
    testGeneratedContentFollowsItsPrint();
    testAKeptRestyleKeepsGeneratedContent();
    testVarReadsUnderAChangedRootDeclaration();
    testLogicalBoxPropertiesAndAccentColourKeepTheTree();
    testADataAttributeKeepsTheTree();
    testSelectorOnlyAttributesKeepTheTree();
    testABoxPropertyRestyledToTheSameBoxKeepsTheTree();
    testAChangedPseudoElementLinksAlone();
    testACountedPrintWaitsForTheRun();
    testPositionsFollowGeneratedContent();
    testARemovedElementChargesNoStyleBytes();
    testATableRestyleKeepsItsTree();
    testACornerRadiusKeepsTheTree();
    testADeclarersCustomPropertyKeepsTheTree();
    testABlockContextsRunsRemadeAlone();
    testAMovedChildKeepsItsItems();
    testMoveRefusals();
    testAReorderAtTheGeneratedCapsCutsInABuildsOrder();
    testAPseudoElementRemadeAtTheCapIsReplayed();
    testWhatTheSessionRemovedIsNoSeed();
    testAMatchInPlaceCountsTheChildrenSetAside();
    testAFreshSubtreeMovedInTheCommitIsMatchedAgain();
    testAnOwnerWhoseChildrenChangeMatchesItsGeneratedContent();
    testAReachComparesGeneratedContent();
    testAMatchAtTheSetIsMadeAgainAfterALaterChange();
    testAReachLeavesAFreshSubtreeToItsStyling();
    testARematchedInputMakesItsPartsOnce();
    testAContentRuleCutInAMatchReplays();
    testGrownContentCutAtACapReplays();
    testReorderWalksAreLinear();
    testTableRunWalksAreLinear();
    testAFormattingContextFlipKeepsItsChildren();
    testCellFlipsMakeTheGridOnce();
    testARelinkedInlineLinksAlone();
    testARelinkedInlineFlipsItsParent();
    testTableRowsLinkAndUnlink();
    testATablesRowGroupsAndCaptionsLinkAlone();
    testFlexChildrenLinkAndUnlink();
    testAKeptPseudoElementNeedsNoStyleRoom();
    testReplaceTextBesideStructure();
    if (failures) {
        std::printf("%d failure(s)\n", failures);
        return 1;
    }
    std::printf("ok\n");
    return 0;
}
