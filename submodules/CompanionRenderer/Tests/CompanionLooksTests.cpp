// Host test for the exported looks: every figure in utyan_looks.json loads, plays its own clips, wears the tuft,
// has every morph CompanionBehavior drives, and keeps its real size against the regular duck (the muscular one is
// taller; the others are about the regular duck's height).
// Run: ./build-input/bazel-9.2.0-darwin-arm64 test //submodules/CompanionRenderer:CompanionLooksTests --test_output=all
#include "CharacterInstance.hpp"
#include <cstdio>
#include <fstream>
#include <map>
#include <regex>
#include <sstream>
#include <vector>

using namespace gift;

static int failures = 0;
#define CHECK_TRUE(x) do { if (!(x)) { std::printf("FAIL %s:%d %s\n", __FILE__, __LINE__, #x); failures++; } } while (0)

namespace {

struct Figure {
    std::string id, gender, model, materials, thumbnail;
    std::map<std::string, std::string> clips;
};

struct Hair {
    std::string id, gender, item, materials, thumbnail;
};

std::string readFile(const std::string& path) {
    std::ifstream file(path, std::ios::binary);
    std::stringstream stream;
    stream << file.rdbuf();
    return stream.str();
}

std::string field(const std::string& object, const std::string& name) {
    std::smatch match;
    if (std::regex_search(object, match, std::regex("\"" + name + "\"\\s*:\\s*\"([^\"]*)\""))) {
        return match[1];
    }
    return {};
}

// The manifest's figure objects, read without a JSON library: each figure object is flat but for its "clips".
std::vector<Figure> figures(const std::string& manifest) {
    std::vector<Figure> result;
    auto start = manifest.find("\"figures\"");
    auto end = manifest.find("\"hairs\"");
    if (start == std::string::npos) return result;
    std::string list = manifest.substr(start, end == std::string::npos ? std::string::npos : end - start);
    std::regex object("\\{[^{}]*\"clips\"\\s*:\\s*\\{([^{}]*)\\}[^{}]*\\}");
    for (auto it = std::sregex_iterator(list.begin(), list.end(), object); it != std::sregex_iterator(); ++it) {
        std::string text = (*it)[0], clips = (*it)[1];
        Figure figure{field(text, "id"), field(text, "gender"), field(text, "model"), field(text, "materials"),
                      field(text, "thumbnail"), {}};
        for (const char* key : {"utyan_idle", "utyan_hey", "utyan_kiss"}) {
            figure.clips[key] = field(clips, key);
        }
        result.push_back(figure);
    }
    return result;
}

std::vector<Hair> hairs(const std::string& manifest) {
    std::vector<Hair> result;
    auto start = manifest.find("\"hairs\"");
    if (start == std::string::npos) return result;
    std::string list = manifest.substr(start);
    std::regex object("\\{[^{}]*\"clips\"\\s*:\\s*\\{[^{}]*\\}[^{}]*\\}");
    for (auto it = std::sregex_iterator(list.begin(), list.end(), object); it != std::sregex_iterator(); ++it) {
        std::string text = (*it)[0];
        result.push_back({field(text, "id"), field(text, "gender"), field(text, "item"), field(text, "materials"),
                          field(text, "thumbnail")});
    }
    return result;
}

// A PNG's size from its IHDR chunk; {0, 0} when the file is not a PNG.
std::pair<uint32_t, uint32_t> pngSize(const std::string& path) {
    std::string bytes = readFile(path);
    if (bytes.size() < 24 || bytes.compare(1, 3, "PNG") != 0) return {0, 0};
    auto be = [&](size_t at) { return uint32_t((uint8_t)bytes[at]) << 24 | uint32_t((uint8_t)bytes[at + 1]) << 16 |
                                      uint32_t((uint8_t)bytes[at + 2]) << 8 | uint32_t((uint8_t)bytes[at + 3]); };
    return {be(16), be(20)};
}

float height(const Bounds& bounds) { return bounds.max.y - bounds.min.y; }

}

int main(int argc, char** argv) {
    std::string directory = argc > 1 ? argv[1] : "submodules/CompanionRenderer/Resources";
    std::string manifest = readFile(directory + "/utyan_looks.json");
    CHECK_TRUE(!manifest.empty());
    auto list = figures(manifest);
    std::vector<std::string> ids;
    for (const auto& figure : list) ids.push_back(figure.id);
    CHECK_TRUE((ids == std::vector<std::string>{"regular", "babyboy", "chubby", "muscular", "classic", "baby"}));

    AssetLibrary library;
    std::map<std::string, float> heights;
    for (const auto& figure : list) {
        std::printf("figure %s\n", figure.id.c_str());
        try {
            CharacterInstance c;
            c.setModel(library.model(directory + "/" + figure.model, false));
            c.applyMaterials(library.materials(directory + "/" + figure.materials));
            c.play(library.animation(directory + "/" + figure.clips.at("utyan_idle") + ".animation.glb"), false);
            c.playOnce(library.animation(directory + "/" + figure.clips.at("utyan_hey") + ".animation.glb"), .2f, .35f);
            c.advance(1.0f);
            c.evaluate();
            c.playOnce(library.animation(directory + "/" + figure.clips.at("utyan_kiss") + ".animation.glb"), .2f, .35f);
            c.attach("hair", library.item(directory + "/utyan_tuft.item.glb", false));
            c.advance(0.5f);
            c.evaluate();
            for (const char* eye : {"mesh/eye.L", "mesh/eye.R"}) {
                for (const char* morph : {"open", "shoke", "closed_t", "closed_h"}) c.setExpression(eye, morph, 1, 8);
            }
            for (const char* beak : {"mesh/beak", "mesh/beak.mouth"}) {
                for (const char* morph : {"loool", "closed", "long", "oops", "shoke", "u"}) c.setExpression(beak, morph, 1, 8);
            }
            CHECK_TRUE(c.nodeIndex("bone/beak") >= 0);
            heights[figure.id] = height(c.model->data->animationBounds);
        } catch (const std::exception& e) {
            std::printf("FAIL %s: %s\n", figure.id.c_str(), e.what());
            failures++;
        }
    }
    for (const auto& [id, value] : heights) std::printf("height %s %.3f\n", id.c_str(), value);

    auto hairList = hairs(manifest);
    std::vector<std::string> hairIds;
    for (const auto& hair : hairList) hairIds.push_back(hair.id);
    CHECK_TRUE((hairIds == std::vector<std::string>{"tuft", "ponytail", "sideswept", "sideponytail", "softsweep", "doublebuns"}));
    Vec3 tuftCenter{};
    for (const auto& hair : hairList) {
        if (hair.id == "tuft") tuftCenter = library.item(directory + "/" + hair.item, false)->data->animationBounds.center();
    }
    for (const auto& hair : hairList) {
        CHECK_TRUE(pngSize(directory + "/" + hair.thumbnail) == std::make_pair(192u, 192u));
        try {
            auto item = library.item(directory + "/" + hair.item, false);
            // Every hairstyle hangs off the beak like the tuft; one far from it hangs from the wrong place (a side
            // ponytail's center is about 1.9 away; a misplaced part is several units off).
            Vec3 offset = item->data->animationBounds.center() - tuftCenter;
            std::printf("hair %s offset from the tuft %.2f\n", hair.id.c_str(), length(offset));
            CHECK_TRUE(length(offset) < 2.5f);
            for (const auto& figure : list) {
                if (figure.gender != hair.gender) continue;
                CharacterInstance c;
                c.setModel(library.model(directory + "/" + figure.model, false));
                c.attach("hair", item);
                c.applyItemMaterials("hair", library.materials(directory + "/" + hair.materials));
                c.play(library.animation(directory + "/" + figure.clips.at("utyan_idle") + ".animation.glb"), false);
                c.advance(0.1f);
                c.evaluate();
            }
        } catch (const std::exception& e) {
            std::printf("FAIL hair %s: %s\n", hair.id.c_str(), e.what());
            failures++;
        }
    }
    for (const auto& figure : list) {
        CHECK_TRUE(pngSize(directory + "/" + figure.thumbnail) == std::make_pair(192u, 192u));
    }
    if (heights.count("regular") && heights.count("muscular")) {
        CHECK_TRUE(heights["muscular"] > heights["regular"] * 1.1f);
    }
    // The wings turn with the head-weighted body, about the neck: a procedural look (a glance, the caret) must not
    // turn the body through rigid wings. The shoulder is carried around, not only turned.
    try {
        auto shoulder = [&](float yaw, float pitch) {
            CharacterInstance c;
            c.setModel(library.model(directory + "/utyan.model.glb", false));
            c.play(library.animation(directory + "/utyan_idle.animation.glb"), false);
            c.liveliness.targetYaw = yaw;
            c.liveliness.targetPitch = pitch;
            c.liveliness.targetLook = 1.0f;
            for (int k = 0; k < 120; k++) c.advance(1.0f / 30.0f);
            c.evaluate();
            const auto& m = c.body.pose.world[c.nodeIndex("bone/hand.L")].m;
            return std::make_pair(Vec3{m[0], m[1], m[2]}, Vec3{m[12], m[13], m[14]});
        };
        auto moved = [](std::pair<Vec3, Vec3> a, std::pair<Vec3, Vec3> b) {
            return std::max(length(a.first - b.first), length(a.second - b.second));
        };
        auto still = shoulder(0, 0);
        std::printf("shoulder moves by %.3f turned, %.3f tilted\n", moved(shoulder(0.4f, 0), still), moved(shoulder(0, -0.4f), still));
        CHECK_TRUE(moved(shoulder(0.4f, 0), still) > 0.05f);
        CHECK_TRUE(moved(shoulder(0, -0.4f), still) > 0.05f);
    } catch (const std::exception& e) {
        std::printf("FAIL shoulders: %s\n", e.what());
        failures++;
    }
    // At rest the wings hang level with the body under them: the idle clip rolls the neck they hang from by 3°
    // against the head, which the body mostly follows, and that must not tilt them (one up, one down).
    try {
        for (const auto& figure : list) {
            CharacterInstance c;
            c.setModel(library.model(directory + "/" + figure.model, false));
            c.play(library.animation(directory + "/" + figure.clips.at("utyan_idle") + ".animation.glb"), false);
            c.advance(0.1f);
            c.evaluate();
            const auto& skin = c.model->data->skinData()[0];
            auto roll = [&](const char* id) {
                int node = c.nodeIndex(id), joint = -1;
                for (size_t k = 0; k < skin.joints.size(); k++) if (skin.joints[k] == node) joint = int(k);
                Mat4 m = c.body.pose.world[node] * skin.inverseBind[joint];
                Vec3 a = point(m, Vec3{1, 1, 0}), b = point(m, Vec3{-1, 1, 0});
                return std::atan2(a.y - b.y, a.x - b.x) * 57.3f;
            };
            std::printf("wings of %s roll %.1f°, the head %.1f°\n", figure.id.c_str(), roll("bone/hand.L"), roll("bone/head"));
            CHECK_TRUE(std::abs(roll("bone/hand.L") - roll("bone/head")) < 1.0f);
            CHECK_TRUE(std::abs(roll("bone/hand.R") - roll("bone/head")) < 1.0f);
        }
    } catch (const std::exception& e) {
        std::printf("FAIL level wings: %s\n", e.what());
        failures++;
    }
    // Asset keys name GPU caches across every library in the process (a look is prepared in a library of its own).
    {
        AssetLibrary first, second;
        auto a = first.model(directory + "/utyan.model.glb", false);
        auto b = second.model(directory + "/utyan_muscular.model.glb", false);
        CHECK_TRUE(a->key != b->key);
    }
    // A look change keeps what the duck is doing: its face (by node and morph name), head turn and breathing.
    try {
        CharacterInstance from, to;
        from.setModel(library.model(directory + "/utyan.model.glb", false));
        from.setExpression("mesh/eye.L", "closed_t", 1, 1.2f);
        from.setExpression("mesh/beak", "closed", 1, 1.2f);
        from.advance(2.0f);
        from.liveliness.targetYaw = 0.3f;
        from.liveliness.targetIdle = 0.45f;
        to.setModel(library.model(directory + "/utyan_muscular.model.glb", false));
        to.adoptLiveState(from);
        CHECK_TRUE(to.expressions.size() == 2);
        for (const auto& e : to.expressions) {
            const auto& node = to.model->data->restNodes()[e.node];
            CHECK_TRUE((node.id == "mesh/eye.L" && node.morphIds[e.morph] == "closed_t") ||
                       (node.id == "mesh/beak" && node.morphIds[e.morph] == "closed"));
            CHECK_TRUE(e.target == 1.0f && e.current > 0.9f);
        }
        CHECK_TRUE(to.liveliness.targetYaw == 0.3f && to.liveliness.targetIdle == 0.45f);
        // A morph the new figure lacks is dropped, not an error.
        CharacterInstance lashes;
        lashes.setModel(library.model(directory + "/utyan.model.glb", false));
        lashes.adoptLiveState(to);
        CHECK_TRUE(lashes.expressions.size() == 2);
    } catch (const std::exception& e) {
        std::printf("FAIL adoptLiveState: %s\n", e.what());
        failures++;
    }
    std::printf(failures ? "FAILED %d\n" : "ALL OK\n", failures);
    return failures ? 1 : 0;
}
