import SyncCore.One.Host

open SyncCore SyncCore.One

namespace Step3DerivedProbe

private abbrev P := Option

private def num (s : String) : P Nat := s.toNat?

private def flag : String → P Bool
  | "1" => some true
  | "0" => some false
  | _ => none

private def optP (f : String → P α) (s : String) : P (Option α) :=
  if s == "-" then some none else (f s).map some

private def listP (f : String → P α) (s : String) : P (List α) :=
  if s == "-" then some [] else (s.splitOn ",").mapM f

private def arrP (f : String → P α) (s : String) : P (Array α) := (·.toArray) <$> listP f s

private def tok (s : String) : P Token := Token.mk <$> num s

private def chan (s : String) : P ChannelId := ChannelId.mk <$> num s

private def acct (s : String) : P AccountState :=
  match s.splitOn "." with
  | [a, b, c, d] => do return ⟨← num a, ← num b, ← num c, ← num d⟩
  | _ => none

private def cstate (s : String) : P Channels.ChannelState :=
  match s.splitOn "/" with
  | [p, i] => do return ⟨← num p, ← optP num i⟩
  | _ => none

private def err : String → P RequestError
  | "t" => some .transient
  | "dup" => some (.definite 406 "AUTH_KEY_DUPLICATED")
  | "def" => some (.definite 400 "BAD")
  | s => RequestError.floodWait <$> num s

private def message (s : String) : P (MessageRecord Nat) :=
  match s.splitOn "." with
  | [peer, i, d] => do return ⟨⟨.channel ⟨← num peer⟩, ← num i⟩, ← num d, none, ← num i⟩
  | _ => none

private def record (s : String) : P (UpdateRecord Nat) :=
  match s.splitOn "." with
  | ["x", c] => do return ⟨none, .other, ← num c⟩
  | ["x", last, count] => do return ⟨some ⟨← num last, ← num count⟩, .other, ← num last⟩
  | ["w", last, count] => do return ⟨some ⟨← num last, ← num count⟩, .webPage, ← num last⟩
  | ["d", last, count, i] => do return ⟨some ⟨← num last, ← num count⟩, .delete #[← num i], ← num last⟩
  | ["m", last, count, i] => do
    return ⟨some ⟨← num last, ← num count⟩, .newMessage ⟨⟨.user ⟨7⟩, ← num i⟩, ← num last, none, ← num i⟩, ← num last⟩
  | ["e", i] => do return ⟨none, .edit ⟨⟨.chat ⟨8⟩, ← num i⟩, 3, some 4, ← num i⟩, ← num i⟩
  | _ => none

private def records (s : String) : P (Array (UpdateRecord Nat)) :=
  if s == "-" then some #[] else (·.toArray) <$> (s.splitOn "+").mapM record

private def group (s : String) : P (UpdateGroup Nat) :=
  match s.splitOn "/" with
  | ["pts", r] => do return .withPts (← records r) 1
  | ["qts", r] => do return .withQts (← records r) 2
  | ["seq", last, count, date, r] => do return .withSeq (← records r) ⟨← num last, ← num count⟩ (← num date) 3
  | ["date", date, r] => do return .withDate (← records r) (← num date) 4
  | ["upts", last, count] => do return .updatePts ⟨← num last, ← num count⟩ 5
  | ["reset"] => some .reset
  | ["covered"] => some .coveredReset
  | _ => none

private def answer : List String → P (Account.Answer Nat)
  | ["first", s] => do return .firstPage (← acct s)
  | ["empty", d, s, h] => do return .differenceEmpty (← num d) (← num s) (← num h)
  | ["diff", s, h, ms, rs] => do return .difference (← arrP message ms) (← records rs) (← acct s) (← num h)
  | ["slice", s, h, ms, rs] => do return .differenceSlice (← arrP message ms) (← records rs) (← acct s) (← num h)
  | ["long", p] => do return .differenceTooLong (← num p)
  | ["fail", e] => do return .failed (← err e)
  | _ => none

private def accountCommit : List String → P (Account.CommitResult Nat)
  | ["ok", ev, poll] => do return .applied (← optP num ev) (← flag poll)
  | ["no", s] => do return .rejected (← optP acct s)
  | ["gone"] => some .discarded
  | _ => none

private def accountInput : List String → P (Account.Input Nat)
  | ["launched"] => some .launched
  | ["store", s] => do return .storeChanged (← optP acct s)
  | ["push", gs, src] => do return .pushed ((← (gs.splitOn ",").mapM group).toArray) (← num src)
  | ["inputs", t, s, l] => do return .pollInputs (← tok t) ⟨← optP acct s, ← optP num l⟩
  | "ans" :: t :: rest => do return .answered (← tok t) (← answer rest)
  | "commit" :: t :: rest => do return .committed (← tok t) (← accountCommit rest)
  | ["timer", t] => do return .timerFired (← tok t)
  | ["reset", t, s] => do return .resetDone (← tok t) (← optP acct s)
  | ["disp", t, i] => do return .dispatched (← tok t) (← optP num i)
  | ["ended", t, b] => do return .chainEnded (← tok t) (← flag b)
  | ["resets", e] => do return .channelResetsEnded (← optP num e)
  | ["custom", i] => do return .customAdded (← num i)
  | ["customdone", t] => do return .customDone (← tok t)
  | ["barrier", i] => do return .barrierAdded (← num i)
  | ["unbarrier", i] => do return .barrierRemoved (← num i)
  | ["probed", t] => do return .probed (← tok t)
  | ["prebuilt", h] => do return .prebuiltAdded (← num h)
  | _ => none

private def request (s : String) : P Channels.Request :=
  match s.splitOn "." with
  | ["diff", c, p, l] => do return .difference (← chan c) (← num p) (← num l)
  | ["dialog", c] => do return .dialog (← chan c)
  | _ => none

private def channelAnswer : List String → P (Channels.Answer Nat)
  | ["diff", pts, final, timeout, ms, rs] => do
    return .difference (← num pts) (← flag final) (← optP num timeout) (← arrP message ms) (← records rs) 6
  | ["long", pts, top, timeout, ms] => do
    return .tooLong (← optP num pts) (← optP num top) (← optP num timeout) (← arrP message ms) 7
  | ["dialog", pts, top, ms] => do return .dialog (← optP num pts) (← optP num top) (← arrP message ms) 8
  | ["private"] => some .unavailable
  | ["fail", e] => do return .failed (← err e)
  | _ => none

private def channelInput : List String → P (Channels.Input Nat)
  | ["push", c, st, reach, rs, src] => do
    return .pushed (.updates (← chan c) (← optP cstate st) (← flag reach) (← records rs)) (← num src)
  | ["long", c, st, reach, pts, src] => do
    return .pushed (.tooLong (← chan c) (← optP cstate st) (← flag reach) (← optP num pts)) (← num src)
  | ["reset", cs, from_] => do return .resetAsked (← listP chan cs) (← flag from_)
  | ["sight", c] => do return .sighted (← chan c)
  | ["watch", c] => do return .watched (← chan c)
  | ["unwatch", c] => do return .unwatched (← chan c)
  | ["open", c] => do return .opened (← chan c)
  | ["store", c, st] => do return .storeChanged (← chan c) (← optP cstate st)
  | ["read", t, st] => do return .stateRead (← tok t) (← optP cstate st)
  | "ans" :: t :: req :: rest => do return .answered (← tok t) (← request req) (← channelAnswer rest)
  | ["ok", t] => do return .committed (← tok t) .applied
  | ["no", t, st] => do return .committed (← tok t) (.rejected (← optP cstate st))
  | ["timer", t] => do return .timerFired (← tok t)
  | _ => none

private def tag : String → P Outbox.Tag
  | "pinned" => some .pinnedChats
  | "saved" => some .pinnedSavedChats
  | "grouped" => some .groupedPeers
  | "stickers" => some .installedStickers
  | "masks" => some .installedMasks
  | "emoji" => some .installedEmoji
  | "featured" => some .featuredSeen
  | "favs" => some .savedStickers
  | "gifs" => some .savedGifs
  | "recent" => some .recentStickers
  | "consume" => some .consumeContents
  | "drafts" => some .drafts
  | "cloud" => some .cloudRemove
  | "stories" => some .viewedStories
  | "filters" => some .chatListFilters
  | "log" => some .appLog
  | "peerstories" => some .peerStories
  | "locale" => some .localization
  | "keywords" => some .emojiKeywords
  | _ => none

private def entryKey (s : String) : P Outbox.EntryKey :=
  match s.splitOn "." with
  | ["g"] => some .global
  | ["p", p] => do return .peer (← num p)
  | ["t", p, t] => do return .thread (← num p) (← optP num t)
  | ["f", f] => do return .folder (← num f)
  | ["l", c] => do return .language (← num c)
  | _ => none

private def slot (s : String) : P Outbox.Slot :=
  match s.splitOn "@" with
  | [t, k] => do return ⟨← tag t, ← entryKey k⟩
  | _ => none

private def outboxInput : List String → P (Outbox.Input Nat)
  | ["add", s, a, b, pull] => do return .added ⟨← slot s, ← num a, ← num b⟩ (← flag pull)
  | ["rm", s] => do return .removed (← slot s)
  | ["ans", t] => do return .answered (← tok t) (.ok 14)
  | ["fail", t, e] => do return .answered (← tok t) (.failed (← err e))
  | ["ok", t] => do return .committed (← tok t)
  | ["timer", t] => do return .timerFired (← tok t)
  | _ => none

private def priorityInput : List String → P Priority.Input
  | ["start"] => some .chainStarted
  | ["end"] => some .chainEnded
  | ["idle"] => some .idle
  | ["page", cs, hole, pending] => do return .firstPage (← listP chan cs) (← flag hole) (← listP chan pending)
  | ["pending", cs] => do return .pending (← listP chan cs)
  | ["timer", t] => do return .timerFired (← tok t)
  | _ => none

private def counterKind : String → P Counters.Kind
  | "m" => some .mention
  | "r" => some .reaction
  | "v" => some .pollVote
  | _ => none

private def counterKey (s : String) : P Counters.Key :=
  match s.splitOn "." with
  | [k, p, t] => do return ⟨← num p, ← optP num t, ← counterKind k⟩
  | _ => none

private def countersInput : List String → P (Counters.Input Nat)
  | ["visible", ks] => do return .visible (← listP counterKey ks)
  | ["stats", k, c] => do return .stats (← counterKey k) (← flag c)
  | ["jump", k, lo, hi] => do return .jump (← counterKey k) (← num lo) (← num hi)
  | ["all", k, v] => do return .readAll (← counterKey k) (← num v)
  | ["ans", t] => do return .answered (← tok t) (.answered 16)
  | ["fail", t, e] => do return .answered (← tok t) (.failed (← err e))
  | ["done", t, again, ended] => do
    return .committed (← tok t) (.done (← listP counterKey again) (← listP counterKey ended))
  | ["more", t] => do return .committed (← tok t) .more
  | ["timer", t] => do return .timerFired (← tok t)
  | _ => none

private def parts (sep : String) (s : String) : List String := s.splitOn sep

private def many (sep : String) (f : String → P α) (s : String) : P (List α) :=
  if s == "-" then some [] else (s.splitOn sep).mapM f

private def manyA (sep : String) (f : String → P α) (s : String) : P (Array α) := (·.toArray) <$> many sep f s

private def accountRequest (s : String) : P Account.Request :=
  match s.splitOn ":" with
  | ["fp", a, b] => do return .firstPage (← num a) (← num b)
  | ["gd", st, l] => do return .getDifference (← acct st) (← optP num l)
  | _ => none

private def followUp : String → P Account.FollowUp
  | "apply" => some .apply
  | "await" => some .awaitGap
  | "poll" => some .poll
  | _ => none

private def afterCommit (s : String) : P (Account.AfterCommit Nat) :=
  match s.splitOn "/" with
  | ["batch", f, st] => do return .batch (← followUp f) (← optP acct st)
  | ["diff", slice, ev, st] => do return .difference (← flag slice) (← arrP num ev) (← acct st)
  | ["pre"] => some .prebuilt
  | _ => none

private def groups (s : String) : P (Array (UpdateGroup Nat)) := manyA "," group s

private def op : List String → P (Account.Op Nat)
  | ["fetch", e] => do return .fetchDifference (← arrP num e)
  | ["batchu", g, s] => do return .batchUpdates (← groups g) (← arrP num s)
  | ["gap"] => some .gapWait
  | ["process", g, s] => do return .processBatch (← groups g) (← arrP num s)
  | ["dispatch", e] => do return .dispatchEvents (← arrP num e)
  | ["custom", i] => do return .custom (← num i)
  | ["barrier", subs, inc] => do return .stateBarrier (← listP num subs) (← arrP num inc)
  | ["prebuilt", h] => do return .replayPrebuilt (← num h)
  | _ => none

private def running : List String → P (Account.Running Nat)
  | ["read", t] => do return .readInputs (← tok t)
  | ["timer", t] => do return .timer (← tok t)
  | ["request", t, r, f] => do return .request (← tok t) (← accountRequest r) (← num f)
  | ["retry", t, r, f] => do return .retry (← tok t) (← accountRequest r) (← num f)
  | ["commit", t, a] => do return .commit (← tok t) (← afterCommit a)
  | ["resetWait", t, p] => do return .resetWait (← tok t) (← num p)
  | ["reset", t, p] => do return .reset (← tok t) (← num p)
  | ["first", t, b, st, f] => do return .firstLaunchCommit (← tok t) (← tok b) (← acct st) (← num f)
  | ["endChain", t, e] => do return .endChain (← tok t) (← arrP num e)
  | ["dispatch", t] => do return .dispatch (← tok t)
  | ["custom", t] => do return .custom (← tok t)
  | ["probe", t] => do return .probe (← tok t)
  | _ => none

private def channelResets : List String → P (Account.ChannelResets Nat)
  | ["none"] => some .none
  | ["awaiting"] => some .awaiting
  | ["early", e] => do return .endedEarly (← optP num e)
  | _ => none

private def words (f : List String → P α) (s : String) : P α := f (s.splitOn " ")

private def accountEntry (s : String) : P (Account.Entry Nat) := do
  let [o, r] := s.splitOn "~" | none
  return ⟨← words op o, ← optP (words running) r⟩

private def accountPolicy (s : String) : P Account.Policy :=
  match s.splitOn "." with
  | [g, k] => do
    let kind ← match k with
      | "main" => some Account.PolicyKind.mainApp
      | "ext" => some .notificationExtension
      | _ => none
    return ⟨← num g, kind⟩
  | _ => none

private def status : String → P SyncStatus
  | "catching" => some .catchingUp
  | "idle" => some .idle
  | _ => none

private def accountState (s : String) : P (Account.State Nat) :=
  match s.splitOn ";" with
  | [pol, stored, queue, st, next, resets, cr] => do
    return ⟨← accountPolicy pol, ← optP acct stored, ← many "&" accountEntry queue, ← status st, ← num next,
      ← num resets, ← words channelResets cr⟩
  | _ => none

private def accountStepped (s : String) : P (Account.Stepped Nat) := do
  let [st, i] := s.splitOn "#" | none
  let state ← accountState st
  return state.step (← accountInput (i.splitOn ":"))

private def after : List String → P Channels.After
  | ["push", b] => do return .push (← flag b)
  | ["diff", b] => do return .difference (← flag b)
  | ["tooLong"] => some .tooLong
  | ["reset"] => some .reset
  | _ => none

private def channelRunning : List String → P Channels.Running
  | ["read", t, b] => do return .read (← tok t) (← flag b)
  | ["request", t, r, basis, f] => do return .request (← tok t) (← request r) (← optP cstate basis) (← num f)
  | ["retry", t, r, basis, f] => do return .retry (← tok t) (← request r) (← optP cstate basis) (← num f)
  | "commit" :: t :: planned :: rest => do return .commit (← tok t) (← cstate planned) (← after rest)
  | _ => none

private def channel (s : String) : P (Channels.Channel Nat) :=
  match s.splitOn ";" with
  | [stored, run, held, sources, wp, wr, reach, watchers, vw, vo, timeout, vt, ex] => do
    return ⟨← optP cstate stored, ← optP (words channelRunning) run, ← records held, ← arrP num sources,
      ← flag wp, ← flag wr, ← flag reach, ← num watchers, ← flag vw, ← flag vo, ← num timeout, ← optP tok vt,
      ← flag ex⟩
  | _ => none

private def channelPolicy (s : String) : P Channels.Policy :=
  match s.splitOn "." with
  | [l, k] => do
    let kind ← match k with
      | "main" => some Channels.PolicyKind.mainApp
      | "ext" => some .notificationExtension
      | _ => none
    return ⟨← num l, kind⟩
  | _ => none

private def channelPair (s : String) : P (ChannelId × Channels.Channel Nat) := do
  let [i, c] := s.splitOn "=" | none
  return (← chan i, ← channel c)

private def channelState (s : String) : P (Channels.State Nat) :=
  match s.splitOn "@" with
  | [pol, cs, asked, next] => do
    return ⟨← channelPolicy pol, ← many "&" channelPair cs, ← listP chan asked, ← num next⟩
  | _ => none

private def sequenced (s : String) : P (Channels.Sequenced Nat) :=
  match s.splitOn ";" with
  | [p, hole, kept] => do return ⟨← num p, ← flag hole, ← records kept⟩
  | _ => none

private def channelStepped (s : String) : P (Channels.Stepped Nat) := do
  let [st, i] := s.splitOn "#" | none
  let state ← channelState st
  return state.step (← channelInput (i.splitOn ":"))

private def countersRequest : List String → P Counters.Request
  | ["confirm", ks] => do return .confirm (← listP counterKey ks)
  | ["fill", k, lo, hi] => do return .fill (← counterKey k) (← num lo) (← num hi)
  | ["readAll", k, v] => do return .readAll (← counterKey k) (← num v)
  | _ => none

private def want : List String → P Counters.Want
  | ["confirm", k] => do return .confirm (← counterKey k)
  | ["fill", k, lo, hi] => do return .fill (← counterKey k) (← num lo) (← num hi)
  | ["readAll", k, v] => do return .readAll (← counterKey k) (← num v)
  | _ => none

private def counterSlot : List String → P Counters.Slot
  | ["confirm", k] => do return .confirm (← counterKey k)
  | ["fill", k] => do return .fill (← counterKey k)
  | ["readAll", k] => do return .readAll (← counterKey k)
  | _ => none

private def counterStage : List String → P Counters.Stage
  | ["request"] => some .request
  | ["committing"] => some .committing
  | _ => none

private def counterOp (s : String) : P Counters.Op :=
  match s.splitOn ";" with
  | [t, r, f, st] => do return ⟨← tok t, ← words countersRequest r, ← num f, ← words counterStage st⟩
  | _ => none

private def counterWaiting (s : String) : P Counters.Waiting :=
  match s.splitOn ";" with
  | [sl, t, f] => do return ⟨← words counterSlot sl, ← optP tok t, ← num f⟩
  | _ => none

private def keyCount (s : String) : P (Counters.Key × Nat) := do
  let [k, n] := s.splitOn "=" | none
  return (← counterKey k, ← num n)

private def keyTimer (s : String) : P (Counters.Key × Token) := do
  let [k, n] := s.splitOn "=" | none
  return (← counterKey k, ← tok n)

private def counterState (s : String) : P Counters.State :=
  match s.splitOn "@" with
  | [vis, arr, ask, ended, unsettled, wanted, run, waiting, reAsk, reAskTimers, settle, quiet, cap, next] => do
    return ⟨← listP counterKey vis, ← listP counterKey arr, ← listP counterKey ask, ← listP counterKey ended,
      ← listP counterKey unsettled, ← many "&" (words want) wanted, ← many "&" counterOp run,
      ← many "&" counterWaiting waiting, ← listP keyCount reAsk, ← listP keyTimer reAskTimers,
      ← listP keyTimer settle, ← optP tok quiet, ← optP tok cap, ← num next⟩
  | _ => none

private def countersStepped (s : String) : P (Counters.Stepped Nat) := do
  let [st, i] := s.splitOn "#" | none
  let state ← counterState st
  return state.step (← countersInput (i.splitOn ":"))

private def outboxStage : List String → P Outbox.Stage
  | ["request"] => some .request
  | ["committing"] => some .committing
  | _ => none

private def outboxEntry (s : String) : P Outbox.Entry :=
  match s.splitOn "/" with
  | [sl, a, b] => do return ⟨← slot sl, ← num a, ← num b⟩
  | _ => none

private def outboxOp (s : String) : P Outbox.Op :=
  match s.splitOn ";" with
  | [t, e, f, st, r] => do return ⟨← tok t, ← outboxEntry e, ← num f, ← words outboxStage st, ← tok r⟩
  | _ => none

private def outboxWaiting (s : String) : P Outbox.Waiting :=
  match s.splitOn ";" with
  | [sl, t, f] => do return ⟨← slot sl, ← optP tok t, ← num f⟩
  | _ => none

private def outboxState (s : String) : P Outbox.State :=
  match s.splitOn "^" with
  | [wanted, run, waiting, next] => do
    return ⟨← many "&" outboxEntry wanted, ← many "&" outboxOp run, ← many "&" outboxWaiting waiting, ← num next⟩
  | _ => none

private def outboxStepped (s : String) : P (Outbox.Stepped Nat) := do
  let [st, i] := s.splitOn "#" | none
  let state ← outboxState st
  return state.step (← outboxInput (i.splitOn ":"))

private def priorityStatus : String → P Priority.Status
  | "catching" => some .catchingUp
  | "current" => some .chatListCurrent
  | "idle" => some .idle
  | _ => none

private def priorityPolicy (s : String) : P Priority.Policy :=
  match s.splitOn "." with
  | [k, c] => do
    let kind ← match k with
      | "main" => some Priority.PolicyKind.mainApp
      | "ext" => some .notificationExtension
      | _ => none
    return ⟨kind, ← num c⟩
  | _ => none

private def priorityState (s : String) : P Priority.State :=
  match s.splitOn ";" with
  | [pol, phase, committed, known, page, hole, pending, held, timer, next] => do
    return ⟨← priorityPolicy pol, ← priorityStatus phase, ← flag committed, ← flag known, ← listP chan page, ← flag hole,
      ← listP chan pending, ← flag held, ← optP tok timer, ← num next⟩
  | _ => none

private def priorityStepped (s : String) : P Priority.Stepped := do
  let [st, i] := s.splitOn "#" | none
  let state ← priorityState st
  return state.step (← priorityInput (i.splitOn ":"))

private def beforeStart : List String → P BeforeStart
  | ["runs"] => some .runs
  | ["dropped"] => some .dropped
  | ["kept"] => some .kept
  | _ => none

private def holdRule : List String → P (HoldRule Nat)
  | ["consumed"] => some (.consumed (initial ⟨.mainApp, 70, 37, 100, 1000⟩))
  | ["pass"] => some (.pass (initial ⟨.mainApp, 70, 37, 100, 1000⟩))
  | _ => none

@[noinline, nospecialize] private def use1 {α β : Type} (f : α → β) (a : α) : β := f a

@[noinline, nospecialize] private def use2 {α β γ : Type} (f : α → β → γ) (a : α) (b : β) : γ := f a b

@[noinline, nospecialize] private def useEq {α : Type} (f : (a b : α) → Decidable (a = b)) (a b : α) : Bool :=
  @decide _ (f a b)

@[noinline, nospecialize] private def useElim {α K : Type} {idx : α → Nat} {n : Nat}
    (f : (t : α) → idx t = n → K → String) (t : α) (h : idx t = n) (k : K) : String := f t h k

@[noinline, nospecialize] private def keep {β : Sort u} (f : β) : β := f

private def bit (b : Bool) : String := if b then "1" else "0"

private def fmt (f : Std.Format) : String := (f.pretty 1000000).replace "\n" " "

private structure Ops (α : Type) where
  eq : Bool → α → α → String
  repr : Bool → α → Nat → Std.Format
  tag : Bool → α → String
  zero : Unit → α

private def run {α : Type} (parse : String → P α) (ops : Ops α) : List String → P String
  | ["eq", v, a, b] => do
    let x ← parse a
    let y ← parse b
    let lam := v == "l"
    return ops.eq lam x y ++ ops.eq lam y x ++ ops.eq lam x x
  | ["repr", v, a, p] => do
    let x ← parse a
    return fmt (ops.repr (v == "l") x (← num p))
  | ["tag", v, a] => do
    let x ← parse a
    return ops.tag (v == "l") x
  | ["zero", v] => some (fmt (ops.repr (v == "l") (ops.zero ()) 0))
  | _ => none

private def noTag {α : Type} (_ : Bool) (_ : α) : String := "-"

private def accountOpTag (lam : Bool) (x : Account.Op Nat) : String :=
  let index := toString (if lam then x.ctorIdx else use1 (@Account.Op.ctorIdx Nat) x)
  if h : x.ctorIdx = 0 then
    let k := (fun a0 => s!"fetchDifference {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @Account.Op.fetchDifference.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Op.fetchDifference.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Op.ctorElim Nat (fun _ => String) 0 x h.symm (PULift.up k)
      else (keep (@Account.Op.ctorElim Nat (fun _ => String))) 0 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 1 then
    let k := (fun a0 a1 => s!"batchUpdates {fmt (repr a0)} {fmt (repr a1)}")
    let first := if lam then useElim (fun t p k => @Account.Op.batchUpdates.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Op.batchUpdates.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Op.ctorElim Nat (fun _ => String) 1 x h.symm (PULift.up k)
      else (keep (@Account.Op.ctorElim Nat (fun _ => String))) 1 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 2 then
    let k := "gapWait"
    let first := if lam then useElim (fun t p k => @Account.Op.gapWait.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Op.gapWait.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Op.ctorElim Nat (fun _ => String) 2 x h.symm (PULift.up k)
      else (keep (@Account.Op.ctorElim Nat (fun _ => String))) 2 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 3 then
    let k := (fun a0 a1 => s!"processBatch {fmt (repr a0)} {fmt (repr a1)}")
    let first := if lam then useElim (fun t p k => @Account.Op.processBatch.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Op.processBatch.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Op.ctorElim Nat (fun _ => String) 3 x h.symm (PULift.up k)
      else (keep (@Account.Op.ctorElim Nat (fun _ => String))) 3 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 4 then
    let k := (fun a0 => s!"dispatchEvents {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @Account.Op.dispatchEvents.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Op.dispatchEvents.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Op.ctorElim Nat (fun _ => String) 4 x h.symm (PULift.up k)
      else (keep (@Account.Op.ctorElim Nat (fun _ => String))) 4 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 5 then
    let k := (fun a0 => s!"custom {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @Account.Op.custom.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Op.custom.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Op.ctorElim Nat (fun _ => String) 5 x h.symm (PULift.up k)
      else (keep (@Account.Op.ctorElim Nat (fun _ => String))) 5 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 6 then
    let k := (fun a0 a1 => s!"stateBarrier {fmt (repr a0)} {fmt (repr a1)}")
    let first := if lam then useElim (fun t p k => @Account.Op.stateBarrier.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Op.stateBarrier.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Op.ctorElim Nat (fun _ => String) 6 x h.symm (PULift.up k)
      else (keep (@Account.Op.ctorElim Nat (fun _ => String))) 6 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 7 then
    let k := (fun a0 => s!"replayPrebuilt {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @Account.Op.replayPrebuilt.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Op.replayPrebuilt.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Op.ctorElim Nat (fun _ => String) 7 x h.symm (PULift.up k)
      else (keep (@Account.Op.ctorElim Nat (fun _ => String))) 7 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else index

private def accountOpOps : Ops (Account.Op Nat) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Account.instDecidableEqOp a b) x y) ++ bit (useEq (fun a b => Account.instDecidableEqOp.decEq a b) x y)
    else bit (useEq (@Account.instDecidableEqOp Nat instDecidableEqNat) x y) ++ bit (useEq (@Account.instDecidableEqOp.decEq Nat instDecidableEqNat) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Account.Op Nat) p => Account.instReprOp.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Account.instReprOp : Repr (Account.Op Nat))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (@Account.instReprOp.repr Nat instReprNat) x p
       let b := (use1 (fun (i : Repr (Account.Op Nat)) => i) (@keep ({H : Type} → [Repr H] → Repr (Account.Op H)) (@Account.instReprOp) Nat instReprNat)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := accountOpTag
  zero := fun _ => default

private def accountAfterCommitTag (lam : Bool) (x : Account.AfterCommit Nat) : String :=
  let index := toString (if lam then x.ctorIdx else use1 (@Account.AfterCommit.ctorIdx Nat) x)
  if h : x.ctorIdx = 0 then
    let k := (fun a0 a1 => s!"batch {fmt (repr a0)} {fmt (repr a1)}")
    let first := if lam then useElim (fun t p k => @Account.AfterCommit.batch.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.AfterCommit.batch.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.AfterCommit.ctorElim Nat (fun _ => String) 0 x h.symm (PULift.up k)
      else (keep (@Account.AfterCommit.ctorElim Nat (fun _ => String))) 0 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 1 then
    let k := (fun a0 a1 a2 => s!"difference {fmt (repr a0)} {fmt (repr a1)} {fmt (repr a2)}")
    let first := if lam then useElim (fun t p k => @Account.AfterCommit.difference.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.AfterCommit.difference.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.AfterCommit.ctorElim Nat (fun _ => String) 1 x h.symm (PULift.up k)
      else (keep (@Account.AfterCommit.ctorElim Nat (fun _ => String))) 1 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 2 then
    let k := "prebuilt"
    let first := if lam then useElim (fun t p k => @Account.AfterCommit.prebuilt.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.AfterCommit.prebuilt.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.AfterCommit.ctorElim Nat (fun _ => String) 2 x h.symm (PULift.up k)
      else (keep (@Account.AfterCommit.ctorElim Nat (fun _ => String))) 2 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else index

private def accountAfterCommitOps : Ops (Account.AfterCommit Nat) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Account.instDecidableEqAfterCommit a b) x y) ++ bit (useEq (fun a b => Account.instDecidableEqAfterCommit.decEq a b) x y)
    else bit (useEq (@Account.instDecidableEqAfterCommit Nat instDecidableEqNat) x y) ++ bit (useEq (@Account.instDecidableEqAfterCommit.decEq Nat instDecidableEqNat) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Account.AfterCommit Nat) p => Account.instReprAfterCommit.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Account.instReprAfterCommit : Repr (Account.AfterCommit Nat))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (@Account.instReprAfterCommit.repr Nat instReprNat) x p
       let b := (use1 (fun (i : Repr (Account.AfterCommit Nat)) => i) (@keep ({H : Type} → [Repr H] → Repr (Account.AfterCommit H)) (@Account.instReprAfterCommit) Nat instReprNat)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := accountAfterCommitTag
  zero := fun _ => default

private def accountRunningTag (lam : Bool) (x : Account.Running Nat) : String :=
  let index := toString (if lam then x.ctorIdx else use1 (@Account.Running.ctorIdx Nat) x)
  if h : x.ctorIdx = 0 then
    let k := (fun a0 => s!"readInputs {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @Account.Running.readInputs.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Running.readInputs.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Running.ctorElim Nat (fun _ => String) 0 x h.symm (PULift.up k)
      else (keep (@Account.Running.ctorElim Nat (fun _ => String))) 0 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 1 then
    let k := (fun a0 => s!"timer {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @Account.Running.timer.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Running.timer.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Running.ctorElim Nat (fun _ => String) 1 x h.symm (PULift.up k)
      else (keep (@Account.Running.ctorElim Nat (fun _ => String))) 1 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 2 then
    let k := (fun a0 a1 a2 => s!"request {fmt (repr a0)} {fmt (repr a1)} {fmt (repr a2)}")
    let first := if lam then useElim (fun t p k => @Account.Running.request.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Running.request.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Running.ctorElim Nat (fun _ => String) 2 x h.symm (PULift.up k)
      else (keep (@Account.Running.ctorElim Nat (fun _ => String))) 2 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 3 then
    let k := (fun a0 a1 a2 => s!"retry {fmt (repr a0)} {fmt (repr a1)} {fmt (repr a2)}")
    let first := if lam then useElim (fun t p k => @Account.Running.retry.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Running.retry.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Running.ctorElim Nat (fun _ => String) 3 x h.symm (PULift.up k)
      else (keep (@Account.Running.ctorElim Nat (fun _ => String))) 3 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 4 then
    let k := (fun a0 a1 => s!"commit {fmt (repr a0)} {fmt (repr a1)}")
    let first := if lam then useElim (fun t p k => @Account.Running.commit.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Running.commit.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Running.ctorElim Nat (fun _ => String) 4 x h.symm (PULift.up k)
      else (keep (@Account.Running.ctorElim Nat (fun _ => String))) 4 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 5 then
    let k := (fun a0 a1 => s!"resetWait {fmt (repr a0)} {fmt (repr a1)}")
    let first := if lam then useElim (fun t p k => @Account.Running.resetWait.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Running.resetWait.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Running.ctorElim Nat (fun _ => String) 5 x h.symm (PULift.up k)
      else (keep (@Account.Running.ctorElim Nat (fun _ => String))) 5 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 6 then
    let k := (fun a0 a1 => s!"reset {fmt (repr a0)} {fmt (repr a1)}")
    let first := if lam then useElim (fun t p k => @Account.Running.reset.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Running.reset.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Running.ctorElim Nat (fun _ => String) 6 x h.symm (PULift.up k)
      else (keep (@Account.Running.ctorElim Nat (fun _ => String))) 6 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 7 then
    let k := (fun a0 a1 a2 a3 => s!"firstLaunchCommit {fmt (repr a0)} {fmt (repr a1)} {fmt (repr a2)} {fmt (repr a3)}")
    let first := if lam then useElim (fun t p k => @Account.Running.firstLaunchCommit.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Running.firstLaunchCommit.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Running.ctorElim Nat (fun _ => String) 7 x h.symm (PULift.up k)
      else (keep (@Account.Running.ctorElim Nat (fun _ => String))) 7 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 8 then
    let k := (fun a0 a1 => s!"endChain {fmt (repr a0)} {fmt (repr a1)}")
    let first := if lam then useElim (fun t p k => @Account.Running.endChain.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Running.endChain.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Running.ctorElim Nat (fun _ => String) 8 x h.symm (PULift.up k)
      else (keep (@Account.Running.ctorElim Nat (fun _ => String))) 8 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 9 then
    let k := (fun a0 => s!"dispatch {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @Account.Running.dispatch.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Running.dispatch.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Running.ctorElim Nat (fun _ => String) 9 x h.symm (PULift.up k)
      else (keep (@Account.Running.ctorElim Nat (fun _ => String))) 9 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 10 then
    let k := (fun a0 => s!"custom {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @Account.Running.custom.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Running.custom.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Running.ctorElim Nat (fun _ => String) 10 x h.symm (PULift.up k)
      else (keep (@Account.Running.ctorElim Nat (fun _ => String))) 10 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 11 then
    let k := (fun a0 => s!"probe {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @Account.Running.probe.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.Running.probe.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.Running.ctorElim Nat (fun _ => String) 11 x h.symm (PULift.up k)
      else (keep (@Account.Running.ctorElim Nat (fun _ => String))) 11 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else index

private def accountRunningOps : Ops (Account.Running Nat) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Account.instDecidableEqRunning a b) x y) ++ bit (useEq (fun a b => Account.instDecidableEqRunning.decEq a b) x y)
    else bit (useEq (@Account.instDecidableEqRunning Nat instDecidableEqNat) x y) ++ bit (useEq (@Account.instDecidableEqRunning.decEq Nat instDecidableEqNat) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Account.Running Nat) p => Account.instReprRunning.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Account.instReprRunning : Repr (Account.Running Nat))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (@Account.instReprRunning.repr Nat instReprNat) x p
       let b := (use1 (fun (i : Repr (Account.Running Nat)) => i) (@keep ({H : Type} → [Repr H] → Repr (Account.Running H)) (@Account.instReprRunning) Nat instReprNat)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := accountRunningTag
  zero := fun _ => default

private def accountChannelResetsTag (lam : Bool) (x : Account.ChannelResets Nat) : String :=
  let index := toString (if lam then x.ctorIdx else use1 (@Account.ChannelResets.ctorIdx Nat) x)
  if h : x.ctorIdx = 0 then
    let k := "none"
    let first := if lam then useElim (fun t p k => @Account.ChannelResets.none.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.ChannelResets.none.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.ChannelResets.ctorElim Nat (fun _ => String) 0 x h.symm (PULift.up k)
      else (keep (@Account.ChannelResets.ctorElim Nat (fun _ => String))) 0 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 1 then
    let k := "awaiting"
    let first := if lam then useElim (fun t p k => @Account.ChannelResets.awaiting.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.ChannelResets.awaiting.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.ChannelResets.ctorElim Nat (fun _ => String) 1 x h.symm (PULift.up k)
      else (keep (@Account.ChannelResets.ctorElim Nat (fun _ => String))) 1 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 2 then
    let k := (fun a0 => s!"endedEarly {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @Account.ChannelResets.endedEarly.elim Nat (fun _ => String) t p k) x h k
      else useElim (@Account.ChannelResets.endedEarly.elim Nat (fun _ => String)) x h k
    let second := if lam then @Account.ChannelResets.ctorElim Nat (fun _ => String) 2 x h.symm (PULift.up k)
      else (keep (@Account.ChannelResets.ctorElim Nat (fun _ => String))) 2 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else index

private def accountChannelResetsOps : Ops (Account.ChannelResets Nat) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Account.instDecidableEqChannelResets a b) x y) ++ bit (useEq (fun a b => Account.instDecidableEqChannelResets.decEq a b) x y)
    else bit (useEq (@Account.instDecidableEqChannelResets Nat instDecidableEqNat) x y) ++ bit (useEq (@Account.instDecidableEqChannelResets.decEq Nat instDecidableEqNat) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Account.ChannelResets Nat) p => Account.instReprChannelResets.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Account.instReprChannelResets : Repr (Account.ChannelResets Nat))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (@Account.instReprChannelResets.repr Nat instReprNat) x p
       let b := (use1 (fun (i : Repr (Account.ChannelResets Nat)) => i) (@keep ({H : Type} → [Repr H] → Repr (Account.ChannelResets H)) (@Account.instReprChannelResets) Nat instReprNat)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := accountChannelResetsTag
  zero := fun _ => default

private def accountEntryOps : Ops (Account.Entry Nat) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Account.instDecidableEqEntry a b) x y) ++ bit (useEq (fun a b => Account.instDecidableEqEntry.decEq a b) x y)
    else bit (useEq (@Account.instDecidableEqEntry Nat instDecidableEqNat) x y) ++ bit (useEq (@Account.instDecidableEqEntry.decEq Nat instDecidableEqNat) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Account.Entry Nat) p => Account.instReprEntry.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Account.instReprEntry : Repr (Account.Entry Nat))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (@Account.instReprEntry.repr Nat instReprNat) x p
       let b := (use1 (fun (i : Repr (Account.Entry Nat)) => i) (@keep ({H : Type} → [Repr H] → Repr (Account.Entry H)) (@Account.instReprEntry) Nat instReprNat)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := noTag
  zero := fun _ => default

private def accountStateOps : Ops (Account.State Nat) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Account.instDecidableEqState a b) x y) ++ bit (useEq (fun a b => Account.instDecidableEqState.decEq a b) x y)
    else bit (useEq (@Account.instDecidableEqState Nat instDecidableEqNat) x y) ++ bit (useEq (@Account.instDecidableEqState.decEq Nat instDecidableEqNat) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Account.State Nat) p => Account.instReprState.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Account.instReprState : Repr (Account.State Nat))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (@Account.instReprState.repr Nat instReprNat) x p
       let b := (use1 (fun (i : Repr (Account.State Nat)) => i) (@keep ({H : Type} → [Repr H] → Repr (Account.State H)) (@Account.instReprState) Nat instReprNat)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := noTag
  zero := fun _ => default

private def accountSteppedOps : Ops (Account.Stepped Nat) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Account.instDecidableEqStepped a b) x y) ++ bit (useEq (fun a b => Account.instDecidableEqStepped.decEq a b) x y)
    else bit (useEq (@Account.instDecidableEqStepped Nat instDecidableEqNat) x y) ++ bit (useEq (@Account.instDecidableEqStepped.decEq Nat instDecidableEqNat) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Account.Stepped Nat) p => Account.instReprStepped.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Account.instReprStepped : Repr (Account.Stepped Nat))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (@Account.instReprStepped.repr Nat instReprNat) x p
       let b := (use1 (fun (i : Repr (Account.Stepped Nat)) => i) (@keep ({H : Type} → [Repr H] → Repr (Account.Stepped H)) (@Account.instReprStepped) Nat instReprNat)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := noTag
  zero := fun _ => default

private def channelsAfterTag (lam : Bool) (x : Channels.After) : String :=
  let index := toString (if lam then x.ctorIdx else use1 (@Channels.After.ctorIdx ) x)
  if h : x.ctorIdx = 0 then
    let k := (fun a0 => s!"push {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @Channels.After.push.elim (fun _ => String) t p k) x h k
      else useElim (@Channels.After.push.elim (fun _ => String)) x h k
    let second := if lam then @Channels.After.ctorElim (fun _ => String) 0 x h.symm (PULift.up k)
      else (keep (@Channels.After.ctorElim (fun _ => String))) 0 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 1 then
    let k := (fun a0 => s!"difference {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @Channels.After.difference.elim (fun _ => String) t p k) x h k
      else useElim (@Channels.After.difference.elim (fun _ => String)) x h k
    let second := if lam then @Channels.After.ctorElim (fun _ => String) 1 x h.symm (PULift.up k)
      else (keep (@Channels.After.ctorElim (fun _ => String))) 1 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 2 then
    let k := "tooLong"
    let first := if lam then useElim (fun t p k => @Channels.After.tooLong.elim (fun _ => String) t p k) x h k
      else useElim (@Channels.After.tooLong.elim (fun _ => String)) x h k
    let second := if lam then @Channels.After.ctorElim (fun _ => String) 2 x h.symm (PULift.up k)
      else (keep (@Channels.After.ctorElim (fun _ => String))) 2 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 3 then
    let k := "reset"
    let first := if lam then useElim (fun t p k => @Channels.After.reset.elim (fun _ => String) t p k) x h k
      else useElim (@Channels.After.reset.elim (fun _ => String)) x h k
    let second := if lam then @Channels.After.ctorElim (fun _ => String) 3 x h.symm (PULift.up k)
      else (keep (@Channels.After.ctorElim (fun _ => String))) 3 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else index

private def channelsAfterOps : Ops (Channels.After) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Channels.instDecidableEqAfter a b) x y)
    else bit (useEq (Channels.instDecidableEqAfter) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Channels.After) p => Channels.instReprAfter.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Channels.instReprAfter : Repr (Channels.After))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (Channels.instReprAfter.repr) x p
       let b := (use1 (fun (i : Repr (Channels.After)) => i) (Channels.instReprAfter)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := channelsAfterTag
  zero := fun _ => default

private def channelsRunningTag (lam : Bool) (x : Channels.Running) : String :=
  let index := toString (if lam then x.ctorIdx else use1 (@Channels.Running.ctorIdx ) x)
  if h : x.ctorIdx = 0 then
    let k := (fun a0 a1 => s!"read {fmt (repr a0)} {fmt (repr a1)}")
    let first := if lam then useElim (fun t p k => @Channels.Running.read.elim (fun _ => String) t p k) x h k
      else useElim (@Channels.Running.read.elim (fun _ => String)) x h k
    let second := if lam then @Channels.Running.ctorElim (fun _ => String) 0 x h.symm (PULift.up k)
      else (keep (@Channels.Running.ctorElim (fun _ => String))) 0 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 1 then
    let k := (fun a0 a1 a2 a3 => s!"request {fmt (repr a0)} {fmt (repr a1)} {fmt (repr a2)} {fmt (repr a3)}")
    let first := if lam then useElim (fun t p k => @Channels.Running.request.elim (fun _ => String) t p k) x h k
      else useElim (@Channels.Running.request.elim (fun _ => String)) x h k
    let second := if lam then @Channels.Running.ctorElim (fun _ => String) 1 x h.symm (PULift.up k)
      else (keep (@Channels.Running.ctorElim (fun _ => String))) 1 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 2 then
    let k := (fun a0 a1 a2 a3 => s!"retry {fmt (repr a0)} {fmt (repr a1)} {fmt (repr a2)} {fmt (repr a3)}")
    let first := if lam then useElim (fun t p k => @Channels.Running.retry.elim (fun _ => String) t p k) x h k
      else useElim (@Channels.Running.retry.elim (fun _ => String)) x h k
    let second := if lam then @Channels.Running.ctorElim (fun _ => String) 2 x h.symm (PULift.up k)
      else (keep (@Channels.Running.ctorElim (fun _ => String))) 2 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 3 then
    let k := (fun a0 a1 a2 => s!"commit {fmt (repr a0)} {fmt (repr a1)} {fmt (repr a2)}")
    let first := if lam then useElim (fun t p k => @Channels.Running.commit.elim (fun _ => String) t p k) x h k
      else useElim (@Channels.Running.commit.elim (fun _ => String)) x h k
    let second := if lam then @Channels.Running.ctorElim (fun _ => String) 3 x h.symm (PULift.up k)
      else (keep (@Channels.Running.ctorElim (fun _ => String))) 3 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else index

private def channelsRunningOps : Ops (Channels.Running) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Channels.instDecidableEqRunning a b) x y) ++ bit (useEq (fun a b => Channels.instDecidableEqRunning.decEq a b) x y)
    else bit (useEq (Channels.instDecidableEqRunning) x y) ++ bit (useEq (Channels.instDecidableEqRunning.decEq) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Channels.Running) p => Channels.instReprRunning.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Channels.instReprRunning : Repr (Channels.Running))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (Channels.instReprRunning.repr) x p
       let b := (use1 (fun (i : Repr (Channels.Running)) => i) (Channels.instReprRunning)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := channelsRunningTag
  zero := fun _ => default

private def channelsChannelOps : Ops (Channels.Channel Nat) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Channels.instDecidableEqChannel a b) x y) ++ bit (useEq (fun a b => Channels.instDecidableEqChannel.decEq a b) x y)
    else bit (useEq (@Channels.instDecidableEqChannel Nat instDecidableEqNat) x y) ++ bit (useEq (@Channels.instDecidableEqChannel.decEq Nat instDecidableEqNat) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Channels.Channel Nat) p => Channels.instReprChannel.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Channels.instReprChannel : Repr (Channels.Channel Nat))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (@Channels.instReprChannel.repr Nat instReprNat) x p
       let b := (use1 (fun (i : Repr (Channels.Channel Nat)) => i) (@keep ({H : Type} → [Repr H] → Repr (Channels.Channel H)) (@Channels.instReprChannel) Nat instReprNat)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := noTag
  zero := fun _ => default

private def channelsStateOps : Ops (Channels.State Nat) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Channels.instDecidableEqState a b) x y) ++ bit (useEq (fun a b => Channels.instDecidableEqState.decEq a b) x y)
    else bit (useEq (@Channels.instDecidableEqState Nat instDecidableEqNat) x y) ++ bit (useEq (@Channels.instDecidableEqState.decEq Nat instDecidableEqNat) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Channels.State Nat) p => Channels.instReprState.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Channels.instReprState : Repr (Channels.State Nat))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (@Channels.instReprState.repr Nat instReprNat) x p
       let b := (use1 (fun (i : Repr (Channels.State Nat)) => i) (@keep ({H : Type} → [Repr H] → Repr (Channels.State H)) (@Channels.instReprState) Nat instReprNat)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := noTag
  zero := fun _ => default

private def channelsSequencedOps : Ops (Channels.Sequenced Nat) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Channels.instDecidableEqSequenced a b) x y) ++ bit (useEq (fun a b => Channels.instDecidableEqSequenced.decEq a b) x y)
    else bit (useEq (@Channels.instDecidableEqSequenced Nat instDecidableEqNat) x y) ++ bit (useEq (@Channels.instDecidableEqSequenced.decEq Nat instDecidableEqNat) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Channels.Sequenced Nat) p => Channels.instReprSequenced.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Channels.instReprSequenced : Repr (Channels.Sequenced Nat))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (@Channels.instReprSequenced.repr Nat instReprNat) x p
       let b := (use1 (fun (i : Repr (Channels.Sequenced Nat)) => i) (@keep ({H : Type} → [Repr H] → Repr (Channels.Sequenced H)) (@Channels.instReprSequenced) Nat instReprNat)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := noTag
  zero := fun _ => default

private def channelsSteppedOps : Ops (Channels.Stepped Nat) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Channels.instDecidableEqStepped a b) x y) ++ bit (useEq (fun a b => Channels.instDecidableEqStepped.decEq a b) x y)
    else bit (useEq (@Channels.instDecidableEqStepped Nat instDecidableEqNat) x y) ++ bit (useEq (@Channels.instDecidableEqStepped.decEq Nat instDecidableEqNat) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Channels.Stepped Nat) p => Channels.instReprStepped.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Channels.instReprStepped : Repr (Channels.Stepped Nat))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (@Channels.instReprStepped.repr Nat instReprNat) x p
       let b := (use1 (fun (i : Repr (Channels.Stepped Nat)) => i) (@keep ({H : Type} → [Repr H] → Repr (Channels.Stepped H)) (@Channels.instReprStepped) Nat instReprNat)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := noTag
  zero := fun _ => default

private def countersWantTag (lam : Bool) (x : Counters.Want) : String :=
  let index := toString (if lam then x.ctorIdx else use1 (@Counters.Want.ctorIdx ) x)
  if h : x.ctorIdx = 0 then
    let k := (fun a0 => s!"confirm {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @Counters.Want.confirm.elim (fun _ => String) t p k) x h k
      else useElim (@Counters.Want.confirm.elim (fun _ => String)) x h k
    let second := if lam then @Counters.Want.ctorElim (fun _ => String) 0 x h.symm (PULift.up k)
      else (keep (@Counters.Want.ctorElim (fun _ => String))) 0 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 1 then
    let k := (fun a0 a1 a2 => s!"fill {fmt (repr a0)} {fmt (repr a1)} {fmt (repr a2)}")
    let first := if lam then useElim (fun t p k => @Counters.Want.fill.elim (fun _ => String) t p k) x h k
      else useElim (@Counters.Want.fill.elim (fun _ => String)) x h k
    let second := if lam then @Counters.Want.ctorElim (fun _ => String) 1 x h.symm (PULift.up k)
      else (keep (@Counters.Want.ctorElim (fun _ => String))) 1 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 2 then
    let k := (fun a0 a1 => s!"readAll {fmt (repr a0)} {fmt (repr a1)}")
    let first := if lam then useElim (fun t p k => @Counters.Want.readAll.elim (fun _ => String) t p k) x h k
      else useElim (@Counters.Want.readAll.elim (fun _ => String)) x h k
    let second := if lam then @Counters.Want.ctorElim (fun _ => String) 2 x h.symm (PULift.up k)
      else (keep (@Counters.Want.ctorElim (fun _ => String))) 2 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else index

private def countersWantOps : Ops (Counters.Want) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Counters.instDecidableEqWant a b) x y) ++ bit (useEq (fun a b => Counters.instDecidableEqWant.decEq a b) x y)
    else bit (useEq (Counters.instDecidableEqWant) x y) ++ bit (useEq (Counters.instDecidableEqWant.decEq) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Counters.Want) p => Counters.instReprWant.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Counters.instReprWant : Repr (Counters.Want))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (Counters.instReprWant.repr) x p
       let b := (use1 (fun (i : Repr (Counters.Want)) => i) (Counters.instReprWant)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := countersWantTag
  zero := fun _ => default

private def countersSlotTag (lam : Bool) (x : Counters.Slot) : String :=
  let index := toString (if lam then x.ctorIdx else use1 (@Counters.Slot.ctorIdx ) x)
  if h : x.ctorIdx = 0 then
    let k := (fun a0 => s!"confirm {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @Counters.Slot.confirm.elim (fun _ => String) t p k) x h k
      else useElim (@Counters.Slot.confirm.elim (fun _ => String)) x h k
    let second := if lam then @Counters.Slot.ctorElim (fun _ => String) 0 x h.symm (PULift.up k)
      else (keep (@Counters.Slot.ctorElim (fun _ => String))) 0 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 1 then
    let k := (fun a0 => s!"fill {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @Counters.Slot.fill.elim (fun _ => String) t p k) x h k
      else useElim (@Counters.Slot.fill.elim (fun _ => String)) x h k
    let second := if lam then @Counters.Slot.ctorElim (fun _ => String) 1 x h.symm (PULift.up k)
      else (keep (@Counters.Slot.ctorElim (fun _ => String))) 1 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 2 then
    let k := (fun a0 => s!"readAll {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @Counters.Slot.readAll.elim (fun _ => String) t p k) x h k
      else useElim (@Counters.Slot.readAll.elim (fun _ => String)) x h k
    let second := if lam then @Counters.Slot.ctorElim (fun _ => String) 2 x h.symm (PULift.up k)
      else (keep (@Counters.Slot.ctorElim (fun _ => String))) 2 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else index

private def countersSlotOps : Ops (Counters.Slot) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Counters.instDecidableEqSlot a b) x y) ++ bit (useEq (fun a b => Counters.instDecidableEqSlot.decEq a b) x y)
    else bit (useEq (Counters.instDecidableEqSlot) x y) ++ bit (useEq (Counters.instDecidableEqSlot.decEq) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Counters.Slot) p => Counters.instReprSlot.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Counters.instReprSlot : Repr (Counters.Slot))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (Counters.instReprSlot.repr) x p
       let b := (use1 (fun (i : Repr (Counters.Slot)) => i) (Counters.instReprSlot)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := countersSlotTag
  zero := fun _ => default

private def countersStageTag (lam : Bool) (x : Counters.Stage) : String :=
  let index := toString (if lam then x.ctorIdx else use1 (@Counters.Stage.ctorIdx ) x)
  if h : x.ctorIdx = 0 then
    let k := "request"
    let first := if lam then useElim (fun t p k => @Counters.Stage.request.elim (fun _ => String) t p k) x h k
      else useElim (@Counters.Stage.request.elim (fun _ => String)) x h k
    let second := if lam then @Counters.Stage.ctorElim (fun _ => String) 0 x h.symm (PULift.up k)
      else (keep (@Counters.Stage.ctorElim (fun _ => String))) 0 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 1 then
    let k := "committing"
    let first := if lam then useElim (fun t p k => @Counters.Stage.committing.elim (fun _ => String) t p k) x h k
      else useElim (@Counters.Stage.committing.elim (fun _ => String)) x h k
    let second := if lam then @Counters.Stage.ctorElim (fun _ => String) 1 x h.symm (PULift.up k)
      else (keep (@Counters.Stage.ctorElim (fun _ => String))) 1 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else index

private def countersStageOps : Ops (Counters.Stage) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Counters.instDecidableEqStage a b) x y)
    else bit (useEq (Counters.instDecidableEqStage) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Counters.Stage) p => Counters.instReprStage.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Counters.instReprStage : Repr (Counters.Stage))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (Counters.instReprStage.repr) x p
       let b := (use1 (fun (i : Repr (Counters.Stage)) => i) (Counters.instReprStage)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := countersStageTag
  zero := fun _ => default

private def countersOpOps : Ops (Counters.Op) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Counters.instDecidableEqOp a b) x y) ++ bit (useEq (fun a b => Counters.instDecidableEqOp.decEq a b) x y)
    else bit (useEq (Counters.instDecidableEqOp) x y) ++ bit (useEq (Counters.instDecidableEqOp.decEq) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Counters.Op) p => Counters.instReprOp.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Counters.instReprOp : Repr (Counters.Op))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (Counters.instReprOp.repr) x p
       let b := (use1 (fun (i : Repr (Counters.Op)) => i) (Counters.instReprOp)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := noTag
  zero := fun _ => default

private def countersWaitingOps : Ops (Counters.Waiting) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Counters.instDecidableEqWaiting a b) x y) ++ bit (useEq (fun a b => Counters.instDecidableEqWaiting.decEq a b) x y)
    else bit (useEq (Counters.instDecidableEqWaiting) x y) ++ bit (useEq (Counters.instDecidableEqWaiting.decEq) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Counters.Waiting) p => Counters.instReprWaiting.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Counters.instReprWaiting : Repr (Counters.Waiting))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (Counters.instReprWaiting.repr) x p
       let b := (use1 (fun (i : Repr (Counters.Waiting)) => i) (Counters.instReprWaiting)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := noTag
  zero := fun _ => default

private def countersStateOps : Ops (Counters.State) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Counters.instDecidableEqState a b) x y) ++ bit (useEq (fun a b => Counters.instDecidableEqState.decEq a b) x y)
    else bit (useEq (Counters.instDecidableEqState) x y) ++ bit (useEq (Counters.instDecidableEqState.decEq) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Counters.State) p => Counters.instReprState.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Counters.instReprState : Repr (Counters.State))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (Counters.instReprState.repr) x p
       let b := (use1 (fun (i : Repr (Counters.State)) => i) (Counters.instReprState)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := noTag
  zero := fun _ => default

private def countersSteppedOps : Ops (Counters.Stepped Nat) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Counters.instDecidableEqStepped a b) x y) ++ bit (useEq (fun a b => Counters.instDecidableEqStepped.decEq a b) x y)
    else bit (useEq (@Counters.instDecidableEqStepped Nat instDecidableEqNat) x y) ++ bit (useEq (@Counters.instDecidableEqStepped.decEq Nat instDecidableEqNat) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Counters.Stepped Nat) p => Counters.instReprStepped.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Counters.instReprStepped : Repr (Counters.Stepped Nat))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (@Counters.instReprStepped.repr Nat instReprNat) x p
       let b := (use1 (fun (i : Repr (Counters.Stepped Nat)) => i) (@keep ({H : Type} → [Repr H] → Repr (Counters.Stepped H)) (@Counters.instReprStepped) Nat instReprNat)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := noTag
  zero := fun _ => default

private def outboxStageTag (lam : Bool) (x : Outbox.Stage) : String :=
  let index := toString (if lam then x.ctorIdx else use1 (@Outbox.Stage.ctorIdx ) x)
  if h : x.ctorIdx = 0 then
    let k := "request"
    let first := if lam then useElim (fun t p k => @Outbox.Stage.request.elim (fun _ => String) t p k) x h k
      else useElim (@Outbox.Stage.request.elim (fun _ => String)) x h k
    let second := if lam then @Outbox.Stage.ctorElim (fun _ => String) 0 x h.symm (PULift.up k)
      else (keep (@Outbox.Stage.ctorElim (fun _ => String))) 0 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 1 then
    let k := "committing"
    let first := if lam then useElim (fun t p k => @Outbox.Stage.committing.elim (fun _ => String) t p k) x h k
      else useElim (@Outbox.Stage.committing.elim (fun _ => String)) x h k
    let second := if lam then @Outbox.Stage.ctorElim (fun _ => String) 1 x h.symm (PULift.up k)
      else (keep (@Outbox.Stage.ctorElim (fun _ => String))) 1 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else index

private def outboxStageOps : Ops (Outbox.Stage) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Outbox.instDecidableEqStage a b) x y)
    else bit (useEq (Outbox.instDecidableEqStage) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Outbox.Stage) p => Outbox.instReprStage.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Outbox.instReprStage : Repr (Outbox.Stage))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (Outbox.instReprStage.repr) x p
       let b := (use1 (fun (i : Repr (Outbox.Stage)) => i) (Outbox.instReprStage)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := outboxStageTag
  zero := fun _ => default

private def outboxOpOps : Ops (Outbox.Op) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Outbox.instDecidableEqOp a b) x y) ++ bit (useEq (fun a b => Outbox.instDecidableEqOp.decEq a b) x y)
    else bit (useEq (Outbox.instDecidableEqOp) x y) ++ bit (useEq (Outbox.instDecidableEqOp.decEq) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Outbox.Op) p => Outbox.instReprOp.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Outbox.instReprOp : Repr (Outbox.Op))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (Outbox.instReprOp.repr) x p
       let b := (use1 (fun (i : Repr (Outbox.Op)) => i) (Outbox.instReprOp)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := noTag
  zero := fun _ => default

private def outboxWaitingOps : Ops (Outbox.Waiting) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Outbox.instDecidableEqWaiting a b) x y) ++ bit (useEq (fun a b => Outbox.instDecidableEqWaiting.decEq a b) x y)
    else bit (useEq (Outbox.instDecidableEqWaiting) x y) ++ bit (useEq (Outbox.instDecidableEqWaiting.decEq) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Outbox.Waiting) p => Outbox.instReprWaiting.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Outbox.instReprWaiting : Repr (Outbox.Waiting))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (Outbox.instReprWaiting.repr) x p
       let b := (use1 (fun (i : Repr (Outbox.Waiting)) => i) (Outbox.instReprWaiting)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := noTag
  zero := fun _ => default

private def outboxStateOps : Ops (Outbox.State) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Outbox.instDecidableEqState a b) x y) ++ bit (useEq (fun a b => Outbox.instDecidableEqState.decEq a b) x y)
    else bit (useEq (Outbox.instDecidableEqState) x y) ++ bit (useEq (Outbox.instDecidableEqState.decEq) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Outbox.State) p => Outbox.instReprState.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Outbox.instReprState : Repr (Outbox.State))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (Outbox.instReprState.repr) x p
       let b := (use1 (fun (i : Repr (Outbox.State)) => i) (Outbox.instReprState)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := noTag
  zero := fun _ => default

private def outboxSteppedOps : Ops (Outbox.Stepped Nat) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Outbox.instDecidableEqStepped a b) x y) ++ bit (useEq (fun a b => Outbox.instDecidableEqStepped.decEq a b) x y)
    else bit (useEq (@Outbox.instDecidableEqStepped Nat instDecidableEqNat) x y) ++ bit (useEq (@Outbox.instDecidableEqStepped.decEq Nat instDecidableEqNat) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Outbox.Stepped Nat) p => Outbox.instReprStepped.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Outbox.instReprStepped : Repr (Outbox.Stepped Nat))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (@Outbox.instReprStepped.repr Nat instReprNat) x p
       let b := (use1 (fun (i : Repr (Outbox.Stepped Nat)) => i) (@keep ({H : Type} → [Repr H] → Repr (Outbox.Stepped H)) (@Outbox.instReprStepped) Nat instReprNat)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := noTag
  zero := fun _ => default

private def priorityStateOps : Ops (Priority.State) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Priority.instDecidableEqState a b) x y) ++ bit (useEq (fun a b => Priority.instDecidableEqState.decEq a b) x y)
    else bit (useEq (Priority.instDecidableEqState) x y) ++ bit (useEq (Priority.instDecidableEqState.decEq) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Priority.State) p => Priority.instReprState.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Priority.instReprState : Repr (Priority.State))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (Priority.instReprState.repr) x p
       let b := (use1 (fun (i : Repr (Priority.State)) => i) (Priority.instReprState)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := noTag
  zero := fun _ => default

private def prioritySteppedOps : Ops (Priority.Stepped) where
  eq := fun lam x y => if lam then bit (useEq (fun a b => Priority.instDecidableEqStepped a b) x y) ++ bit (useEq (fun a b => Priority.instDecidableEqStepped.decEq a b) x y)
    else bit (useEq (Priority.instDecidableEqStepped) x y) ++ bit (useEq (Priority.instDecidableEqStepped.decEq) x y)
  repr := fun lam x p => if lam then
      (let a := use2 (fun (a : Priority.Stepped) p => Priority.instReprStepped.repr a p) x p
       let b := (use1 (fun (_ : Unit) => (Priority.instReprStepped : Repr (Priority.Stepped))) ()).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
    else
      (let a := use2 (Priority.instReprStepped.repr) x p
       let b := (use1 (fun (i : Repr (Priority.Stepped)) => i) (Priority.instReprStepped)).reprPrec x p
       if fmt a == fmt b then a else a ++ " / " ++ b)
  tag := noTag
  zero := fun _ => default

private def beforeStartTag (lam : Bool) (x : BeforeStart) : String :=
  let index := toString (if lam then x.ctorIdx else use1 (@BeforeStart.ctorIdx ) x)
  if h : x.ctorIdx = 0 then
    let k := "runs"
    let first := if lam then useElim (fun t p k => @BeforeStart.runs.elim (fun _ => String) t p k) x h k
      else useElim (@BeforeStart.runs.elim (fun _ => String)) x h k
    let second := if lam then @BeforeStart.ctorElim (fun _ => String) 0 x h.symm (PULift.up k)
      else (keep (@BeforeStart.ctorElim (fun _ => String))) 0 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 1 then
    let k := "dropped"
    let first := if lam then useElim (fun t p k => @BeforeStart.dropped.elim (fun _ => String) t p k) x h k
      else useElim (@BeforeStart.dropped.elim (fun _ => String)) x h k
    let second := if lam then @BeforeStart.ctorElim (fun _ => String) 1 x h.symm (PULift.up k)
      else (keep (@BeforeStart.ctorElim (fun _ => String))) 1 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 2 then
    let k := "kept"
    let first := if lam then useElim (fun t p k => @BeforeStart.kept.elim (fun _ => String) t p k) x h k
      else useElim (@BeforeStart.kept.elim (fun _ => String)) x h k
    let second := if lam then @BeforeStart.ctorElim (fun _ => String) 2 x h.symm (PULift.up k)
      else (keep (@BeforeStart.ctorElim (fun _ => String))) 2 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else index

private def beforeStartOps : Ops BeforeStart where
  eq := fun lam x y => if lam then bit (useEq (fun a b => instDecidableEqBeforeStart a b) x y)
    else bit (useEq instDecidableEqBeforeStart x y)
  repr := fun lam x p => if lam then use2 (fun (a : BeforeStart) p => instReprBeforeStart.repr a p) x p
    else use2 instReprBeforeStart.repr x p
  tag := beforeStartTag
  zero := fun _ => .runs

private def holdRuleTag (lam : Bool) (x : HoldRule Nat) : String :=
  let index := toString (if lam then x.ctorIdx else use1 (@HoldRule.ctorIdx Nat) x)
  if h : x.ctorIdx = 0 then
    let k := (fun a0 => s!"consumed {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @HoldRule.consumed.elim Nat (fun _ => String) t p k) x h k
      else useElim (@HoldRule.consumed.elim Nat (fun _ => String)) x h k
    let second := if lam then @HoldRule.ctorElim Nat (fun _ => String) 0 x h.symm (PULift.up k)
      else (keep (@HoldRule.ctorElim Nat (fun _ => String))) 0 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else if h : x.ctorIdx = 1 then
    let k := (fun a0 => s!"pass {fmt (repr a0)}")
    let first := if lam then useElim (fun t p k => @HoldRule.pass.elim Nat (fun _ => String) t p k) x h k
      else useElim (@HoldRule.pass.elim Nat (fun _ => String)) x h k
    let second := if lam then @HoldRule.ctorElim Nat (fun _ => String) 1 x h.symm (PULift.up k)
      else (keep (@HoldRule.ctorElim Nat (fun _ => String))) 1 x h.symm (PULift.up k)
    index ++ " " ++ first ++ (if first == second then "" else " / " ++ second)
  else index

private def observe : List String → P String
  | kind :: rest =>
    match kind with
    | "A.Op" => run (words op) accountOpOps rest
    | "A.AfterCommit" => run (afterCommit) accountAfterCommitOps rest
    | "A.Running" => run (words running) accountRunningOps rest
    | "A.ChannelResets" => run (words channelResets) accountChannelResetsOps rest
    | "A.Entry" => run (accountEntry) accountEntryOps rest
    | "A.State" => run (accountState) accountStateOps rest
    | "A.Stepped" => run (accountStepped) accountSteppedOps rest
    | "C.After" => run (words after) channelsAfterOps rest
    | "C.Running" => run (words channelRunning) channelsRunningOps rest
    | "C.Channel" => run (channel) channelsChannelOps rest
    | "C.State" => run (channelState) channelsStateOps rest
    | "C.Sequenced" => run (sequenced) channelsSequencedOps rest
    | "C.Stepped" => run (channelStepped) channelsSteppedOps rest
    | "N.Want" => run (words want) countersWantOps rest
    | "N.Slot" => run (words counterSlot) countersSlotOps rest
    | "N.Stage" => run (words counterStage) countersStageOps rest
    | "N.Op" => run (counterOp) countersOpOps rest
    | "N.Waiting" => run (counterWaiting) countersWaitingOps rest
    | "N.State" => run (counterState) countersStateOps rest
    | "N.Stepped" => run (countersStepped) countersSteppedOps rest
    | "O.Stage" => run (words outboxStage) outboxStageOps rest
    | "O.Op" => run (outboxOp) outboxOpOps rest
    | "O.Waiting" => run (outboxWaiting) outboxWaitingOps rest
    | "O.State" => run (outboxState) outboxStateOps rest
    | "O.Stepped" => run (outboxStepped) outboxSteppedOps rest
    | "P.State" => run (priorityState) priorityStateOps rest
    | "P.Stepped" => run (priorityStepped) prioritySteppedOps rest
    | "S.BeforeStart" => run (words beforeStart) beforeStartOps rest
    | "S.HoldRule" =>
      match rest with
      | ["tag", v, a] => do return holdRuleTag (v == "l") (← words holdRule a)
      | _ => none
    | _ => none
  | _ => none

end Step3DerivedProbe

def main (args : List String) : IO Unit := do
  for arg in args do
    match Step3DerivedProbe.observe (arg.splitOn "|") with
    | some out => IO.println out
    | none => throw (IO.userError s!"invalid {arg}")
