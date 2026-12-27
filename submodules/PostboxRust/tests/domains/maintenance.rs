use super::*;

fn request(rows: &mut Vec<Value>, id: &str, operation: Value, reads: Value) {
    let mut op = vec![json!("maintenance")];
    op.extend(operation.as_array().unwrap().iter().cloned());
    push(rows, id, json!(op), reads, json!([]));
}

fn restart(rows: &mut Vec<Value>, id: &str) {
    push(rows, id, json!(["restart"]), json!([]), json!([]));
}

#[test]
fn overlapping_preference_subscribers_keep_commit_order_and_cancel_independently() {
    let mut rows = vec![];
    let id = "D04-preference-subscribers";
    for (operation, reads) in [
        (json!(["external", "open", "client"]), json!([])),
        (
            json!([
                "external",
                "watch",
                "single",
                "client",
                ["preferences", ["01"]]
            ]),
            json!([]),
        ),
        (
            json!([
                "external",
                "watch",
                "pair",
                "client",
                ["preferences", ["01", "02"]]
            ]),
            json!([]),
        ),
        (
            json!([
                "external",
                "tx",
                "client",
                ["put", "01", "aa"],
                ["put", "02", "bb"]
            ]),
            json!([]),
        ),
        (
            json!([
                "external",
                "tx",
                "client",
                ["put", "01", "aa"],
                ["put", "02", "bb"]
            ]),
            json!([]),
        ),
        (
            json!(["external", "tx", "client", ["put", "02", "cc"]]),
            json!([]),
        ),
        (
            json!(["external", "tx", "client", ["put", "01", "dd"]]),
            json!([]),
        ),
        (
            json!(["external", "drain", "single", "pair"]),
            json!([
                [{}, {"01":"aa"}, {"01":"dd"}],
                [{}, {"01":"aa", "02":"bb"}, {"01":"aa", "02":"cc"}, {"01":"dd", "02":"cc"}]
            ]),
        ),
        (json!(["external", "unwatch", "single"]), json!([])),
        (
            json!([
                "external",
                "tx",
                "client",
                ["put", "01", "ee"],
                ["put", "02", null]
            ]),
            json!([]),
        ),
        (
            json!(["external", "drain", "single", "pair"]),
            json!([[], [{"01":"ee"}]]),
        ),
    ] {
        push(&mut rows, id, operation, reads, json!([]));
    }
    restart(&mut rows, id);
    for (operation, reads) in [
        (json!(["external", "open", "client"]), json!([])),
        (
            json!([
                "external",
                "watch",
                "pair",
                "client",
                ["preferences", ["01", "02"]]
            ]),
            json!([]),
        ),
        (
            json!(["external", "tx", "client", ["put", "02", "ff"]]),
            json!([]),
        ),
        (
            json!(["external", "drain", "pair"]),
            json!([[{"01":"ee"}, {"01":"ee", "02":"ff"}]]),
        ),
    ] {
        push(&mut rows, id, operation, reads, json!([]));
    }
    check(rows);
}

#[test]
fn view_keys_distinguish_parameters_and_same_key_replaces_dictionary_value() {
    let parameterized = [
        "itemInfos",
        "itemIds",
        "itemInfo",
        "chatState",
        "ordered",
        "preferences",
        "prefix",
        "global",
        "peer",
        "pendingAction",
        "invalidated",
        "actionSummary",
        "tagSummary",
        "counter",
        "customSummary",
        "cachedPeer",
        "cachedMessages",
        "unread",
        "combined",
        "settings",
        "interest",
        "local",
        "messages",
        "cachedItem",
        "presences",
        "inclusion",
        "basic",
        "allChatHoles",
        "tagInfo",
        "topChat",
        "contacts",
        "deleted",
        "notice",
        "messageGroup",
        "isContact",
        "associated",
        "chatIndex",
        "threadIndex",
        "threadInfo",
        "threadHoles",
        "storySubscriptions",
        "storiesState",
        "storyItems",
        "storyStats",
        "story",
        "savedIndex",
        "savedStats",
        "interface",
        "history",
        "draft",
    ];
    let singletons = [
        "pendingSettings",
        "additional",
        "syncGroup",
        "behavior",
        "timeout",
        "storyExpiry",
        "allDrafts",
    ];
    let mut op = vec![json!("keys")];
    let mut reads = vec![];
    let same = json!([true, true, 1, "second"]);
    let different = json!([false, false, 2, "first"]);
    for family in parameterized {
        op.push(json!([[family, 1], [family, 1]]));
        reads.push(same.clone());
        op.push(json!([[family, 1], [family, 2]]));
        reads.push(different.clone());
    }
    for family in singletons {
        op.push(json!([[family, 1], [family, 2]]));
        reads.push(same.clone());
    }
    for (lhs, rhs) in [
        ("cachedPeer", "cachedMessages"),
        ("isContact", "basic"),
        ("savedIndex", "savedStats"),
        ("allDrafts", "draft"),
        ("pendingSettings", "settings"),
        ("messages", "messageGroup"),
        ("chatState", "interface"),
        ("threadInfo", "threadHoles"),
    ] {
        op.push(json!([[lhs, 1], [rhs, 1]]));
        reads.push(different.clone());
    }
    let mut rows = vec![];
    request(&mut rows, "MAINT01", json!(op), json!(reads));
    check(rows);
}

#[test]
fn cache_trim_observes_interval_and_per_table_limit() {
    let mut rows = vec![];
    request(
        &mut rows,
        "MAINT02",
        json!([
            "trim",
            [[2, 2], [3, 2], [0, 1]],
            5,
            [
                [0, null],
                [4, [3, 2, 0]],
                [5, null],
                [5.5, [0, 9, 2]],
                [10, null],
                [15, null]
            ]
        ]),
        json!([
            [[1], [[2, 1, 0], [0, 1, 1], [0, 1, 0]]],
            [[], [[3, 1, 0], [2, 1, 1], [0, 1, 0]]],
            [[0], [[0, 2, 1], [2, 2, 1], [0, 2, 0]]],
            [[], [[0, 2, 1], [9, 2, 1], [2, 2, 0]]],
            [[1, 2], [[0, 3, 1], [0, 3, 2], [0, 3, 1]]],
            [[], [[0, 4, 1], [0, 4, 2], [0, 4, 1]]]
        ]),
    );
    check(rows);
}

#[test]
fn clear_release_and_vacuum_keep_committed_rows() {
    let mut rows = vec![];
    let id = "MAINT03";
    request(
        &mut rows,
        id,
        json!([
            "tx",
            ["peerCacheCount"],
            ["peer", 1, "One"],
            ["peer", 2, "Two"],
            ["preferences", "01", "aabb"],
            ["peerCacheCount"]
        ]),
        json!([0, 2]),
    );
    request(&mut rows, id, json!(["clear"]), json!([]));
    request(
        &mut rows,
        id,
        json!([
            "tx",
            ["peerCacheCount"],
            ["readPeer", 9],
            ["readPeer", 2],
            ["peerCacheCount"],
            ["readPreferences", "01"]
        ]),
        json!([0, null, "Two", 1, "aabb"]),
    );
    request(&mut rows, id, json!(["release"]), json!([]));
    request(&mut rows, id, json!(["vacuum"]), json!([]));
    request(&mut rows, id, json!(["loaded", 1]), json!(["One"]));
    restart(&mut rows, id);
    request(
        &mut rows,
        id,
        json!([
            "tx",
            ["peerCacheCount"],
            ["readPeer", 1],
            ["readPeer", 2],
            ["readPreferences", "01"]
        ]),
        json!([0, "One", "Two", "aabb"]),
    );
    check(rows);
}

#[test]
fn recent_peer_state_and_search_reload_and_filter() {
    let mut rows = vec![];
    let id = "MAINT04";
    request(&mut rows, id, json!(["state"]), json!([null]));
    request(&mut rows, id, json!(["recent"]), json!([[]]));
    request(
        &mut rows,
        id,
        json!([
            "tx",
            ["state"],
            ["setState", "phase one"],
            ["state"],
            ["setState", "phase two"],
            ["peer", 1, "Mira Birch"],
            ["peer", 2, "Milo Cedar"],
            ["peer", 3, "Mia Elm"],
            ["contacts", 1, 2],
            ["setRecent", 3, 99, 2, 1],
            ["recent"],
            ["includeDefault", 1],
            ["reindexUnread"]
        ]),
        json!([null, "phase one", [3, 99, 2, 1], true]),
    );
    request(&mut rows, id, json!(["state"]), json!(["phase two"]));
    request(&mut rows, id, json!(["recent"]), json!([[3, 2, 1]]));
    request(
        &mut rows,
        id,
        json!(["search", "MI", null]),
        json!([[2, 1]]),
    );
    request(&mut rows, id, json!(["search", "MI", [1, 3]]), json!([[1]]));
    request(&mut rows, id, json!(["search", "Mi", []]), json!([[]]));
    restart(&mut rows, id);
    request(&mut rows, id, json!(["state"]), json!(["phase two"]));
    request(&mut rows, id, json!(["recent"]), json!([[3, 2, 1]]));
    request(&mut rows, id, json!(["search", "bir", null]), json!([[1]]));
    request(
        &mut rows,
        id,
        json!(["tx", ["setRecent", 1, 3], ["recent"]]),
        json!([[1, 3]]),
    );
    request(&mut rows, id, json!(["recent"]), json!([[1, 3]]));
    check(rows);
}

#[test]
fn contact_import_records_enumerate_and_version_changes_are_process_local() {
    let mut rows = vec![];
    let id = "MAINT05";
    request(
        &mut rows,
        id,
        json!([
            "tx",
            ["importVersion"],
            ["import", "ff"],
            ["setImport", "ff", "west"],
            ["setImport", "00", "east"],
            ["setImport", "0100", "north"],
            ["importVersion"],
            ["importIds"],
            ["import", "0100"],
            ["imports", 1],
            ["imports", 9],
            ["setImport", "ff", null],
            ["importIds"],
            ["importVersion"]
        ]),
        json!([
            0,
            null,
            3,
            ["00", "0100", "ff"],
            "north",
            [["00", "east"]],
            [["00", "east"], ["0100", "north"], ["ff", "west"]],
            ["00", "0100"],
            4
        ]),
    );
    restart(&mut rows, id);
    request(
        &mut rows,
        id,
        json!([
            "tx",
            ["importVersion"],
            ["import", "ff"],
            ["imports", 9],
            ["clearImports"],
            ["importVersion"],
            ["importIds"],
            ["import", "00"]
        ]),
        json!([0, null, [["00", "east"], ["0100", "north"]], 2, [], null]),
    );
    restart(&mut rows, id);
    request(
        &mut rows,
        id,
        json!(["tx", ["importVersion"], ["imports", 9]]),
        json!([0, []]),
    );
    check(rows);
}

#[test]
fn transaction_pause_and_debug_snapshot_lifecycles() {
    let mut rows = vec![];
    let id = "MAINT06";
    request(
        &mut rows,
        id,
        json!(["pause"]),
        json!([["bypass"], ["bypass", "queued"]]),
    );
    request(&mut rows, id, json!(["master"]), json!([true]));
    request(&mut rows, id, json!(["master"]), json!([true]));
    request(
        &mut rows,
        id,
        json!([
            "snapshot",
            ["restore"],
            ["get"],
            ["put", "0080"],
            ["save"],
            ["put", "aa"],
            ["get"],
            ["restore"],
            ["get"],
            ["put", "beef"],
            ["save"],
            ["put", "00"],
            ["restore"],
            ["get"]
        ]),
        json!([null, "aa", "0080", "beef"]),
    );
    restart(&mut rows, id);
    request(&mut rows, id, json!(["master"]), json!([true]));
    request(
        &mut rows,
        id,
        json!(["pause"]),
        json!([["bypass"], ["bypass", "queued"]]),
    );
    check(rows);
}

#[test]
fn message_hooks_scope_observations_and_signal_reads_preserve_request_order() {
    let mut rows = vec![];
    let id = "MAINT07";
    request(
        &mut rows,
        id,
        json!([
            "hooks",
            10,
            [
                ["store", [[20, 1, 50, "other chat"]]],
                ["update", 10, 33, 80, "missing"]
            ],
            [["store", [[10, 1, 50, "first"], [10, 2, 60, "second"]]]],
            [["update", 10, 1, 55, "edited"]],
            [["unwatchStore"], ["store", [[10, 3, 70, "third"]]]],
            [["unwatchUpdate"], ["update", 10, 3, 75, "unwatched"]]
        ]),
        json!([
            [],
            [
                ["store", [[1, "first", "first"], [2, "second", "second"]]],
                [
                    "storeOrUpdate",
                    [[1, "first", "first"], [2, "second", "second"]]
                ]
            ],
            [["storeOrUpdate", [[1, "edited", "edited"]]]],
            [["storeOrUpdate", [[3, "third", "third"]]]],
            []
        ]),
    );
    request(&mut rows, id, json!(["message", 33]), json!([null, null]));
    request(
        &mut rows,
        id,
        json!(["message", 3]),
        json!(["unwatched", 75]),
    );
    request(
        &mut rows,
        id,
        json!(["messages", 3, 99, 1, 3, 2]),
        json!([[
            [3, "unwatched", 75],
            [1, "edited", 55],
            [3, "unwatched", 75],
            [2, "second", 60]
        ]]),
    );
    restart(&mut rows, id);
    request(&mut rows, id, json!(["message", 1]), json!(["edited", 55]));
    check(rows);
}
