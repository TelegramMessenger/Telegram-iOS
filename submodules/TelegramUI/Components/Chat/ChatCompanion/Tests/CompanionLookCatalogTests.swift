import XCTest
@testable import ChatCompanion

final class CompanionLookCatalogTests: XCTestCase {
    private func entry(_ id: String, _ gender: String, _ name: String) -> String {
        return "{\"id\":\"\(id)\",\"gender\":\"\(gender)\",\"name\":\"\(name)\",\"thumbnail\":\"t_\(id).png\",\"clips\":{}}"
    }

    private var catalog: CompanionLookCatalog!

    override func setUp() {
        super.setUp()
        let figures = [
            entry("regular", "boy", "Regular"), entry("chubby", "boy", "Chubby"), entry("muscular", "boy", "Muscular"),
            entry("classic", "girl", "Classic"), entry("baby", "girl", "Baby")
        ]
        let hairs = [
            entry("tuft", "boy", "Tuft"), entry("spiky", "boy", "Spiky"), entry("ponytail", "girl", "Ponytail"),
            entry("sideswept", "girl", "Side swept")
        ]
        let manifest = "{\"version\":1,\"default\":{\"figure\":\"regular\",\"hair\":\"tuft\"},\"figures\":[\(figures.joined(separator: ","))],\"hairs\":[\(hairs.joined(separator: ","))]}"
        self.catalog = try! CompanionLookCatalog(manifest: manifest.data(using: .utf8)!, resourceDirectory: "/res")
    }

    func testOptionsKeepTheManifestsOrderAndNames() {
        XCTAssertEqual(self.catalog.figures.map(\.id), ["regular", "chubby", "muscular", "classic", "baby"])
        XCTAssertEqual(self.catalog.figures.map(\.name), ["Regular", "Chubby", "Muscular", "Classic", "Baby"])
        XCTAssertEqual(self.catalog.figures(for: .girl).map(\.id), ["classic", "baby"])
        XCTAssertEqual(self.catalog.hairs(for: .boy).map(\.id), ["tuft", "spiky"])
        XCTAssertEqual(self.catalog.figures[0].thumbnailPath, "/res/t_regular.png")
    }

    func testNothingStoredIsTodaysDuck() {
        XCTAssertEqual(self.catalog.resolve(figure: nil, hair: nil), CompanionLook(figure: "regular", hair: "tuft"))
    }

    func testAStoredLookIsKept() {
        XCTAssertEqual(self.catalog.resolve(figure: "baby", hair: "ponytail"), CompanionLook(figure: "baby", hair: "ponytail"))
    }

    func testAFigureTheBundleLacksFallsBackToTheDefault() {
        XCTAssertEqual(self.catalog.resolve(figure: "gone", hair: "tuft"), CompanionLook(figure: "regular", hair: "tuft"))
    }

    func testAHairOfTheOtherGenderBecomesTheGendersFirst() {
        XCTAssertEqual(self.catalog.resolve(figure: "baby", hair: "spiky"), CompanionLook(figure: "baby", hair: "ponytail"))
        XCTAssertEqual(self.catalog.resolve(figure: "chubby", hair: "gone"), CompanionLook(figure: "chubby", hair: "tuft"))
    }

    func testSwitchingGenderPicksItsFirstFigureAndHair() {
        XCTAssertEqual(self.catalog.look(selectingGender: .girl), CompanionLook(figure: "classic", hair: "ponytail"))
        XCTAssertEqual(self.catalog.look(selectingGender: .boy), CompanionLook(figure: "regular", hair: "tuft"))
        XCTAssertEqual(self.catalog.gender(of: CompanionLook(figure: "baby", hair: "ponytail")), .girl)
    }

    func testAReturnedCharacterKeepsTheLookTheSheetAskedFor() {
        let old = CompanionLook(figure: "regular", hair: "tuft")
        let chosen = CompanionLook(figure: "baby", hair: "ponytail")
        // The sheet asked for a look its prepare had not applied yet when the sheet closed.
        XCTAssertEqual(CompanionLook.toKeep(borrowerRequested: chosen, ownerRequested: old, wearing: old), chosen)
        XCTAssertEqual(CompanionLook.toKeep(borrowerRequested: nil, ownerRequested: chosen, wearing: old), chosen)
        XCTAssertEqual(CompanionLook.toKeep(borrowerRequested: nil, ownerRequested: nil, wearing: old), old)
    }

    func testTheBundledManifestParses() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../../CompanionRenderer/Resources").standardized.path
        guard let data = FileManager.default.contents(atPath: directory + "/utyan_looks.json") else {
            throw XCTSkip("Resources are not next to the sources")
        }
        let bundled = try CompanionLookCatalog(manifest: data, resourceDirectory: directory)
        XCTAssertEqual(bundled.figures.map(\.id), ["regular", "babyboy", "chubby", "muscular", "classic", "baby"])
        XCTAssertEqual(bundled.figures(for: .girl).map(\.name), ["Regular", "Baby"])
        XCTAssertEqual(bundled.hairs.count, 6)
        for option in bundled.figures + bundled.hairs {
            XCTAssertTrue(FileManager.default.fileExists(atPath: option.thumbnailPath), option.id)
        }
    }
}
