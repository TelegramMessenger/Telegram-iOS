import XCTest
@testable import PrivacyAndSecurityModel

/// Privacy and Security's rows, against today's `privacyAndSecurityControllerEntries`
/// (`PrivacyAndSecurityController.swift:646-846`): which rows show, in what order, and the small value rules.
final class PrivacyAndSecurityModelTests: XCTestCase {
    private func input(websites: Int = 2, passkeys: Bool = true, loginEmail: Bool = true, premium: Bool = true, autoarchive: Bool = true, sim: Bool = false) -> PrivacyAndSecurityRowsInput {
        return PrivacyAndSecurityRowsInput(
            activeWebsitesCount: websites,
            displayPasskeys: passkeys,
            showsLoginEmail: loginEmail,
            showsPremiumRows: premium,
            canAutoarchive: autoarchive,
            showsSimVerification: sim
        )
    }

    private func rowAfter(_ row: PrivacyAndSecurityRow, in rows: [PrivacyAndSecurityRow]) -> PrivacyAndSecurityRow? {
        guard let index = rows.firstIndex(of: row), index + 1 < rows.count else {
            return nil
        }
        return rows[index + 1]
    }

    func test_everythingShown_isEveryRowInOrder() {
        XCTAssertEqual(privacyAndSecurityRows(self.input(sim: true)), PrivacyAndSecurityRow.allCases)
    }

    /// SIM Verification (SIM binding Part 3, spec K): shown only when asked, after Passkeys, or after Two-Step
    /// Verification when Passkeys is hidden.
    func testTheSimRowFollowsTheInput() {
        XCTAssertFalse(privacyAndSecurityRows(self.input(sim: false)).contains(.simVerification))
        XCTAssertFalse(PrivacyAndSecurityRowsInput(activeWebsitesCount: 2, displayPasskeys: true, showsLoginEmail: true, showsPremiumRows: true, canAutoarchive: true).showsSimVerification)

        let both = privacyAndSecurityRows(self.input(passkeys: true, sim: true))
        XCTAssertEqual(self.rowAfter(.passkeys, in: both), .simVerification)
        XCTAssertEqual(self.rowAfter(.simVerification, in: both), .messageAutoremoveTimeout)

        let noPasskeys = privacyAndSecurityRows(self.input(passkeys: false, sim: true))
        XCTAssertEqual(self.rowAfter(.twoStepVerification, in: noPasskeys), .simVerification)
        XCTAssertEqual(self.rowAfter(.simVerification, in: noPasskeys), .messageAutoremoveTimeout)
    }

    func testTheSimRowValue() {
        XCTAssertEqual(privacyAndSecuritySimVerificationValue(bound: true, primary: true), .thisDevice)
        XCTAssertEqual(privacyAndSecuritySimVerificationValue(bound: true, primary: false), .anotherDevice)
        XCTAssertEqual(privacyAndSecuritySimVerificationValue(bound: false, primary: false), .notSetUp)
        // `primary` without `bound` is not a main device the server stands behind.
        XCTAssertEqual(privacyAndSecuritySimVerificationValue(bound: false, primary: true), .notSetUp)
    }

    /// Raw values are the rows' stable ids: a new row takes the next free one and moves none.
    func testNoRawValueMoved() {
        let expected: [PrivacyAndSecurityRow: Int32] = [
            .blockedPeers: 1, .activeSessions: 2, .passcode: 3, .twoStepVerification: 4, .passkeys: 5,
            .messageAutoremoveTimeout: 6, .messageAutoremoveInfo: 7, .loginEmail: 8, .loginEmailInfo: 9,
            .privacyHeader: 10, .phoneNumber: 11, .lastSeen: 12, .profilePhoto: 13, .bio: 14, .gifts: 15,
            .birthday: 16, .savedMusic: 17, .forwards: 18, .calls: 19, .voiceMessages: 20, .messages: 21,
            .groups: 22, .groupsFooter: 23, .autoArchiveHeader: 25, .autoArchive: 26, .autoArchiveInfo: 27,
            .accountHeader: 28, .accountTimeout: 29, .accountInfo: 30, .dataSettings: 31, .dataSettingsInfo: 32,
            .openLinksIn: 33, .simVerification: 34
        ]
        XCTAssertEqual(expected.count, PrivacyAndSecurityRow.allCases.count)
        for row in PrivacyAndSecurityRow.allCases {
            XCTAssertEqual(row.rawValue, expected[row], "\(row)")
        }
    }

    func test_activeSessions_hiddenAtZero() {
        let rows = privacyAndSecurityRows(self.input(websites: 0))
        XCTAssertFalse(rows.contains(.activeSessions))
        XCTAssertEqual(self.rowAfter(.blockedPeers, in: rows), .passcode)
    }

    func test_passkeys_onlyWhenDisplayed() {
        let rows = privacyAndSecurityRows(self.input(passkeys: false))
        XCTAssertFalse(rows.contains(.passkeys))
        XCTAssertEqual(self.rowAfter(.twoStepVerification, in: rows), .messageAutoremoveTimeout)
    }

    func test_loginEmailRows_onlyWhenShown() {
        let rows = privacyAndSecurityRows(self.input(loginEmail: false))
        XCTAssertFalse(rows.contains(.loginEmail))
        XCTAssertFalse(rows.contains(.loginEmailInfo))
        XCTAssertEqual(self.rowAfter(.messageAutoremoveInfo, in: rows), .privacyHeader)
    }

    func test_premiumRows_onlyWhenShown() {
        let rows = privacyAndSecurityRows(self.input(premium: false))
        XCTAssertFalse(rows.contains(.voiceMessages))
        XCTAssertFalse(rows.contains(.messages))
        XCTAssertEqual(self.rowAfter(.calls, in: rows), .groups)
    }

    func test_autoArchiveSection_onlyWhenAvailable() {
        let rows = privacyAndSecurityRows(self.input(autoarchive: false))
        XCTAssertFalse(rows.contains(.autoArchiveHeader))
        XCTAssertFalse(rows.contains(.autoArchive))
        XCTAssertFalse(rows.contains(.autoArchiveInfo))
        XCTAssertEqual(self.rowAfter(.groupsFooter, in: rows), .accountHeader)
    }

    func test_showsLoginEmail() {
        XCTAssertTrue(privacyAndSecurityShowsLoginEmail(loginEmail: "a b", phone: nil, baseLanguageCode: "en"))
        XCTAssertTrue(privacyAndSecurityShowsLoginEmail(loginEmail: nil, phone: "79001234567", baseLanguageCode: "en"))
        XCTAssertTrue(privacyAndSecurityShowsLoginEmail(loginEmail: nil, phone: nil, baseLanguageCode: "ru"))
        XCTAssertFalse(privacyAndSecurityShowsLoginEmail(loginEmail: nil, phone: "441234567", baseLanguageCode: "en"))
        XCTAssertFalse(privacyAndSecurityShowsLoginEmail(loginEmail: nil, phone: nil, baseLanguageCode: "en"))
    }

    func test_hasLoginEmail() {
        XCTAssertTrue(privacyAndSecurityHasLoginEmail("a@b.c"))
        XCTAssertFalse(privacyAndSecurityHasLoginEmail("x y"))
        XCTAssertFalse(privacyAndSecurityHasLoginEmail(nil))
    }

    func test_showsPremiumRows() {
        XCTAssertTrue(privacyAndSecurityShowsPremiumRows(isPremiumDisabled: false, isPremium: false))
        XCTAssertFalse(privacyAndSecurityShowsPremiumRows(isPremiumDisabled: true, isPremium: false))
        XCTAssertTrue(privacyAndSecurityShowsPremiumRows(isPremiumDisabled: true, isPremium: true))
        XCTAssertTrue(privacyAndSecurityShowsPremiumRows(isPremiumDisabled: false, isPremium: true))
    }

    func test_blockedPeersValue() {
        XCTAssertEqual(privacyAndSecurityBlockedPeersValue(count: nil), .loading)
        XCTAssertEqual(privacyAndSecurityBlockedPeersValue(count: 0), PrivacyAndSecurityBlockedPeersValue.none)
        XCTAssertEqual(privacyAndSecurityBlockedPeersValue(count: 5), .count(5))
    }

    func test_accountTimeoutMonths() {
        XCTAssertEqual(privacyAndSecurityAccountTimeoutMonths(seconds: 0), 1)
        XCTAssertEqual(privacyAndSecurityAccountTimeoutMonths(seconds: 6 * 2_592_000), 6)
        XCTAssertEqual(privacyAndSecurityAccountTimeoutMonths(seconds: 12 * 2_592_000 + 5), 12)
        XCTAssertEqual(privacyAndSecurityAccountTimeoutMonths(seconds: 31_536_000), 12)
    }
}
