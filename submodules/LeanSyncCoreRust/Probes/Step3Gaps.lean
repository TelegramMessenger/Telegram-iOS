import SyncCore.One.Host

open SyncCore SyncCore.One

namespace Step3GapsProbe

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

private def refKind : String → P Refs.Kind
  | "reply" => some .reply
  | "message" => some .message
  | "story" => some .story
  | "topic" => some .topic
  | "emoji" => some .emoji
  | _ => none

private def refKey (s : String) : P Refs.Key :=
  match s.splitOn "." with
  | [k, p] => do return ⟨← num p, ← refKind k⟩
  | _ => none

private def source : String → P History.Source
  | "opener" => some .opener
  | "view" => some .view
  | "sparse" => some .sparse
  | "thread" => some .thread
  | "preload" => some .preload
  | "validation" => some .validation
  | _ => none

private def shapedEntry (peer : Nat) (thread : Option Nat) (direction : History.Direction) (count : Nat)
    (shape : String) : History.Entry :=
  let marked (c : Char) := shape.toList.contains c
  { key := ⟨peer, thread, 0⟩, direction, count,
    shape := { aroundInfers := marked 'i', sparseAround := marked 's', implicit := marked 'm',
               reconciles := marked 'r', validates := marked 'v', occupied := marked 'o' } }

private def entry (s : String) : P History.Entry :=
  match s.splitOn "." with
  | [peer, thread, "r", a, b, count, shape] => do
    return shapedEntry (← num peer) (← optP num thread) (.range (← num a) (← num b)) (← num count) shape
  | [peer, thread, "a", a, count, shape] => do
    return shapedEntry (← num peer) (← optP num thread) (.around (← num a)) (← num count) shape
  | _ => none

private def pageEntry (s : String) : P PageEntry :=
  match s.splitOn "=" with
  | [c, r] => do return ⟨← optP chan c, ← (r.splitOn ".").mapM num⟩
  | _ => none

private def top (s : String) : P ChannelTop :=
  match s.splitOn "=" with
  | [c, r] => do return ⟨← chan c, ← (r.splitOn ".").mapM num, false⟩
  | [c, r, st] => do return ⟨← chan c, ← (r.splitOn ".").mapM num, ← flag st⟩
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

@[noinline, nospecialize] private def keep {β : Sort u} (f : β) : β := f

private def show' {α : Type} [Repr α] (a : α) : String :=
  (((repr a).pretty 1000000).replace "\n" " ").replace "SyncCore." ""

private def bit (b : Bool) : String := if b then "1" else "0"

private def account (s : Account.Stepped Nat) : String :=
  show' (s.state.queue.map fun e => (e.op, e.running)) ++ " " ++ show' s.state.channelResets ++ " " ++ show' s.effects

private def channelStep (id : ChannelId) (s : Channels.Stepped Nat) : String :=
  show' (s.state.get id) ++ " " ++ show' s.effects

private def counters (s : Counters.Stepped Nat) : String :=
  show' s.state.unsettled ++ " " ++ show' s.state.reAskTimers ++ " " ++ show' s.effects

private def outboxed (s : Outbox.Stepped Nat) : String :=
  show' s.state.wanted ++ " " ++ show' s.state.waiting ++ " " ++ show' s.effects

private def config : Config := ⟨.mainApp, 70, 37, 100, 1000⟩

private def named (s : State Nat) : String :=
  show' s.glue.page.named ++ " " ++ show' s.glue.page.tops

private def naming (call : String) : P (List ChannelId × List ChannelTop) := do
  let [c, t] := call.splitOn "/" | none
  return (← listP chan c, ← many "&" top t)

private def kept (s : State Nat) : String :=
  show' s.glue.kept.refs ++ " " ++ show' (s.glue.kept.history.map fun x => (x.1, x.2.key.peer))

private def pairs (s : String) : P (History.Source × History.Entry) := do
  let [a, b] := s.splitOn "~" | none
  return (← source a, ← entry b)

private def holding (refs history : String) : P (State Nat) := do
  let s : State Nat := initial config
  return { s with glue := { s.glue with kept := { s.glue.kept with
    refs := ← listP refKey refs, history := ← many "&" pairs history } } }

private def held : HoldRule Nat → String
  | .consumed s => "consumed " ++ kept s
  | .pass s => "pass " ++ kept s

private def priorityEffectP : String → P Priority.Effect
  | "release" => some (.release .background false)
  | "capped" => some (.release .background true)
  | "hold" => some (.hold .background)
  | "timer" => some (.startTimer ⟨1⟩ 2)
  | _ => none

private def observe : List String → P String
  | ["ontimer", s] => do return account (← accountState s).onTimer
  | ["onprobed", s] => do return account (← accountState s).onProbed
  | ["resetsended", s, e] => do return account ((← accountState s).onChannelResetsEnded (← optP num e))
  | ["pollorwait", s, id] => do
    let st ← channelState s
    let i ← chan id
    return channelStep i (st.pollOrWait i (st.get i))
  | ["sequenceheld", s, id] => do
    let st ← channelState s
    let i ← chan id
    return channelStep i (st.sequenceHeld i (st.get i))
  | ["awaits", c, t] => do return bit ((← channel c).awaits (← tok t))
  | ["haswork", c] => do return bit (Priority.channelHasWork (← channel c))
  | ["startsreset", s, t, id] => do
    return show' (Priority.startsReset (← channelState s) (.readState (← tok t) (← chan id) : Channels.Effect Nat))
  | ["reasklater", s, k] => do return counters ((← counterState s).reAskLater (← counterKey k))
  | ["confirmany", s] => do return show' ((← counterState s).confirmRequest fun _ => true)
  | ["confirmchats", s] => do return show' ((← counterState s).confirmRequest Counters.Want.isChatConfirm)
  | ["insertwant", front, wanted, e] => do
    return show' (Outbox.insertWant (← flag front) (← many "&" outboxEntry wanted) (← outboxEntry e))
  | ["enqueue", s, e] => do return outboxed ((← outboxState s).enqueue (← outboxEntry e))
  | ["firstpage", store, names, tops, size] => do
    return show' (rankedFirstPage (← many "&" pageEntry store) (← listP chan names) (← many "&" top tops) (← num size))
  | ["name", first, second] => do
    let (c, t) ← naming first
    let (d, u) ← naming second
    let s : State Nat := (initial config).name c t
    return named s ++ " | " ++ named (s.name d u)
  | ["holdpost", refs, history, "drop", k] => do
    return held ((← holding refs history).holdPost (.refs (.dropped (← refKey k))))
  | ["holdpost", refs, history, "unwant", e] => do
    let (a, b) ← pairs e
    return held ((← holding refs history).holdPost (.history (.unwanted a b)))
  | ["priorityeq", s, a, b] => do
    let state ← priorityState s
    let x : Priority.Stepped := { state, effects := ← manyA "," priorityEffectP a }
    let y : Priority.Stepped := { state, effects := ← manyA "," priorityEffectP b }
    return bit (decide (x = y))
  | ["priorityrepr", s, a] => do
    let state ← priorityState s
    let x : Priority.Stepped := { state, effects := ← manyA "," priorityEffectP a }
    return show' x
  | ["tokens", a, c] => do
    let account ← words running a
    let channel ← words channelRunning c
    let first := @keep ({H : Type} → Account.Running H → Token) (@Account.Running.token) Nat account
    let second := keep Channels.Running.token channel
    return s!"{first.n} {second.n}"
  | ["runbatch", s, g, sources] => do
    let state ← accountState s
    let run := @keep ({H : Type} → Account.State H → Array (UpdateGroup H) → Array H → Account.Stepped H)
      (@Account.State.runBatch) Nat
    return account (run state (← groups g) (← arrP num sources))
  | ["putbackall", s, ws] => do
    let state ← counterState s
    return show' (keep Counters.State.putBackAll state (← many "&" (words want) ws)).wanted
  | ["fresh"] => some (bit (keep One.Host.oneHead (keep One.Host.oneInitial config)).isSome)
  | ["hostheld", t, pull] => do return bit (keep Priority.Host.outboxEntryHeld (← tag t) (← flag pull))
  | _ => none

end Step3GapsProbe

def main (args : List String) : IO Unit := do
  for arg in args do
    match Step3GapsProbe.observe (arg.splitOn "|") with
    | some out => IO.println out
    | none => throw (IO.userError s!"invalid {arg}")
