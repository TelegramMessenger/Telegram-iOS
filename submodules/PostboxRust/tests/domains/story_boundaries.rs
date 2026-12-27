use super::*;

const SAME_LOCAL_ID: i64 = (1 << 32) | 7;

fn probe(rows: &mut Vec<Value>, case: &str, operation: &str, args: Value, expected: Value) {
    let mut request = vec![json!("stories"), json!(operation)];
    request.extend(args.as_array().unwrap().iter().cloned());
    push(rows, case, json!(request), expected, json!([]));
}

fn transact(rows: &mut Vec<Value>, case: &str, actions: Value, observed: Value) {
    probe(rows, case, "tx", actions, observed);
}

fn reopen(rows: &mut Vec<Value>, case: &str) {
    push(rows, case, json!(["restart"]), json!([]), json!([]));
}

#[test]
fn local_story_state_deletion_and_recreation_persist_across_reopens() {
    let case = "SBND01";
    let mut rows = vec![];
    transact(
        &mut rows,
        case,
        json!([["putLocal", "00"], ["local"]]),
        json!([["00"], []]),
    );
    reopen(&mut rows, case);
    transact(
        &mut rows,
        case,
        json!([["local"], ["putLocal", null], ["local"]]),
        json!([["00", null], []]),
    );
    reopen(&mut rows, case);
    transact(
        &mut rows,
        case,
        json!([["local"], ["putLocal", "0000"], ["local"]]),
        json!([[null, "0000"], []]),
    );
    reopen(&mut rows, case);
    probe(
        &mut rows,
        case,
        "snapshot",
        json!([["local"]]),
        json!(["0000"]),
    );
    check(rows);
}

#[test]
fn empty_subscription_group_can_retain_its_state() {
    let case = "SBND02";
    let mut rows = vec![];
    transact(
        &mut rows,
        case,
        json!([
            ["replaceGroup", 0, "0100", [7]],
            ["replaceGroup", 0, "0200", []]
        ]),
        json!([[], []]),
    );
    reopen(&mut rows, case);
    transact(
        &mut rows,
        case,
        json!([["group", 0], ["contains", 0, 7], ["contains", 1, 7]]),
        json!([[["0200", []], false, false], []]),
    );
    check(rows);
}

#[test]
fn removing_shared_subscription_from_one_group_preserves_the_other() {
    let case = "SBND03";
    let mut rows = vec![];
    transact(
        &mut rows,
        case,
        json!([
            ["replaceGroup", 0, null, [7, 5]],
            ["replaceGroup", 1, "02", [7, 9]],
            ["replaceGroup", 0, null, [5]]
        ]),
        json!([[], []]),
    );
    reopen(&mut rows, case);
    transact(
        &mut rows,
        case,
        json!([
            ["contains", 0, 7],
            ["contains", 1, 7],
            ["group", 0],
            ["group", 1]
        ]),
        json!([[false, true, [null, [5]], ["02", [7, 9]]], []]),
    );
    check(rows);
}

#[test]
fn subscription_membership_watch_ignores_state_only_replacement() {
    let case = "SBND04";
    let mut rows = vec![];
    probe(
        &mut rows,
        case,
        "watch",
        json!([["group", 1]]),
        json!([[[]]]),
    );
    transact(
        &mut rows,
        case,
        json!([["replaceGroup", 1, "01", [7]]]),
        json!([[], [[[7]]]]),
    );
    transact(
        &mut rows,
        case,
        json!([
            ["replaceGroup", 1, "02", [7, 7]],
            ["putGroupState", 1, null],
            ["group", 1]
        ]),
        json!([[[null, [7]]], []]),
    );
    reopen(&mut rows, case);
    probe(
        &mut rows,
        case,
        "snapshot",
        json!([["groupState", 1], ["group", 1]]),
        json!([null, [7]]),
    );
    check(rows);
}

#[test]
fn stored_story_seen_id_retains_signed_extremes_across_reopen() {
    let case = "SBND05";
    let mut rows = vec![];
    transact(
        &mut rows,
        case,
        json!([
            ["putPeer", 7, "00ff", i32::MIN],
            ["putPeer", 8, "ff00", i32::MAX]
        ]),
        json!([[], []]),
    );
    reopen(&mut rows, case);
    transact(
        &mut rows,
        case,
        json!([["peer", 7], ["peer", 8]]),
        json!([[["00ff", i32::MIN], ["ff00", i32::MAX]], []]),
    );
    check(rows);
}

#[test]
fn deleting_peer_story_state_preserves_peer_with_matching_local_id() {
    let case = "SBND06";
    let mut rows = vec![];
    transact(
        &mut rows,
        case,
        json!([["putPeer", 7, "aa", 2], ["putPeer", SAME_LOCAL_ID, "bb", 3]]),
        json!([[], []]),
    );
    reopen(&mut rows, case);
    probe(
        &mut rows,
        case,
        "watch",
        json!([["peer", 7], ["peer", SAME_LOCAL_ID]]),
        json!([["aa", "bb"]]),
    );
    transact(
        &mut rows,
        case,
        json!([["putPeer", 7, null], ["peer", SAME_LOCAL_ID]]),
        json!([[["bb", 3]], [[null, "bb"]]]),
    );
    check(rows);
}

#[test]
fn exact_story_stats_count_the_seen_boundary_without_hiding_live_items() {
    let case = "SBND07";
    let mut rows = vec![];
    transact(
        &mut rows,
        case,
        json!([
            [
                "replaceItems",
                7,
                [[4, "aa", null, true, true], [5, "bb", null, false, false]]
            ],
            ["putPeer", 7, "ff", 3]
        ]),
        json!([[], []]),
    );
    reopen(&mut rows, case);
    probe(
        &mut rows,
        case,
        "watch",
        json!([["stats", [7]]]),
        json!([[[[7, [2, 2, true, true]]]]]),
    );
    transact(
        &mut rows,
        case,
        json!([["putPeer", 7, "ff", 4], ["stats", 7]]),
        json!([[[2, 1, false, true]], [[[[7, [2, 1, false, true]]]]]]),
    );
    transact(
        &mut rows,
        case,
        json!([["putPeer", 7, "ff", 5], ["stats", 7]]),
        json!([[[2, 0, false, true]], [[[[7, [2, 0, false, true]]]]]]),
    );
    check(rows);
}

#[test]
fn clearing_peer_story_state_restores_default_seen_cutoff() {
    let case = "SBND08";
    let mut rows = vec![];
    transact(
        &mut rows,
        case,
        json!([
            ["replaceItems", 7, [[1, "01", null, true, false]]],
            ["putPeer", 7, "02", 1],
            ["stats", 7],
            ["putPeer", 7, null],
            ["stats", 7]
        ]),
        json!([[[1, 0, false, false], [1, 1, true, false]], []]),
    );
    reopen(&mut rows, case);
    probe(
        &mut rows,
        case,
        "snapshot",
        json!([["stats", [7]], ["peer", 7], ["story", 7, 1]]),
        json!([[[7, [1, 1, true, false]]], null, "01"]),
    );
    check(rows);
}

#[test]
fn standalone_story_identity_includes_peer_namespace_and_story_id() {
    let case = "SBND09";
    let mut rows = vec![];
    transact(
        &mut rows,
        case,
        json!([
            ["putStory", 7, 8, "aa"],
            ["putStory", SAME_LOCAL_ID, 8, "bb"],
            ["putStory", 7, 9, "cc"]
        ]),
        json!([[], []]),
    );
    reopen(&mut rows, case);
    probe(
        &mut rows,
        case,
        "snapshot",
        json!([
            ["story", 7, 8],
            ["story", SAME_LOCAL_ID, 8],
            ["story", 7, 9],
            ["story", SAME_LOCAL_ID, 9],
            ["items", 7],
            ["expiration"]
        ]),
        json!(["aa", "bb", "cc", null, [], null]),
    );
    check(rows);
}

#[test]
fn replacing_indexed_item_overwrites_its_standalone_payload() {
    let case = "SBND10";
    let mut rows = vec![];
    transact(
        &mut rows,
        case,
        json!([["putStory", 7, 8, "aa"]]),
        json!([[], []]),
    );
    reopen(&mut rows, case);
    probe(
        &mut rows,
        case,
        "watch",
        json!([["story", 7, 8], ["items", 7]]),
        json!([["aa", []]]),
    );
    let item = json!([8, "bb", 10, false, false]);
    transact(
        &mut rows,
        case,
        json!([["replaceItems", 7, [item]], ["story", 7, 8], ["items", 7]]),
        json!([["bb", [item]], [["bb", [item]]]]),
    );
    check(rows);
}

#[test]
fn expiration_cutoff_respects_signed_timestamp_extremes() {
    let case = "SBND11";
    let mut rows = vec![];
    transact(
        &mut rows,
        case,
        json!([[
            "replaceItems",
            7,
            [
                [1, "01", i32::MAX, false, false],
                [2, "02", i32::MIN, false, false]
            ]
        ]]),
        json!([[], []]),
    );
    reopen(&mut rows, case);
    transact(
        &mut rows,
        case,
        json!([
            ["expired", i32::MIN],
            ["expired", i32::MAX - 1],
            ["expired", i32::MAX]
        ]),
        json!([[[[7, 2]], [[7, 2]], [[7, 1], [7, 2]]], []]),
    );
    probe(
        &mut rows,
        case,
        "snapshot",
        json!([["expiration"]]),
        json!([[7, 2, i32::MIN]]),
    );
    check(rows);
}

#[test]
fn explicit_zero_expiration_is_absent_while_negative_one_expires() {
    let case = "SBND12";
    let mut rows = vec![];
    transact(
        &mut rows,
        case,
        json!([[
            "replaceItems",
            7,
            [
                [1, "01", 0, false, false],
                [2, "02", -1, false, false],
                [3, "03", null, false, false]
            ]
        ]]),
        json!([[], []]),
    );
    reopen(&mut rows, case);
    transact(
        &mut rows,
        case,
        json!([
            ["items", 7],
            ["expired", -2],
            ["expired", -1],
            ["expired", 0]
        ]),
        json!([
            [
                [
                    [1, "01", null, false, false],
                    [2, "02", -1, false, false],
                    [3, "03", null, false, false]
                ],
                [],
                [[7, 2]],
                [[7, 2]]
            ],
            []
        ]),
    );
    check(rows);
}

#[test]
fn expiration_tie_moves_to_next_story_when_first_key_is_removed() {
    let case = "SBND13";
    let mut rows = vec![];
    let first = json!([2, "aa", 30, false, false]);
    let second = json!([9, "bb", 30, false, false]);
    transact(
        &mut rows,
        case,
        json!([["replaceItems", 7, [second, first]]]),
        json!([[], []]),
    );
    reopen(&mut rows, case);
    probe(
        &mut rows,
        case,
        "watch",
        json!([["expiration"]]),
        json!([[[7, 2, 30]]]),
    );
    transact(
        &mut rows,
        case,
        json!([["replaceItems", 7, [second]], ["expired", 30]]),
        json!([[[[7, 9]]], [[[7, 9, 30]]]]),
    );
    check(rows);
}

#[test]
fn expiration_watch_ignores_changed_later_deadline_until_minimum_is_removed() {
    let case = "SBND14";
    let mut rows = vec![];
    transact(
        &mut rows,
        case,
        json!([
            ["replaceItems", 7, [[1, "aa", 20, false, false]]],
            ["replaceItems", 8, [[1, "bb", 40, false, false]]]
        ]),
        json!([[], []]),
    );
    probe(
        &mut rows,
        case,
        "watch",
        json!([["expiration"]]),
        json!([[[7, 1, 20]]]),
    );
    transact(
        &mut rows,
        case,
        json!([
            ["replaceItems", 8, [[1, "cc", 30, true, true]]],
            ["expired", 30]
        ]),
        json!([[[[7, 1], [8, 1]]], []]),
    );
    transact(
        &mut rows,
        case,
        json!([["replaceItems", 7, []]]),
        json!([[], [[[8, 1, 30]]]]),
    );
    reopen(&mut rows, case);
    probe(
        &mut rows,
        case,
        "snapshot",
        json!([["expiration"]]),
        json!([[8, 1, 30]]),
    );
    check(rows);
}

#[test]
fn story_item_watch_reports_flag_only_change_with_same_payload_and_deadline() {
    let case = "SBND15";
    let mut rows = vec![];
    let old = json!([4, "aa", 30, false, false]);
    let new = json!([4, "aa", 30, true, true]);
    transact(
        &mut rows,
        case,
        json!([["replaceItems", 7, [old]]]),
        json!([[], []]),
    );
    reopen(&mut rows, case);
    probe(
        &mut rows,
        case,
        "watch",
        json!([["items", 7], ["story", 7, 4], ["expiration"]]),
        json!([[[old], "aa", [7, 4, 30]]]),
    );
    transact(
        &mut rows,
        case,
        json!([["replaceItems", 7, [new]], ["stats", 7]]),
        json!([[[1, 1, true, true]], [[[new], "aa", [7, 4, 30]]]]),
    );
    check(rows);
}

#[test]
fn inexact_marker_at_exact_top_keeps_real_story_counts() {
    let case = "SBND16";
    let mut rows = vec![];
    transact(
        &mut rows,
        case,
        json!([
            [
                "replaceItems",
                7,
                [[3, "aa", null, true, false], [4, "bb", null, false, false]]
            ],
            ["inexact", 7, 4, true],
            ["clearInexact", 7],
            ["stats", 7]
        ]),
        json!([[[2, 2, true, false]], []]),
    );
    reopen(&mut rows, case);
    probe(
        &mut rows,
        case,
        "snapshot",
        json!([["stats", [7]]]),
        json!([[[7, [2, 2, true, false]]]]),
    );
    check(rows);
}

#[test]
fn clearing_persisted_inexact_marker_leaves_items_and_expirations() {
    let case = "SBND17";
    let mut rows = vec![];
    let item = json!([3, "aa", 90, true, false]);
    transact(
        &mut rows,
        case,
        json!([["replaceItems", 7, [item]], ["inexact", 7, 4, true]]),
        json!([[], []]),
    );
    reopen(&mut rows, case);
    transact(
        &mut rows,
        case,
        json!([
            ["stats", 7],
            ["clearInexact", 7],
            ["stats", 7],
            ["items", 7],
            ["expired", 90]
        ]),
        json!([[[1, 1, false, true], null, [item], [[7, 3]]], []]),
    );
    reopen(&mut rows, case);
    probe(
        &mut rows,
        case,
        "snapshot",
        json!([["stats", [7]], ["items", 7], ["expiration"]]),
        json!([[], [item], [7, 3, 90]]),
    );
    check(rows);
}

#[test]
fn repeated_story_writes_publish_only_the_final_payload_at_commit() {
    let case = "SBND18";
    let mut rows = vec![];
    probe(
        &mut rows,
        case,
        "watch",
        json!([["story", 7, 1]]),
        json!([[null]]),
    );
    transact(
        &mut rows,
        case,
        json!([
            ["putStory", 7, 1, "aa"],
            ["story", 7, 1],
            ["putStory", 7, 1, "bb"],
            ["story", 7, 1]
        ]),
        json!([["aa", "bb"], [["bb"]]]),
    );
    transact(
        &mut rows,
        case,
        json!([["putStory", 7, 1, "cc"], ["putStory", 7, 1, "bb"]]),
        json!([[], []]),
    );
    reopen(&mut rows, case);
    probe(
        &mut rows,
        case,
        "snapshot",
        json!([["story", 7, 1]]),
        json!(["bb"]),
    );
    check(rows);
}
