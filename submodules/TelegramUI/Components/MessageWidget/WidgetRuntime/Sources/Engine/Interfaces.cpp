#include "Sources/Engine/Interfaces.h"

#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/Errors.h"

namespace wr {

std::string argumentMessage(const ArgInfo& info, const char* what) {
    return std::string("Failed to execute '") + info.member + "' on '" + info.interface + "': parameter " + std::to_string(info.index + 1) + " " + what;
}

const char* interfaceName(Cx* ctx, uint16_t iface) {
    return Runtime::from(ctx).interfaces().interfaces[iface].name;
}

void requireArguments(int argc, int required, const char* interface, const char* member) {
    if (argc < required) {
        throw TypeError{std::string("Failed to execute '") + member + "' on '" + interface + "': " + std::to_string(required) +
                        " argument" + (required == 1 ? "" : "s") + " required, but only " + std::to_string(argc) + " present."};
    }
}

} // namespace wr
