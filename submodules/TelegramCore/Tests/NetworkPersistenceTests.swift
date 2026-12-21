import Foundation
import NetworkPrimitives
import Postbox
import XCTest
@testable import TelegramCore

final class NetworkPersistenceTests: XCTestCase {
    func testLegacyAccount() throws {
        var records: [String: Data] = [
            "persistent:datacenterAddressSetById": Data(base64Encoded: "YnBsaXN0MDDUAQIDBAUGBwpYJHZlcnNpb25ZJGFyY2hpdmVyVCR0b3BYJG9iamVjdHMSAAGGoF8QD05TS2V5ZWRBcmNoaXZlctEICVRyb290gAGsCwwVFhoeMDEyOTxAVSRudWxs0w0ODxASFFdOUy5rZXlzWk5TLm9iamVjdHNWJGNsYXNzoRGAAqETgAOACxAC0hcPGBlbYWRkcmVzc0xpc3SABIAK0g4PGx2hHIAFgAnZHyAhIiMPJCUmJygpKicsLSovXXJlc3RyaWN0VG9UY3BUcG9ydFZzZWNyZXRTY2RuXnByZWZlckZvclByb3h5VGhvc3RecHJlZmVyRm9yTWVkaWFSaXAJEQG7gAcICYAIgAAIgAZaMTkyLjAuMi4yM08QEAABAgMEBQYHCAkKCwwNDg/SMzQ1NlokY2xhc3NuYW1lWCRjbGFzc2VzXxATTVREYXRhY2VudGVyQWRkcmVzc6I3OF8QE01URGF0YWNlbnRlckFkZHJlc3NYTlNPYmplY3TSMzQ6O1dOU0FycmF5ojo40jM0PT5fEBZNVERhdGFjZW50ZXJBZGRyZXNzU2V0oj84XxAWTVREYXRhY2VudGVyQWRkcmVzc1NldNIzNEFCXE5TRGljdGlvbmFyeaJBOAAIABEAGgAkACkAMgA3AEkATABRAFMAYABmAG0AdQCAAIcAiQCLAI0AjwCRAJMAmACkAKYAqACtAK8AsQCzAMYA1ADZAOAA5ADzAPgBBwEKAQsBDgEQAREBEgEUARYBFwEZASQBNwE8AUcBUAFmAWkBfwGIAY0BlQGYAZ0BtgG5AdIB1wHkAAAAAAAAAgEAAAAAAAAAQwAAAAAAAAAAAAAAAAAAAec=")!,
            "persistent:datacenterAuthInfoById": Data(base64Encoded: "YnBsaXN0MDDUAQIDBAUGBwpYJHZlcnNpb25ZJGFyY2hpdmVyVCR0b3BYJG9iamVjdHMSAAGGoF8QD05TS2V5ZWRBcmNoaXZlctEICVRyb290gAGvEA8LDBUWIiYtMTk9QEZHSEtVJG51bGzTDQ4PEBIUV05TLmtleXNaTlMub2JqZWN0c1YkY2xhc3OhEYACoROAA4ANEALWDxcYGRobHB0eHyAhV3NhbHRTZXRfEBFhdXRoS2V5QXR0cmlidXRlc1lhdXRoS2V5SWRXYXV0aEtleV8QE3ZhbGlkVW50aWxUaW1lc3RhbXCADoAGgAoT//+Pt3nyIIeABBJ/////0iMPJCVXTlMuZGF0YU8RAQAAAQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyAhIiMkJSYnKCkqKywtLi8wMTIzNDU2Nzg5Ojs8PT4/QEFCQ0RFRkdISUpLTE1OT1BRUlNUVVZXWFlaW1xdXl9gYWJjZGVmZ2hpamtsbW5vcHFyc3R1dnd4eXp7fH1+f4CBgoOEhYaHiImKi4yNjo+QkZKTlJWWl5iZmpucnZ6foKGio6SlpqeoqaqrrK2ur7CxsrO0tba3uLm6u7y9vr/AwcLDxMXGx8jJysvMzc7P0NHS09TV1tfY2drb3N3e3+Dh4uPk5ebn6Onq6+zt7u/w8fLz9PX29/j5+vv8/f7/gAXSJygpKlokY2xhc3NuYW1lWCRjbGFzc2VzXU5TTXV0YWJsZURhdGGjKSssVk5TRGF0YVhOU09iamVjdNIODy4woS+AB4AJ1DIzNA81Njc4XxATZmlyc3RWYWxpZE1lc3NhZ2VJZF8QEmxhc3RWYWxpZE1lc3NhZ2VJZFRzYWx0ETA5EgABCTIT/////8Uhl0+ACNInKDo7XxAUTVREYXRhY2VudGVyU2FsdEluZm+iPCxfEBRNVERhdGFjZW50ZXJTYWx0SW5mb9InKD4/V05TQXJyYXmiPizTDQ4PQUMUoUKAC6FEgAyADVF2EAfSJyhJSlxOU0RpY3Rpb25hcnmiSSzSJyhMTV8QFE1URGF0YWNlbnRlckF1dGhJbmZvok4sXxAUTVREYXRhY2VudGVyQXV0aEluZm8ACAARABoAJAApADIANwBJAEwAUQBTAGUAawByAHoAhQCMAI4AkACSAJQAlgCYAKUArQDBAMsA0wDpAOsA7QDvAPgA+gD/AQQBDAIQAhICFwIiAisCOQI9AkQCTQJSAlQCVgJYAmECdwKMApEClAKZAqICpAKpAsACwwLaAt8C5wLqAvEC8wL1AvcC+QL7Av0C/wMEAxEDFAMZAzADMwAAAAAAAAIBAAAAAAAAAE8AAAAAAAAAAAAAAAAAAANK")!,
            "persistent:authTokenById": Data(base64Encoded: "YnBsaXN0MDDUAQIDBAUGBwpYJHZlcnNpb25ZJGFyY2hpdmVyVCR0b3BYJG9iamVjdHMSAAGGoF8QD05TS2V5ZWRBcmNoaXZlctEICVRyb290gAGkCwwVFlUkbnVsbNMNDg8QEhRXTlMua2V5c1pOUy5vYmplY3RzViRjbGFzc6ERgAKhEYACgAMQBNIXGBkaWiRjbGFzc25hbWVYJGNsYXNzZXNcTlNEaWN0aW9uYXJ5ohkbWE5TT2JqZWN0CBEaJCkyN0lMUVNYXmVteH+Bg4WHiYuQm6SxtAAAAAAAAAEBAAAAAAAAABwAAAAAAAAAAAAAAAAAAAC9")!,
            "temp:globalTimeDifference": Data(base64Encoded: "YnBsaXN0MDDUAQIDBAUGBwpYJHZlcnNpb25ZJGFyY2hpdmVyVCR0b3BYJG9iamVjdHMSAAGGoF8QD05TS2V5ZWRBcmNoaXZlctEICVRyb290gAGiCwxVJG51bGwjQAoAAAAAAAAIERokKTI3SUxRU1ZcAAAAAAAAAQEAAAAAAAAADQAAAAAAAAAAAAAAAAAAAGU=")!,
        ]
        let keychain = Keychain(get: { records[$0] }, set: { records[$0] = $1 }, remove: { records[$0] = nil })
        func load() -> MTContext {
            let context = MTContext(serialization: Serialization(), encryptionProvider: UnusedEncryptionProvider(), apiEnvironment: MTApiEnvironment(deviceModelName: nil), isTestingEnvironment: true, useTempAuthKeys: true)
            context.keychain = keychain
            return context
        }
        let context = load()
        XCTAssertEqual(context.knownDatacenterIds(), [2])
        let info = try XCTUnwrap(context.authInfoForDatacenter(withId: 2, selector: .persistent))
        XCTAssertEqual(info.authKey, Data(0...255))
        XCTAssertEqual(info.authKeyId, -123456789012345)
        XCTAssertEqual(info.authKeyAttributes["v"] as? Int, 7)
        let salt = try XCTUnwrap(info.saltSet.first as? MTDatacenterSaltInfo)
        XCTAssertEqual(salt.salt, -987654321)
        XCTAssertEqual(salt.firstValidMessageId, 12345)
        XCTAssertEqual(salt.lastValidMessageId, 67890)
        let address = try XCTUnwrap(context.addressSetForDatacenter(withId: 2).addressList.first as? MTDatacenterAddress)
        XCTAssertEqual(address.ip, "192.0.2.23")
        XCTAssertEqual(address.port, 443)
        XCTAssertTrue(address.preferForProxy)
        XCTAssertEqual(address.secret, Data(0..<16))
        XCTAssertEqual(context.authTokenForDatacenter(withId: 4) as? Int, 4)
        XCTAssertEqual(context.globalTimeDifference(), 3.25)
        context.updateAuthInfoForDatacenter(withId: 4, authInfo: info, selector: .ephemeralMedia)
        let reopened = load()
        XCTAssertEqual(reopened.authInfoForDatacenter(withId: 2, selector: .persistent)?.authKey, info.authKey)
        XCTAssertEqual(reopened.authInfoForDatacenter(withId: 4, selector: .ephemeralMedia)?.authKey, info.authKey)
    }

    func testSharedUsageCounters() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data([255, 1, 0, 0, 0, 0, 0, 0]).write(to: file)
        let info = MTNetworkUsageCalculationInfo(filePath: file.path, incomingWWANKey: 0, outgoingWWANKey: 1, incomingOtherKey: 2, outgoingOtherKey: 3)
        let writer = MTNetworkUsageManager(info: info)
        writer.addIncomingBytes(1, interface: .cellular)
        writer.addOutgoingBytes(44, interface: .cellular)
        writer.addOutgoingBytes(400, interface: .wifi)
        let reader = MTNetworkUsageManager(info: info)
        let done = expectation(description: "usage")
        let read = reader.currentStats(forKeys: [0, 1, 2, 3], reset: [1], set: [2: 300]).start(next: { stats in
            XCTAssertEqual(stats, [0: 512, 1: 0, 2: 300, 3: 400])
            done.fulfill()
        })
        wait(for: [done], timeout: 5)
        read.dispose()
        XCTAssertEqual(try Data(contentsOf: file).count, 32)
    }

    func testPostboxProxyEntry() throws {
        let data = Data(base64Encoded: "AV8FFUI6dmMBAAAHZW5hYmxlZAABAAAAB3NlcnZlcnMIAgAAAOWWcn5mAAAABGhvc3QECgAAADE5Mi4wLjIuMTMEcG9ydAA4BAAACmNvbm5lY3Rpb24F0HDFyDQAAAACX3QAAAAAAAh1c2VybmFtZQQHAAAAZml4dHVyZQhwYXNzd29yZAQJAAAAc3ludGhldGlj5ZZyflYAAAAEaG9zdAQKAAAAMTkyLjAuMi4xNARwb3J0ALsBAAAKY29ubmVjdGlvbgXQcMXIJAAAAAJfdAABAAAABnNlY3JldAoQAAAAAAECAwQFBgcICQoLDA0ODwxhY3RpdmVTZXJ2ZXIF5ZZyflYAAAAEaG9zdAQKAAAAMTkyLjAuMi4xNARwb3J0ALsBAAAKY29ubmVjdGlvbgXQcMXIJAAAAAJfdAABAAAABnNlY3JldAoQAAAAAAECAwQFBgcICQoLDA0ODwt1c2VGb3JDYWxscwABAAAA")!
        let settings = try XCTUnwrap(PreferencesEntry(data: data).get(ProxySettings.self))
        XCTAssertTrue(settings.enabled)
        XCTAssertTrue(settings.useForCalls)
        XCTAssertEqual(settings.servers.first?.connection, .socks5(username: "fixture", password: "synthetic"))
        XCTAssertEqual(settings.effectiveActiveServer?.connection, .mtp(secret: Data(0..<16)))
        XCTAssertEqual(settings.effectiveActiveServer?.mtProxySettings.secret, Data(0..<16))
    }
}
