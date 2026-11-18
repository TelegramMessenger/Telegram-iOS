#include "Sources/Host/Console.h"

#include <algorithm>
#include <string>
#include <string_view>

#include "Sources/Engine/Atom.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/Errors.h"

namespace wr {

namespace {

/// Each helper below appends to a line that holds at most kMaxDiagnosticBytes (Ruling 14's cut: the line is that much
/// of the whole line, at a character boundary), and answers whether the line has room left.

bool appendASCII(std::string& out, std::string_view ascii) {
    size_t room = kMaxDiagnosticBytes - out.size();
    out.append(ascii.substr(0, room));
    return ascii.size() < room;
}

/// The text of a value that is not a symbol: ToString(v), the engine's own conversion (it can run the value's toString,
/// as a script's String(v) does), then as much of its UTF-8 as fits (utf8Prefix stops at the first character that does
/// not fit, so it visits at most `room` + 1 units).
bool appendText(Cx* ctx, std::string& out, const Local& v) {
    size_t room = kMaxDiagnosticBytes - out.size();
    // Only what can fit is copied out of the engine: a 4 MiB string logged costs no 4 MiB copy (spec §6).
    String text = ctx->toStringPrefix(v, room + 1);
    bool cut = false;
    out += text.utf8Prefix(room, &cut);
    return !cut && out.size() < kMaxDiagnosticBytes;
}

/// One argument's text: String(v), with a symbol written Symbol(description). It runs as part of the script's own call.
bool appendArgument(Cx* ctx, std::string& out, const Local& v) {
    if (ctx->isSymbol(v)) {
        const Local description = ctx->get(v, "description");
        if (!appendASCII(out, "Symbol(")) {
            return false;
        }
        // As text, never as another argument: a script can make every symbol's description a symbol (a data
        // property on Symbol.prototype), and that recursion would have no bound. ToString refuses a symbol.
        if (!ctx->isUndefined(description) && !appendText(ctx, out, description)) {
            return false;
        }
        return appendASCII(out, ")");
    }
    return appendText(ctx, out, v);
}

Local consoleMethod(Cx* ctx, const Local&, std::span<const Local> args, int level) {
    std::string line;
    // Once the line is full, the remaining arguments are not converted.
    for (size_t i = 0; i < args.size(); i++) {
        if (i > 0 && !appendASCII(line, " ")) {
            break;
        }
        if (!appendArgument(ctx, line, args[i])) {
            break;
        }
    }
    Runtime::from(ctx).host().log(LogLevel(level), line);
    return ctx->undefined();
}

} // namespace

void installConsole(Cx* ctx) {
    const Local console = ctx->newObject();
    static const struct {
        const char* name;
        LogLevel level;
    } kMethods[] = {
        {"log", LogLevel::Log}, {"info", LogLevel::Info}, {"warn", LogLevel::Warn}, {"error", LogLevel::Error}, {"debug", LogLevel::Debug},
    };
    for (const auto& m : kMethods) {
        ctx->defineData(console, m.name, ctx->newFunction(consoleMethod, m.name, 0, int(m.level)), Writable | Enumerable | Configurable);
    }
    // A namespace on the global: writable, configurable, not enumerable (WebIDL).
    ctx->setGlobal("console", console, false);
}

} // namespace wr
