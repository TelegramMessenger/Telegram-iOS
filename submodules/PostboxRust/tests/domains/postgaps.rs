use super::*;

fn postgaps_case(id: &str, steps: Vec<(Value, Value)>) {
    let mut rows = Vec::new();
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn notification_overrides_overlay_current_values_and_keep_the_server_deadline() {
    postgaps_case(
        "POSTG01",
        vec![
            (
                json!([
                    "postgaps",
                    "tx",
                    ["peers", ["42", "77"], ["77", null]],
                    ["settings", "77", 2, 300],
                    ["pending", "77", 7, 100],
                    ["get-settings", "77"],
                    ["settings", "77", 3, 200],
                    ["pending", "77", 8, 400],
                    ["get-settings", "77"],
                    ["get-settings", "42"]
                ]),
                json!([[[7, 100], [7, 100]], [[8, 400], [8, 400]], [null, null]]),
            ),
            (
                json!([
                    "postgaps",
                    "tx",
                    ["due-settings", 199],
                    ["due-settings", 200]
                ]),
                json!([[], [["77", [3, 200]]]]),
            ),
            (
                json!(["postgaps", "history", "42", null, false]),
                json!(["upper", [], null, [], [[8, 400]]]),
            ),
            (
                json!([
                    "postgaps",
                    "tx",
                    ["pending", "77", null, null],
                    ["get-settings", "77"]
                ]),
                json!([[[3, 200], null]]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["postgaps", "history", "42", null, false]),
                json!(["upper", [], null, [], [[3, 200]]]),
            ),
            (
                json!(["postgaps", "tx", ["settings", "77", 0, null]]),
                json!([]),
            ),
            (
                json!([
                    "postgaps",
                    "tx",
                    ["due-settings", 900],
                    ["get-settings", "77"]
                ]),
                json!([[], [[0, null], null]]),
            ),
        ],
    );
}

#[test]
fn thread_history_loads_its_interface_context_and_root_uses_top_tagged_thread_fallback() {
    let first = json!(["42", 0, 1]);
    let tagged = json!(["42", 0, 2]);
    let other = json!(["42", 0, 3]);
    let missing = json!(["42", 0, 9]);
    postgaps_case(
        "POSTG02",
        vec![
            (
                json!([
                    "postgaps",
                    "tx",
                    ["peers", ["42", null]],
                    ["put", first, 101, 71, 0, []],
                    ["put", tagged, 102, 71, 16, []],
                    ["put", other, 103, 72, 0, []],
                    ["interface", "42", 71, [first, missing], "a1"],
                    ["interface", "42", null, [other], "b0"]
                ]),
                json!([]),
            ),
            (
                json!(["postgaps", "history", "42", 71, false]),
                json!(["upper", [tagged], "a1", [first], [null]]),
            ),
            (
                json!(["postgaps", "history", "42", 71, true]),
                json!(["upper", [tagged], "b0", [other], [null]]),
            ),
            (
                json!(["postgaps", "history", "42", null, false]),
                json!(["upper", [tagged], "b0", [other], [null]]),
            ),
            (json!(["postgaps", "tx", ["delete", tagged]]), json!([])),
            (
                json!(["postgaps", "history", "42", null, false]),
                json!(["upper", [], "b0", [other], [null]]),
            ),
        ],
    );
}

#[test]
fn migrated_history_uses_the_older_chat_read_anchor_and_advances_both_read_states() {
    let old1 = json!(["44", 0, 1]);
    let old2 = json!(["44", 0, 2]);
    let main1 = json!(["45", 0, 1]);
    let main2 = json!(["45", 0, 2]);
    postgaps_case(
        "POSTG03",
        vec![
            (
                json!([
                    "postgaps",
                    "tx",
                    ["peers", ["44", null], ["45", null]],
                    ["put", old1, 101, null, 4, []],
                    ["put", old2, 102, null, 4, []],
                    ["put", main1, 201, null, 4, []],
                    ["put", main2, 202, null, 4, []],
                    ["include", "45"],
                    ["related", "45", old2],
                    ["index-read", old1, 101, 1],
                    ["index-read", main1, 201, 1],
                    ["unread", "44"],
                    ["unread", "45"]
                ]),
                json!([1, 1]),
            ),
            (
                json!(["postgaps", "history", "45", null, false]),
                json!([["44", 0, 1, 101], [], null, [], [null]]),
            ),
            (
                json!([
                    "postgaps",
                    "tx",
                    ["interactive", main2, 202],
                    ["unread", "44"],
                    ["unread", "45"]
                ]),
                json!([0, 0]),
            ),
            (
                json!(["postgaps", "history", "45", null, false]),
                json!(["upper", [], null, [], [null]]),
            ),
        ],
    );
}

#[test]
fn history_scans_stop_at_exhaustion_and_missing_peer_lookup_does_not_retry() {
    let earlier = json!(["42", 0, 1]);
    let later = json!(["42", 0, 2]);
    let other = json!(["42", 1, 3]);
    postgaps_case(
        "POSTG04",
        vec![
            (
                json!(["postgaps", "load-missing", "42", ["peers", ["42", null]]]),
                json!([[], [], "42"]),
            ),
            (
                json!([
                    "postgaps",
                    "tx",
                    ["scan", "42", 0, 100],
                    ["put", later, 200, null, 0, ["ff", "00"]],
                    ["put", earlier, 100, null, 0, []],
                    ["put", other, 300, null, 0, ["11"]],
                    ["scan", "42", 0, 100],
                    ["scan", "42", 1, 100],
                    ["scan", "42", 0, 0]
                ]),
                json!([
                    [[], []],
                    [[2, 1], [[2, ["ff", "00"]], [1, []]]],
                    [[3], [[3, ["11"]]]],
                    [[], []]
                ]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["postgaps", "tx", ["scan", "42", 0, 100]]),
                json!([[[2, 1], [[2, ["ff", "00"]], [1, []]]]]),
            ),
        ],
    );
}

#[test]
fn interactive_transaction_signal_can_emit_before_its_commit_callback() {
    postgaps_case(
        "POSTG05",
        vec![(
            json!(["postgaps", "signal"]),
            json!([["body", "a0", "completed", "after commit"], "a0"]),
        )],
    );
}
