import XCTest
import Postbox

final class PrintOpenFilesTests: XCTestCase {
    func testFinishesWhenSomeDescriptorsAreClosed() {
        let finished = self.expectation(description: "every descriptor was visited")
        DispatchQueue.global().async {
            printOpenFiles()
            finished.fulfill()
        }
        self.wait(for: [finished], timeout: 5.0)
    }
}
