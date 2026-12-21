import CoreVideo
import Foundation
import DualRoundVideoModel
import Vision

/// Spots reaction signs in camera frames with Vision (on device, ~11 frames a second for all cameras together,
/// off the capture queue): hand signs from the hand pose — 👍 👎 ✌️ 🤘 👌 👋, and with both hands 🫶 🙏 — and a
/// big laugh 😂 from the face's landmarks (`ReactionSigns` has the geometry). A sign fires
/// once it has been held for a moment, and the same sign again only after it has been let go.
/// The models load with the first frame offered (seconds on an older phone), so nothing is loaded while it is off.
final class ReactionGestureDetector {
    struct Detection {
        let kind: DualRoundVideoReaction.Kind
        let camera: DualCameraPosition
        /// Where it bursts from — the hand, or the mouth — in the camera picture (0…1, y down).
        let point: CGPoint
        let imageSize: CGSize
        /// Host time of the frame.
        let time: Double
    }

    /// Main queue.
    var onSign: ((Detection) -> Void)?

    /// Seconds between analysed frames (all cameras together: they take turns).
    private static let interval = 0.09
    /// Gone this long (from every camera) before the same sign can count again.
    private static let releaseTime = 0.5
    /// One missed frame doesn't break a hold.
    private static let gapTolerance = 0.3
    /// Between any two reactions (each plays for a few seconds).
    private static let cooldown = 1.0
    /// Hands smaller than this (of the picture's shorter side) are too far away to count.
    private static let minimumPalm: CGFloat = 0.04

    /// Held this long (in one camera) before it counts: an open hand or a face a little longer, as they are
    /// shown by chance more easily.
    private static func holdTime(_ kind: DualRoundVideoReaction.Kind) -> Double {
        switch kind {
        case .laugh, .wow:
            return 0.45
        case .wave:
            return 0.3
        case .heartHands, .pray:
            return 0.2
        case .like, .dislike, .peace, .rock, .ok:
            return 0.16
        }
    }

    private let queue = DispatchQueue(label: "org.telegram.dual-video.gestures", qos: .userInitiated)
    private let hands: VNDetectHumanHandPoseRequest = {
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 2
        return request
    }()
    private let faces = VNDetectFaceLandmarksRequest()

    // Capture queue (under the lock).
    private let lock = NSLock()
    private var isBusy = false
    private var lastAnalysis: Double = -.greatestFiniteMagnitude
    private var lastCamera: DualCameraPosition?
    private var lastOffers: [DualCameraPosition: Double] = [:]

    private var enabled = true
    private var demoing = false

    /// Off: frames are not analysed at all.
    var isEnabled: Bool {
        get {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.enabled
        }
        set {
            self.lock.lock()
            self.enabled = newValue
            self.lock.unlock()
        }
    }

    /// Looking for signs for a demo of them (the paywall's), whether or not they are switched on.
    var isDemoing: Bool {
        get {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.demoing
        }
        set {
            self.lock.lock()
            self.demoing = newValue
            self.lock.unlock()
        }
    }

    // Detector queue.
    private struct Hold {
        var kind: DualRoundVideoReaction.Kind
        var since: Double
        var lastSeen: Double
    }
    private var holds: [DualCameraPosition: Hold] = [:]
    private var lastSeen: [DualRoundVideoReaction.Kind: Double] = [:]
    /// Fired, and not let go of since.
    private var spent: Set<DualRoundVideoReaction.Kind> = []
    private var lastFired: Double = -.greatestFiniteMagnitude
    /// Each camera's mouth at rest (its width, over the face's): a laugh is wider than that.
    private var restingMouth: [DualCameraPosition: CGFloat] = [:]
    #if DEBUG
    private static let logsSigns = UserDefaults.standard.bool(forKey: "DVMDebugGestures")
    #endif

    /// Capture queue: analyses the frame if the detector is free and it is this camera's turn. The picture must
    /// be upright (as shown).
    func offer(_ pixelBuffer: CVPixelBuffer, camera: DualCameraPosition, time: Double) {
        self.lock.lock()
        guard self.enabled || self.demoing else {
            self.lock.unlock()
            return
        }
        self.lastOffers[camera] = time
        let otherIsWaiting = self.lastCamera == camera && (self.lastOffers[camera.other].map { time - $0 < 0.15 } ?? false)
        guard !self.isBusy, time - self.lastAnalysis >= Self.interval || time < self.lastAnalysis, !otherIsWaiting else {
            self.lock.unlock()
            return
        }
        self.isBusy = true
        self.lastAnalysis = time
        self.lastCamera = camera
        self.lock.unlock()

        self.queue.async {
            let size = CGSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
            var found: (kind: DualRoundVideoReaction.Kind, point: CGPoint)?
            do {
                try VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:]).perform([self.hands, self.faces])
                found = self.sign(in: size, camera: camera)
            } catch {
                #if DEBUG
                DebugLog.print("gestures failed: \(error)")
                #endif
            }
            self.update(found: found, camera: camera, size: size, time: time)
            self.lock.lock()
            self.isBusy = false
            self.lock.unlock()
        }
    }

    // MARK: Detector queue

    /// The frame's sign: both hands together first (each of them alone might look like another sign), then
    /// either hand (the nearer first), then the face. The point is in pixels, y up.
    private func sign(in size: CGSize, camera: DualCameraPosition) -> (kind: DualRoundVideoReaction.Kind, point: CGPoint)? {
        let minimumPalm = Self.minimumPalm * min(size.width, size.height)
        let hands = (self.hands.results ?? []).compactMap { ReactionSigns.Hand($0, size: size) }.sorted(by: { $0.palm > $1.palm })
        var found: (kind: DualRoundVideoReaction.Kind, point: CGPoint)?
        if hands.count >= 2 {
            found = ReactionSigns.sign(hands[0], hands[1], minimumPalm: minimumPalm)
        }
        if found == nil {
            for hand in hands {
                if let sign = ReactionSigns.sign(hand, minimumPalm: minimumPalm) {
                    found = sign
                    break
                }
            }
        }
        // The biggest face (the nearest).
        let face = (self.faces.results ?? []).max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height })
        var mouth: ReactionSigns.Mouth?
        if let face, face.boundingBox.width * size.width > 0.15 * min(size.width, size.height) {
            mouth = ReactionSigns.Mouth(face, size: size)
        }
        if let mouth {
            if found == nil, let kind = ReactionSigns.expression(mouth, restingWidth: self.restingMouth[camera]) {
                found = (kind, mouth.centre)
            }
            // A closed mouth that isn't stretched in a smile teaches the face's resting width (slowly).
            let rest = self.restingMouth[camera] ?? mouth.width
            if mouth.opening < 0.03, mouth.width < rest * 1.1 {
                self.restingMouth[camera] = rest + (mouth.width - rest) * 0.1
            }
        }
        #if DEBUG
        if Self.logsSigns {
            let handText = hands.map { hand -> String in
                let states = ReactionSigns.Finger.allCases.map { finger -> String in
                    switch hand.state(finger) {
                    case .extended:
                        return "+"
                    case .curled:
                        return "-"
                    case .unknown:
                        return "?"
                    }
                }.joined()
                return "\(states)\(hand.thumbOut ? "T" : "t") palm \(Int(hand.palm))"
            }.joined(separator: ", ")
            let mouthText = mouth.map { String(format: "open %.3f wide %.3f/%.3f lift %+.3f", $0.opening, $0.width, self.restingMouth[camera] ?? 0.0, $0.lift) } ?? "no face"
            DebugLog.print("signs \(camera): hands [\(handText)] mouth \(mouthText) → \(found.map { $0.kind.emoji } ?? "–")")
        }
        #endif
        return found
    }

    private func update(found: (kind: DualRoundVideoReaction.Kind, point: CGPoint)?, camera: DualCameraPosition, size: CGSize, time: Double) {
        if let found {
            self.lastSeen[found.kind] = time
            var hold = Hold(kind: found.kind, since: time, lastSeen: time)
            if let current = self.holds[camera], current.kind == found.kind, time - current.lastSeen <= Self.gapTolerance {
                hold.since = current.since
            }
            self.holds[camera] = hold
            if !self.spent.contains(found.kind), time - hold.since >= Self.holdTime(found.kind), time - self.lastFired >= Self.cooldown {
                self.spent.insert(found.kind)
                self.lastFired = time
                let point = CGPoint(x: found.point.x / max(size.width, 1.0), y: 1.0 - found.point.y / max(size.height, 1.0))
                let detection = Detection(kind: found.kind, camera: camera, point: point, imageSize: size, time: time)
                #if DEBUG
                DebugLog.print("reaction \(found.kind.emoji) from \(camera)")
                #endif
                DispatchQueue.main.async {
                    self.onSign?(detection)
                }
            }
        } else if let current = self.holds[camera], time - current.lastSeen > Self.gapTolerance {
            self.holds[camera] = nil
        }
        // A sign counts again once it has been let go of (in every camera).
        self.spent = self.spent.filter { kind in
            (self.lastSeen[kind].map { time - $0 } ?? .greatestFiniteMagnitude) <= Self.releaseTime
        }
    }
}
