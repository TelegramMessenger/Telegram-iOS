import Foundation
import CoreGraphics
@testable import StoryCaptionsModel

struct FakeMeasurer: CaptionsTextMeasurer {
    func width(of text: String, face: CaptionsFace, fontSize: CGFloat) -> CGFloat {
        return CGFloat(text.count) * fontSize * 0.5
    }

    func lineHeight(face: CaptionsFace, fontSize: CGFloat) -> CGFloat {
        return fontSize * 1.2
    }
}

func words(_ items: [(String, Double, Double)]) -> [CaptionWord] {
    return items.map { CaptionWord(text: $0.0, start: $0.1, end: $0.2) }
}

