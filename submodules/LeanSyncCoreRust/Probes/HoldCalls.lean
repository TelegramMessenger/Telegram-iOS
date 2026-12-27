import SyncCore.One.Step

open SyncCore SyncCore.One

private def flag : String → Option Bool
  | "1" => some true
  | "0" => some false
  | _ => none

private def opt (n : Option Nat) := (n.map toString).getD "-"

private def keyText (k : ReadState.Key) := s!"{k.peer}.{opt k.thread}"

private def refText (k : Refs.Key) :=
  s!"{(reprStr k.kind).replace "SyncCore.Refs.Kind." ""}.{k.peer}"

private def entryText (e : Outbox.Entry) (pull : Bool) :=
  s!"{(reprStr e.slot.tag).replace "SyncCore.Outbox.Tag." ""}.{e.first}.{e.last}.{pull}"

private def kind : String → Option Refs.Kind
  | "message" => some .message
  | "story" => some .story
  | "topic" => some .topic
  | "emoji" => some .emoji
  | "reply" => some .reply
  | _ => none

private def slot : String → Option Outbox.Slot
  | "emoji" => some ⟨.installedEmoji, .global⟩
  | "stickers" => some ⟨.installedStickers, .global⟩
  | "masks" => some ⟨.installedMasks, .global⟩
  | "locale" => some ⟨.localization, .global⟩
  | "gifs" => some ⟨.savedGifs, .global⟩
  | _ => none

private def posted : List String → Option (Sync.Input Nat)
  | ["start"] => some (.priority .chainStarted)
  | ["end"] => some (.priority .chainEnded)
  | ["idle"] => some (.priority .idle)
  | ["pending", c] => do return .priority (.pending [⟨← c.toNat?⟩])
  | ["timer", t] => do return .priority (.timerFired ⟨← t.toNat?⟩)
  | ["validate", p, t, m] => do
    let thread ← if t == "-" then some none else t.toNat?.map some
    return .readState (.validate ⟨← p.toNat?, thread⟩ (← m.toNat?))
  | ["ref", k, p, g, v] => do return .refs (.wanted ⟨← p.toNat?, ← kind k⟩ (← g.toNat?) (← flag v))
  | ["drop", k, p] => do return .refs (.dropped ⟨← p.toNat?, ← kind k⟩)
  | ["add", k, a, b, pull] => do return .outbox (.added ⟨← slot k, ← a.toNat?, ← b.toNat?⟩ (← flag pull))
  | ["remove", k] => do return .outbox (.removed (← slot k))
  | ["inputs", t, pts, qts, date, seq] => do
    let stored : AccountState := ⟨← pts.toNat?, ← qts.toNat?, ← date.toNat?, ← seq.toNat?⟩
    return .account (.pollInputs ⟨← t.toNat?⟩ ⟨some stored, none⟩)
  | ["empty", t, date, seq, h] => do
    return .account (.answered ⟨← t.toNat?⟩ (.differenceEmpty (← date.toNat?) (← seq.toNat?) (← h.toNat?)))
  | ["commit", t, reset] => do return .account (.committed ⟨← t.toNat?⟩ (.applied none (← flag reset)))
  | ["ended", t, taken] => do return .account (.chainEnded ⟨← t.toNat?⟩ (← flag taken))
  | _ => none

private def input : List String → Option (Input Nat)
  | ["run"] => some .run
  | ["launch"] => some (.host .launched)
  | ["enable"] => some (.host .refreshEnabled)
  | ["foreground"] => some (.host .foreground)
  | ["wake"] => some (.host .wake)
  | ["stored", b] => do return .host (.storedStateRead (← flag b) none)
  | ["page", c, rank, hole] => do return .host (.firstPage [⟨some ⟨← c.toNat?⟩, [← rank.toNat?]⟩] (← flag hole))
  | "owed" :: cs => do return .host (.owedResets ((← cs.mapM String.toNat?).map ChannelId.mk))
  | tag :: xs => do return .post (← posted xs) (← tag.toNat?)
  | _ => none

private def effect : Effect Nat → String
  | .more => "+"
  | .wake u c => s!"wake/{opt u}/{opt c}"
  | .readStoredStateForStart => "store"
  | .machine (.priority (.hold .background)) => "hold"
  | .machine (.priority (.release .background b)) => s!"release/{b}"
  | .machine (.priority (.status st)) => (reprStr st).replace "SyncCore.Priority.Status." ""
  | .refreshLaunched b => s!"launch/{b}"
  | .refreshHeld b => s!"refresh/{b}"
  | .released b => s!"done/{b}"
  | .machine (.refs (.send t k r)) => s!"ref/{t.n}/{refText k}/{r.gen}"
  | .machine (.refs (.cancel t)) => s!"cancel/{t.n}"
  | .machine (.readState (.send t k .validate)) => s!"validate/{t.n}/{keyText k}"
  | .machine (.outbox (.send t e)) => s!"out/{t.n}/{e.first}/{e.last}"
  | .machine (.channels (.readState t c)) => s!"channel/{t.n}/{c.id}"
  | .chainStarted => "chain"
  | .readFirstPage g => s!"page/{opt g}"
  | .chainEnded t b => s!"end/{t.n}/{b}"
  | .machine (.account (.readPollInputs t)) => s!"poll/{t.n}"
  | .machine (.account (.send t _)) => s!"send/{t.n}"
  | .machine (.account (.commit t _)) => s!"commit/{t.n}"
  | .machine (.account (.endChain t _)) => s!"finish/{t.n}"
  | .machine (.account (.status st)) => s!"account/{(reprStr st).replace "SyncCore.SyncStatus." ""}"
  | .reoffer (.readState k) => s!"R/{keyText k}"
  | .reoffer (.refs k) => s!"F/{refText k}"
  | .reoffer (.outbox e pull) => s!"O/{entryText e pull}"
  | _ => "other"

private def snapshot (s : State Nat) : String :=
  let g := s.glue
  let k := g.kept
  let p := s.sync.priority
  s!"{s.held}/{s.backgroundHeld}/{g.accountCatchingUp}/{opt g.resumeUntil}/{s.sync.refresh.held} Q{g.pending.length}.{g.beforeStart.length} K{k.channelEffects.length}.{k.readStates.length}.{k.refs.length}.{k.outbox.length}.{k.waitingForIdle.length} P{p.known}.{p.pending.length}"

private def observe (arg : String) : Option String := do
  let header :: steps := arg.splitOn ";" | none
  let [policy, gap, limit, cap, scale] := header.splitOn ":" | none
  let policy ← match policy with
    | "main" => some Account.PolicyKind.mainApp
    | "ext" => some Account.PolicyKind.notificationExtension
    | _ => none
  let mut s : State Nat := initial ⟨policy, ← gap.toNat?, ← limit.toNat?, ← cap.toNat?, ← scale.toNat?⟩
  let mut trace := #[]
  for step in steps do
    match step.splitOn ":" with
    | ["state"] => trace := trace.push (snapshot s)
    | fields =>
      let (clock, fields) ← match fields with
        | "at" :: w :: u :: c :: xs => do
          let clock : Clock := ⟨← w.toNat?, ← u.toNat?, ← c.toNat?⟩
          some (clock, xs)
        | _ => some (s.clock, fields)
      let r := s.step clock (← input fields)
      s := r.state
      trace := trace.push ("[" ++ String.intercalate "," (r.effects.toList.map effect) ++ "]")
  return String.intercalate "|" trace.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    let some value := observe arg | throw (IO.userError arg)
    IO.println value
