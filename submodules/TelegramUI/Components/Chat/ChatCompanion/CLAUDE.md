# Chat companion

Utyan, a 3D duck living in the top-right corner of a private chat (below the header panels) with a person (not bots, Saved Messages or
secret chats), behind Debug Settings ▸ "Chat: companion" (`ExperimentalUISettings.chatCompanion`).

- `CompanionBehavior`: all behavior, Foundation-only and driven by `tick(_:)`, so it is deterministic and testable.
  Idle life (blinks, glances, a yawn and sleep after `sleepDelay`; any event interrupts the yawn), reactions to `CompanionEvent`s (messages, typing, reactions
  mapped through `CompanionFeeling`), touch (head/body taps, three taps annoy, petting), a look priority
  (`currentLook`), and a one-reaction-per-`reactionSpacing` budget. It drives a `CompanionPuppet`.
- `ChatCompanionView`: the view; `CompanionRenderer` is its puppet. Renders at 30 fps only while the chat is on
  screen (`setIsVisible`: from `viewWillAppear` to `viewDidDisappear`, so it slides in and out with the chat), into a
  layer 2× the frame so effects (the kiss's hearts) are not cut; only the character takes touches. **Nothing heavy runs on the main
  thread when a chat opens:** the renderer (shader compile, model, the greeting clip, `CompanionLayer.prepare`) loads
  on a background queue and the character fades in when ready; a closed chat leaves its renderer for the next one,
  which then shows it from the first frame.
  A fast swipe toward its edge tucks it away, a tap brings it back; a touch starting on it keeps the back swipe to the
  screen's edge (`disablesInteractiveTransitionGestureRecognizer`, set by `ChatControllerNode`).
- Typing looks follow screen points: the composer's caret while the user types, read on every companion frame while
  the composer is focused (`userTypingTargetProvider`: an editor lays out a typed character after the change that
  reports it, so the input-state change still has the old caret), and the title pill's status line while the peer
  does (`ChatControllerNode.updateCompanionTypingTargets`, on layout and title activity updates). The look down at the
  caret is capped at 0.55 rad (`screenTargetMaxPitchDown`): a deeper one bows the head, and the eyes cannot look on
  their own (their meshes are rigid children of the beak). `ChatCompanionView` turns a point into a look from a depth per axis
  (`screenTargetYawDepth`), so the head moves gradually along a line of text. The renderer tilts the head before it
  turns it, so a turned head looks down rather than leaning.
- Chat wiring: `ChatControllerNode` (`isCompanionEligible`, layout below the header panels, `sidePanelTopInset`),
  `Chat/ChatControllerCompanion.swift` (typing, sends), `ChatHistoryListNode.onFreshIncomingMessages` /
  `onFreshIncomingReactions`, and both reaction-send sites.

The renderer and assets are `submodules/CompanionRenderer`: clips play once over a loop (`playOnce`), morph
expressions layer over any clip (`setExpression`, `pulseExpression`; a node's expression scales its clip morphs
down), and look-at / breathing are procedural (`setLookYaw`, `setIdleMotion`). The beak rests with `closed` at 1 (the idle clip holds it: the model's
base is the open Basis, so an expression on top opens the beak fully). Morph names are the animator's
shape keys (eyes `open`, `shoke`, `closed_t` blink/sleep, `closed_h` happy; beak `closed`, `long`, `loool` laugh,
`oops`, `shoke` surprise, `u` kiss), on `mesh/eye.L|R` and `mesh/beak` + `mesh/beak.mouth` (always both).

Assets come from the animator's `.blend` through `CompanionRenderer/Tools/export_utyan.py` (its docstring lists the
files and how clips from other copies of the duck are retargeted). Re-export after a new file from the animator and
check the object names at the top of the script.

Tests: `//submodules/TelegramUI/Components/Chat/ChatCompanion:ChatCompanionTests`. The behavior file builds on the
host too: compile `Sources/CompanionBehavior.swift` and `Tests/` with `swiftc` into an `.xctest` bundle and run it
with `xcrun xctest`, which takes seconds.
