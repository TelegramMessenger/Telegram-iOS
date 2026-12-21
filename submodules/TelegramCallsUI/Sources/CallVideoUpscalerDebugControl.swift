import Foundation
import UIKit
import Display
import ComponentFlow
import MultilineTextComponent
import AccountContext
import TelegramUIPreferences
import CallVideoFilter

/// Debug Settings ▸ "Call video debug controls": a button on the 1:1 and group call screens that bypasses the main
/// video's upscaler and brings it back, each in one frame (`CallVideoSuperResolutionDebug`), and turns it on when the
/// settings keep it off. It shows what the main video gets, refreshed four times a second. The host sets its frame.
final class CallVideoUpscalerDebugControl: UIControl {
    private let title = ComponentView<Empty>()
    private var refreshTimer: Foundation.Timer?
    private var lastTitle: String?

    /// The filter the host's call screen uses now.
    var settings: () -> CallVideoFilterSettings = { .off }
    var sharedContext: SharedAccountContext?

    override init(frame: CGRect) {
        super.init(frame: frame)

        self.backgroundColor = UIColor(white: 0.0, alpha: 0.55)
        self.layer.cornerRadius = 10.0
        self.clipsToBounds = true

        self.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.refreshTimer?.invalidate()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()

        if self.window != nil {
            if self.refreshTimer == nil {
                self.refreshTimer = Foundation.Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true, block: { [weak self] _ in
                    self?.refresh()
                })
            }
            self.refresh()
        } else {
            self.refreshTimer?.invalidate()
            self.refreshTimer = nil
        }
    }

    @objc private func pressed() {
        let debug = CallVideoSuperResolutionDebug.shared
        switch CallVideoSuperResolutionDebug.tapAction(settings: self.settings(), isBypassed: debug.isBypassed) {
        case .turnOn:
            debug.isBypassed = false
            if let sharedContext = self.sharedContext {
                let preset = CallVideoFilterPreset.superResolution
                let _ = updateExperimentalUISettingsInteractively(accountManager: sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.callVideoSharpeningOverride = preset.sharpeningOverride
                    settings.callVideoSuperResolutionOverride = preset.superResolutionOverride
                    return settings
                }).start()
            }
        case .bypass:
            debug.isBypassed = true
        case .resume:
            debug.isBypassed = false
        }
        self.refresh()
    }

    private func refresh() {
        let debug = CallVideoSuperResolutionDebug.shared
        let text = "Upscaler: " + CallVideoSuperResolutionDebug.title(settings: self.settings(), isBypassed: debug.isBypassed, status: debug.status)
        if text != self.lastTitle {
            self.lastTitle = text
            self.layoutTitle()
        }
    }

    private func layoutTitle() {
        let inset = UIEdgeInsets(top: 6.0, left: 8.0, bottom: 6.0, right: 8.0)
        let titleSize = self.title.update(
            transition: .immediate,
            component: AnyComponent(MultilineTextComponent(
                text: .plain(NSAttributedString(string: self.lastTitle ?? "", font: UIFont.monospacedSystemFont(ofSize: 11.0, weight: .medium), textColor: .white)),
                maximumNumberOfLines: 2
            )),
            environment: {},
            containerSize: CGSize(width: max(1.0, self.bounds.width - inset.left - inset.right), height: 100.0)
        )
        if let titleView = self.title.view {
            if titleView.superview == nil {
                titleView.isUserInteractionEnabled = false
                self.addSubview(titleView)
            }
            titleView.frame = CGRect(origin: CGPoint(x: inset.left, y: floor((self.bounds.height - titleSize.height) * 0.5)), size: titleSize)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        self.layoutTitle()
    }

    /// The button's height: two lines of text at most.
    static let height: CGFloat = 40.0
}
