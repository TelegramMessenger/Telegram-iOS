use crate::common::batch;
use serde_json::{json, Value};

const DIALOGS: &str = "messages.getPeerDialogs";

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

fn news(community: Option<i64>) -> Vec<u8> {
    let mut parts = vec![
        int(1 << 13 | 1 << 5),
        int(community.is_some() as i32 * (1 << 20)),
        long(400),
        long(7),
        text("News"),
        tl(0x37c1011c, &[]),
        int(100),
    ];
    parts.extend(community.map(long));
    tl(0x7ad15240, &parts)
}

fn community(collapsed: bool) -> Vec<u8> {
    tl(
        0x65efe954,
        &[
            int(1 << 13),
            int(collapsed as i32 * (1 << 20)),
            long(500),
            long(8),
            text("Hub"),
            tl(0x37c1011c, &[]),
            int(100),
        ],
    )
}

fn state_object() -> Vec<u8> {
    tl(0xa56c2a3e, &[int(20), int(0), int(1800), int(0), int(0)])
}

fn peer_dialogs(dialogs: &[Vec<u8>], chats: &[Vec<u8>]) -> String {
    hex(tl(
        0xa749f3e5,
        &[
            int(0),
            list(dialogs),
            list(&[]),
            list(chats),
            list(&[]),
            state_object(),
        ],
    ))
}

fn read_inbox(channel: i64) -> Value {
    let update = tl(
        0x922e6e10,
        &[int(0), long(channel), int(5), int(0), int(120)],
    );
    json!({"op":"push","wire":[hex(tl(
        0x74ae4240,
        &[list(&[update]), list(&[]), list(&[]), int(1600), int(0)],
    ))]})
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    batch("linked-syncmore_coordinator", &[input]).remove(0)
}

#[test]
fn a_listed_chat_with_no_inclusion_is_asked_about_unless_its_community_already_covers_it() {
    for (linked, collapsed, read, requests) in [
        (Some(500), true, 400, 0),
        (Some(500), false, 400, 1),
        (None, true, 400, 1),
        (None, false, 500, 0),
        (None, true, 500, 1),
    ] {
        let results = run(json!({
            "replies": {DIALOGS: [peer_dialogs(&[], &[])]},
            "steps": [
                {"op":"state","value":[10,0,1000,0]},
                {"op":"peers","users":[],"chats":[hex(community(collapsed)), hex(news(linked))]},
                {"op":"exclude","peers":["c:400","c:500"]},
                {"op":"notifySettings","peers":["c:400","c:500"]},
                read_inbox(read),
                {"op":"observe","queries":[{"kind":"payloads","method":DIALOGS}]},
            ],
        }));
        assert_eq!(
            results[5][0].as_array().unwrap().len(),
            requests,
            "linked {linked:?}, collapsed {collapsed}, read {read}"
        );
    }
}

#[test]
fn a_coordinator_released_while_its_replay_runs_stores_the_reset_and_reports_nothing() {
    let dialog = tl(
        0xfc89f7f3,
        &[
            int(1),
            tl(0xa2a5371e, &[long(400)]),
            int(0),
            int(0),
            int(0),
            int(0),
            int(0),
            int(0),
            int(0),
            tl(0x99622c0c, &[int(0)]),
            int(150),
        ],
    );
    for (release, ended) in [(false, 1), (true, 0)] {
        let result = run(json!({
            "chat": hex(news(None)),
            "dialogs": peer_dialogs(&[dialog.clone()], &[news(None)]),
            "release": release,
        }));
        assert_eq!(
            result,
            json!({"answered":true,"ended":true,"released":release,"stored":[0,150],"cycleEnded":ended}),
            "release {release}"
        );
    }
}
