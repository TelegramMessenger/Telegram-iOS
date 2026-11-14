import Foundation
import WidgetCoreValues
import WidgetRuntimeIOS

extension MessageWidgetCpuLimits {
    /// As WRSession takes them.
    public var session: WRCpuLimits {
        return WRCpuLimits(cpuLimitMs: self.cpuLimitMs, cpuQuotaMs: self.cpuQuotaMs, cpuQuotaWindowMs: self.cpuQuotaWindowMs, cpuKillAfterMs: self.cpuKillAfterMs, mainThreadQuotaMs: self.mainThreadQuotaMs)
    }
}

extension MessageWidgetSelectableText {
    public init(_ exported: WRSelectableText) {
        let count = exported.runs.count / MemoryLayout<WRSelectableRun>.stride
        var records = [WRSelectableRun](repeating: WRSelectableRun(), count: count)
        records.withUnsafeMutableBufferPointer { buffer in
            _ = exported.runs.copyBytes(to: buffer)
        }
        var carets = [Float](repeating: 0.0, count: exported.carets.count / MemoryLayout<Float>.stride)
        carets.withUnsafeMutableBufferPointer { buffer in
            _ = exported.carets.copyBytes(to: buffer)
        }
        let runs: [Run] = records.compactMap { record in
            let first = Int(record.caretIndex)
            let end = first + Int(record.length) + 1
            guard end <= carets.count else {
                return nil
            }
            return Run(start: Int(record.start), length: Int(record.length), box: record.box, carets: carets[first ..< end].map { CGFloat($0) }, transform: record.transform, node: record.node, nodeOffset: Int(record.nodeOffset))
        }
        self.init(text: exported.text as NSString, runs: runs)
    }
}
