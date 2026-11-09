import Proofs.World.Reset

/-! A channel's server laws (M3): each channel record keeps, over its own log, pts and ids, the laws `GoodLog` states
for the account's (seen through `ChannelState.asLog`), its messages are its log's last word, ascending and in their
channel, and the records' ids are distinct. An account chat's mutation leaves every channel record alone; a channel's
appends to that channel's record only; a delivery mark moves only `delivered`. -/

namespace Proofs

open Model

/-- A channel's log, pts and next id, where `GoodLog` reads them. -/
def _root_.Model.ChannelState.asLog (c : ChannelState) : Server :=
  { (default : Server) with accountLog := c.log, pts := c.pts, nextAccountId := c.nextId }

/-- The channel's message `id`, as it holds it. -/
def _root_.Model.ChannelState.find (c : ChannelState) (id : Nat) : Option Message := c.messages.find? (·.id == id)

structure GoodChan (c : ChannelState) : Prop extends GoodLog c.asLog where
  fresh : ∀ m ∈ c.messages, m.id < c.nextId
  sorted : c.messages.Pairwise (fun a b => a.id < b.id)
  inChat : ∀ m ∈ c.messages, m.chat = .channel c.id
  record : ∀ id, c.find id = lastMessage c.log id

structure GoodChannels (s : Server) : Prop where
  ids : (s.channels.map (·.id)).Nodup
  each : ∀ c ∈ s.channels, GoodChan c

/-! ### Updating one channel record -/

theorem find?_updateChannel (s : Server) (id : Nat) (f : ChannelState → ChannelState) (hf : ∀ c, (f c).id = c.id) :
    (s.updateChannel id f).channel? id = (s.channel? id).map f := by
  unfold Server.updateChannel Server.channel?
  rw [List.find?_map]
  have : ((fun x : ChannelState => x.id == id) ∘ fun st => if st.id == id then f st else st) = fun x => x.id == id := by
    funext c; simp only [Function.comp]; split <;> simp_all
  rw [this]
  cases hf' : s.channels.find? (·.id == id) with
  | none => rfl
  | some c =>
    have : c.id = id := by simpa using List.find?_some hf'
    simp [this]

theorem channel?_spec {s : Server} {id : Nat} {c : ChannelState} (h : s.channel? id = some c) :
    c ∈ s.channels ∧ c.id = id := by
  unfold Server.channel? at h
  exact ⟨List.mem_of_find?_eq_some h, by simpa using List.find?_some h⟩

/-- A map that changes only the record with `id` (and keeps every id) keeps the ids distinct and every other record's
laws. -/
theorem goodChannels_map {s s' : Server} (g : GoodChannels s) (id : Nat) (F : ChannelState → ChannelState)
    (hid : ∀ c, (F c).id = c.id) (hgood : ∀ c ∈ s.channels, c.id = id → GoodChan (F c))
    (hcs : s'.channels = s.channels.map fun st => if st.id == id then F st else st) : GoodChannels s' := by
  refine ⟨?_, ?_⟩
  · rw [hcs, List.map_map]
    have : ((fun c : ChannelState => c.id) ∘ fun st => if st.id == id then F st else st) = fun c => c.id := by
      funext c; simp only [Function.comp]; split <;> simp [hid]
    rw [this]; exact g.ids
  · intro c' hc'
    rw [hcs] at hc'
    obtain ⟨c, hc, rfl⟩ := List.mem_map.mp hc'
    split
    · rename_i h; exact hgood c hc (by simpa using h)
    · exact g.each c hc

theorem goodChannels_same {s s' : Server} (g : GoodChannels s) (h : s'.channels = s.channels) : GoodChannels s' :=
  ⟨h ▸ g.ids, fun c hc => g.each c (h ▸ hc)⟩

/-! ### What each mutation does to the channel records -/

theorem addMessage_account_channels (s : Server) (c : Peer) (a : Option Nat) (o : Bool) (hc : c.isChannel = false) :
    (s.addMessage c a o).1.channels = s.channels := by
  rw [addMessage_eq s c a o hc]

theorem mutate_channels_account (s : Server) {m : Mutation} (hm : m.isChannel = false) :
    (s.mutate m).1.channels = s.channels := by
  have hc : ∀ c, m.chat? = some c → c.isChannel = false := fun _ h => Mutation.chat_account hm h
  cases m with
  | receive c u =>
    show (s.receive c u).1.channels = _
    unfold Server.receive; split
    · rfl
    · exact addMessage_account_channels s c _ _ (hc c rfl)
  | sendFromOtherDevice c =>
    show (s.sendFromOtherDevice c).1.channels = _
    unfold Server.sendFromOtherDevice; split
    · rfl
    · split
      · unfold Server.receive; split
        · rfl
        · exact addMessage_account_channels s c _ _ (hc c rfl)
      · exact addMessage_account_channels s c _ _ (hc c rfl)
  | edit c id =>
    show (s.edit c id).1.channels = _
    cases hm : s.message? c id with
    | none => unfold Server.edit; rw [hm]
    | some message => rw [edit_eq s c id message hm (hc c rfl)]
  | delete c ids =>
    show (s.delete c ids).1.channels = _
    cases hr : deleteRefused s c ids
    · rw [delete_eq s c ids hr (hc c rfl)]
    · rw [delete_refused s c ids hr]
  | clearHistory c =>
    show (s.clearHistory c).1.channels = _
    unfold Server.clearHistory
    split
    · rfl
    · split
      · rfl
      · dsimp only
        rw [updateChat_account _ _ (hc c rfl)]
        show (s.delete c _).1.channels = _
        cases hr : deleteRefused s c ((s.existing c).map (·.id))
        · rw [delete_eq s c _ hr (hc c rfl)]
        · rw [delete_refused s c _ hr]
  | holdClock _ => rfl

/-! ### A channel's own mutations -/

/-- The record `F` makes of channel `id`'s record; the other records unchanged. -/
def onChannel (id : Nat) (F : ChannelState → ChannelState) (l : List ChannelState) : List ChannelState :=
  l.map fun st => if st.id == id then F st else st

theorem channel?_of_mem {s : Server} (g : GoodChannels s) {c : ChannelState} (hc : c ∈ s.channels) :
    s.channel? c.id = some c := by
  unfold Server.channel?
  cases hf : s.channels.find? (·.id == c.id) with
  | none => exact absurd (List.find?_eq_none.mp hf c hc) (by simp)
  | some c' =>
    have hm := List.mem_of_find?_eq_some hf
    have hid : c'.id = c.id := by simpa using List.find?_some hf
    rw [eq_of_map_nodup _ _ g.ids c' hm c hc hid]

/-- The channel's next message id and pts, as the server reads them for `id`. -/
def chanNext (s : Server) (id : Nat) : Nat := ((s.channel? id).map (·.nextId)).getD 1
def chanPts (s : Server) (id : Nat) : Nat := ((s.channel? id).map (·.pts)).getD 0

def chanMsg (s : Server) (id : Nat) (a : Option Nat) (o : Bool) : Message :=
  { id := chanNext s id, chat := .channel id, author := a, outgoing := o,
    date := if s.holdsClock then s.date else s.date + 1, editDate := none }

def addF (s : Server) (id : Nat) (a : Option Nat) (o : Bool) (st : ChannelState) : ChannelState :=
  { st with nextId := chanNext s id + 1, messages := st.messages ++ [chanMsg s id a o],
            pts := chanPts s id + 1, log := st.log ++ [⟨chanPts s id + 1, 1, .newMessage (chanMsg s id a o)⟩] }

theorem addMessage_channel (s : Server) (id : Nat) (a : Option Nat) (o : Bool) :
    (s.addMessage (.channel id) a o).1.channels = onChannel id (addF s id a o) s.channels := by
  unfold Server.addMessage withEntry
  simp only [Server.takeId, Server.updateChat, Server.append, Server.updateChannel, Server.channel?, List.find?_map,
    Function.comp_def, apply_ite ChannelState.id, ite_self, List.map_map]
  unfold onChannel
  congr 1
  funext st
  simp only [addF, chanMsg, chanPts, chanNext, Server.channel?, Option.map_map, Function.comp_def]
  split
  · cases hf : s.channels.find? (·.id == id) with
    | none => simp [ChannelState.chat]
    | some v =>
      have hv : v.id = id := by simpa using List.find?_some hf
      simp [hv, ChannelState.chat]
  · rfl

def editF (s : Server) (id m : Nat) (message : Message) (st : ChannelState) : ChannelState :=
  { st with messages := st.messages.map (fun (x : Message) => if x.id == m then editedOf s message else x),
            pts := chanPts s id + 1, log := st.log ++ [⟨chanPts s id + 1, 1, .edit (editedOf s message)⟩] }

theorem edit_channel (s : Server) (id m : Nat) (message : Message) (hm : s.message? (.channel id) m = some message) :
    (s.edit (.channel id) m).1.channels = onChannel id (editF s id m message) s.channels := by
  unfold Server.edit
  rw [hm]
  unfold withEntry
  simp only [Server.updateChat, Server.append, Server.updateChannel, Server.channel?, List.find?_map,
    Function.comp_def, apply_ite ChannelState.id, ite_self, List.map_map]
  unfold onChannel
  congr 1
  funext st
  simp only [editF, chanPts, editedOf, Server.channel?, Option.map_map, Function.comp_def]
  split
  · cases hf : s.channels.find? (·.id == id) with
    | none => simp [ChannelState.chat]
    | some v =>
      have hv : v.id = id := by simpa using List.find?_some hf
      simp [hv, ChannelState.chat]
  · rfl

def deleteF (s : Server) (id : Nat) (ids : Array Nat) (st : ChannelState) : ChannelState :=
  { st with messages := st.messages.filter (fun (x : Message) => !ids.toList.contains x.id),
            pts := chanPts s id + ids.size, log := st.log ++ [⟨chanPts s id + ids.size, ids.size, .delete (.channel id) ids⟩] }

theorem delete_channel (s : Server) (id : Nat) (ids : Array Nat) (hr : deleteRefused s (.channel id) ids = false) :
    (s.delete (.channel id) ids).1.channels = onChannel id (deleteF s id ids) s.channels := by
  unfold Server.delete; unfold deleteRefused at hr
  simp only [hr, Bool.false_eq_true, ↓reduceIte]
  unfold withEntry
  simp only [Server.updateChat, Server.append, Server.updateChannel, Server.channel?, List.find?_map,
    Function.comp_def, apply_ite ChannelState.id, ite_self, List.map_map]
  unfold onChannel
  congr 1
  funext st
  simp only [deleteF, chanPts, Server.channel?, Option.map_map, Function.comp_def]
  split
  · cases hf : s.channels.find? (·.id == id) with
    | none => simp [ChannelState.chat]
    | some v =>
      have hv : v.id = id := by simpa using List.find?_some hf
      simp [hv, ChannelState.chat]
  · rfl

theorem message?_channel {s : Server} {id m : Nat} {c : ChannelState} (hch : s.channel? id = some c) :
    s.message? (.channel id) m = c.find m := by
  simp [Server.message?, Server.messagesOf, Server.chat?, hch, ChannelState.chat, ChannelState.find]

/-! ### Each mutation keeps the channel's laws -/

theorem good_addF {s : Server} {c : ChannelState} (hch : s.channel? c.id = some c) (gc : GoodChan c) (a : Option Nat)
    (o : Bool) : GoodChan (addF s c.id a o c) := by
  have hn : chanNext s c.id = c.nextId := by simp [chanNext, hch]
  have hp : chanPts s c.id = c.pts := by simp [chanPts, hch]
  have hmid : (chanMsg s c.id a o).id = c.nextId := hn
  refine { toGoodLog := ?_, fresh := ?_, sorted := ?_, inChat := ?_, record := ?_ }
  · refine goodLog_append (s := c.asLog) (s' := (addF s c.id a o c).asLog) gc.toGoodLog rfl rfl
      (by show chanPts s c.id + 1 = c.pts + 1; rw [hp]) Nat.zero_lt_one
      (by show c.nextId ≤ chanNext s c.id + 1; omega) ?_ ?_ ?_
    · intro x hx
      simp only [LogEntry.ids, List.mem_singleton] at hx
      show x < chanNext s c.id + 1
      rw [hx]; show chanNext s c.id < _; omega
    · intro x hcr y hy
      have hx : x = c.nextId := by
        simp only [LogEntry.creates, beq_iff_eq] at hcr; rw [← hcr]; exact hmid
      unfold LogEntry.touches
      cases h : y.ids.contains x
      · rfl
      · have := gc.logFresh y hy x (by simpa using h)
        simp only [ChannelState.asLog] at this; omega
    · intro x ht hcr; simp [LogEntry.creates, LogEntry.touches, LogEntry.ids] at ht hcr; omega
  · intro m hm
    show m.id < chanNext s c.id + 1
    rcases List.mem_append.mp hm with hm | hm
    · have := gc.fresh m hm; omega
    · simp at hm; rw [hm]; show chanNext s c.id < _; omega
  · show (c.messages ++ [chanMsg s c.id a o]).Pairwise _
    rw [List.pairwise_append]
    refine ⟨gc.sorted, by simp, ?_⟩
    intro x hx y hy
    simp at hy; rw [hy, hmid]; exact gc.fresh x hx
  · intro m hm
    rcases List.mem_append.mp hm with hm | hm
    · exact gc.inChat m hm
    · simp at hm; rw [hm]; rfl
  · intro id
    show (c.messages ++ [chanMsg s c.id a o]).find? (·.id == id) =
      lastMessage (c.log ++ [⟨chanPts s c.id + 1, 1, .newMessage (chanMsg s c.id a o)⟩]) id
    by_cases hid : id = c.nextId
    · rw [lastMessage_append_touch _ _ _ (by simp [LogEntry.touches, LogEntry.ids, hmid, hid])]
      rw [find?_append_new _ _ _ (fun x hx => by have := gc.fresh x hx; omega) (by rw [hmid, hid])]
      rfl
    · rw [lastMessage_append_other _ _ _ (by simp [LogEntry.touches, LogEntry.ids, hmid]; omega)]
      rw [find?_append_ne _ _ _ (by rw [hmid]; omega)]
      exact gc.record id

theorem good_editF {s : Server} {c : ChannelState} (hch : s.channel? c.id = some c) (gc : GoodChan c) {m : Nat}
    {message : Message}
    (hm : c.find m = some message) : GoodChan (editF s c.id m message c) := by
  have hmem := List.mem_of_find?_eq_some hm
  have hid0 : message.id = m := by simpa using List.find?_some hm
  have hr : (editedOf s message).id = m := hid0
  have exists0 : lastMessage c.log m ≠ none := by rw [← gc.record m, hm]; simp
  have idOf : ∀ x ∈ c.messages.map (fun (x : Message) => if x.id == m then editedOf s message else x),
      ∃ y ∈ c.messages, x.id = y.id ∧ x.chat = y.chat := by
    intro x hx
    obtain ⟨y, hy, rfl⟩ := List.mem_map.mp hx
    refine ⟨y, hy, ?_⟩
    split
    · rename_i h
      have : y.id = m := by simpa using h
      refine ⟨by rw [hr, this], ?_⟩
      show message.chat = y.chat
      rw [gc.inChat message hmem, gc.inChat y hy]
    · exact ⟨rfl, rfl⟩
  refine { toGoodLog := ?_, fresh := ?_, sorted := ?_, inChat := ?_, record := ?_ }
  · refine goodLog_append (s := c.asLog) (s' := (editF s c.id m message c).asLog) gc.toGoodLog rfl rfl
      (by show chanPts s c.id + 1 = c.pts + 1; simp [chanPts, hch]) Nat.zero_lt_one (Nat.le_refl _) ?_ ?_ ?_
    · intro x hx
      simp only [LogEntry.ids, hr, List.mem_singleton] at hx
      subst hx
      exact hid0 ▸ gc.fresh message hmem
    · intro x hcr; simp [LogEntry.creates] at hcr
    · intro x ht _
      have hx : x = m := by simp [LogEntry.touches, LogEntry.ids, hr] at ht; omega
      rw [hx]; exact exists0
  · intro x hx
    obtain ⟨y, hy, hid, _⟩ := idOf x hx
    rw [hid]; exact gc.fresh y hy
  · show (c.messages.map _).Pairwise _
    rw [List.pairwise_map]
    refine gc.sorted.imp_of_mem ?_
    intro a b ha hb hab
    split <;> split <;> simp_all
  · intro x hx
    obtain ⟨y, hy, _, hc⟩ := idOf x hx
    rw [hc]; exact gc.inChat y hy
  · intro id'
    show (c.messages.map fun (x : Message) => if x.id == m then editedOf s message else x).find? (·.id == id') =
      lastMessage (c.log ++ [⟨chanPts s c.id + 1, 1, .edit (editedOf s message)⟩]) id'
    by_cases hid : id' = m
    · subst hid
      rw [lastMessage_append_touch _ _ _ (by simp [LogEntry.touches, LogEntry.ids, hr])]
      rw [find?_replace_same _ _ _ hr]
      show (c.find id').map _ = _
      rw [hm]; rfl
    · rw [lastMessage_append_other _ _ _ (by simp [LogEntry.touches, LogEntry.ids, hr]; omega)]
      rw [find?_replace_other _ _ _ _ hr hid]
      exact gc.record id'

theorem good_deleteF {s : Server} {c : ChannelState} (hch : s.channel? c.id = some c) (gc : GoodChan c)
    {ids : Array Nat} (hr : deleteRefused s (.channel c.id) ids = false) : GoodChan (deleteF s c.id ids c) := by
  have hne : ids.toList ≠ [] := by
    intro h; unfold deleteRefused at hr; simp [h] at hr
  have inChat : ∀ x ∈ ids.toList, ∃ m ∈ c.messages, m.id = x := by
    intro x hx
    unfold deleteRefused at hr
    simp only [Bool.or_eq_false_iff, List.any_eq_false] at hr
    have := hr.2 x hx
    rw [message?_channel hch] at this
    cases h : c.find x with
    | none => simp [h] at this
    | some m => exact ⟨m, List.mem_of_find?_eq_some h, by simpa using List.find?_some h⟩
  refine { toGoodLog := ?_, fresh := ?_, sorted := ?_, inChat := ?_, record := ?_ }
  · refine goodLog_append (s := c.asLog) (s' := (deleteF s c.id ids c).asLog) gc.toGoodLog rfl rfl
      (by show chanPts s c.id + ids.size = c.pts + ids.size; simp [chanPts, hch]) ?_ (Nat.le_refl _) ?_ ?_ ?_
    · show 0 < ids.size
      rw [← Array.length_toList]; exact List.length_pos_iff.mpr hne
    · intro x hx
      simp only [LogEntry.ids] at hx
      obtain ⟨m, hm, hid⟩ := inChat x hx
      rw [← hid]; exact gc.fresh m hm
    · intro x hcr; simp [LogEntry.creates] at hcr
    · intro x ht _
      have hx : x ∈ ids.toList := by simpa [LogEntry.touches, LogEntry.ids] using ht
      obtain ⟨m, hm, hid⟩ := inChat x hx
      show lastMessage c.log x ≠ none
      rw [← gc.record]
      intro h
      have := List.find?_eq_none.mp h m hm
      simp [hid] at this
  · intro x hx; exact gc.fresh x (List.mem_filter.mp hx).1
  · exact gc.sorted.sublist List.filter_sublist
  · intro x hx; exact gc.inChat x (List.mem_filter.mp hx).1
  · intro x
    show (c.messages.filter fun (y : Message) => !ids.toList.contains y.id).find? (·.id == x) =
      lastMessage (c.log ++ [⟨chanPts s c.id + ids.size, ids.size, .delete (.channel c.id) ids⟩]) x
    by_cases hx : ids.toList.contains x = true
    · rw [lastMessage_append_touch _ _ _ (by simpa [LogEntry.touches, LogEntry.ids] using hx)]
      exact find?_filter_drop _ _ _ hx
    · have hxf : ids.toList.contains x = false := by simpa using hx
      rw [lastMessage_append_other _ _ _ (by simpa [LogEntry.touches, LogEntry.ids] using hxf)]
      rw [find?_filter_keep _ _ _ hxf]
      exact gc.record x

theorem good_delivered {c : ChannelState} (gc : GoodChan c) (d : Nat) : GoodChan { c with delivered := d } :=
  { toGoodLog := gc.toGoodLog, fresh := gc.fresh, sorted := gc.sorted, inChat := gc.inChat, record := gc.record }

/-! ### Reachable servers -/

theorem goodChannels_mutate {s : Server} (g : GoodChannels s) (m : Mutation) : GoodChannels (s.mutate m).1 := by
  cases hmc : m.isChannel
  · exact goodChannels_same g (mutate_channels_account s hmc)
  · have addCase : ∀ (cid : Nat) (a : Option Nat) (o : Bool), GoodChannels (s.addMessage (.channel cid) a o).1 :=
      fun cid a o => goodChannels_map g cid (addF s cid a o) (fun _ => rfl)
        (fun c hc hcid => by subst hcid; exact good_addF (channel?_of_mem g hc) (g.each c hc) _ _)
        (addMessage_channel s cid a o)
    cases m with
    | receive c u =>
      cases c with
      | channel cid =>
        show GoodChannels (s.receive (.channel cid) u).1
        unfold Server.receive
        split
        · exact g
        · exact addCase cid _ _
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | sendFromOtherDevice c =>
      cases c with
      | channel cid =>
        show GoodChannels (s.sendFromOtherDevice (.channel cid)).1
        unfold Server.sendFromOtherDevice
        split
        · exact g
        · split
          · unfold Server.receive
            split
            · exact g
            · exact addCase cid _ _
          · exact addCase cid _ _
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | edit c mid =>
      cases c with
      | channel cid =>
        show GoodChannels (s.edit (.channel cid) mid).1
        cases hm : s.message? (.channel cid) mid with
        | none => unfold Server.edit; rw [hm]; exact g
        | some message =>
          exact goodChannels_map g cid (editF s cid mid message) (fun _ => rfl)
            (fun c hc hcid => by
              subst hcid
              have hch := channel?_of_mem g hc
              exact good_editF hch (g.each c hc) (by rw [← message?_channel hch]; exact hm))
            (edit_channel s cid mid message hm)
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | delete c ids =>
      cases c with
      | channel cid =>
        show GoodChannels (s.delete (.channel cid) ids).1
        cases hr : deleteRefused s (.channel cid) ids
        · exact goodChannels_map g cid (deleteF s cid ids) (fun _ => rfl)
            (fun c hc hcid => by
              subst hcid
              exact good_deleteF (channel?_of_mem g hc) (g.each c hc) hr)
            (delete_channel s cid ids hr)
        · rw [delete_refused s _ ids hr]; exact g
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | clearHistory c =>
      cases c with
      | channel cid => show GoodChannels (s.clearHistory (.channel cid)).1; unfold Server.clearHistory; exact g
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | holdClock _ => simp [Mutation.isChannel, Mutation.chat?] at hmc

/-! ### The channels' ids never change -/

theorem ids_map {s s' : Server} (id : Nat) (F : ChannelState → ChannelState) (hid : ∀ c, (F c).id = c.id)
    (hcs : s'.channels = s.channels.map fun st => if st.id == id then F st else st) :
    s'.channels.map (·.id) = s.channels.map (·.id) := by
  rw [hcs, List.map_map]
  congr 1
  funext c; simp only [Function.comp]; split <;> simp [hid]

theorem mutate_ids (s : Server) (m : Mutation) : (s.mutate m).1.channels.map (·.id) = s.channels.map (·.id) := by
  cases hmc : m.isChannel
  · rw [mutate_channels_account s hmc]
  · have addCase : ∀ (cid : Nat) (a : Option Nat) (o : Bool),
        (s.addMessage (.channel cid) a o).1.channels.map (·.id) = s.channels.map (·.id) :=
      fun cid a o => ids_map cid (addF s cid a o) (fun _ => rfl) (addMessage_channel s cid a o)
    cases m with
    | receive c u =>
      cases c with
      | channel cid =>
        show (s.receive (.channel cid) u).1.channels.map _ = _
        unfold Server.receive
        split
        · rfl
        · exact addCase cid _ _
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | sendFromOtherDevice c =>
      cases c with
      | channel cid =>
        show (s.sendFromOtherDevice (.channel cid)).1.channels.map _ = _
        unfold Server.sendFromOtherDevice
        split
        · rfl
        · split
          · unfold Server.receive
            split
            · rfl
            · exact addCase cid _ _
          · exact addCase cid _ _
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | edit c mid =>
      cases c with
      | channel cid =>
        show (s.edit (.channel cid) mid).1.channels.map _ = _
        cases hm : s.message? (.channel cid) mid with
        | none => unfold Server.edit; rw [hm]
        | some message => exact ids_map cid (editF s cid mid message) (fun _ => rfl) (edit_channel s cid mid message hm)
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | delete c ids =>
      cases c with
      | channel cid =>
        show (s.delete (.channel cid) ids).1.channels.map _ = _
        cases hr : deleteRefused s (.channel cid) ids
        · exact ids_map cid (deleteF s cid ids) (fun _ => rfl) (delete_channel s cid ids hr)
        · rw [delete_refused s _ ids hr]
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | clearHistory c =>
      cases c with
      | channel cid => show (s.clearHistory (.channel cid)).1.channels.map _ = _; unfold Server.clearHistory; rfl
      | _ => simp [Mutation.isChannel, Mutation.chat?, Peer.isChannel] at hmc
    | holdClock _ => simp [Mutation.isChannel, Mutation.chat?] at hmc

theorem updateChannel_ids (s : Server) (id : Nat) (f : ChannelState → ChannelState) (hf : ∀ c, (f c).id = c.id) :
    (s.updateChannel id f).channels.map (·.id) = s.channels.map (·.id) :=
  ids_map id f hf rfl

theorem setDelivered_ids (s : Server) (c p : Nat) : (s.setDelivered c p).channels.map (·.id) = s.channels.map (·.id) :=
  updateChannel_ids s c _ (fun _ => rfl)

theorem noteDelivered_ids (s : Server) (c p : Nat) :
    (s.noteDelivered c p).channels.map (·.id) = s.channels.map (·.id) :=
  updateChannel_ids s c _ (fun _ => rfl)

/-! ### Delivery marks keep the channels' ids -/

def IdsKeep (s s' : Server) : Prop := s'.channels.map (·.id) = s.channels.map (·.id)

theorem IdsKeep.trans {a b c : Server} (h1 : IdsKeep a b) (h2 : IdsKeep b c) : IdsKeep a c := Eq.trans h2 h1

theorem ids_setDelivered_fold (s : Server) (l : List (Nat × Nat × ResetTop)) :
    IdsKeep s (l.foldl (fun server d => server.setDelivered d.1 d.2.1) s) := by
  induction l generalizing s with
  | nil => rfl
  | cons d rest ih => exact IdsKeep.trans (setDelivered_ids s d.1 d.2.1) (ih _)

theorem ids_dialog (s : Server) (chat : Peer) (top : Nat) : IdsKeep s (s.dialog chat top).server := by
  unfold Server.dialog; dsimp only; split
  · exact setDelivered_ids _ _ _
  · rfl

theorem ids_dialogsOf (s : Server) (chats : List Peer) : IdsKeep s (s.dialogsOf chats).server := by
  unfold Server.dialogsOf
  suffices ∀ (acc : Dialogs), IdsKeep s acc.server → IdsKeep s (chats.foldl Dialogs.add acc).server from
    this _ rfl
  induction chats with
  | nil => intro acc h; exact h
  | cons c rest ih =>
    intro acc h
    apply ih
    unfold Dialogs.add
    split
    · exact h
    · exact h.trans (ids_dialog _ _ 0)

theorem ids_channelDifference (s : Server) (l : Limits) (c p k : Nat) : IdsKeep s (s.channelDifference l c p k).server := by
  unfold Server.channelDifference; dsimp only; split
  · exact setDelivered_ids _ _ _
  · split
    · exact ids_dialog _ _ 0
    · exact noteDelivered_ids _ _ _

theorem ids_chAnswerOf {w : World} {r : SyncCore.Channels.Request} {s' : Server} {a : SyncCore.Channels.Answer Unit}
    (h : w.chAnswerOf r = some (s', a)) : IdsKeep w.server s' := by
  have hans : IdsKeep w.server (w.server.answer w.limits r.wire).1 := by
    cases r with
    | difference c p k => exact ids_channelDifference _ _ _ _ _
    | dialog c => exact ids_dialogsOf _ _
  unfold World.chAnswerOf at h
  dsimp only at h
  split at h
  · simp only [Option.some.injEq, Prod.mk.injEq] at h; obtain ⟨rfl, -⟩ := h; rfl
  · split at h
    · simp only [Option.some.injEq, Prod.mk.injEq] at h; obtain ⟨rfl, -⟩ := h; exact hans
    · split at h
      · simp only [Option.some.injEq, Prod.mk.injEq] at h; obtain ⟨rfl, -⟩ := h
        exact hans.trans (setDelivered_ids _ _ _)
      · cases h

theorem goodChannels_make {shape : Shape} (hnd : shape.chats.Nodup) (d : Nat) :
    GoodChannels (Server.make shape d) := by
  refine ⟨?_, ?_⟩
  · show ((shape.channels.map fun id => ({ id, pts := 1, delivered := 1, nextId := 1, log := [] } : ChannelState)).map
      (·.id)).Nodup
    rw [List.map_map]
    have : ((fun c : ChannelState => c.id) ∘ fun id => ({ id, pts := 1, delivered := 1, nextId := 1, log := [] } :
        ChannelState)) = fun id => id := rfl
    rw [this, List.map_id']
    have h2 : (shape.channels.map Peer.channel).Nodup := hnd.sublist (by unfold Shape.chats; exact List.sublist_append_right _ _)
    exact List.Pairwise.of_map _ (fun a b h hab => h (by rw [hab])) h2
  · intro c hc
    simp only [Server.make, List.mem_map] at hc
    obtain ⟨id, _, rfl⟩ := hc
    exact { toGoodLog := ⟨by simp [ChannelState.asLog], .nil 1, by simp [ChannelState.asLog],
              by simp [ChannelState.asLog], by simp [ChannelState.asLog]⟩,
            fresh := by simp, sorted := by simp, inChat := by simp,
            record := fun id => by simp [ChannelState.find, lastMessage] }

theorem goodChannels_of_reachable {shape : Shape} {s : Server} (hnd : shape.chats.Nodup) (h : ServerReachable shape s) :
    GoodChannels s := by
  induction h with
  | make d => exact goodChannels_make hnd d
  | mutate m _ ih => exact goodChannels_mutate ih m
  | setDelivered c p _ ih =>
    exact goodChannels_map ih c (fun st => { st with delivered := p }) (fun _ => rfl)
      (fun x hx _ => good_delivered (ih.each x hx) _) rfl
  | noteDelivered c p _ ih =>
    exact goodChannels_map ih c (fun st => { st with delivered := max st.delivered p }) (fun _ => rfl)
      (fun x hx _ => good_delivered (ih.each x hx) _) rfl

/-! ### The entry a channel's mutation appends -/

theorem addMessage_channel_entry (s : Server) (id : Nat) (a : Option Nat) (o : Bool) :
    (s.addMessage (.channel id) a o).2 = some ⟨chanPts s id + 1, 1, .newMessage (chanMsg s id a o)⟩ := by
  unfold Server.addMessage withEntry
  simp only [Server.takeId, Server.updateChat, Server.append, Server.updateChannel, Server.channel?, List.find?_map,
    Function.comp_def, apply_ite ChannelState.id, ite_self, chanPts, chanMsg, chanNext, Option.map_map]
  congr 3
  · cases hf : s.channels.find? (·.id == id) with
    | none => rfl
    | some v =>
      have hv : v.id = id := by simpa using List.find?_some hf
      simp [hv, Function.comp_def]

theorem edit_channel_entry (s : Server) (id m : Nat) (message : Message) (hm : s.message? (.channel id) m = some message) :
    (s.edit (.channel id) m).2 = some ⟨chanPts s id + 1, 1, .edit (editedOf s message)⟩ := by
  unfold Server.edit
  rw [hm]
  unfold withEntry
  simp only [Server.updateChat, Server.append, Server.updateChannel, Server.channel?, List.find?_map,
    Function.comp_def, apply_ite ChannelState.id, ite_self, chanPts, Option.map_map]
  congr 3
  cases hf : s.channels.find? (·.id == id) with
  | none => rfl
  | some v =>
    have hv : v.id = id := by simpa using List.find?_some hf
    simp [hv, Function.comp_def]

theorem delete_channel_entry (s : Server) (id : Nat) (ids : Array Nat) (hr : deleteRefused s (.channel id) ids = false) :
    (s.delete (.channel id) ids).2 = some ⟨chanPts s id + ids.size, ids.size, .delete (.channel id) ids⟩ := by
  unfold Server.delete; unfold deleteRefused at hr
  simp only [hr, Bool.false_eq_true, ↓reduceIte]
  unfold withEntry
  simp only [Server.updateChat, Server.append, Server.updateChannel, Server.channel?, List.find?_map,
    Function.comp_def, apply_ite ChannelState.id, ite_self, chanPts, Option.map_map]
  congr 3
  cases hf : s.channels.find? (·.id == id) with
  | none => rfl
  | some v =>
    have hv : v.id = id := by simpa using List.find?_some hf
    simp [hv, Function.comp_def]

theorem mem_onChannel {l : List ChannelState} {ch : ChannelState} (hch : ch ∈ l) {cid : Nat} (hid : ch.id = cid)
    (F : ChannelState → ChannelState) : F ch ∈ onChannel cid F l :=
  List.mem_map.mpr ⟨ch, hch, by simp [hid]⟩

theorem channel?_of_chat {s : Server} {cid : Nat} (h : (s.chat? (.channel cid)).isSome) :
    ∃ ch, s.channel? cid = some ch := by
  simp only [Server.chat?, Option.isSome_map] at h
  exact Option.isSome_iff_exists.mp h

/-- A channel's mutation appends its entry to that channel's log. -/
theorem mutate_channel_entry {s : Server} {m : Mutation} {cid : Nat} (hc : m.channel? = some cid) {e : LogEntry}
    (he : (s.mutate m).2 = some e) : ∃ ch ∈ (s.mutate m).1.channels, ch.id = cid ∧ e ∈ ch.log := by
  have addCase : ∀ (a : Option Nat) (o : Bool), (s.chat? (.channel cid)).isSome →
      (s.addMessage (.channel cid) a o).2 = some e →
      ∃ ch ∈ (s.addMessage (.channel cid) a o).1.channels, ch.id = cid ∧ e ∈ ch.log := by
    intro a o hchat he
    obtain ⟨ch, hch⟩ := channel?_of_chat hchat
    obtain ⟨hmem, hid⟩ := channel?_spec hch
    rw [addMessage_channel_entry] at he
    cases he
    rw [addMessage_channel]
    exact ⟨_, mem_onChannel hmem hid (addF s cid a o), hid, by simp [addF]⟩
  cases m with
  | receive c u =>
    cases c with
    | channel id =>
      simp [Mutation.channel?, Mutation.chat?] at hc; subst hc
      change (s.receive (.channel id) u).2 = some e at he
      show ∃ ch ∈ (s.receive (.channel id) u).1.channels, _
      unfold Server.receive at he ⊢
      split at he
      · cases he
      · rename_i hn
        rw [if_neg hn]
        exact addCase _ _ (Option.isSome_iff_ne_none.mpr (by simpa using hn)) he
    | _ => simp [Mutation.channel?, Mutation.chat?] at hc
  | sendFromOtherDevice c =>
    cases c with
    | channel id =>
      simp [Mutation.channel?, Mutation.chat?] at hc; subst hc
      change (s.sendFromOtherDevice (.channel id)).2 = some e at he
      show ∃ ch ∈ (s.sendFromOtherDevice (.channel id)).1.channels, _
      unfold Server.sendFromOtherDevice at he ⊢
      split at he
      · cases he
      · rename_i hn
        rw [if_neg hn]
        split at he
        · rename_i hb
          rw [if_pos hb]
          unfold Server.receive at he ⊢
          rw [if_neg hn] at he ⊢
          exact addCase _ _ (Option.isSome_iff_ne_none.mpr (by simpa using hn)) he
        · rename_i hb
          rw [if_neg hb]
          exact addCase _ _ (Option.isSome_iff_ne_none.mpr (by simpa using hn)) he
    | _ => simp [Mutation.channel?, Mutation.chat?] at hc
  | edit c mid =>
    cases c with
    | channel id =>
      simp [Mutation.channel?, Mutation.chat?] at hc; subst hc
      change (s.edit (.channel id) mid).2 = some e at he
      show ∃ ch ∈ (s.edit (.channel id) mid).1.channels, _
      cases hm : s.message? (.channel id) mid with
      | none => unfold Server.edit at he; rw [hm] at he; cases he
      | some message =>
        rw [edit_channel_entry s id mid message hm] at he
        cases he
        rw [edit_channel s id mid message hm]
        have hchat : (s.chat? (.channel id)).isSome := by
          unfold Server.message? Server.messagesOf at hm
          cases h : s.chat? (.channel id) with
          | none => rw [h] at hm; simp at hm
          | some _ => rfl
        obtain ⟨ch, hch⟩ := channel?_of_chat hchat
        obtain ⟨hmem, hid⟩ := channel?_spec hch
        exact ⟨_, mem_onChannel hmem hid (editF s id mid message), hid, by simp [editF]⟩
    | _ => simp [Mutation.channel?, Mutation.chat?] at hc
  | delete c ids =>
    cases c with
    | channel id =>
      simp [Mutation.channel?, Mutation.chat?] at hc; subst hc
      change (s.delete (.channel id) ids).2 = some e at he
      show ∃ ch ∈ (s.delete (.channel id) ids).1.channels, _
      cases hr : deleteRefused s (.channel id) ids
      · rw [delete_channel_entry s id ids hr] at he
        cases he
        rw [delete_channel s id ids hr]
        have hne : ids.toList ≠ [] := by intro h; unfold deleteRefused at hr; simp [h] at hr
        obtain ⟨x0, hx0⟩ := List.exists_mem_of_ne_nil _ hne
        have hsome : s.message? (.channel id) x0 ≠ none := by
          unfold deleteRefused at hr
          simp only [Bool.or_eq_false_iff, List.any_eq_false] at hr
          simpa using hr.2 x0 hx0
        have hchat : (s.chat? (.channel id)).isSome := by
          unfold Server.message? Server.messagesOf at hsome
          cases h : s.chat? (.channel id) with
          | none => rw [h] at hsome; simp at hsome
          | some _ => rfl
        obtain ⟨ch, hch⟩ := channel?_of_chat hchat
        obtain ⟨hmem, hid⟩ := channel?_spec hch
        exact ⟨_, mem_onChannel hmem hid (deleteF s id ids), hid, by simp [deleteF]⟩
      · rw [delete_refused s _ ids hr] at he; cases he
    | _ => simp [Mutation.channel?, Mutation.chat?] at hc
  | clearHistory c =>
    cases c with
    | channel id =>
      change (s.clearHistory (.channel id)).2 = some e at he
      unfold Server.clearHistory at he; simp [Peer.isChannel] at he
    | _ => simp [Mutation.channel?, Mutation.chat?] at hc
  | holdClock _ => simp [Mutation.channel?, Mutation.chat?] at hc

end Proofs
