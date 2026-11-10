import XCTest
@testable import SwiftTL

final class GenericFunctionGenerationTests: XCTestCase {
    func testGenericRequestsComeFromTheSuppliedSchema() throws {
        let schema = """
        ---functions---
        wrapper#12345678 {X:Type} flags:# proxy:flags.0?InputClientProxy query:!X = X;
        wrapperMany#87654321 {X:Type} msg_ids:Vector<long> query:!X = X;
        """
        let source = try GenericFunctionGenerator.generate(schema: schema, apiPrefix: "TestApi")
        XCTAssertTrue(source.contains("static func wrapper<T>(flags: Int32, proxy: TestApi.InputClientProxy?, query:"))
        XCTAssertTrue(source.contains("Int32(bitPattern: 305419896)"))
        XCTAssertTrue(source.contains("if (flags & (1 << 0)) != 0"))
        XCTAssertTrue(source.contains("proxy!.serialize(_tlBuffer, true)"))
        XCTAssertTrue(source.contains("static func wrapperMany<T>(msgIds: [Int64], query:"))
        XCTAssertTrue(source.contains("_tlBuffer.appendInt32(Int32(msgIds.count))"))
        XCTAssertTrue(source.contains("_tlBuffer.appendBuffer(query.1)"))
        XCTAssertTrue(source.contains("_tlBuffer, query.2)"))
    }

    func testOrdinaryMethodsAreNotDuplicated() throws {
        XCTAssertEqual(try GenericFunctionGenerator.generate(schema: "---functions---\nhelp.test#c0e202f7 = Bool;", apiPrefix: "Api"), "")
    }
}
