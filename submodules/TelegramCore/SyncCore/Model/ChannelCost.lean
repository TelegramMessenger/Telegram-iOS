import Model.World

/-! The channel measure (M3 Task 4, `docs/superpowers/plans/2026-10-29-lean-sync-core-m3/task4-design.md`): what the
channel machine and its items can still cost the quiescent steps of a world. Every channel quiescent step lowers it;
an account step raises it by at most `World.delta`, which reads the server's channels' pts only
(`Proofs/World/ChannelDecrease.lean`, `ChannelDelta.lean`). It is computable, so `World.bound` can count it.

The costs are the core's (`runC`, `flagC`, `behC`, `effC`, `inC`) over one channel's environment (`Env`: the server's
pts, the stored state, membership) and what is on its way for a token (`Facts`), so that the core's lemmas need no
world; the world reads them through `World.env` and `World.facts`. -/

namespace Model


open SyncCore

def Tc : Nat := 12
def Qc : Nat := 12
def Rc : Nat := 10
def Lc : Nat := 11
def Kp : Nat := 12
def Hh : Nat := 2 * Qc + Lc + 20

/-- One channel as the measure sees it: the server's pts (0 for none), the store's state, whether the account is a
member. -/
structure Env where
  S : Nat
  st : Option Channels.ChannelState
  mem : Bool

def Env.stPts (E : Env) : Nat := (E.st.map (·.pts)).getD 0

/-- What a stale basis or guard costs: the rejection's re-poll or re-reset, and a channel left behind. -/
def Env.z (E : Env) : Nat := Qc + Rc + Lc + Kp * E.S

/-- What is on its way for a token: a stale read state; a stale commit guard or its rejection; an applied commit. -/
structure Facts where
  rs : Bool
  cs : Bool
  ca : Bool

/-- A difference asked from pts 0 of a channel the server has: the one answer an honest server gives below its pts
(an empty log), which leaves the channel behind. -/
def zeroP (E : Env) : Channels.Request → Nat
  | .difference _ 0 _ => if 0 < E.S then Lc else 0
  | _ => 0

def reserve (E : Env) : Channels.Request → Nat
  | .dialog _ => Kp * E.S
  | _ => 0

def finalAfter : Channels.After → Bool
  | .push false | .difference false | .tooLong | .reset => true
  | _ => false

def runC (E : Env) (F : Token → Facts) : Channels.Running → Nat
  | .read t reset => (if reset then Kp * E.S else 0) + (if (F t).rs then E.z + Lc else 0)
  | .request _ req b _ => reserve E req + (if b != E.st then E.z else 0)
  | .retry _ req b _ => reserve E req + (if b != E.st then E.z else 0) + zeroP E req
  | .commit t planned after =>
    (if after = .push true then Qc else 0) + (if (F t).cs then E.z else 0) +
      (if after = .difference true && ((F t).ca || decide (E.S = 0)) then Qc else 0) +
      (if finalAfter after && decide ((if (F t).ca then E.stPts else planned.pts) < E.S) then Lc else 0)

def flagC (E : Env) (c : Channels.Channel Unit) : Nat :=
  (if c.wantPoll then Qc else 0) + (if c.wantReset then Rc + Kp * E.S else 0) + (if c.held.isEmpty then 0 else Hh + E.z)

/-- An idle channel that wants nothing and is behind: the user opens it. -/
def behC (E : Env) (c : Channels.Channel Unit) : Nat :=
  if E.mem && c.idle && !c.wantPoll && !c.wantReset && c.held.isEmpty && decide (E.stPts < E.S) then Lc else 0

def entC (E : Env) (F : Token → Facts) (c : Channels.Channel Unit) : Nat :=
  flagC E c + (c.running.map (runC E F)).getD 0

def effC (E : Env) : Channels.Effect Unit → Nat
  | .readState .. => 7
  | .send _ req => 5 + zeroP E req
  | .commit _ p => 2 + (if p.origin = .reset then Kp * E.S else 0)
  | .startTimer .. => Tc + 3
  | .resetsSettled => 1

def retryX (E : Env) (req : Channels.Request) : Nat := Tc + 7 + zeroP E req

def chAnsExtra (E : Env) (req : Channels.Request) : Channels.Answer Unit → Nat
  | .failed _ => retryX E req
  | .difference pts final .. =>
    match req with
    | .difference _ P _ =>
      if final then (if pts < E.S then Lc else 0)
      else (if pts ≤ P then Lc else 0) + (if E.S = 0 then Qc else 0)
    | .dialog _ => retryX E req
  | .tooLong (some pts) .. =>
    match req with
    | .difference .. => if pts < E.S then Lc else 0
    | .dialog _ => retryX E req
  | .tooLong none .. => retryX E req
  | .dialog (some pts) .. =>
    match req with
    | .dialog _ => if pts < E.S then Lc else 0
    | .difference .. => retryX E req
  | .dialog none .. =>
    match req with
    | .dialog _ => if E.mem then Lc else 0
    | .difference .. => retryX E req
  | .unavailable => if E.mem then Lc else 0

def inC (E : Env) : Channels.Input Unit → Nat
  | .stateRead .. => 6
  | .answered _ req a => 3 + chAnsExtra E req a
  | .committed .. => 1
  | .timerFired _ => Tc + 1
  | _ => 0

def reqC (E : Env) (req : Channels.Request) : Nat := 4 + zeroP E req

def pushC (E : Env) : Nat := 2 * Qc + Lc + Hh + 2 * E.z + 20

/-! ### The world's reading -/

/-- The server's pts of channel `n` (0 for none). -/
def _root_.Model.World.sPts (w : World) (n : ChannelId) : Nat := (w.server.channelPts? n.id).getD 0

/-- The store's state of channel `n`. -/
def _root_.Model.World.stState (w : World) (n : ChannelId) : Option Channels.ChannelState :=
  w.store.channels.state n.id

def _root_.Model.World.env (w : World) (n : ChannelId) : Env := ⟨w.sPts n, w.stState n, !w.chan.left.contains n.id⟩

def readStale (w : World) (n : ChannelId) (t : Token) : Bool :=
  w.chan.inbox.any fun x => match x with
    | .stateRead t' st => t' == t && st != w.stState n
    | _ => false

def commitStale (w : World) (n : ChannelId) (t : Token) : Bool :=
  (w.chan.effects.any fun e => match e with
    | .commit t' p => t' == t && p.guard != w.stState n
    | _ => false) ||
  (w.chan.inbox.any fun x => match x with
    | .committed t' (.rejected _) => t' == t
    | _ => false)

def commitApplied (w : World) (t : Token) : Bool :=
  w.chan.inbox.any fun x => match x with
    | .committed t' .applied => t' == t
    | _ => false

def _root_.Model.World.facts (w : World) (n : ChannelId) (t : Token) : Facts :=
  ⟨readStale w n t, commitStale w n t, commitApplied w t⟩

/-- The channel an effect is for (any for the context's end, which costs the same everywhere). -/
def effChan : Channels.Effect Unit → ChannelId
  | .readState _ ch => ch
  | .send _ req => req.channel
  | .commit _ p => p.channel
  | _ => ⟨0⟩

/-- The channel an input is for, where its cost reads one. -/
def inChan : Channels.Input Unit → ChannelId
  | .answered _ req _ => req.channel
  | _ => ⟨0⟩

def entryCost (w : World) (e : ChannelId × Channels.Channel Unit) : Nat := entC (w.env e.1) (w.facts e.1) e.2

def coreCost (w : World) : Nat :=
  (w.chan.core.map fun cs => (cs.channels.map (entryCost w)).sum + cs.accountAsked.length).getD 0

def effCost (w : World) (e : Channels.Effect Unit) : Nat := effC (w.env (effChan e)) e

def inCost (w : World) (x : Channels.Input Unit) : Nat := inC (w.env (inChan x)) x

def itemsCost (w : World) : Nat :=
  (w.chan.effects.map (effCost w)).sum + (w.chan.requests.map fun r => reqC (w.env r.2.channel) r.2).sum +
  (w.chan.inbox.map (inCost w)).sum + (Tc + 2) * w.chan.timers.length +
  (w.chan.pushes.map fun p => pushC (w.env ⟨p.1⟩)).sum + w.chan.watches.length

/-- The store's pts of a channel (0 for none). -/
def _root_.Model.World.stPts (w : World) (id : Nat) : Nat := ((w.store.channels.state id).map (·.pts)).getD 0

/-- The server's channels: their gaps and the behind ones. -/
def serverCost (w : World) : Nat :=
  Kp * (w.server.channels.map fun c => c.pts - w.stPts c.id).sum +
  (w.server.channels.map fun c => if w.channelBehind c.id then Lc else 0).sum

/-- The channel measure. -/
def _root_.Model.World.chMeasure (w : World) : Nat := serverCost w + coreCost w + itemsCost w

/-! ### What an account step may add -/

/-- What one channel may cost an account step. -/
def dPer (S : Nat) : Nat := 3 * (Qc + Rc + Lc + Kp * S) + 20

/-- At most what an account step adds to the channel measure. -/
def World.delta (w : World) : Nat := (w.server.channels.map fun c => dPer c.pts).sum + 2

end Model
