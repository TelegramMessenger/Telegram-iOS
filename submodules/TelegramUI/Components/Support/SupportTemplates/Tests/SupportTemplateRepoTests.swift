import XCTest
@testable import SupportTemplates

private let base = "https://templates.example.com/"
private let listUrl = base + "template_list.txt"
private let enUrl = base + "tl_general_en.txt"
private let ptUrl = base + "tl_general_pt_BR.txt"
private let esUrl = base + "tl_general_es.txt"
private let es419Url = base + "tl_general_es_419.txt"
private let faUrl = base + "tl_general_fa_IR.txt"
private let redirectUrl = base + "tl_redirect.txt"
private let persian = String(String.UnicodeScalarView([0x0641, 0x0627, 0x0631, 0x0633, 0x06CC].compactMap(Unicode.Scalar.init)))
private let template = "{QUESTION}\nHi\n{KEYS}\nhi\n{VALUE}\nHello"

private let listText = """
{
  "version": "2026-12-15",
  "base_url": "\(base)",
  "default_locale": "en",
  "meta": {
    "tutorial": { "name": "Tutorial", "url": "\(base)tl_about_templates.txt" },
    "redirect": { "name": "Redirect", "url": "\(redirectUrl)" },
    "note": "not an object"
  },
  "languages": [
    { "code": "en", "name": "English", "native_name": "English", "rtl": false, "url": "\(enUrl)" },
    { "code": "pt-BR", "name": "Portuguese (Brazil)", "url": "\(ptUrl)" },
    { "code": "es", "name": "Spanish (Spain)", "native_name": "Espanol", "url": "\(esUrl)" },
    { "code": "es-419", "name": "Spanish (Latin America)", "url": "\(es419Url)" },
    { "code": "fa-IR", "name": "Persian (Farsi)", "native_name": "\(persian)", "rtl": true, "url": "tl_general_fa_IR.txt" },
    "not an object",
    { "code": 5, "name": ["x"], "rtl": "true", "url": 7 }
  ]
}
"""

private func parsed(_ text: String) -> SupportTemplateRepoList? {
    return parseSupportTemplateRepoList(Data(text.utf8))
}

private func repo(_ list: SupportTemplateRepoList? = parsed(listText)) -> SupportTemplateRepo? {
    return list.flatMap { SupportTemplateRepo.make(listUrl: listUrl, list: $0) }
}

private func languages(_ base: String = "", _ items: SupportTemplateRepoListItem...) -> SupportTemplateRepoList {
    return SupportTemplateRepoList(baseUrl: base, languages: items)
}

private func language(_ code: String, _ url: String) -> SupportTemplateRepoListItem {
    return SupportTemplateRepoListItem(code: code, url: url)
}

private func file(_ name: String, _ url: String) -> SupportTemplatesFileInfo {
    return SupportTemplatesFileInfo(name: name, templateCount: 1, hasUrl: !url.isEmpty, url: url)
}

final class SupportTemplateRepoListTests: XCTestCase {
    func testParsesTheListFields() throws {
        let list = try XCTUnwrap(parsed(listText))
        XCTAssertEqual(list.version, "2026-12-15")
        XCTAssertEqual(list.baseUrl, base)
        XCTAssertEqual(list.defaultLocale, "en")
        XCTAssertEqual(list.languages.count, 6)
        XCTAssertEqual(list.languages[4], SupportTemplateRepoListItem(code: "fa-IR", name: "Persian (Farsi)", nativeName: persian, rtl: true, url: "tl_general_fa_IR.txt"))
        XCTAssertFalse(list.languages[0].rtl)
    }

    func testFieldsOfTheWrongTypeAreEmpty() {
        XCTAssertEqual(parsed(listText)?.languages[5], SupportTemplateRepoListItem())
        XCTAssertEqual(parsed("{\"languages\": [{\"code\": \"en\", \"rtl\": 1}]}")?.languages[0].rtl, false)
    }

    func testExtrasComeFromMetaObjectsSortedByKey() {
        XCTAssertEqual(parsed(listText)?.extras.map(\.code), ["redirect", "tutorial"])
        XCTAssertEqual(parsed("{\"meta\": [1], \"languages\": []}")?.extras, [])
    }

    func testRejectsWhatIsNotAJsonObjectInUtf8() {
        for text in ["not json at all {", "[1, 2]", "\"text\"", "", template] {
            XCTAssertNil(parsed(text), text)
        }
        XCTAssertNil(parseSupportTemplateRepoList(Data([0xC3, 0x28])))
        XCTAssertNil(parseSupportTemplateRepoList(Data("{\"languages\": []}".utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })))
    }

    func testCapsTheItemsAndDropsOversizedFields() throws {
        let item = "{\"code\": \"x\", \"url\": \"https://x.org/tl_x.txt\"}"
        let many = try XCTUnwrap(parsed("{\"languages\": [" + Array(repeating: item, count: supportTemplateRepoMaximumItems + 20).joined(separator: ",") + "], \"meta\": {\"a\": {}}}"))
        XCTAssertEqual(many.languages.count, supportTemplateRepoMaximumItems)
        XCTAssertEqual(many.extras, [])
        let long = String(repeating: "a", count: supportTemplateRepoMaximumFieldBytes + 1)
        let oversized = try XCTUnwrap(parsed("{\"version\": \"\(long)\", \"languages\": [{\"name\": \"\(long)\", \"url\": \"https://x.org/tl_x.txt\"}]}"))
        XCTAssertEqual(oversized.version, "")
        XCTAssertEqual(oversized.languages[0].name, "")
        XCTAssertEqual(oversized.languages[0].url, "https://x.org/tl_x.txt")
    }
}

final class SupportTemplateRepoTests: XCTestCase {
    func testMakesLanguagesAndExtras() throws {
        let repo = try XCTUnwrap(repo())
        XCTAssertEqual(repo.url, listUrl)
        XCTAssertEqual(repo.version, "2026-12-15")
        XCTAssertEqual(repo.defaultLocale, "en")
        XCTAssertEqual(repo.languages.map(\.fileName), ["tl_general_en.txt", "tl_general_pt_BR.txt", "tl_general_es.txt", "tl_general_es_419.txt", "tl_general_fa_IR.txt"])
        XCTAssertEqual(repo.extras.map(\.fileName), ["tl_redirect.txt", "tl_about_templates.txt"])
        XCTAssertEqual(repo.entries, repo.languages + repo.extras)
        XCTAssertEqual(repo.languages[4], SupportTemplateRepoEntry(kind: .language, code: "fa-IR", name: "Persian (Farsi)", nativeName: persian, rtl: true, url: faUrl, fileName: "tl_general_fa_IR.txt"))
        XCTAssertEqual(repo.extras[1], SupportTemplateRepoEntry(kind: .extra, code: "tutorial", name: "Tutorial", nativeName: "Tutorial", rtl: false, url: base + "tl_about_templates.txt", fileName: "tl_about_templates.txt"))
    }

    func testFallsBackForMissingNames() throws {
        let repo = try XCTUnwrap(repo(languages("",
            SupportTemplateRepoListItem(code: "de", name: "German", url: "https://x.org/tl_de.txt"),
            language("nl", "https://x.org/tl_nl.txt"),
            SupportTemplateRepoListItem(url: "https://x.org/tl_plain.txt")
        )))
        XCTAssertEqual(repo.languages.map(\.name), ["German", "nl", "tl_plain.txt"])
        XCTAssertEqual(repo.languages.map(\.nativeName), ["German", "nl", "tl_plain.txt"])
    }

    func testTrimsTheFields() throws {
        let repo = try XCTUnwrap(repo(SupportTemplateRepoList(version: " 3 \n", defaultLocale: " en ", languages: [SupportTemplateRepoListItem(code: " en ", name: " English ", url: " https://x.org/tl_en.txt ")])))
        XCTAssertEqual(repo.version, "3")
        XCTAssertEqual(repo.defaultLocale, "en")
        XCTAssertEqual(repo.languages[0].code, "en")
        XCTAssertEqual(repo.languages[0].name, "English")
        XCTAssertEqual(repo.languages[0].url, "https://x.org/tl_en.txt")
    }

    func testResolvesRelativeUrlsAgainstTheBaseUrl() {
        let list = languages("https://cdn.example.org/files/",
            language("en", "tl_en.txt"),
            language("de", "/root/tl_de.txt"),
            language("nl", "https://other.org/tl_nl.txt")
        )
        XCTAssertEqual(repo(list)?.languages.map(\.url), ["https://cdn.example.org/files/tl_en.txt", "https://cdn.example.org/root/tl_de.txt", "https://other.org/tl_nl.txt"])
    }

    func testResolvesAgainstTheListUrlWithoutAUsableBaseUrl() {
        let reference = language("en", "tl_en.txt")
        XCTAssertEqual(repo(languages("", reference))?.languages[0].url, base + "tl_en.txt")
        XCTAssertEqual(repo(languages("ftp://example.org/", reference))?.languages[0].url, base + "tl_en.txt")
    }

    func testResolvesAgainstABaseUrlWithoutAPath() {
        XCTAssertEqual(supportTemplateRepoResolvedUrl(base: "https://example.org", reference: "tl_en.txt"), "https://example.org/tl_en.txt")
    }

    func testSkipsEntriesWithoutAFetchableUrl() {
        let list = languages("",
            language("en", "ftp://x.org/tl_en.txt"),
            language("de", "javascript:alert(1)"),
            language("fr", ""),
            language("nl", "https://x.org/tl_nl.txt")
        )
        XCTAssertEqual(repo(list)?.languages.map(\.fileName), ["tl_nl.txt"])
    }

    func testNamesAFileFromItsCodeWhenTheUrlHasNoTemplateName() {
        let list = languages("",
            language("fa-IR", "https://x.org/get?lang=fa"),
            language("a/b", "https://x.org/"),
            language("", "https://x.org/list.json")
        )
        XCTAssertEqual(repo(list)?.languages.map(\.fileName), ["tl_fa-IR.txt", "tl_a_b.txt"])
    }

    func testSkipsRepeatedUrlsAndFileNames() {
        var list = languages("",
            language("en", "https://x.org/tl_en.txt"),
            language("en-GB", "https://x.org/tl_en.txt"),
            language("en-US", "https://y.org/TL_EN.TXT"),
            language("de", "https://x.org/tl_de.txt")
        )
        list.extras = [language("tutorial", "https://x.org/tl_en.txt"), language("guide", "https://y.org/tl_guide.txt")]
        XCTAssertEqual(repo(list)?.languages.map(\.fileName), ["tl_en.txt", "tl_de.txt"])
        XCTAssertEqual(repo(list)?.extras.map(\.fileName), ["tl_guide.txt"])
    }

    func testRefusesAListWithoutAUsableLanguage() {
        XCTAssertNil(repo(SupportTemplateRepoList(version: "1")))
        XCTAssertNil(repo(languages("", language("en", "ftp://x.org/tl_en.txt"))))
        XCTAssertNil(repo(SupportTemplateRepoList(extras: [language("tutorial", "https://x.org/tl_tutorial.txt")])))
    }

    func testTitleIsTheHostAndPath() {
        XCTAssertEqual(supportTemplateRepoTitle(listUrl), "templates.example.com/template_list.txt")
        XCTAssertEqual(supportTemplateRepoTitle("https://example.org"), "example.org")
        XCTAssertEqual(supportTemplateRepoTitle("not a url"), "not a url")
    }
}

final class SupportTemplateRepoChoiceTests: XCTestCase {
    private func entry(_ url: String) throws -> SupportTemplateRepoEntry {
        return try XCTUnwrap(repo()?.entries.first(where: { $0.url == url }))
    }

    private func preselected(_ language: String, _ files: [SupportTemplatesFileInfo] = []) throws -> String? {
        return supportTemplateRepoPreselectedUrl(try XCTUnwrap(repo()), appLanguage: language, files: files)
    }

    func testMarksAFileWithTheSameUrlAsImported() throws {
        XCTAssertEqual(supportTemplateRepoEntryStatus(try self.entry(faUrl), files: [file("tl_renamed.txt", faUrl)]), .imported)
        XCTAssertEqual(supportTemplateRepoEntryStatus(try self.entry(enUrl), files: [file("tl_general_en.txt", enUrl)]), .imported)
    }

    func testMarksATakenNameWithAnotherUrl() throws {
        let files = [file("TL_General_EN.txt", "https://elsewhere.org/tl_general_en.txt"), file("tl_general_fa_IR.txt", "")]
        XCTAssertEqual(supportTemplateRepoEntryStatus(try self.entry(enUrl), files: files), .nameInUse)
        XCTAssertEqual(supportTemplateRepoEntryStatus(try self.entry(faUrl), files: files), .nameInUse)
        XCTAssertEqual(supportTemplateRepoEntryStatus(try self.entry(esUrl), files: files), .available)
    }

    func testPreselectsTheAppLanguage() throws {
        XCTAssertEqual(try self.preselected("fa"), faUrl)
        XCTAssertEqual(try self.preselected("pt_BR"), ptUrl)
        XCTAssertEqual(try self.preselected("pt-br"), ptUrl)
        XCTAssertEqual(try self.preselected("es"), esUrl)
        XCTAssertEqual(try self.preselected("es_419"), es419Url)
        XCTAssertEqual(try self.preselected("es-MX"), esUrl)
    }

    func testPreselectsTheDefaultLocaleOtherwise() throws {
        XCTAssertEqual(try self.preselected("ja"), enUrl)
        XCTAssertEqual(try self.preselected(""), enUrl)
        let list = SupportTemplateRepoList(defaultLocale: "xx", languages: [language("de", "https://x.org/tl_de.txt")])
        XCTAssertNil(supportTemplateRepoPreselectedUrl(try XCTUnwrap(repo(list)), appLanguage: "ja", files: []))
    }

    func testPreselectsNothingWhenTheMatchIsNotAvailable() throws {
        XCTAssertNil(try self.preselected("fa", [file("tl_fa.txt", faUrl)]))
        XCTAssertNil(try self.preselected("ja", [file("tl_general_en.txt", "")]))
    }

    func testCountsImportedRepoFiles() {
        let urls = [enUrl, faUrl, ptUrl]
        XCTAssertEqual(supportTemplateRepoImportedCount(urls, files: []), 0)
        XCTAssertEqual(supportTemplateRepoImportedCount(urls, files: [file("tl_a.txt", enUrl), file("tl_b.txt", enUrl), file("tl_c.txt", ptUrl), file("tl_d.txt", "")]), 2)
    }
}

final class SupportTemplateReposTests: XCTestCase {
    private let first = SupportTemplateRepoSaved(url: "https://a.org/list.txt", version: "1", fileUrls: ["https://a.org/tl_en.txt"])
    private let second = SupportTemplateRepoSaved(url: "https://b.org/list.txt", version: "", fileUrls: [])
    private var folder: URL!

    override func setUp() {
        super.setUp()
        self.folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: self.folder)
        super.tearDown()
    }

    private var fileUrl: URL {
        return self.folder.appendingPathComponent(SupportTemplateRepos.fileName)
    }

    func testEncodesAndDecodes() throws {
        XCTAssertEqual(SupportTemplateRepos.decode(try SupportTemplateRepos.encode([self.first, self.second])), [self.first, self.second])
    }

    func testDecodesOnlyUsableRepos() {
        XCTAssertEqual(SupportTemplateRepos.decode(Data("not json {".utf8)), [])
        XCTAssertEqual(SupportTemplateRepos.decode(Data("{\"url\": \"x\"}".utf8)), [])
        XCTAssertEqual(SupportTemplateRepos.decode(Data()), [])
        let repos = SupportTemplateRepos.decode(Data("[{\"version\": \"1\"}, 3, {\"url\": \"https://c.org/l\", \"files\": [\"u\", 4, \"\"]}]".utf8))
        XCTAssertEqual(repos, [SupportTemplateRepoSaved(url: "https://c.org/l", version: "", fileUrls: ["u"])])
    }

    func testReplacesAKnownRepoInPlace() {
        let updated = SupportTemplateRepoSaved(url: self.first.url, version: "2", fileUrls: [])
        XCTAssertEqual(SupportTemplateRepos.added([self.first], self.second), [self.first, self.second])
        XCTAssertEqual(SupportTemplateRepos.added([self.first, self.second], updated), [updated, self.second])
    }

    func testStoresReposAndDeletesTheFileWithTheLastOne() throws {
        let store = SupportTemplateRepos(folderPath: self.folder.path)
        XCTAssertEqual(store.list(), [])
        try store.save(self.first)
        try store.save(self.second)

        let reread = SupportTemplateRepos(folderPath: self.folder.path)
        XCTAssertEqual(reread.list(), [self.first, self.second])
        XCTAssertTrue(reread.contains(self.second.url))
        XCTAssertFalse(reread.contains("https://none.org"))
        try reread.remove(self.first.url)
        XCTAssertEqual(SupportTemplateRepos(folderPath: self.folder.path).list(), [self.second])
        try reread.remove(self.second.url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.fileUrl.path))
    }

    func testReadsABrokenFileAsNoRepos() throws {
        try FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: self.fileUrl)
        XCTAssertEqual(SupportTemplateRepos(folderPath: self.folder.path).list(), [])
    }
}

final class SupportTemplateRepoManagerTests: XCTestCase {
    private var root: URL!
    private var responses: [String: Result<Data, SupportTemplatesFetchError>] = [:]
    private var fetched: [String] = []
    private let lock = NSLock()

    override func setUp() {
        super.setUp()
        self.root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        self.responses = [listUrl: self.text(listText)]
        self.fetched = []
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: self.root)
        super.tearDown()
    }

    private var folder: URL {
        return self.root.appendingPathComponent("TEMPLATES")
    }

    private func text(_ text: String) -> Result<Data, SupportTemplatesFetchError> {
        return .success(Data(text.utf8))
    }

    private func makeManager() -> SupportTemplatesManager {
        return SupportTemplatesManager(folderPath: self.folder.path, fetch: { [unowned self] url, completion in
            self.lock.lock()
            self.fetched.append(url.absoluteString)
            let response = self.responses[url.absoluteString] ?? .failure(.network("no response"))
            self.lock.unlock()
            DispatchQueue.global().async {
                completion(response)
            }
        }, notify: { _, _ in }, log: { _ in })
    }

    private func open(_ manager: SupportTemplatesManager, _ url: String = listUrl) throws -> SupportTemplateRepoOpened {
        let done = self.expectation(description: "opened")
        var result: SupportTemplateRepoOpened?
        manager.openRepo(url, completion: {
            result = $0
            done.fulfill()
        })
        self.wait(for: [done], timeout: 10.0)
        return try XCTUnwrap(result)
    }

    private func importFiles(_ manager: SupportTemplatesManager, _ urls: String...) throws -> (failures: [SupportTemplateRepoFailure], reload: SupportTemplatesReloadResult) {
        let entries = try XCTUnwrap(repo()).entries
        let done = self.expectation(description: "imported")
        var result: (failures: [SupportTemplateRepoFailure], reload: SupportTemplatesReloadResult)?
        manager.importFromRepo(urls.compactMap { url in entries.first(where: { $0.url == url }) }, completion: { failures, reload in
            result = (failures, reload)
            done.fulfill()
        })
        self.wait(for: [done], timeout: 10.0)
        return try XCTUnwrap(result)
    }

    private func reload(_ manager: SupportTemplatesManager) {
        let done = self.expectation(description: "reload")
        manager.reload(completion: { _ in done.fulfill() })
        self.wait(for: [done], timeout: 10.0)
    }

    func testOpensAndSavesARepo() throws {
        let manager = self.makeManager()
        let expected = try XCTUnwrap(repo())
        XCTAssertEqual(try self.open(manager, "  " + listUrl + "\n"), .repo(expected, isNew: true))
        XCTAssertEqual(manager.state.repos, [SupportTemplateRepoSaved(expected)])
        XCTAssertEqual(manager.state.repos[0].fileUrls.count, 7)
        XCTAssertEqual(try self.open(manager), .repo(expected, isNew: false))
        XCTAssertEqual(manager.state.repos.count, 1)
        XCTAssertEqual(self.fetched, [listUrl, listUrl])
    }

    func testRefreshesASavedRepo() throws {
        let manager = self.makeManager()
        _ = try self.open(manager)
        self.responses[listUrl] = self.text("{\"version\": \"2\", \"languages\": [{\"code\": \"en\", \"url\": \"\(enUrl)\"}]}")
        _ = try self.open(manager)
        XCTAssertEqual(manager.state.repos, [SupportTemplateRepoSaved(url: listUrl, version: "2", fileUrls: [enUrl])])
    }

    func testReportsWhyARepoDidNotOpen() throws {
        let manager = self.makeManager()
        XCTAssertEqual(try self.open(manager, "ftp://x.org/list.txt"), .failed(.invalidUrl))
        XCTAssertEqual(try self.open(manager, ""), .failed(.invalidUrl))
        XCTAssertEqual(self.fetched, [])
        self.responses[listUrl] = .failure(.http(404))
        XCTAssertEqual(try self.open(manager), .failed(.fetch(.http(404))))
        self.responses[listUrl] = self.text(template)
        XCTAssertEqual(try self.open(manager), .failed(.notList))
        self.responses[listUrl] = self.text("{\"version\": \"1\"}")
        XCTAssertEqual(try self.open(manager), .failed(.notList))
        XCTAssertEqual(manager.state.repos, [])
    }

    func testAFailedRefreshKeepsTheSavedRepo() throws {
        let manager = self.makeManager()
        _ = try self.open(manager)
        self.responses[listUrl] = .failure(.noData)
        XCTAssertEqual(try self.open(manager), .failed(.fetch(.noData)))
        XCTAssertEqual(manager.state.repos.map(\.version), ["2026-12-15"])
    }

    func testImportsFilesThatUpdateFromTheirUrl() throws {
        self.responses[enUrl] = self.text(template)
        self.responses[faUrl] = self.text("{URL}\nhttps://old.org/tl_fa.txt\n\n" + template)
        let manager = self.makeManager()
        let result = try self.importFiles(manager, enUrl, faUrl)
        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(result.reload, SupportTemplatesReloadResult(errors: [], updatedFiles: []))
        XCTAssertEqual(manager.state.files.map(\.name), ["tl_general_en.txt", "tl_general_fa_IR.txt"])
        XCTAssertEqual(manager.state.files.map(\.url), [enUrl, faUrl])
        let stored = try String(contentsOf: self.folder.appendingPathComponent("tl_general_en.txt"), encoding: .utf8)
        XCTAssertTrue(stored.hasPrefix("{URL}\n" + enUrl + "\n"))
        XCTAssertEqual(self.fetched.filter { $0 == enUrl }.count, 2)
    }

    func testKeepsGoingWhenAFileFails() throws {
        self.responses[enUrl] = self.text(template)
        self.responses[faUrl] = .failure(.http(500))
        self.responses[esUrl] = .success(Data([0xC3, 0x28]))
        self.responses[redirectUrl] = self.text("{URL}\n" + redirectUrl)
        let manager = self.makeManager()
        let result = try self.importFiles(manager, faUrl, enUrl, ptUrl, esUrl, redirectUrl)
        XCTAssertEqual(manager.state.files.map(\.name), ["tl_general_en.txt"])
        XCTAssertEqual(result.reload.errors, [])
        XCTAssertEqual(result.failures, [
            SupportTemplateRepoFailure(fileName: "tl_general_fa_IR.txt", error: .fetch(.http(500))),
            SupportTemplateRepoFailure(fileName: "tl_general_pt_BR.txt", error: .fetch(.network("no response"))),
            SupportTemplateRepoFailure(fileName: "tl_general_es.txt", error: .notText),
            SupportTemplateRepoFailure(fileName: "tl_redirect.txt", error: .noTemplates),
        ])
    }

    func testFinishesWhenEveryFileFails() throws {
        let manager = self.makeManager()
        let result = try self.importFiles(manager, enUrl)
        XCTAssertEqual(result.failures.map(\.fileName), ["tl_general_en.txt"])
        XCTAssertEqual(result.reload, SupportTemplatesReloadResult(errors: [], updatedFiles: []))
        XCTAssertEqual(manager.state.files, [])
    }

    func testRemovingARepoKeepsItsFilesAcrossLaunches() throws {
        self.responses[enUrl] = self.text(template)
        let manager = self.makeManager()
        _ = try self.open(manager)
        _ = try self.importFiles(manager, enUrl)

        let relaunched = self.makeManager()
        self.reload(relaunched)
        XCTAssertEqual(relaunched.state.repos.map(\.url), [listUrl])
        relaunched.removeRepo(listUrl)
        self.reload(relaunched)
        XCTAssertEqual(relaunched.state.repos, [])
        XCTAssertEqual(relaunched.state.files.map(\.name), ["tl_general_en.txt"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.folder.appendingPathComponent(SupportTemplateRepos.fileName).path))
    }
}
