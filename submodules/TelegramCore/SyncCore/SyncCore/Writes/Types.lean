import SyncCore.Index.Types

/-!
The history writes' vocabulary (phase C4b of the proved store, `docs/superpowers/specs/2026-12-03-proved-store-design.md`,
L2): a write TelegramCore makes to a chat's history (a dialog's top, a fill's commit) is a linked decision over a bounded
view read once at its start, returning the index moves Postbox makes (`L1Call`), each one C4a's named move, which C4a's
L1 decision turns into the index's writes. So Postbox's tables are written by one proved layer, and the refinement of a
write (`Proofs/Writes/`) composes with C4a's: `L1Call.apply` (`Model/WriteModel.lean`) is the model write each C4a
refinement equals.
-/

namespace SyncCore.Writes

open SyncCore.Index (Space)

/-- One of C4a's named index moves, as TelegramCore asks Postbox for it. -/
inductive L1Call where
  /-- `addMessages(…, .UpperHistoryBlock)` of the batch's messages (C4a's `decideUpper`). -/
  | storeUpper (ids : List Nat)
  /-- `addHole` of `[lo, hi]` in one space (C4a's `decideAddHole`). -/
  | addHole (sp : Space) (lo hi : Nat)
  /-- `addHoleInEverySpace` of `[lo, hi]` (C4a's `decideAddHoleEverywhere`); the applier writes nothing for an empty
  range, as Postbox's fan-outs write nothing for one. -/
  | addHoleEverywhere (lo hi : Nat)
  /-- `setMessageHistoryAnchor` (C4a's `decideAnchor`: the write, then the derived anchor's raise). -/
  | setAnchor (a : Nat)
  /-- `addMessages(…, .Fill(space, range: closed))` of a fill's page (C4a's `decideFill`, after the derived anchor's raise). -/
  | storeFill (sp : Space) (page : List Nat) (closed : Nat × Nat)
  /-- The messages a fill's confirmation found gone, deleted (`applyStoredMessageConfirmation`; rows only, no index
  rule). -/
  | deleteIds (ids : List Nat)
  /-- A stale page's ids left unverified: the channel's `invalidatedPts` already covers them (the host writes nothing). -/
  | markUnverified (ids : List Nat)
  /-- `closeHistoryRange` of `[lo, hi]` in one space (C4a's `decideCloseRange`; the main history's raises the anchor
  after it). -/
  | closeRange (sp : Space) (lo hi : Nat)
  /-- A channel thread's fill mark raised to `top` over what its close took (C4a's `decideMark`; the thread in the
  model's numbering). -/
  | raiseMark (thread : Nat) (closed : List (Nat × Nat)) (top : Nat)
  /-- `addMessages(…, .Random)` of the batch's messages (C4a's `decideRandom`): an account reset's tops past its answer. -/
  | storeRandom (ids : List Nat)
  /-- Stored messages deleted as received deletions (`deleteStoredMessagesAsReceivedDeletion`; rows only, no index
  rule): an account reset's ghost tail. -/
  | deleteAsReceived (ids : List Nat)
  /-- The anchor written as none (`setHistoryAnchor(…, .none)`: the anchor table alone, no index decision; the raise after
  it has nothing to raise): an account reset's confirming chat (R4). -/
  | dropAnchor
  /-- What the chat stores left unverified by a channel's `invalidatedPts`, which the reset's pts loop writes with the
  channel's state (the index writes nothing). -/
  | markUnverifiedAll
  deriving DecidableEq, Repr, Inhabited

/-- A step of a history write: an index move, or one that reads the store where the host reads it today and expands into
index moves there (`Writes/Fill.lean`: a fill's close, which keeps the holes below a newer id stored meanwhile; the
fill-to-top raise over the main history's holes). -/
inductive WriteStep where
  | call (c : L1Call)
  /-- A fill of `sp` closing `closed`: the close but for I-2's kept window (`n₀` the newest id proven at the send,
  `answer` the answer's ids), and a channel thread's mark. -/
  | closeFill (sp : Space) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) (channel : Bool)
  /-- A channel's main fill to the top: every main hole between the anchor and `n` into every space, then the anchor
  raised to `n` (`raiseHistoryAnchorOverMainHoles`). -/
  | raiseOverMainHoles (n : Nat)
  deriving DecidableEq, Repr, Inhabited

end SyncCore.Writes
