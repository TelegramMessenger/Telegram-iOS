#pragma once

#include "Sources/Engine/Cx.h"
#include "Sources/DOM/Node.h"

namespace wr {

class CharacterData : public Node {
public:
    CharacterData(Cx* ctx, NodeType type, Document& document, String data);
    /// The data; the default String when empty.
    String dataString(Cx* ctx) const;
    /// Replaces the data (DOM "replace data" for the whole range, without the range bookkeeping).
    void setDataString(Cx* ctx, String data);
    /// limit.batch: counts a change of the data, once per batch (Node::countsChange); setDataString counts its own.
    void countDataChange(Cx* ctx);
    /// Takes `other`'s place in the count, its data's stamp included (replaceAllChildren's sole text).
    void takeTextCountOf(const CharacterData& other) {
        this->takeCountOf(other);
        m_dataOpBatch = other.m_dataOpBatch;
    }
    /// Counts as a node never inserted, its data's stamp included (Node::forgetCount).
    void forgetTextCount() {
        this->forgetCount();
        m_dataOpBatch = 0;
    }

    String data(Cx* ctx) { return this->dataString(ctx); }
    void setData(Cx* ctx, LegacyNullToEmptyString value) { this->setDataString(ctx, std::move(value)); }
    uint32_t length(Cx*) { return m_data.length(); }
    String substringData(Cx* ctx, uint32_t offset, uint32_t count);
    void appendData(Cx* ctx, String data) { this->replaceData(ctx, this->length(ctx), 0, std::move(data)); }
    void insertData(Cx* ctx, uint32_t offset, String data) { this->replaceData(ctx, offset, 0, std::move(data)); }
    void deleteData(Cx* ctx, uint32_t offset, uint32_t count) { this->replaceData(ctx, offset, count, String()); }
    void replaceData(Cx* ctx, uint32_t offset, uint32_t count, String data);

    bool equalsShallow(Cx* ctx, Node& other) override {
        return this->dataString(ctx).equals(ctx, static_cast<CharacterData&>(other).dataString(ctx));
    }
    void dispose() override {
        m_data = String();
        Node::dispose();
    }

private:
    /// The data, in the runtime's storage (spec §6; on QuickJS a String made from script's string views it).
    String m_data;
    /// The batch of the data's last counted change (countDataChange).
    uint64_t m_dataOpBatch = 0;
};

class Text : public CharacterData {
public:
    Text(Cx* ctx, Document& document, String data) : CharacterData(ctx, NodeType::Text, document, std::move(data)) {}
    static Ref<Text> make(Cx* ctx, Document& document, String data);
    static Ref<Text> construct(Cx* ctx, String data);
    String nodeName(Cx* ctx) override { return String::fromUTF8(ctx, "#text"); }
    Ref<Text> splitText(Cx* ctx, uint32_t offset);
    String wholeText(Cx* ctx);
    Ref<Node> cloneShallow(Cx* ctx, Document& document) override { return make(ctx, document, this->dataString(ctx)); }
};

class Comment : public CharacterData {
public:
    Comment(Cx* ctx, Document& document, String data) : CharacterData(ctx, NodeType::Comment, document, std::move(data)) {}
    static Ref<Comment> make(Cx* ctx, Document& document, String data);
    static Ref<Comment> construct(Cx* ctx, String data);
    String nodeName(Cx* ctx) override { return String::fromUTF8(ctx, "#comment"); }
    Ref<Node> cloneShallow(Cx* ctx, Document& document) override { return make(ctx, document, this->dataString(ctx)); }
};

/// The main document (DOMState::document): the node document constructors give a new node.
Document& globalDocument(Cx* ctx);

} // namespace wr
