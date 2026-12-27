import Foundation
import Postbox
import XCTest
@testable import TelegramCore

final class AccountStateContractTests: XCTestCase {
    private typealias Contents = UnauthorizedAccountStateContents

    func testEverySentCodeFormat() {
        assertRecord(SentAuthorizationCodeType.otherSession(length: 5), [("v", .int(0)), ("l", .int(5))])
        assertRecord(SentAuthorizationCodeType.sms(length: 6), [("v", .int(1)), ("l", .int(6))])
        assertRecord(SentAuthorizationCodeType.call(length: 4), [("v", .int(2)), ("l", .int(4))])
        assertRecord(SentAuthorizationCodeType.flashCall(pattern: "*123"), [("v", .int(3)), ("p", .string("*123"))])
        assertRecord(SentAuthorizationCodeType.missedCall(numberPrefix: "+1202", length: 3), [("v", .int(4)), ("n", .string("+1202")), ("l", .int(3))])
        assertRecord(SentAuthorizationCodeType.email(emailPattern: "a***@example.invalid", length: 6, resetAvailablePeriod: 60, resetPendingDate: 1234, appleSignInAllowed: true, setup: false), [
            ("v", .int(5)), ("e", .string("a***@example.invalid")), ("l", .int(6)), ("ra", .int(60)), ("rp", .int(1234)), ("a", .int(1)), ("s", .int(0))
        ])
        assertRecord(SentAuthorizationCodeType.email(emailPattern: "", length: 1, resetAvailablePeriod: nil, resetPendingDate: nil, appleSignInAllowed: false, setup: true), [
            ("v", .int(5)), ("e", .string("")), ("l", .int(1)), ("ra", .null), ("rp", .null), ("a", .int(0)), ("s", .int(1))
        ])
        assertRecord(SentAuthorizationCodeType.emailSetupRequired(appleSignInAllowed: true), [("v", .int(6)), ("a", .int(1))])
        assertRecord(SentAuthorizationCodeType.fragment(url: "https://example.invalid/code", length: 5), [("v", .int(7)), ("u", .string("https://example.invalid/code")), ("l", .int(5))])
        assertRecord(SentAuthorizationCodeType.firebase(pushTimeout: 30, length: 7), [("v", .int(8)), ("pushTimeout", .int(30)), ("length", .int(7))])
        assertRecord(SentAuthorizationCodeType.firebase(pushTimeout: nil, length: 8), [("v", .int(8)), ("pushTimeout", .null), ("length", .int(8))])
        assertRecord(SentAuthorizationCodeType.word(startsWith: "leaf"), [("v", .int(9)), ("w", .string("leaf"))])
        assertRecord(SentAuthorizationCodeType.word(startsWith: nil), [("v", .int(9)), ("w", .null)])
        assertRecord(SentAuthorizationCodeType.phrase(startsWith: "blue lake"), [("v", .int(10)), ("ph", .string("blue lake"))])
        assertRecord(SentAuthorizationCodeType.phrase(startsWith: nil), [("v", .int(10)), ("ph", .null)])
    }

    func testPhoneAndConfirmationRecords() {
        assertRecord(Contents.empty, [("v", .int(0))])
        assertRecord(Contents.phoneEntry(countryCode: 44, number: "7700900123"), [("v", .int(1)), ("cc", .int(44)), ("n", .string("7700900123"))])

        let previous = Contents.confirmationCodeEntry(number: "+12025550101", type: .call(length: 4), hash: "old-fixture", timeout: nil, nextType: nil, syncContacts: false, previousCodeEntry: nil, usePrevious: false)
        assertRecord(previous, [
            ("v", .int(2)), ("num", .string("+12025550101")), ("t", .object(SentAuthorizationCodeType.call(length: 4))), ("h", .string("old-fixture")),
            ("tm", .null), ("nt", .null), ("syncContacts", .int(0)), ("previousCodeEntry", .null), ("usePrevious", .int(0))
        ])
        let current = Contents.confirmationCodeEntry(number: "+12025550101", type: .sms(length: 6), hash: "new-fixture", timeout: 45, nextType: .fragment, syncContacts: true, previousCodeEntry: previous, usePrevious: true)
        assertRecord(current, [
            ("v", .int(2)), ("num", .string("+12025550101")), ("t", .object(SentAuthorizationCodeType.sms(length: 6))), ("h", .string("new-fixture")),
            ("tm", .int(45)), ("nt", .int(4)), ("syncContacts", .int(1)), ("previousCodeEntry", .object(previous)), ("usePrevious", .int(1))
        ])
    }

    func testPasswordRecoveryAndResetRecords() {
        let code = AuthorizationCode.emailVerification(.emailCode("fixture-email-code"))
        assertRecord(Contents.passwordEntry(hint: "hint", number: "+12025550101", code: code, suggestReset: true, syncContacts: false), [
            ("v", .int(3)), ("h", .string("hint")), ("n", .string("+12025550101")), ("modernCode", .object(code)), ("suggestReset", .int(1)), ("syncContacts", .int(0))
        ])
        assertRecord(Contents.passwordEntry(hint: "", number: nil, code: nil, suggestReset: false, syncContacts: true), [
            ("v", .int(3)), ("h", .string("")), ("n", .null), ("modernCode", .null), ("suggestReset", .int(0)), ("syncContacts", .int(1))
        ])
        assertRecord(Contents.passwordRecovery(hint: "recovery", number: "+12025550102", code: code, emailPattern: "b***@example.invalid", syncContacts: false), [
            ("v", .int(6)), ("hint", .string("recovery")), ("number", .string("+12025550102")), ("modernCode", .object(code)), ("emailPattern", .string("b***@example.invalid")), ("syncContacts", .int(0))
        ])
        assertRecord(Contents.passwordRecovery(hint: "", number: nil, code: nil, emailPattern: "", syncContacts: true), [
            ("v", .int(6)), ("hint", .string("")), ("number", .null), ("modernCode", .null), ("emailPattern", .string("")), ("syncContacts", .int(1))
        ])
        assertRecord(Contents.awaitingAccountReset(protectedUntil: 123456, number: "+12025550103", syncContacts: false), [
            ("v", .int(7)), ("protectedUntil", .int(123456)), ("number", .string("+12025550103")), ("syncContacts", .int(0))
        ])
        assertRecord(Contents.awaitingAccountReset(protectedUntil: 0, number: nil, syncContacts: true), [
            ("v", .int(7)), ("protectedUntil", .int(0)), ("number", .null), ("syncContacts", .int(1))
        ])
    }

    func testSignUpTermsAndPaymentRecords() throws {
        let termsEntity = MessageTextEntity(range: 0..<5, type: .Bold)
        let terms = UnauthorizedAccountTermsOfService(id: "fixture-terms", text: "Terms", entities: [termsEntity], ageConfirmation: 18)
        assertRecord(terms, [("id", .string("fixture-terms")), ("text", .string("Terms")), ("entities", .entities([termsEntity])), ("ageConfirmation", .int(18))])
        assertRecord(UnauthorizedAccountTermsOfService(id: "fixture-empty", text: "", entities: [], ageConfirmation: nil), [
            ("id", .string("fixture-empty")), ("text", .string("")), ("entities", .entities([])), ("ageConfirmation", .null)
        ])
        let entityJSON = Data(#"{"start":0,"end":5,"_rawValue":6}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(MessageTextEntity.self, from: entityJSON), termsEntity)
        XCTAssertEqual(try JSONDecoder().decode([String: Int32].self, from: JSONEncoder().encode(termsEntity)), ["start": 0, "end": 5, "_rawValue": 6])

        assertRecord(Contents.signUp(number: "+12025550101", codeHash: "fixture-hash", firstName: "Ari", lastName: "Lee", termsOfService: terms, syncContacts: false, simCheckRequired: true), [
            ("v", .int(5)), ("n", .string("+12025550101")), ("h", .string("fixture-hash")), ("f", .string("Ari")), ("l", .string("Lee")), ("tos", .object(terms)), ("syncContacts", .int(0)), ("simCheck", .int(1))
        ])
        assertRecord(Contents.signUp(number: "", codeHash: "", firstName: "", lastName: "", termsOfService: nil, syncContacts: true, simCheckRequired: false), [
            ("v", .int(5)), ("n", .string("")), ("h", .string("")), ("f", .string("")), ("l", .string("")), ("tos", .null), ("syncContacts", .int(1))
        ])
        assertRecord(Contents.payment(number: "+12025550104", codeHash: "fixture-hash", storeProduct: "fixture.week", premiumDays: 14, supportEmailAddress: "support@example.invalid", supportEmailSubject: "Fixture support", syncContacts: false), [
            ("v", .int(8)), ("n", .string("+12025550104")), ("h", .string("fixture-hash")), ("storeProduct", .string("fixture.week")), ("premiumDays", .int(14)),
            ("supportEmailAddress", .string("support@example.invalid")), ("supportEmailSubject", .string("Fixture support")), ("syncContacts", .int(0))
        ])
    }

    func testLegacyRecordsFillDefaultsAndPreferModernCode() {
        XCTAssertEqual(Contents(decoder: decoder([])), .empty)
        XCTAssertEqual(Contents(decoder: decoder([("v", .int(1))])), .phoneEntry(countryCode: 1, number: ""))
        XCTAssertEqual(SentAuthorizationCodeType(decoder: decoder([])), .otherSession(length: 0))

        let confirmation = Contents(decoder: decoder([("v", .int(2)), ("t", .object(SentAuthorizationCodeType.sms(length: 6))), ("nt", .int(99))]))
        XCTAssertEqual(confirmation, .confirmationCodeEntry(number: "", type: .sms(length: 6), hash: "", timeout: nil, nextType: nil, syncContacts: true, previousCodeEntry: nil, usePrevious: true))
        let rewritten = PostboxEncoder()
        confirmation.encode(rewritten)
        let rewrittenFields = PostboxDecoder(buffer: MemoryBuffer(data: rewritten.makeData()))
        XCTAssertTrue(rewrittenFields.decodeNilForKey("previousCodeEntry"))
        XCTAssertEqual(rewrittenFields.decodeOptionalInt32ForKey("usePrevious"), 0)

        let modern = AuthorizationCode.emailVerification(.appleToken("fixture-token"))
        XCTAssertEqual(Contents(decoder: decoder([("v", .int(3)), ("c", .string("legacy"))])), .passwordEntry(hint: "", number: nil, code: .phoneCode("legacy"), suggestReset: false, syncContacts: true))
        XCTAssertEqual(Contents(decoder: decoder([("v", .int(3)), ("c", .string("legacy")), ("modernCode", .object(modern))])), .passwordEntry(hint: "", number: nil, code: modern, suggestReset: false, syncContacts: true))
        XCTAssertEqual(Contents(decoder: decoder([("v", .int(6)), ("code", .string("legacy-recovery"))])), .passwordRecovery(hint: "", number: nil, code: .phoneCode("legacy-recovery"), emailPattern: "", syncContacts: true))
        XCTAssertEqual(Contents(decoder: decoder([("v", .int(6)), ("code", .string("legacy-recovery")), ("modernCode", .object(modern))])), .passwordRecovery(hint: "", number: nil, code: modern, emailPattern: "", syncContacts: true))
        XCTAssertEqual(Contents(decoder: decoder([("v", .int(5))])), .signUp(number: "", codeHash: "", firstName: "", lastName: "", termsOfService: nil, syncContacts: true, simCheckRequired: false))
        XCTAssertEqual(Contents(decoder: decoder([("v", .int(8))])), .payment(number: "", codeHash: "", storeProduct: "", premiumDays: 7, supportEmailAddress: "", supportEmailSubject: "", syncContacts: true))
    }

    func testConfirmationEqualityComparesEveryStoredField() {
        func make(
            number: String = "+12025550101", type: SentAuthorizationCodeType = .sms(length: 6), hash: String = "fixture-hash",
            timeout: Int32? = 30, nextType: AuthorizationCodeNextType? = .call, syncContacts: Bool = true,
            previous: Contents? = .phoneEntry(countryCode: 1, number: "2025550101"), usePrevious: Bool = true
        ) -> Contents {
            .confirmationCodeEntry(number: number, type: type, hash: hash, timeout: timeout, nextType: nextType, syncContacts: syncContacts, previousCodeEntry: previous, usePrevious: usePrevious)
        }

        let original = make()
        let changes = [make(number: "+12025550102"), make(type: .call(length: 6)), make(hash: "another"), make(timeout: nil), make(nextType: .sms), make(syncContacts: false), make(previous: nil), make(usePrevious: false)]
        XCTAssertEqual(original, make())
        for variant in changes {
            XCTAssertNotEqual(original, variant)
        }
    }

    func testContentsDistinguishCasesAndChangedValues() {
        let variants: [Contents] = [
            .empty,
            .phoneEntry(countryCode: 1, number: "2025550101"),
            .confirmationCodeEntry(number: "+12025550101", type: .sms(length: 6), hash: "fixture", timeout: nil, nextType: nil, syncContacts: true, previousCodeEntry: nil, usePrevious: false),
            .passwordEntry(hint: "hint", number: nil, code: nil, suggestReset: false, syncContacts: true),
            .passwordRecovery(hint: "hint", number: nil, code: nil, emailPattern: "", syncContacts: true),
            .awaitingAccountReset(protectedUntil: 60, number: nil, syncContacts: true),
            .signUp(number: "", codeHash: "", firstName: "", lastName: "", termsOfService: nil, syncContacts: true, simCheckRequired: false),
            .payment(number: "", codeHash: "", storeProduct: "", premiumDays: 7, supportEmailAddress: "", supportEmailSubject: "", syncContacts: true)
        ]
        for (index, value) in variants.enumerated() {
            XCTAssertNotEqual(value, variants[(index + 1) % variants.count])
        }
        XCTAssertNotEqual(variants[1], .phoneEntry(countryCode: 44, number: "2025550101"))
        XCTAssertNotEqual(variants[3], .passwordEntry(hint: "hint", number: nil, code: nil, suggestReset: true, syncContacts: true))
        XCTAssertNotEqual(variants[4], .passwordRecovery(hint: "hint", number: nil, code: nil, emailPattern: "c***@example.invalid", syncContacts: true))
        XCTAssertNotEqual(variants[5], .awaitingAccountReset(protectedUntil: 61, number: nil, syncContacts: true))
        XCTAssertNotEqual(variants[6], .signUp(number: "", codeHash: "", firstName: "", lastName: "", termsOfService: nil, syncContacts: true, simCheckRequired: true))
        XCTAssertNotEqual(variants[7], .payment(number: "", codeHash: "", storeProduct: "", premiumDays: 8, supportEmailAddress: "", supportEmailSubject: "", syncContacts: true))
    }

    func testAccountEnvelopeAndEquality() {
        let contents = Contents.phoneEntry(countryCode: 1, number: "2025550101")
        let state = UnauthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 4, contents: contents)
        let fields: [(String, Field)] = [("isTestingEnvironment", .int(1)), ("dc", .int(4)), ("c", .object(contents))]
        let decoded = UnauthorizedAccountState(decoder: decoder(fields))
        XCTAssertTrue(decoded.isTestingEnvironment)
        XCTAssertEqual(decoded.masterDatacenterId, 4)
        XCTAssertEqual(decoded.contents, contents)
        XCTAssertTrue(state.equalsTo(decoded))

        let actual = PostboxEncoder()
        state.encode(actual)
        XCTAssertEqual(actual.makeData(), encode(fields).makeData())
        let legacy = UnauthorizedAccountState(decoder: decoder([("c", .object(Contents.empty))]))
        XCTAssertFalse(legacy.isTestingEnvironment)
        XCTAssertEqual(legacy.masterDatacenterId, 0)
        XCTAssertEqual(legacy.contents, .empty)

        XCTAssertFalse(state.equalsTo(UnauthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 4, contents: contents)))
        XCTAssertFalse(state.equalsTo(UnauthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 5, contents: contents)))
        XCTAssertFalse(state.equalsTo(UnauthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 4, contents: .empty)))
        XCTAssertFalse(state.equalsTo(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 4, peerId: PeerId(1), state: nil, invalidatedChannels: [])))
    }

    private enum Field {
        case int(Int32)
        case string(String)
        case null
        case object(any PostboxCoding)
        case entities([MessageTextEntity])
    }

    private func encode(_ fields: [(String, Field)]) -> PostboxEncoder {
        let encoder = PostboxEncoder()
        for (key, field) in fields {
            switch field {
            case let .int(value): encoder.encodeInt32(value, forKey: key)
            case let .string(value): encoder.encodeString(value, forKey: key)
            case .null: encoder.encodeNil(forKey: key)
            case let .object(value): encoder.encodeObject(value, forKey: key)
            case let .entities(value): encoder.encodeObjectArray(value, forKey: key)
            }
        }
        return encoder
    }

    private func decoder(_ fields: [(String, Field)]) -> PostboxDecoder {
        PostboxDecoder(buffer: MemoryBuffer(data: encode(fields).makeData()))
    }

    private func assertRecord<T: PostboxCoding & Equatable>(_ value: T, _ fields: [(String, Field)], file: StaticString = #filePath, line: UInt = #line) {
        let encoded = PostboxEncoder()
        value.encode(encoded)
        XCTAssertEqual(T(decoder: decoder(fields)), value, file: file, line: line)
        XCTAssertEqual(encoded.makeData(), encode(fields).makeData(), file: file, line: line)
    }
}
