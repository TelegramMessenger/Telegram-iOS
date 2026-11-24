import Foundation
import UIKit
import Display
import ComponentFlow
import MultilineTextComponent
import TelegramPresentationData
import ChatInputDictationEngine

/// The glyph before a language row's size: ↓ (not downloaded, or paused) or ⏸ (downloading: a tap pauses).
enum SpeechToTextRowGlyph {
    case download
    case pause

    /// Drawn to the subtitle's size, in `color`.
    static func image(_ glyph: SpeechToTextRowGlyph, color: UIColor) -> UIImage? {
        let size = CGSize(width: 12.0, height: 14.0)
        return generateImage(size, rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.setFillColor(color.cgColor)
            context.setStrokeColor(color.cgColor)
            switch glyph {
            case .download:
                context.setLineWidth(1.66)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                let midX = size.width / 2.0
                context.move(to: CGPoint(x: midX, y: 1.5))
                context.addLine(to: CGPoint(x: midX, y: size.height - 1.5))
                context.move(to: CGPoint(x: 1.5, y: size.height - 6.5))
                context.addLine(to: CGPoint(x: midX, y: size.height - 1.5))
                context.addLine(to: CGPoint(x: size.width - 1.5, y: size.height - 6.5))
                context.strokePath()
            case .pause:
                let barWidth: CGFloat = 2.66
                let barHeight: CGFloat = 11.5
                let y = floor((size.height - barHeight) / 2.0)
                context.addPath(UIBezierPath(roundedRect: CGRect(x: 2.0, y: y, width: barWidth, height: barHeight), cornerRadius: barWidth / 2.0).cgPath)
                context.addPath(UIBezierPath(roundedRect: CGRect(x: size.width - 2.0 - barWidth, y: y, width: barWidth, height: barHeight), cornerRadius: barWidth / 2.0).cgPath)
                context.fillPath()
            }
        })
    }
}

/// A downloading language row's progress: a line along the row's bottom edge, from its text's left edge.
final class SpeechToTextProgressLineComponent: Component {
    let progress: CGFloat
    let color: UIColor
    let sideInset: CGFloat

    init(progress: CGFloat, color: UIColor, sideInset: CGFloat) {
        self.progress = progress
        self.color = color
        self.sideInset = sideInset
    }

    static func ==(lhs: SpeechToTextProgressLineComponent, rhs: SpeechToTextProgressLineComponent) -> Bool {
        return lhs.progress == rhs.progress && lhs.color.isEqual(rhs.color) && lhs.sideInset == rhs.sideInset
    }

    final class View: UIView {
        private let line = SimpleLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.layer.addSublayer(self.line)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(component: SpeechToTextProgressLineComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let thickness: CGFloat = 2.0
            let fullWidth = max(0.0, availableSize.width - component.sideInset * 2.0)
            let width = floor(fullWidth * max(0.0, min(1.0, component.progress)))
            self.line.backgroundColor = component.color.cgColor
            self.line.cornerRadius = thickness * 0.5
            transition.setFrame(layer: self.line, frame: CGRect(x: component.sideInset, y: availableSize.height - thickness, width: width, height: thickness))
            return availableSize
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

/// A language row's title: the language, and under it its model's state, a glyph and a text ("↓ 32,6 MB",
/// "⏸ 0 B / 32,6 MB", "Downloaded").
///
/// The state's text changes width inside the screen's animated updates. A stack (`VStack`, `HStack`) animates its
/// children's bounds, which draws the new text into the old width and widens it over the animation: the text is
/// squeezed or stretched for its first frames (the user, 2026-11-24). So each text here is anchored at its top-left
/// corner, gets its bounds at once and animates only its position (AGENTS.md, "Animated text: anchor it, never animate
/// its size").
final class SpeechToTextLanguageTitleComponent: Component {
    let title: NSAttributedString
    let glyph: UIImage?
    let status: NSAttributedString

    init(title: NSAttributedString, glyph: UIImage?, status: NSAttributedString) {
        self.title = title
        self.glyph = glyph
        self.status = status
    }

    static func ==(lhs: SpeechToTextLanguageTitleComponent, rhs: SpeechToTextLanguageTitleComponent) -> Bool {
        return lhs.title.isEqual(rhs.title) && lhs.glyph === rhs.glyph && lhs.status.isEqual(rhs.status)
    }

    final class View: UIView {
        private let title = ComponentView<Empty>()
        private let status = ComponentView<Empty>()
        private let glyphView = UIImageView()

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.glyphView.alpha = 0.0
            self.addSubview(self.glyphView)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        /// Places a text view by the anchor-point technique: anchored at its top-left corner, so a new size takes the
        /// bounds at once and grows to the right and down, while only the position animates.
        private func place(_ view: UIView, frame: CGRect, transition: ComponentTransition) {
            if view.superview == nil {
                view.layer.anchorPoint = CGPoint()
                self.addSubview(view)
                view.bounds = CGRect(origin: CGPoint(), size: frame.size)
                view.layer.position = frame.origin
                return
            }
            view.bounds = CGRect(origin: CGPoint(), size: frame.size)
            transition.setPosition(view: view, position: frame.origin)
        }

        func update(component: SpeechToTextLanguageTitleComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(text: .plain(component.title), maximumNumberOfLines: 1)),
                environment: {},
                containerSize: availableSize
            )

            let glyphSpacing: CGFloat = 4.0
            let glyphSize = component.glyph?.size ?? CGSize()
            let statusX = component.glyph == nil ? 0.0 : glyphSize.width + glyphSpacing
            let statusSize = self.status.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(text: .plain(component.status), maximumNumberOfLines: 1)),
                environment: {},
                containerSize: CGSize(width: max(1.0, availableSize.width - statusX), height: availableSize.height)
            )

            let lineY = titleSize.height + 3.0
            let lineHeight = max(glyphSize.height, statusSize.height)

            if let titleView = self.title.view {
                self.place(titleView, frame: CGRect(origin: CGPoint(), size: titleSize), transition: transition)
            }
            if let statusView = self.status.view {
                self.place(statusView, frame: CGRect(origin: CGPoint(x: statusX, y: lineY + floor((lineHeight - statusSize.height) * 0.5)), size: statusSize), transition: transition)
            }

            // The glyph keeps its size (↓ and ⏸ are drawn alike): it fades in and out where it stands.
            if let glyph = component.glyph {
                self.glyphView.image = glyph
                self.glyphView.frame = CGRect(origin: CGPoint(x: 0.0, y: lineY + floor((lineHeight - glyphSize.height) * 0.5)), size: glyphSize)
            }
            transition.setAlpha(view: self.glyphView, alpha: component.glyph == nil ? 0.0 : 1.0)

            return CGSize(width: max(titleSize.width, statusX + statusSize.width), height: lineY + lineHeight)
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

/// The variants a pack writes one language in (tinyasr 3's Uzbek: "uz-Latn", "uz-Cyrl", "uz-Latin-Russian"), for the
/// language row's menu (the user, 2026-11-24).
enum SpeechToTextLanguageVariants {
    /// The pack's codes for `language` when there are several: Latin first, then the other script-only codes (Cyrillic),
    /// then the rest (Mixed), each group in the record's order; none when it has one.
    static func codes(of language: String, in record: SpeechModelRecord) -> [String] {
        let codes = record.languages.filter { TinyASRLanguageCodes.label(of: $0) == language }
        if codes.count < 2 {
            return []
        }
        let scriptOnly = codes.filter { SpeechToTextLanguageVariants.isScriptOnly($0) }
        let latin = scriptOnly.filter { $0.lowercased().hasSuffix("-latn") }
        return latin + scriptOnly.filter { !latin.contains($0) } + codes.filter { !SpeechToTextLanguageVariants.isScriptOnly($0) }
    }

    /// "uz-Latn": a language and a four-letter script subtag, which `Locale` names ("Uzbek (Latin)").
    static func isScriptOnly(_ code: String) -> Bool {
        let parts = code.split(whereSeparator: { $0 == "-" || $0 == "_" })
        return parts.count == 2 && parts[1].count == 4
    }

    static func title(of code: String, languageTitle: String, locale: Locale, strings: PresentationStrings) -> String {
        if SpeechToTextLanguageVariants.isScriptOnly(code), let name = locale.localizedString(forIdentifier: code) {
            return name.prefix(1).uppercased() + name.dropFirst()
        }
        return strings.SpeechToText_VariantMixed(languageTitle).string
    }
}
