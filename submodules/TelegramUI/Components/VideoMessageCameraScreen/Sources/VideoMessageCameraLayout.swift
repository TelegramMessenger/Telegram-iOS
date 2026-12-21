import Foundation
import UIKit
import Display

/// iPhone Duo: the round preview on a phone, kept above the chat's input panel. On the folded screen the phone
/// placement (a circle as wide as the band, centred at 40% of the height above the keyboard) reaches far below the
/// panel's top when a bot keyboard is up (the window does not report it as input) or the system keyboard leaves a short
/// screen, and covers the panel's Cancel, trash and recording time. The circle then moves up and shrinks, as little as
/// needed, to end `bottomSpacing` above the panel, centred on the band again; it keeps `topY` at least. The spacing
/// keeps it clear of the flip and flash buttons that sit beside its lower corners, just above the panel. A circle
/// that already ends above the panel keeps `frame`. A regular-width layout keeps its circle above the panel by the same
/// rule, on the chat's pane (`videoMessageCameraRegularWidthPreviewFrame`).
func videoMessageCameraPreviewFrameAbovePanel(frame: CGRect, bandMinX: CGFloat, bandMaxX: CGFloat, topY: CGFloat, panelTop: CGFloat, bottomSpacing: CGFloat = 20.0) -> CGRect {
    let maxY = panelTop - bottomSpacing
    if frame.maxY <= maxY {
        return frame
    }
    let side = max(0.0, min(frame.width, maxY - topY))
    let x = bandMinX + floorToScreenPixels((bandMaxX - bandMinX - side) / 2.0)
    return CGRect(origin: CGPoint(x: x, y: maxY - side), size: CGSize(width: side, height: side))
}

/// Whether the round preview on a phone fits above the input panel (`videoMessageCameraPreviewFrameAbovePanel`): on
/// iPhone Duo, whose folded screen is too short for the phone placement above a keyboard. The device decides, not only
/// the corner blocks its layout reports: on a device the folded layout came without them (c/68104), and the circle
/// covered the panel's Cancel. Every other phone keeps the phone placement, as before.
func videoMessageCameraPreviewFitsAbovePanel(deviceMetrics: DeviceMetrics, reservedCorners: ContainerViewLayoutCorners) -> Bool {
    if reservedCorners != .none {
        return true
    }
    if case .iPhoneDuo = deviceMetrics {
        return true
    }
    return false
}

/// The round preview's frame on a phone: as wide as the band beside a side strip allows (at most 369pt), centred on the
/// band at 40% of the height above the keyboard, below the status bar. With `fitsAbovePanel` it then keeps above the
/// input panel, whose top is `panelTop`.
func videoMessageCameraPhonePreviewFrame(size: CGSize, safeInsets: UIEdgeInsets, statusBarHeight: CGFloat?, inputHeight: CGFloat, panelTop: CGFloat, fitsAbovePanel: Bool) -> CGRect {
    let availableHeight = size.height - inputHeight
    // iPhone Duo: the circle keeps to the band beside the side strip (folded portrait: clear of the status
    // corner at the strip's top). Equal insets keep it centred on the full width.
    let previewBandInsets: (left: CGFloat, right: CGFloat) = safeInsets.left != safeInsets.right ? (safeInsets.left, safeInsets.right) : (0.0, 0.0)
    let previewBandWidth = size.width - previewBandInsets.left - previewBandInsets.right
    let previewSide = min(369.0, previewBandWidth - 24.0)
    var previewFrame = CGRect(origin: CGPoint(x: previewBandInsets.left + floorToScreenPixels((previewBandWidth - previewSide) / 2.0), y: max(statusBarHeight ?? 0.0 + 24.0, availableHeight * 0.4 - previewSide / 2.0)), size: CGSize(width: previewSide, height: previewSide))
    if fitsAbovePanel {
        previewFrame = videoMessageCameraPreviewFrameAbovePanel(frame: previewFrame, bandMinX: previewBandInsets.left, bandMaxX: size.width - previewBandInsets.right, topY: max(statusBarHeight ?? 0.0, safeInsets.top) + 12.0, panelTop: panelTop)
    }
    return previewFrame
}

/// The round preview's frame on a regular-width layout (an iPad, iPhone Duo unfolded in landscape), where the chat can
/// sit in a pane beside the chat list (`chatPane`, the chat's node in the screen's coordinates). The circle is centred on
/// that pane, kept to the band beside a side strip (at most 369pt, 12pt in from each side), vertically centred on the
/// window in landscape and 20% down the space above the keyboard in portrait, then kept above the input panel, whose top
/// is `panelTop`, as on the Duo's folded screen (`videoMessageCameraPreviewFrameAbovePanel`). It sat by the window's
/// side in landscape, 44pt from the edge the front camera is at on iPads with it on the short edge (the left edge in
/// landscape-right, over the chat list), and centred on the window's height whatever the keyboard, which covered its
/// lower half (#379). Centring on the chat's pane gives up that nearness to the camera, on purpose: the circle belongs
/// to the chat, and newer iPads have the camera on the long edge. A pane that is unknown or not on the window gives the
/// window's band.
func videoMessageCameraRegularWidthPreviewFrame(size: CGSize, chatPane: CGRect?, safeInsets: UIEdgeInsets, statusBarHeight: CGFloat?, isLandscape: Bool, inputHeight: CGFloat, panelTop: CGFloat) -> CGRect {
    // iPhone Duo: the circle keeps to the band beside the side strip. Equal insets keep it on the full width.
    let previewBandInsets: (left: CGFloat, right: CGFloat) = safeInsets.left != safeInsets.right ? (safeInsets.left, safeInsets.right) : (0.0, 0.0)
    var bandMinX = previewBandInsets.left
    var bandMaxX = size.width - previewBandInsets.right
    if let chatPane, max(bandMinX, chatPane.minX) < min(bandMaxX, chatPane.maxX) {
        bandMinX = max(bandMinX, chatPane.minX)
        bandMaxX = min(bandMaxX, chatPane.maxX)
    }
    let bandWidth = bandMaxX - bandMinX
    let previewSide = max(0.0, min(369.0, bandWidth - 24.0))
    let previewY: CGFloat
    if isLandscape {
        previewY = floorToScreenPixels((size.height - previewSide) / 2.0)
    } else {
        previewY = max(statusBarHeight ?? 0.0 + 24.0, (size.height - inputHeight) * 0.2 - previewSide / 2.0)
    }
    let previewFrame = CGRect(origin: CGPoint(x: bandMinX + floorToScreenPixels((bandWidth - previewSide) / 2.0), y: previewY), size: CGSize(width: previewSide, height: previewSide))
    return videoMessageCameraPreviewFrameAbovePanel(frame: previewFrame, bandMinX: bandMinX, bandMaxX: bandMaxX, topY: max(statusBarHeight ?? 0.0, safeInsets.top) + 12.0, panelTop: panelTop)
}

/// Whether the flash button shows beside the flip button: on a phone, hidden on a regular-width screen, meant for iPads.
/// iPhone Duo's unfolded screen in landscape is regular-width too, but it is a phone with a flash, so the Duo shows it on
/// every screen.
func videoMessageCameraShowsFlashButton(deviceMetrics: DeviceMetrics, isRegularWidth: Bool) -> Bool {
    if case .iPhoneDuo = deviceMetrics {
        return true
    }
    return !isRegularWidth
}

/// Whether the flip and flash buttons keep to the chat's pane (`videoMessageCameraLeadingControlInset`) rather than the
/// window's left edge: on iPhone Duo's regular-width layout (the unfolded screen in landscape), where the chat sits in a
/// pane beside the chat list and the buttons at the window's edge were in the list's pane, out of sight (c/68104). Every
/// other layout keeps the window's edge, as before: a compact one, the Duo's included, and an iPad's, whose split layout
/// has the same shape but was never checked with this rule (#276 is about the Duo; #379 moved only the iPad's circle).
func videoMessageCameraLeadingButtonsKeepToChatPane(deviceMetrics: DeviceMetrics, isRegularWidth: Bool) -> Bool {
    if !isRegularWidth {
        return false
    }
    if case .iPhoneDuo = deviceMetrics {
        return true
    }
    return false
}

/// The left edge the flip and flash buttons keep to, each then `sideInset` in from it. Where they keep to the chat's
/// pane (`videoMessageCameraLeadingButtonsKeepToChatPane`: iPhone Duo unfolded, in landscape) that is the pane's left
/// edge (`chatPaneMinX`, in the screen's coordinates), clear of a side strip whose corner block reaches their rows
/// `minY..maxY`. Should `previewFrame` cross their rows there, the buttons, `controlsWidth` wide from the edge, start
/// after it where they still fit in the band (`containerWidth` less the right side strip), else stay at the pane's edge
/// over it. The circle centred on the pane (`videoMessageCameraRegularWidthPreviewFrame`) has as much room on its right
/// as on its left, so where the buttons cross it they do not fit after it and stay at the pane's edge; measured against
/// the window's width they went past it into the strip (above a bot keyboard). Every other layout keeps the window's
/// edge, as before.
func videoMessageCameraLeadingControlInset(deviceMetrics: DeviceMetrics, isRegularWidth: Bool, chatPaneMinX: CGFloat?, minY: CGFloat, maxY: CGFloat, containerWidth: CGFloat, containerHeight: CGFloat, safeInsets: UIEdgeInsets, reservedCorners: ContainerViewLayoutCorners, previewFrame: CGRect, controlsWidth: CGFloat) -> CGFloat {
    if !videoMessageCameraLeadingButtonsKeepToChatPane(deviceMetrics: deviceMetrics, isRegularWidth: isRegularWidth) {
        return 0.0
    }
    let stripInset = bandSideInsets(forBandFrom: minY, to: maxY, containerHeight: containerHeight, safeInsets: safeInsets, reservedCorners: reservedCorners).left
    let inset = max(0.0, chatPaneMinX ?? 0.0, stripInset)
    let bandMaxX = containerWidth - max(0.0, safeInsets.right)
    let controlsFrame = CGRect(x: inset, y: minY, width: controlsWidth, height: maxY - minY)
    if controlsFrame.intersects(previewFrame) && previewFrame.maxX + controlsWidth <= bandMaxX {
        return max(inset, previewFrame.maxX)
    }
    return inset
}

/// The chat's pane (`chatView`, the chat's node) in `screenView`'s coordinates. The screen's view covers the window; on
/// its first layout it is not in the window yet, and UIKit then converts through each view's root, which gives the same
/// result.
func videoMessageCameraChatPaneFrame(chatView: UIView?, screenView: UIView) -> CGRect? {
    guard let chatView else {
        return nil
    }
    return chatView.convert(chatView.bounds, to: screenView)
}

/// The flip and flash buttons' frames: side by side, 11pt apart, from `leadingInset + sideInset`, their bottoms 8pt
/// above the bottom of a container `containerHeight` tall (the input panel's top).
func videoMessageCameraLeadingControlFrames(containerHeight: CGFloat, leadingInset: CGFloat, sideInset: CGFloat, flipSize: CGSize, flashSize: CGSize) -> (flip: CGRect, flash: CGRect) {
    let flip = CGRect(origin: CGPoint(x: leadingInset + sideInset, y: containerHeight - 8.0 - flipSize.height), size: flipSize)
    let flash = CGRect(origin: CGPoint(x: flip.maxX + 11.0, y: containerHeight - 8.0 - flashSize.height), size: flashSize)
    return (flip, flash)
}

/// The part of the right edge the trailing buttons' column in the rows `minY..maxY` keeps clear of: on iPhone Duo the
/// side strip where its corner block reaches the rows (folded portrait's status corner is 170pt tall, so the view-once
/// button above a bot keyboard's panel would sit under the clock), else none, as before on every other device.
func videoMessageCameraTrailingControlInset(minY: CGFloat, maxY: CGFloat, containerHeight: CGFloat, safeInsets: UIEdgeInsets, reservedCorners: ContainerViewLayoutCorners) -> CGFloat {
    if reservedCorners == .none {
        return 0.0
    }
    return bandSideInsets(forBandFrom: minY, to: maxY, containerHeight: containerHeight, safeInsets: safeInsets, reservedCorners: reservedCorners).right
}

/// Whether a touch at `y` goes to the chat's input panel below the camera screen. The window reports the system
/// keyboard as input, so everything from `inputPanelHeight` above it down passes, as before. A bot keyboard (or another
/// input node the chat shows in the keyboard's place) is not reported: the panel stays at `inputPanelFrame`, where it
/// was when recording began, and only its rows pass, the input node below it staying covered. Without that, the
/// panel's Cancel and trash buttons above a bot keyboard never received a touch, and recording could not be left.
func videoMessageCameraPassesTouchToInputPanel(y: CGFloat, layoutHeight: CGFloat, bottomInset: CGFloat, inputPanelFrame: CGRect, hasInputNode: Bool) -> Bool {
    if y > layoutHeight - bottomInset - inputPanelFrame.height {
        return true
    }
    if hasInputNode && y >= inputPanelFrame.minY && y <= inputPanelFrame.maxY {
        return true
    }
    return false
}

/// Whether the round preview takes a touch at `point`, in the preview's coordinates (`bounds` is its square). It claims
/// its whole square, though only the inscribed circle shows, except over the chat's input panel (`overInputPanel`):
/// there the square's lower corners lie over the panel's trash and send, so only the circle is the preview's. Above a
/// tall bot keyboard the square reached into the panel's rows on every phone, and those taps opened the preview.
func videoMessageCameraPreviewClaimsTouch(point: CGPoint, bounds: CGRect, overInputPanel: Bool) -> Bool {
    if !bounds.contains(point) {
        return false
    }
    if !overInputPanel {
        return true
    }
    let radius = min(bounds.width, bounds.height) / 2.0
    let dx = point.x - bounds.midX
    let dy = point.y - bounds.midY
    return dx * dx + dy * dy <= radius * radius
}

/// The interface orientation the round preview's regular-width placement follows: the window scene's, else the
/// layout's (the window's orientation it was made for). The screen's first layout, which places the preview the
/// appear animation flies in to, comes before its view is in a window: falling back to portrait there put the circle
/// at the top of the screen, over the chat list beside the chat (iPhone Duo's unfolded landscape, iPad), until a later
/// layout moved it to its place beside the record button (#173).
func videoMessageCameraInterfaceOrientation(windowScene: UIInterfaceOrientation?, layout: UIInterfaceOrientation?) -> UIInterfaceOrientation {
    return windowScene ?? layout ?? .portrait
}
