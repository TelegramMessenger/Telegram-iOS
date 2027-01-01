import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// A secret chat operation stays queued after a server timeout: a dropped one is a gap the other side asks for again
/// and never gets.
final class SecretChatSendRetryTests: StateSyncTestCase {
    private let sendEncrypted = "messages.sendEncrypted"
    private let discardEncryption = "messages.discardEncryption"
    private let chatId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(77))

    private func startSecretChat() {
        self.launchIdle()
        let userId = self.seedUserChat(200)
        let layerState = SecretChatSequenceBasedLayerState(layerNegotiationState: SecretChatLayerNegotiationState(activeLayer: .layer144, locallyRequestedLayer: 144, remotelyRequestedLayer: 144), rekeyState: nil, baseIncomingOperationIndex: 0, baseOutgoingOperationIndex: 0, topProcessedCanonicalIncomingOperationIndex: nil)
        let key = SecretChatKey(fingerprint: 1, key: MemoryBuffer(data: Data(repeating: 7, count: 256)), validity: .indefinite, useCount: 0)
        let state = SecretChatState(role: .creator, embeddedState: .sequenceBasedLayer(layerState), keychain: SecretChatKeychain(keys: [key]), keyFingerprint: nil, messageAutoremoveTimeout: nil)
        let chat = TelegramSecretChat(id: self.chatId, creationDate: 1, regularPeerId: userId, accessHash: 5, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        self.fixture.seedPeers([chat])
        let chatId = self.chatId
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(chatId, state: state)
        }
        let disposable = managedSecretChatOutgoingOperations(auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(), postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, mode: .all).start()
        self.addTeardownBlock {
            disposable.dispose()
        }
    }

    private func queue(_ operation: SecretChatOutgoingOperationContents) {
        let chatId = self.chatId
        self.fixture.transaction { transaction -> Void in
            if let state = transaction.getPeerChatState(chatId) as? SecretChatState {
                transaction.setPeerChatState(chatId, state: addSecretChatOutgoingOperation(transaction: transaction, peerId: chatId, operation: operation, state: state))
            }
        }
    }

    private func sendMessage() -> MessageId {
        let id = MessageId(peerId: self.chatId, namespace: Namespaces.Message.Local, id: 1)
        let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: 42, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Unsent, .Sending], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.accountPeerId, text: "hello", attributes: [], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .Random)
        }
        self.queue(.sendMessage(layer: .layer144, id: id, file: nil))
        return id
    }

    /// Nil when the operation is gone, otherwise whether it was delivered.
    private func firstOperationDelivered() -> Bool? {
        let chatId = self.chatId
        return self.fixture.transaction { transaction -> Bool? in
            var result: Bool?
            transaction.operationLogEnumerateEntries(peerId: chatId, tag: OperationLogTags.SecretOutgoing, { entry in
                result = (entry.contents as? SecretChatOutgoingOperation)?.delivered
                return false
            })
            return result
        } ?? nil
    }

    func testAMessageIsSentAgainAfterATimeout() {
        self.startSecretChat()
        self.server.on(self.sendEncrypted, .error(code: -503, text: "Timeout"))
        self.server.on(self.sendEncrypted, .hold)
        let id = self.sendMessage()

        XCTAssertTrue(self.server.waitForRequest(self.sendEncrypted, count: 2))
        XCTAssertEqual(self.firstOperationDelivered(), false)
        XCTAssertEqual(self.fixture.message(id)?.flags.contains(.Failed), false)
        let payloads = self.server.requests.filter { $0.name == self.sendEncrypted }.map { $0.payload }
        XCTAssertEqual(Set(payloads).count, 1)

        XCTAssertTrue(self.server.release(self.sendEncrypted, with: .result(Api.messages.SentEncryptedMessage.sentEncryptedMessage(.init(date: 101)))))
        self.fixture.eventually { self.firstOperationDelivered() == true }
        XCTAssertEqual(self.fixture.message(id)?.flags.contains(.Unsent), false)
    }

    func testAMessageTheServerRefusesFails() {
        self.startSecretChat()
        self.server.on(self.sendEncrypted, .error(code: 400, text: "ENCRYPTION_DECLINED"))
        let id = self.sendMessage()

        self.fixture.eventually { self.fixture.message(id)?.flags.contains(.Failed) == true }
        XCTAssertEqual(self.server.requestNames.filter { $0 == self.sendEncrypted }.count, 1)
    }

    func testAClosedChatIsDiscardedAgainAfterATimeout() {
        self.startSecretChat()
        self.server.on(self.discardEncryption, .error(code: -503, text: "Timeout"))
        self.server.on(self.discardEncryption, .result(Api.Bool.boolTrue))
        self.queue(.terminate(reportSpam: false, requestRemoteHistoryRemoval: false))

        XCTAssertTrue(self.server.waitForRequest(self.discardEncryption, count: 2))
        self.fixture.eventually { self.firstOperationDelivered() == nil }
    }
}
