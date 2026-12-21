import Foundation
import CoreGraphics

/// The part an element plays in its section.
public enum FormElementRole: Equatable {
    case header
    case row
    case footer
}

/// A section's elements, grouped: an optional header, the rows of its card, an optional footer.
public struct FormSectionRun<Section: Hashable, Element> {
    public let section: Section
    public var header: Element?
    public var rows: [Element]
    public var footer: Element?

    public init(section: Section, header: Element?, rows: [Element], footer: Element?) {
        self.section = section
        self.header = header
        self.rows = rows
        self.footer = footer
    }
}

/// Groups consecutive elements of an equal section. A header counts as one only as its run's first element, a footer
/// only as its run's last. A misplaced header or footer, or a section that recurs after another one, is a programming
/// error: it asserts, and in release the misplaced element is shown as a row and the recurring section as a new run.
public func formSectionRuns<Section: Hashable, Element>(_ elements: [Element], section: (Element) -> Section, role: (Element) -> FormElementRole) -> [FormSectionRun<Section, Element>] {
    var groups: [(section: Section, elements: [Element])] = []
    var seenSections = Set<Section>()
    for element in elements {
        let elementSection = section(element)
        if let last = groups.last, last.section == elementSection {
            groups[groups.count - 1].elements.append(element)
        } else {
            if seenSections.contains(elementSection) {
                assertionFailure("form section \(elementSection) recurs after another section")
            }
            seenSections.insert(elementSection)
            groups.append((elementSection, [element]))
        }
    }

    return groups.map { group in
        var run = FormSectionRun<Section, Element>(section: group.section, header: nil, rows: [], footer: nil)
        for (index, element) in group.elements.enumerated() {
            switch role(element) {
            case .header:
                if index == 0 {
                    run.header = element
                } else {
                    assertionFailure("form section \(group.section) has a header that is not its first element")
                    run.rows.append(element)
                }
            case .footer:
                if index == group.elements.count - 1 {
                    run.footer = element
                } else {
                    assertionFailure("form section \(group.section) has a footer that is not its last element")
                    run.rows.append(element)
                }
            case .row:
                run.rows.append(element)
            }
        }
        return run
    }
}
