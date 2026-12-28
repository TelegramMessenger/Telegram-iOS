use serde_json::{json, Value};

type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn observe(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z8_account_runtime", &[input])
        .pop()
        .unwrap()
}

#[test]
fn a_locked_database_gives_no_notification_payload_and_no_key() {
    assert_eq!(
        observe(json!({"kind": "lockedPayload"})),
        json!({"whileLocked": null, "afterUnlock": [8, 256]})
    );
}

#[test]
fn a_resource_fetch_after_the_standalone_database_is_released_stays_silent() {
    assert_eq!(
        observe(json!({"kind": "standaloneReleased"})),
        json!({"opened": true, "afterRelease": []})
    );
}

#[test]
fn an_account_released_before_its_cache_settings_arrive_is_left_alone() {
    assert_eq!(
        observe(json!({"kind": "releasedBeforeSettings"})),
        json!({"released": true})
    );
}

#[test]
fn a_soft_auth_reset_posts_the_critical_log_once_per_account_except_on_the_mac() {
    let event = |time: f64, value: &str| {
        [
            words(&[0x1d1b_1245]),
            time.to_le_bytes().to_vec(),
            text(""),
            words(&[0, 0, 0xb71e767a]),
            text(value),
        ]
        .concat()
    };
    let request = [
        words(&[0x6f02f748, 0x1cb5c415, 2]),
        event(2.5, "second"),
        event(1.5, "first"),
    ]
    .concat();
    let requests: Vec<Bytes> = if super::reference_platform() == "macos" {
        Vec::new()
    } else {
        vec![request]
    };
    assert_eq!(
        observe(json!({
            "kind": "softAuthReset",
            "records": [[1.5, "first"], [2.5, "second"]],
            "reply": words(&[0x997275b5]),
            "expected": requests.len()
        })),
        json!({"requests": requests, "refused": requests, "withoutLog": 0})
    );
}

#[test]
fn a_promoted_channel_in_the_chat_list_is_polled() {
    let empty = words(&[0x5d75a138, 7200, 0]);
    let actual = observe(json!({"kind": "promoPolling", "difference": empty}));
    let request = [words(&[
        0x03173d78, 0, 0xf35aec28, 555, 0, 77, 0, 0x94d42ee7, 1, 2,
    ])]
    .concat();
    assert_eq!(actual, json!({ "polled": request }));
}
