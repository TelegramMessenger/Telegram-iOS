use serde_json::{json, Value};

fn check(steps: Value, expected: Value) {
    super::require_linked_backend();
    let actual = crate::common::batch("linked-managed_expiry", &[json!({ "steps": steps })]);
    if actual != vec![expected.clone()] {
        eprintln!("DIFF {}\t{}", actual[0], expected);
    }
    assert_eq!(actual, vec![expected]);
}

fn message(peer: Value, id: u32, media: Value, timers: &[Value]) -> Value {
    json!({"peer": peer, "id": id, "media": media, "timers": timers})
}

fn timer(kind: &str, fires_in: i64) -> Value {
    json!({"kind": kind, "timeout": 10, "in": fires_in})
}

fn kept(media: &[&str], timers: &[&str]) -> Value {
    json!({"media": media, "timers": timers, "forward": null, "text": "text"})
}

#[test]
fn a_cleared_message_keeps_its_text_and_forward_header_but_loses_its_media() {
    let user = json!(["user", 5]);
    let clear = [timer("clear", -5)];
    let mut forwarded = message(user.clone(), 1, json!("image"), &clear);
    forwarded["forward"] = json!(true);
    let mut expired = kept(&["expired image"], &[]);
    expired["forward"] = json!([5, 50]);
    check(
        json!([
            {"peers": [user]},
            {"messages": [
                forwarded,
                message(user.clone(), 2, json!("round"), &clear),
                message(user.clone(), 3, json!("voice"), &clear),
                message(user.clone(), 4, json!("file"), &clear),
                message(user.clone(), 5, json!(null), &clear)
            ]},
            {"sleep": 1.5, "observe": true}
        ]),
        json!([{
            "messages": [
                expired,
                kept(&["expired video message"], &[]),
                kept(&["expired voice message"], &[]),
                kept(&["expired file"], &[]),
                kept(&[], &[])
            ],
            "statuses": [null]
        }]),
    );
}

#[test]
fn a_secret_chat_message_is_deleted_instead_of_cleared() {
    let secret = json!(["secret", 9]);
    check(
        json!([
            {"peers": [secret]},
            {"messages": [message(secret.clone(), 1, json!("image"), &[timer("clear", -5)])]},
            {"sleep": 1.0, "observe": true}
        ]),
        json!([{"messages": [null], "statuses": [null]}]),
    );
}

#[test]
fn a_removal_timer_deletes_the_message_when_it_runs_out_and_an_earlier_one_goes_first() {
    let user = json!(["user", 5]);
    check(
        json!([
            {"peers": [user]},
            {"messages": [message(user.clone(), 1, json!(null), &[timer("remove", 3600)])]},
            {"sleep": 0.5},
            {"messages": [message(user.clone(), 2, json!("image"), &[timer("remove", 4)])]},
            {"sleep": 1.0, "observe": true},
            {"sleep": 5.0, "observe": true},
            {"messages": [message(user.clone(), 3, json!(null), &[timer("remove", -1)])]},
            {"sleep": 1.0, "observe": true}
        ]),
        json!([
            {
                "messages": [kept(&[], &["remove"]), kept(&["image"], &["remove"])],
                "statuses": [null]
            },
            {"messages": [kept(&[], &["remove"]), null], "statuses": [null]},
            {"messages": [kept(&[], &["remove"]), null, null], "statuses": [null]}
        ]),
    );
}

#[test]
fn expired_stories_and_those_expiring_within_three_seconds_are_dropped_together() {
    check(
        json!([
            {"stories": [[1, -10], [2, 1], [3, 3600]]},
            {"sleep": 0.7, "observe": true}
        ]),
        json!([{"stories": [3]}]),
    );
}

#[test]
fn a_story_is_dropped_when_it_expires() {
    check(
        json!([
            {"stories": [[1, 4], [2, 3600]]},
            {"sleep": 0.5, "observe": true},
            {"sleep": 8.0, "observe": true}
        ]),
        json!([{"stories": [1, 2]}, {"stories": [2]}]),
    );
}

#[test]
fn an_emoji_status_timeout_is_noticed_only_at_the_next_timeout_change() {
    check(
        json!([
            {"peers": [["user", 5, -5]]},
            {"sleep": 1.0, "observe": true},
            {"peers": [["user", 6, -5]]},
            {"sleep": 1.0, "observe": true}
        ]),
        json!([{"statuses": [505]}, {"statuses": [null, 506]}]),
    );
}

#[test]
fn a_channel_timeout_is_dropped_without_touching_its_status() {
    check(
        json!([
            {"peers": [["channel", 7, -50]]},
            {"sleep": 0.5},
            {"peers": [["user", 5, -5]]},
            {"sleep": 1.0, "observe": true},
            {"peers": [["user", 6, 3600]]},
            {"sleep": 1.0, "observe": true}
        ]),
        json!([{"statuses": [507, 505]}, {"statuses": [507, null, 506]}]),
    );
}

#[test]
fn an_earlier_emoji_status_timeout_replaces_the_one_being_waited_for() {
    check(
        json!([
            {"peers": [["user", 5, 3600]]},
            {"sleep": 0.3},
            {"peers": [["user", 6, 4]]},
            {"sleep": 0.3},
            {"peers": [["user", 7, 3000]]},
            {"sleep": 0.3, "observe": true},
            {"sleep": 6.0, "observe": true}
        ]),
        json!([{"statuses": [505, 506, 507]}, {"statuses": [505, null, 507]}]),
    );
}

#[test]
fn a_pending_wallet_transfer_disappears_once_its_ninety_seconds_are_over() {
    check(
        json!([
            {"peers": [["user", 5]]},
            {"wallet": [-100, -86, 0]},
            {"sleep": 1.0, "observe": true},
            {"sleep": 5.0, "observe": true}
        ]),
        json!([
            {"messages": [null, "pending transfer", "pending transfer"], "statuses": [null]},
            {"messages": [null, null, "pending transfer"], "statuses": [null]}
        ]),
    );
}
