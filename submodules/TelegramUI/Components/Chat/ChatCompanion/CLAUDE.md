# Chat companion

Utyan, a 3D duck living in the top-right corner of a private chat (below the header panels) with a person (not bots,
service accounts such as Telegram notifications, replies or codes, support, Saved Messages or secret chats), behind Debug Settings ▸ "Chat: companion" (`ExperimentalUISettings.chatCompanion`).

**Off since 2026-11-19.** No chat shows it: `ChatControllerNode.isCompanionAvailable` is false, the Debug Settings
switch is not offered (`DebugController`'s entry list) and `CompanionResources.bundle` is not shipped
(`CompanionRenderer/BUILD`, the `data` line). The code still builds and its tests still run. Turning it back on means
reverting all three.

- `CompanionBehavior`: all behavior, Foundation-only and driven by `tick(_:)`, so it is deterministic and testable.
  Idle life (blinks, glances, a yawn and sleep after `sleepDelay`; any event interrupts the yawn), reactions to `CompanionEvent`s (messages, typing, reactions
  mapped through `CompanionFeeling`), touch (head/body taps, three taps annoy, petting), a look priority
  (`currentLook`), and a one-reaction-per-`reactionSpacing` budget. It drives a `CompanionPuppet`.
- `ChatCompanionView`: the view; `CompanionRenderer` is its puppet. Renders at 60 fps (120 while a finger moves
  over it) only while the chat is on
  screen (`setIsVisible`: from `viewWillAppear` to `viewDidDisappear`, so it slides in and out with the chat), into a
  layer 2× the frame so effects (the kiss's hearts) are not cut; only the character takes touches. **Nothing heavy runs on the main
  thread when a chat opens:** the renderer (shader compile, model, the greeting clip, `CompanionLayer.prepare`) loads
  on a background queue and the character fades in when ready; a closed chat leaves its renderer for the next one,
  which then shows it from the first frame when it wears that chat's look; in another look it stays hidden until
  the chat's own is worn, then fades in, so the previous chat's duck never flashes.
  A fast swipe toward its edge tucks it away, a tap brings it back; a touch starting on it keeps the back swipe to the
  screen's edge (`disablesInteractiveTransitionGestureRecognizer`, set by `ChatControllerNode`).
- Typing looks follow screen points: the composer's caret while the user types, read on every companion frame while
  the composer is focused (`userTypingTargetProvider`: an editor lays out a typed character after the change that
  reports it, so the input-state change still has the old caret), and the title pill's status line while the peer
  does (`ChatControllerNode.updateCompanionTypingTargets`, on layout and title activity updates). The look down at the
  caret is capped at 0.4 rad (`screenTargetMaxPitchDown`; the renderer allows 0.45): a deeper one bows the head, and the eyes cannot look on
  their own (their meshes are rigid children of the beak). `ChatCompanionView` turns a point into a look from a depth per axis
  (`screenTargetYawDepth`), so the head moves gradually along a line of text. The renderer tilts the head before it
  turns it, so a turned head looks down rather than leaning.
- A fling of the history into its newest or oldest edge knocks the duck along it and springs it back in place
  (`bump(velocity:)`, a ~3 Hz spring taking 0.18 of the list's speed, at most 420 pt/s), waking it
  (`.bumped`). The edge time comes from the CoreList flight's baked trajectory (`edgeBumped` on the history backend),
  so the knock lands when the content does; the `ListViewImpl` backend never bumps. While the history scrolls the duck
  is carried a few points along with it and springs back (`scrollSwayProvider`: the backend's `scrollSway`, the
  spring the chat's diamonds tilt by). A stroke ticks a very faint haptic every 5pt of travel.
- Chat wiring: `ChatControllerNode` (`isCompanionEligible`, layout below the header panels, `sidePanelTopInset`),
  `Chat/ChatControllerCompanion.swift` (typing, sends), `ChatHistoryListNode.onFreshIncomingMessages` /
  `onFreshIncomingReactions`, and both reaction-send sites.

**Looks.** A look (figure + hairstyle) per chat, stored as `CompanionSettings.peers` in accountManager shared data
(`companionSettings`, keyed by account and peer); a chat without its own look shows the default (today's duck). `CompanionLookCatalog` reads the exporter's `utyan_looks.json` and resolves a stored look to one
the bundle can show (unknown figure: the default; a hairstyle of the other gender: the gender's first). Boys: Regular,
Chubby, Muscular with Tuft; girls: Classic, Baby with five hairstyles. `ChatCompanionView.setLook` prepares a
look off the main thread (`CompanionRenderer.prepareLook`, a library of its own) and applies only the latest request;
the regular duck's clip names stand for each figure's own retargeted clips, so `CompanionBehavior` is look-agnostic. A
wider figure moves its frame left (`characterWidthScale`) so it stays on screen.

**Look screen.** `Chat/CompanionSettingsScreen`: a SheetComponent sheet opened by a hold on the duck: held still for 0.15s it
starts, a `ContinuousHaptic` ramps up over 0.45s, and the sheet opens 0.35s in (`longPressed`); lifting first is a tap, moving
more than 8pt cancels it. Taps get a soft haptic, the tap that angers the duck a heavy one; on the sheet a pick (an
option or the gender) clicks. In a chat a stroking finger
grows the duck by 61% from near its top right. The chat's duck lends its character to the sheet's showcase view
(`lendCharacter(to:)` / `takeCharacterBack(from:)`), which flies up and grows with the sheet's 0.4s spring and flies
back, in the new look, when the sheet goes; one duck is on screen at a time. On the sheet the duck does not sleep or tuck
away, but takes taps and strokes as in a chat; a new figure spins it into the look like a cartoon quick change (`setLook(_:animated:)`: two turns
in 0.55s by the renderer's camera, started on the pick without waiting for the figure's load, motion-blurred by averaging 2–10 renders across each frame's turn, squashed with
the speed, the look applied at mid-spin); a new hairstyle alone shrinks the old one about its center and pops the
new one out on a spring (`setItemScale(_:socket:)`).

The renderer and assets are `submodules/CompanionRenderer`: clips play once over a loop (`playOnce`), morph
expressions layer over any clip (`setExpression`, `pulseExpression`; a node's expression scales its clip morphs
down), and look-at / breathing are procedural (`setLookYaw`, `setIdleMotion`). The wings hang off the neck but are carried
with the body (`CharacterInstance::carryWingsWithBody`: the head's skinning, 0.8 of the way from the chest's), so a
clip's neck roll does not tilt them and a look turns them with the body. The beak rests with `closed` at 1 (the idle clip holds it: the model's
base is the open Basis, so an expression on top opens the beak fully). Morph names are the animator's
shape keys (eyes `open`, `shoke`, `closed_t` blink/sleep, `closed_h` happy; beak `closed`, `long`, `loool` laugh,
`oops`, `shoke` surprise, `u` kiss), on `mesh/eye.L|R` and `mesh/beak` + `mesh/beak.mouth` (always both).

Assets come from the animator's `.blend` through `CompanionRenderer/Tools/export_utyan.py` (its docstring lists the
files and how clips from other copies of the duck are retargeted). Re-export after a new file from the animator and
check the object names at the top of the script.

Tests: `//submodules/TelegramUI/Components/Chat/ChatCompanion:ChatCompanionTests`. The behavior file builds on the
host too: compile `Sources/CompanionBehavior.swift` and `Tests/` with `swiftc` into an `.xctest` bundle and run it
with `xcrun xctest`, which takes seconds.
