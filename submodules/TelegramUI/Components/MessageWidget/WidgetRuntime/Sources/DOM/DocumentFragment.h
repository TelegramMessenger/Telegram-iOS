#pragma once

#include "Sources/Engine/Cx.h"
#include "Sources/DOM/Node.h"

namespace wr {

class DocumentFragment : public Node {
public:
    DocumentFragment(Cx* ctx, Document& document) : Node(ctx, NodeType::DocumentFragment, &document) {}
    static Ref<DocumentFragment> construct(Cx* ctx);
    String nodeName(Cx* ctx) override { return String::fromUTF8(ctx, "#document-fragment"); }
    Ref<Node> cloneShallow(Cx* ctx, Document& document) override;

    /// A template's contents are hosted by the template (HTML); any other fragment has no host. "Host-including"
    /// walks go on from here to the host; every other ancestor walk stops at the fragment.
    Node* host() const { return m_host.isUndefined() ? nullptr : m_host.as<Node>(this->heap()); }
    void setHost(Cx* ctx, Node& host) { m_host.set(*this, host.object(ctx)); }
    void trace(Tracer& t) const override {
        m_host.mark(t);
        Node::trace(t);
    }
    void dispose() override {
        m_host.clear(*this);
        Node::dispose();
    }

private:
    /// A counted reference, traced: the template and its contents are a cycle the collector frees.
    Held m_host;
};

} // namespace wr
