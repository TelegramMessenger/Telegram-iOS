# Chat companion

Utyan, a 3D duck living in the top-right corner of a private chat (below the header panels) with a person (not bots, Saved Messages or
secret chats), behind Debug Settings ▸ "Chat: companion" (`ExperimentalUISettings.chatCompanion`).

- `CompanionBehavior`: all behavior, Foundation-only and driven by `tick(_:)`, so it is deterministic and testable.
  Idle life (blinks, glances, sleep after `sleepDelay`), reactions to `CompanionEvent`s (messages, typing, reactions
  mapped through `CompanionFeeling`), touch (head/body taps, three taps annoy, petting), a look priority
  (`currentLook`), and a one-reaction-per-`reactionSpacing` budget. It drives a `CompanionPuppet`.
- `ChatCompanionView`: the view; `CompanionRenderer` is its puppet. Renders at 30 fps only while the chat is on
  screen (`setIsVisible`), into a layer 1.6× the frame so effects are not cut; only the character takes touches.
  A fast swipe toward its edge tucks it away, a tap brings it back.
- Chat wiring: `ChatControllerNode` (`isCompanionEligible`, layout below the header panels, `sidePanelTopInset`),
  `Chat/ChatControllerCompanion.swift` (typing, sends), `ChatHistoryListNode.onFreshIncomingMessages` /
  `onFreshIncomingReactions`, and both reaction-send sites.

The renderer and assets are `submodules/CompanionRenderer`: clips play once over a loop (`playOnce`), morph
expressions layer over any clip (`setExpression`, `pulseExpression`; a node's expression scales its clip morphs
down), and look-at / breathing are procedural (`setLookYaw`, `setIdleMotion`). Morph names are the animator's
shape keys (eyes `open`, `shoke`, `closed_t` blink/sleep, `closed_h` happy; beak `closed`, `long`, `loool` laugh,
`oops`, `shoke` surprise, `u` kiss), on `mesh/eye.L|R` and `mesh/beak` + `mesh/beak.mouth` (always both).

Assets come from the animator's `.blend` through `CompanionRenderer/Tools/export_utyan.py` (its docstring lists the
files and how clips from other copies of the duck are retargeted). Re-export after a new file from the animator and
check the object names at the top of the script.

Tests: `//submodules/TelegramUI/Components/Chat/ChatCompanion:ChatCompanionTests`. The behavior file builds on the
host too: compile `Sources/CompanionBehavior.swift` and `Tests/` with `swiftc` into an `.xctest` bundle and run it
with `xcrun xctest`, which takes seconds.
