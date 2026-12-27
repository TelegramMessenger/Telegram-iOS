mod common;

#[test]
fn priority_class_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Priority",
        &[
            "eq:Priority.Class:5:5",
            "repr:Priority.Class:5:5",
            "argument:Priority.Class:5:5",
            "match:Priority.Class:5:5",
            "default:Priority.Class:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "SyncCore.Priority.Class.catchUp | SyncCore.Priority.Class.visible | ",
            "SyncCore.Priority.Class.outbox | SyncCore.Priority.Class.refs | ",
            "SyncCore.Priority.Class.background"
        ),
        concat!(
            "(SyncCore.Priority.Class.catchUp) | (SyncCore.Priority.Class.visible) | ",
            "(SyncCore.Priority.Class.outbox) | (SyncCore.Priority.Class.refs) | ",
            "(SyncCore.Priority.Class.background)"
        ),
        "catchUp,visible,outbox,refs,background",
        "SyncCore.Priority.Class.catchUp | SyncCore.Priority.Class.catchUp",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn priority_status_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Priority",
        &[
            "eq:Priority.Status:5:5",
            "repr:Priority.Status:5:5",
            "argument:Priority.Status:5:5",
            "match:Priority.Status:5:5",
            "default:Priority.Status:5:5",
        ],
    );
    let expected = [
        "0/1/2",
        concat!(
            "SyncCore.Priority.Status.catchingUp | ",
            "SyncCore.Priority.Status.chatListCurrent | SyncCore.Priority.Status.idle"
        ),
        concat!(
            "(SyncCore.Priority.Status.catchingUp) | ",
            "(SyncCore.Priority.Status.chatListCurrent) | (SyncCore.Priority.Status.idle)"
        ),
        "catchingUp,chatListCurrent,idle",
        "SyncCore.Priority.Status.catchingUp | SyncCore.Priority.Status.catchingUp",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn priority_policy_kind_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Priority",
        &[
            "eq:Priority.PolicyKind:5:5",
            "repr:Priority.PolicyKind:5:5",
            "argument:Priority.PolicyKind:5:5",
            "match:Priority.PolicyKind:5:5",
            "default:Priority.PolicyKind:5:5",
        ],
    );
    let expected = [
        "0/1",
        concat!(
            "SyncCore.Priority.PolicyKind.mainApp | ",
            "SyncCore.Priority.PolicyKind.notificationExtension"
        ),
        concat!(
            "(SyncCore.Priority.PolicyKind.mainApp) | ",
            "(SyncCore.Priority.PolicyKind.notificationExtension)"
        ),
        "mainApp,notificationExtension",
        "SyncCore.Priority.PolicyKind.mainApp | SyncCore.Priority.PolicyKind.mainApp",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn priority_policy_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Priority",
        &[
            "eq:Priority.Policy:5:5",
            "repr:Priority.Policy:5:5",
            "argument:Priority.Policy:5:5",
            "default:Priority.Policy:5:5",
        ],
    );
    let expected = [
        "0/1/2",
        "{ kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 6 }",
        "{ kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 6 }",
        concat!(
            "{ kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 10000 } | ",
            "{ kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 10000 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn priority_input_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Priority",
        &[
            "eq:Priority.Input:5:5",
            "repr:Priority.Input:5:5",
            "argument:Priority.Input:5:5",
            "match:Priority.Input:5:5",
            "default:Priority.Input:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16",
        concat!(
            "SyncCore.Priority.Input.chainStarted | SyncCore.Priority.Input.chainEnded | ",
            "SyncCore.Priority.Input.idle | ",
            "SyncCore.Priority.Input.firstPage [{ id := 5 }] true [{ id := 7 }] | ",
            "SyncCore.Priority.Input.firstPage [] false [] | ",
            "SyncCore.Priority.Input.firstPage [{ id := 5 }, { id := 6 }] true [{ id := 7 }, ",
            "{ id := 8 }] | SyncCore.Priority.Input.pending [{ id := 5 }] | ",
            "SyncCore.Priority.Input.pending [] | ",
            "SyncCore.Priority.Input.pending [{ id := 5 }, { id := 6 }] | ",
            "SyncCore.Priority.Input.timerFired { n := 5 }"
        ),
        concat!(
            "(SyncCore.Priority.Input.chainStarted) | (SyncCore.Priority.Input.chainEnded) | ",
            "(SyncCore.Priority.Input.idle) | ",
            "(SyncCore.Priority.Input.firstPage [{ id := 5 }] true [{ id := 7 }]) | ",
            "(SyncCore.Priority.Input.firstPage [] false []) | ",
            "(SyncCore.Priority.Input.firstPage [{ id := 5 }, ",
            "{ id := 6 }] true [{ id := 7 }, { id := 8 }]) | ",
            "(SyncCore.Priority.Input.pending [{ id := 5 }]) | ",
            "(SyncCore.Priority.Input.pending []) | ",
            "(SyncCore.Priority.Input.pending [{ id := 5 }, { id := 6 }]) | ",
            "(SyncCore.Priority.Input.timerFired { n := 5 })"
        ),
        "chainStarted,chainEnded,idle,firstPage,pending,timerFired",
        "SyncCore.Priority.Input.chainStarted | SyncCore.Priority.Input.chainStarted",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn priority_effect_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Priority",
        &[
            "eq:Priority.Effect:5:5",
            "repr:Priority.Effect:5:5",
            "argument:Priority.Effect:5:5",
            "match:Priority.Effect:5:5",
            "default:Priority.Effect:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9",
        concat!(
            "SyncCore.Priority.Effect.hold (SyncCore.Priority.Class.catchUp) | ",
            "SyncCore.Priority.Effect.release (SyncCore.Priority.Class.catchUp) true | ",
            "SyncCore.Priority.Effect.release (SyncCore.Priority.Class.catchUp) false | ",
            "SyncCore.Priority.Effect.status (SyncCore.Priority.Status.catchingUp) | ",
            "SyncCore.Priority.Effect.startTimer { n := 5 } 6"
        ),
        concat!(
            "(SyncCore.Priority.Effect.hold (SyncCore.Priority.Class.catchUp)) | ",
            "(SyncCore.Priority.Effect.release (SyncCore.Priority.Class.catchUp) true) | ",
            "(SyncCore.Priority.Effect.release (SyncCore.Priority.Class.catchUp) false) | ",
            "(SyncCore.Priority.Effect.status (SyncCore.Priority.Status.catchingUp)) | ",
            "(SyncCore.Priority.Effect.startTimer { n := 5 } 6)"
        ),
        "hold,release,status,startTimer",
        concat!(
            "SyncCore.Priority.Effect.hold (SyncCore.Priority.Class.catchUp) | ",
            "SyncCore.Priority.Effect.hold (SyncCore.Priority.Class.catchUp)"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn background_work_is_classified_and_held_by_source_tag_pull_and_first_page() {
    let actual = common::run("Boundary2Priority", &["classes:5"]);
    let expected = [
        concat!(
            "111141 24 2222222222222224444 0001110000000001111 0001110000000001111 1111111111111111111 044"
        ),
    ];
    assert_eq!(actual, expected);
}
