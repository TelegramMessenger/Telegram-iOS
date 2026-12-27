mod common;

#[test]
fn outbox_tag_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Outbox",
        &[
            "eq:Outbox.Tag:5:5",
            "repr:Outbox.Tag:5:5",
            "argument:Outbox.Tag:5:5",
            "match:Outbox.Tag:5:5",
            "default:Outbox.Tag:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18",
        concat!(
            "SyncCore.Outbox.Tag.pinnedChats | SyncCore.Outbox.Tag.pinnedSavedChats | ",
            "SyncCore.Outbox.Tag.groupedPeers | SyncCore.Outbox.Tag.installedStickers | ",
            "SyncCore.Outbox.Tag.installedMasks | SyncCore.Outbox.Tag.installedEmoji | ",
            "SyncCore.Outbox.Tag.featuredSeen | SyncCore.Outbox.Tag.savedStickers | ",
            "SyncCore.Outbox.Tag.savedGifs | SyncCore.Outbox.Tag.recentStickers | ",
            "SyncCore.Outbox.Tag.consumeContents | SyncCore.Outbox.Tag.drafts | ",
            "SyncCore.Outbox.Tag.cloudRemove | SyncCore.Outbox.Tag.viewedStories | ",
            "SyncCore.Outbox.Tag.chatListFilters | SyncCore.Outbox.Tag.appLog | ",
            "SyncCore.Outbox.Tag.peerStories | SyncCore.Outbox.Tag.localization | ",
            "SyncCore.Outbox.Tag.emojiKeywords"
        ),
        concat!(
            "(SyncCore.Outbox.Tag.pinnedChats) | (SyncCore.Outbox.Tag.pinnedSavedChats) | ",
            "(SyncCore.Outbox.Tag.groupedPeers) | (SyncCore.Outbox.Tag.installedStickers) | ",
            "(SyncCore.Outbox.Tag.installedMasks) | (SyncCore.Outbox.Tag.installedEmoji) | ",
            "(SyncCore.Outbox.Tag.featuredSeen) | (SyncCore.Outbox.Tag.savedStickers) | ",
            "(SyncCore.Outbox.Tag.savedGifs) | (SyncCore.Outbox.Tag.recentStickers) | ",
            "(SyncCore.Outbox.Tag.consumeContents) | (SyncCore.Outbox.Tag.drafts) | ",
            "(SyncCore.Outbox.Tag.cloudRemove) | (SyncCore.Outbox.Tag.viewedStories) | ",
            "(SyncCore.Outbox.Tag.chatListFilters) | (SyncCore.Outbox.Tag.appLog) | ",
            "(SyncCore.Outbox.Tag.peerStories) | (SyncCore.Outbox.Tag.localization) | ",
            "(SyncCore.Outbox.Tag.emojiKeywords)"
        ),
        concat!(
            "pinnedChats,pinnedSavedChats,groupedPeers,installedStickers,installedMasks,",
            "installedEmoji,featuredSeen,savedStickers,savedGifs,recentStickers,",
            "consumeContents,drafts,cloudRemove,viewedStories,chatListFilters,appLog,",
            "peerStories,localization,emojiKeywords"
        ),
        "SyncCore.Outbox.Tag.pinnedChats | SyncCore.Outbox.Tag.pinnedChats",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn outbox_key_kind_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Outbox",
        &[
            "eq:Outbox.KeyKind:5:5",
            "repr:Outbox.KeyKind:5:5",
            "argument:Outbox.KeyKind:5:5",
            "match:Outbox.KeyKind:5:5",
            "default:Outbox.KeyKind:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "SyncCore.Outbox.KeyKind.global | SyncCore.Outbox.KeyKind.peer | ",
            "SyncCore.Outbox.KeyKind.thread | SyncCore.Outbox.KeyKind.folder | ",
            "SyncCore.Outbox.KeyKind.language"
        ),
        concat!(
            "(SyncCore.Outbox.KeyKind.global) | (SyncCore.Outbox.KeyKind.peer) | ",
            "(SyncCore.Outbox.KeyKind.thread) | (SyncCore.Outbox.KeyKind.folder) | ",
            "(SyncCore.Outbox.KeyKind.language)"
        ),
        "global,peer,thread,folder,language",
        "SyncCore.Outbox.KeyKind.global | SyncCore.Outbox.KeyKind.global",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn outbox_coalescing_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Outbox",
        &[
            "eq:Outbox.Coalescing:5:5",
            "repr:Outbox.Coalescing:5:5",
            "argument:Outbox.Coalescing:5:5",
            "match:Outbox.Coalescing:5:5",
            "default:Outbox.Coalescing:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6",
        concat!(
            "SyncCore.Outbox.Coalescing.replace | ",
            "SyncCore.Outbox.Coalescing.replaceKeepBase | ",
            "SyncCore.Outbox.Coalescing.keepHighest | SyncCore.Outbox.Coalescing.union | ",
            "SyncCore.Outbox.Coalescing.append | SyncCore.Outbox.Coalescing.keepExisting | ",
            "SyncCore.Outbox.Coalescing.onePendingSync"
        ),
        concat!(
            "(SyncCore.Outbox.Coalescing.replace) | ",
            "(SyncCore.Outbox.Coalescing.replaceKeepBase) | ",
            "(SyncCore.Outbox.Coalescing.keepHighest) | (SyncCore.Outbox.Coalescing.union) | ",
            "(SyncCore.Outbox.Coalescing.append) | ",
            "(SyncCore.Outbox.Coalescing.keepExisting) | ",
            "(SyncCore.Outbox.Coalescing.onePendingSync)"
        ),
        "replace,replaceKeepBase,keepHighest,union,append,keepExisting,onePendingSync",
        "SyncCore.Outbox.Coalescing.replace | SyncCore.Outbox.Coalescing.replace",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn outbox_merge_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Outbox",
        &[
            "eq:Outbox.Merge:5:5",
            "repr:Outbox.Merge:5:5",
            "argument:Outbox.Merge:5:5",
            "match:Outbox.Merge:5:5",
            "default:Outbox.Merge:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "SyncCore.Outbox.Merge.threeWay | SyncCore.Outbox.Merge.serverWins | ",
            "SyncCore.Outbox.Merge.lastWriter | SyncCore.Outbox.Merge.fireAndForget | ",
            "SyncCore.Outbox.Merge.apply"
        ),
        concat!(
            "(SyncCore.Outbox.Merge.threeWay) | (SyncCore.Outbox.Merge.serverWins) | ",
            "(SyncCore.Outbox.Merge.lastWriter) | (SyncCore.Outbox.Merge.fireAndForget) | ",
            "(SyncCore.Outbox.Merge.apply)"
        ),
        "threeWay,serverWins,lastWriter,fireAndForget,apply",
        "SyncCore.Outbox.Merge.threeWay | SyncCore.Outbox.Merge.threeWay",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn outbox_tag_rule_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Outbox",
        &[
            "eq:Outbox.TagRule:5:5",
            "repr:Outbox.TagRule:5:5",
            "argument:Outbox.TagRule:5:5",
            "default:Outbox.TagRule:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6",
        concat!(
            "{ key := SyncCore.Outbox.KeyKind.global, ",
            "coalescing := SyncCore.Outbox.Coalescing.replace, cancelRunning := true, ",
            "delay := 8, merge := SyncCore.Outbox.Merge.threeWay, background := true } | ",
            "{ key := SyncCore.Outbox.KeyKind.global, ",
            "coalescing := SyncCore.Outbox.Coalescing.replace, cancelRunning := false, ",
            "delay := 8, merge := SyncCore.Outbox.Merge.threeWay, background := false }"
        ),
        concat!(
            "{ key := SyncCore.Outbox.KeyKind.global, ",
            "coalescing := SyncCore.Outbox.Coalescing.replace, cancelRunning := true, ",
            "delay := 8, merge := SyncCore.Outbox.Merge.threeWay, background := true } | ",
            "{ key := SyncCore.Outbox.KeyKind.global, ",
            "coalescing := SyncCore.Outbox.Coalescing.replace, cancelRunning := false, ",
            "delay := 8, merge := SyncCore.Outbox.Merge.threeWay, background := false }"
        ),
        concat!(
            "{ key := SyncCore.Outbox.KeyKind.global, ",
            "coalescing := SyncCore.Outbox.Coalescing.replace, cancelRunning := false, ",
            "delay := 0, merge := SyncCore.Outbox.Merge.threeWay, background := false } | ",
            "{ key := SyncCore.Outbox.KeyKind.global, ",
            "coalescing := SyncCore.Outbox.Coalescing.replace, cancelRunning := false, ",
            "delay := 0, merge := SyncCore.Outbox.Merge.threeWay, background := false }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn outbox_entry_key_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Outbox",
        &[
            "eq:Outbox.EntryKey:5:5",
            "repr:Outbox.EntryKey:5:5",
            "argument:Outbox.EntryKey:5:5",
            "match:Outbox.EntryKey:5:5",
            "default:Outbox.EntryKey:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10",
        concat!(
            "SyncCore.Outbox.EntryKey.global | SyncCore.Outbox.EntryKey.peer 5 | ",
            "SyncCore.Outbox.EntryKey.thread 5 (some 6) | ",
            "SyncCore.Outbox.EntryKey.thread 5 none | SyncCore.Outbox.EntryKey.folder 5 | ",
            "SyncCore.Outbox.EntryKey.language 5"
        ),
        concat!(
            "(SyncCore.Outbox.EntryKey.global) | (SyncCore.Outbox.EntryKey.peer 5) | ",
            "(SyncCore.Outbox.EntryKey.thread 5 (some 6)) | ",
            "(SyncCore.Outbox.EntryKey.thread 5 none) | ",
            "(SyncCore.Outbox.EntryKey.folder 5) | (SyncCore.Outbox.EntryKey.language 5)"
        ),
        "global,peer,thread,folder,language",
        "SyncCore.Outbox.EntryKey.global | SyncCore.Outbox.EntryKey.global",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn outbox_slot_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Outbox",
        &[
            "eq:Outbox.Slot:5:5",
            "repr:Outbox.Slot:5:5",
            "argument:Outbox.Slot:5:5",
            "default:Outbox.Slot:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        concat!(
            "{ tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.peer 6 }"
        ),
        concat!(
            "{ tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.peer 6 }"
        ),
        concat!(
            "{ tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global } | ",
            "{ tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn outbox_entry_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Outbox",
        &[
            "eq:Outbox.Entry:5:5",
            "repr:Outbox.Entry:5:5",
            "argument:Outbox.Entry:5:5",
            "default:Outbox.Entry:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        concat!(
            "{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 6, last := 7 }"
        ),
        concat!(
            "{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 6, last := 7 }"
        ),
        concat!(
            "{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 0, last := 0 } | ",
            "{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 0, last := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn outbox_answer_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Outbox",
        &[
            "eq:Outbox.Answer:5:5",
            "repr:Outbox.Answer:5:5",
            "argument:Outbox.Answer:5:5",
            "match:Outbox.Answer:5:5",
            "default:Outbox.Answer:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "SyncCore.Outbox.Answer.ok 12 | ",
            "SyncCore.Outbox.Answer.failed (SyncCore.RequestError.floodWait 5)"
        ),
        concat!(
            "(SyncCore.Outbox.Answer.ok 12) | ",
            "(SyncCore.Outbox.Answer.failed (SyncCore.RequestError.floodWait 5))"
        ),
        "ok,failed",
        concat!(
            "SyncCore.Outbox.Answer.failed (SyncCore.RequestError.transient) | ",
            "SyncCore.Outbox.Answer.failed (SyncCore.RequestError.transient)"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn outbox_plan_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Outbox",
        &[
            "eq:Outbox.Plan:5:5",
            "repr:Outbox.Plan:5:5",
            "argument:Outbox.Plan:5:5",
            "match:Outbox.Plan:5:5",
            "default:Outbox.Plan:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6",
        concat!(
            "SyncCore.Outbox.Plan.applied { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 6, last := 7 } 13 | ",
            "SyncCore.Outbox.Plan.rejected { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 6, ",
            "last := 7 } (SyncCore.RequestError.floodWait 6)"
        ),
        concat!(
            "(SyncCore.Outbox.Plan.applied { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 6, last := 7 } 13) | ",
            "(SyncCore.Outbox.Plan.rejected { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 6, ",
            "last := 7 } (SyncCore.RequestError.floodWait 6))"
        ),
        "applied,rejected",
        concat!(
            "SyncCore.Outbox.Plan.rejected { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 0, ",
            "last := 0 } (SyncCore.RequestError.transient) | ",
            "SyncCore.Outbox.Plan.rejected { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 0, ",
            "last := 0 } (SyncCore.RequestError.transient)"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn outbox_input_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Outbox",
        &[
            "eq:Outbox.Input:5:5",
            "repr:Outbox.Input:5:5",
            "argument:Outbox.Input:5:5",
            "match:Outbox.Input:5:5",
            "default:Outbox.Input:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12",
        concat!(
            "SyncCore.Outbox.Input.added { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 6, last := 7 } true | ",
            "SyncCore.Outbox.Input.added { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 6, last := 7 } false | ",
            "SyncCore.Outbox.Input.removed { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global } | ",
            "SyncCore.Outbox.Input.answered { n := 5 } (SyncCore.Outbox.Answer.ok 13) | ",
            "SyncCore.Outbox.Input.committed { n := 5 } | ",
            "SyncCore.Outbox.Input.timerFired { n := 5 }"
        ),
        concat!(
            "(SyncCore.Outbox.Input.added { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 6, last := 7 } true) | ",
            "(SyncCore.Outbox.Input.added { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 6, last := 7 } false) | ",
            "(SyncCore.Outbox.Input.removed { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }) | ",
            "(SyncCore.Outbox.Input.answered { n := 5 } (SyncCore.Outbox.Answer.ok 13)) | ",
            "(SyncCore.Outbox.Input.committed { n := 5 }) | ",
            "(SyncCore.Outbox.Input.timerFired { n := 5 })"
        ),
        "added,removed,answered,committed,timerFired",
        concat!(
            "SyncCore.Outbox.Input.added { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 0, last := 0 } false | ",
            "SyncCore.Outbox.Input.added { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 0, last := 0 } false"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn outbox_effect_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Outbox",
        &[
            "eq:Outbox.Effect:5:5",
            "repr:Outbox.Effect:5:5",
            "argument:Outbox.Effect:5:5",
            "match:Outbox.Effect:5:5",
            "default:Outbox.Effect:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12",
        concat!(
            "SyncCore.Outbox.Effect.send { n := 5 } { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 7, last := 8 } | ",
            "SyncCore.Outbox.Effect.commit { n := 5 } { n := 6 } (SyncCore.Outbox.Plan.applied { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 8, last := 9 } 15) | ",
            "SyncCore.Outbox.Effect.startTimer { n := 5 } 6 | ",
            "SyncCore.Outbox.Effect.cancel { n := 5 }"
        ),
        concat!(
            "(SyncCore.Outbox.Effect.send { n := 5 } { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 7, last := 8 }) | ",
            "(SyncCore.Outbox.Effect.commit { n := 5 } { n := 6 } (SyncCore.Outbox.Plan.applied { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 8, last := 9 } 15)) | ",
            "(SyncCore.Outbox.Effect.startTimer { n := 5 } 6) | ",
            "(SyncCore.Outbox.Effect.cancel { n := 5 })"
        ),
        "send,commit,startTimer,cancel",
        concat!(
            "SyncCore.Outbox.Effect.send { n := 0 } { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 0, last := 0 } | ",
            "SyncCore.Outbox.Effect.send { n := 0 } { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 0, last := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn every_tag_keeps_its_queue_coalescing_delay_merge_and_background_rule() {
    let actual = common::run("Boundary2Outbox", &["rules"]);
    let expected = [concat!(
        "3,1,true,2000,0,false|0,1,true,2000,0,false|0,4,false,0,2,false|0,1,false,0,0,",
        "false|0,1,false,0,0,false|0,1,false,0,0,false|0,3,true,0,3,false|0,6,false,0,1,",
        "false|0,6,false,0,1,false|0,6,false,0,1,false|1,3,false,0,3,false|2,0,true,2000,",
        "2,false|1,4,false,0,4,false|1,2,true,0,3,false|0,1,true,0,0,false|0,4,false,",
        "30000,3,true|1,5,false,0,1,true|0,5,false,0,1,true|4,5,false,0,1,true"
    )];
    assert_eq!(actual, expected);
}
