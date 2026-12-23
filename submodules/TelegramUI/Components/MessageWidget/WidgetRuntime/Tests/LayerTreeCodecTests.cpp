// The layer-tree codec (M3 of the Enhanced Security extension plan): every item kind, layer kind and value a published
// tree holds crosses the format and comes back the same (TreeEquality.h), and images cross once.
#include <cstdio>
#include <limits>
#include <memory>
#include <string>
#include <utility>
#include <variant>
#include <vector>

#include "Sources/Canvas/CanvasOps.h"
#include "Sources/Render/LayerTreeCodec.h"
#include "Tests/FakeRenderHost.h"
#include "Tests/TreeEquality.h"
#include "Tests/wr_test.h"

using namespace litehtml;
using wr::LayerEntry;
using wr::PaintItem;

namespace {

web_color rgba(int r, int g, int b, int a) {
    return web_color(byte(r), byte(g), byte(b), byte(a));
}

border_radiuses radii(float base) {
    border_radiuses r;
    r.top_left_x = base;
    r.top_left_y = base + 0.5f;
    r.top_right_x = base + 1.25f;
    r.top_right_y = base + 2;
    r.bottom_right_x = base + 3;
    r.bottom_right_y = base + 4.5f;
    r.bottom_left_x = base + 5;
    r.bottom_left_y = base + 6.75f;
    return r;
}

background_layer backgroundLayer() {
    background_layer layer;
    layer.border_box = position(1.5f, 2, 100, 40.25f);
    layer.border_radius = radii(2);
    layer.clip_box = position(3, 4, 90, 30);
    layer.origin_box = position(5, 6, 80, 20);
    layer.attachment = background_attachment_fixed;
    layer.repeat = background_repeat_repeat_y;
    layer.is_root = true;
    return layer;
}

template <typename Gradient>
void fillGradient(Gradient& gradient) {
    background_layer::color_point a(0.0f, rgba(255, 0, 0, 255));
    background_layer::color_point b(0.4f, rgba(0, 255, 0, 128));
    b.hint = 0.25f;
    background_layer::color_point c(1.0f, web_color(true));
    gradient.color_points = {a, b, c};
    gradient.color_space = color_space_oklch;
    gradient.hue_interpolation = hue_interpolation_longer;
}

vector_path path() {
    vector_path p;
    p.ops = {vector_path::move, vector_path::line, vector_path::quad, vector_path::cubic, vector_path::close};
    p.points = {0, 0, 10, 0, 15, 5, 20, 10, 25, 15, 30, 20, 35, 25};
    p.fill = true;
    p.fill_color = rgba(1, 2, 3, 4);
    p.evenodd = true;
    p.stroke = true;
    p.stroke_color = rgba(5, 6, 7, 8);
    p.stroke_width = 2.5f;
    p.line_cap = 1;
    p.line_join = 2;
    p.miter_limit = 7;
    p.dashes = {3, 1.5f};
    p.dash_offset = 0.75f;
    p.fill_gradient.type = 2;
    p.fill_gradient.x1 = 0.1f;
    p.fill_gradient.r = 0.6f;
    p.fill_gradient.stops = {{0.0f, rgba(9, 9, 9, 9)}, {1.0f, rgba(10, 10, 10, 10)}};
    return p;
}

/// calc(3px + 50% + max(1.5em, 2rem) × 2): a sum with one max child.
css_length calcLength() {
    auto* child = new calc_node();
    child->kind = calc_node::max;
    child->terms.em = 1.5;
    child->terms.rem = 2;
    auto* root = new calc_node();
    root->kind = calc_node::sum;
    root->terms.px = 3;
    root->terms.percent = 50;
    root->children.emplace_back(2.0, calc_ref(child));
    root->nodes = 2;
    css_length length;
    length.set_calc(calc_ref(root));
    return length;
}

/// Eight consecutive filter kinds from `first` (a list holds at most eight): filters(0) and filters(2) cover all ten.
filter_vector filters(int first) {
    filter_vector steps;
    for (int kind = first; kind < first + 8; kind++) {
        filter_function step;
        step.kind = filter_function::kind_t(kind);
        step.amount = 0.5f + float(kind);
        step.x = css_length(2, css_units_px);
        step.y = css_length(3, css_units_em);
        step.radius = kind == filter_function::drop_shadow ? calcLength() : css_length(4, css_units_percentage);
        step.color = rgba(kind, 2, 3, 200);
        steps.push_back(std::move(step));
    }
    return steps;
}

font_description description() {
    font_description d;
    d.family = "sans-serif";
    d.size = 15.5f;
    d.style = font_style_italic;
    d.weight = 650;
    d.decoration_line = 5;
    d.decoration_thickness = calcLength();
    d.decoration_style = text_decoration_style_wavy;
    d.decoration_color = rgba(1, 1, 1, 1);
    d.emphasis_style = "filled dot";
    d.emphasis_color = rgba(2, 2, 2, 2);
    d.emphasis_position = 3;
    d.letter_spacing = 0.25f;
    d.smoothing = 1;
    d.shadow_x = 1;
    d.shadow_y = 2;
    d.shadow_blur = 3;
    d.shadow_color = rgba(3, 3, 3, 3);
    d.extra_shadows.push_back({4, 5, 6, rgba(4, 4, 4, 4)});
    d.extra_shadows.push_back({-1, -2, 0, web_color(true)});
    d.tabular_nums = true;
    return d;
}

PaintItem item(PaintItem::Kind kind, decltype(PaintItem::payload) payload, position bounds = position(1, 2, 3, 4)) {
    PaintItem result;
    result.kind = kind;
    result.bounds = bounds;
    result.payload = std::move(payload);
    return result;
}

std::shared_ptr<const wr::LayerTree> treeOf(std::vector<LayerEntry> entries, web_color canvas = rgba(250, 250, 250, 255)) {
    wr::Layer root;
    root.kind = wr::Layer::Kind::Root;
    root.box = position(0, 0, 360, 200);
    root.entries = std::move(entries);
    return std::make_shared<const wr::LayerTree>(360.0, 200.0, std::move(root), canvas);
}

std::vector<LayerEntry> one(PaintItem paint) {
    std::vector<LayerEntry> entries;
    entries.emplace_back(std::move(paint));
    return entries;
}

/// An encoder on the extension's host and a decoder on the app's.
struct Pipe {
    wr_test::FakeRenderHost extensionHost;
    wr_test::FakeRenderHost appHost;
    wr::TreeEncoder encoder{extensionHost};
    wr::TreeDecoder decoder{appHost};

    std::vector<uint8_t> encode(std::shared_ptr<const wr::LayerTree> tree, const wr::PublishInfo& info = {}) {
        auto encoded = encoder.encode(std::move(tree), info);
        if (auto* failure = std::get_if<wr::EncodeFailure>(&encoded)) {
            std::printf("  encode failed: %s\n", failure->limit.c_str());
            return {};
        }
        return std::get<std::vector<uint8_t>>(encoded);
    }

    std::optional<wr::DecodedPublish> decode(const std::vector<uint8_t>& bytes) {
        auto decoded = decoder.decode(bytes.data(), bytes.size());
        if (auto* error = std::get_if<wr::DecodeError>(&decoded)) {
            std::printf("  decode failed at %zu: %s\n", error->offset, error->what.c_str());
            return std::nullopt;
        }
        return std::get<wr::DecodedPublish>(std::move(decoded));
    }

    /// Whether `tree` crosses and comes back the same.
    bool roundTrips(const std::shared_ptr<const wr::LayerTree>& tree, const wr::PublishInfo& info = {}) {
        const auto bytes = encode(tree, info);
        if (bytes.empty()) {
            return false;
        }
        const auto decoded = decode(bytes);
        if (!decoded || !decoded->tree) {
            return false;
        }
        std::string where;
        if (!wr_test::sameTree(*tree, extensionHost, *decoded->tree, appHost, &where)) {
            std::printf("  differs: %s\n", where.c_str());
            return false;
        }
        return true;
    }

    wr::DecodedImage image(int width, int height, uint8_t seed) {
        std::vector<uint8_t> png = {0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n', 0, 0, 0, 13, 'I', 'H', 'D', 'R',
                                    0, 0, uint8_t(width >> 8), uint8_t(width), 0, 0, uint8_t(height >> 8), uint8_t(height), seed};
        return *extensionHost.decodeImage("image/png", png);
    }

    PaintItem text(const std::string& utf8) {
        auto d = std::make_shared<const font_description>(description());
        font_metrics metrics;
        wr::TextItem text;
        text.text = utf8;
        text.font = extensionHost.createFont(*d, metrics);
        text.description = d;
        text.shaped = extensionHost.shape(*text.font, utf8);
        text.color = rgba(20, 30, 40, 255);
        text.pos = position(10, 20, 100, 18);
        return item(PaintItem::Kind::Text, std::move(text));
    }
};

PaintItem imageItem(const wr::DecodedImage& decoded) {
    wr::ImageItem image;
    image.layer = backgroundLayer();
    image.image = decoded;
    return item(PaintItem::Kind::Image, std::move(image));
}

} // namespace

// ---- Every item kind. ----

WR_TEST(textCarriesItsFontDescriptionAndGlyphs) {
    Pipe pipe;
    CHECK(pipe.roundTrips(treeOf(one(pipe.text("Héllo, мир")))));
}

WR_TEST(aListMarkerRoundTrips) {
    Pipe pipe;
    wr::ListMarkerItem marker;
    marker.marker.marker_type = list_style_type_lower_roman;
    marker.marker.color = rgba(9, 8, 7, 6);
    marker.marker.pos = position(1, 2, 8, 8);
    marker.marker.index = 7;
    marker.marker.baseurl = nullptr;
    marker.marker.font = 0;
    font_metrics metrics;
    marker.font = pipe.extensionHost.createFont(description(), metrics);
    marker.image = pipe.image(4, 3, 1);
    CHECK(pipe.roundTrips(treeOf(one(item(PaintItem::Kind::ListMarker, std::move(marker))))));
}

WR_TEST(anImageRoundTrips) {
    Pipe pipe;
    CHECK(pipe.roundTrips(treeOf(one(imageItem(pipe.image(5, 7, 2))))));
}

WR_TEST(aSolidFillRoundTrips) {
    Pipe pipe;
    wr::FillItem fill;
    fill.layer = backgroundLayer();
    fill.color = rgba(1, 2, 3, 4);
    CHECK(pipe.roundTrips(treeOf(one(item(PaintItem::Kind::SolidFill, std::move(fill))))));
}

WR_TEST(aLinearGradientRoundTrips) {
    Pipe pipe;
    wr::LinearGradientItem gradient;
    gradient.layer = backgroundLayer();
    fillGradient(gradient.gradient);
    gradient.gradient.start = pointF(1, 2);
    gradient.gradient.end = pointF(30, 40);
    CHECK(pipe.roundTrips(treeOf(one(item(PaintItem::Kind::LinearGradient, std::move(gradient))))));
}

WR_TEST(aRadialGradientRoundTrips) {
    Pipe pipe;
    wr::RadialGradientItem gradient;
    gradient.layer = backgroundLayer();
    fillGradient(gradient.gradient);
    gradient.gradient.position = pointF(5, 6);
    gradient.gradient.radius = pointF(7, 8);
    CHECK(pipe.roundTrips(treeOf(one(item(PaintItem::Kind::RadialGradient, std::move(gradient))))));
}

WR_TEST(aConicGradientRoundTrips) {
    Pipe pipe;
    wr::ConicGradientItem gradient;
    gradient.layer = backgroundLayer();
    fillGradient(gradient.gradient);
    gradient.gradient.position = pointF(9, 10);
    gradient.gradient.angle = 45.5f;
    gradient.gradient.radius = 33;
    CHECK(pipe.roundTrips(treeOf(one(item(PaintItem::Kind::ConicGradient, std::move(gradient))))));
}

WR_TEST(bordersRoundTrip) {
    Pipe pipe;
    wr::BordersItem borders;
    borders.borders.left = border();
    borders.borders.left.width = 1;
    borders.borders.left.style = border_style_dashed;
    borders.borders.left.color = rgba(1, 0, 0, 255);
    borders.borders.top.width = 2;
    borders.borders.top.style = border_style_double;
    borders.borders.right.width = 3.5f;
    borders.borders.right.style = border_style_outset;
    borders.borders.bottom.width = 0.5f;
    borders.borders.bottom.style = border_style_groove;
    borders.borders.bottom.color = web_color(true);
    borders.borders.radius = radii(1);
    borders.drawPos = position(1, 1, 50, 50);
    borders.root = true;
    CHECK(pipe.roundTrips(treeOf(one(item(PaintItem::Kind::Borders, std::move(borders))))));
}

WR_TEST(boxShadowsRoundTrip) {
    Pipe pipe;
    std::vector<LayerEntry> entries;
    for (bool inset : {false, true}) {
        wr::BoxShadowItem shadow;
        shadow.box = position(4, 5, 60, 30);
        shadow.radius = radii(3);
        shadow.shadow.x = 1.5f;
        shadow.shadow.y = -2;
        shadow.shadow.blur = 6;
        shadow.shadow.spread = 2;
        shadow.shadow.color = rgba(0, 0, 0, 90);
        shadow.shadow.inset = inset;
        shadow.shadow.generated = !inset;
        entries.emplace_back(item(PaintItem::Kind::BoxShadow, std::move(shadow)));
    }
    CHECK(pipe.roundTrips(treeOf(std::move(entries))));
}

WR_TEST(aPathRoundTrips) {
    Pipe pipe;
    CHECK(pipe.roundTrips(treeOf(one(item(PaintItem::Kind::Path, wr::PathItem{path()})))));
}

WR_TEST(aBackdropRoundTrips) {
    Pipe pipe;
    wr::BackdropItem backdrop;
    backdrop.steps = filters(2);
    backdrop.bounds = position(0, 0, 100, 100);
    backdrop.box = position(10, 10, 80, 80);
    backdrop.radius = radii(4);
    CHECK(pipe.roundTrips(treeOf(one(item(PaintItem::Kind::Backdrop, std::move(backdrop))))));
}

WR_TEST(clipsRoundTrip) {
    Pipe pipe;
    std::vector<LayerEntry> entries;
    entries.emplace_back(item(PaintItem::Kind::SetClip, wr::ClipItem{position(1, 2, 30, 40), radii(5)}));
    entries.emplace_back(item(PaintItem::Kind::SetClipPath, wr::ClipPathItem{path()}));
    entries.emplace_back(item(PaintItem::Kind::DelClip, std::monostate(), position()));
    entries.emplace_back(item(PaintItem::Kind::SuspendClips, std::monostate(), position()));
    entries.emplace_back(item(PaintItem::Kind::ResumeClips, std::monostate(), position()));
    entries.emplace_back(item(PaintItem::Kind::DelClip, std::monostate(), position()));
    CHECK(pipe.roundTrips(treeOf(std::move(entries))));
}

// ---- Every layer kind, nested. ----

WR_TEST(everyLayerKindRoundTrips) {
    Pipe pipe;
    auto isolated = std::make_unique<wr::Layer>();
    isolated->kind = wr::Layer::Kind::Isolated;
    isolated->box = position(3, 3, 30, 30);
    isolated->entries.emplace_back(pipe.text("deep"));
    auto filter = std::make_unique<wr::Layer>();
    filter->kind = wr::Layer::Kind::Filter;
    filter->filter = filters(0);
    filter->box = position(2, 2, 40, 40);
    filter->entries.emplace_back(std::move(isolated));
    auto group = std::make_unique<wr::Layer>();
    group->kind = wr::Layer::Kind::Group;
    group->group.opacity = 0.5f;
    group->group.matrix = transform_matrix{0.5f, 0.25f, -0.25f, 2, 10, -5};
    group->group.backface_hidden = true;
    group->group.bounds = position(0, 0, 50, 50);
    group->group.exact_bounds = true;
    group->entries.emplace_back(item(PaintItem::Kind::SetClip, wr::ClipItem{position(0, 0, 10, 10), radii(0)}));
    group->entries.emplace_back(std::move(filter));
    group->entries.emplace_back(item(PaintItem::Kind::DelClip, std::monostate(), position()));
    std::vector<LayerEntry> entries;
    entries.emplace_back(std::move(group));
    CHECK(pipe.roundTrips(treeOf(std::move(entries), web_color(true))));
}

WR_TEST(calcLengthsRoundTrip) {
    Pipe pipe;
    wr::BackdropItem backdrop;
    backdrop.steps = filters(2);   // the drop shadow's radius is a calc()
    std::vector<LayerEntry> entries;
    entries.emplace_back(item(PaintItem::Kind::Backdrop, std::move(backdrop)));
    entries.emplace_back(pipe.text("calc"));   // the decoration thickness is a calc()
    CHECK(pipe.roundTrips(treeOf(std::move(entries))));
}

/// An unbounded box: a fixture's opacity-0 group has bounds (-inf, -2, inf, 329.4).
WR_TEST(unboundedRectsRoundTrip) {
    Pipe pipe;
    auto group = std::make_unique<wr::Layer>();
    group->kind = wr::Layer::Kind::Group;
    group->group.opacity = 0;
    group->group.bounds = position(-std::numeric_limits<float>::infinity(), -2, std::numeric_limits<float>::infinity(), 329.4f);
    group->group.exact_bounds = true;
    group->entries.emplace_back(item(PaintItem::Kind::SetClip, wr::ClipItem{position(0, 0, std::numeric_limits<float>::infinity(), 10), radii(0)}));
    group->entries.emplace_back(item(PaintItem::Kind::DelClip, std::monostate(), position()));
    std::vector<LayerEntry> entries;
    entries.emplace_back(std::move(group));
    CHECK(pipe.roundTrips(treeOf(std::move(entries))));
}

// ---- The publish around the tree. ----

WR_TEST(anUnchangedTreeIsAFlag) {
    Pipe pipe;
    CHECK(pipe.roundTrips(treeOf(one(pipe.text("first")))));
    wr::PublishInfo info;
    info.contentWidth = 360;
    info.contentHeight = 210.5;
    info.drawsEffects = true;
    const auto bytes = pipe.encode(nullptr, info);
    CHECK(!bytes.empty());
    const auto decoded = pipe.decode(bytes);
    CHECK(decoded.has_value());
    CHECK(decoded && !decoded->tree);
    CHECK(decoded && decoded->info.contentHeight == 210.5 && decoded->info.drawsEffects);
}

WR_TEST(changedRectsAndContentSizeRoundTrip) {
    Pipe pipe;
    wr::PublishInfo info;
    info.contentWidth = 300.25;
    info.contentHeight = 120;
    info.changedRects = std::vector<position>{position(0, 0, 10, 10), position(5.5f, 6, 7, 8)};
    const auto bytes = pipe.encode(treeOf(one(pipe.text("rects"))), info);
    const auto decoded = pipe.decode(bytes);
    CHECK(decoded && decoded->info.contentWidth == 300.25 && decoded->info.contentHeight == 120 && !decoded->info.drawsEffects);
    CHECK(decoded && decoded->info.changedRects && decoded->info.changedRects->size() == 2 && float((*decoded->info.changedRects)[1].x) == 5.5f);
    const auto again = pipe.decode(pipe.encode(nullptr, wr::PublishInfo{}));
    CHECK(again && !again->info.changedRects);
}

// ---- The image set: a blob crosses once while trees keep referring to it. ----

WR_TEST(anImageCrossesOnce) {
    Pipe pipe;
    const auto image = pipe.image(64, 64, 3);
    const auto first = pipe.encode(treeOf(one(imageItem(image))));
    CHECK(first.size() > 64 * 64 * 4);
    CHECK(pipe.decode(first).has_value());
    const auto second = pipe.encode(treeOf(one(imageItem(image))));
    CHECK(!second.empty() && second.size() < 64 * 64 * 4);
    const auto decoded = pipe.decode(second);
    CHECK(decoded && decoded->tree);
    std::string where;
    CHECK(decoded && wr_test::sameTree(*treeOf(one(imageItem(image))), pipe.extensionHost, *decoded->tree, pipe.appHost, &where));
}

WR_TEST(aDroppedImageIsSentAgain) {
    Pipe pipe;
    const auto image = pipe.image(32, 32, 4);
    CHECK(pipe.roundTrips(treeOf(one(imageItem(image)))));
    CHECK(pipe.roundTrips(treeOf(one(pipe.text("no image")))));
    const auto bytes = pipe.encode(treeOf(one(imageItem(image))));
    CHECK(bytes.size() > 32 * 32 * 4);
    const auto decoded = pipe.decode(bytes);
    CHECK(decoded && decoded->tree);
}

WR_TEST(anUnchangedTreeKeepsItsImages) {
    Pipe pipe;
    const auto image = pipe.image(16, 16, 5);
    CHECK(pipe.roundTrips(treeOf(one(imageItem(image)))));
    CHECK(pipe.decode(pipe.encode(nullptr, wr::PublishInfo{})).has_value());
    const auto bytes = pipe.encode(treeOf(one(imageItem(image))));
    CHECK(!bytes.empty() && bytes.size() < 16 * 16 * 4);
    CHECK(pipe.decode(bytes).has_value());
}

WR_TEST(aCanvasRepaintSendsItsNewSnapshot) {
    Pipe pipe;
    auto canvas = pipe.extensionHost.createCanvas(20, 10);
    const wr::DecodedImage before{canvas->snapshot(), 20, 10};
    CHECK(pipe.roundTrips(treeOf(one(imageItem(before)))));
    wr::canvas::CanvasOp reset;
    reset.kind = wr::canvas::CanvasOp::Kind::Reset;
    canvas->run(std::span<const wr::canvas::CanvasOp>(&reset, 1));
    const wr::DecodedImage after{canvas->snapshot(), 20, 10};
    CHECK(after.image != before.image);
    const auto bytes = pipe.encode(treeOf(one(imageItem(after))));
    CHECK(bytes.size() > 20 * 10 * 4);
    CHECK(pipe.decode(bytes).has_value());
}
