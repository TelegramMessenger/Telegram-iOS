import Foundation
import SwiftSignalKit

// The sticker an empty private chat greets with: the one the prefetch manager preloaded, or a random greeting sticker
// when it has none. Its signal emits its current pick once, and that is nil until the first sticker is prepared (a chat
// opened right after launch, as from a t.me link) and while the next one is being picked, which left the greeting
// without a sticker (#308). `random` waits for the greeting stickers to be stored, so the sticker appears once they are.
func chatEmptyNodeGreetingSticker<T>(preloaded: Signal<T?, NoError>?, random: Signal<T?, NoError>) -> Signal<T?, NoError> {
    guard let preloaded else {
        return random
    }
    return preloaded
    |> mapToSignal { sticker -> Signal<T?, NoError> in
        if let sticker {
            return .single(sticker)
        } else {
            return random
        }
    }
}
