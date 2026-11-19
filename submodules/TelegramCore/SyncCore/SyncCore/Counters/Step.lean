import SyncCore.Counters.Boundary
import SyncCore.ReadState.Step

/-!
The unread counters' machine (unread counters plan 3, D7–D9). What it wants: a confirmation per key on screen, a fill
per key a jump asked, a read-all per key the store holds. At most `limit` requests at once: fills first (a person waits
on the jump), then read-alls, then confirmations, a forum's topic keys before chat keys, a confirmation batching every
ready key of one forum's topics or of at most `chatBatch` chats. Keys coming on screen are asked together once none has
come for `quietMillis`, at most `capMillis` after the first; a key that passed through the screen before is not asked.
A shown key that is or becomes unconfirmed (the host's `stats`) is asked again after its re-ask step's delay (1, 2, 4,
8, 16, then 30 s), the step back at 0 once it stayed confirmed `settleMillis`; reported while its confirmation runs, it
is asked again when that confirmation ends. A transient failure puts the wants back,
backs them off with the account's curve and frees the slot; a definite one commits `rejected`, ending a confirmation's
keys until they leave the screen. A committed confirmation's keys to ask again (raced, or left unconfirmed by a pending local read) go through the
re-ask path; a raced fill and a
read-all with more to read are wanted again at once. A timer whose slot moved on is stale and changes nothing. The state
holds no host content (an answer's content goes straight into its plan), so it is not generic.
-/

namespace SyncCore.Counters

variable {H : Type}

/-- At most this many requests at once. -/
def limit : Nat := 3

/-- At most this many peers in one confirmation of chat keys (`getPeerDialogs`). -/
def chatBatch : Nat := 100

def quietMillis : Nat := 300

def capMillis : Nat := 1000

def reAskMillis : List Nat := [1000, 2000, 4000, 8000, 16000, 30000]

def settleMillis : Nat := 30000

inductive Want where
  | confirm (key : Key)
  | fill (key : Key) (lo hi : Nat)
  | readAll (key : Key) (version : Nat)
  deriving DecidableEq, Repr, Inhabited

/-- What a want occupies: one confirmation, one fill and one read-all per key at a time. -/
inductive Slot where
  | confirm (key : Key)
  | fill (key : Key)
  | readAll (key : Key)
  deriving DecidableEq, Repr, Inhabited

def Want.slot : Want → Slot
  | .confirm k => .confirm k
  | .fill k _ _ => .fill k
  | .readAll k _ => .readAll k

def Want.isFill : Want → Bool
  | .fill .. => true
  | _ => false

def Want.isReadAll : Want → Bool
  | .readAll .. => true
  | _ => false

def Want.isTopicConfirm : Want → Bool
  | .confirm k => k.thread.isSome
  | _ => false

def Want.isChatConfirm : Want → Bool
  | .confirm k => k.thread.isNone
  | _ => false

def Request.wants : Request → List Want
  | .confirm keys => keys.map .confirm
  | .fill k lo hi => [.fill k lo hi]
  | .readAll k v => [.readAll k v]

def Request.slots (r : Request) : List Slot := r.wants.map Want.slot

def Request.plan (r : Request) (content : H) : Plan H :=
  match r with
  | .confirm keys => .confirmed keys content
  | .fill k lo hi => .filled k lo hi content
  | .readAll k v => .read k v content

inductive Stage where
  | request
  | committing
  deriving DecidableEq, Repr, Inhabited

/-- A running request: its token (its send's, then its commit's), what it asks, its failures so far. -/
structure Op where
  token : Token
  request : Request
  failures : Nat
  stage : Stage
  deriving DecidableEq, Repr, Inhabited

/-- A slot whose request failed: its failures so far, and the backoff's timer while it runs (none: ready again). -/
structure Waiting where
  slot : Slot
  timer : Option Token
  failures : Nat
  deriving DecidableEq, Repr, Inhabited

structure State where
  /-- The keys on screen. -/
  visible : List Key
  /-- Shown keys waiting for the arrival timers. -/
  arriving : List Key
  /-- Shown keys asked since they came on screen. -/
  asked : List Key
  /-- Shown keys a definite answer ended, until they leave the screen. -/
  ended : List Key
  /-- Shown keys reported unconfirmed while their confirmation ran: asked again when it ends (the host's report can
  land between the confirmation's write and its end). -/
  unsettled : List Key
  wanted : List Want
  running : List Op
  waiting : List Waiting
  /-- Each shown key's next re-ask step. -/
  reAsk : List (Key × Nat)
  reAskTimers : List (Key × Token)
  settleTimers : List (Key × Token)
  quietTimer : Option Token
  capTimer : Option Token
  nextToken : Nat
  deriving DecidableEq, Repr, Inhabited

structure Stepped (H : Type) where
  state : State
  effects : Array (Effect H)
  deriving DecidableEq, Repr, Inhabited

def initial : State :=
  { visible := [], arriving := [], asked := [], ended := [], unsettled := [], wanted := [], running := [], waiting := [],
    reAsk := [],
    reAskTimers := [], settleTimers := [], quietTimer := none, capTimer := none, nextToken := 0 }

def State.token (s : State) : Token := ⟨s.nextToken⟩

def Stepped.none (s : State) : Stepped H := { state := s, effects := #[] }

def Stepped.andThen (stepped : Stepped H) (next : State → Stepped H) : Stepped H :=
  let after := next stepped.state
  { state := after.state, effects := stepped.effects ++ after.effects }

def State.busy (s : State) (slot : Slot) : Bool := s.running.any fun o => o.request.slots.contains slot

def State.backingOff (s : State) (slot : Slot) : Bool := s.waiting.any fun w => w.slot == slot && w.timer.isSome

def State.ready (s : State) (w : Want) : Bool := !s.backingOff w.slot && !s.busy w.slot

def State.failuresOf (s : State) (slot : Slot) : Nat :=
  ((s.waiting.find? (·.slot == slot)).map (·.failures)).getD 0

def State.failuresFor (s : State) (r : Request) : Nat := (r.slots.map s.failuresOf).foldl max 0

/-- The keys of the first `n` distinct peers, in order. -/
def takePeers (n : Nat) (keys : List Key) : List Key :=
  let peers := ((keys.map (·.peer)).eraseDups).take n
  keys.filter fun k => peers.contains k.peer

/-- The ready confirmations batched with `k`'s: its forum's topic keys, or the chat keys of at most `chatBatch`
peers. -/
def State.batch (s : State) (k : Key) : List Key :=
  let ready := s.wanted.filterMap fun w =>
    match w with
    | .confirm c => if s.ready w then some c else none
    | _ => none
  match k.thread with
  | some _ => ready.filter fun c => c.peer == k.peer && c.thread.isSome
  | none => takePeers chatBatch (ready.filter (·.thread.isNone))

def State.confirmRequest (s : State) (p : Want → Bool) : Option Request :=
  match s.wanted.find? fun w => p w && s.ready w with
  | some (.confirm k) => some (.confirm (s.batch k))
  | _ => none

/-- The request to start next: a ready fill, a ready read-all, a forum's topics, chats. -/
def State.nextRequest (s : State) : Option Request :=
  match s.wanted.find? fun w => w.isFill && s.ready w with
  | some (.fill k lo hi) => some (.fill k lo hi)
  | _ =>
    match s.wanted.find? fun w => w.isReadAll && s.ready w with
    | some (.readAll k v) => some (.readAll k v)
    | _ =>
      match s.confirmRequest Want.isTopicConfirm with
      | some r => some r
      | none => s.confirmRequest Want.isChatConfirm

/-- The state after `startOne` started `r`: its wants leave `wanted` for a running request. -/
def State.started (s : State) (r : Request) : State :=
  { s with nextToken := s.nextToken + 1, wanted := s.wanted.filter (fun w => !r.wants.contains w),
           running := s.running ++ [{ token := s.token, request := r, failures := s.failuresFor r, stage := .request }] }

def State.startOne (s : State) : Option (Stepped H) :=
  if s.running.length < limit then
    match s.nextRequest with
    | some r => some { state := s.started r, effects := #[.send s.token r] }
    | none => none
  else none

/-- Fill the free slots (each start takes at least one want out of `wanted`, so `fuel` is their count). -/
def State.startAll (s : State) : Nat → Stepped H
  | 0 => Stepped.none s
  | fuel + 1 =>
    match s.startOne with
    | some started => started.andThen (·.startAll fuel)
    | none => Stepped.none s

def State.start (s : State) : Stepped H := s.startAll s.wanted.length

def State.drop (s : State) (t : Token) : State := { s with running := s.running.filter (·.token != t) }

/-- `o` moves on to its commit under a fresh token. -/
def State.advance (s : State) (o : Op) : State :=
  { s with nextToken := s.nextToken + 1,
           running := s.running.map fun g => if g.token == o.token then { g with token := s.token, stage := .committing }
             else g }

/-- A want still worth having: a confirmation only of a key on screen. -/
def State.keeps (s : State) : Want → Bool
  | .confirm k => s.visible.contains k
  | _ => true

/-- `w` back among the wants, unless its slot already wants something (a newer read-all wins). -/
def State.putBack (s : State) (w : Want) : State :=
  if s.keeps w && !s.wanted.any (·.slot == w.slot) then { s with wanted := s.wanted ++ [w] } else s

def State.putBackAll (s : State) (ws : List Want) : State := ws.foldl State.putBack s

/-- A confirmation wanted for `k`, once. -/
def State.wantConfirm (s : State) (k : Key) : State :=
  if s.wanted.contains (.confirm k) then s else { s with wanted := s.wanted ++ [.confirm k] }

/-- Keys coming on screen: they wait for the arrival timers, the quiet one restarted by every arrival, the cap started
by the first. -/
def State.arrive (s : State) (coming : List Key) : Stepped H :=
  match s.capTimer with
  | none =>
    { state := { s with arriving := s.arriving ++ coming, quietTimer := some s.token,
                        capTimer := some ⟨s.nextToken + 1⟩, nextToken := s.nextToken + 2 },
      effects := #[.startTimer s.token quietMillis, .startTimer ⟨s.nextToken + 1⟩ capMillis] }
  | some _ =>
    { state := { s with arriving := s.arriving ++ coming, quietTimer := some s.token, nextToken := s.nextToken + 1 },
      effects := #[.startTimer s.token quietMillis] }

/-- What a key leaving the screen leaves behind: nothing but a running request, whose commit still writes. -/
def State.shown (s : State) (keys : List Key) : State :=
  let left : State :=
    { s with visible := keys, arriving := s.arriving.filter keys.contains, asked := s.asked.filter keys.contains,
             ended := s.ended.filter keys.contains, unsettled := s.unsettled.filter keys.contains,
             reAsk := s.reAsk.filter (fun e => keys.contains e.1),
             reAskTimers := s.reAskTimers.filter (fun e => keys.contains e.1),
             settleTimers := s.settleTimers.filter (fun e => keys.contains e.1),
             wanted := s.wanted.filter fun w => match w with
               | .confirm k => keys.contains k
               | _ => true,
             waiting := s.waiting.filter fun w => match w.slot with
               | .confirm k => keys.contains k
               | _ => true }
  if left.arriving.isEmpty then { left with quietTimer := none, capTimer := none } else left

def State.onVisible (s : State) (keys : List Key) : Stepped H :=
  let s := s.shown keys
  let coming := (keys.filter fun k => !s.asked.contains k && !s.arriving.contains k).eraseDups
  if coming.isEmpty then Stepped.none s else s.arrive coming

/-- The arrival timers fired: every arriving key still shown is wanted. -/
def State.onArrival (s : State) : Stepped H :=
  let coming := s.arriving.filter s.visible.contains
  (coming.foldl State.wantConfirm
    { s with arriving := [], quietTimer := none, capTimer := none, asked := s.asked ++ coming }).start

/-- A shown key that is unconfirmed: asked again after its step's delay, unless something already asks it. -/
def State.reAskLater (s : State) (k : Key) : Stepped H :=
  if s.visible.contains k && !s.ended.contains k && s.busy (.confirm k) && !s.unsettled.contains k then
    Stepped.none { s with unsettled := s.unsettled ++ [k] }
  else if !s.visible.contains k || s.ended.contains k || s.arriving.contains k || s.wanted.contains (.confirm k) ||
      s.busy (.confirm k) || s.backingOff (.confirm k) || s.reAskTimers.any (·.1 == k) then Stepped.none s
  else
    let step := ((s.reAsk.find? (·.1 == k)).map (·.2)).getD 0
    { state := { s with nextToken := s.nextToken + 1, reAskTimers := s.reAskTimers ++ [(k, s.token)],
                        reAsk := (k, min (step + 1) (reAskMillis.length - 1)) :: s.reAsk.filter (·.1 != k),
                        settleTimers := s.settleTimers.filter (·.1 != k) },
      effects := #[.startTimer s.token (reAskMillis.getD step 30000)] }

/-- A shown key confirmed with a re-ask step to forget: the settle timer starts. -/
def State.settleLater (s : State) (k : Key) : Stepped H :=
  if s.visible.contains k && s.reAsk.any (·.1 == k) && !s.settleTimers.any (·.1 == k) then
    { state := { s with nextToken := s.nextToken + 1, settleTimers := s.settleTimers ++ [(k, s.token)] },
      effects := #[.startTimer s.token settleMillis] }
  else Stepped.none s

def State.onStats (s : State) (k : Key) (confirmed : Bool) : Stepped H :=
  if confirmed then ({ s with unsettled := s.unsettled.erase k } : State).settleLater k else s.reAskLater k

/-- A jump: one fill per key. -/
def State.onJump (s : State) (k : Key) (lo hi : Nat) : Stepped H :=
  if s.busy (.fill k) || s.wanted.any (·.slot == .fill k) then Stepped.none s
  else ({ s with wanted := s.wanted ++ [.fill k lo hi] } : State).start

/-- A stored read-all: wanted at its version (replacing an older want); one running at that version is enough. -/
def State.onReadAll (s : State) (k : Key) (v : Nat) : Stepped H :=
  if s.running.any (·.request == .readAll k v) || s.wanted.contains (.readAll k v) then Stepped.none s
  else ({ s with wanted := s.wanted.filter (·.slot != .readAll k) ++ [.readAll k v] } : State).start

def State.commit (s : State) (o : Op) (plan : Plan H) : Stepped H :=
  { state := s.advance o, effects := #[.commit s.token plan] }

/-- The request failed (not definitely): its wants go back, wait `retryDelay`, and its slot goes to the next want. -/
def State.backOff (s : State) (o : Op) (failures : Nat) : Stepped H :=
  let s := s.drop o.token
  let waiting := (o.request.slots.map fun slot => ({ slot, timer := some s.token, failures } : Waiting)) ++
    s.waiting.filter (fun w => !o.request.slots.contains w.slot)
  let backed : Stepped H :=
    { state := ({ s with nextToken := s.nextToken + 1, waiting } : State).putBackAll o.request.wants,
      effects := #[.startTimer s.token (Account.retryDelay failures)] }
  backed.andThen State.start

/-- A confirmation's keys a definite answer ended, while they are shown. -/
def State.endKeys (s : State) (keys : List Key) : State :=
  { s with ended := s.ended ++ keys.filter fun k => s.visible.contains k && !s.ended.contains k }

def State.onAnswer (s : State) (o : Op) : Answer H → Stepped H
  | .answered content => s.commit o (o.request.plan content)
  | .failed error =>
    if error.isDefinite then
      match o.request with
      | .confirm keys => (s.endKeys keys).commit o (.rejected o.request error)
      | _ => s.commit o (.rejected o.request error)
    else s.backOff o (o.failures + 1)

/-- Raced keys go through the re-ask path, one after another. -/
def State.reAskAll (s : State) (keys : List Key) : Stepped H :=
  keys.foldl (fun st k => st.andThen (·.reAskLater k)) (Stepped.none s)

/-- A commit ended: the request is done (its failures forgotten); a confirmation's ended keys end, the ones to ask again
are asked again later; a raced fill and a read-all with more to read are wanted again at once. -/
def State.onCommitted (s : State) (o : Op) (result : CommitResult) : Stepped H :=
  let s : State := { s.drop o.token with waiting := s.waiting.filter (fun w => !o.request.slots.contains w.slot) }
  match o.request, result with
  | .readAll k v, .more => (s.putBack (.readAll k v)).start
  | .fill k lo hi, .done again _ => (if again.contains k then s.putBack (.fill k lo hi) else s).start
  | .confirm keys, .done again ended =>
    let unsettled := s.unsettled.filter keys.contains
    (({ s with unsettled := s.unsettled.filter (!keys.contains ·) } : State).endKeys ended |>.reAskAll
      (again ++ unsettled)).andThen State.start
  | _, _ => s.start

/-- A timer fired: the arrival timers ask the arriving keys; a re-ask timer wants its key's confirmation; a settle
timer forgets its key's re-ask step; a backoff timer readies its slots. A timer whose slot moved on changes nothing. -/
def State.onTimerFired (s : State) (t : Token) : Stepped H :=
  if s.quietTimer == some t || s.capTimer == some t then s.onArrival
  else
    match s.reAskTimers.find? (·.2 == t) with
    | some e => (({ s with reAskTimers := s.reAskTimers.filter (·.2 != t) } : State).wantConfirm e.1).start
    | none =>
      match s.settleTimers.find? (·.2 == t) with
      | some e =>
        Stepped.none { s with settleTimers := s.settleTimers.filter (·.2 != t), reAsk := s.reAsk.filter (·.1 != e.1) }
      | none =>
        if s.waiting.any (·.timer == some t) then
          ({ s with waiting := s.waiting.map fun w => if w.timer == some t then { w with timer := none } else w } :
            State).start
        else Stepped.none s

def State.step (s : State) : Input H → Stepped H
  | .visible keys => s.onVisible keys
  | .stats k confirmed => s.onStats k confirmed
  | .jump k lo hi => s.onJump k lo hi
  | .readAll k v => s.onReadAll k v
  | .answered t answer =>
    match s.running.find? (·.token == t) with
    | some o => match o.stage with
      | .request => s.onAnswer o answer
      | .committing => Stepped.none s
    | none => Stepped.none s
  | .committed t result =>
    match s.running.find? (·.token == t) with
    | some o => match o.stage with
      | .committing => s.onCommitted o result
      | .request => Stepped.none s
    | none => Stepped.none s
  | .timerFired t => s.onTimerFired t

end SyncCore.Counters
