import Proofs.One.HistProject
import Proofs.One.HistCommit
import Proofs.One.HistEntries
import Proofs.One.CoreAlive
import Proofs.History.Live

/-!
The one world's invariant of history (phase C4b.3b-2) beside G and the page records: what the app's process heard deleted
(`HeardOk`), and the machine's facts (`MachOk`): it runs only while the app's core runs with a state; every entry it
holds or names is of a chat the projection has, in the main history; a token names one chat; every request finds the
newest id proved at its send below its chat's next id.
-/

namespace Proofs

open Model SyncCore
open SyncCore.History

/-- `k` is a chat the projection has. -/
def KeyOf (r : RStore) (server : Server) (k : Nat) : Prop := ∃ c ∈ oneChats r server, c.chat.peer = k

/-- An entry of a chat the projection has, in the main history. -/
def EGood (r : RStore) (server : Server) (e : Entry) : Prop := KeyOf r server e.key.peer ∧ e.sp.valid = true

/-- What the app heard deleted, as a revalidation reads it: an account chat holds no unverified id (only a channel's
stale page, too-long answer and reset mark ids unverified); a channel's id heard deleted was deleted, and while a page
asked since the channel's last gap names it (asked or found), it is stored only touched above the stored pts. A channel's
reset may lower its pts below a deletion the app heard, and store the id again: the reset is a gap. -/
structure HeardOk (v : World) (o : OneHistory) (r : RStore) : Prop where
  acct : ∀ p ∈ v.server.shape.accountChats, (r.chat p.toPeerId).history.unverified = []
  /-- No id of an account chat's page asked since the last gap is a stored ghost heard deleted. -/
  recs : ∀ a ∈ o.world.answered, a.gaps = 1 → ∀ p ∈ v.server.shape.accountChats, a.entry.key.peer = histKey p.toPeerId →
    ∀ i, (i ∈ a.ids ∨ i ∈ a.found.getD []) → OneHistory.Heard o p.toPeerId i → i ∈ (r.chat p.toPeerId).history.stored →
      ¬ Ghost v.server.accountLog (AcctCur v.server p.toPeerId) (fun _ => False) v.store.pts
        (r.chat p.toPeerId).history i
  chan : ∀ c ∈ v.server.channels, ∀ i, OneHistory.Heard o (.channel ⟨c.id⟩) i →
    (∃ e ∈ c.log, e.deletes i = true) ∧
    ∀ a ∈ o.world.answered, a.gaps = 1 → a.entry.key.peer = histKey (.channel ⟨c.id⟩) → (i ∈ a.ids ∨ i ∈ a.found.getD []) →
      i ∈ (r.channel c.id).history.stored → ¬ StillAt c.log (storedPts r c.id) i
  /-- An account chat's id heard deleted is one the account's log made. -/
  made : ∀ p ∈ v.server.shape.accountChats, ∀ i, OneHistory.Heard o p.toPeerId i → Made v.server.accountLog i

/-- Every thread fill mark of the finer store below its chat's next id (phase C4k): a thread fill raises a mark to an id of
its page, and no M3 write adds one. -/
def MarksOk (v : World) (r : RStore) : Prop :=
  (∀ p, ∀ e ∈ (r.chat p).history.marks, e.2 < nextIdOf v.server.accountLog) ∧
    ∀ ch, ∀ e ∈ (r.channel ch).history.marks, e.2 < nextIdOf (v.server.channelLog ch)

structure MachOk (v : World) (o : OneHistory) (r : RStore) : Prop where
  hm : HMInv o.world
  alive : o.world.core.isSome = true → v.core.isSome = true ∧ v.store.state.isSome = true
  st : ∀ s, o.world.core = some s → StOk (EGood r v.server) s
  eff : ∀ x ∈ o.world.effects, ∀ e, effEntry x = some e → EGood r v.server e
  req : ∀ q ∈ o.world.requests, EGood r v.server q.2.1
  ans : ∀ a ∈ o.world.answered, EGood r v.server a.entry
  view : ∀ x ∈ o.world.viewing, KeyOf r v.server x.1 ∧ x.2.valid = true
  tcSS : ∀ t e b e' b', History.Effect.send t e b ∈ o.world.effects → History.Effect.send t e' b' ∈ o.world.effects →
    e.key.peer = e'.key.peer
  tcSR : ∀ t e b, History.Effect.send t e b ∈ o.world.effects → ∀ q ∈ o.world.requests, q.1 = t →
    q.2.1.key.peer = e.key.peer
  tcRR : ∀ q ∈ o.world.requests, ∀ q' ∈ o.world.requests, q.1 = q'.1 → q.2.1.key.peer = q'.2.1.key.peer
  n1 : ∀ q ∈ o.world.requests, ∀ c ∈ oneChats r v.server, c.chat.peer = q.2.1.key.peer →
    (o.world.sentNewest.lookup q.1).getD 0 < c.next
  /-- What each request's store proved when it went out is below a chat's next id. -/
  sent : ∀ q ∈ o.world.sentNewest, ∃ c ∈ oneChats r v.server, q.2 < c.next
  /-- Each confirmation names a chat the projection has (phase C4f: a left channel's is refused). -/
  conf : ∀ q ∈ o.world.confirms, KeyOf r v.server q.2.2.1
  /-- Every thread fill mark below its chat's next id. -/
  marks : MarksOk v r

/-! ### The machine's invariant reads only the machine's part -/

theorem items_congr {w w' : HistoryWorld} (he : w'.effects = w.effects) (hr : w'.requests = w.requests)
    (hc : w'.confirms = w.confirms) (hi : w'.inbox = w.inbox) (ht : w'.timers = w.timers) : items w' = items w := by
  simp only [items, he, hr, hc, hi, ht]

theorem HMInv.congr {w w' : HistoryWorld} (m : HMInv w) (hco : w'.core = w.core) (he : w'.effects = w.effects)
    (hr : w'.requests = w.requests) (hc : w'.confirms = w.confirms) (hi : w'.inbox = w.inbox)
    (ht : w'.timers = w.timers) (ha : w'.answered = w.answered) : HMInv w' := by
  have hit := items_congr he hr hc hi ht
  refine { off := fun h => ?_, on := fun s h => ?_ }
  · rw [hco] at h
    obtain ⟨h1, h2, h3, h4, h5, h6⟩ := m.off h
    exact ⟨he.trans h1, hr.trans h2, hc.trans h3, hi.trans h4, ht.trans h5, ha.trans h6⟩
  · rw [hco] at h
    have o := m.on s h
    exact { facts := o.facts, fresh := fun it hit' => o.fresh it (hit ▸ hit'),
            fresh_x := fun t ht' => o.fresh_x t (he ▸ ht'), fresh_a := fun r hr' => o.fresh_a r (ha ▸ hr'),
            kinds := fun x hx => o.kinds x (hi ▸ hx), ev_run := fun f hf => hit ▸ o.ev_run f hf,
            ev_paused := fun p hp => hit ▸ o.ev_paused p hp, ev_wait := fun y hy t ht' => hit ▸ o.ev_wait y hy t ht',
            cancel_ok := fun t ht' => o.cancel_ok t (he ▸ ht') }

theorem hmInv_project {o : OneHistory} (m : HMInv o.world) (chats : List OneChat) :
    HMInv (o.project chats) := m.congr rfl rfl rfl rfl rfl rfl rfl

/-- The map of threads and tags the projection reads (phase C4k) is no part of the machine. -/
theorem hmInv_at {o : OneHistory} (m : HMInv o.world) (r : RStore) : HMInv (o.at r).world :=
  m.congr rfl rfl rfl rfl rfl rfl rfl

theorem hmInv_machineOnly {w : HistoryWorld} (m : HMInv w) : HMInv (machineOnly w) := m.congr rfl rfl rfl rfl rfl rfl rfl

end Proofs
