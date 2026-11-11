import SwiftUI
import TDShim

struct ChatRowView: View {
    let row: ChatRow
    var onRequestDownload: (Int) -> Void = { _ in }
    var onCancelDownload: (Int) -> Void = { _ in }

    var body: some View {
        // Two lines, like Messages/WhatsApp on the watch: name with the timestamp in the
        // trailing corner, then the preview with the unread badge (or the outgoing-unread
        // dot) trailing. A small avatar sits centred against both lines.
        HStack(alignment: .center, spacing: 8) {
            AvatarView(
                avatar: row.avatar,
                onRequestDownload: onRequestDownload,
                onCancelDownload: onCancelDownload,
                size: 28
            )
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(row.title)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .truncationMode(.tail)
                    if row.isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 4)
                    if let date = row.lastMessageDate {
                        Text(chatListCornerTimestamp(date, now: Date()))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
                HStack(alignment: .center, spacing: 6) {
                    previewText
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if row.unreadCount > 0 {
                        unreadBadge
                    } else if row.isUnreadOutgoing {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 6, height: 6)
                            .accessibilityIdentifier("chatRow.\(row.id).unreadOutgoing")
                    }
                }
                .frame(minHeight: 17)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("chatRow.\(row.id)")
    }

    /// Preview line; a local draft gets Telegram's red "Draft:" prefix, and in groups the
    /// sender prefix ("Jennie: …", "You: …") reads in white, as in the watch design. An
    /// empty preview still renders (as a blank line) so every row keeps the same height.
    private var previewText: Text {
        let draftPrefix = "Draft: "
        if row.preview.hasPrefix(draftPrefix) {
            return Text("Draft: ").foregroundStyle(.red) + Text(row.preview.dropFirst(draftPrefix.count))
        }
        if isGroup, let range = row.preview.range(of: ": ") {
            let name = row.preview[row.preview.startIndex..<range.upperBound]
            return Text(String(name)).foregroundStyle(.primary) + Text(row.preview[range.upperBound...])
        }
        return Text(row.preview.isEmpty ? " " : row.preview)
    }

    /// Basic groups and non-channel supergroups — the chats whose previews carry a sender prefix.
    private var isGroup: Bool {
        switch row.chatType {
        case .chatTypeBasicGroup: return true
        case .chatTypeSupergroup(let s): return !s.isChannel
        default: return false
        }
    }

    private var unreadBadge: some View {
        Text(row.unreadCount > 999 ? "999+" : "\(row.unreadCount)")
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .padding(.horizontal, 5)
            .frame(minWidth: 17, minHeight: 17)
            .background(Capsule().fill(row.isMuted ? Color.white.opacity(0.22) : Color.accentColor))
            .foregroundStyle(.white)
    }
}

#if DEBUG
#Preview("Unread private") {
    ChatRowView(row: ChatRow(
        id: 1,
        title: "Alice Smith",
        preview: "Hey, are you around?",
        unreadCount: 3,
        isMuted: false,
        order: 100,
        chatType: .chatTypePrivate(.init(userId: 1)),
        canSend: true,
        draftText: "",
        lastReadInboxMessageId: 0,
        lastReadOutboxMessageId: 0,
        lastMessageId: nil,
        lastMessageDate: Int(Date().timeIntervalSince1970) - 600,
        avatar: AvatarVisual(kind: .normal, initials: "AS", colorIndex: 0, photoFileId: nil, photoLocalPath: nil, mini: nil)
    ))
    .padding()
}

#Preview("Muted channel") {
    ChatRowView(row: ChatRow(
        id: 2,
        title: "iOS Dev Weekly",
        preview: "New issue: SwiftUI tips",
        unreadCount: 0,
        isMuted: true,
        order: 50,
        chatType: .chatTypeSupergroup(.init(isChannel: true, supergroupId: 9)),
        canSend: false,
        draftText: "",
        lastReadInboxMessageId: 0,
        lastReadOutboxMessageId: 0,
        lastMessageId: nil,
        lastMessageDate: Int(Date().timeIntervalSince1970) - 600,
        avatar: AvatarVisual(kind: .normal, initials: "ID", colorIndex: 3, photoFileId: nil, photoLocalPath: nil, mini: nil)
    ))
    .padding()
}

#Preview("Muted with unread") {
    ChatRowView(row: ChatRow(
        id: 3,
        title: "Swift Forums",
        preview: "12 new posts in language-evolution",
        unreadCount: 12,
        isMuted: true,
        order: 80,
        chatType: .chatTypeSupergroup(.init(isChannel: true, supergroupId: 10)),
        canSend: false,
        draftText: "",
        lastReadInboxMessageId: 0,
        lastReadOutboxMessageId: 0,
        lastMessageId: nil,
        lastMessageDate: Int(Date().timeIntervalSince1970) - 600,
        avatar: AvatarVisual(kind: .normal, initials: "SF", colorIndex: 5, photoFileId: nil, photoLocalPath: nil, mini: nil)
    ))
    .padding()
}

#Preview("Long title muted") {
    ChatRowView(row: ChatRow(
        id: 4,
        title: "Aleksandr Konstantinovich Romanov",
        preview: "let's grab lunch on Thursday around noon",
        unreadCount: 1,
        isMuted: true,
        order: 70,
        chatType: .chatTypePrivate(.init(userId: 4)),
        canSend: true,
        draftText: "",
        lastReadInboxMessageId: 0,
        lastReadOutboxMessageId: 0,
        lastMessageId: nil,
        lastMessageDate: Int(Date().timeIntervalSince1970) - 600,
        avatar: AvatarVisual(kind: .normal, initials: "AK", colorIndex: 2, photoFileId: nil, photoLocalPath: nil, mini: nil)
    ))
    .padding()
}

#Preview("Big unread") {
    ChatRowView(row: ChatRow(
        id: 5,
        title: "Family",
        preview: "Mom: don't forget to call your grandmother",
        unreadCount: 999,
        isMuted: false,
        order: 90,
        chatType: .chatTypeBasicGroup(.init(basicGroupId: 11)),
        canSend: true,
        draftText: "",
        lastReadInboxMessageId: 0,
        lastReadOutboxMessageId: 0,
        lastMessageId: nil,
        lastMessageDate: Int(Date().timeIntervalSince1970) - 600,
        avatar: AvatarVisual(kind: .normal, initials: "F", colorIndex: 5, photoFileId: nil, photoLocalPath: nil, mini: nil)
    ))
    .padding()
}

#Preview("Read unmuted") {
    ChatRowView(row: ChatRow(
        id: 6,
        title: "Bob",
        preview: "ok, see you then",
        unreadCount: 0,
        isMuted: false,
        order: 40,
        chatType: .chatTypePrivate(.init(userId: 6)),
        canSend: true,
        draftText: "",
        lastReadInboxMessageId: 0,
        lastReadOutboxMessageId: 0,
        lastMessageId: nil,
        lastMessageDate: Int(Date().timeIntervalSince1970) - 600,
        avatar: AvatarVisual(kind: .normal, initials: "B", colorIndex: 4, photoFileId: nil, photoLocalPath: nil, mini: nil)
    ))
    .padding()
}

#Preview("Unread outgoing") {
    ChatRowView(row: ChatRow(
        id: 7,
        title: "Carol",
        preview: "on my way",
        unreadCount: 0,
        isMuted: false,
        order: 95,
        chatType: .chatTypePrivate(.init(userId: 7)),
        canSend: true,
        draftText: "",
        lastReadInboxMessageId: 0,
        lastReadOutboxMessageId: 4,
        lastMessageId: 5,
        lastMessageDate: Int(Date().timeIntervalSince1970) - 120,
        avatar: AvatarVisual(kind: .normal, initials: "C", colorIndex: 1, photoFileId: nil, photoLocalPath: nil, mini: nil),
        isUnreadOutgoing: true
    ))
    .padding()
}
#endif
