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
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn peer_user(id: i64) -> Vec<u8> {
    tl(0x59511722, &[long(id)])
}

fn user(id: i64, name: &str, flags: i32, flags2: i32, bot_ver: Option<i32>) -> Vec<u8> {
    let mut f = 3 | flags;
    if bot_ver.is_some() {
        f |= 1 << 14;
    }
    let mut parts = vec![int(f), int(flags2), long(id), long(9), text(name)];
    if let Some(v) = bot_ver {
        parts.push(int(v));
    }
    tl(0xb1b8cc83, &parts)
}

fn chat_left_group(id: i64, title: &str) -> Vec<u8> {
    tl(
        0x41cbf256,
        &[
            int(1 << 2),
            long(id),
            text(title),
            tl(0x37c1011c, &[]),
            int(2),
            int(100),
            int(1),
        ],
    )
}

fn channel(id: i64, title: &str, flags: i32, flags2: i32, linked_comm: Option<i64>) -> Vec<u8> {
    let mut f2 = flags2;
    if linked_comm.is_some() {
        f2 |= 1 << 20;
    }
    let mut parts = vec![
        int((1 << 13) | flags),
        int(f2),
        long(id),
        long(7),
        text(title),
        tl(0x37c1011c, &[]),
        int(100),
    ];
    if let Some(cid) = linked_comm {
        parts.push(long(cid));
    }
    tl(0x7ad15240, &parts)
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

fn story_item(id: i32) -> Vec<u8> {
    tl(
        0x53a1f8f1,
        &[int(0), int(id), int(1500), int(i32::MAX), photo_media()],
    )
}

fn story_deleted(id: i32) -> Vec<u8> {
    tl(0x51e6ee4f, &[int(id)])
}

fn dialog_filter(id: i32, title: &str) -> Vec<u8> {
    let title_twe = tl(0x751f3146, &[text(title), list(&[])]);
    tl(
        0xaa472651,
        &[
            int(1 << 0),
            int(id),
            title_twe,
            list(&[]),
            list(&[]),
            list(&[]),
        ],
    )
}

fn bot_topic_msg(id: i32, bot_id: i64, topic_id: i32, body: &str) -> Vec<u8> {
    let reply = tl(0xddb5ab75, &[int((1 << 3) | (1 << 4)), int(topic_id)]);
    tl(
        0xf901a47e,
        &[
            int((1 << 8) | (1 << 3)),
            int(0),
            int(id),
            peer_user(bot_id),
            peer_user(bot_id),
            reply,
            int(1500),
            text(body),
        ],
    )
}

fn upd_edit_chan(message: Vec<u8>, pts: i32, pts_count: i32) -> Vec<u8> {
    tl(0x1b3f4df7, &[message, int(pts), int(pts_count)])
}

fn chan_diff(pts: i32, new_msgs: &[Vec<u8>], other_updates: &[Vec<u8>]) -> Vec<u8> {
    tl(
        0xd29de13d,
        &[
            int(1 << 0),
            int(pts),
            list(new_msgs),
            list(other_updates),
            list(&[]),
            list(&[]),
        ],
    )
}

fn diff_empty(date: i32, seq: i32) -> Vec<u8> {
    tl(0x5d75a138, &[int(date), int(seq)])
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    batch("linked-z2_replay_state", inputs)
}

#[test]
fn replay_state_prepass_chatlist_polling_and_policy() {
    let bot_forum = user(250, "ForumBot", 0, 1 << 16, Some(1));
    let inputs = vec![
        json!({
            "case": "prepass_and_carried_tops",
            "story": hex(story_item(7)),
            "deletedStory": hex(story_deleted(7))
        }),
        json!({
            "case": "chatlist_filters_and_inclusion",
            "channel": hex(channel(400, "Ch", 1 << 5, 0, None)),
            "leftGroup": hex(chat_left_group(302, "LeftG")),
            "filter3": hex(dialog_filter(3, "Three")),
            "filter3Updated": hex(dialog_filter(3, "ThreeNew")),
            "filter4": hex(dialog_filter(4, "Four")),
            "filter2": hex(dialog_filter(2, "Two"))
        }),
        json!({
            "case": "threads_settings_peers_readstates_stateadvance_verify",
            "botForum": hex(bot_forum.clone()),
            "selfUser": hex(user(1000, "Me", 1 << 10, 0, None)),
            "verifyChan": hex(channel(400, "VerifyCh", 1 << 5, 0, None))
        }),
        json!({
            "case": "channel_polling_and_snapshot",
            "botForum": hex(bot_forum),
            "linkedChan": hex(channel(460, "Linked", 1 << 5, 0, Some(450))),
            "notIncChan": hex(channel(405, "NotInc", 1 << 5, 0, None)),
            "chanDiff": hex(chan_diff(
                15,
                &[bot_topic_msg(21, 250, 10, "new-bot-topic")],
                &[upd_edit_chan(bot_topic_msg(21, 250, 10, "edit-bot-topic"), 15, 1)]
            ))
        }),
        json!({
            "case": "diff_policy_and_slow_replayer",
            "diffEmpty": hex(diff_empty(1600, 1))
        }),
    ];

    let got = run(&inputs);
    assert_eq!(
        got[0],
        json!({
            "incomingCarriedCount": 0,
            "recheckedTopsCount": 1,
            "activeStoryCount": 0,
            "storedStoryEmpty": true,
            "holeIds": ["3/13"],
            "activityCount": 0,
            "readMark": 20
        })
    );
    assert_eq!(
        got[1],
        json!({
            "orderedIds": [2, 3, 4],
            "finalFilters": [2, 3],
            "restoredMin": 100,
            "excludedGroup": true
        })
    );
    assert_eq!(
        got[2],
        json!({
            "botThreadOut": 25,
            "botConnCount": 1,
            "isPremiumUpdated": true,
            "c406Pts": 0,
            "c406Sync": 15,
            "globalPrivEnabled": false,
            "rejected": true,
            "rejectionReason": "channel:[400]",
            "accNilMatch": false,
            "chNilMatch": false
        })
    );
    assert_eq!(
        got[3],
        json!({
            "pollNotIncHasInfo": false,
            "snapLinkedHasInfo": true,
            "snapCommHasInfo": false,
            "snapU201ReadMax": false,
            "addCount": 1,
            "editCount": 1
        })
    );
    assert_eq!(
        got[4],
        json!({
            "noTlNil": true,
            "gotEmpty": true,
            "slowReplayed": true
        })
    );
}
