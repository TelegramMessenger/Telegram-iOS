import SyncCore.Types

/-!
The outbox's boundary (M6 plan decision 3, the M6b addendum's per-tag table): the operation logs' tags, each with its
rule as Lean data (`Tag.rule`: queue key, coalescing on add, a running entry cancelled when superseded, pre-send delay,
merge rule with the server, background), the entries the store holds (a slot, `Slot`: a tag and a key; and the range of
the operation log's indices a want carries), what goes out (`send`: the host reads the slot's stored entries in the
range and builds the request), what comes back, and the commit (`commit`: the host removes the entries the request
carried, writing a three-way merge's result first on success, and logging a definite answer). The core never sees an
entry's payload: an entry is its slot and its index in the log, which grows with every local change.
-/

namespace SyncCore.Outbox

/-- The operation logs the outbox runs (spec section 6.6; `OperationLogTags`). The last three are pulls. The read-alls'
logs (`SynchronizeMarkAllUnseen…`) are the counters machine's (`SyncCore.Counters`, unread counters plan 3), acknowledged
there. -/
inductive Tag where
  | pinnedChats
  | pinnedSavedChats
  | groupedPeers
  | installedStickers
  | installedMasks
  | installedEmoji
  | featuredSeen
  | savedStickers
  | savedGifs
  | recentStickers
  | consumeContents
  | drafts
  | cloudRemove
  | viewedStories
  | chatListFilters
  | appLog
  | peerStories
  | localization
  | emojiKeywords
  deriving DecidableEq, Repr, Inhabited

/-- What a tag queues its entries under. -/
inductive KeyKind where
  | global
  | peer
  /-- A peer and a thread (none: the chat itself). -/
  | thread
  | folder
  | language
  deriving DecidableEq, Repr, Inhabited

/-- How a new entry coalesces with the queued ones of its key. -/
inductive Coalescing where
  /-- The newer replaces the queued one (last writer). -/
  | replace
  /-- The newer replaces the queued one, which keeps the oldest base (a three-way merge's). -/
  | replaceKeepBase
  /-- The highest wins (a "read up to" mark). -/
  | keepHighest
  /-- The queued set takes the new members. -/
  | union
  /-- Each entry is its own, sent in order. -/
  | append
  /-- An entry already queued stands (a pull). -/
  | keepExisting
  /-- Each entry is its own, as `append`: a change and the `.sync` pull its adder writes after it (the saved and recent
  lists' adders drop only a leading `.sync`, so several can be stored). -/
  | onePendingSync
  deriving DecidableEq, Repr, Inhabited

/-- How the server's copy takes an entry. -/
inductive Merge where
  /-- Against a stored base: the server's copy, the base and the local one merged. -/
  | threeWay
  /-- The local copy takes the server's after a sync. -/
  | serverWins
  | lastWriter
  /-- The server records it; nothing comes back. -/
  | fireAndForget
  /-- The server applies it (the server is the source). -/
  | apply
  deriving DecidableEq, Repr, Inhabited

structure TagRule where
  key : KeyKind
  coalescing : Coalescing
  /-- A running entry is cancelled when a newer one supersedes it. -/
  cancelRunning : Bool
  /-- Milliseconds a new want waits before it may go out. -/
  delay : Nat
  merge : Merge
  /-- Runs only when nothing else is pending, outside `no_lost_change` (the pulls, the app log). -/
  background : Bool
  deriving DecidableEq, Repr, Inhabited

/-- The per-tag table (the M6b addendum, A1). -/
def Tag.rule : Tag → TagRule
  | .pinnedChats => { key := .folder, coalescing := .replaceKeepBase, cancelRunning := true, delay := 2000,
                      merge := .threeWay, background := false }
  -- Its merge is commented out today; kept as today: the host's success path writes nothing.
  | .pinnedSavedChats => { key := .global, coalescing := .replaceKeepBase, cancelRunning := true, delay := 2000,
                           merge := .threeWay, background := false }
  | .groupedPeers => { key := .global, coalescing := .append, cancelRunning := false, delay := 0,
                       merge := .lastWriter, background := false }
  -- A newer entry waits for the running sync: its calls may be out (an install the server applied whose answer was
  -- never handled left the base without it; the truth server's stickers, core 198 and 13; owner, 2026-11-04: "Don't
  -- cancel sent syncs (Recommended)"). The old path's loop is as it was.
  | .installedStickers | .installedMasks | .installedEmoji =>
    { key := .global, coalescing := .replaceKeepBase, cancelRunning := false, delay := 0, merge := .threeWay,
      background := false }
  | .featuredSeen => { key := .global, coalescing := .union, cancelRunning := true, delay := 0,
                       merge := .fireAndForget, background := false }
  | .savedStickers | .savedGifs | .recentStickers =>
    { key := .global, coalescing := .onePendingSync, cancelRunning := false, delay := 0, merge := .serverWins,
      background := false }
  | .consumeContents => { key := .peer, coalescing := .union, cancelRunning := false, delay := 0,
                          merge := .fireAndForget, background := false }
  | .drafts => { key := .thread, coalescing := .replace, cancelRunning := true, delay := 2000, merge := .lastWriter,
                 background := false }
  | .cloudRemove => { key := .peer, coalescing := .append, cancelRunning := false, delay := 0, merge := .apply,
                      background := false }
  | .viewedStories => { key := .peer, coalescing := .keepHighest, cancelRunning := true, delay := 0,
                        merge := .fireAndForget, background := false }
  | .chatListFilters => { key := .global, coalescing := .replaceKeepBase, cancelRunning := true, delay := 0,
                          merge := .threeWay, background := false }
  | .appLog => { key := .global, coalescing := .append, cancelRunning := false, delay := 30000,
                 merge := .fireAndForget, background := true }
  | .peerStories => { key := .peer, coalescing := .keepExisting, cancelRunning := false, delay := 0,
                      merge := .serverWins, background := true }
  | .localization => { key := .global, coalescing := .keepExisting, cancelRunning := false, delay := 0,
                       merge := .serverWins, background := true }
  | .emojiKeywords => { key := .language, coalescing := .keepExisting, cancelRunning := false, delay := 0,
                        merge := .serverWins, background := true }

/-- An entry's key, of its tag's kind. -/
inductive EntryKey where
  | global
  | peer (peer : Nat)
  | thread (peer : Nat) (thread : Option Nat)
  | folder (folder : Nat)
  | language (code : Nat)
  deriving DecidableEq, Repr, Inhabited

/-- One queue: a tag and a key. At most one entry of a slot runs at a time. -/
structure Slot where
  tag : Tag
  key : EntryKey
  deriving DecidableEq, Repr, Inhabited

/-- Stored entries of a slot, by the operation log's index: from `first` to `last` (a coalesced want carries every
stored entry of its slot between them; a stored entry is one with `first = last`). -/
structure Entry where
  slot : Slot
  first : Nat
  last : Nat
  deriving DecidableEq, Repr, Inhabited

/-- What a request came back with: the server took it (the content is the host's), or a failure. -/
inductive Answer (H : Type) where
  | ok (content : H)
  | failed (error : RequestError)
  deriving DecidableEq, Repr, Inhabited

/-- A commit: the host removes the stored entries the request carried.
- `applied`: the server took them; a three-way merge writes its result first.
- `rejected`: a definite answer (logged by the host with its reason): removed, nothing else written. -/
inductive Plan (H : Type) where
  | applied (entry : Entry) (content : H)
  | rejected (entry : Entry) (error : RequestError)
  deriving DecidableEq, Repr, Inhabited

inductive Input (H : Type) where
  /-- A stored entry (a local change, or a pull: `pull`, from its contents, which only the priority hold reads) the
  outbox does not hold yet. -/
  | added (entry : Entry) (pull : Bool)
  /-- The slot's entries are gone (its chat removed): forgotten, its request dropped. -/
  | removed (slot : Slot)
  | answered (token : Token) (answer : Answer H)
  | committed (token : Token)
  | timerFired (token : Token)
  deriving DecidableEq, Repr, Inhabited

inductive Effect (H : Type) where
  /-- The want's request: the slot's stored entries from `first` to `last`. -/
  | send (token : Token) (entry : Entry)
  /-- The commit of the request `request` sent (the host's record of what it carried names the entries). -/
  | commit (token : Token) (request : Token) (plan : Plan H)
  | startTimer (token : Token) (millis : Nat)
  /-- A superseded request, or one of a slot that is gone, is dropped (its answer is not fed). -/
  | cancel (token : Token)
  deriving DecidableEq, Repr, Inhabited

end SyncCore.Outbox
