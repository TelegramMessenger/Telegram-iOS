import SyncCore.Account.Step

open SyncCore SyncCore.Account

@[noinline, nospecialize]
private def via (f : α → β) (x : α) := f x

@[noinline, nospecialize]
private def pair (f : α → β → γ) (x : α) (y : β) := f x y

@[noinline, nospecialize]
private def render [Repr α] (value : α) : String :=
  String.intercalate " " (((reprStr value).replace "\n" " ").splitOn " " |>.filter (· != ""))

@[noinline, nospecialize]
private def fallback [Inhabited α] (x : Option α) := x.getD default

private def entry : String → Option (Entry Nat)
  | "poll" => some ⟨.fetchDifference #[30], none⟩
  | "batch" => some ⟨.batchUpdates #[.coveredReset] #[31], none⟩
  | "gap" => some ⟨.gapWait, none⟩
  | "process" => some ⟨.processBatch #[] #[32], none⟩
  | "dispatch" => some ⟨.dispatchEvents #[33], none⟩
  | "custom" => some ⟨.custom 34, none⟩
  | "replay" => some ⟨.replayPrebuilt 35, none⟩
  | "barrier" => some ⟨.stateBarrier [9, 8, 9] #[36, 36], none⟩
  | "incoming" => some ⟨.stateBarrier [] #[37], none⟩
  | "empty" => some ⟨.stateBarrier [] #[], none⟩
  | "probe" => some ⟨.stateBarrier [7] #[38], some (.probe ⟨5⟩)⟩
  | "sending" => some ⟨.dispatchEvents #[39], some (.dispatch ⟨5⟩)⟩
  | "working" => some ⟨.custom 40, some (.custom ⟨5⟩)⟩
  | _ => none

private def base : State Nat := { initial {} with nextToken := 6, status := .idle }

private def classify (e : Entry Nat) : String :=
  let flags := [via Entry.keptQueued e, via Entry.queuedPrebuilt e, via Entry.queuedDispatch e,
                via Entry.queuedCustom e, via Entry.passedByEvents e, via Op.isDispatchEvents e.op]
  let state := { base with queue := [e] }
  let awaiting := pair State.awaits state ⟨5⟩
  s!"{render flags}|{render (via State.headEvents state)}|{render (via Entry.barrierSubscribers e)}|{render (via Entry.barrierIncoming e)}|{awaiting}"

private def answer : String → Option (Answer Nat)
  | "full" => some (.difference #[] #[] ⟨1, 2, 3, 4⟩ 5)
  | "slice" => some (.differenceSlice #[] #[] ⟨1, 2, 3, 4⟩ 5)
  | "duplicate" => some (.failed (.definite 406 "AUTH_KEY_DUPLICATED"))
  | "suffix" => some (.failed (.definite 406 "AUTH_KEY_DUPLICATED_1"))
  | "lower" => some (.failed (.definite 406 "auth_key_duplicated"))
  | "wrongCode" => some (.failed (.definite 400 "AUTH_KEY_DUPLICATED"))
  | _ => none

private def follow : String → Option FollowUp
  | "gap" => some .awaitGap
  | "apply" => some .apply
  | "poll" => some .poll
  | _ => none

private def queued (names : String) : Option (State Nat) := do
  let queue ← (names.splitOn ",").mapM entry
  return { base with queue }

private def observe (text : String) : Option String := do
  match text.splitOn ":" with
  | ["class", name] => return classify (← entry name)
  | ["answer", name] =>
    let a ← answer name
    return render (via Answer.isSlice a, via Answer.isAuthKeyDuplicated a)
  | ["replace", names] => return render (pair State.replaceWith (← queued names) (.fetchDifference #[88])).queue
  | ["insert", names] => return render (pair State.insertEvents (← queued names) #[21, 22]).queue
  | ["incoming", names] => return render (pair State.onDispatched (← queued names) (some 77))
  | ["start", names] => return render (via State.start (← queued names))
  | ["probe", names] => return render (via State.onProbed (← queued names))
  | ["join", names] => return render (pair joinBarrier 19 (← queued names).queue)
  | ["erase", n] => return render (pair Entry.withoutSubscriber (← n.toNat?) (← entry "barrier"))
  | ["follow", name, force] =>
    let outcome := pair FollowUp.orPoll (force == "true") (← follow name)
    return render (pair State.afterBatch base outcome)
  | ["default", "entry"] => return render (fallback (none : Option (Entry Nat)))
  | ["default", "state"] => return render (fallback (none : Option (State Nat)))
  | ["default", "step"] => return render (fallback (none : Option (Stepped Nat)))
  | ["default", "launch"] => return render (via State.onLaunched (fallback (none : Option (State Nat))))
  | _ => none

def main (args : List String) : IO Unit := do
  for arg in args do
    let some output := observe arg | throw (IO.userError arg)
    IO.println output
