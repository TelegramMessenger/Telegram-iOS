import SyncCore.One.Boundary

open SyncCore SyncCore.One

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def equal [DecidableEq α] (a b : α) : String := toString (decide (a = b))

private def hole : ChatList.Hole := ⟨1, ⟨101, 42, 7⟩⟩
private def slot : Outbox.Slot := ⟨.drafts, .thread 7 (some 31)⟩
private def row : Outbox.Entry := ⟨slot, 12, 16⟩
private def history : History.Entry :=
  {key := ⟨7, some 31, 2⟩, direction := .around 42, count := 60, shape := {sparseAround := true}}
private def top : ChannelTop := ⟨⟨7⟩, [3, 9], true⟩
private def entries : List PageEntry := [⟨some ⟨7⟩, [3, 9]⟩, ⟨none, [1]⟩]
private def pos : Position Nat := ⟨⟨7⟩, some ⟨13, some 11⟩, true, some 17, 23⟩
private def commit : Sync.Input Nat := .chatList (.committed ⟨5⟩ .applied)
private def posted : Posted Nat := ⟨commit, some 29⟩
private def timer : Timer := ⟨.refresh, ⟨8⟩, .connected, 500, some 900, 2⟩
private def kept : Kept Nat :=
  {history := [(.thread, history)], readStates := [⟨7, some 31⟩], refs := [⟨7, .topic⟩],
   outbox := [(row, false)], waitingForIdle := [(row, true)], channelEffects := [.readState ⟨4⟩ ⟨7⟩]}
private def page : Page :=
  ⟨true, entries, [⟨7⟩, ⟨8⟩], [top], [⟨8⟩], [⟨7⟩], true, 6, true⟩
private def glue : Glue Nat :=
  {pending := [posted], launched := true, launchHold := true, accountCatchingUp := false,
   resumeHold := true, refreshEnabled := true, refreshLaunched := true, kept, started := true,
   beforeStart := [⟨.account .launched, none⟩], startReadAsked := true, askedOwed := [⟨7⟩],
   paced := [posted], page, timers := [timer], timerSeq := 3, connectedNow := true,
   resumeUntil := some 600, holdStart := 100, delayOf := [(slot, ⟨8⟩)], lastWake := (none, some 500)}

private def host : String → Option (HostInput Nat)
  | "launch" => some .launched
  | "read" => some (.storedStateRead true (some #[hole]))
  | "peer" => some (.storedStateRead true (some #[{hole with index := {hole.index with peer := 8}}]))
  | "named" => some (.namedResets [⟨7⟩, ⟨8⟩] [top] true)
  | "owed" => some (.owedResets [⟨8⟩, ⟨7⟩])
  | "commit" => some (.pageCommitted commit 29 [pos])
  | "stale" => some (.pageCommitted (.chatList (.committed ⟨5⟩ .holeGone)) 29 [pos])
  | "pts" => some (.pageCommitted commit 29 [{pos with stored := some ⟨12, some 11⟩}])
  | "invalidated" => some (.pageCommitted commit 29 [{pos with stored := some ⟨13, some 12⟩}])
  | "first" => some (.firstPage entries true)
  | "end" => some (.firstPageChainEnd 6)
  | "enabled" => some .refreshEnabled
  | "foreground" => some .foreground
  | "wake" => some .wake
  | "online" => some (.connected true)
  | "flush" => some (.outboxFlush [slot])
  | "thread" => some (.outboxFlush [{slot with key := .thread 7 none}])
  | _ => none

private def snapshot : String → Option (Glue Nat)
  | "full" => some glue
  | "tag" => some {glue with paced := [{posted with tag := none}]}
  | "rank" => some {glue with page := {page with tops := [{top with rank := [9, 3]}]}}
  | "order" => some {glue with page := {page with named := page.named.reverse}}
  | "clock" => some {glue with timers := [{timer with kind := .up}]}
  | "deadline" => some {glue with timers := [{timer with wallAt := some 901}]}
  | "token" => some {glue with delayOf := [(slot, ⟨9⟩)]}
  | "wake" => some {glue with lastWake := (some 500, none)}
  | "shape" => some {glue with kept := {kept with history := [(.thread, {history with shape := {}})]}}
  | "read" => some {glue with kept := {kept with readStates := [⟨7, none⟩]}}
  | "ref" => some {glue with kept := {kept with refs := [⟨7, .story⟩]}}
  | "range" => some {glue with kept := {kept with outbox := [({row with last := 17}, false)]}}
  | "pull" => some {glue with kept := {kept with waitingForIdle := [(row, false)]}}
  | "channel" => some {glue with kept := {kept with channelEffects := [.readState ⟨4⟩ ⟨8⟩]}}
  | _ => none

private def observe (arg : String) : Option String := do
  match arg.splitOn ":" with
  | ["host", x] => return render (← host x)
  | ["host", x, y] => return equal (← host x) (← host y)
  | ["glue", x, y] => return equal (← snapshot x) (← snapshot y)
  | ["glue"] => return render glue
  | ["empty"] => return render ({} : Glue Nat)
  | ["reoffers"] =>
    let offers : List (Reoffer Nat) := [.history .thread history, .readState ⟨7, some 31⟩,
      .refs ⟨7, .topic⟩, .outbox row false]
    return render offers
  | ["heads"] =>
    return render ([.posted 29, .launched, .made .chatList, .fired .refresh ⟨8⟩] : List (Head Nat))
  | ["inputs"] => return render ([.post commit 29, .host (.connected false), .run] : List (Input Nat))
  | ["probe"] => return render (⟨true, .chatListCurrent, false, 1, 2, true, #[⟨8⟩, ⟨7⟩]⟩ : Probe)
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some result := observe arg | throw (IO.userError arg)
    IO.println result
