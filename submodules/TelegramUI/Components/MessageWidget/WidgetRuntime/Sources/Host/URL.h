// URLSearchParams and URL (V5a plan, Tasks 6 and 7; the URL Standard).
#pragma once

#include "Sources/Engine/Cx.h"
#include <optional>
#include <utility>
#include <vector>

#include "Sources/Engine/Atom.h"
#include "Sources/Engine/String.h"
#include "Sources/Engine/Value.h"
#include "Sources/Host/Encoding.h"
#include "Sources/Host/URLParser.h"
#include "Sources/Support/Allocator.h"
#include "Sources/Support/PlatformObject.h"

namespace wr {

class URL;

class URLSearchParams : public PlatformObject {
public:
    explicit URLSearchParams(Cx* ctx);
    static Ref<URLSearchParams> construct(Cx* ctx, std::optional<Value> init);
    uint32_t size(Cx*) const { return uint32_t(m_list.size()); }
    void append(Cx* ctx, USVString name, USVString value);
    void delete_(Cx* ctx, USVString name, std::optional<USVString> value);
    std::optional<USVString> get(Cx* ctx, USVString name);
    std::vector<USVString> getAll(Cx* ctx, USVString name);
    bool has(Cx* ctx, USVString name, std::optional<USVString> value);
    void set(Cx* ctx, USVString name, USVString value);
    void sort(Cx* ctx);
    String toString(Cx* ctx);
    uint32_t iterationLength(Cx*) const { return uint32_t(m_list.size()); }
    std::pair<USVString, USVString> iterationPair(Cx* ctx, uint32_t index);

    /// The application/x-www-form-urlencoded parser over `input` (a query without its "?"), replacing the list.
    void parse(Cx* ctx, const String& input);
    /// The application/x-www-form-urlencoded serializer: ASCII, "" for an empty list.
    std::string serialize(Cx* ctx) const;
    /// The URL object these params belong to (url.searchParams): its query follows every change of the list.
    void attachURL(Cx* ctx, URL& url);
    void trace(Tracer& t) const override;
    void dispose() override;

private:
    using Entry = std::pair<Text16, Text16>;
    Text16 text(Cx* ctx, const String& s) const;
    /// The URL Standard's "update steps": the URL's query becomes the serialization (null when empty).
    void update(Cx* ctx);

    Vector<Entry> m_list;
    Held m_url;
};

/// The URL Standard's URL (V5a plan, Task 7). The record lives as its serialization, a JS string in the JS heap, and is
/// parsed again for every read; the setters splice their component into the record and re-parse where the standard's
/// state override would (Ruling).
class URL : public PlatformObject {
public:
    URL() = default;
    static Ref<URL> construct(Cx* ctx, USVString url, std::optional<USVString> base);
    static std::optional<Ref<URL>> parse(Cx* ctx, USVString url, std::optional<USVString> base);
    static bool canParse(Cx* ctx, USVString url, std::optional<USVString> base);
    USVString href(Cx* ctx);
    void setHref(Cx* ctx, USVString value);
    USVString origin(Cx* ctx);
    USVString protocol(Cx* ctx);
    void setProtocol(Cx* ctx, USVString value);
    USVString username(Cx* ctx);
    void setUsername(Cx* ctx, USVString value);
    USVString password(Cx* ctx);
    void setPassword(Cx* ctx, USVString value);
    USVString host(Cx* ctx);
    void setHost(Cx* ctx, USVString value);
    USVString hostname(Cx* ctx);
    void setHostname(Cx* ctx, USVString value);
    USVString port(Cx* ctx);
    void setPort(Cx* ctx, USVString value);
    USVString pathname(Cx* ctx);
    void setPathname(Cx* ctx, USVString value);
    USVString search(Cx* ctx);
    void setSearch(Cx* ctx, USVString value);
    URLSearchParams* searchParams(Cx* ctx);
    USVString hash(Cx* ctx);
    void setHash(Cx* ctx, USVString value);
    USVString toJSON(Cx* ctx) { return this->href(ctx); }
    static String createObjectURL(Cx* ctx, Value) { return String::fromUTF8(ctx, ""); }
    static void revokeObjectURL(Cx*, String) {}

    /// The params' update steps: the query becomes `serialization`, or null when it is empty.
    void paramsChanged(Cx* ctx, const std::string& serialization);
    void trace(Tracer& t) const override;
    void dispose() override;

private:
    static Ref<URL> make(Cx* ctx, const url::Record& record);
    url::Record record(Cx* ctx) const;
    void store(Cx* ctx, const url::Record& record);
    /// The search params' list from the record's query.
    void syncParams(Cx* ctx, const url::Record& record);

    Held m_href;
    Held m_searchParams;
};

} // namespace wr
