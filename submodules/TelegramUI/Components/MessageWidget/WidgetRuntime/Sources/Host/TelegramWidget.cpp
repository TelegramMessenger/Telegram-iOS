#include "Sources/Host/TelegramWidget.h"

#include "Sources/Host/Inert.h"
#include "Sources/Host/Links.h"

#include <string>

#include "Generated/Bindings.h"
#include "Sources/DOM/DOM.h"
#include "Sources/Host/ErrorReporting.h"
#include "Sources/Host/HostState.h"
#include "Sources/Host/WalletArguments.h"
#include "Sources/Host/Window.h"
#include "Sources/Runtime/Runtime.h"
#include "Sources/Support/Errors.h"
#include "twidget/sdk_policy.h"

namespace wr {

void postBridgeCall(Cx* ctx, std::string_view method, std::initializer_list<const String*> args) {
    // Every caller reports a preview's refusal itself (refusedInPreview); this is the floor under them.
    if (HostState::of(ctx).isPreview() && !twidget::sdk::allowedInPreview(method)) {
        return;
    }
    const Local array = ctx->newArray();
    uint32_t index = 0;
    for (const String* arg : args) {
        ctx->set(array, index++, ctx->string(*arg));
    }
    String text = ctx->toString(ctx->jsonStringify(array));
    HostState::of(ctx).bridgeCall(ctx, method, text.utf8());
}

void postBridgeCallJson(Cx* ctx, std::string_view method, const twidget::Json& args) {
    if (HostState::of(ctx).isPreview() && !twidget::sdk::allowedInPreview(method)) {
        return;
    }
    HostState::of(ctx).bridgeCall(ctx, method, args.dump());
}

bool refusedInPreview(Cx* ctx, std::string_view method) {
    HostState& host = HostState::of(ctx);
    if (!host.isPreview() || twidget::sdk::allowedInPreview(method)) {
        return false;
    }
    host.reportCapped(ctx, "preview-blocked", std::string(method) + " ignored: a preview (an inline result not sent yet) takes no actions");
    return true;
}

// TelegramWidget

TelegramWidget::TelegramWidget(Cx* ctx)
    : m_requests(Allocator<PendingRequest>(ctx)), m_themeChanged(Allocator<HeldCallback>(ctx)),
      m_activated(Allocator<HeldCallback>(ctx)),
      m_deactivated(Allocator<HeldCallback>(ctx)),
      m_chatDataChanged(Allocator<HeldCallback>(ctx)),
      m_publicDataChanged(Allocator<HeldCallback>(ctx)),
      m_contentSafeAreaChanged(Allocator<HeldCallback>(ctx)),
      m_safeAreaChanged(Allocator<HeldCallback>(ctx)), m_onTheme(Allocator<HeldCallback>(ctx)) {}

namespace {

std::optional<TelegramWidget::Event> eventNamed(Cx* ctx, const std::optional<Value>& type) {
    if (!type || !ctx->isString(*type)) {
        return std::nullopt;
    }
    const String name = ctx->toString(*type);
    if (name.equalsASCII("themeChanged")) {
        return TelegramWidget::Event::ThemeChanged;
    }
    if (name.equalsASCII("activated")) {
        return TelegramWidget::Event::Activated;
    }
    if (name.equalsASCII("deactivated")) {
        return TelegramWidget::Event::Deactivated;
    }
    if (name.equalsASCII("chatDataChanged")) {
        return TelegramWidget::Event::ChatDataChanged;
    }
    if (name.equalsASCII("publicDataChanged")) {
        return TelegramWidget::Event::PublicDataChanged;
    }
    if (name.equalsASCII("contentSafeAreaChanged")) {
        return TelegramWidget::Event::ContentSafeAreaChanged;
    }
    if (name.equalsASCII("safeAreaChanged")) {
        return TelegramWidget::Event::SafeAreaChanged;
    }
    return std::nullopt;
}

std::optional<String> optionalString(Cx* ctx, const std::optional<std::string>& text) {
    if (!text) {
        return std::nullopt;
    }
    return String::fromUTF8(ctx, *text);
}

} // namespace

bool TelegramWidget::isProfileAtLeast(Cx* ctx, std::optional<Value> n) {
    if (!n || !ctx->isNumber(*n)) {
        return false;
    }
    return double(profile::kVersion) >= ctx->toNumber(*n);
}

String TelegramWidget::colorScheme(Cx* ctx) {
    return String::fromUTF8(ctx, HostState::of(ctx).theme() == Theme::Dark ? "dark" : "light");
}

Value TelegramWidget::themeParams(Cx* ctx) {
    const HostState& state = HostState::of(ctx);
    if (m_themeParams.isUndefined() || m_themeParamsGeneration != state.themeGeneration()) {
        const Local object = ctx->newObject();
        const ThemeParams& params = state.themeParams();
        for (size_t i = 0; i < kThemeKeyCount; i++) {
            ctx->set(object, kThemeKeys[i], ctx->string(String::fromUTF8(ctx, std::string_view(params[i].data(), params[i].size()))));
        }
        ctx->freeze(object);
        m_themeParams.set(*this, object);
        m_themeParamsGeneration = state.themeGeneration();
    }
    return m_themeParams.get(ctx);
}

bool TelegramWidget::isActive(Cx* ctx) {
    return !DOMState::of(ctx).document().isHidden();
}

std::optional<String> TelegramWidget::chatData(Cx* ctx) {
    return optionalString(ctx, HostState::of(ctx).chatData());
}

std::optional<String> TelegramWidget::publicData(Cx* ctx) {
    return optionalString(ctx, HostState::of(ctx).publicData());
}

bool TelegramWidget::isForward(Cx* ctx) {
    return HostState::of(ctx).widgetContext().isForward;
}

std::optional<String> TelegramWidget::chatType(Cx* ctx) {
    return optionalString(ctx, HostState::of(ctx).widgetContext().chatType);
}

bool TelegramWidget::isPreview(Cx* ctx) {
    return HostState::of(ctx).isPreview();
}

String TelegramWidget::surface(Cx* ctx) {
    return String::fromUTF8(ctx, twidget::surfaceName(HostState::of(ctx).widgetContext().surface));
}

Value TelegramWidget::viewer(Cx* ctx) {
    const HostState& state = HostState::of(ctx);
    const std::optional<twidget::WidgetViewer>& viewer = state.widgetContext().viewer;
    if (!viewer) {
        return ctx->null();
    }
    if (m_viewer.isUndefined() || m_viewerGeneration != state.contextGeneration()) {
        // The SDK policy's viewerJson in the widget's field names: id, then the names and username present, is_premium
        // only when true.
        const Local object = ctx->newObject();
        ctx->set(object, "id", ctx->number(double(viewer->id)));
        const std::pair<const char*, const std::optional<std::string>*> fields[] = {
            {"first_name", &viewer->firstName}, {"last_name", &viewer->lastName}, {"username", &viewer->username}};
        for (const auto& [key, value] : fields) {
            if (!*value) {
                continue;
            }
            ctx->set(object, key, ctx->string(String::fromUTF8(ctx, **value)));
        }
        if (viewer->isPremium) {
            ctx->set(object, "is_premium", ctx->boolean(true));
        }
        ctx->freeze(object);
        m_viewer.set(*this, object);
        m_viewerGeneration = state.contextGeneration();
    }
    return m_viewer.get(ctx);
}

namespace {

/// args: the reject function, the code and the message. sdk-v1 §2.14: an Error whose name is WidgetRequestError and
/// whose `code` says why; made in the job, as queueRejectWithDOMException makes its exception, since making it can run
/// the widget's Error.prepareStackTrace. The shim's `new Error(message)`, then `name` and `code` set: the message is
/// the error's own, not enumerable, the other two are.
void rejectWithRequestErrorJob(Cx* ctx, std::span<const Local> args) {
    const Local error = ctx->newPlainError();
    ctx->defineData(error, "message", args[2], PropertyFlags::Writable | PropertyFlags::Configurable);
    ctx->set(error, "name", ctx->string(String::fromUTF8(ctx, "WidgetRequestError")));
    ctx->set(error, "code", args[1]);
    const Local argv[1] = {error};
    ctx->call(args[0], ctx->undefined(), argv);
}

void queueRejectWithRequestError(Cx* ctx, PromiseSlot& slot, std::string_view code, const std::string& message) {
    if (slot.settled) {
        return;
    }
    const Local args[3] = {slot.reject.get(ctx), ctx->string(String::fromUTF8(ctx, code)), ctx->string(String::fromUTF8(ctx, message))};
    ctx->enqueueJob(rejectWithRequestErrorJob, args);
    slot.settled = true;
}

/// Upstream's shim's words for a request's error (globals.ts, REQUEST_MESSAGES), by the refusal's reason or the code.
std::optional<std::string_view> requestErrorText(std::string_view key) {
    if (key == "preview") {
        return "a preview (an inline result not sent yet) cannot ask the bot";
    }
    if (key == "no-wallet") {
        return "the client has no wallet for this user (TelegramWidget.wallet is null)";
    }
    if (key == "disabled") {
        return "requests are off for this message (the bot did not allow them here)";
    }
    if (key == "no-activation") {
        return "it needs a tap on the widget and runs in that tap's handler, one call per tap; background requests only where the client allows them "
               "(the private chat with the bot)";
    }
    if (key == "unsupported") {
        return "this client does not deliver requests";
    }
    if (key == "BUSY") {
        return "a request is already in flight; wait for its answer";
    }
    if (key == "RATE_LIMITED") {
        return "too many requests (background requests at most once per 5 s); try again later";
    }
    if (key == "TIMEOUT") {
        return "the bot did not answer in time";
    }
    if (key == "FAILED") {
        return "the client could not deliver the request";
    }
    if (key == "INVALID_ANSWER") {
        return "the bot's answer broke the limits (a result over 1024 bytes, or not text)";
    }
    return std::nullopt;
}

/// Where a wallet call's words differ (globals.ts, WALLET_MESSAGES).
std::optional<std::string_view> walletErrorText(std::string_view key) {
    if (key == "no-activation") {
        return "it needs a tap on the widget and runs in that tap's handler (one call per tap), or follows within 10 s the answer to a call made by a tap";
    }
    if (key == "REJECTED") {
        return "the user declined in the wallet window";
    }
    if (key == "BAD_REQUEST") {
        return "the wallet refused it (the network, the sender, the expiry or the cells)";
    }
    if (key == "FAILED") {
        return "the client could not complete the call";
    }
    return std::nullopt;
}

/// The error's message as upstream's shim words it (globals.ts, requestError): the call's label, then the words for the
/// glue's reason when the code is NOT_ALLOWED and there is one, else for the code; a wallet call's own words first; the
/// request's `no-activation` words for anything else.
std::string requestErrorMessage(std::string_view label, std::string_view code, std::string_view reason) {
    const std::string_view key = code == "NOT_ALLOWED" && !reason.empty() ? reason : code;
    std::optional<std::string_view> text = label != "request" ? walletErrorText(key) : std::nullopt;
    if (!text) {
        text = requestErrorText(key);
    }
    return std::string(label) + ": " + std::string(text ? *text : *requestErrorText("no-activation"));
}

/// What the glue says for a refused request (upstream's SandboxEngine.requestRefused).
std::string refusalDetail(twidget::sdk::RequestVerdict verdict) {
    using twidget::sdk::RequestVerdict;
    switch (verdict) {
    case RequestVerdict::Disabled:
        return "the server allows no requests for this message (no can_query: a widget sent without allow_queries, or a forwarded copy of one sent without fwd_allow_queries)";
    case RequestVerdict::Busy:
        return "a request is already in flight";
    case RequestVerdict::NoActivation:
        return "it needs a tap on the visible widget, one request per tap; this message allows no background requests (no background_query)";
    case RequestVerdict::Held:
        return "a background request from a widget off screen";
    case RequestVerdict::RateLimited:
        return "background requests at most once per 5 s";
    case RequestVerdict::NoWallet:
        return "the client has no wallet for this user (no WidgetContext.wallet)";
    case RequestVerdict::Foreground:
    case RequestVerdict::Background:
    case RequestVerdict::Granted:
        break;
    }
    return std::string(twidget::sdk::requestVerdictName(verdict));
}

/// Where the glue's words for a refused wallet call differ from a request's (upstream's WALLET_REFUSED).
std::string walletRefusalDetail(twidget::sdk::RequestVerdict verdict) {
    using twidget::sdk::RequestVerdict;
    switch (verdict) {
    case RequestVerdict::NoActivation:
        return "it needs a tap on the visible widget, or the answer to a call made by a tap within 10 s; one call each";
    case RequestVerdict::Busy:
        return "a request or a wallet call is already in flight";
    default:
        return refusalDetail(verdict);
    }
}

/// The wallet object's methods (magic 0: sendTransaction, 1: signData). Their arguments are `any`.
Local walletMethod(Cx* ctx, const Local&, std::span<const Local> args, int magic) {
    auto argument = [&](size_t i) { return args.size() > i && !ctx->isUndefined(args[i]) ? std::optional<Value>(args[i]) : std::optional<Value>(); };
    return HostState::of(ctx).window().TelegramWidget(ctx)->walletCall(ctx, magic == 1, argument(0), argument(1));
}

/// A string argument converted only up to `maxBytes + 1` UTF-8 bytes (a lone surrogate as WTF-8, which the SDK policy
/// refuses); nullopt for a non-string or anything longer.
std::optional<std::string> boundedUTF8(Cx* ctx, const std::optional<Value>& value, size_t maxBytes) {
    if (!value || !ctx->isString(*value)) {
        return std::nullopt;
    }
    bool cut = false;
    std::string text = ctx->toString(*value).utf8Prefix(maxBytes + 1, &cut);
    if (cut || text.size() > maxBytes) {
        return std::nullopt;
    }
    return text;
}

} // namespace

TelegramWidget::PendingRequest* TelegramWidget::pendingRequest(int64_t id) {
    for (PendingRequest& request : m_requests) {
        if (request.id == id) {
            return &request;
        }
    }
    return nullptr;
}

void TelegramWidget::removeRequest(int64_t id) {
    for (size_t i = 0; i < m_requests.size(); i++) {
        if (m_requests[i].id == id) {
            m_requests[i].slot.clear(*this);
            m_requests.erase(m_requests.begin() + ptrdiff_t(i));
            return;
        }
    }
}

Value TelegramWidget::request(Cx* ctx, std::optional<Value> data, std::optional<Value> options) {
    std::optional<std::string> checked = boundedUTF8(ctx, data, size_t(twidget::sdk::MAX_REQUEST_DATA_BYTES));
    if (checked) {
        checked = twidget::sdk::checkRequestData(*checked);
    }
    if (!checked) {
        throw TypeError{"TelegramWidget.request: data must be a string of 1–64 bytes (UTF-8)"};
    }
    // v0.5.0 (§2.18): the options, after the data, as the shim checks them.
    bool withWallet = false;
    if (options) {
        const std::optional<twidget::Json> json = walletArgumentJson(ctx, *options);
        const std::optional<bool> wallet = json ? twidget::sdk::checkRequestOptions(*json) : std::nullopt;
        if (!wallet) {
            throw TypeError{"TelegramWidget.request: options must be an object with at most `wallet` (a boolean)"};
        }
        withWallet = *wallet;
    }
    HostState& host = HostState::of(ctx);
    PendingRequest pending;
    pending.id = host.nextRequestId();
    makePending(ctx, *this, pending.slot, false);
    Value promise = pending.slot.promise.get(ctx);
    const int64_t id = pending.id;
    m_requests.push_back(std::move(pending));
    // The glue's order: a preview, then the request gate, then the press it consumes.
    if (refusedInPreview(ctx, "request")) {
        host.queueRequestRefusal(ctx, id, "NOT_ALLOWED", "preview");
        return promise;
    }
    const twidget::sdk::RequestVerdict verdict = host.decideRequest(ctx, withWallet);
    if (verdict == twidget::sdk::RequestVerdict::Held) {
        // widget-sandbox v0.3.0: a background request off screen waits for the widget to appear, holding the gate's
        // one-in-flight slot; its promise stays pending meanwhile (sendHeldRequest).
        PendingRequest* held = this->pendingRequest(id);
        held->held = true;
        held->data = *checked;
        return promise;
    }
    if (const std::optional<std::string_view> refusal = twidget::sdk::requestRefusal(verdict)) {
        const std::string detail = withWallet && verdict == twidget::sdk::RequestVerdict::NoActivation
                                       ? "a request for the wallet needs a tap on the visible widget, one request per tap"
                                       : refusalDetail(verdict);
        host.reportCapped(ctx, "request-blocked", "request refused (" + std::string(twidget::sdk::requestVerdictName(verdict)) + "): " + detail);
        host.queueRequestRefusal(ctx, id, std::string(*refusal), std::string(twidget::sdk::requestVerdictName(verdict)));
        return promise;
    }
    if (verdict == twidget::sdk::RequestVerdict::Foreground) {
        host.consumeActivation(ctx);
    }
    this->pendingRequest(id)->outgoing = true;
    if (withWallet) {
        twidget::Json options = twidget::Json::object();
        options.set("wallet", true);
        twidget::Json args = twidget::Json::array();
        args.push(std::to_string(id)).push(*checked).push(std::move(options));
        postBridgeCallJson(ctx, "request", args);
        return promise;
    }
    const String idText = String::fromUTF8(ctx, std::to_string(id));
    const String dataText = String::fromUTF8(ctx, *checked);
    postBridgeCall(ctx, "request", {&idText, &dataText});
    return promise;
}

Value TelegramWidget::wallet(Cx* ctx) {
    if (!HostState::of(ctx).widgetContext().wallet) {
        return ctx->null();
    }
    if (m_wallet.isUndefined()) {
        // The shim's Object.freeze({ sendTransaction, signData }): two own enumerable methods, frozen.
        const Local object = ctx->newObject();
        const char* names[] = {"sendTransaction", "signData"};
        for (int i = 0; i < 2; i++) {
            ctx->defineData(object, names[i], ctx->newFunction(walletMethod, names[i], 2, i), PropertyFlags::Writable | PropertyFlags::Enumerable | PropertyFlags::Configurable);
        }
        ctx->freeze(object);
        m_wallet.set(*this, object);
    }
    return m_wallet.get(ctx);
}

Value TelegramWidget::walletCall(Cx* ctx, bool signData, std::optional<Value> argument, std::optional<Value> data) {
    const std::string method = signData ? "signData" : "sendTransaction";
    const std::optional<twidget::Json> json = argument ? walletArgumentJson(ctx, *argument) : std::nullopt;
    twidget::Json checkedArgument;
    if (signData) {
        const std::optional<twidget::SignDataPayload> payload = json ? twidget::sdk::checkSignDataPayload(*json) : std::nullopt;
        if (!payload) {
            throw TypeError{"TelegramWidget.wallet.signData: expected TON Connect's payload: { type: 'text', text } (at most 4096 bytes), "
                            "{ type: 'binary', bytes } or { type: 'cell', schema, cell } (base64 of at most 4096 characters); no domain"};
        }
        checkedArgument = payload->toJson();
    } else {
        const std::optional<twidget::WalletTransaction> transaction = json ? twidget::sdk::checkWalletTransaction(*json) : std::nullopt;
        if (!transaction) {
            throw TypeError{"TelegramWidget.wallet.sendTransaction: expected TON Connect's transaction: { valid_until?, network?, from?, messages: "
                            "[{ address, amount, payload?, stateInit? }] }, 1 to 255 messages, user-friendly addresses, amounts as decimal strings of "
                            "nanotons, payloads in base64 (at most 8192 characters each, 65536 together)"};
        }
        checkedArgument = transaction->toJson();
    }
    std::optional<std::string> label = boundedUTF8(ctx, data, size_t(twidget::sdk::MAX_REQUEST_DATA_BYTES));
    if (label) {
        label = twidget::sdk::checkRequestData(*label);
    }
    if (!label) {
        throw TypeError{"TelegramWidget.wallet." + method + ": data must be a string of 1–64 bytes (UTF-8)"};
    }
    HostState& host = HostState::of(ctx);
    PendingRequest pending;
    pending.id = host.nextRequestId();
    pending.label = signData ? "wallet.signData" : "wallet.sendTransaction";
    makePending(ctx, *this, pending.slot, false);
    Value promise = pending.slot.promise.get(ctx);
    const int64_t id = pending.id;
    m_requests.push_back(std::move(pending));
    // The shim's: no wallet, NOT_ALLOWED (the object is null then, but a reference may outlive a context set again).
    if (!host.widgetContext().wallet) {
        host.queueRequestRefusal(ctx, id, "NOT_ALLOWED", "no-wallet");
        return promise;
    }
    // The glue's order: a preview, then the gate (a press or the grant, never the background), then the press it consumes.
    if (refusedInPreview(ctx, "wallet")) {
        host.queueRequestRefusal(ctx, id, "NOT_ALLOWED", "preview");
        return promise;
    }
    const twidget::sdk::RequestVerdict verdict = host.decideWallet(ctx);
    if (const std::optional<std::string_view> refusal = twidget::sdk::requestRefusal(verdict)) {
        host.reportCapped(ctx, "request-blocked", "wallet." + method + " refused (" + std::string(twidget::sdk::requestVerdictName(verdict)) + "): " + walletRefusalDetail(verdict));
        host.queueRequestRefusal(ctx, id, std::string(*refusal), std::string(twidget::sdk::requestVerdictName(verdict)));
        return promise;
    }
    if (verdict == twidget::sdk::RequestVerdict::Foreground) {
        host.consumeActivation(ctx);
    }
    this->pendingRequest(id)->outgoing = true;
    twidget::Json args = twidget::Json::array();
    args.push(std::to_string(id)).push(method).push(std::move(checkedArgument)).push(*label);
    postBridgeCallJson(ctx, "wallet", args);
    return promise;
}

void TelegramWidget::sendHeldRequest(Cx* ctx) {
    for (PendingRequest& request : m_requests) {
        if (!request.held) {
            continue;
        }
        request.held = false;
        request.outgoing = true;
        const String idText = String::fromUTF8(ctx, std::to_string(request.id));
        const String dataText = String::fromUTF8(ctx, request.data);
        postBridgeCall(ctx, "request", {&idText, &dataText});
        return;
    }
}

void TelegramWidget::settleRequest(Cx* ctx, int64_t id, const twidget::WidgetRequestOutcome& outcome) {
    PendingRequest* request = this->pendingRequest(id);
    if (!request || !request->outgoing || request->slot.settled) {
        return;
    }
    HostState& host = HostState::of(ctx);
    // The gate is free before the widget hears the outcome, so its handler may ask again at once.
    if (outcome.failure != twidget::WidgetRequestFailure::None) {
        host.finishRequest(false);
        // A wallet call keeps the wallet's codes (REJECTED, BAD_REQUEST); a request's are FAILED.
        const std::string_view code = request->isWallet() ? twidget::sdk::walletFailureCode(outcome.failure) : twidget::sdk::requestFailureCode(outcome.failure);
        queueRejectWithRequestError(ctx, request->slot, code, requestErrorMessage(request->label, code, {}));
        this->removeRequest(id);
        return;
    }
    const std::optional<twidget::sdk::CheckedAnswer> answer = twidget::sdk::checkRequestAnswer(outcome.answer);
    // v0.5.0 (§2.18): an answer with no error grants one wallet call when the call had a press or the grant.
    host.finishRequest(answer.has_value());
    if (!answer) {
        Runtime::from(ctx).host().diagnostic("answer-rejected", "the answer's result is not text of at most " + std::to_string(twidget::sdk::MAX_REQUEST_RESULT_BYTES) +
                                                                    " bytes (UTF-8, no NUL); the widget gets INVALID_ANSWER");
        queueRejectWithRequestError(ctx, request->slot, "INVALID_ANSWER", requestErrorMessage(request->label, "INVALID_ANSWER", {}));
        this->removeRequest(id);
        return;
    }
    const Local object = ctx->newObject();
    ctx->set(object, "result", answer->result ? ctx->string(String::fromUTF8(ctx, *answer->result)) : ctx->null());
    ctx->freeze(object);
    // Resolving reads the value's `then` (script): the slot leaves the list first.
    PromiseSlot slot = std::move(request->slot);
    request->slot = PromiseSlot{};
    this->removeRequest(id);
    resolveNow(ctx, slot, object);
    slot.clear(*this);
}

void TelegramWidget::refuseRequest(Cx* ctx, int64_t id, const std::string& code, const std::string& reason) {
    PendingRequest* request = this->pendingRequest(id);
    if (!request || request->outgoing) {
        return;
    }
    queueRejectWithRequestError(ctx, request->slot, code, requestErrorMessage(request->label, code, reason));
    this->removeRequest(id);
}

void TelegramWidget::copyText(Cx* ctx, std::optional<Value> text) {
    std::optional<std::string> checked = boundedUTF8(ctx, text, size_t(twidget::sdk::MAX_COPY_TEXT_LENGTH) * 3);
    if (checked) {
        checked = twidget::sdk::checkCopyText(*checked);
    }
    if (!checked) {
        throw TypeError{"TelegramWidget.copyText: text must be a string of 1–256 characters"};
    }
    if (refusedInPreview(ctx, "copyText")) {
        return;
    }
    HostState& host = HostState::of(ctx);
    if (!host.consumeActivation(ctx)) {
        host.reportLinkDiagnostic(ctx, "activation-blocked",
                                  "copyText ignored: it needs a tap on the visible widget and runs in that tap's handler, one call per tap");
        return;
    }
    const String value = String::fromUTF8(ctx, *checked);
    postBridgeCall(ctx, "copyText", {&value});
}

void TelegramWidget::setWatching(Cx* ctx, bool on) {
    if (refusedInPreview(ctx, "watchPublicData")) {
        return;
    }
    HostState& host = HostState::of(ctx);
    if (host.watchesPublicData() == on) {
        return;
    }
    host.setWatchesPublicData(on);
    const String flag = String::fromUTF8(ctx, on ? "true" : "false");
    postBridgeCall(ctx, "watchPublicData", {&flag});
}

Value TelegramWidget::contentSafeAreaInset(Cx* ctx) {
    const HostState& state = HostState::of(ctx);
    if (m_contentSafeAreaInset.isUndefined() || m_contentSafeAreaGeneration != state.contentSafeAreaGeneration()) {
        // Upstream's ContentSafeArea, its fields in its order.
        const ContentSafeArea& area = state.sdkContentSafeArea();
        const std::pair<const char*, double> fields[] = {{"top", area.top},       {"right", area.right},
                                                         {"bottom", area.bottom}, {"left", area.left},
                                                         {"cornerLeft", area.cornerLeft}, {"cornerRight", area.cornerRight}};
        const Local object = ctx->newObject();
        for (const auto& [key, value] : fields) {
            ctx->set(object, key, ctx->number(value));
        }
        ctx->freeze(object);
        m_contentSafeAreaInset.set(*this, object);
        m_contentSafeAreaGeneration = state.contentSafeAreaGeneration();
    }
    return m_contentSafeAreaInset.get(ctx);
}

Value TelegramWidget::safeAreaInset(Cx* ctx) {
    const HostState& state = HostState::of(ctx);
    if (m_safeAreaInset.isUndefined() || m_safeAreaGeneration != state.safeAreaGeneration()) {
        // Upstream's SafeAreaInset, its fields in its order.
        const SafeAreaInset& area = state.sdkSafeArea();
        const std::pair<const char*, double> fields[] = {{"top", area.top}, {"right", area.right}, {"bottom", area.bottom}, {"left", area.left}};
        const Local object = ctx->newObject();
        for (const auto& [key, value] : fields) {
            ctx->set(object, key, ctx->number(value));
        }
        ctx->freeze(object);
        m_safeAreaInset.set(*this, object);
        m_safeAreaGeneration = state.safeAreaGeneration();
    }
    return m_safeAreaInset.get(ctx);
}

void TelegramWidget::watchPublicData(Cx* ctx) {
    this->setWatching(ctx, true);
}

void TelegramWidget::unwatchPublicData(Cx* ctx) {
    this->setWatching(ctx, false);
}

Vector<HeldCallback>& TelegramWidget::handlersOf(Event event) {
    switch (event) {
    case Event::ThemeChanged:
        return m_themeChanged;
    case Event::Activated:
        return m_activated;
    case Event::Deactivated:
        return m_deactivated;
    case Event::ChatDataChanged:
        return m_chatDataChanged;
    case Event::PublicDataChanged:
        return m_publicDataChanged;
    case Event::ContentSafeAreaChanged:
        return m_contentSafeAreaChanged;
    case Event::SafeAreaChanged:
        return m_safeAreaChanged;
    }
    return m_themeChanged;
}

namespace {

void append(PlatformObject& owner, Vector<HeldCallback>& list, const Local& callback) {
    // The slot first (it can fail at the memory limit), then the reference.
    list.emplace_back();
    list.back().set(owner, callback);
}

} // namespace

void TelegramWidget::onEvent(Cx* ctx, std::optional<Value> type, std::optional<Value> handler) {
    const std::optional<Event> event = eventNamed(ctx, type);
    if (!event || !handler || !ctx->isFunction(*handler)) {
        return;
    }
    Vector<HeldCallback>& handlers = this->handlersOf(*event);
    if (handlers.size() >= kMaxHandlersPerEvent) {
        return;
    }
    for (const HeldCallback& held : handlers) {
        if (ctx->strictEquals(held.get(ctx), *handler)) {
            return;
        }
    }
    append(*this, handlers, *handler);
}

void TelegramWidget::offEvent(Cx* ctx, std::optional<Value> type, std::optional<Value> handler) {
    const std::optional<Event> event = eventNamed(ctx, type);
    if (!event || !handler) {
        return;
    }
    Vector<HeldCallback>& handlers = this->handlersOf(*event);
    for (size_t i = 0; i < handlers.size(); i++) {
        if (ctx->strictEquals(handlers[i].get(ctx), *handler)) {
            handlers[i].clear(*this);
            handlers.erase(handlers.begin() + ptrdiff_t(i));
            return;
        }
    }
}

void TelegramWidget::openLink(Cx* ctx, std::optional<Value> url) {
    openLinkFromWidget(ctx, LinkMethod::OpenLink, url);
}

void TelegramWidget::openTelegramLink(Cx* ctx, std::optional<Value> url) {
    openLinkFromWidget(ctx, LinkMethod::OpenTelegramLink, url);
}

void TelegramWidget::setResizeAnchor(Cx* ctx, std::optional<Value> edge) {
    std::optional<std::string> checked;
    if (edge && ctx->isString(*edge)) {
        // Longer than either edge is neither: only a short prefix is converted.
        bool cut = false;
        const std::string text = ctx->toString(*edge).utf8Prefix(16, &cut);
        if (!cut) {
            checked = twidget::sdk::checkResizeAnchor(text);
        }
    }
    if (!checked) {
        throw TypeError{"TelegramWidget.setResizeAnchor: edge must be 'top' or 'bottom'"};
    }
    // A page grows downward from its top (sdk-v1 §2.19, tables.surfaces' resizeAnchor): checked, then nothing.
    if (HostState::of(ctx).isProfilePage()) {
        return;
    }
    HostState::of(ctx).setResizeAnchor(*checked == "bottom" ? ResizeAnchor::Bottom : ResizeAnchor::Top);
}

void TelegramWidget::ready(Cx* ctx) {
    postBridgeCall(ctx, "ready", {});
}

void TelegramWidget::onTheme(Cx* ctx, Callback callback) {
    if (m_onTheme.size() >= kMaxHandlersPerEvent) {
        return;
    }
    append(*this, m_onTheme, callback);
    // At once (SDK v1 §2.1), with the current colour scheme.
    const Local argv[1] = {ctx->string(this->colorScheme(ctx))};
    invokeWithReport(ctx, callback, ctx->undefined(), argv);
}

void TelegramWidget::runEvent(Cx* ctx, Event event) {
    // A handler may add or remove others: call through copies, made first.
    const Vector<HeldCallback>& handlers = this->handlersOf(event);
    const bool withTheme = event == Event::ThemeChanged;
    Vector<Value> calls{Allocator<Value>(ctx)};
    for (const HeldCallback& held : handlers) {
        calls.push_back(held.get(ctx));
    }
    Vector<Value> themeCalls{Allocator<Value>(ctx)};
    if (withTheme) {
        for (const HeldCallback& held : m_onTheme) {
            themeCalls.push_back(held.get(ctx));
        }
    }
    for (const Value& fn : calls) {
        invokeWithReport(ctx, fn, this->object(ctx), {});
    }
    const Local scheme = ctx->string(this->colorScheme(ctx));
    for (const Value& fn : themeCalls) {
        const Local argv[1] = {scheme};
        invokeWithReport(ctx, fn, ctx->undefined(), argv);
    }
}

wr::HapticFeedback* TelegramWidget::HapticFeedback(Cx* ctx) {
    if (m_hapticFeedback.isUndefined()) {
        m_hapticFeedback.set(*this, create<wr::HapticFeedback>(ctx, idl::kHapticFeedback)->object(ctx));
    }
    return m_hapticFeedback.as<wr::HapticFeedback>(this->heap());
}

namespace {

constexpr std::string_view kImpactStyles[] = {"light", "medium", "heavy", "rigid", "soft"};
constexpr std::string_view kNotificationTypes[] = {"error", "success", "warning"};

/// `value` when it is a string of `list` (HAPTIC_IMPACT_STYLES, HAPTIC_NOTIFICATION_TYPES), else nullopt.
template <size_t N>
std::optional<String> listed(Cx* ctx, const std::optional<Value>& value, const std::string_view (&list)[N]) {
    if (!value || !ctx->isString(*value)) {
        return std::nullopt;
    }
    String text = ctx->toString(*value);
    for (std::string_view name : list) {
        if (text.equalsASCII(name)) {
            return text;
        }
    }
    return std::nullopt;
}

void postHaptic(Cx* ctx, std::string_view kind, const String* value) {
    // The glue's order: a preview's refusal comes before the haptic gate.
    if (refusedInPreview(ctx, "haptic") || !HostState::of(ctx).admitHaptic(ctx)) {
        return;
    }
    const String name = String::fromUTF8(ctx, kind);
    if (value) {
        postBridgeCall(ctx, "haptic", {&name, value});
    } else {
        postBridgeCall(ctx, "haptic", {&name});
    }
}

} // namespace

HapticFeedback* HapticFeedback::impactOccurred(Cx* ctx, std::optional<Value> style) {
    const std::optional<String> checked = listed(ctx, style, kImpactStyles);
    if (!checked) {
        throw TypeError{"HapticFeedback.impactOccurred: style must be one of light, medium, heavy, rigid, soft"};
    }
    postHaptic(ctx, "impact", &*checked);
    return this;
}

HapticFeedback* HapticFeedback::notificationOccurred(Cx* ctx, std::optional<Value> type) {
    const std::optional<String> checked = listed(ctx, type, kNotificationTypes);
    if (!checked) {
        throw TypeError{"HapticFeedback.notificationOccurred: type must be one of error, success, warning"};
    }
    postHaptic(ctx, "notification", &*checked);
    return this;
}

HapticFeedback* HapticFeedback::selectionChanged(Cx* ctx) {
    postHaptic(ctx, "selection", nullptr);
    return this;
}

void TelegramWidget::trace(Tracer& t) const {
    for (const Vector<HeldCallback>* handlers : {&m_themeChanged, &m_activated, &m_deactivated, &m_chatDataChanged, &m_publicDataChanged, &m_contentSafeAreaChanged, &m_safeAreaChanged, &m_onTheme}) {
        for (const HeldCallback& held : *handlers) {
            held.mark(t);
        }
    }
    m_themeParams.mark(t);
    m_viewer.mark(t);
    m_contentSafeAreaInset.mark(t);
    m_safeAreaInset.mark(t);
    m_wallet.mark(t);
    m_hapticFeedback.mark(t);
    for (const PendingRequest& request : m_requests) {
        request.slot.mark(t);
    }
}

void TelegramWidget::dispose() {
    for (Vector<HeldCallback>* handlers : {&m_themeChanged, &m_activated, &m_deactivated, &m_chatDataChanged, &m_publicDataChanged, &m_contentSafeAreaChanged, &m_safeAreaChanged, &m_onTheme}) {
        for (HeldCallback& held : *handlers) {
            held.clear(*this);
        }
        handlers->clear();
    }
    m_themeParams.clear(*this);
    m_viewer.clear(*this);
    m_contentSafeAreaInset.clear(*this);
    m_safeAreaInset.clear(*this);
    m_wallet.clear(*this);
    m_hapticFeedback.clear(*this);
    for (PendingRequest& request : m_requests) {
        request.slot.clear(*this);
    }
    m_requests.clear();
}

Value Clipboard::writeText(Cx* ctx, std::vector<Value>) {
    return rejectedWithDOMException(ctx, "NotAllowedError", "Widgets have no clipboard.");
}

Value Clipboard::readText(Cx* ctx) {
    return rejectedWithDOMException(ctx, "NotAllowedError", "Widgets have no clipboard.");
}

Value Clipboard::write(Cx* ctx, std::vector<Value>) {
    return rejectedWithDOMException(ctx, "NotAllowedError", "Widgets have no clipboard.");
}

Value Clipboard::read(Cx* ctx) {
    return rejectedWithDOMException(ctx, "NotAllowedError", "Widgets have no clipboard.");
}

String Navigator::language(Cx* ctx) {
    return String::fromUTF8(ctx, HostState::of(ctx).locale());
}

Value Navigator::languages(Cx* ctx) {
    // A fresh frozen [language] on every read, as the reference's (its FrozenArray is not cached either).
    const Local array = ctx->newArray();
    ctx->set(array, uint32_t(0), ctx->string(this->language(ctx)));
    ctx->freeze(array);
    return array;
}

bool Navigator::sendBeacon(Cx*, std::vector<Value>) {
    throwNetworkDisabled();
}

Value Navigator::share(Cx* ctx, std::vector<Value>) {
    return rejectedWithDOMException(ctx, "NotAllowedError", "Widgets cannot share.");
}

Clipboard* Navigator::clipboard(Cx* ctx) {
    if (m_clipboard.isUndefined()) {
        m_clipboard.set(*this, create<Clipboard>(ctx, idl::kClipboard)->object(ctx));
    }
    return m_clipboard.as<Clipboard>(this->heap());
}

void Navigator::trace(Tracer& t) const {
    m_clipboard.mark(t);
}

void Navigator::dispose() {
    m_clipboard.clear(*this);
}

} // namespace wr
