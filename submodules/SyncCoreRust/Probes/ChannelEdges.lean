import SyncCore.Channels.Host

open SyncCore SyncCore.Channels SyncCore.Channels.Host

@[noinline, nospecialize]
private def pair (f : α → β → γ) (x : α) (y : β) := f x y

@[noinline, nospecialize]
private def same [DecidableEq α] (x y : α) := decide (x = y)

@[noinline, nospecialize]
private def fallback [Inhabited α] (x : Option α) := x.getD default

private def requestText (r : Request) : String :=
  if h : r.ctorIdx = 0 then
    Request.difference.elim (motive := fun _ => String) r h fun id pts limit => s!"diff/{id.id}/{pts}/{limit}"
  else if h : r.ctorIdx = 1 then
    Request.dialog.elim (motive := fun _ => String) r h fun id => s!"dialog/{id.id}"
  else "unknown"

private def originText (o : PlanOrigin) : String :=
  if h : o.ctorIdx = 1 then PlanOrigin.difference.elim (motive := fun _ => String) o h "difference"
  else if h : o.ctorIdx = 2 then PlanOrigin.tooLong.elim (motive := fun _ => String) o h "hole"
  else "other"

private def effectText (e : Effect H) : String :=
  if h : e.ctorIdx = 0 then
    Effect.readState.elim (motive := fun _ => String) e h fun t id => s!"read/{t.n}/{id.id}"
  else if h : e.ctorIdx = 1 then
    Effect.send.elim (motive := fun _ => String) e h fun t r => s!"send/{t.n}/{requestText r}"
  else if h : e.ctorIdx = 2 then
    Effect.commit.elim (motive := fun _ => String) e h fun t p =>
      s!"write/{t.n}/{originText p.origin}/{p.channel.id}/{p.state.pts}/{p.hole.join.getD 0}"
  else if h : e.ctorIdx = 3 then
    Effect.startTimer.elim (motive := fun _ => String) e h fun t ms => s!"delay/{t.n}/{ms}"
  else "settled"

private def runningText (r : Running) : String :=
  if h : r.ctorIdx = 2 then
    Running.retry.elim (motive := fun _ => String) r h fun t req basis n =>
      s!"retry/{t.n}/{requestText req}/{(basis.map (·.pts)).getD 0}/{n}"
  else if h : r.ctorIdx = 3 then
    Running.commit.elim (motive := fun _ => String) r h fun t planned after =>
      let again := if ha : after.ctorIdx = 1 then
        After.difference.elim (motive := fun _ => Bool) after ha id
        else false
      s!"commit/{t.n}/{planned.pts}/{planned.invalidated.getD 0}/{again}"
  else s!"busy/{r.token.n}"

private def replyText (i : Input Nat) : String :=
  if h : i.ctorIdx = 8 then
    Input.answered.elim (motive := fun _ => String) i h fun t req a =>
      let payload := if ha : a.ctorIdx = 0 then
        Answer.difference.elim (motive := fun _ => String) a ha fun pts final timeout _ _ src =>
          s!"{pts}/{final}/{timeout.getD 0}/{src}"
        else if ha : a.ctorIdx = 1 then
          Answer.tooLong.elim (motive := fun _ => String) a ha fun pts top timeout _ src =>
            s!"{pts.getD 0}/{top.getD 0}/{timeout.getD 0}/{src}"
        else "unknown"
      s!"{t.n}/{requestText req}/{payload}"
  else "unknown"

private def poll (a : Answer Nat) : String := Id.run do
  let group : ChannelGroup Nat := .tooLong ⟨31⟩ (some ⟨90, some 71⟩) true (some 91)
  let hint := if h : group.ctorIdx = 1 then
    ChannelGroup.tooLong.elim (motive := fun _ => String) group h fun id stored reachable pts =>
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
  let tag := if h : outcome.ctorIdx = 1 then
    CommitResult.rejected.elim (motive := fun _ => String) outcome h fun found =>
      s!"reject/{(found.map (·.pts)).getD 0}"
    else "apply"
  let (stale, a) := pair channelStep start (.committed ⟨11⟩ outcome)
  let (next, b) := pair channelStep stale (.committed ⟨12⟩ outcome)
  let stored := (next.get id).stored
  let (sent, d) := pair channelStep next (.stateRead ⟨13⟩ stored)
  let (retry, e) := pair channelStep sent (.answered ⟨14⟩ (.dialog id) (.failed .transient))
  let kind := retry.policy.kind
  let policy := if h : kind.ctorIdx = 1 then
    PolicyKind.notificationExtension.elim (motive := fun _ => String) kind h "extension"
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
