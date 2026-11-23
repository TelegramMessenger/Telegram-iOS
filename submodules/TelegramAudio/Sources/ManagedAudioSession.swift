import Foundation
import UIKit
import SwiftSignalKit
import AVFoundation

private var managedAudioSessionLogger: (String) -> Void = { _ in }

public func setManagedAudioSessionLogger(_ f: @escaping (String) -> Void) {
    managedAudioSessionLogger = f
}

func managedAudioSessionLog(_ what: @autoclosure () -> String) {
    managedAudioSessionLogger(what())
}

private func describeAudioPort(_ port: AVAudioSessionPortDescription) -> String {
    return "\(port.portName) [\(port.portType.rawValue)]"
}

/// Everything needed to tell "the app pinned this input" apart from "the system chose this input".
func audioInputStateDescription() -> String {
    let session = AVAudioSession.sharedInstance()
    let preferred = session.preferredInput.map(describeAudioPort) ?? "<none>"
    let current = session.currentRoute.inputs.map(describeAudioPort).joined(separator: ", ")
    let available = (session.availableInputs ?? []).map(describeAudioPort).joined(separator: ", ")
    return "preferredInput=\(preferred) route.inputs=[\(current)] available=[\(available)]"
}

/// The output side of the session: whether a call is still in voiceChat, where its sound goes and the hardware
/// volume (bug #205: a group call too loud on wired headphones at the lowest hardware volume).
public func audioSessionOutputStateDescription(category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions, outputs: [AudioSessionRoutePort], outputVolume: Float) -> String {
    let outputsDescription = outputs.map({ "\($0.name) [\($0.portType.rawValue)]" }).joined(separator: ", ")
    return "category=\(category.rawValue) mode=\(mode.rawValue) options=\(options.rawValue) route.outputs=[\(outputsDescription)] outputVolume=\(String(format: "%.3f", outputVolume))"
}

func audioOutputStateDescription() -> String {
    let session = AVAudioSession.sharedInstance()
    return audioSessionOutputStateDescription(category: session.category, mode: session.mode, options: session.categoryOptions, outputs: session.currentRoute.outputs.map(AudioSessionRoutePort.init), outputVolume: session.outputVolume)
}

public func audioSessionRouteChangeReasonDescription(_ reason: AVAudioSession.RouteChangeReason) -> String {
    switch reason {
    case .unknown:
        return "unknown"
    case .newDeviceAvailable:
        return "newDeviceAvailable"
    case .oldDeviceUnavailable:
        return "oldDeviceUnavailable"
    case .categoryChange:
        return "categoryChange"
    case .override:
        return "override"
    case .wakeFromSleep:
        return "wakeFromSleep"
    case .noSuitableRouteForCategory:
        return "noSuitableRouteForCategory"
    case .routeConfigurationChange:
        return "routeConfigurationChange"
    @unknown default:
        return "\(reason.rawValue)"
    }
}


public enum ManagedAudioSessionType: Equatable {
    case ambient
    case play(mixWithOthers: Bool)
    case playWithPossiblePortOverride
    case record(speaker: Bool, video: Bool, withOthers: Bool)
    case voiceCall
    case videoCall
    
    var isPlay: Bool {
        switch self {
        case .play, .ambient, .playWithPossiblePortOverride:
            return true
        default:
            return false
        }
    }
    
    var isRecord: Bool {
        switch self {
        case .record:
            return true
        default:
            return false
        }
    }
    
    /// The session a voice-message recording asks for.
    ///
    /// `pauseMusicOnRecording` is the Data & Storage "Pause Music While Recording" toggle. When it is
    /// off the session mixes with other apps' audio instead of interrupting it, the same mapping the
    /// round-video recorder (`VideoMessageCameraScreen`) and the legacy camera bridge
    /// (`TelegramInitializeLegacyComponents`) apply; the story camera and media editor always mix
    /// (bugs.telegram.org/c/24902).
    public static func voiceMessageRecording(beginWithTone: Bool, pauseMusicOnRecording: Bool) -> ManagedAudioSessionType {
        return .record(speaker: beginWithTone, video: false, withOthers: !pauseMusicOnRecording)
    }
}

private func nativeCategoryForType(_ type: ManagedAudioSessionType, headphones: Bool, outputMode: AudioSessionOutputMode) -> AVAudioSession.Category {
    switch type {
    case .ambient:
        return .ambient
    case .play:
        return .playback
    case .record, .voiceCall, .videoCall:
        return .playAndRecord
    case .playWithPossiblePortOverride:
        if headphones {
            return .playback
        } else {
            switch outputMode {
            case .custom(.speaker), .system:
                return .playAndRecord
            default:
                return .playback
            }
        }
    }
}

public enum AudioSessionPortType {
    case generic
    case bluetooth
    case wired
}

public struct AudioSessionPort: Equatable {
    fileprivate let uid: String
    public let name: String
    public let type: AudioSessionPortType
}

public enum AudioSessionOutput: Equatable {
    case builtin
    case speaker
    case headphones
    case port(AudioSessionPort)
}

private let bluetoothPortTypes = Set<AVAudioSession.Port>([.bluetoothA2DP, .bluetoothLE, .bluetoothHFP])

private extension AudioSessionOutput {
    init(description: AudioSessionRoutePort) {
        var type: AudioSessionPortType = .generic
        if bluetoothPortTypes.contains(description.portType) {
            type = .bluetooth
        } else if description.uid == "Wired Headphones" || description.uid == "Wired Microphone" {
            type = .wired
        }

        self = .port(AudioSessionPort(uid: description.uid, name: description.name, type: type))
    }
}

/// The fields of an `AVAudioSessionPortDescription` that route classification reads. The system
/// type cannot be constructed, so this is what tests describe a route with.
public struct AudioSessionRoutePort: Equatable {
    public let portType: AVAudioSession.Port
    public let uid: String
    public let name: String

    public init(portType: AVAudioSession.Port, uid: String, name: String) {
        self.portType = portType
        self.uid = uid
        self.name = name
    }

    init(_ description: AVAudioSessionPortDescription) {
        self.init(portType: description.portType, uid: description.uid, name: description.portName)
    }
}

/// A snapshot of `AVAudioSession`'s route: `currentRoute.outputs`, `currentRoute.inputs` and `availableInputs`.
public struct AudioSessionRoute: Equatable {
    public let outputs: [AudioSessionRoutePort]
    public let inputs: [AudioSessionRoutePort]
    public let availableInputs: [AudioSessionRoutePort]?

    public init(outputs: [AudioSessionRoutePort], inputs: [AudioSessionRoutePort], availableInputs: [AudioSessionRoutePort]?) {
        self.outputs = outputs
        self.inputs = inputs
        self.availableInputs = availableInputs
    }

    init(_ session: AVAudioSession) {
        self.init(
            outputs: session.currentRoute.outputs.map(AudioSessionRoutePort.init),
            inputs: session.currentRoute.inputs.map(AudioSessionRoutePort.init),
            availableInputs: session.availableInputs?.map(AudioSessionRoutePort.init)
        )
    }
}

/// The outputs a call offers in its audio menu, and the one it shows as current, for `route`.
/// `hasLoudspeaker` is whether the device has a receiver besides its speaker (an iPhone). A device without one (an iPad)
/// offers its speaker as `.speaker`, not `.builtin`: it has no other built-in route, `.builtin` only resets the output
/// override (which leaves the sound in wired headphones), and `.speaker` is what its route reports as current, so a
/// two-item toggle can always go back.
public func audioSessionOutputs(route: AudioSessionRoute, hasLoudspeaker: Bool) -> (available: [AudioSessionOutput], current: AudioSessionOutput) {
    var availableOutputs: [AudioSessionOutput] = []
    var activeOutput: AudioSessionOutput = .builtin

    if let availableInputs = route.availableInputs {
        var hasHeadphones = false
        var hasBluetoothHeadphones = false

        var headphonesAreActive = false
        loop: for currentOutput in route.outputs {
            switch currentOutput.portType {
            case .headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE:
                headphonesAreActive = true
                hasHeadphones = true
                hasBluetoothHeadphones = [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains(currentOutput.portType)
                activeOutput = .headphones
                break loop
            default:
                break
            }
        }

        // While the sound is in wired headphones but the built-in microphone is in use (`.builtin` applied on a
        // device without a receiver, as at a call's start), the headset's microphone stays an item of its own, as
        // before: it is the way back to it.
        let keepsWiredHeadsetInputSeparate = headphonesAreActive && route.inputs.contains(where: { $0.portType == .builtInMic })

        for input in availableInputs {
            var isActive = false
            for currentInput in route.inputs {
                if currentInput.uid == input.uid {
                    isActive = true
                }
            }

            if input.portType == .builtInMic {
                if isActive && !headphonesAreActive {
                    activeOutput = .builtin
                    inner: for currentOutput in route.outputs {
                        if currentOutput.portType == .builtInSpeaker {
                            activeOutput = .speaker
                            break inner
                        }
                    }
                }
                continue
            }
            if !keepsWiredHeadsetInputSeparate && isWiredHeadsetInput(input, route: route) {
                // The microphone of the wired headset is the "Headphones" route, not an output of its own.
                if isActive {
                    activeOutput = .headphones
                }
                hasHeadphones = true
                continue
            }
            let output = AudioSessionOutput(description: input)
            availableOutputs.append(output)
            if isActive {
                activeOutput = output
            }
        }

        if hasLoudspeaker {
            availableOutputs.insert(.speaker, at: 0)
        }

        if hasHeadphones && !hasBluetoothHeadphones {
            availableOutputs.insert(.headphones, at: 0)
        }
        availableOutputs.insert(hasLoudspeaker ? .builtin : .speaker, at: 0)
    }
    
    return (availableOutputs, activeOutput)
}

/// The microphone of a wired headset: a headset microphone, or a USB audio input while wired
/// headphones are the output (USB-C EarPods; a separate USB microphone next to wired headphones is taken
/// for one too). A USB input without them is a microphone of its own.
///
/// Not while a Bluetooth device is the output: an A2DP-only device reads as "Headphones" too, so the
/// wired headset is then offered, and selected, by its microphone port, as before.
private func isWiredHeadsetInput(_ input: AudioSessionRoutePort, route: AudioSessionRoute) -> Bool {
    if route.outputs.contains(where: { bluetoothPortTypes.contains($0.portType) }) {
        return false
    }
    switch input.portType {
    case .headsetMic:
        return true
    case .usbAudio:
        return route.outputs.contains(where: { $0.portType == .headphones })
    default:
        return false
    }
}

/// The input to prefer when the user picks "Headphones": the wired headset's microphone, which takes
/// the call's output to the headset as well. Nil when no wired headset microphone is available.
public func audioSessionWiredHeadsetInput(route: AudioSessionRoute) -> AudioSessionRoutePort? {
    return route.availableInputs?.first(where: { isWiredHeadsetInput($0, route: route) })
}

public enum AudioSessionOutputMode: Equatable {
    case system
    case speakerIfNoHeadphones
    case custom(AudioSessionOutput)
    
    public static func ==(lhs: AudioSessionOutputMode, rhs: AudioSessionOutputMode) -> Bool {
        switch lhs {
            case .system:
                if case .system = rhs {
                    return true
                } else {
                    return false
                }
            case .speakerIfNoHeadphones:
                if case .speakerIfNoHeadphones = rhs {
                    return true
                } else {
                    return false
                }
            case let .custom(output):
                if case .custom(output) = rhs {
                    return true
                } else {
                    return false
                }
        }
    }
}

private final class HolderRecord {
    let id: Int32
    var audioSessionType: ManagedAudioSessionType
    let control: ManagedAudioSessionControl
    let activate: (ManagedAudioSessionControl) -> Void
    let deactivate: (Bool) -> Signal<Void, NoError>
    let headsetConnectionStatusChanged: (Bool) -> Void
    let availableOutputsChanged: ([AudioSessionOutput], AudioSessionOutput?) -> Void
    let once: Bool
    var outputMode: AudioSessionOutputMode
    var active: Bool = false
    var deactivatingDisposable: Disposable? = nil
    
    init(id: Int32, audioSessionType: ManagedAudioSessionType, control: ManagedAudioSessionControl, activate: @escaping (ManagedAudioSessionControl) -> Void, deactivate: @escaping (Bool) -> Signal<Void, NoError>, headsetConnectionStatusChanged: @escaping (Bool) -> Void, availableOutputsChanged: @escaping ([AudioSessionOutput], AudioSessionOutput?) -> Void, once: Bool, outputMode: AudioSessionOutputMode) {
        self.id = id
        self.audioSessionType = audioSessionType
        self.control = control
        self.activate = activate
        self.deactivate = deactivate
        self.headsetConnectionStatusChanged = headsetConnectionStatusChanged
        self.availableOutputsChanged = availableOutputsChanged
        self.once = once
        self.outputMode = outputMode
    }
}

private final class ManagedAudioSessionControlActivate {
    let f: (AudioSessionActivationState) -> Void
    
    init(_ f: @escaping (AudioSessionActivationState) -> Void) {
        self.f = f
    }
}

/// What the session found once it activated: `isHeadsetConnected` is read after the holder's
/// category has been applied, so it reflects the route the call will actually use.
public struct AudioSessionActivationState {
    public let isHeadsetConnected: Bool
    
    /// Public so another `ManagedAudioSession` implementation can complete an activation.
    public init(isHeadsetConnected: Bool) {
        self.isHeadsetConnected = isHeadsetConnected
    }
}

public class ManagedAudioSessionControl {
    private let setupImpl: (Bool) -> Void
    private let activateImpl: (ManagedAudioSessionControlActivate) -> Void
    private let setupAndActivateImpl: (Bool, ManagedAudioSessionControlActivate) -> Void
    private let setOutputModeImpl: (AudioSessionOutputMode) -> Void
    private let setTypeImpl: (ManagedAudioSessionType, @escaping () -> Void) -> Void
    
    fileprivate init(setupImpl: @escaping (Bool) -> Void, activateImpl: @escaping (ManagedAudioSessionControlActivate) -> Void, setOutputModeImpl: @escaping (AudioSessionOutputMode) -> Void, setupAndActivateImpl: @escaping (Bool, ManagedAudioSessionControlActivate) -> Void, setTypeImpl: @escaping (ManagedAudioSessionType, @escaping () -> Void) -> Void) {
        self.setupImpl = setupImpl
        self.activateImpl = activateImpl
        self.setOutputModeImpl = setOutputModeImpl
        self.setupAndActivateImpl = setupAndActivateImpl
        self.setTypeImpl = setTypeImpl
    }
    
    /// Lets another `ManagedAudioSession` implementation (a test double, for one) hand out
    /// controls. The closures mirror the public methods one to one.
    public convenience init(
        setup: @escaping (Bool) -> Void,
        activate: @escaping (@escaping (AudioSessionActivationState) -> Void) -> Void,
        setOutputMode: @escaping (AudioSessionOutputMode) -> Void,
        setupAndActivate: @escaping (Bool, @escaping (AudioSessionActivationState) -> Void) -> Void,
        setType: @escaping (ManagedAudioSessionType, @escaping () -> Void) -> Void
    ) {
        self.init(setupImpl: setup, activateImpl: { completion in
            activate(completion.f)
        }, setOutputModeImpl: setOutputMode, setupAndActivateImpl: { synchronous, completion in
            setupAndActivate(synchronous, completion.f)
        }, setTypeImpl: setType)
    }
    
    public func setup(synchronous: Bool = false) {
        self.setupImpl(synchronous)
    }
    
    public func activate(_ completion: @escaping (AudioSessionActivationState) -> Void) {
        self.activateImpl(ManagedAudioSessionControlActivate(completion))
    }
    
    public func setupAndActivate(synchronous: Bool = false, _ completion: @escaping (AudioSessionActivationState) -> Void) {
        self.setupAndActivateImpl(synchronous, ManagedAudioSessionControlActivate(completion))
    }
    
    public func setOutputMode(_ mode: AudioSessionOutputMode) {
        self.setOutputModeImpl(mode)
    }
    
    public func setType(_ audioSessionType: ManagedAudioSessionType, completion: @escaping () -> Void) {
        self.setTypeImpl(audioSessionType, completion)
    }
}

public final class ManagedAudioSessionClientParams {
    public let audioSessionType: ManagedAudioSessionType
    public let outputMode: AudioSessionOutputMode
    public let once: Bool
    public let activateImmediately: Bool
    public let manualActivate: (ManagedAudioSessionControl) -> Void
    public let deactivate: (Bool) -> Signal<Void, NoError>
    public let headsetConnectionStatusChanged: (Bool) -> Void
    public let availableOutputsChanged: ([AudioSessionOutput], AudioSessionOutput?) -> Void
    
    public init(
        audioSessionType: ManagedAudioSessionType,
        outputMode: AudioSessionOutputMode = .system,
        once: Bool = false,
        activateImmediately: Bool = false,
        manualActivate: @escaping (ManagedAudioSessionControl) -> Void,
        deactivate: @escaping (Bool) -> Signal<Void, NoError>,
        headsetConnectionStatusChanged: @escaping (Bool) -> Void,
        availableOutputsChanged: @escaping ([AudioSessionOutput], AudioSessionOutput?) -> Void
    ) {
        self.audioSessionType = audioSessionType
        self.outputMode = outputMode
        self.once = once
        self.activateImmediately = activateImmediately
        self.manualActivate = manualActivate
        self.deactivate = deactivate
        self.headsetConnectionStatusChanged = headsetConnectionStatusChanged
        self.availableOutputsChanged = availableOutputsChanged
    }
}

public protocol ManagedAudioSession: AnyObject {
    func getIsHeadsetPluggedIn() -> Bool
    /// Synchronously reports whether the audio session is currently set up for recording.
    /// Callers on the main thread use this to avoid pushing a playback session on top of an
    /// active recorder, which would deactivate and therefore stop it.
    func getIsRecordingActive() -> Bool
    func headsetConnected() -> Signal<Bool, NoError>
    func isActive() -> Signal<Bool, NoError>
    func isPlaybackActive() -> Signal<Bool, NoError>
    func isOtherAudioPlaying() -> Bool
    func didActivateWithZeroVolume() -> Signal<Void, NoError>
    
    func push(params: ManagedAudioSessionClientParams) -> Disposable
    func dropAll()
    func applyVoiceChatOutputModeInCurrentAudioSession(outputMode: AudioSessionOutputMode)
    func callKitActivatedAudioSession()
    func callKitDeactivatedAudioSession()
}

public extension ManagedAudioSession {
    func push(
        audioSessionType: ManagedAudioSessionType,
        outputMode: AudioSessionOutputMode = .system,
        once: Bool = false,
        activate: @escaping (AudioSessionActivationState) -> Void,
        deactivate: @escaping (Bool) -> Signal<Void, NoError>
    ) -> Disposable {
        return self.push(audioSessionType: audioSessionType, once: once, manualActivate: { control in
            control.setupAndActivate(synchronous: false, { state in
                activate(state)
            })
        }, deactivate: deactivate)
    }
    
    func push(
        audioSessionType: ManagedAudioSessionType,
        outputMode: AudioSessionOutputMode = .system,
        once: Bool = false,
        activateImmediately: Bool = false,
        manualActivate: @escaping (ManagedAudioSessionControl) -> Void,
        deactivate: @escaping (Bool) -> Signal<Void, NoError>,
        headsetConnectionStatusChanged: @escaping (Bool) -> Void = { _ in },
        availableOutputsChanged: @escaping ([AudioSessionOutput], AudioSessionOutput?) -> Void = { _, _ in }
    ) -> Disposable {
        return self.push(params: ManagedAudioSessionClientParams(
            audioSessionType: audioSessionType,
            outputMode: outputMode,
            once: once,
            activateImmediately: activateImmediately,
            manualActivate: manualActivate,
            deactivate: deactivate,
            headsetConnectionStatusChanged: headsetConnectionStatusChanged,
            availableOutputsChanged: availableOutputsChanged
        ))
    }
}

private var sharedManagedAudioSessionValue: ManagedAudioSession?
public var sharedManagedAudioSession: ManagedAudioSession? {
    return sharedManagedAudioSessionValue
}

public final class ManagedAudioSessionImpl: NSObject, ManagedAudioSession {
    /// When enabled, recording sessions (voice messages, video messages, the story camera) never pin
    /// a preferred input port and instead follow the system-wide microphone selection
    /// (Settings ▸ Sounds & Haptics ▸ Input, or the iOS 26 Control Center input picker).
    /// Set from Debug Settings ▸ "Recording: respect system microphone".
    public static var respectsSystemRecordingInput: Bool = false

    private var nextId: Int32 = 0
    private let queue: Queue
    private let hasLoudspeaker: Bool
    private var holders: [HolderRecord] = []
    private let isRecordingActiveSync = Atomic<Bool>(value: false)
    private var currentTypeAndOutputMode: (ManagedAudioSessionType, AudioSessionOutputMode)? {
        didSet {
            let _ = self.isRecordingActiveSync.swap(self.currentTypeAndOutputMode?.0.isRecord ?? false)
        }
    }
    private var deactivateTimer: SwiftSignalKit.Timer?
    
    private let isHeadsetPluggedInSync = Atomic<Bool>(value: false)
    private var isHeadsetPluggedInValue = false {
        didSet {
            if self.isHeadsetPluggedInValue != oldValue {
                let _ = self.isHeadsetPluggedInSync.swap(self.isHeadsetPluggedInValue)
            }
        }
    }
    
    public func getIsHeadsetPluggedIn() -> Bool {
        return self.isHeadsetPluggedInSync.with { $0 }
    }
    
    public func getIsRecordingActive() -> Bool {
        return self.isRecordingActiveSync.with { $0 }
    }
    
    private let outputsToHeadphonesSubscribers = Bag<(Bool) -> Void>()
    
    private var availableOutputsValue: [AudioSessionOutput] = []
    private var currentOutputValue: AudioSessionOutput?
    
    private let isActiveSubscribers = Bag<(Bool) -> Void>()
    private let isPlaybackActiveSubscribers = Bag<(Bool) -> Void>()
    
    private var isActiveValue: Bool = false
    private var callKitAudioSessionIsActive: Bool = false
    
    private var outputVolumeObservation: NSKeyValueObservation?
    // Coalesces a burst of volume changes (a Control Center slider drag) into one log line with the level it settles at.
    private var outputVolumeLogTimer: SwiftSignalKit.Timer?

    private let zeroVolumeEvents = ValuePipe<Void>()
    public func didActivateWithZeroVolume() -> Signal<Void, NoError> {
        return self.zeroVolumeEvents.signal()
    }
    
    override public init() {
        self.queue = Queue()
        
        self.hasLoudspeaker = UIDevice.current.model == "iPhone"
        
        super.init()
        
        let queue = self.queue
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: AVAudioSession.sharedInstance(), queue: nil, using: { [weak self] notification in
            let reason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            queue.async {
                if let reason {
                    managedAudioSessionLog("ManagedAudioSession route change: \(audioSessionRouteChangeReasonDescription(reason))")
                }
                self?.updateCurrentAudioRouteInfo()
            }
        })

        // The hardware volume buttons during a call: whether they reach the session at all, and the level they leave
        // the call at, which a call log otherwise never shows.
        self.outputVolumeObservation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new], changeHandler: { [weak self] _, _ in
            queue.async {
                guard let self, let (type, _) = self.currentTypeAndOutputMode else {
                    return
                }
                switch type {
                case .voiceCall, .videoCall:
                    break
                default:
                    return
                }
                self.outputVolumeLogTimer?.invalidate()
                let outputVolumeLogTimer = SwiftSignalKit.Timer(timeout: 0.5, repeat: false, completion: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.outputVolumeLogTimer = nil
                    guard let (type, _) = self.currentTypeAndOutputMode else {
                        return
                    }
                    switch type {
                    case .voiceCall, .videoCall:
                        managedAudioSessionLog("ManagedAudioSession output volume changed during \(type): \(audioOutputStateDescription())")
                    default:
                        break
                    }
                }, queue: queue)
                self.outputVolumeLogTimer = outputVolumeLogTimer
                outputVolumeLogTimer.start()
            }
        })
        
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), queue: nil, using: { [weak self] notification in
            managedAudioSessionLog("Interruption received")

            guard let info = notification.userInfo,
                let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
                    return
            }

            managedAudioSessionLog("Interruption type: \(type)")
            
            queue.async {
                if let strongSelf = self {
                    if type == .began {
                        strongSelf.updateHolders(interruption: true)
                    }
                }
            }
        })

        NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereLostNotification, object: AVAudioSession.sharedInstance(), queue: nil, using: { [weak self] _ in
            managedAudioSessionLog("Media Services were lost")
            queue.after(1.0, {
                if let strongSelf = self {
                    if let (type, outputMode) = strongSelf.currentTypeAndOutputMode {
                        strongSelf.setup(type: type, outputMode: outputMode, activateNow: true)
                    }
                }
            })
        })
        
        queue.async {
            self.isHeadsetPluggedInValue = self.isHeadsetPluggedIn()
            self.updateCurrentAudioRouteInfo()
        }
        
        sharedManagedAudioSessionValue = self
    }
    
    deinit {
        self.deactivateTimer?.invalidate()
    }
    
    private func updateCurrentAudioRouteInfo() {
        managedAudioSessionLog("ManagedAudioSession current route: \(audioInputStateDescription()) \(audioOutputStateDescription())")

        let value = self.isHeadsetPluggedIn()
        if self.isHeadsetPluggedInValue != value {
            self.isHeadsetPluggedInValue = value
            if let (_, outputMode) = self.currentTypeAndOutputMode {
                if case .speakerIfNoHeadphones = outputMode {
                    self.updateOutputMode(outputMode)
                }
            }
            for subscriber in self.outputsToHeadphonesSubscribers.copyItems() {
                subscriber(value)
            }
            for i in 0 ..< self.holders.count {
                if self.holders[i].active {
                    self.holders[i].headsetConnectionStatusChanged(value)
                    break
                }
            }
        }
        
        let (availableOutputs, activeOutput) = audioSessionOutputs(route: AudioSessionRoute(AVAudioSession.sharedInstance()), hasLoudspeaker: self.hasLoudspeaker)
        
        if self.availableOutputsValue != availableOutputs || self.currentOutputValue != activeOutput {
            self.availableOutputsValue = availableOutputs
            self.currentOutputValue = activeOutput
            for i in 0 ..< self.holders.count {
                if self.holders[i].active {
                    self.holders[i].availableOutputsChanged(availableOutputs, activeOutput)
                    break
                }
            }
        }
    }
    
    public func headsetConnected() -> Signal<Bool, NoError> {
        let queue = self.queue
        return Signal { [weak self] subscriber in
            if let strongSelf = self {
                subscriber.putNext(strongSelf.isHeadsetPluggedInValue)
                
                let index = strongSelf.outputsToHeadphonesSubscribers.add({ value in
                    subscriber.putNext(value)
                })
                
                return ActionDisposable {
                    queue.async {
                        if let strongSelf = self {
                            strongSelf.outputsToHeadphonesSubscribers.remove(index)
                        }
                    }
                }
            } else {
                return EmptyDisposable
            }
        } |> runOn(queue)
    }
    
    public func isActive() -> Signal<Bool, NoError> {
        let queue = self.queue
        return Signal { [weak self] subscriber in
            if let strongSelf = self {
                subscriber.putNext(strongSelf.isActiveValue || strongSelf.callKitAudioSessionIsActive)
                
                let index = strongSelf.isActiveSubscribers.add({ value in
                    subscriber.putNext(value)
                })
                
                return ActionDisposable {
                    queue.async {
                        if let strongSelf = self {
                            strongSelf.isActiveSubscribers.remove(index)
                        }
                    }
                }
            } else {
                return EmptyDisposable
            }
        } |> runOn(queue)
    }
    
    public func isPlaybackActive() -> Signal<Bool, NoError> {
        let queue = self.queue
        return Signal { [weak self] subscriber in
            if let strongSelf = self {
                subscriber.putNext(strongSelf.currentTypeAndOutputMode?.0.isPlay ?? false)
                
                let index = strongSelf.isPlaybackActiveSubscribers.add({ value in
                    subscriber.putNext(value)
                })
                
                return ActionDisposable {
                    queue.async {
                        if let strongSelf = self {
                            strongSelf.isPlaybackActiveSubscribers.remove(index)
                        }
                    }
                }
            } else {
                return EmptyDisposable
            }
        } |> runOn(queue)
    }
    
    public func isOtherAudioPlaying() -> Bool {
        return AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
    }
    
    public func push(params: ManagedAudioSessionClientParams) -> Disposable {
        let audioSessionType = params.audioSessionType
        let outputMode = params.outputMode
        let once = params.once
        let activateImmediately = params.activateImmediately
        let manualActivate = params.manualActivate
        let deactivate = params.deactivate
        let headsetConnectionStatusChanged = params.headsetConnectionStatusChanged
        let availableOutputsChanged = params.availableOutputsChanged
        
        let id = OSAtomicIncrement32(&self.nextId)
        let queue = self.queue
        queue.async { [self] in
            self.holders.append(HolderRecord(id: id, audioSessionType: audioSessionType, control: ManagedAudioSessionControl(setupImpl: { [weak self] synchronous in
                let f: () -> Void = {
                    if let strongSelf = self {
                        for holder in strongSelf.holders {
                            if holder.id == id && holder.active {
                                strongSelf.setup(type: audioSessionType, outputMode: holder.outputMode, activateNow: activateImmediately)
                                break
                            }
                        }
                    }
                }
                
                if synchronous {
                    queue.sync(f)
                } else {
                    queue.async(f)
                }
            }, activateImpl: { [weak self] completion in
                if let strongSelf = self {
                    strongSelf.queue.async {
                        for holder in strongSelf.holders {
                            if holder.id == id && holder.active {
                                if strongSelf.currentTypeAndOutputMode?.0 != holder.audioSessionType || strongSelf.currentTypeAndOutputMode?.1 != holder.outputMode {
                                    strongSelf.setup(type: holder.audioSessionType, outputMode: holder.outputMode, activateNow: true)
                                } else {
                                    strongSelf.activate()
                                }
                                completion.f(AudioSessionActivationState(isHeadsetConnected: strongSelf.isHeadsetPluggedInValue))
                                break
                            }
                        }
                    }
                }
            }, setOutputModeImpl: { [weak self] value in
                if let strongSelf = self {
                    strongSelf.queue.async {
                        for holder in strongSelf.holders {
                            if holder.id == id {
                                if holder.outputMode != value {
                                    holder.outputMode = value
                                }
                                
                                if holder.active {
                                    strongSelf.updateOutputMode(value)
                                }
                            }
                        }
                    }
                }
            }, setupAndActivateImpl: { [weak self] synchronous, completion in
                queue.async {
                    let f: () -> Void = {
                        if let strongSelf = self {
                            for holder in strongSelf.holders {
                                if holder.id == id && holder.active {
                                    strongSelf.setup(type: audioSessionType, outputMode: holder.outputMode, activateNow: true)
                                    completion.f(AudioSessionActivationState(isHeadsetConnected: strongSelf.isHeadsetPluggedInValue))
                                    break
                                }
                            }
                        }
                    }
                    
                    if synchronous {
                        queue.sync(f)
                    } else {
                        queue.async(f)
                    }
                }
            }, setTypeImpl: { [weak self] audioSessionType, completion in
                queue.async {
                    if let strongSelf = self {
                        for holder in strongSelf.holders {
                            if holder.id == id {
                                if holder.audioSessionType != audioSessionType {
                                    holder.audioSessionType = audioSessionType
                                }
                                
                                if holder.active {
                                    strongSelf.updateAudioSessionType(audioSessionType)
                                }
                            }
                        }
                    }
                    
                    completion()
                }
            }), activate: { [weak self] state in
                manualActivate(state)
                queue.async {
                    if let strongSelf = self {
                        strongSelf.updateCurrentAudioRouteInfo()
                        availableOutputsChanged(strongSelf.availableOutputsValue, strongSelf.currentOutputValue)
                    }
                }
            }, deactivate: deactivate, headsetConnectionStatusChanged: headsetConnectionStatusChanged, availableOutputsChanged: availableOutputsChanged, once: once, outputMode: outputMode))
            self.updateHolders()
        }
        return ActionDisposable { [weak self] in
            if let strongSelf = self {
                strongSelf.queue.async {
                    strongSelf.removeDeactivatedHolder(id: id)
                }
            }
        }
    }

    public func dropAll() {
        self.queue.async {
            self.updateHolders(interruption: true)
        }
    }
    
    private func removeDeactivatedHolder(id: Int32) {
        assert(self.queue.isCurrent())
        
        for i in 0 ..< self.holders.count {
            if self.holders[i].id == id {
                self.holders[i].deactivatingDisposable?.dispose()
                self.holders.remove(at: i)
                self.updateHolders()
                break
            }
        }
    }
    
    private func updateHolders(interruption: Bool = false) {
        assert(self.queue.isCurrent())
        
        managedAudioSessionLog("holder count \(self.holders.count)")
        
        if !self.holders.isEmpty {
            var activeIndex: Int?
            var deactivating = false
            var index = 0
            for record in self.holders {
                if record.active {
                    activeIndex = index
                    break
                }
                else if record.deactivatingDisposable != nil {
                    deactivating = true
                }
                index += 1
            }
            
            var lastIsRecordWithOthers = false
            if let lastHolder = self.holders.last {
                if case let .record(_, _, withOthers) = lastHolder.audioSessionType {
                    lastIsRecordWithOthers = withOthers
                }
            }
            if !deactivating {
                if let activeIndex = activeIndex {
                    var deactivate = false
                    var temporary = false
                    
                    if interruption {
                        if self.holders[activeIndex].audioSessionType != .voiceCall {
                            deactivate = true
                        }
                    } else {
                        if activeIndex != self.holders.count - 1 {
                            if self.holders[activeIndex].audioSessionType == .voiceCall {
                                // A call keeps its session against anything pushed on top of it,
                                // including a recording that mixes with other audio: deactivating the
                                // call's holder, even temporarily, makes PresentationCall drop its
                                // audio-session control and tear down the call's audio device.
                                deactivate = false
                            } else if lastIsRecordWithOthers {
                                deactivate = true
                                temporary = true
                            } else {
                                deactivate = true
                            }
                        }
                    }
                    
                    if deactivate {
                        self.holders[activeIndex].active = false
                        let id = self.holders[activeIndex].id
                        self.holders[activeIndex].deactivatingDisposable = (self.holders[activeIndex].deactivate(temporary)
                        |> deliverOn(self.queue)).start(completed: { [weak self] in
                            guard let strongSelf = self else {
                                return
                            }
                            var index = 0
                            for currentRecord in strongSelf.holders {
                                if currentRecord.id == id {
                                    currentRecord.deactivatingDisposable = nil
                                    if currentRecord.once {
                                        strongSelf.holders.remove(at: index)
                                    }
                                    break
                                }
                                index += 1
                            }
                            strongSelf.updateHolders()
                        })
                    }
                } else if activeIndex == nil {
                    let lastIndex = self.holders.count - 1
                    
                    self.deactivateTimer?.invalidate()
                    self.deactivateTimer = nil
                    
                    self.holders[lastIndex].active = true
                    self.holders[lastIndex].activate(self.holders[lastIndex].control)
                }
            }
        } else {
            self.applyNoneDelayed()
        }
    }
    
    private func applyNoneDelayed() {
        self.deactivateTimer?.invalidate()
        
        var immediately = false
        if let mode = self.currentTypeAndOutputMode?.0 {
            switch mode {
                case .voiceCall, .record:
                    immediately = true
                default:
                    break
            }
        }
        
        if immediately {
            self.applyNone()
        } else {
            let deactivateTimer = SwiftSignalKit.Timer(timeout: 1.0, repeat: false, completion: { [weak self] in
                if let strongSelf = self {
                    strongSelf.applyNone()
                }
            }, queue: self.queue)
            self.deactivateTimer = deactivateTimer
            deactivateTimer.start()
        }
    }
    
    private func isHeadsetPluggedIn() -> Bool {
        assert(self.queue.isCurrent())
        
        let route = AVAudioSession.sharedInstance().currentRoute
        //managedAudioSessionLog("\(route)")
        for desc in route.outputs {
            if desc.portType == .headphones || desc.portType == .bluetoothA2DP || desc.portType == .bluetoothHFP || desc.portType == .bluetoothLE {
                return true
            }
        }
        
        return false
    }
    
    private func applyNone() {
        self.deactivateTimer?.invalidate()
        self.deactivateTimer = nil
        
        let wasPlaybackActive = self.currentTypeAndOutputMode?.0.isPlay ?? false
        self.currentTypeAndOutputMode = nil
        
        managedAudioSessionLog("ManagedAudioSession setting active false")
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
            try AVAudioSession.sharedInstance().overrideOutputAudioPort(.none)
            try AVAudioSession.sharedInstance().setPreferredInput(nil)
        } catch let error {
            managedAudioSessionLog("ManagedAudioSession applyNone error \(error), waiting")

            Thread.sleep(forTimeInterval: 2.0)

            do {
                try AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
                try AVAudioSession.sharedInstance().overrideOutputAudioPort(.none)
                try AVAudioSession.sharedInstance().setPreferredInput(nil)
            } catch let error {
                managedAudioSessionLog("ManagedAudioSession applyNone repeated error \(error), giving up")
            }
        }
        
        self.isActiveValue = false
        for subscriber in self.isActiveSubscribers.copyItems() {
            subscriber(self.isActiveValue || self.callKitAudioSessionIsActive)
        }
        if wasPlaybackActive {
            for subscriber in self.isPlaybackActiveSubscribers.copyItems() {
                subscriber(false)
            }
        }
    }
    
    private func setup(type: ManagedAudioSessionType, outputMode: AudioSessionOutputMode, activateNow: Bool) {
        self.deactivateTimer?.invalidate()
        self.deactivateTimer = nil
        
        let wasPlaybackActive = self.currentTypeAndOutputMode?.0.isPlay ?? false
        
        if self.currentTypeAndOutputMode == nil || self.currentTypeAndOutputMode! != (type, outputMode) {
            self.currentTypeAndOutputMode = (type, outputMode)
            
            do {
                let nativeCategory = nativeCategoryForType(type, headphones: self.isHeadsetPluggedInValue, outputMode: outputMode)
                
                managedAudioSessionLog("ManagedAudioSession setting category for \(type) (native: \(nativeCategory)) activateNow: \(activateNow)")
                var options: AVAudioSession.CategoryOptions = []
                switch type {
                case let .play(mixWithOthers):
                    if mixWithOthers {
                        options.insert(.mixWithOthers)
                    }
                case .ambient:
                    options.insert(.mixWithOthers)
                case .playWithPossiblePortOverride:
                    if case .playAndRecord = nativeCategory {
                        options.insert(.allowBluetoothA2DP)
                    }
                case .voiceCall, .videoCall:
                    #if canImport(AlarmKit) //Xcode 26
                    options.insert(.allowBluetoothHFP)
                    #else
                    options.insert(.allowBluetooth)
                    #endif
                    options.insert(.allowBluetoothA2DP)
                    options.insert(.mixWithOthers)
                case let .record(_, video, mixWithOthers):
                    #if canImport(AlarmKit) //Xcode 26
                    options.insert(.allowBluetoothHFP)
                    #else
                    options.insert(.allowBluetooth)
                    #endif
                    if video {
                        options.insert(.allowBluetoothA2DP)
                    }
                    if mixWithOthers {
                        options.insert(.mixWithOthers)
                    }
                }
                managedAudioSessionLog("ManagedAudioSession setting category and options")
                let mode: AVAudioSession.Mode
                switch type {
                    case .voiceCall:
                        mode = .voiceChat
                    case .videoCall:
                        mode = .videoChat
                    case .record(_, true, _):
                        mode = .videoRecording
                    default:
                        mode = .default
                }
                
                switch type {
                case .play(mixWithOthers: true), .ambient:
                    do {
                        try AVAudioSession.sharedInstance().setActive(false)
                    } catch let error {
                        managedAudioSessionLog("ManagedAudioSession setActive error \(error)")
                    }
                default:
                    break
                }
                
                if #available(iOS 13.0, *) {
                    #if DEBUG && false
                    try AVAudioSession.sharedInstance().setCategory(nativeCategory, mode: mode, policy: .longFormVideo, options: options)
                    #else
                    try AVAudioSession.sharedInstance().setCategory(nativeCategory, options: options)
                    try AVAudioSession.sharedInstance().setMode(mode)
                    #endif
                } else {
                    try AVAudioSession.sharedInstance().setCategory(nativeCategory, options: options)
                    try AVAudioSession.sharedInstance().setMode(mode)
                }
                if AVAudioSession.sharedInstance().categoryOptions != options {
                    switch type {
                    case .voiceCall, .videoCall:
                        managedAudioSessionLog("ManagedAudioSession resetting options")
                        try AVAudioSession.sharedInstance().setCategory(nativeCategory, options: options)
                    default:
                        break
                    }
                }
            } catch let error {
                managedAudioSessionLog("ManagedAudioSession setup error \(error)")
            }
        }
        
        self.isActiveValue = true
        for subscriber in self.isActiveSubscribers.copyItems() {
            subscriber(self.isActiveValue || self.callKitAudioSessionIsActive)
        }
        if !wasPlaybackActive && (self.currentTypeAndOutputMode?.0.isPlay ?? false) {
            for subscriber in self.isPlaybackActiveSubscribers.copyItems() {
                subscriber(true)
            }
        }
        
        if activateNow {
            self.activate()
        }
    }
    
    public func applyVoiceChatOutputModeInCurrentAudioSession(outputMode: AudioSessionOutputMode) {
        managedAudioSessionLog("applyVoiceChatOutputModeInCurrentAudioSession \(outputMode)")
        
        do {
            var resetToBuiltin = false
            switch outputMode {
            case .system:
                resetToBuiltin = true
            case let .custom(output):
                switch output {
                case .builtin:
                    resetToBuiltin = true
                case .speaker:
                    if let routes = AVAudioSession.sharedInstance().availableInputs {
                        for route in routes {
                            if route.portType == .builtInMic {
                                let _ = try? AVAudioSession.sharedInstance().setPreferredInput(route)
                                break
                            }
                        }
                    }
                    try AVAudioSession.sharedInstance().overrideOutputAudioPort(.speaker)
                case .headphones:
                    self.preferWiredHeadsetInput()
                case let .port(port):
                    try AVAudioSession.sharedInstance().overrideOutputAudioPort(.none)
                    if let routes = AVAudioSession.sharedInstance().availableInputs {
                        for route in routes {
                            if route.uid == port.uid {
                                let _ = try? AVAudioSession.sharedInstance().setPreferredInput(route)
                                break
                            }
                        }
                    }
                }
            case .speakerIfNoHeadphones:
                try AVAudioSession.sharedInstance().overrideOutputAudioPort(.none)
            }
            
            if resetToBuiltin {
                try AVAudioSession.sharedInstance().overrideOutputAudioPort(.none)
                if let routes = AVAudioSession.sharedInstance().availableInputs {
                    for route in routes {
                        if route.portType == .builtInMic {
                            let _ = try? AVAudioSession.sharedInstance().setPreferredInput(route)
                            break
                        }
                    }
                }
            }
        } catch let e {
            managedAudioSessionLog("applyVoiceChatOutputModeInCurrentAudioSession error: \(e)")
        }
    }
    
    /// "Headphones" includes a wired headset's microphone (see `audioSessionOutputs`), so choosing it
    /// pins that microphone, which also moves the output to the headset. Without a headset microphone
    /// the route is left as it is.
    private func preferWiredHeadsetInput() {
        let session = AVAudioSession.sharedInstance()
        guard let input = audioSessionWiredHeadsetInput(route: AudioSessionRoute(session)), let route = session.availableInputs?.first(where: { $0.uid == input.uid }) else {
            return
        }
        managedAudioSessionLog("ManagedAudioSession pinning preferred input -> \(describeAudioPort(route)) for headphones")
        do {
            try session.overrideOutputAudioPort(.none)
        } catch let e {
            managedAudioSessionLog("ManagedAudioSession clearing the output override for headphones failed: \(e)")
        }
        do {
            try session.setPreferredInput(route)
        } catch let e {
            managedAudioSessionLog("ManagedAudioSession pinning the headset input failed: \(e)")
        }
    }
    
    private func setupOutputMode(_ outputMode: AudioSessionOutputMode, type: ManagedAudioSessionType) throws {
        managedAudioSessionLog("ManagedAudioSession setup \(outputMode) for \(type)")
        managedAudioSessionLog("ManagedAudioSession input before setupOutputMode: \(audioInputStateDescription()) headset=\(self.isHeadsetPluggedInValue) options=\(AVAudioSession.sharedInstance().categoryOptions.rawValue)")
        defer {
            managedAudioSessionLog("ManagedAudioSession input after setupOutputMode: \(audioInputStateDescription())")
        }
        var resetToBuiltin = false
        switch outputMode {
        case .system:
            resetToBuiltin = true
        case let .custom(output):
            switch output {
                case .builtin:
                    resetToBuiltin = true
                case .speaker:
                    if type == .voiceCall {
                        if let routes = AVAudioSession.sharedInstance().availableInputs {
                            for route in routes {
                                if route.portType == .builtInMic {
                                    let _ = try?  AVAudioSession.sharedInstance().setInputDataSource(route.selectedDataSource)
                                    let _ = try? AVAudioSession.sharedInstance().setPreferredInput(route)
                                    break
                                }
                            }
                        }
                    }
                    try AVAudioSession.sharedInstance().overrideOutputAudioPort(.speaker)
                case .headphones:
                    self.preferWiredHeadsetInput()
                case let .port(port):
                    try AVAudioSession.sharedInstance().overrideOutputAudioPort(.none)
                    if let routes = AVAudioSession.sharedInstance().availableInputs {
                        for route in routes {
                            if route.uid == port.uid {
                                let _ = try? AVAudioSession.sharedInstance().setPreferredInput(route)
                                break
                            }
                        }
                    }
            }
        case .speakerIfNoHeadphones:
            try AVAudioSession.sharedInstance().overrideOutputAudioPort(.none)
        }
        
        if case let .record(_, video, _) = type, video, let input = AVAudioSession.sharedInstance().availableInputs?.first {
            managedAudioSessionLog("ManagedAudioSession picking a data source on the first available input \(describeAudioPort(input))")
            if let dataSources = input.dataSources {
                for source in dataSources {
                    if source.dataSourceName.contains("Bottom") {
                        try? input.setPreferredDataSource(source)
                        break
                    }
                }
            }
        }
        
        if resetToBuiltin {
            var updatedType = type
            if case .record(false, let video, let withOthers) = updatedType, self.isHeadsetPluggedInValue {
                updatedType = .record(speaker: true, video: video, withOthers: withOthers)
            }
            switch updatedType {
                case .record(false, _, _):
                    try AVAudioSession.sharedInstance().overrideOutputAudioPort(.speaker)
                case .voiceCall, .playWithPossiblePortOverride, .record(true, _, _):
                    try AVAudioSession.sharedInstance().overrideOutputAudioPort(.none)
                    if ManagedAudioSessionImpl.respectsSystemRecordingInput, updatedType.isRecord {
                        // Recording follows the system-wide microphone selection. Pinning a preferred
                        // input here would override the user's choice (Settings ▸ Sounds & Haptics ▸
                        // Input, or the Control Center input picker), so clear any preference this
                        // app set earlier instead.
                        managedAudioSessionLog("ManagedAudioSession following the system input selection for \(updatedType), clearing the preferred input")
                        let _ = try? AVAudioSession.sharedInstance().setPreferredInput(nil)
                    } else if let routes = AVAudioSession.sharedInstance().availableInputs {
                        var alreadySet = false
                        if self.isHeadsetPluggedInValue {
                            if case .voiceCall = updatedType, case .custom(.builtin) = outputMode {
                            } else {
                                loop: for route in routes {
                                    switch route.portType {
                                    case .headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE:
                                        managedAudioSessionLog("ManagedAudioSession pinning preferred input -> \(describeAudioPort(route)) for \(updatedType)")
                                        let _ = try? AVAudioSession.sharedInstance().setPreferredInput(route)
                                        alreadySet = true
                                        break loop
                                    default:
                                        break
                                    }
                                }
                            }
                        }
                        if !alreadySet {
                            for route in routes {
                                if route.portType == .builtInMic {
                                    if case .record = updatedType, self.isHeadsetPluggedInValue {
                                    } else {
                                        //let _ = try? AVAudioSession.sharedInstance().setPreferredInput(route)
                                        let _ = try? AVAudioSession.sharedInstance().setInputDataSource(nil)
                                    }
                                    break
                                }
                            }
                        }
                    }
                default:
                    try AVAudioSession.sharedInstance().overrideOutputAudioPort(.none)
            }
        }
    }
    
    private func activate() {
        if let (type, outputMode) = self.currentTypeAndOutputMode {
            do {
                let startTime = CFAbsoluteTimeGetCurrent()
                
                try AVAudioSession.sharedInstance().setActive(true, options: [.notifyOthersOnDeactivation])
                
                managedAudioSessionLog("\(CFAbsoluteTimeGetCurrent()) AudioSession activate: \((CFAbsoluteTimeGetCurrent() - startTime) * 1000.0) ms")
                
                try self.setupOutputMode(outputMode, type: type)
                
                managedAudioSessionLog("\(CFAbsoluteTimeGetCurrent()) AudioSession setupOutputMode: \((CFAbsoluteTimeGetCurrent() - startTime) * 1000.0) ms")
                
                self.updateCurrentAudioRouteInfo()
                
                managedAudioSessionLog("\(CFAbsoluteTimeGetCurrent()) AudioSession updateCurrentAudioRouteInfo: \((CFAbsoluteTimeGetCurrent() - startTime) * 1000.0) ms")
                
                if case .voiceCall = type {
                    //try AVAudioSession.sharedInstance().setPreferredIOBufferDuration(0.005)
                }
                
                if AVAudioSession.sharedInstance().outputVolume <= 0.01 {
                    let queue = self.queue
                    DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + 0.1, execute: { [weak self] in
                        queue.async {
                            guard let self else {
                                return
                            }
                            if self.currentTypeAndOutputMode != nil {
                                if AVAudioSession.sharedInstance().outputVolume <= 0.01 {
                                    self.zeroVolumeEvents.putNext(Void())
                                }
                            }
                        }
                    })
                }
            } catch let error {
                managedAudioSessionLog("ManagedAudioSession activate error \(error)")
            }
        }
    }
    
    private func updateAudioSessionType(_ audioSessionType: ManagedAudioSessionType) {
        if let (_, outputMode) = self.currentTypeAndOutputMode {
            self.setup(type: audioSessionType, outputMode: outputMode, activateNow: true)
        }
    }
    
    private func updateOutputMode(_ outputMode: AudioSessionOutputMode) {
        if let (type, _) = self.currentTypeAndOutputMode {
            self.setup(type: type, outputMode: outputMode, activateNow: true)
        }
    }
    
    public func callKitActivatedAudioSession() {
        self.queue.async {
            managedAudioSessionLog("ManagedAudioSession callKitActivatedAudioSession")
            self.callKitAudioSessionIsActive = true
            self.updateHolders()
            
            for subscriber in self.isActiveSubscribers.copyItems() {
                subscriber(self.isActiveValue || self.callKitAudioSessionIsActive)
            }
        }
    }
    
    public func callKitDeactivatedAudioSession() {
        self.queue.async {
            managedAudioSessionLog("ManagedAudioSession callKitDeactivatedAudioSession")
            self.callKitAudioSessionIsActive = false
            self.updateHolders()
            
            for subscriber in self.isActiveSubscribers.copyItems() {
                subscriber(self.isActiveValue || self.callKitAudioSessionIsActive)
            }
        }
    }
}
