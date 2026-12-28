use super::wire::*;
use super::SUITE;
use serde_json::{json, Value};

pub fn run(kind: &str, records: &[Rec], want: &[&str]) -> Value {
    super::super::require_linked_backend();
    observe(SUITE, kind, records, want)
}

pub fn assert_round_trip(kind: &str, records: &[Rec]) {
    let out = run(kind, records, &["bytes"]);
    assert_eq!(out["bytes"], hexes(records));
}

pub fn assert_decodes(kind: &str, cases: &[(Rec, Rec)]) {
    let stored: Vec<Rec> = cases.iter().map(|case| case.0.clone()).collect();
    let written: Vec<Rec> = cases.iter().map(|case| case.1.clone()).collect();
    let out = run(kind, &stored, &["bytes"]);
    assert_eq!(out["bytes"], hexes(&written));
}

pub fn assert_equality_follows_content(kind: &str, distinct: &[Rec]) {
    let mut records = distinct.to_vec();
    records.extend_from_slice(distinct);
    let encoded: Vec<Vec<u8>> = records.iter().map(bytes).collect();
    let expected: Vec<String> = encoded
        .iter()
        .map(|left| {
            encoded
                .iter()
                .map(|right| if left == right { '1' } else { '0' })
                .collect()
        })
        .collect();
    let out = run(kind, &records, &["matrix"]);
    assert_eq!(out["matrix"], json!(expected));
}

pub fn tagged(tag: i32, mut rest: Vec<(&'static str, V)>) -> Rec {
    rest.insert(0, ("r", i(tag)));
    rest
}

pub fn plain(value: &str) -> Rec {
    tagged(1, vec![("s", s(value))])
}

pub fn words(value: &str) -> V {
    o("RichText", plain(value))
}

pub fn list(kind: &'static str, records: Vec<Rec>) -> V {
    oa(records.into_iter().map(|record| (kind, record)).collect())
}

pub fn text_block(tag: i32, value: &str) -> Rec {
    tagged(tag, vec![("t", words(value))])
}

pub fn paragraph(value: &str) -> Rec {
    text_block(6, value)
}

pub fn caption_record(value: &str, credit: &str) -> Rec {
    vec![("t", words(value)), ("c", words(credit))]
}

pub fn caption(value: &str) -> V {
    o("InstantPageCaption", caption_record(value, "by"))
}

pub fn optional<T: Copy>(value: Option<T>, make: fn(T) -> V) -> V {
    value.map(make).unwrap_or(V::Nil)
}

pub fn text_value(value: Option<&str>) -> V {
    value.map(s).unwrap_or(V::Nil)
}

pub fn heading(value: &str, level: i32) -> Rec {
    tagged(28, vec![("t", words(value)), ("l", i(level))])
}

pub fn preformatted(value: &str, language: Option<&str>) -> Rec {
    tagged(7, vec![("t", words(value)), ("l", text_value(language))])
}

pub fn author_date(author: &str, date: i32) -> Rec {
    tagged(3, vec![("a", words(author)), ("d", i(date))])
}

pub fn formula(latex: &str) -> Rec {
    tagged(29, vec![("l", s(latex))])
}

pub fn anchor(name: &str) -> Rec {
    tagged(10, vec![("s", s(name))])
}

pub fn text_item(value: &str, number: Option<&str>, check: Option<i32>) -> Rec {
    tagged(
        1,
        vec![
            ("t", words(value)),
            ("n", text_value(number)),
            ("ck", optional(check, i)),
        ],
    )
}

pub fn blocks_item(blocks: Vec<Rec>, number: Option<&str>, check: Option<i32>) -> Rec {
    tagged(
        2,
        vec![
            ("b", list("InstantPageBlock", blocks)),
            ("n", text_value(number)),
            ("ck", optional(check, i)),
        ],
    )
}

pub fn list_block(items: Vec<Rec>, ordered: i32) -> Rec {
    tagged(
        11,
        vec![
            ("ml", list("InstantPageListItem", items)),
            ("o", i(ordered)),
        ],
    )
}

pub fn quote(blocks: Vec<Rec>, caption: &str, collapsed: Option<i32>) -> Rec {
    let mut record = tagged(
        12,
        vec![
            ("b", list("InstantPageBlock", blocks)),
            ("c", words(caption)),
        ],
    );
    if let Some(collapsed) = collapsed {
        record.push(("qcol", i(collapsed)));
    }
    record
}

pub fn pull_quote(value: &str, caption: &str) -> Rec {
    tagged(13, vec![("t", words(value)), ("c", words(caption))])
}

pub fn media_keys(namespace: i32, id: i64) -> Vec<(&'static str, V)> {
    vec![("i.n", i(namespace)), ("i.i", l(id))]
}

pub fn image(id: i64, text: &str, url: Option<&str>, page: Option<i64>, spoiler: i32) -> Rec {
    let mut record = tagged(14, media_keys(0, id));
    record.extend([
        ("mc", caption(text)),
        ("u", text_value(url)),
        ("wi.n", optional(page.map(|_| 6), i)),
        ("wi.i", optional(page, l)),
        ("sp", i(spoiler)),
    ]);
    record
}

pub fn video(id: i64, text: &str, flags: [i32; 3]) -> Rec {
    let mut record = tagged(15, media_keys(5, id));
    record.extend([
        ("mc", caption(text)),
        ("ap", i(flags[0])),
        ("lo", i(flags[1])),
        ("sp", i(flags[2])),
    ]);
    record
}

pub fn attachment(tag: i32, id: i64, text: &str) -> Rec {
    let mut record = tagged(tag, media_keys(5, id));
    record.push(("mc", caption(text)));
    record
}

pub fn cover(block: Rec) -> Rec {
    tagged(16, vec![("c", o("InstantPageBlock", block))])
}

pub struct Embed {
    pub cover: Option<i64>,
    pub url: Option<&'static str>,
    pub html: Option<&'static str>,
    pub size: Option<(i32, i32)>,
    pub text: &'static str,
    pub stretch: i32,
    pub scroll: i32,
}

pub const EMBED: Embed = Embed {
    cover: Some(8),
    url: Some("u"),
    html: Some("h"),
    size: Some((3, 4)),
    text: "e",
    stretch: 1,
    scroll: 1,
};

pub fn embed(spec: Embed) -> Rec {
    tagged(
        17,
        vec![
            ("ci.n", optional(spec.cover.map(|_| 0), i)),
            ("ci.i", optional(spec.cover, l)),
            ("u", text_value(spec.url)),
            ("h", text_value(spec.html)),
            ("sw", optional(spec.size.map(|x| x.0), i)),
            ("sh", optional(spec.size.map(|x| x.1), i)),
            ("mc", caption(spec.text)),
            ("st", i(spec.stretch)),
            ("as", i(spec.scroll)),
        ],
    )
}

pub struct Post {
    pub avatar: Option<i64>,
    pub url: &'static str,
    pub page: i64,
    pub author: &'static str,
    pub date: i32,
    pub body: &'static str,
    pub text: &'static str,
}

pub const POST: Post = Post {
    avatar: Some(2),
    url: "u",
    page: 7,
    author: "a",
    date: 100,
    body: "p",
    text: "e",
};

pub fn post(spec: Post) -> Rec {
    tagged(
        18,
        vec![
            ("av.n", optional(spec.avatar.map(|_| 0), i)),
            ("av.i", optional(spec.avatar, l)),
            ("u", s(spec.url)),
            ("w.n", i(6)),
            ("w.i", l(spec.page)),
            ("a", s(spec.author)),
            ("d", i(spec.date)),
            ("b", list("InstantPageBlock", vec![paragraph(spec.body)])),
            ("mc", caption(spec.text)),
        ],
    )
}

pub fn gallery(tag: i32, items: Vec<Rec>, text: &str) -> Rec {
    tagged(
        tag,
        vec![
            ("b", list("InstantPageBlock", items)),
            ("mc", caption(text)),
        ],
    )
}

pub fn channel(title: &str) -> Rec {
    let mut record = vec![
        ("i", l((2 << 32) | 7)),
        ("ah", l(70)),
        ("aht", i(0)),
        ("t", s(title)),
        ("un", V::Nil),
        ("ph", oa(vec![])),
        ("d", i(0)),
        ("v", i(0)),
        ("ps", i(0)),
        ("i.t", i(0)),
        ("i.f", i(0)),
        ("fl", i(0)),
        ("ri", V::Nil),
        ("ar", V::Nil),
        ("br", V::Nil),
        ("dbr", V::Nil),
        ("uns", oa(vec![])),
    ];
    for key in [
        "sth",
        "nclr",
        "bgem",
        "pclr",
        "pgem",
        "emjs",
        "abl",
        "sud",
        "vfid",
        "sendPaidMessageStars",
        "lmid",
        "lcid",
    ] {
        record.push((key, V::Nil));
    }
    record
}

pub fn banner(title: Option<&str>) -> Rec {
    let value = match title {
        Some(title) => o("TelegramChannel", channel(title)),
        None => V::Nil,
    };
    tagged(21, vec![("c", value)])
}

pub fn cell(value: Option<&str>, header: i32, align: [i32; 2], span: [i32; 2]) -> Rec {
    vec![
        ("t", value.map(words).unwrap_or(V::Nil)),
        ("h", i(header)),
        ("ha", i(align[0])),
        ("va", i(align[1])),
        ("sc", i(span[0])),
        ("sr", i(span[1])),
    ]
}

pub fn row(cells: Vec<Rec>) -> Rec {
    vec![("c", list("InstantPageTableCell", cells))]
}

pub fn table(title: &str, cells: Vec<Rec>, flags: [i32; 3]) -> Rec {
    tagged(
        24,
        vec![
            ("t", words(title)),
            ("r", list("InstantPageTableRow", vec![row(cells)])),
            ("b", i(flags[0])),
            ("s", i(flags[1])),
            ("c", i(flags[2])),
        ],
    )
}

pub fn details(title: &str, body: &str, open: i32) -> Rec {
    tagged(
        25,
        vec![
            ("t", words(title)),
            ("b", list("InstantPageBlock", vec![paragraph(body)])),
            ("o", i(open)),
        ],
    )
}

pub struct Article {
    pub url: &'static str,
    pub page: i64,
    pub title: Option<&'static str>,
    pub description: Option<&'static str>,
    pub photo: Option<i64>,
    pub author: Option<&'static str>,
    pub date: Option<i32>,
}

pub const ARTICLE: Article = Article {
    url: "u",
    page: 7,
    title: Some("t"),
    description: Some("s"),
    photo: Some(3),
    author: Some("a"),
    date: Some(100),
};

pub const BARE_ARTICLE: Article = Article {
    url: "u",
    page: 7,
    title: None,
    description: None,
    photo: None,
    author: None,
    date: None,
};

pub fn article(spec: Article) -> Rec {
    vec![
        ("u", s(spec.url)),
        ("w.n", i(6)),
        ("w.i", l(spec.page)),
        ("t", text_value(spec.title)),
        ("d", text_value(spec.description)),
        ("p.n", optional(spec.photo.map(|_| 0), i)),
        ("p.i", optional(spec.photo, l)),
        ("a", text_value(spec.author)),
        ("d", optional(spec.date, i)),
    ]
}

pub fn related(title: &str, articles: Vec<Rec>) -> Rec {
    tagged(
        26,
        vec![
            ("t", words(title)),
            ("a", list("InstantPageRelatedArticle", articles)),
        ],
    )
}

pub fn map(position: [f64; 2], zoom: i32, size: [i32; 2], text: &str) -> Rec {
    tagged(
        27,
        vec![
            ("lat", real(position[0])),
            ("lon", real(position[1])),
            ("z", i(zoom)),
            ("sw", i(size[0])),
            ("sh", i(size[1])),
            ("mc", caption(text)),
        ],
    )
}

pub fn page_button(label: &str, action: Rec, color: i32, is_link: i32) -> Rec {
    let mut record = vec![("t", words(label))];
    record.extend(action);
    record.push(("c", i(color)));
    record.push(("l", i(is_link)));
    record
}

pub fn button_row(alignment: i32, buttons: Vec<Rec>) -> Rec {
    tagged(
        31,
        vec![
            ("al", i(alignment)),
            ("btns", list("InstantPageButton", buttons)),
        ],
    )
}

pub fn actions() -> Vec<Rec> {
    let v = |tag: i32| ("v", i(tag));
    vec![
        vec![v(0)],
        vec![v(1), ("u", s("u"))],
        vec![v(2), ("p", i(1)), ("d", d(&[1, 2]))],
        vec![v(3)],
        vec![v(4)],
        vec![v(5), ("s", i(1)), ("q", s("q")), ("pt", i(5))],
        vec![v(6)],
        vec![v(7)],
        vec![v(8), ("u", s("u")), ("b", i(3))],
        vec![v(9), ("isq", i(1))],
        vec![v(10), ("peerId", l(5))],
        vec![v(11), ("u", s("u")), ("s", i(1))],
        vec![v(13), ("p", s("c"))],
        vec![v(14)],
    ]
}
