import UIKit

/// The proof that keyframes recorded on a glass shape's own layer drive native glass and its container's merge on the
/// render server (News keyframe scrolling, plan task 1): an "island" and a "drop" in one glass container; every 3 s the
/// drop's `position`, `bounds` and private `cornerRadii` are captured at 30 sizes as a recording would capture them
/// (laid out, read back), installed as `.linear` keyframes with the model parked at the end, and the main thread is
/// then blocked for 800 ms, so nothing but the render server can move the drop. Opened by `-glassRecordingProof`.
///
/// `-glassProofRoundedRect` builds the drop as `GlassBackgroundView` does for `.roundedRect` (News's refresh drop): the
/// glass view two plain views deep, its shape its layer's `cornerRadius` alone, and records every layer under the drop
/// as `MotionBake` does (position, bounds, cornerRadius, cornerRadii; only the keys that change).
@available(iOS 26.0, *)
final class GlassRecordingProofViewController: UIViewController {
    private let container = UIVisualEffectView(effect: UIGlassContainerEffect())
    private let island = UIVisualEffectView(effect: UIGlassEffect())
    private let drop = UIVisualEffectView(effect: UIGlassEffect())
    /// The `.roundedRect` drop: host → params → glass, as `GlassBackgroundView` nests its native view.
    private let dropHost = UIView()
    private let dropParams = UIView()
    private let dropGlass = UIVisualEffectView(effect: UIGlassEffect())
    private let roundedRect = ProcessInfo.processInfo.arguments.contains("-glassProofRoundedRect")
    private var timer: Timer?
    private var cycle = 0

    private static let islandFrame = CGRect(x: 121.0, y: 140.0, width: 160.0, height: 44.0)
    private static let endDiameter: CGFloat = 56.0
    private static let travel: CGFloat = 8.0
    private static let duration: CFTimeInterval = 1.2
    private static let sampleCount = 30

    override func viewDidLoad() {
        super.viewDidLoad()
        // A striped backdrop, so the glass refracts something.
        let colors: [UIColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemTeal, .systemBlue, .systemPurple]
        for index in 0 ..< 28 {
            let stripe = UIView(frame: CGRect(x: 0.0, y: CGFloat(index) * 32.0, width: 1000.0, height: 16.0))
            stripe.backgroundColor = colors[index % colors.count]
            self.view.addSubview(stripe)
        }
        self.view.backgroundColor = .white
        self.container.frame = CGRect(x: 0.0, y: 0.0, width: 402.0, height: 500.0)
        self.view.addSubview(self.container)
        self.island.cornerConfiguration = .capsule()
        self.drop.cornerConfiguration = .capsule()
        self.island.frame = Self.islandFrame
        self.container.contentView.addSubview(self.island)
        if self.roundedRect {
            self.dropHost.addSubview(self.dropParams)
            self.dropParams.addSubview(self.dropGlass)
            self.container.contentView.addSubview(self.dropHost)
            self.layOutRoundedRectDrop(progress: 0.0)
        } else {
            self.container.contentView.addSubview(self.drop)
            self.drop.frame = self.dropFrame(progress: 0.0)
        }
    }

    /// As `GlassBackgroundView.update(size:cornerRadius:…)` lays out a `.roundedRect` glass, then laid out.
    private func layOutRoundedRectDrop(progress: CGFloat) {
        let frame = self.dropFrame(progress: progress)
        self.dropHost.frame = frame
        self.dropParams.frame = CGRect(origin: CGPoint(), size: frame.size)
        self.dropGlass.frame = CGRect(origin: CGPoint(), size: frame.size)
        self.dropGlass.layer.cornerRadius = frame.width * 0.5
        self.dropHost.layoutIfNeeded()
    }

    /// Every layer under the drop host, as `MotionBakeLayerRecorder` walks it (sublayers and masks).
    private func roundedRectLayers() -> [CALayer] {
        var result: [CALayer] = []
        var stack: [CALayer] = [self.dropHost.layer]
        while let layer = stack.popLast() {
            result.append(layer)
            stack.append(contentsOf: layer.sublayers ?? [])
            if let mask = layer.mask {
                stack.append(mask)
            }
        }
        return result
    }

    /// The `.roundedRect` cycle: every layer's keys captured at each sample, keyframes for those that change.
    private func playRoundedRectOnce(growing: Bool) {
        struct Track {
            let layer: CALayer
            var values: [String: [Any]] = [:]
        }
        let keyPaths = ["position", "bounds", "cornerRadius", "cornerRadii"]
        var tracks: [ObjectIdentifier: Track] = [:]
        var keyTimes: [NSNumber] = []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for index in 0 ..< Self.sampleCount {
            let fraction = CGFloat(index) / CGFloat(Self.sampleCount - 1)
            self.layOutRoundedRectDrop(progress: growing ? fraction : 1.0 - fraction)
            for layer in self.roundedRectLayers() {
                let id = ObjectIdentifier(layer)
                var track = tracks[id] ?? Track(layer: layer)
                for keyPath in keyPaths {
                    let value: Any
                    switch keyPath {
                    case "position": value = NSValue(cgPoint: layer.position)
                    case "bounds": value = NSValue(cgRect: layer.bounds)
                    case "cornerRadius": value = NSNumber(value: Double(layer.cornerRadius))
                    default: value = layer.value(forKey: "cornerRadii") ?? NSNull()
                    }
                    track.values[keyPath, default: []].append(value)
                }
                tracks[id] = track
            }
            keyTimes.append(NSNumber(value: Double(fraction)))
        }
        let beginTime = self.dropHost.layer.convertTime(CACurrentMediaTime(), from: nil) + 1.0 / 60.0
        var installed: [String: Int] = [:]
        for track in tracks.values {
            for keyPath in keyPaths {
                guard let values = track.values[keyPath], values.count == Self.sampleCount, let first = values.first as? NSObject else {
                    continue
                }
                // Only keys that change, as a recording installs them; a layer missing at some sample is skipped.
                guard values.contains(where: { !(($0 as? NSObject)?.isEqual(first) ?? false) }), !values.contains(where: { $0 is NSNull }) else {
                    continue
                }
                let animation = CAKeyframeAnimation(keyPath: keyPath)
                animation.values = values
                animation.keyTimes = keyTimes
                animation.calculationMode = .linear
                animation.duration = Self.duration
                animation.beginTime = beginTime
                animation.fillMode = .both
                track.layer.add(animation, forKey: "glassProof.\(keyPath)")
                installed[keyPath, default: 0] += 1
            }
        }
        CATransaction.commit()
        NSLog("[GlassProof] roundedRect cycle %d %@: %d layers, animated keys %@", self.cycle, growing ? "grow" : "shrink", tracks.count, installed.sorted(by: { $0.key < $1.key }).map { "\($0.key)x\($0.value)" }.joined(separator: " "))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            usleep(800_000)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // One cycle every 3 s, the first after 0.5 s: each 1.2 s motion ends long before the next begins.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else {
                return
            }
            self.playOnce()
            self.timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true, block: { [weak self] _ in
                self?.playOnce()
            })
        }
    }

    /// The refresh drop's own path (`NewsRefreshModel`'s `pullTop`): it starts inside the island's bottom edge, its top at
    /// minus its diameter, so the two merge, and rises out to `travel` below the island at `endDiameter`.
    private func dropFrame(progress: CGFloat) -> CGRect {
        let diameter = max(0.01, Self.endDiameter * progress)
        let top = Self.islandFrame.maxY - diameter + (Self.travel + diameter) * progress
        return CGRect(x: Self.islandFrame.midX - diameter * 0.5, y: top, width: diameter, height: diameter)
    }

    private func playOnce() {
        self.cycle += 1
        // Alternate the direction, so each cycle starts where the last one parked.
        let growing = self.cycle % 2 == 1
        if self.roundedRect {
            self.playRoundedRectOnce(growing: growing)
            return
        }
        var positions: [NSValue] = []
        var bounds: [NSValue] = []
        var radii: [Any] = []
        var keyTimes: [NSNumber] = []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for index in 0 ..< Self.sampleCount {
            let fraction = CGFloat(index) / CGFloat(Self.sampleCount - 1)
            let progress = growing ? fraction : 1.0 - fraction
            // As a recording captures a vertex: the pass writes the pose, the view is laid out, the layer is read.
            self.drop.frame = self.dropFrame(progress: progress)
            self.drop.layoutIfNeeded()
            positions.append(NSValue(cgPoint: self.drop.layer.position))
            bounds.append(NSValue(cgRect: self.drop.layer.bounds))
            radii.append(self.drop.layer.value(forKey: "cornerRadii") ?? NSNull())
            keyTimes.append(NSNumber(value: Double(fraction)))
        }
        // The model rests at the last sample (the drawn pose once the animations end).
        let layer = self.drop.layer
        let beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + 1.0 / 60.0
        for (keyPath, values) in [("position", positions as [Any]), ("bounds", bounds as [Any]), ("cornerRadii", radii)] {
            let animation = CAKeyframeAnimation(keyPath: keyPath)
            animation.values = values
            animation.keyTimes = keyTimes
            animation.calculationMode = .linear
            animation.duration = Self.duration
            animation.beginTime = beginTime
            animation.fillMode = .both
            layer.add(animation, forKey: "glassProof.\(keyPath)")
        }
        CATransaction.commit()
        NSLog("[GlassProof] cycle %d %@ radii captured: %@", self.cycle, growing ? "grow" : "shrink", radii.first.map { "\($0)" } ?? "none")
        // After the commit (the next turn), hold the main thread: only the render server can move the drop.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            usleep(800_000)
        }
    }
}
