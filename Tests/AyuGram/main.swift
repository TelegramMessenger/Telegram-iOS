import Foundation

// Runs with swiftc against the actual Foundation-only production sources.
func check(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

let previous = Dictionary(uniqueKeysWithValues: AyuGramFeature.allCases.map { ($0, AyuGramFeatures.isEnabled($0)) })
defer { for (feature, value) in previous { AyuGramFeatures.setEnabled(value, for: feature) } }
for feature in AyuGramFeature.allCases { AyuGramFeatures.setEnabled(false, for: feature) }
for feature in AyuGramFeature.allCases { check(!AyuGramFeatures.isEffective(feature), "privacy must be opt-in") }

// Every combination: toggling Ghost Mode cannot silently enable archiving or
// overwrite the individual privacy choices restored when it is switched off.
let privacy: [AyuGramFeature] = [.antiRead, .antiTyping, .antiRecording, .stealthStories]
for mask in 0 ..< 16 {
    AyuGramFeatures.setEnabled(false, for: .ghostMode)
    for (i, feature) in privacy.enumerated() { AyuGramFeatures.setEnabled(mask & (1 << i) != 0, for: feature) }
    AyuGramFeatures.setEnabled(true, for: .ghostMode)
    for feature in privacy { check(AyuGramFeatures.isEffective(feature), "Ghost Mode must compose all privacy switches") }
    check(!AyuGramFeatures.isEffective(.antiDelete) && !AyuGramFeatures.isEffective(.antiEdit), "Ghost Mode must not enable text retention")
    AyuGramFeatures.setEnabled(false, for: .ghostMode)
    for (i, feature) in privacy.enumerated() { check(AyuGramFeatures.isEffective(feature) == (mask & (1 << i) != 0), "individual preference lost") }
}

func record(_ peer: Int64 = 1, _ id: Int32 = 1, _ text: String = "original", _ kind: AyuGramArchiveRecord.Kind = .edited) -> AyuGramArchiveRecord {
    return AyuGramArchiveRecord(peerId: peer, messageId: id, timestamp: 10, capturedAt: 20, chatTitle: "chat", author: "author", text: text, kind: kind)
}
var archive = AyuGramArchiveState()
archive.append(record())
archive.append(record())
check(archive.records.count == 1, "duplicate updates must not fill the archive")
archive.append(record(1, 1, "second"))
archive.append(record())
check(archive.records.map { $0.text } == ["original", "second", "original"], "editing back to old text is a distinct version")
archive.append(record(1, 1, "original", .deleted))
archive.append(record(2, 1, "original", .deleted))
check(archive.records.count == 5, "event kind and chat must be part of deduplication")
for i in 0 ..< 510 { archive.append(record(1, Int32(i + 10), "text \(i)")) }
check(archive.records.count == 500, "archive must have a storage bound")
check(archive.records.first?.text == "text 10" && archive.records.last?.text == "text 509", "evict oldest first")
let oversized = record(1, 1, String(repeating: "🪽", count: 20000))
check(oversized.text.count == 16384 && oversized.text.last == "🪽", "truncate without splitting a Unicode character")
let data = try JSONEncoder().encode(archive)
let decoded = try JSONDecoder().decode(AyuGramArchiveState.self, from: data)
check(decoded == archive, "persistent snapshots must round-trip including stable ids")
print("PASS: AyuGram privacy combinations, archive deduplication, retention, Unicode and persistence")

check(passcodeScopedService("credential", scope: nil) == "credential", "legacy keychain names must be preserved")
check(passcodeScopedService("credential", scope: "") == "credential", "empty scope keeps the legacy service")
check(passcodeScopedService("credential", scope: "app.one") != passcodeScopedService("credential", scope: "app.two"), "apps sharing a signing group must not share passcode service names")
check(passcodePrivateAccessGroupMatches("TEAM.app.one", appGroupIdentifier: "group.app.one", privateAppBundleId: nil), "legacy private access group")
check(passcodePrivateAccessGroupMatches("TEAM.app.one", appGroupIdentifier: "group.signer.shared", privateAppBundleId: "app.one"), "custom shared group must retain the app's private biometric group")
check(!passcodePrivateAccessGroupMatches("TEAM.app.two", appGroupIdentifier: "group.signer.shared", privateAppBundleId: "app.one"), "another app's private group must be rejected")
check(!passcodePrivateAccessGroupMatches("group.app.one", appGroupIdentifier: "group.app.one", privateAppBundleId: nil), "shared group is not a private group")
check(!passcodePrivateAccessGroupMatches("TEAM.signer.shared", appGroupIdentifier: "group.signer.shared", privateAppBundleId: "app.one"), "shared group suffix cannot replace the private Bundle ID")
print("PASS: AyuGram passcode scope and private keychain boundary")
