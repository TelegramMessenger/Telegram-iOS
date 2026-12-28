use serde_json::{json, Value};

fn run(actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-engine_data_views", &[json!({"actions": actions})])[0].clone()
}

fn ids() -> Value {
    json!([
        [0, 1],
        [0, 2],
        [0, 3],
        [0, 4],
        [1, 5],
        [2, 6],
        [3, 7],
        [1, 9],
        [0, 8]
    ])
}

#[test]
fn keyed_peer_items_are_returned_as_maps_for_every_kind_of_peer() {
    let result = run(json!([
        [
            "seed",
            [
                ["user", [0, 1], {"requirePremium": true}],
                ["user", [0, 2], {"requirePremium": true}],
                ["user", [0, 3], {"requirePremium": true}],
                ["user", [0, 4], {}],
                ["user", [1, 9], {"requirePremium": true}],
                ["secret", [3, 7], [0, 1]],
                ["cache", [0, 1], "user", {"premiumRequired": true, "theme": "a"}],
                ["cache", [0, 2], "user", {"premiumRequired": false}],
                ["cache", [1, 5], "group", {"theme": "g", "roster": [
                    ["creator", [0, 1], "boss"],
                    ["admin", [0, 2], "a", [0, 1], 4],
                    ["member", [0, 3], null, [0, 2], 3]
                ]}],
                ["cache", [2, 6], "channel", {"theme": "h"}],
                ["cache", [3, 7], "secret", {}],
                ["presence", [0, 1], 500, 400],
                ["notify", [0, 1], 77],
                ["chatList", [0, 1], 0],
                ["chatList", [1, 5], 1],
                ["message", [0, 1], 3, "hi"]
            ]
        ],
        ["maps", ids()],
        ["seed", [["user", [0, 1000], {"premium": true}]]],
        ["maps", [[0, 1], [0, 3]]]
    ]));
    assert_eq!(
        result[0],
        json!({
            "peer": [[0, 1], [0, 2], [0, 3], [0, 4], null, null, [3, 7], [1, 9], null],
            "mainPeer": [[0, 1], [0, 2], [0, 3], [0, 4], null, null, [0, 1], [1, 9], null],
            "renderedPeer": [
                [[0, 1], [[0, 1]]],
                [[0, 2], [[0, 2]]],
                [[0, 3], [[0, 3]]],
                [[0, 4], [[0, 4]]],
                null,
                null,
                [[3, 7], [[0, 1], [3, 7]]],
                [[1, 9], [[1, 9]]],
                null
            ],
            "presence": [[500, 400], null, null, null, null, null, [500, 400], null, null],
            "notifications": [["muted", 77], "unmuted", "unmuted", "unmuted", "unmuted", "unmuted", ["muted", 77], "unmuted", "unmuted"],
            "theme": ["a", null, null, null, "g", "h", null, null, null],
            "premiumRequired": [true, false, true, false, false, false, false, false, false],
            "participants": [
                "unknown",
                "unknown",
                "unknown",
                "unknown",
                ["known", [[[0, 1], "boss", true], [[0, 2], "a", true], [[0, 3], null, true]]],
                "unknown",
                "unknown",
                "unknown",
                "unknown"
            ],
            "chatListIndex": [[0, 1, 3], null, null, null, null, null, null, null, null],
            "chatListGroup": ["root", null, null, null, "archive", null, null, null, null],
            "topMessage": ["hi", null, null, null, null, null, null, null, null]
        })
    );
    assert_eq!(result[1]["premiumRequired"], json!([false, false]));
}

#[test]
fn cached_entries_notices_and_folder_tag_display_are_read_from_their_views() {
    let result = run(json!([
        ["items", 5, 6, 7, 8],
        [
            "seed",
            [
                ["cachedItem", 5, 6, "cached"],
                ["notice", 7, 8, "noticed"],
                ["displayTags", true]
            ]
        ],
        ["items", 5, 6, 7, 8],
        ["items", 4, 6, 7, 9]
    ]));
    assert_eq!(
        result,
        json!([
            [null, null, false],
            ["cached", "noticed", true],
            [null, null, true]
        ])
    );
}

#[test]
fn channel_participants_keep_every_field_through_the_engine_wrapper() {
    let result = run(json!([[
        "channelParticipants",
        [
            ["creator", [0, 1], "boss"],
            ["member", [0, 2], null, {"invitedAt": 4, "promotedBy": [0, 1], "until": 99}],
            ["member", [0, 3], "r", {"invitedAt": 5, "restrictedBy": [0, 1]}]
        ]
    ]]));
    assert_eq!(
        result,
        json!([[
            [[0, 1], ["creator", false, "boss"], true],
            [[0, 2], ["member", 4, [0, 1], null, null, 99], true],
            [[0, 3], ["member", 5, null, [0, 1], "r", null], true]
        ]])
    );
}

#[test]
fn default_user_limits_and_the_limits_conversion_keep_every_value() {
    let result = run(json!([["limits"]]));
    assert_eq!(
        result,
        json!([[
            [1, 2, 3, 4, 5, true, 6, 7],
            true,
            [
                5, 5, 100, 500, 10, 200, 5, 10, 100, 1024, 4000, 70, 10, 1, 3, 2, 200, 3, 7, 30, 1,
                3, 10, 10, 2678400, 10, 100, 20, 5, 4096
            ]
        ]])
    );
}

#[test]
fn a_peer_has_been_read_once_any_namespace_has_a_read_position() {
    let result = run(json!([[
        "readStates",
        [
            [[]],
            [["unread"]],
            [["read"]],
            [["index"]],
            [["unread", "index"]],
            [["unread", "read"]]
        ]
    ]]));
    assert_eq!(
        result,
        json!([[
            [false, 0],
            [false, 3],
            [true, 3],
            [true, 2],
            [true, 5],
            [true, 6]
        ]])
    );
}
