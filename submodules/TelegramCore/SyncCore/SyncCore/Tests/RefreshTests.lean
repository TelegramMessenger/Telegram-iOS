import SyncCore.Refresh.Step

/-! `SyncCore.Refresh.State.step` against the launch sync time design's Part 4 (the refresh machine: Part 4a's five
entries and Part 4b's rest of the launch batch's pull syncs). A failing `#guard` fails the build of `SyncCoreLeanTests`. -/

open SyncCore SyncCore.Refresh

namespace SyncCore.Tests.RefreshTests

def t (n : Nat) : Token := ⟨n⟩
def go (s : State) (i : Input) : Stepped := s.step i
def feed (s : State) (inputs : List Input) : Stepped :=
  inputs.foldl (fun acc i => acc.andThen (go · i)) (Stepped.none s)
def sends (x : Stepped) : List Entry := x.effects.toList.filterMap fun
  | .send _ e _ => some e
  | _ => none

/-- Answers the requests in flight, the first entry's first, until none is (at most `n` answers). -/
def drain : Nat → Stepped → Stepped
  | 0, x => x
  | n + 1, x =>
    match (x.state.entries.filterMap (·.inFlight)).head? with
    | none => x
    | some token => drain n (x.andThen (go · (.answered token none)))

def timerOf (s : State) (e : Entry) : Option Token := (s.entries.find? (·.entry == e)).bind (·.timer)

def fire (s : State) (e : Entry) : Stepped :=
  match timerOf s e with
  | some token => go s (.timerFired token)
  | none => Stepped.none s

-- nothingBeforeLaunch: a trigger before the launch sends nothing.
#guard (go initial (.due .availableReactions)).effects == #[]

-- dueBeforeLaunch: a trigger the host gives before `.launched` (both wait in its `beforeStart` until the other machines
-- start) changes nothing: the launch sends the first four, then every entry once; during a catch-up, nothing.
def dueFirst := feed initial [.due .archiveStats, .launched false]
#guard sends dueFirst == [.appConfiguration, .termsOfService, .appUpdate, .promoData]
#guard sends (drain 200 dueFirst) == Entry.all
#guard sends (feed initial [.due .archiveStats, .launched true]) == []

-- launchedHeldSendsNothing: launched during a catch-up, every entry waits for the release.
#guard (go initial (.launched true)).effects == #[]

-- releaseSendsFourInOrder: at the release the first four of `Entry.all` go out, each with its rule's hash; the fifth waits
-- for a slot (cap 4).
def released := feed initial [.launched true, .held false]
#guard released.effects == #[.send (t 0) .appConfiguration true, .startTimer (t 0) leaseMillis,
  .send (t 1) .termsOfService false, .startTimer (t 1) leaseMillis, .send (t 2) .appUpdate false,
  .startTimer (t 2) leaseMillis, .send (t 3) .promoData false, .startTimer (t 3) leaseMillis]

-- Launched with no catch-up running: the same four at once.
#guard sends (go initial (.launched false)) == [.appConfiguration, .termsOfService, .appUpdate, .promoData]

-- anAnswerStartsTheFifth / anAnswerStartsItsPeriod: an answer starts its period's timer (1 h) and frees the slot.
def fifth := go released.state (.answered (t 0) none)
#guard fifth.effects == #[.startTimer (t 4) 3600000, .send (t 5) .contactBirthdays false, .startTimer (t 5) leaseMillis]
-- The birthdays' 8 h; a launch-only entry starts no timer.
def sixth := go fifth.state (.answered (t 5) none)
#guard sixth.effects == #[.startTimer (t 6) 28800000, .send (t 7) .globalNotificationSettings false,
  .startTimer (t 7) leaseMillis]
#guard (go sixth.state (.answered (t 7) none)).effects == #[.send (t 8) .archiveStats false, .startTimer (t 8) leaseMillis]

-- theExecutorsScheduleWins: the executor's next wait replaces the rule's period.
#guard (go released.state (.answered (t 3) (some 60000))).effects ==
  #[.startTimer (t 4) 60000, .send (t 5) .contactBirthdays false, .startTimer (t 5) leaseMillis]

-- dueWhileInFlightFetchesAgain: a trigger during the fetch sends nothing now, and the entry goes again after the answer
-- (before the fifth, by order).
def dueAgain := go released.state (.due .termsOfService)
#guard dueAgain.effects == #[]
#guard (go dueAgain.state (.answered (t 1) none)).effects == #[.startTimer (t 4) 3600000, .send (t 5) .termsOfService false,
  .startTimer (t 5) leaseMillis]

-- aFailingEntryFreesItsSlot: a failure starts its backoff (`Account.retryDelay 1` = 200 ms) and the slot goes to the next
-- due entry; the retry goes when a slot is free, before the entries after it; a second failure backs off longer; an
-- answer resets the count.
def failedOnce := go released.state (.failed (t 0))
#guard failedOnce.effects == #[.startTimer (t 4) 200, .send (t 5) .contactBirthdays false, .startTimer (t 5) leaseMillis]
def retryDue := go failedOnce.state (.timerFired (t 4))
#guard retryDue.effects == #[]
def retryGoes := go retryDue.state (.answered (t 5) none)
#guard retryGoes.effects == #[.startTimer (t 6) 28800000, .send (t 7) .appConfiguration true, .startTimer (t 7) leaseMillis]
#guard (go retryGoes.state (.failed (t 7))).effects == #[.startTimer (t 8) 400, .send (t 9) .globalNotificationSettings false,
  .startTimer (t 9) leaseMillis]
#guard ((feed retryGoes.state [.answered (t 7) none]).state.entries.find? (·.entry == .appConfiguration)).map (·.failures) == some 0

-- aStaleTimerIsIgnored: a timer token the machine does not wait for changes nothing.
#guard go fifth.state (.timerFired (t 99)) == Stepped.none fifth.state

-- everyEntryOnceInOrder: answered as they go, every entry is sent once, in `Entry.all`'s order, four at most at a time;
-- each entry with a period waits on its timer, the others on nothing.
def quiet := drain 200 (go initial (.launched false))
#guard quiet.state.inFlight == 0
#guard sends quiet == Entry.all
#guard Entry.all.all fun e => (timerOf quiet.state e).isSome == e.rule.period.isSome

-- A period's timer makes its entry due again.
#guard sends (fire quiet.state .availableReactions) == [.availableReactions]

-- aSessionResetMakesOnlyPushSignalledDue: the eight, four at once, then the rest as slots free.
#guard sends (go quiet.state .sessionReset) == [.attachMenuBots, .recentReactions, .recentStatusEmoji, .notificationSounds]
#guard sends (drain 20 (go quiet.state .sessionReset)) == [.attachMenuBots, .recentReactions, .recentStatusEmoji,
  .notificationSounds, .emojiGame, .cloudAITextStyles, .webBrowserSettings, .cloudTheme]

-- aHoldMidwayStopsNewSends: requests already out stay; nothing new goes until the release.
def heldMid := feed released.state [.held true, .answered (t 0) none]
#guard sends heldMid == []
#guard sends (go heldMid.state (.held false)) == [.contactBirthdays]
-- A trigger while held waits for the release too.
#guard sends (feed quiet.state [.held true, .due .appConfiguration]) == []
#guard sends (feed quiet.state [.held true, .due .appConfiguration, .held false]) == [.appConfiguration]

-- Part 4e, the slot lease: every send starts a timer under its own token (`leaseMillis`, 30 s). When it fires with the
-- request still in flight, the request stops counting toward the cap (it runs on, and is not sent again).
#guard leaseMillis == 30000
def entryOf (s : State) (e : Entry) : Option EntryState := s.entries.find? (·.entry == e)

-- aLeaseFreesTheSlot: four in flight; the first's lease fires; the fifth goes, the first stays in flight, expired.
def expiredFirst := go released.state (.timerFired (t 0))
#guard expiredFirst.effects == #[.send (t 4) .contactBirthdays false, .startTimer (t 4) leaseMillis]
#guard (entryOf expiredFirst.state .appConfiguration).map (·.inFlight) == some (some (t 0))
#guard (entryOf expiredFirst.state .appConfiguration).map (·.expired) == some true
#guard expiredFirst.state.inFlight == 5 && expiredFirst.state.active == 4

-- anExpiredAnswerIsAnAnswer: its period's timer starts and `expired` clears; no slot was its, so nothing new goes.
def answeredExpired := go expiredFirst.state (.answered (t 0) none)
#guard answeredExpired.effects == #[.startTimer (t 5) 3600000]
#guard (entryOf answeredExpired.state .appConfiguration).map (·.expired) == some false
-- A failure likewise: its backoff, `expired` cleared.
def failedExpired := go expiredFirst.state (.failed (t 0))
#guard failedExpired.effects == #[.startTimer (t 5) 200]
#guard (entryOf failedExpired.state .appConfiguration).map (·.expired) == some false

-- aStaleLeaseIsIgnored: the lease of a request already answered (the host never cancels a timer) changes nothing, nor
-- does a second firing of an expired request's lease.
#guard go fifth.state (.timerFired (t 0)) == Stepped.none fifth.state
#guard go expiredFirst.state (.timerFired (t 0)) == Stepped.none expiredFirst.state

-- aDueExpiredEntryIsNotSentAgain: one request per entry, expired or not: due again while its request runs, it keeps its
-- mark and is not sent, though slots free.
def dueExpired := feed expiredFirst.state [.due .appConfiguration, .answered (t 1) none, .answered (t 2) none]
#guard sends dueExpired == [.globalNotificationSettings, .archiveStats]
#guard (entryOf dueExpired.state .appConfiguration).map (·.due) == some true

-- anExpiryWhileHeldWaitsForTheRelease.
def heldExpiry := feed released.state [.held true, .timerFired (t 0)]
#guard sends heldExpiry == []
#guard sends (go heldExpiry.state (.held false)) == [.contactBirthdays]

-- neverAnswered: no request is ever answered; the leases alone send every entry once, in order.
/-- Fires the lease of the first request in flight and unexpired, until none is (at most `n` firings). -/
def drainLeases : Nat → Stepped → Stepped
  | 0, x => x
  | n + 1, x =>
    match (x.state.entries.filter fun e => e.inFlight.isSome && !e.expired).head? with
    | some { inFlight := some token, .. } => drainLeases n (x.andThen (go · (.timerFired token)))
    | _ => x
def stuck := drainLeases 200 released
#guard sends stuck == Entry.all
#guard stuck.state.inFlight == 50 && stuck.state.active == 0

-- aPeriodTimerDuringATriggersFetch: an entry sent by a trigger while its period's timer is pending; the timer fires while
-- the request runs: it makes the entry due and sends nothing (one request per entry), and is not a lease (the request is
-- not expired); after the answer the entry goes again for its due mark, with a new lease and a new period's timer.
def runningOf (s : State) (e : Entry) : Token := ((entryOf s e).bind (·.inFlight)).getD ⟨0⟩
def triggered := go quiet.state (.due .appConfiguration)
#guard sends triggered == [.appConfiguration]
#guard (timerOf triggered.state .appConfiguration).isSome
def periodDuringFetch := go triggered.state (.timerFired ((timerOf triggered.state .appConfiguration).getD ⟨0⟩))
#guard periodDuringFetch.effects == #[]
#guard (entryOf periodDuringFetch.state .appConfiguration).map (fun e => (e.due, e.expired, e.timer.isNone)) ==
  some (true, false, true)
def againAfter := go periodDuringFetch.state (.answered (runningOf periodDuringFetch.state .appConfiguration) none)
#guard sends againAfter == [.appConfiguration]
#guard againAfter.effects.size == 3

-- The rule table (the plan's): which entries a session reset makes due, which send a stored or computed hash, which keep
-- no period.
#guard Entry.all.length == 50
#guard Entry.all.filter (·.rule.pushSignalled) == [.attachMenuBots, .recentReactions, .recentStatusEmoji,
  .notificationSounds, .emojiGame, .cloudAITextStyles, .webBrowserSettings, .cloudTheme]
#guard Entry.all.filter (fun e => !e.rule.sendsHash) == [.termsOfService, .appUpdate, .promoData, .contactBirthdays,
  .globalNotificationSettings, .archiveStats, .suggestedChatListFilters, .joinedCommunities, .attachMenuBots,
  .savedMusicIds, .emojiGame, .premiumPromo, .autodownloadSettings, .cloudTheme, .transcriptionModels, .recentInlineBots]
#guard Entry.all.filter (·.rule.period.isNone) == [.globalNotificationSettings, .archiveStats, .suggestedChatListFilters,
  .joinedCommunities, .iconStatusEmoji, .iconChannelStatusEmoji, .iconTopicEmoji, .transcriptionModels, .recentInlineBots]

end SyncCore.Tests.RefreshTests
