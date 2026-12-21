import Foundation

/// The three grids of the chat media panel that pinch zoom, each with its own ladder and saved step.
public enum MediaPanelZoomKind: String {
    case emoji
    case stickers
    case gifs
}

/// Three column counts (fewer, stock, more) for one grid at one width. Steps are -1 (fewer columns, bigger items),
/// 0 (stock) and 1 (more columns).
struct MediaPanelZoomLadder: Equatable {
    let columns: [Int]
    let stockIndex: Int

    func columns(forStep step: Int) -> Int {
        let index = min(max(self.stockIndex + step, 0), self.columns.count - 1)
        return self.columns[index]
    }

    func step(forColumns columns: Int) -> Int {
        if let index = self.columns.firstIndex(of: columns) {
            return index - self.stockIndex
        }
        return 0
    }
}

enum MediaPanelZoomLevels {
    /// The ladders at the 402 pt stock width: emoji 5/8/12, stickers 3/5/8, GIFs 2/3/5.
    private static func base(kind: MediaPanelZoomKind) -> (down: Int, stock: Int, up: Int) {
        switch kind {
        case .emoji:
            return (5, 8, 12)
        case .stickers:
            return (3, 5, 8)
        case .gifs:
            return (2, 3, 5)
        }
    }

    static func ladder(kind: MediaPanelZoomKind, stockColumns: Int) -> MediaPanelZoomLadder {
        let base = self.base(kind: kind)
        let stock = Double(stockColumns)
        var down = max(1, Int((stock * Double(base.down) / Double(base.stock)).rounded()))
        var up = Int((stock * Double(base.up) / Double(base.stock)).rounded(.down))
        if down >= stockColumns {
            down = stockColumns - 1
        }
        if up <= stockColumns {
            up = stockColumns + 1
        }
        return MediaPanelZoomLadder(columns: [down, stockColumns, up], stockIndex: 1)
    }

    private static func key(kind: MediaPanelZoomKind) -> String {
        return "MediaPanelZoomStep." + kind.rawValue
    }

    static func savedStep(kind: MediaPanelZoomKind, defaults: UserDefaults = .standard) -> Int {
        let value = defaults.integer(forKey: self.key(kind: kind))
        return (-1 ... 1).contains(value) ? value : 0
    }

    static func saveStep(_ step: Int, kind: MediaPanelZoomKind, defaults: UserDefaults = .standard) {
        defaults.set(min(max(step, -1), 1), forKey: self.key(kind: kind))
    }

    static func isEnabled(allowsPinchZoom: Bool, killSwitch: Bool) -> Bool {
        return allowsPinchZoom && !killSwitch
    }

    /// The column count a grid rests at: the stock one when zoom is off, else the saved step's on this width's ladder.
    static func restingColumns(kind: MediaPanelZoomKind, stockColumns: Int, allowsPinchZoom: Bool, killSwitch: Bool, defaults: UserDefaults = .standard) -> Int {
        guard self.isEnabled(allowsPinchZoom: allowsPinchZoom, killSwitch: killSwitch) else {
            return stockColumns
        }
        return self.ladder(kind: kind, stockColumns: stockColumns).columns(forStep: self.savedStep(kind: kind, defaults: defaults))
    }
}
