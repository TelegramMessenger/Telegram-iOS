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
    /// Rows the top window grows by while the list hides chats it reads (`ChatListNode`'s `.initial(count + 100)`).
    public static let hiddenRowsGrowth: Int = 100
}

public enum ChatListV2WindowRequest: Equatable {
    /// A window around the row at this display index (0 = top).
    case around(displayIndex: Int)
    /// The top window, reading this many rows.
    case top(count: Int)
}

/// The window to load next while the list hides some of the chats it reads (a support account hiding outgoing-only
/// chats, CLN:3078-3086), or nil. The rows shown can be far fewer than the rows read, so a window moved around a shown
/// row may show nothing new and leave the list stopped at its end: the top window grows instead, as the old list's did.
/// `topWindowCount` is the rows the top window asks for, `readCount` the rows it got (well short of it: the list's end),
/// `count` the rows shown; the other arguments are `chatListV2WindowRequest`'s, `loadedRange` nil when no row is loaded
/// (a window whose chats are all hidden shows none, and grows).
public func chatListV2HiddenRowsWindowRequest(topWindowCount: Int, readCount: Int, count: Int, hasEarlier: Bool, loadedRange: ClosedRange<Int>?, plannedRestIndex: Int?) -> ChatListV2WindowRequest? {
    guard hasEarlier, readCount >= topWindowCount - 10 else {
        return nil
    }
    let bottomLine = count - 1 - ChatListV2Window.edgeThreshold
    let isNearEnd: Bool
    if let loadedRange {
        isNearEnd = loadedRange.upperBound >= bottomLine
    } else {
        isNearEnd = count == 0
    }
    if isNearEnd || (plannedRestIndex.map { $0 >= bottomLine } ?? false) {
        return .top(count: topWindowCount + ChatListV2Window.hiddenRowsGrowth)
    }
    return nil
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
