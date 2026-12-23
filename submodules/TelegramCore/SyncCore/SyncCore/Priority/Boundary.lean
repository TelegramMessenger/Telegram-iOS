import SyncCore.Types
import SyncCore.History.Boundary
import SyncCore.ReadState.Boundary
import SyncCore.Outbox.Boundary

/-!
The priority machine's boundary (M7 plan decisions 2, 4-7, with the owner's ruling on decision 3): the classes of work
(spec 6.7), the three-valued status, and the inputs and effects of `SyncCore.Priority.State.step`.

A catch-up is a chain the existing triggers start: launch, `updatesTooLong`, a gap, a new session (every poll the
account machine starts). From its start the machine holds the `background` class until the first chat-list page is
current (`chatListCurrent`) or the cap's timer fires, whichever is first; nothing polls because the app came to the
foreground. The machine reads no other machine's state: the host tells it a chain's start and commit, the account's
`idle`, the first page it read from the store and which of the first page's channels still have work.

What each domain's wants are (`Class`): only `background` is ever held, and a held want is kept, never dropped: the
host keeps it and gives it to its machine at the release (`SyncCore.Priority`'s module docs in `Step.lean`).
-/

namespace SyncCore.Priority

/-- Spec 6.7's classes for the wants that exist today (decision 6). -/
inductive Class where
  /-- The account chain and the account reset; resets and polls of the first page's channels. -/
  | catchUp
  /-- Chat-list holes; history fills a view, the opener, a shared-media list or a thread asks, and an open chat's
  revalidation; view polls; topic lists. -/
  | visible
  /-- Every outbox tag that carries a user's change; read-state pushes. -/
  | outbox
  /-- Reference follow-ups (M7b; none in M7a). -/
  | refs
  /-- History preload; resets of channels off the first page; the outbox's background tags (pulls, the app log);
  read-state validations. -/
  | background
  deriving DecidableEq, Repr, Inhabited

/-- What replaces `isUpdating` for the user (decision 4): `catchingUp` while a chain runs or the first page is not
current, `chatListCurrent` once the chain has committed and the first page is current (other resets may still run),
`idle` at today's point (every reset committed). -/
inductive Status where
  | catchingUp
  | chatListCurrent
  | idle
  deriving DecidableEq, Repr, Inhabited

inductive PolicyKind where
  | mainApp
  /-- Inert (decision 10): the extension holds nothing and reports nothing. -/
  | notificationExtension
  deriving DecidableEq, Repr, Inhabited

structure Policy where
  kind : PolicyKind := .mainApp
  /-- The cap (decision 7): a hold ends this long after the chain that started it began. -/
  capMillis : Nat := 10000
  deriving DecidableEq, Repr, Inhabited

inductive Input where
  /-- A catch-up chain began (the account machine started a poll). -/
  | chainStarted
  /-- The chain committed (the account machine's chain end). -/
  | chainEnded
  /-- The account machine went idle (every channel reset committed). -/
  | idle
  /-- The first page as the host read it from the store (the root list's top 20): its channels, whether a chat-list
  hole lies above its 20th entry, and which of its channels have work now (read with it, so that a new page is never
  judged by the old page's channels). -/
  | firstPage (channels : List ChannelId) (holeAbove : Bool) (pending : List ChannelId)
  /-- The first page's channels that still have work (a reset owed or running, a poll wanted or running, held pushes),
  as the host read them from the channel machine. -/
  | pending (channels : List ChannelId)
  | timerFired (token : Token)
  deriving DecidableEq, Repr, Inhabited

inductive Effect where
  /-- Hold the class: its machines' new wants of it are kept by the host and not given to them. -/
  | hold (cls : Class)
  /-- Release the class: the host gives the kept wants to their machines. `capped` when the cap's timer released it. -/
  | release (cls : Class) (capped : Bool)
  | status (status : Status)
  | startTimer (token : Token) (millis : Nat)
  deriving DecidableEq, Repr, Inhabited

/-! ### What each domain's wants are -/

/-- Revalidation (`validation`) is an open chat's: its batches come only from a channel view that is open
(`HistoryViewStateValidationContexts`), so it is `visible` (the owner, 2026-11-02: "Open chat is visible
(Recommended)"); a revalidation without an open view would be background, and none exists. -/
def historyClass : History.Source → Class
  | .opener | .view | .sparse | .thread | .validation => .visible
  | .preload => .background

/-- A read-state want: a push carries the user's read (`outbox`), a validation is background. -/
def readStateClass (push : Bool) : Class := if push then .outbox else .background

def outboxClass (tag : Outbox.Tag) : Class := if tag.rule.background then .background else .outbox

/-- A tag whose every entry the hold keeps (launch sync time, Part 4c): the background tags, and the installed sticker
tags, whose stored entry does not say whether it is a pull (a pull folds into a pending edit's entry) and whose runner
waits out the catch-up anyway (it merges against a settled base). -/
def outboxTagHeldWhole (tag : Outbox.Tag) : Bool :=
  tag.rule.background || match tag with
    | .installedStickers | .installedMasks | .installedEmoji => true
    | _ => false

/-- The hold's one rule for an outbox entry (Part 4c): a pull, or any entry of a tag held whole; an edit of any other
tag never. The host holds by this (`syncCoreOutboxEntryHeld`), the hold input's `outboxInputHeld` too. -/
def outboxEntryHeld (tag : Outbox.Tag) (pull : Bool) : Bool := pull || outboxTagHeldWhole tag

/-- A channel's reset: `catchUp` on the first page, `background` off it. -/
def channelResetClass (firstPage : List ChannelId) (channel : ChannelId) : Class :=
  if firstPage.contains channel then .catchUp else .background

end SyncCore.Priority
