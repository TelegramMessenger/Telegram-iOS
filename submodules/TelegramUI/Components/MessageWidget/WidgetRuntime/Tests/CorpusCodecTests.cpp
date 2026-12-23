// Every corpus document's publishes round-trip through the layer-tree codec (M3 of the Enhanced Security extension plan):
//
//   ./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/MessageWidget/WidgetRuntime:WidgetRuntimeCorpusCodecTests --test_output=all
//
// Each document runs as CorpusIncrementalTests runs it (width 360, the boot, 3 s of virtual time, a 6 × 4 grid of taps
// 300 ms apart, 120 frames). Every tree it publishes (each flush's, through the flush probe, and the boot's and canvas
// repaints', which the probe does not see, read after every step) is encoded as the runtime extension would send it and
// decoded as the app would, one encoder and one decoder per document, and must come back the same (TreeEquality.h). It
// prints the messages' sizes and the largest values the trees reach against CodecLimits.
#include <pthread.h>
#include <time.h>
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <set>
#include <sstream>
#include <string>
#include <variant>
#include <vector>

#include "Sources/Host/HostState.h"
#include "Sources/Render/LayerTreeCodec.h"
#include "Sources/Render/RenderTree.h"
#include "Sources/Support/Errors.h"
#include "Tests/HostHarness.h"
#include "Tests/RenderHarness.h"
#include "Tests/TreeEquality.h"
#include "Tests/VirtualTime.h"
#include "Tests/wr_test.h"

namespace {

constexpr double kWidth = 360;

std::vector<std::string> files() {
    std::vector<std::string> out;
    for (const char* var : {"WR_CORPUS_FILES", "WR_FIXTURES"}) {
        std::istringstream paths(std::getenv(var) ? std::getenv(var) : "");
        for (std::string path; paths >> path;) {
            if (path.ends_with(".html")) {
                out.push_back(path);
            }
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

/// The largest values the trees reach, against CodecLimits.
struct Reach {
    size_t items = 0, depth = 0, glyphs = 0, textBytes = 0, pathOps = 0, stops = 0, fonts = 0;
    float fontSize = 0;
    /// Layers of a kind on one path from the root: Isolated (the painter's draw_isolated, an offscreen per level), Filter
    /// or Isolated (the painter's callbacks), and Groups below opacity 1 (a transparency layer per level).
    size_t isolatedDepth = 0, callbackDepth = 0, transparentDepth = 0;

    void take(const wr::LayerTree& tree) {
        size_t glyphCount = 0;
        std::set<const litehtml::font_description*> descriptions;
        struct Frame {
            const wr::Layer* layer;
            size_t depth;
            size_t isolated = 0, callbacks = 0, transparent = 0;
        };
        std::vector<Frame> stack{{&tree.root(), 1}};
        items = std::max(items, tree.itemCount());
        while (!stack.empty()) {
            const Frame frame = stack.back();
            stack.pop_back();
            depth = std::max(depth, frame.depth);
            isolatedDepth = std::max(isolatedDepth, frame.isolated);
            callbackDepth = std::max(callbackDepth, frame.callbacks);
            transparentDepth = std::max(transparentDepth, frame.transparent);
            for (const auto& entry : frame.layer->entries) {
                if (const auto* child = std::get_if<std::unique_ptr<wr::Layer>>(&entry)) {
                    const wr::Layer& c = **child;
                    const bool isolated = c.kind == wr::Layer::Kind::Isolated;
                    const bool callback = isolated || c.kind == wr::Layer::Kind::Filter;
                    const bool transparent = c.kind == wr::Layer::Kind::Group && c.group.opacity < 1;
                    stack.push_back({child->get(), frame.depth + 1, frame.isolated + (isolated ? 1 : 0), frame.callbacks + (callback ? 1 : 0),
                                     frame.transparent + (transparent ? 1 : 0)});
                    continue;
                }
                const auto& item = std::get<wr::PaintItem>(entry);
                if (const auto* text = std::get_if<wr::TextItem>(&item.payload)) {
                    glyphCount += text->shaped.glyphs.size();
                    textBytes = std::max(textBytes, text->text.size());
                    if (text->description) {
                        descriptions.insert(text->description.get());
                        fontSize = std::max(fontSize, float(text->description->size));
                    }
                } else if (const auto* path = std::get_if<wr::PathItem>(&item.payload)) {
                    pathOps = std::max(pathOps, path->path.ops.size());
                } else if (const auto* g = std::get_if<wr::LinearGradientItem>(&item.payload)) {
                    stops = std::max(stops, g->gradient.color_points.size());
                } else if (const auto* g = std::get_if<wr::RadialGradientItem>(&item.payload)) {
                    stops = std::max(stops, g->gradient.color_points.size());
                } else if (const auto* g = std::get_if<wr::ConicGradientItem>(&item.payload)) {
                    stops = std::max(stops, g->gradient.color_points.size());
                }
            }
        }
        glyphs = std::max(glyphs, glyphCount);
        fonts = std::max(fonts, descriptions.size());
    }
};

struct Tally {
    size_t documents = 0, messages = 0, unchanged = 0;
    /// The paint limit re-applied: the largest counts of documents the runtime never stopped for paint, and how many it did.
    uint32_t filters = 0, shadows = 0, backdrops = 0;
    size_t paintStopped = 0;
    std::vector<size_t> structure, pixels;
    std::vector<std::string> failures;
    Reach reach;
};

/// The extension's encoder and the app's decoder for one document, checking every tree the document publishes.
class CodecCheck final : public wr::RenderTree::FlushProbe {
public:
    CodecCheck(wr_test::FakeRenderHost& extensionHost, Tally& tally, std::string name) :
        m_extensionHost(extensionHost), m_encoder(extensionHost), m_decoder(m_appHost), m_tally(tally), m_name(std::move(name)) {}

    void beforeFlush(const wr::RenderTree&) override {}
    void afterPublish(const wr::RenderTree& tree) override { check(tree); }

    void check(const wr::RenderTree& tree) {
        const auto current = tree.layerTree();
        if (!current || current == m_last || m_failed) {
            return;
        }
        m_last = current;
        wr::PublishInfo info;
        info.changedRects = tree.changedRects();
        if (const auto size = tree.contentSize()) {
            info.contentWidth = size->width;
            info.contentHeight = size->height;
        }
        auto encoded = m_encoder.encode(current, info);
        if (const auto* failure = std::get_if<wr::EncodeFailure>(&encoded)) {
            // What the tree reaches, and any non-finite number its dump prints, to say why.
            Reach reach;
            reach.take(*current);
            std::string detail = " (depth " + std::to_string(reach.depth) + ", stops " + std::to_string(reach.stops) + ")";
            std::istringstream dump(current->dump());
            int shown = 0;
            for (std::string line; std::getline(dump, line) && shown < 3;) {
                if (line.find("nan") != std::string::npos || line.find("inf") != std::string::npos) {
                    detail += "\n      " + line.substr(line.find_first_not_of(' '), 300);
                    shown++;
                }
            }
            return fail("does not encode: " + failure->limit + detail);
        }
        const auto& bytes = std::get<std::vector<uint8_t>>(encoded);
        auto decoded = m_decoder.decode(bytes.data(), bytes.size());
        if (const auto* error = std::get_if<wr::DecodeError>(&decoded)) {
            return fail("does not decode at " + std::to_string(error->offset) + ": " + error->what);
        }
        const auto& publish = std::get<wr::DecodedPublish>(decoded);
        std::string where;
        if (!publish.tree || !wr_test::sameTree(*current, m_extensionHost, *publish.tree, m_appHost, &where)) {
            return fail("differs: " + where);
        }
        m_filters = std::max(m_filters, publish.filterLayers);
        m_shadows = std::max(m_shadows, publish.blurredShadows);
        m_backdrops = std::max(m_backdrops, publish.backdrops);
        m_overPaintLimit = m_overPaintLimit || publish.overPaintLimit;
        m_tally.messages++;
        m_tally.structure.push_back(bytes.size() - publish.pixelBytes);
        if (publish.pixelBytes) {
            m_tally.pixels.push_back(publish.pixelBytes);
        }
        m_tally.reach.take(*current);
        // The message a task with nothing new sends.
        auto unchanged = m_encoder.encode(nullptr, info);
        const auto& none = std::get<std::vector<uint8_t>>(unchanged);
        auto again = m_decoder.decode(none.data(), none.size());
        if (std::holds_alternative<wr::DecodeError>(again) || std::get<wr::DecodedPublish>(again).tree) {
            return fail("an unchanged message does not decode as unchanged");
        }
        m_tally.unchanged++;
    }

    /// After the run: a document the runtime never stopped for paint is never past the decoder's paint limit.
    void finish(bool paintStopped) {
        if (paintStopped) {
            m_tally.paintStopped++;
            return;
        }
        m_tally.filters = std::max(m_tally.filters, m_filters);
        m_tally.shadows = std::max(m_tally.shadows, m_shadows);
        m_tally.backdrops = std::max(m_tally.backdrops, m_backdrops);
        if (m_overPaintLimit) {
            fail("past the decoder's paint limit (filters " + std::to_string(m_filters) + ", blurred shadows " + std::to_string(m_shadows) +
                 ", backdrops " + std::to_string(m_backdrops) + "), never stopped by the runtime's");
        }
    }

private:
    void fail(const std::string& what) {
        m_failed = true;
        m_tally.failures.push_back(m_name + ": " + what);
    }

    wr_test::FakeRenderHost& m_extensionHost;
    wr_test::FakeRenderHost m_appHost;
    wr::TreeEncoder m_encoder;
    wr::TreeDecoder m_decoder;
    Tally& m_tally;
    std::string m_name;
    std::shared_ptr<const wr::LayerTree> m_last;
    bool m_failed = false;
    uint32_t m_filters = 0, m_shadows = 0, m_backdrops = 0;
    bool m_overPaintLimit = false;
};

void run(const std::string& html, const std::string& name, Tally& tally) {
    wr::RenderOptions options;
    options.width = kWidth;
    wr_test::RenderEnv env(html, options, false, [](wr_test::HostEnv& e) {
        e.host().intlAnswer = wr_test::echoIntl;
    });
    CodecCheck check(env.host(), tally, name);
    env.render().setFlushProbeForTesting(&check);
    wr::Runtime& runtime = env.env().runtime();
    const auto running = [&] { return runtime.stopReason() == wr::StopReason::None; };
    if (wr_test::driveVirtualTime(env.env(), 0, {}, 1000000) != wr_test::DriveEnd::StepLimit && running()) {
        check.check(env.render());
        wr_test::driveVirtualTime(env.env(), 3000, {}, 1000000);
    }
    check.check(env.render());
    const auto size = env.render().contentSize();
    const double height = size ? size->height : 300;
    wr::HostState& host = wr::HostState::of(env.ctx());
    for (int row = 0; row < 6 && running(); row++) {
        for (int column = 0; column < 4 && running(); column++) {
            const double x = 45 + 90 * column, y = (row + 0.5) * height / 6;
            try {
                host.pointer(env.ctx(), wr::PointerPhase::Down, x, y, 7, true);
                host.pointer(env.ctx(), wr::PointerPhase::Up, x, y, 7, true);
            } catch (const wr::Aborted&) {
            }
            wr_test::driveVirtualTime(env.env(), env.env().host().now + 300, {}, 1000000);
            check.check(env.render());
        }
    }
    for (int frame = 0; frame < 120 && running(); frame++) {
        try {
            env.env().frame(1000.0 / 60.0);
        } catch (const wr::Aborted&) {
        }
        check.check(env.render());
    }
    env.render().setFlushProbeForTesting(nullptr);
    check.finish(runtime.paintStopped());
    tally.documents++;
}

size_t percentile(std::vector<size_t> values, double p) {
    if (values.empty()) {
        return 0;
    }
    std::sort(values.begin(), values.end());
    return values[std::min(values.size() - 1, size_t(p * double(values.size() - 1) + 0.5))];
}

} // namespace

WR_TEST(everyCorpusPublishRoundTrips) {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    setenv("TZ", "Asia/Tokyo", 1);
    tzset();
    const std::vector<std::string> paths = files();
    CHECK(paths.size() >= 300);
    Tally tally;
    for (const std::string& path : paths) {
        run(readFile(path), path.substr(path.rfind('/') + 1), tally);
    }
    std::printf("  %zu documents, %zu trees sent (each also as \"unchanged\": %zu)\n", tally.documents, tally.messages, tally.unchanged);
    std::printf("  structure bytes: p50 %zu, p90 %zu, p99 %zu, max %zu\n", percentile(tally.structure, 0.5), percentile(tally.structure, 0.9),
                percentile(tally.structure, 0.99), percentile(tally.structure, 1.0));
    std::printf("  pixel bytes (%zu messages with new images): p50 %zu, max %zu\n", tally.pixels.size(), percentile(tally.pixels, 0.5),
                percentile(tally.pixels, 1.0));
    const auto& r = tally.reach;
    std::printf("  largest: items %zu, depth %zu, glyphs %zu, text bytes %zu, path ops %zu, stops %zu, fonts %zu, font size %g\n", r.items, r.depth,
                r.glyphs, r.textBytes, r.pathOps, r.stops, r.fonts, double(r.fontSize));
    std::printf("  nested on one path: isolated %zu, filter or isolated %zu, groups below opacity 1 %zu\n", r.isolatedDepth, r.callbackDepth,
                r.transparentDepth);
    std::printf("  paint: largest filters %u, blurred shadows %u, backdrops %u (documents the runtime never stopped for paint; %zu it did)\n",
                tally.filters, tally.shadows, tally.backdrops, tally.paintStopped);
    for (size_t k = 0; k < std::min<size_t>(tally.failures.size(), 30); k++) {
        std::printf("  %s\n", tally.failures[k].c_str());
    }
    CHECK(tally.failures.empty());
    CHECK(tally.messages >= tally.documents);
}
