import AnimationCache
import Foundation
import MultiAnimationRenderer
import SwiftSignalKit
import XCTest
@testable import DCTMultiAnimationRendererImpl

private final class LoadedAnimationCache: AnimationCache {
    func get(sourceId: String, size: CGSize, fetch: @escaping (AnimationCacheFetchOptions) -> Disposable) -> Signal<AnimationCacheItemResult, NoError> {
        let item = AnimationCacheItem(numFrames: 2, advanceImpl: { _, _ in nil }, resetImpl: {})
        return .single(AnimationCacheItemResult(item: item, isFinal: true))
    }

    func getFirstFrameSynchronously(sourceId: String, size: CGSize) -> AnimationCacheItem? {
        return nil
    }

    func getFirstFrame(queue: Queue, sourceId: String, size: CGSize, fetch: ((AnimationCacheFetchOptions) -> Disposable)?, completion: @escaping (AnimationCacheItemResult) -> Void) -> Disposable {
        completion(AnimationCacheItemResult(item: nil, isFinal: true))
        return EmptyDisposable
    }
}

final class RenderTargetLifetimeTests: XCTestCase {
    private func attach(_ target: MultiAnimationRenderTarget, to renderer: DCTMultiAnimationRendererImpl) -> Disposable {
        return renderer.add(target: target, cache: LoadedAnimationCache(), itemId: "shared", unique: false, size: CGSize(width: 32, height: 32), fetch: { _ in
            return EmptyDisposable
        })
    }

    func testRemovingLastTargetStopsPlayback() {
        let renderer = DCTMultiAnimationRendererImpl()
        let target = MultiAnimationRenderTarget()
        target.shouldBeAnimating = true
        let registration = self.attach(target, to: renderer)
        withExtendedLifetime(target) {
            XCTAssertTrue(renderer.isPlaying)
            registration.dispose()
            XCTAssertFalse(renderer.isPlaying)
        }
    }

    func testRemovingOnlyPlayingTargetOfSharedItemStopsPlayback() {
        let renderer = DCTMultiAnimationRendererImpl()
        let first = MultiAnimationRenderTarget()
        let second = MultiAnimationRenderTarget()
        first.shouldBeAnimating = true
        let a = self.attach(first, to: renderer)
        let b = self.attach(second, to: renderer)
        withExtendedLifetime((first, second)) {
            a.dispose()
            XCTAssertFalse(renderer.isPlaying)
            second.shouldBeAnimating = true
            XCTAssertTrue(renderer.isPlaying)
            b.dispose()
            XCTAssertFalse(renderer.isPlaying)
        }
    }

    func testDeinitKeepsOtherPlayingTargetsAlive() {
        let renderer = DCTMultiAnimationRendererImpl()
        var first: MultiAnimationRenderTarget? = MultiAnimationRenderTarget()
        var second: MultiAnimationRenderTarget? = MultiAnimationRenderTarget()
        first?.shouldBeAnimating = true
        second?.shouldBeAnimating = true
        let a = self.attach(first!, to: renderer)
        let b = self.attach(second!, to: renderer)
        first = nil
        XCTAssertTrue(renderer.isPlaying)
        second = nil
        XCTAssertFalse(renderer.isPlaying)
        a.dispose()
        b.dispose()
    }
}
