# Task DBG: Debug Settings override of `pts_total_limit` (DEBUG builds only)

Area D. Plan order: … → LIM → **DBG** → LOG → DOCS. Needs LIM (it edits `PtsTotalLimit.swift`, which LIM creates).
Apply with `python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py <repo root> DBG --tests`, run the
suite (RED below), then `… DBG --prod`, run it again, then a full app build (DebugSettingsUI has no unit tests).

## Goal

A Debug Settings row, titled "Difference limit" (no underscores in UI text: the action sheet's text item parses
Markdown), sets an override of `pts_total_limit`: App config, 10, 100, 1000 or No limit. It is stored as an
account preference (`PreferencesKeys.stateSyncDebugSettings`, a new `StateSyncDebugSettings`), so
`currentPtsTotalLimit` reads it in the same transaction as the app configuration, and it wins only under `#if DEBUG`.
Purpose (spec section 5): a simulator test account that misses a handful of messages goes through a real reset.

## Today (HEAD 9f61e6ca9c, plus LIM)

- Nothing overrides the limit; `currentPtsTotalLimit` (LIM, `Sources/State/PtsTotalLimit.swift`) reads only the app
  configuration.
- `submodules/DebugSettingsUI/Sources/DebugController.swift` writes settings TelegramCore reads in two ways:
  - shared data through the account manager (`updateNetworkEngineSettings` :1692, `updateLoggingSettings` :1031). The
    poll's transaction is on the account postbox and cannot read these;
  - the account postbox's `PreferencesKeys.networkSettings` (`updateNetworkSettingsInteractively(postbox:…)`,
    :1670-1688), shown through `context.engine.data.subscribe(…ApplicationSpecificPreference(key: PreferencesKeys.networkSettings))`
    (:2031-2036) and read back at :2056.

  `ExperimentalUISettings` lives in TelegramUIPreferences and is not visible to TelegramCore.
- `TelegramEngine.Preferences.update(id:_:)` (`TelegramEngine/Preferences/TelegramEnginePreferences.swift:15`) writes an
  account preferences entry without Postbox at the call site (`TelegramUIPreferences/Sources/ChatArchiveSettings.swift:37`
  uses it). `TelegramEngine.EngineData.subscribe` has a two-item overload (`TelegramEngineData.swift:175`).
- `PreferencesKeyValues` (`Sources/SyncCore/SyncCore_Namespaces.swift:310-354`) ends at `unreadCounterTagsState = 51`.
  52 is unused on this branch and on master.
- DebugController rows: `DebugControllerEntry` (:692, synthesized `Equatable`), `section` (:770), `stableId` (:805),
  `item(…)` (:992), entries built by `debugControllerEntries` (:1853). The list must be strictly increasing by (section,
  sortIndex = stableId), or ItemList traps at runtime (comment at `inputDecTextBackend`, :938-942). The network rows are
  in `videoExperiments2` with ids 104-108 (appended at :1985-1992); 109 is `hostInfo` (section `info`), 111/112 are
  profiling, and 110 is free. Multi-choice rows use `ItemListDisclosureItem` + an action sheet (`videoMessageCameraMode`,
  :1478-1505).
- DebugController does not import Postbox; it is listed in `submodules/Postbox/AllowedPostboxAccess.txt` for its existing
  `.postbox` uses.

## Design

- **Storage:** an account-postbox preferences entry, new key value 52, holding a Codable struct (`StringCodingKey`
  container, `encodeIfPresent`, like `NetworkSettings`). Both pollers already read the limit inside a transaction on
  that postbox, so the override needs no other plumbing. Shared data was rejected: the poll's transaction cannot read it.
- **Semantics:** `ptsTotalLimitOverride: Int32?`. nil means no override; below 1 means no limit; otherwise the value.
  This is the same normalisation as the app configuration, so "App config" and "No limit" are both expressible.
- **DEBUG only:** `currentPtsTotalLimit` reads the entry under `#if DEBUG`; release never reads it. The row is appended
  only under `#if DEBUG`, because it would do nothing anywhere else. The struct, key and updater exist in every build
  (no conditional public API; Telegram-Mac compiles them unchanged).
- **Write path:** `updateStateSyncDebugSettings(engine:_:)` over `engine.preferences.update`, so DebugController gains
  no `.postbox` use and no Postbox import (the PostboxImportCheck lists are untouched).
- **UI:** `ItemListDisclosureItem` labelled with the current value, opening an action sheet (the `videoMessageCameraMode`
  pattern). The value is shown through a two-item `engine.data.subscribe` that replaces the networkSettings-only
  subscription.
- Rejected: an on/off switch for 10. The spec gives 10 as an example; 100, 1000 and No limit make boundaries checkable.
- Rejected: storing the override in the app configuration entry. The server's next fetch would overwrite it, and it would
  also reach release builds.

## Edits

Production (`--prod`):
1. `SyncCore_Namespaces.swift`, anchor `case unreadCounterTagsState = 51` + `}`: adds `case stateSyncDebugSettings = 52`.
2. `SyncCore_Namespaces.swift`, anchor the `emojiGameInfo()` function (:635-639): adds
   `public static let stateSyncDebugSettings: ValueBoxKey` after it.
3. New file `submodules/TelegramCore/Sources/State/StateSyncDebugSettings.swift`: `StateSyncDebugSettings` and
   `updateStateSyncDebugSettings(engine:_:)`.
4. `PtsTotalLimit.swift` (from LIM), anchor the last doc line + `func currentPtsTotalLimit(...) {`: adds a doc paragraph
   and, at the top of the body, the `#if DEBUG` override read.
5. `DebugController.swift`:
   - enum, anchor `case rustMTProtoEngine(Bool)` + `case networkEngineInfo(String)`: adds `case ptsTotalLimitOverride(Int32?)`;
   - `section`, the `videoExperiments2` case list (:794): adds `.ptsTotalLimitOverride`;
   - `stableId`, anchor `case .networkEngineInfo: return 108`: adds `case .ptsTotalLimitOverride: return 110`;
   - `item`, anchor the `.networkEngineInfo` item (:1698-1699): adds the disclosure row and its action sheet;
   - `debugControllerEntries` signature (end of :1853): adds `stateSyncDebugSettings: StateSyncDebugSettings`;
   - entries, anchor the `networkEngineInfo` append (:1991): appends the row under `#if DEBUG`, inside `if let context`;
   - `debugController`, the `preferencesSignal` block (:2031-2036): subscribes to both keys, giving a tuple;
   - the map, anchor :2056: reads `preferences.0` for `NetworkSettings` and `preferences.1` for `StateSyncDebugSettings`;
   - the `debugControllerEntries(...)` call (:2072): passes `stateSyncDebugSettings`.

Tests (`--tests`):
6. New file `submodules/TelegramCore/Tests/StateSync/PtsTotalLimitDebugOverrideTests.swift` (globbed; no BUILD edit).

Production code, as applied:
`submodules/TelegramCore/Sources/SyncCore/SyncCore_Namespaces.swift` — replaces:

```swift
    case unreadCounterTagsState = 51
}
```

with:

```swift
    case unreadCounterTagsState = 51
    case stateSyncDebugSettings = 52
}
```

`submodules/TelegramCore/Sources/SyncCore/SyncCore_Namespaces.swift` — replaces:

```swift
    public static func emojiGameInfo() -> ValueBoxKey {
        let key = ValueBoxKey(length: 4)
        key.setInt32(0, value: PreferencesKeyValues.emojiGameInfo.rawValue)
        return key
    }
```

with:

```swift
    public static func emojiGameInfo() -> ValueBoxKey {
        let key = ValueBoxKey(length: 4)
        key.setInt32(0, value: PreferencesKeyValues.emojiGameInfo.rawValue)
        return key
    }
    
    /// `StateSyncDebugSettings`: Debug Settings for state sync, honoured only in DEBUG builds.
    public static let stateSyncDebugSettings: ValueBoxKey = {
        let key = ValueBoxKey(length: 4)
        key.setInt32(0, value: PreferencesKeyValues.stateSyncDebugSettings.rawValue)
        return key
    }()
```

`submodules/TelegramCore/Sources/State/PtsTotalLimit.swift` — replaces:

```swift
/// reads it before each request and leaves the reset to the app (Q3).
func currentPtsTotalLimit(transaction: Transaction) -> Int32? {
```

with:

```swift
/// reads it before each request and leaves the reset to the app (Q3).
///
/// In DEBUG builds the Debug Settings override (`StateSyncDebugSettings.ptsTotalLimitOverride`) wins when it is set:
/// below 1 it sends no limit, otherwise its value. Release builds never read it.
func currentPtsTotalLimit(transaction: Transaction) -> Int32? {
    #if DEBUG
    if let override = transaction.getPreferencesEntry(key: PreferencesKeys.stateSyncDebugSettings)?.get(StateSyncDebugSettings.self)?.ptsTotalLimitOverride {
        return override >= 1 ? override : nil
    }
    #endif
```

`submodules/DebugSettingsUI/Sources/DebugController.swift` — replaces:

```swift
    case rustMTProtoEngine(Bool)
    case networkEngineInfo(String)
```

with:

```swift
    case rustMTProtoEngine(Bool)
    case networkEngineInfo(String)
    case ptsTotalLimitOverride(Int32?)
```

`submodules/DebugSettingsUI/Sources/DebugController.swift` — replaces:

```swift
        case .disableVideoAspectScaling, .enableNetworkFramework, .enableNetworkExperiments, .rustMTProtoEngine, .networkEngineInfo:
```

with:

```swift
        case .disableVideoAspectScaling, .enableNetworkFramework, .enableNetworkExperiments, .rustMTProtoEngine, .networkEngineInfo, .ptsTotalLimitOverride:
```

`submodules/DebugSettingsUI/Sources/DebugController.swift` — replaces:

```swift
        case .networkEngineInfo:
            return 108
```

with:

```swift
        case .networkEngineInfo:
            return 108
        case .ptsTotalLimitOverride:
            // Appended right after `networkEngineInfo`, in the same section: the id must sort after 108 there
            // (see `inputDecTextBackend`). 109 is `hostInfo`, 111 and 112 are taken.
            return 110
```

`submodules/DebugSettingsUI/Sources/DebugController.swift` — replaces:

```swift
        case let .networkEngineInfo(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
```

with:

```swift
        case let .networkEngineInfo(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .ptsTotalLimitOverride(value):
            let label: String
            if let value {
                label = value >= 1 ? "\(value)" : "No limit"
            } else {
                label = "App config"
            }
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: "Difference limit", label: label, sectionId: self.section, style: .blocks, action: {
                guard let context = arguments.context else {
                    return
                }
                let presentationData = arguments.sharedContext.currentPresentationData.with { $0 }
                let actionSheet = ActionSheetController(presentationData: presentationData)
                var items: [ActionSheetItem] = [
                    ActionSheetTextItem(title: "The pts total limit sent with updates.getDifference, from the next poll on (debug builds only). A small value makes a short offline gap answer differenceTooLong, so the account goes through a real reset.", parseMarkdown: false)
                ]
                let options: [(title: String, value: Int32?)] = [
                    ("App config", nil),
                    ("10", 10),
                    ("100", 100),
                    ("1000", 1000),
                    ("No limit", 0)
                ]
                for option in options {
                    items.append(ActionSheetButtonItem(title: option.title, color: .accent, action: { [weak actionSheet] in
                        actionSheet?.dismissAnimated()
                        let _ = updateStateSyncDebugSettings(engine: context.engine, { settings in
                            var settings = settings
                            settings.ptsTotalLimitOverride = option.value
                            return settings
                        }).start()
                    }))
                }
                actionSheet.setItemGroups([
                    ActionSheetItemGroup(items: items),
                    ActionSheetItemGroup(items: [
                        ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                            actionSheet?.dismissAnimated()
                        })
                    ])
                ])
                arguments.presentController(actionSheet, nil)
            })
```

`submodules/DebugSettingsUI/Sources/DebugController.swift` — replaces:

```swift
networkEngineSettings: NetworkEngineSettings, hasLegacyAppData: Bool, useBetaFeatures: Bool) -> [DebugControllerEntry] {
```

with:

```swift
networkEngineSettings: NetworkEngineSettings, hasLegacyAppData: Bool, useBetaFeatures: Bool, stateSyncDebugSettings: StateSyncDebugSettings) -> [DebugControllerEntry] {
```

`submodules/DebugSettingsUI/Sources/DebugController.swift` — replaces:

```swift
            entries.append(.networkEngineInfo("Engine: \(context.account.network.engineKind.rawValue)"))
```

with:

```swift
            entries.append(.networkEngineInfo("Engine: \(context.account.network.engineKind.rawValue)"))
            #if DEBUG
            // TelegramCore honours the override only in DEBUG builds (`currentPtsTotalLimit`).
            entries.append(.ptsTotalLimitOverride(stateSyncDebugSettings.ptsTotalLimitOverride))
            #endif
```

`submodules/DebugSettingsUI/Sources/DebugController.swift` — replaces:

```swift
    let preferencesSignal: Signal<EnginePreferencesEntry?, NoError>
    if let context = context {
        preferencesSignal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.networkSettings))
    } else {
        preferencesSignal = .single(nil)
    }
```

with:

```swift
    let preferencesSignal: Signal<(EnginePreferencesEntry?, EnginePreferencesEntry?), NoError>
    if let context = context {
        preferencesSignal = context.engine.data.subscribe(
            TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.networkSettings),
            TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.stateSyncDebugSettings)
        )
    } else {
        preferencesSignal = .single((nil, nil))
    }
```

`submodules/DebugSettingsUI/Sources/DebugController.swift` — replaces:

```swift
        let networkSettings: NetworkSettings? = preferences?.get(NetworkSettings.self)
```

with:

```swift
        let networkSettings: NetworkSettings? = preferences.0?.get(NetworkSettings.self)
        let stateSyncDebugSettings: StateSyncDebugSettings = preferences.1?.get(StateSyncDebugSettings.self) ?? StateSyncDebugSettings.defaultSettings
```

`submodules/DebugSettingsUI/Sources/DebugController.swift` — replaces:

```swift
hasLegacyAppData: hasLegacyAppData, useBetaFeatures: useBetaFeatures), style: .blocks)
```

with:

```swift
hasLegacyAppData: hasLegacyAppData, useBetaFeatures: useBetaFeatures, stateSyncDebugSettings: stateSyncDebugSettings), style: .blocks)
```

New file `submodules/TelegramCore/Sources/State/StateSyncDebugSettings.swift`:

```swift
import Foundation
import Postbox
import SwiftSignalKit

/// State-sync settings set from Debug Settings. They live in the account's preferences
/// (`PreferencesKeys.stateSyncDebugSettings`), so the transaction that starts a poll can read them, and TelegramCore
/// honours them only in DEBUG builds: a release build never reads them.
public struct StateSyncDebugSettings: Codable, Equatable {
    /// Replaces the app-configuration `pts_total_limit` (`currentPtsTotalLimit`). nil: no override, the app
    /// configuration decides. Below 1: no limit. Otherwise the limit sent; a small value (10) makes a short offline
    /// gap answer `updates.differenceTooLong`, so a test account goes through a real reset on a simulator.
    public var ptsTotalLimitOverride: Int32?

    public static var defaultSettings: StateSyncDebugSettings {
        return StateSyncDebugSettings(ptsTotalLimitOverride: nil)
    }

    public init(ptsTotalLimitOverride: Int32?) {
        self.ptsTotalLimitOverride = ptsTotalLimitOverride
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.ptsTotalLimitOverride = try container.decodeIfPresent(Int32.self, forKey: "ptsTotalLimitOverride")
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encodeIfPresent(self.ptsTotalLimitOverride, forKey: "ptsTotalLimitOverride")
    }
}

/// Updates `StateSyncDebugSettings` in the account's preferences (Debug Settings).
public func updateStateSyncDebugSettings(engine: TelegramEngine, _ f: @escaping (StateSyncDebugSettings) -> StateSyncDebugSettings) -> Signal<Never, NoError> {
    return engine.preferences.update(id: PreferencesKeys.stateSyncDebugSettings, { entry in
        let current = entry?.get(StateSyncDebugSettings.self) ?? StateSyncDebugSettings.defaultSettings
        return PreferencesEntry(f(current))
    })
}
```

## Tests

New file `submodules/TelegramCore/Tests/StateSync/PtsTotalLimitDebugOverrideTests.swift`:

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

extension StateSyncFixture {
    /// Stores the Debug Settings state-sync settings that `currentPtsTotalLimit` reads.
    func seedStateSyncDebugSettings(_ settings: StateSyncDebugSettings) {
        self.transaction { transaction -> Void in
            transaction.setPreferencesEntry(key: PreferencesKeys.stateSyncDebugSettings, value: PreferencesEntry(settings))
        }
    }
}

/// The Debug Settings override of `pts_total_limit` (`StateSyncDebugSettings.ptsTotalLimitOverride`). DEBUG builds
/// send it instead of the app configuration's value; other builds ignore it. The test target is built in DEBUG
/// (`Make.py test` forces `debug_sim_arm64`); the `#else` branches keep each test meaningful in any other build.
final class PtsTotalLimitDebugOverrideTests: StateSyncTestCase {
    /// A set override wins over the app configuration.
    func testOverrideWinsOverAppConfiguration() {
        self.fixture.seedAppConfiguration(["pts_total_limit": 500])
        self.fixture.seedStateSyncDebugSettings(StateSyncDebugSettings(ptsTotalLimitOverride: 10))
        self.launchIdle()

        #if DEBUG
        let expected: Int32? = 10
        #else
        let expected: Int32? = 500
        #endif
        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: self.baseDate, qts: 5, ptsTotalLimit: expected)
    }

    /// An override below 1 ("No limit") sends no limit, whatever the app configuration says.
    func testOverrideBelowOneSendsNoLimit() {
        self.fixture.seedAppConfiguration(["pts_total_limit": 500])
        self.fixture.seedStateSyncDebugSettings(StateSyncDebugSettings(ptsTotalLimitOverride: 0))
        self.launchIdle()

        #if DEBUG
        let expected: Int32? = nil
        #else
        let expected: Int32? = 500
        #endif
        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: self.baseDate, qts: 5, ptsTotalLimit: expected)
    }

    /// Stored settings without an override ("App config") leave the app configuration in charge.
    func testSettingsWithoutOverrideKeepTheAppConfiguration() {
        self.fixture.seedAppConfiguration(["pts_total_limit": 500])
        self.fixture.seedStateSyncDebugSettings(StateSyncDebugSettings(ptsTotalLimitOverride: nil))
        self.launchIdle()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: self.baseDate, qts: 5, ptsTotalLimit: 500)
    }
}

/// The notification extension reads the limit through the same function, so the override reaches it too.
final class PtsTotalLimitDebugOverrideNotificationExtensionTests: StateSyncTestCase {
    override var fixtureProfile: StateSyncFixture.OpenProfile {
        return .notificationExtension
    }

    func testExtensionSendsTheOverride() {
        self.fixture.seedAppConfiguration(["pts_total_limit": 500])
        self.fixture.seedStateSyncDebugSettings(StateSyncDebugSettings(ptsTotalLimitOverride: 10))
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            state: StateSyncApi.state(pts: 150, qts: 5, date: self.baseDate + 10, seq: 10)
        )))

        XCTAssertEqual(self.fixture.wait(self.stateManager.standalonePollDifference()), true)

        #if DEBUG
        let expected: Int32? = 10
        #else
        let expected: Int32? = 500
        #endif
        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        self.assertGetDifference(0, pts: 100, date: Int32.max, qts: 5, ptsTotalLimit: expected)
    }
}

/// `StateSyncDebugSettings` is a new persisted preferences entry; every value it can hold survives a round trip.
final class StateSyncDebugSettingsCodingTests: XCTestCase {
    func testRoundTripsThroughAPreferencesEntry() {
        for value in [nil, 0, 10, Int32.max] as [Int32?] {
            let settings = StateSyncDebugSettings(ptsTotalLimitOverride: value)
            XCTAssertEqual(PreferencesEntry(settings)?.get(StateSyncDebugSettings.self), settings, "override \(String(describing: value))")
        }
    }
}
```

### Expected RED (after `--tests`, before `--prod`)

The test target does not compile: `cannot find 'StateSyncDebugSettings' in scope` and
`type 'PreferencesKeys' has no member 'stateSyncDebugSettings'` in PtsTotalLimitDebugOverrideTests.swift. The new
API is what the tests exercise, so there is no assertion-level RED. After `--prod` the suite compiles and is green. The
test build is DEBUG (`Make.py test` forces `debug_sim_arm64`), so the `#if DEBUG` expectations are the ones that run.

## Expected count

+5 tests (PtsTotalLimitDebugOverrideTests 3, PtsTotalLimitDebugOverrideNotificationExtensionTests 1,
StateSyncDebugSettingsCodingTests 1). Executed 421 → 426 in plan order.

## Risks

- DebugController has no unit tests. Only the full app build compiles it (`Make.py build`, `-warnings-as-errors`). By
  hand, in a DEBUG build: Debug Settings shows "Difference limit" labelled "App config" after "Engine: …"; choosing 10
  changes the label to "10", and the next poll sends 10 (`STATE_SYNC_LOG`, or the State log once LOG lands).
- ItemList ordering: the row is appended right after `networkEngineInfo` (108) in the same section, and the next
  appended entry is `hostInfo` (section `info`) or `collectCpuProfile` (section `profiling`), so the order stays strictly
  increasing. A wrong id traps at runtime, not at build time.
- Preferences key 52 is a new persisted key: unused on this branch and on master; Telegram-Mac shares this file. A
  branch that also claims 52 collides at merge; a reviewer should check.
- The override persists in the account's postbox across launches; release builds never read it. In a DEBUG build it
  also applies to the notification extension (same function), which is wanted for the manual reset check.
- `preferencesSignal` changes type; the only consumer is the `map` edited here (:2056).
- **No Markdown underscores in the UI text** (controller ruling 4). `ActionSheetTextItem` parses Markdown by default
  (`Display/Source/ActionSheetTextItem.swift:16`, `parseMarkdown: Bool = true`), so "pts_total_limit" would have
  rendered "total" in italics. The row is titled "Difference limit", the sheet says "pts total limit", and the text
  item passes `parseMarkdown: false` as well.

## Commit message

```
Debug Settings: override pts_total_limit in debug builds

A Debug Settings row (App config / 10 / 100 / 1000 / No limit) stores
StateSyncDebugSettings in the account's preferences; currentPtsTotalLimit lets it win over
the app configuration only under #if DEBUG, so a simulator test account can go through a
real differenceTooLong reset after a short offline gap.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
