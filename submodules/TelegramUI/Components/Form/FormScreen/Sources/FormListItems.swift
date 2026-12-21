import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import TelegramUIPreferences
import CoreListComponentHost
import FormLayout

/// A block's identity in the list: a row by its id, a header or footer by its section's id.
enum FormBlockIdentity: Hashable {
    case header(section: AnyHashable)
    case row(id: AnyHashable)
    case footer(section: AnyHashable)
}

/// The list's items, one per header, row and footer, and where the rows are.
struct FormListItems {
    var items: [CoreListComponentItem]
    var identities: [FormBlockIdentity]
    /// Block index of each tagged row, for focus requests.
    var rowIndexByTag: [AnyHashable: Int]
    var rowIndexById: [AnyHashable: Int]
    /// Each row block's place in its card, by block index.
    var positions: [Int: FormCardPosition]
}

/// Builds the list's items. Each item carries everything its look depends on (its card position, spacing, theme, text
/// size, side insets), so CoreList re-applies exactly the items a change reaches, such as a row whose neighbour came.
func formListItems(sections: [FormSection], theme: PresentationTheme, fontSize: PresentationFontSize, sideInsets: UIEdgeInsets, pixel: CGFloat, highlightChanged: @escaping (_ rowId: AnyHashable, _ isHighlighted: Bool) -> Void, event: @escaping (FormBlockIdentity, FormBlockEvent) -> Void) -> FormListItems {
    let shapes = sections.map { section in
        return FormSectionShape(hasHeader: section.header != nil, rowCount: section.rows.count, hasFooter: section.footer != nil)
    }
    var result = FormListItems(items: [], identities: [], rowIndexByTag: [:], rowIndexById: [:], positions: [:])
    for placement in formPlacements(shapes, pixel: pixel) {
        let section = sections[placement.section]
        let blockIndex = result.items.count
        let identity: FormBlockIdentity
        let content: FormBlockComponent.Content
        var rowId: AnyHashable?
        switch placement.kind {
        case .header:
            identity = .header(section: section.id)
            content = .header(section.header ?? "")
        case let .row(index, position):
            let row = section.rows[index]
            identity = .row(id: row.id)
            content = .row(row, position)
            rowId = row.id
            result.rowIndexById[row.id] = blockIndex
            if let tag = row.tag {
                result.rowIndexByTag[tag] = blockIndex
            }
            result.positions[blockIndex] = position
        case .footer:
            identity = .footer(section: section.id)
            content = .footer(section.footer ?? .plain(""), hasLinkAction: section.footerLinkAction != nil)
        }
        let component = FormBlockComponent(
            content: content,
            spacingAbove: placement.spacingAbove,
            spacingBelow: placement.spacingBelow,
            sideInsets: sideInsets,
            theme: theme,
            fontSize: fontSize,
            highlightChanged: { isHighlighted in
                if let rowId {
                    highlightChanged(rowId, isHighlighted)
                }
            },
            event: { blockEvent in
                event(identity, blockEvent)
            }
        )
        result.items.append(CoreListComponentItem(identity: AnyHashable(identity), component: AnyComponent(component)))
        result.identities.append(identity)
    }
    return result
}

/// Where the cards start and end on each side: the layout's intrinsic insets plus the list's side margins (the width
/// cap, widened beside iPhone Duo's side strip). Top and bottom are zero.
public func formListSideInsets(layout: ContainerViewLayout) -> UIEdgeInsets {
    let margins = layout.listSideMargins(base: formListBaseMargin(width: layout.size.width))
    return UIEdgeInsets(top: 0.0, left: layout.intrinsicInsets.left + margins.left, bottom: 0.0, right: layout.intrinsicInsets.right + margins.right)
}
