import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The flip between launches (the Lean sync core spec, section 12): a session whose every launch builds its manager on
/// the other implementation than the launch before (`TruthSessionDriver(flipsImplementation:)`; the first follows
/// `LEAN_SYNC_CORE`) still ends with the app holding exactly what the server holds. The stored state one path leaves
/// is what the other starts from, so neither may write anything the other reads differently. With `TRUTH_EXTENSION=1`
/// the notification extension polls between steps too, its path drawn per poll independently of the app's
/// (`TruthStep.extensionPoll(otherPath:)`).
final class TruthFlipTests: XCTestCase {
    private let baseDate: Int32 = 1_700_000_000

    /// Seeds 1…200 of the small world, or `TRUTH_FLIP_SEEDS=<first>-<last>` from the test environment.
    func testSessionsThatFlipAtEveryLaunchEndExact() {
        let range = ProcessInfo.processInfo.environment["TRUTH_FLIP_SEEDS"]?.split(separator: "-").compactMap { UInt64($0) } ?? []
        let first: UInt64 = range.count == 2 ? range[0] : 1
        let last: UInt64 = range.count == 2 ? range[1] : 200
        self.runFlippingSessions(first: first, last: last, flipVariants: nil)
    }

    /// The three paths over one Postbox, in turn (old, core, the one machine's; the one machine's phase B): seeds 1…50, or
    /// `TRUTH_FLIP_THREE_SEEDS=<first>-<last>`. On the one machine's target only (each launch names its path, so one
    /// target runs it all).
    func testFlipsAcrossThreePaths() throws {
        try XCTSkipUnless(StateSyncFixture.variant == .oneMachine, "the one machine's target only")
        let range = ProcessInfo.processInfo.environment["TRUTH_FLIP_THREE_SEEDS"]?.split(separator: "-").compactMap { UInt64($0) } ?? []
        let first: UInt64 = range.count == 2 ? range[0] : 1
        let last: UInt64 = range.count == 2 ? range[1] : 50
        self.runFlippingSessions(first: first, last: last, flipVariants: [.old, .core, .oneMachine])
    }

    private func runFlippingSessions(first: UInt64, last: UInt64, flipVariants: [LeanSyncCoreVariant]?) {
        var failures: [String] = []
        for seed in first ... last {
            // Topic lists (M5c) on unless `TRUTH_TOPIC_LIST=0`: a forum and saved messages, and their steps.
            // Read state (M6a) on unless `TRUTH_READ_STATE=0`: the chats' and topics' read marks, and their steps.
            var shape: TruthShape = truthTopicListOn ? TruthShape.small.withTopicLists : .small
            if truthReadStateOn {
                shape = shape.withReadStates
            }
            // The outbox (M6b) on unless `TRUTH_OUTBOX=0`: pins, the archive, drafts and deletions, and their steps.
            if truthOutboxOn {
                shape = shape.withOutbox
            }
            // Monoforums (decision 8) only with `TRUTH_MONOFORUMS=1`: a monoforum and its steps.
            if truthMonoforumsOn {
                shape = shape.withMonoforums
            }
            // Chat folders (decision 4) only with `TRUTH_FOLDERS=1`: the account's folders and their steps.
            if truthFoldersOn {
                shape = shape.withFolders
            }
            // Stickers and custom emoji (decision 6) only with `TRUTH_STICKERS=1`: installed sets, custom emoji, steps.
            if truthStickersOn {
                shape = shape.withStickers
            }
            // Stories (decision 5) only with `TRUTH_STORIES=1`: stories, messages that are their media, steps.
            if truthStoriesOn {
                shape = truthStoryRepliesOn ? shape.withStoryReplies : shape.withStories
            }
            // Drafts made elsewhere (decision 9) only with `TRUTH_DRAFTS=1`; carrying differences unless
            // `TRUTH_DIFFERENCE_CARRIES=0`.
            if truthDraftsOn {
                shape = shape.withDrafts
            }
            if truthDifferenceCarriesOn {
                shape = shape.withDifferenceCarries
            }
            // Pinned saved chats (decision 7) only with `TRUTH_PINNED_SAVED=1`.
            if truthPinnedSavedOn {
                shape = shape.withPinnedSaved
            }
            let session = makeTruthSession(seed: seed, shape: shape, chatListSteps: false, threadSteps: false, topicListSteps: truthTopicListOn, readStateSteps: truthReadStateOn, outboxSteps: truthOutboxOn, monoforumSteps: truthMonoforumsOn, folderSteps: truthFoldersOn)
            let world = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
            let driver: TruthSessionDriver
            do {
                driver = try TruthSessionDriver(world: world, ptsTotalLimit: session.ptsTotalLimit, seed: seed, flipsImplementation: true, flipVariants: flipVariants)
            } catch {
                failures.append("seed \(seed): the session did not start: \(error)")
                continue
            }
            driver.run(session.steps)
            driver.converge()
            let found = driver.compare()
            print("TRUTH flip seed=\(seed) steps=\(session.steps.count) launches=\(driver.launchCount) result=\(found.isEmpty ? "ok" : found.map { $0.description }.joined(separator: "; "))")
            if !found.isEmpty {
                // The steps and every request, on one line, as the long runs print a failing seed.
                print(driver.report(seed: seed, found: found))
                failures.append("seed \(seed): \(found.prefix(3))")
            }
            if !driver.close() {
                failures.append("seed \(seed): the Postbox outlived the session")
            }
        }
        print("TRUTH flip summary seeds=\(first)-\(last) failing=\(failures.count)")
        XCTAssertEqual(failures, [])
    }
}
