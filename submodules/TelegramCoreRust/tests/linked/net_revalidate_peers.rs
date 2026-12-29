use serde_json::{json, Value};

const USERS: &str = "users.getUsers";
const CHATS: &str = "messages.getChats";
const CHANNELS: &str = "channels.getChannels";
const PHOTOS: &str = "photos.getUserPhotos";
const MESSAGES: &str = "messages.getMessages";
const WALLPAPER: &str = "account.getWallPaper";
const WALLPAPERS: &str = "account.getWallPapers";
const SET: &str = "messages.getStickerSet";
const THEMES: &str = "account.getThemes";
const SOUNDS: &str = "account.getSavedRingtones";
const STORIES: &str = "stories.getStoriesByID";
const STARS: &str = "payments.getStarsTransactionsByID";
const MUSIC: &str = "users.getSavedMusicByID";
const BOT: &str = "messages.getAttachMenuBot";

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch(
        "linked-net_revalidate_peers",
        &[json!({"actions": actions})],
    );
    out[0].as_array().unwrap().clone()
}

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Vec<u8> {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn text(value: &str) -> Vec<u8> {
    blob(value.as_bytes())
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn document(id: i64, reference: u8) -> Vec<u8> {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(5),
        blob(&[reference]),
        words(&[1000]),
        text("video/mp4"),
        long(10),
        words(&[2]),
        vector(&[]),
    ]
    .concat()
}

fn media_document(id: i64, reference: u8) -> Vec<u8> {
    [words(&[0x52d8ccd9, 1]), document(id, reference)].concat()
}

fn user(id: i64, photo: Option<i64>) -> Vec<u8> {
    let flags = if photo.is_some() { 0x23 } else { 3 };
    let mut data = [
        words(&[0xb1b8cc83, flags, 0]),
        long(id),
        long(id + 1),
        text("Sender"),
    ]
    .concat();
    if let Some(photo) = photo {
        data.extend(words(&[0x82d1f706, 0]));
        data.extend(long(photo));
        data.extend(words(&[2]));
    }
    data
}

fn bot(id: i64) -> Vec<u8> {
    [
        words(&[0xb1b8cc83, 0x4003, 0]),
        long(id),
        long(id + 1),
        text("Bot"),
        words(&[1]),
    ]
    .concat()
}

fn channel(id: i64, photo: i64) -> Vec<u8> {
    [
        words(&[0x7ad15240, 0x2000 | 0x20, 0]),
        long(id),
        long(id + 1),
        text("Feed"),
        words(&[0x1c6e1c11, 0]),
        long(photo),
        words(&[2, 100]),
    ]
    .concat()
}

fn group(id: i64, photo: i64) -> Vec<u8> {
    [
        words(&[0x41cbf256, 0]),
        long(id),
        text("Room"),
        words(&[0x1c6e1c11, 0]),
        long(photo),
        words(&[2, 3, 100, 1]),
    ]
    .concat()
}

fn chats(chat: Vec<u8>) -> Vec<u8> {
    [words(&[0x64ff9fd5]), vector(&[chat])].concat()
}

fn reply(method: &str, replies: Vec<Value>) -> Value {
    json!(["reply", method, replies])
}

fn sent(parts: &[Vec<u8>]) -> Value {
    json!(vec![parts.concat()])
}

fn once(name: &str, spec: Value) -> [Value; 2] {
    [json!(["start", name, spec]), json!(["wait", name])]
}

fn never(name: &str, spec: Value) -> [Value; 2] {
    [json!(["start", name, spec]), json!(["peek", name])]
}

fn pending() -> Value {
    json!("pending")
}

fn failed() -> Value {
    json!(["failed"])
}

fn ok(id: &str, reference: Value) -> Value {
    json!(["ok", id, reference, null])
}

fn file_ok(id: i64, reference: u8) -> Value {
    ok(
        &format!("telegram-cloud-document-2-{id}"),
        json!([reference]),
    )
}

fn peer_photo(photo: i64, size: &str) -> Value {
    ok(
        &format!("telegram-peer-photo-size-2-{photo}-{size}-0-0"),
        Value::Null,
    )
}

fn avatar(peer: Value, resource: Value) -> Value {
    json!({"kind": "avatar", "peer": peer, "resource": resource})
}

#[test]
fn a_user_avatar_is_refetched_and_matched_by_size_or_id() {
    let alice = json!(["user", 55, 56]);
    let mut actions = vec![reply(
        USERS,
        vec![
            json!(vector(&[user(55, Some(700))])),
            json!(vector(&[user(55, Some(701))])),
            json!(vector(&[user(55, Some(702))])),
        ],
    )];
    let small = json!(["peerPhoto", "small", 1]);
    let big = json!(["peerPhoto", "big", 1]);
    actions.extend(once("small", avatar(alice.clone(), small)));
    actions.extend(once("big", avatar(alice.clone(), big)));
    actions.extend(once("file", avatar(alice, json!(["document", 1]))));
    actions.push(json!(["requests", USERS]));
    let trace = run(actions);
    let request = [
        words(&[0x0d91a548]),
        vector(&[[words(&[0xf21158c6]), long(55), long(56)].concat()]),
    ]
    .concat();
    assert_eq!(
        trace,
        vec![
            peer_photo(700, "0"),
            peer_photo(701, "1"),
            failed(),
            json!(vec![request; 3]),
        ]
    );
}

#[test]
fn an_avatar_of_a_missing_or_refused_user_never_reports() {
    let mut actions = vec![reply(
        USERS,
        vec![json!(vector(&[])), json!("USER_ID_INVALID")],
    )];
    let resource = json!(["peerPhoto", "small", 1]);
    actions.extend(never(
        "empty",
        avatar(json!(["user", 55, 56]), resource.clone()),
    ));
    actions.extend(never("refused", avatar(json!(["user", 57, 58]), resource)));
    actions.push(json!(["count", USERS]));
    let trace = run(actions);
    assert_eq!(trace, vec![pending(), pending(), json!(2)]);
}

#[test]
fn channel_and_group_avatars_use_their_chat_lookups() {
    let mut actions = vec![
        reply(CHANNELS, vec![json!(chats(channel(77, 800)))]),
        reply(
            CHATS,
            vec![json!(chats(group(88, 801))), json!(chats(group(89, 802)))],
        ),
    ];
    let resource = json!(["peerPhoto", "small", 1]);
    actions.extend(once(
        "channel",
        avatar(json!(["channel", 77, 78]), resource.clone()),
    ));
    actions.extend(once(
        "group",
        avatar(json!(["group", 88]), resource.clone()),
    ));
    actions.extend(never("other", avatar(json!(["group", 90]), resource)));
    actions.push(json!(["requests", CHANNELS]));
    actions.push(json!(["requests", CHATS]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            peer_photo(800, "0"),
            peer_photo(801, "0"),
            pending(),
            sent(&[
                words(&[0x0a7f6bbb]),
                vector(&[[words(&[0xf35aec28]), long(77), long(78)].concat()]),
            ]),
            json!(vec![
                [words(&[0x49e9528f]), vector(&[long(88)])].concat(),
                [words(&[0x49e9528f]), vector(&[long(90)])].concat(),
            ]),
        ]
    );
}

fn photo(id: i64, reference: u8) -> Vec<u8> {
    [
        words(&[0xfb197a65, 0]),
        long(id),
        long(5),
        blob(&[reference]),
        words(&[1000]),
        vector(&[[words(&[0x75c78e60]), text("x"), words(&[10, 10, 100])].concat()]),
        words(&[2]),
    ]
    .concat()
}

fn photos(items: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x8dca6aa5]), vector(items), vector(&[])].concat()
}

#[test]
fn profile_photo_lists_are_refetched_for_the_resource_or_its_media() {
    let alice = json!(["user", 55, 56]);
    let mut actions = vec![
        json!(["store", alice]),
        reply(
            PHOTOS,
            vec![
                json!(photos(&[photo(810, 1), photo(811, 9)])),
                json!(photos(&[photo(811, 8)])),
                json!(photos(&[photo(812, 8)])),
                json!("USER_ID_INVALID"),
            ],
        ),
    ];
    let resource = json!(["photo", 811, "x"]);
    let listed = json!({"kind": "avatarList", "peer": alice, "resource": resource});
    let in_media = json!({"kind": "avatarListMedia", "peer": alice, "resource": resource, "media": {"image": 811}});
    actions.extend(once("list", listed.clone()));
    actions.extend(once("media", in_media.clone()));
    actions.extend(once("gone", in_media));
    actions.extend(once("refused", listed));
    actions.push(json!(["requests", PHOTOS]));
    let trace = run(actions);
    let request = [
        words(&[0x91cd32a8, 0xf21158c6]),
        long(55),
        long(56),
        words(&[0]),
        long(0),
        words(&[100]),
    ]
    .concat();
    assert_eq!(
        trace,
        vec![
            ok("telegram-cloud-photo-size-2-811-x", json!([9])),
            ok("telegram-cloud-photo-size-2-811-x", json!([8])),
            failed(),
            failed(),
            json!(vec![request; 4]),
        ]
    );
}

fn authored(id: u32) -> Vec<u8> {
    [
        words(&[0xf901a47e, 0x200, 0, id, 0x59511722]),
        long(55),
        words(&[100]),
        text("hi"),
        media_document(1, 1),
    ]
    .concat()
}

fn messages(id: u32, photo: Option<i64>) -> Vec<u8> {
    [
        words(&[0x1d73e7ea]),
        vector(&[authored(id)]),
        vector(&[]),
        vector(&[]),
        vector(&[user(55, photo)]),
    ]
    .concat()
}

#[test]
fn an_author_avatar_is_found_through_the_message_and_rereferenced_to_the_peer() {
    let mut actions = vec![reply(
        MESSAGES,
        vec![
            json!(messages(8, Some(700))),
            json!(messages(9, Some(700))),
            json!(messages(10, None)),
        ],
    )];
    let spec = |id: u32, resource: Value| {
        json!({"kind": "messageAuthorAvatar", "resource": resource,
            "message": {"peer": ["user", 55, 56], "id": id}})
    };
    let resource = json!(["peerPhoto", "small", 700]);
    actions.extend(once("same", spec(8, resource.clone())));
    actions.extend(once("legacy", spec(9, json!(["cloudFile", 4, 5]))));
    actions.extend(once("faceless", spec(10, resource)));
    actions.push(json!(["count", MESSAGES]));
    let trace = run(actions);
    let id = "telegram-peer-photo-size-2-700-0-0-0";
    assert_eq!(
        trace,
        vec![
            json!(["ok", id, null, ["avatar", 55, id]]),
            failed(),
            failed(),
            json!(3),
        ]
    );
}

#[test]
fn an_unsigned_channel_post_takes_the_channel_as_its_author() {
    let post = [
        words(&[0xf901a47e, 0x200, 0, 8, 0xa2a5371e]),
        long(77),
        words(&[100]),
        text("post"),
        media_document(1, 1),
    ]
    .concat();
    let reply_bytes = [
        words(&[0x1d73e7ea]),
        vector(&[post]),
        vector(&[]),
        vector(&[channel(77, 800)]),
        vector(&[]),
    ]
    .concat();
    let spec = json!({"kind": "messageAuthorAvatar", "resource": ["peerPhoto", "small", 800],
        "message": {"peer": ["channel", 77, 78], "id": 8}});
    let mut actions = vec![reply("channels.getMessages", vec![json!(reply_bytes)])];
    actions.extend(once("post", spec));
    actions.push(json!(["count", "channels.getMessages"]));
    let trace = run(actions);
    let id = "telegram-peer-photo-size-2-800-0-0-0";
    assert_eq!(
        trace,
        vec![json!(["ok", id, null, ["avatar", 77, id]]), json!(1)]
    );
}

fn wallpaper(id: i64, document: Vec<u8>) -> Vec<u8> {
    [
        words(&[0xa437c3ed]),
        long(id),
        words(&[0]),
        long(5),
        text("blue"),
        document,
    ]
    .concat()
}

fn plain_wallpaper(id: i64) -> Vec<u8> {
    [words(&[0xe0804116]), long(id), words(&[0])].concat()
}

fn wall(slug: Value, document: i64) -> Value {
    json!({"kind": "wallpaper", "slug": slug, "resource": ["document", document]})
}

#[test]
fn a_named_wallpaper_is_fetched_by_slug() {
    let mut actions = vec![reply(
        WALLPAPER,
        vec![
            json!(wallpaper(30, document(31, 9))),
            json!(plain_wallpaper(32)),
            json!("WALLPAPER_INVALID"),
        ],
    )];
    actions.extend(once("file", wall(json!("blue"), 31)));
    actions.extend(once("plain", wall(json!("flat"), 31)));
    actions.extend(never("refused", wall(json!("gone"), 31)));
    actions.push(json!(["requests", WALLPAPER]));
    let trace = run(actions);
    let request = |slug: &str| [words(&[0xfc8ddbea, 0x72091c80]), text(slug)].concat();
    assert_eq!(
        trace,
        vec![
            file_ok(31, 9),
            failed(),
            pending(),
            json!([request("blue"), request("flat"), request("gone")]),
        ]
    );
}

#[test]
fn an_unnamed_wallpaper_searches_the_full_list() {
    let list = [
        words(&[0xcdc3858c]),
        long(3),
        vector(&[plain_wallpaper(32), wallpaper(30, document(31, 9))]),
    ]
    .concat();
    let mut actions = vec![reply(
        WALLPAPERS,
        vec![
            json!(list.clone()),
            json!(list),
            json!(words(&[0x1c199183])),
        ],
    )];
    actions.extend(once("found", wall(Value::Null, 31)));
    actions.extend(once("absent", wall(Value::Null, 33)));
    actions.extend(never("unmodified", wall(Value::Null, 31)));
    actions.push(json!(["requests", WALLPAPERS]));
    let trace = run(actions);
    let request = [words(&[0x07967d36]), long(0)].concat();
    assert_eq!(
        trace,
        vec![file_ok(31, 9), failed(), pending(), json!(vec![request; 3])]
    );
}

fn pack_with_thumbnail(version: Option<u32>) -> Vec<u8> {
    let mut data = words(&[
        0x6e153f16,
        0x2dd14edc,
        if version.is_some() { 0x10 } else { 0 },
    ]);
    data.extend(long(600));
    data.extend(long(601));
    data.extend(text("Pack"));
    data.extend(text("pack"));
    if let Some(version) = version {
        data.extend(vector(&[[
            words(&[0x75c78e60]),
            text("s"),
            words(&[100, 100, 10]),
        ]
        .concat()]));
        data.extend(words(&[2, version]));
    }
    data.extend(words(&[0, 3]));
    data.extend(vector(&[]));
    data.extend(vector(&[]));
    data.extend(vector(&[]));
    data
}

#[test]
fn a_sticker_pack_thumbnail_accepts_any_newer_thumbnail_version() {
    let mut actions = vec![reply(
        SET,
        vec![
            json!(pack_with_thumbnail(Some(4))),
            json!(pack_with_thumbnail(Some(5))),
            json!(pack_with_thumbnail(Some(6))),
            json!(pack_with_thumbnail(None)),
        ],
    )];
    let spec = |resource: Value| json!({"kind": "stickerPackThumbnail", "pack": ["id", 600, 601], "resource": resource});
    actions.extend(once("same", spec(json!(["thumbnail", 4]))));
    actions.extend(once("newer", spec(json!(["thumbnail", 4]))));
    actions.extend(once("other", spec(json!(["document", 1]))));
    actions.extend(once("none", spec(json!(["thumbnail", 4]))));
    actions.push(json!(["count", SET]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            ok("telegram-stickerpackthumbnail-2-4-0-0", Value::Null),
            ok("telegram-stickerpackthumbnail-2-5-0-0", Value::Null),
            failed(),
            failed(),
            json!(4),
        ]
    );
}

fn themes(document: Vec<u8>) -> Vec<u8> {
    let theme = [
        words(&[0xa00e67d6, 4]),
        long(40),
        long(41),
        text("t"),
        text("Night"),
        document,
    ]
    .concat();
    [words(&[0x9a3d8c6d]), long(3), vector(&[theme])].concat()
}

#[test]
fn a_theme_file_is_refetched_from_the_theme_list() {
    let mut actions = vec![reply(
        THEMES,
        vec![
            json!(themes(document(42, 9))),
            json!(themes(document(43, 9))),
        ],
    )];
    let spec = json!({"kind": "theme", "resource": ["document", 42]});
    actions.extend(once("found", spec.clone()));
    actions.extend(once("replaced", spec));
    actions.push(json!(["requests", THEMES]));
    let trace = run(actions);
    let request = [
        words(&[0x7206e458]),
        text(super::reference_platform()),
        long(0),
    ]
    .concat();
    assert_eq!(
        trace,
        vec![file_ok(42, 9), failed(), json!(vec![request; 2])]
    );
}

#[test]
fn a_notification_sound_is_refetched_from_the_saved_list() {
    let list = [words(&[0xc1e92cc5]), long(3), vector(&[document(45, 9)])].concat();
    let mut actions = vec![reply(
        SOUNDS,
        vec![
            json!(list),
            json!(words(&[0xfbf6e8b1])),
            json!("BAD_REQUEST"),
        ],
    )];
    let spec = json!({"kind": "soundList", "resource": ["document", 45]});
    actions.extend(once("found", spec.clone()));
    actions.extend(once("unmodified", spec.clone()));
    actions.extend(once("refused", spec));
    actions.push(json!(["requests", SOUNDS]));
    let trace = run(actions);
    let request = [words(&[0xe1902288]), long(0)].concat();
    assert_eq!(
        trace,
        vec![file_ok(45, 9), failed(), failed(), json!(vec![request; 3])]
    );
}

fn story(flags: u32, id: u32, media: Vec<u8>, music: Option<Vec<u8>>) -> Vec<u8> {
    let mut data = [
        words(&[0x53a1f8f1, flags, id, 100]),
        words(&[2_000_000_000]),
        media,
    ]
    .concat();
    data.extend(music.unwrap_or_default());
    data
}

fn stories(items: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x63c3dd0a, 0, items.len() as u32]),
        vector(items),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn story_spec(story: u32, document: i64) -> Value {
    json!({"kind": "story", "peer": ["user", 55, 56], "story": story,
        "resource": ["document", document], "media": {"file": document}})
}

#[test]
fn a_story_file_is_searched_in_the_media_its_alternatives_and_its_music() {
    let plain = story(0, 3, media_document(90, 9), None);
    let alternative = [
        words(&[0x52d8ccd9, 0x21]),
        document(90, 8),
        vector(&[document(91, 7)]),
    ]
    .concat();
    let musical = story(1 << 20, 3, media_document(90, 9), Some(document(92, 6)));
    let mut actions = vec![
        json!(["store", ["user", 55, 56]]),
        reply(
            STORIES,
            vec![
                json!(stories(&[plain.clone()])),
                json!(stories(&[story(0, 3, alternative, None)])),
                json!(stories(&[musical])),
                json!(stories(&[plain])),
                json!(stories(&[[words(&[0x51e6ee4f, 3])].concat()])),
                json!(stories(&[story(0, 3, words(&[0x3ded6320]), None)])),
            ],
        ),
    ];
    actions.extend(once("media", story_spec(3, 90)));
    actions.extend(once("alternative", story_spec(3, 91)));
    actions.extend(once("music", story_spec(3, 92)));
    actions.extend(once("absent", story_spec(3, 93)));
    actions.extend(never("deleted", story_spec(3, 90)));
    actions.push(json!(["cancel", "deleted"]));
    actions.extend(never("bare", story_spec(3, 90)));
    actions.push(json!(["requests", STORIES]));
    let trace = run(actions);
    let request = [
        words(&[0x5774ca74, 0xdde8a54c]),
        long(55),
        long(56),
        vector(&[words(&[3])]),
    ]
    .concat();
    assert_eq!(
        trace,
        vec![
            file_ok(90, 9),
            file_ok(91, 7),
            file_ok(92, 6),
            failed(),
            pending(),
            pending(),
            json!(vec![request; 6]),
        ]
    );
}

#[test]
fn an_unreturned_or_refused_story_never_reports_and_a_zero_id_is_never_asked() {
    let mut actions = vec![reply(
        STORIES,
        vec![json!(stories(&[])), json!("STORY_ID_INVALID")],
    )];
    actions.extend(never("empty", story_spec(3, 90)));
    actions.extend(never("refused", story_spec(4, 90)));
    actions.extend(never("zero", story_spec(0, 90)));
    actions.push(json!(["count", STORIES]));
    let trace = run(actions);
    assert_eq!(trace, vec![pending(), pending(), pending(), json!(2)]);
}

fn stars(history: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x6c9ce8ed, 8, 0xbbb6b4a3]),
        long(10),
        words(&[0]),
        vector(history),
        vector(&[]),
        vector(&[user(55, None)]),
    ]
    .concat()
}

fn stars_row(media: Vec<u8>) -> Vec<u8> {
    [
        words(&[0x412c50f7, 1 << 9]),
        text("tx"),
        words(&[0xbbb6b4a3]),
        long(10),
        words(&[0, 100, 0xd80da15d, 0x59511722]),
        long(55),
        vector(&[[words(&[0xee479c64]), media].concat()]),
    ]
    .concat()
}

fn stars_spec(peer: i64, ton: bool, refund: bool, document: i64) -> Value {
    json!({"kind": "starsTransaction",
        "transaction": {"peer": ["user", peer, peer + 1], "ton": ton, "id": "tx", "refund": refund},
        "resource": ["document", document], "media": {"file": document}})
}

#[test]
fn paid_media_is_refetched_through_its_stars_transaction() {
    let row = stars_row(media_document(95, 9));
    let mut actions = vec![
        json!(["store", ["user", 55, 56]]),
        reply(
            STARS,
            vec![
                json!(stars(&[row.clone()])),
                json!(stars(&[row])),
                json!(stars(&[])),
                json!("BAD_REQUEST"),
            ],
        ),
    ];
    actions.extend(once("found", stars_spec(55, false, false, 95)));
    actions.extend(once("absent", stars_spec(55, true, true, 96)));
    actions.extend(never("empty", stars_spec(55, false, true, 95)));
    actions.extend(never("refused", stars_spec(55, true, false, 95)));
    actions.extend(never("unknown", stars_spec(57, false, false, 95)));
    actions.push(json!(["requests", STARS]));
    let trace = run(actions);
    let request = |ton: u32, refund: u32| {
        [
            words(&[0x2dca16b8, ton, 0xdde8a54c]),
            long(55),
            long(56),
            vector(&[[words(&[0x206ae6d1, refund]), text("tx")].concat()]),
        ]
        .concat()
    };
    assert_eq!(
        trace,
        vec![
            file_ok(95, 9),
            failed(),
            pending(),
            pending(),
            pending(),
            json!([request(0, 0), request(1, 1), request(0, 1), request(1, 0)]),
        ]
    );
}

fn music_spec(peer: Value, media: Value) -> Value {
    json!({"kind": "savedMusic", "peer": peer, "resource": ["document", 97], "media": media})
}

#[test]
fn saved_music_is_refetched_with_its_old_file_reference() {
    let music = |documents: &[Vec<u8>]| {
        [
            words(&[0x34a2f297, documents.len() as u32]),
            vector(documents),
        ]
        .concat()
    };
    let mut actions = vec![reply(
        MUSIC,
        vec![
            json!(music(&[document(97, 9)])),
            json!(music(&[document(98, 9)])),
        ],
    )];
    let file = json!({"file": 97});
    actions.extend(once(
        "found",
        music_spec(json!(["user", 55, 56]), file.clone()),
    ));
    actions.extend(once(
        "other",
        music_spec(json!(["user", 55, 56]), file.clone()),
    ));
    actions.extend(once(
        "image",
        music_spec(json!(["user", 55, 56]), json!({"image": 97})),
    ));
    actions.push(json!(["requests", MUSIC]));
    let trace = run(actions);
    let request = [
        words(&[0x7573a4e9, 0xf21158c6]),
        long(55),
        long(56),
        vector(&[[words(&[0x1abfb575]), long(97), long(5), blob(&[1])].concat()]),
    ]
    .concat();
    assert_eq!(
        trace,
        vec![file_ok(97, 9), failed(), failed(), json!(vec![request; 2])]
    );
}

#[test]
fn saved_music_without_a_result_never_reports() {
    let mut actions = vec![reply(
        MUSIC,
        vec![
            json!([words(&[0x34a2f297, 0]), vector(&[])].concat()),
            json!(words(&[0xe3878aa4, 1])),
            json!("BAD_REQUEST"),
        ],
    )];
    let file = json!({"file": 97});
    for (name, id) in [("empty", 55), ("unmodified", 57), ("refused", 59)] {
        actions.extend(never(
            name,
            music_spec(json!(["user", id, id + 1]), file.clone()),
        ));
    }
    actions.extend(never("group", music_spec(json!(["group", 88]), file)));
    actions.push(json!(["count", MUSIC]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![pending(), pending(), pending(), pending(), json!(3)]
    );
}

fn attach_menu(user: Vec<u8>, icon: Vec<u8>) -> Vec<u8> {
    let icon = [words(&[0xb2a7386b, 0]), text("default_static"), icon].concat();
    let menu = [
        words(&[0x93bf667f, 0xd90d8dfe, 0]),
        long(66),
        text("Menu"),
        vector(&[icon]),
    ]
    .concat();
    [menu, vector(&[user])].concat()
}

fn bot_spec(peer: i64, document: i64) -> Value {
    json!({"kind": "attachBot", "peer": ["user", peer, peer + 1],
        "resource": ["document", document], "media": {"file": document}})
}

#[test]
fn an_attach_menu_icon_is_refetched_from_the_bot() {
    let mut actions = vec![
        json!(["store", ["user", 66, 67]]),
        reply(
            BOT,
            vec![
                json!(attach_menu(bot(66), document(99, 9))),
                json!(attach_menu(bot(66), document(100, 9))),
                json!(attach_menu(bot(68), document(99, 9))),
                json!("BOT_INVALID"),
            ],
        ),
    ];
    actions.extend(once("found", bot_spec(66, 99)));
    actions.extend(once("replaced", bot_spec(66, 99)));
    actions.extend(never("stranger", bot_spec(66, 99)));
    actions.push(json!(["cancel", "stranger"]));
    actions.extend(never("refused", bot_spec(66, 99)));
    actions.extend(never("unknown", bot_spec(69, 99)));
    actions.push(json!(["requests", BOT]));
    let trace = run(actions);
    let request = [words(&[0x77216192, 0xf21158c6]), long(66), long(67)].concat();
    assert_eq!(
        trace,
        vec![
            file_ok(99, 9),
            failed(),
            pending(),
            pending(),
            pending(),
            json!(vec![request; 4]),
        ]
    );
}
