use serde_json::{json, Value};

const MESSAGES: &str = "messages.getMessages";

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

fn size(name: &str) -> Vec<u8> {
    [words(&[0x75c78e60]), text(name), words(&[10, 10, 100])].concat()
}

fn document_with(id: i64, flags: u32, thumbs: Vec<u8>, reference: u8) -> Vec<u8> {
    [
        words(&[0x8fd4c4d8, flags]),
        long(id),
        long(5),
        blob(&[reference]),
        words(&[1000]),
        text("video/mp4"),
        long(10),
        thumbs,
        words(&[2]),
        vector(&[]),
    ]
    .concat()
}

fn document(id: i64) -> Vec<u8> {
    document_with(id, 0, Vec::new(), 9)
}

fn photo(id: i64, video: bool) -> Vec<u8> {
    let mut data = [
        words(&[0xfb197a65, if video { 2 } else { 0 }]),
        long(id),
        long(5),
        blob(&[9]),
        words(&[1000]),
        vector(&[size("x")]),
    ]
    .concat();
    if video {
        data.extend(vector(&[[
            words(&[0xde33b094, 0]),
            text("u"),
            words(&[10, 10, 100]),
        ]
        .concat()]));
    }
    data.extend(words(&[2]));
    data
}

fn photo_media(id: i64, video: bool) -> Vec<u8> {
    [words(&[0xe216eb63, 1]), photo(id, video)].concat()
}

fn live_photo_media(id: i64, video: i64) -> Vec<u8> {
    [
        words(&[0xe216eb63, 0x11]),
        photo(id, false),
        document(video),
    ]
    .concat()
}

fn document_media(document: Vec<u8>) -> Vec<u8> {
    [words(&[0x52d8ccd9, 1]), document].concat()
}

fn user() -> Vec<u8> {
    [
        words(&[0xb1b8cc83, 3, 0]),
        long(55),
        long(56),
        text("Sender"),
    ]
    .concat()
}

fn reply_with(message: Vec<u8>) -> Vec<u8> {
    [
        words(&[0x1d73e7ea]),
        vector(&[message]),
        vector(&[]),
        vector(&[]),
        vector(&[user()]),
    ]
    .concat()
}

fn message(media: Vec<u8>) -> Vec<u8> {
    reply_with(
        [
            words(&[0xf901a47e, 0x200, 0, 8, 0x59511722]),
            long(55),
            words(&[100]),
            text("m"),
            media,
        ]
        .concat(),
    )
}

fn service(action: Vec<u8>) -> Vec<u8> {
    reply_with(
        [
            words(&[0x7a800e0a, 0, 8, 0x59511722]),
            long(55),
            words(&[100]),
            action,
        ]
        .concat(),
    )
}

fn web_media(flags: u32, parts: Vec<Vec<u8>>) -> Vec<u8> {
    let page = [
        words(&[0xe89c45b2, flags]),
        long(900),
        text("u"),
        text("d"),
        words(&[0]),
        parts.concat(),
    ]
    .concat();
    [words(&[0xddf10c3b, 0]), page].concat()
}

fn run(cases: Vec<(Vec<u8>, Value)>) -> Vec<Value> {
    super::require_linked_backend();
    let replies: Vec<Value> = cases.iter().map(|(reply, _)| json!(reply)).collect();
    let mut actions = vec![json!(["reply", MESSAGES, replies])];
    for (index, (_, resource)) in cases.iter().enumerate() {
        let name = format!("case{index}");
        let spec = json!({"kind": "message", "resource": resource,
            "message": {"peer": ["user", 55, 56], "id": 8}, "media": {"file": 1}});
        actions.push(json!(["start", name, spec]));
        actions.push(json!(["wait", name]));
    }
    let out = crate::common::batch(
        "linked-net_revalidate_media",
        &[json!({"actions": actions})],
    );
    out[0].as_array().unwrap().clone()
}

fn found(id: &str) -> Value {
    json!(["ok", id, [9], null])
}

fn failed() -> Value {
    json!(["failed"])
}

fn doc(id: i64) -> Value {
    json!(["document", id])
}

fn document_id(id: i64) -> String {
    format!("telegram-cloud-document-2-{id}")
}

fn picture(id: i64, size: &str) -> Value {
    json!(["photo", id, size])
}

fn picture_id(id: i64, size: &str) -> String {
    format!("telegram-cloud-photo-size-2-{id}-{size}")
}

#[test]
fn photo_messages_are_searched_in_sizes_animations_and_live_video() {
    let trace = run(vec![
        (message(photo_media(10, false)), picture(10, "x")),
        (message(photo_media(10, false)), picture(10, "y")),
        (message(photo_media(10, true)), picture(10, "u")),
        (message(live_photo_media(10, 11)), doc(11)),
        (message(live_photo_media(10, 11)), doc(12)),
    ]);
    assert_eq!(
        trace,
        vec![
            found(&picture_id(10, "x")),
            failed(),
            found(&picture_id(10, "u")),
            found(&document_id(11)),
            failed(),
        ]
    );
}

#[test]
fn document_messages_are_searched_in_thumbnails_covers_and_alternatives() {
    let thumbed = document_with(20, 1, vector(&[size("m")]), 9);
    let covered = [words(&[0x52d8ccd9, 0x201]), document(20), photo(21, false)].concat();
    let alternative = [
        words(&[0x52d8ccd9, 0x21]),
        document(20),
        vector(&[document(22)]),
    ]
    .concat();
    let thumbnail = json!(["documentSize", 20, "m"]);
    let trace = run(vec![
        (message(document_media(thumbed.clone())), thumbnail),
        (
            message(document_media(thumbed)),
            json!(["documentSize", 20, "x"]),
        ),
        (message(covered), picture(21, "x")),
        (message(alternative.clone()), doc(22)),
        (message(alternative), doc(23)),
    ]);
    assert_eq!(
        trace,
        vec![
            found("telegram-cloud-document-size-2-20-m"),
            failed(),
            found(&picture_id(21, "x")),
            found(&document_id(22)),
            failed(),
        ]
    );
}

#[test]
fn link_previews_are_searched_in_photo_document_and_instant_page() {
    let page = |photo_id: i64, document_id: i64| {
        [
            words(&[0x98657f0d, 0]),
            text("u"),
            vector(&[]),
            vector(&[photo(photo_id, false)]),
            vector(&[document(document_id)]),
        ]
        .concat()
    };
    let both = || web_media(0x210, vec![photo(30, false), document(31)]);
    let instant = || web_media(0x400, vec![page(32, 33)]);
    let trace = run(vec![
        (message(both()), picture(30, "x")),
        (message(both()), doc(31)),
        (message(instant()), picture(32, "x")),
        (message(instant()), doc(33)),
        (message(instant()), doc(34)),
    ]);
    assert_eq!(
        trace,
        vec![
            found(&picture_id(30, "x")),
            found(&document_id(31)),
            found(&picture_id(32, "x")),
            found(&document_id(33)),
            failed(),
        ]
    );
}

#[test]
fn games_are_searched_in_their_photo_and_animation() {
    let game = || {
        [
            words(&[0xfdb19008, 0xbdf9653b, 1]),
            long(1),
            long(2),
            text("g"),
            text("Game"),
            text("about"),
            photo(40, false),
            document(41),
        ]
        .concat()
    };
    let trace = run(vec![
        (message(game()), picture(40, "x")),
        (message(game()), doc(41)),
        (message(game()), doc(42)),
    ]);
    assert_eq!(
        trace,
        vec![
            found(&picture_id(40, "x")),
            found(&document_id(41)),
            failed(),
        ]
    );
}

fn entities(value: &str) -> Vec<u8> {
    [words(&[0x751f3146]), text(value), vector(&[])].concat()
}

#[test]
fn polls_are_searched_in_the_attachment_answers_and_solution() {
    let answer = [
        words(&[0x4b7d786a, 1]),
        entities("yes"),
        blob(&[0]),
        document_media(document(51)),
    ]
    .concat();
    let poll = || {
        [
            words(&[0x773f4e66, 1, 0x966e2dbf]),
            long(7),
            words(&[0]),
            entities("q"),
            vector(&[answer.clone()]),
            long(0),
            words(&[0xba7bb15e, 0x30]),
            text("because"),
            vector(&[]),
            document_media(document(52)),
            document_media(document(50)),
        ]
        .concat()
    };
    let trace = run(vec![
        (message(poll()), doc(50)),
        (message(poll()), doc(51)),
        (message(poll()), doc(52)),
        (message(poll()), doc(53)),
    ]);
    assert_eq!(
        trace,
        vec![
            found(&document_id(50)),
            found(&document_id(51)),
            found(&document_id(52)),
            failed(),
        ]
    );
}

#[test]
fn paid_media_is_searched_in_its_opened_items() {
    let paid = || {
        [
            words(&[0xa8852491]),
            long(5),
            vector(&[[words(&[0xee479c64]), document_media(document(60))].concat()]),
        ]
        .concat()
    };
    let trace = run(vec![(message(paid()), doc(60)), (message(paid()), doc(61))]);
    assert_eq!(trace, vec![found(&document_id(60)), failed()]);
}

#[test]
fn photo_service_messages_are_searched_in_their_photo() {
    let changed = |constructor: u32| [words(&[constructor]), photo(70, false)].concat();
    let trace = run(vec![
        (service(changed(0x7fcb13a8)), picture(70, "x")),
        (service(changed(0x57de635e)), picture(70, "x")),
        (service(changed(0x7fcb13a8)), picture(71, "x")),
        (service(words(&[0x4792929b])), picture(70, "x")),
    ]);
    assert_eq!(
        trace,
        vec![
            found(&picture_id(70, "x")),
            found(&picture_id(70, "x")),
            failed(),
            failed(),
        ]
    );
}

#[test]
fn rich_messages_are_searched_in_their_page_media() {
    let rich = |document_id: i64| {
        reply_with(
            [
                words(&[0xf901a47e, 0, 0x2000, 8, 0x59511722]),
                long(55),
                words(&[100]),
                text(""),
                words(&[0xbaf39d8b, 0]),
                vector(&[]),
                vector(&[]),
                vector(&[document(document_id)]),
            ]
            .concat(),
        )
    };
    let trace = run(vec![(rich(80), doc(80)), (rich(81), doc(80))]);
    assert_eq!(trace, vec![found(&document_id(80)), failed()]);
}
