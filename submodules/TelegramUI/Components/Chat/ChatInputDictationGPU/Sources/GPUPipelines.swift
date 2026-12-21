import Foundation
import Metal

/// Compute pipelines for one shader library, each kernel compiled once a process: tinylid's classifier and tinyasr's
/// encoder share their GEMMs and the weights' dequantization, and a message's tap builds both side by side. When the
/// shaders aren't in the system's cache (after an install or an update) each compile takes long (tinylid's eight took
/// ~250 ms one after the other on the MacBook Neo's A18 Pro, 2026-12-04): asked at once, the missing kernels compile
/// concurrently, and a kernel another build is compiling is waited for, not compiled again.
public final class GPUPipelines: @unchecked Sendable {
    public let library: MTLLibrary
    private let device: MTLDevice

    private enum Slot {
        case compiling
        case ready(MTLComputePipelineState)
        case failed(String)
    }
    private let condition = NSCondition()
    // `condition` only.
    private var slots: [String: Slot] = [:]
    private var compileCount = 0

    public init(device: MTLDevice, library: MTLLibrary) {
        self.device = device
        self.library = library
    }

    private static let sharedLock = NSLock()
    private static var sharedOnes: [String: GPUPipelines] = [:]

    /// The app's, for a device and a library file: made once (the library loaded then), kept for the process.
    public static func shared(device: MTLDevice, libraryURL: URL) throws -> GPUPipelines {
        let key = "\(device.registryID) \(libraryURL.standardizedFileURL.path)"
        GPUPipelines.sharedLock.lock()
        defer {
            GPUPipelines.sharedLock.unlock()
        }
        if let made = GPUPipelines.sharedOnes[key] {
            return made
        }
        let made = GPUPipelines(device: device, library: try device.makeLibrary(URL: libraryURL))
        GPUPipelines.sharedOnes[key] = made
        return made
    }

    /// Kernels compiled so far (tests).
    public var compiles: Int {
        self.condition.lock()
        defer {
            self.condition.unlock()
        }
        return self.compileCount
    }

    /// The pipelines for `names`: compiled ones at once, the missing ones compiled concurrently, ones another caller is
    /// compiling waited for. Throws when one can't be made (a kernel the library lacks, a compile error); a failed
    /// kernel is tried again at the next ask.
    public func pipelines(_ names: [String]) throws -> [String: MTLComputePipelineState] {
        self.condition.lock()
        var mine: [String] = []
        for name in Set(names) {
            switch self.slots[name] {
            case .none, .failed?:
                self.slots[name] = .compiling
                mine.append(name)
            case .compiling?, .ready?:
                break
            }
        }
        self.condition.unlock()

        if !mine.isEmpty {
            final class Result: @unchecked Sendable {
                var slots: [Slot]
                init(_ count: Int) {
                    self.slots = Array(repeating: .compiling, count: count)
                }
            }
            let results = Result(mine.count)
            let library = self.library
            let device = self.device
            DispatchQueue.concurrentPerform(iterations: mine.count) { i in
                guard let function = library.makeFunction(name: mine[i]) else {
                    results.slots[i] = .failed("no kernel \(mine[i])")
                    return
                }
                do {
                    results.slots[i] = .ready(try device.makeComputePipelineState(function: function))
                } catch {
                    results.slots[i] = .failed("\(mine[i]): \(error)")
                }
            }
            self.condition.lock()
            for (i, name) in mine.enumerated() {
                self.slots[name] = results.slots[i]
                if case .ready = results.slots[i] {
                    self.compileCount += 1
                }
            }
            self.condition.broadcast()
            self.condition.unlock()
        }

        self.condition.lock()
        defer {
            self.condition.unlock()
        }
        var made: [String: MTLComputePipelineState] = [:]
        for name in names {
            while case .compiling? = self.slots[name] {
                self.condition.wait()
            }
            switch self.slots[name] {
            case let .ready(pipeline)?:
                made[name] = pipeline
            case let .failed(why)?:
                throw GPUPipelinesError(description: why)
            case .compiling?, .none:
                throw GPUPipelinesError(description: "no pipeline \(name)")
            }
        }
        return made
    }
}

public struct GPUPipelinesError: Error, CustomStringConvertible {
    public let description: String
}
