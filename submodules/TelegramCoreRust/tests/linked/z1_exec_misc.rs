use serde_json::{json, Value};

fn w(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z1_exec_misc", &[input])
        .pop()
        .unwrap()
}

#[test]
fn recorder_records_and_replays_with_qts_group() {
    let observed = run(json!({ "kind": "recorderWithQts" }));
    assert_eq!(observed["handles"], json!(3));
    assert_eq!(observed["replayed"], json!(true));
    assert_eq!(observed["json"]["recorded"], json!(1));
    assert_eq!(
        observed["json"]["entries"],
        json!([{
            "effects": [],
            "input": {
                "pushed": {
                    "groups": [{
                        "withQts": {
                            "peers": { "handle": 1 },
                            "updates": [{
                                "content": { "handle": 0 },
                                "kind": "other",
                                "span": { "count": 1, "last": 7 }
                            }]
                        }
                    }],
                    "source": { "handle": 2 }
                }
            }
        }])
    );
}

#[test]
fn refresh_environment_default_callbacks_accept_app_update_and_contact_birthdays() {
    let observed = run(json!({
        "kind": "refreshDefaults",
        "entries": ["appUpdate", "contactBirthdays"],
        "replies": {
            "help.getAppUpdate": [{ "ok": w(&[0xc45a6536]) }],
            "contacts.getBirthdays": [{ "ok": w(&[0x114ff30d, 0x1cb5c415, 0, 0x1cb5c415, 0]) }]
        }
    }));
    assert_eq!(
        observed,
        json!({
            "outcomes": ["answered:nil", "answered:nil"],
            "appUpdate": [w(&[0x522d5a7d, 0])],
            "birthdays": [w(&[0xdaeda864])]
        })
    );
}

#[test]
fn outbox_attempt_delivers_pending_transient_once_and_formats_slot_and_record_descriptions() {
    let observed = run(json!({ "kind": "outboxHelpers" }));
    assert_eq!(
        observed,
        json!({
            "transient": ["500:INTERNAL_1"],
            "slotNoThread": "drafts 0:Id(rawValue: 42)",
            "slotWithThread": "drafts 0:Id(rawValue: 42) thread 99",
            "storedDefaultPull": false,
            "record": "drafts 0:Id(rawValue: 42) thread 99 [1, 2]"
        })
    );
}

#[test]
fn outbox_send_handles_missing_runner_thread_filtering_and_transient_completion_races() {
    let observed = run(json!({
        "kind": "outboxExec",
        "peer": [0, 77]
    }));
    assert_eq!(
        observed,
        json!({
            "indices": [1, 2],
            "pickedForThread10": [1]
        })
    );
}

#[test]
fn read_state_executors_handle_non_cloud_local_index_based_keeping_local_mark_and_released_host() {
    let observed = run(json!({
        "kind": "readStateExec",
        "localOnlyPeer": [0, 601],
        "indexBasedPeer": [0, 602],
        "keepLocalPeer": [0, 603]
    }));
    assert_eq!(
        observed,
        json!({
            "helpers": {
                "localOnlyIsNil": true,
                "storedNilOpIsNil": true
            },
            "final": {
                "indexBasedAfterValidate": [15, 3, 15, 0, 0],
                "keepLocalAfterValidate": [20, 8, 25, 0, 0],
                "keepLocalOp": "push",
                "readHistorySent": 0
            }
        })
    );
}

#[test]
fn teardown_between_outbox_completion_and_queue_delivery_drops_deferred_notifications() {
    for release in [true, false] {
        let mut trace = vec![json!(["reactions", 0]), json!([1])];
        if !release {
            trace.push(json!(["notifications", 0]));
        }
        assert_eq!(
            run(json!({"kind": "outboxExec", "releaseBeforeDelivery": release})),
            json!({
                "answered": true,
                "ownerAlive": !release,
                "hostAlive": !release,
                "trace": trace
            })
        );
    }
}
