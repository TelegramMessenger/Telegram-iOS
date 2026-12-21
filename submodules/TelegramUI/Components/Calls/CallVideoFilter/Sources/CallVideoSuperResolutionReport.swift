import Foundation
import Metal
import CoreVideo
import CoreMedia
#if !targetEnvironment(simulator)
import VideoToolbox
#endif

/// What this device's upscaler (VTLowLatencySuperResolutionScaler) can do: support, factors for the sizes calls send,
/// pixel formats, the session start and the time per frame. Debug Settings ▸ "Calls: video upscaler report" shows it;
/// support differs per device and iOS version.
public enum CallVideoSuperResolutionReport {
    /// Blocks for a second or two (it loads the model and processes frames); never call it on the main thread.
    public static func run(device: MTLDevice) -> String {
        #if targetEnvironment(simulator)
        return "The upscaler is not available on the simulator."
        #else
        if #available(iOS 26.0, macOS 26.0, *) {
            return runAvailable(device: device)
        } else {
            return "The upscaler needs iOS 26."
        }
        #endif
    }

    #if !targetEnvironment(simulator)
    @available(iOS 26.0, macOS 26.0, *)
    private static func runAvailable(device: MTLDevice) -> String {
        typealias Configuration = VTLowLatencySuperResolutionScalerConfiguration
        var lines: [String] = []
        lines.append("isSupported: \(Configuration.isSupported)")
        if !Configuration.isSupported {
            return lines.joined(separator: "\n")
        }
        lines.append("dimensions: \(dimensionsText(Configuration.minimumDimensions))...\(dimensionsText(Configuration.maximumDimensions))")
        let sizes: [(Int, Int)] = [(192, 108), (320, 180), (180, 320), (480, 270), (636, 358), (640, 360), (360, 640), (960, 540), (1280, 720), (720, 1280), (836, 1192)]
        for (width, height) in sizes {
            let factors = Configuration.supportedScaleFactors(frameWidth: width, frameHeight: height)
            lines.append("\(width)x\(height): \(factors.map { factorText($0) }.joined(separator: ", "))")
        }

        guard let queue = device.makeCommandQueue() else {
            lines.append("no command queue")
            return lines.joined(separator: "\n")
        }
        for (width, height, factor) in [(320, 180, Float(2.0)), (320, 180, Float(4.0)), (640, 360, Float(2.0))] {
            guard Configuration.supportedScaleFactors(frameWidth: width, frameHeight: height).contains(factor) else {
                lines.append("\(width)x\(height) ×\(factorText(factor)): not supported")
                continue
            }
            lines.append(measure(width: width, height: height, factor: factor, queue: queue))
        }
        return lines.joined(separator: "\n")
    }

    @available(iOS 26.0, macOS 26.0, *)
    private static func measure(width: Int, height: Int, factor: Float, queue: MTLCommandQueue) -> String {
        let configuration = VTLowLatencySuperResolutionScalerConfiguration(frameWidth: width, frameHeight: height, scaleFactor: factor)
        let formats = configuration.supportedPixelFormats.map { fourCharacterCode($0) }.joined(separator: ",")
        let processor = VTFrameProcessor()
        let startTime = CFAbsoluteTimeGetCurrent()
        do {
            try processor.startSession(configuration: configuration)
        } catch let error {
            return "\(width)x\(height) ×\(factorText(factor)) [\(formats)]: session failed: \(error)"
        }
        let startMilliseconds = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
        defer {
            processor.endSession()
        }

        guard let format = configuration.supportedPixelFormats.first,
              let source = makePixelBuffer(width: width, height: height, format: format, attributes: configuration.sourcePixelBufferAttributes),
              let destination = makePixelBuffer(width: Int(Float(width) * factor), height: Int(Float(height) * factor), format: format, attributes: configuration.destinationPixelBufferAttributes) else {
            return "\(width)x\(height) ×\(factorText(factor)) [\(formats)]: start \(Int(startMilliseconds)) ms, no buffers"
        }

        var times: [Double] = []
        for i in 0 ..< 25 {
            guard let sourceFrame = VTFrameProcessorFrame(buffer: source, presentationTimeStamp: CMTime(value: CMTimeValue(i), timescale: 30)),
                  let destinationFrame = VTFrameProcessorFrame(buffer: destination, presentationTimeStamp: CMTime(value: CMTimeValue(i), timescale: 30)),
                  let commandBuffer = queue.makeCommandBuffer() else {
                break
            }
            let parameters = VTLowLatencySuperResolutionScalerParameters(sourceFrame: sourceFrame, destinationFrame: destinationFrame)
            let frameStart = CFAbsoluteTimeGetCurrent()
            processor.process(with: commandBuffer, parameters: parameters)
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
            if let error = commandBuffer.error {
                return "\(width)x\(height) ×\(factorText(factor)) [\(formats)]: start \(Int(startMilliseconds)) ms, frame error \(error)"
            }
            times.append((CFAbsoluteTimeGetCurrent() - frameStart) * 1000.0)
        }
        let sorted = times.dropFirst(5).sorted()
        let median = sorted.isEmpty ? 0.0 : sorted[sorted.count / 2]
        return "\(width)x\(height) ×\(factorText(factor)) [\(formats)]: start \(Int(startMilliseconds)) ms, frame median \(String(format: "%.2f", median)) ms"
    }

    private static func makePixelBuffer(width: Int, height: Int, format: OSType, attributes: [String: Any]) -> CVPixelBuffer? {
        var bufferAttributes = attributes
        bufferAttributes[kCVPixelBufferWidthKey as String] = width
        bufferAttributes[kCVPixelBufferHeightKey as String] = height
        bufferAttributes[kCVPixelBufferPixelFormatTypeKey as String] = format
        bufferAttributes[kCVPixelBufferIOSurfacePropertiesKey as String] = [:] as [String: Any]
        bufferAttributes[kCVPixelBufferMetalCompatibilityKey as String] = true
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, format, bufferAttributes as CFDictionary, &pixelBuffer)
        return pixelBuffer
    }

    private static func dimensionsText(_ dimensions: CMVideoDimensions?) -> String {
        guard let dimensions else {
            return "?"
        }
        return "\(dimensions.width)x\(dimensions.height)"
    }
    #endif

    static func factorText(_ factor: Float) -> String {
        return factor == factor.rounded() ? "\(Int(factor))" : "\(factor)"
    }

    static func fourCharacterCode(_ value: OSType) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((value >> UInt32($0)) & 0xff) }
        return String(bytes: bytes, encoding: .ascii) ?? "\(value)"
    }
}
