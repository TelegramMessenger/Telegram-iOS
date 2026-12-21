import Foundation
import CoreGraphics

// The size limit slider's scale (Auto-Download's video and file limits, Save to Photos' size): piecewise linear between
// these sizes, 512 KB at the start of the track and 1.5 GB at its end.
private let autodownloadSizeValues: [(CGFloat, Int64)] = [
    (0.000, 512 * 1024),
    (0.257, 1024 * 1024),
    (0.520, 10 * 1024 * 1024),
    (0.763, 100 * 1024 * 1024),
    (1.000, 1536 * 1024 * 1024)
]

func autodownloadSizeSliderPosition(size: Int64) -> CGFloat {
    for i in 1 ..< autodownloadSizeValues.count {
        let (previousValue, previousValueSize) = autodownloadSizeValues[i - 1]
        let (value, valueSize) = autodownloadSizeValues[i]
        if valueSize > size {
            return previousValue + CGFloat(size - previousValueSize) / CGFloat(valueSize - previousValueSize) * (value - previousValue)
        } else if previousValueSize == size {
            return previousValue
        } else if valueSize == size || i == autodownloadSizeValues.count - 1 {
            return value
        }
    }
    return 0.0
}

func autodownloadSize(sliderPosition: CGFloat) -> Int64 {
    for i in 1 ..< autodownloadSizeValues.count {
        let (previousValue, previousValueSize) = autodownloadSizeValues[i - 1]
        let (value, valueSize) = autodownloadSizeValues[i]
        if value > sliderPosition {
            let delta = (sliderPosition - previousValue) / (value - previousValue) * CGFloat(valueSize - previousValueSize)
            return previousValueSize + Int64(delta)
        } else if previousValue == sliderPosition {
            return previousValueSize
        } else if value == sliderPosition || i == autodownloadSizeValues.count - 1 {
            return valueSize
        }
    }
    return 0
}
