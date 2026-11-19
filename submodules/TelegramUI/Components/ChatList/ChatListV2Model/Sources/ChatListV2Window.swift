import Foundation

/// The Postbox window the list shows (design section 7, "Sliding windows"). CoreList's ends are the ends of the item
/// array it is given, so the window moves before the user can reach an end that is not the list's real one.
public enum ChatListV2Window {
    /// Rows in the first window (`ChatListNodeLocation.initial`).
    public static let initialCount: Int = 50
    /// Rows in a window around a point (`chatListViewForLocation(navigationCount:)`).
    public static let navigationCount: Int = 160
    /// Loaded rows within this many of an array end that has more beyond it move the window.
    public static let edgeThreshold: Int = 20
}

public enum ChatListV2WindowRequest: Equatable {
    /// A window around the row at this display index (0 = top).
    case around(displayIndex: Int)
}

/// The window to load next, or nil. Indices are display order, 0 at the top; `hasLater` means rows above the array
/// (newer), `hasEarlier` rows below it (older). `plannedRestIndex` is where a flight will come to rest, possibly past
/// either end of the array, so the window moves as the flight launches rather than when it arrives.
public func chatListV2WindowRequest(count: Int, hasLater: Bool, hasEarlier: Bool, loadedRange: ClosedRange<Int>, plannedRestIndex: Int?) -> ChatListV2WindowRequest? {
    let threshold = ChatListV2Window.edgeThreshold
    let bottomLine = count - 1 - threshold
    // A flight heading past an end that has more beyond it decides the direction: the window follows the flight.
    if let plannedRestIndex {
        if hasEarlier && plannedRestIndex >= bottomLine {
            return .around(displayIndex: loadedRange.upperBound)
        }
        if hasLater && plannedRestIndex <= threshold {
            return .around(displayIndex: loadedRange.lowerBound)
        }
    }
    if hasLater {
        if loadedRange.lowerBound <= threshold {
            return .around(displayIndex: loadedRange.lowerBound)
        }
    }
    if hasEarlier {
        if loadedRange.upperBound >= bottomLine {
            return .around(displayIndex: loadedRange.upperBound)
        }
    }
    return nil
}
