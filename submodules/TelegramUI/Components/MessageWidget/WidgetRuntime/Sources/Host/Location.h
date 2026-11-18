// A minimal, read-only Location over the document's URL. The parts are split without a URL parser (M2 brings the
// WHATWG one): enough for about:srcdoc and the WPT runner's http: URLs.
#pragma once

#include "Sources/Engine/Atom.h"
#include "Sources/Engine/Cx.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include <string>
#include <string_view>

#include "Generated/Bindings.h"
#include "Sources/Support/PlatformObject.h"

namespace wr {

/// An absolute URL's parts as Location reports them: the scheme, an authority after "//" (host, hostname, port, with a
/// special scheme's default port dropped), the path, the query and the fragment ("" when empty), and the origin
/// ("null" for a scheme without one).
struct URLParts {
    std::string protocol;
    std::string host;
    std::string hostname;
    std::string port;
    std::string pathname;
    std::string search;
    std::string hash;
    std::string origin;
};

URLParts splitURL(std::string_view url);

class Location : public PlatformObject {
public:
    Location() = default;
    String href(Cx* ctx);
    String origin(Cx* ctx);
    String protocol(Cx* ctx);
    String host(Cx* ctx);
    String hostname(Cx* ctx);
    String port(Cx* ctx);
    String pathname(Cx* ctx);
    String search(Cx* ctx);
    String hash(Cx* ctx);

private:
    /// The document's URL, split.
    URLParts parts(Cx* ctx);
};

} // namespace wr
