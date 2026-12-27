import SyncCore.One.Host

open SyncCore SyncCore.One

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

private def hole (s : String) : P ChatList.Hole :=
  match s.splitOn "." with
  | [f, t, m, p] => do return ⟨← num f, ⟨← num t, ← num m, ← num p⟩⟩
  | _ => none

private def chatListInput : List String → P (ChatList.Input Nat)
  | ["want", h] => do return .wanted (← hole h)
  | ["unwant", h] => do return .unwanted (← hole h)
  | ["page", t] => do return .answered (← tok t) (.page 9)
  | ["same", t] => do return .answered (← tok t) .notModified
  | ["stale", t] => do return .answered (← tok t) .stale
  | ["fail", t, e] => do return .answered (← tok t) (.failed (← err e))
  | ["ok", t] => do return .committed (← tok t) .applied
  | ["gone", t] => do return .committed (← tok t) .holeGone
  | ["timer", t] => do return .timerFired (← tok t)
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

private def historyInput : List String → P (History.Input Nat)
  | ["want", s, e] => do return .wanted (← source s) (← entry e)
  | ["unwant", s, e] => do return .unwanted (← source s) (← entry e)
  | ["page", t, ids, total, offset, inexact] => do
    return .answered (← tok t) (.page 10 (← listP num ids) (← optP num total) (← optP num offset) (← flag inexact))
  | ["same", t] => do return .answered (← tok t) .notModified
  | ["fail", t, e] => do return .answered (← tok t) (.failed (← err e))
  | ["private", t] => do return .answered (← tok t) .unavailable
  | ["cand", t, ids] => do return .candidates (← tok t) (← listP num ids)
  | ["conf", t, ids] => do return .confirmed (← tok t) (← listP num ids)
  | ["conffail", t, e] => do return .confirmFailed (← tok t) (← err e)
  | ["ok", t] => do return .committed (← tok t) .applied
  | ["stale", t] => do return .committed (← tok t) .stale
  | ["guarded", t] => do return .committed (← tok t) .guarded
  | ["raced", t] => do return .committed (← tok t) .raced
  | ["timer", t] => do return .timerFired (← tok t)
  | ["reset", p] => do return .resetPeer (← num p)
  | _ => none

private def topicHole (s : String) : P TopicList.Hole :=
  match s.splitOn "." with
  | [p] => do return ⟨← num p, none⟩
  | [p, a, b, c] => do return ⟨← num p, some ⟨← num a, ← num b, ← num c⟩⟩
  | _ => none

private def topicInput : List String → P (TopicList.Input Nat)
  | ["want", h] => do return .wanted (← topicHole h)
  | ["unwant", h] => do return .unwanted (← topicHole h)
  | ["page", t, left] => do return .answered (← tok t) (.page 11 (← listP num left))
  | ["stale", t] => do return .answered (← tok t) .stale
  | ["fail", t, e] => do return .answered (← tok t) (.failed (← err e))
  | ["conf", t, h, gone] => do return .confirmed (← tok t) (← topicHole h) (← listP num gone)
  | ["conffail", t, e] => do return .confirmFailed (← tok t) (← err e)
  | ["ok", t] => do return .committed (← tok t) .applied
  | ["moved", t] => do return .committed (← tok t) .boundaryMoved
  | ["timer", t] => do return .timerFired (← tok t)
  | _ => none

private def readKey (s : String) : P ReadState.Key :=
  match s.splitOn "." with
  | [p, t] => do return ⟨← num p, ← optP num t⟩
  | _ => none

private def readInput : List String → P (ReadState.Input Nat)
  | ["changed", k, m] => do return .changed (← readKey k) (← num m)
  | ["validate", k, m] => do return .validate (← readKey k) (← num m)
  | ["drop", k] => do return .dropped (← readKey k)
  | ["pushed", t] => do return .answered (← tok t) (.pushed 12)
  | ["state", t, m] => do return .answered (← tok t) (.state (← num m) 13)
  | ["fail", t, e] => do return .answered (← tok t) (.failed (← err e))
  | ["ok", t] => do return .committed (← tok t) .applied
  | ["superseded", t] => do return .committed (← tok t) .superseded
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

private def refsInput : List String → P (Refs.Input Nat)
  | ["want", k, g, v] => do return .wanted (← refKey k) (← num g) (← flag v)
  | ["drop", k] => do return .dropped (← refKey k)
  | ["ans", t] => do return .answered (← tok t) (.resolved 15)
  | ["fail", t, e] => do return .answered (← tok t) (.failed (← err e))
  | ["ok", t] => do return .committed (← tok t) .applied
  | ["old", t] => do return .committed (← tok t) .tooOld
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

private def refreshInput : List String → P Refresh.Input
  | ["launched", b] => do return .launched (← flag b)
  | ["session"] => some .sessionReset
  | ["held", b] => do return .held (← flag b)
  | ["ans", t, n] => do return .answered (← tok t) (← optP num n)
  | ["fail", t] => do return .failed (← tok t)
  | ["timer", t] => do return .timerFired (← tok t)
  | _ => none

private def syncInput : List String → P (Sync.Input Nat)
  | "a" :: xs => .account <$> accountInput xs
  | "c" :: xs => .channels <$> channelInput xs
  | "l" :: xs => .chatList <$> chatListInput xs
  | "h" :: xs => .history <$> historyInput xs
  | "t" :: xs => .topicList <$> topicInput xs
  | "r" :: xs => .readState <$> readInput xs
  | "o" :: xs => .outbox <$> outboxInput xs
  | "p" :: xs => .priority <$> priorityInput xs
  | "f" :: xs => .refs <$> refsInput xs
  | "n" :: xs => .counters <$> countersInput xs
  | "x" :: xs => .refresh <$> refreshInput xs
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

private def position (s : String) : P (Position Nat) :=
  match s.splitOn "=" with
  | [c, st, reach, pts] => do return ⟨← chan c, ← optP cstate st, ← flag reach, ← optP num pts, 17⟩
  | _ => none

private def hostInput : List String → P (HostInput Nat)
  | ["launch"] => some .launched
  | ["stored", b] => do return .storedStateRead (← flag b) none
  | ["stored", b, holes] => do return .storedStateRead (← flag b) (some (← arrP hole holes))
  | ["named", cs, tops, from_] => do return .namedResets (← listP chan cs) (← listP top tops) (← flag from_)
  | ["owed", cs] => do return .owedResets (← listP chan cs)
  | ["page", es, h] => do return .firstPage (← listP pageEntry es) (← flag h)
  | ["chainend", n] => do return .firstPageChainEnd (← num n)
  | ["enable"] => some .refreshEnabled
  | ["foreground"] => some .foreground
  | ["wake"] => some .wake
  | ["conn", b] => do return .connected (← flag b)
  | ["flush", ss] => do return .outboxFlush (← listP slot ss)
  | "commit" :: t :: ps :: rest => do return .pageCommitted (← syncInput rest) (← num t) (← listP position ps)
  | _ => none

private def input : List String → P (Input Nat)
  | ["run"] => some .run
  | "post" :: t :: rest => do return .post (← syncInput rest) (← num t)
  | "host" :: rest => .host <$> hostInput rest
  | _ => none

private def o (n : Option Nat) := (n.map toString).getD "-"

private def j (xs : List String) := String.intercalate "," xs

private def ns (ids : List ChannelId) := String.intercalate "." (ids.map fun c => toString c.id)

private def nl (ids : List Nat) := String.intercalate "." (ids.map toString)

private def short (s : String) : String :=
  let s := ["SyncCore.Refs.Kind.", "SyncCore.Outbox.Tag.", "SyncCore.Priority.Status.", "SyncCore.SyncStatus.",
    "SyncCore.Priority.Class.", "SyncCore.Refresh.Entry.", "SyncCore.Counters.Kind.", "SyncCore.RequestError."].foldl
    (fun s p => s.replace p "") s
  String.intercalate " " ((s.replace "\n" " ").splitOn " " |>.filter (· != ""))

private def stateText (s : AccountState) := s!"{s.pts}.{s.qts}.{s.date}.{s.seq}"

private def cstateText (s : Channels.ChannelState) := s!"{s.pts}/{o s.invalidated}"

private def keyText (k : ReadState.Key) := s!"{k.peer}.{o k.thread}"

private def refText (k : Refs.Key) := s!"{short (reprStr k.kind)}.{k.peer}"

private def slotKey : Outbox.EntryKey → String
  | .global => "g"
  | .peer p => s!"p{p}"
  | .thread p t => s!"t{p}.{o t}"
  | .folder f => s!"f{f}"
  | .language c => s!"l{c}"

private def slotText (s : Outbox.Slot) := s!"{short (reprStr s.tag)}@{slotKey s.key}"

private def entryText (e : Outbox.Entry) := s!"{slotText e.slot}.{e.first}.{e.last}"

private def dirText : History.Direction → String
  | .range a b => s!"r{a}-{b}"
  | .around a => s!"a{a}"

private def hentry (e : History.Entry) := s!"{e.key.peer}.{o e.key.thread}.{dirText e.direction}x{e.count}"

private def holeText (h : ChatList.Hole) := s!"{h.folder}.{h.index.timestamp}.{h.index.messageId}.{h.index.peer}"

private def topicText (h : TopicList.Hole) :=
  match h.index with
  | none => s!"{h.peer}"
  | some i => s!"{h.peer}.{i.timestamp}.{i.messageId}.{i.thread}"

private def ckey (k : Counters.Key) :=
  let kind := match k.kind with
    | .mention => "m"
    | .reaction => "r"
    | .pollVote => "v"
  s!"{kind}{k.peer}.{o k.thread}"

private def requestText : Channels.Request → String
  | .difference c p l => s!"diff.{c.id}.{p}.{l}"
  | .dialog c => s!"dialog.{c.id}"

private def accountEffect : Account.Effect Nat → String
  | .readPollInputs t => s!"poll/{t.n}"
  | .send t (.firstPage a b) => s!"send/{t.n}/first/{a}/{b}"
  | .send t (.getDifference s l) => s!"send/{t.n}/diff/{stateText s}/{o l}"
  | .commit t p =>
    let origin := match p.origin with
      | .batch => "batch"
      | .difference => "diff"
    let g := match p.guard with
      | .unguarded => "any"
      | .noState => "none"
      | .state s => stateText s
    s!"commit/{t.n}/{origin}/{g}/s{nl p.sources.toList}/g{nl p.merges.toList}/m{p.messages.size}/u{p.updates.size}/d{o p.updatesDate}/{(p.state.map stateText).getD "-"}"
  | .replayPrebuilt t h => s!"replay/{t.n}/{h}"
  | .startTimer t ms => s!"atimer/{t.n}/{ms}"
  | .waitBeforeReset t n => s!"waitreset/{t.n}/{n}"
  | .resetAccount t p => s!"resetacct/{t.n}/{p}"
  | .firstLaunchCommit t b s => s!"firstcommit/{t.n}/{b.n}/{stateText s}"
  | .dispatch t e => s!"dispatch/{t.n}/{nl e.toList}"
  | .endChain t e => s!"endchain/{t.n}/{nl e.toList}"
  | .runCustom t i => s!"custom/{t.n}/{i}"
  | .probe t => s!"probe/{t.n}"
  | .barrierPassed s i => s!"passed/{nl s.toList}/{nl i.toList}"
  | .status st => s!"account/{short (reprStr st)}"

private def channelEffect : Channels.Effect Nat → String
  | .readState t c => s!"cread/{t.n}/{c.id}"
  | .send t r => s!"csend/{t.n}/{requestText r}"
  | .commit t p =>
    let origin := match p.origin with
      | .push => "push"
      | .difference => "diff"
      | .tooLong => "long"
      | .reset => "reset"
    let h := match p.hole with
      | none => "-"
      | some x => s!"h{o x}"
    s!"ccommit/{t.n}/{origin}/{p.channel.id}/{(p.guard.map cstateText).getD "-"}/s{nl p.sources.toList}/m{p.messages.size}/u{p.updates.size}/{h}/{cstateText p.state}"
  | .startTimer t ms => s!"ctimer/{t.n}/{ms}"
  | .resetsSettled => "csettled"

private def historyEffect : History.HostEffect Nat → String
  | .send t e b => s!"hsend/{t.n}/{hentry e}/{b.offsetId}/{b.addOffset}/{b.limit}/{b.maxId}/{b.minId}/{b.lo}-{b.hi}"
  | .readCandidates t e c ids h => s!"hread/{t.n}/{hentry e}/{c.lo}-{c.hi}/{nl ids}/{o h}"
  | .confirm t e b h => s!"hconfirm/{t.n}/{hentry e}/{nl b}/{o h}"
  | .commit t p => s!"hcommit/{t.n}/{hentry p.entry}/{o p.content}/{p.closed.lo}-{p.closed.hi}/{nl p.gone}"
  | .startTimer t ms => s!"htimer/{t.n}/{ms}"
  | .cancel t => s!"hcancel/{t.n}"

private def chatListEffect : ChatList.Effect Nat → String
  | .send t h => s!"lsend/{t.n}/{holeText h}"
  | .commit t p => s!"lcommit/{t.n}/{holeText p.hole}/{o p.content}"
  | .startTimer t ms => s!"ltimer/{t.n}/{ms}"
  | .cancel t => s!"lcancel/{t.n}"

private def topicEffect : TopicList.Effect Nat → String
  | .send t h => s!"tsend/{t.n}/{topicText h}"
  | .confirm t h ids => s!"tconfirm/{t.n}/{topicText h}/{nl ids}"
  | .commit t p => s!"tcommit/{t.n}/{topicText p.hole}/{p.content}/{nl p.removed}"
  | .startTimer t ms => s!"ttimer/{t.n}/{ms}"
  | .cancel t => s!"tcancel/{t.n}"

private def readEffect : ReadState.Effect Nat → String
  | .send t k (.push m) => s!"rpush/{t.n}/{keyText k}/{m}"
  | .send t k .validate => s!"rvalidate/{t.n}/{keyText k}"
  | .commit t (.pushed k m h) => s!"rcommit/{t.n}/pushed/{keyText k}/{m}/{h}"
  | .commit t (.validated k m h) => s!"rcommit/{t.n}/validated/{keyText k}/{m}/{h}"
  | .commit t (.rejected k m e) => s!"rcommit/{t.n}/rejected/{keyText k}/{m}/{short (reprStr e)}"
  | .startTimer t ms => s!"rtimer/{t.n}/{ms}"
  | .cancel t => s!"rcancel/{t.n}"

private def outboxEffect : Outbox.Effect Nat → String
  | .send t e => s!"osend/{t.n}/{entryText e}"
  | .commit t r (.applied e h) => s!"ocommit/{t.n}/{r.n}/applied/{entryText e}/{h}"
  | .commit t r (.rejected e x) => s!"ocommit/{t.n}/{r.n}/rejected/{entryText e}/{short (reprStr x)}"
  | .startTimer t ms => s!"otimer/{t.n}/{ms}"
  | .cancel t => s!"ocancel/{t.n}"

private def priorityEffect : Priority.Effect → String
  | .hold c => s!"hold/{short (reprStr c)}"
  | .release c b => s!"release/{short (reprStr c)}/{b}"
  | .status st => short (reprStr st)
  | .startTimer t ms => s!"ptimer/{t.n}/{ms}"

private def refsEffect : Refs.Effect Nat → String
  | .send t k r => s!"fsend/{t.n}/{refText k}/{r.gen}"
  | .commit t (.resolved k g h) => s!"fcommit/{t.n}/{refText k}/{g}/{h}"
  | .commit t (.rejected k g e) => s!"fcommit/{t.n}/{refText k}/{g}/{short (reprStr e)}"
  | .startTimer t ms => s!"ftimer/{t.n}/{ms}"
  | .cancel t => s!"fcancel/{t.n}"

private def countersEffect : Counters.Effect Nat → String
  | .send t (.confirm ks) => s!"nsend/{t.n}/confirm/{j (ks.map ckey)}"
  | .send t (.fill k lo hi) => s!"nsend/{t.n}/fill/{ckey k}/{lo}-{hi}"
  | .send t (.readAll k v) => s!"nsend/{t.n}/all/{ckey k}/{v}"
  | .commit t (.confirmed ks h) => s!"ncommit/{t.n}/confirm/{j (ks.map ckey)}/{h}"
  | .commit t (.filled k lo hi h) => s!"ncommit/{t.n}/fill/{ckey k}/{lo}-{hi}/{h}"
  | .commit t (.read k v h) => s!"ncommit/{t.n}/all/{ckey k}/{v}/{h}"
  | .commit t (.rejected _ e) => s!"ncommit/{t.n}/rejected/{short (reprStr e)}"
  | .startTimer t ms => s!"ntimer/{t.n}/{ms}"
  | .cancel t => s!"ncancel/{t.n}"

private def refreshEffect : Refresh.Effect → String
  | .send t e h => s!"xsend/{t.n}/{short (reprStr e)}/{h}"
  | .startTimer t ms => s!"xtimer/{t.n}/{ms}"

private def machine : MachineEffect Nat → String
  | .account e => accountEffect e
  | .channels e => channelEffect e
  | .chatList e => chatListEffect e
  | .history e => historyEffect e
  | .topicList e => topicEffect e
  | .readState e => readEffect e
  | .outbox e => outboxEffect e
  | .priority e => priorityEffect e
  | .refs e => refsEffect e
  | .counters e => countersEffect e
  | .refresh e => refreshEffect e

private def reoffer : Reoffer Nat → String
  | .history s e => s!"H/{short ((reprStr s).replace "SyncCore.History.Source." "")}/{hentry e}"
  | .readState k => s!"R/{keyText k}"
  | .refs k => s!"F/{refText k}"
  | .outbox e pull => s!"O/{entryText e}/{pull}"

private def effect : Effect Nat → String
  | .machine e => machine e
  | .more => "+"
  | .readStoredStateForStart => "store"
  | .chainEnded t b => s!"end/{t.n}/{b}"
  | .channelResetsEnded => "resetsended"
  | .chainStarted => "chain"
  | .readFirstPage g => s!"page/{o g}"
  | .reoffer x => reoffer x
  | .refreshLaunched b => s!"launch/{b}"
  | .refreshHeld b => s!"refresh/{b}"
  | .released b => s!"done/{b}"
  | .wake u c => s!"wake/{o u}/{o c}"

private def bit (b : Bool) := if b then "1" else "0"

private def head : Option (Head Nat) → String
  | none => "-"
  | some (.posted t) => s!"posted.{t}"
  | some .launched => "launched"
  | some (.made d) => s!"made.{short ((reprStr d).replace "SyncCore.One.Domain." "")}"
  | some (.fired d t) => s!"fired.{short ((reprStr d).replace "SyncCore.One.Domain." "")}.{t.n}"

private def snapshot (s : State Nat) : String :=
  let g := s.glue
  let k := g.kept
  let p := s.sync.priority
  let page := g.page
  let phase := short (reprStr p.phase)
  s!"H{bit s.held}{bit s.backgroundHeld}{bit g.accountCatchingUp}{bit g.launched}{bit g.started} Q{g.pending.length}.{g.beforeStart.length}.{g.paced.length} K{k.history.length}.{k.readStates.length}.{k.refs.length}.{k.outbox.length}.{k.waitingForIdle.length}.{k.channelEffects.length} P{phase}.{bit p.held}.{bit p.known}.{ns p.pending} G{bit page.known}{bit page.inChain}.{page.generation}.[{ns page.channels}].[{ns page.named}] T{g.timers.length}.{g.delayOf.length}.{g.timerSeq} R{bit g.resumeHold}.{o g.resumeUntil} O{ns g.askedOwed}"

private def opText : Account.Op Nat → String
  | .fetchDifference e => s!"fetch({nl e.toList})"
  | .batchUpdates g s => s!"batch({g.size}/{nl s.toList})"
  | .gapWait => "gap"
  | .processBatch g s => s!"process({g.size}/{nl s.toList})"
  | .dispatchEvents e => s!"events({nl e.toList})"
  | .custom i => s!"custom({i})"
  | .stateBarrier s i => s!"barrier({nl s}/{nl i.toList})"
  | .replayPrebuilt h => s!"prebuilt({h})"

private def runningText : Account.Running Nat → String
  | .readInputs t => s!"read{t.n}"
  | .timer t => s!"timer{t.n}"
  | .request t _ f => s!"request{t.n}.{f}"
  | .retry t _ f => s!"retry{t.n}.{f}"
  | .commit t _ => s!"commit{t.n}"
  | .resetWait t p => s!"resetwait{t.n}.{p}"
  | .reset t p => s!"reset{t.n}.{p}"
  | .firstLaunchCommit t b _ f => s!"first{t.n}.{b.n}.{f}"
  | .endChain t e => s!"end{t.n}({nl e.toList})"
  | .dispatch t => s!"dispatch{t.n}"
  | .custom t => s!"custom{t.n}"
  | .probe t => s!"probe{t.n}"

private def accountSnap (s : Account.State Nat) : String :=
  let stored := (s.stored.map stateText).getD "-"
  let resets := match s.channelResets with
    | .none => "-"
    | .awaiting => "awaiting"
    | .endedEarly e => s!"early{o e}"
  let queue := s.queue.map fun e => opText e.op ++ ((e.running.map fun r => "@" ++ runningText r).getD "")
  s!"{short (reprStr s.status)} {stored} r{s.resets} {resets} n{s.nextToken} [{j queue}]"

private def channelTag : Channels.Running → String
  | .read t r => s!"read{t.n}.{bit r}"
  | .request t _ _ f => s!"request{t.n}.{f}"
  | .retry t _ _ f => s!"retry{t.n}.{f}"
  | .commit t _ _ => s!"commit{t.n}"

private def channelsSnap (s : Channels.State Nat) : String :=
  let each := s.channels.map fun (id, c) =>
    let run := (c.running.map channelTag).getD "-"
    s!"{id.id}:{(c.stored.map cstateText).getD "-"}:{run}:h{c.held.size}:{bit c.wantPoll}{bit c.wantReset}{bit c.reachable}{bit c.viewWant}{bit c.viewOnly}{bit c.excluded}:w{c.watchers}:{c.timeout}:{(c.viewTimer.map (toString ·.n)).getD "-"}"
  s!"n{s.nextToken} a[{ns s.accountAsked}] [{j each}]"

private def historySnap (s : History.State Nat) : String :=
  let run := s.running.map fun f =>
    let stage := match f.stage with
      | .request n => s!"request{n}"
      | .reading _ _ n => s!"reading{n}"
      | .confirming _ _ n => s!"confirming{n}"
      | .committing => "committing"
    s!"{f.token.n}:{hentry f.entry}:{stage}"
  let waiting := s.waiting.map fun w => s!"{hentry w.entry}:{(w.timer.map (toString ·.n)).getD "-"}:{w.failures}"
  s!"n{s.nextToken} W{s.wanted.length} R[{j run}] B[{j waiting}] P[{j (s.paused.map fun x => s!"{hentry x.1}:{x.2.n}")}]"

private def countersSnap (s : Counters.State) : String :=
  let keys (l : List Counters.Key) := j (l.map ckey)
  let timers (l : List (Counters.Key × Token)) := j (l.map fun x => s!"{ckey x.1}:{x.2.n}")
  let wanted := s.wanted.map fun w => match w with
    | .confirm k => "c" ++ ckey k
    | .fill k _ _ => "f" ++ ckey k
    | .readAll k v => s!"a{ckey k}.{v}"
  let run := s.running.map fun x => s!"{x.token.n}.{x.failures}.{if x.stage == .request then "r" else "c"}"
  let waiting := s.waiting.map fun w => s!"{(w.timer.map (toString ·.n)).getD "-"}.{w.failures}"
  s!"V[{keys s.visible}] A[{keys s.arriving}] S[{keys s.asked}] E[{keys s.ended}] U[{keys s.unsettled}] W[{j wanted}] R[{j run}] B[{j waiting}] K[{j (s.reAsk.map fun x => s!"{ckey x.1}:{x.2}")}] T[{timers s.reAskTimers}] S[{timers s.settleTimers}] Q{(s.quietTimer.map (toString ·.n)).getD "-"}.{(s.capTimer.map (toString ·.n)).getD "-"} n{s.nextToken}"

private def outboxSnap (s : Outbox.State) : String :=
  let run := s.running.map fun x =>
    s!"{x.token.n}:{entryText x.entry}:{x.failures}:{if x.stage == .request then "r" else "c"}:{x.request.n}"
  let waiting := s.waiting.map fun w => s!"{slotText w.slot}:{(w.timer.map (toString ·.n)).getD "-"}:{w.failures}"
  s!"n{s.nextToken} W[{j (s.wanted.map entryText)}] R[{j run}] B[{j waiting}]"

private def rawSnap (s : Sync.State Nat) : String → P String
  | "account" => some (accountSnap s.account)
  | "channels" => some (channelsSnap s.channels)
  | "history" => some (historySnap s.history)
  | "counters" => some (countersSnap s.counters)
  | "outbox" => some (outboxSnap s.outbox)
  | _ => none

private def rawEffect : Sync.Effect Nat → String
  | .account e => accountEffect e
  | .channels e => channelEffect e
  | .chatList e => chatListEffect e
  | .history e => historyEffect e.toHost
  | .topicList e => topicEffect e
  | .readState e => readEffect e
  | .outbox e => outboxEffect e
  | .priority e => priorityEffect e
  | .refs e => refsEffect e
  | .counters e => countersEffect e
  | .refresh e => refreshEffect e

private def rawInitial (c : Config) : Sync.State Nat :=
  Sync.initial ⟨c.gapWaitMillis, c.kind⟩ ⟨c.channelLimit, channelKind c.kind⟩

private def config (s : String) : P Config :=
  match s.splitOn ":" with
  | [policy, gap, limit, cap, scale] => do
    let kind ← match policy with
      | "main" => some Account.PolicyKind.mainApp
      | "ext" => some Account.PolicyKind.notificationExtension
      | _ => none
    return ⟨kind, ← num gap, ← num limit, ← num cap, ← num scale⟩
  | _ => none

private def fieldsOf (step : String) : List String := step.splitOn ":"

private def clocked (s : State Nat) : List String → P (Clock × List String)
  | "at" :: w :: u :: c :: xs => do return (⟨← num w, ← num u, ← num c⟩, xs)
  | xs => some (s.clock, xs)

private structure Held where
  text : String
  again : Unit → String

@[noinline, nospecialize] private def later {α : Type} (f : α → String) (x : α) (_ : Unit) : String := f x

@[noinline, nospecialize] private def hold {α : Type} [Repr α] (x : α) : Held := ⟨reprStr x, later reprStr x⟩

private def tails {α : Type} [Repr α] : List α → Array Held
  | [] => #[]
  | _ :: t => #[hold t] ++ tails t

private def pieces {α : Type} [Repr α] (mode : Nat) (l : List α) : Array Held :=
  match mode with
  | 3 => (l.map hold).toArray
  | 4 => tails l
  | 6 => #[hold l]
  | _ => #[]

private def holdsSync (mode : Nat) (s : Sync.State Nat) : Array Held :=
  if mode == 0 then #[]
  else if mode == 1 then #[hold s]
  else if mode == 2 then
    #[hold s.account, hold s.channels, hold s.chatList, hold s.history, hold s.topicList, hold s.readState,
      hold s.outbox, hold s.priority, hold s.refs, hold s.counters, hold s.refresh]
  else
    let lists := pieces mode s.account.queue ++ pieces mode s.channels.channels ++
      pieces mode s.channels.accountAsked ++ pieces mode s.chatList.wanted ++ pieces mode s.chatList.waiting ++
      pieces mode s.history.wanted ++ pieces mode s.history.running ++ pieces mode s.history.waiting ++
      pieces mode s.history.paused ++ pieces mode s.topicList.wanted ++ pieces mode s.topicList.running ++
      pieces mode s.topicList.waiting ++ pieces mode s.readState.wanted ++ pieces mode s.readState.running ++
      pieces mode s.readState.waiting ++ pieces mode s.outbox.wanted ++ pieces mode s.outbox.running ++
      pieces mode s.outbox.waiting ++ pieces mode s.priority.firstPage ++ pieces mode s.priority.pending ++
      pieces mode s.refs.wanted ++ pieces mode s.refs.running ++ pieces mode s.refs.waiting ++
      pieces mode s.counters.visible ++ pieces mode s.counters.arriving ++ pieces mode s.counters.asked ++
      pieces mode s.counters.ended ++ pieces mode s.counters.unsettled ++ pieces mode s.counters.wanted ++
      pieces mode s.counters.running ++ pieces mode s.counters.waiting ++ pieces mode s.counters.reAsk ++
      pieces mode s.counters.reAskTimers ++ pieces mode s.counters.settleTimers ++ pieces mode s.refresh.entries
    let extra :=
      if mode == 3 then
        #[hold s.account.stored, hold s.account.channelResets, hold s.priority.timer, hold s.counters.quietTimer,
          hold s.counters.capTimer]
      else if mode == 5 then
        (s.account.queue.map fun e => #[hold e.op, hold e.running]).toArray.flatten ++
        (s.channels.channels.map fun (id, c) =>
          #[hold id, hold c.stored, hold c.running, hold c.held, hold c.sources, hold c.viewTimer]).toArray.flatten ++
        (s.outbox.running.map fun o => hold o.entry).toArray ++
        (s.outbox.wanted.map fun e => hold e.slot).toArray ++
        (s.outbox.waiting.map fun w => hold w.slot).toArray ++
        (s.counters.running.map fun o => hold o.request).toArray ++
        (s.counters.reAsk.map fun e => hold e.1).toArray ++
        (s.history.running.map fun f => hold f.entry).toArray ++
        (s.history.waiting.map fun w => hold w.entry).toArray
      else #[]
    lists ++ extra

private def holdsOne (mode : Nat) (s : State Nat) : Array Held :=
  if mode == 0 then #[]
  else if mode == 1 then #[hold s]
  else
    let g := s.glue
    let own :=
      if mode == 2 then #[hold s.config, hold s.clock, hold s.sync, hold s.glue]
      else
        let lists := pieces mode g.pending ++ pieces mode g.beforeStart ++ pieces mode g.paced ++
          pieces mode g.page.store ++ pieces mode g.page.named ++ pieces mode g.page.tops ++
          pieces mode g.page.channels ++ pieces mode g.page.lastPending ++ pieces mode g.timers ++
          pieces mode g.delayOf ++ pieces mode g.askedOwed ++ pieces mode g.kept.history ++
          pieces mode g.kept.readStates ++ pieces mode g.kept.refs ++ pieces mode g.kept.outbox ++
          pieces mode g.kept.waitingForIdle ++ pieces mode g.kept.channelEffects
        if mode == 3 then lists ++ #[hold g.resumeUntil, hold g.lastWake]
        else if mode == 5 then
          #[hold g.kept, hold g.page, hold s.clock, hold s.config] ++ lists
        else lists
    own ++ holdsSync mode s.sync

private def holdsAll {α : Type} [Repr α] (mode : Nat) (x : α) : Array Held :=
  if mode == 1 then #[hold x] else #[]

private structure Run where
  state : State Nat
  trace : Array String := #[]
  kept : Array (State Nat × String) := #[]
  inputs : Array (Input Nat) := #[]
  raw : Sync.State Nat
  rawKept : Array (Sync.State Nat × String) := #[]
  rawInputs : Array (Sync.Input Nat) := #[]
  extra : Array Held := #[]
  policy : Nat := 0

private def show_ (effects : Array (Effect Nat)) : String := "[" ++ j (effects.toList.map effect) ++ "]"

private def feed (share : Bool) (r : Run) (clock : Clock) (x : Input Nat) : Run × Array (Effect Nat) :=
  let r := if share then { r with kept := r.kept.push (r.state, snapshot r.state), inputs := r.inputs.push x } else r
  let ⟨state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩ := r
  let extra := extra ++ holdsOne policy state ++ holdsAll policy x
  let stepped := state.step clock x
  let extra := if policy == 1 then extra.push ⟨show_ stepped.effects, later show_ stepped.effects⟩ else extra
  ({ state := stepped.state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy }, stepped.effects)

private def rawAll (s : Sync.State Nat) : String :=
  String.intercalate ";" [accountSnap s.account, channelsSnap s.channels, historySnap s.history,
    countersSnap s.counters, outboxSnap s.outbox]

private def rawFeed (share : Bool) (r : Run) (x : Sync.Input Nat) : Run × Array (Sync.Effect Nat) :=
  let r := if share then
      { r with rawKept := r.rawKept.push (r.raw, rawAll r.raw), rawInputs := r.rawInputs.push x }
    else r
  let ⟨state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩ := r
  let extra := extra ++ holdsSync policy raw ++ holdsAll policy x
  let stepped := raw.step x
  let extra := extra ++ holdsAll policy stepped.effects
  ({ state, trace, kept, inputs, raw := stepped.state, rawKept, rawInputs, extra, policy }, stepped.effects)

private partial def drain (share : Bool) (r : Run) (fuel : Nat) (acc : Array (Effect Nat)) :
    Run × Array (Effect Nat) :=
  if fuel == 0 || !r.state.hasNext then (r, acc)
  else
    let (r, effects) := feed share r r.state.clock .run
    drain share r (fuel - 1) (acc ++ effects.filter fun e => e != .more)

private def accountPre : String → P (Account.Effect Nat)
  | "idle" => some (.status .idle)
  | "catching" => some (.status .catchingUp)
  | "poll" => some (.readPollInputs ⟨40⟩)
  | "end" => some (.endChain ⟨41⟩ #[])
  | "probe" => some (.probe ⟨42⟩)
  | _ => none

private def syncEffect : String → P (Sync.Effect Nat)
  | "end" => some (.account (.endChain ⟨41⟩ #[5]))
  | "probe" => some (.account (.probe ⟨42⟩))
  | "idle" => some (.account (.status .idle))
  | "catching" => some (.account (.status .catchingUp))
  | "settled" => some (.channels .resetsSettled)
  | "read4" => some (.channels (.readState ⟨0⟩ ⟨4⟩))
  | "read20" => some (.channels (.readState ⟨0⟩ ⟨20⟩))
  | "history" => some (.history (.startTimer ⟨7⟩ 8))
  | "release" => some (.priority (.release .background false))
  | "hold" => some (.priority (.hold .background))
  | _ => none

@[noinline, nospecialize] private def use1 {α β} (f : α → β) (a : α) : β := f a
@[noinline, nospecialize] private def use2 {α β γ} (f : α → β → γ) (a : α) (b : β) : γ := f a b
@[noinline, nospecialize] private def use3 {α β γ δ} (f : α → β → γ → δ) (a : α) (b : β) (c : γ) : δ := f a b c
@[noinline, nospecialize] private def use4 {α β γ δ ε} (f : α → β → γ → δ → ε) (a : α) (b : β) (c : γ) (d : δ) : ε :=
  f a b c d
@[noinline, nospecialize] private def use5 {α β γ δ ε ζ} (f : α → β → γ → δ → ε → ζ) (a : α) (b : β) (c : γ) (d : δ)
    (e : ε) : ζ := f a b c d e
@[noinline, nospecialize] private def use6 {α β γ δ ε ζ η} (f : α → β → γ → δ → ε → ζ → η) (a : α) (b : β) (c : γ)
    (d : δ) (e : ε) (g : ζ) : η := f a b c d e g
@[noinline, nospecialize] private def use7 {α β γ δ ε ζ η θ} (f : α → β → γ → δ → ε → ζ → η → θ) (a : α) (b : β)
    (c : γ) (d : δ) (e : ε) (g : ζ) (h : η) : θ := f a b c d e g h

set_option hygiene false in
macro "go1 " f:term:max a:term:max : term => `(if lam then use1 (fun x => $f x) $a else use1 $f $a)
set_option hygiene false in
macro "go2 " f:term:max a:term:max b:term:max : term =>
  `(if lam then use2 (fun x y => $f x y) $a $b else use2 $f $a $b)
set_option hygiene false in
macro "go3 " f:term:max a:term:max b:term:max c:term:max : term =>
  `(if lam then use3 (fun x y z => $f x y z) $a $b $c else use3 $f $a $b $c)
set_option hygiene false in
macro "go4 " f:term:max a:term:max b:term:max c:term:max d:term:max : term =>
  `(if lam then use4 (fun x y z w => $f x y z w) $a $b $c $d else use4 $f $a $b $c $d)
set_option hygiene false in
macro "go5 " f:term:max a:term:max b:term:max c:term:max d:term:max e:term:max : term =>
  `(if lam then use5 (fun x y z w v => $f x y z w v) $a $b $c $d $e else use5 $f $a $b $c $d $e)
set_option hygiene false in
macro "go6 " f:term:max a:term:max b:term:max c:term:max d:term:max e:term:max g:term:max : term =>
  `(if lam then use6 (fun x y z w v u => $f x y z w v u) $a $b $c $d $e $g else use6 $f $a $b $c $d $e $g)
set_option hygiene false in
macro "go7 " f:term:max a:term:max b:term:max c:term:max d:term:max e:term:max g:term:max h:term:max : term =>
  `(if lam then use7 (fun x y z w v u t => $f x y z w v u t) $a $b $c $d $e $g $h
    else use7 $f $a $b $c $d $e $g $h)

private def accountOp : List String → P (Account.Op Nat)
  | ["fetch", e] => do return .fetchDifference (← arrP num e)
  | ["batch", gs, src] => do return .batchUpdates (← (gs.splitOn ",").mapM group).toArray (← arrP num src)
  | ["gapwait"] => some .gapWait
  | ["process", gs, src] => do return .processBatch (← (gs.splitOn ",").mapM group).toArray (← arrP num src)
  | ["events", e] => do return .dispatchEvents (← arrP num e)
  | ["custom", i] => do return .custom (← num i)
  | ["barrier", s, e] => do return .stateBarrier (← listP num s) (← arrP num e)
  | ["prebuilt", h] => do return .replayPrebuilt (← num h)
  | _ => none

private def accountRunning (s : String) : P (Account.Running Nat) :=
  match s.splitOn "." with
  | ["read", t] => do return .readInputs (← tok t)
  | ["timer", t] => do return .timer (← tok t)
  | ["request", t] => do return .request (← tok t) .firstLaunchBatch 2
  | ["retry", t] => do return .retry (← tok t) .firstLaunchBatch 3
  | ["commit", t] => do return .commit (← tok t) .prebuilt
  | ["resetwait", t] => do return .resetWait (← tok t) 9
  | ["reset", t] => do return .reset (← tok t) 9
  | ["first", t] => do return .firstLaunchCommit (← tok t) ⟨1⟩ ⟨1, 2, 3, 4⟩ 2
  | ["end", t] => do return .endChain (← tok t) #[5]
  | ["dispatch", t] => do return .dispatch (← tok t)
  | ["custom", t] => do return .custom (← tok t)
  | ["probe", t] => do return .probe (← tok t)
  | _ => none

private def accountEntry (s : String) : P (Account.Entry Nat) :=
  match s.splitOn "~" with
  | [op] => do return ⟨← accountOp (op.splitOn "_"), none⟩
  | [op, running] => do return ⟨← accountOp (op.splitOn "_"), some (← accountRunning running)⟩
  | _ => none

private def entryShow (e : Account.Entry Nat) :=
  opText e.op ++ ((e.running.map fun r => "@" ++ runningText r).getD "")

private def entries (l : List (Account.Entry Nat)) := j (l.map entryShow)

private def recordText (u : UpdateRecord Nat) : String :=
  let kind := match u.kind with
    | .newMessage m => s!"new{m.key.id}"
    | .edit m => s!"edit{m.key.id}"
    | .delete ids => s!"delete{nl ids.toList}"
    | .webPage => "web"
    | .other => "other"
  let span := match u.span with
    | some x => s!"{x.last}-{x.count}"
    | none => "-"
  s!"{kind}@{span}#{u.content}"

private def recordsText (l : Array (UpdateRecord Nat)) := j (l.toList.map recordText)

private def spanText (x : Span) := s!"{x.last}-{x.count}"

private def spannedText (x : Account.Spanned Nat) :=
  s!"{spanText x.span}:{(x.update.map recordText).getD "-"}:{x.peers}"

private def containerText (x : Account.Container Nat) :=
  s!"{spanText x.span}:{x.date}:{recordsText x.updates}:{x.peers}"

private def datedText (x : Account.Dated Nat) := s!"{x.date}:{recordsText x.updates}:{x.peers}"

private def runText (r : Account.Run Nat) :=
  s!"{r.value}/{r.date}/{bit r.afterHole}{bit r.advanced}/[{recordsText r.collected}]/[{nl r.merged.toList}]"

private def followText : Account.FollowUp → String
  | .apply => "apply"
  | .awaitGap => "awaitGap"
  | .poll => "poll"

private def followUp : String → P Account.FollowUp
  | "apply" => some .apply
  | "awaitGap" => some .awaitGap
  | "poll" => some .poll
  | _ => none

private def sequencedText (x : Account.Sequenced Nat) :=
  s!"[{recordsText x.updates}] m[{nl x.merges.toList}] d{o x.updatesDate} {stateText x.state} {bit x.advanced}{bit x.missingUpdates}{bit x.hadReset}"

private def planText (p : Account.WritePlan Nat) := accountEffect (.commit ⟨0⟩ p)

private def aeffects (e : Array (Account.Effect Nat)) := "[" ++ j (e.toList.map accountEffect) ++ "]"

private def withAccount (r : Run) (share : Bool) (f : Account.State Nat → Account.Stepped Nat) : Run × String :=
  let r := if share then { r with rawKept := r.rawKept.push (r.raw, rawAll r.raw) } else r
  let r := { r with extra := r.extra ++ holdsSync r.policy r.raw }
  let ⟨state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩ := r
  let ⟨account, channels, chatList, history, topicList, readState, outbox, priority, refs, counters, refresh⟩ := raw
  let n := f account
  let raw : Sync.State Nat :=
    ⟨n.state, channels, chatList, history, topicList, readState, outbox, priority, refs, counters, refresh⟩
  (⟨state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩, aeffects n.effects ++ " " ++ accountSnap n.state)

private def only (s : Account.State Nat) : Account.Stepped Nat := { state := s, effects := #[] }

private def accountCall (lam share : Bool) (r : Run) : List String → P (Run × String)
  | ["applySpan", span, rs] => do
    let span ← match span.splitOn "." with
      | [a, b] => do some (⟨← num a, ← num b⟩ : Span)
      | _ => none
    return (r, runText (go4 Account.Run.applySpan (Account.Run.start 1 2) span (← records rs) 3))
  | ["start", v, d] => do return (r, runText (go2 Account.Run.start (← num v) (← num d)))
  | ["startSigned", v, d, spans] => do
    return (r, runText (go3 Account.Run.startSigned (← num v) (← num d) (← flag spans)))
  | ["spannedOf", peers, rs] => do
    return (r, j ((go2 Account.spannedOf (← num peers) (← record rs)).map spannedText))
  | ["kept", rs] => do
    let u ← if rs == "-" then some none else (record rs).map some
    return (r, recordsText (go1 Account.keptWhenApplied u))
  | ["bySpanEnd", a, b] => do
    return (r, toString (go2 Account.bySpanEnd (⟨⟨← num a, 1⟩, none, 0⟩ : Account.Spanned Nat) ⟨⟨← num b, 1⟩, none, 0⟩))
  | ["groups", gs] => do
    let g ← if gs == "-" then some #[] else (·.toArray) <$> (gs.splitOn ",").mapM group
    let each := g.toList.map fun x =>
      s!"P[{j ((go1 Account.groupPtsSpans x).map spannedText)}] Q[{j ((go1 Account.groupQtsSpans x).map spannedText)}] C[{j ((go1 Account.groupContainers x).map containerText)}] D[{j ((go1 Account.groupDated x).map datedText)}]"
    return (r, String.intercalate " " each ++
      s!" p[{j ((go1 Account.ptsSpans g).map spannedText)}] q[{j ((go1 Account.qtsSpans g).map spannedText)}] c[{j ((go1 Account.containers g).map containerText)}] d[{j ((go1 Account.datedGroups g).map datedText)}] u[{recordsText (go1 Account.datedUpdates g)}] m[{nl (go1 Account.datedPeers g).toList}] f{o (go1 Account.firstDate g)}")
  | ["sequence", st, gs] => do
    let g ← (gs.splitOn ",").mapM group
    let x := go2 Account.sequence (← acct st) g.toArray
    return (r, sequencedText x ++ " " ++ followText (go1 Account.Sequenced.followUp x))
  | ["batchPlan", st, gs, src] => do
    let g ← (gs.splitOn ",").mapM group
    return (r, planText (go3 Account.batchPlan (← acct st) g.toArray (← arrP num src)))
  | "differencePlan" :: st :: rest => do
    let p := go2 Account.differencePlan (← acct st) (← answer rest)
    return (r, (p.map planText).getD "-")
  | "extensionPlan" :: st :: rest => do
    let p := go2 Account.extensionDifferencePlan (← acct st) (← answer rest)
    return (r, (p.map planText).getD "-")
  | "isSlice" :: rest => do return (r, toString (go1 Account.Answer.isSlice (← answer rest)))
  | "isDuplicate" :: rest => do return (r, toString (go1 Account.Answer.isAuthKeyDuplicated (← answer rest)))
  | ["entry", e] => do
    let e ← accountEntry e
    return (r, s!"{bit (go1 Account.Entry.keptQueued e)}{bit (go1 Account.Entry.queuedPrebuilt e)}{bit (go1 Account.Entry.queuedDispatch e)}{bit (go1 Account.Entry.queuedCustom e)}{bit (go1 Account.Entry.passedByEvents e)} s[{nl (go1 Account.Entry.barrierSubscribers e)}] i[{nl (go1 Account.Entry.barrierIncoming e).toList}] e[{nl (go1 Account.Op.events e.op).toList}] d{bit (go1 Account.Op.isDispatchEvents e.op)} t{(e.running.map fun x => toString (go1 Account.Running.token x).n).getD "-"}")
  | ["withIncoming", xs, e] => do
    return (r, entryShow (go2 Account.Entry.withIncoming (← arrP num xs) (← accountEntry e)))
  | ["withoutSubscriber", n, e] => do
    return (r, entryShow (go2 Account.Entry.withoutSubscriber (← num n) (← accountEntry e)))
  | ["mergedBarrier", q] => do return (r, entries (go1 Account.mergedBarrier (← listP accountEntry q)))
  | ["insertBefore", e, q] => do
    return (r, entries (go2 Account.insertBefore (← accountEntry e) (← listP accountEntry q)))
  | ["joinBarrier", n, q] => do
    return (r, ((go2 Account.joinBarrier (← num n) (← listP accountEntry q)).map entries).getD "-")
  | ["absorb", q, gs, src] => do
    let g ← (gs.splitOn ",").mapM group
    return (r, entries (go3 Account.absorb (← listP accountEntry q) g.toArray (← num src)))
  | ["retryDelay", n] => do return (r, toString (go1 Account.retryDelay (← num n)))
  | ["initial", gap] => do
    return (r, accountSnap (go1 Account.initial (⟨← num gap, .mainApp⟩ : Account.Policy)))
  | ["queries", t] => do
    let s := r.raw.account
    let t ← tok t
    return (r, s!"{bit (go2 Account.State.awaits s t)} rest[{entries (go1 Account.State.rest s)}] op[{((go1 Account.State.headOp s).map opText).getD "-"}] ev[{nl (go1 Account.State.headEvents s).toList}] t{(go1 Account.State.token s).n}")
  | ["bump"] => some (withAccount r share fun s => only (go1 Account.State.bump s))
  | ["pop"] => some (withAccount r share fun s => only (go1 Account.State.pop s))
  | "append" :: op => do
    let op ← accountOp op
    return withAccount r share fun s => only (go2 Account.State.append s op)
  | "pushFront" :: op => do
    let op ← accountOp op
    return withAccount r share fun s => only (go2 Account.State.pushFront s op)
  | ["runHead", x] => do
    let x ← accountRunning x
    return withAccount r share fun s => only (go2 Account.State.runHead s x)
  | ["insertEvents", xs] => do
    let xs ← arrP num xs
    return withAccount r share fun s => only (go2 Account.State.insertEvents s xs)
  | ["afterBatch", x] => do
    let x ← followUp x
    return withAccount r share fun s => go2 Account.State.afterBatch s x
  | ["commitForHead"] => some (withAccount r share fun s =>
      go3 Account.State.commitForHead s (Account.batchPlan ⟨1, 2, 3, 4⟩ #[] #[6]) .prebuilt)
  | ["effectForHead", x] => do
    let x ← accountRunning x
    return withAccount r share fun s => go3 Account.State.effectForHead s x (.probe ⟨41⟩)
  | ["sendForHead", n] => do
    let n ← num n
    return withAccount r share fun s => go3 Account.State.sendForHead s .firstLaunchBatch n
  | ["retryForHead", n] => do
    let n ← num n
    return withAccount r share fun s => go3 Account.State.retryForHead s .firstLaunchBatch n
  | ["timerForHead", n] => do
    let n ← num n
    return withAccount r share fun s => go2 Account.State.timerForHead s n
  | ["endChain", xs] => do
    let xs ← arrP num xs
    return withAccount r share fun s => go2 Account.State.endChain s xs
  | ["finish", xs] => do
    let xs ← arrP num xs
    return withAccount r share fun s => go2 Account.State.finish s xs
  | ["restart", xs] => do
    let xs ← arrP num xs
    return withAccount r share fun s => go2 Account.State.restart s xs
  | ["runPoll"] => some (withAccount r share fun s => go1 Account.State.runPoll s)
  | ["startPlain"] => some (withAccount r share fun s => go1 Account.State.startPlain s)
  | ["runBatch", gs, src] => do
    let g ← (gs.splitOn ",").mapM group
    let src ← arrP num src
    return withAccount r share fun s => go3 Account.State.runBatch s g.toArray src
  | ["onPushed", gs, src] => do
    let g ← (gs.splitOn ",").mapM group
    let src ← num src
    return withAccount r share fun s => go3 Account.State.onPushed s g.toArray src
  | ["onPollInputs", st, l] => do
    let x : Account.PollInputs := ⟨← optP acct st, ← optP num l⟩
    return withAccount r share fun s => go2 Account.State.onPollInputs s x
  | ["extensionOnPollInputs", st, l] => do
    let x : Account.PollInputs := ⟨← optP acct st, ← optP num l⟩
    return withAccount r share fun s => go2 Account.State.extensionOnPollInputs s x
  | ["onTimer"] => some (withAccount r share fun s => go1 Account.State.onTimer s)
  | ["onTooLong", p] => do
    let p ← num p
    return withAccount r share fun s => go2 Account.State.onTooLong s p
  | "onDifferenceAnswer" :: st :: l :: n :: rest => do
    let st ← acct st
    let l ← optP num l
    let n ← num n
    let a ← answer rest
    return withAccount r share fun s => go5 Account.State.onDifferenceAnswer s st l n a
  | "extensionOnDifferenceAnswer" :: st :: l :: n :: rest => do
    let st ← acct st
    let l ← optP num l
    let n ← num n
    let a ← answer rest
    return withAccount r share fun s => go5 Account.State.extensionOnDifferenceAnswer s st l n a
  | "onFirstPageAnswer" :: t :: n :: rest => do
    let t ← tok t
    let n ← num n
    let a ← answer rest
    return withAccount r share fun s => go4 Account.State.onFirstPageAnswer s t n a
  | "onAnswered" :: rest => do
    let a ← answer rest
    return withAccount r share fun s => go2 Account.State.onAnswered s a
  | "extensionOnAnswered" :: rest => do
    let a ← answer rest
    return withAccount r share fun s => go2 Account.State.extensionOnAnswered s a
  | ["onFirstLaunchCommitDone", st, n] => do
    let st ← optP acct st
    let n ← num n
    return withAccount r share fun s => go3 Account.State.onFirstLaunchCommitDone s st n
  | ["onResetDone", st] => do
    let st ← optP acct st
    return withAccount r share fun s => go2 Account.State.onResetDone s st
  | ["onNotWritten", kind, st] => do
    let st ← optP acct st
    let after ← match kind with
      | "batch" => some (.batch .apply none : Account.AfterCommit Nat)
      | "diff" => some (.difference false #[8] ⟨1, 2, 3, 4⟩)
      | "prebuilt" => some .prebuilt
      | _ => none
    return withAccount r share fun s => go3 Account.State.onNotWritten s after st
  | ["onApplied", kind, ev, poll] => do
    let ev ← optP num ev
    let poll ← flag poll
    let after ← match kind with
      | "batch" => some (.batch .apply (some ⟨5, 6, 7, 8⟩) : Account.AfterCommit Nat)
      | "gap" => some (.batch .awaitGap none)
      | "diff" => some (.difference false #[8] ⟨1, 2, 3, 4⟩)
      | "slice" => some (.difference true #[8] ⟨1, 2, 3, 4⟩)
      | "prebuilt" => some .prebuilt
      | _ => none
    return withAccount r share fun s => go4 Account.State.onApplied s after ev poll
  | "onCommitted" :: rest => do
    let x ← accountCommit rest
    return withAccount r share fun s => go2 Account.State.onCommitted s x
  | "extensionOnCommitted" :: rest => do
    let x ← accountCommit rest
    return withAccount r share fun s => go2 Account.State.extensionOnCommitted s x
  | ["onChainEnded", b] => do
    let b ← flag b
    return withAccount r share fun s => go2 Account.State.onChainEnded s b
  | ["onChannelResetsEnded", e] => do
    let e ← optP num e
    return withAccount r share fun s => go2 Account.State.onChannelResetsEnded s e
  | ["onDispatched", e] => do
    let e ← optP num e
    return withAccount r share fun s => go2 Account.State.onDispatched s e
  | ["onCustomDone"] => some (withAccount r share fun s => go1 Account.State.onCustomDone s)
  | ["onBarrierAdded", n] => do
    let n ← num n
    return withAccount r share fun s => go2 Account.State.onBarrierAdded s n
  | ["onProbed"] => some (withAccount r share fun s => go1 Account.State.onProbed s)
  | ["extensionEnd"] => some (withAccount r share fun s => go1 Account.State.extensionEnd s)
  | "stepByPolicy" :: rest => do
    let x ← accountInput rest
    return withAccount r share fun s => go2 Account.State.stepByPolicy s x
  | "stepExtension" :: rest => do
    let x ← accountInput rest
    return withAccount r share fun s => go2 Account.State.stepExtension s x
  | ["andThen"] => some (withAccount r share fun s =>
      go2 Account.Stepped.andThen { state := s, effects := #[.probe ⟨40⟩] } Account.State.start)
  | ["headStart"] => some (withAccount r share fun s => go1 Account.State.start s)
  | ["none"] => some (withAccount r share fun s => go1 Account.Stepped.none s)
  | [step, v, d, hole, rs] => do
    let base : Account.Run Nat := { Account.Run.start (← num v) (← num d) with afterHole := ← flag hole }
    let u ← record rs
    let span := u.span.getD ⟨0, 0⟩
    match step with
    | "ptsStep" => return (r, runText (go2 Account.Run.ptsStep base ⟨span, some u, 4⟩))
    | "qtsStep" => return (r, runText (go2 Account.Run.qtsStep base ⟨span, some u, 4⟩))
    | "seqStep" => return (r, runText (go2 Account.Run.seqStep base ⟨span, 77, #[u], 4⟩))
    | _ => none
  | _ => none

private def chanText (id : ChannelId) (c : Channels.Channel Nat) : String :=
  channelsSnap { policy := {}, channels := [(id, c)], accountAsked := [], nextToken := 0 }

private def ceffects (e : Array (Channels.Effect Nat)) := "[" ++ j (e.toList.map channelEffect) ++ "]"

private def withChannels (r : Run) (share : Bool) (f : Channels.State Nat → Channels.Stepped Nat) : Run × String :=
  let r := if share then { r with rawKept := r.rawKept.push (r.raw, rawAll r.raw) } else r
  let r := { r with extra := r.extra ++ holdsSync r.policy r.raw }
  let ⟨state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩ := r
  let ⟨account, channels, chatList, history, topicList, readState, outbox, priority, refs, counters, refresh⟩ := raw
  let n := f channels
  let raw : Sync.State Nat :=
    ⟨account, n.state, chatList, history, topicList, readState, outbox, priority, refs, counters, refresh⟩
  (⟨state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩, ceffects n.effects ++ " " ++ channelsSnap n.state)

private def after : String → P Channels.After
  | "push" => some (.push true)
  | "quiet" => some (.push false)
  | "diff" => some (.difference true)
  | "long" => some .tooLong
  | "reset" => some .reset
  | _ => none

private def commitResult : List String → P Channels.CommitResult
  | ["applied"] => some .applied
  | ["rejected", st] => do return .rejected (← optP cstate st)
  | _ => none

private def withChannel (r : Run) (share : Bool) (id : String)
    (f : Channels.State Nat → ChannelId → Channels.Channel Nat → Channels.Stepped Nat) : P (Run × String) := do
  let id ← chan id
  return withChannels r share fun s =>
    let c := s.get id
    f s id c

private def channelCall (lam share : Bool) (r : Run) : List String → P (Run × String)
  | ["add", pts, hole, rec_] => do
    let x : Channels.Sequenced Nat := ⟨← num pts, ← flag hole, #[]⟩
    let y := go2 Channels.Sequenced.add x (← record rec_)
    return (r, s!"{y.pts}/{bit y.afterHole}/[{recordsText y.kept}]")
  | ["sequenceRecords", pts, rs] => do
    let y := go2 Channels.sequenceRecords (← num pts) (← records rs)
    return (r, s!"{y.pts}/{bit y.afterHole}/[{recordsText y.kept}]")
  | ["spanEnd", rec_] => do return (r, toString (go1 Channels.spanEnd (← record rec_)))
  | ["retryDelay", n] => do return (r, toString (go1 Channels.retryDelay (← num n)))
  | ["differencePlan", c, basis, pts] => do
    let p := go6 Channels.differencePlan (← chan c) (← optP cstate basis) (← num pts) #[] #[] 5
    return (r, channelEffect (.commit ⟨0⟩ p))
  | ["tooLongPlan", c, basis, pts, top] => do
    let p := go6 Channels.tooLongPlan (← chan c) (← optP cstate basis) (← num pts) (← optP num top) #[] 5
    return (r, channelEffect (.commit ⟨0⟩ p))
  | ["resetPlan", c, basis, pts, top] => do
    let p := go6 Channels.resetPlan (← chan c) (← optP cstate basis) (← num pts) (← optP num top) #[] 5
    return (r, channelEffect (.commit ⟨0⟩ p))
  | ["initial", limit] => do
    return (r, channelsSnap (go1 Channels.initial (⟨← num limit, .mainApp⟩ : Channels.Policy)))
  | ["host", limit, c] => do
    let s := go1 Channels.Host.channelInitial (⟨← num limit, .mainApp⟩ : Channels.Policy)
    let _ := s
    let c ← chan c
    let x : Channels.Input Handle := .resetAsked [c] true
    let y := go2 Channels.Host.channelStep s x
    return (r, s!"{y.2.size} {bit (go1 Channels.Host.channelContextPending y.1)}")
  | ["queries", id, t] => do
    let s := r.raw.channels
    let id ← chan id
    let t ← tok t
    let c := go2 Channels.State.get s id
    let waiting := (go2 Channels.State.awaiting s t).map fun x => chanText x.1 x.2
    return (r, s!"{bit (go2 Channels.Channel.awaits c t)}{bit (go1 Channels.Channel.idle c)}{bit (go1 Channels.State.contextPending s)} t{(go1 Channels.State.token s).n} r{(c.running.map fun x => toString (go1 Channels.Running.token x).n).getD "-"} {chanText id c} | {waiting.getD "-"}".replace "|" "/")
  | ["set", from_, to] => do
    let from_ ← chan from_
    let to ← chan to
    return withChannels r share fun s =>
      let c := s.get from_
      { state := go3 Channels.State.set s to c, effects := #[] }
  | ["settle", id] => do
    let id ← chan id
    return withChannels r share fun s => go2 Channels.State.settle s id
  | ["viewTimer", id, ms] => do
    let ms ← num ms
    withChannel r share id fun s id c => go4 Channels.State.viewTimer s id c ms
  | ["pollOrWait", id] => do withChannel r share id fun s id c => go3 Channels.State.pollOrWait s id c
  | ["sequenceHeld", id] => do withChannel r share id fun s id c => go3 Channels.State.sequenceHeld s id c
  | ["next", id] => do withChannel r share id fun s id c => go3 Channels.State.next s id c
  | ["poll", id] => do withChannel r share id fun s id c => go3 Channels.State.poll s id c
  | ["reset", id] => do withChannel r share id fun s id c => go3 Channels.State.reset s id c
  | ["exclude", id] => do withChannel r share id fun s id c => go3 Channels.State.exclude s id c
  | ["run", id, t] => do
    let _ ← tok t
    withChannel r share id fun s id c =>
      go5 Channels.State.run s id c (fun t => .read t true) (fun t => .startTimer t 17)
  | ["send", id, n] => do
    let n ← num n
    withChannel r share id fun s id c => go6 Channels.State.send s id c (.dialog id) c.stored n
  | ["retry", id, n] => do
    let n ← num n
    withChannel r share id fun s id c => go6 Channels.State.retry s id c (.dialog id) c.stored n
  | ["commit", id, pts, a] => do
    let pts ← num pts
    let a ← after a
    withChannel r share id fun s id c =>
      go5 Channels.State.commit s id c (Channels.differencePlan id c.stored pts #[] #[] 5) a
  | ["onStateRead", id, reset, st] => do
    let reset ← flag reset
    let st ← optP cstate st
    withChannel r share id fun s id c => go5 Channels.State.onStateRead s id c reset st
  | "onAnswer" :: id :: req :: basis :: n :: rest => do
    let req ← request req
    let basis ← optP cstate basis
    let n ← num n
    let a ← channelAnswer rest
    withChannel r share id fun s id c => go7 Channels.State.onAnswer s id c req basis n a
  | "onCommitted" :: id :: pts :: a :: rest => do
    let pts ← num pts
    let a ← after a
    let x ← commitResult rest
    withChannel r share id fun s id c => go6 Channels.State.onCommitted s id c ⟨pts, none⟩ a x
  | ["onTimerFired", id, t] => do
    let t ← tok t
    withChannel r share id fun s id c => go4 Channels.State.onTimerFired s id c t
  | ["askReset", id] => do
    let id ← chan id
    return withChannels r share fun s => go2 Channels.State.askReset s id
  | ["onResetAsked", ids, b] => do
    let ids ← listP chan ids
    let b ← flag b
    return withChannels r share fun s => go3 Channels.State.onResetAsked s ids b
  | ["onSighted", id] => do
    let id ← chan id
    return withChannels r share fun s => go2 Channels.State.onSighted s id
  | ["onWatched", id] => do
    let id ← chan id
    return withChannels r share fun s => go2 Channels.State.onWatched s id
  | ["onOpened", id] => do
    let id ← chan id
    return withChannels r share fun s => go2 Channels.State.onOpened s id
  | ["onUnwatched", id] => do
    let id ← chan id
    return withChannels r share fun s => go2 Channels.State.onUnwatched s id
  | ["onStoreChanged", id, st] => do
    let id ← chan id
    let st ← optP cstate st
    return withChannels r share fun s => go3 Channels.State.onStoreChanged s id st
  | "onPushed" :: src :: rest => do
    let src ← num src
    match ← channelInput ("push" :: rest ++ ["0"]) with
    | .pushed g _ => return withChannels r share fun s => go3 Channels.State.onPushed s g src
    | _ => none
  | "step" :: rest => do
    let x ← channelInput rest
    return withChannels r share fun s => go2 Channels.State.step s x
  | ["andThen"] => some (withChannels r share fun s =>
      go2 Channels.Stepped.andThen { state := s, effects := #[.resetsSettled] } Channels.Stepped.none)
  | ["none"] => some (withChannels r share fun s => go1 Channels.Stepped.none s)
  | _ => none

private def fill (s : History.State Nat) (t : String) : P (History.Fill Nat) := do
  let t ← tok t
  s.running.find? (·.token == t)

private def heffects (e : Array (History.Effect Nat)) := "[" ++ j (e.toList.map fun x => historyEffect x.toHost) ++ "]"

private def withHistory (r : Run) (share : Bool) (f : History.State Nat → History.Stepped Nat) : Run × String :=
  let r := if share then { r with rawKept := r.rawKept.push (r.raw, rawAll r.raw) } else r
  let r := { r with extra := r.extra ++ holdsSync r.policy r.raw }
  let ⟨state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩ := r
  let ⟨account, channels, chatList, history, topicList, readState, outbox, priority, refs, counters, refresh⟩ := raw
  let n := f history
  let raw : Sync.State Nat :=
    ⟨account, channels, chatList, n.state, topicList, readState, outbox, priority, refs, counters, refresh⟩
  (⟨state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩, heffects n.effects ++ " " ++ historySnap n.state)

private def pairText (x : Option (History.Source × History.Entry)) : String :=
  (x.map fun x => s!"{short ((reprStr x.1).replace "SyncCore.History.Source." "")}:{hentry x.2}").getD "-"

private def startText (x : Option (History.Stepped Nat)) : String :=
  (x.map fun x => heffects x.effects ++ " " ++ historySnap x.state).getD "-"

private def historyCall (lam share : Bool) (r : Run) : List String → P (Run × String)
  | ["queries", src, e, t] => do
    let s := r.raw.history
    let src ← source src
    let e ← entry e
    let t ← tok t
    return (r, s!"{bit (go2 History.State.busy s e.key)}{bit (go2 History.State.isPaused s e)}{bit (go2 History.State.backingOff s e)}{bit (go3 History.State.ready s src e)} f{go2 History.State.failuresOf s e} p{go1 History.State.preloading s} t{(go1 History.State.token s).n} next={pairText (go1 History.State.next s)} best={pairText (go1 History.best s.wanted)} yields={(s.running.find? (·.token == t)).map (fun f => bit (go3 History.Fill.yieldsTo f src e)) |>.getD "-"} one={startText (go1 History.State.startOne s)}")
  | ["initial"] => some (r, historySnap (History.initial : History.State Nat))
  | "host" :: rest => do
    let x ← historyInput rest
    let y : History.Input Handle ← match x with
      | .wanted a b => some (.wanted a b)
      | .resetPeer p => some (.resetPeer p)
      | _ => none
    let z := go2 History.Host.historyStep (History.Host.historyInitial) y
    return (r, s!"{z.2.size} {z.1.running.length} {z.1.wanted.length}")
  | "toHost" :: t :: rest => do
    let e ← entry rest[0]!
    let t ← tok t
    let each : List (History.Effect Nat) :=
      [.send t e (History.bounds e.direction e.count), .readCandidates t e (3, 9) [4, 5] (some 6),
       .confirm t e [7] none, .commit t ⟨e, some 8, (1, 2), [3]⟩, .startTimer t 33, .cancel t]
    return (r, j (each.map fun x => historyEffect (go1 History.Effect.toHost x)))
  | ["drop", t] => do
    let t ← tok t
    return withHistory r share fun s => { state := go2 History.State.drop s t, effects := #[] }
  | ["replace", t, stage] => do
    let f ← fill r.raw.history t
    let stage ← match stage with
      | "request" => some (.request 7 : History.Stage Nat)
      | "reading" => some (.reading (some 2) (3, 4) 5)
      | "confirming" => some (.confirming none (3, 4) 6)
      | "committing" => some .committing
      | _ => none
    return withHistory r share fun s => { state := go3 History.State.replace s f stage, effects := #[] }
  | ["afterPage", t, c, lo, hi, ids, n] => do
    let f ← fill r.raw.history t
    let c ← optP num c
    let lo ← num lo
    let hi ← num hi
    let ids ← listP num ids
    let n ← num n
    return withHistory r share fun s => go6 History.State.afterPage s f c (lo, hi) ids n
  | ["onCandidates", t, c, lo, hi, n, ids] => do
    let f ← fill r.raw.history t
    let c ← optP num c
    let lo ← num lo
    let hi ← num hi
    let ids ← listP num ids
    let n ← num n
    return withHistory r share fun s => go6 History.State.onCandidates s f c (lo, hi) n ids
  | ["onConfirmed", t, c, lo, hi, ids] => do
    let f ← fill r.raw.history t
    let c ← optP num c
    let lo ← num lo
    let hi ← num hi
    let ids ← listP num ids
    return withHistory r share fun s => go5 History.State.onConfirmed s f c (lo, hi) ids
  | ["backOff", t, n] => do
    let f ← fill r.raw.history t
    let n ← num n
    return withHistory r share fun s => go3 History.State.backOff s f n
  | ["endFill", t] => do
    let f ← fill r.raw.history t
    return withHistory r share fun s => go2 History.State.endFill s f
  | ["onAnswer", t, n, kind] => do
    let f ← fill r.raw.history t
    let n ← num n
    let a ← match kind with
      | "page" => some (.page 3 [12, 14] none none false : History.Answer Nat)
      | "same" => some .notModified
      | "flood" => some (.failed (.floodWait 4))
      | "definite" => some (.failed (.definite 400 "BAD"))
      | "unavailable" => some .unavailable
      | _ => none
    return withHistory r share fun s => go4 History.State.onAnswer s f n a
  | ["startAll", n] => do
    let n ← num n
    return withHistory r share fun s => go2 History.State.startAll s n
  | ["onWanted", src, e] => do
    let src ← source src
    let e ← entry e
    return withHistory r share fun s => go3 History.State.onWanted s src e
  | ["onUnwanted", src, e] => do
    let src ← source src
    let e ← entry e
    return withHistory r share fun s => go3 History.State.onUnwanted s src e
  | ["preempt", src, e] => do
    let src ← source src
    let e ← entry e
    return withHistory r share fun s => go3 History.State.preempt s src e
  | ["onTimerFired", t] => do
    let t ← tok t
    return withHistory r share fun s => go2 History.State.onTimerFired s t
  | ["onResetPeer", p] => do
    let p ← num p
    return withHistory r share fun s => go2 History.State.onResetPeer s p
  | "stepHeld" :: held :: rest => do
    let held ← flag held
    let x ← historyInput rest
    return withHistory r share fun s => go3 History.State.stepHeld s held x
  | ["andThen"] => some (withHistory r share fun s =>
      go2 History.Stepped.andThen { state := s, effects := #[.cancel ⟨40⟩] } History.Stepped.none)
  | ["none"] => some (withHistory r share fun s => go1 History.Stepped.none s)
  | _ => none

private def neffects (e : Array (Counters.Effect Nat)) := "[" ++ j (e.toList.map countersEffect) ++ "]"

private def withCounters (r : Run) (share : Bool) (f : Counters.State → Counters.Stepped Nat) : Run × String :=
  let r := if share then { r with rawKept := r.rawKept.push (r.raw, rawAll r.raw) } else r
  let r := { r with extra := r.extra ++ holdsSync r.policy r.raw }
  let ⟨state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩ := r
  let ⟨account, channels, chatList, history, topicList, readState, outbox, priority, refs, counters, refresh⟩ := raw
  let n := f counters
  let raw : Sync.State Nat :=
    ⟨account, channels, chatList, history, topicList, readState, outbox, priority, refs, n.state, refresh⟩
  (⟨state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩, neffects n.effects ++ " " ++ countersSnap n.state)

private def counterSlot (s : String) : P Counters.Slot :=
  match s.splitOn "/" with
  | ["confirm", k] => do return .confirm (← counterKey k)
  | ["fill", k] => do return .fill (← counterKey k)
  | ["all", k] => do return .readAll (← counterKey k)
  | _ => none

private def want (s : String) : P Counters.Want :=
  match s.splitOn "/" with
  | ["confirm", k] => do return .confirm (← counterKey k)
  | ["fill", k] => do return .fill (← counterKey k) 3 8
  | ["all", k] => do return .readAll (← counterKey k) 5
  | _ => none

private def requestKind (r : Option Counters.Request) : String :=
  (r.map fun r => countersEffect (.send ⟨0⟩ r)).getD "-"

private def countersOp (s : Counters.State) (t : String) : P Counters.Op := do
  let t ← tok t
  s.running.find? (·.token == t)

private def countersCall (lam share : Bool) (r : Run) : List String → P (Run × String)
  | ["queries", w] => do
    let s := r.raw.counters
    let w ← want w
    let k := match w with
      | .confirm k | .fill k _ _ | .readAll k _ => k
    let slot := match w with
      | .confirm k => Counters.Slot.confirm k
      | .fill k _ _ => .fill k
      | .readAll k _ => .readAll k
    let one := (go1 Counters.State.startOne s : Option (Counters.Stepped Nat))
    return (r, s!"{bit (go2 Counters.State.busy s slot)}{bit (go2 Counters.State.backingOff s slot)}{bit (go2 Counters.State.ready s w)}{bit (go2 Counters.State.keeps s w)} batch[{j ((go2 Counters.State.batch s k).map ckey)}] next={requestKind (go1 Counters.State.nextRequest s)} topic={requestKind (go2 Counters.State.confirmRequest s Counters.Want.isTopicConfirm)} chat={requestKind (go2 Counters.State.confirmRequest s Counters.Want.isChatConfirm)} t{(go1 Counters.State.token s).n} one={(one.map fun x => neffects x.effects).getD "-"}")
  | ["plan", kind] => do
    let request ← match kind with
      | "confirm" => some (Counters.Request.confirm [⟨1, none, .mention⟩])
      | "fill" => some (.fill ⟨2, some 3, .reaction⟩ 4 5)
      | "all" => some (.readAll ⟨4, none, .pollVote⟩ 6)
      | _ => none
    return (r, countersEffect (.commit ⟨0⟩ (go2 Counters.Request.plan request 9)))
  | ["drop", t] => do
    let t ← tok t
    return withCounters r share fun s => { state := go2 Counters.State.drop s t, effects := #[] }
  | ["advance", t] => do
    let op ← countersOp r.raw.counters t
    return withCounters r share fun s => { state := go2 Counters.State.advance s op, effects := #[] }
  | ["putBack", w] => do
    let w ← want w
    return withCounters r share fun s => { state := go2 Counters.State.putBack s w, effects := #[] }
  | ["putBackAll", ws] => do
    let ws ← listP want ws
    return withCounters r share fun s => { state := go2 Counters.State.putBackAll s ws, effects := #[] }
  | ["wantConfirm", k] => do
    let k ← counterKey k
    return withCounters r share fun s => { state := go2 Counters.State.wantConfirm s k, effects := #[] }
  | ["arrive", ks] => do
    let ks ← listP counterKey ks
    return withCounters r share fun s => go2 Counters.State.arrive s ks
  | ["onVisible", ks] => do
    let ks ← listP counterKey ks
    return withCounters r share fun s => go2 Counters.State.onVisible s ks
  | ["onArrival"] => some (withCounters r share fun s => go1 Counters.State.onArrival s)
  | ["reAskLater", k] => do
    let k ← counterKey k
    return withCounters r share fun s => go2 Counters.State.reAskLater s k
  | ["reAskAll", ks] => do
    let ks ← listP counterKey ks
    return withCounters r share fun s => go2 Counters.State.reAskAll s ks
  | ["settleLater", k] => do
    let k ← counterKey k
    return withCounters r share fun s => go2 Counters.State.settleLater s k
  | ["onStats", k, b] => do
    let k ← counterKey k
    let b ← flag b
    return withCounters r share fun s => go3 Counters.State.onStats s k b
  | ["onJump", k, lo, hi] => do
    let k ← counterKey k
    let lo ← num lo
    let hi ← num hi
    return withCounters r share fun s => go4 Counters.State.onJump s k lo hi
  | ["onReadAll", k, v] => do
    let k ← counterKey k
    let v ← num v
    return withCounters r share fun s => go3 Counters.State.onReadAll s k v
  | ["commit", t] => do
    let op ← countersOp r.raw.counters t
    return withCounters r share fun s => go3 Counters.State.commit s op (op.request.plan 11)
  | ["backOff", t, n] => do
    let op ← countersOp r.raw.counters t
    let n ← num n
    return withCounters r share fun s => go3 Counters.State.backOff s op n
  | ["onAnswer", t, kind] => do
    let op ← countersOp r.raw.counters t
    let a ← match kind with
      | "ok" => some (.answered 12 : Counters.Answer Nat)
      | "flood" => some (.failed (.floodWait 2))
      | "definite" => some (.failed (.definite 400 "BAD"))
      | _ => none
    return withCounters r share fun s => go3 Counters.State.onAnswer s op a
  | ["onCommitted", t, kind, again, ended] => do
    let op ← countersOp r.raw.counters t
    let again ← listP counterKey again
    let ended ← listP counterKey ended
    let x ← match kind with
      | "done" => some (Counters.CommitResult.done again ended)
      | "more" => some .more
      | _ => none
    return withCounters r share fun s => go3 Counters.State.onCommitted s op x
  | ["onTimerFired", t] => do
    let t ← tok t
    return withCounters r share fun s => go2 Counters.State.onTimerFired s t
  | ["startAll", n] => do
    let n ← num n
    return withCounters r share fun s => go2 Counters.State.startAll s n
  | "step" :: rest => do
    let x ← countersInput rest
    return withCounters r share fun s => go2 Counters.State.step s x
  | ["andThen"] => some (withCounters r share fun s =>
      go2 Counters.Stepped.andThen { state := s, effects := #[.cancel ⟨40⟩] } Counters.Stepped.none)
  | ["none"] => some (withCounters r share fun s => go1 Counters.Stepped.none s)
  | _ => none

private def oeffects (e : Array (Outbox.Effect Nat)) := "[" ++ j (e.toList.map outboxEffect) ++ "]"

private def withOutbox (r : Run) (share : Bool) (f : Outbox.State → Outbox.Stepped Nat) : Run × String :=
  let r := if share then { r with rawKept := r.rawKept.push (r.raw, rawAll r.raw) } else r
  let r := { r with extra := r.extra ++ holdsSync r.policy r.raw }
  let ⟨state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩ := r
  let ⟨account, channels, chatList, history, topicList, readState, outbox, priority, refs, counters, refresh⟩ := raw
  let n := f outbox
  let raw : Sync.State Nat :=
    ⟨account, channels, chatList, history, topicList, readState, n.state, priority, refs, counters, refresh⟩
  (⟨state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩, oeffects n.effects ++ " " ++ outboxSnap n.state)

private def outboxEntry (s : String) : P Outbox.Entry :=
  match s.splitOn "/" with
  | [x, a, b] => do return ⟨← slot x, ← num a, ← num b⟩
  | _ => none

private def outboxOp (s : Outbox.State) (t : String) : P Outbox.Op := do
  let t ← tok t
  s.running.find? (·.token == t)

private def outboxCall (lam share : Bool) (r : Run) : List String → P (Run × String)
  | ["rules", e, f] => do
    let e ← outboxEntry e
    let f ← outboxEntry f
    let rule := go1 Outbox.Entry.rule e
    let q := go1 Outbox.Entry.queue e
    return (r, s!"{bit (go1 Outbox.Entry.background e)}{bit (go2 Outbox.Entry.within e f)}{bit (go1 Outbox.TagRule.cancels rule)}{bit (go1 Outbox.Coalescing.merges rule.coalescing)}{bit (go1 Outbox.Coalescing.supersedes rule.coalescing)} d{rule.delay} {slotText q.1}.{o q.2}")
  | ["insertWant", front, l, e] => do
    let l ← listP outboxEntry l
    return (r, j ((go3 Outbox.insertWant (← flag front) l (← outboxEntry e)).map entryText))
  | ["queries", k, e] => do
    let s := r.raw.outbox
    let k ← slot k
    let e ← outboxEntry e
    let one := (go1 Outbox.State.startOne s : Option (Outbox.Stepped Nat))
    return (r, s!"{bit (go2 Outbox.State.backingOff s k)}{bit (go2 Outbox.State.busy s k)}{bit (go1 Outbox.State.foreground s)}{bit (go2 Outbox.State.ready s e)}{bit (go2 Outbox.State.covers s e)} t{(go1 Outbox.State.token s).n} one={(one.map fun x => oeffects x.effects).getD "-"}")
  | ["drop", t] => do
    let t ← tok t
    return withOutbox r share fun s => { state := go2 Outbox.State.drop s t, effects := #[] }
  | ["advance", t] => do
    let op ← outboxOp r.raw.outbox t
    return withOutbox r share fun s => { state := go2 Outbox.State.advance s op, effects := #[] }
  | ["backOff", t, n] => do
    let op ← outboxOp r.raw.outbox t
    let n ← num n
    return withOutbox r share fun s => go3 Outbox.State.backOff s op n
  | ["commit", t] => do
    let op ← outboxOp r.raw.outbox t
    return withOutbox r share fun s => go3 Outbox.State.commit s op (.applied op.entry 7)
  | ["enqueue", e] => do
    let e ← outboxEntry e
    return withOutbox r share fun s => go2 Outbox.State.enqueue s e
  | ["onAdded", e] => do
    let e ← outboxEntry e
    return withOutbox r share fun s => go2 Outbox.State.onAdded s e
  | ["onRemoved", k] => do
    let k ← slot k
    return withOutbox r share fun s => go2 Outbox.State.onRemoved s k
  | ["onAnswer", t, kind] => do
    let op ← outboxOp r.raw.outbox t
    let a ← match kind with
      | "ok" => some (.ok 12 : Outbox.Answer Nat)
      | "flood" => some (.failed (.floodWait 2))
      | "definite" => some (.failed (.definite 400 "BAD"))
      | _ => none
    return withOutbox r share fun s => go3 Outbox.State.onAnswer s op a
  | ["onCommitted", t] => do
    let op ← outboxOp r.raw.outbox t
    return withOutbox r share fun s => go2 Outbox.State.onCommitted s op
  | ["onTimerFired", t] => do
    let t ← tok t
    return withOutbox r share fun s => go2 Outbox.State.onTimerFired s t
  | ["startAll", n] => do
    let n ← num n
    return withOutbox r share fun s => go2 Outbox.State.startAll s n
  | "stepHeld" :: held :: rest => do
    let held ← flag held
    let x ← outboxInput rest
    return withOutbox r share fun s => go3 Outbox.State.stepHeld s held x
  | "step" :: rest => do
    let x ← outboxInput rest
    return withOutbox r share fun s => go2 Outbox.State.step s x
  | ["andThen"] => some (withOutbox r share fun s =>
      go2 Outbox.Stepped.andThen { state := s, effects := #[.cancel ⟨40⟩] } Outbox.Stepped.none)
  | ["none"] => some (withOutbox r share fun s => go1 Outbox.Stepped.none s)
  | _ => none

private def peffects (e : Array Priority.Effect) := "[" ++ j (e.toList.map priorityEffect) ++ "]"

private def prioritySnap (s : Priority.State) : String :=
  s!"{short (reprStr s.phase)}.{bit s.committed}{bit s.known}{bit s.holeAbove}{bit s.held} [{ns s.firstPage}] [{ns s.pending}] {(s.timer.map (toString ·.n)).getD "-"}.{s.nextToken}"

private def withPriority (r : Run) (share : Bool) (f : Priority.State → Priority.Stepped) : Run × String :=
  let r := if share then { r with rawKept := r.rawKept.push (r.raw, rawAll r.raw) } else r
  let r := { r with extra := r.extra ++ holdsSync r.policy r.raw }
  let ⟨state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩ := r
  let ⟨account, channels, chatList, history, topicList, readState, outbox, priority, refs, counters, refresh⟩ := raw
  let n := f priority
  let raw : Sync.State Nat :=
    ⟨account, channels, chatList, history, topicList, readState, outbox, n.state, refs, counters, refresh⟩
  (⟨state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩, peffects n.effects ++ " " ++ prioritySnap n.state)

private def priorityCall (lam share : Bool) (r : Run) : List String → P (Run × String)
  | ["queries", id, t] => do
    let id ← chan id
    let t ← tok t
    let s := r.raw.channels
    let c := s.get id
    let e : Channels.Effect Nat := .readState t id
    return (r, s!"{bit (go1 Priority.State.current r.raw.priority)}{bit (go1 Priority.channelHasWork c)}{bit (go3 Priority.holdsChannelEffect r.raw.priority s e)} {(go2 Priority.startsReset s e).map (fun x => toString x.id) |>.getD "-"} [{ns (go2 Priority.pendingAmong s [id, ⟨99⟩])}]")
  | ["host", page, cap, token, id] => do
    let s := go2 Priority.Host.priorityInitial (← flag page) (← num cap)
    let y := go2 Priority.Host.priorityStep s .chainStarted
    let channels : Channels.State Handle := Channels.initial {}
    let id ← chan id
    let t ← tok token
    return (r, s!"{peffects y.2} {prioritySnap y.1} {bit (go3 Priority.Host.resetRead channels t id)} {(go2 Priority.Host.channelsPending channels #[id]).size}")
  | ["classes", src, t, pull] => do
    let src ← source src
    let t ← tag t
    let pull ← flag pull
    return (r, s!"{bit (go1 Priority.Host.historySourceHeld src)}{bit (go2 Priority.Host.outboxEntryHeld t pull)}{bit (go1 Priority.historyInputHeld (.wanted src default : History.Input Nat))}{bit (go1 Priority.historyInputHeld (.timerFired ⟨0⟩ : History.Input Nat))}{bit (go1 Priority.outboxInputHeld (.added ⟨⟨t, .global⟩, 1, 1⟩ pull : Outbox.Input Nat))}{bit (go1 Priority.outboxInputHeld (.timerFired ⟨0⟩ : Outbox.Input Nat))}{bit (go1 Priority.readStateInputHeld (.validate ⟨1, none⟩ 2 : ReadState.Input Nat))}{bit (go1 Priority.readStateInputHeld (.timerFired ⟨0⟩ : ReadState.Input Nat))}")
  | "readHeld" :: held :: rest => do
    let held ← flag held
    let x ← readInput rest
    let y := go3 ReadState.State.stepHeld r.raw.readState held x
    return (r, s!"[{j (y.effects.toList.map readEffect)}]")
  | ["onChainStarted"] => some (withPriority r share fun s => go1 Priority.State.onChainStarted s)
  | ["onIdle"] => some (withPriority r share fun s => go1 Priority.State.onIdle s)
  | ["settle"] => some (withPriority r share fun s => go1 Priority.State.settle s)
  | ["release", b] => do
    let b ← flag b
    return withPriority r share fun s =>
      let y := go2 Priority.State.release s b
      { state := y.1, effects := y.2 }
  | ["onTimerFired", t] => do
    let t ← tok t
    return withPriority r share fun s => go2 Priority.State.onTimerFired s t
  | _ => none

private def domain : String → P Domain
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

private def clockKind : String → P ClockKind
  | "up" => some .up
  | "connected" => some .connected
  | _ => none

private def domainText (d : Domain) := short ((reprStr d).replace "SyncCore.One.Domain." "")

private def timerText (t : Timer) :=
  s!"{domainText t.domain}.{t.token.n}.{if t.kind == .up then "up" else "con"}.{t.due}.{o t.wallAt}.{t.seq}"

private def timer (s : String) : P Timer :=
  match s.splitOn "." with
  | [d, t, k, due, wall, seq] => do
    return ⟨← domain d, ← tok t, ← clockKind k, ← num due, ← optP num wall, ← num seq⟩
  | _ => none

private def inputText : Sync.Input Nat → String
  | .priority (.firstPage c h p) => s!"page[{ns c}].{bit h}[{ns p}]"
  | .priority (.pending p) => s!"pending[{ns p}]"
  | .priority (.timerFired t) => s!"ptimer{t.n}"
  | .account (.timerFired t) => s!"atimer{t.n}"
  | .channels (.timerFired t) => s!"ctimer{t.n}"
  | .chatList (.timerFired t) => s!"ltimer{t.n}"
  | .history (.timerFired t) => s!"htimer{t.n}"
  | .topicList (.timerFired t) => s!"ttimer{t.n}"
  | .readState (.timerFired t) => s!"rtimer{t.n}"
  | .outbox (.timerFired t) => s!"otimer{t.n}"
  | .refs (.timerFired t) => s!"ftimer{t.n}"
  | .counters (.timerFired t) => s!"ntimer{t.n}"
  | .refresh (.timerFired t) => s!"xtimer{t.n}"
  | .channels (.pushed (.tooLong c _ _ pts) src) => s!"observe{c.id}.{o pts}.{src}"
  | .account .launched => "launched"
  | _ => "input"

private def postedText (p : Posted Nat) := s!"{inputText p.input}/{o p.tag}"

private def effectsText (e : Array (Effect Nat)) := show_ e

private def withOne (r : Run) (share : Bool) (f : State Nat → Stepped Nat) : Run × String :=
  let r := if share then { r with kept := r.kept.push (r.state, snapshot r.state) } else r
  let r := { r with extra := r.extra ++ holdsOne r.policy r.state }
  let ⟨state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩ := r
  let n := f state
  let out := show_ n.effects ++ " " ++ snapshot n.state
  (⟨n.state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩, out)

private def pure_ (s : State Nat) : Stepped Nat := { state := s, effects := #[] }

private def handleInput : List String → P (Input Handle)
  | ["run"] => some .run
  | ["launch"] => some (.host .launched)
  | ["stored"] => some (.host (.storedStateRead true none))
  | ["wake"] => some (.host .wake)
  | _ => none

private def oneCall (lam share : Bool) (r : Run) : List String → P (Run × String)
  | ["queries", kind, d] => do
    let s := r.state
    let kind ← clockKind kind
    let _ ← num d
    let due := go1 State.dueTimers s
    return (r, s!"{bit (go1 State.held s)}{bit (go1 State.backgroundHeld s)}{bit (go1 State.isMainApp s)}{bit (go1 State.hasNext s)} now{go2 State.now s kind} due[{j (due.map timerText)}] early{o (go2 earliest s.glue.timers kind)} more{effectsText (go1 State.moreIf s)} next[{((go1 State.next s).map postedText).getD "-"}] head[{head (go1 State.head s)}] refresh{effectsText (go1 State.refreshHeldEffect s)}")
  | ["timers", ts] => do
    let ts ← listP timer ts
    return withOne r share fun s => pure_ (go2 State.withTimers s ts)
  | ["addTimer", d, t, k, due, wall] => do
    let d ← domain d
    let t ← tok t
    let k ← clockKind k
    let due ← num due
    let wall ← optP num wall
    return withOne r share fun s => pure_ (go6 State.addTimer s d t k due wall)
  | ["dropTimer", x] => do
    let x ← timer x
    return withOne r share fun s => pure_ (go2 State.dropTimer s x)
  | ["absorbOne", d, t, ms, sends] => do
    let d ← domain d
    let t ← tok t
    let ms ← num ms
    let sends ← listP tok sends
    return withOne r share fun s => pure_ (go6 State.absorbOne s none sends d t ms)
  | "absorbAdded" :: t :: ms :: rest => do
    let t ← tok t
    let ms ← num ms
    let x ← syncInput rest
    return withOne r share fun s => pure_ (go6 State.absorbOne s (some x) [] Domain.outbox t ms)
  | ["keep", t, p] => do
    let t ← num t
    let x ← syncInput (p.splitOn "~")
    return withOne r share fun s => go2 State.keep s ⟨x, some t⟩
  | ["enqueue", t, p] => do
    let t ← optP num t
    let x ← syncInput (p.splitOn "~")
    return withOne r share fun s => go2 State.enqueue s ⟨x, t⟩
  | ["pace", t, p] => do
    let t ← optP num t
    let x ← syncInput (p.splitOn "~")
    return withOne r share fun s => go2 State.pace s ⟨x, t⟩
  | ["dropNext"] => some (withOne r share fun s => pure_ (go1 State.dropNext s))
  | ["rerank"] => some (withOne r share fun s => pure_ (go1 State.rerank s))
  | ["unchanged"] => some (withOne r share fun s => go1 State.unchanged s)
  | ["page", known, store, hole] => do
    let known ← flag known
    let store ← listP pageEntry store
    let hole ← flag hole
    return withOne r share fun s =>
      pure_ (go2 State.withPage s { s.glue.page with known, store, holeAbove := hole })
  | ["name", cs, tops] => do
    let cs ← listP chan cs
    let tops ← listP top tops
    return withOne r share fun s => pure_ (go3 State.name s cs tops)
  | ["stored", b, holes] => do
    let b ← flag b
    let holes ← optP (arrP hole) holes
    return withOne r share fun s => go3 State.onStoredStateRead s b holes
  | ["startChain"] => some (withOne r share fun s => go1 State.startChain s)
  | ["refreshPending", b] => do
    let b ← flag b
    return withOne r share fun s => go2 State.refreshPending s b
  | "stepPriority" :: rest => do
    let x ← priorityInput rest
    return withOne r share fun s => go2 State.stepPriority s x
  | ["preScan", kind] => do
    let e ← accountPre kind
    return withOne r share fun s => go2 State.preScan s e
  | ["preScanAll", kinds] => do
    let es ← (kinds.splitOn ",").mapM accountPre
    return withOne r share fun s => go2 State.preScanAll s es.toArray
  | "preRun" :: rest => do
    let x ← syncInput rest
    return withOne r share fun s =>
      go3 State.preRun s x #[.account (.status .idle), .account (.readPollInputs ⟨40⟩), .channels .resetsSettled]
  | "beforeRun" :: rest => do
    let x ← syncInput rest
    return withOne r share fun s => go2 State.beforeRun s x
  | "afterRun" :: rest => do
    let x ← syncInput rest
    return withOne r share fun s => go2 State.afterRun s x
  | "asRun" :: rest => do
    let x ← syncInput rest
    let y := go2 State.asRun r.state x
    return (r, s!"{inputText y.2} {snapshot y.1}")
  | ["pageReport"] =>
    let y := go1 State.pageReport r.state
    some (r, s!"{inputText (.priority y.2)} {snapshot y.1}")
  | "holdPost" :: rest => do
    let x ← syncInput rest
    let r := if share then { r with kept := r.kept.push (r.state, snapshot r.state), rawInputs := r.rawInputs.push x }
      else r
    let r := { r with extra := r.extra ++ holdsOne r.policy r.state ++ holdsAll r.policy x }
    let ⟨state, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩ := r
    let (tagName, next) := match go2 State.holdPost state x with
      | .consumed s => ("consumed", s)
      | .pass s => ("pass", s)
    let out := tagName ++ " " ++ snapshot next
    return (⟨next, trace, kept, inputs, raw, rawKept, rawInputs, extra, policy⟩, out)
  | ["handBack"] => some (withOne r share fun s => go1 State.handBack s)
  | ["release", b] => do
    let b ← flag b
    return withOne r share fun s => go2 State.release s b
  | ["priorityGlue", kind] => do
    let e ← match kind with
      | "hold" => some (Priority.Effect.hold .background)
      | "release" => some (.release .background true)
      | "status" => some (.status .idle)
      | "timer" => some (.startTimer ⟨6⟩ 9)
      | _ => none
    return withOne r share fun s => go2 State.priorityGlue s e
  | ["statusGlue", kind] => do
    let st ← match kind with
      | "idle" => some SyncStatus.idle
      | "catchingUp" => some .catchingUp
      | _ => none
    return withOne r share fun s => go2 State.statusGlue s st
  | ["glueOne", kind] => do
    let e ← syncEffect kind
    return withOne r share fun s => go2 State.glueOne s e
  | ["glueEffects", kind] => do
    let e ← syncEffect kind
    return (r, effectsText (go2 glueEffects r.state e))
  | ["holdsChannel", t, c] => do
    let e : Channels.Effect Nat := .readState (← tok t) (← chan c)
    return (r, s!"{bit (go2 State.holdsChannelEffect r.state e)}{bit (go2 State.holdsChannelEffect r.state (.resetsSettled : Channels.Effect Nat))}")
  | ["kept", cs] => do
    let cs ← listP chan cs
    return withOne r share fun s =>
      pure_ (go2 State.withKept s { s.glue.kept with channelEffects := cs.map fun c => .readState ⟨0⟩ c })
  | "gate" :: t :: rest => do
    let t ← optP num t
    let x ← syncInput rest
    return withOne r share fun s => go3 State.gate s x t
  | "post" :: t :: rest => do
    let t ← optP num t
    let x ← syncInput rest
    return withOne r share fun s => go3 State.post s x t
  | "stepMachine" :: rest => do
    let x ← syncInput rest
    let y := go2 State.stepMachine r.state x
    return (r, "[" ++ j (y.effects.toList.map rawEffect) ++ "]")
  | "stepNow" :: rest => do
    let x ← syncInput rest
    return withOne r share fun s => go2 State.stepNow s x
  | ["fireOne", x] => do
    let x ← timer x
    return withOne r share fun s => go2 State.fireOne s x
  | ["fireAll", ts] => do
    let ts ← listP timer ts
    return withOne r share fun s => go2 State.fireAll s ts
  | ["fireResume"] => some (withOne r share fun s => go1 State.fireResume s)
  | ["flush", ss] => do
    let ss ← listP slot ss
    return withOne r share fun s => go2 State.flush s ss
  | ["launchRefresh"] => some (withOne r share fun s => go1 State.launchRefresh s)
  | "onHost" :: rest => do
    let x ← hostInput rest
    return withOne r share fun s => go2 State.onHost s x
  | ["run"] => some (withOne r share fun s => go1 State.run s)
  | "stepInput" :: rest => do
    let x ← input rest
    return withOne r share fun s => go2 State.stepInput s x
  | "step" :: w :: u :: c :: rest => do
    let clock : Clock := ⟨← num w, ← num u, ← num c⟩
    let x ← input rest
    return withOne r share fun s => go3 State.step s clock x
  | ["then"] => some (withOne r share fun s =>
      go2 Stepped.then { state := s, effects := #[.more] } State.unchanged)
  | ["withWake"] => some (withOne r share fun s => go1 Stepped.withWake (pure_ s))
  | ["timerInput", d, t] => do
    let x : Sync.Input Nat := go2 timerInput (← domain d) (← tok t)
    return (r, s!"{inputText x} {(timerToken x).map (fun t => toString t.n) |>.getD "-"} {domainText (inputDomain x)}")
  | ["refreshSends"] =>
    some (r, j ((go1 refreshSends (#[.more, .machine (.refresh (.send ⟨4⟩ .appUpdate false)),
      .machine (.refresh (.startTimer ⟨5⟩ 1)), .machine (.refresh (.send ⟨6⟩ .promoData true))] :
        Array (Effect Nat))).map fun t => toString t.n))
  | ["rank", a, b] => do
    let a ← listP num a
    let b ← listP num b
    return (r, s!"{bit (go2 rankLt a b)} {nl (go2 rankMax a b)}")
  | ["rankedFirstPage", store, named, tops, size] => do
    let store ← listP pageEntry store
    let named ← listP chan named
    let tops ← listP top tops
    let size ← num size
    return (r, ns (go4 @rankedFirstPage store named tops size))
  | ["naming", tops, names] => do
    let tops ← listP top tops
    let names ← listP chan names
    let n := names.foldl (fun acc c => go3 Naming.name tops acc c) (⟨[], []⟩ : Naming)
    return (r, s!"{j (n.ranked.map fun x => s!"{(x.channel.map fun c => toString c.id).getD "-"}={nl x.rank}")} u[{ns n.unranked}]")
  | "beforeStartOf" :: rest => do
    let x ← syncInput rest
    let y := go1 beforeStartOf x
    return (r, match y with
      | .runs => "runs"
      | .dropped => "dropped"
      | .kept => "kept")
  | "givenAtStart" :: holes :: rest => do
    let holes ← optP (arrP hole) holes
    let x ← syncInput rest
    return (r, bit (go2 givenAtStart holes ⟨x, none⟩))
  | ["keys", a, b] => do
    let a ← readKey a
    let b ← readKey b
    return (r, bit (go2 readStateKeyLt a b))
  | ["kind", k, t] => do
    let k ← refKind k
    let t ← tag t
    return (r, s!"{go1 refsKindIndex k} {bit (go1 tagWaitsForIdle t)}")
  | ["observe", c, pts] => do
    let p : Position Nat := ⟨← chan c, none, true, ← optP num pts, 17⟩
    return (r, inputText (go1 observe p))
  | ["host", w, u, c, kind] => do
    let config : Config := ⟨.mainApp, 70, 37, 100, 1000⟩
    let s := go1 Host.oneInitial config
    let y := go3 Host.oneStep s ⟨← num w, ← num u, ← num c⟩ (← handleInput [kind])
    let h := match go1 Host.oneHead y.1 with
      | none => "-"
      | some (.posted _) => "posted"
      | some .launched => "launched"
      | some (.made d) => "made." ++ domainText d
      | some (.fired d t) => s!"fired.{domainText d}.{t.n}"
    return (r, s!"{y.2.size} {h} {bit (go1 Host.oneChannelContextPending y.1)}{bit (go3 Host.oneResetRead y.1 ⟨0⟩ ⟨1⟩)}")
  | _ => none

private def call (share : Bool) (r : Run) (variant machine : String) (args : List String) : P (Run × String) := do
  let lam ← match variant with
    | "l" => some true
    | "v" => some false
    | _ => none
  match machine with
  | "account" => accountCall lam share r args
  | "channels" => channelCall lam share r args
  | "history" => historyCall lam share r args
  | "counters" => countersCall lam share r args
  | "outbox" => outboxCall lam share r args
  | "priority" => priorityCall lam share r args
  | "one" => oneCall lam share r args
  | _ => none

private def apply (share : Bool) (r : Run) (step : String) : P Run := do
  match fieldsOf step with
  | ["state"] => return { r with trace := r.trace.push (snapshot r.state) }
  | ["head"] => return { r with trace := r.trace.push (head r.state.head) }
  | "call" :: variant :: machine :: args =>
    let (r, out) ← call share r variant machine args
    return { r with trace := r.trace.push out }
  | ["see", part] => return { r with trace := r.trace.push (← rawSnap r.raw part) }
  | "m" :: rest =>
    let x ← syncInput rest
    let (r, effects) := rawFeed share r x
    return { r with trace := r.trace.push ("[" ++ j (effects.toList.map rawEffect) ++ "]") }
  | fields =>
    let (clock, fields) ← clocked r.state fields
    match fields with
    | "do" :: rest =>
      let x ← input rest
      let (r, first) := feed share r clock x
      let (r, more) := drain share r 200 (first.filter fun e => e != .more)
      return { r with trace := r.trace.push (show_ more) }
    | ["drain"] =>
      let (r, more) := drain share r 200 #[]
      return { r with trace := r.trace.push (show_ more) }
    | _ =>
      let x ← input fields
      let (r, effects) := feed share r clock x
      return { r with trace := r.trace.push (show_ effects) }

private def observe (arg : String) : P String := do
  let mode :: header :: steps := arg.splitOn ";" | none
  let policy ← num mode
  let share := policy == 1
  let c ← config header
  let mut r : Run := { state := initial c, raw := rawInitial c, policy }
  for step in steps do
    r ← apply share r step
  let intact := r.kept.all fun (s, text) => snapshot s == text
  let rawIntact := r.rawKept.all fun (s, text) => rawAll s == text
  let held := r.extra.all fun h => h.again () == h.text
  unless intact && rawIntact && held do return "mutated"
  return String.intercalate "|" r.trace.toList

def main (args : List String) : IO Unit := do
  for arg in args do
    let some value := observe arg | throw (IO.userError arg)
    IO.println value
