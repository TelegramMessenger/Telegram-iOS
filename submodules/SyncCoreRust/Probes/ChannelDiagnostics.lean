import SyncCore.Channels.Step

open SyncCore SyncCore.Channels

private def token : Token := ⟨17⟩
private def otherToken : Token := ⟨18⟩
private def channel : ChannelId := ⟨31⟩
private def otherChannel : ChannelId := ⟨44⟩
private def stored : ChannelState := ⟨50, some 0⟩
private def advanced : ChannelState := ⟨54, some 14⟩
private def request : Request := .difference channel 50 73
private def message : MessageRecord Nat := ⟨⟨.channel channel, 12⟩, 101, some 103, 71⟩
private def earlier : MessageRecord Nat := ⟨⟨.channel channel, 9⟩, 99, none, 70⟩
private def deletion : UpdateRecord Nat := ⟨some ⟨54, 2⟩, .delete #[12, 9, 12], 81⟩
private def revision : UpdateRecord Nat := ⟨none, .edit message, 82⟩
private def difference : Answer Nat := .difference 54 false (some 0) #[message, earlier] #[deletion, revision] 91
private def tooLong : Answer Nat := .tooLong none (some 0) (some 7) #[earlier] 92
private def dialog : Answer Nat := .dialog (some 0) none #[message] 93
private def group : ChannelGroup Nat := .updates channel (some stored) true #[deletion, revision]
private def gap : ChannelGroup Nat := .tooLong channel none false (some 0)
private def writePlan : WritePlan Nat :=
  ⟨.tooLong, channel, some stored, #[91, 92, 91], #[message, earlier], #[deletion, revision], some none, advanced⟩

private def channelRow : Channel Nat :=
  { stored := some stored, running := some (.retry token request (some stored) 3),
    held := #[deletion], sources := #[91, 90], wantPoll := true, wantReset := false,
    reachable := true, watchers := 2, viewWant := true, viewOnly := false,
    timeout := 7, viewTimer := some otherToken, excluded := false }

private def channelState : State Nat :=
  ⟨{ limit := 73, kind := .notificationExtension }, [(channel, channelRow)], [otherChannel, channel], 19⟩

private def inputs : List (String × Input Nat) :=
  [("push", .pushed group 99), ("gap", .pushed gap 98),
   ("reset", .resetAsked [otherChannel, channel, otherChannel] true),
   ("sighted", .sighted channel), ("watched", .watched channel),
   ("unwatched", .unwatched channel), ("opened", .opened channel),
   ("change", .storeChanged channel (some stored)), ("read", .stateRead token none),
   ("answer", .answered token request difference), ("applied", .committed token .applied),
   ("rejected", .committed token (.rejected (some stored))), ("timer", .timerFired otherToken)]

private def effects : List (String × Effect Nat) :=
  [("read", .readState token channel), ("send", .send token request),
   ("dialog", .send token (.dialog otherChannel)), ("commit", .commit otherToken writePlan),
   ("timer", .startTimer token 600), ("settled", .resetsSettled)]

private def answers : List (String × Answer Nat) :=
  [("difference", difference), ("long", tooLong), ("dialog", dialog), ("unavailable", .unavailable),
   ("transient", .failed .transient), ("flood", .failed (.floodWait 7)),
   ("definite", .failed (.definite 403 "CHANNEL_PRIVATE"))]

private def operations : List (String × Running) :=
  [("read", .read token true), ("request", .request token request (some stored) 2),
   ("retry", .retry token (.dialog otherChannel) none 3),
   ("push", .commit token advanced (.push true)),
   ("difference", .commit token advanced (.difference false)),
   ("long", .commit token advanced .tooLong), ("reset", .commit token advanced .reset)]

private def inputVariants : List (Input Nat) :=
  inputs.map Prod.snd ++
    [.pushed group 100, .pushed gap 99, .pushed (.updates channel (some stored) false #[deletion, revision]) 99,
     .resetAsked [channel, otherChannel, otherChannel] true, .resetAsked [otherChannel, channel, otherChannel] false,
     .sighted otherChannel, .watched otherChannel, .unwatched otherChannel, .opened otherChannel,
     .storeChanged otherChannel (some stored), .storeChanged channel none,
     .stateRead otherToken none, .stateRead token (some stored),
     .answered otherToken request difference, .answered token (.difference channel 50 74) difference,
     .answered token request (.difference 54 false none #[message, earlier] #[deletion, revision] 91),
     .committed otherToken .applied, .committed token (.rejected none),
     .timerFired token]

private def effectVariants : List (Effect Nat) :=
  effects.map Prod.snd ++
    [.readState otherToken channel, .readState token otherChannel, .send otherToken request,
     .send token (.difference channel 50 74), .commit token writePlan,
     .commit otherToken { writePlan with hole := none },
     .commit otherToken { writePlan with hole := some (some 0) },
     .commit otherToken { writePlan with sources := #[92, 91, 91] },
     .commit otherToken { writePlan with updates := #[revision, deletion] },
     .startTimer otherToken 600, .startTimer token 800]

private def answerVariants : List (Answer Nat) :=
  answers.map Prod.snd ++
    [.difference 55 false (some 0) #[message, earlier] #[deletion, revision] 91,
     .difference 54 true (some 0) #[message, earlier] #[deletion, revision] 91,
     .difference 54 false none #[message, earlier] #[deletion, revision] 91,
     .difference 54 false (some 0) #[earlier, message] #[deletion, revision] 91,
     .difference 54 false (some 0) #[message, earlier] #[revision, deletion] 91,
     .difference 54 false (some 0) #[message, earlier] #[deletion, {revision with kind := .edit {message with editDate := none}}] 91,
     .difference 54 false (some 0) #[message, earlier] #[deletion, revision] 90,
     .tooLong (some 0) (some 0) (some 7) #[earlier] 92, .tooLong none none (some 7) #[earlier] 92,
     .tooLong none (some 0) none #[earlier] 92, .tooLong none (some 0) (some 7) #[] 92,
     .tooLong none (some 0) (some 7) #[earlier] 93, .dialog none none #[message] 93,
     .dialog (some 0) (some 0) #[message] 93, .dialog (some 0) none #[earlier] 93,
     .dialog (some 0) none #[message] 94, .failed (.floodWait 8),
     .failed (.definite 400 "CHANNEL_PRIVATE"), .failed (.definite 403 "CHANNEL_INVALID")]

private def operationVariants : List Running :=
  operations.map Prod.snd ++
    [.read token false, .read otherToken true,
     .request otherToken request (some stored) 2, .request token (.dialog channel) (some stored) 2,
     .request token request none 2, .request token request (some stored) 3,
     .retry otherToken (.dialog otherChannel) none 3, .retry token request none 3,
     .retry token (.dialog otherChannel) (some stored) 3, .retry token (.dialog otherChannel) none 4,
     .commit otherToken advanced .reset, .commit token stored .reset,
     .commit token advanced (.push false), .commit token advanced (.difference true)]

private def rowVariants : List (Channel Nat) :=
  [channelRow,
   { channelRow with stored := none }, { channelRow with running := none },
   { channelRow with held := #[revision] }, { channelRow with sources := #[90, 91] },
   { channelRow with wantPoll := false }, { channelRow with wantReset := true },
   { channelRow with reachable := false }, { channelRow with watchers := 1 },
   { channelRow with viewWant := false }, { channelRow with viewOnly := true },
   { channelRow with timeout := 0 }, { channelRow with viewTimer := none },
   { channelRow with excluded := true }]

private def stateVariants : List (State Nat) :=
  let channels := [(otherChannel, {}), (channel, channelRow)]
  [channelState,
   { channelState with policy := { limit := 74, kind := .notificationExtension } },
   { channelState with policy := { limit := 73 } },
   { channelState with channels := [(channel, {channelRow with watchers := 0})] },
   { channelState with channels := channels }, { channelState with channels := channels.reverse },
   { channelState with accountAsked := [channel, otherChannel] },
   { channelState with accountAsked := [channel] },
   { channelState with nextToken := 20 }]

@[noinline, nospecialize]
private def equalityRows [DecidableEq α] (variants : List α) : String :=
  String.intercalate "/" (variants.map fun lhs =>
    String.intercalate "," (variants.zipIdx.filterMap fun (rhs, index) =>
      if lhs = rhs then some (toString index) else none))

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

private def stepped : Stepped Nat := ⟨channelState, #[.startTimer token 600, .resetsSettled]⟩

private def sequence : Sequenced Nat := ⟨54, true, #[revision, deletion]⟩

private def observe (arg : String) : Option String := do
  match arg.splitOn ":" with
  | ["input", name] => return render (← inputs.lookup name)
  | ["effect", name] => return render (← effects.lookup name)
  | ["answer", name] => return render (← answers.lookup name)
  | ["running", name] => return render (← operations.lookup name)
  | ["state"] => return render channelState
  | ["row"] => return render channelRow
  | ["stepped"] => return render stepped
  | ["sequence"] => return render sequence
  | ["hole", "none"] => return render { writePlan with origin := .push, hole := none }
  | ["hole", "whole"] => return render writePlan
  | ["hole", "zero"] => return render { writePlan with origin := .reset, hole := some (some 0) }
  | ["hole", "top"] => return render { writePlan with origin := .difference, hole := some (some 12) }
  | ["eq", "input"] => return equalityRows inputVariants
  | ["eq", "effect"] => return equalityRows effectVariants
  | ["eq", "answer"] => return equalityRows answerVariants
  | ["eq", "running"] => return equalityRows operationVariants
  | ["eq", "row"] => return equalityRows rowVariants
  | ["eq", "state"] => return equalityRows stateVariants
  | ["eq", "stepped"] =>
    return equalityRows [stepped, { stepped with state := {channelState with nextToken := 20} },
      { stepped with effects := #[.resetsSettled, .startTimer token 600] },
      { stepped with effects := #[.startTimer token 600] }]
  | ["eq", "sequence"] =>
    return equalityRows [sequence, { sequence with pts := 55 }, { sequence with afterHole := false },
      { sequence with kept := #[deletion, revision] }, { sequence with kept := #[revision] }]
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some observation := observe arg | throw (IO.userError arg)
    IO.println observation
