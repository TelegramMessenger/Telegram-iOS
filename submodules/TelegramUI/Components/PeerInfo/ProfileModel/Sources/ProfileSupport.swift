/// The support note about a user, as a support account's profile shows it first in the info card.
public enum ProfileSupportInfo: Equatable {
    /// No note yet: the row adds one.
    case add
    /// The note, labelled with its date and author.
    case info(label: String, text: String)
}

func profileSupportInfoInteraction(_ info: ProfileSupportInfo) -> ProfileRowInteraction {
    switch info {
    case .add:
        return ProfileRowInteraction(tap: .perform(.editSupportInfo), menu: [])
    case .info:
        return ProfileRowInteraction(tap: .none, menu: [
            .item(ProfileMenuItem(kind: .editSupportInfoRow, action: .editSupportInfo)),
            .item(ProfileMenuItem(kind: .copySupportInfo, action: .copySupportInfo))
        ])
    }
}
