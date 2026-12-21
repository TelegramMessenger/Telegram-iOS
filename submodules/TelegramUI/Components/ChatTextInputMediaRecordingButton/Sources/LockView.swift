import UIKit
import LegacyComponents
import AppBundle
import Lottie
import TelegramPresentationData

final class LockView: UIButton, TGModernConversationInputMicButtonLock {
    private let useDarkTheme: Bool
    private let pause: Bool
    private var theme: PresentationTheme
    private var lockness: CGFloat = 0.0
    
    private var animationViews: (idle: AnimationView, locking: AnimationView)?
    
    /// Another screen draws the recording and this one is hidden (the dual round video's): its animations are neither
    /// made nor played. Lottie draws them on the main thread, hidden or not, which took half of all that thread did
    /// while an iPhone XS recorded.
    var isSuspended: Bool {
        didSet {
            guard self.isSuspended != oldValue else {
                return
            }
            if self.isSuspended {
                self.animationViews?.idle.stop()
            } else {
                self.updateLockness(self.lockness)
            }
        }
    }
    
    init(frame: CGRect, theme: PresentationTheme, useDarkTheme: Bool = false, pause: Bool = false, strings: PresentationStrings, isSuspended: Bool = false) {
        self.useDarkTheme = useDarkTheme
        self.pause = pause
        self.theme = theme
        self.isSuspended = isSuspended
        
        super.init(frame: frame)
        
        accessibilityLabel = strings.VoiceOver_Recording_StopAndPreview
        
        updateLockness(0)
    }
    
    private func loadAnimationViews() -> (idle: AnimationView, locking: AnimationView) {
        if let animationViews = self.animationViews {
            return animationViews
        }
        
        let idleView: AnimationView
        if let url = getAppBundle().url(forResource: "LockWait", withExtension: "json"), let animation = Animation.filepath(url.path) {
            let view = AnimationView(animation: animation, configuration: LottieConfiguration(renderingEngine: .mainThread, decodingStrategy: .codable))
            view.loopMode = .autoReverse
            view.backgroundColor = .clear
            view.isOpaque = false
            idleView = view
        } else {
            idleView = AnimationView()
        }
        
        let lockingView: AnimationView
        if let url = getAppBundle().url(forResource: self.pause ? "LockPause" : "Lock", withExtension: "json"), let animation = Animation.filepath(url.path) {
            let view = AnimationView(animation: animation, configuration: LottieConfiguration(renderingEngine: .mainThread, decodingStrategy: .codable))
            view.backgroundColor = .clear
            view.isOpaque = false
            lockingView = view
        } else {
            lockingView = AnimationView()
        }
        
        addSubview(idleView)
        idleView.frame = bounds
        
        addSubview(lockingView)
        lockingView.frame = bounds
        
        let animationViews = (idle: idleView, locking: lockingView)
        self.animationViews = animationViews
        updateTheme(self.theme)
        return animationViews
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func updateLockness(_ lockness: CGFloat) {
        self.lockness = lockness
        guard !self.isSuspended else {
            return
        }
        let (idleView, lockingView) = self.loadAnimationViews()
        idleView.isHidden = lockness > 0
        if lockness > 0 && idleView.isAnimationPlaying {
            idleView.stop()
        } else if lockness == 0 && !idleView.isAnimationPlaying {
            idleView.play()
        }
        lockingView.isHidden = !idleView.isHidden
        
        lockingView.currentProgress = lockness
    }
    
    /// Plays the idle animation from its start, so another target that starts its own now moves in time with it.
    func restartIdleAnimation() {
        guard !self.isSuspended, let idleView = self.animationViews?.idle, !idleView.isHidden else {
            return
        }
        idleView.currentProgress = 0.0
        idleView.play()
    }

    func updateTheme(_ theme: PresentationTheme) {
        self.theme = theme
        guard let (idleView, lockingView) = self.animationViews else {
            return
        }
        for keypath in idleView.allKeypaths(predicate: { $0.keys.last == "Color" }) {
            idleView.setValueProvider(ColorValueProvider(theme.chat.inputPanel.panelControlColor.lottieColorValue), keypath: AnimationKeypath(keypath: keypath))
        }
        
        for keypath in lockingView.allKeypaths(predicate: { $0.keys.last == "Color" }) {
            lockingView.setValueProvider(ColorValueProvider(theme.chat.inputPanel.panelControlColor.lottieColorValue), keypath: AnimationKeypath(keypath: keypath))
        }
//        
//        [
//            "Path.Path.Обводка 1": theme.chat.inputPanel.panelControlAccentColor,
//            "Path.Path.Заливка 1": theme.chat.inputPanel.panelBackgroundColor.withAlphaComponent(1.0),
//            "Rectangle.Rectangle.Обводка 1": theme.chat.inputPanel.panelControlAccentColor,
//            "Rectangle.Заливка 1": theme.chat.inputPanel.panelControlAccentColor,
//            "Path 4.Path 4.Обводка 1": theme.chat.inputPanel.panelControlAccentColor
//        ].forEach { key, value in
//            lockingView.setValueProvider(ColorValueProvider(value.lottieColorValue), keypath: AnimationKeypath(keypath: "\(key).Color"))
//        }
    }
    
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let superTest = super.hitTest(point, with: event)
        if let lockingView = self.animationViews?.locking, superTest === lockingView {
            return self
        }
        return superTest
    }
}
