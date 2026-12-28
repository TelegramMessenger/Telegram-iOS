use serde_json::{json, Value};

type Bytes = Vec<u8>;

const ANN: i64 = 10;
const BOB: i64 = 20;
const CAT: i64 = 40;
const SELF: i64 = 1000;
const TEAM: i64 = (1 << 32) | 30;
const SUPER: i64 = (2 << 32) | 50;
const STRANGER: i64 = 90;

const OUTBOX: &str = "messages.getOutboxReadDate";
const READERS: &str = "messages.getMessageReadParticipants";
const REACTIONS: &str = "messages.getMessageReactionsList";
const MEMBERS: &str = "channels.getParticipants";

const VECTOR: u32 = 0x1cb5c415;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn string(value: &str) -> Bytes {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}

fn reader(user: i64, date: u32) -> Bytes {
    [words(&[0x4a4ff172]), long(user), words(&[date])].concat()
}

fn reactions(count: u32) -> Bytes {
    [
        words(&[0x31bd492d, 0, count]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn user(id: i64, name: &str) -> Bytes {
    [
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        string(name),
    ]
    .concat()
}

fn members(users: &[i64]) -> Bytes {
    let participants: Vec<Bytes> = users
        .iter()
        .map(|x| [words(&[0x1bd54456, 0]), long(*x), words(&[5])].concat())
        .collect();
    let users: Vec<Bytes> = users.iter().map(|x| user(*x, "Cat")).collect();
    [
        words(&[0x9ab0feaf, participants.len() as u32]),
        vector(&participants),
        vector(&[]),
        vector(&users),
    ]
    .concat()
}

fn user_peer(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn group_peer() -> Bytes {
    [words(&[0x35a95cb9]), long(30)].concat()
}

fn channel_peer() -> Bytes {
    [words(&[0x27bcbbfc]), long(50), long(1050)].concat()
}

fn readers_request(peer: Bytes, id: u32) -> Bytes {
    [words(&[0x31c1c44f]), peer, words(&[id])].concat()
}

fn reactions_request(peer: Bytes, id: u32) -> Bytes {
    [words(&[0x461b3f48, 0]), peer, words(&[id, 1])].concat()
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-messages_read_stats", inputs)
}

#[test]
fn private_chat_read_date_comes_from_the_outbox_request() {
    let out = run(&[json!({
        "peers": [ANN],
        "replies": {OUTBOX: [words(&[0x3bb842ac, 1700000000]), "MESSAGE_NOT_READ_YET"]},
        "messageIds": [
            [ANN, 0, 5], [ANN, 0, 6], [ANN, 1, 7], [STRANGER, 0, 8]
        ],
        "methods": [OUTBOX, READERS, REACTIONS]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([[0, [ANN], [[ANN, 1700000000]]], [0, [], []], null, null])
    );
    let outbox = [
        [words(&[0x8c4bfe5d]), user_peer(ANN), words(&[5])].concat(),
        [words(&[0x8c4bfe5d]), user_peer(ANN), words(&[6])].concat(),
    ];
    assert_eq!(
        out[0]["requests"],
        json!({
            OUTBOX: outbox,
            READERS: [],
            REACTIONS: []
        })
    );
}

#[test]
fn group_readers_exclude_self_and_author_and_unknown_members() {
    let out = run(&[json!({
        "peers": [TEAM, ANN, BOB],
        "messages": [{"id": [TEAM, 0, 5], "author": BOB}],
        "replies": {
            READERS: [
                vector(&[reader(SELF, 201), reader(BOB, 202), reader(ANN, 203), reader(CAT, 204)]),
                "CHAT_TOO_BIG"
            ],
            REACTIONS: [reactions(3), "MSG_ID_INVALID"]
        },
        "messageIds": [[TEAM, 0, 5], [TEAM, 0, 6]],
        "methods": [OUTBOX, READERS, REACTIONS, MEMBERS]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            [3, [ANN], [[ANN, 203], [BOB, 202], [CAT, 204], [SELF, 201]]],
            [0, [], []]
        ])
    );
    assert_eq!(
        out[0]["requests"],
        json!({
            OUTBOX: [],
            READERS: [readers_request(group_peer(), 5), readers_request(group_peer(), 6)],
            REACTIONS: [reactions_request(group_peer(), 5), reactions_request(group_peer(), 6)],
            MEMBERS: []
        })
    );
}

#[test]
fn supergroup_loads_recent_members_when_a_reader_is_unknown() {
    let out = run(&[json!({
        "peers": [SUPER, ANN],
        "replies": {
            READERS: [vector(&[reader(ANN, 301), reader(CAT, 302)])],
            REACTIONS: [reactions(0)],
            MEMBERS: [members(&[CAT])]
        },
        "messageIds": [[SUPER, 0, 7]],
        "methods": [READERS, REACTIONS, MEMBERS]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([[0, [ANN, CAT], [[ANN, 301], [CAT, 302]]]])
    );
    let members_request = [
        words(&[0x77ced9d0, 0xf35aec28]),
        long(50),
        long(1050),
        words(&[0xde3f3c79, 0, 50]),
        long(0),
    ]
    .concat();
    assert_eq!(
        out[0]["requests"],
        json!({
            READERS: [readers_request(channel_peer(), 7)],
            REACTIONS: [reactions_request(channel_peer(), 7)],
            MEMBERS: [members_request]
        })
    );
}
