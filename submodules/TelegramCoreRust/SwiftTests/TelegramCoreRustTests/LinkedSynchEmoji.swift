#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func emojiStore(_ environment: LinkedSynchEnvironment, _ code: String) throws -> Any {
    let collectionId = emojiKeywordColletionIdForCode(code)
    return try environment.transaction { transaction -> Any in
        let infos = transaction.getItemCollectionsInfos(namespace: collectionId.namespace).compactMap { $0.1 as? EmojiKeywordCollectionInfo }.map { info -> [Any] in
            let age = CFAbsoluteTimeGetCurrent() - Double(info.timestamp)
            return [info.inputLanguageCode, info.languageCode, info.version, info.id.id, age >= -5 && age < 120]
        }
        let items = transaction.getItemCollectionItems(collectionId: collectionId).compactMap { $0 as? EmojiKeywordItem }.map { item -> [Any] in
            [item.index.index, item.index.id, item.collectionId, item.keyword, item.emoticons, item.indexKeys.map { synchHex($0.makeData()) }]
        }
        return ["infos": infos.sorted { ($0[0] as! String) < ($1[0] as! String) }, "items": items]
    }
}

func observeLinkedSynchEmoji(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    return try LinkedSynchEnvironment.observe(input, host: host, configure: { environment in
        environment.tags = ["emoji": OperationLogTags.SynchronizeEmojiKeywords]
        environment.describe = { contents in
            guard let operation = contents as? SynchronizeEmojiKeywordsOperation else {
                return "other"
            }
            return [operation.inputLanguageCode, operation.languageCode.map { $0 as Any } ?? NSNull(), operation.fromVersion.map { $0 as Any } ?? NSNull()] as [Any]
        }
        environment.loops["emoji"] = { [unowned environment] core in
            managedSynchronizeEmojiKeywordsOperations(postbox: environment.postbox, network: environment.network, stateManager: try environment.manager(core: core))
        }
    }, perform: { name, action, environment in
        switch name {
        case "add":
            let code = action[1] as! String
            let language = action[2] as? String
            let version = action[3] is NSNull ? nil : synchInt(action[3])
            try environment.transaction { addSynchronizeEmojiKeywordsOperation(transaction: $0, inputLanguageCode: code, languageCode: language, fromVersion: version) }
        case "alien":
            try environment.transaction { transaction in
                transaction.operationLogAddEntry(peerId: synchPeerId(["group", 5]), tag: OperationLogTags.SynchronizeEmojiKeywords, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeConsumeMessageContentsOperation(messageIds: []))
            }
        case "seed":
            let code = action[1] as! String
            let collectionId = emojiKeywordColletionIdForCode(code)
            let info = EmojiKeywordCollectionInfo(languageCode: action[2] as! String, inputLanguageCode: code, version: synchInt(action[3]), timestamp: 1)
            let items = (action[4] as! [[Any]]).enumerated().map { index, fields -> ItemCollectionItem in
                EmojiKeywordItem(index: ItemCollectionItemIndex(index: Int32(index), id: Int64(index + 1)), collectionId: collectionId.id, keyword: fields[0] as! String, emoticons: fields[1] as! [String], indexKeys: [MemoryBuffer(data: Data([UInt8(index + 1)]))])
            }
            try environment.transaction { transaction in
                var infos = transaction.getItemCollectionsInfos(namespace: collectionId.namespace).filter { $0.0 != collectionId }.map { ($0.0, $0.1) }
                infos.append((collectionId, info))
                transaction.replaceItemCollectionInfos(namespace: collectionId.namespace, itemCollectionInfos: infos)
                transaction.replaceItemCollectionItems(collectionId: collectionId, items: items)
            }
        case "store":
            let code = action[1] as! String
            environment.trace.append(try emojiStore(environment, code))
        case "waitVersion":
            let code = action[1] as! String
            let version = synchInt(action[2])
            environment.trace.append(try environment.wait {
                try environment.transaction { transaction in
                    transaction.getItemCollectionsInfos(namespace: emojiKeywordColletionIdForCode(code).namespace).compactMap { $0.1 as? EmojiKeywordCollectionInfo }.contains { $0.inputLanguageCode == code && $0.version == version }
                }
            })
        default:
            throw CocoaError(.featureUnsupported)
        }
    })
}
#endif
