import Foundation
import SwiftSignalKit
import Postbox

public typealias EngineItemCollectionViewEntry = ItemCollectionViewEntry
public typealias EngineRawItemCollectionsView = ItemCollectionsView
public typealias EngineOrderedItemListEntry = OrderedItemListEntry

public extension TelegramEngine {
    final class ItemCollections {
        private let account: Account

        init(account: Account) {
            self.account = account
        }

        public func items(collectionId: EngineItemCollectionId) -> Signal<[EngineRawItemCollectionItem], NoError> {
            return self.account.postbox.transaction { $0.getItemCollectionItems(collectionId: collectionId) }
        }

        public func view(orderedItemListCollectionIds: [Int32], namespaces: [EngineItemCollectionId.Namespace], aroundIndex: EngineItemCollectionViewEntryIndex? = nil, count: Int) -> Signal<EngineRawItemCollectionsView, NoError> {
            return self.account.postbox.itemCollectionsView(orderedItemListCollectionIds: orderedItemListCollectionIds, namespaces: namespaces, aroundIndex: aroundIndex, count: count)
        }

        public func allItems(namespace: ItemCollectionId.Namespace) -> Signal<[EngineRawItemCollectionItem], NoError> {
            return self.account.postbox.itemCollectionsView(orderedItemListCollectionIds: [], namespaces: [namespace], aroundIndex: nil, count: 10000000)
            |> map { view -> [EngineRawItemCollectionItem] in
                return view.entries.map { $0.item }
            }
        }
    }
}
