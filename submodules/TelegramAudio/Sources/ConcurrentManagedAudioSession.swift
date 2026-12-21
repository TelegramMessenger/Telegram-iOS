import Foundation
import UIKit
import SwiftSignalKit
import AVFoundation

/// A `ManagedAudioSession` in which compatible holders hold the session at the same time.
///
/// `ManagedAudioSessionImpl` is a stack: one holder is active and every push deactivates the one
/// below it. Here every holder that `audioSessionAdmission` admits is active at once — a voice
/// message plays during a call, playback does not stop a recording, a mixing recording does not
/// bounce playback — and the session is set to the one configuration that serves them all
/// (`mergedAudioSessionConfiguration`). What still displaces or waits is listed in
/// `audioSessionHolderRelation`; it is what the stack does today.
///
/// Rules that are not visible from the policy:
/// - Only holders that asked for the session (`setup`, `activate`, `setupAndActivate`, or an output
///   mode or type change while configured) shape the configuration, from their first request until
///   they are deactivated or removed. A paused player that keeps its holder keeps shaping it
///   (`ChunkMediaPlayerV2` holds the session whenever sound is enabled).
/// - While a call holder is active, the configuration is the call's and only the call's controls
///   write to `AVAudioSession`. Anyone admitted under the call is activated without any session
///   change, so the call's audio device never sees a session that differs from its own
///   configuration and the call's output override is never reset by someone else. While CallKit
///   has the session activated nobody but a call writes it either, even after the call's holder is
///   gone: CallKit's `didDeactivate` can arrive later.
/// - Nothing joins a call before the call's session is live (CallKit activated it, or the call set
///   it up itself): from ringing or dialing until then, media pushed after the call waits.
/// - A call (or CallKit) reconfigures the session without telling this object, so after one the
///   last written configuration is not trusted and the next one is written even if equal.
/// - The session is never deactivated under admitted holders: deactivating stops every running I/O
///   in the process. The deactivation the stack performs before a mixable output-only session
///   happens only when the holder setting it up is the only one that asked for the session.
/// - A deactivation is bookkept before the client's signal is started, because a client's signal
///   may complete synchronously (`Queue.async` runs inline on its own queue).
///
/// Design: docs/superpowers/specs/2026-10-09-concurrent-audio-session-design.md.
public final class ConcurrentManagedAudioSession: NSObject, ManagedAudioSession {
    private final class Holder {
        let id: Int32
        var type: ManagedAudioSessionType
        var outputMode: AudioSessionOutputMode
        let once: Bool
        let activateImmediately: Bool
        let restartsAudioOnActivation: Bool
        let recordsDuringCalls: Bool
        let manualActivate: (ManagedAudioSessionControl) -> Void
        let deactivate: (Bool) -> Signal<Void, NoError>
        let headsetConnectionStatusChanged: (Bool) -> Void
        let availableOutputsChanged: ([AudioSessionOutput], AudioSessionOutput?) -> Void
        var control: ManagedAudioSessionControl?

        var isActive: Bool = false
        var isDeactivating: Bool = false
        var deactivatingDisposable: Disposable?
        /// The holder asked for the session since it was last activated.
        var hasRequestedSession: Bool = false
        /// CallKit's deactivation at a call's end stopped this holder's audio, but nothing should have
        /// interrupted it: it stays admitted and its activation runs again once the session is handed back.
        var needsRestart: Bool = false
        /// Its activation is being re-run by `restartHoldersStoppedByCallKit`. If the session cannot be
        /// activated, it is deactivated (it pauses) instead of being told it has the session.
        var isRestarting: Bool = false
        /// Released once its deactivation completes (as a `once` holder is): CallKit's deactivation stopped it
        /// and it did not opt into restarts, so it pauses and stays paused until its client pushes again.
        var removesAfterDeactivation: Bool = false

        init(id: Int32, params: ManagedAudioSessionClientParams) {
            self.id = id
            self.type = params.audioSessionType
            self.outputMode = params.outputMode
            self.once = params.once
            self.activateImmediately = params.activateImmediately
            self.restartsAudioOnActivation = params.restartsAudioOnActivation
            self.recordsDuringCalls = params.recordsDuringCalls
            self.manualActivate = params.manualActivate
            self.deactivate = params.deactivate
            self.headsetConnectionStatusChanged = params.headsetConnectionStatusChanged
            self.availableOutputsChanged = params.availableOutputsChanged
        }

        var holderClass: AudioSessionHolderClass {
            return AudioSessionHolderClass(self.type)
        }
    }

    private struct AppliedRoute: Equatable {
        let holderId: Int32
        let type: ManagedAudioSessionType
        let outputMode: AudioSessionOutputMode
    }

    private let queue: Queue
    private let backend: AudioSessionBackend
    private let hasLoudspeaker: Bool
    private let nextId = Atomic<Int32>(value: 0)

    private var holders: [Holder] = []
    private var isUpdating: Bool = false
    private var needsUpdate: Bool = false

    /// What has been written to the session; nil once it has been released.
    private var appliedConfiguration: AudioSessionConfiguration?
    private var appliedRoute: AppliedRoute?
    /// The session may have been reconfigured underneath since `appliedConfiguration` was written.
    private var isConfigurationStale: Bool = false
    private var isSessionActive: Bool = false
    /// Release at once rather than after a second, as the stack does after a call or a recording.
    private var releasesImmediately: Bool = false
    private var deactivateTimer: SwiftSignalKit.Timer?
    private var callKitAudioSessionIsActive: Bool = false

    private let isHeadsetPluggedInSync = Atomic<Bool>(value: false)
    private var isHeadsetPluggedInValue: Bool = false {
        didSet {
            if self.isHeadsetPluggedInValue != oldValue {
                let _ = self.isHeadsetPluggedInSync.swap(self.isHeadsetPluggedInValue)
            }
        }
    }
    private let isRecordingActiveSync = Atomic<Bool>(value: false)
    private var isPlaybackActiveValue: Bool = false
    private var isRecordingDuringCallValue: Bool = false

    private var availableOutputsValue: [AudioSessionOutput] = []
    private var currentOutputValue: AudioSessionOutput?

    private let outputsToHeadphonesSubscribers = Bag<(Bool) -> Void>()
    private let isActiveSubscribers = Bag<(Bool) -> Void>()
    private let isPlaybackActiveSubscribers = Bag<(Bool) -> Void>()
    private let isRecordingDuringCallSubscribers = Bag<(Bool) -> Void>()
    private let zeroVolumeEvents = ValuePipe<Void>()

    private var observers: [NSObjectProtocol] = []

    override public convenience init() {
        self.init(backend: SystemAudioSessionBackend(), observesSystemNotifications: true)
        sharedManagedAudioSessionValue = self
    }

    init(backend: AudioSessionBackend, observesSystemNotifications: Bool) {
        self.queue = Queue()
        self.backend = backend
        self.hasLoudspeaker = UIDevice.current.model == "iPhone"

        super.init()

        if observesSystemNotifications {
            self.observeSystemNotifications()
        }

        self.queue.async {
            self.isHeadsetPluggedInValue = self.backend.isHeadsetConnected()
            self.updateCurrentAudioRouteInfo()
        }
    }

    deinit {
        self.deactivateTimer?.invalidate()
        for observer in self.observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func observeSystemNotifications() {
        let queue = self.queue
        let session = AVAudioSession.sharedInstance()
        self.observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: nil, using: { [weak self] _ in
            queue.async {
                self?.updateCurrentAudioRouteInfo()
            }
        }))
        self.observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: nil, using: { [weak self] notification in
            guard let info = notification.userInfo, let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt, let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
                return
            }
            managedAudioSessionLog("ConcurrentManagedAudioSession interruption \(type == .began ? "began" : "ended")")
            if type == .began {
                queue.async {
                    guard let self else {
                        return
                    }
                    // The system deactivated the session.
                    self.isSessionActive = false
                    self.deactivateAllExceptCalls()
                }
            }
        }))
        self.observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereLostNotification, object: session, queue: nil, using: { [weak self] _ in
            managedAudioSessionLog("ConcurrentManagedAudioSession media services were lost")
            queue.after(1.0, {
                self?.recoverFromMediaServicesLoss()
            })
        }))
    }

    /// Re-applies the configuration last written: a media-services reset loses the session's state.
    func recoverFromMediaServicesLoss() {
        self.queue.async {
            if self.callKitAudioSessionIsActive {
                // Only CallKit and the call write the session during a CallKit call, and the configuration
                // last written is a pre-call one. Rewrite it after the call instead.
                self.isConfigurationStale = true
                return
            }
            guard let configuration = self.appliedConfiguration else {
                return
            }
            self.appliedConfiguration = nil
            self.appliedRoute = nil
            self.writeConfiguration(configuration, canBounce: false)
            self.activateSessionAndRoute()
        }
    }

    // MARK: - ManagedAudioSession

    public func getIsHeadsetPluggedIn() -> Bool {
        return self.isHeadsetPluggedInSync.with { $0 }
    }

    public func getIsRecordingActive() -> Bool {
        return self.isRecordingActiveSync.with { $0 }
    }

    public func headsetConnected() -> Signal<Bool, NoError> {
        return self.subscribe(to: self.outputsToHeadphonesSubscribers, current: { $0.isHeadsetPluggedInValue })
    }

    public func isActive() -> Signal<Bool, NoError> {
        return self.subscribe(to: self.isActiveSubscribers, current: { $0.isActiveValue })
    }

    public func isPlaybackActive() -> Signal<Bool, NoError> {
        return self.subscribe(to: self.isPlaybackActiveSubscribers, current: { $0.isPlaybackActiveValue })
    }

    public var admitsVoiceMessagesDuringCalls: Bool {
        return true
    }

    public func isRecordingDuringCall() -> Signal<Bool, NoError> {
        return self.subscribe(to: self.isRecordingDuringCallSubscribers, current: { $0.isRecordingDuringCallValue })
    }

    public func isOtherAudioPlaying() -> Bool {
        return self.backend.isOtherAudioPlaying
    }

    public func didActivateWithZeroVolume() -> Signal<Void, NoError> {
        return self.zeroVolumeEvents.signal()
    }

    public func push(params: ManagedAudioSessionClientParams) -> Disposable {
        let id = self.nextId.modify { $0 + 1 }
        self.queue.async {
            let holder = Holder(id: id, params: params)
            holder.control = self.makeControl(holder: holder)
            self.holders.append(holder)
            managedAudioSessionLog("ConcurrentManagedAudioSession push \(id) \(holder.type), \(self.holders.count) holders")
            self.update()
        }
        return ActionDisposable { [weak self] in
            guard let self else {
                return
            }
            self.queue.async {
                self.remove(id: id)
            }
        }
    }

    public func dropAll() {
        self.queue.async {
            self.deactivateAllExceptCalls()
        }
    }

    public func applyVoiceChatOutputModeInCurrentAudioSession(outputMode: AudioSessionOutputMode) {
        applyVoiceChatOutputModeToAudioSession(outputMode: outputMode)
    }

    public func callKitActivatedAudioSession() {
        self.queue.async {
            managedAudioSessionLog("ConcurrentManagedAudioSession callKitActivatedAudioSession")
            self.callKitAudioSessionIsActive = true
            self.isConfigurationStale = true
            self.isSessionActive = true
            self.update()
            self.notifyIsActive()
        }
    }

    public func callKitDeactivatedAudioSession() {
        self.queue.async {
            managedAudioSessionLog("ConcurrentManagedAudioSession callKitDeactivatedAudioSession")
            self.callKitAudioSessionIsActive = false
            self.isSessionActive = false
            // CallKit's deactivation stopped the I/O of everyone admitted under the call. Only a
            // technicality ended the session (CallKit always deactivates the session it activated), so
            // holders whose activation can be re-run keep it: they get their activation again once the
            // session is handed back (`restartHoldersStoppedByCallKit`). The rest are deactivated, as the
            // stack would have deactivated them for good.
            for holder in self.holders where holder.isActive && holder.hasRequestedSession && holder.holderClass != .call {
                if holder.restartsAudioOnActivation {
                    holder.needsRestart = true
                } else {
                    // Not activated again afterwards: an AVPlayer client's activation calls `play()`, which
                    // would start playback the user may have paused during the call.
                    holder.removesAfterDeactivation = true
                    self.deactivateHolder(holder)
                }
            }
            self.update()
            self.notifyIsActive()
        }
    }

    // MARK: - Holders

    private func makeControl(holder: Holder) -> ManagedAudioSessionControl {
        let queue = self.queue
        return ManagedAudioSessionControl(setup: { [weak self, weak holder] synchronous in
            let f: () -> Void = {
                guard let self, let holder, holder.isActive else {
                    return
                }
                holder.hasRequestedSession = true
                self.applySession(requester: holder, activateNow: holder.activateImmediately)
            }
            if synchronous {
                queue.sync(f)
            } else {
                queue.async(f)
            }
        }, activate: { [weak self, weak holder] completion in
            queue.async {
                guard let self, let holder, holder.isActive else {
                    return
                }
                holder.hasRequestedSession = true
                let hasSession = self.applySession(requester: holder, activateNow: true)
                if self.failRestartIfNeeded(holder, hasSession: hasSession) {
                    return
                }
                completion(AudioSessionActivationState(isHeadsetConnected: self.isHeadsetPluggedInValue))
            }
        }, setOutputMode: { [weak self, weak holder] outputMode in
            queue.async {
                guard let self, let holder else {
                    return
                }
                holder.outputMode = outputMode
                if holder.isActive && self.appliedConfiguration != nil {
                    holder.hasRequestedSession = true
                    self.applySession(requester: holder, activateNow: true)
                }
            }
        }, setupAndActivate: { [weak self, weak holder] _, completion in
            queue.async {
                guard let self, let holder, holder.isActive else {
                    return
                }
                holder.hasRequestedSession = true
                let hasSession = self.applySession(requester: holder, activateNow: true)
                if self.failRestartIfNeeded(holder, hasSession: hasSession) {
                    return
                }
                completion(AudioSessionActivationState(isHeadsetConnected: self.isHeadsetPluggedInValue))
            }
        }, setType: { [weak self, weak holder] type, completion in
            queue.async {
                if let self, let holder, holder.type != type {
                    holder.type = type
                    self.update()
                    if holder.isActive && self.appliedConfiguration != nil {
                        holder.hasRequestedSession = true
                        self.applySession(requester: holder, activateNow: true)
                    }
                }
                completion()
            }
        })
    }

    private func remove(id: Int32) {
        assert(self.queue.isCurrent())
        guard let index = self.holders.firstIndex(where: { $0.id == id }) else {
            return
        }
        let holder = self.holders[index]
        holder.deactivatingDisposable?.dispose()
        holder.deactivatingDisposable = nil
        holder.isDeactivating = false
        holder.isActive = false
        self.holders.remove(at: index)
        self.noteRemoval(of: holder)
        managedAudioSessionLog("ConcurrentManagedAudioSession remove \(id), \(self.holders.count) holders")
        self.update()
    }

    /// The session is released at once, rather than after a second, when the holder whose removal emptied it
    /// was a call or a recorder, as the stack does after a call or a recording (also when that holder never
    /// asked for the session: a CallKit call). A call or recorder that left while others stayed does not
    /// take their grace away.
    private func noteRemoval(of holder: Holder) {
        if self.holders.isEmpty {
            switch holder.holderClass {
            case .call, .recorder:
                self.releasesImmediately = true
            case .foregroundPlayer, .mixablePlayer:
                // Released because CallKit's deactivation stopped it: the session that ended was the call's.
                self.releasesImmediately = holder.removesAfterDeactivation
            }
        }
    }

    private func deactivateAllExceptCalls() {
        assert(self.queue.isCurrent())
        for holder in self.holders where holder.isActive && holder.holderClass != .call {
            self.deactivateHolder(holder)
        }
        self.update()
    }

    /// Re-entrant calls (a client's deactivation completing synchronously) are folded into the
    /// running pass.
    private func update() {
        assert(self.queue.isCurrent())
        if self.isUpdating {
            self.needsUpdate = true
            return
        }
        self.isUpdating = true
        repeat {
            self.needsUpdate = false
            self.updatePass()
        } while self.needsUpdate
        self.isUpdating = false
    }

    private func updatePass() {
        if self.holders.isEmpty {
            self.updateDerivedState()
            self.applyNoneDelayed()
            return
        }

        let holders = self.holders
        let admission = audioSessionAdmission(holders.map { AudioSessionPolicyHolder(type: $0.type, recordsDuringCalls: $0.recordsDuringCalls) }, callSessionIsLive: self.isCallSessionLive)
        // A holder waiting for its restart stays active while it waits for the call's session (the call's
        // holder can outlive CallKit's deactivation); any suspension applies to it as to anyone.
        for (holder, state) in zip(holders, admission) where holder.isActive && state != .admitted && !(holder.needsRestart && state == .waiting) {
            managedAudioSessionLog("ConcurrentManagedAudioSession \(holder.id) \(holder.type) \(state)")
            self.deactivateHolder(holder)
        }
        if self.holders.contains(where: { $0.isDeactivating }) {
            self.updateDerivedState()
            return
        }

        self.reapplySession()

        for (holder, state) in zip(holders, admission) where state == .admitted && !holder.isActive && self.holders.contains(where: { $0 === holder }) {
            self.activateHolder(holder)
        }
        self.restartHoldersStoppedByCallKit(holders: holders, admission: admission)
        self.updateDerivedState()
    }

    /// Re-runs the activation of admitted holders whose audio CallKit's deactivation stopped, once the
    /// session is ours again (no call's holder is left) or CallKit has activated it again. Their own
    /// `setup` / `activate` then writes the configuration and activates the session, or joins the call's.
    /// Admission still rules them: a newer call (or player, or recorder) suspends them as it would anyone.
    private func restartHoldersStoppedByCallKit(holders: [Holder], admission: [AudioSessionHolderAdmission]) {
        guard self.activeCall == nil || self.callKitAudioSessionIsActive else {
            return
        }
        for (index, holder) in holders.enumerated() where holder.needsRestart && admission[index] == .admitted && holder.isActive && self.holders.contains(where: { $0 === holder }) {
            holder.needsRestart = false
            guard let control = holder.control else {
                continue
            }
            holder.hasRequestedSession = false
            holder.isRestarting = true
            managedAudioSessionLog("ConcurrentManagedAudioSession restart \(holder.id) after CallKit")
            holder.manualActivate(control)
        }
    }

    /// Ends a restart: if the session could not be activated for it, the holder is deactivated (it pauses,
    /// as it did before restarts existed) instead of being told it has the session. Returns whether it was.
    private func failRestartIfNeeded(_ holder: Holder, hasSession: Bool) -> Bool {
        guard holder.isRestarting else {
            return false
        }
        holder.isRestarting = false
        if hasSession {
            return false
        }
        managedAudioSessionLog("ConcurrentManagedAudioSession restart \(holder.id) could not activate the session, deactivating it")
        self.deactivateHolder(holder)
        self.update()
        return true
    }

    private func activateHolder(_ holder: Holder) {
        guard let control = holder.control else {
            return
        }
        self.deactivateTimer?.invalidate()
        self.deactivateTimer = nil

        holder.isActive = true
        holder.hasRequestedSession = false
        holder.isRestarting = false
        if holder.holderClass == .call {
            self.isConfigurationStale = true
        }
        managedAudioSessionLog("ConcurrentManagedAudioSession activate \(holder.id) \(holder.type)")
        holder.manualActivate(control)

        self.updateCurrentAudioRouteInfo()
        holder.availableOutputsChanged(self.availableOutputsValue, self.currentOutputValue)
    }

    private func deactivateHolder(_ holder: Holder) {
        holder.isActive = false
        holder.hasRequestedSession = false
        holder.needsRestart = false
        holder.isRestarting = false
        holder.isDeactivating = true

        let disposable = MetaDisposable()
        holder.deactivatingDisposable = disposable
        disposable.set((holder.deactivate(false)
        |> deliverOn(self.queue)).start(completed: { [weak self, weak holder] in
            guard let self, let holder, holder.isDeactivating else {
                return
            }
            holder.isDeactivating = false
            holder.deactivatingDisposable = nil
            if holder.once || holder.removesAfterDeactivation {
                self.holders.removeAll(where: { $0 === holder })
                self.noteRemoval(of: holder)
            }
            self.update()
        }))
    }

    // MARK: - Session

    private var requesters: [Holder] {
        return self.holders.filter { $0.isActive && $0.hasRequestedSession }
    }

    private var activeCall: Holder? {
        return self.holders.first(where: { $0.isActive && $0.holderClass == .call })
    }

    /// CallKit has activated the session, or the call (without CallKit) has set it up itself.
    private var isCallSessionLive: Bool {
        return self.callKitAudioSessionIsActive || self.activeCall?.hasRequestedSession == true
    }

    private func routeOwner(among holders: [Holder]) -> Holder? {
        return audioSessionRouteOwner(holders.map { $0.type }).flatMap { holders[$0] }
    }

    /// A holder asked for the session. Returns whether the session is live for it afterwards: a call's or
    /// CallKit's session it joins, or ours, active.
    @discardableResult
    private func applySession(requester: Holder, activateNow: Bool) -> Bool {
        self.deactivateTimer?.invalidate()
        self.deactivateTimer = nil

        if let call = self.activeCall, call !== requester {
            managedAudioSessionLog("ConcurrentManagedAudioSession \(requester.id) \(requester.type) joins the call's session unchanged")
            self.updateDerivedState()
            return true
        }
        if self.callKitAudioSessionIsActive && requester.holderClass != .call {
            managedAudioSessionLog("ConcurrentManagedAudioSession \(requester.id) \(requester.type) joins CallKit's session unchanged")
            self.updateDerivedState()
            return true
        }

        let requesters = self.requesters
        let holders = requesters.map { (type: $0.type, outputMode: $0.outputMode) }
        guard let configuration = mergedAudioSessionConfiguration(
            holders,
            headphones: self.isHeadsetPluggedInValue,
            respectsSystemRecordingInput: ManagedAudioSessionImpl.respectsSystemRecordingInput
        ) else {
            return self.isSessionActive
        }
        self.writeConfiguration(configuration, canBounce: requesters.count == 1)
        self.updateDerivedState()

        if activateNow {
            self.activateSessionAndRoute()
        }
        if requester.holderClass == .call {
            // The call's session is live now: admit whoever waited for it.
            self.update()
        }
        return self.isSessionActive
    }

    /// The admitted set changed: bring the configuration and the route in line with whoever still
    /// asks for the session, in place.
    private func reapplySession() {
        guard self.appliedConfiguration != nil, self.activeCall == nil, !self.callKitAudioSessionIsActive else {
            return
        }
        let requesters = self.requesters
        guard let configuration = mergedAudioSessionConfiguration(
            requesters.map { (type: $0.type, outputMode: $0.outputMode) },
            headphones: self.isHeadsetPluggedInValue,
            respectsSystemRecordingInput: ManagedAudioSessionImpl.respectsSystemRecordingInput
        ) else {
            return
        }
        let configurationChanged = configuration != self.appliedConfiguration
        self.writeConfiguration(configuration, canBounce: false)
        if self.isSessionActive, let owner = self.routeOwner(among: requesters) {
            let route = AppliedRoute(holderId: owner.id, type: owner.type, outputMode: owner.outputMode)
            // A category change resets the output override, so the route is re-applied after one.
            if configurationChanged || route != self.appliedRoute {
                self.applyRoute(route)
            }
        }
    }

    private func writeConfiguration(_ configuration: AudioSessionConfiguration, canBounce: Bool) {
        let previous = self.appliedConfiguration
        if previous == configuration && !self.isConfigurationStale {
            return
        }
        managedAudioSessionLog("ConcurrentManagedAudioSession configuration \(configuration) (was \(String(describing: previous)))")

        if canBounce && configuration.bouncesBeforeApplying {
            do {
                try self.backend.setActive(false, notifyOthersOnDeactivation: false)
            } catch let error {
                managedAudioSessionLog("ConcurrentManagedAudioSession setActive(false) error \(error)")
            }
            self.isSessionActive = false
        }
        do {
            try self.backend.setConfiguration(configuration)
        } catch let error {
            managedAudioSessionLog("ConcurrentManagedAudioSession setConfiguration error \(error)")
        }
        self.appliedConfiguration = configuration
        self.appliedRoute = nil
        self.isConfigurationStale = false

        // Measured on iOS 27.2.1 (design doc, probe question 6): the in-place category change above
        // already interrupts another app, so this re-assert has nothing left to do (0 ms). It stays as
        // a guard in case another iOS version decides mixability only at activation.
        if let previous, previous.isMixable, !configuration.isMixable, self.isSessionActive {
            do {
                try self.backend.setActive(true, notifyOthersOnDeactivation: false)
            } catch let error {
                managedAudioSessionLog("ConcurrentManagedAudioSession setActive(true) error \(error)")
            }
        }
    }

    private func activateSessionAndRoute() {
        guard self.appliedConfiguration != nil else {
            return
        }
        let startTime = CFAbsoluteTimeGetCurrent()
        do {
            try self.backend.setActive(true, notifyOthersOnDeactivation: false)
            self.isSessionActive = true
        } catch let error {
            managedAudioSessionLog("ConcurrentManagedAudioSession activate error \(error)")
            return
        }
        managedAudioSessionLog("ConcurrentManagedAudioSession activate: \((CFAbsoluteTimeGetCurrent() - startTime) * 1000.0) ms")

        let owner: Holder?
        if let call = self.activeCall {
            owner = call
        } else {
            owner = self.routeOwner(among: self.requesters)
        }
        if let owner {
            self.applyRoute(AppliedRoute(holderId: owner.id, type: owner.type, outputMode: owner.outputMode))
        }
        self.updateCurrentAudioRouteInfo()

        if self.backend.outputVolume <= 0.01 {
            let queue = self.queue
            DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + 0.1, execute: { [weak self] in
                queue.async {
                    guard let self, self.appliedConfiguration != nil else {
                        return
                    }
                    if self.backend.outputVolume <= 0.01 {
                        self.zeroVolumeEvents.putNext(Void())
                    }
                }
            })
        }
    }

    private func applyRoute(_ route: AppliedRoute) {
        do {
            try self.backend.applyOutputMode(route.outputMode, type: route.type, isHeadsetPluggedIn: self.isHeadsetPluggedInValue)
        } catch let error {
            managedAudioSessionLog("ConcurrentManagedAudioSession route error \(error)")
        }
        self.appliedRoute = route
    }

    /// Scheduled whenever the last holder goes, as the stack does, even if this object never wrote
    /// the session: a call's output selection pins the preferred input and the override.
    private func applyNoneDelayed() {
        self.deactivateTimer?.invalidate()
        self.deactivateTimer = nil
        // The call's holder can go before CallKit's `didDeactivate`. CallKit still owns the session then:
        // `callKitDeactivatedAudioSession` releases it (its `update()` comes back here).
        if self.callKitAudioSessionIsActive {
            return
        }
        if self.releasesImmediately {
            self.applyNone()
        } else {
            let deactivateTimer = SwiftSignalKit.Timer(timeout: 1.0, repeat: false, completion: { [weak self] in
                self?.applyNone()
            }, queue: self.queue)
            self.deactivateTimer = deactivateTimer
            deactivateTimer.start()
        }
    }

    private func applyNone() {
        self.deactivateTimer?.invalidate()
        self.deactivateTimer = nil
        if !self.holders.isEmpty {
            return
        }

        self.appliedConfiguration = nil
        self.appliedRoute = nil
        self.isConfigurationStale = false
        self.releasesImmediately = false

        managedAudioSessionLog("ConcurrentManagedAudioSession setting active false")
        do {
            try self.backend.setActive(false, notifyOthersOnDeactivation: true)
            try self.backend.clearRouteSelection()
        } catch let error {
            managedAudioSessionLog("ConcurrentManagedAudioSession applyNone error \(error), waiting")
            Thread.sleep(forTimeInterval: 2.0)
            do {
                try self.backend.setActive(false, notifyOthersOnDeactivation: true)
                try self.backend.clearRouteSelection()
            } catch let error {
                managedAudioSessionLog("ConcurrentManagedAudioSession applyNone repeated error \(error), giving up")
            }
        }
        self.isSessionActive = false
        self.updateDerivedState()
    }

    // MARK: - State reported to clients

    private var isActiveValue: Bool {
        return self.appliedConfiguration != nil || self.callKitAudioSessionIsActive
    }

    /// What subscribers last heard; `false` from the start, which is what `isActive()` gives every new subscriber
    /// before anything is admitted. Only a change is sent: a redundant `false` sent from this queue, followed by a
    /// call's synchronous setup on the main thread (delivered to main-queue subscribers at once), landed after the
    /// call's `true` and left the wakeup manager believing no session was active for the whole call, which took the
    /// account offline in the background.
    private var lastReportedIsActive: Bool = false

    private func notifyIsActive() {
        let value = self.isActiveValue
        if self.lastReportedIsActive != value {
            self.lastReportedIsActive = value
            managedAudioSessionLog("ConcurrentManagedAudioSession isActive \(value) (configuration \(self.appliedConfiguration != nil), CallKit \(self.callKitAudioSessionIsActive))")
            for subscriber in self.isActiveSubscribers.copyItems() {
                subscriber(value)
            }
        }
    }

    private func updateDerivedState() {
        // Requesters run in a live session: ours, or a call's (CallKit's, or the call's own), which this
        // object does not configure.
        let requesters = (self.appliedConfiguration != nil || self.isCallSessionLive) ? self.requesters : []
        let _ = self.isRecordingActiveSync.swap(requesters.contains(where: { $0.type.isRecord }))

        let isPlaybackActive = requesters.contains(where: { $0.type.isPlay })
        if self.isPlaybackActiveValue != isPlaybackActive {
            self.isPlaybackActiveValue = isPlaybackActive
            for subscriber in self.isPlaybackActiveSubscribers.copyItems() {
                subscriber(isPlaybackActive)
            }
        }

        // A recorder runs next to a call: the call mutes itself meanwhile.
        let isRecordingDuringCall = self.holders.contains(where: { $0.isActive && $0.holderClass == .call }) && self.holders.contains(where: { holder in
            if case .recorder = holder.holderClass {
                return holder.isActive && holder.hasRequestedSession
            }
            return false
        })
        if self.isRecordingDuringCallValue != isRecordingDuringCall {
            self.isRecordingDuringCallValue = isRecordingDuringCall
            managedAudioSessionLog("ConcurrentManagedAudioSession recording during call \(isRecordingDuringCall)")
            for subscriber in self.isRecordingDuringCallSubscribers.copyItems() {
                subscriber(isRecordingDuringCall)
            }
        }
        self.notifyIsActive()
    }

    private func updateCurrentAudioRouteInfo() {
        assert(self.queue.isCurrent())

        let value = self.backend.isHeadsetConnected()
        if self.isHeadsetPluggedInValue != value {
            self.isHeadsetPluggedInValue = value
            // `.speakerIfNoHeadphones` (and the voice player's category) depend on the headset.
            if self.appliedConfiguration != nil, self.activeCall == nil, let owner = self.routeOwner(among: self.requesters), owner.outputMode == .speakerIfNoHeadphones {
                self.applySession(requester: owner, activateNow: true)
            }
            for subscriber in self.outputsToHeadphonesSubscribers.copyItems() {
                subscriber(value)
            }
            for holder in self.holders where holder.isActive {
                holder.headsetConnectionStatusChanged(value)
            }
        }

        let (availableOutputs, activeOutput) = self.backend.readOutputs(hasLoudspeaker: self.hasLoudspeaker)
        if self.availableOutputsValue != availableOutputs || self.currentOutputValue != activeOutput {
            self.availableOutputsValue = availableOutputs
            self.currentOutputValue = activeOutput
            for holder in self.holders where holder.isActive {
                holder.availableOutputsChanged(availableOutputs, activeOutput)
            }
        }
    }

    private func subscribe<T>(to bag: Bag<(T) -> Void>, current: @escaping (ConcurrentManagedAudioSession) -> T) -> Signal<T, NoError> {
        let queue = self.queue
        return Signal { [weak self] subscriber in
            guard let self else {
                return EmptyDisposable
            }
            subscriber.putNext(current(self))
            let index = bag.add({ value in
                subscriber.putNext(value)
            })
            return ActionDisposable {
                queue.async {
                    bag.remove(index)
                }
            }
        } |> runOn(queue)
    }
}
