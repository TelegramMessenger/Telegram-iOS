mod common;

#[test]
fn history_id_range_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:History.IdRange:5:5",
            "repr:History.IdRange:5:5",
            "argument:History.IdRange:5:5",
            "default:History.IdRange:5:5",
        ],
    );
    let expected = [
        "0/1/2",
        "{ lo := 5, hi := 6 }",
        "{ lo := 5, hi := 6 }",
        "{ lo := 0, hi := 0 } | { lo := 0, hi := 0 }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn history_host_plan_identity_printing_and_dispatch() {
    let actual = common::run("Boundary2One", &["eq:History.HostPlan:5:5"]);
    let expected = ["0/1/2/3/4/5/6/7"];
    assert_eq!(actual, expected);
}

#[test]
fn history_host_effect_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &["eq:History.HostEffect:5:5", "match:History.HostEffect:5:5"],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27/28",
        "send,readCandidates,confirm,commit,startTimer,cancel",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_clock_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.Clock:5:5",
            "repr:One.Clock:5:5",
            "argument:One.Clock:5:5",
            "default:One.Clock:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        "{ wall := 5, up := 6, connected := 7 }",
        "{ wall := 5, up := 6, connected := 7 }",
        "{ wall := 0, up := 0, connected := 0 } | { wall := 0, up := 0, connected := 0 }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_config_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.Config:5:5",
            "repr:One.Config:5:5",
            "argument:One.Config:5:5",
            "default:One.Config:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5",
        concat!(
            "{ kind := SyncCore.Account.PolicyKind.mainApp, gapWaitMillis := 6, ",
            "channelLimit := 7, capMillis := 8, refreshScalePerMille := 9 }"
        ),
        concat!(
            "{ kind := SyncCore.Account.PolicyKind.mainApp, gapWaitMillis := 6, ",
            "channelLimit := 7, capMillis := 8, refreshScalePerMille := 9 }"
        ),
        concat!(
            "{ kind := SyncCore.Account.PolicyKind.mainApp, gapWaitMillis := 0, ",
            "channelLimit := 0, capMillis := 10000, refreshScalePerMille := 1000 } | ",
            "{ kind := SyncCore.Account.PolicyKind.mainApp, gapWaitMillis := 0, ",
            "channelLimit := 0, capMillis := 10000, refreshScalePerMille := 1000 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_domain_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.Domain:5:5",
            "repr:One.Domain:5:5",
            "argument:One.Domain:5:5",
            "match:One.Domain:5:5",
            "default:One.Domain:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10",
        concat!(
            "SyncCore.One.Domain.account | SyncCore.One.Domain.channels | ",
            "SyncCore.One.Domain.chatList | SyncCore.One.Domain.history | ",
            "SyncCore.One.Domain.topicList | SyncCore.One.Domain.readState | ",
            "SyncCore.One.Domain.outbox | SyncCore.One.Domain.priority | ",
            "SyncCore.One.Domain.refs | SyncCore.One.Domain.counters | ",
            "SyncCore.One.Domain.refresh"
        ),
        concat!(
            "(SyncCore.One.Domain.account) | (SyncCore.One.Domain.channels) | ",
            "(SyncCore.One.Domain.chatList) | (SyncCore.One.Domain.history) | ",
            "(SyncCore.One.Domain.topicList) | (SyncCore.One.Domain.readState) | ",
            "(SyncCore.One.Domain.outbox) | (SyncCore.One.Domain.priority) | ",
            "(SyncCore.One.Domain.refs) | (SyncCore.One.Domain.counters) | ",
            "(SyncCore.One.Domain.refresh)"
        ),
        concat!(
            "account,channels,chatList,history,topicList,readState,outbox,priority,refs,",
            "counters,refresh"
        ),
        "SyncCore.One.Domain.account | SyncCore.One.Domain.account",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_clock_kind_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.ClockKind:5:5",
            "repr:One.ClockKind:5:5",
            "argument:One.ClockKind:5:5",
            "match:One.ClockKind:5:5",
            "default:One.ClockKind:5:5",
        ],
    );
    let expected = [
        "0/1",
        "SyncCore.One.ClockKind.up | SyncCore.One.ClockKind.connected",
        "(SyncCore.One.ClockKind.up) | (SyncCore.One.ClockKind.connected)",
        "up,connected",
        "SyncCore.One.ClockKind.up | SyncCore.One.ClockKind.up",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_timer_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.Timer:5:5",
            "repr:One.Timer:5:5",
            "argument:One.Timer:5:5",
            "default:One.Timer:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7",
        concat!(
            "{ domain := SyncCore.One.Domain.account, token := { n := 6 }, ",
            "kind := SyncCore.One.ClockKind.up, due := 8, wallAt := some 9, seq := 10 } | ",
            "{ domain := SyncCore.One.Domain.account, token := { n := 6 }, ",
            "kind := SyncCore.One.ClockKind.up, due := 8, wallAt := none, seq := 10 }"
        ),
        concat!(
            "{ domain := SyncCore.One.Domain.account, token := { n := 6 }, ",
            "kind := SyncCore.One.ClockKind.up, due := 8, wallAt := some 9, seq := 10 } | ",
            "{ domain := SyncCore.One.Domain.account, token := { n := 6 }, ",
            "kind := SyncCore.One.ClockKind.up, due := 8, wallAt := none, seq := 10 }"
        ),
        concat!(
            "{ domain := SyncCore.One.Domain.account, token := { n := 0 }, ",
            "kind := SyncCore.One.ClockKind.up, due := 0, wallAt := none, seq := 0 } | ",
            "{ domain := SyncCore.One.Domain.account, token := { n := 0 }, ",
            "kind := SyncCore.One.ClockKind.up, due := 0, wallAt := none, seq := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_page_entry_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.PageEntry:5:5",
            "repr:One.PageEntry:5:5",
            "argument:One.PageEntry:5:5",
            "default:One.PageEntry:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5",
        concat!(
            "{ channel := some { id := 5 }, rank := [6] } | { channel := none, ",
            "rank := [] } | { channel := some { id := 5 }, rank := [6, 7] }"
        ),
        concat!(
            "{ channel := some { id := 5 }, rank := [6] } | { channel := none, ",
            "rank := [] } | { channel := some { id := 5 }, rank := [6, 7] }"
        ),
        "{ channel := none, rank := [] } | { channel := none, rank := [] }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_channel_top_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.ChannelTop:5:5",
            "repr:One.ChannelTop:5:5",
            "argument:One.ChannelTop:5:5",
            "default:One.ChannelTop:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5",
        concat!(
            "{ channel := { id := 5 }, rank := [6], stored := true } | ",
            "{ channel := { id := 5 }, rank := [], stored := false } | ",
            "{ channel := { id := 5 }, rank := [6, 7], stored := true }"
        ),
        concat!(
            "{ channel := { id := 5 }, rank := [6], stored := true } | ",
            "{ channel := { id := 5 }, rank := [], stored := false } | ",
            "{ channel := { id := 5 }, rank := [6, 7], stored := true }"
        ),
        concat!(
            "{ channel := { id := 0 }, rank := [], stored := false } | ",
            "{ channel := { id := 0 }, rank := [], stored := false }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_page_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.Page:5:5",
            "repr:One.Page:5:5",
            "argument:One.Page:5:5",
            "default:One.Page:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19",
        concat!(
            "{ known := true, store := [{ channel := some { id := 6 }, rank := [7] }], ",
            "named := [{ id := 7 }], tops := [{ channel := { id := 8 }, rank := [9], ",
            "stored := true }], channels := [{ id := 9 }], lastPending := [{ id := 10 }], ",
            "inChain := true, generation := 12, holeAbove := true } | { known := false, ",
            "store := [], named := [], tops := [], channels := [], lastPending := [], ",
            "inChain := false, generation := 12, holeAbove := false } | { known := true, ",
            "store := [{ channel := some { id := 6 }, rank := [7] }, { channel := none, ",
            "rank := [7] }], named := [{ id := 7 }, { id := 8 }], ",
            "tops := [{ channel := { id := 8 }, rank := [9], stored := true }, ",
            "{ channel := { id := 9 }, rank := [9], stored := true }], ",
            "channels := [{ id := 9 }, { id := 10 }], lastPending := [{ id := 10 }, ",
            "{ id := 11 }], inChain := true, generation := 12, holeAbove := true }"
        ),
        concat!(
            "{ known := true, store := [{ channel := some { id := 6 }, rank := [7] }], ",
            "named := [{ id := 7 }], tops := [{ channel := { id := 8 }, rank := [9], ",
            "stored := true }], channels := [{ id := 9 }], lastPending := [{ id := 10 }], ",
            "inChain := true, generation := 12, holeAbove := true } | { known := false, ",
            "store := [], named := [], tops := [], channels := [], lastPending := [], ",
            "inChain := false, generation := 12, holeAbove := false } | { known := true, ",
            "store := [{ channel := some { id := 6 }, rank := [7] }, { channel := none, ",
            "rank := [7] }], named := [{ id := 7 }, { id := 8 }], ",
            "tops := [{ channel := { id := 8 }, rank := [9], stored := true }, ",
            "{ channel := { id := 9 }, rank := [9], stored := true }], ",
            "channels := [{ id := 9 }, { id := 10 }], lastPending := [{ id := 10 }, ",
            "{ id := 11 }], inChain := true, generation := 12, holeAbove := true }"
        ),
        concat!(
            "{ known := false, store := [], named := [], tops := [], channels := [], ",
            "lastPending := [], inChain := false, generation := 0, holeAbove := false } | ",
            "{ known := false, store := [], named := [], tops := [], channels := [], ",
            "lastPending := [], inChain := false, generation := 0, holeAbove := false }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_position_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.Position:5:5",
            "repr:One.Position:5:5",
            "argument:One.Position:5:5",
            "default:One.Position:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7",
        concat!(
            "{ channel := { id := 5 }, stored := some { pts := 6, invalidated := some 7 }, ",
            "reachable := true, pts := some 8, source := 16 } | { channel := { id := 5 }, ",
            "stored := none, reachable := false, pts := none, source := 16 }"
        ),
        concat!(
            "{ channel := { id := 5 }, stored := some { pts := 6, invalidated := some 7 }, ",
            "reachable := true, pts := some 8, source := 16 } | { channel := { id := 5 }, ",
            "stored := none, reachable := false, pts := none, source := 16 }"
        ),
        concat!(
            "{ channel := { id := 0 }, stored := none, reachable := false, pts := none, ",
            "source := 0 } | { channel := { id := 0 }, stored := none, reachable := false, ",
            "pts := none, source := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_host_input_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.HostInput:5:5",
            "repr:One.HostInput:5:5",
            "argument:One.HostInput:5:5",
            "match:One.HostInput:5:5",
            "default:One.HostInput:5:5",
        ],
    );
    let expected = [
        concat!(
            "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27/28/29/",
            "30/31/32/33/34/35/36/37/38/39"
        ),
        concat!(
            "SyncCore.One.HostInput.launched | ",
            "SyncCore.One.HostInput.storedStateRead true (some #[{ folder := 6, ",
            "index := { timestamp := 7, messageId := 8, peer := 9 } }]) | ",
            "SyncCore.One.HostInput.storedStateRead false none | ",
            "SyncCore.One.HostInput.namedResets [{ id := 5 }] [{ channel := { id := 6 }, ",
            "rank := [7], stored := true }] true | ",
            "SyncCore.One.HostInput.namedResets [] [] false | ",
            "SyncCore.One.HostInput.namedResets [{ id := 5 }, ",
            "{ id := 6 }] [{ channel := { id := 6 }, rank := [7], stored := true }, ",
            "{ channel := { id := 7 }, rank := [7], stored := true }] true | ",
            "SyncCore.One.HostInput.owedResets [{ id := 5 }] | ",
            "SyncCore.One.HostInput.owedResets [] | ",
            "SyncCore.One.HostInput.owedResets [{ id := 5 }, { id := 6 }] | ",
            "SyncCore.One.HostInput.pageCommitted (SyncCore.Sync.Input.account (SyncCore.Account.Input.launched)) 13 [{ channel := { id := 7 }, ",
            "stored := some { pts := 8, invalidated := some 9 }, reachable := true, ",
            "pts := some 10, source := 18 }] | ",
            "SyncCore.One.HostInput.pageCommitted (SyncCore.Sync.Input.account (SyncCore.Account.Input.launched)) 13 [] | ",
            "SyncCore.One.HostInput.pageCommitted (SyncCore.Sync.Input.account (SyncCore.Account.Input.launched)) 13 [{ channel := { id := 7 }, ",
            "stored := some { pts := 8, invalidated := some 9 }, reachable := true, ",
            "pts := some 10, source := 18 }, { channel := { id := 8 }, ",
            "stored := some { pts := 8, invalidated := some 9 }, reachable := true, ",
            "pts := some 10, source := 18 }] | ",
            "SyncCore.One.HostInput.firstPage [{ channel := some { id := 5 }, ",
            "rank := [6] }] true | SyncCore.One.HostInput.firstPage [] false | ",
            "SyncCore.One.HostInput.firstPage [{ channel := some { id := 5 }, rank := [6] }, ",
            "{ channel := none, rank := [6] }] true | ",
            "SyncCore.One.HostInput.firstPageChainEnd 5 | ",
            "SyncCore.One.HostInput.refreshEnabled | SyncCore.One.HostInput.foreground | ",
            "SyncCore.One.HostInput.wake | SyncCore.One.HostInput.connected true | ",
            "SyncCore.One.HostInput.connected false | ",
            "SyncCore.One.HostInput.outboxFlush [{ tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }] | ",
            "SyncCore.One.HostInput.outboxFlush [] | ",
            "SyncCore.One.HostInput.outboxFlush [{ tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, ",
            "{ tag := SyncCore.Outbox.Tag.pinnedSavedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }]"
        ),
        concat!(
            "(SyncCore.One.HostInput.launched) | ",
            "(SyncCore.One.HostInput.storedStateRead true (some #[{ folder := 6, ",
            "index := { timestamp := 7, messageId := 8, peer := 9 } }])) | ",
            "(SyncCore.One.HostInput.storedStateRead false none) | ",
            "(SyncCore.One.HostInput.namedResets [{ id := 5 }] [{ channel := { id := 6 }, ",
            "rank := [7], stored := true }] true) | ",
            "(SyncCore.One.HostInput.namedResets [] [] false) | ",
            "(SyncCore.One.HostInput.namedResets [{ id := 5 }, ",
            "{ id := 6 }] [{ channel := { id := 6 }, rank := [7], stored := true }, ",
            "{ channel := { id := 7 }, rank := [7], stored := true }] true) | ",
            "(SyncCore.One.HostInput.owedResets [{ id := 5 }]) | ",
            "(SyncCore.One.HostInput.owedResets []) | ",
            "(SyncCore.One.HostInput.owedResets [{ id := 5 }, { id := 6 }]) | ",
            "(SyncCore.One.HostInput.pageCommitted (SyncCore.Sync.Input.account (SyncCore.Account.Input.launched)) 13 [{ channel := { id := 7 }, ",
            "stored := some { pts := 8, invalidated := some 9 }, reachable := true, ",
            "pts := some 10, source := 18 }]) | ",
            "(SyncCore.One.HostInput.pageCommitted (SyncCore.Sync.Input.account (SyncCore.Account.Input.launched)) 13 []) | ",
            "(SyncCore.One.HostInput.pageCommitted (SyncCore.Sync.Input.account (SyncCore.Account.Input.launched)) 13 [{ channel := { id := 7 }, ",
            "stored := some { pts := 8, invalidated := some 9 }, reachable := true, ",
            "pts := some 10, source := 18 }, { channel := { id := 8 }, ",
            "stored := some { pts := 8, invalidated := some 9 }, reachable := true, ",
            "pts := some 10, source := 18 }]) | ",
            "(SyncCore.One.HostInput.firstPage [{ channel := some { id := 5 }, ",
            "rank := [6] }] true) | (SyncCore.One.HostInput.firstPage [] false) | ",
            "(SyncCore.One.HostInput.firstPage [{ channel := some { id := 5 }, ",
            "rank := [6] }, { channel := none, rank := [6] }] true) | ",
            "(SyncCore.One.HostInput.firstPageChainEnd 5) | ",
            "(SyncCore.One.HostInput.refreshEnabled) | (SyncCore.One.HostInput.foreground) | ",
            "(SyncCore.One.HostInput.wake) | (SyncCore.One.HostInput.connected true) | ",
            "(SyncCore.One.HostInput.connected false) | ",
            "(SyncCore.One.HostInput.outboxFlush [{ tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }]) | ",
            "(SyncCore.One.HostInput.outboxFlush []) | ",
            "(SyncCore.One.HostInput.outboxFlush [{ tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, ",
            "{ tag := SyncCore.Outbox.Tag.pinnedSavedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }])"
        ),
        concat!(
            "launched,storedStateRead,namedResets,owedResets,pageCommitted,firstPage,",
            "firstPageChainEnd,refreshEnabled,foreground,wake,connected,outboxFlush"
        ),
        "SyncCore.One.HostInput.launched | SyncCore.One.HostInput.launched",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_input_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.Input:5:5",
            "repr:One.Input:5:5",
            "argument:One.Input:5:5",
            "match:One.Input:5:5",
            "default:One.Input:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7",
        concat!(
            "SyncCore.One.Input.post (SyncCore.Sync.Input.account (SyncCore.Account.Input.launched)) 13 | ",
            "SyncCore.One.Input.host (SyncCore.One.HostInput.storedStateRead true (some #[{ folder := 6, ",
            "index := { timestamp := 7, messageId := 8, peer := 9 } }])) | ",
            "SyncCore.One.Input.run"
        ),
        concat!(
            "(SyncCore.One.Input.post (SyncCore.Sync.Input.account (SyncCore.Account.Input.launched)) 13) | ",
            "(SyncCore.One.Input.host (SyncCore.One.HostInput.storedStateRead true (some #[{ folder := 6, ",
            "index := { timestamp := 7, messageId := 8, peer := 9 } }]))) | ",
            "(SyncCore.One.Input.run)"
        ),
        "post,host,run",
        concat!(
            "SyncCore.One.Input.host (SyncCore.One.HostInput.launched) | ",
            "SyncCore.One.Input.host (SyncCore.One.HostInput.launched)"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_machine_effect_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.MachineEffect:5:5",
            "match:One.MachineEffect:5:5",
            "default:One.MachineEffect:5:5",
        ],
    );
    let expected = [
        concat!(
            "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27/28/29/",
            "30/31/32"
        ),
        concat!(
            "account,channels,chatList,history,topicList,readState,outbox,priority,refs,",
            "counters,refresh"
        ),
        "0/0",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_reoffer_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.Reoffer:5:5",
            "repr:One.Reoffer:5:5",
            "argument:One.Reoffer:5:5",
            "match:One.Reoffer:5:5",
            "default:One.Reoffer:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9",
        concat!(
            "SyncCore.One.Reoffer.history (SyncCore.History.Source.opener) { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } | ",
            "SyncCore.One.Reoffer.readState { peer := 5, thread := some 6 } | ",
            "SyncCore.One.Reoffer.refs { peer := 5, kind := SyncCore.Refs.Kind.reply } | ",
            "SyncCore.One.Reoffer.outbox { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 6, last := 7 } true | ",
            "SyncCore.One.Reoffer.outbox { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 6, last := 7 } false"
        ),
        concat!(
            "(SyncCore.One.Reoffer.history (SyncCore.History.Source.opener) { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }) | ",
            "(SyncCore.One.Reoffer.readState { peer := 5, thread := some 6 }) | ",
            "(SyncCore.One.Reoffer.refs { peer := 5, kind := SyncCore.Refs.Kind.reply }) | ",
            "(SyncCore.One.Reoffer.outbox { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 6, last := 7 } true) | ",
            "(SyncCore.One.Reoffer.outbox { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 6, last := 7 } false)"
        ),
        "history,readState,refs,outbox",
        concat!(
            "SyncCore.One.Reoffer.history (SyncCore.History.Source.opener) { key := { peer := 0, ",
            "thread := none, space := 0 }, ",
            "direction := SyncCore.History.Direction.range 0 0, count := 0, ",
            "shape := { aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false } } | ",
            "SyncCore.One.Reoffer.history (SyncCore.History.Source.opener) { key := { peer := 0, ",
            "thread := none, space := 0 }, ",
            "direction := SyncCore.History.Direction.range 0 0, count := 0, ",
            "shape := { aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false } }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_effect_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.Effect:5:5",
            "match:One.Effect:5:5",
            "default:One.Effect:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26",
        concat!(
            "machine,more,readStoredStateForStart,chainEnded,channelResetsEnded,chainStarted,",
            "readFirstPage,reoffer,refreshLaunched,refreshHeld,released,wake"
        ),
        "0/0",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_posted_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.Posted:5:5",
            "repr:One.Posted:5:5",
            "argument:One.Posted:5:5",
            "default:One.Posted:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 13 } | ",
            "{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := none }"
        ),
        concat!(
            "{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 13 } | ",
            "{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := none }"
        ),
        concat!(
            "{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := none } | ",
            "{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := none }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_head_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.Head:5:5",
            "repr:One.Head:5:5",
            "argument:One.Head:5:5",
            "match:One.Head:5:5",
            "default:One.Head:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7",
        concat!(
            "SyncCore.One.Head.posted 12 | SyncCore.One.Head.launched | ",
            "SyncCore.One.Head.made (SyncCore.One.Domain.account) | ",
            "SyncCore.One.Head.fired (SyncCore.One.Domain.account) { n := 6 }"
        ),
        concat!(
            "(SyncCore.One.Head.posted 12) | (SyncCore.One.Head.launched) | ",
            "(SyncCore.One.Head.made (SyncCore.One.Domain.account)) | ",
            "(SyncCore.One.Head.fired (SyncCore.One.Domain.account) { n := 6 })"
        ),
        "posted,launched,made,fired",
        "SyncCore.One.Head.launched | SyncCore.One.Head.launched",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_kept_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.Kept:5:5",
            "repr:One.Kept:5:5",
            "argument:One.Kept:5:5",
            "default:One.Kept:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18",
        concat!(
            "{ history := [(SyncCore.History.Source.opener, { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "readStates := [{ peer := 6, thread := some 7 }], refs := [{ peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply }], ",
            "outbox := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 9, last := 10 }, true)], ",
            "waitingForIdle := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 10, last := 11 }, true)], ",
            "channelEffects := [SyncCore.Channels.Effect.readState { n := 10 } { id := 11 }] } | ",
            "{ history := [], readStates := [], refs := [], outbox := [], ",
            "waitingForIdle := [], channelEffects := [] } | ",
            "{ history := [(SyncCore.History.Source.opener, { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }), ",
            "(SyncCore.History.Source.view, { key := { peer := 6, thread := some 7, ",
            "space := 8 }, direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "readStates := [{ peer := 6, thread := some 7 }, { peer := 7, ",
            "thread := some 7 }], refs := [{ peer := 7, kind := SyncCore.Refs.Kind.reply }, ",
            "{ peer := 8, kind := SyncCore.Refs.Kind.reply }], ",
            "outbox := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 9, last := 10 }, true), ",
            "({ slot := { tag := SyncCore.Outbox.Tag.pinnedSavedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 9, last := 10 }, true)], ",
            "waitingForIdle := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 10, last := 11 }, true), ",
            "({ slot := { tag := SyncCore.Outbox.Tag.pinnedSavedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 10, last := 11 }, true)], ",
            "channelEffects := [SyncCore.Channels.Effect.readState { n := 10 } { id := 11 }, ",
            "SyncCore.Channels.Effect.readState { n := 11 } { id := 11 }] }"
        ),
        concat!(
            "{ history := [(SyncCore.History.Source.opener, { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "readStates := [{ peer := 6, thread := some 7 }], refs := [{ peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply }], ",
            "outbox := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 9, last := 10 }, true)], ",
            "waitingForIdle := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 10, last := 11 }, true)], ",
            "channelEffects := [SyncCore.Channels.Effect.readState { n := 10 } { id := 11 }] } | ",
            "{ history := [], readStates := [], refs := [], outbox := [], ",
            "waitingForIdle := [], channelEffects := [] } | ",
            "{ history := [(SyncCore.History.Source.opener, { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }), ",
            "(SyncCore.History.Source.view, { key := { peer := 6, thread := some 7, ",
            "space := 8 }, direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "readStates := [{ peer := 6, thread := some 7 }, { peer := 7, ",
            "thread := some 7 }], refs := [{ peer := 7, kind := SyncCore.Refs.Kind.reply }, ",
            "{ peer := 8, kind := SyncCore.Refs.Kind.reply }], ",
            "outbox := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 9, last := 10 }, true), ",
            "({ slot := { tag := SyncCore.Outbox.Tag.pinnedSavedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 9, last := 10 }, true)], ",
            "waitingForIdle := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 10, last := 11 }, true), ",
            "({ slot := { tag := SyncCore.Outbox.Tag.pinnedSavedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 10, last := 11 }, true)], ",
            "channelEffects := [SyncCore.Channels.Effect.readState { n := 10 } { id := 11 }, ",
            "SyncCore.Channels.Effect.readState { n := 11 } { id := 11 }] }"
        ),
        concat!(
            "{ history := [], readStates := [], refs := [], outbox := [], ",
            "waitingForIdle := [], channelEffects := [] } | { history := [], ",
            "readStates := [], refs := [], outbox := [], waitingForIdle := [], ",
            "channelEffects := [] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_glue_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.Glue:5:5",
            "repr:One.Glue:5:5",
            "argument:One.Glue:5:5",
            "default:One.Glue:5:5",
        ],
    );
    let expected = [
        concat!(
            "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27/28/29/",
            "30/31/32/33/34/35"
        ),
        concat!(
            "{ pending := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 13 }], launched := true, launchHold := true, ",
            "accountCatchingUp := true, resumeHold := true, refreshEnabled := true, ",
            "refreshLaunched := true, kept := { history := [(SyncCore.History.Source.opener, ",
            "{ key := { peer := 13, thread := none, space := 15 }, ",
            "direction := SyncCore.History.Direction.range 14 15, count := 15, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "readStates := [{ peer := 13, thread := some 14 }], refs := [{ peer := 14, ",
            "kind := SyncCore.Refs.Kind.reply }], ",
            "outbox := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 16, last := 17 }, true)], ",
            "waitingForIdle := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 17, last := 18 }, true)], ",
            "channelEffects := [SyncCore.Channels.Effect.resetsSettled] }, started := true, ",
            "beforeStart := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 22 }], startReadAsked := true, askedOwed := [{ id := 16 }], ",
            "paced := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 25 }], page := { known := true, ",
            "store := [{ channel := some { id := 19 }, rank := [20] }], ",
            "named := [{ id := 20 }], tops := [{ channel := { id := 21 }, rank := [22], ",
            "stored := true }], channels := [{ id := 22 }], lastPending := [{ id := 23 }], ",
            "inChain := true, generation := 25, holeAbove := true }, ",
            "timers := [{ domain := SyncCore.One.Domain.account, token := { n := 20 }, ",
            "kind := SyncCore.One.ClockKind.up, due := 22, wallAt := some 23, seq := 24 }], ",
            "timerSeq := 20, connectedNow := true, resumeUntil := some 22, holdStart := 23, ",
            "delayOf := [({ tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, { n := 25 })], lastWake := (some 25, ",
            "some 26) } | { pending := [], launched := false, launchHold := false, ",
            "accountCatchingUp := false, resumeHold := false, refreshEnabled := false, ",
            "refreshLaunched := false, ",
            "kept := { history := [(SyncCore.History.Source.opener, { key := { peer := 13, ",
            "thread := none, space := 15 }, ",
            "direction := SyncCore.History.Direction.range 14 15, count := 15, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "readStates := [{ peer := 13, thread := some 14 }], refs := [{ peer := 14, ",
            "kind := SyncCore.Refs.Kind.reply }], ",
            "outbox := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 16, last := 17 }, true)], ",
            "waitingForIdle := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 17, last := 18 }, true)], ",
            "channelEffects := [SyncCore.Channels.Effect.resetsSettled] }, started := false, ",
            "beforeStart := [], startReadAsked := false, askedOwed := [], paced := [], ",
            "page := { known := true, store := [{ channel := some { id := 19 }, ",
            "rank := [20] }], named := [{ id := 20 }], tops := [{ channel := { id := 21 }, ",
            "rank := [22], stored := true }], channels := [{ id := 22 }], ",
            "lastPending := [{ id := 23 }], inChain := true, generation := 25, ",
            "holeAbove := true }, timers := [], timerSeq := 20, connectedNow := false, ",
            "resumeUntil := none, holdStart := 23, delayOf := [], lastWake := (some 25, ",
            "some 26) } | ",
            "{ pending := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 13 }, ",
            "{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.storeChanged (some { pts := 5, ",
            "qts := 6, date := 7, seq := 8 })), tag := some 13 }], launched := true, ",
            "launchHold := true, accountCatchingUp := true, resumeHold := true, ",
            "refreshEnabled := true, refreshLaunched := true, ",
            "kept := { history := [(SyncCore.History.Source.opener, { key := { peer := 13, ",
            "thread := none, space := 15 }, ",
            "direction := SyncCore.History.Direction.range 14 15, count := 15, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "readStates := [{ peer := 13, thread := some 14 }], refs := [{ peer := 14, ",
            "kind := SyncCore.Refs.Kind.reply }], ",
            "outbox := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 16, last := 17 }, true)], ",
            "waitingForIdle := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 17, last := 18 }, true)], ",
            "channelEffects := [SyncCore.Channels.Effect.resetsSettled] }, started := true, ",
            "beforeStart := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 22 }, ",
            "{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.storeChanged (some { pts := 5, ",
            "qts := 6, date := 7, seq := 8 })), tag := some 22 }], startReadAsked := true, ",
            "askedOwed := [{ id := 16 }, { id := 17 }], ",
            "paced := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 25 }, ",
            "{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.storeChanged (some { pts := 5, ",
            "qts := 6, date := 7, seq := 8 })), tag := some 25 }], page := { known := true, ",
            "store := [{ channel := some { id := 19 }, rank := [20] }], ",
            "named := [{ id := 20 }], tops := [{ channel := { id := 21 }, rank := [22], ",
            "stored := true }], channels := [{ id := 22 }], lastPending := [{ id := 23 }], ",
            "inChain := true, generation := 25, holeAbove := true }, ",
            "timers := [{ domain := SyncCore.One.Domain.account, token := { n := 20 }, ",
            "kind := SyncCore.One.ClockKind.up, due := 22, wallAt := some 23, seq := 24 }, ",
            "{ domain := SyncCore.One.Domain.channels, token := { n := 20 }, ",
            "kind := SyncCore.One.ClockKind.up, due := 22, wallAt := some 23, seq := 24 }], ",
            "timerSeq := 20, connectedNow := true, resumeUntil := some 22, holdStart := 23, ",
            "delayOf := [({ tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, { n := 25 }), ",
            "({ tag := SyncCore.Outbox.Tag.pinnedSavedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, { n := 25 })], lastWake := (some 25, ",
            "some 26) }"
        ),
        concat!(
            "{ pending := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 13 }], launched := true, launchHold := true, ",
            "accountCatchingUp := true, resumeHold := true, refreshEnabled := true, ",
            "refreshLaunched := true, kept := { history := [(SyncCore.History.Source.opener, ",
            "{ key := { peer := 13, thread := none, space := 15 }, ",
            "direction := SyncCore.History.Direction.range 14 15, count := 15, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "readStates := [{ peer := 13, thread := some 14 }], refs := [{ peer := 14, ",
            "kind := SyncCore.Refs.Kind.reply }], ",
            "outbox := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 16, last := 17 }, true)], ",
            "waitingForIdle := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 17, last := 18 }, true)], ",
            "channelEffects := [SyncCore.Channels.Effect.resetsSettled] }, started := true, ",
            "beforeStart := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 22 }], startReadAsked := true, askedOwed := [{ id := 16 }], ",
            "paced := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 25 }], page := { known := true, ",
            "store := [{ channel := some { id := 19 }, rank := [20] }], ",
            "named := [{ id := 20 }], tops := [{ channel := { id := 21 }, rank := [22], ",
            "stored := true }], channels := [{ id := 22 }], lastPending := [{ id := 23 }], ",
            "inChain := true, generation := 25, holeAbove := true }, ",
            "timers := [{ domain := SyncCore.One.Domain.account, token := { n := 20 }, ",
            "kind := SyncCore.One.ClockKind.up, due := 22, wallAt := some 23, seq := 24 }], ",
            "timerSeq := 20, connectedNow := true, resumeUntil := some 22, holdStart := 23, ",
            "delayOf := [({ tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, { n := 25 })], lastWake := (some 25, ",
            "some 26) } | { pending := [], launched := false, launchHold := false, ",
            "accountCatchingUp := false, resumeHold := false, refreshEnabled := false, ",
            "refreshLaunched := false, ",
            "kept := { history := [(SyncCore.History.Source.opener, { key := { peer := 13, ",
            "thread := none, space := 15 }, ",
            "direction := SyncCore.History.Direction.range 14 15, count := 15, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "readStates := [{ peer := 13, thread := some 14 }], refs := [{ peer := 14, ",
            "kind := SyncCore.Refs.Kind.reply }], ",
            "outbox := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 16, last := 17 }, true)], ",
            "waitingForIdle := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 17, last := 18 }, true)], ",
            "channelEffects := [SyncCore.Channels.Effect.resetsSettled] }, started := false, ",
            "beforeStart := [], startReadAsked := false, askedOwed := [], paced := [], ",
            "page := { known := true, store := [{ channel := some { id := 19 }, ",
            "rank := [20] }], named := [{ id := 20 }], tops := [{ channel := { id := 21 }, ",
            "rank := [22], stored := true }], channels := [{ id := 22 }], ",
            "lastPending := [{ id := 23 }], inChain := true, generation := 25, ",
            "holeAbove := true }, timers := [], timerSeq := 20, connectedNow := false, ",
            "resumeUntil := none, holdStart := 23, delayOf := [], lastWake := (some 25, ",
            "some 26) } | ",
            "{ pending := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 13 }, ",
            "{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.storeChanged (some { pts := 5, ",
            "qts := 6, date := 7, seq := 8 })), tag := some 13 }], launched := true, ",
            "launchHold := true, accountCatchingUp := true, resumeHold := true, ",
            "refreshEnabled := true, refreshLaunched := true, ",
            "kept := { history := [(SyncCore.History.Source.opener, { key := { peer := 13, ",
            "thread := none, space := 15 }, ",
            "direction := SyncCore.History.Direction.range 14 15, count := 15, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "readStates := [{ peer := 13, thread := some 14 }], refs := [{ peer := 14, ",
            "kind := SyncCore.Refs.Kind.reply }], ",
            "outbox := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 16, last := 17 }, true)], ",
            "waitingForIdle := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 17, last := 18 }, true)], ",
            "channelEffects := [SyncCore.Channels.Effect.resetsSettled] }, started := true, ",
            "beforeStart := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 22 }, ",
            "{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.storeChanged (some { pts := 5, ",
            "qts := 6, date := 7, seq := 8 })), tag := some 22 }], startReadAsked := true, ",
            "askedOwed := [{ id := 16 }, { id := 17 }], ",
            "paced := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 25 }, ",
            "{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.storeChanged (some { pts := 5, ",
            "qts := 6, date := 7, seq := 8 })), tag := some 25 }], page := { known := true, ",
            "store := [{ channel := some { id := 19 }, rank := [20] }], ",
            "named := [{ id := 20 }], tops := [{ channel := { id := 21 }, rank := [22], ",
            "stored := true }], channels := [{ id := 22 }], lastPending := [{ id := 23 }], ",
            "inChain := true, generation := 25, holeAbove := true }, ",
            "timers := [{ domain := SyncCore.One.Domain.account, token := { n := 20 }, ",
            "kind := SyncCore.One.ClockKind.up, due := 22, wallAt := some 23, seq := 24 }, ",
            "{ domain := SyncCore.One.Domain.channels, token := { n := 20 }, ",
            "kind := SyncCore.One.ClockKind.up, due := 22, wallAt := some 23, seq := 24 }], ",
            "timerSeq := 20, connectedNow := true, resumeUntil := some 22, holdStart := 23, ",
            "delayOf := [({ tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, { n := 25 }), ",
            "({ tag := SyncCore.Outbox.Tag.pinnedSavedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, { n := 25 })], lastWake := (some 25, ",
            "some 26) }"
        ),
        concat!(
            "{ pending := [], launched := false, launchHold := false, ",
            "accountCatchingUp := true, resumeHold := false, refreshEnabled := false, ",
            "refreshLaunched := false, kept := { history := [], readStates := [], ",
            "refs := [], outbox := [], waitingForIdle := [], channelEffects := [] }, ",
            "started := false, beforeStart := [], startReadAsked := false, askedOwed := [], ",
            "paced := [], page := { known := false, store := [], named := [], tops := [], ",
            "channels := [], lastPending := [], inChain := false, generation := 0, ",
            "holeAbove := false }, timers := [], timerSeq := 0, connectedNow := false, ",
            "resumeUntil := none, holdStart := 0, delayOf := [], lastWake := (none, ",
            "none) } | { pending := [], launched := false, launchHold := false, ",
            "accountCatchingUp := true, resumeHold := false, refreshEnabled := false, ",
            "refreshLaunched := false, kept := { history := [], readStates := [], ",
            "refs := [], outbox := [], waitingForIdle := [], channelEffects := [] }, ",
            "started := false, beforeStart := [], startReadAsked := false, askedOwed := [], ",
            "paced := [], page := { known := false, store := [], named := [], tops := [], ",
            "channels := [], lastPending := [], inChain := false, generation := 0, ",
            "holeAbove := false }, timers := [], timerSeq := 0, connectedNow := false, ",
            "resumeUntil := none, holdStart := 0, delayOf := [], lastWake := (none, none) }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_state_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.State:5:5",
            "repr:One.State:5:5",
            "argument:One.State:5:5",
            "default:One.State:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ config := { kind := SyncCore.Account.PolicyKind.mainApp, gapWaitMillis := 6, ",
            "channelLimit := 7, capMillis := 8, refreshScalePerMille := 9 }, ",
            "clock := { wall := 6, up := 7, connected := 8 }, ",
            "sync := { account := { policy := { gapWaitMillis := 7, ",
            "kind := SyncCore.Account.PolicyKind.mainApp }, stored := some { pts := 8, ",
            "qts := 9, date := 10, seq := 11 }, ",
            "queue := [{ op := SyncCore.Account.Op.gapWait, running := none }], ",
            "status := SyncCore.SyncStatus.catchingUp, nextToken := 11, resets := 12, ",
            "channelResets := SyncCore.Account.ChannelResets.none }, ",
            "channels := { policy := { limit := 8, ",
            "kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [({ id := 9 }, ",
            "{ stored := none, running := none, held := #[], sources := #[], ",
            "wantPoll := true, wantReset := true, reachable := true, watchers := 17, ",
            "viewWant := true, viewOnly := true, timeout := 20, viewTimer := none, ",
            "excluded := true })], accountAsked := [{ id := 10 }], nextToken := 11 }, ",
            "chatList := { wanted := [{ folder := 9, index := { timestamp := 10, ",
            "messageId := 11, peer := 12 } }], ",
            "running := some (SyncCore.ChatList.Running.request { n := 10 } { folder := 11, ",
            "index := { timestamp := 12, messageId := 13, peer := 14 } } 12), ",
            "waiting := [{ hole := { folder := 11, index := { timestamp := 12, ",
            "messageId := 13, peer := 14 } }, timer := none, failures := 13 }], ",
            "nextToken := 12 }, history := { wanted := [(SyncCore.History.Source.opener, ",
            "{ key := { peer := 11, thread := none, space := 13 }, ",
            "direction := SyncCore.History.Direction.range 12 13, count := 13, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "running := [{ token := { n := 11 }, source := SyncCore.History.Source.opener, ",
            "entry := { key := { peer := 13, thread := none, space := 15 }, ",
            "direction := SyncCore.History.Direction.range 14 15, count := 15, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.committing }], ",
            "waiting := [{ entry := { key := { peer := 12, thread := none, space := 14 }, ",
            "direction := SyncCore.History.Direction.range 13 14, count := 14, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, timer := none, ",
            "failures := 14 }], paused := [({ key := { peer := 13, thread := none, ",
            "space := 15 }, direction := SyncCore.History.Direction.range 14 15, ",
            "count := 15, shape := { aroundInfers := true, sparseAround := true, ",
            "implicit := true, reconciles := true, validates := true, occupied := true } }, ",
            "{ n := 14 })], nextToken := 14 }, topicList := { wanted := [{ peer := 11, ",
            "index := none }], running := [{ token := { n := 12 }, hole := { peer := 13, ",
            "index := none }, failures := 14, stage := SyncCore.TopicList.Stage.request }], ",
            "waiting := [{ hole := { peer := 13, index := none }, timer := none, ",
            "failures := 15 }], nextToken := 14 }, ",
            "readState := { wanted := [{ key := { peer := 12, thread := none }, mark := 13, ",
            "push := true }], running := [{ token := { n := 13 }, ",
            "want := { key := { peer := 14, thread := none }, mark := 15, push := true }, ",
            "failures := 15, stage := SyncCore.ReadState.Stage.request }], ",
            "waiting := [{ key := { peer := 14, thread := none }, timer := none, ",
            "failures := 16 }], nextToken := 15 }, ",
            "outbox := { wanted := [{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 14, last := 15 }], ",
            "running := [{ token := { n := 14 }, ",
            "entry := { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 16, last := 17 }, ",
            "failures := 16, stage := SyncCore.Outbox.Stage.request, ",
            "request := { n := 18 } }], ",
            "waiting := [{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, timer := none, failures := 17 }], ",
            "nextToken := 16 }, ",
            "priority := { policy := { kind := SyncCore.Priority.PolicyKind.mainApp, ",
            "capMillis := 15 }, phase := SyncCore.Priority.Status.catchingUp, ",
            "committed := true, known := true, firstPage := [{ id := 18 }], ",
            "holeAbove := true, pending := [{ id := 20 }], held := true, ",
            "timer := some { n := 22 }, nextToken := 23 }, ",
            "refs := { wanted := [{ key := { peer := 15, kind := SyncCore.Refs.Kind.reply }, ",
            "gen := 16, visible := true }], running := [{ token := { n := 16 }, ",
            "want := { key := { peer := 17, kind := SyncCore.Refs.Kind.reply }, gen := 18, ",
            "visible := true }, failures := 18, stage := SyncCore.Refs.Stage.request }], ",
            "waiting := [{ key := { peer := 17, kind := SyncCore.Refs.Kind.reply }, ",
            "timer := none, failures := 19 }], nextToken := 18 }, ",
            "counters := { visible := [{ peer := 16, thread := none, ",
            "kind := SyncCore.Counters.Kind.mention }], arriving := [{ peer := 17, ",
            "thread := none, kind := SyncCore.Counters.Kind.mention }], ",
            "asked := [{ peer := 18, thread := none, ",
            "kind := SyncCore.Counters.Kind.mention }], ended := [{ peer := 19, ",
            "thread := none, kind := SyncCore.Counters.Kind.mention }], ",
            "unsettled := [{ peer := 20, thread := none, ",
            "kind := SyncCore.Counters.Kind.mention }], ",
            "wanted := [SyncCore.Counters.Want.confirm { peer := 21, thread := none, ",
            "kind := SyncCore.Counters.Kind.mention }], running := [{ token := { n := 22 }, ",
            "request := SyncCore.Counters.Request.confirm [], failures := 24, ",
            "stage := SyncCore.Counters.Stage.request }], ",
            "waiting := [{ slot := SyncCore.Counters.Slot.confirm { peer := 23, ",
            "thread := none, kind := SyncCore.Counters.Kind.mention }, timer := none, ",
            "failures := 25 }], reAsk := [({ peer := 24, thread := none, ",
            "kind := SyncCore.Counters.Kind.mention }, 25)], reAskTimers := [({ peer := 25, ",
            "thread := none, kind := SyncCore.Counters.Kind.mention }, { n := 26 })], ",
            "settleTimers := [({ peer := 26, thread := none, ",
            "kind := SyncCore.Counters.Kind.mention }, { n := 27 })], ",
            "quietTimer := some { n := 27 }, capTimer := some { n := 28 }, ",
            "nextToken := 29 }, ",
            "refresh := { entries := [{ entry := SyncCore.Refresh.Entry.appConfiguration, ",
            "due := true, inFlight := none, failures := 20, timer := none, ",
            "expired := true }], held := true, launched := true, nextToken := 20 } }, ",
            "glue := { pending := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 16 }], launched := true, launchHold := true, ",
            "accountCatchingUp := true, resumeHold := true, refreshEnabled := true, ",
            "refreshLaunched := true, kept := { history := [(SyncCore.History.Source.opener, ",
            "{ key := { peer := 16, thread := none, space := 18 }, ",
            "direction := SyncCore.History.Direction.range 17 18, count := 18, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "readStates := [{ peer := 16, thread := none }], refs := [{ peer := 17, ",
            "kind := SyncCore.Refs.Kind.reply }], ",
            "outbox := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 19, last := 20 }, true)], ",
            "waitingForIdle := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 20, last := 21 }, true)], ",
            "channelEffects := [SyncCore.Channels.Effect.resetsSettled] }, started := true, ",
            "beforeStart := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 25 }], startReadAsked := true, askedOwed := [{ id := 19 }], ",
            "paced := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 28 }], page := { known := true, store := [{ channel := none, ",
            "rank := [] }], named := [{ id := 23 }], tops := [{ channel := { id := 24 }, ",
            "rank := [], stored := true }], channels := [{ id := 25 }], ",
            "lastPending := [{ id := 26 }], inChain := true, generation := 28, ",
            "holeAbove := true }, timers := [{ domain := SyncCore.One.Domain.account, ",
            "token := { n := 23 }, kind := SyncCore.One.ClockKind.up, due := 25, ",
            "wallAt := some 26, seq := 27 }], timerSeq := 23, connectedNow := true, ",
            "resumeUntil := some 25, holdStart := 26, ",
            "delayOf := [({ tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, { n := 28 })], lastWake := (some 28, ",
            "some 29) } }"
        ),
        concat!(
            "{ config := { kind := SyncCore.Account.PolicyKind.mainApp, gapWaitMillis := 6, ",
            "channelLimit := 7, capMillis := 8, refreshScalePerMille := 9 }, ",
            "clock := { wall := 6, up := 7, connected := 8 }, ",
            "sync := { account := { policy := { gapWaitMillis := 7, ",
            "kind := SyncCore.Account.PolicyKind.mainApp }, stored := some { pts := 8, ",
            "qts := 9, date := 10, seq := 11 }, ",
            "queue := [{ op := SyncCore.Account.Op.gapWait, running := none }], ",
            "status := SyncCore.SyncStatus.catchingUp, nextToken := 11, resets := 12, ",
            "channelResets := SyncCore.Account.ChannelResets.none }, ",
            "channels := { policy := { limit := 8, ",
            "kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [({ id := 9 }, ",
            "{ stored := none, running := none, held := #[], sources := #[], ",
            "wantPoll := true, wantReset := true, reachable := true, watchers := 17, ",
            "viewWant := true, viewOnly := true, timeout := 20, viewTimer := none, ",
            "excluded := true })], accountAsked := [{ id := 10 }], nextToken := 11 }, ",
            "chatList := { wanted := [{ folder := 9, index := { timestamp := 10, ",
            "messageId := 11, peer := 12 } }], ",
            "running := some (SyncCore.ChatList.Running.request { n := 10 } { folder := 11, ",
            "index := { timestamp := 12, messageId := 13, peer := 14 } } 12), ",
            "waiting := [{ hole := { folder := 11, index := { timestamp := 12, ",
            "messageId := 13, peer := 14 } }, timer := none, failures := 13 }], ",
            "nextToken := 12 }, history := { wanted := [(SyncCore.History.Source.opener, ",
            "{ key := { peer := 11, thread := none, space := 13 }, ",
            "direction := SyncCore.History.Direction.range 12 13, count := 13, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "running := [{ token := { n := 11 }, source := SyncCore.History.Source.opener, ",
            "entry := { key := { peer := 13, thread := none, space := 15 }, ",
            "direction := SyncCore.History.Direction.range 14 15, count := 15, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.committing }], ",
            "waiting := [{ entry := { key := { peer := 12, thread := none, space := 14 }, ",
            "direction := SyncCore.History.Direction.range 13 14, count := 14, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, timer := none, ",
            "failures := 14 }], paused := [({ key := { peer := 13, thread := none, ",
            "space := 15 }, direction := SyncCore.History.Direction.range 14 15, ",
            "count := 15, shape := { aroundInfers := true, sparseAround := true, ",
            "implicit := true, reconciles := true, validates := true, occupied := true } }, ",
            "{ n := 14 })], nextToken := 14 }, topicList := { wanted := [{ peer := 11, ",
            "index := none }], running := [{ token := { n := 12 }, hole := { peer := 13, ",
            "index := none }, failures := 14, stage := SyncCore.TopicList.Stage.request }], ",
            "waiting := [{ hole := { peer := 13, index := none }, timer := none, ",
            "failures := 15 }], nextToken := 14 }, ",
            "readState := { wanted := [{ key := { peer := 12, thread := none }, mark := 13, ",
            "push := true }], running := [{ token := { n := 13 }, ",
            "want := { key := { peer := 14, thread := none }, mark := 15, push := true }, ",
            "failures := 15, stage := SyncCore.ReadState.Stage.request }], ",
            "waiting := [{ key := { peer := 14, thread := none }, timer := none, ",
            "failures := 16 }], nextToken := 15 }, ",
            "outbox := { wanted := [{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 14, last := 15 }], ",
            "running := [{ token := { n := 14 }, ",
            "entry := { slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 16, last := 17 }, ",
            "failures := 16, stage := SyncCore.Outbox.Stage.request, ",
            "request := { n := 18 } }], ",
            "waiting := [{ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, timer := none, failures := 17 }], ",
            "nextToken := 16 }, ",
            "priority := { policy := { kind := SyncCore.Priority.PolicyKind.mainApp, ",
            "capMillis := 15 }, phase := SyncCore.Priority.Status.catchingUp, ",
            "committed := true, known := true, firstPage := [{ id := 18 }], ",
            "holeAbove := true, pending := [{ id := 20 }], held := true, ",
            "timer := some { n := 22 }, nextToken := 23 }, ",
            "refs := { wanted := [{ key := { peer := 15, kind := SyncCore.Refs.Kind.reply }, ",
            "gen := 16, visible := true }], running := [{ token := { n := 16 }, ",
            "want := { key := { peer := 17, kind := SyncCore.Refs.Kind.reply }, gen := 18, ",
            "visible := true }, failures := 18, stage := SyncCore.Refs.Stage.request }], ",
            "waiting := [{ key := { peer := 17, kind := SyncCore.Refs.Kind.reply }, ",
            "timer := none, failures := 19 }], nextToken := 18 }, ",
            "counters := { visible := [{ peer := 16, thread := none, ",
            "kind := SyncCore.Counters.Kind.mention }], arriving := [{ peer := 17, ",
            "thread := none, kind := SyncCore.Counters.Kind.mention }], ",
            "asked := [{ peer := 18, thread := none, ",
            "kind := SyncCore.Counters.Kind.mention }], ended := [{ peer := 19, ",
            "thread := none, kind := SyncCore.Counters.Kind.mention }], ",
            "unsettled := [{ peer := 20, thread := none, ",
            "kind := SyncCore.Counters.Kind.mention }], ",
            "wanted := [SyncCore.Counters.Want.confirm { peer := 21, thread := none, ",
            "kind := SyncCore.Counters.Kind.mention }], running := [{ token := { n := 22 }, ",
            "request := SyncCore.Counters.Request.confirm [], failures := 24, ",
            "stage := SyncCore.Counters.Stage.request }], ",
            "waiting := [{ slot := SyncCore.Counters.Slot.confirm { peer := 23, ",
            "thread := none, kind := SyncCore.Counters.Kind.mention }, timer := none, ",
            "failures := 25 }], reAsk := [({ peer := 24, thread := none, ",
            "kind := SyncCore.Counters.Kind.mention }, 25)], reAskTimers := [({ peer := 25, ",
            "thread := none, kind := SyncCore.Counters.Kind.mention }, { n := 26 })], ",
            "settleTimers := [({ peer := 26, thread := none, ",
            "kind := SyncCore.Counters.Kind.mention }, { n := 27 })], ",
            "quietTimer := some { n := 27 }, capTimer := some { n := 28 }, ",
            "nextToken := 29 }, ",
            "refresh := { entries := [{ entry := SyncCore.Refresh.Entry.appConfiguration, ",
            "due := true, inFlight := none, failures := 20, timer := none, ",
            "expired := true }], held := true, launched := true, nextToken := 20 } }, ",
            "glue := { pending := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 16 }], launched := true, launchHold := true, ",
            "accountCatchingUp := true, resumeHold := true, refreshEnabled := true, ",
            "refreshLaunched := true, kept := { history := [(SyncCore.History.Source.opener, ",
            "{ key := { peer := 16, thread := none, space := 18 }, ",
            "direction := SyncCore.History.Direction.range 17 18, count := 18, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "readStates := [{ peer := 16, thread := none }], refs := [{ peer := 17, ",
            "kind := SyncCore.Refs.Kind.reply }], ",
            "outbox := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 19, last := 20 }, true)], ",
            "waitingForIdle := [({ slot := { tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, first := 20, last := 21 }, true)], ",
            "channelEffects := [SyncCore.Channels.Effect.resetsSettled] }, started := true, ",
            "beforeStart := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 25 }], startReadAsked := true, askedOwed := [{ id := 19 }], ",
            "paced := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), ",
            "tag := some 28 }], page := { known := true, store := [{ channel := none, ",
            "rank := [] }], named := [{ id := 23 }], tops := [{ channel := { id := 24 }, ",
            "rank := [], stored := true }], channels := [{ id := 25 }], ",
            "lastPending := [{ id := 26 }], inChain := true, generation := 28, ",
            "holeAbove := true }, timers := [{ domain := SyncCore.One.Domain.account, ",
            "token := { n := 23 }, kind := SyncCore.One.ClockKind.up, due := 25, ",
            "wallAt := some 26, seq := 27 }], timerSeq := 23, connectedNow := true, ",
            "resumeUntil := some 25, holdStart := 26, ",
            "delayOf := [({ tag := SyncCore.Outbox.Tag.pinnedChats, ",
            "key := SyncCore.Outbox.EntryKey.global }, { n := 28 })], lastWake := (some 28, ",
            "some 29) } }"
        ),
        concat!(
            "{ config := { kind := SyncCore.Account.PolicyKind.mainApp, gapWaitMillis := 0, ",
            "channelLimit := 0, capMillis := 10000, refreshScalePerMille := 1000 }, ",
            "clock := { wall := 0, up := 0, connected := 0 }, ",
            "sync := { account := { policy := { gapWaitMillis := 2000, ",
            "kind := SyncCore.Account.PolicyKind.mainApp }, stored := none, queue := [], ",
            "status := SyncCore.SyncStatus.catchingUp, nextToken := 0, resets := 0, ",
            "channelResets := SyncCore.Account.ChannelResets.none }, ",
            "channels := { policy := { limit := 100, ",
            "kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [], ",
            "accountAsked := [], nextToken := 0 }, chatList := { wanted := [], ",
            "running := none, waiting := [], nextToken := 0 }, history := { wanted := [], ",
            "running := [], waiting := [], paused := [], nextToken := 0 }, ",
            "topicList := { wanted := [], running := [], waiting := [], nextToken := 0 }, ",
            "readState := { wanted := [], running := [], waiting := [], nextToken := 0 }, ",
            "outbox := { wanted := [], running := [], waiting := [], nextToken := 0 }, ",
            "priority := { policy := { kind := SyncCore.Priority.PolicyKind.mainApp, ",
            "capMillis := 10000 }, phase := SyncCore.Priority.Status.catchingUp, ",
            "committed := false, known := false, firstPage := [], holeAbove := false, ",
            "pending := [], held := false, timer := none, nextToken := 0 }, ",
            "refs := { wanted := [], running := [], waiting := [], nextToken := 0 }, ",
            "counters := { visible := [], arriving := [], asked := [], ended := [], ",
            "unsettled := [], wanted := [], running := [], waiting := [], reAsk := [], ",
            "reAskTimers := [], settleTimers := [], quietTimer := none, capTimer := none, ",
            "nextToken := 0 }, refresh := { entries := [], held := true, launched := false, ",
            "nextToken := 0 } }, glue := { pending := [], launched := false, ",
            "launchHold := false, accountCatchingUp := true, resumeHold := false, ",
            "refreshEnabled := false, refreshLaunched := false, kept := { history := [], ",
            "readStates := [], refs := [], outbox := [], waitingForIdle := [], ",
            "channelEffects := [] }, started := false, beforeStart := [], ",
            "startReadAsked := false, askedOwed := [], paced := [], ",
            "page := { known := false, store := [], named := [], tops := [], channels := [], ",
            "lastPending := [], inChain := false, generation := 0, holeAbove := false }, ",
            "timers := [], timerSeq := 0, connectedNow := false, resumeUntil := none, ",
            "holdStart := 0, delayOf := [], lastWake := (none, none) } } | ",
            "{ config := { kind := SyncCore.Account.PolicyKind.mainApp, gapWaitMillis := 0, ",
            "channelLimit := 0, capMillis := 10000, refreshScalePerMille := 1000 }, ",
            "clock := { wall := 0, up := 0, connected := 0 }, ",
            "sync := { account := { policy := { gapWaitMillis := 2000, ",
            "kind := SyncCore.Account.PolicyKind.mainApp }, stored := none, queue := [], ",
            "status := SyncCore.SyncStatus.catchingUp, nextToken := 0, resets := 0, ",
            "channelResets := SyncCore.Account.ChannelResets.none }, ",
            "channels := { policy := { limit := 100, ",
            "kind := SyncCore.Channels.PolicyKind.mainApp }, channels := [], ",
            "accountAsked := [], nextToken := 0 }, chatList := { wanted := [], ",
            "running := none, waiting := [], nextToken := 0 }, history := { wanted := [], ",
            "running := [], waiting := [], paused := [], nextToken := 0 }, ",
            "topicList := { wanted := [], running := [], waiting := [], nextToken := 0 }, ",
            "readState := { wanted := [], running := [], waiting := [], nextToken := 0 }, ",
            "outbox := { wanted := [], running := [], waiting := [], nextToken := 0 }, ",
            "priority := { policy := { kind := SyncCore.Priority.PolicyKind.mainApp, ",
            "capMillis := 10000 }, phase := SyncCore.Priority.Status.catchingUp, ",
            "committed := false, known := false, firstPage := [], holeAbove := false, ",
            "pending := [], held := false, timer := none, nextToken := 0 }, ",
            "refs := { wanted := [], running := [], waiting := [], nextToken := 0 }, ",
            "counters := { visible := [], arriving := [], asked := [], ended := [], ",
            "unsettled := [], wanted := [], running := [], waiting := [], reAsk := [], ",
            "reAskTimers := [], settleTimers := [], quietTimer := none, capTimer := none, ",
            "nextToken := 0 }, refresh := { entries := [], held := true, launched := false, ",
            "nextToken := 0 } }, glue := { pending := [], launched := false, ",
            "launchHold := false, accountCatchingUp := true, resumeHold := false, ",
            "refreshEnabled := false, refreshLaunched := false, kept := { history := [], ",
            "readStates := [], refs := [], outbox := [], waitingForIdle := [], ",
            "channelEffects := [] }, started := false, beforeStart := [], ",
            "startReadAsked := false, askedOwed := [], paced := [], ",
            "page := { known := false, store := [], named := [], tops := [], channels := [], ",
            "lastPending := [], inChain := false, generation := 0, holeAbove := false }, ",
            "timers := [], timerSeq := 0, connectedNow := false, resumeUntil := none, ",
            "holdStart := 0, delayOf := [], lastWake := (none, none) } }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn one_probe_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2One",
        &[
            "eq:One.Probe:5:5",
            "repr:One.Probe:5:5",
            "argument:One.Probe:5:5",
            "default:One.Probe:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9",
        concat!(
            "{ held := true, phase := SyncCore.Priority.Status.catchingUp, ",
            "pendingEmpty := true, keptChannelEffects := 8, settleTimers := 9, ",
            "started := true, pageChannels := #[{ id := 11 }] } | { held := false, ",
            "phase := SyncCore.Priority.Status.catchingUp, pendingEmpty := false, ",
            "keptChannelEffects := 8, settleTimers := 9, started := false, ",
            "pageChannels := #[] } | { held := true, ",
            "phase := SyncCore.Priority.Status.catchingUp, pendingEmpty := true, ",
            "keptChannelEffects := 8, settleTimers := 9, started := true, ",
            "pageChannels := #[{ id := 11 }, { id := 12 }] }"
        ),
        concat!(
            "{ held := true, phase := SyncCore.Priority.Status.catchingUp, ",
            "pendingEmpty := true, keptChannelEffects := 8, settleTimers := 9, ",
            "started := true, pageChannels := #[{ id := 11 }] } | { held := false, ",
            "phase := SyncCore.Priority.Status.catchingUp, pendingEmpty := false, ",
            "keptChannelEffects := 8, settleTimers := 9, started := false, ",
            "pageChannels := #[] } | { held := true, ",
            "phase := SyncCore.Priority.Status.catchingUp, pendingEmpty := true, ",
            "keptChannelEffects := 8, settleTimers := 9, started := true, ",
            "pageChannels := #[{ id := 11 }, { id := 12 }] }"
        ),
        concat!(
            "{ held := false, phase := SyncCore.Priority.Status.catchingUp, ",
            "pendingEmpty := false, keptChannelEffects := 0, settleTimers := 0, ",
            "started := false, pageChannels := #[] } | { held := false, ",
            "phase := SyncCore.Priority.Status.catchingUp, pendingEmpty := false, ",
            "keptChannelEffects := 0, settleTimers := 0, started := false, ",
            "pageChannels := #[] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn a_new_core_applies_the_config_and_each_input_names_its_domain() {
    let actual = common::run("Boundary2One", &["initial:5", "domains:5", "empty:5"]);
    let expected = [
        "false,5,0,6,0,7,0,0,0,0|true,5,1,6,1,7,1,0,0,0",
        "0,1,2,3,4,5,6,7,8,9,10",
        "0 0 10000 1000 true",
    ];
    assert_eq!(actual, expected);
}
