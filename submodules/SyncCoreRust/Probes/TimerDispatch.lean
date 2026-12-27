import SyncCore.One.Step

open SyncCore SyncCore.One

private def domainOf : String → Option Domain
  | "account" => some .account
  | "channels" => some .channels
  | "chatList" => some .chatList
  | "history" => some .history
  | "topicList" => some .topicList
  | "readState" => some .readState
  | "outbox" => some .outbox
  | "priority" => some .priority
  | "refs" => some .refs
  | "counters" => some .counters
  | "refresh" => some .refresh
  | _ => none

private def domainText : Domain → String
  | .account => "account"
  | .channels => "channels"
  | .chatList => "chatList"
  | .history => "history"
  | .topicList => "topicList"
  | .readState => "readState"
  | .outbox => "outbox"
  | .priority => "priority"
  | .refs => "refs"
  | .counters => "counters"
  | .refresh => "refresh"

@[noinline, nospecialize]
private def invoke (f : α → β) (a : α) : β := f a

@[noinline, nospecialize]
private def invokeTwo (f : α → β → γ) (a : α) (b : β) : γ := f a b

@[noinline, nospecialize]
private def invokeThree (f : α → β → γ → δ) (a : α) (b : β) (c : γ) : δ := f a b c

private def timerEffect (domain : Domain) (token : Token) (millis : Nat) : MachineEffect Nat :=
  MachineEffect.of <| match domain with
  | .account => .account (.startTimer token millis)
  | .channels => .channels (.startTimer token millis)
  | .chatList => .chatList (.startTimer token millis)
  | .history => .history (.startTimer token millis)
  | .topicList => .topicList (.startTimer token millis)
  | .readState => .readState (.startTimer token millis)
  | .outbox => .outbox (.startTimer token millis)
  | .priority => .priority (.startTimer token millis)
  | .refs => .refs (.startTimer token millis)
  | .counters => .counters (.startTimer token millis)
  | .refresh => .refresh (.startTimer token millis)

private def ordinaryEffect (domain : Domain) (token : Token) : MachineEffect Nat :=
  match domain with
  | .account => .account (.waitBeforeReset token 2)
  | .channels => .channels (.readState token ⟨31⟩)
  | .chatList => .chatList (.cancel token)
  | .history => .history (.cancel token)
  | .topicList => .topicList (.cancel token)
  | .readState => .readState (.cancel token)
  | .outbox => .outbox (.cancel token)
  | .priority => .priority (.hold .background)
  | .refs => .refs (.cancel token)
  | .counters => .counters (.cancel token)
  | .refresh => .refresh (.send token .appConfiguration true)

private def ordinaryInput (domain : Domain) (token : Token) : Sync.Input Nat :=
  match domain with
  | .account => .account (.customDone token)
  | .channels => .channels (.committed token .applied)
  | .chatList => .chatList (.committed token .applied)
  | .history => .history (.committed token .applied)
  | .topicList => .topicList (.committed token .applied)
  | .readState => .readState (.committed token .applied)
  | .outbox => .outbox (.committed token)
  | .priority => .priority (.pending [])
  | .refs => .refs (.committed token .applied)
  | .counters => .counters (.committed token (.done [] []))
  | .refresh => .refresh (.failed token)

private def optText (value : Option Nat) : String := (value.map toString).getD "-"

private def classified (effect : MachineEffect Nat) : String :=
  match invoke MachineEffect.timer? effect with
  | some (domain, token, millis) => s!"{domainText domain}:{token.n}:{millis}"
  | none => "-"

private def inputText (input : Sync.Input Nat) : String :=
  s!"{domainText (inputDomain input)}:{optText ((invoke timerToken input).map (·.n))}"

private def postedText (posts : List (Posted Nat)) : String :=
  String.intercalate "," (posts.map fun p => s!"{inputText p.input}@{optText p.tag}")

private def headText (s : State Nat) : String :=
  match invoke State.head s with
  | some (.fired domain token) => s!"fire:{domainText domain}:{token.n}"
  | some (.made domain) => s!"made:{domainText domain}"
  | some (.posted tag) => s!"tag:{tag}"
  | some .launched => "launch"
  | none => "-"

private def timerText (timer : Timer) : String :=
  let clock := if timer.kind == .up then "up" else "conn"
  s!"{domainText timer.domain}:{timer.token.n}:{clock}:{timer.due}:{optText timer.wallAt}:{timer.seq}"

private def hole : ChatList.Hole := ⟨1, ⟨51, 9, 23⟩⟩
private def readKey : ReadState.Key := ⟨28, some 0⟩
private def counterKey : Counters.Key := ⟨52, none, .reaction⟩
private def refsKey : Refs.Key := ⟨61, .story⟩
private def draft : Outbox.Entry := ⟨⟨.drafts, .thread 7 none⟩, 8, 9⟩

private def effectText : Effect Nat → String
  | .wake up connected => s!"wake:{optText up}:{optText connected}"
  | .readStoredStateForStart => "readStore"
  | .more => "more"
  | .machine (.account (.waitBeforeReset token count)) => s!"waitReset:{token.n}:{count}"
  | .machine (.account (.startTimer token millis)) => s!"accountTimer:{token.n}:{millis}"
  | .machine (.chatList (.send token h)) => s!"chatList:{token.n}:{h.folder}/{h.index.timestamp}/{h.index.messageId}/{h.index.peer}"
  | .machine (.readState (.send token key (.push mark))) => s!"readState:{token.n}:{key.peer}/{optText key.thread}/{mark}"
  | .machine (.counters (.send token (.fill key low high))) => s!"counters:{token.n}:{key.peer}/{optText key.thread}/{low}/{high}"
  | .machine (.refs (.send token key request)) => s!"refs:{token.n}:{key.peer}/{request.gen}"
  | .machine (.refresh (.send token .appConfiguration hash)) => s!"refresh:{token.n}:{hash}"
  | .machine (.outbox (.send token entry)) => s!"outbox:{token.n}:{entry.first}/{entry.last}"
  | _ => "unexpected effect"

private def effectsText (effects : Array (Effect Nat)) : String :=
  String.intercalate "," (effects.toList.map effectText)

private def config (kind : Account.PolicyKind) : Config :=
  { kind, gapWaitMillis := 33, channelLimit := 100, capMillis := 19, refreshScalePerMille := 333 }

private def startup (kind : Account.PolicyKind) (clock : Clock) : State Nat :=
  invokeTwo State.takeClock (initial (config kind)) clock

private def nowAt (s : State Nat) (clock : Clock) (input : Input Nat) : Stepped Nat :=
  invokeThree State.step s clock input

private def snapshot (s : State Nat) : String :=
  let timers := String.intercalate "," (s.glue.timers.map timerText)
  let wake := invoke State.wakeAt s
  let delays := String.intercalate "," (s.glue.delayOf.map fun (_, token) => toString token.n)
  s!"T={timers}|P={postedText s.glue.pending}|B={postedText s.glue.beforeStart}|H={headText s}|D={delays}|W={optText wake.1}:{optText wake.2}|S={invoke State.settleTimers s}:{s.glue.holdStart}:{s.glue.timerSeq}"

private def absorbed (isDelay : Bool) : Stepped Nat :=
  let initial := startup .notificationExtension ⟨1000, 80, 7⟩
  let timer := fun d t ms => Effect.machine (timerEffect d ⟨t⟩ ms)
  let effects := #[
    .machine (ordinaryEffect .account ⟨6⟩), timer .account 17 6, timer .chatList 17 9,
    timer .channels 18 12, timer .history 19 4, timer .topicList 17 4, timer .readState 17 4,
    timer .refs 17 4, timer .counters 17 4, .more, timer .outbox 15 11, timer .priority 14 11,
    timer .refresh 17 9, timer .refresh 20 9, .machine (.outbox (.send ⟨20⟩ draft)),
    .machine (ordinaryEffect .refresh ⟨17⟩)
  ]
  let ran := if isDelay then some (.outbox (.added draft false)) else some (.outbox (.timerFired ⟨2⟩))
  invoke Stepped.withWake (invokeThree State.absorb initial ran effects)

private def observation (result : Stepped Nat) : String :=
  s!"{effectsText result.effects}|{snapshot result.state}"

private def gate : String := Id.run do
  let mut s := startup .mainApp ⟨10, 2, 0⟩
  for d in [.chatList, .account, .readState, .counters] do
    s := s.addTimer d ⟨9⟩ .up 4 none
  let due := nowAt s ⟨12, 4, 0⟩ (.host .wake)
  let started := nowAt due.state due.state.clock (.host (.storedStateRead true none))
  let run := nowAt started.state started.state.clock .run
  return s!"{observation due};{effectsText started.effects};{observation run}"

private def realTimers (drain : Bool) : String := Id.run do
  let clock : Clock := ⟨100, 50, 3⟩
  let mut state := startup .notificationExtension clock
  let mut effects : Array (Effect Nat) := #[]
  let events : List (Sync.Input Nat) := [
    .chatList (.wanted hole), .readState (.changed readKey 73), .counters (.jump counterKey 8 13),
    .refs (.wanted refsKey 9 true), .readState (.answered ⟨0⟩ (.failed .transient)),
    .counters (.answered ⟨0⟩ (.failed .transient)), .refs (.answered ⟨0⟩ (.failed .transient)),
    .chatList (.answered ⟨0⟩ .stale)
  ]
  for (event, tag) in events.zipIdx do
    let post := nowAt state clock (.post event tag)
    let ran := nowAt post.state clock .run
    effects := effects ++ ran.effects
    state := ran.state
  let posted := nowAt state ⟨500, 250, 3⟩ (.post (.account (.customDone ⟨99⟩)) 0)
  if !drain then return s!"{effectsText effects};{observation posted}"
  let mut result := posted
  for _ in List.range 5 do
    let ran := nowAt result.state result.state.clock .run
    result := { state := ran.state, effects := result.effects ++ ran.effects }
  return s!"{effectsText effects};{observation result}"

private def observe (arg : String) : Option String := do
  match arg.splitOn " " with
  | ["route", name, token, millis] =>
    let d ← domainOf name
    let t : Token := ⟨← token.toNat?⟩
    let ms ← millis.toNat?
    let input : Sync.Input Nat := invokeTwo timerInput d t
    return s!"{inputText input}|{inputText (ordinaryInput d t)}|{classified (timerEffect d t ms)}|{classified (ordinaryEffect d t)}"
  | ["absorb", "added"] => return observation (absorbed true)
  | ["absorb", "fired"] => return observation (absorbed false)
  | ["mixedWake"] =>
    let s := (absorbed true).state
    return observation (nowAt s ⟨1002, 84, 9⟩ (.host .wake))
  | ["gate"] => return gate
  | ["real", "pending"] => return realTimers false
  | ["real", "drain"] => return realTimers true
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
