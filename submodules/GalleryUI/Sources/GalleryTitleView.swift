import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import AccountContext
import TelegramPresentationData
import TelegramStringFormatting
import GlassBackgroundComponent
import ComponentFlow
import ComponentDisplayAdapters
import MultilineTextComponent

private let titleFont = Font.semibold(17.0)
private let dateFont = Font.regular(12.0)

/// The title's geometry in its own coordinates: the pill (author and date) and, under the title's bounds, the album
/// title's tag, centred on one axis. The title is as wide as the wider of the two (a hidden tag counts for nothing) and
/// as tall as it is offered: it reports the size it takes, as a `NavigationBarTitleView` must, for its host centres that
/// size. The navigation bar offers the room between its back button and the bar's edge, which is lopsided; a title that
/// claimed the whole room sat in it, right of the screen's centre (27 pt on a 402 pt iPhone).
struct GalleryTitleLayout: Equatable {
    let size: CGSize
    let pillFrame: CGRect
    let tagFrame: CGRect

    init(availableSize: CGSize, pillSize: CGSize, tagSize: CGSize?) {
        let width = max(pillSize.width, tagSize?.width ?? 0.0)
        self.size = CGSize(width: width, height: availableSize.height)
        self.pillFrame = CGRect(origin: CGPoint(x: floor((width - pillSize.width) * 0.5), y: floor((availableSize.height - pillSize.height) * 0.5)), size: pillSize)
        let tagSize = tagSize ?? CGSize()
        self.tagFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((width - tagSize.width) * 0.5), y: availableSize.height + 2.0), size: tagSize)
    }
}

/// A title view the gallery places itself (the media gallery's: its bar never takes it): the size the view reports,
/// centred in the band the gallery gives it, as the navigation bar places one.
func galleryHostedTitleFrame(band: CGRect, titleSize: CGSize) -> CGRect {
    return CGRect(origin: CGPoint(x: band.minX + floorToScreenPixels((band.width - titleSize.width) * 0.5), y: band.minY), size: titleSize)
}

public final class GalleryTitleView: UIView, NavigationBarTitleView {
    public final class Content: Equatable {
        let message: EngineMessage?
        let authorTitle: String?
        let dateTitle: String?
        let title: String?
        let action: (() -> Void)?

        public init(message: EngineMessage, title: String?, action: (() -> Void)?) {
            self.message = message
            self.authorTitle = nil
            self.dateTitle = nil
            self.title = title
            self.action = action
        }

        public init(authorTitle: String?, dateTitle: String?, title: String?, action: (() -> Void)?) {
            self.message = nil
            self.authorTitle = authorTitle
            self.dateTitle = dateTitle
            self.title = title
            self.action = action
        }
        
        public static func ==(lhs: Content, rhs: Content) -> Bool {
            if lhs.message != rhs.message {
                return false
            }
            if lhs.authorTitle != rhs.authorTitle {
                return false
            }
            if lhs.dateTitle != rhs.dateTitle {
                return false
            }
            if lhs.title != rhs.title {
                return false
            }
            if (lhs.action == nil) != (rhs.action == nil) {
                return false
            }
            return true
        }
    }
    
    private let context: AccountContext
    private let presentationData: PresentationData
    
    private let backgroundContainer: GlassBackgroundContainerView
    private let backgroundView: GlassBackgroundView
    private let authorNameNode: ASTextNode
    private let dateNode: ASTextNode
    
    private let titleBackgroundContainer: GlassBackgroundContainerView
    private let titleBackground: GlassBackgroundView
    private let title = ComponentView<Empty>()
    
    private var content: Content?
    private var titleString: String?
    /// The room its host last offered (`updateLayout`).
    private var availableSize: CGSize?

    /// Its host's re-placement (the navigation bar's, or the gallery's that hosts it): its size follows its content.
    public var requestUpdate: ((ContainedViewLayoutTransition) -> Void)?
    
    private var interactionTimer: Foundation.Timer?
    
    public init(context: AccountContext, presentationData: PresentationData) {
        self.context = context
        self.presentationData = presentationData
        
        self.backgroundContainer = GlassBackgroundContainerView()
        self.backgroundView = GlassBackgroundView()
        self.backgroundContainer.contentView.addSubview(self.backgroundView)
        
        self.authorNameNode = ASTextNode()
        self.authorNameNode.isUserInteractionEnabled = false
        self.authorNameNode.displaysAsynchronously = false
        self.authorNameNode.maximumNumberOfLines = 1
        
        self.dateNode = ASTextNode()
        self.dateNode.isUserInteractionEnabled = false
        self.dateNode.displaysAsynchronously = false
        self.dateNode.maximumNumberOfLines = 1
        
        self.titleBackgroundContainer = GlassBackgroundContainerView()
        self.titleBackground = GlassBackgroundView()
        
        self.titleBackgroundContainer.contentView.addSubview(self.titleBackground)
        
        super.init(frame: CGRect())
        
        self.addSubview(self.backgroundContainer)
        
        self.backgroundView.contentView.addSubview(self.authorNameNode.view)
        self.backgroundView.contentView.addSubview(self.dateNode.view)
        
        self.backgroundContainer.isHidden = true
        
        self.addSubview(self.titleBackgroundContainer)
        self.titleBackgroundContainer.alpha = 0.0
        
        self.backgroundView.contentView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.onTapGesture(_:))))
    }
    
    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        self.interactionTimer?.invalidate()
    }
    
    @objc private func onTapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.content?.action?()
        }
    }
    
    public func setContent(content: Content?) {
        self.content = content
        
        let authorNameText: String?
        let dateText: String?
        
        if let content {
            if let message = content.message {
                authorNameText = stringForFullAuthorName(message: message, strings: self.presentationData.strings, nameDisplayOrder: self.presentationData.nameDisplayOrder, accountPeerId: self.context.account.peerId).first ?? ""
                dateText = humanReadableStringForTimestamp(strings: self.presentationData.strings, dateTimeFormat: self.presentationData.dateTimeFormat, timestamp: message.timestamp).string
            } else {
                authorNameText = content.authorTitle
                dateText = content.dateTitle
            }
        } else {
            authorNameText = nil
            dateText = nil
        }

        if let authorNameText {
            self.authorNameNode.attributedText = NSAttributedString(string: authorNameText, font: titleFont, textColor: .white)
        } else {
            self.authorNameNode.attributedText = nil
        }

        if let dateText {
            self.dateNode.attributedText = NSAttributedString(string: dateText, font: dateFont, textColor: UIColor(white: 1.0, alpha: 0.5))
        } else {
            self.dateNode.attributedText = nil
        }

        self.backgroundContainer.isHidden = (authorNameText?.isEmpty ?? true) && (dateText?.isEmpty ?? true)
        
        // VoiceOver: the title is one heading, "author, date", as shown.
        let accessibilityTitle = [authorNameText, dateText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        self.isAccessibilityElement = !accessibilityTitle.isEmpty
        self.accessibilityLabel = accessibilityTitle.isEmpty ? nil : accessibilityTitle
        self.accessibilityTraits = .header

        self.titleString = content?.title

        // Laid out at once against the room its host last offered (its own bounds are only as wide as its last
        // content); the host then places it again, its size following the content.
        if let availableSize = self.availableSize {
            let _ = self.updateLayout(availableSize: availableSize, transition: .immediate)
            self.requestUpdate?(.immediate)
        }
    }

    /// Lays the title out against the room its host offers and returns the size it takes (`GalleryTitleLayout`), which
    /// the host centres.
    public func updateLayout(availableSize: CGSize, transition: ContainedViewLayoutTransition) -> CGSize {
        self.availableSize = availableSize
        let size = availableSize

        let leftInset: CGFloat = 8.0 + 14.0
        let rightInset: CGFloat = 8.0 + 14.0
        
        let authorNameSize = self.authorNameNode.measure(CGSize(width: max(1.0, size.width - 8.0 * 2.0 - leftInset - rightInset), height: CGFloat.greatestFiniteMagnitude))
        let dateSize = self.dateNode.measure(CGSize(width: max(1.0, size.width - 8.0 * 2.0), height: CGFloat.greatestFiniteMagnitude))
        
        var backgroundSize = CGSize(width: 0.0, height: 44.0)
        
        if authorNameSize.height.isZero {
            backgroundSize.width = dateSize.width
        } else {
            backgroundSize.width = max(authorNameSize.width, dateSize.width)
        }
        backgroundSize.width = max(150.0, backgroundSize.width)
        backgroundSize.width += 14.0 * 2.0
        
        if authorNameSize.height.isZero {
            self.dateNode.frame = CGRect(origin: CGPoint(x: floor((backgroundSize.width - dateSize.width) / 2.0), y: floor((backgroundSize.height - dateSize.height) / 2.0)), size: dateSize)
        } else {
            let labelsSpacing: CGFloat = 2.0
            self.authorNameNode.frame = CGRect(origin: CGPoint(x: floor((backgroundSize.width - authorNameSize.width) / 2.0), y: floor((backgroundSize.height - dateSize.height - authorNameSize.height - labelsSpacing) / 2.0)), size: authorNameSize)
            self.dateNode.frame = CGRect(origin: CGPoint(x: floor((backgroundSize.width - dateSize.width) / 2.0), y: floor((backgroundSize.height - dateSize.height - authorNameSize.height - labelsSpacing) / 2.0) + authorNameSize.height + labelsSpacing), size: dateSize)
        }
        
        let titleSize = self.title.update(
            transition: .immediate,
            component: AnyComponent(MultilineTextComponent(
                text: .plain(NSAttributedString(string: self.titleString ?? "", font: Font.semibold(12.0), textColor: .white))
            )),
            environment: {},
            containerSize: CGSize(width: 200.0, height: 100.0)
        )
        let titleInset: CGFloat = 12.0
        let titleBackgroundSize = CGSize(width: titleInset * 2.0 + titleSize.width, height: 24.0)
        let isTagShown = self.titleString != nil && self.titleString != ""
        let layout = GalleryTitleLayout(availableSize: size, pillSize: backgroundSize, tagSize: isTagShown ? titleBackgroundSize : nil)

        let backgroundFrame = layout.pillFrame

        self.backgroundContainer.update(size: backgroundFrame.size, isDark: true, transition: ComponentTransition(transition))
        ComponentTransition(transition).setFrame(view: self.backgroundContainer, frame: backgroundFrame)
        
        ComponentTransition(transition).setFrame(view: self.backgroundView, frame: CGRect(origin: CGPoint(), size: backgroundFrame.size))
        self.backgroundView.update(size: backgroundSize, cornerRadius: backgroundSize.height * 0.5, isDark: true, tintColor: .init(kind: .panel), isInteractive: self.content?.action != nil, transition: ComponentTransition(transition))
        
        // A hidden tag's frame is empty, on the axis.
        let titleBackgroundFrame = layout.tagFrame
        let titleFrame = titleSize.centered(in: CGRect(origin: CGPoint(), size: titleBackgroundSize))
        if let titleView = self.title.view {
            if titleView.superview == nil {
                self.titleBackground.contentView.addSubview(titleView)
            }
            titleView.frame = titleFrame
        }
        
        do {
            let transition = ComponentTransition.immediate
            transition.setFrame(view: self.titleBackgroundContainer, frame: titleBackgroundFrame)
            self.titleBackgroundContainer.update(size: titleBackgroundSize, isDark: true, transition: transition)
            
            transition.setFrame(view: self.titleBackground, frame: CGRect(origin: CGPoint(), size: titleBackgroundSize))
            self.titleBackground.update(size: titleBackgroundSize, cornerRadius: titleBackgroundSize.height * 0.5, isDark: true, tintColor: .init(kind: .panel), transition: transition)
            
            self.titleBackgroundContainer.isHidden = !isTagShown
        }

        return layout.size
    }
    
    public func animateLayoutTransition() {
    }
    
    public func updateIsInteracting(isInteracting: Bool) {
        if isInteracting {
            self.interactionTimer?.invalidate()
            self.interactionTimer = nil
            
            ComponentTransition.easeInOut(duration: 0.2).animateView {
                self.titleBackgroundContainer.alpha = 1.0
            }
        } else {
            self.interactionTimer?.invalidate()
            self.interactionTimer = Foundation.Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false, block: { [weak self] _ in
                guard let self else {
                    return
                }
                ComponentTransition.easeInOut(duration: 0.2).animateView {
                    self.titleBackgroundContainer.alpha = 0.0
                }
            })
        }
    }
}
