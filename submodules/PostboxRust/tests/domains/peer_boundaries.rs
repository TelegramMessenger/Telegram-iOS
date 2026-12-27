use super::*;

fn scenario(id: &str, steps: impl IntoIterator<Item = (Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

fn restart() -> (Value, Value) {
    (json!(["restart"]), json!([]))
}

#[test]
fn rejected_reparenting_preserves_reverse_index_after_reopen() {
    scenario(
        "PBND01",
        [
            (
                json!(["peers", "tx", ["put", 21, "Original", 7, 8, true]]),
                json!([]),
            ),
            (
                json!([
                    "peers",
                    "tx",
                    ["reject", 21, "Moved", 8, 7, false],
                    ["get", 21]
                ]),
                json!([[21, "Original", 7, 8, true]]),
            ),
            restart(),
            (
                json!([
                    "peers",
                    "tx",
                    ["associated", 7],
                    ["associated", 8],
                    ["get", 21]
                ]),
                json!([[21], [], [21, "Original", 7, 8, true]]),
            ),
        ],
    );
}

#[test]
fn removing_one_reverse_link_leaves_its_sibling_in_the_view() {
    scenario(
        "PBND02",
        [
            (
                json!([
                    "peers",
                    "tx",
                    ["put", 5, "A", 1, null, false],
                    ["put", 6, "B", 1, null, false]
                ]),
                json!([]),
            ),
            (
                json!(["peers", "watch", "associated", 1]),
                json!([{"1":[5,6]}]),
            ),
            (
                json!(["peers", "tx", ["put", 5, "Detached", null, 1, false]]),
                json!([]),
            ),
            (json!(["peers", "events"]), json!([{"1":[6]}])),
            restart(),
            (json!(["peers", "tx", ["associated", 1]]), json!([[6]])),
        ],
    );
}

#[test]
fn cached_history_namespace_change_survives_duplicate_member_ids() {
    scenario(
        "PBND03",
        [
            (
                json!(["peers", "tx", ["cache", 4, [9, 7, 9], [6, 0, 82]]]),
                json!([]),
            ),
            (
                json!(["peers", "watch", "cached", 4]),
                json!([[[7, 9], [6, 0, 82]]]),
            ),
            (
                json!(["peers", "tx", ["cache", 4, [7, 9], [6, 1, 82]]]),
                json!([]),
            ),
            (json!(["peers", "events"]), json!([[[7, 9], [6, 1, 82]]])),
            restart(),
            (
                json!(["peers", "tx", ["cached", 4]]),
                json!([[[7, 9], [6, 1, 82]]]),
            ),
        ],
    );
}

#[test]
fn nil_cache_update_preserves_existing_members_and_missing_rows() {
    scenario(
        "PBND04",
        [
            (
                json!([
                    "peers",
                    "tx",
                    ["cache", 1, [], null],
                    ["cache", 2, [1], null]
                ]),
                json!([]),
            ),
            (
                json!([
                    "peers",
                    "tx",
                    ["cache", 2, null, null],
                    ["cached", 1],
                    ["cached", 2],
                    ["cached", 3]
                ]),
                json!([[[], null], [[1], null], null]),
            ),
            restart(),
            (
                json!(["peers", "tx", ["cached", 1], ["cached", 2], ["cached", 3]]),
                json!([[[], null], [[1], null], null]),
            ),
        ],
    );
}

#[test]
fn presence_maximum_handles_signed_extremes_and_explicit_downgrade() {
    let low = i32::MIN;
    let high = i32::MAX;
    scenario(
        "PBND05",
        [
            (
                json!([
                    "peers",
                    "tx",
                    ["presence", 5, low, true],
                    ["readPresence", 5],
                    ["presence", 5, high, true],
                    ["readPresence", 5]
                ]),
                json!([low, high]),
            ),
            restart(),
            (
                json!([
                    "peers",
                    "tx",
                    ["presence", 5, low, true],
                    ["readPresence", 5],
                    ["presence", 5, low, false],
                    ["readPresence", 5]
                ]),
                json!([high, low]),
            ),
        ],
    );
}

#[test]
fn local_contact_clear_keeps_remote_count_and_presence() {
    scenario(
        "PBND06",
        [
            (
                json!([
                    "peers",
                    "tx",
                    ["put", 17, "Lime", null, null, false],
                    ["presence", 17, 43, false],
                    ["contacts", 17],
                    ["contactCount", 22]
                ]),
                json!([]),
            ),
            (json!(["peers", "tx", ["contacts"]]), json!([])),
            restart(),
            (
                json!([
                    "peers",
                    "tx",
                    ["contactIds"],
                    ["readPresence", 17],
                    ["isContact", 17]
                ]),
                json!([[22, []], 43, false]),
            ),
            (json!(["peers", "searchContacts", "lime"]), json!([[], {}])),
            (json!(["peers", "tx", ["contacts", 17]]), json!([])),
            (
                json!(["peers", "searchContacts", "lime"]),
                json!([[17],{"17":43}]),
            ),
        ],
    );
}

#[test]
fn tied_notification_deadlines_are_removed_independently() {
    scenario(
        "PBND07",
        [
            (
                json!([
                    "peers",
                    "tx",
                    ["currentSettings", 1, 4, 16],
                    ["currentSettings", 2, 7, 16]
                ]),
                json!([]),
            ),
            (
                json!(["peers", "tx", ["dueSettings", 15], ["dueSettings", 16]]),
                json!([{},{"1":[4,16],"2":[7,16]}]),
            ),
            (
                json!(["peers", "tx", ["currentSettings", 1, 4, null]]),
                json!([]),
            ),
            restart(),
            (
                json!(["peers", "tx", ["dueSettings", 16], ["readSettings", 1]]),
                json!([{"2":[7,16]},[[4,null],null]]),
            ),
        ],
    );
}

#[test]
fn pending_only_setting_returns_to_missing_when_cancelled() {
    scenario(
        "PBND08",
        [
            (json!(["peers", "tx", ["pendingSettings", 8, 3]]), json!([])),
            restart(),
            (
                json!(["peers", "watch", "pending"]),
                json!([{"8":[3,null]}]),
            ),
            (
                json!([
                    "peers",
                    "tx",
                    ["pendingSettings", 8, null],
                    ["readSettings", 8]
                ]),
                json!([[null, null]]),
            ),
            (json!(["peers", "events"]), json!([{}])),
            restart(),
            (
                json!(["peers", "tx", ["readSettings", 8]]),
                json!([[null, null]]),
            ),
        ],
    );
}

#[test]
fn cached_message_lookup_matches_both_peer_and_local_id() {
    let cache = json!([[2], [[2, 11]]]);
    scenario(
        "PBND09",
        [
            (
                json!(["identity","tx",["peer",{"id":1,"title":"Owner"}],["peer",{"id":2,"title":"Member"}],["cached",1,[2,2],[[2,11],[2,11]]],["message",1,11,"local"]]),
                json!([]),
            ),
            (
                json!([
                    "identity",
                    "watch",
                    [["cacheMessages", 1]],
                    [["message", 2, 11, "linked"]],
                    [["delete", 1, 11]]
                ]),
                json!([[[[cache,{}]]],[[],[[[cache,{"2:11":"linked"}]]]],[[],[]]]),
            ),
        ],
    );
}

#[test]
fn cache_replacement_drops_resolved_messages_before_late_insertion() {
    let full = json!([[1], [[1, 3]]]);
    let next = json!([[], [[1, 4]]]);
    scenario(
        "PBND10",
        [
            (
                json!(["identity","tx",["peer",{"id":1,"title":"Owner"}],["message",1,3,"initial"],["cached",1,[1],[[1,3]]]]),
                json!([]),
            ),
            (
                json!([
                    "identity",
                    "watch",
                    [["cacheMessages", 1]],
                    [["cached", 1, [], [[1, 4]]]],
                    [["delete", 1, 3]],
                    [["message", 1, 4, "replacement"]]
                ]),
                json!([[[[full,{"1:3":"initial"}]]],[[],[[[next,{}]]]],[[],[]],[[],[[[next,{"1:4":"replacement"}]]]]]),
            ),
            restart(),
            (
                json!(["identity", "watch", [["cacheMessages", 1]]]),
                json!([[[[next,{"1:4":"replacement"}]]]]),
            ),
        ],
    );
}

#[test]
fn alias_only_edit_replaces_search_tokens_without_losing_title() {
    scenario(
        "PBND11",
        [
            (
                json!(["identity","tx",["peer",{"id":8,"title":"Harbor","aliases":["shoreline","mariner"]}],["contacts",8]]),
                json!([]),
            ),
            (
                json!(["identity", "tx", ["search", "shore", null]]),
                json!([[[8, [8]]]]),
            ),
            (
                json!(["identity","tx",["peer",{"id":8,"title":"Harbor","aliases":["mariner","ocean"]}]]),
                json!([]),
            ),
            restart(),
            (
                json!([
                    "identity",
                    "tx",
                    ["search", "shore", null],
                    ["search", "marin", null],
                    ["search", "ocean", null],
                    ["search", "harb", null]
                ]),
                json!([[], [[8, [8]]], [[8, [8]]], [[8, [8]]]]),
            ),
        ],
    );
}

#[test]
fn search_keeps_a_chat_after_contact_removal_until_group_detaches() {
    scenario(
        "PBND12",
        [
            (
                json!(["identity","tx",["peer",{"id":7,"title":"Quartz"}],["group",7,0,24],["contacts",7]]),
                json!([]),
            ),
            (json!(["identity", "tx", ["contacts"]]), json!([])),
            (
                json!(["identity","tx",["search","quar",null],["search","quar",{"contact":true}]]),
                json!([[[7, [7]]], []]),
            ),
            (
                json!(["identity", "tx", ["group", 7, null, null]]),
                json!([]),
            ),
            restart(),
            (
                json!(["identity", "tx", ["search", "quar", null]]),
                json!([[]]),
            ),
        ],
    );
}

#[test]
fn pending_settings_mask_a_remote_update_until_cleared_after_restart() {
    scenario(
        "PBND13",
        [
            (
                json!([
                    "identity",
                    "tx",
                    ["current", 3, 1],
                    ["pending", 3, 0],
                    ["current", 3, 2],
                    ["settings", 3]
                ]),
                json!([[0, 0]]),
            ),
            restart(),
            (
                json!([
                    "identity",
                    "tx",
                    ["settings", 3],
                    ["pending", 3, null],
                    ["settings", 3]
                ]),
                json!([[0, 0], [2, null]]),
            ),
        ],
    );
}

#[test]
fn absent_draft_edits_leave_active_watch_silent() {
    let root = json!(["5", null]);
    scenario(
        "PBND14",
        [
            (
                json!(["drafts", "watch", "active", ["active"]]),
                json!([[]]),
            ),
            (
                json!([
                    "drafts",
                    "tx",
                    ["merge", [root, "extend", "suffix", ["aa"]]],
                    ["merge", [root, "echo"]],
                    ["get", root]
                ]),
                json!([[[root, null]], [[root, null]], null]),
            ),
            (json!(["drafts", "drain", "active"]), json!([[]])),
            (json!(["drafts", "unwatch", "active"]), json!([])),
        ],
    );
}

#[test]
fn stopping_and_resuming_a_draft_toggles_membership_without_reallocating() {
    let root = json!(["5", null]);
    let live = json!(["9", 0, null, "8", 50, "typing", [], false]);
    let stopped = json!(["9", 0, null, "8", 50, "typing", [], true]);
    scenario(
        "PBND15",
        [
            (
                json!(["drafts", "tx", ["merge", [root, "replace", live]]]),
                json!([[[root, null]]]),
            ),
            (
                json!(["drafts", "watch", "active", ["active"]]),
                json!([[root]]),
            ),
            (
                json!([
                    "drafts",
                    "tx",
                    ["merge", [root, "replace", stopped]],
                    ["get", root]
                ]),
                json!([[[root, live]], ["9", 1, "8", 50, "typing", [], true]]),
            ),
            (json!(["drafts", "drain", "active"]), json!([[[]]])),
            (
                json!([
                    "drafts",
                    "tx",
                    ["merge", [root, "replace", live]],
                    ["get", root]
                ]),
                json!([[[root, stopped]], ["9", 1, "8", 50, "typing", [], false]]),
            ),
            (json!(["drafts", "drain", "active"]), json!([[[root]]])),
            (json!(["drafts", "unwatch", "active"]), json!([])),
        ],
    );
}

#[test]
fn removing_and_recreating_the_same_draft_allocates_a_new_stable_id() {
    let root = json!(["42", null]);
    let draft = json!(["12", 0, null, "8", 30, "again", [], false]);
    scenario(
        "PBND16",
        [(
            json!([
                "drafts",
                "tx",
                ["merge", [root, "replace", draft]],
                ["merge", [root, "remove"]],
                ["merge", [root, "replace", draft]],
                ["get", root]
            ]),
            json!([
                [[root, null]],
                [[root, draft]],
                [[root, null]],
                ["12", 2, "8", 30, "again", [], false]
            ]),
        )],
    );
}

#[test]
fn zero_thread_and_root_drafts_with_identical_ids_are_independent() {
    let root = json!(["5", null]);
    let topic = json!(["5", "0"]);
    let a = json!(["1", 0, null, "8", 30, "root", [], false]);
    let b = json!(["1", 0, "0", "8", 30, "topic", [], false]);
    scenario(
        "PBND17",
        [
            (
                json!([
                    "drafts",
                    "tx",
                    ["merge", [topic, "replace", b]],
                    ["merge", [root, "replace", a]]
                ]),
                json!([[[topic, null]], [[root, null]]]),
            ),
            (
                json!(["drafts", "snapshot", ["active"]]),
                json!([[root, topic]]),
            ),
            (
                json!(["drafts", "tx", ["merge", [root, "remove"]], ["get", topic]]),
                json!([[[root, a]], ["1", 1, "8", 30, "topic", [], false]]),
            ),
            (json!(["drafts", "snapshot", ["active"]]), json!([[topic]])),
        ],
    );
}

#[test]
fn stopped_drafts_do_not_survive_a_process_restart() {
    let root = json!(["5", null]);
    scenario(
        "PBND18",
        [
            (
                json!([
                    "drafts",
                    "tx",
                    ["peers", "5", "8"],
                    [
                        "merge",
                        [root, "replace", ["7", 0, null, "8", 60, "done", [], true]]
                    ],
                    ["get", root]
                ]),
                json!([[[root, null]], ["7", 1, "8", 60, "done", [], true]]),
            ),
            restart(),
            (
                json!(["drafts", "tx", ["get", root], ["history", root, [0]]]),
                json!([null, [false, []]]),
            ),
            (
                json!(["drafts", "snapshot", ["typing", root]]),
                json!([null]),
            ),
        ],
    );
}

#[test]
fn draft_extensions_preserve_unicode_duplicate_attributes_and_wide_ids() {
    let topic = json!(["5", "9223372036854775807"]);
    let draft = json!([
        "-9223372036854775808",
        0,
        "9223372036854775807",
        "8",
        42,
        "こんにちは",
        ["00ff"],
        true
    ]);
    scenario(
        "PBND19",
        [(
            json!([
                "drafts",
                "tx",
                ["merge", [topic, "replace", draft]],
                ["merge", [topic, "extend", " 🌎", ["00ff", "01"]]],
                ["get", topic]
            ]),
            json!([
                [[topic, null]],
                [[topic, draft]],
                [
                    "-9223372036854775808",
                    1,
                    "8",
                    42,
                    "こんにちは 🌎",
                    ["00ff", "00ff", "01"],
                    true
                ]
            ]),
        )],
    );
}
