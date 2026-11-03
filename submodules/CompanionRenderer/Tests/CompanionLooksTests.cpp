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
    std::string id, model, materials;
    std::map<std::string, std::string> clips;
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
        Figure figure{field(text, "id"), field(text, "model"), field(text, "materials"), {}};
        for (const char* key : {"utyan_idle", "utyan_hey", "utyan_kiss"}) {
            figure.clips[key] = field(clips, key);
        }
        result.push_back(figure);
    }
    return result;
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
    CHECK_TRUE((ids == std::vector<std::string>{"regular", "chubby", "muscular", "classic", "baby"}));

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
    if (heights.count("regular") && heights.count("muscular")) {
        CHECK_TRUE(heights["muscular"] > heights["regular"] * 1.1f);
    }
    std::printf(failures ? "FAILED %d\n" : "ALL OK\n", failures);
    return failures ? 1 : 0;
}
