import Foundation
import XCTest
@testable import TelegramCore

/// A dual round video's metadata lives in the message's derived data, which the server never sends: a server update
/// of the message (its edit, the send's confirmation) must keep it.
final class DerivedDataMergeTests: XCTestCase {
    func testDerivedDataSurvivesServerUpdateWithoutIt() {
        let previous: [EngineMessage.Attribute] = [DerivedDataMessageAttribute(data: ["dualRoundVideo": EngineCodableEntry(data: Data([1, 2, 3]))])]
        var updated: [EngineMessage.Attribute] = [TextEntitiesMessageAttribute(entities: [])]
        telegramPostboxSeedConfiguration.mergeMessageAttributes(previous, "", &updated, "")
        XCTAssertEqual((updated.first(where: { $0 is DerivedDataMessageAttribute }) as? DerivedDataMessageAttribute)?.data["dualRoundVideo"]?.data, Data([1, 2, 3]))
    }

    /// A dual round video is sent with its metadata already in its derived data, so the bubble clips it from its first
    /// frame: the enqueue must store what was requested.
    func testOutgoingMessageKeepsRequestedDerivedData() {
        let requested: [EngineMessage.Attribute] = [DerivedDataMessageAttribute(data: ["dualRoundVideo": EngineCodableEntry(data: Data([1, 2, 3]))])]
        for isSecretChat in [false, true] {
            let stored = outgoingMessageAttributes(requestedAttributes: requested, isSecretChat: isSecretChat, peerAutoremoveTimeout: nil)
            XCTAssertEqual((stored.first(where: { $0 is DerivedDataMessageAttribute }) as? DerivedDataMessageAttribute)?.data["dualRoundVideo"]?.data, Data([1, 2, 3]), "isSecretChat: \(isSecretChat)")
        }
    }

    /// A forward of a dual round video is drawn as the source is, from its layout: the forward keeps that entry. Nothing
    /// else derived goes along (a transcript or a summary is the source's own).
    private let dualAndTranscript: [EngineMessage.Attribute] = [DerivedDataMessageAttribute(data: [
        "dualRoundVideo": EngineCodableEntry(data: Data([1, 2, 3])),
        "transcript": EngineCodableEntry(data: Data([4, 5]))
    ])]

    private static func derivedData(_ attributes: [EngineMessage.Attribute]) -> [DerivedDataMessageAttribute] {
        return attributes.compactMap { $0 as? DerivedDataMessageAttribute }
    }

    /// Sent as a copy (the source is not a cloud message, or the destination is a secret chat).
    func testForwardCopyKeepsOnlyDualEntry() {
        let requested = forwardCopyRequestedAttributes(sourceAttributes: self.dualAndTranscript, forwardAttributes: [], hidesCaption: false)
        let derived = Self.derivedData(requested)
        XCTAssertEqual(derived.count, 1)
        XCTAssertEqual(derived.first.map { Set($0.data.keys) }, ["dualRoundVideo"])
        XCTAssertEqual(derived.first?.data["dualRoundVideo"]?.data, Data([1, 2, 3]))
        // Stored as requested.
        let stored = outgoingMessageAttributes(requestedAttributes: requested, isSecretChat: true, peerAutoremoveTimeout: nil)
        XCTAssertEqual(Self.derivedData(stored).first?.data["dualRoundVideo"]?.data, Data([1, 2, 3]))
    }

    /// Forwarded by the server: the message stored for it takes the entry from the source.
    func testCloudForwardKeepsOnlyDualEntry() {
        let stored = forwardedMessageAttributes(requestedAttributes: [], sourceAttributes: self.dualAndTranscript, forwardedMessageIds: nil)
        let derived = Self.derivedData(stored)
        XCTAssertEqual(derived.count, 1)
        XCTAssertEqual(derived.first.map { Set($0.data.keys) }, ["dualRoundVideo"])
        XCTAssertEqual(derived.first?.data["dualRoundVideo"]?.data, Data([1, 2, 3]))
    }

    /// Any enqueue — a resend requests every attribute the failed message stored — stores only a dual round video's
    /// layout of the derived data requested: before dual round videos an outgoing message stored none, and a transcript
    /// or a summary of the message sent before is not carried into the new one.
    func testOutgoingMessageKeepsOnlyDualEntry() {
        for isSecretChat in [false, true] {
            let stored = Self.derivedData(outgoingMessageAttributes(requestedAttributes: self.dualAndTranscript, isSecretChat: isSecretChat, peerAutoremoveTimeout: nil))
            XCTAssertEqual(stored.count, 1, "isSecretChat: \(isSecretChat)")
            XCTAssertEqual(stored.first.map { Set($0.data.keys) }, ["dualRoundVideo"], "isSecretChat: \(isSecretChat)")
            XCTAssertEqual(stored.first?.data["dualRoundVideo"]?.data, Data([1, 2, 3]), "isSecretChat: \(isSecretChat)")

            let transcriptOnly: [EngineMessage.Attribute] = [DerivedDataMessageAttribute(data: ["transcript": EngineCodableEntry(data: Data([4, 5]))])]
            XCTAssertTrue(Self.derivedData(outgoingMessageAttributes(requestedAttributes: transcriptOnly, isSecretChat: isSecretChat, peerAutoremoveTimeout: nil)).isEmpty, "isSecretChat: \(isSecretChat)")
        }
    }

    func testForwardWithoutDualEntryUnchanged() {
        let source: [EngineMessage.Attribute] = [DerivedDataMessageAttribute(data: ["transcript": EngineCodableEntry(data: Data([4, 5]))])]
        XCTAssertTrue(Self.derivedData(forwardCopyRequestedAttributes(sourceAttributes: source, forwardAttributes: [], hidesCaption: false)).isEmpty)
        XCTAssertTrue(Self.derivedData(forwardedMessageAttributes(requestedAttributes: [], sourceAttributes: source, forwardedMessageIds: nil)).isEmpty)
    }
}
