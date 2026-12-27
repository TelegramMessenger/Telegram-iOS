import SyncCore.Writes.Reset
import SyncCore.Account.Sequencing

open SyncCore SyncCore.Account SyncCore.Writes

private def ids (s : String) : List Nat :=
  if s == "-" then [] else (s.splitOn ",").map String.toNat!

private def resetInput (s : String) : Option (ResetView × ResetArgs) := do
  let anchor :: newest :: above :: args := s.splitOn ":" | none
  let a : ResetArgs ← match args with
    | ["chat", top, tops, past] => some (.chat top.toNat! (ids tops) (past == "1"))
    | ["at", top, tops] => some (.channelAt top.toNat! (ids tops))
    | ["past", top, tops] => some (.channelPast top.toNat! (ids tops))
    | ["move", top, tops, fresh, stored] => some (.channelMoved top.toNat! (ids tops) (fresh == "1") (stored == "1"))
    | ["unlisted", confirms] => some (.unlisted (confirms == "1"))
    | ["none"] => some .channelNoTop
    | _ => none
  return (⟨anchor.toNat?, newest.toNat?, ids above⟩, a)

private def showCall : L1Call → String
  | .addHoleEverywhere lo hi => s!"holes/{lo}/{hi}"
  | .dropAnchor => "drop"
  | .setAnchor n => s!"anchor/{n}"
  | .storeUpper ns => s!"upper/{ns}"
  | .storeRandom ns => s!"random/{ns}"
  | .deleteAsReceived ns => s!"delete/{ns}"
  | .closeRange sp lo hi => s!"close/{sp.thread}.{sp.tag}.{sp.custom}/{lo}/{hi}"
  | .markUnverifiedAll => "unverified"
  | other => reprStr other

private def renderWrite (w : ResetWrite) : String :=
  String.intercalate "|" ([w.holes, w.tops, w.tail, w.anchor, w.close].map fun calls =>
    String.intercalate "+" (calls.map showCall))

private def record (s : String) : Option (UpdateRecord String) := do
  let kind :: content :: fields := s.splitOn "." | none
  let span ← match fields with
    | [] => some none
    | [last, count] => some (some (Span.mk last.toNat! count.toNat!))
    | _ => none
  return ⟨span, if kind == "w" then .webPage else .other, content⟩

private def group (s : String) : Option (UpdateGroup String) := do
  match s.splitOn ":" with
  | ["reset"] => return .reset
  | ["covered"] => return .coveredReset
  | ["advance", peers, last, count] => return .updatePts ⟨last.toNat!, count.toNat!⟩ peers
  | "p" :: peers :: us => return .withPts (← us.mapM record).toArray peers
  | "q" :: peers :: us => return .withQts (← us.mapM record).toArray peers
  | "s" :: peers :: last :: count :: date :: us =>
    return .withSeq (← us.mapM record).toArray ⟨last.toNat!, count.toNat!⟩ date.toNat! peers
  | "d" :: peers :: date :: us => return .withDate (← us.mapM record).toArray date.toNat! peers
  | _ => none

private def renderBatch (b : Sequenced String) : String :=
  let s := b.state
  let follow := match b.followUp with
    | .poll => "poll"
    | .apply => "apply"
    | .awaitGap => "awaitGap"
  String.intercalate "/" [s!"{s.pts},{s.qts},{s.date},{s.seq}",
    String.intercalate "," (b.updates.toList.map (·.content)), String.intercalate "," b.merges.toList,
    (b.updatesDate.map toString).getD "-", toString b.advanced, toString b.missingUpdates, toString b.hadReset, follow]

private def observe (arg : String) : Option String := do
  match arg.splitOn "|" with
  | ["write", input] =>
    let (v, a) ← resetInput input
    return renderWrite (writeResetChat v a)
  | ["compare", left, right] =>
    let (v, a) ← resetInput left
    let (w, b) ← resetInput right
    return s!"{decide (v = w)}/{decide (a = b)}/{decide (writeResetChat v a = writeResetChat w b)}"
  | "sequence" :: initial :: batches =>
    let [p, q, date, seq] := ids initial | none
    let mut state : AccountState := ⟨p, q, date, seq⟩
    let mut observations := #[]
    for batch in batches do
      let groups ← (batch.splitOn ";").mapM group
      let result := sequence state groups.toArray
      observations := observations.push (renderBatch result)
      state := result.state
    return String.intercalate "|" observations.toList
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some value := observe arg | throw (IO.userError arg)
    IO.println value
