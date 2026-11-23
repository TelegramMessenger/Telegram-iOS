import Foundation

/// What this device can run.
public enum DictationDeviceCapability {
    /// Whether tinyasr can run here as dictation needs: the CPU has the int8 dot product (`dotprod`, the A13 class and
    /// later). Without it tinyasr runs a plain-NEON integer kernel (since `054bd19`; before, floats at 2.5x the time),
    /// about 1.4x the `dotprod` time on the host (`third-party/tinyasr/CLAUDE.md`); until that is measured on such a
    /// phone, dictation in tinyasr's languages is not offered there (Apple's recognizer is never used for them).
    public static let supportsTinyASR: Bool = {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.optional.arm.FEAT_DotProd", &value, &size, nil, 0) == 0 else {
            return false
        }
        return value == 1
    }()

    /// tinyasr's beam width for its full-context passes (the guide: 2 on low-end devices, 4 elsewhere). iOS has no device
    /// tiering; every device that runs tinyasr has `dotprod`, so 2 is only for one without it.
    public static let beamWidth: UInt32 = DictationDeviceCapability.supportsTinyASR ? 4 : 2

    /// How many of tinyasr's tasks run at once (`TinyASRModels(threads:)`, capped there): the performance cores
    /// (`hw.perflevel0.physicalcpu`; 2 on an iPhone), as tinyasr.h advises for Apple: a step waits for its slowest part,
    /// so more at once than the fast cores would spill onto efficiency cores. GCD still picks the cores. 1 (no
    /// splitting) when the count can't be read.
    public static let tinyASRThreads: Int = {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.perflevel0.physicalcpu", &value, &size, nil, 0) == 0 else {
            return 1
        }
        return max(1, Int(value))
    }()
}
