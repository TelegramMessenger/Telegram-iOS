// widget-sandbox v0.1.1's Intl fixture as a protocol check: every case run as a widget would make it (Tests/IntlCases.js)
// over a host that knows only the fixture, answering a request with V8's answer to the fixture's request equal to it
// (compared as parsed JSON). A case passes only when the runtime sent exactly the request widget-sandbox's shim sends
// for that call and turned the answer into what a widget sees: what the glue answers is checked on its own, by
// //third-party/widget-sandbox:WidgetSandboxIntlTests, and end to end on iOS by WidgetRuntimeIOS's WRIntlCasesTests
// (the drift list's `ios` lines). Case mapping makes no request: it is the host's system ICU here.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <map>
#include <set>
#include <sstream>
#include <string>

#include "Tests/HostHarness.h"

using wr_test::HostEnv;

namespace {

std::string dataFile(const char* name) {
    const char* list = std::getenv("WR_INTL_CASES");
    std::istringstream paths(list ? list : "");
    std::string path;
    while (paths >> path) {
        if (path.size() >= std::string(name).size() && path.compare(path.size() - std::string(name).size(), std::string::npos, name) == 0) {
            std::ifstream in(path, std::ios::binary);
            std::stringstream s;
            s << in.rdbuf();
            return s.str();
        }
    }
    return std::string();
}

/// JSON with its object keys sorted, in a QuickJS context of its own (never the widget's, which is mid-call when a
/// request arrives).
/// A JSON text in one canonical form, the same for any text of the same value: objects' keys sorted, no whitespace,
/// strings re-escaped as JSON.stringify escapes them, numbers printed from their value. The fixture's requests and the
/// shim's are compared in it. Empty for a text that is not JSON.
class CanonicalJSON {
public:
    static std::string of(std::string_view text) {
        CanonicalJSON parser(text);
        std::string out;
        if (!parser.value(out)) {
            return std::string();
        }
        parser.space();
        return parser.m_at == text.size() ? out : std::string();
    }

private:
    explicit CanonicalJSON(std::string_view text) : m_text(text) {}

    void space() {
        while (m_at < m_text.size() && (m_text[m_at] == ' ' || m_text[m_at] == '\t' || m_text[m_at] == '\n' || m_text[m_at] == '\r')) {
            m_at++;
        }
    }
    bool take(char c) {
        space();
        if (m_at < m_text.size() && m_text[m_at] == c) {
            m_at++;
            return true;
        }
        return false;
    }
    bool literal(std::string_view word, std::string& out) {
        if (m_text.substr(m_at, word.size()) != word) {
            return false;
        }
        m_at += word.size();
        out += word;
        return true;
    }
    bool hex4(uint32_t& unit) {
        if (m_at + 4 > m_text.size()) {
            return false;
        }
        unit = 0;
        for (int i = 0; i < 4; i++) {
            const char c = m_text[m_at++];
            const int digit = c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1;
            if (digit < 0) {
                return false;
            }
            unit = unit * 16 + uint32_t(digit);
        }
        return true;
    }
    static void appendUTF8(std::string& out, uint32_t c) {
        if (c < 0x80) {
            out += char(c);
        } else if (c < 0x800) {
            out += char(0xC0 | (c >> 6));
            out += char(0x80 | (c & 0x3F));
        } else if (c < 0x10000) {
            out += char(0xE0 | (c >> 12));
            out += char(0x80 | ((c >> 6) & 0x3F));
            out += char(0x80 | (c & 0x3F));
        } else {
            out += char(0xF0 | (c >> 18));
            out += char(0x80 | ((c >> 12) & 0x3F));
            out += char(0x80 | ((c >> 6) & 0x3F));
            out += char(0x80 | (c & 0x3F));
        }
    }
    /// One character as JSON.stringify writes it: `"` and `\` escaped, controls as their short or \u escape, a lone
    /// surrogate as its \u escape, anything else as UTF-8.
    static void emit(std::string& out, uint32_t c) {
        char escape[8];
        switch (c) {
        case '"': out += "\\\""; return;
        case '\\': out += "\\\\"; return;
        case '\b': out += "\\b"; return;
        case '\f': out += "\\f"; return;
        case '\n': out += "\\n"; return;
        case '\r': out += "\\r"; return;
        case '\t': out += "\\t"; return;
        default: break;
        }
        if (c < 0x20 || (c >= 0xD800 && c < 0xE000)) {
            std::snprintf(escape, sizeof(escape), "\\u%04x", unsigned(c));
            out += escape;
        } else {
            appendUTF8(out, c);
        }
    }
    /// A string, written as JSON.stringify writes its value.
    bool string(std::string& out) {
        if (!take('"')) {
            return false;
        }
        out += '"';
        while (true) {
            if (m_at >= m_text.size()) {
                return false;
            }
            const unsigned char c = (unsigned char)m_text[m_at++];
            if (c == '"') {
                break;
            }
            if (c != '\\') {
                // Raw UTF-8 passes as it is; a raw control is not JSON, but is written as its escape.
                if (c < 0x20) {
                    emit(out, c);
                } else {
                    out += char(c);
                }
                continue;
            }
            if (m_at >= m_text.size()) {
                return false;
            }
            const char e = m_text[m_at++];
            uint32_t unit = 0;
            switch (e) {
            case '"': emit(out, '"'); break;
            case '\\': emit(out, '\\'); break;
            case '/': emit(out, '/'); break;
            case 'b': emit(out, '\b'); break;
            case 'f': emit(out, '\f'); break;
            case 'n': emit(out, '\n'); break;
            case 'r': emit(out, '\r'); break;
            case 't': emit(out, '\t'); break;
            case 'u':
                if (!hex4(unit)) {
                    return false;
                }
                if (unit >= 0xD800 && unit < 0xDC00 && m_text.substr(m_at, 2) == "\\u") {
                    const size_t back = m_at;
                    m_at += 2;
                    uint32_t low = 0;
                    if (hex4(low) && low >= 0xDC00 && low < 0xE000) {
                        emit(out, 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00));
                        break;
                    }
                    m_at = back;
                }
                emit(out, unit);
                break;
            default:
                return false;
            }
        }
        out += '"';
        return true;
    }
    bool number(std::string& out) {
        const size_t begin = m_at;
        while (m_at < m_text.size() && std::strchr("+-.0123456789eE", m_text[m_at])) {
            m_at++;
        }
        if (m_at == begin) {
            return false;
        }
        const std::string token(m_text.substr(begin, m_at - begin));
        char* end = nullptr;
        const double value = std::strtod(token.c_str(), &end);
        if (end != token.c_str() + token.size()) {
            return false;
        }
        char printed[32];
        std::snprintf(printed, sizeof(printed), "%.17g", value == 0 ? 0.0 : value);
        out += printed;
        return true;
    }
    bool value(std::string& out) {
        space();
        if (m_at >= m_text.size()) {
            return false;
        }
        const char c = m_text[m_at];
        if (c == '"') {
            return string(out);
        }
        if (c == '[') {
            m_at++;
            out += '[';
            if (take(']')) {
                out += ']';
                return true;
            }
            do {
                if (out.back() != '[') {
                    out += ',';
                }
                if (!value(out)) {
                    return false;
                }
            } while (take(','));
            out += ']';
            return take(']');
        }
        if (c == '{') {
            m_at++;
            std::map<std::string, std::string> members;
            if (!take('}')) {
                do {
                    std::string key;
                    std::string member;
                    if (!string(key) || !take(':') || !value(member)) {
                        return false;
                    }
                    members[key] = member;
                } while (take(','));
                if (!take('}')) {
                    return false;
                }
            }
            out += '{';
            for (const auto& [key, member] : members) {
                if (out.back() != '{') {
                    out += ',';
                }
                out += key;
                out += ':';
                out += member;
            }
            out += '}';
            return true;
        }
        return literal("true", out) || literal("false", out) || literal("null", out) || number(out);
    }

    std::string_view m_text;
    size_t m_at = 0;
};

} // namespace

WR_TEST(testTheRuntimeSpeaksTheShimsProtocol) {
    HostEnv env;
    const std::string fixture = dataFile("intl-cases.json");
    const std::string script = dataFile("IntlCases.js");
    CHECK(!fixture.empty() && !script.empty());
    wr::Cx* ctx = env.ctx();
    ctx->set(ctx->globalObject(), "intlCasesText", ctx->string(wr::String::fromUTF8(ctx, fixture)));
    // Each case's request and V8's answer as the glue's text: a string as it is, parts and options as JSON.
    CHECK_EQ(env.eval("var intlCasesAnswers = JSON.parse(intlCasesText).cases.map(c => [JSON.stringify(c.request),"
                      " typeof c.expected === 'string' ? c.expected : JSON.stringify(c.expected)]); intlCasesAnswers.length > 100"),
             std::string("true"));
    std::map<std::string, std::string> answers;
    {
        const wr::Local list = ctx->get(ctx->globalObject(), "intlCasesAnswers");
        const uint32_t length = uint32_t(ctx->toInt64(ctx->get(list, "length")));
        for (uint32_t i = 0; i < length; i++) {
            const wr::Local pair = ctx->get(list, i);
            answers[CanonicalJSON::of(ctx->toString(ctx->get(pair, 0u)).utf8())] = ctx->toString(ctx->get(pair, 1u)).utf8();
        }
        env.eval("intlCasesAnswers = undefined");
    }
    CHECK(answers.size() > 100);
    std::set<std::string> unknown;
    env.host().intlAnswer = [&](std::string_view request) {
        auto found = answers.find(CanonicalJSON::of(request));
        if (found == answers.end()) {
            unknown.insert(std::string(request));
            return std::string();
        }
        return found->second;
    };
    const std::string result = env.eval(script);
    std::istringstream lines(result);
    std::string line;
    int differ = 0;
    while (std::getline(lines, line)) {
        if (!line.empty()) {
            std::printf("  differs: %s\n", line.c_str());
            differ++;
        }
    }
    for (const std::string& request : unknown) {
        std::printf("  a request the shim does not send: %s\n", request.c_str());
    }
    std::printf("  %zu requests, %d cases differ, %zu unknown requests\n", env.host().intlRequests.size(), differ, unknown.size());
    CHECK(differ == 0);
    CHECK(unknown.empty());
}
