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

fn channel_peer(id: i64) -> Vec<u8> {
    tl(0xa2a5371e, &[long(id)])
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

fn post(channel: i64, id: i32, date: i32, body: &str) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(1 << 14),
            int(0),
            int(id),
            channel_peer(channel),
            int(date),
            text(body),
        ],
    )
}

fn edited(channel: i64, id: i32, date: i32, body: &str, edit: i32) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(1 << 14 | 1 << 15),
            int(0),
            int(id),
            channel_peer(channel),
            int(date),
            text(body),
            int(edit),
        ],
    )
}

fn new_post(message: Vec<u8>, pts: i32, count: i32) -> Vec<u8> {
    tl(0x62ba04d9, &[message, int(pts), int(count)])
}

fn edit_post(message: Vec<u8>, pts: i32, count: i32) -> Vec<u8> {
    tl(0x1b3f4df7, &[message, int(pts), int(count)])
}

fn delete_posts(channel: i64, ids: &[i32], pts: i32, count: i32) -> Vec<u8> {
    tl(
        0xc32d5b12,
        &[long(channel), ints(ids), int(pts), int(count)],
    )
}

fn pin_posts(channel: i64, ids: &[i32], pts: i32, count: i32) -> Vec<u8> {
    tl(
        0x5bb98608,
        &[int(1), long(channel), ints(ids), int(pts), int(count)],
    )
}

fn empty_web_page(channel: i64, id: i64, pts: i32, count: i32) -> Vec<u8> {
    tl(
        0x2f2ba99f,
        &[
            long(channel),
            tl(0x211a1788, &[int(0), long(id)]),
            int(pts),
            int(count),
        ],
    )
}

fn updates(items: &[Vec<u8>]) -> String {
    hex(tl(
        0x74ae4240,
        &[list(items), list(&[]), list(&[]), int(2000), int(0)],
    ))
}

fn difference(pts: i32, messages: &[Vec<u8>], others: &[Vec<u8>]) -> String {
    hex(tl(
        0xd29de13d,
        &[
            int(1),
            int(pts),
            list(messages),
            list(others),
            list(&[]),
            list(&[]),
        ],
    ))
}

fn empty_difference(pts: i32) -> String {
    hex(tl(0x3e11affb, &[int(1), int(pts)]))
}

fn push(wire: &[String]) -> Value {
    json!({"op":"push","wire":wire})
}

fn seeded() -> Vec<Value> {
    vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":[hex(user(1001, "Ann"))],"chats":[
            hex(channel(400, "News", 1 << 5)),
            hex(channel(401, "Group", 1 << 8)),
            hex(channel(402, "Fresh", 1 << 5)),
        ]}),
        json!({"op":"include","peers":["c:400","c:401","c:402"]}),
        json!({"op":"channelState","peer":"c:400","pts":100}),
        json!({"op":"channelState","peer":"c:401","pts":200}),
    ]
}

fn run(replies: Value, mut setup: Vec<Value>, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let skip = setup.len();
    setup.extend(steps);
    let mut results = batch(
        "linked-sync_replay_channels",
        &[json!({"replies":replies,"steps":setup})],
    );
    let all = results.remove(0).as_array().unwrap().clone();
    all[skip..].to_vec()
}

fn stored(id: i32, date: i32, body: &str, chat: &str, pts: Option<i32>) -> Value {
    let mut attrs = vec!["entities:".to_string()];
    if let Some(pts) = pts {
        attrs.push(format!("pts:{pts}"));
    }
    json!({"id":format!("0/{id}"),"date":date,"flags":68,"text":body,"author":chat,"thread":1,"attrs":attrs})
}

fn arrived(chat: &str, ids: &[i32]) -> Value {
    let ids: Vec<String> = ids.iter().map(|id| format!("{chat}/0/{id}")).collect();
    json!({"added":ids,"typing":[format!("{chat} global {chat} none"),format!("{chat} thread(1) {chat} none")]})
}

fn request(channel: i64, pts: i32) -> String {
    hex(tl(
        0x03173d78,
        &[
            int(0),
            tl(0xf35aec28, &[long(channel), long(7)]),
            tl(0x94d42ee7, &[]),
            int(pts),
            int(2),
        ],
    ))
}

fn observe(queries: &[(&str, &str)]) -> Value {
    let queries: Vec<Value> = queries
        .iter()
        .map(|(kind, peer)| json!({"kind":kind,"peer":peer}))
        .collect();
    json!({"op":"observe","queries":queries})
}

#[test]
fn channel_updates_advance_the_channel_pts_one_step_at_a_time() {
    let results = run(
        json!({}),
        seeded(),
        vec![
            push(&[updates(&[
                new_post(post(400, 1, 1100, "one"), 101, 1),
                new_post(post(400, 2, 1200, "two"), 102, 1),
                new_post(post(400, 3, 1300, "three"), 103, 1),
            ])]),
            observe(&[("channelState", "c:400"), ("messages", "c:400")]),
            push(&[updates(&[
                edit_post(edited(400, 1, 1100, "one!", 1500), 104, 1),
                pin_posts(400, &[2], 105, 1),
                delete_posts(400, &[3], 106, 1),
                empty_web_page(400, 55, 107, 1),
                new_post(post(400, 2, 1200, "stale"), 102, 1),
                edit_post(edited(400, 2, 1200, "stale", 1600), 103, 1),
                pin_posts(400, &[1], 104, 1),
                delete_posts(400, &[1], 105, 1),
                empty_web_page(400, 56, 106, 1),
            ])]),
            observe(&[("channelState", "c:400"), ("messages", "c:400")]),
        ],
    );
    assert_eq!(
        results,
        vec![
            arrived("c:400", &[1, 2, 3]),
            json!([
                [103, null, 3],
                [
                    stored(1, 1100, "one", "c:400", Some(101)),
                    stored(2, 1200, "two", "c:400", Some(102)),
                    stored(3, 1300, "three", "c:400", Some(103))
                ]
            ]),
            json!({"deleted":["c:400/0/3"],"webpages":["55 removed"]}),
            json!([
                [107, null, 3],
                [
                    {"id":"0/1","date":1100,"flags":68,"text":"one!","author":"c:400","thread":1,"attrs":["edited:1500:false","entities:","pts:104"]},
                    {"id":"0/2","date":1200,"flags":68,"text":"two","author":"c:400","thread":1,"tags":1024,"attrs":["entities:","pts:102"]}
                ]
            ]),
        ]
    );
}

#[test]
fn channel_reads_views_and_available_bound_apply_without_channel_pts() {
    let mut setup = seeded();
    setup.push(json!({"op":"messages","wire":[
        hex(post(400, 1, 1100, "one")),
        hex(post(400, 2, 1200, "two")),
        hex(post(400, 3, 1300, "three")),
    ]}));
    setup.push(json!({"op":"readState","peer":"c:400","value":[0,0,3,3,0]}));
    let inbox = tl(0x922e6e10, &[int(0), long(400), int(2), int(1), int(100)]);
    let outbox = tl(0xb75f99a9, &[long(400), int(3)]);
    let views = tl(0xf226ac08, &[long(400), int(2), int(70)]);
    let available = tl(0xb23fc698, &[long(400), int(1)]);
    let changed = tl(0x635b4c09, &[long(400)]);
    let results = run(
        json!({}),
        setup,
        vec![
            push(&[updates(&[inbox, outbox, views, available, changed])]),
            observe(&[
                ("readState", "c:400"),
                ("messages", "c:400"),
                ("cached", "c:400"),
            ]),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([
                [[0, 2, 3, 3, 1, false]],
                [
                    stored(2, 1200, "two", "c:400", None),
                    stored(3, 1300, "three", "c:400", None)
                ],
                null
            ]),
        ]
    );
}

#[test]
fn a_channel_pts_hole_polls_the_difference_and_applies_it() {
    let results = run(
        json!({"updates.getChannelDifference":[difference(110, &[post(400, 5, 1500, "five")], &[])]}),
        seeded(),
        vec![
            push(&[updates(&[
                new_post(post(400, 4, 1400, "four"), 104, 1),
                delete_posts(400, &[1], 105, 1),
                pin_posts(400, &[1], 106, 1),
                edit_post(edited(400, 1, 1100, "x", 1200), 107, 1),
                empty_web_page(400, 55, 108, 1),
            ])]),
            json!({"op":"observe","queries":[{"kind":"payloads","method":"updates.getChannelDifference"}]}),
            observe(&[("channelState", "c:400"), ("messages", "c:400")]),
        ],
    );
    assert_eq!(
        results,
        vec![
            arrived("c:400", &[5]),
            json!([[request(400, 100)]]),
            json!([
                [110, null, 5],
                [stored(5, 1500, "five", "c:400", Some(110))]
            ]),
        ]
    );
}

#[test]
fn updates_for_a_channel_without_a_state_and_too_long_notices_poll_it() {
    let too_long = |channel: i64, flags: i32, pts: Option<i32>| {
        let mut parts = vec![int(flags), long(channel)];
        if let Some(pts) = pts {
            parts.push(int(pts));
        }
        tl(0x54dec275, &parts)
    };
    let results = run(
        json!({"updates.getChannelDifference":[empty_difference(7), empty_difference(250)]}),
        seeded(),
        vec![
            push(&[updates(&[new_post(post(402, 1, 1100, "one"), 5, 1)])]),
            observe(&[("channelState", "c:402"), ("messages", "c:402")]),
            push(&[updates(&[too_long(401, 1, Some(150))])]),
            observe(&[("channelState", "c:401")]),
            push(&[updates(&[too_long(401, 1, Some(250))])]),
            observe(&[("channelState", "c:401")]),
            json!({"op":"observe","queries":[{"kind":"payloads","method":"updates.getChannelDifference"}]}),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({}),
            json!([[7, null, null], []]),
            json!({}),
            json!([[200, null, null]]),
            json!({}),
            json!([[250, null, null]]),
            json!([[request(402, 1), request(401, 200)]]),
        ]
    );
}
