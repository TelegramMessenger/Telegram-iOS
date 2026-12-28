use serde_json::{json, Value};

type B = Vec<u8>;
const SUITE: &str = "linked-msg_tags";

fn i(x: u32) -> B {
    x.to_le_bytes().to_vec()
}
fn l(x: i64) -> B {
    x.to_le_bytes().to_vec()
}
fn d(x: f64) -> B {
    x.to_le_bytes().to_vec()
}
fn y(data: &[u8]) -> B {
    let mut out = vec![data.len() as u8];
    out.extend_from_slice(data);
    out.resize((out.len() + 3) & !3, 0);
    out
}
fn s(text: &str) -> B {
    y(text.as_bytes())
}
fn v(items: &[B]) -> B {
    [i(0x1cb5c415), i(items.len() as u32), items.concat()].concat()
}
fn t(id: u32, parts: &[B]) -> B {
    [i(id), parts.concat()].concat()
}
fn tf(id: u32, flags: u32, parts: &[B]) -> B {
    [i(id), i(flags), parts.concat()].concat()
}

fn message(flags: u32, flags2: u32, parts: &[B]) -> Value {
    let bytes = [
        i(0xf901a47e),
        i(flags),
        i(flags2),
        i(5),
        t(0x59511722, &[l(10)]),
        i(100),
        s(""),
        parts.concat(),
    ]
    .concat();
    json!({"op":"tags","bytes":bytes})
}
fn file_name() -> B {
    t(0x15590068, &[s("a.tgs")])
}
fn document(id: i64, mime: &str, attributes: &[B]) -> B {
    tf(
        0x8fd4c4d8,
        0,
        &[
            l(id),
            l(1),
            y(&[3]),
            i(9),
            s(mime),
            l(9),
            i(2),
            v(attributes),
        ],
    )
}
fn attached(mime: &str, attributes: &[B]) -> Value {
    message(
        1 << 9,
        0,
        &[tf(0x52d8ccd9, 1, &[document(21, mime, attributes)])],
    )
}
fn rich(documents: &[B], ids: &[i64]) -> Value {
    let empty = t(0xdc3d824f, &[]);
    let caption = t(0x6f747657, &[empty.clone(), empty]);
    let blocks: Vec<B> = ids
        .iter()
        .map(|id| t(0x804361ea, &[l(*id), caption.clone()]))
        .collect();
    message(
        0,
        1 << 13,
        &[tf(0xbaf39d8b, 0, &[v(&blocks), v(&[]), v(documents)])],
    )
}
fn linked_page() -> Value {
    let page = tf(0xe89c45b2, 0, &[l(5), s("u"), s("d"), i(0)]);
    message(1 << 9, 0, &[tf(0xddf10c3b, 0, &[page])])
}
fn channel() -> B {
    tf(
        0x7ad15240,
        (1 << 13) | (1 << 5),
        &[i(0), l(30), l(777), s("chan"), i(0x37c1011c), i(1)],
    )
}

fn check(inputs: Vec<Value>, expected: Vec<Value>) {
    super::require_linked_backend();
    assert_eq!(crate::common::batch(SUITE, &inputs), expected);
}

#[test]
fn tags_skip_animated_stickers_and_cover_pages_and_rich_audio() {
    let sticker = "application/x-tgsticker";
    check(
        vec![
            linked_page(),
            attached(sticker, &[file_name()]),
            attached(sticker, &[]),
            attached("text/plain", &[file_name()]),
            rich(&[document(31, "text/plain", &[file_name()])], &[31]),
            rich(&[document(32, sticker, &[file_name()])], &[32]),
            rich(&[document(33, sticker, &[])], &[33]),
        ],
        vec![
            json!([8, 0]),
            json!([0, 0]),
            json!([2, 0]),
            json!([2, 0]),
            json!([2, 0]),
            json!([0, 0]),
            json!([2, 0]),
        ],
    );
}

#[test]
fn channel_post_areas_need_a_stored_channel_with_an_access_hash() {
    let post = [
        i(0x2271f2bf),
        tf(0xcfc9e002, 0, &[d(1.0), d(2.0), d(3.0), d(4.0), d(5.0)]),
        t(0xf35aec28, &[l(30), l(777)]),
        i(9),
    ]
    .concat();
    let hex: String = post.iter().map(|b| format!("{b:02x}")).collect();
    check(
        vec![
            json!({"op":"area","transaction":true}),
            json!({"op":"area","bytes":channel(),"transaction":false}),
            json!({"op":"area","bytes":channel(),"transaction":true}),
        ],
        vec![json!([]), json!([]), json!([hex])],
    );
}
