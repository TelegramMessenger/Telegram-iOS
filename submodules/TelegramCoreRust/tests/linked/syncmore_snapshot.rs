use crate::common::batch;
use serde_json::{json, Value};

const DIFFERENCE: &str = "updates.getChannelDifference";
const MESSAGES: &str = "messages.getMessages";

fn int(value: i32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Vec<u8> {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn tl(id: u32, parts: &[Vec<u8>]) -> Vec<u8> {
    let mut out = id.to_le_bytes().to_vec();
    for part in parts {
        out.extend_from_slice(part);
    }
    out
}

fn list(items: &[Vec<u8>]) -> Vec<u8> {
    let mut parts = vec![int(items.len() as i32)];
    parts.extend_from_slice(items);
    tl(0x1cb5c415, &parts)
}

fn hex(bytes: Vec<u8>) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn peer_user(id: i64) -> Vec<u8> {
    tl(0x59511722, &[long(id)])
}

fn user(id: i64, name: &str) -> Vec<u8> {
    tl(0xb1b8cc83, &[int(3), int(0), long(id), long(9), text(name)])
}

fn news(flags: i32) -> Vec<u8> {
    tl(
        0x7ad15240,
        &[
            int(1 << 13 | 1 << 5 | flags),
            int(0),
            long(400),
            long(7),
            text("News"),
            tl(0x37c1011c, &[]),
            int(100),
        ],
    )
}

fn post(id: i32) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(1 << 14),
            int(0),
            int(id),
            tl(0xa2a5371e, &[long(400)]),
            int(1500),
            text("post"),
        ],
    )
}

fn reply(id: i32, to: i32) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(1 << 8 | 1 << 3),
            int(0),
            int(id),
            peer_user(1001),
            peer_user(1001),
            tl(0xddb5ab75, &[int(1 << 4), int(to)]),
            int(1500),
            text("reply"),
        ],
    )
}

fn bot_invite(id: i32, inviter: i64) -> Vec<u8> {
    tl(
        0x7a800e0a,
        &[
            int(1 << 8),
            int(id),
            peer_user(1001),
            peer_user(1001),
            int(1500),
            tl(0xe509b17b, &[long(inviter)]),
        ],
    )
}

fn updates(items: &[Vec<u8>], users: &[Vec<u8>], chats: &[Vec<u8>]) -> Value {
    json!({"op":"push","wire":[hex(tl(
        0x74ae4240,
        &[list(items), list(users), list(chats), int(1600), int(0)],
    ))]})
}

fn update_channel() -> Vec<u8> {
    tl(0x635b4c09, &[long(400)])
}

fn state_object() -> Vec<u8> {
    tl(0xa56c2a3e, &[int(20), int(0), int(1800), int(0), int(0)])
}

fn difference(messages: &[Vec<u8>], others: &[Vec<u8>], slice: bool) -> Value {
    let mut parts = vec![
        list(messages),
        list(&[]),
        list(others),
        list(&[]),
        list(&[]),
        state_object(),
    ];
    parts.insert(0, int(0));
    let id = if slice { 0x7c52f53 } else { 0xb78fca40 };
    json!({"op":"difference","wire":hex(tl(id, &parts))})
}

fn observe(queries: Value) -> Value {
    json!({"op":"observe","queries":queries})
}

fn requests(method: &str) -> Value {
    observe(json!([{"kind":"payloads","method":method}]))
}

fn run(replies: Value, setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let mut all_steps = vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":[hex(user(1001, "Ann")), hex(user(1002, "Bea"))],"chats":[]}),
        json!({"op":"include","peers":["u:1001","c:400"]}),
    ];
    all_steps.extend(setup);
    let skip = all_steps.len();
    all_steps.extend(steps);
    let mut results = batch(
        "linked-syncmore_snapshot",
        &[json!({"replies":replies,"steps":all_steps})],
    );
    let all = results.remove(0).as_array().unwrap().clone();
    all[skip..].to_vec()
}

fn count(results: &[Value]) -> usize {
    results.last().unwrap()[0].as_array().unwrap().len()
}

#[test]
fn a_joined_channel_named_by_the_batch_is_polled_only_when_its_history_cannot_be_trusted() {
    let empty = hex(tl(0x3e11affb, &[int(1), int(100)]));
    let replies = json!({DIFFERENCE: [empty]});
    let chats = |flags: i32| json!({"op":"peers","users":[],"chats":[hex(news(flags))]});
    let channel_state = json!({"op":"channelState","peer":"c:400","pts":100});
    let stored = json!({"op":"messages","wire":[hex(post(5))]});
    let joined = updates(&[update_channel()], &[user(1001, "Ann")], &[news(0)]);
    let cases = [
        ("no history", vec![chats(0)], joined.clone(), 1),
        (
            "stored history",
            vec![chats(0), stored.clone()],
            joined.clone(),
            0,
        ),
        (
            "stored as left",
            vec![chats(1 << 2), stored.clone()],
            joined,
            1,
        ),
        (
            "sent as left",
            vec![chats(0)],
            updates(&[update_channel()], &[], &[news(1 << 2)]),
            0,
        ),
        (
            "not named by an update",
            vec![chats(0)],
            updates(&[], &[], &[news(0), tl(0x29562865, &[long(5)])]),
            0,
        ),
    ];
    for (name, mut setup, push, polls) in cases {
        setup.insert(1, channel_state.clone());
        let results = run(replies.clone(), setup, vec![push, requests(DIFFERENCE)]);
        assert_eq!(count(&results), polls, "{name}");
    }
}

#[test]
fn a_bot_invite_is_applied_whether_or_not_its_inviter_is_known() {
    for (inviter, kind) in [(1002, 0x1f2b0afd), (9999, 0x1f2b0afd), (9999, 0xe40370a3)] {
        let results = run(
            json!({}),
            vec![],
            vec![
                updates(
                    &[tl(kind, &[bot_invite(30, inviter), int(11), int(1)])],
                    &[],
                    &[],
                ),
                observe(json!([{"kind":"messages","peer":"u:1001"}, {"kind":"state"}])),
            ],
        );
        assert_eq!(results[0].get("rejected"), None, "{inviter} {kind:x}");
        assert_eq!(results[0].get("flags"), None, "{inviter} {kind:x}");
        let stored: Vec<&Value> = results[1][0]
            .as_array()
            .unwrap()
            .iter()
            .map(|message| &message["id"])
            .collect();
        let expected: Vec<Value> = if kind == 0x1f2b0afd {
            vec![json!("0/30")]
        } else {
            vec![]
        };
        assert_eq!(json!(stored), json!(expected), "{inviter} {kind:x}");
        assert_eq!(results[1][1][0], json!(11), "{inviter} {kind:x}");
    }
}

#[test]
fn a_difference_fetches_the_replied_messages_it_does_not_hold() {
    let answer = hex(tl(
        0x1d73e7ea,
        &[
            list(&[tl(0x90a6ca84, &[int(0), int(3)])]),
            list(&[]),
            list(&[]),
            list(&[]),
        ],
    ));
    let pushed = tl(0x1f2b0afd, &[reply(32, 4), int(11), int(1)]);
    for slice in [false, true] {
        let results = run(
            json!({MESSAGES: [answer.clone(), answer.clone(), answer.clone()]}),
            vec![],
            vec![
                difference(&[reply(31, 3)], &[pushed.clone()], slice),
                requests(MESSAGES),
            ],
        );
        assert_eq!(count(&results), 1, "slice {slice}");
        let request = results[1][0][0].as_str().unwrap();
        assert!(request.starts_with("0665c66315c4b51c02000000"), "{request}");
        for id in ["9583d8ba1f000000", "9583d8ba20000000"] {
            assert!(request.contains(id), "{request}");
        }
    }
}
