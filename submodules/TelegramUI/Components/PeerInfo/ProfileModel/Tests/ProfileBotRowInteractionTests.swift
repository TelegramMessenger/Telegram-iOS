import XCTest
@testable import ProfileModel

/// What a bot's rows do (slice 4a), as today's items' actions (`PeerInfoProfileItems.swift:282-627`): the about's
/// button, a provider's tap (only among several) and its menu (Delete), Add Another, the affiliate program, Add to
/// Group; a permission's switch takes the tap, the row none.
final class ProfileBotRowInteractionTests: XCTestCase {
    func test_aboutButton() {
        XCTAssertEqual(profileAboutButtonAction(.openApp), .openBotApp)
        XCTAssertEqual(profileAboutButtonAction(.addAgentKey), .connectAgent)
    }

    /// Today's provider row: a tap runs its action (made active, only among several), else opens its menu
    /// (`PeerInfoScreenAgentProviderItem.swift:140-149`).
    func test_agentProvider_tapSelectsAmongSeveral_elseMenu() {
        let several = ProfileAgentProviderRow(providerId: "a", title: "Alpha", vendor: "AlphaCo", iconFileId: nil, isActive: false, isSelectable: true)
        let interaction = profileSectionRowInteraction(.agentProvider(several))
        XCTAssertEqual(interaction?.tap, .perform(.setAgentActiveProvider("a")))
        XCTAssertEqual(interaction?.menu, [.item(ProfileMenuItem(kind: .deleteAgentProvider, isDestructive: true, action: .disconnectAgentProvider("a")))])

        let one = ProfileAgentProviderRow(providerId: "a", title: "Alpha", vendor: "AlphaCo", iconFileId: nil, isActive: false, isSelectable: false)
        XCTAssertEqual(profileSectionRowInteraction(.agentProvider(one))?.tap, .menu)
        XCTAssertFalse(profileSectionRowInteraction(.agentProvider(one))?.menu.isEmpty ?? true)
    }

    /// A blocked bot's row reads "Restart Bot" (today's `Bot_Unblock`) and unblocks it.
    func test_restartBot_unblocks() {
        XCTAssertEqual(profileActionRowAction(.restartBot), .unblock)
    }

    /// Slice 4b: Bot Settings opens edit mode (`openEditing`); the balances open today's revenue screens.
    func test_ownBotRows_taps() {
        XCTAssertEqual(profileSectionRowInteraction(.botSettings), ProfileRowInteraction(tap: .perform(.editProfile), menu: []))
        XCTAssertEqual(profileSectionRowInteraction(.balanceTon), ProfileRowInteraction(tap: .perform(.openBotRevenue), menu: []))
        XCTAssertEqual(profileSectionRowInteraction(.balanceStars), ProfileRowInteraction(tap: .perform(.openBotStarsRevenue), menu: []))
    }

    func test_rowsTaps() {
        XCTAssertEqual(profileSectionRowInteraction(.agentAddProvider)?.tap, .perform(.connectAgent))
        XCTAssertEqual(profileSectionRowInteraction(.affiliate(permille: 100))?.tap, .perform(.openAffiliateProgram))
        XCTAssertEqual(profileSectionRowInteraction(.addToGroup)?.tap, .perform(.addBotToGroup))
        XCTAssertEqual(profileSectionRowInteraction(.inviteToBot)?.tap, .perform(.inviteUsersToBot))
        // The switch takes the tap; the row has none and no menu.
        let permission = profileSectionRowInteraction(.permission(.camera, isOn: true))
        XCTAssertEqual(permission?.tap, ProfileRowTap.none)
        XCTAssertEqual(permission?.menu, [])
        XCTAssertEqual(profileBotPermissionToggle(.camera, isOn: true), .setBotPermission(.camera, isOn: false))
        // Info and action rows keep their own interactions.
        XCTAssertNil(profileSectionRowInteraction(.action(.report)))
        XCTAssertNil(profileSectionRowInteraction(.info(.businessHours)))
    }
}
