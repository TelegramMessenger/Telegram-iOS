use serde_json::json;

fn word(value: u32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn string(value: &str) -> Vec<u8> {
    let mut result = vec![value.len() as u8];
    result.extend_from_slice(value.as_bytes());
    while result.len() % 4 != 0 {
        result.push(0);
    }
    result
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    let mut result = [word(0x1cb5c415), word(items.len() as u32)].concat();
    for item in items {
        result.extend_from_slice(item);
    }
    result
}

fn diff_empty(date: u32, seq: u32) -> Vec<u8> {
    [word(0x5d75a138), word(date), word(seq)].concat()
}

fn diff_too_long(pts: u32) -> Vec<u8> {
    [word(0x4afe8f6d), word(pts)].concat()
}

fn diff_slice(updates: &[Vec<u8>], pts: u32, qts: u32, date: u32, seq: u32) -> Vec<u8> {
    [
        word(0x07c52f53),
        word(0),
        vector(&[]),
        vector(&[]),
        vector(updates),
        vector(&[]),
        vector(&[]),
        word(0xa56c2a3e),
        word(pts),
        word(qts),
        word(date),
        word(seq),
        word(0),
    ]
    .concat()
}

fn service_notification(text: &str) -> Vec<u8> {
    [
        word(0xebe46819),
        word(1),
        string("NOTICE"),
        string(text),
        word(0x3ded6320),
        vector(&[]),
    ]
    .concat()
}

fn empty_dialogs() -> Vec<u8> {
    [
        word(0x2dfdd993),
        word(0),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn empty_pinned() -> Vec<u8> {
    [
        word(0xa749f3e5),
        word(0),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        word(0xa56c2a3e),
        word(1),
        word(1),
        word(1),
        word(1),
        word(0),
    ]
    .concat()
}

fn empty_channel_diff(pts: u32) -> Vec<u8> {
    [word(0x3e11affb), word(1), word(pts)].concat()
}

#[test]
fn account_state_code_types_and_update_services_map_all_variants() {
    super::require_linked_backend();
    let inputs = vec![
        json!({ "kind": "accountStateCodeTypes" }),
        json!({ "kind": "updateMessageService" }),
        json!({ "kind": "updateGroupQts" }),
    ];
    let expected = vec![
        json!({
            "sent": [
                ["flashCall", "*123"],
                ["missedCall", "+971", 5],
                ["email", "a***@b.c", 6, 3600, 9000, true, false],
                ["emailSetupRequired", true],
                ["fragment", "https://fragment.com/x", 7]
            ],
            "next": ["flashCall", "missedCall", "fragment"]
        }),
        json!({
            "svc1": [
                ["reset"],
                ["reset"],
                ["shortMsg", 55, 1000],
                ["other"],
                ["updatePts", 11, 1]
            ],
            "svc2": []
        }),
        json!({
            "groups": [[1, 1, 1], [0, 1, 1]],
            "qtsExtracted": [[42, 1, 1, 1]],
            "zeroFolderPts": true
        }),
    ];
    assert_eq!(
        crate::common::batch("linked-z3a_state_mgr", &inputs),
        expected
    );
}

#[test]
fn fetch_difference_handles_consecutive_too_long_auth_key_duplicated_and_slice_race() {
    super::require_linked_backend();
    let inputs = vec![
        json!({
            "kind": "fetchDifferencePaths",
            "diffReplies": [
                diff_too_long(50),
                diff_too_long(100),
                diff_empty(10, 1)
            ],
            "pinnedReplies": [empty_pinned(), empty_pinned()],
            "dialogReplies": [empty_dialogs(), empty_dialogs()]
        }),
        json!({
            "kind": "fetchDifferencePaths",
            "diffReplies": [
                { "code": 406, "error": "AUTH_KEY_DUPLICATED" }
            ]
        }),
        json!({
            "kind": "fetchDifferenceSliceStateChanged",
            "slice": diff_slice(&[service_notification("hi-slice")], 5, 1, 2, 1),
            "second": diff_empty(3, 1),
            "empty": diff_empty(6, 1)
        }),
    ];
    let expected = vec![
        json!({
            "sigDone": true,
            "diffCount": 3,
            "dialogsCount": 2,
            "finalPts": 100,
            "alerts": []
        }),
        json!({
            "sigDone": true,
            "diffCount": 1,
            "dialogsCount": 0,
            "finalPts": 1,
            "alerts": []
        }),
        json!({
            "sigDone": true,
            "diffCount": 3,
            "alerts": ["hi-slice"]
        }),
    ];
    assert_eq!(
        crate::common::batch("linked-z3a_state_mgr", &inputs),
        expected
    );
}

#[test]
fn state_manager_handles_inline_reset_without_state_refresh_trigger_and_concurrent_extension_polls()
{
    super::require_linked_backend();
    let inputs = vec![json!({
        "kind": "stateManagerExtras",
        "emptyDiff": diff_empty(2, 1),
        "emptyChanDiff": empty_channel_diff(5)
    })];
    let expected = vec![json!({
        "inlineOk": false,
        "diffReq": 1,
        "chanDiffReq": 1,
        "chanDone": true
    })];
    assert_eq!(
        crate::common::batch("linked-z3a_state_mgr", &inputs),
        expected
    );
}

#[test]
fn connecting_a_star_ref_bot_publishes_one_event_on_the_impl_and_public_signals() {
    super::require_linked_backend();
    let long = |value: i64| value.to_le_bytes().to_vec();
    let connection = [
        word(0x19a13f71),
        word(0),
        string("ref"),
        word(12345),
        long(11),
        word(185),
        long(4_294_967_300),
        long(9_007_199_254_740_993),
    ]
    .concat();
    let reply = [
        word(0x98d5ea1d),
        word(1),
        vector(&[connection]),
        vector(&[]),
    ]
    .concat();
    let request = [
        word(0x7ed5348a),
        word(0xdde8a54c),
        long(12),
        long(1012),
        word(0xf21158c6),
        long(11),
        long(1011),
    ]
    .concat();
    let event = json!([
        "add",
        12,
        11,
        "ref",
        12345,
        185,
        null,
        4_294_967_300_i64,
        9_007_199_254_740_993_i64
    ]);
    let actual = crate::common::batch(
        "linked-z3a_state_mgr",
        &[json!({ "kind": "starRefEvents", "reply": reply })],
    );
    assert_eq!(
        actual,
        vec![json!({
            "connected": "ref",
            "impl": [event],
            "public": [event],
            "requests": [request]
        })]
    );
}
