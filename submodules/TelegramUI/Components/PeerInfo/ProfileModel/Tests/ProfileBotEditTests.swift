import XCTest
@testable import ProfileModel

/// An own bot's edit mode (slice 4b): today's rows (`PeerInfoProfileItems.swift:1020-1089, 1165-1169`) and Done
/// (`PeerInfoScreen.swift:1846-1902`).
final class ProfileBotEditTests: XCTestCase {
    private func facts(username: String? = "testbot", affiliate: ProfileBotAffiliateEdit? = nil, canVerifyAccounts: Bool = false, community: ProfileBotCommunityEdit = .none, isContact: Bool = false) -> ProfileBotEditFacts {
        return ProfileBotEditFacts(username: username, affiliate: affiliate, canVerifyAccounts: canVerifyAccounts, community: community, isContact: isContact)
    }

    func test_botEdit_sectionsInOrder() {
        XCTAssertEqual(profileBotEditSections(facts(affiliate: .running(permille: 150), canVerifyAccounts: true)), [
            [.botUsername("testbot"), .botAffiliate(.running(permille: 150))],
            [.botVerifyAccounts],
            [.botEditIntro, .botEditCommands, .botChangeSettings, .botFatherInfo],
            [.botAddToCommunity, .botCommunityInfo]
        ])
    }

    func test_botEdit_usernameBareWithout() {
        XCTAssertEqual(profileBotEditSections(facts(username: nil)).first?.first, .botUsername(nil))
    }

    func test_botEdit_affiliateGated() {
        // Shown only where the app configuration allows the program; "Off" without a running one.
        XCTAssertEqual(profileBotEditSections(facts()).first, [.botUsername("testbot")])
        XCTAssertEqual(profileBotEditSections(facts(affiliate: .off)).first, [.botUsername("testbot"), .botAffiliate(.off)])
    }

    func test_botEdit_verifyOnlyForVerifiers() {
        XCTAssertFalse(profileBotEditSections(facts()).joined().contains(.botVerifyAccounts))
        XCTAssertTrue(profileBotEditSections(facts(canVerifyAccounts: true)).joined().contains(.botVerifyAccounts))
    }

    func test_botEdit_communityCases() {
        XCTAssertEqual(profileBotEditSections(facts(community: .linked(isMember: true))).last, [.botCommunity, .botRemoveFromCommunity])
        // Linked, but the account is not a member: nothing.
        XCTAssertFalse(profileBotEditSections(facts(community: .linked(isMember: false))).joined().contains(where: { row in
            return [.botCommunity, .botRemoveFromCommunity, .botAddToCommunity, .botCommunityInfo].contains(row)
        }))
        XCTAssertEqual(profileBotEditSections(facts(community: .none)).last, [.botAddToCommunity, .botCommunityInfo])
    }

    func test_botEdit_deleteContactForAContact() {
        let sections = profileBotEditSections(facts(isContact: true))
        // After the BotFather rows and their comment, before the community's.
        XCTAssertEqual(sections[1], [.botEditIntro, .botEditCommands, .botChangeSettings, .botFatherInfo])
        XCTAssertEqual(sections[2], [.deleteContact])
        XCTAssertFalse(profileBotEditSections(facts()).joined().contains(.deleteContact))
    }

    func test_botSave_unchanged() {
        XCTAssertEqual(profileBotSave(name: "Bot", about: "Hi", originalName: "Bot", originalAbout: "Hi", maxAboutLength: 70), .unchanged)
        // An unchanged description longer than the account's limit (BotFather allows more) does not block Done.
        let long = String(repeating: "a", count: 100)
        XCTAssertEqual(profileBotSave(name: "Bot", about: long, originalName: "Bot", originalAbout: long, maxAboutLength: 70), .unchanged)
    }

    func test_botSave_aboutTooLong() {
        let limit = String(repeating: "a", count: 70)
        XCTAssertEqual(profileBotSave(name: "Bot", about: limit + "a", originalName: "Bot", originalAbout: "", maxAboutLength: 70), .aboutTooLong)
        XCTAssertEqual(profileBotSave(name: "Bot", about: limit, originalName: "Bot", originalAbout: "", maxAboutLength: 70), .save(name: nil, about: limit))
    }

    func test_botSave_emptyNameRefused() {
        XCTAssertEqual(profileBotSave(name: "", about: "Hi", originalName: "Bot", originalAbout: "Hi", maxAboutLength: 70), .invalidName)
        XCTAssertEqual(profileBotSave(name: "   ", about: "New", originalName: "Bot", originalAbout: "Hi", maxAboutLength: 70), .invalidName)
    }

    func test_botSave_onlyWhatChanged() {
        XCTAssertEqual(profileBotSave(name: "New", about: "Hi", originalName: "Bot", originalAbout: "Hi", maxAboutLength: 70), .save(name: "New", about: nil))
        XCTAssertEqual(profileBotSave(name: "Bot", about: "", originalName: "Bot", originalAbout: "Hi", maxAboutLength: 70), .save(name: nil, about: ""))
        XCTAssertEqual(profileBotSave(name: "New", about: "Bye", originalName: "Bot", originalAbout: "Hi", maxAboutLength: 70), .save(name: "New", about: "Bye"))
    }

    func test_botSave_withoutEditableInfo() {
        XCTAssertEqual(profileBotSaveRoute(hasEditableBotInfo: true, isContact: true), .bot)
        XCTAssertEqual(profileBotSaveRoute(hasEditableBotInfo: false, isContact: true), .contact)
        XCTAssertEqual(profileBotSaveRoute(hasEditableBotInfo: false, isContact: false), .leave)
    }

    /// What each edit row does (today's items' actions): the screens, BotFather's chat with a start payload (or plain
    /// from the comment's link), the community's.
    func test_botEdit_rowActions() {
        XCTAssertEqual(profileBotEditRowAction(.botUsername("x")), .openBotUsername)
        XCTAssertEqual(profileBotEditRowAction(.botAffiliate(.off)), .openBotAffiliateSetup)
        XCTAssertEqual(profileBotEditRowAction(.botVerifyAccounts), .verifyBotAccounts)
        XCTAssertEqual(profileBotEditRowAction(.botEditIntro), .openBotFather(.intro))
        XCTAssertEqual(profileBotEditRowAction(.botEditCommands), .openBotFather(.commands))
        XCTAssertEqual(profileBotEditRowAction(.botChangeSettings), .openBotFather(.settings))
        XCTAssertEqual(profileBotEditRowAction(.botFatherInfo), .openBotFather(.chat))
        XCTAssertEqual(profileBotEditRowAction(.botCommunity), .openBotCommunity)
        XCTAssertEqual(profileBotEditRowAction(.botRemoveFromCommunity), .removeBotFromCommunity)
        XCTAssertEqual(profileBotEditRowAction(.botAddToCommunity), .addBotToCommunity)
        XCTAssertNil(profileBotEditRowAction(.botCommunityInfo))
        XCTAssertNil(profileBotEditRowAction(.deleteContact))
    }

    /// Today's start payloads (`PeerInfoProfileItems.swift:1052-1060`).
    func test_botFather_payloads() {
        XCTAssertEqual(profileBotFatherPayload(.intro, username: "mybot"), "mybot-intro")
        XCTAssertEqual(profileBotFatherPayload(.commands, username: "mybot"), "mybot-commands")
        XCTAssertEqual(profileBotFatherPayload(.settings, username: "mybot"), "mybot")
        XCTAssertNil(profileBotFatherPayload(.chat, username: "mybot"))
        XCTAssertEqual(profileBotFatherPayload(.intro, username: nil), "-intro")
    }

    func test_botDescriptionCap() {
        XCTAssertEqual(profileBotDescriptionCap, 255)
    }

    /// Final review I2: a bot's names card has its name alone, whose Return closes the keyboard (a hidden last-name
    /// field must never take focus); a user's moves from the first name to the last, which closes it.
    func test_nameFields_botHasOneField_returnDismisses() {
        XCTAssertEqual(profileEditNameFields(isBot: false), [.first, .last])
        XCTAssertEqual(profileEditNameFields(isBot: true), [.first])
        XCTAssertEqual(profileEditNameReturn(from: .first, isBot: false), .last)
        XCTAssertNil(profileEditNameReturn(from: .last, isBot: false))
        XCTAssertNil(profileEditNameReturn(from: .first, isBot: true))
    }
}
