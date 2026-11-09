#if TELEGRAM_AGENT_API
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

final class AgentModelIntegrationTests: StateSyncTestCase {
    func testLayer234CatalogAndAccountSettingsAcrossSessions() throws {
        launchIdle()
        let original = try settings(provider: "openrouter", model: "openai/initial", name: "Initial", effort: nil, supported: true)
        let chosen = try settings(provider: "openrouter", model: "vendor/reasoner:free", name: "Reasoner", effort: "medium", supported: true)
        let withEffort = try settings(provider: "openrouter", model: "vendor/reasoner:free", name: "Reasoner", effort: "ultra", supported: true)
        let remote = try settings(provider: "openai", model: "gpt-default", name: "GPT Default", effort: "ultra", supported: false)
        server.always("agent.getProviders") { _ in .result(Api.agent.Providers.providersNotModified) }
        server.on("agent.getSettings", .result(original))
        let context = AgentSettingsContext(network: network, postbox: fixture.postbox, updates: stateManager.agentSettingsUpdates())
        let states = fixture.observe(context.state)
        states.wait { $0.last?.settings?.model == "openai/initial" }
        XCTAssertEqual(states.values.last?.settings?.effortSupported, true)
        XCTAssertNil(states.values.last?.settings?.effort)

        let first = modelsResponse(id: "vendor/basic", name: "Basic", description: nil, icon: nil, supported: false, cursor: "next/+0=")
        let second = modelsResponse(id: "vendor/reasoner:free", name: "Reasoner", description: "Description", icon: 123, supported: true, cursor: nil)
        expectRPC("agent.getModels", payload: modelRequest(provider: "openrouter", query: "vendor", offset: nil, limit: 20), response: first)
        let page = try result(context.models(provider: "openrouter", query: "  vendor  ", limit: 0)).get()
        XCTAssertEqual(page, EngineAgentModelsPage(models: [.init(id: "vendor/basic", name: "Basic", description: nil, iconEmojiId: nil, effortSupported: false)], nextOffset: "next/+0="))

        let next = try XCTUnwrap(page.nextOffset)
        expectRPC("agent.getModels", payload: modelRequest(provider: "openrouter", query: "vendor", offset: next, limit: 50), response: second)
        let page2 = try result(context.models(provider: "openrouter", query: "vendor", offset: next, limit: 100)).get()
        XCTAssertEqual(page2, EngineAgentModelsPage(models: [.init(id: "vendor/reasoner:free", name: "Reasoner", description: "Description", iconEmojiId: 123, effortSupported: true)], nextOffset: nil))
        expectRPC("agent.getModels", payload: modelRequest(provider: "openai", query: nil, offset: nil, limit: 20), response: modelsResponse(id: "gpt-default", name: "GPT Default", description: nil, icon: nil, supported: false, cursor: nil))
        XCTAssertEqual(try result(context.models(provider: "openai", query: "  ", offset: "")).get().models.first?.id, "gpt-default")

        expectRPC("agent.setModel", payload: request(0x217e5447, argument: page2.models[0].id), response: boxed(chosen))
        XCTAssertEqual(try result(context.setModel(page2.models[0].id)).get().modelName, "Reasoner")
        states.wait { $0.last?.settings?.model == page2.models[0].id }

        expectRPC("agent.setEffort", payload: request(0x78f1d2c7, argument: "ultra"), response: boxed(withEffort))
        XCTAssertEqual(try result(context.setEffort(.ultra)).get().effort, .ultra)
        states.wait { $0.last?.settings?.effort == .ultra }

        server.on("agent.getSettings", .hold)
        context.reload()
        XCTAssertTrue(server.waitForRequest("agent.getSettings", count: 2))
        let rawUpdate = Buffer()
        rawUpdate.appendInt32(Int32(bitPattern: 0xba97db77))
        remote.serialize(rawUpdate, true)
        let update = try XCTUnwrap(Api.parse(rawUpdate) as? Api.Update)
        server.push(StateSyncApi.updateShort(update, date: baseDate + 2))
        states.wait { $0.last?.settings?.activeProvider == "openai" }
        XCTAssertTrue(server.release("agent.getSettings", with: .result(withEffort)))
        drainOperationQueue()

        server.on("agent.getSettings", .hold)
        let reopened = AgentSettingsContext(network: network, postbox: fixture.postbox, updates: stateManager.agentSettingsUpdates())
        let cached = try XCTUnwrap(fixture.wait(reopened.state |> filter { $0.settings != nil })?.settings)
        XCTAssertEqual(cached.activeProvider, "openai")
        XCTAssertEqual(cached.model, "gpt-default")
        XCTAssertEqual(cached.modelName, "GPT Default")
        XCTAssertEqual(cached.effort, .ultra)
        XCTAssertFalse(cached.effortSupported)
    }

    func testServerErrorsPreserveConfirmedSettingsAndCanRetry() throws {
        let original = try settings(provider: "openrouter", model: "vendor/old", name: "Old", effort: "expert", supported: true)
        server.on("agent.getSettings", .error(code: 400, text: "AGENT_NOT_AVAILABLE"))
        server.always("agent.getProviders") { _ in .result(Api.agent.Providers.providersNotModified) }
        let context = AgentSettingsContext(network: network, postbox: fixture.postbox, updates: .never())
        let states = fixture.observe(context.state)
        states.wait { $0.last?.loadFailed == true }
        server.on("agent.getSettings", .result(original))
        context.reload()
        states.wait { $0.last?.settings?.model == "vendor/old" }
        XCTAssertEqual(states.values.last?.loadFailed, false)

        server.on("agent.getModels", .error(code: 400, text: "AGENT_PROVIDER_INVALID"))
        XCTAssertEqual(try failure(result(context.models(provider: "retired"))), .providerInvalid)
        server.on("agent.setModel", .error(code: 400, text: "AGENT_MODEL_INVALID"))
        XCTAssertEqual(try failure(result(context.setModel("vendor/deleted"))), .modelInvalid)
        server.on("agent.setModel", .error(code: 400, text: "AGENT_KEY_MISSING"))
        XCTAssertEqual(try failure(result(context.setModel("vendor/new"))), .keyMissing)
        server.on("agent.setEffort", .error(code: 400, text: "AGENT_EFFORT_INVALID"))
        XCTAssertEqual(try failure(result(context.setEffort(.fast))), .effortInvalid)
        XCTAssertEqual(states.values.last?.settings?.model, "vendor/old")
        XCTAssertEqual(states.values.last?.settings?.effort, .expert)
    }

    func testOlderCachedSettingsDecodeAndNewSettingsRoundTrip() throws {
        let legacy = Data(#"{"keys":[{"provider":"openai","keyLast4":"1234","dateConnected":1}],"activeProvider":"openai"}"#.utf8)
        let old = try JSONDecoder().decode(EngineAgentSettings.self, from: legacy)
        XCTAssertEqual(old, .init(keys: [.init(provider: "openai", keyLast4: "1234", dateConnected: 1)], activeProvider: "openai"))
        XCTAssertFalse(old.effortSupported)

        let apiSettings = try settings(provider: "openai", model: "gpt-test", name: "GPT Test", effort: "fast", supported: true)
        let new = EngineAgentSettings(apiSettings: apiSettings)
        XCTAssertEqual(new.effort, .fast)
        XCTAssertEqual(try JSONDecoder().decode(EngineAgentSettings.self, from: JSONEncoder().encode(new)), new)
        XCTAssertEqual(CodableEntry(new)?.get(EngineAgentSettings.self), new)
    }

    private func expectRPC(_ name: String, payload: Data, response: Data, file: StaticString = #filePath, line: UInt = #line) {
        server.on(name) { request in
            XCTAssertEqual(request.payload, payload, file: file, line: line)
            guard let parsed = request.parse(response) as? BoxedMessage else {
                XCTFail("The production response parser rejected the layer 234 fixture for \(name)", file: file, line: line)
                return .error(code: 500, text: "TEST_PARSE_FAILED")
            }
            return .result(parsed.body)
        }
    }

    private func result<T>(_ signal: Signal<T, EngineAgentError>, file: StaticString = #filePath, line: UInt = #line) throws -> Result<T, EngineAgentError> {
        let result = fixture.wait(signal |> map { Result<T, EngineAgentError>.success($0) } |> `catch` { .single(.failure($0)) }, file: file, line: line)
        return try XCTUnwrap(result, file: file, line: line)
    }

    private func failure<T>(_ result: @autoclosure () throws -> Result<T, EngineAgentError>) rethrows -> EngineAgentError? {
        if case let .failure(error) = try result() { return error }
        return nil
    }

    private func boxed(_ value: Api.agent.Settings) -> Data {
        let bytes = Buffer()
        value.serialize(bytes, true)
        return bytes.makeData()
    }

    private func settings(provider: String, model: String, name: String, effort: String?, supported: Bool) throws -> Api.agent.Settings {
        let bytes = Buffer()
        bytes.appendInt32(Int32(bitPattern: 0x41ff3dd7))
        bytes.appendInt32(7 | (effort == nil ? 0 : 8) | (supported ? 16 : 0))
        bytes.appendInt32(Int32(bitPattern: 0x1cb5c415))
        bytes.appendInt32(2)
        for provider in ["openrouter", "openai"] {
            bytes.appendInt32(Int32(bitPattern: 0x784d7e10))
            appendString(provider, to: bytes)
            appendString("1234", to: bytes)
            bytes.appendInt32(1)
        }
        for field in [provider, model, name] {
            appendString(field, to: bytes)
        }
        if let effort { appendString(effort, to: bytes) }
        return try XCTUnwrap(Api.parse(bytes) as? Api.agent.Settings)
    }

    private func modelsResponse(id: String, name: String, description: String?, icon: Int64?, supported: Bool, cursor: String?) -> Data {
        let bytes = Buffer()
        bytes.appendInt32(Int32(bitPattern: 0x32d50b38))
        bytes.appendInt32(cursor == nil ? 0 : 1)
        bytes.appendInt32(Int32(bitPattern: 0x1cb5c415))
        bytes.appendInt32(1)
        bytes.appendInt32(Int32(bitPattern: 0xd5d43c2a))
        bytes.appendInt32((description == nil ? 0 : 1) | (icon == nil ? 0 : 2) | (supported ? 4 : 0))
        appendString(id, to: bytes)
        appendString(name, to: bytes)
        if let description { appendString(description, to: bytes) }
        if let icon { bytes.appendInt64(icon) }
        if let cursor { appendString(cursor, to: bytes) }
        return bytes.makeData()
    }

    private func modelRequest(provider: String, query: String?, offset: String?, limit: Int32) -> Data {
        let bytes = Buffer()
        bytes.appendInt32(Int32(bitPattern: 0xe8d52912))
        bytes.appendInt32((query == nil ? 0 : 1) | (offset == nil ? 0 : 2))
        appendString(provider, to: bytes)
        if let query { appendString(query, to: bytes) }
        if let offset { appendString(offset, to: bytes) }
        bytes.appendInt32(limit)
        return bytes.makeData()
    }

    private func appendString(_ value: String, to buffer: Buffer) {
        let utf8 = Array(value.utf8)
        precondition(utf8.count < 254)
        var data = [UInt8(utf8.count)] + utf8
        data.append(contentsOf: repeatElement(0, count: (4 - data.count % 4) % 4))
        data.withUnsafeBytes { bytes in
            buffer.appendBytes(bytes.baseAddress!, length: UInt(bytes.count))
        }
    }

    private func request(_ method: UInt32, argument: String) -> Data {
        let bytes = Buffer()
        bytes.appendInt32(Int32(bitPattern: method))
        appendString(argument, to: bytes)
        return bytes.makeData()
    }
}
#endif
