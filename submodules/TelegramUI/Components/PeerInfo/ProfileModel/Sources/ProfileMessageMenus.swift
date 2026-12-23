/// Which of the tabs' menus: a list row's (files, music, voice, links, search results; K §1.3) or a grid tile's long-press
/// preview (media, GIFs; K §1.4).
public enum ProfileMessageMenuStyle: Equatable {
    case listRow
    case gridPreview
}

/// Whom a delete's global option names (K §1.2): a broadcast channel, a user (by name), or anyone else.
public enum ProfileDeleteNaming: Equatable {
    case broadcastChannel
    case user(name: String)
    case other
}

/// What a message menu reads (today's conditions, resolved by the screen).
public struct ProfileMessageMenuInput: Equatable {
    public var message: ProfileMessageRef
    public var style: ProfileMessageMenuStyle
    /// A list row's link preview URL (`ListMessageSnippetItemNode.currentPrimaryUrl`); grid previews never copy a link.
    public var linkForCopying: String?
    /// The message's or the chat's copy protection.
    public var isCopyProtected: Bool
    /// The message is in a secret chat.
    public var isSecretChat: Bool
    /// List rows: `message.minAutoremoveOrClearTimeout != nil`.
    public var hasAutoremoveTimeout: Bool
    /// Grid previews: `message.containsSecretMedia`.
    public var containsSecretMedia: Bool
    public var canDeleteGlobally: Bool
    public var canDeleteLocally: Bool
    /// The message's own peer: the menus name it, not the profile's. Nil while that peer is unknown: no Delete (today's
    /// submenu looks the peer up and lists nothing without it).
    public var deleteNaming: ProfileDeleteNaming?
    /// The in-profile search is open: a list row offers no Select.
    public var isSearching: Bool

    public init(message: ProfileMessageRef, style: ProfileMessageMenuStyle, linkForCopying: String?, isCopyProtected: Bool, isSecretChat: Bool, hasAutoremoveTimeout: Bool, containsSecretMedia: Bool, canDeleteGlobally: Bool, canDeleteLocally: Bool, deleteNaming: ProfileDeleteNaming?, isSearching: Bool) {
        self.message = message
        self.style = style
        self.linkForCopying = linkForCopying
        self.isCopyProtected = isCopyProtected
        self.isSecretChat = isSecretChat
        self.hasAutoremoveTimeout = hasAutoremoveTimeout
        self.containsSecretMedia = containsSecretMedia
        self.canDeleteGlobally = canDeleteGlobally
        self.canDeleteLocally = canDeleteLocally
        self.deleteNaming = deleteNaming
        self.isSearching = isSearching
    }
}

/// A message's long-press menu (K §1.3, §1.4): View in Chat; a list row's Copy Link; Forward unless copying is
/// forbidden; Delete, whose options replace the menu; and Select (a list row's only while not searching).
public func profileMessageMenu(_ input: ProfileMessageMenuInput) -> [ProfileMenuEntry] {
    let message = input.message
    var entries: [ProfileMenuEntry] = [
        .item(ProfileMenuItem(kind: .viewInChat, action: .viewMessageInChat(message)))
    ]

    let canForward: Bool
    switch input.style {
    case .listRow:
        if let link = input.linkForCopying {
            entries.append(.item(ProfileMenuItem(kind: .copyLink, action: .copyLink(link))))
        }
        canForward = !input.isCopyProtected && !input.isSecretChat && !input.hasAutoremoveTimeout
    case .gridPreview:
        canForward = !input.isCopyProtected && !input.containsSecretMedia && !input.isSecretChat
    }
    if canForward {
        entries.append(.item(ProfileMenuItem(kind: .forward, action: .forwardMessages([message]))))
    }

    let deleteOptions = input.deleteNaming.flatMap { naming in
        profileDeleteOptions(messages: [message], naming: naming, canDeleteGlobally: input.canDeleteGlobally, canDeleteLocally: input.canDeleteLocally, isSelectionPanel: false)
    } ?? []
    if !deleteOptions.isEmpty {
        entries.append(.item(ProfileMenuItem(kind: .delete, isDestructive: true, action: nil, submenu: deleteOptions.map { .item($0) }, replacesMenu: true)))
    }

    switch input.style {
    case .listRow:
        if !input.isSearching {
            entries.append(.separator)
            entries.append(.item(ProfileMenuItem(kind: .select(inPreview: false), action: .selectMessage(message))))
        }
    case .gridPreview:
        entries.append(.separator)
        entries.append(.item(ProfileMenuItem(kind: .select(inPreview: true), action: .selectMessage(message))))
    }
    return entries
}

/// The selection panel's delete sheet (K §5.3): it names the profile's peer, and a broadcast channel's global option says
/// "for me" there.
public func profileDeleteSheet(messages: [ProfileMessageRef], naming: ProfileDeleteNaming, canDeleteGlobally: Bool, canDeleteLocally: Bool) -> [ProfileMenuItem] {
    return profileDeleteOptions(messages: messages, naming: naming, canDeleteGlobally: canDeleteGlobally, canDeleteLocally: canDeleteLocally, isSelectionPanel: true)
}

/// The global option, then the local one (K §1.2, today's two copies, ported once).
private func profileDeleteOptions(messages: [ProfileMessageRef], naming: ProfileDeleteNaming, canDeleteGlobally: Bool, canDeleteLocally: Bool, isSelectionPanel: Bool) -> [ProfileMenuItem] {
    var items: [ProfileMenuItem] = []
    if canDeleteGlobally {
        let kind: ProfileMenuItemKind
        switch naming {
        case .broadcastChannel:
            kind = isSelectionPanel ? .deleteMessagesForMe : .deleteMessagesForEveryone
        case let .user(name):
            kind = .deleteMessagesFor(name: name)
        case .other:
            kind = .deleteMessagesForEveryone
        }
        items.append(ProfileMenuItem(kind: kind, isDestructive: true, action: .deleteMessages(messages, forEveryone: true)))
    }
    if canDeleteLocally {
        items.append(ProfileMenuItem(kind: .deleteMessagesForMe, isDestructive: true, action: .deleteMessages(messages, forEveryone: false)))
    }
    return items
}
