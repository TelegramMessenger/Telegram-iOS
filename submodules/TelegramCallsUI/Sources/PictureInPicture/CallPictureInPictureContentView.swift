import Foundation
import UIKit
import Display
import ComponentFlow
import MultilineTextComponent
import TelegramCore
import TelegramPresentationData
import AccountContext
import AvatarNode
import CallScreen

/// What a call's Picture in Picture window shows.
struct CallPictureInPictureContent {
    var peer: EnginePeer?
    var video: VideoSource?
    var isScreenShare: Bool
    var isVideoPaused: Bool
}

/// The window's content (spec "What the window shows"): the subject's video; their photo on a dark background while
/// there is no frame; the last frame dimmed under "Video paused" when the video is paused; and at the bottom left their
/// name, after a screen icon for a screen share, scaled with the window. No microphone state is shown.
final class CallPictureInPictureContentView: UIView {
    /// The width the name overlay is laid out at; it is scaled to the window's width from there.
    private static let overlayReferenceWidth: CGFloat = 240.0

    private let context: AccountContext
    private let pausedTitle: String

    private let videoView: CallPictureInPictureVideoView
    private let avatarNode: AvatarNode
    private let dimView: UIView
    private let pausedText = ComponentView<Empty>()
    private let overlayView: UIView
    private let statusIcon = ComponentView<Empty>()
    private let title = ComponentView<Empty>()

    private var content: CallPictureInPictureContent?
    private var avatarPeerId: EnginePeer.Id?
    /// The size last reported through `onPreferredContentSizeChanged`.
    private(set) var currentPreferredContentSize: CGSize?

    /// Fired with the size the window should take, only when its aspect really changes
    /// (`CallPictureInPictureAspect.shouldUpdate`). With only a photo the last aspect is kept.
    var onPreferredContentSizeChanged: ((CGSize) -> Void)?

    var isRenderingEnabled: Bool {
        get {
            return self.videoView.isRenderingEnabled
        }
        set {
            self.videoView.isRenderingEnabled = newValue
        }
    }

    init(context: AccountContext, pausedTitle: String) {
        self.context = context
        self.pausedTitle = pausedTitle

        self.videoView = CallPictureInPictureVideoView(frame: CGRect())
        self.avatarNode = AvatarNode(font: avatarPlaceholderFont(size: 26.0))
        self.avatarNode.isUserInteractionEnabled = false
        self.dimView = UIView()
        self.dimView.backgroundColor = UIColor(white: 0.0, alpha: 0.5)
        self.overlayView = UIView()
        self.overlayView.isUserInteractionEnabled = false
        self.overlayView.layer.anchorPoint = CGPoint(x: 0.0, y: 1.0)

        super.init(frame: CGRect())

        self.backgroundColor = UIColor(rgb: 0x1c1c1e)
        self.clipsToBounds = true

        self.addSubview(self.avatarNode.view)
        self.addSubview(self.videoView)
        self.addSubview(self.dimView)
        self.addSubview(self.overlayView)

        self.videoView.onMetricsUpdated = { [weak self] in
            guard let self else {
                return
            }
            self.updateLayout()
            self.updatePreferredContentSize()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(content: CallPictureInPictureContent) {
        self.content = content
        self.videoView.video = content.video

        if let peer = content.peer, peer.id != self.avatarPeerId {
            self.avatarPeerId = peer.id
            self.avatarNode.setPeer(context: self.context, theme: defaultDarkColorPresentationTheme, peer: peer, synchronousLoad: true, displayDimensions: CGSize(width: 120.0, height: 120.0))
        } else if content.peer == nil, self.avatarPeerId != nil {
            self.avatarPeerId = nil
            self.avatarNode.setPeer(context: self.context, theme: defaultDarkColorPresentationTheme, peer: nil, displayDimensions: CGSize(width: 120.0, height: 120.0))
        }

        self.updateLayout()
        self.updatePreferredContentSize()
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        self.updateLayout()
    }

    private func updatePreferredContentSize() {
        guard let metrics = self.videoView.metrics else {
            return
        }
        let proposed = CallPictureInPictureAspect.preferredContentSize(resolution: metrics.resolution, resolvedRotationAngle: CallPictureInPictureVideoView.resolvedRotationAngle(metrics: metrics))
        if CallPictureInPictureAspect.shouldUpdate(current: self.currentPreferredContentSize, proposed: proposed) {
            self.currentPreferredContentSize = proposed
            self.onPreferredContentSizeChanged?(proposed)
        }
    }

    private func updateLayout() {
        let size = self.bounds.size
        if size.width.isZero || size.height.isZero {
            return
        }
        guard let content = self.content else {
            return
        }

        let hasFrame = content.video != nil && self.videoView.metrics != nil
        let isPaused = content.isVideoPaused

        self.videoView.frame = CGRect(origin: CGPoint(), size: size)
        self.videoView.isHidden = !hasFrame
        self.dimView.frame = CGRect(origin: CGPoint(), size: size)
        self.dimView.isHidden = !(hasFrame && isPaused)

        let avatarSide = floorToScreenPixels(min(size.width, size.height) * 0.4)
        let avatarSize = CGSize(width: avatarSide, height: avatarSide)
        self.avatarNode.view.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - avatarSide) * 0.5), y: floorToScreenPixels((size.height - avatarSide) * 0.5)), size: avatarSize)
        self.avatarNode.updateSize(size: avatarSize)
        self.avatarNode.view.isHidden = hasFrame

        let scale = size.width / CallPictureInPictureContentView.overlayReferenceWidth
        let overlaySize = CGSize(width: CallPictureInPictureContentView.overlayReferenceWidth, height: size.height / scale)

        if isPaused {
            let pausedTextSize = self.pausedText.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: self.pausedTitle, font: Font.semibold(14.0), textColor: .white)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 2,
                    textShadowColor: UIColor(white: 0.0, alpha: 0.7),
                    textShadowBlur: 8.0
                )),
                environment: {},
                containerSize: CGSize(width: overlaySize.width - 16.0 * 2.0, height: 100.0)
            )
            if let pausedTextView = self.pausedText.view {
                if pausedTextView.superview == nil {
                    self.overlayView.addSubview(pausedTextView)
                }
                // Under the photo when there is no frame, centred on the dimmed frame otherwise.
                let centerY: CGFloat
                if hasFrame {
                    centerY = overlaySize.height * 0.5
                } else {
                    centerY = (self.avatarNode.view.frame.maxY / scale) + 8.0 + pausedTextSize.height * 0.5
                }
                pausedTextView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((overlaySize.width - pausedTextSize.width) * 0.5), y: floorToScreenPixels(centerY - pausedTextSize.height * 0.5)), size: pausedTextSize)
                pausedTextView.isHidden = false
            }
        } else {
            self.pausedText.view?.isHidden = true
        }

        let iconContent: VideoChatMuteIconComponent.Content? = content.isScreenShare ? .screenshare : nil

        var titleX: CGFloat = 8.0
        let bottomY = overlaySize.height - 6.0
        if let iconContent {
            let iconSize = self.statusIcon.update(
                transition: .immediate,
                component: AnyComponent(VideoChatMuteIconComponent(
                    color: .white,
                    content: iconContent,
                    shadowColor: UIColor(white: 0.0, alpha: 0.7),
                    shadowBlur: 8.0
                )),
                environment: {},
                containerSize: CGSize(width: 28.0, height: 28.0)
            )
            if let iconView = self.statusIcon.view {
                if iconView.superview == nil {
                    self.overlayView.addSubview(iconView)
                }
                iconView.frame = CGRect(origin: CGPoint(x: 4.0, y: bottomY - iconSize.height), size: iconSize)
                iconView.isHidden = false
            }
            titleX = 4.0 + iconSize.width + 2.0
        } else {
            self.statusIcon.view?.isHidden = true
        }

        let presentationData = self.context.sharedContext.currentPresentationData.with({ $0 })
        let titleString = content.peer?.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder) ?? ""
        let titleSize = self.title.update(
            transition: .immediate,
            component: AnyComponent(MultilineTextComponent(
                text: .plain(NSAttributedString(string: titleString, font: Font.semibold(15.0), textColor: .white)),
                maximumNumberOfLines: 1,
                textShadowColor: UIColor(white: 0.0, alpha: 0.7),
                textShadowBlur: 8.0
            )),
            environment: {},
            containerSize: CGSize(width: overlaySize.width - titleX - 8.0, height: 100.0)
        )
        if let titleView = self.title.view {
            if titleView.superview == nil {
                self.overlayView.addSubview(titleView)
            }
            titleView.frame = CGRect(origin: CGPoint(x: titleX, y: bottomY - 14.0 - floorToScreenPixels(titleSize.height * 0.5)), size: titleSize)
        }

        // The overlay is laid out at the reference width and scaled to the window, about its bottom-left corner.
        self.overlayView.transform = .identity
        self.overlayView.bounds = CGRect(origin: CGPoint(), size: overlaySize)
        self.overlayView.center = CGPoint(x: 0.0, y: size.height)
        self.overlayView.transform = CGAffineTransform(scaleX: scale, y: scale)
    }
}
