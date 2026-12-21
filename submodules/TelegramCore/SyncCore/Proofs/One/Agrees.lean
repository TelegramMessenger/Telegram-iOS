import Proofs.One.Stored
import Proofs.One.Records
import Proofs.One.HistM3

/-!
G of the one world's finer store (phase C4b.3b): in every reachable one world whose server's ids lie within the holes'
range (`Fits`), every chat's history agrees with the server (`sw_history_agrees_always`, `RStore.agreesB`): a server id is
stored, under a hole, or above every stored id; a stored id no log entry above the stored pts touches is under a hole,
unverified, the server's, or a cleared chat's history-clear top. The invariant is `AcctG` and `ChanG`, kept by every M3
move (`gInv_next`).
-/

namespace Proofs

open Model SyncCore
open SyncCore.History (topId)

/-! ### Every reachable one world -/

/-- The four parts of the one world's invariant of history at its start: nothing stored, no machine. -/
theorem oneInv_base {v : World} (hm : ∀ st ∈ v.server.chats, st.messages = [])
    (hcm : ∀ c ∈ v.server.channels, c.messages = []) :
    GInv v (RStore.ofStore v.store) ∧ HeardOk v {} (RStore.ofStore v.store) ∧ RecordsOk v {} (RStore.ofStore v.store) ∧
      MachOk v {} (RStore.ofStore v.store) := by
  refine ⟨gInv_base hm hcm, ⟨fun _ _ => rfl, fun a ha => (by cases ha), fun c _ i hi => ?_,
    fun _ _ i hi => (by unfold OneHistory.Heard at hi; cases hi)⟩,
    ⟨fun a ha => (by cases ha), fun _ => rfl⟩, ?_⟩
  · unfold OneHistory.Heard at hi; cases hi
  · refine { hm := { off := fun _ => ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩, on := fun s hs => (by cases hs) },
             alive := fun h => (by cases h), st := fun s hs => (by cases hs), eff := fun x hx => (by cases hx),
             req := fun q hq => (by cases hq), ans := fun a ha => (by cases ha), view := fun x hx => (by cases hx),
             tcSS := fun _ _ _ _ _ h => (by cases h), tcSR := fun _ _ _ h => (by cases h), tcRR := fun q hq => (by cases hq),
             n1 := fun q hq => (by cases hq), sent := fun q hq => (by cases hq),
             conf := fun q hq => (by cases hq),
             marks := ⟨fun p e he => by simp [RStore.chat, RStore.ofStore] at he,
               fun ch e he => by simp [RStore.channel, RStore.ofStore] at he⟩ }

theorem adopt_hist (v : SyncWorld) (st : One.Stepped Unit) : (v.adopt st).hist = v.hist := rfl

theorem rstore_afterMain_quiet (r : RStore) (v m : World) {c : Choice}
    (hc : (match c with | .recordPage _ | .observe _ => true | _ => false) = true) : r.afterMain v c m = r := by
  unfold RStore.afterMain
  split
  · rfl
  · cases c <;> first | rfl | (simp at hc)

/-- An M3 move of the one world, as history's invariant reads it (a page's `answerPage` and `observe` are the M3
moves `recordPage` and `observe`, which write nothing of the finer store and nothing of history's machine); a move that
leaves `main`, the finer store and history alone; or a move of history's machine. -/
theorem sw_one_moves {w w' : SyncWorld} (s : SStep w w') :
    (∃ c, w.main.next c = some w'.main ∧ w'.rstore = w.rstore.afterMain w.main c w'.main ∧
      w'.hist = w.hist.afterMain w.main c w'.main w.rstore (w.rstore.afterMain w.main c w'.main)) ∨
      (w'.main = w.main ∧ w'.rstore = w.rstore ∧ w'.hist = w.hist) ∨
      ((∃ d, w.next (.hs d) = some w') ∧ w'.main = w.main) := by
  obtain ⟨c, hn⟩ := s
  cases c with
  | main c =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
    · obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
      refine .inl ⟨c, by rw [afterMain_main]; exact hm, by rw [afterMain_rstore, afterMain_main], ?_⟩
      rw [afterMain_main]
      unfold SyncWorld.afterMain; split
      · rfl
      · split <;> rfl
  | answerPage ch =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    have h1 := rstore_afterMain_quiet w.rstore w.main m (c := .recordPage ch) (by simp)
    exact .inl ⟨.recordPage ch, hm, h1.symm, by rw [h1]; rfl⟩
  | observe i =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, hm, rfl⟩ := Option.map_eq_some_iff.mp hn
    have h1 := rstore_afterMain_quiet w.rstore w.main m (c := .observe i) (by simp)
    exact .inl ⟨.observe i, by rw [observed_main]; exact hm, by rw [observed_main, h1]; rfl, by rw [observed_main, h1]; rfl⟩
  | firstPage cs hole | tick c | run =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
      obtain ⟨h1, h2⟩ := adopt_rstore w _
      exact .inr (.inl ⟨h2, h1, adopt_hist w _⟩)
    · cases hn
  | chainEnd i =>
    simp only [SyncWorld.next] at hn
    split at hn
    · obtain ⟨g, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      obtain ⟨h1, h2⟩ := adopt_rstore ({ w with chainEnds := w.chainEnds.eraseIdx i } : SyncWorld) _
      exact .inr (.inl ⟨h2, h1, adopt_hist ({ w with chainEnds := w.chainEnds.eraseIdx i } : SyncWorld) _⟩)
    · cases hn
  | cl _ | tl _ | rs _ | ob _ | rf _ | rx _ | ct _ =>
    rw [sw_domain_eq rfl hn]; exact .inr (.inl ⟨rfl, rfl, rfl⟩)
  | hs d => exact .inr (.inr ⟨⟨d, hn⟩, by rw [sw_hist_eq hn]⟩)

/-- History's invariant in every reachable one world whose server's ids lie within the holes' range: G, what the app
heard deleted, the page records and the machine's facts. -/
theorem sw_oneInv_always {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) :
    GInv w.main w.rstore ∧ HeardOk w.main w.hist w.rstore ∧ RecordsOk w.main w.hist w.rstore ∧
      MachOk w.main w.hist w.rstore := by
  have base : ∀ shape : Shape, ∀ baseDate : Nat, (∀ st ∈ (Server.make shape baseDate).chats, st.messages = []) ∧
      ∀ c ∈ (Server.make shape baseDate).channels, c.messages = [] := by
    intro shape baseDate
    refine ⟨?_, ?_⟩ <;> intro c hc <;> obtain ⟨_, _, rfl⟩ := List.mem_map.mp hc <;> rfl
  induction h with
  | initial shape baseDate => exact oneInv_base (base shape baseDate).1 (base shape baseDate).2
  | fresh shape baseDate => exact oneInv_base (base shape baseDate).1 (base shape baseDate).2
  | @step w0 w1 hr s ih =>
    have hmr := sw_main_reachable hr
    have R := sw_refines_always hr
    rcases sw_one_moves s with ⟨c, hn, hrs, hhs⟩ | ⟨hm, hrs, hhs⟩ | ⟨⟨d, hd⟩, hm⟩
    · obtain ⟨g, H, K, M⟩ := ih (fits_next (inv_of_reachable hmr) hn f)
      rw [hrs, hhs]
      exact ⟨gInv_next hmr R g hn f, heardOk_next hmr R g H K hn f, recordsOk_next hmr R g K hn f,
        machOk_next hmr R M hn f⟩
    · rw [hm, hrs, hhs]; exact ih (hm ▸ f)
    · have f0 : Fits w0.main.server := by rw [← hm]; exact f
      obtain ⟨g, H, K, M⟩ := ih f0
      simp only [SyncWorld.next] at hd
      obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp hd
      obtain ⟨g', H', K', M'⟩ := oneInv_hs hmr f0 g H M K (o' := x.1) (r' := x.2) hx
      exact ⟨g', H', K', M'⟩

theorem sw_gInv_always {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) : GInv w.main w.rstore :=
  (sw_oneInv_always h f).1

/-- One chat's clauses give G of it, as the runs check it. -/
theorem gChatB_of {log : List LogEntry} {cur mine cl : Nat → Prop} {P : Nat} {h : HStore}
    (g : ChatG log cur mine cl P h) {server cleared : List Nat} (hs : ∀ i, i ∈ server ↔ cur i)
    (hcl : ∀ i, cl i → i ∈ cleared) : RStore.gChatB h server cleared log P = true := by
  unfold RStore.gChatB
  simp only [Bool.and_eq_true, List.all_eq_true, Bool.or_eq_true, List.contains_iff_mem, inHole_iff, decide_eq_true_eq,
    Bool.not_eq_true']
  refine ⟨fun i hi => ?_, fun i hi => ?_⟩
  · by_cases hm : MadeBy log P i
    · exact .inl (g.made i ((hs i).mp hi) hm)
    · rcases g.later i ((hs i).mp hi) hm with h1 | h1 | h1
      · exact .inl (.inl h1)
      · exact .inl (.inr h1)
      · exact .inr h1.1
  · cases hu : untouchedAfterB log P i with
    | false => exact .inl (.inl (.inl (.inl rfl)))
    | true =>
      rcases g.ghost i hi ((untouchedAfterB_iff log P i).mp hu) with h1 | h1 | h1 | h1
      · exact .inl (.inl (.inr h1))
      · exact .inl (.inr ((hs i).mpr h1))
      · exact .inr (hcl i h1)
      · exact .inl (.inl (.inl (.inr h1)))

/-- G of the finer store: in every reachable one world whose server's ids lie within the holes' range, every account
chat's history, as of the stored pts, and every channel's with a state, as of its own, agrees with the server. -/
theorem sw_history_agrees_always {w : SyncWorld} (h : SReachable w) (f : Fits w.main.server) :
    w.rstore.agreesB w.main.server = true := by
  have g := sw_gInv_always h f
  have inv := (sw_inv h).inv
  have S := chanServer_of inv f
  obtain ⟨shape, hnd, hsr⟩ := inv.shape
  have gs := good_of_reachable hsr
  have hndp : (w.main.server.chats.map (·.peer)).Nodup := by rw [gs.peers]; exact Shape.accountChats_nodup hnd
  have hpts : w.main.store.pts = (w.rstore.state.map (·.pts)).getD 0 := by rw [sw_rstore_state h]; rfl
  unfold RStore.agreesB
  simp only [Bool.and_eq_true, List.all_eq_true]
  rw [reach_shape hsr]
  refine ⟨fun peer hp => ?_, fun ch hch => ?_⟩
  · rw [← gs.peers] at hp
    obtain ⟨st, hst, rfl⟩ := List.mem_map.mp hp
    have hf := chat?_of_mem gs.noChannels hndp hst
    have only : ∀ st' ∈ w.main.server.chats, st'.peer.toPeerId = st.peer.toPeerId → st' = st := by
      intro st' hst' he
      have notSelf : ∀ x ∈ w.main.server.chats, x.peer ≠ .selfUser := fun x hx =>
        shape_chat_not_self (by rw [← gs.peers]; exact List.mem_map_of_mem hx)
      have h1 := chat?_of_mem gs.noChannels hndp hst'
      rw [toPeerId_inj (notSelf _ hst') (notSelf _ hst) he, hf] at h1
      cases h1; rfl
    rw [← hpts]
    refine gChatB_of (g.acct st.peer.toPeerId).1 (fun i => ?_) (fun i hi => ?_)
    · simp only [Server.messagesOf, hf, List.mem_map]
      refine ⟨fun ⟨m, hm, hid⟩ => ⟨st, hst, rfl, m, hm, hid⟩, ?_⟩
      rintro ⟨st', hst', he, m, hm, hid⟩
      rw [only st' hst' he] at hm; exact ⟨m, hm, hid⟩
    · obtain ⟨st', hst', he, hm⟩ := hi
      rw [only st' hst' he] at hm
      simpa only [hf, Option.map_some, Option.getD_some] using hm
  · split
    · rename_i st hl
      rw [← reach_ids hsr] at hch
      obtain ⟨c, hc, rfl⟩ := List.mem_map.mp hch
      have hcf := channel?_of_mem S.good hc
      have o := (g.chan c hc).1.g
      have hp : storedPts w.rstore c.id = st.pts := by unfold storedPts; rw [hl]; rfl
      rw [hp] at o
      have hlog : w.main.server.channelLog c.id = c.log := by unfold Server.channelLog; rw [hcf]; rfl
      rw [hlog, messagesOf_channel hcf]
      exact gChatB_of o (fun i => by simp only [List.mem_map]; rfl) (fun _ hi => hi.elim)
    · rfl

end Proofs
