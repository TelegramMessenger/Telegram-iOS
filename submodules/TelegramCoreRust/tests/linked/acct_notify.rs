use serde_json::{json, Value};

fn observe(mut fixture: Value, cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (queries, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    fixture["queries"] = json!(queries);
    let observed = crate::common::batch("linked-acct_notify", &[fixture]);
    let observed = observed[0].as_array().expect("answer list").clone();
    for (index, (actual, wanted)) in observed.iter().zip(&expected).enumerate() {
        assert_eq!(actual, wanted, "query {index}: {}", queries[index]);
    }
    assert_eq!(observed.len(), expected.len());
}

const SOUND: i64 = 5032932652722685163;
const FOREVER: i32 = i32::MAX;

fn user(id: i64) -> Value {
    json!(["user", id])
}

fn group(id: i64) -> Value {
    json!(["group", id])
}

fn channel(id: i64) -> Value {
    json!(["channel", id])
}

fn secret(id: i64) -> Value {
    json!(["secret", id])
}

fn chat(kind: &str, id: Value) -> Value {
    json!({"kind":kind,"id":id})
}

fn message(peer: Value, id: i32) -> Value {
    json!({"peer":peer,"id":id})
}

fn query(peer: Value, id: i32) -> Value {
    json!({"peer":peer,"id":id})
}

fn rings(id: i32, sound: i64) -> Value {
    json!([[id], true, sound, true, null])
}

#[test]
fn the_account_wide_defaults_are_chosen_by_the_kind_of_chat() {
    let mut broadcast = chat("channel", channel(3));
    broadcast["broadcast"] = json!(true);
    observe(
        json!({
            "chats":[
                chat("user", user(1)),
                chat("group", group(2)),
                broadcast,
                chat("channel", channel(4)),
                {"kind":"secret","id":secret(5),"user":user(1)}
            ],
            "global":{"private":[true,true,101],"group":[true,false,102],"channel":[false,true,103]},
            "messages":[
                message(user(1), 1),
                message(group(2), 1),
                message(channel(3), 1),
                message(channel(4), 1),
                message(secret(5), 1)
            ]
        }),
        vec![
            (query(user(1), 1), rings(1, 101)),
            (query(group(2), 1), json!([[1], true, 102, false, null])),
            (query(channel(3), 1), json!([[], false, 103, true, null])),
            (
                json!({"peer":channel(3),"id":1,"always":true}),
                json!([[1], false, 103, true, null]),
            ),
            (query(channel(4), 1), json!([[1], true, 102, false, null])),
            (query(secret(5), 1), json!([[1], true, 101, false, null])),
        ],
    );
}

#[test]
fn chat_settings_override_the_defaults_and_an_expired_mute_rings_again() {
    observe(
        json!({
            "chats":[
                chat("user", user(1)),
                chat("user", user(2)),
                chat("user", user(3)),
                chat("user", user(4)),
                {"kind":"secret","id":secret(5),"user":user(1)}
            ],
            "global":{"private":[false,true,"default"]},
            "settings":[
                [user(1), [FOREVER, "none", "hide"]],
                [user(2), [1, 201, "default"]],
                [user(3), ["unmuted", "default", "show"]],
                [user(4), ["default", "default", "default"]]
            ],
            "messages":[
                message(user(1), 1),
                message(user(2), 1),
                message(user(3), 1),
                message(user(4), 1),
                message(secret(5), 1)
            ]
        }),
        vec![
            (query(user(1), 1), json!([[], false, "none", false, null])),
            (query(user(2), 1), rings(1, 201)),
            (query(user(3), 1), rings(1, SOUND)),
            (query(user(4), 1), json!([[], false, SOUND, true, null])),
            (query(secret(5), 1), json!([[], false, "none", false, null])),
        ],
    );
}

#[test]
fn a_message_is_silenced_redirected_or_dropped_by_what_it_carries() {
    let mut silent = message(user(1), 1);
    silent["silent"] = json!(true);
    let mut migrated_to = message(group(2), 1);
    migrated_to["action"] = json!("migratedTo");
    let mut migrated_from = message(group(2), 2);
    migrated_from["action"] = json!("migratedFrom");
    let mut other_action = message(group(2), 3);
    other_action["action"] = json!("pinned");
    let mut mention = message(group(3), 1);
    mention["personal"] = json!(true);
    mention["author"] = user(1);
    let plain = message(group(3), 2);
    let mut left = chat("channel", channel(4));
    left["status"] = json!("left");
    let mut kicked = chat("channel", channel(5));
    kicked["status"] = json!("kicked");
    observe(
        json!({
            "chats":[
                chat("user", user(1)),
                chat("group", group(2)),
                chat("group", group(3)),
                left,
                kicked
            ],
            "settings":[[group(3), [FOREVER, "default", "default"]]],
            "messages":[
                silent,
                migrated_to,
                migrated_from,
                other_action,
                mention,
                plain,
                message(channel(4), 1),
                message(channel(5), 1),
                {"peer":user(1),"id":2,"namespace":7}
            ],
            "read":[[group(2), 3]]
        }),
        vec![
            (query(user(1), 1), json!([[1], true, "none", true, null])),
            (query(group(2), 1), json!([[], false, SOUND, true, null])),
            (query(group(2), 2), json!([[], false, SOUND, true, null])),
            (query(group(2), 3), json!([[3], false, SOUND, true, null])),
            (query(group(3), 1), rings(1, SOUND)),
            (query(group(3), 2), json!([[], false, SOUND, true, null])),
            (query(channel(4), 1), json!([[], false, SOUND, false, null])),
            (query(channel(5), 1), json!([[], false, SOUND, false, null])),
            (query(user(1), 9), json!([[], false, SOUND, false, null])),
            (
                json!({"peer":user(1),"id":2,"namespace":7}),
                json!([[], false, SOUND, false, null]),
            ),
            (
                json!({"peer":user(1),"id":1,"namespace":9}),
                json!([[], false, SOUND, false, null]),
            ),
        ],
    );
}

#[test]
fn topics_apply_their_own_settings_and_grouped_messages_travel_together() {
    let mut forum = chat("channel", channel(1));
    forum["forum"] = json!(true);
    let mut monoforum = chat("channel", channel(3));
    monoforum["monoforum"] = json!(true);
    monoforum["forum"] = json!(true);
    let threaded = |peer: Value, id: i32| json!({"peer":peer,"id":id,"thread":7});
    let replying = |peer: Value, id: i32| json!({"peer":peer,"id":id,"reply":7});
    let album = |id: i32| json!({"peer":user(4),"id":id,"group":55});
    let forwarded =
        |id: i32, date: i32| json!({"peer":user(5),"id":id,"forwarded":true,"date":date});
    observe(
        json!({
            "chats":[
                forum,
                chat("channel", channel(2)),
                monoforum,
                chat("user", user(4)),
                chat("user", user(5))
            ],
            "threads":[
                [channel(1), 7, "Forum", [FOREVER, "default", "default"]],
                [channel(2), 7, "Plain", ["default", 301, "default"]],
                [channel(3), 7, "Mono", [FOREVER, 302, "default"]]
            ],
            "messages":[
                threaded(channel(1), 1),
                replying(channel(1), 2),
                threaded(channel(2), 1),
                threaded(channel(3), 1),
                album(1),
                album(2),
                forwarded(1, 500),
                forwarded(2, 500),
                forwarded(3, 501)
            ]
        }),
        vec![
            (
                query(channel(1), 1),
                json!([[], false, SOUND, true, "Forum"]),
            ),
            (
                query(channel(1), 2),
                json!([[2], true, SOUND, true, "Forum"]),
            ),
            (query(channel(2), 1), rings(1, 301)),
            (
                query(channel(3), 1),
                json!([[1], true, SOUND, true, "Mono"]),
            ),
            (query(user(4), 1), json!([[1, 2], true, SOUND, true, null])),
            (query(user(5), 2), json!([[1, 2], true, SOUND, true, null])),
        ],
    );
}
