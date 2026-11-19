import Foundation
import UIKit
import TelegramCore
import MessageWidget
import WidgetExtensionProtocol
import WidgetRuntimeExtensionLib

private final class WidgetDebugBundleAnchor {}

/// A resource bundle the DEBUG app carries in its framework (TelegramUI's `data`), nil in release builds.
private func widgetDebugBundleRoot(_ name: String) -> URL? {
    let outer = Bundle(for: WidgetDebugBundleAnchor.self)
    return Bundle(path: outer.bundlePath + "/\(name).bundle")?.resourceURL
}

/// widget-sandbox v0.1.0's conformance set as its test channel posts it (`channel.json`): each widget with its anchors and
/// caption, then its reference pictures. Empty without `WidgetConformance.bundle`.
func widgetConformanceDebugPosts() -> [EngineLocalWidgetPost] {
    guard let root = widgetDebugBundleRoot("WidgetConformance"), let data = try? Data(contentsOf: root.appendingPathComponent("channel.json")), let posts = try? MessageWidgetChannel.posts(fromJSON: data) else {
        return []
    }
    return posts.compactMap { post in
        guard let html = try? String(contentsOf: root.appendingPathComponent(post.widget), encoding: .utf8) else {
            return nil
        }
        let photos = post.photos.compactMap { path -> EngineLocalWidgetPost.Photo? in
            guard let png = try? Data(contentsOf: root.appendingPathComponent(path)), let image = UIImage(data: png)?.cgImage else {
                return nil
            }
            return EngineLocalWidgetPost.Photo(png: png, width: Int32(image.width), height: Int32(image.height))
        }
        // widget-sandbox v0.2.1: the post's message kind and state, so the inserted widget runs with them. Its requests
        // fail (a local message means nothing to the server) and nothing polls it.
        let context = post.message?.kind.context(viewer: nil)
        // widget-sandbox v0.4.0: a widget the client draws its time over is posted without a caption, then with it above.
        return EngineLocalWidgetPost(html: html, width: post.width, height: post.height, caption: post.captionPlacement == .none ? "" : post.caption, photos: photos, isCopy: context?.isCopy ?? false, canQuery: context?.canQuery ?? false, backgroundQuery: context?.backgroundQuery ?? false, chatData: post.message?.chatData.map { Data($0.utf8) }, publicData: post.message?.publicData.map { Data($0.utf8) }, captionAbove: post.captionPlacement == .above)
    }
}

/// The conformance cases that run on a bot's profile page (`auto/46`–`48`: a header with `"surface": "profile"`), by file
/// name, for Debug Settings ▸ "Open widget profile page". Empty without `WidgetConformance.bundle`.
public func widgetProfilePageDebugCases() -> [(name: String, html: String)] {
    guard let root = widgetDebugBundleRoot("WidgetConformance"), let names = try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("auto").path) else {
        return []
    }
    return names.filter { $0.hasSuffix(".html") }.sorted().compactMap { name in
        guard let html = try? String(contentsOf: root.appendingPathComponent("auto").appendingPathComponent(name), encoding: .utf8), html.contains("\"surface\":\"profile\"") else {
            return nil
        }
        return (name: name, html: html)
    }
}

/// widget-sandbox v0.3.0's renderer stress kit (manifest.json and widgets/), nil without `WidgetStress.bundle`.
func widgetStressDebugKitRoot() -> URL? {
    return widgetDebugBundleRoot("WidgetStress")
}

/// The client's game examples (`MessageWidget/Fixtures` 11–14), to play with several fingers: each a widget with auto
/// anchors and its file name as caption. Empty without `WidgetGames.bundle`.
func widgetGamesDebugPosts() -> [EngineLocalWidgetPost] {
    guard let root = widgetDebugBundleRoot("WidgetGames"), let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else {
        return []
    }
    return names.filter { $0.hasSuffix(".html") }.sorted().compactMap { name in
        guard let html = try? String(contentsOf: root.appendingPathComponent(name), encoding: .utf8) else {
            return nil
        }
        return EngineLocalWidgetPost(html: html, width: 0, height: 0, caption: name, photos: [])
    }
}


/// Debug Settings ▸ "Widget extension self-test" (DEBUG builds): pings the message widget runtime extension, then boots
/// each widget game (`WidgetGames.bundle`) in it and in this process, and compares their sizes and tree dumps.
@available(iOS 26.0, *)
public func widgetExtensionDebugSelfTest() async -> String {
    let started = Date()
    let host = MessageWidgetExtensionHost.shared
    let ping: WidgetExtensionReply
    do {
        ping = try await host.send(.ping)
    } catch {
        return "The extension did not answer: \(error)"
    }
    guard let root = widgetDebugBundleRoot("WidgetGames"), let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else {
        return "pid \(ping.pid): no WidgetGames.bundle to compare"
    }
    let documents = names.filter { $0.hasSuffix(".html") }.sorted()
    let local = WidgetExtensionService()
    var matches = 0
    var lines: [String] = []
    for name in documents {
        guard let html = try? Data(contentsOf: root.appendingPathComponent(name)) else {
            continue
        }
        let expected = local.handle(.selfTest(html: html, width: 360))
        do {
            let remote = try await host.send(.selfTest(html: html, width: 360), timeout: 10.0)
            if remote.failure == nil, remote.width == expected.width, remote.height == expected.height, remote.treeDumpHash == expected.treeDumpHash {
                matches += 1
            } else {
                lines.append("\(name): \(remote.failure ?? "differs")")
            }
        } catch {
            lines.append("\(name): \(error)")
        }
    }
    let ms = Int(Date().timeIntervalSince(started) * 1000.0)
    return (["\(matches)/\(documents.count) match, pid \(ping.pid), \(ms) ms"] + lines).joined(separator: "\n")
}
