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

fn peer_chat(id: i64) -> Vec<u8> {
    tl(0x36c6019a, &[long(id)])
}

fn peer_channel(id: i64) -> Vec<u8> {
    tl(0xa2a5371e, &[long(id)])
}

fn user(id: i64, name: &str) -> Vec<u8> {
    tl(0xb1b8cc83, &[int(3), int(0), long(id), long(9), text(name)])
}

fn chat_group(id: i64, title: &str) -> Vec<u8> {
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
        &[
            int(0),
            int(story_id),
            int(1500),
            int(i32::MAX),
            photo_media(),
        ],
    );
    tl(
        0x68cb6283,
        &[int(1 << 0), peer_user(owner), int(story_id), story],
    )
}

fn ephemeral_msg(id: i32, from: i64, peer: Vec<u8>, body: &str, media: Vec<u8>) -> Vec<u8> {
    tl(
        0xfb9b5858,
        &[
            int((1 << 9) | (1 << 3)),
            int(id),
            peer_user(from),
            peer,
            long(1000),
            int(1500),
            text(body),
            media,
        ],
    )
}

fn upd_new_ephemeral(ephemeral: Vec<u8>) -> Vec<u8> {
    tl(0x20bcbba1, &[ephemeral])
}

fn upd_edit_ephemeral(ephemeral: Vec<u8>) -> Vec<u8> {
    tl(0x4bbb8f01, &[ephemeral])
}

fn upd_service_notif(inbox_date: i32, body: &str) -> Vec<u8> {
    tl(
        0xebe46819,
        &[
            int(1 << 1),
            int(inbox_date),
            text("AUTH_KEY_DROP"),
            text(body),
            tl(0x3ded6320, &[]),
            list(&[]),
        ],
    )
}

fn upd_chat_participants(chat_id: i64, version: i32) -> Vec<u8> {
    let parts = tl(0x3cbc93f8, &[long(chat_id), list(&[]), int(version)]);
    tl(0x7761198, &[parts])
}

fn upd_default_banned(peer: Vec<u8>, flags: i32) -> Vec<u8> {
    let rights = tl(0x9f120418, &[int(flags), int(0)]);
    tl(0x54c01850, &[peer, rights, int(2)])
}

fn upd_peer_blocked(peer: Vec<u8>, flags: i32) -> Vec<u8> {
    tl(0xebe07752, &[int(flags), peer])
}

fn upd_user_name(user_id: i64) -> Vec<u8> {
    let uname = tl(0xb4073647, &[int(1 << 1), text("ghost")]);
    tl(
        0xa7848924,
        &[long(user_id), text("A"), text("B"), list(&[uname])],
    )
}

fn upd_user_phone(user_id: i64) -> Vec<u8> {
    tl(0x5492a13, &[long(user_id), text("12345")])
}

fn upd_user_emoji(user_id: i64) -> Vec<u8> {
    let status = tl(0xe7ff068a, &[int(0), long(555)]);
    tl(0x28373599, &[long(user_id), status])
}

fn upd_peer_settings(peer: Vec<u8>, flags: i32) -> Vec<u8> {
    let settings = tl(0x2441c84b, &[int(flags)]);
    tl(0x6a7e7366, &[peer, settings])
}

fn upd_pending_join(peer: Vec<u8>, pending: i32) -> Vec<u8> {
    tl(0x7063c3db, &[peer, int(pending), list(&[])])
}

fn upd_bot_menu_button(bot_id: i64) -> Vec<u8> {
    tl(0x14b85813, &[long(bot_id), tl(0x4258c205, &[])])
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    batch("linked-z2_interp_peers", inputs)
}

#[test]
fn peer_message_bot_interpreter_paths() {
    let inputs = vec![
        json!({
            "case": "ephemeral_precached",
            "updates": [
                hex(upd_new_ephemeral(ephemeral_msg(1, 200, peer_user(200), "ep1", photo_media()))),
                hex(upd_new_ephemeral(ephemeral_msg(2, 200, peer_user(200), "ep2", story_media(200, 11)))),
                hex(upd_edit_ephemeral(ephemeral_msg(1, 200, peer_user(200), "ep1-e", photo_media()))),
                hex(upd_edit_ephemeral(ephemeral_msg(2, 200, peer_user(200), "ep2-e", story_media(200, 12))))
            ]
        }),
        json!({
            "case": "service_notif_existing_peer",
            "notifUser": hex(user(777000, "CustomNotif")),
            "updates": [
                hex(upd_service_notif(1600, "notice"))
            ]
        }),
        json!({
            "case": "peer_updates_and_bots_and_wallet",
            "users": [hex(user(201, "U1")), hex(user(202, "U2")), hex(user(203, "Bot"))],
            "chats": [
                hex(chat_group(301, "G1")),
                hex(chat_group(302, "G2")),
                hex(channel(401, "C1")),
                hex(channel(402, "C2"))
            ],
            "updates": [
                hex(upd_chat_participants(301, 4)),
                hex(upd_default_banned(peer_channel(450), 1 << 3)),
                hex(upd_peer_blocked(peer_user(201), 1 << 1)),
                hex(upd_user_name(999)),
                hex(upd_user_phone(999)),
                hex(upd_user_emoji(999)),
                hex(upd_peer_settings(peer_user(202), 1 << 0)),
                hex(upd_peer_settings(peer_chat(301), 1 << 0)),
                hex(upd_peer_settings(peer_channel(401), 1 << 0)),
                hex(upd_pending_join(peer_chat(302), 3)),
                hex(upd_pending_join(peer_channel(402), 5)),
                hex(upd_bot_menu_button(203)),
                hex(upd_bot_menu_button(202))
            ]
        }),
    ];

    let got = run(&inputs);
    assert_eq!(
        got[0],
        json!({
            "added": 2,
            "edited": 2,
            "preResources": 2,
            "preStories": 2
        })
    );
    assert_eq!(
        got[1],
        json!({
            "keptFirstName": "CustomNotif"
        })
    );
    assert_eq!(
        got[2],
        json!({
            "commBanned": 8,
            "uBlocked": true,
            "uSettings": 2,
            "gSettings": 2,
            "cSettings": 2,
            "gPending": 3,
            "cPending": 5,
            "gPartsVersion": 4,
            "botHasInfo": false,
            "walletUpdates": 0
        })
    );
}
