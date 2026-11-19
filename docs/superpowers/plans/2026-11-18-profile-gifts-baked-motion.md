# Profile v2: the gifts' motion baked on the render server — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Each gift drop's position, size and opacity play on the render server during the profile's open and during
every page motion the header is baked on, with the drop's surface still drawn per tick.

**Architecture:**
- **A pure forward simulation** in ProfileMotion steps a copy of `ProfileOrbit` and the drops' placement (moved out of
  `ProfileGiftOrbitsView.layoutDrops`) on a motion's vertices. It keeps every vertex's state and inputs, so it can be
  truncated, re-simulated from any time and handed to the live orbit.
- **Installation**: `ProfileGiftOrbitsView` records each drop's `position`, `transform` (a scale) and `opacity` into its
  own `MotionRecording` on the same timeline as the header's (the page's motions) or on the open's window (the open).
- **Per tick**: the surface, lights, container and depth order are read from the bake's sample at the tick's time.

**Tech Stack:** Swift, UIKit, Core Animation (`CAKeyframeAnimation` via CoreList's `MotionRecording` / `MotionTimeline`),
XCTest via `Make.py test --target`.

**Spec:** `docs/superpowers/specs/2026-11-18-profile-gifts-baked-motion-design.md` (approved 2026-11-18).

## Global Constraints

- The bake runs the same orbit model and the same placement math as the live orbit, not an approximation of them.
- The bake's work stays out of the open's first main-thread turn (as `scheduleBake` does today).
- No drop jumps, freezes or pops at a hand-off: the open's landing, a flight's end, a brake, a re-bake (a layout, gifts
  arriving or leaving).
- No drop shows on the wrong side of the avatar for more than a frame with the main thread idle.
- Keyframed per drop: its layer's `position` (unsnapped), its size as a scale over a reference radius (the largest
  radius the drop reaches in the bake; the scale never exceeds 1), and its `opacity`. A tick never writes a baked drop's
  `center`, `alpha` or `bounds`.
- While baked, the surface draws at the reference radius with `frac` zero; at rest it is snapped as today.
- The music: the bake runs the orbit with the pulse's slow part as it is when the bake starts (the groove), without
  beats; glow, liquid and the radius's beat ripple stay live on the surface (the ripple as the shader's radius inside
  the fixed layer).
- The open: the surface stays as today (drawn once, time frozen, no lens, no rim or glints); the window runs from the
  spring origin (`profileGiftBakeOrigin`) to the expected hand-off (`ProfileGiftIntroTiming.handOff`) plus a margin.
  Under Reduce Motion nothing changes.
- A grab or a spin during a bake ends the drops' bake at the touch's time; the header keeps its own.
- A drop at alpha 0 is hidden and drops its lens, also mid-bake.
- Warnings are errors in every module touched (`-warnings-as-errors`).

## Review Focus

- **A fling caught mid-way (a brake):** the drops go on from the stop with no jump. Pinned by Task 3's
  `test_aTruncatedBakeGoesOnAsAFreshBakeOfTheBrakedVertices`, checked on K2 in Task 6.
- **Gifts arriving 250 ms into the open, and mid-fling:** the new drop springs in and the others re-space smoothly, with
  no pop. Pinned by Task 3's `test_resimulatingFromATimeWithNewIdsKeepsEverythingBeforeIt`, checked on K2 in Tasks 5
  and 6.
- **A drop crossing behind the avatar during a baked motion:** its container changes at the crossing's time. Pinned by
  Task 3's `test_arrangementChangesListEveryContainerAndOrderChange`.
- **Music playing during a fling:** the geometry carries no beat, the surface does. Pinned by Task 1's
  `test_withoutBeatsKeepsTheGrooveAndDropsTheBeats` and `test_liveBeatOfSilenceChangesNothing`.
- **Reduce Motion during a fling:** the drops' bake equals live stepping without cruise or overshoot. Pinned by Task 3's
  `test_aBakeMatchesLiveSteppingWithTheSameSteps` run with `reduceMotion: true`.

## File Structure

- `ProfileMotion/Sources/ProfileOrbit.swift`: `ProfileOrbitState`, `snapshot()`, `restore(_:)`,
  `ProfileOrbitPulse.withoutBeats`, `profileGiftLiveBeat` (modify).
- `ProfileMotion/Sources/ProfileGiftDropPlacement.swift` (create): the placement function and its value types.
- `ProfileMotion/Sources/ProfileGiftOrbitBake.swift` (create): the simulation.
- `ProfileMotion/BUILD`: a dep on ProfileModel, for `ProfileCurve` and `ProfileGiftOrbitsGates` (modify).
- `ProfileModel/Sources/ProfileOrbitIntro.swift`: the baked phase carries the hand-off; `profileGiftOpenBakeEnd`
  (modify).
- `ProfileScreen/Sources/ProfileGiftDropView.swift`: the baked mode (modify).
- `ProfileScreen/Sources/ProfileGiftOrbitsView.swift`: uses the placement; the open's bake; recording, ticking from and
  ending a motion's bake (modify).
- `ProfileScreen/Sources/ProfileHeaderBake.swift`: a hook after each install and removal (modify).
- `ProfileScreen/Sources/ProfileScreenComponent.swift` and `ProfileScreen.swift`: wiring (modify).
- `ProfileScreen/CLAUDE.md`: the guide (modify).

All paths below are relative to `submodules/TelegramUI/Components/PeerInfo/`.

Test commands (from the worktree root, `source ~/.zshrc 2>/dev/null;` first):
- **ProfileMotion**: `python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir ~/telegram-bazel-cache test
  --configurationPath build-system/appstore-configuration.json --gitCodesigningRepository
  git@gitlab.com:peter-iakovlev/fastlanematch.git --gitCodesigningType development --gitCodesigningUseCurrent --target
  //submodules/TelegramUI/Components/PeerInfo/ProfileMotion:ProfileMotionTests`
- **ProfileModel**: the same with `--target //submodules/TelegramUI/Components/PeerInfo/ProfileModel:ProfileModelTests`.
- **App build**: the Make.py `build` command in the root CLAUDE.md.

---

### Task 1: The orbit's state as a value, and the beat split

**Files:**
- Modify: `ProfileMotion/Sources/ProfileOrbit.swift`
- Test: `ProfileMotion/Tests/ProfileOrbitTests.swift`

**Interfaces:**
- Produces:
  - `public struct ProfileOrbitState: Equatable`: everything `step` reads or writes. That is the satellites (id, index,
    angle, speed, offset and its velocity, grow and its velocity, pop, pull and its velocity, velocity, lastPosition,
    squash, jelly and its velocity, position, radius, launched, presence and its velocity, leaving), plus `crowd`,
    `groove`, `throb`, `direction`, `center`, `avatarRadius`, `bounds`, `cruise` and `reduceMotion`. The touch is never
    captured.
  - `ProfileOrbit.snapshot() -> ProfileOrbitState`.
  - `ProfileOrbit.restore(_ state: ProfileOrbitState)`, which also ends any touch.
  - `ProfileOrbitPulse.withoutBeats: ProfileOrbitPulse`: `on` and `energy` kept; `beat`, `bass` 0; `recent` empty.
  - `public func profileGiftLiveBeat(pulse: ProfileOrbitPulse, distanceFromCenter: CGFloat) -> (glow: Double, liquid: Double, radiusFactor: CGFloat)`.
    `glow = min(0.25·on·bass + 0.55·on·beat, 1)`, `liquid = min(1 + 0.4·on·bass, 1.5)`,
    `radiusFactor = 1 + 0.12·pulse.ripple(delay: distance/650) + 0.02·on·bass`, as `step` uses them.

- [ ] **Step 1: Write the failing tests**

```swift
func test_aRestoredOrbitStepsAsTheOneItWasTakenFrom() {
    let ids = ["a", "b", "c", "d", "e"]
    let original = ProfileOrbit(ids: ids)
    for _ in 0 ..< 30 { _ = original.step(dt: 1.0 / 120.0, now: 0.0, pulse: .silence) }
    original.setIds(ids + ["f"])
    for _ in 0 ..< 10 { _ = original.step(dt: 1.0 / 120.0, now: 0.0, pulse: .silence) }
    let copy = ProfileOrbit(ids: ["x"])
    copy.restore(original.snapshot())
    for k in 0 ..< 240 {
        let now = Double(k) / 120.0
        XCTAssertEqual(copy.step(dt: 1.0 / 120.0, now: now, pulse: .silence), original.step(dt: 1.0 / 120.0, now: now, pulse: .silence), "step \(k)")
    }
}

func test_aSnapshotIsAValue() {
    let orbit = ProfileOrbit(ids: ["a", "b"])
    let state = orbit.snapshot()
    _ = orbit.step(dt: 1.0 / 60.0, now: 0.0, pulse: .silence)
    XCTAssertNotEqual(orbit.snapshot(), state)
    orbit.restore(state)
    XCTAssertEqual(orbit.snapshot(), state)
}

func test_withoutBeatsKeepsTheGrooveAndDropsTheBeats() {
    let pulse = ProfileOrbitPulse(on: 1.0, beat: 0.8, bass: 0.6, energy: 0.7, recent: [.init(since: 0.1, accent: 1.0)])
    XCTAssertEqual(pulse.withoutBeats, ProfileOrbitPulse(on: 1.0, beat: 0.0, bass: 0.0, energy: 0.7, recent: []))
}

func test_liveBeatOfSilenceChangesNothing() {
    let beat = profileGiftLiveBeat(pulse: .silence, distanceFromCenter: 120.0)
    XCTAssertEqual(beat.glow, 0.0)
    XCTAssertEqual(beat.liquid, 1.0)
    XCTAssertEqual(beat.radiusFactor, 1.0)
}

func test_liveBeatPulsesWithTheMusic() {
    let beat = profileGiftLiveBeat(pulse: ProfileOrbitPulse(on: 1.0, beat: 1.0, bass: 1.0, energy: 1.0, recent: [.init(since: 0.3, accent: 1.0)]), distanceFromCenter: 130.0)
    XCTAssertEqual(beat.glow, 0.8, accuracy: 1e-9)
    XCTAssertEqual(beat.liquid, 1.4, accuracy: 1e-9)
    XCTAssertNotEqual(beat.radiusFactor, 1.0)
}
```

- [ ] **Step 2: Run them to see them fail.** Run the ProfileMotion command. Expected: build errors, "cannot find
  'ProfileOrbitState'", "value of type 'ProfileOrbit' has no member 'snapshot'", "'withoutBeats'", "'profileGiftLiveBeat'".
- [ ] **Step 3: Implement them in `ProfileOrbit.swift`.** The snapshot copies satellites into value structs, keyed by
  index in `satellites` order. Restore rebuilds `ProfileOrbitSatellite`s from them (their `ring` and `ringIndex` follow
  from the index, as `init` sets them) and sets `touch` to `.none`.
- [ ] **Step 4: Run them to see them pass.** Expected: ProfileMotionTests PASSED, every earlier test included.
- [ ] **Step 5: Commit** `ProfileOrbit.swift` and the test file: "ProfileMotion: the orbit's state as a value, and the
  music's beats apart from its groove".

### Task 2: The drops' placement as a model function

**Files:**
- Create: `ProfileMotion/Sources/ProfileGiftDropPlacement.swift`
- Modify: `ProfileMotion/BUILD` (deps of `ProfileMotion` and `ProfileMotionTestsLib`: `"//submodules/TelegramUI/Components/PeerInfo/ProfileModel"`)
- Modify: `ProfileScreen/Sources/ProfileGiftOrbitsView.swift` (`layoutDrops` uses it; `Flight` and `spring(_:…)` go)
- Test: `ProfileMotion/Tests/ProfileGiftDropPlacementTests.swift`

**Interfaces:**
- Consumes: `ProfileOrbitMoment`; `ProfileGiftOrbitsGates` and `ProfileCurve` (ProfileModel); Display's
  `NavigationTransitionSpring(duration:bounce:).advance(value:velocity:target:time:)`.
- Produces:
  - `public struct ProfileGiftFlight: Equatable { spread, spreadVelocity, scatter, scatterVelocity, vanish, fading, spreadTarget, scatterTarget: CGFloat }`
    (today's `Flight`; `init(spread:scatter:)` at rest on the two targets).
  - `public struct ProfileGiftPlacementInputs: Equatable { center: CGPoint; suckCenter: CGPoint; stretch: CGFloat; expand: CGFloat; expandIsRising: Bool; gates: ProfileGiftOrbitsGates; shownFade: CGFloat; reduceMotion: Bool }`.
  - `public struct ProfileGiftDropPlacement: Equatable { position: CGPoint; radius: CGFloat; alpha: CGFloat; isFront: Bool; out: CGFloat; sucked: CGFloat }`.
    `isFront` is `moment.z >= 0`, today's front container.
  - `public func profileGiftDropPlacement(moment: ProfileOrbitMoment, flight: ProfileGiftFlight?, inputs: ProfileGiftPlacementInputs, dt: Double, isClockRunning: Bool) -> (placement: ProfileGiftDropPlacement, flight: ProfileGiftFlight)`.
    It is today's `layoutDrops` per-moment math, moved word for word: the springs advance only when `dt > 0`; with
    `dt == 0 && !isClockRunning`, the flights and the melt stand at their targets.

- [ ] **Step 1: Write the failing tests**, with a moment builder `moment(x:y:z:radius:ring:)` and inputs at rest
  (`gates` of `shown 1, scatterTarget 0, suck 0, isInteractive true, isGone false`, `shownFade 1`, center `(200, 136)`):

```swift
func test_atRestADropIsWhereItsOrbitPutsIt() {
    let r = profileGiftDropPlacement(moment: moment(x: 260, y: 150, z: 20, radius: 26, ring: 1), flight: nil, inputs: rest, dt: 0, isClockRunning: false)
    XCTAssertEqual(r.placement.position, CGPoint(x: 260, y: 150))
    XCTAssertEqual(r.placement.radius, 26)
    XCTAssertEqual(r.placement.alpha, 1)
    XCTAssertTrue(r.placement.isFront)
}

func test_drawnInADropIsAtTheAvatarAndGone() {
    var inputs = rest; inputs.gates.suck = 1; inputs.suckCenter = CGPoint(x: 200, y: 40)
    let r = profileGiftDropPlacement(moment: moment(x: 260, y: 150, z: -20, radius: 26, ring: 1), flight: nil, inputs: inputs, dt: 0, isClockRunning: false)
    XCTAssertEqual(r.placement.position.x, 200, accuracy: 1e-6)
    XCTAssertEqual(r.placement.position.y, 40, accuracy: 1e-6)
    XCTAssertEqual(r.placement.alpha, 0)
    XCTAssertEqual(r.placement.radius, 26 * 0.3, accuracy: 1e-6)
    XCTAssertFalse(r.placement.isFront)
}

func test_farDropsAreDrawnInLater() {
    // 250 pt out, the delay is 0.3: at a suck of 0.3 it has not moved.
    var inputs = rest; inputs.gates.suck = 0.3
    let r = profileGiftDropPlacement(moment: moment(x: 450, y: 136, z: 0, radius: 22, ring: 2), flight: nil, inputs: inputs, dt: 0, isClockRunning: false)
    XCTAssertEqual(r.placement.position, CGPoint(x: 450, y: 136))
    XCTAssertEqual(r.placement.sucked, 0)
}

func test_thePullSpreadsTheDropsFromTheAvatar() {
    // Clock still: the spread stands at its target, 0.45 + 0.12 a ring of the stretch, and the drop moves down 0.6 of it.
    var inputs = rest; inputs.stretch = 100
    let r = profileGiftDropPlacement(moment: moment(x: 300, y: 136, z: 0, radius: 30, ring: 0), flight: nil, inputs: inputs, dt: 0, isClockRunning: false)
    XCTAssertEqual(r.placement.position.x, 345, accuracy: 1e-6)
    XCTAssertEqual(r.placement.position.y, 196, accuracy: 1e-6)
}

func test_theSpringsMoveOnlyWithTheClock() {
    var inputs = rest; inputs.stretch = 100
    let first = profileGiftDropPlacement(moment: moment(x: 300, y: 136, z: 0, radius: 30, ring: 0), flight: ProfileGiftFlight(spread: 0, scatter: 0), inputs: inputs, dt: 1.0 / 60.0, isClockRunning: true)
    XCTAssertGreaterThan(first.flight.spread, 0)
    XCTAssertLessThan(first.flight.spread, 45)
}

func test_thePhotoScattersAndMeltsTheDrops() {
    var inputs = rest; inputs.gates.scatterTarget = 1
    let r = profileGiftDropPlacement(moment: moment(x: 300, y: 136, z: 0, radius: 30, ring: 0), flight: nil, inputs: inputs, dt: 0, isClockRunning: false)
    XCTAssertEqual(r.placement.out, 1)
    XCTAssertEqual(r.placement.alpha, 0)
    XCTAssertEqual(r.placement.radius, 24, accuracy: 1e-6)
}
```

- [ ] **Step 2: Run them to see them fail.** Run the ProfileMotion command. Expected: build errors, "cannot find
  'profileGiftDropPlacement'".
- [ ] **Step 3: Implement the function and its types**, and add the dep in `ProfileMotion/BUILD` (both targets).
- [ ] **Step 4: Run them to see them pass.** Expected: ProfileMotionTests PASSED.
- [ ] **Step 5: Make `layoutDrops` use the function.**
  - `flights` becomes `[String: ProfileGiftFlight]`.
  - The per-moment math and `spring(_:to:duration:bounce:dt:)` go.
  - `isClockRunning` is `self.isTicking`.
  - `reduceMotion` is `UIAccessibility.isReduceMotionEnabled`.
  - The surface's values stay computed in `layoutDrops` from the placement and the moment.
- [ ] **Step 6: Build the app.** Expected: `Build completed successfully`, `MAKE_EXIT=0`.
- [ ] **Step 7: Commit** the new file, BUILD, the tests and `ProfileGiftOrbitsView.swift`: "Profile v2: the gifts'
  placement as a model function".

### Task 3: The bake simulation

**Files:**
- Create: `ProfileMotion/Sources/ProfileGiftOrbitBake.swift`
- Test: `ProfileMotion/Tests/ProfileGiftOrbitBakeTests.swift`

**Interfaces:**
- Consumes: Task 1's `ProfileOrbitState`, `snapshot()`, `restore(_:)` and `withoutBeats`; Task 2's
  `profileGiftDropPlacement` and its types.
- Produces:
  - `public struct ProfileGiftBakeInputs: Equatable { placement: ProfileGiftPlacementInputs; avatarRadius: CGFloat; bounds: CGRect }`.
    The orbit's centre is `placement.center`.
  - `public struct ProfileGiftBakeDrop: Equatable { moment: ProfileOrbitMoment; placement: ProfileGiftDropPlacement }`.
  - `public struct ProfileGiftBakeVertex { t: Double; drops: [ProfileGiftBakeDrop] }`: the drops in the moments' depth
    order. It also keeps, internally, the orbit's state, the flights, the orbit's clock and the vertex's inputs.
  - `public final class ProfileGiftOrbitBake`:
    - `public static let maxStep: Double = 1.0 / 120.0`
    - `public init(orbit: ProfileOrbitState, flights: [String: ProfileGiftFlight], orbitTime: Double, pulse: ProfileOrbitPulse)`:
      starts at bake time 0; steps with `pulse.withoutBeats`.
    - `public private(set) var vertices: [ProfileGiftBakeVertex]`
    - `public func append(t: Double, inputs: ProfileGiftBakeInputs)`: steps from the last vertex in substeps of at most
      `maxStep` (none for the first vertex, which takes `step(dt: 0)`). Each substep runs the orbit's `step`, then
      `profileGiftDropPlacement` with `isClockRunning: true`.
    - `public func truncate(to count: Int)`
    - `public func drops(at t: Double) -> [ProfileGiftBakeDrop]`: position, radius, alpha, `out` and `sucked` linear
      between the vertices around `t`; the rest from the earlier one; the last vertex past the end, the first before it.
    - `public func state(at t: Double) -> (orbit: ProfileOrbitState, flights: [String: ProfileGiftFlight], orbitTime: Double)`:
      the last vertex at or before `t`, stepped on to `t` with the next vertex's inputs (its own past the end).
    - `public func resimulate(from t: Double, ids: [String])`: keeps the vertices at or before `t`, inserts one at `t`
      from `state(at: t)` with `setIds(ids)` applied, and re-steps every later vertex at its time with its stored
      inputs.
    - `public func arrangementChanges() -> [Double]`: the times of the vertices whose front set or depth order differs
      from the vertex before.

- [ ] **Step 1: Write the failing tests.** `inputsAt(t)` gives constant inputs; `live(...)` steps a `ProfileOrbit` and
  the placement by hand with the same substeps.

```swift
func test_aBakeMatchesLiveSteppingWithTheSameSteps() {
    for reduceMotion in [false, true] {
        let orbit = ProfileOrbit(ids: ["a", "b", "c", "d"]); orbit.reduceMotion = reduceMotion; orbit.cruise = reduceMotion ? 0 : 0.35
        let bake = ProfileGiftOrbitBake(orbit: orbit.snapshot(), flights: [:], orbitTime: 0, pulse: .silence)
        for k in 0 ... 120 { bake.append(t: Double(k) / 120.0, inputs: inputsAt(reduceMotion: reduceMotion)) }
        let expected = live(orbit: orbit, steps: 120, dt: 1.0 / 120.0, inputs: inputsAt(reduceMotion: reduceMotion))
        XCTAssertEqual(bake.vertices.last!.drops, expected, "reduceMotion \(reduceMotion)")
    }
}

func test_substepsMakeTheResultIndependentOfTheSpacing() {
    let fine = bakeOf(times: stride(from: 0.0, through: 0.5, by: 1.0 / 120.0).map { $0 })
    let coarse = bakeOf(times: [0.0, 0.1, 0.2, 0.3, 0.4, 0.5])
    for (a, b) in zip(fine.vertices.last!.drops, coarse.vertices.last!.drops) {
        XCTAssertEqual(a.placement.position.x, b.placement.position.x, accuracy: 0.01)
        XCTAssertEqual(a.placement.position.y, b.placement.position.y, accuracy: 0.01)
    }
}

func test_aTruncatedBakeGoesOnAsAFreshBakeOfTheBrakedVertices() {
    let times = (0 ... 60).map { Double($0) / 120.0 }
    let braked = Array(times.prefix(31)) + [0.26, 0.27]
    let running = bakeOf(times: times)
    running.truncate(to: 31)
    for t in [0.26, 0.27] { running.append(t: t, inputs: inputsAt()) }
    XCTAssertEqual(running.vertices.map(\.drops), bakeOf(times: braked).vertices.map(\.drops))
}

func test_theStateAtAVertexGoesOnAsTheBake() {
    let bake = bakeOf(times: (0 ... 60).map { Double($0) / 120.0 })
    let state = bake.state(at: bake.vertices[20].t)
    let orbit = ProfileOrbit(ids: []); orbit.restore(state.orbit)
    XCTAssertEqual(liveFrom(orbit: orbit, flights: state.flights, steps: 40, dt: 1.0 / 120.0, inputs: inputsAt()), bake.vertices[60].drops)
}

func test_dropsBetweenVerticesAreInterpolated() {
    let bake = bakeOf(times: [0.0, 0.1])
    let mid = bake.drops(at: 0.05)
    for (index, drop) in mid.enumerated() {
        let a = bake.vertices[0].drops[index].placement.position
        let b = bake.vertices[1].drops[index].placement.position
        XCTAssertEqual(drop.placement.position.x, (a.x + b.x) * 0.5, accuracy: 1e-6)
    }
    XCTAssertEqual(bake.drops(at: 5.0), bake.vertices[1].drops)
}

func test_resimulatingFromATimeWithNewIdsKeepsEverythingBeforeIt() {
    let times = (0 ... 60).map { Double($0) / 120.0 }
    let bake = bakeOf(ids: ["a", "b", "c"], times: times)
    let before = bake.vertices.prefix(31).map(\.drops)
    bake.resimulate(from: 0.25, ids: ["a", "b", "c", "d"])
    XCTAssertEqual(Array(bake.vertices.prefix(31).map(\.drops)), Array(before))
    XCTAssertTrue(bake.vertices.last!.drops.contains { $0.moment.id == "d" })
    XCTAssertEqual(bake.vertices.last!.t, 0.5, accuracy: 1e-9)
}

func test_arrangementChangesListEveryContainerAndOrderChange() {
    // One drop placed just before its crossing to the far half: its side changes once inside the bake.
    let bake = bakeOf(ids: ["a"], angles: ["a": -0.05], times: (0 ... 120).map { Double($0) / 120.0 })
    XCTAssertEqual(bake.arrangementChanges().count, 1)
}
```

- [ ] **Step 2: Run them to see them fail.** Run the ProfileMotion command. Expected: build errors, "cannot find
  'ProfileGiftOrbitBake'".
- [ ] **Step 3: Implement `ProfileGiftOrbitBake`.** A bake owns one private `ProfileOrbit`, restored from the stored
  state wherever it re-steps. `angles:` in the test helper uses `ProfileOrbit.setAngles` (internal, visible to
  `@testable import`).
- [ ] **Step 4: Run them to see them pass.** Expected: ProfileMotionTests PASSED.
- [ ] **Step 5: Commit** the source and the tests: "ProfileMotion: the gifts' orbit simulated ahead on a motion's
  vertices".

### Task 4: The drop's baked mode, and the motion's install hook

**Files:**
- Modify: `ProfileScreen/Sources/ProfileGiftDropView.swift`
- Modify: `ProfileScreen/Sources/ProfileHeaderBake.swift`
- Test: `ProfileScreen/Tests/ProfileHeaderBakeTests.swift` (the hosted target `ProfilePageScrollerTests` already compiles
  `ProfileHeaderBake.swift`)

**Interfaces:**
- Produces:
  - `ProfileGiftDropView.isBaked: Bool`: while true, `update(_:)` writes neither `alpha` nor the view's `center`, and
    never changes `bounds` (the caller keeps `side` fixed); the shader and the lens take `parameters.radius` and `frac`
    as given.
  - `ProfileHeaderBake.onInstall: ((MotionRecording) -> Void)?`, called after every `install` (bake, brake, rebake) in
    the same transaction.
  - `ProfileHeaderBake.onRemove: (() -> Void)?`, called when a bake is removed (`end`) or let finish (`settle`).
  - `ProfileGiftDropView.runIntro` and `endIntro` go (Task 5 replaces them).

- [ ] **Step 1: Write the failing test** in `ProfileHeaderBakeTests.swift`:

```swift
func testEveryInstallAndRemovalIsReported() {
    var installs = 0
    var removals = 0
    let bake = ProfileHeaderBake(pass: { _, _ in })
    bake.onInstall = { _ in installs += 1 }
    bake.onRemove = { removals += 1 }
    let timeline = MotionTimeline(beginTime: 0, vertices: [.init(t: 0, channels: [0, 0]), .init(t: 0.1, channels: [10, 0])])
    bake.bake(timeline)
    bake.rebake()
    XCTAssertEqual(installs, 2)
    bake.end(at: ProfileMotionState(offset: 10, expand: 0))
    XCTAssertEqual(removals, 1)
}
```

- [ ] **Step 2: Run it to see it fail.** Run `--target
  //submodules/TelegramUI/Components/PeerInfo/ProfileScreen:ProfilePageScrollerTests`. Expected: build error, "value of
  type 'ProfileHeaderBake' has no member 'onInstall'".
- [ ] **Step 3: Implement both hooks, and `isBaked` in the drop view.**
- [ ] **Step 4: Run it to see it pass.** Expected: ProfilePageScrollerTests PASSED.
- [ ] **Step 5: Build the app.** `runIntro` and `endIntro` are still called until Task 5, so keep them until then and
  delete them in Task 5. Expected: `MAKE_EXIT=0`.
- [ ] **Step 6: Commit**: "Profile v2: a drop's baked mode; the header bake reports its installs".

### Task 5: The open's bake

**Files:**
- Modify: `ProfileModel/Sources/ProfileOrbitIntro.swift`
- Modify: `ProfileScreen/Sources/ProfileScreen.swift` (`startOrbitIntro`)
- Modify: `ProfileScreen/Sources/ProfileGiftOrbitsView.swift` (`bake`, `handOff`, late gifts, the held landing)
- Modify: `ProfileScreen/Sources/ProfileGiftDropView.swift` (remove `runIntro` and `endIntro`)
- Test: `ProfileModel/Tests/ProfileOrbitIntroTests.swift`

**Interfaces:**
- Consumes: Task 3's `ProfileGiftOrbitBake`; Task 4's `ProfileGiftDropView.isBaked`; CoreList's `MotionTimeline` and
  `MotionRecording`.
- Produces:
  - `ProfileOrbitIntro.Phase.baked(springStart: Double, handOff: Double)`.
  - `ProfileOrbitIntro.start(_ opening: Opening, springStart: Double?, handOff: Double, isDisappearing: Bool) -> Bool`.
  - `public let profileGiftOpenBakeMargin: Double = 0.5`.
  - `public func profileGiftOpenBakeEnd(handOff: Double) -> Double`, returning `handOff + profileGiftOpenBakeMargin`.

- [ ] **Step 1: Write the failing tests** in `ProfileOrbitIntroTests.swift`:

```swift
func test_theBakedPhaseCarriesTheHandOff() {
    var intro = ProfileOrbitIntro()
    XCTAssertTrue(intro.start(.push, springStart: 10.0, handOff: 10.39, isDisappearing: false))
    XCTAssertEqual(intro.phase, .baked(springStart: 10.0, handOff: 10.39))
}

func test_theOpensBakeRunsHalfASecondPastTheHandOff() {
    XCTAssertEqual(profileGiftOpenBakeEnd(handOff: 10.39), 10.89, accuracy: 1e-9)
}
```

  Update every existing `start(...)` and `.baked(springStart:)` call in that file to the new signature.

- [ ] **Step 2: Run them to see them fail.** Run the ProfileModel command. Expected: build errors on `handOff:`.
- [ ] **Step 3: Implement the intro change**, and pass `timing.handOff` from `ProfileScreen.startOrbitIntro`.
- [ ] **Step 4: Run them to see them pass.** Expected: ProfileModelTests PASSED.
- [ ] **Step 5: Bake the open's motion in `ProfileGiftOrbitsView`.**
  - **`bake()`**, still scheduled for the next main-thread turn:
    - set the ids;
    - settle the crowd;
    - set every new drop's presence to 0;
    - draw each drop once at its reference radius (the largest radius the bake reaches), with the time frozen;
    - build a `ProfileGiftOrbitBake` on vertices every 1/120 s, from `origin` (`profileGiftBakeOrigin`) to
      `profileGiftOpenBakeEnd(handOff:)`, with the page's current inputs;
    - record each drop's `position`, `transform` (the scale `radius / referenceRadius`) and `opacity` into a
      `MotionRecording` on a `MotionTimeline` with the same vertex times and the begin time `origin` in the
      containers' layer time;
    - install it;
    - set `isBaked` on the drops.
    - A drop whose own origin comes later (`profileGiftBakeOrigin`) has presence 0 until its vertex at that time.
  - **Crossings**: schedule a main-queue `asyncAfter` at each of `arrangementChanges()`, re-arranging the containers and
    the depth order from `drops(at:)`.
  - **`handOff()`**:
    - restore the orbit, flights and clock from `state(at: now + frameInterval − origin)`;
    - remove the recording;
    - set `isBaked = false`;
    - keep the lens and lights' 0.2 s fade-ins;
    - delete `bakedOrigins` and `profileGiftHandOffSpringTime`'s use.
  - **Gifts known mid-open**: `bake.resimulate(from: now − origin, ids:)`, then re-record and re-install.
  - **The held landing**: a main-queue `asyncAfter` at the bake's end minus 0.15 s. If the intro is still baked, append
    vertices for another `profileGiftOpenBakeMargin` from the bake's last state and re-install.
- [ ] **Step 6: Build and install on K2.** Expected: `MAKE_EXIT=0`, matching md5s.
- [ ] **Step 7: Verify on K2 from recorded frames** (`tools/animation_sheet.py --track` on two drops), on Durov's
  profile (gifts known before the open):
  - **A push:** the drops move from the open's first frames, with no jump or freeze at the hand-off.
  - **The chat-title expansion:** the same.
  - **Late gifts:** with `SIMCTL_CHILD_TG_PROFILE_GIFTS_DELAY_MS=250`, a late drop springs in and the others re-space
    with no pop.
  - **Every capture is deleted afterwards.**
- [ ] **Step 8: Commit**: "Profile v2: the gifts orbit from the open's first frame, baked on the render server".

### Task 6: The page's motions

**Files:**
- Modify: `ProfileScreen/Sources/ProfileGiftOrbitsView.swift`
- Modify: `ProfileScreen/Sources/ProfileScreenComponent.swift` (`applyGiftOrbits`, the `headerBake` hooks, the orbits'
  touch)

**Interfaces:**
- Consumes: Tasks 3 and 4.
- Produces, in `ProfileGiftOrbitsView`:
  - `func recordMotion(vertex: Int, of timeline: MotionTimeline, inputs: Inputs)`: called in the pass's `.record` mode,
    vertices in order. It starts, restarts or truncates the motion's bake by the first vertex it gets:
    - vertex 0 with the running bake's begin time: re-simulate from that bake's first state;
    - vertex 0 otherwise: the live orbit takes the running bake's state at the new begin time first;
    - vertex `k > 0`: `truncate(to: k)`.

    It records each drop's `position`, `transform` and `opacity` into its own `MotionRecording` on `timeline`.
  - `func installMotion()`: installs that recording (from `headerBake.onInstall`).
  - `func tickMotion(at time: Double)`: in `.events` mode. It does not move or step the drops. From
    `drops(at: time − begin)`, it updates the surfaces (with `profileGiftLiveBeat`), the sparkles, the lights, the
    containers, the depth order, `isHidden` at alpha 0, and VoiceOver.
  - `func endMotion(at time: Double)`, called from `headerBake.onRemove`:
    - the live orbit takes `state(at: time − begin)`;
    - the drops leave baked mode;
    - the recording is left to finish (its models are parked at the last vertex), or removed when ended in place.
  - The live per-tick path runs only while no motion bake runs. A grab or spin (`beginTouch`) and a gifts change
    (`update(gifts:intro:)`) during one:
    - a gifts change: `resimulate(from: now − begin, ids:)`, then re-record and re-install;
    - a touch: `endMotion(at: now)`.

- [ ] **Step 1: Wire `applyGiftOrbits`.**
  - `.record`: write the containers' frames as today, then `orbits.recordMotion(vertex:of:inputs:)` with the vertex's
    inputs.
  - `.events`: `orbits.tickMotion(at: layerNow)`.
  - `.apply`: today's path.
  - `headerBake.onInstall` calls `orbits.installMotion()`; `headerBake.onRemove` calls `orbits.endMotion(at: layerNow)`.
- [ ] **Step 2: Build and install on K2.** Expected: `MAKE_EXIT=0`, matching md5s.
- [ ] **Step 3: Verify on K2 from recorded frames**, on Durov's profile:
  - **Flings:** up through the suck-in and back down. The drops stay on their spiral toward the avatar in every frame
    (a per-drop track against the avatar's centre).
  - **The stall proof:** the same under `SIMCTL_CHILD_TG_PROFILE_STALL_MS=60`.
  - **A caught fling:** no jump at the catch.
  - **The photo:** pull it open and let it close; the drops scatter and come back with it.
  - **The rest:** the drops cruise on after each motion with no freeze.
  - **The lens:** the refraction lines up while the drops shrink, by eye.
  - **Every capture is deleted afterwards.**
- [ ] **Step 4: Run the ProfileMotion, ProfileModel and ProfilePageScrollerTests targets.** Expected: all PASSED.
- [ ] **Step 5: Commit**: "Profile v2: the gifts' suck-in and flight baked with the header".

### Task 7: The guide and the cost

**Files:**
- Modify: `ProfileScreen/CLAUDE.md`. Rewrite "Gifts on open" for the motion bake; replace "Deferred to a later project"
  in "The header baked on the page's motion" with what is baked now and what stays per tick.

- [ ] **Step 1: Measure the bake's cost.** On K2 with `SIMCTL_CHILD_TG_PROFILE_BAKE_LOG=1`, take ten flings with drops
  and ten without. Expected: the drops add under half of the header's bake time. Record both numbers in the guide.
- [ ] **Step 2: Update the guide.**
- [ ] **Step 3: Commit**: "Profile v2: the guide for the gifts' baked motion".
