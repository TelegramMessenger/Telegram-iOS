#pragma once

#include "Sources/Engine/Cx.h"
#include "Generated/Bindings.h"
#include "Sources/DOM/Node.h"

namespace wr {

class DocumentType : public Node {
public:
    DocumentType(Cx* ctx, Document& document, String name, String publicId, String systemId)
        : Node(ctx, NodeType::DocumentType, &document) {
        m_name.set(*this, ctx->string(name));
        m_publicId.set(*this, ctx->string(publicId));
        m_systemId.set(*this, ctx->string(systemId));
    }
    String nodeName(Cx* ctx) override { return this->name(ctx); }
    String name(Cx* ctx) { return ctx->toString(m_name.get(ctx)); }
    String publicId(Cx* ctx) { return ctx->toString(m_publicId.get(ctx)); }
    String systemId(Cx* ctx) { return ctx->toString(m_systemId.get(ctx)); }
    Ref<Node> cloneShallow(Cx* ctx, Document& document) override {
        return create<DocumentType>(ctx, idl::kDocumentType, ctx, document, this->name(ctx), this->publicId(ctx), this->systemId(ctx));
    }
    bool equalsShallow(Cx* ctx, Node& other) override {
        auto& o = static_cast<DocumentType&>(other);
        return this->name(ctx).equals(ctx, o.name(ctx)) && this->publicId(ctx).equals(ctx, o.publicId(ctx)) && this->systemId(ctx).equals(ctx, o.systemId(ctx));
    }
    void dispose() override {
        m_name.clear(*this);
        m_publicId.clear(*this);
        m_systemId.clear(*this);
        Node::dispose();
    }

private:
    Held m_name;
    Held m_publicId;
    Held m_systemId;
};

} // namespace wr
