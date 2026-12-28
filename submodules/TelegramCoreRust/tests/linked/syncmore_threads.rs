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

fn peer_user(id: i64) -> Vec<u8> {
    tl(0x59511722, &[long(id)])
}

fn peer_channel(id: i64) -> Vec<u8> {
    tl(0xa2a5371e, &[long(id)])
}

fn user(id: i64, name: &str) -> Vec<u8> {
    tl(0xb1b8cc83, &[int(3), int(0), long(id), long(9), text(name)])
}

fn channel(id: i64, title: &str, flags: i32, flags2: i32) -> Vec<u8> {
    tl(
        0x7ad15240,
        &[
            int(1 << 13 | flags),
            int(flags2),
            long(id),
            long(7),
            text(title),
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
            peer_channel(400),
            int(1500),
            text("post"),
        ],
    )
}

fn topic_message(id: i32) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(1 << 8 | 1 << 3),
            int(0),
            int(id),
            peer_user(1001),
            peer_channel(401),
            tl(0xddb5ab75, &[int(1 << 3 | 1 << 4), int(7)]),
            int(1500),
            text("topic"),
        ],
    )
}

fn direct_message(id: i32) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(1 << 8 | 1 << 28),
            int(0),
            int(id),
            peer_user(1001),
            peer_channel(402),
            peer_user(1001),
            int(1500),
            text("direct"),
        ],
    )
}

fn discussion_inbox(top: i32, max: i32, post: Option<i32>) -> Vec<u8> {
    let mut parts = vec![int(post.is_some() as i32), long(401), int(top), int(max)];
    if let Some(id) = post {
        parts.push(long(400));
        parts.push(int(id));
    }
    tl(0xd6b19546, &parts)
}

fn discussion_outbox(top: i32, max: i32) -> Vec<u8> {
    tl(0x695c9e7c, &[long(401), int(top), int(max)])
}

fn retitle(topic: i32, title: &str) -> Vec<u8> {
    tl(
        0x2366665c,
        &[int(1), peer_channel(401), int(topic), text(title)],
    )
}

fn no_paid_exception(saved: i64, free: bool) -> Vec<u8> {
    tl(0x9f812b08, &[int(free as i32), long(402), peer_user(saved)])
}

fn read_feed(date: i32, id: i32) -> Vec<u8> {
    let position = tl(0x5059dc73, &[int(date), peer_channel(400), int(id)]);
    tl(0x74585fb1, &[int(0), int(0), position])
}

fn feed_settings(flags: i32, folders: &[i32], language: &str, keep: &[&str]) -> Vec<u8> {
    let folders = list(&folders.iter().map(|id| int(*id)).collect::<Vec<_>>());
    let mut parts = vec![int(flags), folders];
    if flags & 1 << 2 != 0 {
        parts.push(text(language));
    }
    if flags & 1 << 3 != 0 {
        parts.push(list(
            &keep.iter().map(|code| text(code)).collect::<Vec<_>>(),
        ));
    }
    tl(0xb61725ae, &[tl(0x721251fe, &parts)])
}

fn too_long_notice(channel: i64) -> Vec<u8> {
    tl(0x54dec275, &[int(0), long(channel)])
}

fn delete_posts(channel: i64) -> Vec<u8> {
    tl(
        0xc32d5b12,
        &[long(channel), list(&[int(1)]), int(5), int(1)],
    )
}

fn push(items: &[Vec<u8>]) -> Value {
    json!({"op":"push","wire":[hex(tl(
        0x74ae4240,
        &[list(items), list(&[]), list(&[]), int(1600), int(0)],
    ))]})
}

fn state_object() -> Vec<u8> {
    tl(0xa56c2a3e, &[int(20), int(0), int(1800), int(0), int(0)])
}

fn dialog(read_inbox: i32, read_outbox: i32, top: i32, unread: i32) -> Vec<u8> {
    tl(
        0xfc89f7f3,
        &[
            int(1),
            peer_channel(400),
            int(top),
            int(read_inbox),
            int(read_outbox),
            int(unread),
            int(0),
            int(0),
            int(0),
            tl(0x99622c0c, &[int(0)]),
            int(150),
        ],
    )
}

fn news() -> Vec<u8> {
    channel(400, "News", 1 << 5, 0)
}

fn observe(queries: Value) -> Value {
    json!({"op":"observe","queries":queries})
}

fn thread(peer: &str, id: i64) -> Value {
    observe(json!([{"kind":"thread","peer":peer,"thread":id}]))
}

fn counters(result: &Value) -> Value {
    let data = &result[0];
    json!([
        data["unread"],
        data["maxIn"],
        data["maxKnown"],
        data["maxOut"]
    ])
}

fn seed_thread(peer: &str, id: i64, value: [i32; 4]) -> Value {
    json!({"op":"thread","peer":peer,"thread":id,"value":value})
}

fn run(replies: Value, steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let users = [hex(user(1001, "Ann")), hex(user(1002, "Bea"))];
    let chats = [
        hex(news()),
        hex(channel(401, "Forum", 1 << 8 | 1 << 30, 0)),
        hex(channel(402, "Direct", 1 << 8, 1 << 17)),
    ];
    let mut all_steps = vec![
        json!({"op":"state","value":[10,0,1000,0]}),
        json!({"op":"peers","users":users,"chats":chats}),
        json!({"op":"include","peers":["c:400","c:401","c:402"]}),
        json!({"op":"channelState","peer":"c:400","pts":100}),
        json!({"op":"channelState","peer":"c:401","pts":200}),
        json!({"op":"channelState","peer":"c:402","pts":300}),
    ];
    let skip = all_steps.len();
    all_steps.extend(steps);
    let mut results = batch(
        "linked-syncmore_threads",
        &[json!({"replies":replies,"steps":all_steps})],
    );
    let all = results.remove(0).as_array().unwrap().clone();
    all[skip..].to_vec()
}

#[test]
fn a_batch_reports_the_highest_read_of_each_thread_whatever_the_order() {
    let results = run(
        json!({}),
        vec![push(&[
            discussion_inbox(7, 10, None),
            discussion_inbox(7, 12, None),
            discussion_inbox(7, 11, None),
            discussion_outbox(7, 20),
            discussion_outbox(7, 25),
            discussion_outbox(7, 22),
        ])],
    );
    assert_eq!(
        results,
        vec![json!({"threadReadIn":["c:401 7 12"],"threadReadOut":["c:401 7 25"]})]
    );
}

#[test]
fn reading_up_to_a_topics_top_clears_its_count_only_without_a_hole_under_the_top() {
    for (stored_from, closed, unread) in [(5, false, 7), (20, false, 8), (20, true, 0)] {
        let mut stored: Vec<String> = (20..23).map(|id| hex(topic_message(id))).collect();
        if stored_from == 5 {
            stored.push(hex(topic_message(5)));
        }
        let mut steps = vec![
            json!({"op":"messages","forum":true,"wire":stored}),
            seed_thread("c:401", 7, [10, 5, 5, 0]),
        ];
        if closed {
            steps.push(json!({"op":"closeThread","peer":"c:401","thread":7}));
        }
        steps.push(push(&[discussion_inbox(7, 22, None)]));
        steps.push(thread("c:401", 7));
        let results = run(json!({}), steps);
        assert_eq!(
            counters(results.last().unwrap()),
            json!([unread, 22, 22, 0]),
            "stored from {stored_from}, closed {closed}"
        );
    }
}

#[test]
fn a_discussion_read_leaves_a_post_without_a_comment_counter_as_it_was() {
    let posts = observe(json!([{"kind":"messages","peer":"c:400"}]));
    let results = run(
        json!({}),
        vec![
            json!({"op":"messages","wire":[hex(post(30))]}),
            posts.clone(),
            push(&[discussion_inbox(7, 9, Some(30))]),
            posts,
        ],
    );
    assert_eq!(results[2], json!({"threadReadIn":["c:401 7 9"]}));
    assert_eq!(results[1], results[3]);
    assert_eq!(
        results[3],
        json!([[{"id":"0/30","date":1500,"flags":68,"text":"post","author":"c:400","thread":1,"attrs":["entities:"]}]])
    );
}

#[test]
fn an_edit_of_a_topic_with_no_stored_info_creates_none() {
    let results = run(
        json!({}),
        vec![
            json!({"op":"messages","forum":true,"wire":[hex(topic_message(20))]}),
            seed_thread("c:401", 7, [0, 0, 0, 0]),
            push(&[retitle(7, "Seen"), retitle(9, "Unseen")]),
            thread("c:401", 7),
            thread("c:401", 9),
        ],
    );
    assert_eq!(results[3][0]["title"], json!("Seen"));
    assert_eq!(results[4], json!([null]));
}

#[test]
fn a_paid_message_exception_is_kept_on_a_stored_direct_message_thread_only() {
    let results = run(
        json!({}),
        vec![
            json!({"op":"messages","wire":[hex(direct_message(40))]}),
            seed_thread("c:402", 1001, [0, 0, 0, 0]),
            push(&[no_paid_exception(1001, true), no_paid_exception(1002, true)]),
            thread("c:402", 1001),
            thread("c:402", 1002),
            push(&[no_paid_exception(1001, false)]),
            thread("c:402", 1001),
        ],
    );
    assert_eq!(results[3][0]["feeRemoved"], json!(true));
    assert_eq!(results[4], json!([null]));
    assert_eq!(results[6][0]["feeRemoved"], json!(false));
}

#[test]
fn a_too_long_poll_keeps_the_stored_unread_mark_and_a_local_read_ahead_of_the_server() {
    for (server_read, expected) in [
        (5, json!([[0, 10, 15, 40, 0, true]])),
        (20, json!([[0, 20, 15, 40, 3, true]])),
    ] {
        let answer = tl(
            0x15b37781,
            &[
                int(1),
                dialog(server_read, 15, 40, 3),
                list(&[]),
                list(&[news()]),
                list(&[]),
            ],
        );
        let results = run(
            json!({"updates.getChannelDifference":[hex(answer)]}),
            vec![
                json!({"op":"readState","peer":"c:400","value":[10,0,10,0,1]}),
                json!({"op":"poll","peer":"c:400"}),
                observe(json!([{"kind":"readState","peer":"c:400"}])),
            ],
        );
        assert_eq!(results[1]["poll"], json!("applied"));
        assert_eq!(results[2], json!([expected]), "server {server_read}");
    }
}

#[test]
fn a_feed_read_mark_only_moves_forward_and_feed_settings_are_saved_as_sent() {
    let feed = json!({"op":"feed","filter":0});
    let results = run(
        json!({}),
        vec![
            feed.clone(),
            push(&[read_feed(1500, 10)]),
            push(&[read_feed(1400, 50)]),
            push(&[read_feed(1500, 9)]),
            feed.clone(),
            push(&[
                read_feed(1500, 11),
                feed_settings(1 | 1 << 2 | 1 << 3 | 1 << 4, &[2, 5], "en", &["ru"]),
            ]),
            feed.clone(),
            push(&[feed_settings(1 << 1 | 1 << 2, &[], "", &[])]),
            feed.clone(),
            json!({"op":"feed","filter":1}),
        ],
    );
    let saved = json!([true, false, [2, 5], "en", ["ru"]]);
    let replaced = json!([false, true, [], "-", []]);
    assert_eq!(results[0], json!([null, null]));
    assert_eq!(results[4], json!([[1500, 400, 10], null]));
    assert_eq!(results[6], json!([[1500, 400, 11], saved]));
    assert_eq!(results[8], json!([[1500, 400, 11], replaced]));
    assert_eq!(results[9], json!([null, replaced]));
}

#[test]
fn a_refused_difference_records_the_channels_it_reset_inline_for_the_next_poll() {
    let parts = [
        int(0),
        list(&[]),
        list(&[]),
        list(&[delete_posts(999), too_long_notice(400)]),
        list(&[]),
        list(&[]),
        state_object(),
    ];
    let difference = hex(tl(0xb78fca40, &parts));
    let dialogs = tl(
        0xa749f3e5,
        &[
            int(0),
            list(&[dialog(0, 0, 0, 0)]),
            list(&[]),
            list(&[news()]),
            list(&[]),
            state_object(),
        ],
    );
    let results = run(
        json!({"messages.getPeerDialogs":[hex(dialogs)]}),
        vec![
            json!({"op":"answer","wire":difference,"policy":"extension"}),
            observe(json!([{"kind":"invalidated"},{"kind":"channelState","peer":"c:400"}])),
        ],
    );
    assert_eq!(
        results,
        vec![
            json!({"reads":1,"outcome":"rejected"}),
            json!([["c:400 - 0"], [100, null, null]]),
        ]
    );
}
