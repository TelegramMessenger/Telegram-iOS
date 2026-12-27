use super::*;

fn view_case(id: &str, steps: impl IntoIterator<Item = (Value, Value, Value)>) {
    let mut rows = vec![];
    for (action, reads, snapshots) in steps {
        let mut op = vec![json!("viewgaps")];
        op.extend(action.as_array().unwrap().iter().cloned());
        push(
            &mut rows,
            id,
            json!(op),
            json!([reads, snapshots]),
            json!([]),
        );
    }
    check(rows);
}

fn view_step(action: Value, snapshots: Value) -> (Value, Value, Value) {
    (action, json!([]), snapshots)
}

#[test]
fn preference_prefix_and_exact_keys_have_independent_committed_snapshots() {
    let keys = json!([["prefix", "a1"], ["exact", ["a100", "a2"]]]);
    let start = json!([{"a100": "01", "a1fe": "02"}, {"a100": "01", "a2": "03"}]);
    let replaced = json!([{"a100": "04", "a101": "05"}, {"a100": "04", "a2": "06"}]);
    view_case(
        "VG01",
        [
            view_step(
                json!([
                    "tx",
                    "local",
                    ["pref", "a100", "01"],
                    ["pref", "a1fe", "02"],
                    ["pref", "a2", "03"]
                ]),
                json!({}),
            ),
            view_step(
                json!(["watch", "prefs", ["combined", keys]]),
                json!({"prefs": [start]}),
            ),
            (json!(["hold", "prefs", keys]), start.clone(), json!({})),
            view_step(
                json!([
                    "tx",
                    "local",
                    ["pref", "a100", "01"],
                    ["pref", "a1fa", null],
                    ["pref", "a200", "09"]
                ]),
                json!({}),
            ),
            view_step(
                json!([
                    "tx",
                    "local",
                    ["pref", "a100", "04"],
                    ["pref", "a1fe", null],
                    ["pref", "a101", "05"],
                    ["pref", "a2", "06"]
                ]),
                json!({"prefs": [replaced]}),
            ),
            (
                json!(["refresh", "prefs"]),
                json!([false, start]),
                json!({}),
            ),
            view_step(json!(["stop", "prefs"]), json!({})),
            view_step(
                json!([
                    "tx",
                    "local",
                    ["pref", "a100", null],
                    ["pref", "a101", null]
                ]),
                json!({}),
            ),
            view_step(
                json!(["watch", "prefs", ["combined", keys]]),
                json!({"prefs": [[{}, {"a2": "06"}]]}),
            ),
        ],
    );
}

#[test]
fn refreshing_a_held_combined_view_reloads_history_and_preserves_held_preferences() {
    let keys = json!([["prefix", "b1"], ["history", 803, null, null]]);
    let old = json!([{"b100": "ab"}, [[803, 2, "old"]]]);
    let new = json!([{"b100": "ab"}, [[803, 2, "old"], [803, 3, "new"]]]);
    view_case(
        "VG02",
        [
            view_step(
                json!([
                    "tx",
                    "local",
                    ["pref", "b100", "ab"],
                    ["message", 803, 2, 100, "old"]
                ]),
                json!({}),
            ),
            (json!(["hold", "mixed", keys]), old, json!({})),
            view_step(
                json!([
                    "tx",
                    "local",
                    ["pref", "b100", "cd"],
                    ["message", 803, 3, 200, "new"]
                ]),
                json!({}),
            ),
            (json!(["refresh", "mixed"]), json!([true, new]), json!({})),
            view_step(
                json!(["watch", "fresh", ["combined", keys]]),
                json!({"fresh": [[{"b100": "cd"}, [[803, 2, "old"], [803, 3, "new"]]]]}),
            ),
        ],
    );
}

#[test]
fn combined_histories_track_tag_spaces_and_migrated_chat_holes() {
    let main = (3_i64 << 32) | 901;
    let source = (3_i64 << 32) | 902;
    let thread = (3_i64 << 32) | 903;
    let custom = (3_i64 << 32) | 904;
    let end = i32::MAX - 1;
    let history_keys = json!([
        ["history", main, null, null],
        ["history", thread, 9, 8],
        ["history", custom, null, "f1"]
    ]);
    let base_hole = json!([main, null, [end, 1], []]);
    let migrated_hole = json!([source, null, [end, 1], []]);
    let thread_hole = json!([thread, 9, [end, 1], [8]]);
    let custom_hole = json!([custom, null, [end, 1], ["f1", null]]);
    view_case(
        "VG03",
        [
            view_step(
                json!([
                    "tx",
                    "local",
                    ["close", main, null, null, 1, end],
                    ["close", source, null, null, 1, end],
                    ["close", thread, 9, 8, 1, end],
                    ["close", custom, null, "f1", 1, end],
                    ["hole", main, null, null, 2, 3],
                    ["hole", source, null, null, 4, 6],
                    ["hole", thread, 9, 8, 8, 9],
                    ["hole", custom, null, "f1", 10, 11]
                ]),
                json!({}),
            ),
            view_step(
                json!(["watch", "combined", ["combined", history_keys]]),
                json!({"combined": [[[], [], []]]}),
            ),
            view_step(json!(["watch", "holes", ["holes"]]), json!({"holes": [[]]})),
            view_step(
                json!(["watch", "direct", ["history", main]]),
                json!({"direct": [["initial", []]], "holes": [[base_hole, thread_hole, custom_hole]]}),
            ),
            view_step(
                json!([
                    "tx",
                    "local",
                    ["close", main, null, null, 2, 3],
                    ["close", thread, 9, 8, 8, 9],
                    ["close", custom, null, "f1", 10, 11]
                ]),
                json!({"combined": [[[], [], []]], "direct": [["fill", []]], "holes": [[]]}),
            ),
            view_step(
                json!(["tx", "local", ["migrate", main, source]]),
                json!({"combined": [[[], [], []]], "direct": [["visible", []]], "holes": [[migrated_hole]]}),
            ),
            view_step(
                json!(["tx", "local", ["close", source, null, null, 4, 6]]),
                json!({"combined": [[[], [], []]], "direct": [["fill", []]], "holes": [[]]}),
            ),
            view_step(
                json!(["tx", "local", ["migrate", main, null]]),
                json!({"combined": [[[], [], []]], "direct": [["visible", []]]}),
            ),
            view_step(
                json!(["tx", "local", ["hole", main, null, null, 7, 8]]),
                json!({"combined": [[[], [], []]], "direct": [["fill", []]]}),
            ),
            view_step(
                json!(["watch", "fresh", ["history", main]]),
                json!({"fresh": [["initial", []]], "holes": [[base_hole]]}),
            ),
        ],
    );
}

#[test]
fn external_writer_refreshes_history_chat_and_live_read_synchronization() {
    let before = json!([[805, 1, "old"]]);
    let afterward = json!([[805, 1, "old"], [805, 2, "new"]]);
    view_case(
        "VG04",
        [
            view_step(json!(["writer"]), json!({})),
            view_step(
                json!([
                    "tx",
                    "local",
                    ["peer", 805, "Original"],
                    ["include", 805],
                    ["message", 805, 1, 100, "old"]
                ]),
                json!({}),
            ),
            view_step(
                json!(["watch", "history", ["history", 805]]),
                json!({"history": [["initial", before]]}),
            ),
            view_step(
                json!(["watch", "chat", ["chat"]]),
                json!({"chat": [["generic", [[805, "old"]]]]}),
            ),
            view_step(
                json!(["watch", "peer", ["peer", 805]]),
                json!({"peer": ["Original"]}),
            ),
            view_step(json!(["watch", "sync", ["sync"]]), json!({"sync": [[]]})),
            view_step(
                json!([
                    "tx",
                    "writer",
                    ["peer", 805, "Renamed"],
                    ["message", 805, 2, 200, "new"],
                    ["validate", 805]
                ]),
                json!({
                    "history": [["generic", afterward]],
                    "chat": [["generic", [[805, "new"]]]],
                    "sync": [[[805, "validate"]]]
                }),
            ),
            view_step(
                json!(["watch", "peerNow", ["peer", 805]]),
                json!({"peerNow": ["Renamed"]}),
            ),
            view_step(
                json!(["tx", "local", ["push", 805, true]]),
                json!({"sync": [[[805, "push", null, true]]]}),
            ),
            view_step(
                json!(["tx", "local", ["synced", 805]]),
                json!({"sync": [[]]}),
            ),
            view_step(json!(["stop", "history"]), json!({})),
            view_step(json!(["stop", "chat"]), json!({})),
            view_step(json!(["stop", "sync"]), json!({})),
            view_step(
                json!([
                    "tx",
                    "writer",
                    ["message", 805, 3, 250, "latest"],
                    ["validate", 805]
                ]),
                json!({}),
            ),
            view_step(
                json!(["watch", "sync", ["sync"]]),
                json!({"sync": [[[805, "validate"]]]}),
            ),
        ],
    );
}

#[test]
fn external_push_reconstructs_missing_read_state_and_then_sync_flag() {
    view_case(
        "VG-PUSH",
        [
            view_step(json!(["writer"]), json!({})),
            view_step(json!(["watch", "sync", ["sync"]]), json!({"sync":[[]]})),
            view_step(
                json!(["tx", "writer", ["push", 815, true]]),
                json!({"sync":[[[815,"push",null,true]]]}),
            ),
            view_step(
                json!(["tx", "writer", ["synced", 815]]),
                json!({"sync":[[]]}),
            ),
            view_step(json!(["stop", "sync"]), json!({})),
        ],
    );
}
