import Proofs.One.SpHist
import Proofs.One.Agrees

/-!
G in every space of the one world (phase C4k): P outside the main history (`SpInv`) holds in every reachable one world
(`sw_spInv_always`), kept by M3's moves (`spInv_next`) and history's (`spInv_hs`), and with G on the main history
(`ChatG`) it gives G in every space of every account chat and every channel (`sw_history_agrees_in_always`), as
`history_agrees_in_always` gives it of the standalone history world.
-/

namespace Proofs

open Model SyncCore
open SyncCore.History (topId)

/-- The first world: no server message, no fill mark. -/
theorem spInv_base {v : World} (hm : ∀ st ∈ v.server.chats, st.messages = [])
    (hcm : ∀ c ∈ v.server.channels, c.messages = []) : SpInv v (RStore.ofStore v.store) := by
  refine ⟨fun p => ⟨spOk_nil.ofMem fun x => ⟨fun h => absurd h List.not_mem_nil, fun h => ?_⟩,
    by simp [RStore.chat, RStore.ofStore]⟩, fun c hc => spOk_nil.ofMem fun x => ⟨fun h => absurd h List.not_mem_nil,
    fun h => ?_⟩⟩
  · simp only [acctIds, List.mem_flatMap, List.mem_filter, List.mem_map] at h
    obtain ⟨st, ⟨hst, _⟩, m, hmm, _⟩ := h
    rw [hm st hst] at hmm; cases hmm
  · simp only [chanIds, List.mem_map] at h
    obtain ⟨m, hmm, _⟩ := h
    rw [hcm c hc] at hmm; cases hmm

/-- P outside the main history in every reachable one world whose server's ids lie within the holes' range. -/
theorem sw_spInv_always {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) : SpInv w.main w.rstore := by
  have base : ∀ shape : Shape, ∀ baseDate : Nat, (∀ st ∈ (Server.make shape baseDate).chats, st.messages = []) ∧
      ∀ c ∈ (Server.make shape baseDate).channels, c.messages = [] := by
    intro shape baseDate
    refine ⟨?_, ?_⟩ <;> intro c hc <;> obtain ⟨_, _, rfl⟩ := List.mem_map.mp hc <;> rfl
  induction h with
  | initial shape baseDate => exact spInv_base (base shape baseDate).1 (base shape baseDate).2
  | fresh shape baseDate => exact spInv_base (base shape baseDate).1 (base shape baseDate).2
  | @step w0 w1 hr s ih =>
    have hmr := sw_main_reachable hr
    have R := sw_refines_always hr
    rcases sw_one_moves s with ⟨c, hn, hrs, _⟩ | ⟨hm, hrs, _⟩ | ⟨⟨d, hd⟩, hm⟩
    · have f0 := fits_next (inv_of_reachable hmr) hn f
      obtain ⟨g, _, _, M⟩ := sw_oneInv_always hr f0
      rw [hrs]
      exact spInv_next hmr R g M.marks (ih f0) hn f
    · rw [hm, hrs]; exact ih (hm ▸ f)
    · have f0 : Fits w0.main.server := by rw [← hm]; exact f
      obtain ⟨g, H, K, M⟩ := sw_oneInv_always hr f0
      simp only [SyncWorld.next] at hd
      obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hd
      exact spInv_hs hmr f0 g H M K (ih f0) hx

/-- G in every space of one chat's history: from G on its main history and P outside it. -/
theorem gIn_of {m : Nat → List Space} {S : List Nat} {h : HStore} {log : List LogEntry} {cur mine cl : Nat → Prop}
    {P : Nat} (g : ChatG log cur mine cl P h) (hS : ∀ i, i ∈ S ↔ cur i) (sp : SpOk m S h) :
    ∀ x, ∀ i ∈ S, x ∈ m i → i ∈ h.stored ∨ h.holeIn x i ∨ ∀ j ∈ h.stored, x ∈ m j → j < i := by
  intro x i hi hx
  by_cases hs : i ∈ h.stored
  · exact .inl hs
  by_cases hh : h.holeIn x i
  · exact .inr (.inl hh)
  refine .inr (.inr ?_)
  by_cases hm : x = Space.main
  · subst hm
    rw [holeIn_main] at hh
    exact fun j hj _ => g.above_stored ((hS i).mp hi) hs hh j hj
  · have hp := sp.p x hm i hi hx hs hh
    have hpos : 0 < i := by omega
    exact ((provenIn_lt_iff hpos).mp hp).1

/-- G in every space of the finer store (the one world's `history_agrees_in_always`): in every reachable one world whose
server's ids lie within the holes' range, a server id of a space that an account chat's history, or a channel's, neither
stores nor holes there is above every id the history keeps in that space. -/
theorem sw_history_agrees_in_always {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) :
    (∀ p, ∀ x, ∀ i ∈ acctIds w.main.server p, x ∈ w.rstore.spacesOf i →
      i ∈ (w.rstore.chat p).history.stored ∨ (w.rstore.chat p).history.holeIn x i ∨
        ∀ j ∈ (w.rstore.chat p).history.stored, x ∈ w.rstore.spacesOf j → j < i) ∧
    ∀ c ∈ w.main.server.channels, ∀ x, ∀ i ∈ chanIds c, x ∈ w.rstore.spacesOf i →
      i ∈ (w.rstore.channel c.id).history.stored ∨ (w.rstore.channel c.id).history.holeIn x i ∨
        ∀ j ∈ (w.rstore.channel c.id).history.stored, x ∈ w.rstore.spacesOf j → j < i := by
  have g := sw_gInv_always h f
  have sp := sw_spInv_always h f
  exact ⟨fun p => gIn_of (g.acct p).1 (fun i => (acctCur_iff _ _ _).symm) (sp.acct p).1,
    fun c hc => gIn_of (g.chan c hc).1.g (fun i => (chanCur_iff _ _).symm) (sp.chan c hc)⟩

end Proofs
