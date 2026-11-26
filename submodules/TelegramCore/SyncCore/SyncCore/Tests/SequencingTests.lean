import SyncCore.Account.Sequencing

/-! `SyncCore.Account.sequence` against today's push sequencing (`finalStateWithUpdateGroups`, `SequenceSpanTests`,
`SeqContainerEdgeTests`, `testFollowUpForEveryFlagCombination`). Each group carries its container's chats and users
as a handle (`50` and up here); `merges` lists them as `finalStateWithUpdateGroups` merges them. A failing `#guard`
fails the build of `SyncCoreLeanTests`. -/

open SyncCore SyncCore.Account

namespace SyncCore.Tests.SequencingTests

def s0 : AccountState := { pts := 10, qts := 5, date := 100, seq := 3 }
def key (n : Nat) : MessageId := { peer := .user ⟨201⟩, id := n }
/-- A new message whose update has the pts span `⟨e, c⟩`. -/
def p (e c : Nat) : UpdateRecord Nat :=
  { span := some ⟨e, c⟩, kind := .newMessage { key := key e, date := 0, editDate := none, content := e }, content := e }
def w (e : Nat) : UpdateRecord Nat := { span := some ⟨e, 1⟩, kind := .webPage, content := 1000 + e }
/-- A qts update (`updateNewEncryptedMessage`): the span `⟨e, 1⟩`. -/
def q (e : Nat) : UpdateRecord Nat := { span := some ⟨e, 1⟩, kind := .other, content := 2000 + e }
def o (n : Nat) : UpdateRecord Nat := { span := none, kind := .other, content := 3000 + n }
def d (n : Nat) : UpdateRecord Nat := { span := none, kind := .other, content := 4000 + n }
def run (groups : Array (UpdateGroup Nat)) : Sequenced Nat := sequence s0 groups

-- outOfOrderInOneBatch
def outOfOrder := run #[.withPts #[p 12 1, p 11 1] 50]
#guard outOfOrder.updates == #[p 11 1, p 12 1] && outOfOrder.state.pts == 12 && outOfOrder.advanced &&
  !outOfOrder.missingUpdates
-- Each applied span merges its group's chats and users, as `finalStateWithUpdateGroups` does per span.
#guard outOfOrder.merges == #[50, 50]

-- duplicateIsAlreadyApplied
def duplicate := run #[.withPts #[p 11 1] 50, .withPts #[p 11 1] 51]
#guard duplicate.updates == #[p 11 1] && duplicate.state.pts == 11 && duplicate.merges == #[50]

-- gapStopsLaterSpans
def gapThenMore := run #[.withPts #[p 11 1, p 13 1, p 14 1] 50]
#guard gapThenMore.updates == #[p 11 1] && gapThenMore.state.pts == 11 && gapThenMore.missingUpdates &&
  gapThenMore.merges == #[50]
def gapOnly := run #[.withPts #[p 12 1] 50]
#guard gapOnly.updates == #[] && !gapOnly.advanced && gapOnly.missingUpdates && gapOnly.state == s0 &&
  gapOnly.merges == #[]

-- afterHoleKeepsBothGaps (M1b's deferred minor): once a span is a gap, a later one that would apply against the
-- current value is a gap too.
def afterHole := run #[.withPts #[p 12 1, p 12 2] 50]
#guard afterHole.updates == #[] && afterHole.missingUpdates && afterHole.state == s0 && !afterHole.advanced

-- appliedWebPageMergesNothing (alreadyAppliedWebPageKept)
def oldWebPage := run #[.withPts #[w 9] 50]
#guard oldWebPage.updates == #[w 9] && !oldWebPage.advanced && !oldWebPage.missingUpdates && oldWebPage.merges == #[]
#guard (run #[.withPts #[p 9 1] 50]).updates == #[]

-- updatePtsMergesItsPeers: a span without an update; the host's handle stands for empty chats and users.
def ptsOnly := run #[.updatePts ⟨12, 2⟩ 53]
#guard ptsOnly.updates == #[] && ptsOnly.state.pts == 12 && ptsOnly.advanced && ptsOnly.merges == #[53]

-- A negative stored seq or qts (its 32 bits, at or above 2^31): the first span is a gap, nothing applies and nothing
-- is taken as applied (taken as the number it is, each span would be already applied and dropped).
def sNeg : AccountState := { s0 with qts := 2 ^ 32 - 1, seq := 2 ^ 32 - 1 }
def negSeq := sequence sNeg #[.withSeq #[o 1] ⟨1, 1⟩ 100 55]
#guard negSeq.missingUpdates && !negSeq.advanced && negSeq.updates == #[] && negSeq.state.seq == 2 ^ 32 - 1
def negQts := sequence sNeg #[.withQts #[q 1] 54]
#guard negQts.missingUpdates && !negQts.advanced && negQts.updates == #[]
-- With nothing of that kind pushed, a negative field is no gap.
#guard !(sequence sNeg #[.withPts #[p 11 1] 50]).missingUpdates

-- qtsSpans
#guard (run #[.withQts #[q 6] 54]).state.qts == 6
#guard (run #[.withQts #[q 6] 54]).merges == #[54]
#guard (run #[.withQts #[q 7] 54]).missingUpdates

-- seqContainerMergesOnce
def container := run #[.withSeq #[o 1, o 2] ⟨4, 1⟩ 120 50]
#guard container.updates == #[o 1, o 2] && container.state.seq == 4 && container.state.date == 120 &&
  container.merges == #[50]
#guard (run #[.withSeq #[o 1] ⟨5, 2⟩ 777 50]).state.seq == 5
#guard (run #[.withSeq #[o 1] ⟨5, 3⟩ 777 50]).missingUpdates
#guard (run #[.withSeq #[o 1] ⟨5, 6⟩ 777 50]).missingUpdates
def oldContainer := run #[.withSeq #[o 1] ⟨3, 1⟩ 777 50]
#guard oldContainer.updates == #[] && !oldContainer.missingUpdates && oldContainer.state == s0 &&
  oldContainer.merges == #[]

-- dateGroupsMergeByDate
def dated := run #[.withDate #[d 50] 130 51, .withDate #[d 40] 125 52]
#guard dated.updates == #[d 40, d 50] && dated.state == s0 && !dated.advanced
#guard dated.merges == #[52, 51] && dated.updatesDate == some 125
#guard (run #[.withPts #[p 11 1] 50]).updatesDate == none

-- kindsInOrder: pts spans, qts spans, containers, then date groups, for the updates and the merges alike.
def allKinds := run #[.withDate #[d 1] 60 55, .withSeq #[o 1] ⟨4, 1⟩ 70 56, .withQts #[q 6] 57, .withPts #[p 11 1] 58]
#guard allKinds.updates == #[p 11 1, q 6, o 1, d 1] &&
  allKinds.state == { pts := 11, qts := 6, date := 70, seq := 4 }
#guard allKinds.merges == #[58, 57, 56, 55] && allKinds.updatesDate == some 60

-- equalEndsKeepArrival
#guard (run #[.withPts #[p 11 1, w 11] 50]).updates == #[p 11 1, w 11]
#guard (run #[.withPts #[w 11, p 11 1] 50]).updates == #[w 11]

-- resetAndFollowUp
def resetOnly := run #[.reset]
#guard resetOnly.hadReset && resetOnly.followUp == .poll
#guard (run #[.reset, .withPts #[p 12 1] 50]).followUp == .poll

-- coveredResetIsNothing (launch sync time, Part 2): a session reset the running poll will answer sequences as nothing.
#guard !(run #[.coveredReset]).hadReset && (run #[.coveredReset]).followUp == .apply
#guard run #[.coveredReset, .withPts #[p 12 1] 50] == run #[.withPts #[p 12 1] 50]
#guard (run #[.withPts #[p 12 1] 50]).followUp == .awaitGap
#guard (run #[.withPts #[p 11 1] 50]).followUp == .apply

end SyncCore.Tests.SequencingTests
