import XCTest
@testable import DualVideoMessageCamera

/// The screen's Metal is compiled from source at runtime (`makeLibrary(source:)`), where a failure only shows as an
/// effect that never draws (and a log line). The port marked every top-level Swift declaration `@available(iOS 17.0, *)`,
/// and a Swift attribute inside a shader source is a Metal syntax error. (The iOS test process has no Metal device to
/// compile them with.)
final class DualVideoMessageShaderSourceTests: XCTestCase {
    func testShaderSourcesHaveNoSwiftAttributes() throws {
        guard #available(iOS 17.0, *) else {
            throw XCTSkip("The screen needs iOS 17")
        }
        let sources: [(String, String)] = [
            ("DustEffectShaders", DustEffectShaders.source),
            ("GenieRevealView", GenieRevealView.source),
            ("TrimDustView", TrimDustView.source),
            ("ViewOnceFireShaders", ViewOnceFireShaders.source)
        ]
        for (name, source) in sources {
            XCTAssertFalse(source.contains("@available"), "\(name)'s Metal source contains a Swift attribute")
        }
    }
}
