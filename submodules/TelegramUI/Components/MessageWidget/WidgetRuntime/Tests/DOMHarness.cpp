#include "Tests/DOMHarness.h"

#include "Sources/DOM/DOM.h"

namespace wr_test {

static wr::Local runGC(wr::Cx* ctx, const wr::Local&, std::span<const wr::Local>, int) {
    ctx->collectGarbage();
    return ctx->undefined();
}

namespace {

// `doc` stays valid after installDOM took the reference: the DOM state and the global `document` hold the document
// alive.
void buildSkeleton(JSEnv& env) {
    wr::Cx* ctx = env.ctx();
    wr::Ref<wr::Document> document = wr::Document::createHTML(ctx);
    wr::Document* doc = document.get();
    wr::installDOM(ctx, std::move(document));
    // No Window here: the DOM-only harness gives the global a plain `document`, as M1a had.
    ctx->setGlobal("document", doc->object(ctx), true);
    wr::Atom html = wr::Atom::fromUTF8(ctx, "html");
    wr::Atom head = wr::Atom::fromUTF8(ctx, "head");
    wr::Atom body = wr::Atom::fromUTF8(ctx, "body");
    wr::Ref<wr::Element> htmlElement = wr::createElementNode(ctx, *doc, wr::Namespace::HTML, html.id(), wr::kNullAtom, wr::kNullAtom);
    wr::Ref<wr::Element> headElement = wr::createElementNode(ctx, *doc, wr::Namespace::HTML, head.id(), wr::kNullAtom, wr::kNullAtom);
    wr::Ref<wr::Element> bodyElement = wr::createElementNode(ctx, *doc, wr::Namespace::HTML, body.id(), wr::kNullAtom, wr::kNullAtom);
    doc->insertChildAt(ctx, 0, *htmlElement);
    htmlElement->insertChildAt(ctx, 0, *headElement);
    htmlElement->insertChildAt(ctx, 1, *bodyElement);
    ctx->setGlobal("gc", ctx->newFunction(runGC, "gc", 0), false);
}

// installDOM first: the element factory reads the DOM state's interned names.
void buildParsed(JSEnv& env, std::string_view html) {
    wr::Cx* ctx = env.ctx();
    wr::Ref<wr::Document> document = wr::Document::createHTML(ctx);
    wr::Document* doc = document.get();
    wr::installDOM(ctx, std::move(document));
    // No Window here: the DOM-only harness gives the global a plain `document`, as M1a had.
    ctx->setGlobal("document", doc->object(ctx), true);
    wr::parseDocumentInto(ctx, *doc, html);
    ctx->setGlobal("gc", ctx->newFunction(runGC, "gc", 0), false);
}

} // namespace

// The skeleton is built by hand: a parsed empty string has no doctype and would put every test using it in quirks mode.
DOMEnv::DOMEnv() : JSEnv(wr::idl::kTable) { buildSkeleton(*this); }
DOMEnv::DOMEnv(wr::Host& host) : JSEnv(wr::idl::kTable, &host) { buildSkeleton(*this); }
DOMEnv::DOMEnv(std::string_view html) : JSEnv(wr::idl::kTable) { buildParsed(*this, html); }
DOMEnv::DOMEnv(std::string_view html, wr::Host& host) : JSEnv(wr::idl::kTable, &host) { buildParsed(*this, html); }

} // namespace wr_test
