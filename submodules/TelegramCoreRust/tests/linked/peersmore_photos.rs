use serde_json::{json, Value};

type Bytes = Vec<u8>;

const PART: &str = "upload.saveFilePart";
const UPLOAD: &str = "photos.uploadProfilePhoto";
const CONTACT: &str = "photos.uploadContactProfilePhoto";
const UPDATE: &str = "photos.updateProfilePhoto";
const FULL_USER: &str = "users.getFullUser";
const FULL_CHAT: &str = "messages.getFullChat";
const FULL_CHANNEL: &str = "channels.getFullChannel";
const PARTICIPANT: &str = "channels.getParticipant";
const CHAT_PHOTO: &str = "messages.editChatPhoto";
const CHANNEL_PHOTO: &str = "channels.editPhoto";
const GROUP: i64 = 1 << 32;
const CHANNEL: i64 = 2 << 32;
const FROZEN: &str = "FROZEN_METHOD_INVALID";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn raw(value: &[u8]) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn text(value: &str) -> Bytes {
    raw(value.as_bytes())
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}
fn size(kind: &str, edge: u32) -> Bytes {
    join(&[words(&[0x75c78e60]), text(kind), words(&[edge, edge, 10])])
}
fn photo(id: i64, emoji_video: bool) -> Bytes {
    let stripped = join(&[words(&[0xe0b0bc2e]), text("i"), raw(&[1, 2, 3])]);
    let cached = join(&[
        words(&[0x021e1ad6]),
        text("m"),
        words(&[300, 300]),
        raw(&[4]),
    ]);
    let mut data = join(&[
        words(&[0xfb197a65, if emoji_video { 2 } else { 0 }]),
        long(id),
        long(id + 1),
        raw(&[9]),
        words(&[100]),
        vector(&[size("a", 96), stripped, size("c", 640), cached]),
    ]);
    if emoji_video {
        data.extend(vector(&[join(&[
            words(&[0xf85c413c]),
            long(7),
            vector(&[]),
        ])]));
    }
    data.extend(words(&[2]));
    data
}
fn photo_reply(photo: Bytes) -> Bytes {
    join(&[words(&[0x20212ca8]), photo, vector(&[])])
}
fn updates(chats: &[Bytes]) -> Bytes {
    join(&[
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(chats),
        words(&[5, 0]),
    ])
}
fn chat_photo(id: i64) -> Bytes {
    join(&[words(&[0x1c6e1c11, 0]), long(id), words(&[2])])
}
fn api_group(id: i64, photo: i64) -> Bytes {
    join(&[
        words(&[0x41cbf256, 0]),
        long(id),
        text("Group"),
        chat_photo(photo),
        words(&[2, 1, 2]),
    ])
}
fn api_channel(id: i64, photo: i64) -> Bytes {
    join(&[
        words(&[0x7ad15240, (1 << 13) | (1 << 8), 0]),
        long(id),
        long(id + 2000),
        text("Channel"),
        chat_photo(photo),
        words(&[1]),
    ])
}
fn channel_full(id: i64, chat_photo: Bytes) -> Bytes {
    join(&[
        words(&[0xe5d7d19c, 0xc4c4dd40, 0, 0]),
        long(id),
        text("About"),
        words(&[0, 0, 0]),
        chat_photo,
        words(&[0x99622c0c, 0]),
        vector(&[]),
        words(&[1]),
        vector(&[]),
        vector(&[]),
    ])
}
fn video_photo(id: i64) -> Bytes {
    let video = join(&[words(&[0xde33b094, 0]), text("v"), words(&[320, 320, 5])]);
    join(&[
        words(&[0xfb197a65, 2]),
        long(id),
        long(id + 1),
        raw(&[9]),
        words(&[100]),
        vector(&[size("a", 96)]),
        vector(&[video]),
        words(&[2]),
    ])
}
fn api_community(id: i64) -> Bytes {
    join(&[
        words(&[0x65efe954, 1 << 13, 0]),
        long(id),
        long(id + 2000),
        text("Community"),
        words(&[0x37c1011c, 1]),
    ])
}
fn input_user(id: i64) -> Bytes {
    join(&[words(&[0xf21158c6]), long(id), long(id + 1000)])
}
fn input_channel(id: i64) -> Bytes {
    join(&[words(&[0xf35aec28]), long(id), long(id + 2000)])
}
fn markup(id: i64) -> Bytes {
    join(&[words(&[0xf85c413c]), long(id), vector(&[words(&[1])])])
}
fn user(id: i64) -> Value {
    json!({"kind": "user", "id": id})
}
fn still(id: i64) -> Value {
    json!({"id": id, "bytes": [id % 256, 2, 3]})
}
fn ready(id: i64) -> Value {
    json!({"id": id, "bytes": [1], "ready": true})
}

fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-peersmore_photos",
        &[json!({"replies": replies, "actions": actions})],
    )
    .remove(0)
}

#[test]
fn a_failed_photo_or_video_part_upload_fails_the_whole_update() {
    let out = run(
        json!({(PART): ["FILE_PART_INVALID", "FILE_PART_INVALID", "FILE_PART_INVALID"]}),
        json!([
            {"op": "seed", "rows": [user(1000)]},
            {"op": "upload", "peer": 1000, "photo": still(51)},
            {"op": "upload", "peer": 1000, "photo": ready(52), "video": still(53)},
            {"op": "upload", "peer": 1000, "photo": ready(54), "video": {"id": 55, "bytes": [5, 6], "direct": true}}
        ]),
    );
    assert_eq!(out["trace"], json!([[false, []], [false, []], [false, []]]));
}

#[test]
fn video_progress_is_reported_after_a_stored_photo_and_without_a_photo_owner_cache_nothing_is_cached(
) {
    let yes = words(&[0x997275b5]);
    let out = run(
        json!({
            (PART): [yes],
            (UPLOAD): [photo_reply(photo(501, false))],
            (FULL_USER): []
        }),
        json!([
            {"op": "seed", "rows": [user(1000)]},
            {"op": "upload", "peer": 1000, "photo": ready(52), "video": {"id": 53, "bytes": [5, 6], "direct": true},
                "start": 1.5, "emoji": 77, "wait": [FULL_USER, 1]},
            {"op": "read", "peer": 1000}
        ]),
    );
    assert_eq!(out["trace"], json!([[true, [100]], [null, [501, 501]]]));
    let request = out["requests"][UPLOAD][0]
        .as_array()
        .unwrap()
        .iter()
        .map(|byte| byte.as_u64().unwrap() as u8)
        .collect::<Vec<_>>();
    assert_eq!(request[..8], words(&[0x0388a3b5, 2 | 4 | 16]));
    assert!(request.ends_with(&markup(77)));
}

#[test]
fn photo_writes_skip_users_without_cached_data_in_every_mode() {
    let out = run(
        json!({
            (UPLOAD): [photo_reply(photo(601, false)), photo_reply(photo(602, false))],
            (CONTACT): [photo_reply(photo(603, false))],
            (UPDATE): [photo_reply(photo(604, false)), photo_reply(photo(605, false))],
            (FULL_USER): []
        }),
        json!([
            {"op": "seed", "rows": [user(1000), user(31)]},
            {"op": "upload", "peer": 1000, "photo": ready(61), "wait": [FULL_USER, 1]},
            {"op": "read", "peer": 1000},
            {"op": "upload", "peer": 1000, "photo": ready(62), "fallback": true, "wait": [FULL_USER, 2]},
            {"op": "read", "peer": 1000},
            {"op": "upload", "peer": 31, "photo": ready(63), "mode": "custom", "wait": [FULL_USER, 3]},
            {"op": "read", "peer": 31},
            {"op": "remove", "peer": 1000},
            {"op": "read", "peer": 1000},
            {"op": "remove", "peer": 1000, "fallback": true},
            {"op": "read", "peer": 1000}
        ]),
    );
    assert_eq!(
        out["trace"],
        json!([
            [true, []],
            [null, [601, 601]],
            [true, []],
            [null, [601, 601]],
            [true, []],
            [null, [603, 603]],
            [true, [["complete", 0]]],
            [null, [604, 604]],
            [true, [["complete", 0]]],
            [null, [604, 604]]
        ])
    );
}

#[test]
fn users_without_an_access_hash_are_left_alone_and_bot_fallbacks_use_their_own_flags() {
    let out = run(
        json!({
            (UPLOAD): [photo_reply(photo(700, false))],
            (CONTACT): [],
            (UPDATE): [photo_reply(join(&[words(&[0x2331b22d]), long(0)])), photo_reply(join(&[words(&[0x2331b22d]), long(0)]))],
            (FULL_USER): []
        }),
        json!([
            {"op": "seed", "rows": [{"kind": "user", "id": 32, "hash": false}, {"kind": "bot", "id": 42}, {"kind": "bot", "id": 43}]},
            {"op": "cache", "peer": 42, "kind": "user"},
            {"op": "upload", "peer": 32, "photo": ready(64), "mode": "suggest"},
            {"op": "remove", "peer": 32},
            {"op": "upload", "peer": 42, "photo": ready(65), "fallback": true, "emoji": 78, "wait": [FULL_USER, 1]},
            {"op": "read", "peer": 42},
            {"op": "remove", "peer": 42, "fallback": true},
            {"op": "read", "peer": 42},
            {"op": "remove", "peer": 43, "fallback": true},
            {"op": "read", "peer": 43}
        ]),
    );
    assert_eq!(
        out["trace"],
        json!([
            [true, []],
            [true, []],
            [true, []],
            [["unknown", "unknown", 700], [342]],
            [true, [["complete", 0]]],
            [["unknown", "unknown", null], [342]],
            [true, [["complete", 0]]],
            [null, [343]]
        ])
    );
    let upload = join(&[
        words(&[0x0388a3b5, 8 | 16 | 32]),
        input_user(42),
        markup(78),
    ]);
    assert_eq!(out["requests"][UPLOAD], json!([upload]));
    let remove = |bot: i64| {
        join(&[
            words(&[0x09e82039, 3]),
            input_user(bot),
            words(&[0x1cd7bf0d]),
        ])
    };
    assert_eq!(out["requests"][UPDATE], json!([remove(42), remove(43)]));
}

#[test]
fn removing_a_contact_photo_override_without_cached_data_changes_nothing() {
    let out = run(
        json!({(CONTACT): [photo_reply(join(&[words(&[0x2331b22d]), long(0)]))]}),
        json!([
            {"op": "seed", "rows": [user(31)]},
            {"op": "remove", "peer": 31, "mode": "custom"},
            {"op": "read", "peer": 31}
        ]),
    );
    assert_eq!(
        out["trace"],
        json!([[true, [["complete", 0]]], [null, [331]]])
    );
}

#[test]
fn group_and_channel_videos_are_copied_to_the_cached_photo_and_community_removal_keeps_its_cache() {
    let yes = words(&[0x997275b5]);
    let out = run(
        json!({
            (PART): [yes, yes],
            (CHAT_PHOTO): [updates(&[api_group(41, 801)])],
            (CHANNEL_PHOTO): [updates(&[api_channel(51, 802)]), updates(&[api_community(61)])],
            (FULL_CHAT): [FROZEN],
            (FULL_CHANNEL): [channel_full(51, video_photo(950))],
            (PARTICIPANT): [FROZEN]
        }),
        json!([
            {"op": "seed", "rows": [
                {"kind": "group", "id": GROUP + 41},
                {"kind": "channel", "id": CHANNEL + 51},
                {"kind": "community", "id": CHANNEL + 61}
            ]},
            {"op": "cache", "peer": GROUP + 41, "kind": "group", "video": 901},
                        {"op": "cache", "peer": CHANNEL + 61, "kind": "community"},
            {"op": "upload", "peer": GROUP + 41, "photo": ready(71), "video": {"id": 72, "bytes": [7, 2], "direct": true}, "start": 2.0, "emoji": 79},
            {"op": "stored", "id": 901},
            {"op": "upload", "peer": CHANNEL + 51, "photo": ready(73), "video": {"id": 74, "bytes": [7, 4], "direct": true}},
            {"op": "stored", "id": 950, "spec": "v"},
            {"op": "remove", "peer": CHANNEL + 61},
            {"op": "read", "peer": CHANNEL + 61}
        ]),
    );
    assert_eq!(
        out["trace"],
        json!([
            [true, [100, ["complete", 2]]],
            [7, 2],
            [true, [100, ["complete", 2]]],
            [7, 4],
            [true, [["complete", 0]]],
            ["other", []]
        ])
    );
    let group = out["requests"][CHAT_PHOTO][0]
        .as_array()
        .unwrap()
        .iter()
        .map(|byte| byte.as_u64().unwrap() as u8)
        .collect::<Vec<_>>();
    assert_eq!(
        group[..20],
        join(&[
            words(&[0x35ddd674]),
            long(41),
            words(&[0xbdcdaec0, 1 | 2 | 4 | 8])
        ])
    );
    assert_eq!(
        out["requests"][CHANNEL_PHOTO][1],
        json!(join(&[
            words(&[0xf12e57c9]),
            input_channel(61),
            words(&[0x1ca48f57])
        ]))
    );
}

#[test]
fn reusing_a_photo_without_cached_data_still_names_it_on_the_account() {
    let out = run(
        json!({(UPDATE): [photo_reply(photo(910, true))]}),
        json!([
            {"op": "seed", "rows": [user(1000)]},
            {"op": "existing", "id": 910},
            {"op": "read", "peer": 1000}
        ]),
    );
    assert_eq!(out["trace"], json!([[true, [910]], [null, [910, 910]]]));
}
