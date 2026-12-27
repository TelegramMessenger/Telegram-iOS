use super::*;

#[test]
fn counter_unknown_keys_and_stale_updates_do_not_create_members() {
    let mut rows = vec![];
    push(
        &mut rows,
        "counter-stale",
        json!([
            "countlast",
            "index",
            ["touch"],
            ["confirm"],
            ["remove", 1, 4],
            ["fill", 1, 4, [2], 1],
            ["delete", 2],
            ["state"],
            ["has", 2],
            ["reset", 12, 5, [2, 9]],
            ["keys"],
            ["member", 2, true, false],
            ["member", 9, false, false],
            ["has", 9],
            ["delete", 9],
            ["has", 9],
            ["member", 13, true, true],
            ["has", 13],
            ["state"],
            ["remove", 9, 8],
            ["state"]
        ]),
        json!([
            null,
            false,
            [1],
            true,
            false,
            false,
            [3, 5, 1, 2, true, [[1, 12]], [2]],
            [3, 5, 1, 2, true, [[1, 12]], [2]]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn counter_page_below_known_members_and_disjoint_range_removals() {
    let mut rows = vec![];
    push(
        &mut rows,
        "counter-contradiction",
        json!([
            "countlast",
            "index",
            ["reset", 12, 5, [2]],
            ["member", 2, true, false],
            ["fill", 4, 6, [4, 4, 7], 1],
            ["state"],
            ["remove", 2, 3],
            ["state"],
            ["remove", -4, 0],
            ["state"],
            ["remove", 1, 12],
            ["state"]
        ]),
        json!([
            [4, 5, 2, 2, false, [[1, 3], [7, 12]], [2, 4]],
            [5, 4, 1, 4, false, [[1, 1], [7, 12]], [4]],
            [6, 4, 1, 4, false, [[1, 1], [7, 12]], [4]],
            [7, 0, 0, null, false, [], []]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn uncached_read_state_invalidates_for_missing_namespace_or_holes() {
    let mut rows = vec![];
    push(&mut rows,"read-uncached",json!(["countlast","read"]),json!([
        "(PeerReadState maxIncomingReadId: 2, maxOutgoingReadId: 3 maxKnownId: 7, count: 4, markedUnread: true",
        "(PeerReadState maxIncomingReadIndex: MessageIndex(id: 0:Id(rawValue: 9612):1_5, timestamp: 50), maxOutgoingReadIndex: MessageIndex(id: 0:Id(rawValue: 9612):1_6, timestamp: 60), count: 2, markedUnread: false",
        [null,true,[]],
        [[],null,true,6],
        [[4,7],4,true,4],
        [[6],3,false,3]
    ]),json!([]));
    check(rows);
}

#[test]
fn external_refresh_separates_group_and_root_and_persists_filtered_totals() {
    let mut rows = vec![];
    push(
        &mut rows,
        "totals-reload",
        json!(["countlast", "totals"]),
        json!([[true, false], [false, true], [false, false]]),
        json!([]),
    );
    push(
        &mut rows,
        "totals-reload",
        json!(["countlast", "reload"]),
        json!([[8, 6, 1], [3, 1, 1]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn pending_read_outside_counter_namespace_does_not_reduce_migrated_total() {
    let mut rows = vec![];
    push(
        &mut rows,
        "counter-other-namespace",
        json!([
            "convert",
            true,
            [["peer", 14, false], ["add", 14, 3, 1, null, 103, 32, 1]],
            [["pending", 14, 3, 1, 0, true]],
            [["summary", 14, null, 32, 0, 2, 9]],
            [["convert", true]],
            [["stats", 14, null, 1]]
        ]),
        json!([true, [2, 0, null, false, [[1, 9]], []]]),
        json!([]),
    );
    check(rows);
}
