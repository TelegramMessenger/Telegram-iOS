import CoreGraphics
import XCTest
@testable import ProfileModel

/// A bot's rows (slice 4a), as today's (`PeerInfoProfileItems.swift:262-628`): the about with its button and footer,
/// the agent's providers, the permissions, the trailing rows (Unblock, Report, Add to Group) and the affiliate program,
/// in today's section order; a footer, or the providers' card, moves the rows after it to the trailing card.
final class ProfileBotContentTests: XCTestCase {
    private func snapshot(about: String? = nil, note: String? = nil, isBlocked: Bool = false, isFake: Bool = false, isScam: Bool = false, bot: ProfileBotSnapshot) -> ProfileSnapshot {
        var s = ProfileSnapshot(
            title: "Bot",
            statusText: "bot",
            level: nil,
            badge: nil,
            look: .standard,
            buttons: [.message, .mute(isMuted: false), .more],
            isContact: false,
            isSupport: false,
            isDeleted: false,
            isBot: true,
            isFake: isFake,
            isScam: isScam,
            isBlocked: isBlocked,
            phone: nil,
            usernames: ProfileUsernames(main: "bot", additional: []),
            birthday: nil,
            about: about,
            note: note,
            headerHasMore: true,
            canReport: true,
            hasEncryptionKey: false
        )
        s.bot = bot
        return s
    }

    private let report = ProfileSectionRow.action(.report)

    func test_botSections_webApp() {
        let c = profileContent(snapshot(about: "Hello", bot: ProfileBotSnapshot(hasWebApp: true)))
        XCTAssertEqual(c.infoRows, [.username(main: "bot", additional: []), .botInfo("Hello", button: .openApp)])
        XCTAssertEqual(c.infoFooter, .appFooter)
        XCTAssertEqual(c.sections, [ProfileSection(id: .actions, header: nil, rows: [report], footer: nil)])

        // A web app without an about: the button alone, still with its footer.
        let bare = profileContent(snapshot(bot: ProfileBotSnapshot(hasWebApp: true)))
        XCTAssertEqual(bare.infoRows, [.username(main: "bot", additional: []), .botInfo("", button: .openApp)])
        XCTAssertEqual(bare.infoFooter, .appFooter)

        // No web app: the about without a button or footer.
        let plain = profileContent(snapshot(about: "Hello", bot: ProfileBotSnapshot()))
        XCTAssertEqual(plain.infoRows, [.username(main: "bot", additional: []), .botInfo("Hello", button: nil)])
        XCTAssertNil(plain.infoFooter)
    }

    func test_botSections_agentNoKeys() {
        let agent = ProfileAgentSnapshot(keys: [], activeProviderId: nil, canAddProvider: true)
        let c = profileContent(snapshot(bot: ProfileBotSnapshot(hasWebApp: true, agent: agent)))
        // Add Key wins over Open App.
        XCTAssertEqual(c.infoRows, [.username(main: "bot", additional: []), .botInfo("", button: .addAgentKey)])
        XCTAssertEqual(c.infoFooter, .agentAddKeyInfo)
        XCTAssertFalse(c.sections.contains(where: { $0.id == .agentProviders }))
    }

    func test_botSections_agentProviders() {
        let keys = [ProfileAgentKey(providerId: "a", title: "Alpha", vendor: "AlphaCo", iconFileId: 1), ProfileAgentKey(providerId: "b", title: "Beta", vendor: "", iconFileId: nil)]
        let c = profileContent(snapshot(about: "Hello", bot: ProfileBotSnapshot(agent: ProfileAgentSnapshot(keys: keys, activeProviderId: "b", canAddProvider: true))))
        XCTAssertEqual(c.infoRows.last, .botInfo("Hello", button: nil))
        XCTAssertNil(c.infoFooter)
        XCTAssertEqual(c.sections, [
            ProfileSection(id: .agentProviders, header: nil, rows: [
                .agentProvider(ProfileAgentProviderRow(providerId: "a", title: "Alpha", vendor: "AlphaCo", iconFileId: 1, isActive: false, isSelectable: true)),
                .agentProvider(ProfileAgentProviderRow(providerId: "b", title: "Beta", vendor: "", iconFileId: nil, isActive: true, isSelectable: true)),
                .agentAddProvider
            ], footer: .agentProvidersInfo),
            // The providers' card moved the cursor: the trailing rows come after it.
            ProfileSection(id: .actions, header: nil, rows: [report], footer: nil)
        ])

        // One key: never active, not selectable; every provider connected: no Add Another.
        let one = profileContent(snapshot(about: "Hello", bot: ProfileBotSnapshot(agent: ProfileAgentSnapshot(keys: [keys[0]], activeProviderId: "a", canAddProvider: false))))
        XCTAssertEqual(one.sections.first, ProfileSection(id: .agentProviders, header: nil, rows: [
            .agentProvider(ProfileAgentProviderRow(providerId: "a", title: "Alpha", vendor: "AlphaCo", iconFileId: 1, isActive: false, isSelectable: false))
        ], footer: .agentProvidersInfo))
    }

    func test_botSections_permissions() {
        var facts = ProfileBotPermissionFacts()
        facts.emojiStatusRequested = true
        facts.location = ProfileBotAccess(isRequested: true, isAllowed: false)
        facts.microphone = ProfileBotAccess(isRequested: false, isAllowed: true)
        let c = profileContent(snapshot(about: "Hello", bot: ProfileBotSnapshot(permissions: facts)))
        // No footer: the trailing rows stay where the info card's section is, before the permissions.
        XCTAssertEqual(c.sections, [
            ProfileSection(id: .actions, header: nil, rows: [report], footer: nil),
            ProfileSection(id: .permissions, header: .permissions, rows: [
                .permission(.emojiStatus, isOn: false),
                .permission(.location, isOn: false),
                .permission(.microphone, isOn: true)
            ], footer: nil)
        ])

        // The emoji status shows by the bot's flag alone, switched on.
        var managed = ProfileBotPermissionFacts()
        managed.canManageEmojiStatus = true
        XCTAssertEqual(profileContent(snapshot(bot: ProfileBotSnapshot(permissions: managed))).sections.last?.rows, [.permission(.emojiStatus, isOn: true)])

        // Nothing requested or allowed: no card.
        XCTAssertFalse(profileContent(snapshot(bot: ProfileBotSnapshot())).sections.contains(where: { $0.id == .permissions }))
    }

    func test_botSections_affiliateLast() {
        var facts = ProfileBotPermissionFacts()
        facts.camera = ProfileBotAccess(isRequested: true, isAllowed: true)
        let c = profileContent(snapshot(about: "Hello", bot: ProfileBotSnapshot(hasWebApp: true, affiliatePermille: 150, permissions: facts)))
        XCTAssertEqual(c.sections.map(\.id), [.permissions, .actions, .affiliate])
        XCTAssertEqual(c.sections.last, ProfileSection(id: .affiliate, header: nil, rows: [.affiliate(permille: 150)], footer: .affiliate(permille: 150)))

        // Today's nesting: no about, note, web app or agent button, no affiliate card.
        XCTAssertFalse(profileContent(snapshot(bot: ProfileBotSnapshot(affiliatePermille: 150))).sections.contains(where: { $0.id == .affiliate }))
    }

    func test_botSections_addToGroup() {
        let c = profileContent(snapshot(about: "Hello", bot: ProfileBotSnapshot(worksWithGroups: true)))
        XCTAssertEqual(c.sections, [ProfileSection(id: .actions, header: nil, rows: [report, .addToGroup], footer: .addToGroupInfo)])

        let managed = profileContent(snapshot(about: "Hello", bot: ProfileBotSnapshot(worksWithGroups: true, managedByName: "Manager")))
        XCTAssertEqual(managed.sections.last?.footer, .managedBy(name: "Manager"))

        // The verification wins over Add to Group.
        var verified = snapshot(about: "Hello", bot: ProfileBotSnapshot(worksWithGroups: true))
        verified.hasVerification = true
        XCTAssertEqual(profileContent(verified).sections, [ProfileSection(id: .actions, header: nil, rows: [report], footer: .verification)])
    }

    func test_botSections_blocked_unblock() {
        let blocked = profileContent(snapshot(about: "Hello", isBlocked: true, bot: ProfileBotSnapshot()))
        XCTAssertEqual(blocked.sections, [ProfileSection(id: .actions, header: nil, rows: [.action(.restartBot), report], footer: nil)])
        // Never Add to Contacts or Block for a bot.
        let unblocked = profileContent(snapshot(about: "Hello", bot: ProfileBotSnapshot()))
        XCTAssertEqual(unblocked.actionRows, [.report])
    }

    func test_botSections_footerMovesTrailing() {
        var s = snapshot(about: "Hello", bot: ProfileBotSnapshot(hasWebApp: true, permissions: ProfileBotPermissionFacts(canManageEmojiStatus: true)))
        s.hasBusinessHours = true
        let c = profileContent(s)
        XCTAssertEqual(c.infoRows, [.username(main: "bot", additional: []), .botInfo("Hello", button: .openApp)])
        XCTAssertEqual(c.infoFooter, .appFooter)
        XCTAssertEqual(c.sections, [
            ProfileSection(id: .permissions, header: .permissions, rows: [.permission(.emojiStatus, isOn: true)], footer: nil),
            ProfileSection(id: .actions, header: nil, rows: [.info(.businessHours), report], footer: nil)
        ])
    }

    func test_botSections_noFooterKeepsInfoCard() {
        var s = snapshot(about: "Hello", bot: ProfileBotSnapshot(permissions: ProfileBotPermissionFacts(canManageEmojiStatus: true)))
        s.hasBusinessHours = true
        let c = profileContent(s)
        XCTAssertEqual(c.infoRows, [.username(main: "bot", additional: []), .botInfo("Hello", button: nil), .businessHours])
        XCTAssertNil(c.infoFooter)
        XCTAssertEqual(c.sections.map(\.id), [.actions, .permissions])
    }

    func test_botSections_scamAndFake() {
        let rich = ProfileBotSnapshot(hasWebApp: true, agent: ProfileAgentSnapshot(keys: [], activeProviderId: nil, canAddProvider: true), affiliatePermille: 100)
        let fake = profileContent(snapshot(about: "Hello", note: "Mine", isFake: true, bot: rich))
        XCTAssertEqual(fake.infoRows, [.username(main: "bot", additional: []), .fakeBotWarning])
        XCTAssertNil(fake.infoFooter)
        XCTAssertEqual(fake.sections, [ProfileSection(id: .actions, header: nil, rows: [report], footer: nil)])

        let scam = profileContent(snapshot(about: "Hello", isScam: true, bot: rich))
        XCTAssertEqual(scam.infoRows, [.username(main: "bot", additional: []), .scamBotWarning])
        XCTAssertNil(scam.infoFooter)
    }

    func test_botSections_noCachedData_noAboutBlock() {
        // Today's about block needs the cached data; the trailing rows and the permissions do not.
        let c = profileContent(snapshot(about: "Hello", bot: ProfileBotSnapshot(hasCachedData: false, hasWebApp: true, worksWithGroups: true, affiliatePermille: 100)))
        XCTAssertEqual(c.infoRows, [.username(main: "bot", additional: [])])
        XCTAssertNil(c.infoFooter)
        XCTAssertEqual(c.sections, [ProfileSection(id: .actions, header: nil, rows: [report, .addToGroup], footer: .addToGroupInfo)])
    }

    func test_botSections_reaction_noBotRows() {
        var s = snapshot(about: "Hello", bot: ProfileBotSnapshot(worksWithGroups: true, permissions: ProfileBotPermissionFacts(canManageEmojiStatus: true)))
        s.reaction = ProfileReactionState(canDeleteReaction: false)
        // Opened from a reaction: its rows replace the trailing ones, the permissions included (today's `else`).
        XCTAssertEqual(profileContent(s).sections, [ProfileSection(id: .actions, header: nil, rows: [.action(.banAndReportReaction)], footer: nil)])
    }

    // MARK: - Own bots (slice 4b; `PeerInfoProfileItems.swift:343-354, 387, 501-537, 594-604`)

    func test_ownBot_appFooterAdmin() {
        // The admin footer whenever the about block shows, a web app or not; the agent's own footer wins.
        XCTAssertEqual(profileContent(snapshot(about: "Hello", bot: ProfileBotSnapshot(isOwn: true))).infoFooter, .appFooterAdmin)
        XCTAssertEqual(profileContent(snapshot(bot: ProfileBotSnapshot(hasWebApp: true, isOwn: true))).infoFooter, .appFooterAdmin)
        let agent = ProfileAgentSnapshot(keys: [], activeProviderId: nil, canAddProvider: true)
        XCTAssertEqual(profileContent(snapshot(bot: ProfileBotSnapshot(hasWebApp: true, agent: agent, isOwn: true))).infoFooter, .agentAddKeyInfo)
        // No about block: no footer.
        XCTAssertNil(profileContent(snapshot(bot: ProfileBotSnapshot(isOwn: true))).infoFooter)
    }

    func test_ownBot_noAffiliateNoReport() {
        let c = profileContent(snapshot(about: "Hello", bot: ProfileBotSnapshot(affiliatePermille: 100, isOwn: true)))
        XCTAssertFalse(c.sections.contains(where: { $0.id == .affiliate }))
        XCTAssertFalse(c.sections.contains(where: { $0.rows.contains(report) }))
    }

    func test_ownBot_botSettingsInTrailingCard() {
        let permissions = ProfileBotPermissionFacts(canManageEmojiStatus: true)
        // The admin footer moved the cursor: Bot Settings behind the permissions.
        let withFooter = profileContent(snapshot(about: "Hello", bot: ProfileBotSnapshot(permissions: permissions, isOwn: true)))
        XCTAssertEqual(withFooter.sections.map(\.id), [.permissions, .actions, .botInvite])
        XCTAssertEqual(withFooter.sections[1].rows, [.botSettings])
        // No about block, no footer: Bot Settings right after the info card.
        let withoutFooter = profileContent(snapshot(bot: ProfileBotSnapshot(permissions: permissions, isOwn: true)))
        XCTAssertEqual(withoutFooter.sections.map(\.id), [.actions, .permissions, .botInvite])
        XCTAssertEqual(withoutFooter.sections.first?.rows, [.botSettings])
        // Blocked: Restart Bot, then Bot Settings, then Add to Group.
        let blocked = profileContent(snapshot(isBlocked: true, bot: ProfileBotSnapshot(worksWithGroups: true, isOwn: true)))
        XCTAssertEqual(blocked.sections.first?.rows, [.action(.restartBot), .botSettings, .addToGroup])
    }

    func test_ownBot_balances() {
        let both = profileContent(snapshot(about: "Hello", bot: ProfileBotSnapshot(permissions: ProfileBotPermissionFacts(canManageEmojiStatus: true), isOwn: true, revenue: ProfileBotRevenue(hasTonRevenue: true, hasStarsRevenue: true))))
        XCTAssertEqual(both.sections.map(\.id), [.balances, .permissions, .actions, .botInvite])
        XCTAssertEqual(both.sections.first, ProfileSection(id: .balances, header: .balance, rows: [.balanceTon, .balanceStars], footer: nil))
        // Each row by its own revenue; another bot whose revenue the account sees gets them too (today's gate is the data).
        let stars = profileContent(snapshot(bot: ProfileBotSnapshot(revenue: ProfileBotRevenue(hasTonRevenue: false, hasStarsRevenue: true))))
        XCTAssertEqual(stars.sections.first(where: { $0.id == .balances })?.rows, [.balanceStars])
        XCTAssertFalse(profileContent(snapshot(bot: ProfileBotSnapshot(isOwn: true))).sections.contains(where: { $0.id == .balances }))
    }

    func test_ownBot_inviteToBot() {
        // An own bot's last card; not another's, and not when opened from a reaction (the test below).
        let own = profileContent(snapshot(about: "Hello", bot: ProfileBotSnapshot(worksWithGroups: true, isOwn: true)))
        XCTAssertEqual(own.sections.last, ProfileSection(id: .botInvite, header: nil, rows: [.inviteToBot], footer: nil))
        let other = profileContent(snapshot(about: "Hello", bot: ProfileBotSnapshot(worksWithGroups: true)))
        XCTAssertFalse(other.sections.contains(where: { $0.id == .botInvite }))
    }

    func test_ownBot_reaction_noOwnerRows() {
        var s = snapshot(about: "Hello", bot: ProfileBotSnapshot(isOwn: true, revenue: ProfileBotRevenue(hasTonRevenue: true, hasStarsRevenue: true)))
        s.reaction = ProfileReactionState(canDeleteReaction: false)
        XCTAssertEqual(profileContent(s).sections, [ProfileSection(id: .actions, header: nil, rows: [.action(.banAndReportReaction)], footer: nil)])
    }
}
