use serde_json::{json, Value};

type Bytes = Vec<u8>;

struct Tl(Bytes);

impl Tl {
    fn new(constructor: u32) -> Self {
        Tl(constructor.to_le_bytes().to_vec())
    }
    fn i(mut self, value: i32) -> Self {
        self.0.extend(value.to_le_bytes());
        self
    }
    fn l(mut self, value: i64) -> Self {
        self.0.extend(value.to_le_bytes());
        self
    }
    fn b(mut self, value: &[u8]) -> Self {
        assert!(value.len() < 254);
        self.0.push(value.len() as u8);
        self.0.extend_from_slice(value);
        while self.0.len() % 4 != 0 {
            self.0.push(0);
        }
        self
    }
    fn s(self, value: &str) -> Self {
        self.b(value.as_bytes())
    }
    fn o(mut self, value: Bytes) -> Self {
        self.0.extend(value);
        self
    }
    fn v(self, values: &[Bytes]) -> Self {
        self.i(0x1cb5c415).i(values.len() as i32).o(values.concat())
    }
    fn end(self) -> Bytes {
        self.0
    }
}

fn user_peer(id: i64) -> Bytes {
    Tl::new(0x59511722).l(id).end()
}

fn chat_peer(id: i64) -> Bytes {
    Tl::new(0x36c6019a).l(id).end()
}

fn channel_peer(id: i64) -> Bytes {
    Tl::new(0xa2a5371e).l(id).end()
}

fn message(flags: i32, flags2: i32, id: i32, peer: Bytes, tail: Bytes) -> Bytes {
    Tl::new(0xf901a47e)
        .i(flags)
        .i(flags2)
        .i(id)
        .o(peer)
        .o(tail)
        .end()
}

fn body(date: i32, text: &str) -> Bytes {
    Tl(vec![]).i(date).s(text).end()
}

fn plain(id: i32, peer: Bytes) -> Bytes {
    message(0, 0, id, peer, body(1000, ""))
}

fn with_media(id: i32, media: Bytes) -> Bytes {
    message(
        1 << 9,
        0,
        id,
        user_peer(5),
        [body(1000, ""), media].concat(),
    )
}

fn empty_message(id: i32, peer: Option<Bytes>) -> Bytes {
    let flags = i32::from(peer.is_some());
    Tl::new(0x90a6ca84)
        .i(flags)
        .i(id)
        .o(peer.unwrap_or_default())
        .end()
}

fn service_message(id: i32, peer: Bytes) -> Bytes {
    Tl::new(0x7a800e0a)
        .i(0)
        .i(id)
        .o(peer)
        .i(1001)
        .o(Tl::new(0xb6aef7b0).end())
        .end()
}

fn size(kind: &str) -> Bytes {
    Tl::new(0x75c78e60).s(kind).i(90).i(60).i(4096).end()
}

fn cached_size(kind: &str, data: &[u8]) -> Bytes {
    Tl::new(0x21e1ad6).s(kind).i(9).i(6).b(data).end()
}

fn photo(id: i64, sizes: &[Bytes]) -> Bytes {
    Tl::new(0xfb197a65)
        .i(0)
        .l(id)
        .l(id + 1)
        .b(&[1, 2])
        .i(500)
        .v(sizes)
        .i(4)
        .end()
}

fn document(id: i64, thumbs: Option<&[Bytes]>) -> Bytes {
    let tl = Tl::new(0x8fd4c4d8)
        .i(i32::from(thumbs.is_some()))
        .l(id)
        .l(id + 1)
        .b(&[3])
        .i(500)
        .s("image/webp")
        .l(12);
    let tl = match thumbs {
        Some(thumbs) => tl.v(thumbs),
        None => tl,
    };
    tl.i(2).v(&[]).end()
}

fn photo_media(photo: Option<Bytes>) -> Bytes {
    Tl::new(0xe216eb63)
        .i(i32::from(photo.is_some()))
        .o(photo.unwrap_or_default())
        .end()
}

fn document_media(document: Option<Bytes>) -> Bytes {
    Tl::new(0x52d8ccd9)
        .i(i32::from(document.is_some()))
        .o(document.unwrap_or_default())
        .end()
}

fn web_page(photo: Option<Bytes>, document: Option<Bytes>) -> Bytes {
    let flags =
        if photo.is_some() { 1 << 4 } else { 0 } | if document.is_some() { 1 << 9 } else { 0 };
    let page = Tl::new(0xe89c45b2)
        .i(flags)
        .l(70)
        .s("u")
        .s("d")
        .i(1)
        .o(photo.unwrap_or_default())
        .o(document.unwrap_or_default())
        .end();
    Tl::new(0xddf10c3b).i(0).o(page).end()
}

fn story_item(id: i32) -> Bytes {
    Tl::new(0x53a1f8f1)
        .i(0)
        .i(id)
        .i(10)
        .i(20)
        .o(Tl::new(0x3ded6320).end())
        .end()
}

fn story_media(peer: Bytes, id: i32, item: Option<Bytes>) -> Bytes {
    Tl::new(0x68cb6283)
        .i(i32::from(item.is_some()))
        .o(peer)
        .i(id)
        .o(item.unwrap_or_default())
        .end()
}

fn photo_resource(id: i64, spec: &str, data: &[u8]) -> Value {
    json!({"id":format!("telegram-cloud-photo-size-4-{id}-{spec}"),"data":data,"photo":[4,id,id+1],"spec":spec,"reference":[1,2]})
}

fn document_resource(id: i64, spec: &str, data: &[u8]) -> Value {
    json!({"id":format!("telegram-cloud-document-size-2-{id}-{spec}"),"data":data,"document":[2,id,id+1],"spec":spec,"reference":[3]})
}

fn case(kind: &str, bytes: Bytes) -> Value {
    json!({"kind":kind,"bytes":bytes})
}

fn check(cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let observed = crate::common::batch("linked-acct_message_utils", &[json!({"cases":inputs})]);
    let observed = observed[0].as_array().expect("observation list").clone();
    for (index, (actual, wanted)) in observed.iter().zip(&expected).enumerate() {
        assert_eq!(actual, wanted, "case {index}");
    }
    assert_eq!(observed.len(), expected.len());
}

fn seen(raw: i32, id: Value, local: Value, peer: Value, date: Value) -> Value {
    json!({"raw":raw,"id":id,"local":local,"peer":peer,"date":date,"resources":null,"stories":null})
}

struct Ephemeral {
    flags: i32,
    from: Bytes,
    peer: Option<Bytes>,
    receiver: i64,
    media: Option<Bytes>,
    anchor: Option<i32>,
}

fn ephemeral(value: Ephemeral) -> Bytes {
    let flags = value.flags
        | if value.peer.is_some() { 1 << 9 } else { 0 }
        | if value.media.is_some() { 1 << 3 } else { 0 }
        | if value.anchor.is_some() { 1 << 11 } else { 0 };
    let mut tl = Tl::new(0xfb9b5858)
        .i(flags)
        .i(50)
        .o(value.from)
        .o(value.peer.unwrap_or_default())
        .l(value.receiver)
        .i(1000)
        .s("e")
        .o(value.media.unwrap_or_default());
    if let Some(anchor) = value.anchor {
        tl = tl.i(anchor);
    }
    tl.end()
}

#[test]
fn message_identity_uses_requested_namespace_only_for_plain_messages() {
    check(vec![
        (
            case("message", plain(11, user_peer(5))),
            seen(
                11,
                json!([0, 5, 0, 11]),
                json!([0, 5, 1, 11]),
                json!([0, 5]),
                json!(1000),
            ),
        ),
        (
            case(
                "message",
                message(0, 1 << 4, 12, channel_peer(7), body(1002, "")),
            ),
            seen(
                12,
                json!([2, 7, 3, 12]),
                json!([2, 7, 3, 12]),
                json!([2, 7]),
                json!(1002),
            ),
        ),
        (
            case("message", empty_message(13, Some(chat_peer(9)))),
            seen(
                13,
                json!([1, 9, 0, 13]),
                json!([1, 9, 0, 13]),
                json!([1, 9]),
                json!(null),
            ),
        ),
        (
            case("message", empty_message(14, None)),
            seen(14, json!(null), json!(null), json!(null), json!(null)),
        ),
        (
            case("message", service_message(15, user_peer(5))),
            seen(
                15,
                json!([0, 5, 0, 15]),
                json!([0, 5, 0, 15]),
                json!([0, 5]),
                json!(1001),
            ),
        ),
    ]);
}

#[test]
fn inline_thumbnails_are_taken_from_the_first_cached_size_of_each_media() {
    let photo_sizes = [size("x"), cached_size("s", &[9, 8]), cached_size("m", &[7])];
    let document_sizes = [size("x"), cached_size("t", &[6, 5, 4])];
    let photo_only = json!([photo_resource(30, "s", &[9, 8])]);
    let document_only = json!([document_resource(40, "t", &[6, 5, 4])]);
    let media = |bytes: Bytes, resources: Value, stories: Value| {
        (
            case("media", bytes),
            json!({"resources":resources,"stories":stories}),
        )
    };
    let none = || json!(null);
    check(vec![
        media(
            photo_media(Some(photo(30, &photo_sizes))),
            photo_only.clone(),
            none(),
        ),
        media(photo_media(Some(photo(30, &[size("x")]))), none(), none()),
        media(
            photo_media(Some(Tl::new(0x2331b22d).l(30).end())),
            none(),
            none(),
        ),
        media(photo_media(None), none(), none()),
        media(
            document_media(Some(document(40, Some(&document_sizes)))),
            document_only.clone(),
            none(),
        ),
        media(
            document_media(Some(document(40, Some(&[size("x")])))),
            none(),
            none(),
        ),
        media(document_media(Some(document(40, None))), none(), none()),
        media(
            document_media(Some(Tl::new(0x36f8c871).l(40).end())),
            none(),
            none(),
        ),
        media(document_media(None), none(), none()),
        media(
            web_page(
                Some(photo(30, &photo_sizes)),
                Some(document(40, Some(&document_sizes))),
            ),
            json!([photo_only[0], document_only[0]]),
            none(),
        ),
        media(
            web_page(None, Some(document(40, Some(&document_sizes)))),
            document_only.clone(),
            none(),
        ),
        media(
            web_page(Some(photo(30, &[])), Some(document(40, None))),
            none(),
            none(),
        ),
        media(web_page(None, None), none(), none()),
        media(
            Tl::new(0xddf10c3b)
                .i(0)
                .o(Tl::new(0x211a1788).i(0).l(70).end())
                .end(),
            none(),
            none(),
        ),
        media(
            story_media(channel_peer(8), 21, Some(story_item(21))),
            none(),
            json!([[[2, 8], 21, 21]]),
        ),
        media(story_media(channel_peer(8), 21, None), none(), none()),
        media(Tl::new(0x3ded6320).end(), none(), none()),
        (
            case(
                "message",
                with_media(16, photo_media(Some(photo(30, &photo_sizes)))),
            ),
            json!({"raw":16,"id":[0,5,0,16],"local":[0,5,1,16],"peer":[0,5],"date":1000,
                "resources":photo_only,"stories":null}),
        ),
        (
            case(
                "message",
                with_media(17, story_media(user_peer(6), 22, Some(story_item(22)))),
            ),
            json!({"raw":17,"id":[0,5,0,17],"local":[0,5,1,17],"peer":[0,5],"date":1000,
                "resources":null,"stories":[[[0,6],22,22]]}),
        ),
    ]);
}

#[test]
fn ephemeral_messages_resolve_their_chat_from_direction_recipient_and_template_flags() {
    let message = |flags, from, peer, anchor| Ephemeral {
        flags,
        from,
        peer,
        receiver: 20,
        media: None,
        anchor,
    };
    let at = |kind_peer: Value, namespace: i32| {
        let id = json!([kind_peer[0], kind_peer[1], namespace, 50]);
        json!({"peer":kind_peer,"id":id,"resources":null,"stories":null})
    };
    check(vec![
        (
            case(
                "ephemeral",
                ephemeral(message(
                    1 << 5,
                    user_peer(30),
                    Some(channel_peer(7)),
                    Some(1),
                )),
            ),
            at(json!([2, 7]), 9),
        ),
        (
            case(
                "ephemeral",
                ephemeral(message(1 << 5, user_peer(30), None, None)),
            ),
            json!({"peer":null,"id":null,"resources":null,"stories":null}),
        ),
        (
            case("ephemeral", ephemeral(message(1, user_peer(1), None, None))),
            at(json!([0, 20]), 7),
        ),
        (
            case(
                "ephemeral",
                ephemeral(message(1, user_peer(1), Some(chat_peer(9)), None)),
            ),
            at(json!([1, 9]), 7),
        ),
        (
            case(
                "ephemeral",
                ephemeral(message(0, user_peer(30), Some(chat_peer(9)), None)),
            ),
            at(json!([1, 9]), 7),
        ),
        (
            case(
                "ephemeral",
                ephemeral(message(0, user_peer(30), Some(user_peer(20)), None)),
            ),
            at(json!([0, 30]), 7),
        ),
        (
            case(
                "ephemeral",
                ephemeral(message(0, user_peer(30), None, Some(77))),
            ),
            at(json!([0, 30]), 8),
        ),
        (
            case(
                "ephemeral",
                ephemeral(Ephemeral {
                    flags: 0,
                    from: user_peer(30),
                    peer: None,
                    receiver: 20,
                    media: Some(story_media(user_peer(30), 4, Some(story_item(4)))),
                    anchor: None,
                }),
            ),
            json!({"peer":[0,30],"id":[0,30,7,50],"resources":null,"stories":[[[0,30],4,4]]}),
        ),
        (
            case(
                "ephemeral",
                ephemeral(Ephemeral {
                    flags: 0,
                    from: user_peer(30),
                    peer: None,
                    receiver: 20,
                    media: Some(document_media(Some(document(
                        40,
                        Some(&[cached_size("t", &[1])]),
                    )))),
                    anchor: None,
                }),
            ),
            json!({"peer":[0,30],"id":[0,30,7,50],"resources":[document_resource(40,"t",&[1])],"stories":null}),
        ),
    ]);
}

#[test]
fn attaching_sticker_references_marks_uploaded_media_and_leaves_other_media_alone() {
    let file = || Tl::new(0xf52ff27f).l(1).i(1).s("n").s("").end();
    let sticker = |id: i64| Tl::new(0x1abfb575).l(id).l(id + 1).b(&[7]).end();
    let has_stickers = || Tl::new(0x9801d2f7).end();
    let filename = || Tl::new(0x15590068).s("a").end();
    let uploaded_document = |flags: i32, attributes: &[Bytes], stickers: Option<&[Bytes]>| {
        let tl = Tl::new(0x37c9330)
            .i(flags)
            .o(file())
            .s("image/webp")
            .v(attributes);
        match stickers {
            Some(stickers) => tl.v(stickers),
            None => tl,
        }
        .end()
    };
    let uploaded_photo = |flags: i32, stickers: Option<&[Bytes]>| {
        let tl = Tl::new(0x7d8375da).i(flags).o(file());
        match stickers {
            Some(stickers) => tl.v(stickers),
            None => tl,
        }
        .end()
    };
    let attach = |input: Bytes, ids: Option<Vec<i64>>, output: Bytes| {
        (
            json!({"kind":"inputMedia","bytes":input,"stickers":ids}),
            json!(output),
        )
    };
    let empty = Tl::new(0x9664f57f).end();
    check(vec![
        attach(
            uploaded_document(1 << 4, &[filename()], None),
            Some(vec![80, 90]),
            uploaded_document(
                (1 << 4) | 1,
                &[filename(), has_stickers()],
                Some(&[sticker(80), sticker(90)]),
            ),
        ),
        attach(
            uploaded_document(0, &[filename()], None),
            None,
            uploaded_document(0, &[filename()], None),
        ),
        attach(
            uploaded_photo(0, None),
            Some(vec![80]),
            uploaded_photo(1, Some(&[sticker(80)])),
        ),
        attach(
            uploaded_photo(1 << 2, None),
            None,
            uploaded_photo(1 << 2, None),
        ),
        attach(empty.clone(), Some(vec![80]), empty),
    ]);
}
