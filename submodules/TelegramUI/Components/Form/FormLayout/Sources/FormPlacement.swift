import Foundation
import CoreGraphics

/// What a form section holds, for spacing: an optional header, a card of rows, an optional footer.
public struct FormSectionShape: Equatable {
    public var hasHeader: Bool
    public var rowCount: Int
    public var hasFooter: Bool

    public init(hasHeader: Bool, rowCount: Int, hasFooter: Bool) {
        self.hasHeader = hasHeader
        self.rowCount = rowCount
        self.hasFooter = hasFooter
    }
}

/// A row's place in its card, which decides its rounded corners and whether a separator follows it.
public enum FormCardPosition: Equatable {
    case single
    case top
    case middle
    case bottom
}

public enum FormBlockKind: Equatable {
    case header
    case row(index: Int, position: FormCardPosition)
    case footer
}

/// One block of the form list (a header, a row or a footer) and the empty space the block carries above and below it.
public struct FormBlockPlacement: Equatable {
    public var section: Int
    public var kind: FormBlockKind
    public var spacingAbove: CGFloat
    public var spacingBelow: CGFloat

    public init(section: Int, kind: FormBlockKind, spacingAbove: CGFloat, spacingBelow: CGFloat) {
        self.section = section
        self.kind = kind
        self.spacingAbove = spacingAbove
        self.spacingBelow = spacingBelow
    }
}

/// The gaps of the form screen. Between sections: ItemList's glass rhythm (`itemListNeighborsGroupedInsets`: 24 above a
/// first card, 35 after a card; after a footer its reduced inset, the footer's 7 + 16 + 1 px, to a card or footer, and
/// 42 to a header). Inside a section: `ListSectionComponent`'s header → card 7 and card → footer 8 − 1 px.
public enum FormSpacing {
    public static let topToHeader: CGFloat = 31.0
    public static let topToCard: CGFloat = 24.0
    public static let headerToCard: CGFloat = 7.0
    public static let headerToFooter: CGFloat = 7.0

    public static func cardToFooter(pixel: CGFloat) -> CGFloat {
        return 8.0 - pixel
    }

    public static let cardToNext: CGFloat = 35.0
    /// After a footer or a header with nothing below it, to the next section's header.
    public static let textToNext: CGFloat = 42.0

    /// After a footer, to the next section's card.
    public static func footerToCard(pixel: CGFloat) -> CGFloat {
        return 23.0 + pixel
    }

    /// After a footer, to the next section's footer when that section has no header and no rows.
    public static func footerToFooter(pixel: CGFloat) -> CGFloat {
        return 30.0 + pixel
    }

    public static let cardToEnd: CGFloat = 35.0
    public static let textToEnd: CGFloat = 42.0
}

private enum PreviousBlock {
    case start
    case header(section: Int)
    case row(section: Int)
    case footer
}

/// Lays the sections out as blocks, in order. A section with no header, rows or footer emits nothing.
public func formPlacements(_ sections: [FormSectionShape], pixel: CGFloat) -> [FormBlockPlacement] {
    var result: [FormBlockPlacement] = []
    var previous: PreviousBlock = .start

    func spacingAbove(isRow: Bool, isFooter: Bool, section: Int) -> CGFloat {
        switch previous {
        case .start:
            return isRow ? FormSpacing.topToCard : FormSpacing.topToHeader
        case let .header(previousSection):
            if previousSection == section {
                return isFooter ? FormSpacing.headerToFooter : FormSpacing.headerToCard
            } else {
                return FormSpacing.textToNext
            }
        case let .row(previousSection):
            if previousSection == section {
                return isFooter ? FormSpacing.cardToFooter(pixel: pixel) : 0.0
            } else {
                return FormSpacing.cardToNext
            }
        case .footer:
            if isRow {
                return FormSpacing.footerToCard(pixel: pixel)
            } else if isFooter {
                return FormSpacing.footerToFooter(pixel: pixel)
            } else {
                return FormSpacing.textToNext
            }
        }
    }

    for (sectionIndex, section) in sections.enumerated() {
        if section.hasHeader {
            result.append(FormBlockPlacement(
                section: sectionIndex,
                kind: .header,
                spacingAbove: spacingAbove(isRow: false, isFooter: false, section: sectionIndex),
                spacingBelow: 0.0
            ))
            previous = .header(section: sectionIndex)
        }
        let rowCount = max(0, section.rowCount)
        for rowIndex in 0 ..< rowCount {
            let position: FormCardPosition
            if rowCount == 1 {
                position = .single
            } else if rowIndex == 0 {
                position = .top
            } else if rowIndex == rowCount - 1 {
                position = .bottom
            } else {
                position = .middle
            }
            result.append(FormBlockPlacement(
                section: sectionIndex,
                kind: .row(index: rowIndex, position: position),
                spacingAbove: spacingAbove(isRow: true, isFooter: false, section: sectionIndex),
                spacingBelow: 0.0
            ))
            previous = .row(section: sectionIndex)
        }
        if section.hasFooter {
            result.append(FormBlockPlacement(
                section: sectionIndex,
                kind: .footer,
                spacingAbove: spacingAbove(isRow: false, isFooter: true, section: sectionIndex),
                spacingBelow: 0.0
            ))
            previous = .footer
        }
    }

    if !result.isEmpty {
        switch previous {
        case .row:
            result[result.count - 1].spacingBelow = FormSpacing.cardToEnd
        case .header, .footer:
            result[result.count - 1].spacingBelow = FormSpacing.textToEnd
        case .start:
            break
        }
    }
    return result
}
