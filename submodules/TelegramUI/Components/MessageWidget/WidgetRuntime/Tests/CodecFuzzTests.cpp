// The layer-tree decoder, fuzzed (M3 of the Enhanced Security extension plan). Xcode's toolchain ships no libFuzzer, so
// this is a deterministic mutation fuzzer run as a test, under AddressSanitizer and UndefinedBehaviorSanitizer:
//
//   ./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/MessageWidget/WidgetRuntime:WidgetRuntimeCodecFuzzTests \
//     --test_output=all \
//     '--per_file_copt=.*Render/LayerTreeCodec\.cpp@-fsanitize=address,-fsanitize=undefined,-fno-sanitize-recover=all,-Wno-macro-redefined' \
//     '--per_file_copt=.*Tests/CodecFuzzTests\.cpp@-fsanitize=address,-fsanitize=undefined,-fno-sanitize-recover=all,-Wno-macro-redefined' \
//     --linkopt=-fsanitize=address --linkopt=-fsanitize=undefined --test_env=ASAN_OPTIONS=detect_container_overflow=0
//
// (per_file_copt splits its flags at commas: one sanitizer per -fsanitize. Only the codec and this file are instrumented,
// so ASan's container-overflow check, which needs every user of a container instrumented, is off: litehtml's own static
// initializers trip it otherwise. Heap and stack overflows and uses after free are still caught.)
//
// The seeds are two built by hand (calc() lengths, text shadows: no corpus document's first message has them), the first
// messages of the client fixtures, and of corpus documents chosen for what they draw (images, paths, gradients, filters),
// each a message a fresh decoder takes. From a fixed seed it
// makes 200,000 inputs of one to three mutations each (bit flips, overwrites with telling bytes, truncations, splices of
// two seeds, inserted, deleted and repeated runs, widened varints, inflated counts, non-finite floats). Each must decode
// or be refused, never crash or trip a sanitizer; one that decodes must survive a second trip unchanged.
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <limits>
#include <random>
#include <sstream>
#include <string>
#include <variant>
#include <vector>

#include "Sources/Render/LayerTreeCodec.h"
#include "Sources/Render/RenderTree.h"
#include "Sources/Support/Errors.h"
#include "Tests/HostHarness.h"
#include "Tests/RenderHarness.h"
#include "Tests/TreeEquality.h"
#include "Tests/VirtualTime.h"
#include "Tests/wr_test.h"

namespace {

constexpr size_t kMutations = 200000;
constexpr size_t kLargestSeed = 256 * 1024;

std::vector<std::string> files(const char* var) {
    std::vector<std::string> out;
    std::istringstream paths(std::getenv(var) ? std::getenv(var) : "");
    for (std::string path; paths >> path;) {
        if (path.ends_with(".html")) {
            out.push_back(path);
        }
    }
    std::sort(out.begin(), out.end());
    return out;
}

std::string readFile(const std::string& path) {
    std::ifstream in(path, std::ios::binary);
    std::stringstream s;
    s << in.rdbuf();
    return s.str();
}

/// What a tree draws, for choosing seeds.
struct Features {
    bool image = false, path = false, gradient = false, filter = false, calc = false, shadow = false;
};

Features featuresOf(const wr::LayerTree& tree) {
    Features f;
    std::vector<const wr::Layer*> stack{&tree.root()};
    while (!stack.empty()) {
        const wr::Layer* layer = stack.back();
        stack.pop_back();
        f.filter |= !layer->filter.empty();
        for (const auto& step : layer->filter) {
            f.calc |= step.radius.is_calc() || step.x.is_calc() || step.y.is_calc();
        }
        for (const auto& entry : layer->entries) {
            if (const auto* child = std::get_if<std::unique_ptr<wr::Layer>>(&entry)) {
                stack.push_back(child->get());
                continue;
            }
            const auto& item = std::get<wr::PaintItem>(entry);
            f.image |= std::holds_alternative<wr::ImageItem>(item.payload);
            f.path |= std::holds_alternative<wr::PathItem>(item.payload) || std::holds_alternative<wr::ClipPathItem>(item.payload);
            f.gradient |= std::holds_alternative<wr::LinearGradientItem>(item.payload) || std::holds_alternative<wr::RadialGradientItem>(item.payload) ||
                          std::holds_alternative<wr::ConicGradientItem>(item.payload);
            if (const auto* text = std::get_if<wr::TextItem>(&item.payload); text && text->description) {
                f.shadow |= !text->description->extra_shadows.empty() || text->description->shadow_blur != 0;
                f.calc |= text->description->decoration_thickness.is_calc();
            }
        }
    }
    return f;
}

/// The first message a booted document sends, with what it draws; empty when it published nothing it can send.
std::pair<std::vector<uint8_t>, Features> firstMessage(const std::string& html) {
    wr::RenderOptions options;
    options.width = 360;
    wr_test::RenderEnv env(html, options, false, [](wr_test::HostEnv& e) {
        e.host().intlAnswer = wr_test::echoIntl;
    });
    wr_test::driveVirtualTime(env.env(), 500, {}, 1000000);
    const auto tree = env.render().layerTree();
    if (!tree) {
        return {};
    }
    wr::TreeEncoder encoder(env.host());
    wr::PublishInfo info;
    info.changedRects = env.render().changedRects();
    auto encoded = encoder.encode(tree, info);
    if (!std::holds_alternative<std::vector<uint8_t>>(encoded)) {
        return {};
    }
    return {std::get<std::vector<uint8_t>>(std::move(encoded)), featuresOf(*tree)};
}

/// calc(2px + 25% + max(1em, 3rem) × 1.5).
litehtml::css_length calcLength() {
    auto* child = new litehtml::calc_node();
    child->kind = litehtml::calc_node::max;
    child->terms.em = 1;
    child->terms.rem = 3;
    auto* root = new litehtml::calc_node();
    root->terms.px = 2;
    root->terms.percent = 25;
    root->children.emplace_back(1.5, litehtml::calc_ref(child));
    root->nodes = 2;
    litehtml::css_length length;
    length.set_calc(litehtml::calc_ref(root));
    return length;
}

/// What no corpus document's first message has: calc() lengths (a filter's, a decoration's) and text shadows.
std::vector<uint8_t> syntheticSeed(bool shadows) {
    wr_test::FakeRenderHost host;
    litehtml::font_description d;
    d.family = "sans-serif";
    d.size = 14;
    d.weight = 500;
    d.decoration_line = 1;
    d.decoration_thickness = calcLength();
    if (shadows) {
        d.shadow_blur = 2;
        d.shadow_color = litehtml::web_color(0, 0, 0, 128);
        d.extra_shadows.push_back({1, 1, 3, litehtml::web_color(255, 0, 0, 255)});
        d.extra_shadows.push_back({-1, 2, 0, litehtml::web_color(true)});
    }
    auto description = std::make_shared<const litehtml::font_description>(d);
    litehtml::font_metrics metrics;
    wr::TextItem text;
    text.text = "seed ✓";
    text.font = host.createFont(*description, metrics);
    text.description = description;
    text.shaped = host.shape(*text.font, text.text);
    text.pos = litehtml::position(4, 4, 80, 16);
    wr::PaintItem item;
    item.kind = wr::PaintItem::Kind::Text;
    item.payload = std::move(text);
    auto filter = std::make_unique<wr::Layer>();
    filter->kind = wr::Layer::Kind::Filter;
    litehtml::filter_function shadow;
    shadow.kind = litehtml::filter_function::drop_shadow;
    shadow.x = litehtml::css_length(2, litehtml::css_units_px);
    shadow.radius = calcLength();
    filter->filter.push_back(std::move(shadow));
    filter->entries.emplace_back(std::move(item));
    wr::Layer root;
    root.kind = wr::Layer::Kind::Root;
    root.box = litehtml::position(0, 0, 360, 100);
    root.entries.emplace_back(std::move(filter));
    auto tree = std::make_shared<const wr::LayerTree>(360.0, 100.0, std::move(root));
    wr::TreeEncoder encoder(host);
    return std::get<std::vector<uint8_t>>(encoder.encode(tree, {}));
}

std::vector<std::vector<uint8_t>> seeds() {
    std::vector<std::vector<uint8_t>> out = {syntheticSeed(false), syntheticSeed(true)};
    for (const auto& path : files("WR_FIXTURES")) {
        if (path.find("/0") != std::string::npos && out.size() < 7) {
            auto [bytes, features] = firstMessage(readFile(path));
            if (!bytes.empty() && bytes.size() <= kLargestSeed) {
                out.push_back(std::move(bytes));
            }
        }
    }
    // Up to five corpus documents for each feature, in path order, thirty in all.
    int image = 0, path = 0, gradient = 0, filter = 0, calc = 0, shadow = 0;
    for (const auto& file : files("WR_CORPUS_FILES")) {
        if (out.size() >= 37) {
            break;
        }
        auto [bytes, f] = firstMessage(readFile(file));
        if (bytes.empty() || bytes.size() > kLargestSeed) {
            continue;
        }
        const bool wanted = (f.image && image < 5) || (f.path && path < 5) || (f.gradient && gradient < 5) || (f.filter && filter < 5) ||
                            (f.calc && calc < 5) || (f.shadow && shadow < 5);
        if (!wanted) {
            continue;
        }
        image += f.image;
        path += f.path;
        gradient += f.gradient;
        filter += f.filter;
        calc += f.calc;
        shadow += f.shadow;
        out.push_back(std::move(bytes));
    }
    std::printf("  %zu seeds (corpus: images %d, paths %d, gradients %d, filters %d, calc %d, shadows %d)\n", out.size(), image, path, gradient,
                filter, calc, shadow);
    return out;
}

class Mutator {
public:
    explicit Mutator(const std::vector<std::vector<uint8_t>>& seeds) : m_seeds(seeds), m_random(20261113) {}

    std::vector<uint8_t> next() {
        std::vector<uint8_t> bytes = m_seeds[pick(m_seeds.size())];
        const int steps = 1 + int(pick(3));
        for (int k = 0; k < steps; k++) {
            mutate(bytes);
        }
        return bytes;
    }

private:
    size_t pick(size_t n) { return n == 0 ? 0 : std::uniform_int_distribution<size_t>(0, n - 1)(m_random); }

    void mutate(std::vector<uint8_t>& b) {
        static const uint8_t telling[] = {0x00, 0x01, 0x02, 0x0F, 0x10, 0x7F, 0x80, 0xC0, 0xED, 0xFE, 0xFF};
        if (b.empty()) {
            b.push_back(uint8_t(pick(256)));
            return;
        }
        const size_t at = pick(b.size());
        switch (pick(10)) {
        case 0:
            b[at] ^= uint8_t(1 << pick(8));
            break;
        case 1:
            b[at] = telling[pick(sizeof(telling))];
            break;
        case 2:
            b.resize(at);
            break;
        case 3: {
            const auto& other = m_seeds[pick(m_seeds.size())];
            const size_t from = pick(other.size());
            b.resize(at);
            b.insert(b.end(), other.begin() + long(from), other.end());
            break;
        }
        case 4:
            for (size_t n = 1 + pick(8); n > 0; n--) {
                b.insert(b.begin() + long(at), uint8_t(pick(256)));
            }
            break;
        case 5:
            b.erase(b.begin() + long(at), b.begin() + long(std::min(b.size(), at + 1 + pick(16))));
            break;
        case 6: {
            // A varint one byte wider: a continuation bit set, a zero byte after it.
            b[at] |= 0x80;
            b.insert(b.begin() + long(at) + 1, 0x00);
            break;
        }
        case 7: {
            // A count inflated to 2^28 - 1 or so.
            const uint8_t big[] = {0xFF, 0xFF, 0xFF, 0x7F};
            b[at] = 0x7F;
            if (pick(2)) {
                b.insert(b.begin() + long(at), big, big + 4);
            }
            break;
        }
        case 8: {
            static const float bad[] = {std::numeric_limits<float>::quiet_NaN(), std::numeric_limits<float>::infinity(), -0.0f, 3.4e38f, 1e-45f};
            if (at + 4 <= b.size()) {
                std::memcpy(b.data() + at, &bad[pick(5)], 4);
            }
            break;
        }
        default: {
            const size_t length = std::min(b.size() - at, 1 + pick(32));
            std::vector<uint8_t> run(b.begin() + long(at), b.begin() + long(at + length));
            b.insert(b.begin() + long(at), run.begin(), run.end());
            break;
        }
        }
    }

    const std::vector<std::vector<uint8_t>>& m_seeds;
    std::mt19937_64 m_random;
};

} // namespace

WR_TEST(mutationsNeverCrash) {
    const auto inputs = seeds();
    CHECK(inputs.size() >= 20);
    // Every seed decodes as it is.
    for (const auto& seed : inputs) {
        wr_test::FakeRenderHost host;
        wr::TreeDecoder decoder(host);
        CHECK(std::holds_alternative<wr::DecodedPublish>(decoder.decode(seed.data(), seed.size())));
    }
    Mutator mutator(inputs);
    size_t decoded = 0, refused = 0, unstable = 0;
    for (size_t k = 0; k < kMutations; k++) {
        const auto bytes = mutator.next();
        wr_test::FakeRenderHost host;
        wr::TreeDecoder decoder(host);
        auto result = decoder.decode(bytes.data(), bytes.size());
        if (std::holds_alternative<wr::DecodeError>(result)) {
            refused++;
            continue;
        }
        decoded++;
        // A tree that decoded crosses again unchanged.
        const auto& publish = std::get<wr::DecodedPublish>(result);
        if (!publish.tree) {
            continue;
        }
        wr::TreeEncoder encoder(host);
        auto again = encoder.encode(publish.tree, publish.info);
        if (!std::holds_alternative<std::vector<uint8_t>>(again)) {
            unstable++;
            std::printf("  input %zu decoded but does not encode again: %s\n", k, std::get<wr::EncodeFailure>(again).limit.c_str());
            continue;
        }
        const auto& second = std::get<std::vector<uint8_t>>(again);
        wr_test::FakeRenderHost other;
        wr::TreeDecoder secondDecoder(other);
        auto secondResult = secondDecoder.decode(second.data(), second.size());
        std::string where;
        if (!std::holds_alternative<wr::DecodedPublish>(secondResult) || !std::get<wr::DecodedPublish>(secondResult).tree ||
            !wr_test::sameTree(*publish.tree, host, *std::get<wr::DecodedPublish>(secondResult).tree, other, &where)) {
            unstable++;
            std::printf("  input %zu does not survive a second trip: %s\n", k, where.c_str());
        }
    }
    std::printf("  %zu inputs: %zu decoded, %zu refused, %zu unstable\n", kMutations, decoded, refused, unstable);
    CHECK_EQ(unstable, size_t(0));
    CHECK(refused > 0 && decoded > 0);
}
