import SyncCore.Channels.Host

open SyncCore SyncCore.Channels SyncCore.Channels.Host

@[noinline, nospecialize]
private def extract {α β : Type} [Inhabited β] {P : Nat → Type} (idx : α → Nat)
    (f : (n : Nat) → (v : α) → n = idx v → P n → β)
    (n : Nat) (v : α) (g : P n) : β :=
  if h : n = idx v then f n v h g else default

@[noinline, nospecialize]
private def pair (f : α → β → γ) (x : α) (y : β) := f x y

@[noinline, nospecialize]
private def same [DecidableEq α] (x y : α) := decide (x = y)

@[noinline, nospecialize]
private def fallback [Inhabited α] (x : Option α) := x.getD default

private def requestText (r : Request) : String :=
  if r.ctorIdx == 0 then
    extract Request.ctorIdx (@Request.ctorElim (fun _ => String)) 0 r <| PULift.up fun id pts limit => s!"diff/{id.id}/{pts}/{limit}"
  else if r.ctorIdx == 1 then
    extract Request.ctorIdx (@Request.ctorElim (fun _ => String)) 1 r <| PULift.up fun id => s!"dialog/{id.id}"
  else "unknown"

private def originText (o : PlanOrigin) : String :=
  if o.ctorIdx == 1 then extract PlanOrigin.ctorIdx (@PlanOrigin.ctorElim (fun _ => String)) 1 o <| PULift.up "difference"
  else if o.ctorIdx == 2 then extract PlanOrigin.ctorIdx (@PlanOrigin.ctorElim (fun _ => String)) 2 o <| PULift.up "hole"
  else "other"

private def effectText (e : Effect H) : String :=
  if e.ctorIdx == 0 then
    extract Effect.ctorIdx (@Effect.ctorElim H (fun _ => String)) 0 e <| PULift.up fun t id => s!"read/{t.n}/{id.id}"
  else if e.ctorIdx == 1 then
    extract Effect.ctorIdx (@Effect.ctorElim H (fun _ => String)) 1 e <| PULift.up fun t r => s!"send/{t.n}/{requestText r}"
  else if e.ctorIdx == 2 then
    extract Effect.ctorIdx (@Effect.ctorElim H (fun _ => String)) 2 e <| PULift.up fun t p =>
      s!"write/{t.n}/{originText p.origin}/{p.channel.id}/{p.state.pts}/{p.hole.join.getD 0}"
  else if e.ctorIdx == 3 then
    extract Effect.ctorIdx (@Effect.ctorElim H (fun _ => String)) 3 e <| PULift.up fun t ms => s!"delay/{t.n}/{ms}"
  else "settled"

private def runningText (r : Running) : String :=
  if r.ctorIdx == 2 then
    extract Running.ctorIdx (@Running.ctorElim (fun _ => String)) 2 r <| PULift.up fun t req basis n =>
      s!"retry/{t.n}/{requestText req}/{(basis.map (·.pts)).getD 0}/{n}"
  else if r.ctorIdx == 3 then
    extract Running.ctorIdx (@Running.ctorElim (fun _ => String)) 3 r <| PULift.up fun t planned after =>
      let again := if after.ctorIdx == 1 then
        extract After.ctorIdx (@After.ctorElim (fun _ => Bool)) 1 after <| PULift.up (fun (again : Bool) => again)
        else false
      s!"commit/{t.n}/{planned.pts}/{planned.invalidated.getD 0}/{again}"
  else s!"busy/{r.token.n}"

private def replyText (i : Input Nat) : String :=
  if i.ctorIdx == 8 then
    extract Input.ctorIdx (@Input.ctorElim Nat (fun _ => String)) 8 i <| PULift.up fun t req a =>
      let payload := if a.ctorIdx == 0 then
        extract Answer.ctorIdx (@Answer.ctorElim Nat (fun _ => String)) 0 a <| PULift.up fun pts final timeout _ _ src =>
          s!"{pts}/{final}/{timeout.getD 0}/{src}"
        else if a.ctorIdx == 1 then
          extract Answer.ctorIdx (@Answer.ctorElim Nat (fun _ => String)) 1 a <| PULift.up fun pts top timeout _ src =>
            s!"{pts.getD 0}/{top.getD 0}/{timeout.getD 0}/{src}"
        else "unknown"
      s!"{t.n}/{requestText req}/{payload}"
  else "unknown"

private def poll (a : Answer Nat) : String := Id.run do
  let group : ChannelGroup Nat := .tooLong ⟨31⟩ (some ⟨90, some 71⟩) true (some 91)
  let hint := if group.ctorIdx == 1 then
    extract ChannelGroup.ctorIdx (@ChannelGroup.ctorElim Nat (fun _ => String)) 1 group <| PULift.up fun id stored reachable pts =>
      s!"{id.id}/{reachable}/{pts.getD 0}/{pair pastHint stored pts}"
    else "unknown"
  let first := (initial {limit := 8}).step (.pushed group 20)
  let sent := first.state.step (.stateRead ⟨0⟩ (some ⟨92, some 71⟩))
  let input := Input.answered ⟨1⟩ (.difference ⟨31⟩ 92 8) a
  let result := sent.state.step input
  let c := result.state.get ⟨31⟩
  let events := (first.effects ++ sent.effects ++ result.effects).toList.map effectText
  return String.intercalate "|" ([hint, replyText input] ++ events ++ [(c.running.map runningText).getD "-", toString c.timeout])

private def host (outcome : CommitResult) : String := Id.run do
  let id : ChannelId := ⟨11⟩
  let c : Channel Handle := {running := some (.commit ⟨12⟩ ⟨75, some 75⟩ .reset), wantPoll := true}
  let base := channelInitial {kind := .notificationExtension, limit := 23}
  let start := { base.set id c with nextToken := 13, accountAsked := [id] }
  let tag := if outcome.ctorIdx == 1 then
    extract CommitResult.ctorIdx (@CommitResult.ctorElim (fun _ => String)) 1 outcome <| PULift.up fun found =>
      s!"reject/{(found.map (·.pts)).getD 0}"
    else "apply"
  let (stale, a) := pair channelStep start (.committed ⟨11⟩ outcome)
  let (next, b) := pair channelStep stale (.committed ⟨12⟩ outcome)
  let stored := (next.get id).stored
  let (sent, d) := pair channelStep next (.stateRead ⟨13⟩ stored)
  let (retry, e) := pair channelStep sent (.answered ⟨14⟩ (.dialog id) (.failed .transient))
  let kind := retry.policy.kind
  let policy := if kind.ctorIdx == 1 then
    extract PolicyKind.ctorIdx (@PolicyKind.ctorElim (fun _ => String)) 1 kind <| PULift.up "extension"
    else "main"
  let events := (a ++ b ++ d ++ e).toList.map effectText
  let row := retry.get id
  return String.intercalate "|" ([policy, tag, toString (channelContextPending stale), toString (channelContextPending retry)] ++ events ++
    [s!"{(stored.map (·.pts)).getD 0}/{row.wantPoll}/{pair Channel.awaits row ⟨14⟩}/{pair Channel.awaits row ⟨15⟩}", (row.running.map runningText).getD "-"])

private def defaults (n : Nat) : String :=
  let s : State Nat := fallback none
  let step : Stepped Nat := fallback none
  let seq := sequenceRecords (H := Nat) n #[]
  let flags := [same s.policy.kind PolicyKind.mainApp, same s.policy (Policy.mk n .mainApp),
    same seq ⟨0, false, #[]⟩, same (After.difference true) (.difference (n == 0)),
    same (Request.dialog ⟨n⟩) (.dialog ⟨0⟩), same PlanOrigin.reset (if n == 0 then .reset else .push)]
  s!"{s.policy.limit}/{s.channels.length}/{step.state.nextToken}/{step.effects.size}|{String.intercalate "/" (flags.map toString)}"

def main (args : List String) : IO Unit := do
  for arg in args do
    match arg with
    | "partial" => IO.println (poll (.difference 97 false (some 7) #[] #[] 42))
    | "hole" => IO.println (poll (.tooLong (some 99) (some 48) none #[] 43))
    | "rejected" => IO.println (host (.rejected (some ⟨82, none⟩)))
    | "missing" => IO.println (host (.rejected none))
    | "applied" => IO.println (host .applied)
    | _ => IO.println (defaults arg.toNat!)
