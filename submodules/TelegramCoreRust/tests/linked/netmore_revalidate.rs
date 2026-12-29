use serde_json::{json, Value};

const GIFS: &str = "messages.getSavedGifs";
const FAVED: &str = "messages.getFavedStickers";
const RECENT: &str = "messages.getRecentStickers";
const EMOJI: &str = "messages.getCustomEmojiDocuments";
const SET: &str = "messages.getStickerSet";
const STORIES: &str = "stories.getStoriesByID";
const USERS: &str = "users.getUsers";
const MESSAGES: &str = "messages.getMessages";

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-netmore_revalidate", &[json!({"actions": actions})]);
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

fn document_with(id: i64, reference: u8, attributes: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(5),
        blob(&[reference]),
        words(&[1000]),
        text("video/mp4"),
        long(10),
        words(&[2]),
        vector(attributes),
    ]
    .concat()
}

fn document(id: i64, reference: u8) -> Vec<u8> {
    document_with(id, reference, &[])
}

fn animated_sticker(id: i64, reference: u8) -> Vec<u8> {
    let sticker = [words(&[0x6319d612, 0]), text("s"), words(&[0xffb62b95])].concat();
    document_with(id, reference, &[sticker, words(&[0x11b58939])])
}

fn sticker_set(documents: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x6e153f16, 0x2dd14edc, 0]),
        long(600),
        long(601),
        text("Pack"),
        text("pack"),
        words(&[documents.len() as u32, 3]),
        vector(&[]),
        vector(&[]),
        vector(documents),
    ]
    .concat()
}

fn user(flags: u32, id: i64, access_hash: Option<i64>, photo: Option<i64>) -> Vec<u8> {
    let mut data = [words(&[0xb1b8cc83, flags, 0]), long(id)].concat();
    if let Some(access_hash) = access_hash {
        data.extend(long(access_hash));
    }
    data.extend(text("Sender"));
    if let Some(photo) = photo {
        data.extend(words(&[0x82d1f706, 0]));
        data.extend(long(photo));
        data.extend(words(&[2]));
    }
    data
}

fn min_user() -> Vec<u8> {
    user(0x100003, 55, Some(99), None)
}

fn messages(id: u32, sender: Vec<u8>) -> Vec<u8> {
    let message = [
        words(&[0xf901a47e, 0x200, 0, id, 0x59511722]),
        long(55),
        words(&[100]),
        text("hi"),
        words(&[0x52d8ccd9, 1]),
        document(1, 1),
    ]
    .concat();
    [
        words(&[0x1d73e7ea]),
        vector(&[message]),
        vector(&[]),
        vector(&[]),
        vector(&[sender]),
    ]
    .concat()
}

fn story(media: Vec<u8>) -> Vec<u8> {
    [
        words(&[0x53a1f8f1, 0, 3, 100]),
        words(&[2_000_000_000]),
        media,
    ]
    .concat()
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

fn reply(method: &str, replies: &[Vec<u8>]) -> Value {
    json!(["reply", method, replies])
}

fn once(name: &str, spec: Value) -> [Value; 2] {
    [json!(["start", name, spec]), json!(["wait", name])]
}

fn alice() -> Value {
    json!(["user", 55, 56])
}

fn ok(id: i64, reference: u8) -> Value {
    json!([
        "ok",
        format!("telegram-cloud-document-2-{id}"),
        [reference],
        null
    ])
}

fn failed() -> Value {
    json!(["failed"])
}

fn saved(kind: &str, id: i64) -> Value {
    json!({"kind": kind, "resource": ["document", id], "media": {"file": id}})
}

fn skips_the_foreign_entry(
    method: &str,
    collection: &str,
    kind: &str,
    own: &str,
    foreign: &str,
    not_modified: u32,
) -> Vec<Value> {
    let not_modified = words(&[not_modified]);
    let mut actions = vec![
        json!(["list", collection, [[foreign, 70], [own, 50]]]),
        reply(method, &[not_modified.clone(), not_modified]),
    ];
    actions.extend(once("listed", saved(kind, 50)));
    actions.extend(once("foreign", saved(kind, 70)));
    actions.push(json!(["requests", method]));
    run(actions)
}

#[test]
fn an_unchanged_saved_gif_list_skips_an_entry_of_another_kind() {
    let trace = skips_the_foreign_entry(GIFS, "gifs", "savedGif", "media", "sticker", 0xe8025ca2);
    let request = [words(&[0x5cf09635]), long(0)].concat();
    assert_eq!(
        trace,
        vec![ok(50, 1), failed(), json!(vec![request.clone(), request])]
    );
}

#[test]
fn an_unchanged_favorite_sticker_list_skips_an_entry_of_another_kind() {
    let trace = skips_the_foreign_entry(
        FAVED,
        "favorites",
        "savedSticker",
        "sticker",
        "media",
        0x9e8fa6d3,
    );
    let request = [words(&[0x04f1aaa9]), long(0)].concat();
    assert_eq!(
        trace,
        vec![ok(50, 1), failed(), json!(vec![request.clone(), request])]
    );
}

#[test]
fn an_unchanged_recent_sticker_list_skips_an_entry_of_another_kind() {
    let trace = skips_the_foreign_entry(
        RECENT,
        "recent",
        "recentSticker",
        "media",
        "sticker",
        0x0b17f890,
    );
    let request = [words(&[0x9da9403b, 0]), long(0)].concat();
    assert_eq!(
        trace,
        vec![ok(50, 1), failed(), json!(vec![request.clone(), request])]
    );
}

#[test]
fn an_animated_sticker_from_its_pack_is_not_marked_validated_twice() {
    let stored = json!({"peer": alice(), "id": 3});
    let spec = json!({"kind": "stickerPack", "pack": [600, 601],
        "resource": ["document", 50], "media": {"file": 50, "sticker": [600, 601]}});
    let mut actions = vec![
        json!(["message", stored, {"file": 50}]),
        reply(SET, &[sticker_set(&[animated_sticker(50, 9)])]),
    ];
    actions.extend(once("a", spec));
    actions.push(json!(["read", stored]));
    let trace = run(actions);
    assert_eq!(trace, vec![ok(50, 9), json!([["file", 50, 1, [9]]])]);
}

#[test]
fn an_animated_custom_emoji_is_not_marked_validated_twice() {
    let stored = json!({"peer": alice(), "id": 3});
    let mut actions = vec![
        json!(["message", stored, {"file": 60}]),
        reply(EMOJI, &[vector(&[animated_sticker(60, 9)])]),
    ];
    actions.extend(once("a", saved("customEmoji", 60)));
    actions.push(json!(["read", stored]));
    let trace = run(actions);
    assert_eq!(trace, vec![ok(60, 9), json!([["file", 60, 1, [9]]])]);
}

#[test]
fn a_story_without_its_main_document_is_searched_in_its_alternatives() {
    let media = [
        words(&[0x52d8ccd9, 0x20]),
        vector(&[document(90, 8), document(91, 7)]),
    ]
    .concat();
    let answer = stories(&[story(media)]);
    let spec = |document: i64| {
        json!({"kind": "story", "peer": alice(), "story": 3,
            "resource": ["document", document], "media": {"file": document}})
    };
    let mut actions = vec![
        json!(["storeUser", alice()]),
        reply(STORIES, &[answer.clone(), answer]),
    ];
    actions.extend(once("second", spec(91)));
    actions.extend(once("absent", spec(93)));
    let trace = run(actions);
    assert_eq!(trace, vec![ok(91, 7), failed()]);
}

#[test]
fn an_avatar_kept_from_the_old_storage_format_is_matched_by_its_id() {
    let resource = json!(["cloudFile", 4, 5]);
    let spec = json!({"kind": "avatar", "peer": alice(), "resource": resource});
    let mut actions = vec![
        json!(["storeUser", alice(), resource]),
        reply(USERS, &[vector(&[min_user()])]),
    ];
    actions.extend(once("a", spec));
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
            json!(["ok", "telegram-cloud-file-2-4-5-3", [1], null]),
            json!(vec![request]),
        ]
    );
}

fn author_avatar(resource: Value) -> Value {
    json!({"kind": "messageAuthorAvatar", "resource": resource,
        "message": {"peer": alice(), "id": 8}})
}

#[test]
fn an_author_without_an_access_hash_cannot_back_an_avatar_reference() {
    let sender = user(0x22, 55, None, Some(700));
    let mut actions = vec![reply(MESSAGES, &[messages(8, sender)])];
    actions.extend(once(
        "a",
        author_avatar(json!(["peerPhoto", 700, null, null])),
    ));
    let trace = run(actions);
    assert_eq!(trace, vec![failed()]);
}

#[test]
fn a_legacy_author_avatar_location_is_matched_by_volume_and_local_id() {
    let kept = json!(["peerPhoto", 700, 4, 5]);
    let answer = messages(8, min_user());
    let mut actions = vec![
        json!(["storeUser", alice(), kept]),
        reply(MESSAGES, &[answer.clone(), answer]),
    ];
    actions.extend(once("same", author_avatar(json!(["cloudFile", 4, 5]))));
    actions.extend(once("moved", author_avatar(json!(["cloudFile", 4, 6]))));
    let trace = run(actions);
    let id = "telegram-peer-photo-size-2-700-0-4-5";
    assert_eq!(
        trace,
        vec![json!(["ok", id, null, ["avatar", 55, id]]), failed()]
    );
}
