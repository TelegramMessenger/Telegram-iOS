import Foundation
import Metal
import CoreVideo
import CoreGraphics

#if !targetEnvironment(simulator)

/// Runs the upscaler for one video layer: starts a session (off the main thread) once the video's size has held for
/// half a second, ends it when the size, the factor or the decision changes, and after a processing error keeps it
/// off for `errorBackoff`. A frame is never held back for it: until a session is ready, or when a pool is dry, the
/// frame is drawn without it. Main thread only.
@available(iOS 26.0, macOS 26.0, *)
public final class CallVideoSuperResolutionController {
    public static let errorBackoff: Double = 10.0
    static let statsInterval: Double = 5.0

    private struct SessionKey: Equatable {
        var width: Int
        var height: Int
        var factor: Float
    }

    private let device: MTLDevice
    private let conversion: MTLComputePipelineState
    private let log: (String) -> Void
    private let now: () -> Double
    private let startQueue: DispatchQueue

    private var stableSize = CallVideoStableSize()
    private var session: CallVideoSuperResolutionSession?
    private var startingKey: SessionKey?
    private var startToken: Int = 0
    private var backoffUntil: Double?
    private var offReason: String?
    /// The call screens' debug switch, as the last frame passed it (`CallVideoSuperResolutionDebug`).
    private var isBypassed = false

    private var upscaledCount: Int = 0
    private var drawnWithoutCount: Int = 0
    private var statsStart: Double?

    public init(
        device: MTLDevice,
        conversion: MTLComputePipelineState,
        log: @escaping (String) -> Void,
        now: @escaping () -> Double = { CFAbsoluteTimeGetCurrent() },
        startQueue: DispatchQueue = DispatchQueue.global(qos: .userInitiated)
    ) {
        self.device = device
        self.conversion = conversion
        self.log = log
        self.now = now
        self.startQueue = startQueue
    }

    deinit {
        self.session?.end()
    }

    /// The frame's upscaling work, or nil when it is drawn without the upscaler.
    ///
    /// - Parameter isBypassed: the call screens' debug switch. An upscaled frame is then drawn without the upscaler,
    ///   while its session stays alive (an off decision still ends it), so switching back takes one frame. Bypassed
    ///   frames are not counted in the stats.
    public func prepare(frame: CVPixelBuffer, decision: CallVideoSuperResolutionRule.Decision, isBypassed: Bool = false) -> CallVideoSuperResolutionSession.Prepared? {
        if isBypassed != self.isBypassed {
            self.isBypassed = isBypassed
            self.log(isBypassed ? "bypassed" : "resumed")
        }
        let now = self.now()
        let result = self.prepareFrame(frame, decision: decision, now: now)
        if case .upscale = decision, !isBypassed {
            if result != nil {
                self.upscaledCount += 1
            } else {
                self.drawnWithoutCount += 1
            }
            if let statsStart = self.statsStart {
                if now - statsStart >= CallVideoSuperResolutionController.statsInterval {
                    self.log("upscaled \(self.upscaledCount), drawn without \(self.drawnWithoutCount)")
                    self.upscaledCount = 0
                    self.drawnWithoutCount = 0
                    self.statsStart = now
                }
            } else {
                self.statsStart = now
            }
        }
        return result
    }

    private func prepareFrame(_ frame: CVPixelBuffer, decision: CallVideoSuperResolutionRule.Decision, now: Double) -> CallVideoSuperResolutionSession.Prepared? {
        let factor: Float
        switch decision {
        case let .off(reason):
            self.stop(reason: reason.rawValue)
            return nil
        case let .upscale(value):
            factor = value
        }
        self.offReason = nil
        if self.isBypassed {
            return nil
        }

        let key = SessionKey(width: CVPixelBufferGetWidth(frame), height: CVPixelBufferGetHeight(frame), factor: factor)
        if let session = self.session, (session.width != key.width || session.height != key.height || session.factor != key.factor) {
            self.endSession(reason: session.factor != key.factor && session.width == key.width && session.height == key.height ? "factor" : "size")
        }
        if let startingKey = self.startingKey, startingKey != key {
            self.cancelStart()
        }

        guard let _ = self.stableSize.observe(CGSize(width: key.width, height: key.height), at: now) else {
            return nil
        }
        if let backoffUntil = self.backoffUntil {
            if now < backoffUntil {
                return nil
            }
            self.backoffUntil = nil
        }

        if let session = self.session {
            guard let prepared = session.prepare(frame: frame) else {
                return nil
            }
            prepared.onError = { [weak self, weak session] error in
                DispatchQueue.main.async {
                    // An error from a session already replaced says nothing about the current one.
                    guard let self, let session, self.session === session else {
                        return
                    }
                    self.reportProcessingError(error)
                }
            }
            return prepared
        }
        if self.startingKey == nil {
            self.startSession(key)
        }
        return nil
    }

    /// Ends the session, if any, and any session being started. Idempotent.
    public func stop(reason: String) {
        let hadSession = self.session != nil || self.startingKey != nil
        self.cancelStart()
        if self.session != nil {
            self.endSession(reason: reason)
        } else if hadSession {
            self.log("ended: \(reason)")
        }
        self.offReason = reason
    }

    /// "SR 2× 640×360", "SR starting", "SR off (thermal)".
    public var debugText: String {
        if self.isBypassed && self.offReason == nil {
            if let session = self.session {
                return "SR bypassed (\(CallVideoSuperResolutionReport.factorText(session.factor))× \(session.width)×\(session.height) kept)"
            }
            return "SR bypassed"
        }
        if let session = self.session {
            return "SR \(CallVideoSuperResolutionReport.factorText(session.factor))× \(session.width)×\(session.height)"
        }
        if self.startingKey != nil {
            return "SR starting"
        }
        if let backoffUntil = self.backoffUntil, self.now() < backoffUntil {
            return "SR off (error)"
        }
        if let offReason = self.offReason {
            return "SR off (\(offReason))"
        }
        return "SR waiting"
    }

    func reportProcessingError(_ error: Error) {
        guard self.session != nil else {
            return
        }
        self.log("processing error: \(error)")
        self.endSession(reason: "error")
        self.backoffUntil = self.now() + CallVideoSuperResolutionController.errorBackoff
    }

    private func startSession(_ key: SessionKey) {
        self.startToken += 1
        let token = self.startToken
        self.startingKey = key
        self.log("session start \(key.width)x\(key.height) ×\(CallVideoSuperResolutionReport.factorText(key.factor))")

        let device = self.device
        let conversion = self.conversion
        self.startQueue.async { [weak self] in
            let startTime = CFAbsoluteTimeGetCurrent()
            let result: Result<CallVideoSuperResolutionSession, Error>
            do {
                result = .success(try CallVideoSuperResolutionSession(width: key.width, height: key.height, factor: key.factor, device: device, conversion: conversion))
            } catch let error {
                result = .failure(error)
            }
            let milliseconds = Int((CFAbsoluteTimeGetCurrent() - startTime) * 1000.0)
            DispatchQueue.main.async {
                guard let self, self.startToken == token else {
                    if case let .success(session) = result {
                        session.end()
                    }
                    return
                }
                self.startingKey = nil
                switch result {
                case let .success(session):
                    self.session = session
                    self.log("session ready in \(milliseconds) ms")
                case let .failure(error):
                    self.log("session failed: \(error)")
                    self.backoffUntil = self.now() + CallVideoSuperResolutionController.errorBackoff
                }
            }
        }
    }

    private func cancelStart() {
        if self.startingKey != nil {
            self.startingKey = nil
            self.startToken += 1
        }
    }

    private func endSession(reason: String) {
        guard let session = self.session else {
            return
        }
        self.session = nil
        session.end()
        self.log("ended: \(reason)")
    }
}

#endif
