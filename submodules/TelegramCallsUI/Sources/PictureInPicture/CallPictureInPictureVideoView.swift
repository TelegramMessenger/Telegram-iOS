import Foundation
import AVKit
import AVFoundation
import CoreMedia
import UIKit
import Display
import SwiftSignalKit
import CallScreen

/// One call video in the Picture in Picture window, on an `AVSampleBufferDisplayLayer`: it keeps rendering while the app
/// is in the background, where Metal may not run. Frames are enqueued only while `isRenderingEnabled` (the window is
/// open); their geometry is tracked always. The video is turned by its resolved rotation, as the call screen turns it, and mirrored as its frames ask
/// (your own front camera). Frames go through `sampleBufferFromPixelBuffer` (`PresentationCall.swift`).
final class CallPictureInPictureVideoView: UIView {
    private final class SampleBufferView: UIView {
        override static var layerClass: AnyClass {
            return AVSampleBufferDisplayLayer.self
        }
    }

    struct Metrics: Equatable {
        var resolution: CGSize
        var rotationAngle: Float
        var followsDeviceOrientation: Bool
        var mirrorDirection: VideoSourceOutput.MirrorDirection
        var sourceId: Int
    }

    private let videoContainerView: UIView
    private let sampleBufferView: SampleBufferView

    /// The current frame's geometry; nil until a frame of the current source has been shown.
    private(set) var metrics: Metrics?
    private var videoDisposable: Disposable?

    /// Called when `metrics` changes: the first frame of a source, or a new size, rotation or mirroring.
    var onMetricsUpdated: (() -> Void)?

    var isRenderingEnabled: Bool = false {
        didSet {
            if self.isRenderingEnabled != oldValue {
                self.updateContents()
            }
        }
    }
    var video: VideoSource? {
        didSet {
            if self.video !== oldValue {
                self.videoDisposable?.dispose()
                self.videoDisposable = nil
                // Never show the previous source's last frame as the new one's.
                (self.sampleBufferView.layer as? AVSampleBufferDisplayLayer)?.flushAndRemoveImage()
                if self.metrics != nil {
                    self.metrics = nil
                    self.onMetricsUpdated?()
                }
                if let video = self.video {
                    self.videoDisposable = video.addOnUpdated({ [weak self] in
                        guard let self else {
                            return
                        }
                        self.updateContents()
                    })
                }
                self.updateContents()
            }
        }
    }

    override init(frame: CGRect) {
        self.videoContainerView = UIView()
        self.sampleBufferView = SampleBufferView()

        super.init(frame: frame)

        self.backgroundColor = .black
        self.clipsToBounds = true

        self.videoContainerView.addSubview(self.sampleBufferView)
        self.addSubview(self.videoContainerView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.videoDisposable?.dispose()
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        self.updateLayout(size: self.bounds.size)
    }

    /// Tracks the current frame's geometry on every frame, so that the window asks for the video's aspect before it
    /// opens; enqueues the frame only while rendering.
    private func updateContents() {
        guard let video = self.video, let currentOutput = video.currentOutput else {
            return
        }
        let metrics = Metrics(resolution: currentOutput.resolution, rotationAngle: currentOutput.rotationAngle, followsDeviceOrientation: currentOutput.followsDeviceOrientation, mirrorDirection: currentOutput.mirrorDirection, sourceId: currentOutput.sourceId)
        let metricsUpdated = self.metrics != metrics
        if metricsUpdated {
            self.metrics = metrics
            self.updateLayout(size: self.bounds.size)
        }

        if self.isRenderingEnabled, let pixelBuffer = currentOutput.dataBuffer.pixelBuffer, let layer = self.sampleBufferView.layer as? AVSampleBufferDisplayLayer, let sampleBuffer = sampleBufferFromPixelBuffer(pixelBuffer: pixelBuffer) {
            // A display layer can fail across a trip to the background; it then shows nothing until flushed.
            if layer.status == .failed {
                layer.flush()
            }
            layer.enqueue(sampleBuffer)
        }

        if metricsUpdated {
            self.onMetricsUpdated?()
        }
    }

    /// The angle the current video is turned by in the window. The system window turns with the device, so its surface
    /// orientation is the interface equivalent of the device orientation (landscapeLeft on one enum is landscapeRight
    /// on the other, per UIOrientation.h), and the body orientation handed to the resolver is that same position, so a
    /// remote frame is shown as sent.
    static func resolvedRotationAngle(metrics: Metrics) -> Float {
        let interfaceOrientation = interfaceOrientationMatching(UIDevice.current.orientation)
        let deviceOrientation = deviceOrientationMatching(interfaceOrientation)
        return resolveCallVideoRotationAngle(angle: metrics.rotationAngle, followsDeviceOrientation: metrics.followsDeviceOrientation, interfaceOrientation: interfaceOrientation, deviceOrientation: deviceOrientation)
    }

    private func updateLayout(size: CGSize) {
        if size.width.isZero || size.height.isZero {
            return
        }
        guard let metrics = self.metrics else {
            return
        }

        let resolvedRotationAngle = CallPictureInPictureVideoView.resolvedRotationAngle(metrics: metrics)

        let rotatedResolution = CallPictureInPictureAspect.preferredContentSize(resolution: metrics.resolution, resolvedRotationAngle: resolvedRotationAngle)
        let videoIsRotated = CallPictureInPictureAspect.isQuarterTurn(resolvedRotationAngle)

        var videoSize = rotatedResolution.aspectFitted(size)
        let boundingAspectRatio = size.width / size.height
        let videoAspectRatio = videoSize.width / videoSize.height
        let isFillingBounds = abs(boundingAspectRatio - videoAspectRatio) < 0.15
        if isFillingBounds {
            videoSize = rotatedResolution.aspectFilled(size)
        }

        let rotatedBoundingSize = videoIsRotated ? CGSize(width: size.height, height: size.width) : size
        let rotatedVideoSize = videoIsRotated ? CGSize(width: videoSize.height, height: videoSize.width) : videoSize

        let videoFrame = rotatedVideoSize.centered(around: CGPoint(x: rotatedBoundingSize.width * 0.5, y: rotatedBoundingSize.height * 0.5))

        self.videoContainerView.center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        self.videoContainerView.bounds = CGRect(origin: CGPoint(), size: rotatedBoundingSize)
        self.videoContainerView.transform = CGAffineTransformMakeRotation(CGFloat(resolvedRotationAngle))

        self.sampleBufferView.center = videoFrame.center
        self.sampleBufferView.bounds = CGRect(origin: CGPoint(), size: videoFrame.size)
        // Mirroring is in the frame's own space, inside the rotation.
        self.sampleBufferView.transform = CGAffineTransform(
            scaleX: metrics.mirrorDirection.contains(.horizontal) ? -1.0 : 1.0,
            y: metrics.mirrorDirection.contains(.vertical) ? -1.0 : 1.0
        )
    }
}
