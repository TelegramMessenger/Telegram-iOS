use crate::common::batch;
use serde_json::{json, Value};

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

fn ints(values: &[i32]) -> Vec<u8> {
    list(&values.iter().map(|value| int(*value)).collect::<Vec<_>>())
}

fn hex(bytes: Vec<u8>) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn peer_user(id: i64) -> Vec<u8> {
    tl(0x59511722, &[long(id)])
}

fn peer_chat(id: i64) -> Vec<u8> {
    tl(0x36c6019a, &[long(id)])
}

fn user(id: i64, name: &str) -> Vec<u8> {
    tl(0xb1b8cc83, &[int(3), int(0), long(id), long(9), text(name)])
}

fn chat(id: i64, title: &str) -> Vec<u8> {
    tl(
        0x41cbf256,
        &[
            int(0),
            long(id),
            text(title),
            tl(0x37c1011c, &[]),
            int(2),
            int(100),
            int(1),
        ],
    )
}

fn incoming(id: i32, peer: i64, date: i32, body: &str) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(0),
            int(0),
            int(id),
            peer_user(peer),
            int(date),
            text(body),
        ],
    )
}

fn outgoing(id: i32, peer: i64, date: i32, body: &str) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(2 | 1 << 8),
            int(0),
            int(id),
            peer_user(1000),
            peer_user(peer),
            int(date),
            text(body),
        ],
    )
}

fn new_message(message: Vec<u8>, pts: i32, count: i32) -> Vec<u8> {
    tl(0x1f2b0afd, &[message, int(pts), int(count)])
}

fn updates(items: &[Vec<u8>], users: &[Vec<u8>], date: i32, seq: i32) -> String {
    hex(tl(
        0x74ae4240,
        &[list(items), list(users), list(&[]), int(date), int(seq)],
    ))
}

fn push(wire: &[String]) -> Value {
    json!({"op":"push","wire":wire})
}

fn state(pts: i32, qts: i32, date: i32, seq: i32) -> Value {
    json!({"op":"state","value":[pts,qts,date,seq]})
}

fn seeded() -> Vec<Value> {
    vec![
        state(10, 0, 1000, 5),
        json!({"op":"peers","users":[hex(user(1001, "Ann"))],"chats":[hex(chat(300, "Room"))]}),
        json!({"op":"include","peers":["u:1001","g:300"]}),
    ]
}

fn run(mut setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    setup.extend(steps);
    let mut results = batch("linked-sync_replay_updates", &[json!({"steps":setup})]);
    let all = results.remove(0).as_array().unwrap().clone();
    all[skip..].to_vec()
}

fn message(id: &str, date: i32, body: &str, author: &str) -> Value {
    json!({"id":id,"date":date,"flags":68,"text":body,"author":author,"attrs":["entities:"]})
}

fn received(chat: &str, author: &str, id: &str) -> Value {
    json!({"added":[format!("{chat}/0/{id}")],"typing":[format!("{chat} global {author} none")]})
}

#[test]
fn pts_updates_apply_once_skip_duplicates_and_stop_at_a_gap() {
    let first = updates(
        &[new_message(incoming(1, 1001, 1100, "one"), 11, 1)],
        &[],
        1100,
        0,
    );
    let gap = updates(
        &[new_message(incoming(3, 1001, 1300, "three"), 14, 1)],
        &[],
        1300,
        0,
    );
    let results = run(
        seeded(),
        vec![
            push(&[first.clone()]),
            push(&[first]),
            push(&[gap]),
            json!({"op":"observe","queries":[{"kind":"state"},{"kind":"messages","peer":"u:1001"}]}),
        ],
    );
    assert_eq!(
        results,
        vec![
            received("u:1001", "u:1001", "1"),
            json!({}),
            json!({"flags":["incomplete"]}),
            json!([[11, 0, 1000, 5], [message("0/1", 1100, "one", "u:1001")]]),
        ]
    );
}

#[test]
fn seq_gates_only_the_updates_without_pts() {
    let phone = |value: &str| tl(0x05492a13, &[long(1001), text(value)]);
    let container = |seq: i32, value: &str, id: i32, pts: i32| {
        updates(
            &[
                phone(value),
                new_message(incoming(id, 1001, 1100 + id, "x"), pts, 1),
            ],
            &[],
            2000 + seq,
            seq,
        )
    };
    let combined = |start: i32, end: i32, value: &str| {
        hex(tl(
            0x725b04c3,
            &[
                list(&[phone(value)]),
                list(&[]),
                list(&[]),
                int(2000 + end),
                int(start),
                int(end),
            ],
        ))
    };
    let observe =
        json!({"op":"observe","queries":[{"kind":"state"},{"kind":"peer","peer":"u:1001"}]});
    let results = run(
        seeded(),
        vec![
            push(&[container(6, "600", 1, 11)]),
            observe.clone(),
            push(&[container(6, "601", 2, 12)]),
            observe.clone(),
            push(&[combined(7, 8, "700")]),
            observe.clone(),
            push(&[combined(10, 11, "900")]),
            observe.clone(),
            push(&[container(11, "901", 3, 13)]),
            observe,
        ],
    );
    let seen = |pts: i32, date: i32, seq: i32, phone: &str| json!([[pts, 0, date, seq], {"title":"Ann","phone":phone,"usernames":[],"emoji":null,"premium":false}]);
    let held = |id: &str| {
        let mut result = received("u:1001", "u:1001", id);
        result["flags"] = json!(["incomplete"]);
        result
    };
    assert_eq!(
        results,
        vec![
            received("u:1001", "u:1001", "1"),
            seen(11, 2006, 6, "600"),
            received("u:1001", "u:1001", "2"),
            seen(12, 2006, 6, "600"),
            json!({}),
            seen(12, 2008, 8, "700"),
            json!({"flags":["incomplete"]}),
            seen(12, 2008, 8, "700"),
            held("3"),
            seen(13, 2008, 8, "700"),
        ]
    );
}

#[test]
fn short_forms_become_messages_and_too_long_requests_a_poll() {
    let short_user = hex(tl(
        0x313bc7f8,
        &[
            int(0),
            int(1),
            long(1001),
            text("hi"),
            int(11),
            int(1),
            int(1100),
        ],
    ));
    let short_chat = hex(tl(
        0x4d6deea5,
        &[
            int(0),
            int(2),
            long(1001),
            long(300),
            text("yo"),
            int(12),
            int(1),
            int(1200),
        ],
    ));
    let short = hex(tl(
        0x78d4dec1,
        &[
            new_message(incoming(3, 1001, 1300, "short"), 13, 1),
            int(1300),
        ],
    ));
    let too_long = hex(tl(0xe317af7e, &[]));
    let results = run(
        seeded(),
        vec![
            push(&[short_user]),
            push(&[short_chat]),
            push(&[short]),
            push(&[too_long]),
            json!({"op":"observe","queries":[{"kind":"state"},{"kind":"messages","peer":"u:1001"},{"kind":"messages","peer":"g:300"}]}),
        ],
    );
    assert_eq!(
        results,
        vec![
            received("u:1001", "u:1001", "1"),
            received("g:300", "u:1001", "2"),
            received("u:1001", "u:1001", "3"),
            json!({"flags":["poll"]}),
            json!([
                [13, 0, 1000, 5],
                [
                    message("0/1", 1100, "hi", "u:1001"),
                    message("0/3", 1300, "short", "u:1001")
                ],
                [message("0/2", 1200, "yo", "u:1001")]
            ]),
        ]
    );
}

#[test]
fn edits_deletions_pins_and_read_states_update_stored_messages() {
    let mut setup = seeded();
    setup.push(json!({"op":"messages","wire":[
        hex(incoming(5, 1001, 500, "five")),
        hex(incoming(6, 1001, 600, "six")),
        hex(outgoing(7, 1001, 700, "seven")),
        hex(incoming(8, 1001, 800, "eight")),
    ]}));
    setup.push(json!({"op":"readState","peer":"u:1001","value":[4,4,8,3,0]}));
    let edited = tl(
        0xf901a47e,
        &[
            int(1 << 15),
            int(0),
            int(6),
            peer_user(1001),
            int(600),
            text("six!"),
            int(900),
        ],
    );
    let edit = tl(0xe40370a3, &[edited, int(11), int(1)]);
    let delete = tl(0xa20db0e5, &[ints(&[5]), int(12), int(1)]);
    let pin = tl(
        0xed85eab5,
        &[int(1), peer_user(1001), ints(&[6]), int(13), int(1)],
    );
    let inbox = tl(
        0x9e84bc99,
        &[int(0), peer_user(1001), int(6), int(1), int(14), int(1)],
    );
    let outbox = tl(0x2f2f21bf, &[peer_user(1001), int(7), int(15), int(1)]);
    let results = run(
        setup,
        vec![
            push(&[updates(&[edit, delete, pin, inbox, outbox], &[], 2000, 0)]),
            json!({"op":"observe","queries":[{"kind":"state"},{"kind":"messages","peer":"u:1001"},{"kind":"readState","peer":"u:1001"}]}),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({"deleted":["global:5"]}),
            json!([
                [15,0,1000,5],
                [
                    {"id":"0/6","date":600,"flags":68,"text":"six!","author":"u:1001","tags":1024,"attrs":["edited:900:false","entities:"]},
                    {"id":"0/7","date":700,"flags":64,"text":"seven","attrs":["entities:"]},
                    message("0/8", 800, "eight", "u:1001")
                ],
                [[0,6,7,8,1,false]]
            ]),
        ]
    );
}

#[test]
fn group_delete_of_chat_message_uses_the_global_id() {
    let mut setup = seeded();
    let grouped = tl(
        0xf901a47e,
        &[
            int(1 << 8),
            int(0),
            int(9),
            peer_user(1001),
            peer_chat(300),
            int(900),
            text("nine"),
        ],
    );
    setup.push(json!({"op":"messages","wire":[hex(grouped)]}));
    let delete = tl(0xa20db0e5, &[ints(&[9]), int(11), int(1)]);
    let results = run(
        setup,
        vec![
            push(&[updates(&[delete], &[], 2000, 0)]),
            json!({"op":"observe","queries":[{"kind":"messages","peer":"g:300"}]}),
        ],
    );
    assert_eq!(results, vec![json!({"deleted":["global:9"]}), json!([[]])]);
}
