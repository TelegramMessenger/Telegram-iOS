import Foundation
import UIKit
import TelegramVoip

/// Debug Settings ▸ "Call video debug controls": a translucent panel on the 1:1 call screen with the camera sender's
/// codec, bitrate and resolution overrides and the engine's latest "video stats" line. A tap opens the controls
/// (`CallControllerNodeV2.presentVideoDebugControls`).
final class CallVideoDebugOverlayView: UIControl {
    private let label = UILabel()

    var action: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)

        self.backgroundColor = UIColor(white: 0.0, alpha: 0.55)
        self.layer.cornerRadius = 10.0
        self.clipsToBounds = true

        self.label.numberOfLines = 0
        self.label.font = UIFont.monospacedSystemFont(ofSize: 10.0, weight: .regular)
        self.label.textColor = .white
        self.label.isUserInteractionEnabled = false
        self.addSubview(self.label)

        self.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func pressed() {
        self.action?()
    }

    /// The panel's first line: the send overrides in force.
    static func headline(overrides: OngoingCallVideoSendOverrides) -> String {
        let bitrate = overrides.maxBitrateKbps > 0 ? "\(overrides.maxBitrateKbps) kbps" : "default"
        let size = overrides.maxResolution > 0 ? "≤\(overrides.maxResolution)p" : "camera"
        return "Video debug (tap): codec \(overrides.codec ?? "auto"), max \(bitrate), size \(size)"
    }

    func update(overrides: OngoingCallVideoSendOverrides, statsLine: String?) {
        var lines: [String] = []
        lines.append(CallVideoDebugOverlayView.headline(overrides: overrides))
        if let statsLine, !statsLine.isEmpty {
            // "send …; receive …; process CPU N%": a line per part.
            lines.append(contentsOf: statsLine.components(separatedBy: "; "))
        } else {
            lines.append("no video stats yet (call versions 10.0.0 and 11.0.0 only)")
        }
        self.label.text = lines.joined(separator: "\n")
    }

    /// The panel's height for a width, laying the label out inside it.
    func layout(width: CGFloat) -> CGFloat {
        let inset = UIEdgeInsets(top: 6.0, left: 8.0, bottom: 6.0, right: 8.0)
        let labelSize = self.label.sizeThatFits(CGSize(width: width - inset.left - inset.right, height: .greatestFiniteMagnitude))
        self.label.frame = CGRect(x: inset.left, y: inset.top, width: width - inset.left - inset.right, height: ceil(labelSize.height))
        return ceil(labelSize.height) + inset.top + inset.bottom
    }
}
