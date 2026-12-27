import SyncCore.One.Step

open SyncCore SyncCore.One

private def config (kind : Account.PolicyKind) : Config :=
  { kind, gapWaitMillis := 70, channelLimit := 37, capMillis := 100 }

private def tick (s : State Nat) (input : Input Nat) : Stepped Nat := s.step s.clock input

private def post (s : State Nat) (input : Sync.Input Nat) : Stepped Nat := tick s (.post input 0)

private def run (s : State Nat) : Stepped Nat := tick s .run

private def feed (s : State Nat) (input : Sync.Input Nat) : Stepped Nat := run (post s input).state

private def atConnected (s : State Nat) (connected : Nat) : Stepped Nat :=
  s.step {s.clock with connected} (.host .wake)

private def atUptime (s : State Nat) (up : Nat) : Stepped Nat :=
  s.step {s.clock with up} (.host .wake)

private def held : State Nat :=
  let s : State Nat := initial (config .mainApp)
  let stored := tick s (.host (.storedStateRead true none))
  let connected := tick stored.state (.host (.connected true))
  let launched := tick connected.state (.host .launched)
  (run (run launched.state).state).state

private def textOpt (x : Option Nat) : String := (x.map toString).getD "-"

private def join (xs : List String) : String := String.intercalate "," xs

private def slotText (s : Outbox.Slot) : String :=
  match s.tag, s.key with
  | .drafts, .thread p t => s!"draft/{p}/{textOpt t}"
  | .installedStickers, .global => "stickers"
  | .installedMasks, .global => "masks"
  | .installedEmoji, .global => "emoji"
  | _, _ => "other"

private def entryText (e : Outbox.Entry) : String := s!"{slotText e.slot}/{e.first}..{e.last}"

private def drafts (thread : Option Nat) (index : Nat) : Outbox.Entry :=
  ⟨⟨.drafts, .thread 77 thread⟩, index, index⟩

private def installing (tag : Outbox.Tag) (index : Nat) : Outbox.Entry :=
  ⟨⟨tag, .global⟩, index, index⟩

private def history (dir : History.Direction) (validate : Bool) : History.Entry :=
  { key := ⟨17, some 0, 2⟩, direction := dir, count := 4, shape := { validates := validate } }

private def historyText (entry : History.Entry) : String :=
  let direction := match entry.direction with
    | .range a b => s!"range/{a}/{b}"
    | .around a => s!"around/{a}"
  s!"{entry.key.peer}/{textOpt entry.key.thread}/{entry.key.space}/{direction}/{entry.count}/{entry.shape.validates}"

private def refText (k : Refs.Key) : String :=
  let tag := match k.kind with
    | .reply => "reply"
    | .message => "message"
    | .story => "story"
    | .topic => "topic"
    | .emoji => "emoji"
  s!"{tag}/{k.peer}"

private def effectText : Effect Nat → String
  | .more => "more"
  | .wake up conn => s!"wake/{textOpt up}/{textOpt conn}"
  | .machine (.outbox (.send t e)) => s!"out/{t.n}/{entryText e}"
  | .machine (.outbox (.cancel t)) => s!"cancel/{t.n}"
  | .machine (.channels (.readState t c)) => s!"read/{t.n}/{c.id}"
  | .machine (.history (.send t e _)) => s!"history/{t.n}/{historyText e}"
  | .machine (.account (.status .idle)) => "account-idle"
  | .machine (.account (.send t _)) => s!"account-send/{t.n}"
  | .machine (.account (.commit t _)) => s!"account-commit/{t.n}"
  | .machine (.account (.endChain t _)) => s!"account-end/{t.n}"
  | .chainEnded t taken => s!"chain-ended/{t.n}/{taken}"
  | .readFirstPage chain => s!"first-page/{textOpt chain}"
  | .machine (.priority (.status .idle)) => "priority-idle"
  | .machine (.priority (.hold .background)) => "hold"
  | .machine (.priority (.release .background cap)) => s!"release/{cap}"
  | .released capped => s!"released/{capped}"
  | .reoffer (.history _ e) => s!"again-history/{historyText e}"
  | .reoffer (.readState k) => s!"again-read/{k.peer}/{textOpt k.thread}"
  | .reoffer (.refs k) => s!"again-ref/{refText k}"
  | .reoffer (.outbox e pull) => s!"again-out/{entryText e}/{pull}"
  | _ => "other"

private def effectTrace (r : Stepped Nat) : String :=
  let effects := join (r.effects.toList.map effectText)
  if effects.isEmpty then "-" else effects

private def outboxSnapshot (s : State Nat) : String :=
  let timers := join (s.glue.timers.filterMap fun timer =>
    match timer.domain with
    | .outbox => some s!"out/{timer.token.n}/{timer.due}"
    | .channels => some s!"channel/{timer.token.n}/{timer.due}"
    | _ => none)
  let delays := join (s.glue.delayOf.map fun (slot, token) => s!"{slotText slot}/{token.n}")
  let queued := join (s.glue.pending.filterMap fun p => match p.input with
    | .outbox (.timerFired t) => some (toString t.n)
    | _ => none)
  s!"T[{timers}] D[{delays}] Q[{queued}]"

private def traceFlush (r : Stepped Nat) : String := s!"{effectTrace r} {outboxSnapshot r.state}"

private def flushFlow : List String :=
  let s : State Nat := initial (config .notificationExtension)
  let a := feed s (.outbox (.added (drafts none 10) false))
  let b := feed a.state (.outbox (.added (drafts (some 0) 20) false))
  let c := feed b.state (.outbox (.added (drafts (some 5) 30) false))
  let flushed := tick c.state (.host (.outboxFlush [(drafts (some 5) 30).slot, (drafts (some 0) 20).slot, (drafts (some 5) 30).slot]))
  let first := run flushed.state
  let second := run first.state
  let failed := feed second.state (.outbox (.answered ⟨3⟩ (.failed .transient)))
  let flushedAgain := tick failed.state (.host (.outboxFlush [(drafts (some 0) 20).slot]))
  let retryDue := atUptime flushedAgain.state 200
  let retry := run retryDue.state
  let ordinaryDue := atUptime retry.state 2000
  let ordinary := run ordinaryDue.state
  [c, flushed, first, second, failed, flushedAgain, retryDue, retry, ordinaryDue, ordinary].map traceFlush

private def orphanFlow : List String :=
  let s : State Nat := initial (config .notificationExtension)
  let live := feed s (.outbox (.added (drafts none 10) false))
  let g := live.state.glue
  let selected := (drafts none 10).slot
  let sibling := (drafts (some 0) 20).slot
  let withMissing : State Nat := {live.state with glue := {g with
    timers := g.timers ++ [⟨.channels, ⟨9⟩, .up, 3000, none, 1⟩],
    delayOf := [(selected, ⟨9⟩)] ++ g.delayOf ++ [(sibling, ⟨9⟩)]}}
  let first := tick withMissing (.host (.outboxFlush [selected]))
  let second := run first.state
  let third := tick second.state (.host (.outboxFlush [sibling]))
  [first, second, third].map traceFlush

private def outboxKept (s : State Nat) : String :=
  let kept := s.glue.kept
  let entries := fun xs : List (Outbox.Entry × Bool) =>
    join (xs.map fun (e, pull) => s!"{entryText e}/{pull}")
  s!"B[{entries kept.outbox}] I[{entries kept.waitingForIdle}] A{s.glue.accountCatchingUp}"

private def traceHold (r : Stepped Nat) : String := s!"{effectTrace r} {outboxKept r.state}"

private def outboxHoldFlow : List String :=
  let released := run (atConnected held 100).state
  let stickers := post released.state (.outbox (.added (installing .installedStickers 10) false))
  let masks := post stickers.state (.outbox (.added (installing .installedMasks 20) true))
  let holding := feed masks.state (.priority .chainStarted)
  let laterSticker := post holding.state (.outbox (.added (installing .installedStickers 11) true))
  let emoji := post laterSticker.state (.outbox (.added (installing .installedEmoji 30) false))
  let draft := post emoji.state (.outbox (.added (drafts none 40) true))
  let thread := post draft.state (.outbox (.added (drafts (some 0) 50) true))
  let removeSticker := feed thread.state (.outbox (.removed (installing .installedStickers 0).slot))
  let removeThread := feed removeSticker.state (.outbox (.removed (drafts (some 0) 0).slot))
  let again := run (atConnected removeThread.state 200).state
  let stored : AccountState := ⟨40, 7, 1000, 12⟩
  let inputs := feed again.state (.account (.pollInputs ⟨0⟩ ⟨some stored, none⟩))
  let answered := feed inputs.state (.account (.answered ⟨1⟩ (.differenceEmpty 1001 13 91)))
  let committed := feed answered.state (.account (.committed ⟨2⟩ (.applied none false)))
  let idle := feed committed.state (.account (.chainEnded ⟨3⟩ false))
  [released, masks, holding, thread, removeSticker, removeThread, again, inputs, answered, committed, idle].map traceHold

private def keptHistory (s : State Nat) : String :=
  join (s.glue.kept.history.map (fun (_, entry) => historyText entry))

private def historyHoldFlow : List String :=
  let first := history (.range 11 10) false
  let differentShape := history (.range 11 10) true
  let differentDirection := history (.around 10) false
  let a := post held (.history (.wanted .preload first))
  let duplicate := post a.state (.history (.wanted .preload first))
  let b := post duplicate.state (.history (.wanted .preload differentShape))
  let c := post b.state (.history (.wanted .preload differentDirection))
  let withdrawn := post c.state (.history (.unwanted .preload differentShape))
  let repeated := feed withdrawn.state (.history (.unwanted .preload differentShape))
  let visible := feed repeated.state (.history (.wanted .view first))
  let released := run (atConnected visible.state 100).state
  [c, withdrawn, repeated, visible, released].map fun r => s!"{effectTrace r} H[{keptHistory r.state}]"

private def channelsHeld (s : State Nat) : String :=
  join (s.glue.kept.channelEffects.filterMap fun
    | .readState token channel => some s!"{token.n}/{channel.id}"
    | _ => none)

private def channelHoldFlow : List String :=
  let wanted := tick held (.host (.owedResets [⟨13⟩, ⟨21⟩, ⟨34⟩]))
  let queued := run wanted.state
  let opened := feed queued.state (.channels (.opened ⟨55⟩))
  let newPage := tick opened.state (.host (.firstPage [⟨some ⟨13⟩, [1]⟩, ⟨some ⟨34⟩, [3]⟩] true))
  let returned := run newPage.state
  let released := run (atConnected returned.state 100).state
  [queued, opened, newPage, returned, released].map fun r => s!"{effectTrace r} C[{channelsHeld r.state}]"

private def sortedRelease : String :=
  let reads : List ReadState.Key := [⟨8, some 9⟩, ⟨8, some 0⟩, ⟨9, none⟩, ⟨8, none⟩, ⟨8, some 0⟩]
  let s := reads.foldl (fun s key => (post s (.readState (.validate key 11))).state) held
  let refs : List Refs.Key := [⟨3, .topic⟩, ⟨9, .message⟩, ⟨7, .reply⟩, ⟨4, .reply⟩, ⟨0, .emoji⟩, ⟨3, .topic⟩]
  let s := refs.foldl (fun s key => (feed s (.refs (.wanted key 3 false))).state) s
  let s := (feed s (.refs (.dropped ⟨9, .message⟩))).state
  let released := run (atConnected s 100).state
  effectTrace released

private def foregroundFlow : List String :=
  let s : State Nat := initial (config .notificationExtension)
  let s := s.addTimer .refresh ⟨8⟩ .up 1250 (some 950)
  let s := s.addTimer .refresh ⟨2⟩ .up 1100 (some 1240)
  let s := s.addTimer .refresh ⟨3⟩ .up 1060 (some 1750)
  let s := s.addTimer .channels ⟨9⟩ .up 1300 none
  let s := s.addTimer .refresh ⟨11⟩ .connected 75 none
  let initialWake := s.step ⟨800, 1000, 50⟩ (.host .wake)
  let foreground := initialWake.state.step ⟨1200, 1010, 51⟩ (.host .foreground)
  let repeatForeground := tick foreground.state (.host .foreground)
  let due := atUptime repeatForeground.state 1050
  [initialWake, foreground, repeatForeground, due].map fun r =>
    let timers := join (r.state.glue.timers.map fun t => s!"{t.token.n}/{t.due}/{textOpt t.wallAt}")
    let queue := join (r.state.glue.pending.filterMap fun p => match p.input with
      | .refresh (.timerFired t) => some (toString t.n)
      | _ => none)
    s!"{effectTrace r} T[{timers}] Q[{queue}]"

private def observe (arg : String) : Option String :=
  match arg with
  | "flush" => some (String.intercalate " | " flushFlow)
  | "orphan" => some (String.intercalate " | " orphanFlow)
  | "outbox-hold" => some (String.intercalate " | " outboxHoldFlow)
  | "history-hold" => some (String.intercalate " | " historyHoldFlow)
  | "channel-hold" => some (String.intercalate " | " channelHoldFlow)
  | "sorted-release" => some sortedRelease
  | "foreground" => some (String.intercalate " | " foregroundFlow)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some observation := observe arg | throw (IO.userError arg)
    IO.println observation
