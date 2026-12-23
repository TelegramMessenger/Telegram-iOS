# Utyan Customization Screen Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the user pick Utyan's gender, figure and hairstyle on a sheet opened by a spreading pinch on the duck,
with the duck flying into the sheet and back, one look for all chats.

**Architecture:** The Blender exporter emits, besides today's regular duck (byte-identical), one model + materials +
idle/hey/kiss clips per new figure, one item per hairstyle, thumbnails, and a manifest `utyan_looks.json`. The
renderer loads a look (figure + hair) prepared off the main thread and maps today's clip names onto the figure's
own clips, so `CompanionBehavior` is unchanged in what it plays. The look is an app-wide `CompanionSettings` entry
in accountManager shared data; `ChatControllerNode` observes it and hands it to `ChatCompanionView`. A new
`CompanionSettingsScreen` (ViewControllerComponentContainer + SheetComponent) shows a hero `ChatCompanionView`; the
chat's duck flies into it and back.

**Tech Stack:** Blender 5.2 Python (`Tools/export_utyan.py`), C++17/ObjC++ (`CompanionRenderer`), Swift
(ComponentFlow, SheetComponent, SwiftSignalKit), Bazel.

**Spec:** `docs/superpowers/specs/2026-11-03-companion-customization-design.md`

## Global Constraints

- Default look, before anyone opens the screen: Boy · Regular · Tuft — exactly today's Utyan, same files, same size.
- Boy figures: Regular (`DUCK_HEY`), Chubby (`DUCK_fat`), Muscular (`DUCK_blv_CHAD`); Boy hairstyles: Tuft (`hair2.006`, `hair3.003`), Spiky (`HAIR_BOY_001`).
- Girl figures: Classic (`DUCK_CHMOKE`), Baby (`DUCK_CHMOKE_baby`); Girl hairstyles: Ponytail (`HAIR_GIRL_001`), Side swept (`HAIR_GIRL_002`), Side ponytail (`HAIR_obs.001`), Soft sweep (`HAIR_009_soft_sweep`), Double buns (`HAIR_013_double_buns`).
- Switching gender selects that gender's first figure and first hairstyle (table order above).
- Figures keep their real proportions: one camera scale for all; Regular stays the 108 pt frame; larger figures may exceed the frame but are never cut off (render layer is 2× the frame); touches follow the drawn figure.
- One look for all chats, stored on the device only (accountManager shared data), decoded with `decodeIfPresent` + defaults.
- All UI text English, hardcoded (no `PresentationStrings`).
- No heavy work on the main thread: models, clips, items, thumbnails load on a background queue; a pending look keeps the old one on screen.
- Hero duck on the sheet: idle life (breathing, blinks, glances) and a short wave on each choice; no yawn/sleep, no touch reactions.
- Verify on the iPhone 17 Pro simulator only (EA95FB21-AE07-4325-B995-943D36E889C6), visual changes from recorded frames; the companion is behind Debug Settings ▸ "Chat: companion" (use a temporary `TG_COMPANION_VERIFY` env override marked `// TEMP-VERIFY`, removed before each commit).
- Re-export with `Blender -b --disable-autoexec utyan_animations8.blend --python export_utyan.py -- OUTPUT_DIR` (`/Users/ilya/Downloads/Telegram Desktop/utyan_animations8.blend`).

## Review Focus

- A stored look naming a figure or hairstyle the bundle no longer has (renamed export, older build): fall back to the default look, never crash or show nothing — test in Task 4.
- A stored figure/hair pair of different genders (hand-edited or from a future layout): the gender's first hairstyle replaces the mismatched one — test in Task 4.
- Changing the look while a chat's duck is mid-clip (waving, kissing) or asleep: the new figure appears without a crash and the duck keeps behaving (asleep stays asleep, a clip that cannot map is dropped) — test in Task 3.
- Rapid taps through several figures on the sheet: only the last choice wins on screen, no out-of-order apply from slower background loads — test in Task 5.
- Pinch vs other gestures: a two-finger pinch on the duck never starts the tuck swipe, the back swipe, petting or a tap reaction, and a tap or tuck swipe never opens the sheet — checked in Task 7's recorded verification.

---

### Task 1: Export the four new figures and a looks manifest

**Files:**
- Modify: `submodules/CompanionRenderer/Tools/export_utyan.py`
- Create (by export): `submodules/CompanionRenderer/Resources/utyan_<figure>.model.glb`, `utyan_<figure>.materials.glb`, `utyan_<figure>_idle.animation.glb`, `utyan_<figure>_hey.animation.glb`, `utyan_<figure>_kiss.animation.glb` for `<figure>` in `chubby`, `muscular`, `classic`, `baby`; `utyan_looks.json`
- Create: `submodules/CompanionRenderer/Tests/CompanionLooksTests.cpp`
- Modify: `submodules/CompanionRenderer/BUILD` (add `cc_test` `CompanionLooksTests`)

**Interfaces:**
- Produces: manifest `utyan_looks.json`:
  `{"version":1,"default":{"figure":"regular","hair":"tuft"},"figures":[{"id","gender":"boy"|"girl","name","model","materials","clips":{"utyan_idle":stem,"utyan_hey":stem,"utyan_kiss":stem},"thumbnail"}],"hairs":[...]}`
  (`hairs` and `thumbnail` filled by Task 2). Regular's entry points at today's files (`utyan.model.glb`, `utyan_idle`, …). Figure order = Global Constraints order; `name` = the display names there.
- Produces: every new model has a `hair` socket on `bone/beak` and an `effect` socket on `root`, morph ids identical to Regular's, and each figure's three clips carry that figure's rig string.

- [ ] **Step 1: Write the failing host test** `CompanionLooksTests.cpp` (plain `CHECK_TRUE` + `main()` like `submodules/TgVoipWebrtc` host tests): for each figure in `utyan_looks.json` (read from `argv[1]` = Resources dir), `CharacterInstance c; c.setModel(lib.model(...)); c.applyMaterials(...)`; `c.play(idle,false)`; `c.playOnce(hey,…)` and `c.playOnce(kiss,…)` must not throw; `c.attach("hair", tuft)` must succeed; after `advance(0.5); evaluate();` every expression morph used by `CompanionBehavior` (`mesh/eye.L|R`: open, shoke, closed_t, closed_h; `mesh/beak`, `mesh/beak.mouth`: loool, closed, long, oops, shoke, u) exists; the models' `animationBounds` heights keep real proportions: Regular < Classic and Regular < Muscular.
- [ ] **Step 2: Run it, expect FAIL** (manifest missing): `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/CompanionRenderer:CompanionLooksTests --test_output=all`
- [ ] **Step 3: Restructure the exporter** around a `FIGURES` table (`id`, `gender`, `name`, collection, root object, rig object, slot map `{authored object: slot}`, part slots, stem prefix; Regular = today's constants and stems). Export each new figure like HEY (`prepare`, `export_raw`, `Document`, `Package('model', …)`, `material_set`), with its own rig string. Its idle is the neutral pose as today (wings at bind pose, beak `closed` = 1, weights otherwise 0); its hey and kiss are HEY's wave and CHMOKE's kiss retargeted by bone and shape-key name exactly as `KISS_TARGETS` retargets today (root/rig keep only rotation; mesh nodes only weights), written with the figure's rig. Eyelash meshes (`lash.*`) export as part of the eyes' slots; props not part of the body (e.g. `Cube.068`, `Cube.069` on Muscular) are left out unless the render shows they are part of the figure — note the choice in `notes`. Write `utyan_looks.json` last.
- [ ] **Step 4: Export to a scratch dir and diff Regular**: every file Regular already had must be byte-identical (`cmp`), then copy the new files into `Resources/`.
- [ ] **Step 5: Run the test, expect PASS**; also render each figure in the app later (Task 5) — here only the host test.
- [ ] **Step 6: Commit** `feat(companion): export four figures with their own clips and a looks manifest`.

### Task 2: Export the hairstyles and the thumbnails

**Files:**
- Modify: `submodules/CompanionRenderer/Tools/export_utyan.py`
- Create (by export): `utyan_hair_<id>.item.glb`, `utyan_hair_<id>_item.materials.glb` for `spiky`, `ponytail`, `sideswept`, `sideponytail`, `softsweep`, `doublebuns`; `utyan_thumb_figure_<id>.png`, `utyan_thumb_hair_<id>.png` for all 5 figures and 7 hairstyles; manifest `hairs` + `thumbnail` fields
- Modify: `submodules/CompanionRenderer/Tests/CompanionLooksTests.cpp`

**Interfaces:**
- Consumes: Task 1's manifest and figure models.
- Produces: manifest `hairs: [{"id","gender","name","item","materials","clips":{"utyan_hey": stem}?,"thumbnail","fit":{"<figure id>":{"translation":[x,y,z],"scale":s}}?}]`; Tuft's entry points at today's `utyan_tuft.item.glb` / `utyan_tuft_hey`. `fit` is an optional per-figure offset of the hair socket's item root, written only where the default placement visibly does not fit (expected: Baby).

- [ ] **Step 1: Extend the test**: for each figure × each hairstyle of the same gender, `attach("hair", item)` + `applyItemMaterials` succeed and the item's world bounds overlap the head bone's bounds; every thumbnail file in the manifest exists and is a 192×192 PNG.
- [ ] **Step 2: Run, expect FAIL.**
- [ ] **Step 3: Export hairstyles** with `export_item(source, stem, 'hair', meshes, stop=<hair armature's beak parent>, local_rig='utyan.hair.<id>.rig:v1', profiles)`, the source document being the duck copy that owns the collection's armature (CHMOKE: `Armature.009`; Baby: `Armature.005`; `HAIR_obs.001` has its own `Armature.003`). Convert curve objects to meshes first (`bpy.ops.object.convert(target='MESH')` on a copy, or `new_from_object`), keeping materials. Static hairstyles need no clip. If a hairstyle cannot be made to look right, leave it out of the manifest and record why in `notes`.
- [ ] **Step 4: Render thumbnails** in the exporter: 192×192 PNG, transparent background (`film_transparent`), the scene's lights, the same ortho framing per kind (figures without hair; hairstyles on Regular for boys, Classic for girls), into OUTPUT.
- [ ] **Step 5: Fit check**: render each girl hairstyle on Baby and each boy hairstyle on Chubby and Muscular; add a `fit` entry where the hair floats or sinks (look at the renders, adjust, re-render).
- [ ] **Step 6: Run the test, expect PASS**; Regular's existing files still byte-identical.
- [ ] **Step 7: Commit** `feat(companion): export the hairstyles and the look thumbnails`.

### Task 3: Renderer — load a look off the main thread

**Files:**
- Modify: `submodules/CompanionRenderer/Public/CompanionRenderer.h`, `Sources/CompanionRenderer.mm`
- Modify: `submodules/CompanionRenderer/Core/CharacterInstance.hpp/.cpp` only if a socket offset for `fit` is needed
- Modify: `submodules/CompanionRenderer/Tests/CompanionLooksTests.cpp`

**Interfaces:**
- Produces (ObjC):
  - `@interface CompanionPreparedLook : NSObject` (opaque; holds a fully built next character and its clip map)
  - `+ (nullable CompanionPreparedLook *)prepareLookWithFigure:(NSString *)figure hair:(NSString *)hair resourceDirectory:(NSString *)directory error:(NSError **)error;` — thread-safe, uses its own `AssetLibrary`; figure/hair are manifest ids.
  - `- (BOOL)applyLook:(CompanionPreparedLook *)look error:(NSError **)error;` — main thread; keeps camera zoom, look-at, idle motion, expressions targets and the asleep face; replaces model, materials, hair item, clip map; a running once-clip is dropped.
  - `@property (nonatomic, readonly, nullable) NSString *figure, *hair;`
  - `playOnce:` and `preloadClip:` resolve a name through the current look's clip map (`"utyan_hey"` → figure's hey stem); unknown names pass through.
  - `loadDefault:` becomes `applyLook(prepareLook(default figure, default hair))` with identical result.
- Consumes: Tasks 1–2 manifest.

- [ ] **Step 1: Test (C++ part)** in `CompanionLooksTests.cpp`: switching a `CharacterInstance` from Regular to Muscular while a once-clip plays and an expression is set leaves the expression set and no exception; clip map resolution for every figure maps all three keys to files that exist.
- [ ] **Step 2: Run, expect FAIL.**
- [ ] **Step 3: Implement** the ObjC API above; apply the manifest's `fit` to the hair attachment (an extra local TRS on the item root, applied in `CharacterInstance::attach` via a new optional `Mat4`/TRS parameter).
- [ ] **Step 4: Run the host test, expect PASS; full `Make.py build` succeeds.**
- [ ] **Step 5: Commit** `feat(companion): load a look off the main thread`.

### Task 4: The stored look and its catalog

**Files:**
- Create: `submodules/TelegramUIPreferences/Sources/CompanionSettings.swift`
- Modify: `submodules/TelegramUIPreferences/Sources/PostboxKeys.swift` (`companionSettings = 24`, built with `applicationSpecificSharedDataKey`)
- Create: `submodules/TelegramUI/Components/Chat/ChatCompanion/Sources/CompanionLookCatalog.swift`
- Test: `submodules/TelegramUI/Components/Chat/ChatCompanion/Tests/CompanionLookCatalogTests.swift`

**Interfaces:**
- Produces: `public struct CompanionSettings: Codable, Equatable { public var figure: String; public var hair: String; public static var defaultSettings: CompanionSettings }` (keys `"f"`, `"h"`, `decodeIfPresent` → default) and `public func updateCompanionSettingsInteractively(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (CompanionSettings) -> CompanionSettings) -> Signal<Void, NoError>`.
- Produces (Foundation-only, host-testable): `public struct CompanionLook: Equatable { public let figure: String; public let hair: String }`; `public enum CompanionGender { case boy, girl }`; `public final class CompanionLookCatalog { public init(manifest: Data) throws; public static func bundled() -> CompanionLookCatalog?; public var figures: [Option]; public var hairs: [Option]; public struct Option { id, gender, name, thumbnailPath }; public func resolve(figure: String?, hair: String?) -> CompanionLook; public func look(selectingGender: CompanionGender) -> CompanionLook; public func gender(of look: CompanionLook) -> CompanionGender }`.

- [ ] **Step 1: Tests** `CompanionLookCatalogTests`: `resolve(nil, nil)` == `("regular","tuft")`; `resolve("baby","ponytail")` keeps both; `resolve("gone","tuft")` == default; `resolve("baby","spiky")` == `("baby","ponytail")` (gender's first hair); `look(selectingGender: .girl)` == `("classic","ponytail")`, `.boy` == `("regular","tuft")`; options come in Global Constraints order with those names. Use an inline manifest fixture.
- [ ] **Step 2: Run, expect FAIL** (host `swiftc` + `xcrun xctest` per the ChatCompanion `CLAUDE.md`, compiling `CompanionBehavior.swift`, `CompanionLookCatalog.swift` and `Tests/`).
- [ ] **Step 3: Implement** both files (catalog parses the manifest with `JSONSerialization`; no UIKit).
- [ ] **Step 4: Run, expect PASS**; full build.
- [ ] **Step 5: Commit** `feat(companion): store one look for all chats`.

### Task 5: Chat duck wears the stored look

**Files:**
- Modify: `submodules/TelegramUI/Components/Chat/ChatCompanion/Sources/ChatCompanionView.swift`, `CompanionBehavior.swift`
- Modify: `submodules/TelegramUI/Sources/ChatControllerNode.swift`
- Test: `submodules/TelegramUI/Components/Chat/ChatCompanion/Tests/CompanionBehaviorTests.swift`

**Interfaces:**
- Consumes: Task 3 (`prepareLook…`, `applyLook:`), Task 4 (`CompanionSettings`, `CompanionLookCatalog`).
- Produces: `ChatCompanionView.setLook(_ look: CompanionLook, animated: Bool)` — prepares on the existing load queue, applies on main only if still the latest requested look (a generation counter); the spare renderer is reused only if its look matches; otherwise the next view prepares the stored look off the main thread and applies it to the spare (or a new renderer) on main. `ChatCompanionView.init(frame:, mode: Mode)` with `public enum Mode { case chat, showcase }`. `CompanionBehavior.init(puppet:, random:, allowsSleep: Bool = true, reactsToTouch: Bool = true)` and a new `CompanionEvent.lookChanged` (plays the wave, respecting `reactionSpacing`).
- `ChatControllerNode` observes `ApplicationSpecificSharedDataKeys.companionSettings` (`|> distinctUntilChanged |> deliverOnMainQueue`), resolves through `CompanionLookCatalog.bundled()` and calls `companionView?.setLook(…, animated: false)`; a newly created view gets the current look before its first frame.

- [ ] **Step 1: Behavior tests**: `allowsSleep: false` → after `sleepDelay + yawnDuration + 1` mood stays `.awake` and no `shoke` beak; `reactsToTouch: false` → `.tap(.body)` plays no laugh face; `.lookChanged` plays `utyan_hey` once, a second within `reactionSpacing` does not.
- [ ] **Step 2: Run, expect FAIL.**
- [ ] **Step 3: Implement** the interfaces above. In `showcase` mode the view takes no touches (`point(inside:)` false) and does not tuck.
- [ ] **Step 4: Run behavior tests, expect PASS; full build.**
- [ ] **Step 5: Sim check** (TEMP-VERIFY override + a temporary `updateCompanionSettingsInteractively` to each figure in turn): screenshot the chat's duck for all 5 figures with their first hairstyle and Baby with all girl hairstyles; Regular·Tuft identical to before (pixel-compare a screenshot against one taken before this task); none cut off; taps land on the larger figures.
- [ ] **Step 6: Commit** `feat(companion): the chat's duck wears the stored look`.

### Task 6: The customization sheet

**Files:**
- Create: `submodules/TelegramUI/Components/Chat/CompanionSettingsScreen/BUILD`, `Sources/CompanionSettingsScreen.swift`, `Sources/CompanionOptionRowComponent.swift`
- Modify: `submodules/TelegramUI/BUILD` (dep)

**Interfaces:**
- Consumes: Task 4 catalog/settings, Task 5 `ChatCompanionView(mode: .showcase)`, `setLook`.
- Produces: `public final class CompanionSettingsScreen: ViewControllerComponentContainer` with `public init(context: AccountContext, initialLook: CompanionLook, transitionSource: TransitionSource?)`, `public struct TransitionSource { public let view: ChatCompanionView; public let completion: (CompanionLook) -> Void }`, `public var heroFrameInWindow: CGRect { get }`, `public func dismissAnimated()`. Pattern: `ArchiveInfoScreen` (`.flatModal`, `navigationBarAppearance: .none`, `SheetComponent(style: .glass, …)`).
- Layout (from the accepted mockup): title "Utyan" and a close button; hero `ChatCompanionView` ~55% of sheet width (220 pt on a 402 pt phone), centered; a segmented "Boy" / "Girl" control; section labels "FIGURE" and "HAIRSTYLE"; horizontal rows of 76 pt cards (thumbnail 64 pt + name, 11 pt), selected card outlined in the accent color; rows scroll horizontally when they overflow.
- Behavior: a tap writes `updateCompanionSettingsInteractively` with the new look, calls `hero.setLook(look, animated: true)` and sends `.lookChanged`; the gender control writes `catalog.look(selectingGender:)`. Thumbnails load off the main thread (`UIImage(contentsOfFile:)` on a background queue).

- [ ] **Step 1:** Build the module and screen; present it from a temporary debug path (TEMP-VERIFY: open on chat appear) without a transition.
- [ ] **Step 2: Sim check**: screenshot the sheet in Boy and Girl; tap through figures/hairstyles (sim taps) and confirm the hero updates and the setting persists after closing and reopening the chat; rapid taps over three figures end on the last tapped (Review Focus).
- [ ] **Step 3: Commit** `feat(companion): a sheet to choose Utyan's look`.

### Task 7: Pinch to open, and the flight in and out

**Files:**
- Modify: `ChatCompanionView.swift` (pinch recognizer, `onPinchOpen: (() -> Void)?`, `setFlightHidden(_:)`)
- Modify: `CompanionSettingsScreen.swift` (flight)
- Modify: `submodules/TelegramUI/Sources/ChatControllerNode.swift`, `Chat/ChatControllerCompanion.swift` (present on pinch)

**Interfaces:**
- Consumes: Task 6 `CompanionSettingsScreen(transitionSource:)`.
- Pinch: `UIPinchGestureRecognizer` on `ChatCompanionView` (chat mode), simultaneous with nothing; opens when `scale >= 1.15` during `.changed` (once per gesture); while a pinch is active the pan (tuck/pet) and tap recognizers are cancelled; requires two touches on the view.
- Flight: one duck is visible at any time. On open the chat's view hides its character (`setFlightHidden(true)`) and the sheet's hero starts at the chat duck's frame (converted to window) and animates to its layout frame with the sheet's animate-in spring (0.4 s), its renderer being the chat duck's (handed over, so nothing loads and the pose is continuous). On close (button or swipe down) the hero animates back to the chat duck's current frame with the sheet's animate-out timing, then the renderer is handed back, `setFlightHidden(false)`, and `completion(newLook)`.

- [ ] **Step 1: Implement**; remove Task 6's temporary presentation.
- [ ] **Step 2: Recorded sim check** (`simctl io recordVideo` + frame sheets): a two-finger spread on the duck opens the sheet with the duck flying up and growing, never two ducks in one frame; close by the button and by swipe-down, the duck flies back with the new look; tap, tuck swipe and petting still behave and never open the sheet; the back swipe from the edge still closes the chat. Two-finger input on the simulator: `touch2_path` from the simulator tool.
- [ ] **Step 3:** Update `ChatCompanion/CLAUDE.md` (looks, manifest, sheet, pinch, flight) and the exporter's docstring (files list).
- [ ] **Step 4:** Remove every `TEMP-VERIFY`, `grep -rn TEMP-VERIFY submodules/` empty, full build, install, behavior and host tests pass.
- [ ] **Step 5: Commit** `feat(companion): pinch Utyan to open his look, with the flight in and out`.
