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
    list(&values.iter().map(|v| int(*v)).collect::<Vec<_>>())
}

fn hex(bytes: Vec<u8>) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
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

fn channel(id: i64, title: &str) -> Vec<u8> {
    tl(
        0x7ad15240,
        &[
            int((1 << 13) | (1 << 5)),
            int(0),
            long(id),
            long(7),
            text(title),
            tl(0x37c1011c, &[]),
            int(100),
        ],
    )
}

fn photo_media() -> Vec<u8> {
    let size = tl(0x21e1ad6, &[text("m"), int(10), int(10), text("ab")]);
    let photo = tl(
        0xfb197a65,
        &[
            int(0),
            long(701),
            long(702),
            text("ref"),
            int(1500),
            list(&[size]),
            int(2),
        ],
    );
    tl(0xe216eb63, &[int(1 << 0), photo])
}

fn story_media(owner: i64, story_id: i32) -> Vec<u8> {
    let story = tl(
        0x53a1f8f1,
        &[int(0), int(story_id), int(1500), int(999999), photo_media()],
    );
    tl(
        0x68cb6283,
        &[int(1 << 0), peer_user(owner), int(story_id), story],
    )
}

fn msg(id: i32, from: i64, peer: Vec<u8>, body: &str, media: Option<Vec<u8>>) -> Vec<u8> {
    let mut flags = 1 << 8;
    if media.is_some() {
        flags |= 1 << 9;
    }
    let mut parts = vec![
        int(flags),
        int(0),
        int(id),
        peer_user(from),
        peer,
        int(1500),
        text(body),
    ];
    if let Some(m) = media {
        parts.push(m);
    }
    tl(0xf901a47e, &parts)
}

fn msg_empty(id: i32, peer: Option<Vec<u8>>) -> Vec<u8> {
    match peer {
        Some(p) => tl(0x90a6ca84, &[int(1 << 0), int(id), p]),
        None => tl(0x90a6ca84, &[int(0), int(id)]),
    }
}

fn upd_chan_too_long_with_msg(channel_id: i64, pts: i32, last_msg: Vec<u8>) -> Vec<u8> {
    tl(
        0x54dec275,
        &[
            int((1 << 0) | (1 << 2)),
            long(channel_id),
            int(pts),
            last_msg,
        ],
    )
}

fn upd_del_chan(channel_id: i64, ids: &[i32], pts: i32, pts_count: i32) -> Vec<u8> {
    tl(
        0xc32d5b12,
        &[long(channel_id), ints(ids), int(pts), int(pts_count)],
    )
}

fn upd_edit_chan(message: Vec<u8>, pts: i32, pts_count: i32) -> Vec<u8> {
    tl(0x1b3f4df7, &[message, int(pts), int(pts_count)])
}

fn upd_new_chan(message: Vec<u8>, pts: i32, pts_count: i32) -> Vec<u8> {
    tl(0x62ba04d9, &[message, int(pts), int(pts_count)])
}

fn upd_chan_webpage(channel_id: i64, wp: Vec<u8>, pts: i32, pts_count: i32) -> Vec<u8> {
    tl(
        0x2f2ba99f,
        &[long(channel_id), wp, int(pts), int(pts_count)],
    )
}

fn upd_pin_chan(channel_id: i64, pinned: bool, ids: &[i32], pts: i32, pts_count: i32) -> Vec<u8> {
    let flags = if pinned { 1 << 0 } else { 0 };
    tl(
        0x5bb98608,
        &[
            int(flags),
            long(channel_id),
            ints(ids),
            int(pts),
            int(pts_count),
        ],
    )
}

fn upd_chan_avail(channel_id: i64, min_id: i32) -> Vec<u8> {
    tl(0xb23fc698, &[long(channel_id), int(min_id)])
}

fn upd_edit_topic(peer: Vec<u8>, topic_id: i32, title: &str) -> Vec<u8> {
    tl(0x2366665c, &[int(1 << 0), peer, int(topic_id), text(title)])
}

fn upd_webpage(wp: Vec<u8>, pts: i32, pts_count: i32) -> Vec<u8> {
    tl(0x7f891213, &[wp, int(pts), int(pts_count)])
}

fn wp_pending(id: i64, date: i32) -> Vec<u8> {
    tl(0xb0d13e47, &[int(0), long(id), int(date)])
}

fn upd_new_encrypted(random_id: i64, chat_id: i32, qts: i32) -> Vec<u8> {
    let enc = tl(
        0xed18c118,
        &[
            long(random_id),
            int(chat_id),
            int(1500),
            text("enc"),
            tl(0xc21f497e, &[]),
        ],
    );
    tl(0x12bcbd9a, &[enc, int(qts)])
}

fn updates_box(items: &[Vec<u8>], date: i32, seq: i32) -> Vec<u8> {
    tl(
        0x74ae4240,
        &[list(items), list(&[]), list(&[]), int(date), int(seq)],
    )
}

fn chan_diff_empty(pts: i32) -> Vec<u8> {
    tl(0x3e11affb, &[int(1 << 0), int(pts)])
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    batch("linked-z2_interp_channels", inputs)
}

#[test]
fn channel_interpreter_and_sequencing() {
    let inputs = vec![
        json!({
            "case": "updates_direct",
            "users": [hex(user(200, "U"))],
            "chats": [hex(channel(400, "C0")), hex(channel(401, "C1")), hex(channel(402, "C2"))],
            "statePeers": ["u:200", "c:400", "c:401", "c:402"],
            "channelPts": {"c:400": 10},
            "redact": false,
            "replies": {
                "updates.getChannelDifference": [
                    hex(chan_diff_empty(20)),
                    hex(chan_diff_empty(20))
                ]
            },
            "updates": [
                hex(upd_new_chan(msg(1, 200, peer_channel(400), "old-msg", None), 9, 1)),
                hex(upd_new_chan(msg(2, 200, peer_channel(400), "photo", Some(photo_media())), 11, 1)),
                hex(upd_new_chan(msg(3, 200, peer_channel(400), "story", Some(story_media(200, 5))), 12, 1)),
                hex(upd_edit_chan(msg(2, 200, peer_channel(400), "photo-e", Some(photo_media())), 13, 1)),
                hex(upd_edit_chan(msg(3, 200, peer_channel(400), "story-e", Some(story_media(200, 6))), 14, 1)),
                hex(upd_chan_webpage(400, wp_pending(88, 1600), 15, 1)),
                hex(upd_edit_chan(msg_empty(99, Some(peer_channel(400))), 16, 1)),
                hex(upd_chan_avail(400, 1)),
                hex(upd_chan_avail(400, 2)),
                hex(upd_new_chan(msg_empty(77, None), 1, 1)),
                hex(upd_edit_chan(msg_empty(78, None), 1, 1)),
                hex(upd_edit_topic(peer_user(200), 5, "BotTopic")),
                hex(upd_edit_chan(msg(1, 200, peer_channel(401), "unk-e", None), 5, 1)),
                hex(upd_chan_webpage(401, wp_pending(89, 1600), 6, 1)),
                hex(upd_pin_chan(402, true, &[1], 5, 1))
            ]
        }),
        json!({
            "case": "updates_direct",
            "chats": [hex(channel(410, "G1")), hex(channel(411, "G2")), hex(channel(412, "G3")), hex(channel(413, "G4"))],
            "statePeers": ["c:410", "c:411", "c:412", "c:413"],
            "channelPts": {"c:410": 10, "c:411": 10, "c:412": 10, "c:413": 10},
            "replies": {
                "updates.getChannelDifference": [
                    hex(chan_diff_empty(30)),
                    hex(chan_diff_empty(30)),
                    hex(chan_diff_empty(30)),
                    hex(chan_diff_empty(30))
                ]
            },
            "updates": [
                hex(upd_del_chan(410, &[1], 20, 1)),
                hex(upd_edit_chan(msg(1, 200, peer_channel(411), "gap-e", None), 20, 1)),
                hex(upd_pin_chan(412, true, &[1], 20, 1)),
                hex(upd_chan_too_long_with_msg(413, 25, msg(50, 777, peer_channel(413), "missing-peer", None)))
            ]
        }),
        json!({
            "case": "updates_direct",
            "chats": [hex(channel(420, "SortTest")), hex(channel(421, "WebFirst"))],
            "statePeers": ["c:420", "c:421"],
            "channelPts": {"c:420": 10, "c:421": 10},
            "updates": [
                hex(upd_chan_avail(420, 3)),
                hex(upd_chan_webpage(420, wp_pending(90, 1600), 11, 1)),
                hex(upd_chan_avail(420, 4)),
                hex(upd_chan_webpage(421, wp_pending(92, 1600), 11, 1))
            ]
        }),
        json!({
            "case": "groups",
            "pts": 10,
            "qts": 5,
            "seq": 1,
            "wire": [
                hex(updates_box(
                    &[
                        upd_webpage(wp_pending(91, 1700), 8, 1),
                        upd_new_encrypted(1001, 55, 4),
                        upd_new_encrypted(1002, 55, 6),
                        upd_new_encrypted(1003, 55, 9),
                        upd_new_encrypted(1004, 55, 10)
                    ],
                    1500,
                    0
                ))
            ]
        }),
    ];

    let got = run(&inputs);
    let mut got0_ops: Vec<String> = serde_json::from_value(got[0]["ops"].clone()).unwrap();
    got0_ops.sort();
    assert_eq!(
        got0_ops,
        vec![
            "add:1",
            "add:1",
            "avail:400/1",
            "avail:400/2",
            "chpts:400=11",
            "chpts:400=12",
            "chpts:400=13",
            "chpts:400=14",
            "chpts:400=15",
            "chpts:401=20",
            "chpts:402=20",
            "edit:400/2",
            "edit:400/3",
            "media:88:true",
            "topic:200/5",
        ]
    );
    assert_eq!(got[0]["preResources"], json!(2));
    assert_eq!(got[0]["preStories"], json!(2));
    assert_eq!(got[0]["incomplete"], json!(false));
    assert_eq!(got[0]["shouldPoll"], json!(false));
    assert_eq!(got[0]["inlineResets"], json!([]));
    assert_eq!(got[0]["asyncResets"], json!([]));
    assert_eq!(got[0]["statePts"], json!(10));
    assert_eq!(got[0]["stateQts"], json!(5));
    let mut got1_ops: Vec<String> = serde_json::from_value(got[1]["ops"].clone()).unwrap();
    got1_ops.sort();
    assert_eq!(
        got1_ops,
        vec![
            "chpts:410=30",
            "chpts:411=30",
            "chpts:412=30",
            "chpts:413=30"
        ]
    );
    assert_eq!(got[1]["incomplete"], json!(false));
    assert_eq!(got[1]["asyncResets"], json!([]));
    let mut got2_ops: Vec<String> = serde_json::from_value(got[2]["ops"].clone()).unwrap();
    got2_ops.sort();
    assert_eq!(
        got2_ops,
        vec![
            "avail:420/3",
            "avail:420/4",
            "chpts:420=11",
            "chpts:421=11",
            "media:90:true",
            "media:92:true"
        ]
    );
    assert_eq!(
        got[3],
        json!({
            "ops": ["state:10/6/1", "media:91:true", "secret:1"],
            "preResources": 0,
            "preStories": 0,
            "incomplete": true,
            "shouldPoll": false,
            "inlineResets": [],
            "statePts": 10,
            "stateQts": 6
        })
    );
}
