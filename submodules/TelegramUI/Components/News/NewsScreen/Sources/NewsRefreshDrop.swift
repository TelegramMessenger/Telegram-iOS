import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import GlassBackgroundComponent
import NewsFeedSupport
import NewsFeedComponents

/// The drop: a glass circle in the island's glass container (merged with the island on iOS 26), with the sticker in
/// the accent colour inside it (spec §2.1, §2.4). It stays in the hierarchy at 0.01 pt inside the island when unused
/// (`newsRefreshDropFrame`), so the first pull frame does not build a glass view.
final class NewsRefreshDrop {
    let glassView = GlassBackgroundView()
    private let stickerLayer = SimpleLayer()
    private let stickerMaskLayer = SimpleLayer()
    private var frames: NewsStickerFrames?
    private var isLoadingFrames = false

    init() {
        self.glassView.isUserInteractionEnabled = false
        self.stickerLayer.mask = self.stickerMaskLayer
        self.glassView.contentView.layer.addSublayer(self.stickerLayer)
    }

    /// `isRecording`: a vertex of a flight's recording (`NewsScreenNode.dropBake`), which keeps the glass on
    /// (`newsRefreshDropGlassIsOn`).
    func update(pose: NewsRefreshDropPose, islandSize: CGSize, theme: PresentationTheme, isRecording: Bool = false) {
        // Rendered on the first pull, not at the tab's first layout: the tab is built at launch, and most launches
        // never pull to refresh.
        if pose.isVisible, self.frames == nil, !self.isLoadingFrames {
            self.isLoadingFrames = true
            NewsStickerFrames.load(completion: { [weak self] frames in
                self?.frames = frames
            })
        }
        let frame = newsRefreshDropFrame(pose: pose, islandSize: islandSize)
        let diameter = frame.width
        let size = frame.size

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.glassView.frame = frame
        // A `.roundedRect` glass is its frames and its layer's `cornerRadius`, written here at once, so a recording's
        // capture reads the glass it will draw with no layout pass (which would lay out the drop's dirty ancestors too,
        // at every vertex). The CoreList demo's `-glassRecordingProof -glassProofRoundedRect` plays such a drop.
        self.glassView.update(size: size, cornerRadius: diameter * 0.5, isDark: theme.overallDarkAppearance, tintColor: .init(kind: .panel), isInteractive: false, isVisible: newsRefreshDropGlassIsOn(poseIsVisible: pose.isVisible, isRecording: isRecording), transition: .immediate)

        let icon = NewsRefreshMetrics.iconSize * pose.iconScale
        self.stickerLayer.bounds = CGRect(origin: CGPoint(), size: CGSize(width: icon, height: icon))
        self.stickerLayer.position = CGPoint(x: diameter * 0.5, y: diameter * 0.5)
        self.stickerLayer.transform = CATransform3DMakeRotation(pose.iconAngle, 0.0, 0.0, 1.0)
        self.stickerLayer.backgroundColor = theme.list.itemAccentColor.cgColor
        self.stickerLayer.opacity = Float(pose.isVisible ? pose.iconAlpha : 0.0)
        self.stickerMaskLayer.frame = self.stickerLayer.bounds
        self.stickerMaskLayer.contents = self.frames?.image(at: pose.iconTime)
        CATransaction.commit()
    }
}
