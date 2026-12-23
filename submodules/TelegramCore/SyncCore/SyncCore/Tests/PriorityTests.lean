import SyncCore.Priority.Hold

/-! `SyncCore.Priority.State.step` against the M7 plan's Task 1 rows, with the owner's rulings of 2026-11-02 (no
foreground poll: every chain the existing triggers start is a catch-up; the cap 10 s; `chatListCurrent` clears the
title). A failing `#guard` fails the build of `SyncCoreLeanTests`. -/

open SyncCore SyncCore.Priority

namespace SyncCore.Tests.PriorityTests

def t (n : Nat) : Token := ⟨n⟩
def ch (n : Nat) : ChannelId := ⟨n⟩
def fresh : State := initial {}
def go (s : State) (i : Input) : Stepped := s.step i
def feed (s : State) (inputs : List Input) : Stepped :=
  inputs.foldl (fun acc i => let n := go acc.state i; { state := n.state, effects := acc.effects ++ n.effects })
    (Stepped.none s)

-- A chain started (launch, `updatesTooLong`, a gap, a new session) holds `background` and starts the 10 s cap; the
-- machine starts `catchingUp`, so the launch's chain reports nothing more.
def launched := go fresh .chainStarted
#guard launched.effects == #[.hold .background, .startTimer (t 0) 10000]
#guard launched.state.held && launched.state.phase == .catchingUp

-- The first page read: two channels; the chain committed with one of them still pending: still held.
def paged := feed launched.state [.firstPage [ch 1, ch 2] false [ch 2], .chainEnded]
#guard paged.effects == #[]
#guard paged.state.held && paged.state.phase == .catchingUp

-- The last first-page channel settled: `chatListCurrent`, released.
def current := go paged.state (.pending [])
#guard current.effects == #[.status .chatListCurrent, .release .background false]
#guard !current.state.held && current.state.timer == none

-- The cap's timer is then stale: nothing.
#guard (go current.state (.timerFired (t 0))).effects == #[]

-- The remaining resets settled: `idle`.
def idled := go current.state .idle
#guard idled.effects == #[.status .idle]

-- The cap's timer releases while the first page is not current; the phase stays; the release is marked capped.
def capped := go paged.state (.timerFired (t 0))
#guard capped.effects == #[.release .background true]
#guard capped.state.phase == .catchingUp && !capped.state.held
-- ... and the first page becoming current afterwards reports it, with nothing left to release.
#guard (go capped.state (.pending [])).effects == #[.status .chatListCurrent]

-- A chain started while held: still one hold, the cap's timer kept (10 s from the chain that began the hold).
def again := go paged.state .chainStarted
#guard again.effects == #[]
#guard again.state.timer == some (t 0) && !again.state.committed

-- A chain started while released or `idle`: held again, a new timer; `catchingUp` reported again.
#guard (go current.state .chainStarted).effects == #[.status .catchingUp, .hold .background, .startTimer (t 1) 10000]
#guard (go idled.state .chainStarted).effects == #[.status .catchingUp, .hold .background, .startTimer (t 1) 10000]
#guard (go capped.state .chainStarted).effects == #[.hold .background, .startTimer (t 1) 10000]

-- Not current before the first page is read, or with a chat-list hole above it (after a fresh login, a reset).
#guard (feed launched.state [.chainEnded]).effects == #[]
#guard (feed launched.state [.firstPage [] true [], .chainEnded]).effects == #[]
#guard (feed launched.state [.firstPage [] true [], .chainEnded, .firstPage [] false []]).effects ==
  #[.status .chatListCurrent, .release .background false]
-- A pending channel off the first page does not count; a new page is judged by its own channels' work.
#guard (feed launched.state [.firstPage [ch 1] false [ch 9], .chainEnded]).effects ==
  #[.status .chatListCurrent, .release .background false]
#guard (feed launched.state [.firstPage [] false [], .pending [ch 2], .firstPage [ch 2] false [ch 2], .chainEnded]).effects == #[]

-- `idle` before the first page is current (a hole above it): `idle` wins and releases.
#guard (feed launched.state [.firstPage [] true [], .chainEnded, .idle]).effects == #[.status .idle, .release .background false]

-- The extension's policy: inert.
def ext : State := initial { kind := .notificationExtension }
#guard (feed ext [.chainStarted, .firstPage [] false [], .chainEnded, .idle, .timerFired (t 0)]).effects == #[]

-- The channel machine's reads: work, and the start of a reset (not a poll's read).
open SyncCore.Channels in
def chans : Channels.State Nat :=
  { policy := {}, accountAsked := [], nextToken := 9,
    channels := [(ch 1, { running := some (.read (t 4) true) }), (ch 2, { running := some (.read (t 5) false) }),
                 (ch 3, { viewTimer := some (t 6) }), (ch 4, { wantPoll := true, excluded := true })] }
#guard pendingAmong chans [ch 1, ch 2, ch 3, ch 4, ch 5] == [ch 1, ch 2]
#guard startsReset chans (.readState (t 4) (ch 1)) == some (ch 1)
#guard startsReset chans (.readState (t 5) (ch 2)) == none
#guard holdsChannelEffect launched.state chans (.readState (t 4) (ch 1))
#guard !holdsChannelEffect { launched.state with firstPage := [ch 1] } chans (.readState (t 4) (ch 1))
#guard !holdsChannelEffect current.state chans (.readState (t 4) (ch 1))

-- The hold input: a held machine leaves a background want to the host and changes nothing; every other input steps
-- as before.
open SyncCore.ReadState in
def rs1 : ReadState.State := ((ReadState.initial.step (.changed { peer := 1, thread := none } 5) : ReadState.Stepped Nat)).state
#guard ((rs1.stepHeld true (.validate { peer := 2, thread := none } 3) : ReadState.Stepped Nat)) == ReadState.Stepped.none rs1
#guard ((rs1.stepHeld true (.changed { peer := 2, thread := none } 3) : ReadState.Stepped Nat)) ==
  rs1.step (.changed { peer := 2, thread := none } 3)
#guard ((rs1.stepHeld false (.validate { peer := 2, thread := none } 3) : ReadState.Stepped Nat)) ==
  rs1.step (.validate { peer := 2, thread := none } 3)
#guard readStateInputHeld (.validate { peer := 2, thread := none } 3 : ReadState.Input Nat)
#guard (Outbox.Tag.rule .peerStories).background && outboxInputHeld (.added ⟨⟨.peerStories, .peer 1⟩, 1, 1⟩ false : Outbox.Input Nat)
#guard !outboxInputHeld (.added ⟨⟨.consumeContents, .peer 1⟩, 1, 1⟩ false : Outbox.Input Nat)
-- The per-kind hold (launch sync time, Part 4c): a pull of an edit tag is held, an edit of it is not; every entry of a
-- background tag or an installed sticker tag is; a pinned chat's entry never is.
#guard outboxInputHeld (.added ⟨⟨.savedGifs, .global⟩, 1, 1⟩ true : Outbox.Input Nat)
#guard !outboxInputHeld (.added ⟨⟨.savedGifs, .global⟩, 1, 1⟩ false : Outbox.Input Nat)
#guard outboxInputHeld (.added ⟨⟨.installedStickers, .global⟩, 1, 1⟩ false : Outbox.Input Nat)
#guard outboxInputHeld (.added ⟨⟨.peerStories, .peer 1⟩, 1, 1⟩ false : Outbox.Input Nat)
#guard !outboxInputHeld (.added ⟨⟨.pinnedChats, .folder 0⟩, 1, 1⟩ false : Outbox.Input Nat)
#guard outboxEntryHeld .chatListFilters true && !outboxEntryHeld .chatListFilters false
#guard historyClass .preload == .background && historyClass .validation == .visible
#guard historyClass .view == .visible && historyClass .opener == .visible && historyClass .thread == .visible &&
  historyClass .sparse == .visible

end SyncCore.Tests.PriorityTests
