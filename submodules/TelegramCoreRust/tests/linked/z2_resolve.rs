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

fn channel(id: i64, title: &str, flags: i32, flags2: i32) -> Vec<u8> {
    tl(
        0x7ad15240,
        &[
            int((1 << 13) | flags),
            int(flags2),
            long(id),
            long(7),
            text(title),
            tl(0x37c1011c, &[]),
            int(100),
        ],
    )
}

fn msg(id: i32, from: i64, peer: Vec<u8>, body: &str) -> Vec<u8> {
    tl(
        0xf901a47e,
        &[
            int(1 << 8),
            int(0),
            int(id),
            peer_user(from),
            peer,
            int(1500),
            text(body),
        ],
    )
}

fn messages_full(msgs: &[Vec<u8>]) -> Vec<u8> {
    tl(0x1d73e7ea, &[list(msgs), list(&[]), list(&[]), list(&[])])
}

fn messages_slice(count: i32, msgs: &[Vec<u8>]) -> Vec<u8> {
    tl(
        0x5f206716,
        &[
            int(0),
            int(count),
            list(msgs),
            list(&[]),
            list(&[]),
            list(&[]),
        ],
    )
}

fn channel_messages(pts: i32, count: i32, msgs: &[Vec<u8>]) -> Vec<u8> {
    tl(
        0xc776ba4e,
        &[
            int(0),
            int(pts),
            int(count),
            list(msgs),
            list(&[]),
            list(&[]),
            list(&[]),
        ],
    )
}

fn messages_not_modified(count: i32) -> Vec<u8> {
    tl(0x74535f21, &[int(count)])
}

fn saved_dialogs_not_modified(count: i32) -> Vec<u8> {
    tl(0xc01f6fe8, &[int(count)])
}

fn document_empty(id: i64) -> Vec<u8> {
    tl(0x36f8c871, &[long(id)])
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

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    batch("linked-z2_resolve", inputs)
}

#[test]
fn resolve_edge_paths() {
    let custom_emoji_req = hex(tl(0xd9ab0f54, &[list(&[long(9001)])]));
    let inputs = vec![
        json!({
            "case": "monoforum_missing_thread_peer",
            "channel": hex(channel(410, "Mono", 1 << 8, 1 << 17)),
            "userA": hex(user(501, "Alpha")),
            "userB": hex(user(503, "Beta")),
            "replies": {
                "messages.getSavedDialogsByID": [hex(saved_dialogs_not_modified(0))]
            }
        }),
        json!({
            "case": "story_from_existing_items",
            "peer": "u:200",
            "storyId": 7,
            "story": hex(story_item(7))
        }),
        json!({
            "case": "rich_text_full_instant_page_emoji",
            "fileId": 9001,
            "replies": {
                "messages.getCustomEmojiDocuments": [hex(list(&[document_empty(9001)]))]
            }
        }),
        json!({
            "case": "associated_messages",
            "users": [hex(user(201, "U1"))],
            "peers": ["u:201"],
            "replyIds": [["u:201/0/50", "u:201/0/49"]],
            "replies": {
                "messages.getMessages": [{"code": 400, "error": "MSG_ID_INVALID"}]
            }
        }),
        json!({
            "case": "associated_messages",
            "users": [hex(user(201, "U1"))],
            "chats": [hex(channel(401, "C1", 1 << 5, 0))],
            "peers": ["u:201", "c:401"],
            "generalIds": ["u:201/0/10", "c:401/0/30"],
            "repeatsThreads": false,
            "replies": {
                "messages.getMessages": [
                    hex(messages_full(&[msg(10, 201, peer_user(201), "u-msg")]))
                ],
                "channels.getMessages": [
                    hex(channel_messages(5, 1, &[msg(30, 201, peer_channel(401), "c-msg")]))
                ]
            }
        }),
        json!({
            "case": "associated_messages",
            "users": [hex(user(201, "U1"))],
            "chats": [hex(chat_group(301, "G1"))],
            "peers": ["g:301"],
            "generalIds": ["g:301/0/20"],
            "repeatsThreads": false,
            "replies": {
                "messages.getMessages": [
                    hex(messages_slice(1, &[msg(20, 201, peer_chat(301), "g-msg")]))
                ]
            }
        }),
        json!({
            "case": "associated_messages",
            "users": [hex(user(201, "U1"))],
            "peers": ["u:201"],
            "generalIds": ["u:201/0/11"],
            "repeatsThreads": false,
            "replies": {
                "messages.getMessages": [hex(messages_not_modified(0))]
            }
        }),
        json!({
            "case": "associated_messages",
            "users": [hex(user(201, "U1"))],
            "peers": ["u:201"],
            "generalIds": ["u:201/0/12"],
            "repeatsThreads": false,
            "replies": {
                "messages.getMessages": [{"code": 400, "error": "MSG_ID_INVALID"}]
            }
        }),
        json!({
            "case": "associated_messages",
            "users": [hex(user(201, "U1"))],
            "peers": ["u:201"],
            "generalIds": ["u:201/0/13"],
            "repeatsThreads": false,
            "staleRetry": true,
            "staleReplies": [
                hex(messages_full(&[msg(13, 201, peer_user(201), "stale")])),
                hex(messages_full(&[msg(13, 201, peer_user(201), "fresh")]))
            ]
        }),
        json!({
            "case": "missing_peer_chat_infos_error",
            "users": [hex(user(202, "U2"))],
            "peers": ["u:202"],
            "replies": {
                "messages.getPeerDialogs": [{"code": 400, "error": "PEER_ID_INVALID"}]
            }
        }),
    ];

    let got = run(&inputs);
    assert_eq!(
        got[0],
        json!({
            "requestCount": 1,
            "payloadLen": 76,
            "opCount": 4
        })
    );
    assert_eq!(
        got[1],
        json!({
            "beforeHasItem": false,
            "afterId": 7,
            "tag": "ok",
            "rpcCount": 0
        })
    );
    assert_eq!(
        got[2],
        json!({
            "tag": "done",
            "rpcCount": 1,
            "payloadHex": custom_emoji_req
        })
    );
    assert_eq!(
        got[3],
        json!({
            "added": [],
            "msgRpcCount": 1,
            "chanRpcCount": 0
        })
    );
    assert_eq!(
        got[4],
        json!({
            "added": ["random:201/10:u-msg", "random:401/30:c-msg"],
            "msgRpcCount": 1,
            "chanRpcCount": 1
        })
    );
    assert_eq!(
        got[5],
        json!({
            "added": ["random:301/20:g-msg"],
            "msgRpcCount": 1,
            "chanRpcCount": 0
        })
    );
    assert_eq!(
        got[6],
        json!({
            "added": [],
            "msgRpcCount": 1,
            "chanRpcCount": 0
        })
    );
    assert_eq!(
        got[7],
        json!({
            "added": [],
            "msgRpcCount": 1,
            "chanRpcCount": 0
        })
    );
    assert_eq!(
        got[8],
        json!({
            "added": ["random:201/13:fresh"],
            "msgRpcCount": 2,
            "chanRpcCount": 0
        })
    );
    assert_eq!(
        got[9],
        json!({
            "hadError": false,
            "chatInfoCount": 0,
            "rpcCount": 1
        })
    );
}
