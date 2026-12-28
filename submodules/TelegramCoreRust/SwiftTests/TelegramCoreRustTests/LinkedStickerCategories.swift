#if RUST_REFERENCE
import Foundation

func observeLinkedStickerCategories(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedStickerSearch(input, host: host)
}
#endif
