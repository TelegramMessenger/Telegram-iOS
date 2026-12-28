use serde_json::{json, Value};

const GIFS: &str = "messages.getSavedGifs";
const FAVED: &str = "messages.getFavedStickers";
const RECENT: &str = "messages.getRecentStickers";
const EMOJI: &str = "messages.getCustomEmojiDocuments";
const SET: &str = "messages.getStickerSet";
const MESSAGES: &str = "messages.getMessages";
const CHANNEL: &str = "channels.getMessages";
const SCHEDULED: &str = "messages.getScheduledMessages";
const QUICK: &str = "messages.getQuickReplyMessages";
const WEB: &str = "messages.getWebPage";

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-net_revalidate", &[json!({"actions": actions})]);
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

fn animated(id: i64, reference: u8) -> Vec<u8> {
    let mut data = document(id, reference);
    data.truncate(data.len() - 8);
    data.extend(vector(&[words(&[0x11b58939])]));
    data
}

fn gifs(documents: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x84a02a0d]), long(0), vector(documents)].concat()
}

fn faved(documents: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x2cb51097]),
        long(0),
        vector(&[]),
        vector(documents),
    ]
    .concat()
}

fn recent(documents: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x88d37c56]),
        long(0),
        vector(&[]),
        vector(documents),
        vector(&[]),
    ]
    .concat()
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

fn get_set(id: i64) -> Vec<u8> {
    [
        words(&[0xc8a0ec74, 0x9de7a269]),
        long(id),
        long(id + 1),
        words(&[0]),
    ]
    .concat()
}

fn user(id: i64) -> Vec<u8> {
    [
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1),
        text("Sender"),
    ]
    .concat()
}

fn channel(id: i64) -> Vec<u8> {
    [
        words(&[0x7ad15240, 0x2000 | 0x20, 0]),
        long(id),
        long(id + 1),
        text("Feed"),
        words(&[0x37c1011c, 100]),
    ]
    .concat()
}

fn message(peer: u32, id: i64, message_id: u32, document: Vec<u8>) -> Vec<u8> {
    [
        words(&[0xf901a47e, 0x200, 0, message_id, peer]),
        long(id),
        words(&[100]),
        text("file"),
        words(&[0x52d8ccd9, 1]),
        document,
    ]
    .concat()
}

fn user_messages(messages: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x1d73e7ea]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[user(55)]),
    ]
    .concat()
}

fn channel_messages(messages: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x1d73e7ea]),
        vector(messages),
        vector(&[]),
        vector(&[channel(77)]),
        vector(&[]),
    ]
    .concat()
}

fn web_page(id: i64, document: Vec<u8>) -> Vec<u8> {
    [
        words(&[0xfd5e12bd, 0xe89c45b2, 0x200]),
        long(id),
        text("u"),
        text("d"),
        words(&[0]),
        document,
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn web_request(url: &str) -> Vec<u8> {
    [words(&[0x8d9692a3]), text(url), words(&[0])].concat()
}

fn sent(parts: &[Vec<u8>]) -> Value {
    json!(vec![parts.concat()])
}

fn reply(method: &str, replies: Vec<Value>) -> Value {
    json!(["reply", method, replies])
}

fn file(id: i64) -> Value {
    json!({"file": id})
}

fn sticker(id: i64, pack: i64) -> Value {
    json!({"file": id, "sticker": ["id", pack, pack + 1]})
}

fn saved(kind: &str, id: i64) -> Value {
    json!({"kind": kind, "resource": ["document", id], "media": file(id)})
}

fn once(name: &str, spec: Value) -> [Value; 2] {
    [json!(["start", name, spec]), json!(["wait", name])]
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

fn never(name: &str, spec: Value) -> [Value; 2] {
    [json!(["start", name, spec]), json!(["peek", name])]
}

fn pending() -> Value {
    json!("pending")
}

#[test]
fn saved_gifs_are_refetched_with_a_zero_hash_and_matched_by_file_id() {
    let mut actions = vec![reply(
        GIFS,
        vec![
            json!(gifs(&[document(49, 8), document(50, 9)])),
            json!(gifs(&[document(49, 8)])),
        ],
    )];
    actions.extend(once("a", saved("savedGif", 50)));
    actions.extend(once("b", saved("savedGif", 50)));
    actions.push(json!(["requests", GIFS]));
    let trace = run(actions);
    let request = [words(&[0x5cf09635]), long(0)].concat();
    assert_eq!(
        trace,
        vec![ok(50, 9), failed(), json!([request.clone(), request])]
    );
}

#[test]
fn a_refused_saved_gifs_request_is_sent_again_until_it_is_answered() {
    let mut actions = vec![reply(
        GIFS,
        vec![
            json!(gifs(&[document(50, 9)])),
            json!("BAD_REQUEST"),
            json!(gifs(&[document(50, 8)])),
        ],
    )];
    actions.extend(once("a", saved("savedGif", 50)));
    actions.extend(once("b", saved("savedGif", 50)));
    actions.push(json!(["count", GIFS]));
    let trace = run(actions);
    assert_eq!(trace, vec![ok(50, 9), ok(50, 8), json!(3)]);
}

#[test]
fn favorite_and_recent_stickers_each_refetch_their_own_list() {
    let mut actions = vec![
        reply(FAVED, vec![json!(faved(&[document(51, 7)]))]),
        reply(RECENT, vec![json!(recent(&[document(52, 6)]))]),
    ];
    actions.extend(once("a", saved("savedSticker", 51)));
    actions.extend(once("b", saved("recentSticker", 52)));
    actions.push(reply(RECENT, vec![json!(recent(&[document(52, 6)]))]));
    actions.extend(once("c", saved("recentSticker", 53)));
    actions.push(json!(["requests", FAVED]));
    actions.push(json!(["requests", RECENT]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            ok(51, 7),
            ok(52, 6),
            failed(),
            json!(vec![[words(&[0x04f1aaa9]), long(0)].concat()]),
            json!(vec![[words(&[0x9da9403b, 0]), long(0)].concat(); 2]),
        ]
    );
}

#[test]
fn a_custom_emoji_is_refetched_by_id_and_marked_validated_in_stored_messages() {
    let stored = json!({"peer": ["user", 55, 56], "id": 3});
    let mut actions = vec![
        json!(["message", stored, file(60)]),
        reply(EMOJI, vec![json!(vector(&[animated(60, 9)]))]),
    ];
    actions.extend(once("a", saved("customEmoji", 60)));
    actions.push(json!(["read", stored]));
    actions.push(json!(["requests", EMOJI]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            ok(60, 9),
            json!([["file", 60, 1, [9]]]),
            json!(vec![[words(&[0xd9ab0f54]), vector(&[long(60)])].concat()]),
        ]
    );
}

#[test]
fn a_custom_emoji_fails_for_other_media_empty_replies_errors_and_other_documents() {
    let mut actions = vec![reply(
        EMOJI,
        vec![
            json!(vector(&[])),
            json!("BAD_REQUEST"),
            json!(vector(&[document(61, 9)])),
        ],
    )];
    let image =
        json!({"kind": "customEmoji", "resource": ["document", 60], "media": {"image": 60}});
    actions.extend(once("image", image));
    actions.extend(once("empty", saved("customEmoji", 60)));
    actions.extend(once("error", saved("customEmoji", 60)));
    actions.extend(once("other", saved("customEmoji", 60)));
    actions.push(json!(["count", EMOJI]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![failed(), failed(), failed(), failed(), json!(3)]
    );
}

fn pack_spec(media: Value, resource: i64) -> Value {
    json!({"kind": "stickerPack", "resource": ["document", resource], "pack": ["id", 600, 601], "media": media})
}

#[test]
fn a_sticker_pack_item_is_refreshed_and_stored_messages_are_updated() {
    let stored = json!({"peer": ["user", 55, 56], "id": 4});
    let mut actions = vec![
        json!(["message", stored, file(70)]),
        reply(
            SET,
            vec![json!(sticker_set(&[document(69, 1), animated(70, 9)]))],
        ),
    ];
    actions.extend(once("a", pack_spec(file(70), 70)));
    actions.push(json!(["read", stored]));
    actions.push(json!(["requests", SET]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            ok(70, 9),
            json!([["file", 70, 1, [9]]]),
            json!([get_set(600)])
        ]
    );
}

#[test]
fn a_sticker_pack_without_the_item_fails() {
    let mut actions = vec![reply(SET, vec![json!(sticker_set(&[document(69, 1)]))])];
    actions.extend(once("missing", pack_spec(file(70), 70)));
    actions.push(json!(["count", SET]));
    let trace = run(actions);
    assert_eq!(trace, vec![failed(), json!(1)]);
}

#[test]
fn a_refused_sticker_pack_never_reports_and_blocks_the_key_until_everyone_leaves() {
    let spec = pack_spec(file(70), 70);
    let mut actions = vec![reply(
        SET,
        vec![
            json!("STICKERSET_INVALID"),
            json!(sticker_set(&[document(70, 9)])),
        ],
    )];
    actions.extend(never("a", spec.clone()));
    actions.extend(never("b", spec.clone()));
    actions.push(json!(["count", SET]));
    actions.push(json!(["cancel", "a"]));
    actions.extend(never("c", spec.clone()));
    actions.push(json!(["count", SET]));
    actions.push(json!(["cancel", "b"]));
    actions.push(json!(["cancel", "c"]));
    actions.extend(once("d", spec));
    actions.push(json!(["count", SET]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            pending(),
            pending(),
            json!(1),
            pending(),
            json!(1),
            ok(70, 9),
            json!(2),
        ]
    );
}

#[test]
fn an_unmodified_sticker_pack_reply_leaves_the_revalidation_waiting() {
    let trace = run(vec![
        reply(SET, vec![json!(words(&[0xd3f924eb]))]),
        json!(["start", "a", pack_spec(file(70), 70)]),
        json!(["peek", "a"]),
        json!(["start", "b", pack_spec(file(70), 70)]),
        json!(["peek", "b"]),
        json!(["count", SET]),
    ]);
    assert_eq!(trace, vec![json!("pending"), json!("pending"), json!(1)]);
}

#[test]
fn waiting_revalidations_share_one_request_until_the_last_one_leaves() {
    let slow = json!({"delay": 700, "bytes": sticker_set(&[document(70, 9)])});
    let spec = pack_spec(file(70), 70);
    let trace = run(vec![
        reply(SET, vec![slow.clone()]),
        json!(["start", "a", spec]),
        json!(["start", "b", spec]),
        json!(["start", "c", spec]),
        json!(["cancel", "c"]),
        json!(["wait", "a"]),
        json!(["wait", "b"]),
        json!(["peek", "c"]),
        json!(["count", SET]),
        reply(SET, vec![slow.clone(), slow]),
        json!(["start", "d", spec]),
        json!(["cancel", "d"]),
        json!(["start", "e", spec]),
        json!(["wait", "e"]),
        json!(["peek", "d"]),
        json!(["count", SET]),
    ]);
    assert_eq!(
        trace,
        vec![
            ok(70, 9),
            ok(70, 9),
            json!("pending"),
            json!(1),
            ok(70, 9),
            json!("pending"),
            json!(3),
        ]
    );
}

#[test]
fn a_standalone_sticker_is_refreshed_through_its_pack_and_other_standalones_fail() {
    let mut actions = vec![reply(
        SET,
        vec![
            json!(sticker_set(&[document(70, 9)])),
            json!(sticker_set(&[document(69, 1)])),
        ],
    )];
    let spec = |media: Value| json!({"kind": "standaloneMedia", "resource": ["document", 70], "media": media});
    actions.extend(once("sticker", spec(sticker(70, 600))));
    actions.extend(once("absent", spec(sticker(70, 600))));
    actions.extend(once("unpacked", spec(json!({"file": 70, "sticker": null}))));
    actions.extend(once("plain", spec(file(70))));
    actions.extend(once("image", spec(json!({"image": 70}))));
    actions.extend(once(
        "resource",
        json!({"kind": "standalone", "resource": ["document", 70]}),
    ));
    actions.push(json!(["requests", SET]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            ok(70, 9),
            failed(),
            failed(),
            failed(),
            failed(),
            failed(),
            json!([get_set(600), get_set(600)]),
        ]
    );
}

#[test]
fn a_sticker_from_an_unaddressable_or_secret_message_goes_through_its_pack() {
    let secret = json!({"peer": ["user", 55, 56], "id": 5, "secret": true});
    let spec = |message: Value, media: Value| json!({"kind": "message", "resource": ["document", 70], "message": message, "media": media});
    let mut actions = vec![reply(
        SET,
        vec![
            json!(sticker_set(&[document(70, 9)])),
            json!(sticker_set(&[document(70, 8)])),
        ],
    )];
    actions.extend(once("none", spec(json!({"none": true}), sticker(70, 600))));
    actions.extend(once("secret", spec(secret, sticker(70, 600))));
    actions.extend(never("plain", spec(json!({"none": true}), file(70))));
    actions.push(json!(["count", SET]));
    actions.push(json!(["count", MESSAGES]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![ok(70, 9), ok(70, 8), pending(), json!(2), json!(0)]
    );
}

fn in_message(message: Value, id: i64) -> Value {
    json!({"kind": "message", "resource": ["document", id], "message": message, "media": file(id)})
}

fn input_message(id: u32) -> Vec<u8> {
    vector(&[words(&[0xa676a322, id])])
}

#[test]
fn a_private_message_is_refetched_and_searched_for_the_file() {
    let reference = json!({"peer": ["user", 55, 56], "id": 8});
    let mut actions = vec![reply(
        MESSAGES,
        vec![
            json!(user_messages(&[message(
                0x59511722,
                55,
                8,
                document(80, 9)
            )])),
            json!(user_messages(&[message(
                0x59511722,
                55,
                8,
                document(81, 9)
            )])),
        ],
    )];
    for name in ["found", "replaced"] {
        actions.extend(once(name, in_message(reference.clone(), 80)));
    }
    actions.push(json!(["requests", MESSAGES]));
    let trace = run(actions);
    let request = [words(&[0x63c66506]), input_message(8)].concat();
    assert_eq!(trace, vec![ok(80, 9), failed(), json!(vec![request; 2])]);
}

#[test]
fn a_deleted_unmodified_or_refused_message_never_reports() {
    let reference = |id: u32| json!({"peer": ["user", 55, 56], "id": id});
    let mut actions = vec![reply(
        MESSAGES,
        vec![
            json!(user_messages(&[])),
            json!(words(&[0x74535f21, 0])),
            json!("MESSAGE_ID_INVALID"),
        ],
    )];
    for (name, id) in [("deleted", 8), ("unchanged", 9), ("refused", 10)] {
        actions.extend(never(name, in_message(reference(id), 80)));
    }
    actions.push(json!(["requests", MESSAGES]));
    let trace = run(actions);
    let request = |id: u32| [words(&[0x63c66506]), input_message(id)].concat();
    assert_eq!(
        trace,
        vec![
            pending(),
            pending(),
            pending(),
            json!([request(8), request(9), request(10)]),
        ]
    );
}

#[test]
fn channel_scheduled_and_quick_reply_messages_use_their_own_methods() {
    let in_channel = json!({"peer": ["channel", 77, 78], "id": 8});
    let scheduled = json!({"peer": ["user", 55, 56], "id": 9, "namespace": 3});
    let quick = json!({"peer": ["user", 55, 56], "id": 10, "namespace": 5, "thread": 4});
    let mut actions = vec![
        reply(
            CHANNEL,
            vec![json!(channel_messages(&[message(
                0xa2a5371e,
                77,
                8,
                document(80, 9)
            )]))],
        ),
        reply(
            SCHEDULED,
            vec![json!(user_messages(&[message(
                0x59511722,
                55,
                9,
                document(80, 8)
            )]))],
        ),
        reply(
            QUICK,
            vec![json!(user_messages(&[message(
                0x59511722,
                55,
                10,
                document(80, 7)
            )]))],
        ),
    ];
    actions.extend(once("channel", in_message(in_channel, 80)));
    actions.extend(once("scheduled", in_message(scheduled, 80)));
    actions.extend(once("quick", in_message(quick, 80)));
    actions.push(json!(["requests", CHANNEL]));
    actions.push(json!(["requests", SCHEDULED]));
    actions.push(json!(["requests", QUICK]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            ok(80, 9),
            ok(80, 8),
            ok(80, 7),
            sent(&[
                words(&[0xad8c9a23, 0xf35aec28]),
                long(77),
                long(78),
                input_message(8),
            ]),
            sent(&[
                words(&[0xbdbb0464, 0xdde8a54c]),
                long(55),
                long(56),
                vector(&[words(&[9])]),
            ]),
            sent(&[words(&[0x94a495c3, 1, 4]), vector(&[words(&[10])]), long(0),]),
        ]
    );
}

#[test]
fn a_quick_reply_without_a_shortcut_never_finishes() {
    let quick = json!({"peer": ["user", 55, 56], "id": 10, "namespace": 5});
    let trace = run(vec![
        json!(["start", "a", in_message(quick, 80)]),
        json!(["peek", "a"]),
        json!(["count", QUICK]),
    ]);
    assert_eq!(trace, vec![json!("pending"), json!(0)]);
}

#[test]
fn a_partial_reference_replaces_the_message_as_the_source() {
    let message = json!({"peer": ["user", 55, 56], "id": 8});
    let mut actions = vec![
        reply(GIFS, vec![json!(gifs(&[document(80, 9)]))]),
        reply(FAVED, vec![json!(faved(&[document(80, 9)]))]),
    ];
    let spec = |media: Value| json!({"kind": "message", "resource": ["document", 80], "message": message, "media": media});
    actions.extend(once(
        "file",
        spec(json!({"file": 80, "partial": "savedGif"})),
    ));
    actions.extend(once(
        "image",
        spec(json!({"image": 80, "partial": "savedSticker"})),
    ));
    actions.push(json!(["count", GIFS]));
    actions.push(json!(["count", FAVED]));
    actions.push(json!(["count", MESSAGES]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![ok(80, 9), failed(), json!(1), json!(1), json!(0)]
    );
}

fn in_web_page(url: Value, id: i64) -> Value {
    json!({"kind": "webPage", "resource": ["document", id], "url": url, "page": 900, "media": file(id)})
}

#[test]
fn a_web_page_is_refetched_by_url_and_must_keep_its_id() {
    let mut actions = vec![reply(
        WEB,
        vec![
            json!(web_page(900, document(90, 9))),
            json!(web_page(900, document(91, 9))),
            json!(web_page(901, document(90, 9))),
            json!("WEBPAGE_NOT_FOUND"),
        ],
    )];
    for (name, url) in [("same", "http://a"), ("changed", "http://b")] {
        actions.extend(once(name, in_web_page(json!(url), 90)));
    }
    for (name, url) in [("moved", "http://c"), ("refused", "http://d")] {
        actions.extend(never(name, in_web_page(json!(url), 90)));
    }
    actions.extend(never("unknown", in_web_page(Value::Null, 90)));
    actions.push(json!(["requests", WEB]));
    let trace = run(actions);
    assert_eq!(
        trace,
        vec![
            ok(90, 9),
            failed(),
            pending(),
            pending(),
            pending(),
            json!([
                web_request("http://a"),
                web_request("http://b"),
                web_request("http://c"),
                web_request("http://d"),
            ]),
        ]
    );
}

#[test]
fn background_revalidation_fetches_through_a_download_worker() {
    let reference = json!({"peer": ["user", 55, 56], "id": 8});
    let mut spec = in_message(reference, 80);
    spec["background"] = json!(true);
    let mut actions = vec![reply(
        MESSAGES,
        vec![json!(user_messages(&[message(
            0x59511722,
            55,
            8,
            document(80, 9)
        )]))],
    )];
    actions.extend(once("a", spec));
    actions.push(json!(["count", MESSAGES]));
    let trace = run(actions);
    assert_eq!(trace, vec![ok(80, 9), json!(1)]);
}
