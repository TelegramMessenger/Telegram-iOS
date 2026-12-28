use serde_json::{json, Value};

const PEER_USER: u32 = 0x59511722;

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x1cb5c415, records.len() as u32]), records.concat()].concat()
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-r7_viewing", &[input])
        .pop()
        .unwrap()
}

fn sent_group() -> Vec<u8> {
    let service = [
        words(&[0x7a800e0a, 0x102, 77, PEER_USER]),
        long(1000),
        words(&[PEER_USER]),
        long(401),
        words(&[7300, 0x94bd38ed]),
    ]
    .concat();
    let assigned = [words(&[0x4e90bfd6, 77]), long(4242)].concat();
    let added = [words(&[0x1f2b0afd]), service, words(&[1, 1])].concat();
    [
        words(&[0x74ae4240]),
        vector(&[assigned, added]),
        vector(&[]),
        vector(&[]),
        words(&[7300, 0]),
    ]
    .concat()
}

fn sent_single() -> Vec<u8> {
    words(&[0x9015e101, 0, 77, 1, 1, 7300])
}

fn pending(method: &str, forward: bool, reply: Vec<u8>, release: bool) -> Value {
    run(json!({
        "kind": "pending",
        "method": method,
        "forward": forward,
        "reply": reply,
        "release": release
    }))
}

#[test]
fn a_boxed_value_outside_the_api_is_described_by_reflection_with_or_without_redaction() {
    let module = if super::reference_platform() == "ios" {
        "submodules_TelegramCoreRust_TelegramCoreRustTestsLib"
    } else {
        "TelegramCoreRustTests"
    };
    let shape = |suffix: &str| format!("{module}.R7ProbeShape{suffix}");
    for redact in [true, false] {
        assert_eq!(
            run(json!({"kind": "describe", "redact": redact})),
            json!({
                "enums": [
                    shape(""),
                    shape(".labeled(first: 1, second: two)"),
                    shape(".pair(.0: 3, .1: 4)"),
                    shape(".scalar(7)"),
                    shape(".wrapped")
                ],
                "classes": [".probe(userId: 5, chatId: 6)", ".bare"]
            })
        );
    }
}

#[test]
fn a_reply_info_update_queued_behind_a_released_view_tracker_is_dropped() {
    assert_eq!(
        run(json!({"kind": "reply_info"})),
        json!({
            "blocked": true,
            "releasedWhileQueued": true,
            "delivered": true,
            "lateIsNil": [true]
        })
    );
}

#[test]
fn a_text_answered_after_its_pending_manager_is_released_stays_unsent() {
    let kept = pending("messages.sendMessage", false, sent_single(), false);
    assert_eq!(
        kept,
        json!({
            "requested": true,
            "deallocated": false,
            "requests": 1,
            "row": [1, 1, 7300, 77]
        })
    );
    let dropped = pending("messages.sendMessage", false, sent_single(), true);
    assert_eq!(
        dropped,
        json!({
            "requested": true,
            "deallocated": true,
            "requests": 1,
            "row": [1, 1, 7001, null]
        })
    );
}

#[test]
fn a_forward_answered_after_its_pending_manager_is_released_stays_unsent() {
    let kept = pending("messages.forwardMessages", true, sent_group(), false);
    assert_eq!(
        kept,
        json!({
            "requested": true,
            "deallocated": false,
            "requests": 1,
            "row": [1, 1, 7300, 77]
        })
    );
    let dropped = pending("messages.forwardMessages", true, sent_group(), true);
    assert_eq!(
        dropped,
        json!({
            "requested": true,
            "deallocated": true,
            "requests": 1,
            "row": [1, 1, 7001, null]
        })
    );
}
