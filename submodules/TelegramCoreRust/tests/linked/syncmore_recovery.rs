use crate::common::batch;
use serde_json::{json, Value};

const DIFFERENCE: &str = "updates.getChannelDifference";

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

fn peer_channel(id: i64) -> Vec<u8> {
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
            peer_channel(channel),
            int(date),
            text(body),
        ],
    )
}

fn stored(id: i32, date: i32, body: &str) -> Value {
    json!({"id":format!("0/{id}"),"date":date,"flags":68,"text":body,"author":"c:400","thread":1,"attrs":["entities:"]})
}

fn too_long(
    channel: i64,
    pts: Option<i32>,
    top: Option<(i32, i32)>,
    message: Option<Vec<u8>>,
) -> Vec<u8> {
    let flags =
        pts.is_some() as i32 | (top.is_some() as i32) << 1 | (message.is_some() as i32) << 2;
    let mut parts = vec![int(flags), long(channel)];
    parts.extend(pts.map(int));
    if let Some((id, date)) = top {
        parts.push(int(id));
        parts.push(int(date));
    }
    parts.extend(message);
    tl(0x54dec275, &parts)
}

fn topics_reordered(channel: i64) -> Vec<u8> {
    tl(0xdef143d0, &[int(0), peer_channel(channel)])
}

fn new_post(message: Vec<u8>, pts: i32) -> Vec<u8> {
    tl(0x62ba04d9, &[message, int(pts), int(1)])
}

fn delete_posts(channel: i64, ids: &[i32], pts: i32) -> Vec<u8> {
    let ids = list(&ids.iter().map(|id| int(*id)).collect::<Vec<_>>());
    tl(0xc32d5b12, &[long(channel), ids, int(pts), int(1)])
}

fn push(items: &[Vec<u8>]) -> Value {
    json!({"op":"push","wire":[hex(tl(
        0x74ae4240,
        &[list(items), list(&[]), list(&[]), int(1600), int(0)],
    ))]})
}

fn difference(others: &[Vec<u8>], extra: Value) -> Value {
    let state = tl(0xa56c2a3e, &[int(20), int(0), int(1800), int(0), int(0)]);
    let parts = [
        int(0),
        list(&[]),
        list(&[]),
        list(others),
        list(&[]),
        list(&[]),
        state,
    ];
    let mut step = json!({"op":"difference","wire":hex(tl(0xb78fca40, &parts))});
    for (key, value) in extra.as_object().unwrap() {
        step[key] = value.clone();
    }
    step
}

fn observe(queries: Value) -> Value {
    json!({"op":"observe","queries":queries})
}

fn posts() -> Value {
    observe(json!([{"kind":"messages","peer":"c:400"}]))
}

fn typing_cleared() -> Value {
    json!(["c:400 global c:400 none", "c:400 thread(1) c:400 none"])
}

fn resets() -> Value {
    observe(json!([{"kind":"resets"}]))
}

fn setup() -> Vec<Value> {
    let users = [hex(user(1001, "Ann"))];
    let chats = [
        hex(channel(400, "News", 1 << 5)),
        hex(channel(401, "Forum", 1 << 8 | 1 << 30)),
        hex(channel(402, "Third", 1 << 5)),
    ];
    vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":users,"chats":chats}),
        json!({"op":"include","peers":["c:400","c:401","c:402"]}),
        json!({"op":"channelState","peer":"c:400","pts":100}),
        json!({"op":"channelState","peer":"c:401","pts":200}),
    ]
}

fn run(replies: Value, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let mut all_steps = setup();
    let skip = all_steps.len();
    all_steps.extend(steps);
    let mut results = batch(
        "linked-syncmore_recovery",
        &[json!({"replies":replies,"steps":all_steps})],
    );
    let all = results.remove(0).as_array().unwrap().clone();
    all[skip..].to_vec()
}

#[test]
fn a_stored_carried_top_is_the_newest_message_the_notices_named() {
    let results = run(
        json!({}),
        vec![
            difference(
                &[
                    too_long(
                        400,
                        Some(150),
                        Some((20, 1700)),
                        Some(post(400, 20, 1700, "top")),
                    ),
                    too_long(
                        400,
                        Some(160),
                        Some((19, 1600)),
                        Some(post(400, 19, 1600, "old")),
                    ),
                    too_long(401, None, Some((7, 1650)), None),
                    topics_reordered(401),
                ],
                json!({"tops":"store","asyncResets":true}),
            ),
            posts(),
            resets(),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({"carriedTops":["c:400/0/20 1700"],"typing":typing_cleared()}),
            json!([[stored(20, 1700, "top")]]),
            json!([["c:400 150", "c:401 -"]]),
        ]
    );
}

#[test]
fn without_a_stored_top_a_reset_channel_sorts_at_the_named_date_or_not_at_all() {
    for (tops, minimum) in [("raise", json!(1700)), ("none", json!(null))] {
        let results = run(
            json!({}),
            vec![
                difference(
                    &[
                        too_long(
                            400,
                            None,
                            Some((20, 1700)),
                            Some(post(400, 20, 1700, "top")),
                        ),
                        too_long(400, None, Some((19, 1600)), None),
                    ],
                    json!({"tops":tops,"asyncResets":true}),
                ),
                posts(),
                resets(),
                observe(json!([{"kind":"inclusion","peer":"c:400"}])),
            ],
        );
        assert_eq!(
            results,
            vec![
                json!({}),
                json!([[]]),
                json!([["c:400 -"]]),
                json!([[0, null, minimum]]),
            ],
            "{tops}"
        );
    }
}

#[test]
fn a_carried_top_deleted_before_the_difference_is_interpreted_is_not_stored() {
    let results = run(
        json!({}),
        vec![
            push(&[delete_posts(400, &[20], 101)]),
            difference(
                &[too_long(400, None, None, Some(post(400, 20, 1700, "top")))],
                json!({"tops":"store","asyncResets":true}),
            ),
            posts(),
            resets(),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({"deleted":["c:400/0/20"]}),
            json!({}),
            json!([[]]),
            json!([["c:400 -"]]),
        ]
    );
}

#[test]
fn the_commit_rechecks_carried_tops_against_later_deletions_and_the_answers_age() {
    let carried = |extra: Value| {
        difference(
            &[too_long(400, None, None, Some(post(400, 20, 1700, "top")))],
            extra,
        )
    };
    let delete = push(&[delete_posts(400, &[20], 101)]);
    let kept = run(
        json!({}),
        vec![
            carried(json!({"tops":"store","asyncResets":true,"recheck":true})),
            posts(),
        ],
    );
    assert_eq!(
        kept,
        vec![
            json!({
                "newTops":["c:400/0/20"],
                "carriedTops":["c:400/0/20 1700"],
                "typing":typing_cleared(),
            }),
            json!([[stored(20, 1700, "top")]]),
        ]
    );
    for extra in [
        json!({"tops":"store","asyncResets":true,"recheck":true,"interleave":[delete]}),
        json!({"tops":"store","asyncResets":true,"recheck":true,"recheckAge":1000}),
    ] {
        let dropped = run(json!({}), vec![carried(extra.clone()), posts()]);
        assert_eq!(dropped, vec![json!({"newTops":[]}), json!([[]])], "{extra}");
    }
    let untouched = run(
        json!({}),
        vec![carried(
            json!({"tops":"none","asyncResets":true,"recheck":true}),
        )],
    );
    assert_eq!(untouched, vec![json!({"newTops":[]})]);
}

#[test]
fn a_channel_without_a_stored_peer_is_neither_reset_nor_polled_and_the_replay_is_refused() {
    let results = run(
        json!({}),
        vec![
            difference(&[delete_posts(999, &[1], 5)], json!({"asyncResets":true})),
            push(&[delete_posts(999, &[1], 5)]),
            resets(),
            observe(json!([{"kind":"payloads","method":DIFFERENCE}])),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({"rejected":true}),
            json!({"rejected":true}),
            json!([[]]),
            json!([[]]),
        ]
    );
}

#[test]
fn a_too_long_notice_for_a_channel_without_a_stored_peer_discards_the_whole_batch() {
    let results = run(
        json!({}),
        vec![
            difference(&[too_long(999, None, None, None)], json!({})),
            push(&[too_long(999, None, None, None)]),
            observe(json!([{"kind":"payloads","method":DIFFERENCE}])),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({"flags":["poll","discard"]}),
            json!({"flags":["poll","discard"]}),
            json!([[]]),
        ]
    );
}

#[test]
fn a_gap_in_a_difference_resets_the_channel_without_a_pts_hint() {
    let results = run(
        json!({}),
        vec![
            difference(
                &[new_post(post(400, 30, 1750, "gap"), 105)],
                json!({"asyncResets":true}),
            ),
            posts(),
            resets(),
        ],
    );
    assert_eq!(results, vec![json!({}), json!([[]]), json!([["c:400 -"]])]);
}

#[test]
fn a_polled_channel_the_account_can_no_longer_read_asks_for_another_poll() {
    let results = run(
        json!({DIFFERENCE: ["CHANNEL_PRIVATE"]}),
        vec![push(&[too_long(400, None, None, None)])],
    );
    assert_eq!(results, vec![json!({"flags":["poll"]})]);
}
