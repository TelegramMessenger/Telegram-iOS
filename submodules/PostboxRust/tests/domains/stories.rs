use super::*;

const USER: i64 = 7;
const GROUP: i64 = (1 << 32) | USER;

fn story_op(rows: &mut Vec<Value>, case: &str, op: Value, reads: Value) {
    let mut request = vec![json!("stories")];
    request.extend(op.as_array().unwrap().iter().cloned());
    push(rows, case, json!(request), reads, json!([]));
}

fn story_tx(rows: &mut Vec<Value>, case: &str, actions: Value, reads: Value, updates: Value) {
    let mut op = vec![json!("tx")];
    op.extend(actions.as_array().unwrap().iter().cloned());
    story_op(rows, case, json!(op), json!([reads, updates]));
}

fn restart_stories(rows: &mut Vec<Value>, case: &str) {
    push(rows, case, json!(["restart"]), json!([]), json!([]));
}

#[test]
fn story_state_and_subscription_namespaces_observe_independent_changes() {
    let case = "S01";
    let mut rows = vec![];
    let watch = json!([
        "watch",
        ["local"],
        ["groupState", 0],
        ["groupState", 1],
        ["group", 0],
        ["group", 1],
        ["peer", USER],
        ["peer", GROUP]
    ]);
    story_op(
        &mut rows,
        case,
        watch.clone(),
        json!([[null, null, null, [], [], null, null]]),
    );
    let mut snapshot = json!(["006c", "10", "11", [7, 8, GROUP], [9, GROUP], "22", "23"]);
    story_tx(
        &mut rows,
        case,
        json!([
            ["local"],
            ["group", 0],
            ["contains", 0, USER],
            ["peer", GROUP],
            ["putLocal", "006c"],
            ["replaceGroup", 0, "10", [GROUP, USER, USER, 8]],
            ["replaceGroup", 1, "11", [GROUP, 9, 9]],
            ["putPeer", USER, "22", 1],
            ["putPeer", GROUP, "23", 3],
            ["local"],
            ["group", 0],
            ["groupState", 1],
            ["contains", 0, USER],
            ["contains", 1, USER],
            ["contains", 0, GROUP],
            ["peer", USER],
            ["peer", GROUP]
        ]),
        json!([
            null,
            [null, []],
            false,
            null,
            "006c",
            ["10", [7, 8, GROUP]],
            "11",
            true,
            false,
            true,
            ["22", 1],
            ["23", 3]
        ]),
        json!([snapshot]),
    );
    story_tx(
        &mut rows,
        case,
        json!([
            ["putLocal", "ff"],
            ["putLocal", "006c"],
            ["replaceGroup", 0, "10", [8, USER, GROUP, 8]],
            ["putPeer", USER, "22", 2],
            ["peer", USER]
        ]),
        json!([["22", 2]]),
        json!([]),
    );

    snapshot[2] = json!("44");
    story_tx(
        &mut rows,
        case,
        json!([["putGroupState", 1, "44"], ["group", 1], ["group", 0]]),
        json!([["44", [9, GROUP]], ["10", [7, 8, GROUP]]]),
        json!([snapshot]),
    );

    snapshot[4] = json!([GROUP]);
    story_tx(
        &mut rows,
        case,
        json!([
            ["replaceGroup", 1, "44", [GROUP, GROUP]],
            ["contains", 1, 9]
        ]),
        json!([false]),
        json!([snapshot]),
    );

    restart_stories(&mut rows, case);
    story_op(&mut rows, case, watch, json!([snapshot]));
    snapshot[0] = Value::Null;
    snapshot[1] = Value::Null;
    snapshot[3] = json!([]);
    snapshot[6] = Value::Null;
    story_tx(
        &mut rows,
        case,
        json!([
            ["local"],
            ["group", 0],
            ["group", 1],
            ["peer", USER],
            ["peer", GROUP],
            ["putLocal", null],
            ["replaceGroup", 0, null, []],
            ["putPeer", GROUP, null],
            ["local"],
            ["group", 0],
            ["contains", 0, GROUP],
            ["contains", 1, GROUP],
            ["peer", GROUP]
        ]),
        json!([
            "006c",
            ["10", [7, 8, GROUP]],
            ["44", [GROUP]],
            ["22", 2],
            ["23", 3],
            null,
            [null, []],
            false,
            true,
            null
        ]),
        json!([snapshot]),
    );
    story_op(&mut rows, case, json!(["unwatch"]), json!([]));
    story_tx(
        &mut rows,
        case,
        json!([["putGroupState", 1, null], ["group", 1]]),
        json!([[null, [GROUP]]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn indexed_stories_and_individual_payloads_survive_replacement_and_reopen() {
    let case = "S02";
    let mut rows = vec![];
    let watch = json!([
        "watch",
        ["items", USER],
        ["items", GROUP],
        ["story", USER, 1],
        ["story", USER, 2],
        ["story", GROUP, 2],
        ["expiration"],
        ["stats", [GROUP, USER, 8]]
    ]);
    story_op(
        &mut rows,
        case,
        watch.clone(),
        json!([[[], [], null, null, null, null, []]]),
    );
    let live = json!([1, "a1", null, false, true]);
    let close = json!([2, "a2", 100, true, false]);
    let ordinary = json!([10, "aa00", 200, false, false]);
    let other = json!([2, "c2", 100, true, true]);
    let user_items = json!([live, close, ordinary]);
    let group_items = json!([other]);
    let user_stats = json!([3, 2, true, true]);
    let group_stats = json!([1, 1, true, true]);
    let mut snapshot = json!([
        user_items,
        group_items,
        "a1",
        "a2",
        "c2",
        [USER, 2, 100],
        [[USER, user_stats], [GROUP, group_stats]]
    ]);
    story_tx(
        &mut rows,
        case,
        json!([
            ["items", USER],
            ["story", USER, 2],
            ["stats", USER],
            ["replaceItems", USER, [close, live, ordinary]],
            ["replaceItems", GROUP, group_items],
            ["putPeer", USER, "10", 1],
            ["putPeer", GROUP, "20", 0],
            ["items", USER],
            ["items", GROUP],
            ["story", USER, 2],
            ["story", GROUP, 2],
            ["stats", USER],
            ["stats", GROUP],
            ["expired", 99],
            ["expired", 100],
            ["expired", 200]
        ]),
        json!([
            [],
            null,
            null,
            user_items,
            group_items,
            "a2",
            "c2",
            user_stats,
            group_stats,
            [],
            [[USER, 2], [GROUP, 2]],
            [[USER, 2], [USER, 10], [GROUP, 2]]
        ]),
        json!([snapshot]),
    );

    snapshot[3] = json!("fa");
    story_tx(
        &mut rows,
        case,
        json!([
            ["putStory", USER, 2, "fa"],
            ["story", USER, 2],
            ["items", USER]
        ]),
        json!(["fa", user_items]),
        json!([snapshot]),
    );
    story_tx(
        &mut rows,
        case,
        json!([
            ["putStory", USER, 2, "fa"],
            ["replaceItems", GROUP, group_items],
            ["putPeer", USER, "10", 1]
        ]),
        json!([]),
        json!([]),
    );

    let seen_stats = json!([3, 1, false, true]);
    snapshot[6][0][1] = seen_stats.clone();
    story_tx(
        &mut rows,
        case,
        json!([["putPeer", USER, "10", 2], ["stats", USER]]),
        json!([seen_stats]),
        json!([snapshot]),
    );

    let replacement = json!([
        live,
        [2, "fa", 150, true, false],
        [10, "aa00", 0, false, false]
    ]);
    let canonical = json!([
        live,
        [2, "fa", 150, true, false],
        [10, "aa00", null, false, false]
    ]);
    snapshot[0] = canonical.clone();
    snapshot[5] = json!([GROUP, 2, 100]);
    story_tx(
        &mut rows,
        case,
        json!([
            ["replaceItems", USER, replacement],
            ["items", USER],
            ["expired", 149],
            ["expired", 150],
            ["expired", 200],
            ["expired", 0]
        ]),
        json!([
            canonical,
            [[GROUP, 2]],
            [[USER, 2], [GROUP, 2]],
            [[USER, 2], [GROUP, 2]],
            []
        ]),
        json!([snapshot]),
    );

    snapshot[0] = json!([]);
    snapshot[6] = json!([[GROUP, group_stats]]);
    story_tx(
        &mut rows,
        case,
        json!([
            ["replaceItems", USER, []],
            ["putPeer", USER, null],
            ["items", USER],
            ["story", USER, 2],
            ["story", USER, 10],
            ["stats", USER],
            ["expired", 200]
        ]),
        json!([[], "fa", "aa00", null, [[GROUP, 2]]]),
        json!([snapshot]),
    );

    restart_stories(&mut rows, case);
    story_op(&mut rows, case, watch, json!([snapshot]));
    snapshot[1] = json!([]);
    snapshot[5] = Value::Null;
    snapshot[6] = json!([]);
    story_tx(
        &mut rows,
        case,
        json!([
            ["stats", GROUP],
            ["items", GROUP],
            ["story", USER, 2],
            ["replaceItems", GROUP, []],
            ["putPeer", GROUP, null],
            ["items", GROUP],
            ["story", GROUP, 2],
            ["stats", GROUP],
            ["expired", 200]
        ]),
        json!([group_stats, group_items, "fa", [], "c2", null, []]),
        json!([snapshot]),
    );
    check(rows);
}

#[test]
fn inexact_story_stats_respect_top_id_and_seen_state() {
    let case = "S03";
    let mut rows = vec![];
    story_tx(
        &mut rows,
        case,
        json!([
            ["stats", USER],
            ["inexact", USER, 10, true],
            ["stats", USER],
            ["items", USER],
            ["story", USER, 10],
            ["stats", GROUP],
            ["inexact", USER, 9, false],
            ["inexact", USER, 10, false],
            ["stats", USER],
            ["putPeer", USER, "01", 10],
            ["stats", USER],
            ["inexact", USER, 11, false],
            ["stats", USER]
        ]),
        json!([
            null,
            [1, 1, false, true],
            [],
            null,
            null,
            [1, 1, false, true],
            [1, 0, false, true],
            [1, 1, false, false]
        ]),
        json!([]),
    );
    restart_stories(&mut rows, case);
    story_op(
        &mut rows,
        case,
        json!([
            "snapshot",
            ["stats", [GROUP, USER]],
            ["items", USER],
            ["expiration"]
        ]),
        json!([[[USER, [1, 1, false, false]]], [], null]),
    );
    let exact_items = json!([[4, "44", null, true, true], [8, "88", null, false, false]]);
    story_tx(
        &mut rows,
        case,
        json!([
            ["peer", USER],
            ["replaceItems", USER, exact_items],
            ["stats", USER],
            ["inexact", USER, 8, false],
            ["clearInexact", USER],
            ["stats", USER],
            ["inexact", USER, 9, false],
            ["stats", USER],
            ["items", USER],
            ["clearInexact", USER],
            ["stats", USER],
            ["items", USER],
            ["replaceItems", USER, []],
            ["inexact", USER, 0, true],
            ["stats", USER],
            ["story", USER, 4]
        ]),
        json!([
            ["01", 10],
            [2, 0, false, true],
            [2, 0, false, true],
            [1, 0, false, false],
            exact_items,
            null,
            exact_items,
            null,
            "44"
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn story_item_decoder_reads_legacy_rows_alongside_flagged_rows() {
    let case = "S04";
    let mut rows = vec![];
    let fixtures = [
        json!([USER, 9, "3412cdab01000000bb"]),
        json!([USER, 3, "3412cdab02000000aabb64000000"]),
        json!([USER, 12, "3412cdab01000000cc00000000"]),
        json!([GROUP, 3, "3412cdab01000000ee64000000"]),
        json!([USER, 15, "3512cdab01000000dd7800000003"]),
        json!([USER, 17, "3412cdab00000000"]),
    ];
    let items = json!([
        [3, "aabb", 100, false, false],
        [9, "bb", null, false, false],
        [12, "cc", null, false, false],
        [15, "dd", 120, true, true],
        [17, "", null, false, false]
    ]);
    for (seen, cutoff, stats, expired) in [
        (
            9,
            100,
            json!([5, 3, true, true]),
            json!([[USER, 3], [GROUP, 3]]),
        ),
        (15, 99, json!([5, 1, false, true]), json!([])),
        (
            17,
            120,
            json!([5, 0, false, true]),
            json!([[USER, 3], [USER, 15], [GROUP, 3]]),
        ),
    ] {
        let mut op = vec![json!("legacy"), json!(USER), json!(seen), json!(cutoff)];
        op.extend(fixtures.iter().cloned());
        story_op(
            &mut rows,
            case,
            json!(op),
            json!([items, stats, expired, [USER, 3, 100]]),
        );
    }
    check(rows);
}
