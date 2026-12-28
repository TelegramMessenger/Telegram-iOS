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

fn channel(id: i64, title: &str, flags: i32) -> Vec<u8> {
    tl(
        0x7ad15240,
        &[
            int((1 << 13) | flags),
            int(0),
            long(id),
            long(7),
            text(title),
            tl(0x37c1011c, &[]),
            int(100),
        ],
    )
}

fn doc_out_msg(id: i32, peer: i64) -> Vec<u8> {
    let attr = tl(0x15590068, &[text("doc.txt")]);
    let doc = tl(
        0x8fd4c4d8,
        &[
            int(0),
            long(5001),
            long(5002),
            text("ref"),
            int(1500),
            text("text/plain"),
            long(12),
            int(2),
            list(&[attr]),
        ],
    );
    let media = tl(0x52d8ccd9, &[int(1 << 0), doc]);
    tl(
        0xf901a47e,
        &[
            int((1 << 1) | (1 << 8) | (1 << 9)),
            int(0),
            int(id),
            peer_user(1000),
            peer_user(peer),
            int(1511),
            text(""),
            media,
        ],
    )
}

fn poll_results_unseen() -> Vec<u8> {
    let voter = tl(0x3645230a, &[int(1 << 2), text("a"), int(1), list(&[])]);
    tl(
        0xba7bb15e,
        &[int((1 << 6) | (1 << 1) | (1 << 2)), list(&[voter]), int(1)],
    )
}

fn reaction_emoji(emoticon: &str) -> Vec<u8> {
    tl(0x1b2286b8, &[text(emoticon)])
}

fn reactions_unseen(peer: i64) -> Vec<u8> {
    let count = tl(0xa3d1cb80, &[int(0), reaction_emoji("❤️"), int(1)]);
    let recent = tl(
        0x8c79b63c,
        &[
            int(1 << 1),
            peer_user(peer),
            int(1520),
            reaction_emoji("❤️"),
        ],
    );
    tl(0xa339f0b, &[int(1 << 1), list(&[count]), list(&[recent])])
}

fn extended_full_photo() -> Vec<u8> {
    let size = tl(0x21e1ad6, &[text("m"), int(10), int(10), text("ab")]);
    let photo = tl(
        0xfb197a65,
        &[
            int(0),
            long(801),
            long(802),
            text("ref"),
            int(1500),
            list(&[size]),
            int(2),
        ],
    );
    let media = tl(0xe216eb63, &[int(1 << 0), photo]);
    tl(0xee479c64, &[media])
}

fn secret_decrypted_msg(random_id: i64, body: &str) -> Vec<u8> {
    tl(
        0x1f814f1f,
        &[
            long(random_id),
            text("rnd"),
            text(body),
            tl(0x089f5c4a, &[]),
        ],
    )
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    batch("linked-z2_replay_messages", inputs)
}

#[test]
fn replay_messages_finalize_typing_stories() {
    let inputs = vec![
        json!({
            "case": "messages_actions_and_threads",
            "users": [hex(user(201, "U1")), hex(user(202, "U2")), hex(user(203, "U3"))],
            "chats": [
                hex(chat_group(301, "G1")),
                hex(channel(400, "Forum", (1 << 8) | (1 << 30))),
                hex(channel(401, "NoFwd", (1 << 5) | (1 << 27)))
            ],
            "docMsg": hex(doc_out_msg(36, 201))
        }),
        json!({
            "case": "poll_reactions_extended_pending",
            "users": [hex(user(201, "U1"))],
            "pollResults": hex(poll_results_unseen()),
            "reactions": hex(reactions_unseen(201)),
            "extended": hex(extended_full_photo())
        }),
        json!({
            "case": "secret_wallet_drafts_typing_stories",
            "users": [hex(user(200, "U0")), hex(user(204, "U4")), hex(user(205, "U5"))],
            "decryptedPayload": hex(secret_decrypted_msg(9001, "secret-hi")),
            "reaction": hex(reaction_emoji("❤️"))
        }),
    ];

    let got = run(&inputs);
    assert_eq!(
        got[0],
        json!({
            "threadMaxKnown": 20,
            "threadUnread": 1,
            "u202HasWp": true,
            "g301HasCached": false,
            "u203HasCached": false,
            "s601HasCached": false,
            "draftEnded": true
        })
    );
    assert_eq!(
        got[1],
        json!({
            "pollHasUnseen": false,
            "r1HasUnseen": false,
            "r2HasUnseen": false,
            "invFwdSig": "sig",
            "invMediaCount": 1
        })
    );
    assert_eq!(
        got[2],
        json!({
            "walletCreated": true,
            "secretGroup": 0,
            "secretAddedCount": 1,
            "secretTypingCleared": true,
            "u205Recording": true,
            "draftText": "v2",
            "storyNeedsRefresh": true,
            "storyKeptPending": true
        })
    );
}
