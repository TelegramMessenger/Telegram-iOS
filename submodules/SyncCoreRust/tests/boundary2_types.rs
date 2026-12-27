mod common;

#[test]
fn user_id_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Types",
        &[
            "eq:UserId:5:5",
            "repr:UserId:5:5",
            "argument:UserId:5:5",
            "default:UserId:5:5",
        ],
    );
    let expected = [
        "0/1",
        "{ id := 5 }",
        "{ id := 5 }",
        "{ id := 0 } | { id := 0 }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn chat_id_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Types",
        &[
            "eq:ChatId:5:5",
            "repr:ChatId:5:5",
            "argument:ChatId:5:5",
            "default:ChatId:5:5",
        ],
    );
    let expected = [
        "0/1",
        "{ id := 5 }",
        "{ id := 5 }",
        "{ id := 0 } | { id := 0 }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn channel_id_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Types",
        &[
            "eq:ChannelId:5:5",
            "repr:ChannelId:5:5",
            "argument:ChannelId:5:5",
            "default:ChannelId:5:5",
        ],
    );
    let expected = [
        "0/1",
        "{ id := 5 }",
        "{ id := 5 }",
        "{ id := 0 } | { id := 0 }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn peer_id_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Types",
        &[
            "eq:PeerId:5:5",
            "repr:PeerId:5:5",
            "argument:PeerId:5:5",
            "match:PeerId:5:5",
            "default:PeerId:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5",
        concat!(
            "SyncCore.PeerId.user { id := 5 } | SyncCore.PeerId.chat { id := 5 } | ",
            "SyncCore.PeerId.channel { id := 5 }"
        ),
        concat!(
            "(SyncCore.PeerId.user { id := 5 }) | (SyncCore.PeerId.chat { id := 5 }) | ",
            "(SyncCore.PeerId.channel { id := 5 })"
        ),
        "user,chat,channel",
        "SyncCore.PeerId.user { id := 0 } | SyncCore.PeerId.user { id := 0 }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn message_id_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Types",
        &[
            "eq:MessageId:5:5",
            "repr:MessageId:5:5",
            "argument:MessageId:5:5",
            "default:MessageId:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        "{ peer := SyncCore.PeerId.user { id := 5 }, id := 6 }",
        "{ peer := SyncCore.PeerId.user { id := 5 }, id := 6 }",
        concat!(
            "{ peer := SyncCore.PeerId.user { id := 0 }, id := 0 } | ",
            "{ peer := SyncCore.PeerId.user { id := 0 }, id := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn account_state_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Types",
        &[
            "eq:AccountState:5:5",
            "repr:AccountState:5:5",
            "argument:AccountState:5:5",
            "default:AccountState:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        "{ pts := 5, qts := 6, date := 7, seq := 8 }",
        "{ pts := 5, qts := 6, date := 7, seq := 8 }",
        concat!(
            "{ pts := 0, qts := 0, date := 0, seq := 0 } | { pts := 0, qts := 0, date := 0, ",
            "seq := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn token_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Types",
        &[
            "eq:Token:5:5",
            "repr:Token:5:5",
            "argument:Token:5:5",
            "default:Token:5:5",
        ],
    );
    let expected = ["0/1", "{ n := 5 }", "{ n := 5 }", "{ n := 0 } | { n := 0 }"];
    assert_eq!(actual, expected);
}

#[test]
fn sync_status_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Types",
        &[
            "eq:SyncStatus:5:5",
            "repr:SyncStatus:5:5",
            "argument:SyncStatus:5:5",
            "match:SyncStatus:5:5",
            "default:SyncStatus:5:5",
        ],
    );
    let expected = [
        "0/1",
        "SyncCore.SyncStatus.catchingUp | SyncCore.SyncStatus.idle",
        "(SyncCore.SyncStatus.catchingUp) | (SyncCore.SyncStatus.idle)",
        "catchingUp,idle",
        "SyncCore.SyncStatus.catchingUp | SyncCore.SyncStatus.catchingUp",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn state_guard_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Types",
        &[
            "eq:StateGuard:5:5",
            "repr:StateGuard:5:5",
            "argument:StateGuard:5:5",
            "match:StateGuard:5:5",
            "default:StateGuard:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        concat!(
            "SyncCore.StateGuard.unguarded | SyncCore.StateGuard.noState | ",
            "SyncCore.StateGuard.state { pts := 5, qts := 6, date := 7, seq := 8 }"
        ),
        concat!(
            "(SyncCore.StateGuard.unguarded) | (SyncCore.StateGuard.noState) | ",
            "(SyncCore.StateGuard.state { pts := 5, qts := 6, date := 7, seq := 8 })"
        ),
        "unguarded,noState,state",
        "SyncCore.StateGuard.unguarded | SyncCore.StateGuard.unguarded",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn request_error_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Types",
        &[
            "eq:RequestError:5:5",
            "repr:RequestError:5:5",
            "argument:RequestError:5:5",
            "match:RequestError:5:5",
            "default:RequestError:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5",
        concat!(
            "SyncCore.RequestError.transient | SyncCore.RequestError.floodWait 5 | ",
            "SyncCore.RequestError.definite 5 \"s\""
        ),
        concat!(
            "(SyncCore.RequestError.transient) | (SyncCore.RequestError.floodWait 5) | ",
            "(SyncCore.RequestError.definite 5 \"s\")"
        ),
        "transient,floodWait,definite",
        "SyncCore.RequestError.transient | SyncCore.RequestError.transient",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn message_record_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Types",
        &[
            "eq:MessageRecord:5:5",
            "repr:MessageRecord:5:5",
            "argument:MessageRecord:5:5",
            "default:MessageRecord:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5",
        concat!(
            "{ key := { peer := SyncCore.PeerId.user { id := 5 }, id := 6 }, date := 6, ",
            "editDate := some 7, content := 15 } | ",
            "{ key := { peer := SyncCore.PeerId.user { id := 5 }, id := 6 }, date := 6, ",
            "editDate := none, content := 15 }"
        ),
        concat!(
            "{ key := { peer := SyncCore.PeerId.user { id := 5 }, id := 6 }, date := 6, ",
            "editDate := some 7, content := 15 } | ",
            "{ key := { peer := SyncCore.PeerId.user { id := 5 }, id := 6 }, date := 6, ",
            "editDate := none, content := 15 }"
        ),
        concat!(
            "{ key := { peer := SyncCore.PeerId.user { id := 0 }, id := 0 }, date := 0, ",
            "editDate := none, content := 0 } | ",
            "{ key := { peer := SyncCore.PeerId.user { id := 0 }, id := 0 }, date := 0, ",
            "editDate := none, content := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn update_kind_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Types",
        &[
            "eq:UpdateKind:5:5",
            "repr:UpdateKind:5:5",
            "argument:UpdateKind:5:5",
            "match:UpdateKind:5:5",
            "default:UpdateKind:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9",
        concat!(
            "SyncCore.UpdateKind.newMessage { key := { peer := SyncCore.PeerId.user { id := 5 }, ",
            "id := 6 }, date := 6, editDate := some 7, content := 15 } | ",
            "SyncCore.UpdateKind.edit { key := { peer := SyncCore.PeerId.user { id := 5 }, ",
            "id := 6 }, date := 6, editDate := some 7, content := 15 } | ",
            "SyncCore.UpdateKind.delete #[5] | SyncCore.UpdateKind.delete #[] | ",
            "SyncCore.UpdateKind.delete #[5, 6] | SyncCore.UpdateKind.webPage | ",
            "SyncCore.UpdateKind.other"
        ),
        concat!(
            "(SyncCore.UpdateKind.newMessage { key := { peer := SyncCore.PeerId.user { id := 5 }, ",
            "id := 6 }, date := 6, editDate := some 7, content := 15 }) | ",
            "(SyncCore.UpdateKind.edit { key := { peer := SyncCore.PeerId.user { id := 5 }, ",
            "id := 6 }, date := 6, editDate := some 7, content := 15 }) | ",
            "(SyncCore.UpdateKind.delete #[5]) | (SyncCore.UpdateKind.delete #[]) | ",
            "(SyncCore.UpdateKind.delete #[5, 6]) | (SyncCore.UpdateKind.webPage) | ",
            "(SyncCore.UpdateKind.other)"
        ),
        "newMessage,edit,delete,webPage,other",
        "SyncCore.UpdateKind.delete #[] | SyncCore.UpdateKind.delete #[]",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn update_record_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Types",
        &[
            "eq:UpdateRecord:5:5",
            "repr:UpdateRecord:5:5",
            "argument:UpdateRecord:5:5",
            "default:UpdateRecord:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5",
        concat!(
            "{ span := some { last := 5, count := 6 }, ",
            "kind := SyncCore.UpdateKind.newMessage { key := { peer := SyncCore.PeerId.user { id := 6 }, ",
            "id := 7 }, date := 7, editDate := some 8, content := 16 }, content := 14 } | ",
            "{ span := none, ",
            "kind := SyncCore.UpdateKind.newMessage { key := { peer := SyncCore.PeerId.user { id := 6 }, ",
            "id := 7 }, date := 7, editDate := some 8, content := 16 }, content := 14 }"
        ),
        concat!(
            "{ span := some { last := 5, count := 6 }, ",
            "kind := SyncCore.UpdateKind.newMessage { key := { peer := SyncCore.PeerId.user { id := 6 }, ",
            "id := 7 }, date := 7, editDate := some 8, content := 16 }, content := 14 } | ",
            "{ span := none, ",
            "kind := SyncCore.UpdateKind.newMessage { key := { peer := SyncCore.PeerId.user { id := 6 }, ",
            "id := 7 }, date := 7, editDate := some 8, content := 16 }, content := 14 }"
        ),
        concat!(
            "{ span := none, kind := SyncCore.UpdateKind.delete #[], content := 0 } | ",
            "{ span := none, kind := SyncCore.UpdateKind.delete #[], content := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn update_group_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Types",
        &[
            "eq:UpdateGroup:5:5",
            "repr:UpdateGroup:5:5",
            "argument:UpdateGroup:5:5",
            "match:UpdateGroup:5:5",
            "default:UpdateGroup:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27",
        concat!(
            "SyncCore.UpdateGroup.withPts #[{ span := some { last := 5, count := 6 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }] 13 | ",
            "SyncCore.UpdateGroup.withPts #[] 13 | ",
            "SyncCore.UpdateGroup.withPts #[{ span := some { last := 5, count := 6 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }, { span := none, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }] 13 | ",
            "SyncCore.UpdateGroup.withQts #[{ span := some { last := 5, count := 6 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }] 13 | ",
            "SyncCore.UpdateGroup.withQts #[] 13 | ",
            "SyncCore.UpdateGroup.withQts #[{ span := some { last := 5, count := 6 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }, { span := none, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }] 13 | ",
            "SyncCore.UpdateGroup.withSeq #[{ span := some { last := 5, count := 6 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }] { last := 6, ",
            "count := 7 } 7 15 | SyncCore.UpdateGroup.withSeq #[] { last := 6, ",
            "count := 7 } 7 15 | SyncCore.UpdateGroup.withSeq #[{ span := some { last := 5, ",
            "count := 6 }, kind := SyncCore.UpdateKind.webPage, content := 14 }, ",
            "{ span := none, kind := SyncCore.UpdateKind.webPage, ",
            "content := 14 }] { last := 6, count := 7 } 7 15 | ",
            "SyncCore.UpdateGroup.withDate #[{ span := some { last := 5, count := 6 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }] 6 14 | ",
            "SyncCore.UpdateGroup.withDate #[] 6 14 | ",
            "SyncCore.UpdateGroup.withDate #[{ span := some { last := 5, count := 6 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }, { span := none, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }] 6 14 | ",
            "SyncCore.UpdateGroup.reset | SyncCore.UpdateGroup.coveredReset | ",
            "SyncCore.UpdateGroup.updatePts { last := 5, count := 6 } 13"
        ),
        concat!(
            "(SyncCore.UpdateGroup.withPts #[{ span := some { last := 5, count := 6 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }] 13) | ",
            "(SyncCore.UpdateGroup.withPts #[] 13) | ",
            "(SyncCore.UpdateGroup.withPts #[{ span := some { last := 5, count := 6 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }, { span := none, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }] 13) | ",
            "(SyncCore.UpdateGroup.withQts #[{ span := some { last := 5, count := 6 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }] 13) | ",
            "(SyncCore.UpdateGroup.withQts #[] 13) | ",
            "(SyncCore.UpdateGroup.withQts #[{ span := some { last := 5, count := 6 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }, { span := none, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }] 13) | ",
            "(SyncCore.UpdateGroup.withSeq #[{ span := some { last := 5, count := 6 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }] { last := 6, ",
            "count := 7 } 7 15) | (SyncCore.UpdateGroup.withSeq #[] { last := 6, ",
            "count := 7 } 7 15) | ",
            "(SyncCore.UpdateGroup.withSeq #[{ span := some { last := 5, count := 6 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }, { span := none, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }] { last := 6, ",
            "count := 7 } 7 15) | ",
            "(SyncCore.UpdateGroup.withDate #[{ span := some { last := 5, count := 6 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }] 6 14) | ",
            "(SyncCore.UpdateGroup.withDate #[] 6 14) | ",
            "(SyncCore.UpdateGroup.withDate #[{ span := some { last := 5, count := 6 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }, { span := none, ",
            "kind := SyncCore.UpdateKind.webPage, content := 14 }] 6 14) | ",
            "(SyncCore.UpdateGroup.reset) | (SyncCore.UpdateGroup.coveredReset) | ",
            "(SyncCore.UpdateGroup.updatePts { last := 5, count := 6 } 13)"
        ),
        "withPts,withQts,withSeq,withDate,reset,coveredReset,updatePts",
        "SyncCore.UpdateGroup.reset | SyncCore.UpdateGroup.reset",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn only_a_web_page_update_and_only_an_uncovered_reset_are_classified_as_such() {
    let actual = common::run("Boundary2Types", &["webPages:5", "resets:5"]);
    let expected = [
        "[false, false, false, true, false]",
        "[false, false, false, false, true, false, false]",
    ];
    assert_eq!(actual, expected);
}
