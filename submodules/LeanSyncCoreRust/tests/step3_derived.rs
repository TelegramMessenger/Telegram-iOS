mod common;

use std::sync::OnceLock;

type Rows = &'static [(&'static str, &'static str)];

const CASES: &[(&str, Rows)] = &[
    ("step3_account_operations", &[
        ("A.Op|zero|*", "SyncCore.Account.Op.fetchDifference #[]"),
        ("A.Op|repr|*|fetch 1,2|0", "SyncCore.Account.Op.fetchDifference #[1, 2]"),
        ("A.Op|repr|*|fetch 1,2|1024", "(SyncCore.Account.Op.fetchDifference #[1, 2])"),
        ("A.Op|repr|*|batchu pts/x.3,qts/e.2 7,8|0", "SyncCore.Account.Op.batchUpdates #[SyncCore.UpdateGroup.withPts #[{ span := none, kind := SyncCore.UpdateKind.other, content := 3 }] 1, SyncCore.UpdateGroup.withQts #[{ span := none, kind := SyncCore.UpdateKind.edit { key := { peer := SyncCore.PeerId.chat { id := 8 }, id := 2 }, date := 3, editDate := some 4, content := 2 }, content := 2 }] 2] #[7, 8]"),
        ("A.Op|repr|*|batchu pts/x.3,qts/e.2 7,8|1024", "(SyncCore.Account.Op.batchUpdates #[SyncCore.UpdateGroup.withPts #[{ span := none, kind := SyncCore.UpdateKind.other, content := 3 }] 1, SyncCore.UpdateGroup.withQts #[{ span := none, kind := SyncCore.UpdateKind.edit { key := { peer := SyncCore.PeerId.chat { id := 8 }, id := 2 }, date := 3, editDate := some 4, content := 2 }, content := 2 }] 2] #[7, 8])"),
        ("A.Op|repr|*|gap|0", "SyncCore.Account.Op.gapWait"),
        ("A.Op|repr|*|gap|1024", "(SyncCore.Account.Op.gapWait)"),
        ("A.Op|repr|*|process seq/5/1/9/w.4.1,date/6/d.3.1.2 4|0", "SyncCore.Account.Op.processBatch #[SyncCore.UpdateGroup.withSeq #[{ span := some { last := 4, count := 1 }, kind := SyncCore.UpdateKind.webPage, content := 4 }] { last := 5, count := 1 } 9 3, SyncCore.UpdateGroup.withDate #[{ span := some { last := 3, count := 1 }, kind := SyncCore.UpdateKind.delete #[2], content := 3 }] 6 4] #[4]"),
        ("A.Op|repr|*|process seq/5/1/9/w.4.1,date/6/d.3.1.2 4|1024", "(SyncCore.Account.Op.processBatch #[SyncCore.UpdateGroup.withSeq #[{ span := some { last := 4, count := 1 }, kind := SyncCore.UpdateKind.webPage, content := 4 }] { last := 5, count := 1 } 9 3, SyncCore.UpdateGroup.withDate #[{ span := some { last := 3, count := 1 }, kind := SyncCore.UpdateKind.delete #[2], content := 3 }] 6 4] #[4])"),
        ("A.Op|repr|*|dispatch 9,8|0", "SyncCore.Account.Op.dispatchEvents #[9, 8]"),
        ("A.Op|repr|*|dispatch 9,8|1024", "(SyncCore.Account.Op.dispatchEvents #[9, 8])"),
        ("A.Op|repr|*|custom 4|0", "SyncCore.Account.Op.custom 4"),
        ("A.Op|repr|*|custom 4|1024", "(SyncCore.Account.Op.custom 4)"),
        ("A.Op|repr|*|barrier 1,2 3|0", "SyncCore.Account.Op.stateBarrier [1, 2] #[3]"),
        ("A.Op|repr|*|barrier 1,2 3|1024", "(SyncCore.Account.Op.stateBarrier [1, 2] #[3])"),
        ("A.Op|repr|*|prebuilt 6|0", "SyncCore.Account.Op.replayPrebuilt 6"),
        ("A.Op|repr|*|prebuilt 6|1024", "(SyncCore.Account.Op.replayPrebuilt 6)"),
        ("A.Op|eq|*|fetch 1,2|fetch 1,2", "111111"),
        ("A.Op|eq|*|batchu pts/x.3,qts/e.2 7,8|batchu pts/x.3,qts/e.2 7,8", "111111"),
        ("A.Op|eq|*|gap|gap", "111111"),
        ("A.Op|eq|*|process seq/5/1/9/w.4.1,date/6/d.3.1.2 4|process seq/5/1/9/w.4.1,date/6/d.3.1.2 4", "111111"),
        ("A.Op|eq|*|dispatch 9,8|dispatch 9,8", "111111"),
        ("A.Op|eq|*|custom 4|custom 4", "111111"),
        ("A.Op|eq|*|barrier 1,2 3|barrier 1,2 3", "111111"),
        ("A.Op|eq|*|prebuilt 6|prebuilt 6", "111111"),
        ("A.Op|eq|*|fetch 1,2|batchu pts/x.3,qts/e.2 7,8", "000011"),
        ("A.Op|eq|*|batchu pts/x.3,qts/e.2 7,8|gap", "000011"),
        ("A.Op|eq|*|gap|process seq/5/1/9/w.4.1,date/6/d.3.1.2 4", "000011"),
        ("A.Op|eq|*|process seq/5/1/9/w.4.1,date/6/d.3.1.2 4|dispatch 9,8", "000011"),
        ("A.Op|eq|*|dispatch 9,8|custom 4", "000011"),
        ("A.Op|eq|*|custom 4|barrier 1,2 3", "000011"),
        ("A.Op|eq|*|barrier 1,2 3|prebuilt 6", "000011"),
        ("A.Op|eq|*|prebuilt 6|fetch 1,2", "000011"),
        ("A.Op|eq|*|fetch 1,2|fetch 1,3", "000011"),
        ("A.Op|eq|*|fetch 1,2|fetch 1", "000011"),
        ("A.Op|eq|*|fetch 1,2|fetch -", "000011"),
        ("A.Op|eq|*|batchu pts/x.3,qts/e.2 7,8|batchu pts/x.3 7,8", "000011"),
        ("A.Op|eq|*|batchu pts/x.3,qts/e.2 7,8|batchu pts/x.4,qts/e.2 7,8", "000011"),
        ("A.Op|eq|*|batchu pts/x.3,qts/e.2 7,8|batchu pts/x.3,qts/e.2 7,9", "000011"),
        ("A.Op|eq|*|process seq/5/1/9/w.4.1,date/6/d.3.1.2 4|process seq/5/2/9/w.4.1,date/6/d.3.1.2 4", "000011"),
        ("A.Op|eq|*|process seq/5/1/9/w.4.1,date/6/d.3.1.2 4|process seq/5/1/9/w.4.1,date/6/d.3.1.2 -", "000011"),
        ("A.Op|eq|*|dispatch 9,8|dispatch 9,7", "000011"),
        ("A.Op|eq|*|custom 4|custom 5", "000011"),
        ("A.Op|eq|*|barrier 1,2 3|barrier 1 3", "000011"),
        ("A.Op|eq|*|barrier 1,2 3|barrier 1,2 4", "000011"),
        ("A.Op|eq|*|prebuilt 6|prebuilt 7", "000011"),
        ("A.Op|tag|*|fetch 1,2", "0 fetchDifference #[1, 2]"),
        ("A.Op|tag|*|batchu pts/x.3,qts/e.2 7,8", "1 batchUpdates #[SyncCore.UpdateGroup.withPts #[{ span := none, kind := SyncCore.UpdateKind.other, content := 3 }] 1, SyncCore.UpdateGroup.withQts #[{ span := none, kind := SyncCore.UpdateKind.edit { key := { peer := SyncCore.PeerId.chat { id := 8 }, id := 2 }, date := 3, editDate := some 4, content := 2 }, content := 2 }] 2] #[7, 8]"),
        ("A.Op|tag|*|gap", "2 gapWait"),
        ("A.Op|tag|*|process seq/5/1/9/w.4.1,date/6/d.3.1.2 4", "3 processBatch #[SyncCore.UpdateGroup.withSeq #[{ span := some { last := 4, count := 1 }, kind := SyncCore.UpdateKind.webPage, content := 4 }] { last := 5, count := 1 } 9 3, SyncCore.UpdateGroup.withDate #[{ span := some { last := 3, count := 1 }, kind := SyncCore.UpdateKind.delete #[2], content := 3 }] 6 4] #[4]"),
        ("A.Op|tag|*|dispatch 9,8", "4 dispatchEvents #[9, 8]"),
        ("A.Op|tag|*|custom 4", "5 custom 4"),
        ("A.Op|tag|*|barrier 1,2 3", "6 stateBarrier [1, 2] #[3]"),
        ("A.Op|tag|*|prebuilt 6", "7 replayPrebuilt 6"),
    ]),
    ("step3_account_commit_continuations", &[
        ("A.AfterCommit|zero|*", "SyncCore.Account.AfterCommit.batch (SyncCore.Account.FollowUp.apply) none"),
        ("A.AfterCommit|repr|*|batch/apply/1.2.3.4|0", "SyncCore.Account.AfterCommit.batch (SyncCore.Account.FollowUp.apply) (some { pts := 1, qts := 2, date := 3, seq := 4 })"),
        ("A.AfterCommit|repr|*|batch/apply/1.2.3.4|1024", "(SyncCore.Account.AfterCommit.batch (SyncCore.Account.FollowUp.apply) (some { pts := 1, qts := 2, date := 3, seq := 4 }))"),
        ("A.AfterCommit|repr|*|diff/1/5,6/1.2.3.4|0", "SyncCore.Account.AfterCommit.difference true #[5, 6] { pts := 1, qts := 2, date := 3, seq := 4 }"),
        ("A.AfterCommit|repr|*|diff/1/5,6/1.2.3.4|1024", "(SyncCore.Account.AfterCommit.difference true #[5, 6] { pts := 1, qts := 2, date := 3, seq := 4 })"),
        ("A.AfterCommit|repr|*|pre|0", "SyncCore.Account.AfterCommit.prebuilt"),
        ("A.AfterCommit|repr|*|pre|1024", "(SyncCore.Account.AfterCommit.prebuilt)"),
        ("A.AfterCommit|repr|*|batch/await/-|0", "SyncCore.Account.AfterCommit.batch (SyncCore.Account.FollowUp.awaitGap) none"),
        ("A.AfterCommit|repr|*|batch/await/-|1024", "(SyncCore.Account.AfterCommit.batch (SyncCore.Account.FollowUp.awaitGap) none)"),
        ("A.AfterCommit|repr|*|batch/poll/9.9.9.9|0", "SyncCore.Account.AfterCommit.batch (SyncCore.Account.FollowUp.poll) (some { pts := 9, qts := 9, date := 9, seq := 9 })"),
        ("A.AfterCommit|repr|*|batch/poll/9.9.9.9|1024", "(SyncCore.Account.AfterCommit.batch (SyncCore.Account.FollowUp.poll) (some { pts := 9, qts := 9, date := 9, seq := 9 }))"),
        ("A.AfterCommit|eq|*|batch/apply/1.2.3.4|batch/apply/1.2.3.4", "111111"),
        ("A.AfterCommit|eq|*|diff/1/5,6/1.2.3.4|diff/1/5,6/1.2.3.4", "111111"),
        ("A.AfterCommit|eq|*|pre|pre", "111111"),
        ("A.AfterCommit|eq|*|batch/await/-|batch/await/-", "111111"),
        ("A.AfterCommit|eq|*|batch/poll/9.9.9.9|batch/poll/9.9.9.9", "111111"),
        ("A.AfterCommit|eq|*|batch/apply/1.2.3.4|diff/1/5,6/1.2.3.4", "000011"),
        ("A.AfterCommit|eq|*|diff/1/5,6/1.2.3.4|pre", "000011"),
        ("A.AfterCommit|eq|*|pre|batch/await/-", "000011"),
        ("A.AfterCommit|eq|*|batch/await/-|batch/poll/9.9.9.9", "000011"),
        ("A.AfterCommit|eq|*|batch/poll/9.9.9.9|batch/apply/1.2.3.4", "000011"),
        ("A.AfterCommit|eq|*|batch/apply/1.2.3.4|batch/await/1.2.3.4", "000011"),
        ("A.AfterCommit|eq|*|batch/apply/1.2.3.4|batch/apply/-", "000011"),
        ("A.AfterCommit|eq|*|batch/apply/1.2.3.4|batch/poll/1.2.3.4", "000011"),
        ("A.AfterCommit|eq|*|batch/apply/1.2.3.4|batch/apply/1.2.3.5", "000011"),
        ("A.AfterCommit|eq|*|diff/1/5,6/1.2.3.4|diff/0/5,6/1.2.3.4", "000011"),
        ("A.AfterCommit|eq|*|diff/1/5,6/1.2.3.4|diff/1/5/1.2.3.4", "000011"),
        ("A.AfterCommit|eq|*|diff/1/5,6/1.2.3.4|diff/1/5,6/2.2.3.4", "000011"),
        ("A.AfterCommit|tag|*|batch/apply/1.2.3.4", "0 batch SyncCore.Account.FollowUp.apply some { pts := 1, qts := 2, date := 3, seq := 4 }"),
        ("A.AfterCommit|tag|*|diff/1/5,6/1.2.3.4", "1 difference true #[5, 6] { pts := 1, qts := 2, date := 3, seq := 4 }"),
        ("A.AfterCommit|tag|*|pre", "2 prebuilt"),
        ("A.AfterCommit|tag|*|batch/await/-", "0 batch SyncCore.Account.FollowUp.awaitGap none"),
        ("A.AfterCommit|tag|*|batch/poll/9.9.9.9", "0 batch SyncCore.Account.FollowUp.poll some { pts := 9, qts := 9, date := 9, seq := 9 }"),
    ]),
    ("step3_account_running_states", &[
        ("A.Running|zero|*", "SyncCore.Account.Running.readInputs { n := 0 }"),
        ("A.Running|repr|*|read 1|0", "SyncCore.Account.Running.readInputs { n := 1 }"),
        ("A.Running|repr|*|read 1|1024", "(SyncCore.Account.Running.readInputs { n := 1 })"),
        ("A.Running|repr|*|timer 1|0", "SyncCore.Account.Running.timer { n := 1 }"),
        ("A.Running|repr|*|timer 1|1024", "(SyncCore.Account.Running.timer { n := 1 })"),
        ("A.Running|repr|*|request 1 fp:70:37 2|0", "SyncCore.Account.Running.request { n := 1 } (SyncCore.Account.Request.firstPage 70 37) 2"),
        ("A.Running|repr|*|request 1 fp:70:37 2|1024", "(SyncCore.Account.Running.request { n := 1 } (SyncCore.Account.Request.firstPage 70 37) 2)"),
        ("A.Running|repr|*|retry 1 gd:1.2.3.4:100 2|0", "SyncCore.Account.Running.retry { n := 1 } (SyncCore.Account.Request.getDifference { pts := 1, qts := 2, date := 3, seq := 4 } (some 100)) 2"),
        ("A.Running|repr|*|retry 1 gd:1.2.3.4:100 2|1024", "(SyncCore.Account.Running.retry { n := 1 } (SyncCore.Account.Request.getDifference { pts := 1, qts := 2, date := 3, seq := 4 } (some 100)) 2)"),
        ("A.Running|repr|*|commit 1 pre|0", "SyncCore.Account.Running.commit { n := 1 } (SyncCore.Account.AfterCommit.prebuilt)"),
        ("A.Running|repr|*|commit 1 pre|1024", "(SyncCore.Account.Running.commit { n := 1 } (SyncCore.Account.AfterCommit.prebuilt))"),
        ("A.Running|repr|*|resetWait 1 5|0", "SyncCore.Account.Running.resetWait { n := 1 } 5"),
        ("A.Running|repr|*|resetWait 1 5|1024", "(SyncCore.Account.Running.resetWait { n := 1 } 5)"),
        ("A.Running|repr|*|reset 1 5|0", "SyncCore.Account.Running.reset { n := 1 } 5"),
        ("A.Running|repr|*|reset 1 5|1024", "(SyncCore.Account.Running.reset { n := 1 } 5)"),
        ("A.Running|repr|*|first 1 0 1.2.3.4 2|0", "SyncCore.Account.Running.firstLaunchCommit { n := 1 } { n := 0 } { pts := 1, qts := 2, date := 3, seq := 4 } 2"),
        ("A.Running|repr|*|first 1 0 1.2.3.4 2|1024", "(SyncCore.Account.Running.firstLaunchCommit { n := 1 } { n := 0 } { pts := 1, qts := 2, date := 3, seq := 4 } 2)"),
        ("A.Running|repr|*|endChain 1 5,6|0", "SyncCore.Account.Running.endChain { n := 1 } #[5, 6]"),
        ("A.Running|repr|*|endChain 1 5,6|1024", "(SyncCore.Account.Running.endChain { n := 1 } #[5, 6])"),
        ("A.Running|repr|*|dispatch 1|0", "SyncCore.Account.Running.dispatch { n := 1 }"),
        ("A.Running|repr|*|dispatch 1|1024", "(SyncCore.Account.Running.dispatch { n := 1 })"),
        ("A.Running|repr|*|custom 1|0", "SyncCore.Account.Running.custom { n := 1 }"),
        ("A.Running|repr|*|custom 1|1024", "(SyncCore.Account.Running.custom { n := 1 })"),
        ("A.Running|repr|*|probe 1|0", "SyncCore.Account.Running.probe { n := 1 }"),
        ("A.Running|repr|*|probe 1|1024", "(SyncCore.Account.Running.probe { n := 1 })"),
        ("A.Running|eq|*|read 1|read 1", "111111"),
        ("A.Running|eq|*|timer 1|timer 1", "111111"),
        ("A.Running|eq|*|request 1 fp:70:37 2|request 1 fp:70:37 2", "111111"),
        ("A.Running|eq|*|retry 1 gd:1.2.3.4:100 2|retry 1 gd:1.2.3.4:100 2", "111111"),
        ("A.Running|eq|*|commit 1 pre|commit 1 pre", "111111"),
        ("A.Running|eq|*|resetWait 1 5|resetWait 1 5", "111111"),
        ("A.Running|eq|*|reset 1 5|reset 1 5", "111111"),
        ("A.Running|eq|*|first 1 0 1.2.3.4 2|first 1 0 1.2.3.4 2", "111111"),
        ("A.Running|eq|*|endChain 1 5,6|endChain 1 5,6", "111111"),
        ("A.Running|eq|*|dispatch 1|dispatch 1", "111111"),
        ("A.Running|eq|*|custom 1|custom 1", "111111"),
        ("A.Running|eq|*|probe 1|probe 1", "111111"),
        ("A.Running|eq|*|read 1|timer 1", "000011"),
        ("A.Running|eq|*|timer 1|request 1 fp:70:37 2", "000011"),
        ("A.Running|eq|*|request 1 fp:70:37 2|retry 1 gd:1.2.3.4:100 2", "000011"),
        ("A.Running|eq|*|retry 1 gd:1.2.3.4:100 2|commit 1 pre", "000011"),
        ("A.Running|eq|*|commit 1 pre|resetWait 1 5", "000011"),
        ("A.Running|eq|*|resetWait 1 5|reset 1 5", "000011"),
        ("A.Running|eq|*|reset 1 5|first 1 0 1.2.3.4 2", "000011"),
        ("A.Running|eq|*|first 1 0 1.2.3.4 2|endChain 1 5,6", "000011"),
        ("A.Running|eq|*|endChain 1 5,6|dispatch 1", "000011"),
        ("A.Running|eq|*|dispatch 1|custom 1", "000011"),
        ("A.Running|eq|*|custom 1|probe 1", "000011"),
        ("A.Running|eq|*|probe 1|read 1", "000011"),
        ("A.Running|eq|*|read 1|read 2", "000011"),
        ("A.Running|eq|*|timer 1|timer 2", "000011"),
        ("A.Running|eq|*|request 1 fp:70:37 2|request 3 fp:70:37 2", "000011"),
        ("A.Running|eq|*|request 1 fp:70:37 2|request 1 fp:70:38 2", "000011"),
        ("A.Running|eq|*|request 1 fp:70:37 2|request 1 fp:71:37 2", "000011"),
        ("A.Running|eq|*|request 1 fp:70:37 2|request 1 gd:1.2.3.4:- 2", "000011"),
        ("A.Running|eq|*|request 1 fp:70:37 2|request 1 fp:70:37 3", "000011"),
        ("A.Running|eq|*|retry 1 gd:1.2.3.4:100 2|retry 3 gd:1.2.3.4:100 2", "000011"),
        ("A.Running|eq|*|retry 1 gd:1.2.3.4:100 2|retry 1 gd:1.2.3.4:- 2", "000011"),
        ("A.Running|eq|*|retry 1 gd:1.2.3.4:100 2|retry 1 gd:1.2.3.5:100 2", "000011"),
        ("A.Running|eq|*|retry 1 gd:1.2.3.4:100 2|retry 1 gd:1.2.3.4:100 3", "000011"),
        ("A.Running|eq|*|commit 1 pre|commit 2 pre", "000011"),
        ("A.Running|eq|*|commit 1 pre|commit 1 batch/apply/-", "000011"),
        ("A.Running|eq|*|resetWait 1 5|resetWait 2 5", "000011"),
        ("A.Running|eq|*|resetWait 1 5|resetWait 1 6", "000011"),
        ("A.Running|eq|*|reset 1 5|reset 2 5", "000011"),
        ("A.Running|eq|*|reset 1 5|reset 1 6", "000011"),
        ("A.Running|eq|*|first 1 0 1.2.3.4 2|first 3 0 1.2.3.4 2", "000011"),
        ("A.Running|eq|*|first 1 0 1.2.3.4 2|first 1 4 1.2.3.4 2", "000011"),
        ("A.Running|eq|*|first 1 0 1.2.3.4 2|first 1 0 1.2.3.5 2", "000011"),
        ("A.Running|eq|*|first 1 0 1.2.3.4 2|first 1 0 1.2.3.4 3", "000011"),
        ("A.Running|eq|*|endChain 1 5,6|endChain 2 5,6", "000011"),
        ("A.Running|eq|*|endChain 1 5,6|endChain 1 5", "000011"),
        ("A.Running|eq|*|dispatch 1|dispatch 2", "000011"),
        ("A.Running|eq|*|custom 1|custom 2", "000011"),
        ("A.Running|eq|*|probe 1|probe 2", "000011"),
        ("A.Running|tag|*|read 1", "0 readInputs { n := 1 }"),
        ("A.Running|tag|*|timer 1", "1 timer { n := 1 }"),
        ("A.Running|tag|*|request 1 fp:70:37 2", "2 request { n := 1 } SyncCore.Account.Request.firstPage 70 37 2"),
        ("A.Running|tag|*|retry 1 gd:1.2.3.4:100 2", "3 retry { n := 1 } SyncCore.Account.Request.getDifference { pts := 1, qts := 2, date := 3, seq := 4 } (some 100) 2"),
        ("A.Running|tag|*|commit 1 pre", "4 commit { n := 1 } SyncCore.Account.AfterCommit.prebuilt"),
        ("A.Running|tag|*|resetWait 1 5", "5 resetWait { n := 1 } 5"),
        ("A.Running|tag|*|reset 1 5", "6 reset { n := 1 } 5"),
        ("A.Running|tag|*|first 1 0 1.2.3.4 2", "7 firstLaunchCommit { n := 1 } { n := 0 } { pts := 1, qts := 2, date := 3, seq := 4 } 2"),
        ("A.Running|tag|*|endChain 1 5,6", "8 endChain { n := 1 } #[5, 6]"),
        ("A.Running|tag|*|dispatch 1", "9 dispatch { n := 1 }"),
        ("A.Running|tag|*|custom 1", "10 custom { n := 1 }"),
        ("A.Running|tag|*|probe 1", "11 probe { n := 1 }"),
    ]),
    ("step3_account_channel_reset_waits", &[
        ("A.ChannelResets|zero|*", "SyncCore.Account.ChannelResets.none"),
        ("A.ChannelResets|repr|*|none|0", "SyncCore.Account.ChannelResets.none"),
        ("A.ChannelResets|repr|*|none|1024", "(SyncCore.Account.ChannelResets.none)"),
        ("A.ChannelResets|repr|*|awaiting|0", "SyncCore.Account.ChannelResets.awaiting"),
        ("A.ChannelResets|repr|*|awaiting|1024", "(SyncCore.Account.ChannelResets.awaiting)"),
        ("A.ChannelResets|repr|*|early 4|0", "SyncCore.Account.ChannelResets.endedEarly (some 4)"),
        ("A.ChannelResets|repr|*|early 4|1024", "(SyncCore.Account.ChannelResets.endedEarly (some 4))"),
        ("A.ChannelResets|repr|*|early -|0", "SyncCore.Account.ChannelResets.endedEarly none"),
        ("A.ChannelResets|repr|*|early -|1024", "(SyncCore.Account.ChannelResets.endedEarly none)"),
        ("A.ChannelResets|eq|*|none|none", "111111"),
        ("A.ChannelResets|eq|*|awaiting|awaiting", "111111"),
        ("A.ChannelResets|eq|*|early 4|early 4", "111111"),
        ("A.ChannelResets|eq|*|early -|early -", "111111"),
        ("A.ChannelResets|eq|*|none|awaiting", "000011"),
        ("A.ChannelResets|eq|*|awaiting|early 4", "000011"),
        ("A.ChannelResets|eq|*|early 4|none", "000011"),
        ("A.ChannelResets|eq|*|early 4|early -", "000011"),
        ("A.ChannelResets|eq|*|early 4|early 5", "000011"),
        ("A.ChannelResets|tag|*|none", "0 none"),
        ("A.ChannelResets|tag|*|awaiting", "1 awaiting"),
        ("A.ChannelResets|tag|*|early 4", "2 endedEarly some 4"),
        ("A.ChannelResets|tag|*|early -", "2 endedEarly none"),
    ]),
    ("step3_account_queue_entries", &[
        ("A.Entry|zero|*", "{ op := SyncCore.Account.Op.fetchDifference #[], running := none }"),
        ("A.Entry|repr|*|fetch 1~read 0|0", "{ op := SyncCore.Account.Op.fetchDifference #[1], running := some (SyncCore.Account.Running.readInputs { n := 0 }) }"),
        ("A.Entry|repr|*|fetch 1~read 0|1024", "{ op := SyncCore.Account.Op.fetchDifference #[1], running := some (SyncCore.Account.Running.readInputs { n := 0 }) }"),
        ("A.Entry|repr|*|gap~-|0", "{ op := SyncCore.Account.Op.gapWait, running := none }"),
        ("A.Entry|repr|*|gap~-|1024", "{ op := SyncCore.Account.Op.gapWait, running := none }"),
        ("A.Entry|repr|*|custom 2~custom 3|0", "{ op := SyncCore.Account.Op.custom 2, running := some (SyncCore.Account.Running.custom { n := 3 }) }"),
        ("A.Entry|repr|*|custom 2~custom 3|1024", "{ op := SyncCore.Account.Op.custom 2, running := some (SyncCore.Account.Running.custom { n := 3 }) }"),
        ("A.Entry|eq|*|fetch 1~read 0|fetch 1~read 0", "111111"),
        ("A.Entry|eq|*|gap~-|gap~-", "111111"),
        ("A.Entry|eq|*|custom 2~custom 3|custom 2~custom 3", "111111"),
        ("A.Entry|eq|*|fetch 1~read 0|gap~-", "000011"),
        ("A.Entry|eq|*|gap~-|custom 2~custom 3", "000011"),
        ("A.Entry|eq|*|custom 2~custom 3|fetch 1~read 0", "000011"),
        ("A.Entry|eq|*|gap~-|gap~timer 1", "000011"),
        ("A.Entry|eq|*|gap~timer 1|gap~timer 2", "000011"),
        ("A.Entry|eq|*|gap~timer 1|custom 1~timer 1", "000011"),
    ]),
    ("step3_account_machine_states", &[
        ("A.State|zero|*", "{ policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, stored := none, queue := [], status := SyncCore.SyncStatus.catchingUp, nextToken := 0, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }"),
        ("A.State|repr|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2|0", "{ policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, stored := some { pts := 1, qts := 2, date := 3, seq := 4 }, queue := [{ op := SyncCore.Account.Op.gapWait, running := some (SyncCore.Account.Running.timer { n := 3 }) }, { op := SyncCore.Account.Op.custom 4, running := none }], status := SyncCore.SyncStatus.catchingUp, nextToken := 5, resets := 1, channelResets := SyncCore.Account.ChannelResets.endedEarly (some 2) }"),
        ("A.State|repr|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2|1024", "{ policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, stored := some { pts := 1, qts := 2, date := 3, seq := 4 }, queue := [{ op := SyncCore.Account.Op.gapWait, running := some (SyncCore.Account.Running.timer { n := 3 }) }, { op := SyncCore.Account.Op.custom 4, running := none }], status := SyncCore.SyncStatus.catchingUp, nextToken := 5, resets := 1, channelResets := SyncCore.Account.ChannelResets.endedEarly (some 2) }"),
        ("A.State|repr|*|2000.ext;-;-;idle;0;0;none|0", "{ policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.notificationExtension }, stored := none, queue := [], status := SyncCore.SyncStatus.idle, nextToken := 0, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }"),
        ("A.State|repr|*|2000.ext;-;-;idle;0;0;none|1024", "{ policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.notificationExtension }, stored := none, queue := [], status := SyncCore.SyncStatus.idle, nextToken := 0, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }"),
        ("A.State|repr|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-&dispatch 1~dispatch 2;catching;5;1;early 2|0", "{ policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, stored := some { pts := 1, qts := 2, date := 3, seq := 4 }, queue := [{ op := SyncCore.Account.Op.gapWait, running := some (SyncCore.Account.Running.timer { n := 3 }) }, { op := SyncCore.Account.Op.custom 4, running := none }, { op := SyncCore.Account.Op.dispatchEvents #[1], running := some (SyncCore.Account.Running.dispatch { n := 2 }) }], status := SyncCore.SyncStatus.catchingUp, nextToken := 5, resets := 1, channelResets := SyncCore.Account.ChannelResets.endedEarly (some 2) }"),
        ("A.State|repr|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-&dispatch 1~dispatch 2;catching;5;1;early 2|1024", "{ policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, stored := some { pts := 1, qts := 2, date := 3, seq := 4 }, queue := [{ op := SyncCore.Account.Op.gapWait, running := some (SyncCore.Account.Running.timer { n := 3 }) }, { op := SyncCore.Account.Op.custom 4, running := none }, { op := SyncCore.Account.Op.dispatchEvents #[1], running := some (SyncCore.Account.Running.dispatch { n := 2 }) }], status := SyncCore.SyncStatus.catchingUp, nextToken := 5, resets := 1, channelResets := SyncCore.Account.ChannelResets.endedEarly (some 2) }"),
        ("A.State|eq|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2", "111111"),
        ("A.State|eq|*|2000.ext;-;-;idle;0;0;none|2000.ext;-;-;idle;0;0;none", "111111"),
        ("A.State|eq|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-&dispatch 1~dispatch 2;catching;5;1;early 2|2000.main;1.2.3.4;gap~timer 3&custom 4~-&dispatch 1~dispatch 2;catching;5;1;early 2", "111111"),
        ("A.State|eq|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2|2001.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2", "000011"),
        ("A.State|eq|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2|2000.ext;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2", "000011"),
        ("A.State|eq|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2|2000.main;-;gap~timer 3&custom 4~-;catching;5;1;early 2", "000011"),
        ("A.State|eq|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2|2000.main;1.2.3.5;gap~timer 3&custom 4~-;catching;5;1;early 2", "000011"),
        ("A.State|eq|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2|2000.main;1.2.3.4;gap~timer 3;catching;5;1;early 2", "000011"),
        ("A.State|eq|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2|2000.main;1.2.3.4;gap~timer 3&custom 5~-;catching;5;1;early 2", "000011"),
        ("A.State|eq|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2|2000.main;1.2.3.4;-;catching;5;1;early 2", "000011"),
        ("A.State|eq|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2|2000.main;1.2.3.4;gap~timer 3&custom 4~-;idle;5;1;early 2", "000011"),
        ("A.State|eq|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;6;1;early 2", "000011"),
        ("A.State|eq|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;2;early 2", "000011"),
        ("A.State|eq|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;awaiting", "000011"),
        ("A.State|eq|*|2000.ext;-;-;idle;0;0;none|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2", "000011"),
        ("A.State|eq|*|2000.main;1.2.3.4;gap~timer 3&custom 4~-&dispatch 1~dispatch 2;catching;5;1;early 2|2000.main;1.2.3.4;gap~timer 3&custom 4~-;catching;5;1;early 2", "000011"),
    ]),
    ("step3_account_step_results", &[
        ("A.Stepped|zero|*", "{ state := { policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, stored := none, queue := [], status := SyncCore.SyncStatus.catchingUp, nextToken := 0, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }, effects := #[] }"),
        ("A.Stepped|repr|*|2000.main;-;-;catching;0;0;none#launched|0", "{ state := { policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, stored := none, queue := [{ op := SyncCore.Account.Op.fetchDifference #[], running := some (SyncCore.Account.Running.readInputs { n := 0 }) }], status := SyncCore.SyncStatus.catchingUp, nextToken := 1, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }, effects := #[SyncCore.Account.Effect.readPollInputs { n := 0 }] }"),
        ("A.Stepped|repr|*|2000.main;-;-;catching;0;0;none#launched|1024", "{ state := { policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, stored := none, queue := [{ op := SyncCore.Account.Op.fetchDifference #[], running := some (SyncCore.Account.Running.readInputs { n := 0 }) }], status := SyncCore.SyncStatus.catchingUp, nextToken := 1, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }, effects := #[SyncCore.Account.Effect.readPollInputs { n := 0 }] }"),
        ("A.Stepped|repr|*|2000.main;1.2.3.4;-;idle;3;0;none#push:pts/m.5.1.9:1|0", "{ state := { policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, stored := some { pts := 1, qts := 2, date := 3, seq := 4 }, queue := [{ op := SyncCore.Account.Op.batchUpdates #[SyncCore.UpdateGroup.withPts #[{ span := some { last := 5, count := 1 }, kind := SyncCore.UpdateKind.newMessage { key := { peer := SyncCore.PeerId.user { id := 7 }, id := 9 }, date := 5, editDate := none, content := 9 }, content := 5 }] 1] #[1], running := some (SyncCore.Account.Running.timer { n := 3 }) }], status := SyncCore.SyncStatus.idle, nextToken := 4, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }, effects := #[SyncCore.Account.Effect.startTimer { n := 3 } 0] }"),
        ("A.Stepped|repr|*|2000.main;1.2.3.4;-;idle;3;0;none#push:pts/m.5.1.9:1|1024", "{ state := { policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, stored := some { pts := 1, qts := 2, date := 3, seq := 4 }, queue := [{ op := SyncCore.Account.Op.batchUpdates #[SyncCore.UpdateGroup.withPts #[{ span := some { last := 5, count := 1 }, kind := SyncCore.UpdateKind.newMessage { key := { peer := SyncCore.PeerId.user { id := 7 }, id := 9 }, date := 5, editDate := none, content := 9 }, content := 5 }] 1] #[1], running := some (SyncCore.Account.Running.timer { n := 3 }) }], status := SyncCore.SyncStatus.idle, nextToken := 4, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }, effects := #[SyncCore.Account.Effect.startTimer { n := 3 } 0] }"),
        ("A.Stepped|repr|*|2000.main;1.2.3.4;-;idle;3;0;none#custom:4|0", "{ state := { policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, stored := some { pts := 1, qts := 2, date := 3, seq := 4 }, queue := [{ op := SyncCore.Account.Op.custom 4, running := some (SyncCore.Account.Running.custom { n := 3 }) }], status := SyncCore.SyncStatus.idle, nextToken := 4, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }, effects := #[SyncCore.Account.Effect.runCustom { n := 3 } 4] }"),
        ("A.Stepped|repr|*|2000.main;1.2.3.4;-;idle;3;0;none#custom:4|1024", "{ state := { policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, stored := some { pts := 1, qts := 2, date := 3, seq := 4 }, queue := [{ op := SyncCore.Account.Op.custom 4, running := some (SyncCore.Account.Running.custom { n := 3 }) }], status := SyncCore.SyncStatus.idle, nextToken := 4, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }, effects := #[SyncCore.Account.Effect.runCustom { n := 3 } 4] }"),
        ("A.Stepped|repr|*|2000.main;1.2.3.4;-;idle;3;0;none#barrier:1|0", "{ state := { policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, stored := some { pts := 1, qts := 2, date := 3, seq := 4 }, queue := [{ op := SyncCore.Account.Op.stateBarrier [1] #[], running := some (SyncCore.Account.Running.probe { n := 3 }) }], status := SyncCore.SyncStatus.idle, nextToken := 4, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }, effects := #[SyncCore.Account.Effect.probe { n := 3 }] }"),
        ("A.Stepped|repr|*|2000.main;1.2.3.4;-;idle;3;0;none#barrier:1|1024", "{ state := { policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, stored := some { pts := 1, qts := 2, date := 3, seq := 4 }, queue := [{ op := SyncCore.Account.Op.stateBarrier [1] #[], running := some (SyncCore.Account.Running.probe { n := 3 }) }], status := SyncCore.SyncStatus.idle, nextToken := 4, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }, effects := #[SyncCore.Account.Effect.probe { n := 3 }] }"),
        ("A.Stepped|repr|*|2000.main;-;-;catching;0;0;none#custom:4|0", "{ state := { policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, stored := none, queue := [{ op := SyncCore.Account.Op.custom 4, running := some (SyncCore.Account.Running.custom { n := 0 }) }], status := SyncCore.SyncStatus.catchingUp, nextToken := 1, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }, effects := #[SyncCore.Account.Effect.runCustom { n := 0 } 4] }"),
        ("A.Stepped|repr|*|2000.main;-;-;catching;0;0;none#custom:4|1024", "{ state := { policy := { gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }, stored := none, queue := [{ op := SyncCore.Account.Op.custom 4, running := some (SyncCore.Account.Running.custom { n := 0 }) }], status := SyncCore.SyncStatus.catchingUp, nextToken := 1, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }, effects := #[SyncCore.Account.Effect.runCustom { n := 0 } 4] }"),
        ("A.Stepped|eq|*|2000.main;-;-;catching;0;0;none#launched|2000.main;-;-;catching;0;0;none#launched", "111111"),
        ("A.Stepped|eq|*|2000.main;1.2.3.4;-;idle;3;0;none#push:pts/m.5.1.9:1|2000.main;1.2.3.4;-;idle;3;0;none#push:pts/m.5.1.9:1", "111111"),
        ("A.Stepped|eq|*|2000.main;1.2.3.4;-;idle;3;0;none#custom:4|2000.main;1.2.3.4;-;idle;3;0;none#custom:4", "111111"),
        ("A.Stepped|eq|*|2000.main;1.2.3.4;-;idle;3;0;none#barrier:1|2000.main;1.2.3.4;-;idle;3;0;none#barrier:1", "111111"),
        ("A.Stepped|eq|*|2000.main;-;-;catching;0;0;none#custom:4|2000.main;-;-;catching;0;0;none#custom:4", "111111"),
        ("A.Stepped|eq|*|2000.main;-;-;catching;0;0;none#launched|2000.main;1.2.3.4;-;idle;3;0;none#push:pts/m.5.1.9:1", "000011"),
        ("A.Stepped|eq|*|2000.main;1.2.3.4;-;idle;3;0;none#push:pts/m.5.1.9:1|2000.main;1.2.3.4;-;idle;3;0;none#custom:4", "000011"),
        ("A.Stepped|eq|*|2000.main;1.2.3.4;-;idle;3;0;none#custom:4|2000.main;1.2.3.4;-;idle;3;0;none#barrier:1", "000011"),
        ("A.Stepped|eq|*|2000.main;1.2.3.4;-;idle;3;0;none#barrier:1|2000.main;-;-;catching;0;0;none#custom:4", "000011"),
        ("A.Stepped|eq|*|2000.main;-;-;catching;0;0;none#custom:4|2000.main;-;-;catching;0;0;none#launched", "000011"),
        ("A.Stepped|eq|*|2000.main;1.2.3.4;-;idle;3;0;none#custom:4|2000.main;1.2.3.4;-;idle;4;0;none#custom:4", "000011"),
        ("A.Stepped|eq|*|2000.main;1.2.3.4;-;idle;3;0;none#custom:4|2000.main;1.2.3.4;-;idle;3;0;none#custom:5", "000011"),
    ]),
    ("step3_channel_commit_continuations", &[
        ("C.After|zero|*", "SyncCore.Channels.After.push false"),
        ("C.After|repr|*|push 1|0", "SyncCore.Channels.After.push true"),
        ("C.After|repr|*|push 1|1024", "(SyncCore.Channels.After.push true)"),
        ("C.After|repr|*|diff 1|0", "SyncCore.Channels.After.difference true"),
        ("C.After|repr|*|diff 1|1024", "(SyncCore.Channels.After.difference true)"),
        ("C.After|repr|*|tooLong|0", "SyncCore.Channels.After.tooLong"),
        ("C.After|repr|*|tooLong|1024", "(SyncCore.Channels.After.tooLong)"),
        ("C.After|repr|*|reset|0", "SyncCore.Channels.After.reset"),
        ("C.After|repr|*|reset|1024", "(SyncCore.Channels.After.reset)"),
        ("C.After|repr|*|push 0|0", "SyncCore.Channels.After.push false"),
        ("C.After|repr|*|push 0|1024", "(SyncCore.Channels.After.push false)"),
        ("C.After|repr|*|diff 0|0", "SyncCore.Channels.After.difference false"),
        ("C.After|repr|*|diff 0|1024", "(SyncCore.Channels.After.difference false)"),
        ("C.After|eq|*|push 1|push 1", "111"),
        ("C.After|eq|*|diff 1|diff 1", "111"),
        ("C.After|eq|*|tooLong|tooLong", "111"),
        ("C.After|eq|*|reset|reset", "111"),
        ("C.After|eq|*|push 0|push 0", "111"),
        ("C.After|eq|*|diff 0|diff 0", "111"),
        ("C.After|eq|*|push 1|diff 1", "001"),
        ("C.After|eq|*|diff 1|tooLong", "001"),
        ("C.After|eq|*|tooLong|reset", "001"),
        ("C.After|eq|*|reset|push 1", "001"),
        ("C.After|eq|*|push 1|push 0", "001"),
        ("C.After|eq|*|diff 1|diff 0", "001"),
        ("C.After|eq|*|push 0|diff 0", "001"),
        ("C.After|eq|*|diff 0|push 0", "001"),
        ("C.After|tag|*|push 1", "0 push true"),
        ("C.After|tag|*|diff 1", "1 difference true"),
        ("C.After|tag|*|tooLong", "2 tooLong"),
        ("C.After|tag|*|reset", "3 reset"),
        ("C.After|tag|*|push 0", "0 push false"),
        ("C.After|tag|*|diff 0", "1 difference false"),
    ]),
    ("step3_channel_running_states", &[
        ("C.Running|zero|*", "SyncCore.Channels.Running.read { n := 0 } false"),
        ("C.Running|repr|*|read 1 0|0", "SyncCore.Channels.Running.read { n := 1 } false"),
        ("C.Running|repr|*|read 1 0|1024", "(SyncCore.Channels.Running.read { n := 1 } false)"),
        ("C.Running|repr|*|request 1 diff.3.10.100 10/- 0|0", "SyncCore.Channels.Running.request { n := 1 } (SyncCore.Channels.Request.difference { id := 3 } 10 100) (some { pts := 10, invalidated := none }) 0"),
        ("C.Running|repr|*|request 1 diff.3.10.100 10/- 0|1024", "(SyncCore.Channels.Running.request { n := 1 } (SyncCore.Channels.Request.difference { id := 3 } 10 100) (some { pts := 10, invalidated := none }) 0)"),
        ("C.Running|repr|*|retry 1 dialog.3 - 2|0", "SyncCore.Channels.Running.retry { n := 1 } (SyncCore.Channels.Request.dialog { id := 3 }) none 2"),
        ("C.Running|repr|*|retry 1 dialog.3 - 2|1024", "(SyncCore.Channels.Running.retry { n := 1 } (SyncCore.Channels.Request.dialog { id := 3 }) none 2)"),
        ("C.Running|repr|*|commit 1 10/4 push 1|0", "SyncCore.Channels.Running.commit { n := 1 } { pts := 10, invalidated := some 4 } (SyncCore.Channels.After.push true)"),
        ("C.Running|repr|*|commit 1 10/4 push 1|1024", "(SyncCore.Channels.Running.commit { n := 1 } { pts := 10, invalidated := some 4 } (SyncCore.Channels.After.push true))"),
        ("C.Running|repr|*|commit 1 9/- reset|0", "SyncCore.Channels.Running.commit { n := 1 } { pts := 9, invalidated := none } (SyncCore.Channels.After.reset)"),
        ("C.Running|repr|*|commit 1 9/- reset|1024", "(SyncCore.Channels.Running.commit { n := 1 } { pts := 9, invalidated := none } (SyncCore.Channels.After.reset))"),
        ("C.Running|repr|*|commit 1 9/- tooLong|0", "SyncCore.Channels.Running.commit { n := 1 } { pts := 9, invalidated := none } (SyncCore.Channels.After.tooLong)"),
        ("C.Running|repr|*|commit 1 9/- tooLong|1024", "(SyncCore.Channels.Running.commit { n := 1 } { pts := 9, invalidated := none } (SyncCore.Channels.After.tooLong))"),
        ("C.Running|repr|*|commit 1 9/- diff 0|0", "SyncCore.Channels.Running.commit { n := 1 } { pts := 9, invalidated := none } (SyncCore.Channels.After.difference false)"),
        ("C.Running|repr|*|commit 1 9/- diff 0|1024", "(SyncCore.Channels.Running.commit { n := 1 } { pts := 9, invalidated := none } (SyncCore.Channels.After.difference false))"),
        ("C.Running|eq|*|read 1 0|read 1 0", "111111"),
        ("C.Running|eq|*|request 1 diff.3.10.100 10/- 0|request 1 diff.3.10.100 10/- 0", "111111"),
        ("C.Running|eq|*|retry 1 dialog.3 - 2|retry 1 dialog.3 - 2", "111111"),
        ("C.Running|eq|*|commit 1 10/4 push 1|commit 1 10/4 push 1", "111111"),
        ("C.Running|eq|*|commit 1 9/- reset|commit 1 9/- reset", "111111"),
        ("C.Running|eq|*|commit 1 9/- tooLong|commit 1 9/- tooLong", "111111"),
        ("C.Running|eq|*|commit 1 9/- diff 0|commit 1 9/- diff 0", "111111"),
        ("C.Running|eq|*|read 1 0|request 1 diff.3.10.100 10/- 0", "000011"),
        ("C.Running|eq|*|request 1 diff.3.10.100 10/- 0|retry 1 dialog.3 - 2", "000011"),
        ("C.Running|eq|*|retry 1 dialog.3 - 2|commit 1 10/4 push 1", "000011"),
        ("C.Running|eq|*|commit 1 10/4 push 1|read 1 0", "000011"),
        ("C.Running|eq|*|read 1 0|read 2 0", "000011"),
        ("C.Running|eq|*|read 1 0|read 1 1", "000011"),
        ("C.Running|eq|*|request 1 diff.3.10.100 10/- 0|request 2 diff.3.10.100 10/- 0", "000011"),
        ("C.Running|eq|*|request 1 diff.3.10.100 10/- 0|request 1 diff.4.10.100 10/- 0", "000011"),
        ("C.Running|eq|*|request 1 diff.3.10.100 10/- 0|request 1 diff.3.11.100 10/- 0", "000011"),
        ("C.Running|eq|*|request 1 diff.3.10.100 10/- 0|request 1 diff.3.10.99 10/- 0", "000011"),
        ("C.Running|eq|*|request 1 diff.3.10.100 10/- 0|request 1 dialog.3 10/- 0", "000011"),
        ("C.Running|eq|*|request 1 diff.3.10.100 10/- 0|request 1 diff.3.10.100 - 0", "000011"),
        ("C.Running|eq|*|request 1 diff.3.10.100 10/- 0|request 1 diff.3.10.100 11/- 0", "000011"),
        ("C.Running|eq|*|request 1 diff.3.10.100 10/- 0|request 1 diff.3.10.100 10/4 0", "000011"),
        ("C.Running|eq|*|request 1 diff.3.10.100 10/- 0|request 1 diff.3.10.100 10/- 1", "000011"),
        ("C.Running|eq|*|retry 1 dialog.3 - 2|retry 2 dialog.3 - 2", "000011"),
        ("C.Running|eq|*|retry 1 dialog.3 - 2|retry 1 dialog.4 - 2", "000011"),
        ("C.Running|eq|*|retry 1 dialog.3 - 2|retry 1 dialog.3 10/- 2", "000011"),
        ("C.Running|eq|*|retry 1 dialog.3 - 2|retry 1 dialog.3 - 3", "000011"),
        ("C.Running|eq|*|commit 1 10/4 push 1|commit 2 10/4 push 1", "000011"),
        ("C.Running|eq|*|commit 1 10/4 push 1|commit 1 10/5 push 1", "000011"),
        ("C.Running|eq|*|commit 1 10/4 push 1|commit 1 10/- push 1", "000011"),
        ("C.Running|eq|*|commit 1 10/4 push 1|commit 1 10/4 push 0", "000011"),
        ("C.Running|eq|*|commit 1 9/- reset|commit 1 9/- tooLong", "000011"),
        ("C.Running|eq|*|commit 1 9/- tooLong|commit 1 9/- diff 0", "000011"),
        ("C.Running|eq|*|commit 1 9/- diff 0|commit 1 9/- reset", "000011"),
        ("C.Running|tag|*|read 1 0", "0 read { n := 1 } false"),
        ("C.Running|tag|*|request 1 diff.3.10.100 10/- 0", "1 request { n := 1 } SyncCore.Channels.Request.difference { id := 3 } 10 100 some { pts := 10, invalidated := none } 0"),
        ("C.Running|tag|*|retry 1 dialog.3 - 2", "2 retry { n := 1 } SyncCore.Channels.Request.dialog { id := 3 } none 2"),
        ("C.Running|tag|*|commit 1 10/4 push 1", "3 commit { n := 1 } { pts := 10, invalidated := some 4 } SyncCore.Channels.After.push true"),
        ("C.Running|tag|*|commit 1 9/- reset", "3 commit { n := 1 } { pts := 9, invalidated := none } SyncCore.Channels.After.reset"),
        ("C.Running|tag|*|commit 1 9/- tooLong", "3 commit { n := 1 } { pts := 9, invalidated := none } SyncCore.Channels.After.tooLong"),
        ("C.Running|tag|*|commit 1 9/- diff 0", "3 commit { n := 1 } { pts := 9, invalidated := none } SyncCore.Channels.After.difference false"),
    ]),
    ("step3_channel_slots", &[
        ("C.Channel|zero|*", "{ stored := none, running := none, held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := true, watchers := 0, viewWant := false, viewOnly := false, timeout := 30, viewTimer := none, excluded := false }"),
        ("C.Channel|repr|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|0", "{ stored := some { pts := 10, invalidated := none }, running := some (SyncCore.Channels.Running.read { n := 1 } false), held := #[{ span := none, kind := SyncCore.UpdateKind.other, content := 3 }, { span := some { last := 5, count := 1 }, kind := SyncCore.UpdateKind.newMessage { key := { peer := SyncCore.PeerId.user { id := 7 }, id := 9 }, date := 5, editDate := none, content := 9 }, content := 5 }], sources := #[4, 5], wantPoll := true, wantReset := false, reachable := true, watchers := 2, viewWant := false, viewOnly := true, timeout := 30, viewTimer := some { n := 7 }, excluded := false }"),
        ("C.Channel|repr|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|1024", "{ stored := some { pts := 10, invalidated := none }, running := some (SyncCore.Channels.Running.read { n := 1 } false), held := #[{ span := none, kind := SyncCore.UpdateKind.other, content := 3 }, { span := some { last := 5, count := 1 }, kind := SyncCore.UpdateKind.newMessage { key := { peer := SyncCore.PeerId.user { id := 7 }, id := 9 }, date := 5, editDate := none, content := 9 }, content := 5 }], sources := #[4, 5], wantPoll := true, wantReset := false, reachable := true, watchers := 2, viewWant := false, viewOnly := true, timeout := 30, viewTimer := some { n := 7 }, excluded := false }"),
        ("C.Channel|repr|*|-;-;-;-;0;0;0;0;0;0;0;-;1|0", "{ stored := none, running := none, held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := false, watchers := 0, viewWant := false, viewOnly := false, timeout := 0, viewTimer := none, excluded := true }"),
        ("C.Channel|repr|*|-;-;-;-;0;0;0;0;0;0;0;-;1|1024", "{ stored := none, running := none, held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := false, watchers := 0, viewWant := false, viewOnly := false, timeout := 0, viewTimer := none, excluded := true }"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0", "111111"),
        ("C.Channel|eq|*|-;-;-;-;0;0;0;0;0;0;0;-;1|-;-;-;-;0;0;0;0;0;0;0;-;1", "111111"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0", "000011"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|11/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0", "000011"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|10/-;-;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0", "000011"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|10/-;read 2 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0", "000011"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|10/-;read 1 0;x.3;4,5;1;0;1;2;0;1;30;7;0", "000011"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|10/-;read 1 0;-;4,5;1;0;1;2;0;1;30;7;0", "000011"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|10/-;read 1 0;x.3+m.5.1.9;4;1;0;1;2;0;1;30;7;0", "000011"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|10/-;read 1 0;x.3+m.5.1.9;4,6;1;0;1;2;0;1;30;7;0", "000011"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|10/-;read 1 0;x.3+m.5.1.9;4,5;0;0;1;2;0;1;30;7;0", "000011"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|10/-;read 1 0;x.3+m.5.1.9;4,5;1;1;1;2;0;1;30;7;0", "000011"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;0;2;0;1;30;7;0", "000011"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;3;0;1;30;7;0", "000011"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;1;1;30;7;0", "000011"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;0;30;7;0", "000011"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;31;7;0", "000011"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;-;0", "000011"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;8;0", "000011"),
        ("C.Channel|eq|*|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;1", "000011"),
        ("C.Channel|eq|*|-;-;-;-;0;0;0;0;0;0;0;-;1|10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0", "000011"),
    ]),
    ("step3_channel_machine_states", &[
        ("C.State|zero|*", "{ policy := { limit := 100, kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [], accountAsked := [], nextToken := 0 }"),
        ("C.State|repr|*|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@3,4@9|0", "{ policy := { limit := 100, kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [({ id := 3 }, { stored := some { pts := 10, invalidated := none }, running := some (SyncCore.Channels.Running.read { n := 1 } false), held := #[{ span := none, kind := SyncCore.UpdateKind.other, content := 3 }, { span := some { last := 5, count := 1 }, kind := SyncCore.UpdateKind.newMessage { key := { peer := SyncCore.PeerId.user { id := 7 }, id := 9 }, date := 5, editDate := none, content := 9 }, content := 5 }], sources := #[4, 5], wantPoll := true, wantReset := false, reachable := true, watchers := 2, viewWant := false, viewOnly := true, timeout := 30, viewTimer := some { n := 7 }, excluded := false }), ({ id := 4 }, { stored := none, running := none, held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := false, watchers := 0, viewWant := false, viewOnly := false, timeout := 0, viewTimer := none, excluded := true })], accountAsked := [{ id := 3 }, { id := 4 }], nextToken := 9 }"),
        ("C.State|repr|*|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@3,4@9|1024", "{ policy := { limit := 100, kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [({ id := 3 }, { stored := some { pts := 10, invalidated := none }, running := some (SyncCore.Channels.Running.read { n := 1 } false), held := #[{ span := none, kind := SyncCore.UpdateKind.other, content := 3 }, { span := some { last := 5, count := 1 }, kind := SyncCore.UpdateKind.newMessage { key := { peer := SyncCore.PeerId.user { id := 7 }, id := 9 }, date := 5, editDate := none, content := 9 }, content := 5 }], sources := #[4, 5], wantPoll := true, wantReset := false, reachable := true, watchers := 2, viewWant := false, viewOnly := true, timeout := 30, viewTimer := some { n := 7 }, excluded := false }), ({ id := 4 }, { stored := none, running := none, held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := false, watchers := 0, viewWant := false, viewOnly := false, timeout := 0, viewTimer := none, excluded := true })], accountAsked := [{ id := 3 }, { id := 4 }], nextToken := 9 }"),
        ("C.State|repr|*|100.ext@-@-@0|0", "{ policy := { limit := 100, kind := SyncCore.Channels.PolicyKind.notificationExtension }, channels := [], accountAsked := [], nextToken := 0 }"),
        ("C.State|repr|*|100.ext@-@-@0|1024", "{ policy := { limit := 100, kind := SyncCore.Channels.PolicyKind.notificationExtension }, channels := [], accountAsked := [], nextToken := 0 }"),
        ("C.State|eq|*|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@3,4@9|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@3,4@9", "111111"),
        ("C.State|eq|*|100.ext@-@-@0|100.ext@-@-@0", "111111"),
        ("C.State|eq|*|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@3,4@9|99.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@3,4@9", "000011"),
        ("C.State|eq|*|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@3,4@9|100.ext@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@3,4@9", "000011"),
        ("C.State|eq|*|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@3,4@9|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0@3,4@9", "000011"),
        ("C.State|eq|*|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@3,4@9|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&5=-;-;-;-;0;0;0;0;0;0;0;-;1@3,4@9", "000011"),
        ("C.State|eq|*|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@3,4@9|100.main@-@3,4@9", "000011"),
        ("C.State|eq|*|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@3,4@9|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@3@9", "000011"),
        ("C.State|eq|*|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@3,4@9|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@-@9", "000011"),
        ("C.State|eq|*|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@3,4@9|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@3,4@10", "000011"),
        ("C.State|eq|*|100.ext@-@-@0|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0&4=-;-;-;-;0;0;0;0;0;0;0;-;1@3,4@9", "000011"),
    ]),
    ("step3_channel_sequenced_records", &[
        ("C.Sequenced|zero|*", "{ pts := 0, afterHole := false, kept := #[] }"),
        ("C.Sequenced|repr|*|5;1;x.3+w.4.1|0", "{ pts := 5, afterHole := true, kept := #[{ span := none, kind := SyncCore.UpdateKind.other, content := 3 }, { span := some { last := 4, count := 1 }, kind := SyncCore.UpdateKind.webPage, content := 4 }] }"),
        ("C.Sequenced|repr|*|5;1;x.3+w.4.1|1024", "{ pts := 5, afterHole := true, kept := #[{ span := none, kind := SyncCore.UpdateKind.other, content := 3 }, { span := some { last := 4, count := 1 }, kind := SyncCore.UpdateKind.webPage, content := 4 }] }"),
        ("C.Sequenced|repr|*|0;0;-|0", "{ pts := 0, afterHole := false, kept := #[] }"),
        ("C.Sequenced|repr|*|0;0;-|1024", "{ pts := 0, afterHole := false, kept := #[] }"),
        ("C.Sequenced|repr|*|5;0;x.3|0", "{ pts := 5, afterHole := false, kept := #[{ span := none, kind := SyncCore.UpdateKind.other, content := 3 }] }"),
        ("C.Sequenced|repr|*|5;0;x.3|1024", "{ pts := 5, afterHole := false, kept := #[{ span := none, kind := SyncCore.UpdateKind.other, content := 3 }] }"),
        ("C.Sequenced|eq|*|5;1;x.3+w.4.1|5;1;x.3+w.4.1", "111111"),
        ("C.Sequenced|eq|*|0;0;-|0;0;-", "111111"),
        ("C.Sequenced|eq|*|5;0;x.3|5;0;x.3", "111111"),
        ("C.Sequenced|eq|*|5;1;x.3+w.4.1|0;0;-", "000011"),
        ("C.Sequenced|eq|*|0;0;-|5;0;x.3", "000011"),
        ("C.Sequenced|eq|*|5;0;x.3|5;1;x.3+w.4.1", "000011"),
        ("C.Sequenced|eq|*|5;1;x.3+w.4.1|6;1;x.3+w.4.1", "000011"),
        ("C.Sequenced|eq|*|5;1;x.3+w.4.1|5;0;x.3+w.4.1", "000011"),
        ("C.Sequenced|eq|*|5;1;x.3+w.4.1|5;1;x.3", "000011"),
    ]),
    ("step3_channel_step_results", &[
        ("C.Stepped|zero|*", "{ state := { policy := { limit := 100, kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [], accountAsked := [], nextToken := 0 }, effects := #[] }"),
        ("C.Stepped|repr|*|100.main@-@-@0#watch:3|0", "{ state := { policy := { limit := 100, kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [({ id := 3 }, { stored := none, running := none, held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := true, watchers := 1, viewWant := false, viewOnly := false, timeout := 30, viewTimer := some { n := 0 }, excluded := false })], accountAsked := [], nextToken := 1 }, effects := #[SyncCore.Channels.Effect.startTimer { n := 0 } 1000] }"),
        ("C.Stepped|repr|*|100.main@-@-@0#watch:3|1024", "{ state := { policy := { limit := 100, kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [({ id := 3 }, { stored := none, running := none, held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := true, watchers := 1, viewWant := false, viewOnly := false, timeout := 30, viewTimer := some { n := 0 }, excluded := false })], accountAsked := [], nextToken := 1 }, effects := #[SyncCore.Channels.Effect.startTimer { n := 0 } 1000] }"),
        ("C.Stepped|repr|*|100.main@-@-@0#open:3|0", "{ state := { policy := { limit := 100, kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [({ id := 3 }, { stored := none, running := some (SyncCore.Channels.Running.read { n := 0 } false), held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := true, watchers := 0, viewWant := false, viewOnly := false, timeout := 30, viewTimer := none, excluded := false })], accountAsked := [], nextToken := 1 }, effects := #[SyncCore.Channels.Effect.readState { n := 0 } { id := 3 }] }"),
        ("C.Stepped|repr|*|100.main@-@-@0#open:3|1024", "{ state := { policy := { limit := 100, kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [({ id := 3 }, { stored := none, running := some (SyncCore.Channels.Running.read { n := 0 } false), held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := true, watchers := 0, viewWant := false, viewOnly := false, timeout := 30, viewTimer := none, excluded := false })], accountAsked := [], nextToken := 1 }, effects := #[SyncCore.Channels.Effect.readState { n := 0 } { id := 3 }] }"),
        ("C.Stepped|repr|*|100.main@-@-@0#reset:3,4:1|0", "{ state := { policy := { limit := 100, kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [({ id := 4 }, { stored := none, running := some (SyncCore.Channels.Running.read { n := 1 } true), held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := true, watchers := 0, viewWant := false, viewOnly := false, timeout := 30, viewTimer := none, excluded := false }), ({ id := 3 }, { stored := none, running := some (SyncCore.Channels.Running.read { n := 0 } true), held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := true, watchers := 0, viewWant := false, viewOnly := false, timeout := 30, viewTimer := none, excluded := false })], accountAsked := [{ id := 3 }, { id := 4 }], nextToken := 2 }, effects := #[SyncCore.Channels.Effect.readState { n := 0 } { id := 3 }, SyncCore.Channels.Effect.readState { n := 1 } { id := 4 }] }"),
        ("C.Stepped|repr|*|100.main@-@-@0#reset:3,4:1|1024", "{ state := { policy := { limit := 100, kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [({ id := 4 }, { stored := none, running := some (SyncCore.Channels.Running.read { n := 1 } true), held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := true, watchers := 0, viewWant := false, viewOnly := false, timeout := 30, viewTimer := none, excluded := false }), ({ id := 3 }, { stored := none, running := some (SyncCore.Channels.Running.read { n := 0 } true), held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := true, watchers := 0, viewWant := false, viewOnly := false, timeout := 30, viewTimer := none, excluded := false })], accountAsked := [{ id := 3 }, { id := 4 }], nextToken := 2 }, effects := #[SyncCore.Channels.Effect.readState { n := 0 } { id := 3 }, SyncCore.Channels.Effect.readState { n := 1 } { id := 4 }] }"),
        ("C.Stepped|repr|*|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0@-@9#unwatch:3|0", "{ state := { policy := { limit := 100, kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [({ id := 3 }, { stored := some { pts := 10, invalidated := none }, running := some (SyncCore.Channels.Running.read { n := 1 } false), held := #[{ span := none, kind := SyncCore.UpdateKind.other, content := 3 }, { span := some { last := 5, count := 1 }, kind := SyncCore.UpdateKind.newMessage { key := { peer := SyncCore.PeerId.user { id := 7 }, id := 9 }, date := 5, editDate := none, content := 9 }, content := 5 }], sources := #[4, 5], wantPoll := true, wantReset := false, reachable := true, watchers := 1, viewWant := false, viewOnly := true, timeout := 30, viewTimer := some { n := 7 }, excluded := false })], accountAsked := [], nextToken := 9 }, effects := #[] }"),
        ("C.Stepped|repr|*|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0@-@9#unwatch:3|1024", "{ state := { policy := { limit := 100, kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [({ id := 3 }, { stored := some { pts := 10, invalidated := none }, running := some (SyncCore.Channels.Running.read { n := 1 } false), held := #[{ span := none, kind := SyncCore.UpdateKind.other, content := 3 }, { span := some { last := 5, count := 1 }, kind := SyncCore.UpdateKind.newMessage { key := { peer := SyncCore.PeerId.user { id := 7 }, id := 9 }, date := 5, editDate := none, content := 9 }, content := 5 }], sources := #[4, 5], wantPoll := true, wantReset := false, reachable := true, watchers := 1, viewWant := false, viewOnly := true, timeout := 30, viewTimer := some { n := 7 }, excluded := false })], accountAsked := [], nextToken := 9 }, effects := #[] }"),
        ("C.Stepped|eq|*|100.main@-@-@0#watch:3|100.main@-@-@0#watch:3", "111111"),
        ("C.Stepped|eq|*|100.main@-@-@0#open:3|100.main@-@-@0#open:3", "111111"),
        ("C.Stepped|eq|*|100.main@-@-@0#reset:3,4:1|100.main@-@-@0#reset:3,4:1", "111111"),
        ("C.Stepped|eq|*|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0@-@9#unwatch:3|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0@-@9#unwatch:3", "111111"),
        ("C.Stepped|eq|*|100.main@-@-@0#watch:3|100.main@-@-@0#open:3", "000011"),
        ("C.Stepped|eq|*|100.main@-@-@0#open:3|100.main@-@-@0#reset:3,4:1", "000011"),
        ("C.Stepped|eq|*|100.main@-@-@0#reset:3,4:1|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0@-@9#unwatch:3", "000011"),
        ("C.Stepped|eq|*|100.main@3=10/-;read 1 0;x.3+m.5.1.9;4,5;1;0;1;2;0;1;30;7;0@-@9#unwatch:3|100.main@-@-@0#watch:3", "000011"),
        ("C.Stepped|eq|*|100.main@-@-@0#watch:3|100.main@-@-@0#watch:4", "000011"),
        ("C.Stepped|eq|*|100.main@-@-@0#watch:3|100.main@-@-@1#watch:3", "000011"),
        ("C.Stepped|eq|*|100.main@-@-@0#reset:3,4:1|100.main@-@-@0#reset:3:1", "000011"),
    ]),
    ("step3_counter_wants", &[
        ("N.Want|zero|*", "SyncCore.Counters.Want.confirm { peer := 0, thread := none, kind := SyncCore.Counters.Kind.mention }"),
        ("N.Want|repr|*|confirm m.1.-|0", "SyncCore.Counters.Want.confirm { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }"),
        ("N.Want|repr|*|confirm m.1.-|1024", "(SyncCore.Counters.Want.confirm { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention })"),
        ("N.Want|repr|*|fill r.2.5 3 9|0", "SyncCore.Counters.Want.fill { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction } 3 9"),
        ("N.Want|repr|*|fill r.2.5 3 9|1024", "(SyncCore.Counters.Want.fill { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction } 3 9)"),
        ("N.Want|repr|*|readAll v.3.- 4|0", "SyncCore.Counters.Want.readAll { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote } 4"),
        ("N.Want|repr|*|readAll v.3.- 4|1024", "(SyncCore.Counters.Want.readAll { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote } 4)"),
        ("N.Want|eq|*|confirm m.1.-|confirm m.1.-", "111111"),
        ("N.Want|eq|*|fill r.2.5 3 9|fill r.2.5 3 9", "111111"),
        ("N.Want|eq|*|readAll v.3.- 4|readAll v.3.- 4", "111111"),
        ("N.Want|eq|*|confirm m.1.-|fill r.2.5 3 9", "000011"),
        ("N.Want|eq|*|fill r.2.5 3 9|readAll v.3.- 4", "000011"),
        ("N.Want|eq|*|readAll v.3.- 4|confirm m.1.-", "000011"),
        ("N.Want|eq|*|confirm m.1.-|confirm r.2.5", "000011"),
        ("N.Want|eq|*|confirm m.1.-|confirm m.1.5", "000011"),
        ("N.Want|eq|*|confirm m.1.-|confirm r.1.-", "000011"),
        ("N.Want|eq|*|fill r.2.5 3 9|fill m.1.- 3 9", "000011"),
        ("N.Want|eq|*|fill r.2.5 3 9|fill r.2.5 4 9", "000011"),
        ("N.Want|eq|*|fill r.2.5 3 9|fill r.2.5 3 8", "000011"),
        ("N.Want|eq|*|readAll v.3.- 4|readAll m.1.- 4", "000011"),
        ("N.Want|eq|*|readAll v.3.- 4|readAll v.3.- 5", "000011"),
        ("N.Want|tag|*|confirm m.1.-", "0 confirm { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }"),
        ("N.Want|tag|*|fill r.2.5 3 9", "1 fill { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction } 3 9"),
        ("N.Want|tag|*|readAll v.3.- 4", "2 readAll { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote } 4"),
    ]),
    ("step3_counter_slots", &[
        ("N.Slot|zero|*", "SyncCore.Counters.Slot.confirm { peer := 0, thread := none, kind := SyncCore.Counters.Kind.mention }"),
        ("N.Slot|repr|*|confirm m.1.-|0", "SyncCore.Counters.Slot.confirm { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }"),
        ("N.Slot|repr|*|confirm m.1.-|1024", "(SyncCore.Counters.Slot.confirm { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention })"),
        ("N.Slot|repr|*|fill r.2.5|0", "SyncCore.Counters.Slot.fill { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }"),
        ("N.Slot|repr|*|fill r.2.5|1024", "(SyncCore.Counters.Slot.fill { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction })"),
        ("N.Slot|repr|*|readAll v.3.-|0", "SyncCore.Counters.Slot.readAll { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }"),
        ("N.Slot|repr|*|readAll v.3.-|1024", "(SyncCore.Counters.Slot.readAll { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote })"),
        ("N.Slot|eq|*|confirm m.1.-|confirm m.1.-", "111111"),
        ("N.Slot|eq|*|fill r.2.5|fill r.2.5", "111111"),
        ("N.Slot|eq|*|readAll v.3.-|readAll v.3.-", "111111"),
        ("N.Slot|eq|*|confirm m.1.-|fill r.2.5", "000011"),
        ("N.Slot|eq|*|fill r.2.5|readAll v.3.-", "000011"),
        ("N.Slot|eq|*|readAll v.3.-|confirm m.1.-", "000011"),
        ("N.Slot|eq|*|confirm m.1.-|confirm r.2.5", "000011"),
        ("N.Slot|eq|*|fill r.2.5|fill m.1.-", "000011"),
        ("N.Slot|eq|*|readAll v.3.-|readAll m.1.-", "000011"),
        ("N.Slot|tag|*|confirm m.1.-", "0 confirm { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }"),
        ("N.Slot|tag|*|fill r.2.5", "1 fill { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }"),
        ("N.Slot|tag|*|readAll v.3.-", "2 readAll { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }"),
    ]),
    ("step3_counter_stages", &[
        ("N.Stage|zero|*", "SyncCore.Counters.Stage.request"),
        ("N.Stage|repr|*|request|0", "SyncCore.Counters.Stage.request"),
        ("N.Stage|repr|*|request|1024", "(SyncCore.Counters.Stage.request)"),
        ("N.Stage|repr|*|committing|0", "SyncCore.Counters.Stage.committing"),
        ("N.Stage|repr|*|committing|1024", "(SyncCore.Counters.Stage.committing)"),
        ("N.Stage|eq|*|request|request", "111"),
        ("N.Stage|eq|*|committing|committing", "111"),
        ("N.Stage|eq|*|request|committing", "001"),
        ("N.Stage|eq|*|committing|request", "001"),
        ("N.Stage|tag|*|request", "0 request"),
        ("N.Stage|tag|*|committing", "1 committing"),
    ]),
    ("step3_counter_operations", &[
        ("N.Op|zero|*", "{ token := { n := 0 }, request := SyncCore.Counters.Request.confirm [], failures := 0, stage := SyncCore.Counters.Stage.request }"),
        ("N.Op|repr|*|1;confirm m.1.-,r.2.5;0;request|0", "{ token := { n := 1 }, request := SyncCore.Counters.Request.confirm [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }], failures := 0, stage := SyncCore.Counters.Stage.request }"),
        ("N.Op|repr|*|1;confirm m.1.-,r.2.5;0;request|1024", "{ token := { n := 1 }, request := SyncCore.Counters.Request.confirm [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }], failures := 0, stage := SyncCore.Counters.Stage.request }"),
        ("N.Op|repr|*|2;fill r.2.5 3 9;1;committing|0", "{ token := { n := 2 }, request := SyncCore.Counters.Request.fill { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction } 3 9, failures := 1, stage := SyncCore.Counters.Stage.committing }"),
        ("N.Op|repr|*|2;fill r.2.5 3 9;1;committing|1024", "{ token := { n := 2 }, request := SyncCore.Counters.Request.fill { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction } 3 9, failures := 1, stage := SyncCore.Counters.Stage.committing }"),
        ("N.Op|repr|*|3;readAll v.3.- 4;2;request|0", "{ token := { n := 3 }, request := SyncCore.Counters.Request.readAll { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote } 4, failures := 2, stage := SyncCore.Counters.Stage.request }"),
        ("N.Op|repr|*|3;readAll v.3.- 4;2;request|1024", "{ token := { n := 3 }, request := SyncCore.Counters.Request.readAll { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote } 4, failures := 2, stage := SyncCore.Counters.Stage.request }"),
        ("N.Op|eq|*|1;confirm m.1.-,r.2.5;0;request|1;confirm m.1.-,r.2.5;0;request", "111111"),
        ("N.Op|eq|*|2;fill r.2.5 3 9;1;committing|2;fill r.2.5 3 9;1;committing", "111111"),
        ("N.Op|eq|*|3;readAll v.3.- 4;2;request|3;readAll v.3.- 4;2;request", "111111"),
        ("N.Op|eq|*|1;confirm m.1.-,r.2.5;0;request|2;fill r.2.5 3 9;1;committing", "000011"),
        ("N.Op|eq|*|2;fill r.2.5 3 9;1;committing|3;readAll v.3.- 4;2;request", "000011"),
        ("N.Op|eq|*|3;readAll v.3.- 4;2;request|1;confirm m.1.-,r.2.5;0;request", "000011"),
        ("N.Op|eq|*|1;confirm m.1.-,r.2.5;0;request|4;confirm m.1.-,r.2.5;0;request", "000011"),
        ("N.Op|eq|*|1;confirm m.1.-,r.2.5;0;request|1;confirm m.1.-;0;request", "000011"),
        ("N.Op|eq|*|1;confirm m.1.-,r.2.5;0;request|1;confirm m.1.-,v.3.-;0;request", "000011"),
        ("N.Op|eq|*|1;confirm m.1.-,r.2.5;0;request|1;confirm m.1.-,r.2.5;1;request", "000011"),
        ("N.Op|eq|*|1;confirm m.1.-,r.2.5;0;request|1;confirm m.1.-,r.2.5;0;committing", "000011"),
    ]),
    ("step3_counter_waiting_slots", &[
        ("N.Waiting|zero|*", "{ slot := SyncCore.Counters.Slot.confirm { peer := 0, thread := none, kind := SyncCore.Counters.Kind.mention }, timer := none, failures := 0 }"),
        ("N.Waiting|repr|*|confirm m.1.-;1;2|0", "{ slot := SyncCore.Counters.Slot.confirm { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, timer := some { n := 1 }, failures := 2 }"),
        ("N.Waiting|repr|*|confirm m.1.-;1;2|1024", "{ slot := SyncCore.Counters.Slot.confirm { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, timer := some { n := 1 }, failures := 2 }"),
        ("N.Waiting|repr|*|fill r.2.5;-;0|0", "{ slot := SyncCore.Counters.Slot.fill { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, timer := none, failures := 0 }"),
        ("N.Waiting|repr|*|fill r.2.5;-;0|1024", "{ slot := SyncCore.Counters.Slot.fill { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, timer := none, failures := 0 }"),
        ("N.Waiting|repr|*|readAll v.3.-;4;1|0", "{ slot := SyncCore.Counters.Slot.readAll { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }, timer := some { n := 4 }, failures := 1 }"),
        ("N.Waiting|repr|*|readAll v.3.-;4;1|1024", "{ slot := SyncCore.Counters.Slot.readAll { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }, timer := some { n := 4 }, failures := 1 }"),
        ("N.Waiting|eq|*|confirm m.1.-;1;2|confirm m.1.-;1;2", "111111"),
        ("N.Waiting|eq|*|fill r.2.5;-;0|fill r.2.5;-;0", "111111"),
        ("N.Waiting|eq|*|readAll v.3.-;4;1|readAll v.3.-;4;1", "111111"),
        ("N.Waiting|eq|*|confirm m.1.-;1;2|fill r.2.5;-;0", "000011"),
        ("N.Waiting|eq|*|fill r.2.5;-;0|readAll v.3.-;4;1", "000011"),
        ("N.Waiting|eq|*|readAll v.3.-;4;1|confirm m.1.-;1;2", "000011"),
        ("N.Waiting|eq|*|confirm m.1.-;1;2|confirm r.2.5;1;2", "000011"),
        ("N.Waiting|eq|*|confirm m.1.-;1;2|confirm m.1.-;-;2", "000011"),
        ("N.Waiting|eq|*|confirm m.1.-;1;2|confirm m.1.-;2;2", "000011"),
        ("N.Waiting|eq|*|confirm m.1.-;1;2|confirm m.1.-;1;3", "000011"),
    ]),
    ("step3_counter_machine_states", &[
        ("N.State|zero|*", "{ visible := [], arriving := [], asked := [], ended := [], unsettled := [], wanted := [], running := [], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := none, capTimer := none, nextToken := 0 }"),
        ("N.State|repr|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|0", "{ visible := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }], arriving := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }], asked := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }], ended := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }], unsettled := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }], wanted := [SyncCore.Counters.Want.confirm { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, SyncCore.Counters.Want.fill { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction } 3 9, SyncCore.Counters.Want.readAll { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote } 4], running := [{ token := { n := 1 }, request := SyncCore.Counters.Request.confirm [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }], failures := 0, stage := SyncCore.Counters.Stage.request }, { token := { n := 2 }, request := SyncCore.Counters.Request.fill { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction } 3 9, failures := 1, stage := SyncCore.Counters.Stage.committing }, { token := { n := 3 }, request := SyncCore.Counters.Request.readAll { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote } 4, failures := 2, stage := SyncCore.Counters.Stage.request }], waiting := [{ slot := SyncCore.Counters.Slot.confirm { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, timer := some { n := 1 }, failures := 2 }, { slot := SyncCore.Counters.Slot.fill { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, timer := none, failures := 0 }, { slot := SyncCore.Counters.Slot.readAll { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }, timer := some { n := 4 }, failures := 1 }], reAsk := [({ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, 1), ({ peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, 2), ({ peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }, 3)], reAskTimers := [({ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { n := 4 }), ({ peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, { n := 5 }), ({ peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }, { n := 6 })], settleTimers := [({ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { n := 7 }), ({ peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, { n := 8 }), ({ peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }, { n := 9 })], quietTimer := some { n := 10 }, capTimer := some { n := 11 }, nextToken := 12 }"),
        ("N.State|repr|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|1024", "{ visible := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }], arriving := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }], asked := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }], ended := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }], unsettled := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }], wanted := [SyncCore.Counters.Want.confirm { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, SyncCore.Counters.Want.fill { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction } 3 9, SyncCore.Counters.Want.readAll { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote } 4], running := [{ token := { n := 1 }, request := SyncCore.Counters.Request.confirm [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }], failures := 0, stage := SyncCore.Counters.Stage.request }, { token := { n := 2 }, request := SyncCore.Counters.Request.fill { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction } 3 9, failures := 1, stage := SyncCore.Counters.Stage.committing }, { token := { n := 3 }, request := SyncCore.Counters.Request.readAll { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote } 4, failures := 2, stage := SyncCore.Counters.Stage.request }], waiting := [{ slot := SyncCore.Counters.Slot.confirm { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, timer := some { n := 1 }, failures := 2 }, { slot := SyncCore.Counters.Slot.fill { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, timer := none, failures := 0 }, { slot := SyncCore.Counters.Slot.readAll { peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }, timer := some { n := 4 }, failures := 1 }], reAsk := [({ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, 1), ({ peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, 2), ({ peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }, 3)], reAskTimers := [({ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { n := 4 }), ({ peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, { n := 5 }), ({ peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }, { n := 6 })], settleTimers := [({ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { n := 7 }), ({ peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }, { n := 8 }), ({ peer := 3, thread := none, kind := SyncCore.Counters.Kind.pollVote }, { n := 9 })], quietTimer := some { n := 10 }, capTimer := some { n := 11 }, nextToken := 12 }"),
        ("N.State|repr|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0|0", "{ visible := [], arriving := [], asked := [], ended := [], unsettled := [], wanted := [], running := [], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := none, capTimer := none, nextToken := 0 }"),
        ("N.State|repr|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0|1024", "{ visible := [], arriving := [], asked := [], ended := [], unsettled := [], wanted := [], running := [], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := none, capTimer := none, nextToken := 0 }"),
        ("N.State|repr|*|m.1.-@m.1.-@m.1.-@m.1.-@m.1.-@confirm m.1.-@1;confirm m.1.-,r.2.5;0;request@confirm m.1.-;1;2@m.1.-=1@m.1.-=2@m.1.-=3@-@-@1|0", "{ visible := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }], arriving := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }], asked := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }], ended := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }], unsettled := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }], wanted := [SyncCore.Counters.Want.confirm { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }], running := [{ token := { n := 1 }, request := SyncCore.Counters.Request.confirm [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }], failures := 0, stage := SyncCore.Counters.Stage.request }], waiting := [{ slot := SyncCore.Counters.Slot.confirm { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, timer := some { n := 1 }, failures := 2 }], reAsk := [({ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, 1)], reAskTimers := [({ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { n := 2 })], settleTimers := [({ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { n := 3 })], quietTimer := none, capTimer := none, nextToken := 1 }"),
        ("N.State|repr|*|m.1.-@m.1.-@m.1.-@m.1.-@m.1.-@confirm m.1.-@1;confirm m.1.-,r.2.5;0;request@confirm m.1.-;1;2@m.1.-=1@m.1.-=2@m.1.-=3@-@-@1|1024", "{ visible := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }], arriving := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }], asked := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }], ended := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }], unsettled := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }], wanted := [SyncCore.Counters.Want.confirm { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }], running := [{ token := { n := 1 }, request := SyncCore.Counters.Request.confirm [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }], failures := 0, stage := SyncCore.Counters.Stage.request }], waiting := [{ slot := SyncCore.Counters.Slot.confirm { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, timer := some { n := 1 }, failures := 2 }], reAsk := [({ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, 1)], reAskTimers := [({ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { n := 2 })], settleTimers := [({ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { n := 3 })], quietTimer := none, capTimer := none, nextToken := 1 }"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "111111"),
        ("N.State|eq|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0|-@-@-@-@-@-@-@-@-@-@-@-@-@0", "111111"),
        ("N.State|eq|*|m.1.-@m.1.-@m.1.-@m.1.-@m.1.-@confirm m.1.-@1;confirm m.1.-,r.2.5;0;request@confirm m.1.-;1;2@m.1.-=1@m.1.-=2@m.1.-=3@-@-@1|m.1.-@m.1.-@m.1.-@m.1.-@m.1.-@confirm m.1.-@1;confirm m.1.-,r.2.5;0;request@confirm m.1.-;1;2@m.1.-=1@m.1.-=2@m.1.-=3@-@-@1", "111111"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,m.9.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,m.9.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,m.9.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,m.9.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,m.9.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 8&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=4@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,m.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=7@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,m.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=1@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,m.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@-@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@13@11@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@-@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@13@12", "000011"),
        ("N.State|eq|*|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@13", "000011"),
        ("N.State|eq|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
        ("N.State|eq|*|m.1.-@m.1.-@m.1.-@m.1.-@m.1.-@confirm m.1.-@1;confirm m.1.-,r.2.5;0;request@confirm m.1.-;1;2@m.1.-=1@m.1.-=2@m.1.-=3@-@-@1|m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@m.1.-,r.2.5,v.3.-@confirm m.1.-&fill r.2.5 3 9&readAll v.3.- 4@1;confirm m.1.-,r.2.5;0;request&2;fill r.2.5 3 9;1;committing&3;readAll v.3.- 4;2;request@confirm m.1.-;1;2&fill r.2.5;-;0&readAll v.3.-;4;1@m.1.-=1,r.2.5=2,v.3.-=3@m.1.-=4,r.2.5=5,v.3.-=6@m.1.-=7,r.2.5=8,v.3.-=9@10@11@12", "000011"),
    ]),
    ("step3_counter_step_results", &[
        ("N.Stepped|zero|*", "{ state := { visible := [], arriving := [], asked := [], ended := [], unsettled := [], wanted := [], running := [], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := none, capTimer := none, nextToken := 0 }, effects := #[] }"),
        ("N.Stepped|repr|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#visible:m.1.-|0", "{ state := { visible := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }], arriving := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }], asked := [], ended := [], unsettled := [], wanted := [], running := [], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := some { n := 0 }, capTimer := some { n := 1 }, nextToken := 2 }, effects := #[SyncCore.Counters.Effect.startTimer { n := 0 } 300, SyncCore.Counters.Effect.startTimer { n := 1 } 1000] }"),
        ("N.Stepped|repr|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#visible:m.1.-|1024", "{ state := { visible := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }], arriving := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }], asked := [], ended := [], unsettled := [], wanted := [], running := [], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := some { n := 0 }, capTimer := some { n := 1 }, nextToken := 2 }, effects := #[SyncCore.Counters.Effect.startTimer { n := 0 } 300, SyncCore.Counters.Effect.startTimer { n := 1 } 1000] }"),
        ("N.Stepped|repr|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#visible:m.1.-,r.2.5|0", "{ state := { visible := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }], arriving := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }], asked := [], ended := [], unsettled := [], wanted := [], running := [], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := some { n := 0 }, capTimer := some { n := 1 }, nextToken := 2 }, effects := #[SyncCore.Counters.Effect.startTimer { n := 0 } 300, SyncCore.Counters.Effect.startTimer { n := 1 } 1000] }"),
        ("N.Stepped|repr|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#visible:m.1.-,r.2.5|1024", "{ state := { visible := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }], arriving := [{ peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention }, { peer := 2, thread := some 5, kind := SyncCore.Counters.Kind.reaction }], asked := [], ended := [], unsettled := [], wanted := [], running := [], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := some { n := 0 }, capTimer := some { n := 1 }, nextToken := 2 }, effects := #[SyncCore.Counters.Effect.startTimer { n := 0 } 300, SyncCore.Counters.Effect.startTimer { n := 1 } 1000] }"),
        ("N.Stepped|repr|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#all:m.1.-:3|0", "{ state := { visible := [], arriving := [], asked := [], ended := [], unsettled := [], wanted := [], running := [{ token := { n := 0 }, request := SyncCore.Counters.Request.readAll { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention } 3, failures := 0, stage := SyncCore.Counters.Stage.request }], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := none, capTimer := none, nextToken := 1 }, effects := #[SyncCore.Counters.Effect.send { n := 0 } (SyncCore.Counters.Request.readAll { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention } 3)] }"),
        ("N.Stepped|repr|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#all:m.1.-:3|1024", "{ state := { visible := [], arriving := [], asked := [], ended := [], unsettled := [], wanted := [], running := [{ token := { n := 0 }, request := SyncCore.Counters.Request.readAll { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention } 3, failures := 0, stage := SyncCore.Counters.Stage.request }], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := none, capTimer := none, nextToken := 1 }, effects := #[SyncCore.Counters.Effect.send { n := 0 } (SyncCore.Counters.Request.readAll { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention } 3)] }"),
        ("N.Stepped|repr|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#jump:m.1.-:2:5|0", "{ state := { visible := [], arriving := [], asked := [], ended := [], unsettled := [], wanted := [], running := [{ token := { n := 0 }, request := SyncCore.Counters.Request.fill { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention } 2 5, failures := 0, stage := SyncCore.Counters.Stage.request }], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := none, capTimer := none, nextToken := 1 }, effects := #[SyncCore.Counters.Effect.send { n := 0 } (SyncCore.Counters.Request.fill { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention } 2 5)] }"),
        ("N.Stepped|repr|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#jump:m.1.-:2:5|1024", "{ state := { visible := [], arriving := [], asked := [], ended := [], unsettled := [], wanted := [], running := [{ token := { n := 0 }, request := SyncCore.Counters.Request.fill { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention } 2 5, failures := 0, stage := SyncCore.Counters.Stage.request }], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := none, capTimer := none, nextToken := 1 }, effects := #[SyncCore.Counters.Effect.send { n := 0 } (SyncCore.Counters.Request.fill { peer := 1, thread := none, kind := SyncCore.Counters.Kind.mention } 2 5)] }"),
        ("N.Stepped|eq|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#visible:m.1.-|-@-@-@-@-@-@-@-@-@-@-@-@-@0#visible:m.1.-", "111111"),
        ("N.Stepped|eq|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#visible:m.1.-,r.2.5|-@-@-@-@-@-@-@-@-@-@-@-@-@0#visible:m.1.-,r.2.5", "111111"),
        ("N.Stepped|eq|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#all:m.1.-:3|-@-@-@-@-@-@-@-@-@-@-@-@-@0#all:m.1.-:3", "111111"),
        ("N.Stepped|eq|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#jump:m.1.-:2:5|-@-@-@-@-@-@-@-@-@-@-@-@-@0#jump:m.1.-:2:5", "111111"),
        ("N.Stepped|eq|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#visible:m.1.-|-@-@-@-@-@-@-@-@-@-@-@-@-@0#visible:m.1.-,r.2.5", "000011"),
        ("N.Stepped|eq|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#visible:m.1.-,r.2.5|-@-@-@-@-@-@-@-@-@-@-@-@-@0#all:m.1.-:3", "000011"),
        ("N.Stepped|eq|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#all:m.1.-:3|-@-@-@-@-@-@-@-@-@-@-@-@-@0#jump:m.1.-:2:5", "000011"),
        ("N.Stepped|eq|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#jump:m.1.-:2:5|-@-@-@-@-@-@-@-@-@-@-@-@-@0#visible:m.1.-", "000011"),
        ("N.Stepped|eq|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#all:m.1.-:3|-@-@-@-@-@-@-@-@-@-@-@-@-@0#all:m.1.-:4", "000011"),
        ("N.Stepped|eq|*|-@-@-@-@-@-@-@-@-@-@-@-@-@0#all:m.1.-:3|-@-@-@-@-@-@-@-@-@-@-@-@-@1#all:m.1.-:3", "000011"),
    ]),
    ("step3_outbox_stages", &[
        ("O.Stage|zero|*", "SyncCore.Outbox.Stage.request"),
        ("O.Stage|repr|*|request|0", "SyncCore.Outbox.Stage.request"),
        ("O.Stage|repr|*|request|1024", "(SyncCore.Outbox.Stage.request)"),
        ("O.Stage|repr|*|committing|0", "SyncCore.Outbox.Stage.committing"),
        ("O.Stage|repr|*|committing|1024", "(SyncCore.Outbox.Stage.committing)"),
        ("O.Stage|eq|*|request|request", "111"),
        ("O.Stage|eq|*|committing|committing", "111"),
        ("O.Stage|eq|*|request|committing", "001"),
        ("O.Stage|eq|*|committing|request", "001"),
        ("O.Stage|tag|*|request", "0 request"),
        ("O.Stage|tag|*|committing", "1 committing"),
    ]),
    ("step3_outbox_operations", &[
        ("O.Op|zero|*", "{ token := { n := 0 }, entry := { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, first := 0, last := 0 }, failures := 0, stage := SyncCore.Outbox.Stage.request, request := { n := 0 } }"),
        ("O.Op|repr|*|1;pinned@g/1/2;0;request;1|0", "{ token := { n := 1 }, entry := { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, first := 1, last := 2 }, failures := 0, stage := SyncCore.Outbox.Stage.request, request := { n := 1 } }"),
        ("O.Op|repr|*|1;pinned@g/1/2;0;request;1|1024", "{ token := { n := 1 }, entry := { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, first := 1, last := 2 }, failures := 0, stage := SyncCore.Outbox.Stage.request, request := { n := 1 } }"),
        ("O.Op|repr|*|2;drafts@t.3.-/4/5;1;committing;3|0", "{ token := { n := 2 }, entry := { slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 none }, first := 4, last := 5 }, failures := 1, stage := SyncCore.Outbox.Stage.committing, request := { n := 3 } }"),
        ("O.Op|repr|*|2;drafts@t.3.-/4/5;1;committing;3|1024", "{ token := { n := 2 }, entry := { slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 none }, first := 4, last := 5 }, failures := 1, stage := SyncCore.Outbox.Stage.committing, request := { n := 3 } }"),
        ("O.Op|repr|*|4;cloud@p.7/6/6;2;request;4|0", "{ token := { n := 4 }, entry := { slot := { tag := SyncCore.Outbox.Tag.cloudRemove, key := SyncCore.Outbox.EntryKey.peer 7 }, first := 6, last := 6 }, failures := 2, stage := SyncCore.Outbox.Stage.request, request := { n := 4 } }"),
        ("O.Op|repr|*|4;cloud@p.7/6/6;2;request;4|1024", "{ token := { n := 4 }, entry := { slot := { tag := SyncCore.Outbox.Tag.cloudRemove, key := SyncCore.Outbox.EntryKey.peer 7 }, first := 6, last := 6 }, failures := 2, stage := SyncCore.Outbox.Stage.request, request := { n := 4 } }"),
        ("O.Op|eq|*|1;pinned@g/1/2;0;request;1|1;pinned@g/1/2;0;request;1", "111111"),
        ("O.Op|eq|*|2;drafts@t.3.-/4/5;1;committing;3|2;drafts@t.3.-/4/5;1;committing;3", "111111"),
        ("O.Op|eq|*|4;cloud@p.7/6/6;2;request;4|4;cloud@p.7/6/6;2;request;4", "111111"),
        ("O.Op|eq|*|1;pinned@g/1/2;0;request;1|2;drafts@t.3.-/4/5;1;committing;3", "000011"),
        ("O.Op|eq|*|2;drafts@t.3.-/4/5;1;committing;3|4;cloud@p.7/6/6;2;request;4", "000011"),
        ("O.Op|eq|*|4;cloud@p.7/6/6;2;request;4|1;pinned@g/1/2;0;request;1", "000011"),
        ("O.Op|eq|*|1;pinned@g/1/2;0;request;1|2;pinned@g/1/2;0;request;1", "000011"),
        ("O.Op|eq|*|1;pinned@g/1/2;0;request;1|1;saved@g/1/2;0;request;1", "000011"),
        ("O.Op|eq|*|1;pinned@g/1/2;0;request;1|1;pinned@f.1/1/2;0;request;1", "000011"),
        ("O.Op|eq|*|1;pinned@g/1/2;0;request;1|1;pinned@g/2/2;0;request;1", "000011"),
        ("O.Op|eq|*|1;pinned@g/1/2;0;request;1|1;pinned@g/1/3;0;request;1", "000011"),
        ("O.Op|eq|*|1;pinned@g/1/2;0;request;1|1;pinned@g/1/2;1;request;1", "000011"),
        ("O.Op|eq|*|1;pinned@g/1/2;0;request;1|1;pinned@g/1/2;0;committing;1", "000011"),
        ("O.Op|eq|*|1;pinned@g/1/2;0;request;1|1;pinned@g/1/2;0;request;2", "000011"),
    ]),
    ("step3_outbox_waiting_slots", &[
        ("O.Waiting|zero|*", "{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, timer := none, failures := 0 }"),
        ("O.Waiting|repr|*|pinned@g;1;2|0", "{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, timer := some { n := 1 }, failures := 2 }"),
        ("O.Waiting|repr|*|pinned@g;1;2|1024", "{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, timer := some { n := 1 }, failures := 2 }"),
        ("O.Waiting|repr|*|drafts@t.3.4;-;0|0", "{ slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 (some 4) }, timer := none, failures := 0 }"),
        ("O.Waiting|repr|*|drafts@t.3.4;-;0|1024", "{ slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 (some 4) }, timer := none, failures := 0 }"),
        ("O.Waiting|repr|*|stickers@l.5;4;1|0", "{ slot := { tag := SyncCore.Outbox.Tag.installedStickers, key := SyncCore.Outbox.EntryKey.language 5 }, timer := some { n := 4 }, failures := 1 }"),
        ("O.Waiting|repr|*|stickers@l.5;4;1|1024", "{ slot := { tag := SyncCore.Outbox.Tag.installedStickers, key := SyncCore.Outbox.EntryKey.language 5 }, timer := some { n := 4 }, failures := 1 }"),
        ("O.Waiting|eq|*|pinned@g;1;2|pinned@g;1;2", "111111"),
        ("O.Waiting|eq|*|drafts@t.3.4;-;0|drafts@t.3.4;-;0", "111111"),
        ("O.Waiting|eq|*|stickers@l.5;4;1|stickers@l.5;4;1", "111111"),
        ("O.Waiting|eq|*|pinned@g;1;2|drafts@t.3.4;-;0", "000011"),
        ("O.Waiting|eq|*|drafts@t.3.4;-;0|stickers@l.5;4;1", "000011"),
        ("O.Waiting|eq|*|stickers@l.5;4;1|pinned@g;1;2", "000011"),
        ("O.Waiting|eq|*|pinned@g;1;2|saved@g;1;2", "000011"),
        ("O.Waiting|eq|*|pinned@g;1;2|pinned@p.1;1;2", "000011"),
        ("O.Waiting|eq|*|pinned@g;1;2|pinned@g;-;2", "000011"),
        ("O.Waiting|eq|*|pinned@g;1;2|pinned@g;2;2", "000011"),
        ("O.Waiting|eq|*|pinned@g;1;2|pinned@g;1;3", "000011"),
    ]),
    ("step3_outbox_machine_states", &[
        ("O.State|zero|*", "{ wanted := [], running := [], waiting := [], nextToken := 0 }"),
        ("O.State|repr|*|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9|0", "{ wanted := [{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, first := 1, last := 2 }, { slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 none }, first := 4, last := 5 }, { slot := { tag := SyncCore.Outbox.Tag.cloudRemove, key := SyncCore.Outbox.EntryKey.peer 7 }, first := 6, last := 6 }], running := [{ token := { n := 1 }, entry := { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, first := 1, last := 2 }, failures := 0, stage := SyncCore.Outbox.Stage.request, request := { n := 1 } }, { token := { n := 2 }, entry := { slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 none }, first := 4, last := 5 }, failures := 1, stage := SyncCore.Outbox.Stage.committing, request := { n := 3 } }, { token := { n := 4 }, entry := { slot := { tag := SyncCore.Outbox.Tag.cloudRemove, key := SyncCore.Outbox.EntryKey.peer 7 }, first := 6, last := 6 }, failures := 2, stage := SyncCore.Outbox.Stage.request, request := { n := 4 } }], waiting := [{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, timer := some { n := 1 }, failures := 2 }, { slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 (some 4) }, timer := none, failures := 0 }, { slot := { tag := SyncCore.Outbox.Tag.installedStickers, key := SyncCore.Outbox.EntryKey.language 5 }, timer := some { n := 4 }, failures := 1 }], nextToken := 9 }"),
        ("O.State|repr|*|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9|1024", "{ wanted := [{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, first := 1, last := 2 }, { slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 none }, first := 4, last := 5 }, { slot := { tag := SyncCore.Outbox.Tag.cloudRemove, key := SyncCore.Outbox.EntryKey.peer 7 }, first := 6, last := 6 }], running := [{ token := { n := 1 }, entry := { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, first := 1, last := 2 }, failures := 0, stage := SyncCore.Outbox.Stage.request, request := { n := 1 } }, { token := { n := 2 }, entry := { slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 none }, first := 4, last := 5 }, failures := 1, stage := SyncCore.Outbox.Stage.committing, request := { n := 3 } }, { token := { n := 4 }, entry := { slot := { tag := SyncCore.Outbox.Tag.cloudRemove, key := SyncCore.Outbox.EntryKey.peer 7 }, first := 6, last := 6 }, failures := 2, stage := SyncCore.Outbox.Stage.request, request := { n := 4 } }], waiting := [{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, timer := some { n := 1 }, failures := 2 }, { slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 (some 4) }, timer := none, failures := 0 }, { slot := { tag := SyncCore.Outbox.Tag.installedStickers, key := SyncCore.Outbox.EntryKey.language 5 }, timer := some { n := 4 }, failures := 1 }], nextToken := 9 }"),
        ("O.State|repr|*|-^-^-^0|0", "{ wanted := [], running := [], waiting := [], nextToken := 0 }"),
        ("O.State|repr|*|-^-^-^0|1024", "{ wanted := [], running := [], waiting := [], nextToken := 0 }"),
        ("O.State|repr|*|pinned@g/1/2^1;pinned@g/1/2;0;request;1^pinned@g;1;2^1|0", "{ wanted := [{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, first := 1, last := 2 }], running := [{ token := { n := 1 }, entry := { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, first := 1, last := 2 }, failures := 0, stage := SyncCore.Outbox.Stage.request, request := { n := 1 } }], waiting := [{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, timer := some { n := 1 }, failures := 2 }], nextToken := 1 }"),
        ("O.State|repr|*|pinned@g/1/2^1;pinned@g/1/2;0;request;1^pinned@g;1;2^1|1024", "{ wanted := [{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, first := 1, last := 2 }], running := [{ token := { n := 1 }, entry := { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, first := 1, last := 2 }, failures := 0, stage := SyncCore.Outbox.Stage.request, request := { n := 1 } }], waiting := [{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, timer := some { n := 1 }, failures := 2 }], nextToken := 1 }"),
        ("O.State|eq|*|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9", "111111"),
        ("O.State|eq|*|-^-^-^0|-^-^-^0", "111111"),
        ("O.State|eq|*|pinned@g/1/2^1;pinned@g/1/2;0;request;1^pinned@g;1;2^1|pinned@g/1/2^1;pinned@g/1/2;0;request;1^pinned@g;1;2^1", "111111"),
        ("O.State|eq|*|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9|pinned@g/1/2^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9", "000011"),
        ("O.State|eq|*|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/7^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9", "000011"),
        ("O.State|eq|*|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9", "000011"),
        ("O.State|eq|*|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2^9", "000011"),
        ("O.State|eq|*|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^10", "000011"),
        ("O.State|eq|*|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9|-^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9", "000011"),
        ("O.State|eq|*|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^-^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9", "000011"),
        ("O.State|eq|*|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^-^9", "000011"),
        ("O.State|eq|*|-^-^-^0|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9", "000011"),
        ("O.State|eq|*|pinned@g/1/2^1;pinned@g/1/2;0;request;1^pinned@g;1;2^1|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9", "000011"),
    ]),
    ("step3_outbox_step_results", &[
        ("O.Stepped|zero|*", "{ state := { wanted := [], running := [], waiting := [], nextToken := 0 }, effects := #[] }"),
        ("O.Stepped|repr|*|-^-^-^0#add:pinned@g:1:2:0|0", "{ state := { wanted := [{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, first := 1, last := 2 }], running := [], waiting := [{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, timer := some { n := 0 }, failures := 0 }], nextToken := 1 }, effects := #[SyncCore.Outbox.Effect.startTimer { n := 0 } 2000] }"),
        ("O.Stepped|repr|*|-^-^-^0#add:pinned@g:1:2:0|1024", "{ state := { wanted := [{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, first := 1, last := 2 }], running := [], waiting := [{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.global }, timer := some { n := 0 }, failures := 0 }], nextToken := 1 }, effects := #[SyncCore.Outbox.Effect.startTimer { n := 0 } 2000] }"),
        ("O.Stepped|repr|*|-^-^-^0#add:drafts@t.3.-:4:5:0|0", "{ state := { wanted := [{ slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 none }, first := 4, last := 5 }], running := [], waiting := [{ slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 none }, timer := some { n := 0 }, failures := 0 }], nextToken := 1 }, effects := #[SyncCore.Outbox.Effect.startTimer { n := 0 } 2000] }"),
        ("O.Stepped|repr|*|-^-^-^0#add:drafts@t.3.-:4:5:0|1024", "{ state := { wanted := [{ slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 none }, first := 4, last := 5 }], running := [], waiting := [{ slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 none }, timer := some { n := 0 }, failures := 0 }], nextToken := 1 }, effects := #[SyncCore.Outbox.Effect.startTimer { n := 0 } 2000] }"),
        ("O.Stepped|repr|*|-^-^-^0#timer:1|0", "{ state := { wanted := [], running := [], waiting := [], nextToken := 0 }, effects := #[] }"),
        ("O.Stepped|repr|*|-^-^-^0#timer:1|1024", "{ state := { wanted := [], running := [], waiting := [], nextToken := 0 }, effects := #[] }"),
        ("O.Stepped|repr|*|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9#rm:pinned@g|0", "{ state := { wanted := [{ slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 none }, first := 4, last := 5 }, { slot := { tag := SyncCore.Outbox.Tag.cloudRemove, key := SyncCore.Outbox.EntryKey.peer 7 }, first := 6, last := 6 }], running := [{ token := { n := 2 }, entry := { slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 none }, first := 4, last := 5 }, failures := 1, stage := SyncCore.Outbox.Stage.committing, request := { n := 3 } }, { token := { n := 4 }, entry := { slot := { tag := SyncCore.Outbox.Tag.cloudRemove, key := SyncCore.Outbox.EntryKey.peer 7 }, first := 6, last := 6 }, failures := 2, stage := SyncCore.Outbox.Stage.request, request := { n := 4 } }], waiting := [{ slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 (some 4) }, timer := none, failures := 0 }, { slot := { tag := SyncCore.Outbox.Tag.installedStickers, key := SyncCore.Outbox.EntryKey.language 5 }, timer := some { n := 4 }, failures := 1 }], nextToken := 9 }, effects := #[SyncCore.Outbox.Effect.cancel { n := 1 }] }"),
        ("O.Stepped|repr|*|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9#rm:pinned@g|1024", "{ state := { wanted := [{ slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 none }, first := 4, last := 5 }, { slot := { tag := SyncCore.Outbox.Tag.cloudRemove, key := SyncCore.Outbox.EntryKey.peer 7 }, first := 6, last := 6 }], running := [{ token := { n := 2 }, entry := { slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 none }, first := 4, last := 5 }, failures := 1, stage := SyncCore.Outbox.Stage.committing, request := { n := 3 } }, { token := { n := 4 }, entry := { slot := { tag := SyncCore.Outbox.Tag.cloudRemove, key := SyncCore.Outbox.EntryKey.peer 7 }, first := 6, last := 6 }, failures := 2, stage := SyncCore.Outbox.Stage.request, request := { n := 4 } }], waiting := [{ slot := { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 3 (some 4) }, timer := none, failures := 0 }, { slot := { tag := SyncCore.Outbox.Tag.installedStickers, key := SyncCore.Outbox.EntryKey.language 5 }, timer := some { n := 4 }, failures := 1 }], nextToken := 9 }, effects := #[SyncCore.Outbox.Effect.cancel { n := 1 }] }"),
        ("O.Stepped|eq|*|-^-^-^0#add:pinned@g:1:2:0|-^-^-^0#add:pinned@g:1:2:0", "111111"),
        ("O.Stepped|eq|*|-^-^-^0#add:drafts@t.3.-:4:5:0|-^-^-^0#add:drafts@t.3.-:4:5:0", "111111"),
        ("O.Stepped|eq|*|-^-^-^0#timer:1|-^-^-^0#timer:1", "111111"),
        ("O.Stepped|eq|*|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9#rm:pinned@g|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9#rm:pinned@g", "111111"),
        ("O.Stepped|eq|*|-^-^-^0#add:pinned@g:1:2:0|-^-^-^0#add:drafts@t.3.-:4:5:0", "000011"),
        ("O.Stepped|eq|*|-^-^-^0#add:drafts@t.3.-:4:5:0|-^-^-^0#timer:1", "000011"),
        ("O.Stepped|eq|*|-^-^-^0#timer:1|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9#rm:pinned@g", "000011"),
        ("O.Stepped|eq|*|pinned@g/1/2&drafts@t.3.-/4/5&cloud@p.7/6/6^1;pinned@g/1/2;0;request;1&2;drafts@t.3.-/4/5;1;committing;3&4;cloud@p.7/6/6;2;request;4^pinned@g;1;2&drafts@t.3.4;-;0&stickers@l.5;4;1^9#rm:pinned@g|-^-^-^0#add:pinned@g:1:2:0", "000011"),
        ("O.Stepped|eq|*|-^-^-^0#add:pinned@g:1:2:0|-^-^-^0#add:pinned@g:1:3:0", "000011"),
        ("O.Stepped|eq|*|-^-^-^0#timer:1|-^-^-^1#timer:1", "000011"),
    ]),
    ("step3_priority_machine_states", &[
        ("P.State|zero|*", "{ policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 10000 }, phase := SyncCore.Priority.Status.catchingUp, committed := false, known := false, firstPage := [], holeAbove := false, pending := [], held := false, timer := none, nextToken := 0 }"),
        ("P.State|repr|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|0", "{ policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 10000 }, phase := SyncCore.Priority.Status.catchingUp, committed := true, known := true, firstPage := [{ id := 1 }, { id := 2 }, { id := 3 }], holeAbove := false, pending := [{ id := 2 }], held := true, timer := some { n := 4 }, nextToken := 7 }"),
        ("P.State|repr|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|1024", "{ policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 10000 }, phase := SyncCore.Priority.Status.catchingUp, committed := true, known := true, firstPage := [{ id := 1 }, { id := 2 }, { id := 3 }], holeAbove := false, pending := [{ id := 2 }], held := true, timer := some { n := 4 }, nextToken := 7 }"),
        ("P.State|repr|*|ext.0;idle;0;0;-;0;-;0;-;0|0", "{ policy := { kind := SyncCore.Priority.PolicyKind.notificationExtension, capMillis := 0 }, phase := SyncCore.Priority.Status.idle, committed := false, known := false, firstPage := [], holeAbove := false, pending := [], held := false, timer := none, nextToken := 0 }"),
        ("P.State|repr|*|ext.0;idle;0;0;-;0;-;0;-;0|1024", "{ policy := { kind := SyncCore.Priority.PolicyKind.notificationExtension, capMillis := 0 }, phase := SyncCore.Priority.Status.idle, committed := false, known := false, firstPage := [], holeAbove := false, pending := [], held := false, timer := none, nextToken := 0 }"),
        ("P.State|repr|*|main.1;current;0;0;5;1;5;0;-;1|0", "{ policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 1 }, phase := SyncCore.Priority.Status.chatListCurrent, committed := false, known := false, firstPage := [{ id := 5 }], holeAbove := true, pending := [{ id := 5 }], held := false, timer := none, nextToken := 1 }"),
        ("P.State|repr|*|main.1;current;0;0;5;1;5;0;-;1|1024", "{ policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 1 }, phase := SyncCore.Priority.Status.chatListCurrent, committed := false, known := false, firstPage := [{ id := 5 }], holeAbove := true, pending := [{ id := 5 }], held := false, timer := none, nextToken := 1 }"),
        ("P.State|eq|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|main.10000;catching;1;1;1,2,3;0;2;1;4;7", "111111"),
        ("P.State|eq|*|ext.0;idle;0;0;-;0;-;0;-;0|ext.0;idle;0;0;-;0;-;0;-;0", "111111"),
        ("P.State|eq|*|main.1;current;0;0;5;1;5;0;-;1|main.1;current;0;0;5;1;5;0;-;1", "111111"),
        ("P.State|eq|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|ext.10000;catching;1;1;1,2,3;0;2;1;4;7", "000011"),
        ("P.State|eq|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|main.9999;catching;1;1;1,2,3;0;2;1;4;7", "000011"),
        ("P.State|eq|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|main.10000;idle;1;1;1,2,3;0;2;1;4;7", "000011"),
        ("P.State|eq|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|main.10000;current;1;1;1,2,3;0;2;1;4;7", "000011"),
        ("P.State|eq|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|main.10000;catching;0;1;1,2,3;0;2;1;4;7", "000011"),
        ("P.State|eq|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|main.10000;catching;1;0;1,2,3;0;2;1;4;7", "000011"),
        ("P.State|eq|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|main.10000;catching;1;1;1,2;0;2;1;4;7", "000011"),
        ("P.State|eq|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|main.10000;catching;1;1;1,2,4;0;2;1;4;7", "000011"),
        ("P.State|eq|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|main.10000;catching;1;1;-;0;2;1;4;7", "000011"),
        ("P.State|eq|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|main.10000;catching;1;1;1,2,3;1;2;1;4;7", "000011"),
        ("P.State|eq|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|main.10000;catching;1;1;1,2,3;0;3;1;4;7", "000011"),
        ("P.State|eq|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|main.10000;catching;1;1;1,2,3;0;-;1;4;7", "000011"),
        ("P.State|eq|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|main.10000;catching;1;1;1,2,3;0;2;0;4;7", "000011"),
        ("P.State|eq|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|main.10000;catching;1;1;1,2,3;0;2;1;-;7", "000011"),
        ("P.State|eq|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|main.10000;catching;1;1;1,2,3;0;2;1;5;7", "000011"),
        ("P.State|eq|*|main.10000;catching;1;1;1,2,3;0;2;1;4;7|main.10000;catching;1;1;1,2,3;0;2;1;4;8", "000011"),
        ("P.State|eq|*|ext.0;idle;0;0;-;0;-;0;-;0|main.10000;catching;1;1;1,2,3;0;2;1;4;7", "000011"),
        ("P.State|eq|*|main.1;current;0;0;5;1;5;0;-;1|main.10000;catching;1;1;1,2,3;0;2;1;4;7", "000011"),
    ]),
    ("step3_priority_step_results", &[
        ("P.Stepped|zero|*", "{ state := { policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 10000 }, phase := SyncCore.Priority.Status.catchingUp, committed := false, known := false, firstPage := [], holeAbove := false, pending := [], held := false, timer := none, nextToken := 0 }, effects := #[] }"),
        ("P.Stepped|repr|*|main.10000;idle;0;0;-;0;-;0;-;0#start|0", "{ state := { policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 10000 }, phase := SyncCore.Priority.Status.catchingUp, committed := false, known := false, firstPage := [], holeAbove := false, pending := [], held := true, timer := some { n := 0 }, nextToken := 1 }, effects := #[SyncCore.Priority.Effect.status (SyncCore.Priority.Status.catchingUp), SyncCore.Priority.Effect.hold (SyncCore.Priority.Class.background), SyncCore.Priority.Effect.startTimer { n := 0 } 10000] }"),
        ("P.Stepped|repr|*|main.10000;idle;0;0;-;0;-;0;-;0#start|1024", "{ state := { policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 10000 }, phase := SyncCore.Priority.Status.catchingUp, committed := false, known := false, firstPage := [], holeAbove := false, pending := [], held := true, timer := some { n := 0 }, nextToken := 1 }, effects := #[SyncCore.Priority.Effect.status (SyncCore.Priority.Status.catchingUp), SyncCore.Priority.Effect.hold (SyncCore.Priority.Class.background), SyncCore.Priority.Effect.startTimer { n := 0 } 10000] }"),
        ("P.Stepped|repr|*|main.10000;catching;0;0;-;0;-;1;0;1#idle|0", "{ state := { policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 10000 }, phase := SyncCore.Priority.Status.idle, committed := true, known := false, firstPage := [], holeAbove := false, pending := [], held := false, timer := none, nextToken := 1 }, effects := #[SyncCore.Priority.Effect.status (SyncCore.Priority.Status.idle), SyncCore.Priority.Effect.release (SyncCore.Priority.Class.background) false] }"),
        ("P.Stepped|repr|*|main.10000;catching;0;0;-;0;-;1;0;1#idle|1024", "{ state := { policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 10000 }, phase := SyncCore.Priority.Status.idle, committed := true, known := false, firstPage := [], holeAbove := false, pending := [], held := false, timer := none, nextToken := 1 }, effects := #[SyncCore.Priority.Effect.status (SyncCore.Priority.Status.idle), SyncCore.Priority.Effect.release (SyncCore.Priority.Class.background) false] }"),
        ("P.Stepped|repr|*|main.10000;idle;0;0;-;0;-;0;-;0#idle|0", "{ state := { policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 10000 }, phase := SyncCore.Priority.Status.idle, committed := true, known := false, firstPage := [], holeAbove := false, pending := [], held := false, timer := none, nextToken := 0 }, effects := #[] }"),
        ("P.Stepped|repr|*|main.10000;idle;0;0;-;0;-;0;-;0#idle|1024", "{ state := { policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 10000 }, phase := SyncCore.Priority.Status.idle, committed := true, known := false, firstPage := [], holeAbove := false, pending := [], held := false, timer := none, nextToken := 0 }, effects := #[] }"),
        ("P.Stepped|repr|*|main.10000;catching;1;1;1;0;-;1;0;1#end|0", "{ state := { policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 10000 }, phase := SyncCore.Priority.Status.chatListCurrent, committed := true, known := true, firstPage := [{ id := 1 }], holeAbove := false, pending := [], held := false, timer := none, nextToken := 1 }, effects := #[SyncCore.Priority.Effect.status (SyncCore.Priority.Status.chatListCurrent), SyncCore.Priority.Effect.release (SyncCore.Priority.Class.background) false] }"),
        ("P.Stepped|repr|*|main.10000;catching;1;1;1;0;-;1;0;1#end|1024", "{ state := { policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 10000 }, phase := SyncCore.Priority.Status.chatListCurrent, committed := true, known := true, firstPage := [{ id := 1 }], holeAbove := false, pending := [], held := false, timer := none, nextToken := 1 }, effects := #[SyncCore.Priority.Effect.status (SyncCore.Priority.Status.chatListCurrent), SyncCore.Priority.Effect.release (SyncCore.Priority.Class.background) false] }"),
        ("P.Stepped|eq|*|main.10000;idle;0;0;-;0;-;0;-;0#start|main.10000;idle;0;0;-;0;-;0;-;0#start", "111111"),
        ("P.Stepped|eq|*|main.10000;catching;0;0;-;0;-;1;0;1#idle|main.10000;catching;0;0;-;0;-;1;0;1#idle", "111111"),
        ("P.Stepped|eq|*|main.10000;idle;0;0;-;0;-;0;-;0#idle|main.10000;idle;0;0;-;0;-;0;-;0#idle", "111111"),
        ("P.Stepped|eq|*|main.10000;catching;1;1;1;0;-;1;0;1#end|main.10000;catching;1;1;1;0;-;1;0;1#end", "111111"),
        ("P.Stepped|eq|*|main.10000;idle;0;0;-;0;-;0;-;0#start|main.10000;catching;0;0;-;0;-;1;0;1#idle", "000011"),
        ("P.Stepped|eq|*|main.10000;catching;0;0;-;0;-;1;0;1#idle|main.10000;idle;0;0;-;0;-;0;-;0#idle", "000011"),
        ("P.Stepped|eq|*|main.10000;idle;0;0;-;0;-;0;-;0#idle|main.10000;catching;1;1;1;0;-;1;0;1#end", "000011"),
        ("P.Stepped|eq|*|main.10000;catching;1;1;1;0;-;1;0;1#end|main.10000;idle;0;0;-;0;-;0;-;0#start", "000011"),
        ("P.Stepped|eq|*|main.10000;idle;0;0;-;0;-;0;-;0#start|main.10000;idle;0;0;-;0;-;0;-;1#start", "000011"),
        ("P.Stepped|eq|*|main.10000;catching;0;0;-;0;-;1;0;1#idle|main.10000;catching;0;0;-;0;-;1;2;3#idle", "000011"),
        ("P.Stepped|eq|*|main.10000;idle;0;0;-;0;-;0;-;0#start|main.9;idle;0;0;-;0;-;0;-;0#start", "000011"),
    ]),
    ("step3_start_gate_rules", &[
        ("S.BeforeStart|repr|*|runs|0", "SyncCore.One.BeforeStart.runs"),
        ("S.BeforeStart|repr|*|runs|1024", "(SyncCore.One.BeforeStart.runs)"),
        ("S.BeforeStart|repr|*|dropped|0", "SyncCore.One.BeforeStart.dropped"),
        ("S.BeforeStart|repr|*|dropped|1024", "(SyncCore.One.BeforeStart.dropped)"),
        ("S.BeforeStart|repr|*|kept|0", "SyncCore.One.BeforeStart.kept"),
        ("S.BeforeStart|repr|*|kept|1024", "(SyncCore.One.BeforeStart.kept)"),
        ("S.BeforeStart|eq|*|runs|runs", "111"),
        ("S.BeforeStart|eq|*|dropped|dropped", "111"),
        ("S.BeforeStart|eq|*|kept|kept", "111"),
        ("S.BeforeStart|eq|*|runs|dropped", "001"),
        ("S.BeforeStart|eq|*|dropped|kept", "001"),
        ("S.BeforeStart|eq|*|kept|runs", "001"),
        ("S.BeforeStart|tag|*|runs", "0 runs"),
        ("S.BeforeStart|tag|*|dropped", "1 dropped"),
        ("S.BeforeStart|tag|*|kept", "2 kept"),
    ]),
    ("step3_hold_rule_constructors", &[
        ("S.HoldRule|tag|*|consumed", "0 consumed { config := { kind := SyncCore.Account.PolicyKind.mainApp, gapWaitMillis := 70, channelLimit := 37, capMillis := 100, refreshScalePerMille := 1000 }, clock := { wall := 0, up := 0, connected := 0 }, sync := { account := { policy := { gapWaitMillis := 70, kind := SyncCore.Account.PolicyKind.mainApp }, stored := none, queue := [], status := SyncCore.SyncStatus.catchingUp, nextToken := 0, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }, channels := { policy := { limit := 37, kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [], accountAsked := [], nextToken := 0 }, chatList := { wanted := [], running := none, waiting := [], nextToken := 0 }, history := { wanted := [], running := [], waiting := [], paused := [], nextToken := 0 }, topicList := { wanted := [], running := [], waiting := [], nextToken := 0 }, readState := { wanted := [], running := [], waiting := [], nextToken := 0 }, outbox := { wanted := [], running := [], waiting := [], nextToken := 0 }, priority := { policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 100 }, phase := SyncCore.Priority.Status.catchingUp, committed := false, known := false, firstPage := [], holeAbove := false, pending := [], held := false, timer := none, nextToken := 0 }, refs := { wanted := [], running := [], waiting := [], nextToken := 0 }, counters := { visible := [], arriving := [], asked := [], ended := [], unsettled := [], wanted := [], running := [], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := none, capTimer := none, nextToken := 0 }, refresh := { entries := [{ entry := SyncCore.Refresh.Entry.appConfiguration, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.termsOfService, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.appUpdate, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.promoData, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.contactBirthdays, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.globalNotificationSettings, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.archiveStats, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.suggestedChatListFilters, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.joinedCommunities, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.availableReactions, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.attachMenuBots, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.messageEffects, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.recentReactions, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.topReactions, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.defaultTagReactions, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.recentStatusEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.featuredStatusEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.featuredChannelStatusEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.uniqueStarGifts, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.profilePhotoEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.groupPhotoEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.backgroundIconEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.disabledChannelStatusEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.greetingStickers, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.premiumStickers, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.allPremiumStickers, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.animatedEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.animatedEmojiAnimations, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.genericEmojiEffects, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.iconStatusEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.iconChannelStatusEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.iconTopicEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.emojiGroups, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.emojiStatusGroups, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.emojiProfilePhotoGroups, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.emojiStickerGroups, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.notificationSounds, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.peerColors, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.peerProfileColors, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.starGifts, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.savedMusicIds, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.emojiGame, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.cloudAITextStyles, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.premiumPromo, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.autodownloadSettings, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.webBrowserSettings, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.chatThemes, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.cloudTheme, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.transcriptionModels, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.recentInlineBots, due := false, inFlight := none, failures := 0, timer := none, expired := false }], held := true, launched := false, nextToken := 0 } }, glue := { pending := [], launched := false, launchHold := false, accountCatchingUp := true, resumeHold := false, refreshEnabled := false, refreshLaunched := false, kept := { history := [], readStates := [], refs := [], outbox := [], waitingForIdle := [], channelEffects := [] }, started := false, beforeStart := [], startReadAsked := false, askedOwed := [], paced := [], page := { known := false, store := [], named := [], tops := [], channels := [], lastPending := [], inChain := false, generation := 0, holeAbove := false }, timers := [], timerSeq := 0, connectedNow := false, resumeUntil := none, holdStart := 0, delayOf := [], lastWake := (none, none) } }"),
        ("S.HoldRule|tag|*|pass", "1 pass { config := { kind := SyncCore.Account.PolicyKind.mainApp, gapWaitMillis := 70, channelLimit := 37, capMillis := 100, refreshScalePerMille := 1000 }, clock := { wall := 0, up := 0, connected := 0 }, sync := { account := { policy := { gapWaitMillis := 70, kind := SyncCore.Account.PolicyKind.mainApp }, stored := none, queue := [], status := SyncCore.SyncStatus.catchingUp, nextToken := 0, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }, channels := { policy := { limit := 37, kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [], accountAsked := [], nextToken := 0 }, chatList := { wanted := [], running := none, waiting := [], nextToken := 0 }, history := { wanted := [], running := [], waiting := [], paused := [], nextToken := 0 }, topicList := { wanted := [], running := [], waiting := [], nextToken := 0 }, readState := { wanted := [], running := [], waiting := [], nextToken := 0 }, outbox := { wanted := [], running := [], waiting := [], nextToken := 0 }, priority := { policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 100 }, phase := SyncCore.Priority.Status.catchingUp, committed := false, known := false, firstPage := [], holeAbove := false, pending := [], held := false, timer := none, nextToken := 0 }, refs := { wanted := [], running := [], waiting := [], nextToken := 0 }, counters := { visible := [], arriving := [], asked := [], ended := [], unsettled := [], wanted := [], running := [], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := none, capTimer := none, nextToken := 0 }, refresh := { entries := [{ entry := SyncCore.Refresh.Entry.appConfiguration, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.termsOfService, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.appUpdate, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.promoData, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.contactBirthdays, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.globalNotificationSettings, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.archiveStats, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.suggestedChatListFilters, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.joinedCommunities, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.availableReactions, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.attachMenuBots, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.messageEffects, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.recentReactions, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.topReactions, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.defaultTagReactions, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.recentStatusEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.featuredStatusEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.featuredChannelStatusEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.uniqueStarGifts, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.profilePhotoEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.groupPhotoEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.backgroundIconEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.disabledChannelStatusEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.greetingStickers, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.premiumStickers, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.allPremiumStickers, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.animatedEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.animatedEmojiAnimations, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.genericEmojiEffects, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.iconStatusEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.iconChannelStatusEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.iconTopicEmoji, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.emojiGroups, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.emojiStatusGroups, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.emojiProfilePhotoGroups, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.emojiStickerGroups, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.notificationSounds, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.peerColors, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.peerProfileColors, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.starGifts, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.savedMusicIds, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.emojiGame, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.cloudAITextStyles, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.premiumPromo, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.autodownloadSettings, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.webBrowserSettings, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.chatThemes, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.cloudTheme, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.transcriptionModels, due := false, inFlight := none, failures := 0, timer := none, expired := false }, { entry := SyncCore.Refresh.Entry.recentInlineBots, due := false, inFlight := none, failures := 0, timer := none, expired := false }], held := true, launched := false, nextToken := 0 } }, glue := { pending := [], launched := false, launchHold := false, accountCatchingUp := true, resumeHold := false, refreshEnabled := false, refreshLaunched := false, kept := { history := [], readStates := [], refs := [], outbox := [], waitingForIdle := [], channelEffects := [] }, started := false, beforeStart := [], startReadAsked := false, askedOwed := [], paced := [], page := { known := false, store := [], named := [], tops := [], channels := [], lastPending := [], inChain := false, generation := 0, holeAbove := false }, timers := [], timerSeq := 0, connectedNow := false, resumeUntil := none, holdStart := 0, delayOf := [], lastWake := (none, none) } }"),
    ]),
];

fn expand(rows: Rows) -> Vec<(String, &'static str)> {
    let mut expanded = Vec::new();
    for (input, observed) in rows {
        if input.contains("|*|") {
            for variant in ["|v|", "|l|"] {
                expanded.push((input.replacen("|*|", variant, 1), *observed));
            }
        } else {
            expanded.push((input.to_string(), *observed));
        }
    }
    expanded
}

fn observed() -> &'static [String] {
    static OBSERVED: OnceLock<Vec<String>> = OnceLock::new();
    OBSERVED.get_or_init(|| {
        let inputs: Vec<String> = CASES
            .iter()
            .flat_map(|(_, rows)| expand(rows))
            .map(|(input, _)| input)
            .collect();
        let borrowed: Vec<&str> = inputs.iter().map(String::as_str).collect();
        common::run("Step3Derived", &borrowed)
    })
}

fn check(name: &str) {
    let mut offset = 0;
    for (case, rows) in CASES {
        let expanded = expand(rows);
        if *case == name {
            let actual = &observed()[offset..offset + expanded.len()];
            for ((input, expected), actual) in expanded.iter().zip(actual) {
                assert_eq!(actual, expected, "{input}");
            }
            return;
        }
        offset += expanded.len();
    }
    panic!("unknown case {name}");
}

#[test]
fn step3_account_operations() {
    check("step3_account_operations");
}

#[test]
fn step3_account_commit_continuations() {
    check("step3_account_commit_continuations");
}

#[test]
fn step3_account_running_states() {
    check("step3_account_running_states");
}

#[test]
fn step3_account_channel_reset_waits() {
    check("step3_account_channel_reset_waits");
}

#[test]
fn step3_account_queue_entries() {
    check("step3_account_queue_entries");
}

#[test]
fn step3_account_machine_states() {
    check("step3_account_machine_states");
}

#[test]
fn step3_account_step_results() {
    check("step3_account_step_results");
}

#[test]
fn step3_channel_commit_continuations() {
    check("step3_channel_commit_continuations");
}

#[test]
fn step3_channel_running_states() {
    check("step3_channel_running_states");
}

#[test]
fn step3_channel_slots() {
    check("step3_channel_slots");
}

#[test]
fn step3_channel_machine_states() {
    check("step3_channel_machine_states");
}

#[test]
fn step3_channel_sequenced_records() {
    check("step3_channel_sequenced_records");
}

#[test]
fn step3_channel_step_results() {
    check("step3_channel_step_results");
}

#[test]
fn step3_counter_wants() {
    check("step3_counter_wants");
}

#[test]
fn step3_counter_slots() {
    check("step3_counter_slots");
}

#[test]
fn step3_counter_stages() {
    check("step3_counter_stages");
}

#[test]
fn step3_counter_operations() {
    check("step3_counter_operations");
}

#[test]
fn step3_counter_waiting_slots() {
    check("step3_counter_waiting_slots");
}

#[test]
fn step3_counter_machine_states() {
    check("step3_counter_machine_states");
}

#[test]
fn step3_counter_step_results() {
    check("step3_counter_step_results");
}

#[test]
fn step3_outbox_stages() {
    check("step3_outbox_stages");
}

#[test]
fn step3_outbox_operations() {
    check("step3_outbox_operations");
}

#[test]
fn step3_outbox_waiting_slots() {
    check("step3_outbox_waiting_slots");
}

#[test]
fn step3_outbox_machine_states() {
    check("step3_outbox_machine_states");
}

#[test]
fn step3_outbox_step_results() {
    check("step3_outbox_step_results");
}

#[test]
fn step3_priority_machine_states() {
    check("step3_priority_machine_states");
}

#[test]
fn step3_priority_step_results() {
    check("step3_priority_step_results");
}

#[test]
fn step3_start_gate_rules() {
    check("step3_start_gate_rules");
}

#[test]
fn step3_hold_rule_constructors() {
    check("step3_hold_rule_constructors");
}
