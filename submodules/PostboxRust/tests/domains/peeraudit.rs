use super::*;

fn request(rows: &mut Vec<Value>, case: &str, args: Value, reads: Value) {
    let mut op = vec![json!("peeraudit")];
    op.extend(args.as_array().unwrap().iter().cloned());
    push(rows, case, json!(op), reads, json!([]));
}

#[test]
fn explicit_peer_view_refreshes_reread_associations_and_topic_drafts() {
    let mut rows = vec![];
    request(
        &mut rows,
        "D10-peer-audit-refresh",
        json!(["refresh"]),
        json!([
            [false, false, false, false, true, true, true],
            [false, false, false, false, false, false, true],
            1,
            true,
            [2],
            ["topic draft", 2, 77, 41],
            false
        ]),
    );
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, dir.path(), &rows);
        let reads = replies[0]["reads"].as_array_mut().unwrap();
        assert_eq!(reads[2], json!([[1, 77]]), "draft key set after refresh");
        drop(reads.splice(2..3, [json!(1), json!(true)]));
        compare(&want, &replies).unwrap_or_else(|e| panic!("{exe}: {e}"));
    }
}

#[test]
fn repeated_cached_peer_updates_preserve_the_additional_peer() {
    let mut rows = vec![];
    request(
        &mut rows,
        "D10-peer-audit-cache-replay",
        json!(["cacheReplay"]),
        json!([[[1, 2], null], [[1, 2, 4], [4]]]),
    );
    check(rows);
}

#[test]
fn rendered_peer_equality_checks_peer_count_and_associated_media() {
    let mut rows = vec![];
    request(
        &mut rows,
        "D10-peer-audit-rendered",
        json!(["rendered"]),
        json!([false, false, false, false, true]),
    );
    check(rows);
}

#[test]
fn removed_chat_state_and_unreadable_contact_rows_preserve_other_entries() {
    let mut rows = vec![];
    let case = "D10-peer-audit-table";
    request(
        &mut rows,
        case,
        json!([
            "table",
            ["chatState", 1, "temporary"],
            ["chatState", 2, "persistent"],
            ["readChatState", 1],
            ["readChatState", 2],
            ["incompatibleContact", "01"],
            ["contact", "02", "later"],
            ["contacts"]
        ]),
        json!(["temporary", "persistent", [["02", "later"]]]),
    );
    request(
        &mut rows,
        case,
        json!([
            "table",
            ["chatState", 1, null],
            ["readChatState", 1],
            ["readChatState", 2]
        ]),
        json!([null, "persistent"]),
    );
    push(&mut rows, case, json!(["restart"]), json!([]), json!([]));
    request(
        &mut rows,
        case,
        json!([
            "table",
            ["readChatState", 1],
            ["readChatState", 2],
            ["contacts"]
        ]),
        json!([null, "persistent", [["02", "later"]]]),
    );
    check(rows);
}

#[test]
fn settings_are_cleared_from_an_existing_view_until_its_peer_arrives() {
    let mut rows = vec![];
    request(
        &mut rows,
        "D10-peer-audit-settings-before-peer",
        json!(["absentPeer"]),
        json!([[[[], 7]], [7, [[[], null]]], [7, []], [[[91], 8]]]),
    );
    check(rows);
}

#[test]
fn cached_message_views_ignore_read_replay_and_unrelated_removals() {
    let mut rows = vec![];
    request(
        &mut rows,
        "D10-peer-audit-cached-message-replay",
        json!(["messageReplay"]),
        json!([
            [[[1], [1]]],
            [2, []],
            [[true, false], []],
            [[false, false], [[[], []]]]
        ]),
    );
    check(rows);
}

fn peer_steps(id: &str, steps: impl IntoIterator<Item = (Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn associated_peer_view_accumulates_secret_chats_in_separate_transactions() {
    peer_steps(
        "D10-peer-audit-incremental-associations",
        [
            (
                json!([
                    "peers",
                    "tx",
                    ["put", 600, "User", null, null, false],
                    ["put", 601, "Other", null, null, false]
                ]),
                json!([]),
            ),
            (json!(["peers", "watch", "associated", 600]), json!([{}])),
            (
                json!(["peers", "tx", ["put", 610, "Secret", 600, null, true]]),
                json!([]),
            ),
            (json!(["peers", "events"]), json!([{"600": [610]}])),
            (
                json!(["peers", "tx", ["put", 611, "Secret", 600, null, true]]),
                json!([]),
            ),
            (json!(["peers", "events"]), json!([{"600": [610, 611]}])),
        ],
    );
}

#[test]
fn cached_peer_write_replaces_repeated_misses_before_and_after_commit() {
    peer_steps(
        "D10-peer-audit-replace-miss",
        [
            (
                json!([
                    "peers",
                    "tx",
                    ["cached", 1],
                    ["cached", 1],
                    ["cache", 1, [2], null],
                    ["cached", 1]
                ]),
                json!([null, null, [[2], null]]),
            ),
            (json!(["peers", "tx", ["cached", 1]]), json!([[[2], null]])),
        ],
    );
}

#[test]
fn stored_cached_peer_loads_between_misses_for_another_peer() {
    peer_steps(
        "D10-peer-audit-independent-misses",
        [
            (json!(["peers", "tx", ["cache", 10, [11], null]]), json!([])),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "peers",
                    "tx",
                    ["cached", 12],
                    ["cached", 10],
                    ["cached", 12]
                ]),
                json!([null, [[11], null], null]),
            ),
        ],
    );
}
