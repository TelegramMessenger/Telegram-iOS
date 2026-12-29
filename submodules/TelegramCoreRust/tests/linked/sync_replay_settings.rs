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

fn hex(bytes: Vec<u8>) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn user(id: i64, name: &str) -> Vec<u8> {
    tl(0xb1b8cc83, &[int(3), int(0), long(id), long(9), text(name)])
}

fn channel(id: i64, title: &str, flags: i32) -> Vec<u8> {
    tl(
        0x7ad15240,
        &[
            int(1 << 13 | flags),
            int(0),
            long(id),
            long(7),
            text(title),
            tl(0x37c1011c, &[]),
            int(100),
        ],
    )
}

fn peer_user(id: i64) -> Vec<u8> {
    tl(0x59511722, &[long(id)])
}

fn peer_channel(id: i64) -> Vec<u8> {
    tl(0xa2a5371e, &[long(id)])
}

fn group(id: i64, title: &str) -> Vec<u8> {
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

fn run(setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    let mut all_steps = setup;
    all_steps.extend(steps);
    let mut results = batch("linked-sync_replay_settings", &[json!({"steps":all_steps})]);
    let all = results.remove(0).as_array().unwrap().clone();
    all[skip..].to_vec()
}

fn observe(queries: Value) -> Value {
    json!({"op":"observe","queries":queries})
}

const LIVE: i32 = 2_000_000_000;

fn updates_at(date: i32, items: &[Vec<u8>]) -> String {
    hex(tl(
        0x74ae4240,
        &[list(items), list(&[]), list(&[]), int(date), int(0)],
    ))
}

fn push(items: &[Vec<u8>]) -> Value {
    json!({"op":"push","wire":[updates_at(2000, items)]})
}

fn story_update(peer: Vec<u8>, id: i32) -> Vec<u8> {
    let story = tl(
        0x53a1f8f1,
        &[
            int(1),
            int(id),
            int(1300),
            int(LIVE),
            text("story"),
            tl(
                0x56e0d474,
                &[tl(
                    0xb2a2f663,
                    &[
                        int(0),
                        1.5f64.to_le_bytes().to_vec(),
                        2.5f64.to_le_bytes().to_vec(),
                        long(11),
                    ],
                )],
            ),
        ],
    );
    tl(0x75b3b798, &[peer, story])
}

#[test]
fn new_stories_of_feed_peers_are_queued_for_sync() {
    let setup = vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":[
            hex(user(1002, "Friend")),
            hex(user(1003, "Stranger")),
            hex(user(1004, "Muted")),
            hex(user(777000, "Service")),
        ],"chats":[
            hex(channel(403, "Joined", 1 << 5)),
            hex(channel(404, "Left", 1 << 5 | 1 << 2)),
            hex(group(300, "Room")),
        ]}),
        json!({"op":"contacts","peers":["u:1002","u:1004"]}),
        json!({"op":"hiddenStories","peers":["u:1004"]}),
    ];
    let peers = [
        "u:1002", "u:1003", "u:1004", "u:777000", "c:403", "c:404", "g:300",
    ];
    let queued = peers
        .iter()
        .map(|peer| json!({"kind":"operations","peer":peer,"tag":25}))
        .collect::<Vec<_>>();
    let results = run(
        setup,
        vec![
            push(&[
                story_update(peer_user(1002), 1),
                story_update(peer_user(1003), 2),
                story_update(peer_user(1004), 3),
                story_update(peer_user(777000), 4),
                story_update(peer_channel(403), 5),
                story_update(peer_channel(404), 6),
                story_update(tl(0x36c6019a, &[long(300)]), 7),
            ]),
            observe(Value::Array(queued)),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({
                "stories": [
                    "added u:1002 1",
                    "added u:1003 2",
                    "added u:1004 3",
                    "added u:777000 4",
                    "added c:403 5",
                    "added c:404 6",
                    "added g:300 7"
                ]
            }),
            json!([1, 0, 0, 1, 1, 0, 1]),
        ]
    );
}

fn entities_text(value: &str) -> Vec<u8> {
    tl(0x751f3146, &[text(value), list(&[])])
}

fn draft_update(user: i64, flags: i32, id: i64, value: &str) -> Vec<u8> {
    let action = tl(0x3630b85a, &[int(flags), long(id), entities_text(value)]);
    tl(0x2a17bf5c, &[int(0), long(user), action])
}

fn stop_update(user: i64, id: i64) -> Vec<u8> {
    let action = tl(0xfbf902b0, &[long(id)]);
    tl(0x2a17bf5c, &[int(0), long(user), action])
}

fn incoming(id: i32, user: i64, date: i32, pts: i32) -> Vec<u8> {
    let message = tl(
        0xf901a47e,
        &[
            int(1 << 8),
            int(0),
            int(id),
            peer_user(user),
            peer_user(user),
            int(date),
            text("real"),
        ],
    );
    tl(0x1f2b0afd, &[message, int(pts), int(1)])
}

#[test]
fn a_batch_keeps_its_first_draft_edit_and_its_first_stop() {
    let setup = vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":[
            hex(user(1001, "Ann")),
            hex(user(1002, "Bo")),
            hex(user(1003, "Cy")),
        ]}),
        json!({"op":"include","peers":["u:1001","u:1002","u:1003"]}),
    ];
    let drafts = observe(json!([
        {"kind":"liveDraft","peer":"u:1001"},
        {"kind":"liveDraft","peer":"u:1002"},
        {"kind":"liveDraft","peer":"u:1003"},
    ]));
    let results = run(
        setup,
        vec![
            json!({"op":"push","wire":[
                updates_at(LIVE, &[draft_update(1001, 1, 51, "old"), draft_update(1002, 1, 52, "two"), draft_update(1003, 3, 53, "three")]),
                updates_at(LIVE + 1, &[draft_update(1001, 1, 51, "new")]),
            ]}),
            drafts.clone(),
            json!({"op":"push","wire":[
                updates_at(LIVE + 2, &[stop_update(1001, 51), stop_update(1003, 99)]),
                updates_at(LIVE + 3, &[stop_update(1001, 99), stop_update(1003, 53)]),
            ]}),
            drafts.clone(),
            json!({"op":"push","wire":[updates_at(LIVE + 4, &[stop_update(1001, 51)])]}),
            drafts.clone(),
            json!({"op":"push","wire":[updates_at(LIVE + 5, &[incoming(1, 1002, LIVE + 4, 11), incoming(2, 1002, LIVE + 5, 12)])]}),
            drafts,
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([
                {
                    "attrs": ["draft:51:stop=true:keep=false:stopped=false", "entities:"],
                    "author": "u:1001",
                    "date": 2000000000,
                    "id": 51,
                    "text": "old"
                },
                {
                    "attrs": ["draft:52:stop=true:keep=false:stopped=false", "entities:"],
                    "author": "u:1002",
                    "date": 2000000000,
                    "id": 52,
                    "text": "two"
                },
                {
                    "attrs": ["draft:53:stop=true:keep=true:stopped=false", "entities:"],
                    "author": "u:1003",
                    "date": 2000000000,
                    "id": 53,
                    "text": "three"
                }
            ]),
            json!({}),
            json!([
                null,
                {
                    "attrs": ["draft:52:stop=true:keep=false:stopped=false", "entities:"],
                    "author": "u:1002",
                    "date": 2000000000,
                    "id": 52,
                    "text": "two"
                },
                {
                    "attrs": ["draft:53:stop=true:keep=true:stopped=false", "entities:"],
                    "author": "u:1003",
                    "date": 2000000000,
                    "id": 53,
                    "text": "three"
                }
            ]),
            json!({}),
            json!([
                null,
                {
                    "attrs": ["draft:52:stop=true:keep=false:stopped=false", "entities:"],
                    "author": "u:1002",
                    "date": 2000000000,
                    "id": 52,
                    "text": "two"
                },
                {
                    "attrs": ["draft:53:stop=true:keep=true:stopped=false", "entities:"],
                    "author": "u:1003",
                    "date": 2000000000,
                    "id": 53,
                    "text": "three"
                }
            ]),
            json!({"added": ["u:1002/0/1", "u:1002/0/2"], "typing": ["u:1002 global u:1002 none"]}),
            json!([
                null,
                null,
                {
                    "attrs": ["draft:53:stop=true:keep=true:stopped=false", "entities:"],
                    "author": "u:1003",
                    "date": 2000000000,
                    "id": 53,
                    "text": "three"
                }
            ]),
        ]
    );
}

fn difference(code: &str, from: i32, to: i32, strings: &[Vec<u8>]) -> Vec<u8> {
    let value = tl(0xf385c1f6, &[text(code), int(from), int(to), list(strings)]);
    tl(0x56022f4d, &[value])
}

#[test]
fn language_differences_apply_in_version_order_until_one_does_not_fit() {
    let setup = vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"localization","code":"en","version":5}),
    ];
    let plural = tl(
        0x6c47ac9f,
        &[int(1 << 1), text("p"), text("one"), text("many")],
    );
    let observed = observe(json!([
        {"kind":"localization"},
        {"kind":"operations","peer":"u:0","tag":13},
    ]));
    let results = run(
        setup,
        vec![
            push(&[
                difference("en", 6, 7, &[tl(0x2979eeb2, &[text("b")])]),
                difference(
                    "en",
                    5,
                    6,
                    &[tl(0xcad181f6, &[text("a"), text("new")]), plural],
                ),
            ]),
            observed.clone(),
            push(&[
                difference("en", 9, 10, &[tl(0x2979eeb2, &[text("a")])]),
                difference("en", 10, 11, &[tl(0x2979eeb2, &[text("p")])]),
            ]),
            observed,
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([["en 7", "a=new", "p=-|one|-|-|-|many", "b="], 0]),
            json!({}),
            json!([["en 7", "a=new", "p=-|one|-|-|-|many", "b="], 1]),
        ]
    );
}

fn theme(id: i64, title: &str) -> Vec<u8> {
    tl(
        0xa00e67d6,
        &[int(0), long(id), long(4), text("slug"), text(title)],
    )
}

#[test]
fn updated_themes_replace_stored_and_current_copies() {
    let setup = vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"themes","themes":[hex(theme(1, "One")), hex(theme(2, "Two"))],"current":1}),
    ];
    let observed = observe(json!([{"kind":"themes"}, {"kind":"currentTheme"}]));
    let update = |value: Vec<u8>| tl(0x8216fba3, &[value]);
    let results = run(
        setup,
        vec![
            push(&[update(theme(2, "Second")), update(theme(3, "Absent"))]),
            observed.clone(),
            push(&[update(theme(1, "First"))]),
            observed,
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([["1 One", "2 Second"], "2 Second"]),
            json!({}),
            json!([["1 First", "2 Second"], "2 Second"]),
        ]
    );
}
