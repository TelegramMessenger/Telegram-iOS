use serde_json::{json, Value};

const GET_MENTIONS: &str = "messages.getUnreadMentions";
const GET_MESSAGES: &str = "messages.getMessages";
const VECTOR: u32 = 0x1cb5c415;

type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|p| p.to_le_bytes()).collect()
}

fn vector(rows: &[Bytes]) -> Bytes {
    [words(&[VECTOR, rows.len() as u32]), rows.concat()].concat()
}

fn empty_messages() -> Bytes {
    [
        words(&[0x1d73e7ea]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn run(actions: Vec<Value>, replies: Value, methods: &[&str]) -> Value {
    super::require_linked_backend();
    let input = json!({"actions": actions, "replies": replies, "methods": methods});
    crate::common::batch("linked-z4_live_counters", &[input]).remove(0)
}

#[test]
fn counter_fill_retries_after_race_and_skips_missing_or_pending_messages() {
    let out = run(
        vec![
            json!({"op": "fillCounterRaced", "peer": 41}),
            json!({"op": "fillCounterPageEdge", "peer": 42}),
        ],
        json!({
            (GET_MENTIONS): [
                {"gate": "m1", "data": empty_messages()},
                empty_messages()
            ]
        }),
        &[GET_MENTIONS],
    );
    assert_eq!(out["trace"], json!([0, [[], "none"]]));
    assert_eq!(out["rpc"][GET_MENTIONS].as_array().unwrap().len(), 2);
}

#[test]
fn live_location_revalidation_and_refresh_edge_cases() {
    let out = run(
        vec![json!({"op": "liveLocationChecks"})],
        json!({
            (GET_MESSAGES): [
                [500, "INTERNAL"],
                "CHANNEL_PRIVATE",
                {"gate": "live1", "data": empty_messages()}
            ]
        }),
        &[GET_MESSAGES],
    );
    assert_eq!(out["trace"], json!([[0, true, true]]));
    assert_eq!(out["rpc"][GET_MESSAGES].as_array().unwrap().len(), 3);
}

#[test]
fn interactive_read_actions_and_core_thread_hole_tracker() {
    let out = run(
        vec![
            json!({"op": "interactiveReadActions"}),
            json!({"op": "coreThreadHoleTracker"}),
        ],
        json!({}),
        &[],
    );
    assert_eq!(out["trace"], json!([0, true]));
}
