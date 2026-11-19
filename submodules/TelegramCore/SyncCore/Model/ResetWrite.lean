import Model.ChatListWorld

/-!
The reset's write as a canonical text (M8a, `ResetWriteDifferentialTests`): the model's first-launch commit and account
reset commit, run by the world's own moves (`answerFirstPages`, the commit's perform and `commitFirstLaunch`;
`answerAccountReset` and `commitAccountReset`; the chat list's `afterMain`) over a server, printed one fact per line. The test reads the
host's write back from Postbox into the same lines (`ServerModelCanonical.store`) and compares them as sets: what the
model claims the reset writes is what the host writes.

The lines: `state` (the whole state; the account reset's form only `pts`), `message` (every stored message; the first
launch's form), for each chat the page lists `top` (its top id and the message stored there, `-` for none: a cleared
chat's history-clear top counts as absent) and `hole` (the ids from 1 to its top its holes cover), each channel state
(`channel`: the first launch's form with `invalidatedPts`, the account reset's the listed channels' pts only), the root
list's included chats (`included`) and holes (`listhole`). The archive is left out.
-/

namespace Model

open SyncCore

/-- A chat as the canonical text names it: `u<id>`, `g<id>` (a basic group), `c<id>`. -/
def _root_.SyncCore.PeerId.canonical : PeerId → String
  | .user id => s!"u{id.id}"
  | .chat id => s!"g{id.id}"
  | .channel id => s!"c{id.id}"

def canonicalNat? : Option Nat → String
  | some n => toString n
  | none => "-"

def StoredMessage.canonical (m : StoredMessage) : String := s!"{m.date} {canonicalNat? m.editDate}"

/-- The ids from 1 to `top` the holes keyed `key` cover: a hole is every id below its bound (every id without one), so
their union there is `1 … k`; `none` when it is empty. -/
def holeReach {α : Type} [BEq α] (holes : List (α × Option Nat)) (key : α) (top : Nat) : String :=
  let k := holes.foldl (fun acc h =>
    if h.1 == key then max acc (match h.2 with
      | some bound => min (bound - 1) top
      | none => top)
    else acc) 0
  if k == 0 then "none" else s!"1-{k}"

/-- A listed chat's `top` and `hole` lines; a chat without a top has none (the page lists only chats with one). -/
def Store.topLines (store : Store) (t : ResetTop) : List String :=
  match t.top with
  | some top =>
    let name := t.peer.canonical
    let stored := match store.messages.find? (fun m => m.1 == top && m.2.peer == t.peer) with
      | some m => m.2.canonical
      | none => "-"
    [s!"top {name} {top} {stored}", s!"hole {name} {holeReach store.holes t.peer top}"]
  | none => []

def ChannelStore.topLines (cs : ChannelStore) (ch : Nat) (top : Option Nat) : List String :=
  match top with
  | some top =>
    let name := s!"c{ch}"
    let stored := match cs.message ch top with
      | some m => m.canonical
      | none => "-"
    [s!"top {name} {top} {stored}", s!"hole {name} {holeReach cs.holes ch top}"]
  | none => []

/-- The peer a chat-list key names (`Peer.orderKey`), among the shape's chats. -/
def Server.peerOfKey (server : Server) (key : Nat) : String :=
  match server.shape.chats.find? (·.orderKey == key) with
  | some p => p.toPeerId.canonical
  | none => s!"?{key}"

/-- The server's root list as the chat-list world holds it: every chat with a top outside the archive, keyed by its
top's date and id and its `orderKey`. -/
def Server.clDialogs (server : Server) : List ClDialog :=
  (server.ranked.filter fun r => !server.archived.contains r.chat).map fun r =>
    { peer := r.chat.orderKey, key := { timestamp := r.key.date, messageId := r.key.id, peer := r.key.peer } }

/-- The chat-list world of the server's root list before the reset: its dialogs and its pinned chats with a top. -/
def resetChatList (w : World) : ChatListWorld :=
  { dialogs := w.server.clDialogs, nextDate := 0, pinned := w.pinnedPeers.map Peer.orderKey }

/-- The lists' lines beside the root's: the root's pins in order, the archive page's chats, and the archive's hole at
its top, which the reset always writes (`ResetState.swift`). -/
def listLines (w : World) : List String :=
  s!"pinned {" ".intercalate (w.pinnedPeers.map (·.toPeerId.canonical))}" ::
  "archivehole top" :: w.archivePeers.map fun p => s!"archived {p.toPeerId.canonical}"

def ChatListStore.canonical (s : ChatListStore) (server : Server) : List String :=
  s.included.map (fun p => s!"included {server.peerOfKey p}") ++
  s.holes.map fun h =>
    if h == ChatList.topIndex then "listhole top"
    else s!"listhole {server.peerOfKey h.peer} {h.messageId} {h.timestamp}"

/-- The world the reset runs in: the server, a page of `page` chats, `store`. -/
def resetWorld (server : Server) (page : Nat) (store : Store) : World :=
  { (default : World) with server := server, resetPage := page, store := store }

/-- The listed chats' and channels' `top` and `hole` lines and the root list's, from the world after the commit and its
answer's tops. -/
def resetLines (w : World) (tops : List ResetTop) (dialogs : List (Nat × Nat × ResetTop)) (cl : ChatListWorld) :
    List String :=
  (tops.filter (·.listed)).flatMap (w.store.topLines ·) ++
  (dialogs.filter (·.2.2.listed)).flatMap (fun d => w.store.channels.topLines d.1 d.2.2.top) ++
  cl.store.canonical w.server ++ listLines w

/-- The first launch's write (`commitFirstLaunch`) over a fresh store, with the batch's state the server's (M8b): its
pages computed (`answerFirstPages`), the core's commit performed with them, then the write: the whole state, every
stored message, the listed chats' tops and holes, every channel state, the root list. -/
def firstLaunchWrite (server : Server) (page : Nat) : String :=
  let state : AccountState := { pts := server.pts, qts := server.qts, date := server.date, seq := server.seq }
  let batch : Token := ⟨0⟩
  let token : Token := ⟨1⟩
  let start := { resetWorld server page { state := none, messages := [] } with firstLaunches := [(batch, state)] }
  match start.next (.answerFirstPages 0) with
  | none => "no answer"
  | some held =>
    let answered := held.performEffect (.firstLaunchCommit token batch state)
    let tops := ((answered.firstLaunchAnswers.head?).map (·.2.2)).getD []
    let dialogs := ((answered.chan.resetDialogs.head?).map (·.2)).getD []
    match answered.next (.commitFirstLaunch 0) with
    | none => "no commit"
    | some w =>
      let cl := (resetChatList answered).afterMain answered (.commitFirstLaunch 0)
      let stateLine := match w.store.state with
        | some s => s!"state {s.pts} {s.qts} {s.date} {s.seq}"
        | none => "state -"
      let messages := w.store.messages.map (fun m => s!"message {m.2.peer.canonical} {m.1} {m.2.canonical}") ++
        w.store.channels.messages.map (fun m => s!"message c{m.1.1} {m.1.2} {m.2.canonical}")
      let channels := w.store.channels.states.map fun s =>
        s!"channel c{s.1} {s.2.pts} {canonicalNat? s.2.invalidated}"
      "\n".intercalate (stateLine :: messages ++ channels ++ resetLines w tops dialogs cl)

/-- The account reset's write (`commitAccountReset`) with reply pts `pts`, restricted to what it writes whatever the
store held: the stored pts, the listed chats' and channels' tops and holes, the listed channels' pts, the root list. It
runs over a store with a state and nothing else, so a listed channel takes the write of one without a state (its top, a
hole below it, the dialog's pts), which is what the host's write leaves of it whatever it held. -/
def accountResetWrite (server : Server) (page : Nat) (pts : Nat) : String :=
  let token : Token := ⟨0⟩
  let store : Store := { state := some { pts := 0, qts := 0, date := 0, seq := 0 }, messages := [] }
  let start := { resetWorld server page store with accountResets := [(token, pts)] }
  match start.next (.answerAccountReset 0) with
  | none => "no answer"
  | some answered =>
    let tops := ((answered.accountResetAnswers.head?).map (·.2.2)).getD []
    let dialogs := ((answered.chan.resetDialogs.head?).map (·.2)).getD []
    match answered.next (.commitAccountReset 0) with
    | none => "no commit"
    | some w =>
      let cl := (resetChatList answered).afterMain answered (.commitAccountReset 0)
      let channels := (dialogs.filter (·.2.2.listed)).filterMap fun d =>
        (w.store.channels.state d.1).map fun s => s!"channel c{d.1} {s.pts}"
      "\n".intercalate (s!"pts {w.store.pts}" :: channels ++ resetLines w tops dialogs cl)

end Model
