import Foundation
import UIKit
import Display
import AsyncDisplayKit
import TelegramPresentationData
import LegacyComponents
import ComponentFlow

public final class SliderComponent: Component {
    public final class Discrete: Equatable {
        public let valueCount: Int
        public let value: Int
        public let minValue: Int?
        public let markPositions: Bool
        public let valueUpdated: (Int) -> Void
        
        public init(valueCount: Int, value: Int, minValue: Int? = nil, markPositions: Bool, valueUpdated: @escaping (Int) -> Void) {
            self.valueCount = valueCount
            self.value = value
            self.minValue = minValue
            self.markPositions = markPositions
            self.valueUpdated = valueUpdated
        }
        
        public static func ==(lhs: Discrete, rhs: Discrete) -> Bool {
            if lhs.valueCount != rhs.valueCount {
                return false
            }
            if lhs.value != rhs.value {
                return false
            }
            if lhs.minValue != rhs.minValue {
                return false
            }
            if lhs.markPositions != rhs.markPositions {
                return false
            }
            return true
        }
    }
    
    public final class Continuous: Equatable {
        public let value: CGFloat
        public let minValue: CGFloat?
        public let range: ClosedRange<CGFloat>
        public let startValue: CGFloat
        public let valueUpdated: (CGFloat) -> Void
        
        public init(
            value: CGFloat,
            minValue: CGFloat? = nil,
            range: ClosedRange<CGFloat> = 0.0 ... 1.0,
            startValue: CGFloat = 0.0,
            valueUpdated: @escaping (CGFloat) -> Void
        ) {
            self.value = value
            self.minValue = minValue
            self.range = range
            self.startValue = startValue
            self.valueUpdated = valueUpdated
        }
        
        public static func ==(lhs: Continuous, rhs: Continuous) -> Bool {
            if lhs.value != rhs.value {
                return false
            }
            if lhs.minValue != rhs.minValue {
                return false
            }
            if lhs.range != rhs.range {
                return false
            }
            if lhs.startValue != rhs.startValue {
                return false
            }
            return true
        }
    }
    
    public enum Content: Equatable {
        case discrete(Discrete)
        case continuous(Continuous)
    }
    
    public let content: Content
    public let useNative: Bool
    public let trackBackgroundColor: UIColor
    public let trackForegroundColor: UIColor
    public let minTrackForegroundColor: UIColor?
    public let knobSize: CGFloat?
    public let knobColor: UIColor?
    public let isEnabled: Bool
    public let trackHeight: CGFloat?
    public let displaysBorderOnTracking: Bool
    public let useLegacyKnob: Bool
    public let isTrackingUpdated: ((Bool) -> Void)?
    public let accessibilityLabel: String?
    public let accessibilityValue: String?
    
    public init(
        content: Content,
        useNative: Bool = false,
        trackBackgroundColor: UIColor,
        trackForegroundColor: UIColor,
        minTrackForegroundColor: UIColor? = nil,
        knobSize: CGFloat? = nil,
        knobColor: UIColor? = nil,
        isEnabled: Bool = true,
        trackHeight: CGFloat? = nil,
        displaysBorderOnTracking: Bool = false,
        useLegacyKnob: Bool = false,
        isTrackingUpdated: ((Bool) -> Void)? = nil,
        accessibilityLabel: String? = nil,
        accessibilityValue: String? = nil
    ) {
        self.content = content
        self.useNative = useNative
        self.trackBackgroundColor = trackBackgroundColor
        self.trackForegroundColor = trackForegroundColor
        self.minTrackForegroundColor = minTrackForegroundColor
        self.knobSize = knobSize
        self.knobColor = knobColor
        self.isEnabled = isEnabled
        self.trackHeight = trackHeight
        self.displaysBorderOnTracking = displaysBorderOnTracking
        self.useLegacyKnob = useLegacyKnob
        self.isTrackingUpdated = isTrackingUpdated
        self.accessibilityLabel = accessibilityLabel
        self.accessibilityValue = accessibilityValue
    }
    
    public static func ==(lhs: SliderComponent, rhs: SliderComponent) -> Bool {
        if lhs.content != rhs.content {
            return false
        }
        if lhs.trackBackgroundColor != rhs.trackBackgroundColor {
            return false
        }
        if lhs.trackForegroundColor != rhs.trackForegroundColor {
            return false
        }
        if lhs.minTrackForegroundColor != rhs.minTrackForegroundColor {
            return false
        }
        if lhs.knobSize != rhs.knobSize {
            return false
        }
        if lhs.knobColor != rhs.knobColor {
            return false
        }
        if lhs.isEnabled != rhs.isEnabled {
            return false
        }
        if lhs.trackHeight != rhs.trackHeight {
            return false
        }
        if lhs.displaysBorderOnTracking != rhs.displaysBorderOnTracking {
            return false
        }
        if lhs.useLegacyKnob != rhs.useLegacyKnob {
            return false
        }
        if lhs.accessibilityLabel != rhs.accessibilityLabel {
            return false
        }
        if lhs.accessibilityValue != rhs.accessibilityValue {
            return false
        }
        return true
    }
    
    final class SliderView: UISlider {
        /// VoiceOver: a value worded by the host (UISlider would read its percentage, ignoring an assigned value).
        var customAccessibilityValue: String?
        
        override var accessibilityValue: String? {
            get {
                return self.customAccessibilityValue ?? super.accessibilityValue
            } set(value) {
                self.customAccessibilityValue = value
            }
        }

        /// VoiceOver: whether the slider reads as dimmed. Added to UIKit's traits on each read and never stored: UIKit
        /// gives a slider its adjustable trait from its accessibility bundle, which loads when an assistive technology
        /// starts, and traits stored before then would replace it for good (a slider VoiceOver cannot adjust).
        var isAccessibilityDimmed = false

        override var accessibilityTraits: UIAccessibilityTraits {
            get {
                var traits = super.accessibilityTraits
                if self.isAccessibilityDimmed {
                    traits.insert(.notEnabled)
                } else {
                    traits.remove(.notEnabled)
                }
                return traits
            } set(value) {
                super.accessibilityTraits = value
            }
        }
    }
    
    /// VoiceOver: `TGPhotoEditorSliderView` (the iOS 15–25 path) is a plain UIControl with no accessibility of its own,
    /// so on its own it is not an element and the host's label lands nowhere. This makes it an adjustable element that
    /// reads like the native path: the host's label and value, or else the position as a percentage (as UISlider reads).
    final class LegacySliderView: TGPhotoEditorSliderView {
        var customAccessibilityValue: String?
        var accessibilityStep: ((Int) -> Void)?
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            self.isAccessibilityElement = true
            self.accessibilityTraits = .adjustable
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        override var accessibilityValue: String? {
            get {
                if let customAccessibilityValue = self.customAccessibilityValue {
                    return customAccessibilityValue
                }
                let distance = self.maximumValue - self.minimumValue
                guard distance > 0.0 else {
                    return nil
                }
                let fraction = max(0.0, min(1.0, (self.value - self.minimumValue) / distance))
                return NumberFormatter.localizedString(from: NSNumber(value: Double(fraction)), number: .percent)
            } set(value) {
                self.customAccessibilityValue = value
            }
        }
        
        override func accessibilityIncrement() {
            self.accessibilityStep?(1)
        }
        
        override func accessibilityDecrement() {
            self.accessibilityStep?(-1)
        }
    }
    
    public final class View: UIView {
        private var nativeSliderView: SliderView?
        /// The stop count the native slider's ticks were made for.
        private var nativeTickCount: Int?
        private var nativeTapGestureRecognizer: UITapGestureRecognizer?
        
        // A host that turns touches off (`isUserInteractionEnabled = false`, a disabled row) also makes the slider
        // dimmed and not adjustable for VoiceOver, as it is for touch.
        override public var isUserInteractionEnabled: Bool {
            didSet {
                if oldValue != self.isUserInteractionEnabled {
                    self.updateAccessibilityEnabled()
                }
            }
        }
        
        private func updateAccessibilityEnabled() {
            let isEnabled = self.isUserInteractionEnabled && (self.component?.isEnabled ?? true)
            if let nativeSliderView = self.nativeSliderView {
                nativeSliderView.isAccessibilityDimmed = !isEnabled
            } else if let sliderView = self.sliderView {
                // The legacy control stores its traits itself (`.adjustable`, set when it is made).
                if isEnabled {
                    sliderView.accessibilityTraits.remove(.notEnabled)
                } else {
                    sliderView.accessibilityTraits.insert(.notEnabled)
                }
            }
        }
        private let nativeTrackBackgroundView = UIView()
        private let nativeTrackForegroundView = UIView()
        private var sliderView: LegacySliderView?
        
        private var component: SliderComponent?
        private weak var state: EmptyComponentState?
        
        public var hitTestTarget: UIView? {
            return self.sliderView
        }
        
        override public init(frame: CGRect) {
            super.init(frame: frame)
        }
        
        required public init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private static let legacyKnobImage: UIImage = generateImage(CGSize(width: 21.0, height: 21.0), rotatedContext: { _, context in
            context.setShadow(offset: CGSize(width: 0.0, height: 0.5), blur: 1.5, color: UIColor(white: 0.0, alpha: 0.5).cgColor)
            context.setFillColor(UIColor.white.cgColor)
            context.fillEllipse(in: CGRect(x: 2.0, y: 2.0, width: 17.0, height: 17.0))
        })!
                
        public func cancelGestures() {
            if let sliderView = self.sliderView, let gestureRecognizers = sliderView.gestureRecognizers {
                for gestureRecognizer in gestureRecognizers {
                    if gestureRecognizer.isEnabled {
                        gestureRecognizer.isEnabled = false
                        gestureRecognizer.isEnabled = true
                    }
                }
            }
        }
        
        func update(component: SliderComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.component = component
            self.state = state
            
            let size = CGSize(width: availableSize.width, height: 44.0)
            
            if #available(iOS 26.0, *), component.useNative {
                if let sliderView = self.sliderView {
                    self.sliderView = nil
                    sliderView.removeFromSuperview()
                }

                // UIKit draws a native slider's ticks once: a new track configuration changes where it snaps, not the
                // ticks it shows (iOS 26). A stop count that changes under a kept view (Auto-Download's data usage gains
                // its Custom stop) therefore takes a new slider; the same count keeps it, so a drag survives updates.
                if let current = self.nativeSliderView, case let .discrete(discrete) = component.content, self.nativeTickCount != discrete.valueCount {
                    self.nativeSliderView = nil
                    self.nativeTickCount = nil
                    current.removeFromSuperview()
                }

                let sliderView: SliderView
                if let current = self.nativeSliderView {
                    sliderView = current
                } else {
                    sliderView = SliderView()
                    #if targetEnvironment(macCatalyst)
                    // Telegram customizes the track colors, which UISlider only supports in the pad style.
                    sliderView.preferredBehavioralStyle = .pad
                    #endif
                    sliderView.disablesInteractiveTransitionGestureRecognizer = true
                    sliderView.addTarget(self, action: #selector(self.sliderValueChanged), for: .valueChanged)
                    sliderView.layer.allowsGroupOpacity = true

                    let tapGestureRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.nativeSliderTapped(_:)))
                    sliderView.addGestureRecognizer(tapGestureRecognizer)
                    self.nativeTapGestureRecognizer = tapGestureRecognizer

                    self.addSubview(self.nativeTrackBackgroundView)
                    self.addSubview(self.nativeTrackForegroundView)
                    self.addSubview(sliderView)
                    self.nativeSliderView = sliderView
                    
                    switch component.content {
                    case let .continuous(continuous):
                        sliderView.minimumValue = Float(continuous.minValue ?? continuous.range.lowerBound)
                        sliderView.maximumValue = Float(continuous.range.upperBound)
                    case let .discrete(discrete):
                        sliderView.minimumValue = 0.0
                        sliderView.maximumValue = Float(discrete.valueCount - 1)
                        sliderView.trackConfiguration = .init(numberOfTicks: discrete.valueCount)
                        self.nativeTickCount = discrete.valueCount
                    }
                    // In place at once: a slider made during an animated update does not grow from nothing.
                    sliderView.frame = CGRect(origin: CGPoint(), size: CGSize(width: availableSize.width, height: 44.0))
                }
                switch component.content {
                case let .continuous(continuous):
                    sliderView.minimumValue = Float(continuous.minValue ?? continuous.range.lowerBound)
                    sliderView.maximumValue = Float(continuous.range.upperBound)
                    sliderView.value = Float(continuous.value)
                case let .discrete(discrete):
                    sliderView.minimumValue = 0.0
                    sliderView.maximumValue = Float(discrete.valueCount - 1)
                    sliderView.value = Float(discrete.value)
                }
                if case let .discrete(discrete) = component.content {
                    self.nativeTapGestureRecognizer?.isEnabled = discrete.valueCount > 1
                } else {
                    self.nativeTapGestureRecognizer?.isEnabled = false
                }

                let useCenteredNativeTrack: Bool
                if case let .continuous(continuous) = component.content, continuous.range.lowerBound < continuous.startValue && continuous.startValue < continuous.range.upperBound {
                    useCenteredNativeTrack = true
                } else {
                    useCenteredNativeTrack = false
                }

                if useCenteredNativeTrack {
                    sliderView.minimumTrackTintColor = UIColor.clear
                    sliderView.maximumTrackTintColor = UIColor.clear

                    let trackHeight = component.trackHeight ?? 4.0
                    let trackFrame = CGRect(origin: CGPoint(x: 0.0, y: floorToScreenPixels((size.height - trackHeight) * 0.5)), size: CGSize(width: availableSize.width, height: trackHeight))
                    self.nativeTrackBackgroundView.backgroundColor = component.trackBackgroundColor
                    self.nativeTrackBackgroundView.layer.cornerRadius = trackHeight * 0.5
                    self.nativeTrackBackgroundView.alpha = component.isEnabled ? 1.0 : 0.3
                    transition.setFrame(view: self.nativeTrackBackgroundView, frame: trackFrame)

                    if case let .continuous(continuous) = component.content {
                        let rangeDistance = max(continuous.range.upperBound - continuous.range.lowerBound, CGFloat.ulpOfOne)
                        let startPosition = min(max((continuous.startValue - continuous.range.lowerBound) / rangeDistance, 0.0), 1.0) * trackFrame.width
                        let valuePosition = min(max((continuous.value - continuous.range.lowerBound) / rangeDistance, 0.0), 1.0) * trackFrame.width
                        let foregroundFrame = CGRect(
                            origin: CGPoint(x: trackFrame.minX + min(startPosition, valuePosition), y: trackFrame.minY),
                            size: CGSize(width: abs(valuePosition - startPosition), height: trackFrame.height)
                        )
                        self.nativeTrackForegroundView.backgroundColor = component.trackForegroundColor
                        self.nativeTrackForegroundView.layer.cornerRadius = trackHeight * 0.5
                        self.nativeTrackForegroundView.alpha = component.isEnabled ? 1.0 : 0.3
                        transition.setFrame(view: self.nativeTrackForegroundView, frame: foregroundFrame)
                    }
                } else {
                    sliderView.minimumTrackTintColor = component.trackForegroundColor
                    sliderView.maximumTrackTintColor = component.trackBackgroundColor
                    self.nativeTrackBackgroundView.frame = CGRect()
                    self.nativeTrackForegroundView.frame = CGRect()
                }
                sliderView.isEnabled = component.isEnabled
                sliderView.alpha = component.isEnabled ? 1.0 : 0.3
                
                transition.setFrame(view: sliderView, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: availableSize.width, height: 44.0)))
            } else {
                self.nativeTrackBackgroundView.frame = CGRect()
                self.nativeTrackForegroundView.frame = CGRect()
                if let nativeSliderView = self.nativeSliderView {
                    self.nativeSliderView = nil
                    self.nativeTickCount = nil
                    nativeSliderView.removeFromSuperview()
                }

                var internalIsTrackingUpdated: ((Bool) -> Void)?
                if let isTrackingUpdated = component.isTrackingUpdated {
                    internalIsTrackingUpdated = { [weak self] isTracking in
                        if let self {
                            if component.displaysBorderOnTracking {
                                if isTracking {
                                    self.sliderView?.bordered = true
                                } else {
                                    DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + 0.1, execute: { [weak self] in
                                        self?.sliderView?.bordered = false
                                    })
                                }
                            }
                        }
                        isTrackingUpdated(isTracking)
                    }
                }
                
                let sliderView: LegacySliderView
                if let current = self.sliderView {
                    sliderView = current
                } else {
                    sliderView = LegacySliderView(frame: CGRect())
                    sliderView.accessibilityStep = { [weak self] direction in
                        self?.legacyAccessibilityStep(direction)
                    }
                    sliderView.enablePanHandling = true
                    sliderView.dotSize = 5.0
                    sliderView.disablesInteractiveTransitionGestureRecognizer = true
                    
                    switch component.content {
                    case let .discrete(discrete):
                        sliderView.positionsCount = discrete.valueCount
                        sliderView.useLinesForPositions = true
                        sliderView.markPositions = discrete.markPositions
                    case .continuous:
                        break
                    }
                    
                    sliderView.backgroundColor = nil
                    sliderView.isOpaque = false
                    
                    sliderView.frame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: size)
                    sliderView.hitTestEdgeInsets = UIEdgeInsets(top: -sliderView.frame.minX, left: 0.0, bottom: 0.0, right: -sliderView.frame.minX)
                    
                    
                    sliderView.disablesInteractiveTransitionGestureRecognizer = true
                    sliderView.addTarget(self, action: #selector(self.sliderValueChanged), for: .valueChanged)
                    sliderView.layer.allowsGroupOpacity = true
                    self.sliderView = sliderView
                    self.addSubview(sliderView)
                }
                if let trackHeight = component.trackHeight {
                    sliderView.lineSize = trackHeight
                } else if let knobSize = component.knobSize {
                    sliderView.lineSize = knobSize + 4.0
                } else {
                    sliderView.lineSize = 4.0
                }
                sliderView.trackCornerRadius = sliderView.lineSize * 0.5
                sliderView.backColor = component.trackBackgroundColor
                sliderView.startColor = component.useLegacyKnob ? UIColor(rgb: 0xffffff) : component.trackBackgroundColor
                sliderView.trackColor = component.trackForegroundColor
                sliderView.isUserInteractionEnabled = component.isEnabled
                sliderView.alpha = component.isEnabled ? (component.useLegacyKnob ? 1.3 : 1.0) : 0.3
                if let knobSize = component.knobSize {
                    sliderView.knobImage = generateImage(CGSize(width: 40.0, height: 40.0), rotatedContext: { size, context in
                        context.clear(CGRect(origin: CGPoint(), size: size))
                        context.setShadow(offset: CGSize(width: 0.0, height: -3.0), blur: 12.0, color: UIColor(white: 0.0, alpha: 0.25).cgColor)
                        if let knobColor = component.knobColor {
                            context.setFillColor(knobColor.cgColor)
                        } else {
                            context.setFillColor(UIColor.white.cgColor)
                        }
                        context.fillEllipse(in: CGRect(origin: CGPoint(x: floor((size.width - knobSize) * 0.5), y: floor((size.width - knobSize) * 0.5)), size: CGSize(width: knobSize, height: knobSize)))
                    })
                } else if component.useLegacyKnob {
                    sliderView.knobImage = View.legacyKnobImage
                } else {
                    sliderView.knobImage = generateImage(CGSize(width: 40.0, height: 40.0), rotatedContext: { size, context in
                        context.clear(CGRect(origin: CGPoint(), size: size))
                        context.setShadow(offset: CGSize(width: 0.0, height: -3.0), blur: 12.0, color: UIColor(white: 0.0, alpha: 0.25).cgColor)
                        context.setFillColor(UIColor.white.cgColor)
                        context.fillEllipse(in: CGRect(origin: CGPoint(x: 6.0, y: 6.0), size: CGSize(width: 28.0, height: 28.0)))
                    })
                }
                sliderView.lowerBoundTrackColor = component.minTrackForegroundColor
                switch component.content {
                case let .discrete(discrete):
                    sliderView.minimumValue = 0.0
                    sliderView.maximumValue = CGFloat(discrete.valueCount - 1)
                    sliderView.startValue = 0.0
                    sliderView.positionsCount = discrete.valueCount
                    sliderView.useLinesForPositions = true
                    sliderView.markPositions = discrete.markPositions
                    if let minValue = discrete.minValue {
                        sliderView.lowerBoundValue = CGFloat(minValue)
                    } else {
                        sliderView.lowerBoundValue = 0.0
                    }
                    sliderView.value = CGFloat(discrete.value)
                case let .continuous(continuous):
                    sliderView.minimumValue = continuous.range.lowerBound
                    sliderView.maximumValue = continuous.range.upperBound
                    sliderView.startValue = continuous.startValue
                    sliderView.positionsCount = 0
                    if let minValue = continuous.minValue {
                        sliderView.lowerBoundValue = minValue
                    } else {
                        sliderView.lowerBoundValue = 0.0
                    }
                    sliderView.value = continuous.value
                }
                sliderView.interactionBegan = {
                    internalIsTrackingUpdated?(true)
                }
                sliderView.interactionEnded = {
                    internalIsTrackingUpdated?(false)
                }
                
                transition.setFrame(view: sliderView, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: availableSize.width, height: 44.0)))
                sliderView.hitTestEdgeInsets = UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 0.0)
            }
            
            // VoiceOver: the host names the slider and may word its value (the position as the screen describes it).
            if let slider: UIView = (self.nativeSliderView as UIView?) ?? (self.sliderView as UIView?) {
                if let accessibilityLabel = component.accessibilityLabel {
                    slider.accessibilityLabel = accessibilityLabel
                }
            }
            // Assigned even when nil, so a value the host stops wording falls back to the percentage.
            self.nativeSliderView?.customAccessibilityValue = component.accessibilityValue
            self.sliderView?.customAccessibilityValue = component.accessibilityValue
            self.updateAccessibilityEnabled()

            return size
        }
        
        /// VoiceOver increment/decrement on the legacy slider: one position for a discrete slider, a tenth of the range
        /// (as UISlider steps) for a continuous one, reported through the same callbacks a short drag makes.
        private func legacyAccessibilityStep(_ direction: Int) {
            guard let component = self.component, component.isEnabled, self.isUserInteractionEnabled, let sliderView = self.sliderView else {
                return
            }
            let newValue: CGFloat
            switch component.content {
            case let .discrete(discrete):
                let lowerBound = max(0, discrete.minValue ?? 0)
                let current = Int(sliderView.value.rounded())
                newValue = CGFloat(max(lowerBound, min(discrete.valueCount - 1, current + direction)))
            case let .continuous(continuous):
                let lowerBound = max(continuous.range.lowerBound, continuous.minValue ?? continuous.range.lowerBound)
                let step = (continuous.range.upperBound - continuous.range.lowerBound) / 10.0
                newValue = max(lowerBound, min(continuous.range.upperBound, sliderView.value + step * CGFloat(direction)))
            }
            if newValue == sliderView.value {
                return
            }
            component.isTrackingUpdated?(true)
            sliderView.setValue(newValue, animated: false)
            self.sliderValueChanged()
            component.isTrackingUpdated?(false)
        }
        
        @objc private func sliderValueChanged() {
            guard let component = self.component else {
                return
            }
            let floatValue: CGFloat
            if let sliderView = self.sliderView {
                floatValue = sliderView.value
            } else if let nativeSliderView = self.nativeSliderView {
                floatValue = CGFloat(nativeSliderView.value)
            } else {
                return
            }
            switch component.content {
            case let .discrete(discrete):
                discrete.valueUpdated(Int(floatValue))
            case let .continuous(continuous):
                continuous.valueUpdated(floatValue)
            }
        }

        @objc private func nativeSliderTapped(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, let component = self.component, component.isEnabled, case let .discrete(discrete) = component.content, discrete.valueCount > 1, let sliderView = self.nativeSliderView else {
                return
            }
            let bounds = sliderView.bounds
            let trackRect = sliderView.trackRect(forBounds: bounds)
            let minX = sliderView.thumbRect(forBounds: bounds, trackRect: trackRect, value: sliderView.minimumValue).midX
            let maxX = sliderView.thumbRect(forBounds: bounds, trackRect: trackRect, value: sliderView.maximumValue).midX
            guard maxX != minX else {
                return
            }
            let fraction = max(0.0, min(1.0, (recognizer.location(in: sliderView).x - minX) / (maxX - minX)))
            var index = Int((fraction * CGFloat(discrete.valueCount - 1)).rounded())
            if let minValue = discrete.minValue {
                index = max(index, minValue)
            }
            guard index != discrete.value else {
                return
            }
            sliderView.setValue(Float(index), animated: true)
            discrete.valueUpdated(index)
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }
    
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
