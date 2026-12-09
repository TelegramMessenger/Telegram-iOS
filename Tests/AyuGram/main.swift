import Foundation

// Runs with swiftc against the actual Foundation-only production sources.
func check(_ value: @autoclosure () throws -> Bool, _ message: String) rethrows {
    if try !value() { fatalError(message) }
}

let testDefaults = UserDefaults.standard.dictionaryRepresentation().filter { $0.key.hasPrefix("ayugram.feature.") }
for key in testDefaults.keys { UserDefaults.standard.removeObject(forKey: key) }
defer {
    for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("ayugram.feature.") { UserDefaults.standard.removeObject(forKey: key) }
    for (key, value) in testDefaults { UserDefaults.standard.set(value, forKey: key) }
}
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


for feature in AyuGramFeature.allCases { AyuGramFeatures.setEnabled(false, for: feature) }
AyuGramFeatures.setEnabled(true, for: .ghostMode)
AyuGramFeatures.setGhostOption(.antiRead, enabled: false)
check(!AyuGramFeatures.isEffective(.antiRead), "master must respect an unselected sub-option")
check(AyuGramFeatures.isEffective(.hideOnline), "hide-online is one of the five ghost options")
AyuGramFeatures.setLocked(.hideOnline, locked: true)
AyuGramFeatures.setEnabled(false, for: .ghostMode)
check(AyuGramFeatures.isEffective(.hideOnline), "a locked true option survives disabling master")
AyuGramFeatures.setGhostOption(.antiTyping, enabled: false)
AyuGramFeatures.setLocked(.antiTyping, locked: true)
AyuGramFeatures.setEnabled(true, for: .ghostMode)
check(!AyuGramFeatures.isEffective(.antiTyping) && !AyuGramFeatures.isEffective(.antiRecording), "locked false typing must keep recording off too")
AyuGramFeatures.setGhostOption(.antiTyping, enabled: true)
AyuGramFeatures.setEnabled(false, for: .ghostMode)
check(AyuGramFeatures.isEffective(.antiRecording), "locked typing includes recording when master is off")
AyuGramFeatures.silentPosting = 2
check(!AyuGramFeatures.shouldSendSilently, "ghost-only silent mode follows master")
AyuGramFeatures.setEnabled(true, for: .ghostMode)
check(AyuGramFeatures.shouldSendSilently, "ghost-only silent mode when enabled")
AyuGramFeatures.setExcludedChat(10, title: "chat", excluded: true)
check(!AyuGramFeatures.savesChat(10) && AyuGramFeatures.savesChat(11), "archive exceptions must be peer-specific")
AyuGramFeatures.setExcludedChat(10, title: "", excluded: false)
check(AyuGramFeatures.savesChat(10), "removing exception resumes future saves")
AyuGramFeatures.attachmentLimit = 0
AyuGramFeatures.attachmentLimit = -1
check(AyuGramFeatures.attachmentLimit == 0, "invalid quota must not replace the selected limit")
AyuGramFeatures.setEnabled(true, for: .readOnAction)
AyuGramReadActionPermissions.authorize(scope: "account A", peerId: 10, maxId: 12)
check(AyuGramReadActionPermissions.allows(scope: "account A", peerId: 10, maxId: 12), "explicit read maximum is permitted")
check(!AyuGramReadActionPermissions.allows(scope: "account A", peerId: 10, maxId: 13), "action cannot read future messages")
check(!AyuGramReadActionPermissions.allows(scope: "account B", peerId: 10, maxId: 12), "action permission must not cross accounts")
check(!AyuGramReadActionPermissions.allows(scope: "account A", peerId: 11, maxId: 12), "action permission must not cross chats")
AyuGramFeatures.setEnabled(false, for: .readOnAction)
AyuGramFeatures.setEnabled(true, for: .readOnAction)
check(!AyuGramReadActionPermissions.allows(scope: "account A", peerId: 10, maxId: 12), "reenabling a setting must not resurrect old permission")
print("PASS: Ghost sub-options and locks, silent modes, exceptions, quota and bounded action permissions")

var observations = AyuGramObservationState()
observations.append(AyuGramObservationRecord(peerId: 1, title: "chat", kind: "read", messageId: 12, timestamp: 10, observedAt: 20, approximate: true))
observations.append(AyuGramObservationRecord(peerId: 1, title: "chat", kind: "read", messageId: 11, timestamp: 11, observedAt: 21, approximate: true))
check(observations.records.count == 1, "duplicate or regressive read updates are not new observations")
observations.append(AyuGramObservationRecord(peerId: 1, title: "chat", kind: "online", timestamp: 30, observedAt: 30, approximate: true))
observations.append(AyuGramObservationRecord(peerId: 1, title: "chat", kind: "online", timestamp: 29, observedAt: 31, approximate: true))
observations.append(AyuGramObservationRecord(peerId: 1, title: "chat", kind: "online", timestamp: 31, observedAt: 31, approximate: true))
check(observations.records.count == 2 && observations.records.last?.timestamp == 31, "last seen retains latest disclosed value per peer")
let observedData = try JSONEncoder().encode(observations)
try check(try JSONDecoder().decode(AyuGramObservationState.self, from: observedData) == observations, "observation persistence")
print("PASS: Read checkpoint deduplication, last-online monotonicity and observation persistence")

let attachmentFolder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ayugram-file-test-" + UUID().uuidString)
defer { try? FileManager.default.removeItem(at: attachmentFolder) }
let payload = Data(repeating: 42, count: 4096)
let attachment = AyuGramSavedAttachment(fileName: "one.bin", peerId: 1, messageId: 12, timestamp: 20, bytes: Int64(payload.count))
func copyAttachment(_ item: AyuGramSavedAttachment, limit: Int64, allowed: Bool = true, corrupt: Bool = false) throws -> Bool {
    return try AyuGramAttachmentStore.save(folder: attachmentFolder, item: item, limit: limit, isAllowed: { allowed }, read: { offset, count in
        return corrupt ? Data() : payload.subdata(in: Int(offset) ..< Int(offset) + count)
    })
}
try check(try !copyAttachment(attachment, limit: 100), "full quota refuses a copy without evicting anything")
try check(try copyAttachment(attachment, limit: 0), "unlimited quota saves a complete attachment")
try check(try Data(contentsOf: attachmentFolder.appendingPathComponent("one.bin")) == payload, "saved attachment must contain actual source bytes")
check(AyuGramAttachmentStore.files(folder: attachmentFolder) == [attachment], "saved attachment manifest")
let second = AyuGramSavedAttachment(fileName: "two.bin", peerId: 1, messageId: 13, timestamp: 21, bytes: Int64(payload.count))
try check(try !copyAttachment(second, limit: AyuGramAttachmentStore.usedBytes(folder: attachmentFolder)), "quota must include existing files")
try check(try !copyAttachment(second, limit: 0, corrupt: true), "short source read must not publish a corrupt file")
check(!FileManager.default.fileExists(atPath: attachmentFolder.appendingPathComponent("two.bin").path), "failed copy leaves no published file")
try check(try !copyAttachment(second, limit: 0, allowed: false), "disabled retention must stop new copies")
try check(try copyAttachment(attachment, limit: 0, corrupt: true), "duplicate delivery leaves the good copy intact")
try check(try Data(contentsOf: attachmentFolder.appendingPathComponent("one.bin")) == payload, "quota and failures must never delete old attachments")
let unsafe = AyuGramSavedAttachment(fileName: "../escape", peerId: 1, messageId: 13, timestamp: 21, bytes: 0)
try check(try !copyAttachment(unsafe, limit: 0), "attachment paths must stay inside the selected folder")
let safeName = AyuGramAttachmentStore.name(resourceId: "id", peerId: 1, messageId: 12, original: "../../photo.jpg")
check(!safeName.contains("/") && safeName.hasSuffix("photo.jpg"), "untrusted original filename is reduced to a basename")
let leftovers = try FileManager.default.contentsOfDirectory(at: attachmentFolder, includingPropertiesForKeys: nil)
check(!leftovers.contains { $0.pathExtension == "partial" }, "partial copies must always be cleaned up")
print("PASS: Attachment bytes, quota, no eviction, duplicate downloads, short reads, opt-out and safe filenames")

let emojiFileName = AyuGramAttachmentStore.name(resourceId: "id", peerId: Int64.min, messageId: Int32.max, original: String(repeating: "🪽", count: 200) + ".jpg")
check(emojiFileName.utf8.count + 5 <= 255, "UTF-8 filenames and their sidecars must fit the filesystem component limit")
let mediaEdit = AyuGramArchiveRecord(peerId: 1, messageId: 5, timestamp: 10, capturedAt: 20, chatTitle: "chat", author: "author", text: "same caption", kind: .edited, savedAttachmentNames: ["first.jpg"])
let nextMediaEdit = AyuGramArchiveRecord(peerId: 1, messageId: 5, timestamp: 10, capturedAt: 20, chatTitle: "chat", author: "author", text: "same caption", kind: .edited, savedAttachmentNames: ["second.jpg"])
var mediaArchive = AyuGramArchiveState()
mediaArchive.append(mediaEdit)
mediaArchive.append(nextMediaEdit)
check(mediaArchive.records.count == 2, "media-only edits with the same caption are distinct versions")
let legacyRecordData = try JSONEncoder().encode(record())
var legacyRecord = try JSONSerialization.jsonObject(with: legacyRecordData) as! [String: Any]
legacyRecord.removeValue(forKey: "savedAttachmentNames")
let legacySnapshot = try JSONSerialization.data(withJSONObject: legacyRecord)
let migrated = try JSONDecoder().decode(AyuGramArchiveRecord.self, from: legacySnapshot)
check(migrated.savedAttachmentNames.isEmpty, "old archive records must decode after adding attachment references")
print("PASS: Unicode filenames, media-only edit versions and backwards-compatible archive decoding")


let encryptedSource = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ayugram-encrypted-source-" + UUID().uuidString)
defer { try? FileManager.default.removeItem(at: encryptedSource) }
let encryption = MediaBoxEncryption()
let cacheKey = MediaBoxEncryptionKey(id: 1, key: Data(repeating: 17, count: 32))!
encryption.keyProvider = { cacheKey }
let cipher = encryption.cipher()!
check(encryption.writeEncrypted(data: payload, to: encryptedSource.path, cipher: cipher, atomic: true), "encrypted fixture must be written by the real MediaBox cipher")
let encryptedData = try Data(contentsOf: encryptedSource)
check(encryptedData != payload, "the encrypted cache is not the exported plaintext")
let noKey = MediaBoxEncryption()
noKey.keyProvider = { nil } // Configured encrypted storage whose key is temporarily unavailable.
if case .reader = noKey.openReader(path: encryptedSource.path) { fatalError("must not export encrypted bytes without the cache key") }
guard case let .reader(retainedReader) = encryption.openReader(path: encryptedSource.path) else { fatalError("encrypted resource must open with the configured key") }
try FileManager.default.removeItem(at: encryptedSource)
let encryptedAttachment = AyuGramSavedAttachment(fileName: "decrypted.bin", peerId: 1, messageId: 20, timestamp: 25, bytes: retainedReader.contentSize)
let decryptedSaved = try AyuGramAttachmentStore.save(folder: attachmentFolder, item: encryptedAttachment, limit: 0, isAllowed: { true }, read: { offset, count in
    var data = Data(count: count)
    let actual = data.withUnsafeMutableBytes { buffer -> Int in
        return retainedReader.read(buffer.baseAddress!, count: count, at: offset)
    }
    return actual == count ? data : nil
})
check(decryptedSaved, "a retained reader must survive cache unlink")
try check(try Data(contentsOf: attachmentFolder.appendingPathComponent("decrypted.bin")) == payload, "retention exports decrypted bytes after the original cached file was deleted")
print("PASS: Real MediaBox encryption reader, missing-key refusal and retained copy after cache unlink")

let beforePartialNamedFile = AyuGramAttachmentStore.usedBytes(folder: attachmentFolder)
let partialNamedFile = AyuGramSavedAttachment(fileName: "document.partial", peerId: 1, messageId: 30, timestamp: 26, bytes: Int64(payload.count))
try check(try copyAttachment(partialNamedFile, limit: 0), "a legitimate file may have a partial extension")
check(AyuGramAttachmentStore.usedBytes(folder: attachmentFolder) - beforePartialNamedFile >= Int64(payload.count), "quota excludes only our temporary files, not arbitrary attachment extensions")
print("PASS: Quota counts legitimate attachments regardless of their extension")
