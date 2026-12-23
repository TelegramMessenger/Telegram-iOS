# Settings v2, plan 1: the gifts' fixes and the shared page core — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the gifts' two open review findings, then move profile v2's header and page motion out of
`ProfileScreenComponent.View` into one shared page core, with profile v2's behaviour unchanged, ready for the Settings
screen to use.

**Architecture:** Two of the spec's slices, 1 and 2. A third, slice 0, re-checks the Settings inventory first.
- The core is a set of internal types in the ProfileScreen module (`Sources/PageCore/`):
  - `ProfilePageMotion` holds the bake's orchestration. It takes synthetic inputs, so it compiles into the existing
    test library.
  - `ProfilePageCore` owns the page's views, state and the header's per-frame pass.
  - `ProfilePageCoreHost` is what the screen view supplies: gates, its cards, and the calls that must run inside the
    core's order.
  - `ProfilePageCoreController` is what the controller supplies: gifts, music, avatar setup, appearance, action
    routing.
- `ProfileScreenComponent.View` becomes the core's first host and `ProfileScreen` its first controller. Settings
  (plans 2+) is the second of each.
- **The order of work:** Task 5 makes the one testable piece, test first. Tasks 6–10 are moves, each re-recording the
  scenarios its code governs against Task 4's baseline. Task 11 re-records everything.

**Tech Stack:** Swift, UIKit, ComponentFlow, CoreList's `PhysicsScrollEngine`, Core Animation keyframes, Bazel via `Make.py`.

**Spec:** `docs/superpowers/specs/2026-11-20-settings-v2-design.md` (§2.4, §4.2, §5 slices 0–2).

**Later plans** are written after this one lands on master, against the core as built: Settings at rest (slice 3),
accounts/suggestions/mini apps (4), search and edit (5), the outward contract (6), the parity sweep (7).

## Global Constraints

- **Profile v2's behaviour must not change** (spec §3, anti-goals): its look, its motion, the gifts' bake, the chat →
  profile expansion, the scroll chain into the tabs, edit mode.
- **One implementation of the header and its pass.** Nothing is copied: code moves.
- **No Settings-only branches in `ProfileScreenComponent`.** This plan adds no Settings code at all.
- **The pass's rules** (`ProfileScreen/CLAUDE.md`):
  - every key the pass writes is written at every vertex;
  - read the state, never model layers, per tick;
  - offset writes and halts during a drag keep the drag;
  - a removal and the writes after it commit together.
- **Rules for new code:**
  - no `UILabel` in new views;
  - no `import Postbox`/`.postbox` in new files (`build-system/Make/PostboxImportCheck.py` runs on every build);
  - system font, no `.kern`.
- **Warnings are errors** in these modules: no unused variables, no dead `is`/`as?`.
- **Git:**
  - commit on `settings-v2`;
  - never stage `submodules/TgVoipWebrtc/tgcalls` or `third-party/wallet-engine/wallet-engine` (dirty gitlinks, not
    ours);
  - never push: the core is proposed to the user for master on its own after Task 11;
  - every commit message ends with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- **K2 rules.** K2 is `E643A78E-DB62-4DA4-9F54-BD0836F434AF`, a real signed-in account shared with the user.
  - Check the screen before every tap.
  - Never capture the chat list: crop to the area under test and delete full captures.
  - Never Delete, Report, send, vote, pay, pin, wear, transfer or sell.
  - In menus, dismiss only. In edit mode, leave with Cancel, never Done.
  - Install only on K2.
  - Delete recordings once they have been read, except the before/after set (Task 4), kept git-ignored under
    `.superpowers/reference/settings-v2-core/`.
  - @monk's chat charges Stars: never send there.
  - A down-up on a gift's drop opens its gift screen: grab drops with a drag, and back out of any gift screen without
    acting.
- **K2's Profile v2 flag** is off (the user's choice). Turn it on in Task 3 and off again at the end of Task 11 (the
  user allowed exactly that).
- **Not in this plan** (later plans move these, each a smaller, targeted change to the same file):
  - the edit page's builders: `layOutEditing`, the My Profile rows and facts, the edit cards;
  - `ProfileActionEnvironment.controller`, typed `ProfileScreen`.

  Settings' edit mode (plan 5) and its actions (plan 3) need them generalised. The core here takes only the header's
  edit switch.

## Commands

The worktree guard refuses `source ~/.zshrc` inline, so builds and tests run through wrapper scripts the executor writes
in its scratchpad. Each script sources `~/.zshrc`, `cd`s to the worktree, runs the command into a log and appends the
exit code. Read the log's own exit code, never the task's.

- **Build:**
  ```
  python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir ~/telegram-bazel-cache build --continueOnError
  --configurationPath build-system/appstore-configuration.json
  --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git
  --gitCodesigningType development --gitCodesigningUseCurrent --buildNumber=1 --configuration=debug_sim_arm64
  ```
- **Test:** `… test …` (the same flags without `--buildNumber`/`--configuration`) with `--target` repeated. The
  targets this plan uses:
  - `//submodules/TelegramUI/Components/PeerInfo/ProfileMotion:ProfileMotionTests`
  - `//submodules/TelegramUI/Components/PeerInfo/ProfileModel:ProfileModelTests`
  - `//submodules/TelegramUI/Components/PeerInfo/ProfileScreen:ProfilePageScrollerTests`

  After a test run, `bazel-bin` points at the test configuration: build again before installing.
- **Install on K2:** the root `CLAUDE.md`'s whole-`.app` copy, from `bazel-bin/Telegram/Telegram.ipa`.
  - Compare the `TelegramUIFramework` md5 of the source and the installed copy.
  - Confirm a string only this build has is in the installed `TelegramUIFramework`.
- **Recording:**
  - `xcrun simctl io <K2> recordVideo --codec h264 <file>.mov` (stop it with SIGINT);
  - `tools/animation_sheet.py` for frame sheets and `--track` for per-element positions.
- **Driving K2:** `axe` (`axe touch --down --up --delay 0.08 -x … -y … --udid <K2>` for taps; `axe swipe … --duration
  0.25 --delta 15` for a fling).
  - If one `axe touch` takes more than a fraction of a second, restart K2 first (root `CLAUDE.md`, after checking
    nobody uses it).
  - Profiles open with `xcrun simctl openurl <K2> "tg://resolve?domain=<name>&profile"`: @durov has five pinned
    collectibles; @monk has music, colour and gifts.

## Review Focus

1. **A layout that runs mid-flight on a profile with gifts** (status, data, keyboard): the header's re-record and the
   drops' re-record must stay on one timeline after the move. Task 7 re-records S13: a fling with a relayout forced
   mid-flight through Task 3's hook.
2. **The chat-title expansion's loan** while the page is moving: the loan halts the motion, re-parents header views and
   returns them. A core that owns those views must hand the same views to the loan. Task 10 re-records S2 and S3.
3. **Edit mode entered while a flight runs**, and left with Cancel: the header's edit switch cross-dissolves content the
   profile owns (cards) and content the core owns (header). Task 10 re-records S10.
4. **The scroll chain into a pinned Media tab:** the page's pan drives one combined offset over the core's scroller and
   the profile's tab. The link and the release live on opposite sides of the seam. Task 8 re-records S11.
5. **The music island appearing** after the page laid out (a status change): the content shift slides cards (profile)
   and header pills (core) together. Task 9 re-records S9.

---

### Task 1: Re-pin the Settings inventory (spec slice 0)

**Files:**
- Modify: `docs/superpowers/reports/2026-11-10-profile-v2/Q-settings-inventory.md` (its "Pinning" paragraph near the top)

**Interfaces:**
- Produces: a "Re-pinned 2026-11-20" note that plans 2+ read instead of re-checking.

- [ ] **Step 1: List what changed in the files Q cites since its pin.**

Run: `git diff --stat 7b9f194672 HEAD -- submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources submodules/TelegramUI/Components/PeerInfo/PeerInfoData/Sources submodules/TelegramUI/Sources/TelegramRootController.swift submodules/SettingsUI/Sources`

Expected:
- `PeerInfoScreenSettingsActions.swift`: e777572b6c, Money refreshes the app configuration once before "unavailable".
- `PeerInfoSettingsTabActions.swift`: abe752b998, `isSideList: false`.
- `TelegramRootController.swift`: a removed import, so its cited lines move up by one from line 22 (TRC:245 is now
  :244).
- Other files touched by profile v2's squashes and the gifts work: read each hunk, and note any that touches a cited
  range.

- [ ] **Step 2: Write the note.** Under "Pinning", add one paragraph: "Re-pinned 2026-11-20 at `<HEAD>`". It lists:
  - each delta from Step 1 with the section it affects (§4.4 Money's tap, §4.3's preview, every TRC cite −1);
  - Q's short names for files that are now named differently: `SI` = `PeerInfoSettingsItems.swift`, `STA` =
    `PeerInfoSettingsTabActions.swift`, `PSA` = `PeerInfoScreenSettingsActions.swift`.

- [ ] **Step 3: Commit** the inventory: "Settings v2: the Settings inventory re-pinned at <HEAD>".

### Task 2: Gifts I1 in the bake: an id change survives a re-record and a truncate

**Files:**
- Modify: `submodules/TelegramUI/Components/PeerInfo/ProfileMotion/Sources/ProfileGiftOrbitBake.swift`
- Test: `submodules/TelegramUI/Components/PeerInfo/ProfileMotion/Tests/ProfileGiftOrbitBakeTests.swift`

**Interfaces:**
- Produces:
  - `public struct ProfileGiftIdsChange: Equatable { public let t: Double; public let ids: [String]; public init(t: Double, ids: [String]) }`
  - `ProfileGiftOrbitBake.idsChanges: [ProfileGiftIdsChange] { get }`: every change `resimulate(from:ids:)` made, and
    the ones the bake was made with, in time order.
  - `ProfileGiftOrbitBake.init(orbit:flights:orbitTime:pulse:idsChanges: [ProfileGiftIdsChange] = [])`: changes
    carried from an earlier bake of the same motion, on this bake's clock.
  - `ProfileGiftOrbitBake.idsChanges(after t: Double) -> [ProfileGiftIdsChange]`: the changes later than `t`, their
    times shifted by `−t` (for a re-record that begins `t` into this one).

**The rule** (the implementer cannot infer it):
- **Where a change applies:** from the last vertex at or before its time.
- **In `append(t:inputs:)`:** before stepping from `last`, the latest change with `last.t <= change.t < t` becomes
  `last`'s `idsAfter`, unless `last` already carries those ids. Replace the stored vertex, as `resimulate`'s
  equal-time branch does, so `state(at:)` agrees.
- **For the first vertex:** the latest change with `change.t <= t` is applied to the orbit (`setIds`) before it is
  placed.
- **`resimulate(from:ids:)`:** records `(t, ids)` in `idsChanges` and drops any recorded change later than `t`.
- **`truncate(to:)`:** keeps `idsChanges`.

- [ ] **Step 1: Write the failing tests** (in `ProfileGiftOrbitBakeTests`, with its `makeOrbit`/`bakeOf`/`inputsAt`
  helpers):

```swift
func test_aBakeCarryingItsIdsChangesMatchesTheResimulatedOne() {
    let times = (0 ... 60).map { Double($0) / 120.0 }
    let first = self.bakeOf(ids: ["a", "b", "c"], times: times)
    first.resimulate(from: 0.25, ids: ["a", "b", "c", "d"])
    XCTAssertEqual(first.idsChanges, [ProfileGiftIdsChange(t: 0.25, ids: ["a", "b", "c", "d"])])
    let second = ProfileGiftOrbitBake(orbit: self.makeOrbit(ids: ["a", "b", "c"]).snapshot(), flights: [:], orbitTime: 0.0, pulse: .silence, idsChanges: first.idsChanges)
    for t in times {
        second.append(t: t, inputs: self.inputsAt())
    }
    XCTAssertEqual(second.vertices.map(\.drops), first.vertices.map(\.drops))
}

func test_aTruncatedBakeAppliesALaterIdsChangeAgain() {
    let times = (0 ... 60).map { Double($0) / 120.0 }
    let bake = self.bakeOf(ids: ["a", "b", "c"], times: times)
    bake.resimulate(from: 0.4, ids: ["a", "b", "c", "d"])
    bake.truncate(to: 31)
    for t in times.dropFirst(31) {
        bake.append(t: t, inputs: self.inputsAt())
    }
    XCTAssertTrue(bake.vertices.last?.drops.contains(where: { $0.moment.id == "d" }) ?? false)
    XCTAssertEqual(bake.idsChanges.count, 1)
}

func test_idsChangesAfterATimeAreOnTheLaterBakesClock() {
    let bake = self.bakeOf(ids: ["a", "b", "c"], times: (0 ... 60).map { Double($0) / 120.0 })
    bake.resimulate(from: 0.4, ids: ["a", "b"])
    let carried = bake.idsChanges(after: 0.1)
    XCTAssertEqual(carried.count, 1)
    XCTAssertEqual(carried.first?.t ?? 0.0, 0.3, accuracy: 1e-9)
    XCTAssertEqual(carried.first?.ids, ["a", "b"])
    XCTAssertTrue(bake.idsChanges(after: 0.45).isEmpty)
}
```

- [ ] **Step 2: Run them to see them fail.**

Run: the test command with `--target //submodules/TelegramUI/Components/PeerInfo/ProfileMotion:ProfileMotionTests`
Expected: a compile failure (`ProfileGiftIdsChange` and `idsChanges` don't exist yet). Then, once the type and an
empty `idsChanges` exist, FAIL in the truncate test (no "d" after the re-append) and in the carry test (the drops
differ from vertex 30 on).

- [ ] **Step 3: Implement the rule above** in `ProfileGiftOrbitBake.swift`.

- [ ] **Step 4: Run them to see them pass,** with the whole ProfileMotion suite.

Run: the same target.
Expected: all ProfileMotionTests pass, including `test_resimulatingFromATimeWithNewIdsKeepsEverythingBeforeIt`.

- [ ] **Step 5: Commit** both files: "Profile v2: a gifts change during a page motion survives a re-record or a
  brake's truncate (the bake keeps its id changes)".

### Task 3: Gifts I1 and I2 in the orbits view, and a DEBUG hook that reproduces I1

**Files:**
- Modify: `submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/ProfileGiftOrbitsView.swift`:
  - `recordMotion` at about :488;
  - `endMotion` at :567;
  - `beginTouch` at :1094.
- Modify: `submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/ProfileScreen.swift`:
  - the hook, beside `TG_PROFILE_GIFTS_DELAY_MS` at :27;
  - `orbitGifts` at :605.
- Modify: `submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/ProfileScreenComponent.swift`:
  `pageFlightChanged` at about :1956, one DEBUG call.
- Modify: `submodules/TelegramUI/Components/PeerInfo/ProfileScreen/CLAUDE.md` ("The gifts' baked motion").

**Interfaces:**
- Consumes: Task 2's `idsChanges`, `init(…idsChanges:)` and `idsChanges(after:)`.
- Produces: the DEBUG env `TG_PROFILE_GIFTS_CHANGE_ON_FLING=1` and `ProfileScreen.debugPageFlightStarted()` (DEBUG).
  Tasks 4–11 use the env; Task 5 moves the call.

**The changes:**
- **I1, carrying the changes.** In `recordMotion`'s vertex 0:
  - A same-begin re-record builds its bake with `idsChanges: running.bake.idsChanges`.
  - A re-record from the running bake's state at a new begin passes
    `idsChanges: running.bake.idsChanges(after: begin - running.begin)`.
  - A bake from the live orbit passes none.
- **I1, the net.** In `endMotion`, right after `self.orbit.restore(state.orbit)`: `self.orbit.setIds(self.gifts.map(\.id))`.
- **I2.** In `beginTouch` only, the bake's end and the live layout commit together:
  - one `CATransaction` (`setDisableActions(true)`) around `endMotion(isLeftToFinish: false)` and
    `layoutDrops(dt: 0.0)`;
  - `endMotion`'s own transaction then nests and commits with it.

  The other callers of `endMotion` (the header's `onRemove`, `recordMotion`'s not-shown branch) stay as they are.
- **The hook** (`#if DEBUG`, read once like `TG_PROFILE_GIFTS_DELAY_MS`). It changes the controller's gifts, because the
  pass reads `controller.orbitGifts` (`applyGiftOrbits`, `ProfileScreenComponent.swift:2549`), so a relayout would
  otherwise bring the gift back.
  - The view's `pageFlightChanged` calls `controller?.debugPageFlightStarted()` when a flight starts.
  - On the first such call after `orbitIntro.hasLanded`, with two or more `orbitGifts`:
    - 0.1 s later, `orbitGifts.removeLast()` and `updateGiftOrbits()` (the orbits view alone);
    - 0.05 s after that, `relayoutPage()`, which re-records the running motion.
  - Once per process. NSLog "PROFILE-GIFTS change-on-fling" when it fires.

- [ ] **Step 1: Add only the hook.** Build. Install on K2. This is the failing check.
  - Turn K2's Profile v2 flag on: `tg://settings/enable_log` › the "Profile v2" row. Tasks 4–11 need it; Task 11
    turns it off.
  - Launch with `SIMCTL_CHILD_TG_PROFILE_GIFTS_CHANGE_ON_FLING=1`.
  - Open @durov's profile. Wait 3 s, then fling up once.
  - Record the fling, starting 1 s before it, and confirm the log line.

  Expected (RED): the re-record starts from the bake's first state with five ids, so the removed gift's drop goes on
  orbiting through the whole fling. At the fling's end the live orbit restores five satellites. Before predicting what
  happens next, read `layoutDrops` to see what it does with a satellite whose gift is gone. Ledger what the frames show
  (expected: the drop vanishes at once at the end with no spring-out, or stays).

- [ ] **Step 2: Try to reproduce I2.**
  - Slow UIKit animations 10× (memory `reference_sim_slow_animations_lldb`) and open @durov.
  - Close the expanded photo (its closing spring is baked).
  - While the spring runs, drag a drop: `axe touch --down` on the drop, then a short `axe swipe` from it. Never a
    down-up: that opens the gift's screen.
  - Record it.

  Expected (RED): a frame or two where the drops stand where the bake would end, then jump back. If the timing cannot
  be hit in 5 tries, ledger it ("I2 not reproducible on K2 by axe; fixed by inspection") and go on.

- [ ] **Step 3: Implement I1 and I2** as above.

- [ ] **Step 4: Build, run the ProfileMotion and `ProfilePageScrollerTests` targets, install, and repeat Steps 1–2.**

Expected:
- Step 1: the removed drop springs out about 0.1 s into the fling, on the render server, and four drops orbit at rest
  with four-drop spacing.
- Step 2: no frame where the drops jump.
- Both test targets pass.

- [ ] **Step 5: Notes and commit.**
  - In `ProfileScreen/CLAUDE.md`'s "The gifts' baked motion", replace the "Not checked" line's grab-mid-bake item with
    the result, and add the hook beside `TG_PROFILE_GIFTS_DELAY_MS`.
  - Commit the three files: "Profile v2: gifts changed mid-motion are kept through a re-record; a grab mid-bake writes
    the drops' live layout in the removal's transaction".

### Task 4: Record profile v2's "before"

**Files:**
- Create (git-ignored): `.superpowers/reference/settings-v2-core/before/<scenario>.mov`, its sheets and `bake_cost.log`
- Create: the plan's ledger table, in `.superpowers/sdd/2026-11-20-settings-v2-1-shared-core/progress.md`
  ("Before" rows)

**Interfaces:**
- Produces: the baseline Tasks 7–11 compare against, built from Task 3's commit. Each row gives:
  - the scenario;
  - the file;
  - the tracked elements;
  - the measures below.

**The measures.** axe's timing differs between runs, so frames are never compared one to one. For each scenario,
record:
- **End state:** the tracked elements' positions at rest.
- **Follow:** each tracked element's position as a function of the page's offset. Track the card's top edge for the
  offset. Sample it at 10 offsets across the motion.
- **Smoothness:** each tracked element's largest jump between consecutive frames.
- **Defects:** any frame where an element is missing, doubled, or stands apart from its neighbours (read the sheet).

An "after" passes when:
- end states are within 0.5 pt;
- follow curves are within 1 pt at the same offsets;
- no largest jump exceeds the before's by more than 1 pt;
- no new defect appears;
- the stall proof (S14) still shows no gap;
- the bake's median cost is within 15% of the before's.

The scenarios (spec §4.2 plus the Review Focus):

| # | Scenario | How on K2 | Track |
|---|---|---|---|
| S1 | Push open | `tg://resolve?domain=durov&profile` | avatar centre, one drop, name baseline |
| S2 | Chat-title expansion and return | `tg://resolve?domain=durov`, tap the chat title; back | avatar centre, a front drop, title |
| S3 | Expansion from a scrolled profile | S2 after a fling up, then back | the same |
| S4 | Fling up and back | @durov, `axe swipe` 700→450 and 300→550 | avatar, card top edge |
| S5 | Caught fling | S4 plus a `touch --down` 0.15 s into the flight | avatar, card top edge |
| S6 | Pull to the photo and back | drag 300→520 slowly, then up | photo frame, name |
| S7 | Suck-in into the island | a slow drag up through the header | avatar, the neck's mask |
| S8 | Gifts through a settle | release inside the header's range | two drops |
| S9 | Music and club | `tg://resolve?domain=monk`, avatar button (364, 86), play on the island, then pause before leaving | island frame, card top edge |
| S10 | Edit mode in and out | `tg://settings/my-profile` › Edit › Cancel, including one during a fling | avatar, fields |
| S11 | Scroll chain into Media | a profile with a Media tab: fling from the page through the pin and back | page offset, the tab's first cell |
| S12 | Context menu close | @telegram's More: open, then dismiss at (380, 200) | the More button's glass |
| S13 | Gifts changed mid-fling | Task 3's hook | the drops' count after the rest |
| S14 | Stall proof | relaunch with `SIMCTL_CHILD_TG_PROFILE_STALL_MS=60`, fling @durov up | gaps over 45 ms between changing frames (must be 0) |

- [ ] **Step 1: Install Task 3's build** (if Task 3's install was later replaced, reinstall). Confirm the flag is on.
- [ ] **Step 2: Record S1–S14,** one file each. Make a sheet per file and a `--track` table for the listed elements.
  Read every sheet. Compute the measures above.
- [ ] **Step 3: Measure the bake's cost.**
  - Relaunch with `SIMCTL_CHILD_TG_PROFILE_BAKE_LOG=1`.
  - On @durov, fling up and down five times each.
  - Stream `PROFILE-BAKE` lines to `before/bake_cost.log`.
  - Ledger the median `ms` and `drops_ms`.
- [ ] **Step 4: Ledger** one row per scenario (file, tracked frames, anything notable already). No commit (nothing
  tracked changed).

---

**Tasks 5–10 move code.** They share these rules:
- **Line numbers** are `ProfileScreenComponent.swift` at Task 3's commit. They come from a map of the view made
  2026-11-20; re-read each range before moving it.
- **"C" and "P" parts.** The view mixes the core's code ("C") with the profile's ("P") inside some methods. The core
  takes the C parts. The P parts stay in the view and become `ProfilePageCoreHost` members, called at the same point
  in the same order.
- **Moves change no behaviour.**
  - Nothing is rewritten while it moves. Comments move with their code.
  - A doc comment that names `ProfileScreenComponent.View` is updated.
- **Each task's gate:**
  - the app build;
  - the three test targets (Commands);
  - a K2 install;
  - its listed scenarios re-recorded and passing Task 4's measures.

  A failing scenario is debugged before the next task (superpowers:systematic-debugging): compare the moved order of
  calls with the old one first.

### Task 5: `ProfilePageMotion`: the bake's orchestration, test first

**Files:**
- Create: `submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/PageCore/ProfilePageMotion.swift`
- Create: `submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Tests/ProfilePageMotionTests.swift`
- Modify: `submodules/TelegramUI/Components/PeerInfo/ProfileScreen/BUILD`: add the new source to
  `ProfilePageScrollerTestsLib`'s `srcs` (its tests are globbed).
- Modify: `ProfileScreenComponent.swift`:
  - `currentMotionState` (1822–1824);
  - `headerInputsChanged` and `applyHeaderMotion(afterLayout:)` (1839–1861);
  - the bake (1866–2012): `headerBake`, `pageFlight…`, `bakedExpand`, `bakedOffset`, `layerNow`, `expandTimeline`,
    `bakeMotion`, `debugLogsBakes`, `endHeaderBake`, `pageFlightChanged`, `pageFlightBraked`, `photoMotionChanged`,
    `motionFrame`.

  These become calls on `self.pageMotion`.
- Modify: `ProfilePageScroller.swift`: conform to `ProfilePageMotionSurface`.

**Interfaces** (all internal, in `ProfilePageMotion.swift`):
- Produces:

```swift
/// A page flight as the bake reads it: CoreList's `ScrollFlight.timeline` and `stopArrival?.velocity`.
struct ProfilePageFlight {
    var timeline: MotionTimeline
    var arrivalVelocity: CGFloat?
}
/// The photo's expansion spring (`ProfileMotion`'s `.expand` channel). `spring`'s bounce is already 0 under Reduce Motion.
protocol ProfilePageExpandChannel: AnyObject {
    var isRunning: Bool { get }
    var value: CGFloat { get }
    var velocity: CGFloat { get }
    var target: CGFloat { get }
    var spring: ScrollSpring? { get }
}
/// The page as the bake reads it (`ProfilePageScroller`).
protocol ProfilePageMotionSurface: AnyObject {
    var offset: CGFloat { get }
    var isDragging: Bool { get }
    /// The content layer's time now (`contentView.layer.convertTime(CACurrentMediaTime(), from: nil)`).
    func layerNow() -> CFTimeInterval
}
final class ProfilePageMotion {
    init(surface: ProfilePageMotionSurface, expand: ProfilePageExpandChannel, pass: @escaping (ProfileMotionState, ProfileMotionWriter, _ afterLayout: Bool) -> Void)
    var isHeld: () -> Bool                        // lent to the expansion: nothing bakes (today's guard in bakeMotion)
    var onInstall: (() -> Void)?                  // the header bake's onInstall (the drops' installMotion)
    var onRemove: ((_ isLeftToFinish: Bool) -> Void)?   // its onRemove (the drops' endMotion)
    var onLanded: ((_ arrivalVelocity: CGFloat?) -> Void)?   // a flight ran to its rest (today's pageMotionEnded call)
    var onFlightStarted: (() -> Void)?           // DEBUG hook site (Task 3's debugPageFlightStarted)
    var debugExtraMilliseconds: (() -> Double)?  // the drops' share in the PROFILE-BAKE log
    var isBaked: Bool { get }
    var state: ProfileMotionState { get }         // currentMotionState
    func apply(afterLayout: Bool)                 // applyHeaderMotion(afterLayout:)
    func inputsChanged()                          // headerInputsChanged's re-bake, then apply
    func flightChanged(_ flight: ProfilePageFlight?)
    func flightBraked(_ braked: ProfilePageFlight)
    func photoMotionChanged()
    func frame()                                  // motionFrame
    func bake(heldFlight: MotionTimeline?)        // bakeMotion
    func endBake()                                // endHeaderBake
}
```

The view passes `pass: { [weak self] state, writer, afterLayout in self?.applyHeaderMotion(state: state, writer: writer,
afterLayout: afterLayout) }`. `ProfileMotion` gets a small adapter to `ProfilePageExpandChannel`, in ProfileScreen's
sources, not in the test library.

- [ ] **Step 1: Write the failing tests** in `ProfilePageMotionTests.swift`.
  - **Fakes:**
    - a fake surface: settable `offset`, `isDragging`, `now`;
    - a fake expand channel: not running by default;
    - a stub pass that counts `.record` passes and `.apply` passes, as `ProfileHeaderBakeTests.Stub` does.
  - **Timelines:** built as `ProfileHeaderBakeTests.timeline` builds them.
  - **The tests:**
    - `testAFlightBakesThePassOnItsTimeline`: flight offsets `[0, 10, 20]` → `isBaked`, and record passes ≥ 3.
    - `testAFlightThatRunsToItsRestReportsItsArrival`: flight `[0, 10, 20]` with `arrivalVelocity: 0.8`, surface
      `offset = 20`, `flightChanged(nil)` → `onLanded` called once with `0.8`.
    - `testAFlightEndingAwayFromItsRestReportsNoArrival`: the same, `offset = 12` → `onLanded` not called.
    - `testABrakedFlightReportsNoArrivalAndIsLeftToFinish`: flight `[0, 10, 20]`, `flightBraked([0, 10, 15])`, offset
      15, `flightChanged(nil)` → no `onLanded`, `isBaked` still true, `onRemove` not called.
    - `testNothingBakesWhileHeld`: `isHeld = { true }` → after `flightChanged`, `!isBaked` and 0 record passes.
    - `testADragEndsTheBakeAtTheNextApply`: baked, `isDragging = true`, `apply(afterLayout: false)` → `!isBaked`,
      `onRemove(false)` called, and the last pass was `.apply`.
    - `testALayoutRecordsTheRunningBakeAgain`: baked, record count `n`, `apply(afterLayout: true)` → the count grows
      by the timeline's vertex count.
    - `testThePhotosSpringIsBakedAloneWithTheOffsetHeld`:
      - the expand channel is running (value 0, target 1, spring `ScrollSpring(duration: 0.5, bounce: 0)`), with no
        flight;
      - `photoMotionChanged()` → `isBaked`;
      - stop the channel, then `frame()` → `!isBaked`.

- [ ] **Step 2: Run them to see them fail.**
  Run: the test command with `--target //submodules/TelegramUI/Components/PeerInfo/ProfileScreen:ProfilePageScrollerTests`.
  Expected: compile failure (`ProfilePageMotion` undefined).
- [ ] **Step 3: Implement `ProfilePageMotion`** by moving the listed code. The logic is today's, line for line: the
  flight's `timeline` and `stopArrival` now come from `ProfilePageFlight`, and the spring's facts from the channel.
  Then wire the view to it:
  - the scroller's `onFlightChanged` and `onFlightBraked` convert `ScrollFlight` to `ProfilePageFlight`;
  - `onLanded` calls `pageMotionEnded(arrivalVelocity:)`;
  - `onInstall`/`onRemove` call the orbits.
- [ ] **Step 4: Run them to see them pass,** with the whole `ProfilePageScrollerTests` target, then build.
  Expected: all pass, and the build exits 0.
- [ ] **Step 5: K2.** Install, then re-record S4, S5, S8 and S14 and compare (Task 4's measures). Expected: all pass.
- [ ] **Step 6: Commit** the five files: "Profile v2: the page's bake orchestration in ProfilePageMotion, with tests
  (a move)".

### Task 6: `ProfilePageCore`: the core's state, views and interfaces

**Files:**
- Create: `submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/PageCore/ProfilePageCore.swift`
- Create: `submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/PageCore/ProfilePageCoreHost.swift`
- Modify: `ProfileScreenComponent.swift` (stored state and `init`'s view creation), `ProfileScreen.swift` (conformance)

**Interfaces:**
- **Consumes:** Task 5's `ProfilePageMotion`. The core owns it from now on.
- **Produces, in `ProfilePageCoreHost.swift`:**

```swift
/// What a screen's view gives the page core (ProfileScreen/CLAUDE.md, "The page core").
protocol ProfilePageCoreHost: AnyObject {
    // Gates the core reads (Task 7)
    var pageCoreIsEditing: Bool { get }
    var pageCoreIsLent: Bool { get }
    var pageCoreIsSearching: Bool { get }          // search active, or a tab's navigation content shown
    var pageCoreIsSelecting: Bool { get }
    func pageCorePinnedFraction(offset: CGFloat) -> CGFloat   // the stored value without tabs
    func pageCoreGlassSpots() -> [CGRect]          // the action buttons' glass, for the orbits; [] without
    // Synchronous, inside the pass, in today's order (Task 7)
    func pageCoreSampleCards(colorAt: (CGFloat) -> UIColor, scroll: CGFloat, force: Bool, writer: ProfileMotionWriter)
    func pageCoreContentShiftViews() -> [UIView]
    func pageCoreOverPhotoChanged()                // after the pass, as overPhotoChanged's P part
    // Gestures (Task 8)
    func pageCorePinnedOffset() -> CGFloat?        // nil without tabs
    var pageCoreChainSharesDrag: Bool { get }
    func pageCoreWillBeginDragging()               // pageWillBeginDragging's P lines (4530, 4532, 4533)
    func pageCoreReleaseDecided(handsOffAtMotionEnd: Bool)   // pageRelease's P writes (4592, 4603)
    func pageCoreWillApplyScroll()                 // pageDidScroll's P parts (5688–5693, 5699), before the pass
    func pageCoreMotionLanded(arrivalVelocity: CGFloat?)     // pageMotionEnded
    // Layout, requests, taps (Tasks 9–10)
    func pageCoreNeedsUpdate(transition: ComponentTransition)   // today's state?.updated(...)
    func pageCoreIslandSourceNeedsUpdate()         // the dance's updateIslandSource
    func pageCoreHeaderTapped(_ tap: ProfilePageHeaderTap, view: UIView)
    var pageCoreEditSetsOwnPhoto: Bool { get }
    var pageCoreIslandAnchorView: UIView? { get }  // the music island and pill go above it (today buttonsView)
}
enum ProfilePageHeaderTap { case level, badge, status, statusBadge }

/// What a screen's controller gives the page core.
protocol ProfilePageCoreController: AnyObject {
    var musicHandler: ProfileMusicHandler? { get }
    var orbitGifts: [ProfileGiftOrbitsView.Gift] { get }
    var showsOrbitGifts: Bool { get }
    var orbitIntro: ProfileOrbitIntro { get }
    func startOrbitIntro(open: ProfileGiftIntroTiming.Open)
    func landOrbitIntro(relayout: Bool)
    var avatarSetup: ProfileAvatarSetup? { get }
    var menuPresenter: ProfileMenuPresenter { get }
    var avatarInitiallyExpanded: Bool { get }
    var pageThread: ChatReplyThreadMessage? { get }   // actionEnvironment.thread
    var isPageLayingOut: () -> Bool { get }
    func updateAppearance(glass: PeerInfoNavigationGlass, animated: Bool, duration: Double)
    func fadeAppearance(to glass: PeerInfoNavigationGlass, duration: Double, readaptsGlass: Bool)
    func updateStatusBar(isLight: Bool)
    /// The core's actions (a unique gift, the wallet, photo setup, …), today's `ProfileAction` values.
    func pageCoreRoute(_ action: ProfileAction, sourceView: UIView?)
}
```

- **Also produces** `final class ProfilePageCore` in `ProfilePageCore.swift`:
  - `init(context: AccountContext, motion: ProfileMotion, motionDriver: ProfileMotionDriver)`;
  - `weak var host: ProfilePageCoreHost?`;
  - `weak var controller: ProfilePageCoreController?`;
  - `let pageMotion: ProfilePageMotion`;
  - the core's stored state, keeping today's names: every CORE row of the map (lines 499–693, 1866–1885,
    2077–2136, 2458–2509, 4633–4634, 5662–5663);
  - `func install(in view: UIView)`: adds the core's views in today's order (`init` 868–887's C lines). The
    backdrop, then the scroller. In the scroller's content view: photo, dimming, `pageContentView`, header. The pocket
    goes in `pageContentView`.

  The profile then adds its own views relative to these, as today:
  - the search hosts above the scroller;
  - buttons and cards in `pageContentView` below the pocket;
  - the chat wallpaper below the backdrop.

**This task moves state and view creation only.** The view's methods reach the moved state as `self.core.x`. The
members marked for Tasks 7–10 are declared now. The view and `ProfileScreen` conform at once: members not wired yet
forward to today's code.

- [ ] **Step 1: Create the two files and move the state and `install`.**
- [ ] **Step 2: Conform.** `ProfileScreenComponent.View: ProfilePageCoreHost` (the members' bodies are today's
  expressions) and `ProfileScreen: ProfilePageCoreController`:
  - `pageCoreRoute` is `actionRouter.perform` with today's arguments; read `ProfileActionRouter` for its exact call;
  - `pageThread` is `actionEnvironment.thread`.

  Set `core.host = self` in the view's `init`, and `core.controller` where the view sets `self.controller`.
- [ ] **Step 3: Build and run the three test targets.** Expected: exit 0, all pass.
- [ ] **Step 4: K2.** Re-record S1 and S4. Expected: they pass.
- [ ] **Step 5: Commit:** "Profile v2: the page core's state, views and host interfaces (a move)".

### Task 7: The header's pass in the core

**Files:**
- Create: `Sources/PageCore/ProfilePageCore+Pass.swift`
- Modify: `ProfileScreenComponent.swift`

**What moves into the core** (C):
- `applyHeaderMotion(state:writer:afterLayout:)` (2017–2075);
- `applyHeaderPattern` (2468–2508);
- `giftOrbitsGesture`, `setGiftOrbitsVisible` (2511–2538);
- `applyGiftOrbits` (2542–2616);
- `beginContentShift`, `commitContentShift` (2099–2119);
- `applyContentShift` (4452–4471);
- `resampleCardBackgrounds`'s gating and cache (1751–1760, 1776–1790);
- `updateGiftOrbits` (5888–5893);
- `debugStallIfAsked` (5665–5673).

`ProfilePageMotion`'s `pass` now calls the core's.

**What becomes host calls** (P):
- **Gates.** The pass's reads of search, pane navigation content, `isEditing`, selection and `isLentToExpansion`
  become `host.pageCoreIs…`.
- **Pinned fraction.** `panePinnedFraction(offset:)` becomes `host.pageCorePinnedFraction(offset:)`; the view keeps
  1811–1835.
- **Glass spots.** The orbits' `buttonsView.buttonViews` (2598–2603) becomes `host.pageCoreGlassSpots()`.
- **Cards.** The card lists and their six-type dispatch (1761–1775, 1791–1803) become
  `host.pageCoreSampleCards(colorAt:scroll:force:writer:)`. It is called inside the pass's `CATransaction` at the
  same point, so `.record` writes every card at every vertex.
- **Content shift.** `contentShiftViews`' P views (`pageContentView` subviews except the pocket and the pane host,
  plus `paneContainer.view`) come from `host.pageCoreContentShiftViews()`. The core adds `headerView.pillViews`.
- **Over the photo.** The `writer.event` at 2053–2062 keeps its async dispatch, then calls
  `host.pageCoreOverPhotoChanged()`. Until Task 8 moves `overPhotoChanged`'s C part into the core, that host call runs
  all of today's `overPhotoChanged`.
- **Controller reads.** `controller.orbitGifts`, `showsOrbitGifts`, `orbitIntro` and gift actions go through
  `core.controller`, with gift actions routed by `pageCoreRoute`.

`ProfileScreen`'s calls to `updateGiftOrbits` and `setGiftOrbitsVisible` (747, 762, 1029, 1082) forward through the
view to the core.

- [ ] **Step 1: Move,** keeping each `CATransaction` and `writer.event` where it is.
- [ ] **Step 2: Build and run the three test targets.** Expected: exit 0, all pass.
- [ ] **Step 3: K2.** Re-record S4, S7, S8, S13 and S14, and measure the bake cost.
  Expected: all pass; the bake cost is within 15%.
- [ ] **Step 4: Commit:** "Profile v2: the header's pass in the page core (a move)".

### Task 8: Gestures, the pull and the photo in the core

**Files:**
- Create: `Sources/PageCore/ProfilePageCore+Gestures.swift`
- Create: `Sources/PageCore/ProfilePageCore+Photo.swift`
- Modify: `ProfileScreenComponent.swift`

**What moves into the core** (C):
- `init`'s scroller, motion, header and photo callbacks (759–779, 809–846) and the touch recognizer (860–867);
- `isPullAllowed`, `pullDragMapping`, `clampedDragMapping`, `beginsPhotoPan` (4473–4509);
- `pageWillBeginDragging` C (4513–4529, 4531–4546);
- `pullDragged`, `applyPhotoToggle` (4550–4575);
- `pageRelease` C (4581–4606 less the P writes);
- `pageDidEndDragging`, `pageTouchDown`, `pageTouchUp` (4608–4629);
- the photo (4636–4725): haptics, `hasPhoto`, `photoFits`, `expandPhoto`, `collapsePhoto`, `overPhotoChanged` C,
  `photoCollapsed`;
- `pageDidScroll` (5676–5701);
- `resumeMotionAfterLoan` (5930–5947);
- `scrollToTop`'s C part (5009–5010).

**What becomes host calls** (P):
- **`pageDidScroll`.** It calls `host.pageCoreWillApplyScroll()` where 5688–5693 and 5699 ran, before the photo's
  collapse check and the pass, in today's order. If the order cannot be kept, split the hook in two
  (`…BeforePhotoCheck`, `…BeforePass`) and ledger a ruling.
- **Pinned offset and the chain.** `pinnedOffset()` reads become `host.pageCorePinnedOffset()`, and
  `paneScrollLink?.sharesDrag` becomes `host.pageCoreChainSharesDrag`.
- **Writes.** `handsOffAtMotionEnd`'s writes become `host.pageCoreReleaseDecided`.
- **Drag start.** The pane previews, the hand-off flag and the late posts pin (4530, 4532, 4533) become
  `host.pageCoreWillBeginDragging()`.
- **The tab hand-off.** `onLanded` and `onMotionEnded` call `host.pageCoreMotionLanded`.
- **The moving-touch target.** `movingTouchTarget` (847–859) stays in the view, assigned to the core's scroller
  there.
- **Relayout requests.** `state?.updated` in the photo methods becomes `host.pageCoreNeedsUpdate`.

- [ ] **Step 1: Move.**
- [ ] **Step 2: Build and run the three test targets.** Expected: exit 0, all pass.
- [ ] **Step 3: K2.** Re-record S4, S5, S6, S7 and S11. Expected: they pass. S11 (the chain) is the one the seam can
  break.
- [ ] **Step 4: Commit:** "Profile v2: the page's gestures, pull and photo in the page core (a move)".

### Task 9: Music, the avatar and stories in the core

**Files:**
- Create: `Sources/PageCore/ProfilePageCore+Music.swift`
- Create: `Sources/PageCore/ProfilePageCore+Avatar.swift`
- Modify: `ProfileScreenComponent.swift`
- Modify: `Actions/ProfileMusicHandler.swift:282` (`View.musicContent` becomes `ProfilePageCore.musicContent`)

**What moves into the core** (C):
- **Music** (2077–2456): the island, the balance pill, the club light, the dance, the pulse and the ticker, with
  `musicStatusChanged` and `musicContent`.
  - The island and the pill go above `host.pageCoreIslandAnchorView`, or at the bottom of `pageContentView` without
    one.
  - The dance's selection read becomes `host.pageCoreIsSelecting`, and its `updateIslandSource` call becomes
    `host.pageCoreIslandSourceNeedsUpdate()`.
  - The wallet pill's action goes through `pageCoreRoute`.
- **The avatar and stories:**
  - `avatarTap`, `avatarTapped` (2620–2672): `editSetsOwnPhoto` becomes `host.pageCoreEditSetsOwnPhoto`; the snapshot's
    reads stay (the core gets the snapshot in Task 10; until then through the host);
  - `currentPhotoEmojiMarkup`, `avatarMenuEntries`, `updateAvatarHasMenu` (2701–2727);
  - the upload (3618–3663);
  - `openAvatarMenu`, `openGallery`, `photoStoryParams`, `subscribeToStoriesIfNeeded`, `applyStoryState` (4354–4449,
    without `stepLatePostsPin`, 4421–4439, which stays);
  - `avatarViewForStoryCamera` (4813);
  - `badgeTapped` (4867–4882): it routes through `host.pageCoreHeaderTapped(.badge, view:)`.
- **The header's tap callbacks** (896–908) call `host.pageCoreHeaderTapped`; the view routes each as today.

`ProfileScreen`'s calls (avatar upload 314–323, `musicStatusChanged` 331, `currentPhotoEmojiMarkup` 334,
`avatarViewForStoryCamera` 539) forward through the view.

- [ ] **Step 1: Move.**
- [ ] **Step 2: Build and run the three test targets.** Expected: exit 0, all pass.
- [ ] **Step 3: K2.**
  - Re-record S1, S6 and S9; in S9, start the track on the island and pause it.
  - My Profile (`tg://settings/my-profile`): tap the avatar, and back out of what opens.

  Expected: they pass; the avatar opens what it did before.
- [ ] **Step 4: Commit:** "Profile v2: music, the avatar and stories in the page core (a move)".

### Task 10: The header's layout, the edit switch and the loan's core views

**Files:**
- Create: `Sources/PageCore/ProfilePageCore+Layout.swift`
- Create: `Sources/PageCore/ProfilePageCore+Edit.swift`
- Create: `Sources/PageCore/ProfilePageCore+Loan.swift`
- Modify: `ProfileScreenComponent.swift`, `ProfileExpansionDestination.swift`

**Interfaces:**
- **Produces the two-phase layout,** in `+Layout`. `ProfileHeaderLayoutInput` takes the cards' heights and returns
  their frames, so the host lays its content out between the phases:

```swift
struct ProfilePageLook {        // what layOutPage's 1038–1053 computes: the page colour, gradient and their inputs
    // fields: the builder's, from those lines
}
struct ProfilePageHeaderInput {
    var size: CGSize
    var environment: ViewControllerComponentContainer.Environment
    var snapshot: ProfileSnapshot
    var look: ProfilePageLook
    var buttonCount: Int                     // the profile's; 0 for Settings
    var cardRowHeights: [CGFloat]
    var leadingCardHeights: [CGFloat]
    var reservesButtonsBand: Bool
    var titleRowButtonCount: Int             // from profileNavigationFlags (P)
    var isSwitchingLook: Bool
}
extension ProfilePageCore {
    /// Phase 1 (layOutPage's C ranges 1026–1032, 1058–1098, 1099–1137's C part, 1364–1476's C parts, 1489–1490).
    func layOutHeader(_ input: ProfilePageHeaderInput, transition: ComponentTransition) -> ProfileHeaderLayout
    /// Phase 2 (1627–1637, 1657–1679, the pass at 1743), after the host placed its content.
    func finishLayout(contentHeight: CGFloat, transition: ComponentTransition)
}
```

- **Produces the edit switch,** in `+Edit`, from the C parts of:
  - `beginEditing` (2758–2765, 2784–2787) and `endEditing` (2808–2814);
  - `animateEditSwitchScroll` (4262–4272);
  - `setEditOffset` (3598–3612).

  Shape: `func beginEditSwitch() -> ProfilePageEditSwitch` and
  `func endEditSwitch(from: ProfilePageEditSwitch, transition: ComponentTransition)`. The record holds the scroll and
  the pocket's alpha before the switch.
  - The dissolve (4199–4256) and the glass fade (4276–4351) stay in the view; their lists take the core's views from
    `core.editDissolveViews` and `core.glassHosts`.
  - The tab bar's hiding (2757, 2815) stays in the view.
- **Produces the loan's core views,** in `+Loan`:
  - `func lendViews(in screenView: UIView, screenCornerRadii: CornerRadii, backButtonFrame: CGRect?) ->
    ProfilePageCoreLoanState` (today's `lendExpansionDestination` parameters) and
    `func returnViews(_ state: ProfilePageCoreLoanState)`. The state struct holds what the C lines capture to undo;
    its fields are the builder's.
  - their bodies are `lendExpansionDestination`'s and `returnExpansionDestination`'s C lines (5732–5741, 5749,
    5786–5802, 5811–5812, 5833–5836, 5847–5849, 5863, 5866, 5871–5872; 5899, 5921–5923);
  - the loan's lists (`listViews`, `pageViews`, `landingViews`, `backgroundViews`, `frontViews`) are built by the view
    from both halves, in today's order.
- **Also produces:**
  - `func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView?` (`hitTest`'s C part, consulted by the view where
    5437–5460 ran);
  - `var statusBarFacts` (`hasGradient`, `isOverPhoto`) for `updateStatusBarStyle`.

- [ ] **Step 1: Move the layout.** `layOutPage` calls `layOutHeader`, lays out its P ranges with the returned
  `ProfileHeaderLayout`, then calls `finishLayout`.
  - **The M ranges' split:**
    - the look (1038–1053) is computed by the view into `ProfilePageLook`;
    - the card colours' `cardColorAtScreenY` is the core's, and `setPaneLook`/`updateIslandSource` stay the view's;
    - `profileContentHeight` is the core's stops plus the view's `panesMaxY`, given as `contentHeight`;
    - the pinned-offset restore, the keyboard and accessibility insets and the edit focus (1680–1711) stay the
      view's, before `finishLayout`.
  - The core keeps the snapshot it was given (avatar taps, pattern, header).
- [ ] **Step 2: Move the edit switch and the loan's core views.**
- [ ] **Step 3: Build and run the three test targets.** Expected: exit 0, all pass.
- [ ] **Step 4: K2.** Re-record S1, S2, S3, S10 (including the Edit tapped during a fling; leave with Cancel) and S12.
  Expected: they pass.
- [ ] **Step 5: Count.**
  - The view's remaining lines, and the core's (`wc -l Sources/PageCore/*.swift`).
  - Ledger both against the map's estimate (core about 1,830 with declarations).
- [ ] **Step 6: Commit:** "Profile v2: the header's layout, edit switch and loan in the page core (a move)".

### Task 11: The "after", the notes, and handing it to the user

**Files:**
- Modify: `submodules/TelegramUI/Components/PeerInfo/ProfileScreen/CLAUDE.md`: a new section "The page core", before
  "The page scrolls on CoreList's engine"
- Create (git-ignored): `.superpowers/reference/settings-v2-core/after/…`

- [ ] **Step 1: Re-record all of S1–S14** on the final build, and measure the bake cost.
  Expected: every scenario passes Task 4's measures; the bake cost is within 15%; S14 shows 0 gaps.
- [ ] **Step 2: Write "The page core" section.** It covers:
  - the four types and their files;
  - which screen implements what;
  - the seams that must stay synchronous and in order:
    - card sampling inside the pass's transaction at every vertex;
    - `pageCoreWillApplyScroll` before the pass;
    - the two-phase layout;
    - the loan's lists built from both halves in today's order;
  - how to add a host (Settings): what to return without tabs, buttons or a loan.

  Point the existing sections' "the view" wording at the core where the code moved.
- [ ] **Step 3: Turn K2's Profile v2 flag off** (Debug Settings › "Profile v2"), as the user asked. Confirm it reads
  off after a relaunch. A build without the field drops it on save: check, don't assume.
- [ ] **Step 4: Commit** `ProfileScreen/CLAUDE.md`: "Profile v2: notes on the page core".
- [ ] **Step 5: Final whole-branch review** (the executing skill's).
- [ ] **Step 6: Propose the core for master.** Don't push. Tell the user:
  - the commits since the branch base (the design and the Q copy are dev docs, dropped from a squash per their
    convention);
  - the before/after results;
  - the review's outcome;
  - the line counts.

  Ask whether to squash and push. Pushing follows the push rules: fetch, rebase onto origin/master, list
  `origin/master..HEAD`, push only these commits.
