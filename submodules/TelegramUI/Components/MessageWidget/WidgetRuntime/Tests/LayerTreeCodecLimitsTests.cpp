// The layer-tree decoder's limits and refusals (M3, Task 2): every CodecLimits value passes at the limit and is refused
// one past it, by the encoder (EncodeFailure) and by the decoder (DecodeError) alike; and hostile bytes (truncated,
// non-finite, unknown tags, bad UTF-8, long varints, trailing bytes, images out of step) are refused whole.
#include <cmath>
#include <cstdio>
#include <cstring>
#include <functional>
#include <limits>
#include <memory>
#include <string>
#include <utility>
#include <variant>
#include <vector>

#include "Sources/Host/CSSPolicy.h"
#include "Sources/Render/LayerTreeCodec.h"
#include "Tests/FakeRenderHost.h"
#include "Tests/TreeEquality.h"
#include "Tests/wr_test.h"

using namespace litehtml;
using wr::LayerEntry;
using wr::PaintItem;

namespace {

PaintItem item(PaintItem::Kind kind, decltype(PaintItem::payload) payload) {
    PaintItem result;
    result.kind = kind;
    result.bounds = position(1, 2, 3, 4);
    result.payload = std::move(payload);
    return result;
}

PaintItem fill(float x = 1) {
    wr::FillItem f;
    f.layer.clip_box = position(x, 0, 10, 10);
    f.color = web_color(1, 2, 3, 255);
    return item(PaintItem::Kind::SolidFill, std::move(f));
}

std::shared_ptr<const wr::LayerTree> treeOf(std::vector<LayerEntry> entries, double width = 360, double height = 200) {
    wr::Layer root;
    root.kind = wr::Layer::Kind::Root;
    root.box = position(0, 0, 360, 200);
    root.entries = std::move(entries);
    return std::make_shared<const wr::LayerTree>(width, height, std::move(root), web_color(255, 255, 255, 255));
}

std::vector<LayerEntry> entriesOf(std::vector<PaintItem> items) {
    std::vector<LayerEntry> entries;
    for (auto& i : items) {
        entries.emplace_back(std::move(i));
    }
    return entries;
}

std::string encodeFailure(const std::variant<std::vector<uint8_t>, wr::EncodeFailure>& encoded) {
    const auto* failure = std::get_if<wr::EncodeFailure>(&encoded);
    return failure ? failure->limit : std::string();
}

std::string decodeError(const std::variant<wr::DecodedPublish, wr::DecodeError>& decoded) {
    const auto* error = std::get_if<wr::DecodeError>(&decoded);
    return error ? error->what : std::string();
}

/// The hosts every tree of a test is made on.
struct Hosts {
    wr_test::FakeRenderHost extension;
    wr_test::FakeRenderHost app;

    wr::DecodedImage image(int width, int height, uint8_t seed = 1) {
        std::vector<uint8_t> png = {0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n', 0, 0, 0, 13, 'I', 'H', 'D', 'R',
                                    0, 0, uint8_t(width >> 8), uint8_t(width), 0, 0, uint8_t(height >> 8), uint8_t(height), seed};
        return *extension.decodeImage("image/png", png);
    }

    PaintItem text(const std::string& utf8, std::shared_ptr<const font_description> description, size_t glyphs = 1) {
        font_metrics metrics;
        wr::TextItem t;
        t.text = utf8;
        t.font = extension.createFont(*description, metrics);
        t.description = std::move(description);
        t.shaped.glyphs.assign(glyphs, 7);
        t.shaped.advances.assign(glyphs, 1.5f);
        t.color = web_color(0, 0, 0, 255);
        t.pos = position(0, 0, 10, 10);
        return item(PaintItem::Kind::Text, std::move(t));
    }
};

std::shared_ptr<const font_description> fontOf(std::function<void(font_description&)> edit = nullptr) {
    font_description d;
    d.family = "sans-serif";
    d.size = 16;
    d.weight = 400;
    if (edit) {
        edit(d);
    }
    return std::make_shared<const font_description>(std::move(d));
}

PaintItem imageItem(const wr::DecodedImage& image) {
    wr::ImageItem i;
    i.image = image;
    return item(PaintItem::Kind::Image, std::move(i));
}

/// One limit: `make(hosts, past)` builds the tree (and the publish) at the limit, or one past it. At the limit the
/// tight encoder sends it and the tight decoder takes it; past it the tight encoder refuses with `name`, and the tight
/// decoder refuses what the standard encoder sent, with `name` too.
using Make = std::function<std::pair<std::shared_ptr<const wr::LayerTree>, wr::PublishInfo>(Hosts&, bool past)>;

bool checkLimit(const char* name, const wr::CodecLimits& tight, const Make& make) {
    bool ok = true;
    {
        Hosts hosts;
        auto [tree, info] = make(hosts, false);
        wr::TreeEncoder encoder(hosts.extension, tight);
        wr::TreeDecoder decoder(hosts.app, tight);
        auto encoded = encoder.encode(tree, info);
        if (!encodeFailure(encoded).empty()) {
            std::printf("  %s: at the limit, encode failed: %s\n", name, encodeFailure(encoded).c_str());
            return false;
        }
        const auto& bytes = std::get<std::vector<uint8_t>>(encoded);
        const auto decoded = decoder.decode(bytes.data(), bytes.size());
        if (!decodeError(decoded).empty()) {
            std::printf("  %s: at the limit, decode failed: %s\n", name, decodeError(decoded).c_str());
            ok = false;
        }
    }
    {
        Hosts hosts;
        auto [tree, info] = make(hosts, true);
        wr::TreeEncoder tightEncoder(hosts.extension, tight);
        const std::string failure = encodeFailure(tightEncoder.encode(tree, info));
        if (failure != name) {
            std::printf("  %s: past the limit, the encoder said \"%s\"\n", name, failure.c_str());
            ok = false;
        }
        wr::TreeEncoder encoder(hosts.extension);
        auto encoded = encoder.encode(tree, info);
        if (!encodeFailure(encoded).empty()) {
            std::printf("  %s: the standard encoder failed: %s\n", name, encodeFailure(encoded).c_str());
            return false;
        }
        const auto& bytes = std::get<std::vector<uint8_t>>(encoded);
        wr::TreeDecoder decoder(hosts.app, tight);
        const std::string error = decodeError(decoder.decode(bytes.data(), bytes.size()));
        if (error != name) {
            std::printf("  %s: past the limit, the decoder said \"%s\"\n", name, error.c_str());
            ok = false;
        }
    }
    return ok;
}

std::pair<std::shared_ptr<const wr::LayerTree>, wr::PublishInfo> withInfo(std::shared_ptr<const wr::LayerTree> tree) {
    return {std::move(tree), wr::PublishInfo{}};
}

/// A message with a bit of everything, for the byte-level refusals.
std::vector<uint8_t> sampleMessage(Hosts& hosts, wr::TreeEncoder& encoder) {
    std::vector<LayerEntry> entries;
    entries.emplace_back(hosts.text("Sentinel", fontOf()));
    entries.emplace_back(imageItem(hosts.image(4, 4)));
    wr::PathItem path;
    path.path.ops = {vector_path::move, vector_path::cubic, vector_path::close};
    path.path.points = {0, 0, 1, 2, 3, 4, 5, 6};
    entries.emplace_back(item(PaintItem::Kind::Path, std::move(path)));
    auto group = std::make_unique<wr::Layer>();
    group->kind = wr::Layer::Kind::Group;
    group->entries.emplace_back(fill());
    entries.emplace_back(std::move(group));
    wr::PublishInfo info;
    info.changedRects = std::vector<position>{position(0, 0, 5, 5)};
    return std::get<std::vector<uint8_t>>(encoder.encode(treeOf(std::move(entries)), info));
}

/// The offset of `needle`'s bytes in `bytes` (its first occurrence).
size_t find(const std::vector<uint8_t>& bytes, const void* needle, size_t length) {
    for (size_t i = 0; i + length <= bytes.size(); i++) {
        if (std::memcmp(bytes.data() + i, needle, length) == 0) {
            return i;
        }
    }
    return std::string::npos;
}

size_t findFloat(const std::vector<uint8_t>& bytes, float value) {
    return find(bytes, &value, 4);
}

void putFloat(std::vector<uint8_t>& bytes, size_t at, float value) {
    std::memcpy(bytes.data() + at, &value, 4);
}

std::string decodeWithAFreshDecoder(const std::vector<uint8_t>& bytes) {
    wr_test::FakeRenderHost host;
    wr::TreeDecoder decoder(host);
    return decodeError(decoder.decode(bytes.data(), bytes.size()));
}

// The fixed offsets of a tree message without changed rects whose root's first entry is an item (LayerTreeCodec.h's
// format): the magic and version (6), the flags (1), the content size (16), the tree's size (16) and canvas (5), the blob
// count (1) and the font count (1), then the root layer's kind (1), group (46), filter count (1), box (16), entry count.
constexpr size_t kBlobCountAt = 4 + 2 + 1 + 16 + 16 + 5;
constexpr size_t kRootKindAt = kBlobCountAt + 1 + 1;
constexpr size_t kRootEntryCountAt = kRootKindAt + 1 + 46 + 1 + 16;
constexpr size_t kFirstEntryTagAt = kRootEntryCountAt + 1;

} // namespace

// ---- The standard values. ----

WR_TEST(theStandardLimitsAreThePlannedValues) {
    const auto& l = wr::CodecLimits::standard;
    CHECK_EQ(l.structureBytes, size_t(4) << 20);
    CHECK_EQ(l.pixelBytes, size_t(112) << 20);
    CHECK_EQ(l.heldPixelBytes, size_t(112) << 20);
    CHECK_EQ(l.entries, 65536u);
    CHECK_EQ(l.depth, 1024u);
    CHECK_EQ(l.glyphs, 262144u);
    CHECK_EQ(l.textBytes, 196608u);
    CHECK_EQ(l.familyBytes, 256u);
    CHECK(l.fontSize == 4096.0f);
    CHECK_EQ(l.shadows, 8u);
    CHECK_EQ(l.functions, 8u);
    CHECK_EQ(l.stops, 16384u);
    CHECK_EQ(l.pathOps, 65536u);
    CHECK_EQ(l.imageSide, 4096u);
    CHECK_EQ(l.imagePixels, 16u << 20);
    CHECK_EQ(l.heldImages, 256u);
    CHECK_EQ(l.calcNodes, uint32_t(calc_node::max_nodes));
    CHECK_EQ(l.calcDepth, 16u);
    CHECK_EQ(l.changedRects, 4096u);
    CHECK_EQ(l.openClips, 256u);
    CHECK_EQ(l.filters, 32u);
    CHECK_EQ(l.blurredShadows, 256u);
    CHECK_EQ(l.backdrops, 4u);
    CHECK_EQ(l.isolatedDepth, 4u);
    CHECK(l.calcMagnitude == 1e7);
}

// ---- One test per limit. ----

WR_TEST(theEntryLimit) {
    wr::CodecLimits tight;
    tight.entries = 4;
    CHECK(checkLimit("entries", tight, [](Hosts&, bool past) {
        std::vector<PaintItem> items;
        for (int k = 0; k < (past ? 5 : 4); k++) {
            items.push_back(fill(float(k)));
        }
        return withInfo(treeOf(entriesOf(std::move(items))));
    }));
}

/// Isolated layers nested: an <svg> is a leaf, so a tree nests them one deep; the painter makes an offscreen for each.
WR_TEST(theIsolatedDepthLimit) {
    wr::CodecLimits tight;
    tight.isolatedDepth = 2;
    CHECK(checkLimit("isolated depth", tight, [](Hosts&, bool past) {
        wr::Layer root;
        root.kind = wr::Layer::Kind::Root;
        root.box = position(0, 0, 360, 200);
        // A Group between them: the count is of Isolated layers on the path, not of consecutive ones.
        auto outer = std::make_unique<wr::Layer>();
        outer->kind = wr::Layer::Kind::Isolated;
        outer->box = position(0, 0, 10, 10);
        auto group = std::make_unique<wr::Layer>();
        group->kind = wr::Layer::Kind::Group;
        group->group.bounds = position(0, 0, 10, 10);
        auto inner = std::make_unique<wr::Layer>();
        inner->kind = wr::Layer::Kind::Isolated;
        inner->box = position(0, 0, 10, 10);
        inner->entries.emplace_back(fill());
        if (past) {
            auto third = std::make_unique<wr::Layer>();
            third->kind = wr::Layer::Kind::Isolated;
            third->box = position(0, 0, 10, 10);
            third->entries.emplace_back(fill());
            inner->entries.emplace_back(std::move(third));
        }
        group->entries.emplace_back(std::move(inner));
        outer->entries.emplace_back(std::move(group));
        root.entries.emplace_back(std::move(outer));
        // Siblings do not add up.
        auto sibling = std::make_unique<wr::Layer>();
        sibling->kind = wr::Layer::Kind::Isolated;
        sibling->box = position(0, 0, 10, 10);
        root.entries.emplace_back(std::move(sibling));
        return withInfo(std::make_shared<const wr::LayerTree>(360, 200, std::move(root), web_color(255, 255, 255, 255)));
    }));
}

WR_TEST(theDepthLimit) {
    wr::CodecLimits tight;
    tight.depth = 3;
    CHECK(checkLimit("depth", tight, [](Hosts&, bool past) {
        // The root, then a chain of Isolated layers: two fit under a depth of 3, three do not.
        std::unique_ptr<wr::Layer> chain;
        for (int k = 0; k < (past ? 3 : 2); k++) {
            auto layer = std::make_unique<wr::Layer>();
            layer->kind = wr::Layer::Kind::Isolated;
            if (chain) {
                layer->entries.emplace_back(std::move(chain));
            } else {
                layer->entries.emplace_back(fill());
            }
            chain = std::move(layer);
        }
        std::vector<LayerEntry> entries;
        entries.emplace_back(std::move(chain));
        return withInfo(treeOf(std::move(entries)));
    }));
}

WR_TEST(theGlyphLimit) {
    wr::CodecLimits tight;
    tight.glyphs = 10;
    CHECK(checkLimit("glyphs", tight, [](Hosts& hosts, bool past) {
        return withInfo(treeOf(entriesOf({hosts.text("glyphs", fontOf(), past ? 11 : 10)})));
    }));
}

WR_TEST(theTextLimit) {
    wr::CodecLimits tight;
    tight.textBytes = 8;
    CHECK(checkLimit("text bytes", tight, [](Hosts& hosts, bool past) {
        return withInfo(treeOf(entriesOf({hosts.text(past ? "123456789" : "12345678", fontOf())})));
    }));
}

WR_TEST(theFamilyLimit) {
    wr::CodecLimits tight;
    tight.familyBytes = 10;
    CHECK(checkLimit("family bytes", tight, [](Hosts& hosts, bool past) {
        return withInfo(treeOf(entriesOf({hosts.text("f", fontOf([past](font_description& d) { d.family = past ? "sans-serif," : "sans-serif"; }))})));
    }));
}

WR_TEST(theFontSizeLimit) {
    wr::CodecLimits tight;
    tight.fontSize = 100;
    CHECK(checkLimit("font size", tight, [](Hosts& hosts, bool past) {
        return withInfo(treeOf(entriesOf({hosts.text("s", fontOf([past](font_description& d) { d.size = past ? 100.5f : 100.0f; }))})));
    }));
}

WR_TEST(theFontTableLimit) {
    wr::CodecLimits tight;
    tight.fonts = 2;
    CHECK(checkLimit("fonts", tight, [](Hosts& hosts, bool past) {
        std::vector<PaintItem> items;
        for (int k = 0; k < (past ? 3 : 2); k++) {
            items.push_back(hosts.text("t", fontOf([k](font_description& d) { d.size = 10.0f + float(k); })));
        }
        return withInfo(treeOf(entriesOf(std::move(items))));
    }));
}

WR_TEST(theShadowLimit) {
    wr::CodecLimits tight;
    tight.shadows = 2;
    CHECK(checkLimit("shadows", tight, [](Hosts& hosts, bool past) {
        return withInfo(treeOf(entriesOf({hosts.text("s", fontOf([past](font_description& d) {
            d.extra_shadows.assign(past ? 3 : 2, font_description::text_shadow{1, 1, 1, web_color(0, 0, 0, 255)});
        }))})));
    }));
}

WR_TEST(theFilterFunctionLimit) {
    wr::CodecLimits tight;
    tight.functions = 2;
    CHECK(checkLimit("filter functions", tight, [](Hosts&, bool past) {
        auto filter = std::make_unique<wr::Layer>();
        filter->kind = wr::Layer::Kind::Filter;
        filter->filter.resize(past ? 3 : 2);
        filter->entries.emplace_back(fill());
        std::vector<LayerEntry> entries;
        entries.emplace_back(std::move(filter));
        return withInfo(treeOf(std::move(entries)));
    }));
}

WR_TEST(theGradientStopLimit) {
    wr::CodecLimits tight;
    tight.stops = 3;
    CHECK(checkLimit("gradient stops", tight, [](Hosts&, bool past) {
        wr::LinearGradientItem g;
        for (int k = 0; k < (past ? 4 : 3); k++) {
            g.gradient.color_points.emplace_back(float(k) / 4, web_color(0, 0, 0, 255));
        }
        return withInfo(treeOf(entriesOf({item(PaintItem::Kind::LinearGradient, std::move(g))})));
    }));
}

WR_TEST(thePathOpLimit) {
    wr::CodecLimits tight;
    tight.pathOps = 3;
    CHECK(checkLimit("path ops", tight, [](Hosts&, bool past) {
        wr::PathItem p;
        p.path.ops.assign(past ? 4 : 3, vector_path::line);
        p.path.points.assign((past ? 4 : 3) * 2, 1.0f);
        return withInfo(treeOf(entriesOf({item(PaintItem::Kind::Path, std::move(p))})));
    }));
}

WR_TEST(theDashLimit) {
    wr::CodecLimits tight;
    tight.dashes = 2;
    CHECK(checkLimit("dashes", tight, [](Hosts&, bool past) {
        wr::PathItem p;
        p.path.dashes.assign(past ? 3 : 2, 1.0f);
        return withInfo(treeOf(entriesOf({item(PaintItem::Kind::Path, std::move(p))})));
    }));
}

WR_TEST(theImageSideLimit) {
    wr::CodecLimits tight;
    tight.imageSide = 8;
    CHECK(checkLimit("an image's size", tight, [](Hosts& hosts, bool past) {
        return withInfo(treeOf(entriesOf({imageItem(hosts.image(past ? 9 : 8, 8))})));
    }));
}

WR_TEST(theImagePixelLimit) {
    wr::CodecLimits tight;
    tight.imagePixels = 60;
    CHECK(checkLimit("an image's size", tight, [](Hosts& hosts, bool past) {
        return withInfo(treeOf(entriesOf({imageItem(past ? hosts.image(7, 9) : hosts.image(6, 10))})));
    }));
}

WR_TEST(theHeldImageLimit) {
    wr::CodecLimits tight;
    tight.heldImages = 2;
    CHECK(checkLimit("images held", tight, [](Hosts& hosts, bool past) {
        std::vector<PaintItem> items;
        for (int k = 0; k < (past ? 3 : 2); k++) {
            items.push_back(imageItem(hosts.image(2, 2, uint8_t(k))));
        }
        return withInfo(treeOf(entriesOf(std::move(items))));
    }));
}

WR_TEST(thePixelByteLimit) {
    wr::CodecLimits tight;
    tight.pixelBytes = 100;
    CHECK(checkLimit("pixel bytes", tight, [](Hosts& hosts, bool past) {
        return withInfo(treeOf(entriesOf({imageItem(hosts.image(past ? 6 : 5, 5))})));
    }));
}

namespace {

std::shared_ptr<const wr::LayerTree> imagesTree(std::vector<wr::DecodedImage> images) {
    std::vector<PaintItem> items;
    for (const auto& image : images) {
        items.push_back(imageItem(image));
    }
    return treeOf(entriesOf(std::move(items)));
}

bool sends(wr::TreeEncoder& encoder, wr::TreeDecoder& decoder, std::shared_ptr<const wr::LayerTree> tree, const char* what) {
    auto encoded = encoder.encode(std::move(tree), wr::PublishInfo{});
    if (!encodeFailure(encoded).empty()) {
        std::printf("  %s: encode failed: %s\n", what, encodeFailure(encoded).c_str());
        return false;
    }
    const auto& bytes = std::get<std::vector<uint8_t>>(encoded);
    const std::string error = decodeError(decoder.decode(bytes.data(), bytes.size()));
    if (!error.empty()) {
        std::printf("  %s: decode failed: %s\n", what, error.c_str());
        return false;
    }
    return true;
}

} // namespace

/// What a widget holds across messages, not only what one message brings: 5x5 images are 100 bytes each, at most 100 new
/// in a message, at most 200 held. The third image passes the hold, though its message brings only 100.
WR_TEST(theHeldPixelLimit) {
    wr::CodecLimits tight;
    tight.pixelBytes = 100;
    tight.heldPixelBytes = 200;
    Hosts hosts;
    const auto a = hosts.image(5, 5, 1), b = hosts.image(5, 5, 2), c = hosts.image(5, 5, 3);
    {
        wr::TreeEncoder encoder(hosts.extension, tight);
        wr::TreeDecoder decoder(hosts.app, tight);
        CHECK(sends(encoder, decoder, imagesTree({a}), "one image"));
        CHECK(sends(encoder, decoder, imagesTree({a, b}), "two images, at the limit"));
        CHECK_EQ(encodeFailure(encoder.encode(imagesTree({a, b, c}), wr::PublishInfo{})), std::string("held pixel bytes"));
    }
    {
        wr::TreeEncoder encoder(hosts.extension);
        wr::TreeDecoder decoder(hosts.app, tight);
        CHECK(sends(encoder, decoder, imagesTree({a}), "one image"));
        CHECK(sends(encoder, decoder, imagesTree({a, b}), "two images, at the limit"));
        auto encoded = encoder.encode(imagesTree({a, b, c}), wr::PublishInfo{});
        CHECK(encodeFailure(encoded).empty());
        const auto& bytes = std::get<std::vector<uint8_t>>(encoded);
        CHECK_EQ(decodeError(decoder.decode(bytes.data(), bytes.size())), std::string("held pixel bytes"));
    }
}

/// A message refused for the hold leaves the decoder holding what it held: the next message, from an encoder that did
/// not send the refused one, refers to the held images and brings a new one under the id the refused message used.
WR_TEST(aRefusedHeldMessageChangesNothing) {
    wr::CodecLimits tight;
    tight.pixelBytes = 100;
    tight.heldPixelBytes = 200;
    Hosts hosts;
    const auto a = hosts.image(5, 5, 1), b = hosts.image(5, 5, 2), c = hosts.image(5, 5, 3), d = hosts.image(5, 5, 4);
    wr::TreeEncoder honest(hosts.extension, tight);
    wr::TreeEncoder hostile(hosts.extension);
    wr::TreeDecoder decoder(hosts.app, tight);
    wr::TreeDecoder mirror(hosts.app);
    CHECK(sends(honest, decoder, imagesTree({a}), "the honest first"));
    CHECK(sends(honest, decoder, imagesTree({a, b}), "the honest pair"));
    CHECK(sends(hostile, mirror, imagesTree({a}), "the hostile first"));
    CHECK(sends(hostile, mirror, imagesTree({a, b}), "the hostile pair"));
    auto encoded = hostile.encode(imagesTree({a, b, c}), wr::PublishInfo{});
    const auto& bytes = std::get<std::vector<uint8_t>>(encoded);
    CHECK_EQ(decodeError(decoder.decode(bytes.data(), bytes.size())), std::string("held pixel bytes"));
    // a and b are still held (ids 1 and 2), and id 3, the refused c's, is free for d.
    CHECK(sends(honest, decoder, imagesTree({b}), "a held image after the refusal"));
    CHECK(sends(honest, decoder, imagesTree({b, d}), "a new image after the refusal"));
}

/// Images that leave the tree leave the hold: twenty messages, each drawing only a new 64x64 image, under a hold of two.
WR_TEST(swappingImagesStaysUnderTheCap) {
    wr::CodecLimits tight;
    tight.heldPixelBytes = 2 * 64 * 64 * 4;
    Hosts hosts;
    wr::TreeEncoder encoder(hosts.extension, tight);
    wr::TreeDecoder decoder(hosts.app, tight);
    for (int k = 0; k < 20; k++) {
        CHECK(sends(encoder, decoder, imagesTree({hosts.image(64, 64, uint8_t(k))}), "a swapped image"));
    }
}

namespace {

/// A calc() length with `nodes` nodes in a chain (so its depth is `nodes` too) or, when `wide`, a root with `nodes - 1`
/// children (depth 2).
css_length calcOf(int nodes, bool wide) {
    calc_node* root = new calc_node();
    root->terms.px = 1;
    if (wide) {
        for (int k = 1; k < nodes; k++) {
            auto* child = new calc_node();
            child->terms.em = k;
            root->children.emplace_back(1.0, calc_ref(child));
        }
        root->nodes = uint32_t(nodes);
    } else {
        calc_node* last = root;
        for (int k = 1; k < nodes; k++) {
            auto* child = new calc_node();
            child->terms.percent = k;
            last->children.emplace_back(2.0, calc_ref(child));
            last = child;
        }
        // Each node's count, from the leaf up.
        std::vector<calc_node*> chain;
        for (calc_node* n = root; n; n = n->children.empty() ? nullptr : const_cast<calc_node*>(n->children[0].second.get())) {
            chain.push_back(n);
        }
        for (size_t k = 0; k < chain.size(); k++) {
            chain[k]->nodes = uint32_t(chain.size() - k);
        }
    }
    css_length length;
    length.set_calc(calc_ref(root));
    return length;
}

std::shared_ptr<const wr::LayerTree> filterTree(css_length radius) {
    auto filter = std::make_unique<wr::Layer>();
    filter->kind = wr::Layer::Kind::Filter;
    filter_function blur;
    blur.radius = std::move(radius);
    filter->filter.push_back(std::move(blur));
    filter->entries.emplace_back(fill());
    std::vector<LayerEntry> entries;
    entries.emplace_back(std::move(filter));
    return treeOf(std::move(entries));
}

} // namespace

WR_TEST(theCalcNodeLimit) {
    wr::CodecLimits tight;
    tight.calcNodes = 3;
    CHECK(checkLimit("calc nodes", tight, [](Hosts&, bool past) { return withInfo(filterTree(calcOf(past ? 4 : 3, true))); }));
}

WR_TEST(theCalcDepthLimit) {
    wr::CodecLimits tight;
    tight.calcDepth = 2;
    CHECK(checkLimit("calc depth", tight, [](Hosts&, bool past) { return withInfo(filterTree(calcOf(past ? 3 : 2, false))); }));
}

WR_TEST(theChangedRectLimit) {
    wr::CodecLimits tight;
    tight.changedRects = 2;
    CHECK(checkLimit("changed rects", tight, [](Hosts&, bool past) {
        wr::PublishInfo info;
        info.changedRects = std::vector<position>(past ? 3 : 2, position(0, 0, 1, 1));
        return std::make_pair(treeOf(entriesOf({fill()})), info);
    }));
}

WR_TEST(theDocumentSideLimit) {
    wr::CodecLimits tight;
    tight.documentSide = 500;
    CHECK(checkLimit("a document side", tight, [](Hosts&, bool past) { return withInfo(treeOf(entriesOf({fill()}), 360, past ? 500.5 : 500)); }));
    CHECK(checkLimit("a document side", tight, [](Hosts&, bool past) {
        wr::PublishInfo info;
        info.contentHeight = past ? 500.5 : 500;
        return std::make_pair(treeOf(entriesOf({fill()})), info);
    }));
}

WR_TEST(theStringLimit) {
    wr::CodecLimits tight;
    tight.stringBytes = 4;
    CHECK(checkLimit("string bytes", tight, [](Hosts& hosts, bool past) {
        return withInfo(treeOf(entriesOf({hosts.text("e", fontOf([past](font_description& d) { d.emphasis_style = past ? "dots!" : "dots"; }))})));
    }));
}

WR_TEST(theStructureByteLimit) {
    // The limit is the message's size less its pixels: a tree of fills, sized exactly at it, then one fill more.
    Hosts sizing;
    wr::TreeEncoder measure(sizing.extension);
    const auto bytes = std::get<std::vector<uint8_t>>(measure.encode(treeOf(entriesOf({fill(), fill()})), {}));
    wr::CodecLimits tight;
    tight.structureBytes = bytes.size();
    CHECK(checkLimit("structure bytes", tight, [](Hosts&, bool past) {
        std::vector<PaintItem> items = {fill(), fill()};
        if (past) {
            items.push_back(fill());
        }
        return withInfo(treeOf(entriesOf(std::move(items))));
    }));
}

WR_TEST(theOpenClipLimit) {
    wr::CodecLimits tight;
    tight.openClips = 2;
    CHECK(checkLimit("open clips", tight, [](Hosts&, bool past) {
        std::vector<PaintItem> items;
        const int open = past ? 3 : 2;
        for (int k = 0; k < open; k++) {
            items.push_back(item(PaintItem::Kind::SetClip, wr::ClipItem{position(0, 0, 10, 10), {}}));
        }
        items.push_back(fill());
        for (int k = 0; k < open; k++) {
            items.push_back(item(PaintItem::Kind::DelClip, std::monostate()));
        }
        return withInfo(treeOf(entriesOf(std::move(items))));
    }));
}

/// litehtml closes every clip in the layer that opened it, and resumes what it suspends: a tree that does not is refused
/// by both sides (each clip an item reapplies is work for every item after it).
WR_TEST(unbalancedClipsAreRefused) {
    const auto clip = [] { return item(PaintItem::Kind::SetClip, wr::ClipItem{position(0, 0, 10, 10), {}}); };
    const auto op = [](PaintItem::Kind kind) { return item(kind, std::monostate()); };
    const std::vector<std::pair<std::vector<PaintItem>, std::string>> cases = {
        {{op(PaintItem::Kind::DelClip)}, "a del-clip closes no clip"},
        {{clip(), fill()}, "a layer leaves a clip open"},
        {{op(PaintItem::Kind::ResumeClips)}, "a resume-clips resumes nothing"},
        {{op(PaintItem::Kind::SuspendClips), fill()}, "a layer leaves a clip open"},
    };
    for (const auto& [items, name] : cases) {
        Hosts hosts;
        auto copy = items;
        const auto tree = treeOf(entriesOf(std::move(copy)));
        CHECK_EQ(encodeFailure(wr::TreeEncoder(hosts.extension).encode(tree, {})), name);
        // The same bytes, written past the encoder's check, are refused by the decoder.
        wr::CodecLimits lax;
        lax.checksClips = false;
        auto encoded = wr::TreeEncoder(hosts.extension, lax).encode(tree, {});
        CHECK(std::holds_alternative<std::vector<uint8_t>>(encoded));
        if (const auto* bytes = std::get_if<std::vector<uint8_t>>(&encoded)) {
            CHECK_EQ(decodeWithAFreshDecoder(*bytes), name);
        }
    }
    // A clip closed in the layer that opened it, around a child layer, is fine.
    Hosts hosts;
    auto group = std::make_unique<wr::Layer>();
    group->kind = wr::Layer::Kind::Group;
    group->entries.emplace_back(clip());
    group->entries.emplace_back(fill());
    group->entries.emplace_back(op(PaintItem::Kind::DelClip));
    std::vector<LayerEntry> entries;
    entries.emplace_back(clip());
    entries.emplace_back(std::move(group));
    entries.emplace_back(op(PaintItem::Kind::DelClip));
    entries.emplace_back(op(PaintItem::Kind::SuspendClips));
    entries.emplace_back(op(PaintItem::Kind::ResumeClips));
    const auto bytes = std::get<std::vector<uint8_t>>(wr::TreeEncoder(hosts.extension).encode(treeOf(std::move(entries)), {}));
    CHECK_EQ(decodeWithAFreshDecoder(bytes), std::string());
}

// ---- Bytes no encoder writes. ----

WR_TEST(everyTruncationIsRefused) {
    Hosts hosts;
    wr::TreeEncoder encoder(hosts.extension);
    const auto bytes = sampleMessage(hosts, encoder);
    wr::TreeDecoder decoder(hosts.app);
    size_t refused = 0;
    for (size_t cut = 0; cut < bytes.size(); cut++) {
        const auto decoded = decoder.decode(bytes.data(), cut);
        refused += decodeError(decoded).empty() ? 0 : 1;
    }
    CHECK_EQ(refused, bytes.size());
    // A refused message changes nothing: the whole one still decodes.
    CHECK(decodeError(decoder.decode(bytes.data(), bytes.size())).empty());
}

WR_TEST(nonFiniteNumbersAreRefused) {
    for (float bad : {std::numeric_limits<float>::quiet_NaN(), std::numeric_limits<float>::infinity(), -std::numeric_limits<float>::infinity()}) {
        Hosts hosts;
        wr::TreeEncoder encoder(hosts.extension);
        wr::FillItem f;
        f.layer.clip_box = position(1234.5f, 0, 10, 10);
        auto group = std::make_unique<wr::Layer>();
        group->kind = wr::Layer::Kind::Group;
        group->group.matrix.tx = 777.25f;
        group->entries.emplace_back(item(PaintItem::Kind::SolidFill, std::move(f)));
        wr::LinearGradientItem g;
        g.gradient.color_points.emplace_back(0.375f, web_color(0, 0, 0, 255));
        std::vector<LayerEntry> entries;
        entries.emplace_back(std::move(group));
        entries.emplace_back(item(PaintItem::Kind::LinearGradient, std::move(g)));
        entries.emplace_back(hosts.text("n", fontOf([](font_description& d) { d.size = 43.125f; })));
        const auto bytes = std::get<std::vector<uint8_t>>(encoder.encode(treeOf(std::move(entries)), {}));
        for (float sentinel : {777.25f, 0.375f, 43.125f}) {
            auto patched = bytes;
            const size_t at = findFloat(patched, sentinel);
            CHECK(at != std::string::npos);
            putFloat(patched, at, bad);
            CHECK_EQ(decodeWithAFreshDecoder(patched), std::string("a number is not finite"));
        }
        // A rect may be unbounded (±infinity), never NaN.
        auto rect = bytes;
        const size_t at = findFloat(rect, 1234.5f);
        CHECK(at != std::string::npos);
        putFloat(rect, at, bad);
        CHECK_EQ(decodeWithAFreshDecoder(rect), std::isnan(bad) ? std::string("a number is not finite") : std::string());
        // The encoder refuses one too.
        auto badGroup = std::make_unique<wr::Layer>();
        badGroup->kind = wr::Layer::Kind::Group;
        badGroup->group.matrix.tx = bad;
        std::vector<LayerEntry> bad_entries;
        bad_entries.emplace_back(std::move(badGroup));
        CHECK_EQ(encodeFailure(encoder.encode(treeOf(std::move(bad_entries)), {})), std::string("a number is not finite"));
    }
}

WR_TEST(unknownTagsAndEnumsAreRefused) {
    Hosts hosts;
    wr::TreeEncoder encoder(hosts.extension);
    const auto bytes = std::get<std::vector<uint8_t>>(encoder.encode(treeOf(entriesOf({fill()})), {}));
    const auto patched = [&](size_t at, uint8_t value) {
        auto copy = bytes;
        copy[at] = value;
        return decodeWithAFreshDecoder(copy);
    };
    CHECK_EQ(patched(0, 'X'), std::string("not a layer-tree message"));
    CHECK_EQ(patched(4, 2), std::string("an unknown version"));
    CHECK_EQ(patched(6, 8), std::string("an unknown flag"));
    CHECK_EQ(patched(kRootKindAt, 4), std::string("a layer kind is unknown"));
    CHECK_EQ(patched(kRootKindAt, 1), std::string("the root is not a Root layer"));
    CHECK_EQ(patched(kFirstEntryTagAt, 2), std::string("an entry is neither an item nor a layer"));
    CHECK_EQ(patched(kFirstEntryTagAt + 1, 16), std::string("an item kind is unknown"));
    // A filter function past drop-shadow: its kind is the byte before its amount.
    auto filter = std::make_unique<wr::Layer>();
    filter->kind = wr::Layer::Kind::Filter;
    filter_function step;
    step.amount = 3.875f;
    filter->filter.push_back(step);
    std::vector<LayerEntry> entries;
    entries.emplace_back(std::move(filter));
    auto withFilter = std::get<std::vector<uint8_t>>(wr::TreeEncoder(hosts.extension).encode(treeOf(std::move(entries)), {}));
    const size_t amount = findFloat(withFilter, 3.875f);
    CHECK(amount != std::string::npos && amount > 0);
    withFilter[amount - 1] = uint8_t(filter_function::drop_shadow + 1);
    CHECK_EQ(decodeWithAFreshDecoder(withFilter), std::string("a filter kind is unknown"));
}

WR_TEST(invalidUtf8IsRefused) {
    Hosts hosts;
    wr::TreeEncoder encoder(hosts.extension);
    auto bytes = std::get<std::vector<uint8_t>>(encoder.encode(treeOf(entriesOf({hosts.text("Sentinel", fontOf())})), {}));
    const size_t at = find(bytes, "Sentinel", 8);
    CHECK(at != std::string::npos);
    for (uint8_t bad : {0xFF, 0xC0, 0x80, 0xED}) {
        auto copy = bytes;
        copy[at + 3] = bad;
        CHECK_EQ(decodeWithAFreshDecoder(copy), std::string("a string is not UTF-8"));
    }
    // A lone surrogate written as WTF-8 (ED A0 80) and an overlong slash are refused by the encoder too.
    for (const char* text : {"a\xED\xA0\x80" "b", "\xC0\xAF"}) {
        CHECK_EQ(encodeFailure(encoder.encode(treeOf(entriesOf({hosts.text(text, fontOf())})), {})), std::string("a string is not UTF-8"));
    }
}

WR_TEST(aVarintPastFiveBytesIsRefused) {
    Hosts hosts;
    wr::TreeEncoder encoder(hosts.extension);
    const auto bytes = std::get<std::vector<uint8_t>>(encoder.encode(treeOf(entriesOf({fill()})), {}));
    CHECK_EQ(bytes[kRootEntryCountAt], 1);
    auto six = bytes;
    six.erase(six.begin() + long(kRootEntryCountAt));
    const uint8_t sixBytes[] = {0x81, 0x80, 0x80, 0x80, 0x80, 0x00};
    six.insert(six.begin() + long(kRootEntryCountAt), sixBytes, sixBytes + 6);
    CHECK_EQ(decodeWithAFreshDecoder(six), std::string("a varint passes 32 bits"));
    auto wide = bytes;
    wide.erase(wide.begin() + long(kRootEntryCountAt));
    const uint8_t fiveBytes[] = {0x81, 0x80, 0x80, 0x80, 0x10};
    wide.insert(wide.begin() + long(kRootEntryCountAt), fiveBytes, fiveBytes + 5);
    CHECK_EQ(decodeWithAFreshDecoder(wide), std::string("a varint passes 32 bits"));
}

WR_TEST(trailingBytesAreRefused) {
    Hosts hosts;
    wr::TreeEncoder encoder(hosts.extension);
    auto bytes = std::get<std::vector<uint8_t>>(encoder.encode(treeOf(entriesOf({fill()})), {}));
    bytes.push_back(0);
    CHECK_EQ(decodeWithAFreshDecoder(bytes), std::string("bytes follow the message"));
    auto unchanged = std::get<std::vector<uint8_t>>(encoder.encode(nullptr, {}));
    unchanged.push_back(0);
    CHECK_EQ(decodeWithAFreshDecoder(unchanged), std::string("bytes follow the message"));
}

WR_TEST(aForbiddenFamilyIsReducedByThePolicy) {
    const std::string sent = "Comic Sans MS, Papyrus";
    const std::string reduced = wr::css::policy::reduceFontFamilyText(sent);
    CHECK(reduced != sent);
    Hosts hosts;
    wr::TreeEncoder encoder(hosts.extension);
    wr::TreeDecoder decoder(hosts.app);
    const auto bytes = std::get<std::vector<uint8_t>>(encoder.encode(treeOf(entriesOf({hosts.text("f", fontOf([&](font_description& d) { d.family = sent; }))})), {}));
    const auto decoded = decoder.decode(bytes.data(), bytes.size());
    CHECK(decodeError(decoded).empty());
    const auto* publish = std::get_if<wr::DecodedPublish>(&decoded);
    const auto& text = std::get<wr::TextItem>(std::get<PaintItem>(publish->tree->root().entries[0]).payload);
    CHECK_EQ(text.description->family, reduced);
    CHECK(!hosts.app.createdFonts.empty() && hosts.app.createdFonts.back().description.family == reduced);
}

// ---- The image set out of step. ----

WR_TEST(aReferenceToAnImageNotHeldIsRefused) {
    Hosts hosts;
    wr::TreeEncoder encoder(hosts.extension);
    const auto image = hosts.image(4, 4);
    (void)encoder.encode(treeOf(entriesOf({imageItem(image)})), {});
    // The second message refers to the image without its blob; a decoder that never saw the first holds none.
    const auto second = std::get<std::vector<uint8_t>>(encoder.encode(treeOf(entriesOf({imageItem(image)})), {}));
    CHECK_EQ(decodeWithAFreshDecoder(second), std::string("an image is neither held nor sent"));
}

WR_TEST(aBlobAlreadyHeldIsRefused) {
    Hosts hosts;
    wr::TreeEncoder encoder(hosts.extension);
    wr::TreeDecoder decoder(hosts.app);
    const auto first = std::get<std::vector<uint8_t>>(encoder.encode(treeOf(entriesOf({imageItem(hosts.image(4, 4))})), {}));
    CHECK(decodeError(decoder.decode(first.data(), first.size())).empty());
    CHECK_EQ(decodeError(decoder.decode(first.data(), first.size())), std::string("an image is sent again"));
}

WR_TEST(aBlobTheTreeDoesNotDrawIsRefused) {
    Hosts hosts;
    const auto withImage = std::get<std::vector<uint8_t>>(wr::TreeEncoder(hosts.extension).encode(treeOf(entriesOf({imageItem(hosts.image(4, 4))})), {}));
    auto plain = std::get<std::vector<uint8_t>>(wr::TreeEncoder(hosts.extension).encode(treeOf(entriesOf({fill()})), {}));
    // The blob (id 1, 4×4, 64 bytes) moved into a message whose tree draws no image.
    CHECK_EQ(withImage[kBlobCountAt], 1);
    CHECK_EQ(plain[kBlobCountAt], 0);
    const size_t blobBytes = 3 + 64;
    plain[kBlobCountAt] = 1;
    plain.insert(plain.begin() + long(kBlobCountAt + 1), withImage.begin() + long(kBlobCountAt + 1), withImage.begin() + long(kBlobCountAt + 1 + blobBytes));
    CHECK_EQ(decodeWithAFreshDecoder(plain), std::string("an image is sent but not drawn"));
}

WR_TEST(pixelBytesMustMatchTheSize) {
    Hosts hosts;
    auto bytes = std::get<std::vector<uint8_t>>(wr::TreeEncoder(hosts.extension).encode(treeOf(entriesOf({imageItem(hosts.image(4, 4))})), {}));
    // The blob's width, one more than its pixels: the decoder reads past them and the message no longer parses.
    CHECK_EQ(bytes[kBlobCountAt + 2], 4);
    bytes[kBlobCountAt + 2] = 5;
    CHECK(!decodeWithAFreshDecoder(bytes).empty());
    bytes[kBlobCountAt + 2] = 0;
    CHECK_EQ(decodeWithAFreshDecoder(bytes), std::string("an image's size"));
}

// ---- What the encoder refuses to write. ----

WR_TEST(aHugeFontSizeFailsToEncode) {
    Hosts hosts;
    wr::TreeEncoder encoder(hosts.extension);
    CHECK_EQ(encodeFailure(encoder.encode(treeOf(entriesOf({hosts.text("big", fontOf([](font_description& d) { d.size = 5000; }))})), {})),
             std::string("font size"));
    // A failure changes nothing: the next tree is sent as if it had not happened.
    CHECK(encodeFailure(encoder.encode(treeOf(entriesOf({fill()})), {})).empty());
}

WR_TEST(aPayloadThatIsNotItsKindFailsToEncode) {
    Hosts hosts;
    PaintItem wrong = fill();
    wrong.kind = PaintItem::Kind::Text;
    CHECK_EQ(encodeFailure(wr::TreeEncoder(hosts.extension).encode(treeOf(entriesOf({std::move(wrong)})), {})),
             std::string("an item's payload does not match its kind"));
}

WR_TEST(aPathWhosePointsDoNotMatchItsOpsFailsToEncode) {
    Hosts hosts;
    wr::PathItem p;
    p.path.ops = {vector_path::move, vector_path::line};
    p.path.points = {0, 0, 1};
    CHECK_EQ(encodeFailure(wr::TreeEncoder(hosts.extension).encode(treeOf(entriesOf({item(PaintItem::Kind::Path, std::move(p))})), {})),
             std::string("a path's points do not match its ops"));
}

// ---- The paint limit, re-applied by the decoder. ----

namespace {

std::unique_ptr<wr::Layer> filterLayer() {
    auto filter = std::make_unique<wr::Layer>();
    filter->kind = wr::Layer::Kind::Filter;
    filter_function blur;
    blur.radius = css_length(4, css_units_px);
    filter->filter.push_back(std::move(blur));
    filter->entries.emplace_back(fill());
    return filter;
}

PaintItem shadowItem(position box, float blur) {
    wr::BoxShadowItem s;
    s.box = box;
    s.radius = border_radiuses{};
    s.shadow.x = 1;
    s.shadow.y = 1;
    s.shadow.blur = blur;
    s.shadow.spread = 0;
    s.shadow.color = web_color(0, 0, 0, 128);
    return item(PaintItem::Kind::BoxShadow, std::move(s));
}

PaintItem backdropItem() {
    wr::BackdropItem b;
    filter_function blur;
    blur.radius = css_length(4, css_units_px);
    b.steps.push_back(std::move(blur));
    b.bounds = position(0, 0, 360, 200);
    b.box = position(0, 0, 10, 10);
    b.radius = border_radiuses{};
    return item(PaintItem::Kind::Backdrop, std::move(b));
}

std::shared_ptr<const wr::LayerTree> paintTree(int filters, int backdrops, std::vector<PaintItem> extra = {}) {
    std::vector<LayerEntry> entries;
    for (int k = 0; k < filters; k++) {
        entries.emplace_back(filterLayer());
    }
    for (int k = 0; k < backdrops; k++) {
        entries.emplace_back(backdropItem());
    }
    for (auto& i : extra) {
        entries.emplace_back(std::move(i));
    }
    return treeOf(std::move(entries));
}

wr::PublishInfo withEffects() {
    wr::PublishInfo info;
    info.drawsEffects = true;
    return info;
}

/// `tree`, drawn with effects, sent by an encoder and decoded by `decoder` (standard limits).
wr::DecodedPublish decodedWith(wr::TreeEncoder& encoder, wr::TreeDecoder& decoder, std::shared_ptr<const wr::LayerTree> tree) {
    auto encoded = encoder.encode(std::move(tree), withEffects());
    CHECK(encodeFailure(encoded).empty());
    const auto& bytes = std::get<std::vector<uint8_t>>(encoded);
    auto decoded = decoder.decode(bytes.data(), bytes.size());
    CHECK(decodeError(decoded).empty());
    return std::holds_alternative<wr::DecodedPublish>(decoded) ? std::get<wr::DecodedPublish>(decoded) : wr::DecodedPublish{};
}

wr::DecodedPublish decoded(std::shared_ptr<const wr::LayerTree> tree) {
    Hosts hosts;
    wr::TreeEncoder encoder(hosts.extension);
    wr::TreeDecoder decoder(hosts.app);
    return decodedWith(encoder, decoder, std::move(tree));
}

} // namespace

/// 32 Filter layers draw with effects, 33 without; 4 backdrops with, 5 without. The tree is decoded either way.
WR_TEST(aTreePastThePaintLimitLosesItsEffects) {
    const auto at = decoded(paintTree(32, 0));
    CHECK(at.tree != nullptr);
    CHECK(at.info.drawsEffects);
    CHECK(!at.overPaintLimit);
    CHECK_EQ(at.filterLayers, 32u);
    const auto past = decoded(paintTree(33, 0));
    CHECK(past.tree != nullptr);
    CHECK(!past.info.drawsEffects);
    CHECK(past.overPaintLimit);
    CHECK_EQ(past.filterLayers, 33u);
    const auto backdropsAt = decoded(paintTree(0, 4));
    CHECK(backdropsAt.info.drawsEffects);
    CHECK(!backdropsAt.overPaintLimit);
    CHECK_EQ(backdropsAt.backdrops, 4u);
    const auto backdropsPast = decoded(paintTree(0, 5));
    CHECK(backdropsPast.tree != nullptr);
    CHECK(!backdropsPast.info.drawsEffects);
    CHECK(backdropsPast.overPaintLimit);
    CHECK_EQ(backdropsPast.backdrops, 5u);
}

/// Blurred box shadows are counted one by one: an element's up to 8 layers, an inline element's on every line it wraps
/// to, its outer and inset ones on boxes of their own. 256 is the runtime's 16 heavy boxes with 8 layers each, doubled.
WR_TEST(blurredShadowsAreCountedOneByOne) {
    const auto spread = [](int count, float blur) {
        std::vector<PaintItem> items;
        for (int k = 0; k < count; k++) {
            items.push_back(shadowItem(position(float(k % 16) * 20, float(k / 16) * 10, 18, 8), blur));
        }
        return items;
    };
    const auto at = decoded(paintTree(0, 0, spread(256, 6)));
    CHECK_EQ(at.blurredShadows, 256u);
    CHECK(!at.overPaintLimit);
    const auto past = decoded(paintTree(0, 0, spread(257, 6)));
    CHECK_EQ(past.blurredShadows, 257u);
    CHECK(past.overPaintLimit);
    CHECK(!past.info.drawsEffects);
    const auto sharp = decoded(paintTree(0, 0, spread(400, 0)));
    CHECK_EQ(sharp.blurredShadows, 0u);
    CHECK(!sharp.overPaintLimit);
}

/// A Group below opacity 1 is not counted: a disabled <button>'s dimming and an SVG shape's opacity are Groups the runtime
/// does not count either, and the painter bounds how many transparency layers nest (32).
WR_TEST(groupsBelowOpacityOneAreNotCounted) {
    std::vector<LayerEntry> entries;
    for (int k = 0; k < 100; k++) {
        auto group = std::make_unique<wr::Layer>();
        group->kind = wr::Layer::Kind::Group;
        group->group.opacity = 0.5f;
        group->group.bounds = position(0, 0, 10, 10);
        group->entries.emplace_back(fill());
        entries.emplace_back(std::move(group));
    }
    const auto groups = decoded(treeOf(std::move(entries)));
    CHECK(!groups.overPaintLimit);
    CHECK(groups.info.drawsEffects);
}

/// Each category against its own limit, never their sum: 32 cards, each at opacity 0.9 with a filter and an outer and an
/// inset blurred shadow (its outer box and its padding box), draw with their effects.
WR_TEST(anElementsEffectsCountInEachCategoryOnce) {
    std::vector<LayerEntry> entries;
    for (int k = 0; k < 32; k++) {
        const position box(float(k % 4) * 90, float(k / 4) * 50, 80, 40);
        auto group = std::make_unique<wr::Layer>();
        group->kind = wr::Layer::Kind::Group;
        group->group.opacity = 0.9f;
        group->group.bounds = box;
        auto filter = filterLayer();
        filter->entries.emplace_back(shadowItem(box, 8));
        filter->entries.emplace_back(shadowItem(position(box.x + 1, box.y + 1, box.width - 2, box.height - 2), 4));
        group->entries.emplace_back(std::move(filter));
        entries.emplace_back(std::move(group));
    }
    const auto cards = decoded(treeOf(std::move(entries)));
    CHECK_EQ(cards.filterLayers, 32u);
    CHECK_EQ(cards.blurredShadows, 64u);
    CHECK(!cards.overPaintLimit);
    CHECK(cards.info.drawsEffects);
}

/// Once past, every later message draws without effects, an unchanged one that says otherwise and a tree under the limit
/// included: the widget is stopped.
WR_TEST(thePaintVerdictSticks) {
    Hosts hosts;
    wr::TreeEncoder encoder(hosts.extension);
    wr::TreeDecoder decoder(hosts.app);
    CHECK(decodedWith(encoder, decoder, paintTree(33, 0)).overPaintLimit);
    const auto unchanged = decodedWith(encoder, decoder, nullptr);
    CHECK(unchanged.tree == nullptr);
    CHECK(unchanged.overPaintLimit);
    CHECK(!unchanged.info.drawsEffects);
    const auto under = decodedWith(encoder, decoder, paintTree(1, 0));
    CHECK(under.tree != nullptr);
    CHECK(under.overPaintLimit);
    CHECK(!under.info.drawsEffects);
}

// ---- The decoder's loose ends (M3b Task 5). ----

/// The structure limit is checked once the pixels are known, before the layers are read: a message whose layers alone
/// pass it is refused just past the font table, not after a full parse.
WR_TEST(theStructureLimitIsCheckedBeforeTheLayers) {
    std::vector<PaintItem> items;
    for (int k = 0; k < 50; k++) {
        items.push_back(fill(float(k)));
    }
    Hosts hosts;
    wr::TreeEncoder encoder(hosts.extension);
    const auto bytes = std::get<std::vector<uint8_t>>(encoder.encode(treeOf(entriesOf(std::move(items))), {}));
    wr::CodecLimits tight;
    tight.structureBytes = 200;
    CHECK(bytes.size() > 400);
    wr::TreeDecoder decoder(hosts.app, tight);
    const auto decoded = decoder.decode(bytes.data(), bytes.size());
    const auto* error = std::get_if<wr::DecodeError>(&decoded);
    CHECK(error != nullptr);
    if (error) {
        CHECK_EQ(error->what, std::string("structure bytes"));
        CHECK_EQ(error->offset, kRootKindAt);
    }
}

namespace {

std::vector<uint8_t> zigzagVarint(int32_t value) {
    uint32_t z = (uint32_t(value) << 1) ^ uint32_t(value >> 31);
    std::vector<uint8_t> out;
    do {
        uint8_t byte = z & 0x7f;
        z >>= 7;
        out.push_back(byte | (z ? 0x80 : 0));
    } while (z);
    return out;
}

} // namespace

/// CSS weights are 1 to 1000: the painter's CTWeightFromCSS adds 50 to one, which overflows at INT_MAX.
WR_TEST(aWeightOutsideOneToAThousandIsRefused) {
    for (int32_t weight : {0, -1, 1001, INT32_MAX}) {
        Hosts hosts;
        wr::TreeEncoder encoder(hosts.extension);
        const auto refused = encoder.encode(treeOf(entriesOf({hosts.text("w", fontOf([weight](font_description& d) { d.weight = weight; }))})), {});
        CHECK_EQ(encodeFailure(refused), std::string("font weight"));
        // The decoder: an honest message's weight (777) rewritten in place.
        auto bytes = std::get<std::vector<uint8_t>>(encoder.encode(treeOf(entriesOf({hosts.text("w", fontOf([](font_description& d) { d.weight = 777; }))})), {}));
        const size_t family = find(bytes, "sans-serif", 10);
        CHECK(family != std::string::npos);
        const size_t at = family + 10 + 4 + 1;   // the family, the size (f32), the style (u8)
        const auto honest = zigzagVarint(777);
        CHECK(std::equal(honest.begin(), honest.end(), bytes.begin() + ptrdiff_t(at)));
        const auto hostile = zigzagVarint(weight);
        bytes.erase(bytes.begin() + ptrdiff_t(at), bytes.begin() + ptrdiff_t(at + honest.size()));
        bytes.insert(bytes.begin() + ptrdiff_t(at), hostile.begin(), hostile.end());
        CHECK_EQ(decodeWithAFreshDecoder(bytes), std::string("font weight"));
    }
    for (int32_t weight : {1, 1000}) {
        Hosts hosts;
        wr::TreeEncoder encoder(hosts.extension);
        wr::TreeDecoder decoder(hosts.app);
        CHECK(sends(encoder, decoder, treeOf(entriesOf({hosts.text("w", fontOf([weight](font_description& d) { d.weight = weight; }))})), "a weight at the bounds"));
    }
}

namespace {

/// A blur radius of calc(`px`px + `percent`% + `em`em) and, when `factor` is set, `factor` × a child of `childPx`px.
css_length calcLength(double px, double percent, double em, double factor = 0, double childPx = 0) {
    calc_node* root = new calc_node();
    root->terms.px = px;
    root->terms.percent = percent;
    root->terms.em = em;
    root->nodes = 1;
    if (factor != 0) {
        auto* child = new calc_node();
        child->terms.px = childPx;
        child->nodes = 1;
        root->children.emplace_back(factor, calc_ref(child));
        root->nodes = 2;
    }
    css_length length;
    length.set_calc(calc_ref(root));
    return length;
}

} // namespace

/// A calc() tree's largest possible value, bounded from its terms (a px 1, a percentage 10,000 px: of a base up to the
/// document's side, an em, rem, ex or ch 4,096 px: the largest font), sums adding, a child scaled by its factor, min,
/// max and clamp their largest child: past 10^7 px it is refused, so layout never meets an infinity or a NaN.
WR_TEST(aCalcThatCanOverflowIsRefused) {
    wr::CodecLimits tight;
    tight.calcMagnitude = 100;
    CHECK(checkLimit("calc magnitude", tight, [](Hosts&, bool past) { return withInfo(filterTree(calcLength(past ? 101 : 100, 0, 0))); }));
    CHECK(checkLimit("calc magnitude", tight, [](Hosts&, bool past) { return withInfo(filterTree(calcLength(0, past ? 0.0101 : 0.01, 0))); }));
    CHECK(checkLimit("calc magnitude", tight, [](Hosts&, bool past) { return withInfo(filterTree(calcLength(0, 0, 0, past ? -2.02 : -2, 50))); }));
    // The standard limit: 1e300 × 1e300 is finite in no double, and the bound says so.
    Hosts hosts;
    wr::TreeEncoder encoder(hosts.extension);
    CHECK_EQ(encodeFailure(encoder.encode(filterTree(calcLength(0, 0, 0, 1e300, 1e300)), {})), std::string("calc magnitude"));
    CHECK_EQ(encodeFailure(encoder.encode(filterTree(calcLength(0, 0, 2442, 0, 0)), {})), std::string("calc magnitude"));
    CHECK(encodeFailure(encoder.encode(filterTree(calcLength(10, 999, 0, 0, 0)), {})).empty());
}
