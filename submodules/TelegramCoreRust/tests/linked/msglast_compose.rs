use serde_json::{json, Value};

type Bytes = Vec<u8>;

const PEER: i64 = 10;
const UNKNOWN: i64 = 99;
const BOOL_TRUE: u32 = 0x997275b5;
const BOOL_FALSE: u32 = 0xbc799737;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn string(value: &str) -> Bytes {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    out.resize((out.len() + 3) & !3, 0);
    out
}

fn tone_standard(value: &str) -> Bytes {
    [words(&[0x1fe9a9bf]), string(value)].concat()
}

fn tone_custom(id: i64, hash: i64) -> Bytes {
    [words(&[0x0773c080]), long(id), long(hash)].concat()
}

fn tone_slug(value: &str) -> Bytes {
    [words(&[0x1fa01357]), string(value)].concat()
}

fn tone_single_use(value: &str) -> Bytes {
    [words(&[0x0e0c35af]), string(value)].concat()
}

fn api_style(flags: u32, tone: Option<Bytes>, language: Option<&str>) -> Bytes {
    [
        words(&[0xa82101f0, flags]),
        tone.unwrap_or_default(),
        language.map(string).unwrap_or_default(),
    ]
    .concat()
}

fn draft(style: Option<Bytes>) -> Bytes {
    let flags = if style.is_some() { 1 << 10 } else { 0 };
    [
        words(&[0x9cb1d4fa, flags]),
        string("hi"),
        words(&[5]),
        style.unwrap_or_default(),
    ]
    .concat()
}

fn empty_draft(style: Option<Bytes>) -> Bytes {
    let flags = if style.is_some() { 3 } else { 1 };
    [words(&[0x22c44bc8, flags, 7]), style.unwrap_or_default()].concat()
}

fn key(name: &str, kind: u8) -> Bytes {
    let mut out = vec![name.len() as u8];
    out.extend_from_slice(name.as_bytes());
    out.push(kind);
    out
}

fn int_field(name: &str, value: i32) -> Bytes {
    [key(name, 0), value.to_le_bytes().to_vec()].concat()
}

fn long_field(name: &str, value: i64) -> Bytes {
    [key(name, 1), long(value)].concat()
}

fn bool_field(name: &str, value: bool) -> Bytes {
    [key(name, 2), vec![u8::from(value)]].concat()
}

fn string_field(name: &str, value: &str) -> Bytes {
    [
        key(name, 4),
        (value.len() as i32).to_le_bytes().to_vec(),
        value.as_bytes().to_vec(),
    ]
    .concat()
}

fn entry(fields: &[Bytes]) -> Bytes {
    let payload = fields.concat();
    [
        key("_", 5),
        930344020_i32.to_le_bytes().to_vec(),
        (payload.len() as i32).to_le_bytes().to_vec(),
        payload,
    ]
    .concat()
}

fn record(tone: &[Bytes], language: Option<&str>, emojify: bool, proofread: bool) -> Bytes {
    let mut fields = tone.to_vec();
    if let Some(language) = language {
        fields.push(string_field("l", language));
    }
    fields.push(bool_field("e", emojify));
    fields.push(bool_field("p", proofread));
    entry(&fields)
}

fn standard_record(name: &str) -> Vec<Bytes> {
    vec![int_field("tk", 1), string_field("tt", name)]
}

fn custom_record(id: i64, hash: i64) -> Vec<Bytes> {
    vec![
        int_field("tk", 2),
        long_field("ti", id),
        long_field("th", hash),
    ]
}

fn slug_record(name: &str) -> Vec<Bytes> {
    vec![int_field("tk", 3), string_field("tt", name)]
}

fn no_tone_record() -> Vec<Bytes> {
    vec![int_field("tk", 0)]
}

fn shown(tone: Value, language: Value, emojify: bool, proofread: bool) -> Value {
    json!([tone, language, emojify, proofread, false])
}

fn wanted(tone: Value, language: Value, emojify: bool, proofread: bool) -> Value {
    json!({"tone": tone, "lang": language, "emojify": emojify, "proofread": proofread})
}

fn run(replies: Vec<Value>, actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-msglast_compose",
        &[json!({"users": [PEER], "replies": replies, "actions": actions})],
    )
    .remove(0)
}

#[test]
fn drafts_carry_the_chat_style_into_preferences_and_single_use_tones_are_dropped() {
    let step = |bytes: Option<Bytes>| json!({"do": "draft", "peer": PEER, "bytes": bytes});
    let observed = run(
        vec![],
        vec![
            json!({"do": "watch", "peer": PEER}),
            step(Some(draft(Some(api_style(
                15,
                Some(tone_standard("formal")),
                Some("de"),
            ))))),
            step(Some(draft(Some(api_style(
                15,
                Some(tone_standard("formal")),
                Some("de"),
            ))))),
            json!({"do": "emissions"}),
            step(Some(empty_draft(Some(api_style(
                1,
                Some(tone_custom(77, -88)),
                None,
            ))))),
            step(Some(empty_draft(Some(api_style(
                5,
                Some(tone_slug("s-1")),
                None,
            ))))),
            step(Some(draft(Some(api_style(
                1,
                Some(tone_single_use("shorter")),
                None,
            ))))),
            step(Some(draft(Some(api_style(8, None, None))))),
            step(Some(draft(Some(api_style(
                3,
                Some(tone_single_use("p")),
                Some(""),
            ))))),
            step(Some(draft(Some(api_style(2, None, Some("fr")))))),
            step(Some(draft(None))),
            step(Some(empty_draft(Some(api_style(4, None, None))))),
            step(Some(empty_draft(None))),
            step(None),
            json!({"do": "emissions"}),
        ],
    );
    let formal = shown(json!(["standard", "formal"]), json!("de"), true, true);
    let formal_record = record(&standard_record("formal"), Some("de"), true, true);
    let custom = shown(json!(["custom", 77, -88]), json!(null), false, false);
    let slug = shown(json!(["slug", "s-1"]), json!(null), true, false);
    let proof = shown(json!(null), json!(null), false, true);
    let french = shown(json!(null), json!("fr"), false, false);
    let emoji = shown(json!(null), json!(null), true, false);
    let gone = json!([null, null, null]);
    assert_eq!(
        observed["trace"],
        json!([
            [formal, formal, formal_record],
            [formal, formal, formal_record],
            [null, formal],
            [
                custom,
                custom,
                record(&custom_record(77, -88), None, false, false)
            ],
            [slug, slug, record(&slug_record("s-1"), None, true, false)],
            gone,
            [proof, proof, record(&no_tone_record(), None, false, true)],
            gone,
            [
                french,
                french,
                record(&no_tone_record(), Some("fr"), false, false)
            ],
            gone,
            [emoji, emoji, record(&no_tone_record(), None, true, false)],
            gone,
            gone,
            [null, formal, custom, slug, null, proof, null, french, null, emoji, null],
        ])
    );
    assert_eq!(observed["requests"], json!([]));
}

#[test]
fn stored_styles_without_proofread_or_with_unknown_tone_kinds_still_decode() {
    let raw = |fields: &[Bytes]| json!({"do": "raw", "peer": PEER, "bytes": entry(fields)});
    let observed = run(
        vec![],
        vec![
            raw(&[
                int_field("tk", 9),
                string_field("l", "it"),
                bool_field("e", true),
            ]),
            raw(&[int_field("tk", 0), bool_field("e", false)]),
            raw(&[
                int_field("tk", 1),
                string_field("tt", "casual"),
                bool_field("e", false),
                bool_field("p", true),
            ]),
            raw(&[
                int_field("tk", 2),
                long_field("ti", 3),
                bool_field("e", false),
            ]),
        ],
    );
    assert_eq!(
        observed["trace"],
        json!([
            [null, "it", true, false, false],
            [null, null, false, false, true],
            [["standard", "casual"], null, false, true, false],
            null,
        ])
    );
}

#[test]
fn saving_a_style_sends_only_the_set_fields_and_an_empty_style_resets_it() {
    let set = |style: Value| json!({"do": "set", "peer": PEER, "style": style});
    let observed = run(
        vec![
            json!(words(&[BOOL_TRUE])),
            json!(words(&[BOOL_FALSE])),
            json!(words(&[BOOL_TRUE])),
            json!(words(&[BOOL_TRUE])),
            json!(words(&[BOOL_TRUE])),
            json!(words(&[BOOL_TRUE])),
        ],
        vec![
            set(wanted(
                json!(["custom", 5_i64, 6_i64]),
                json!(null),
                false,
                false,
            )),
            set(wanted(
                json!(["standard", "formal"]),
                json!("es"),
                true,
                true,
            )),
            set(wanted(json!(["slug", "x"]), json!(""), false, false)),
            set(wanted(json!(null), json!(null), true, false)),
            set(wanted(json!(null), json!(""), false, false)),
            set(json!(null)),
            json!({"do": "set", "peer": UNKNOWN, "style": wanted(json!(null), json!("en"), false, false)}),
        ],
    );
    assert_eq!(
        observed["trace"],
        json!([
            [
                "completed",
                shown(json!(["custom", 5, 6]), json!(null), false, false),
                record(&custom_record(5, 6), None, false, false)
            ],
            [
                "completed",
                shown(json!(["standard", "formal"]), json!("es"), true, true),
                record(&standard_record("formal"), Some("es"), true, true)
            ],
            [
                "completed",
                shown(json!(["slug", "x"]), json!(""), false, false),
                record(&slug_record("x"), Some(""), false, false)
            ],
            [
                "completed",
                shown(json!(null), json!(null), true, false),
                record(&no_tone_record(), None, true, false)
            ],
            ["completed", null, null],
            ["completed", null, null],
            ["generic", null, null],
        ])
    );
    let call = |style: Option<Bytes>| {
        [
            words(&[0x5d9939c0, u32::from(style.is_some()), 0xdde8a54c]),
            long(PEER),
            long(PEER + 1000),
            style.unwrap_or_default(),
        ]
        .concat()
    };
    assert_eq!(
        observed["requests"],
        json!([
            call(Some(api_style(1, Some(tone_custom(5, 6)), None))),
            call(Some(api_style(
                15,
                Some(tone_standard("formal")),
                Some("es")
            ))),
            call(Some(api_style(1, Some(tone_slug("x")), None))),
            call(Some(api_style(4, None, None))),
            call(None),
            call(None),
        ])
    );
}

#[test]
fn a_refused_style_restores_the_previous_one_unless_a_newer_value_arrived() {
    let lang = |code: &str| wanted(json!(null), json!(code), false, false);
    let set = |code: &str| json!({"do": "set", "peer": PEER, "style": lang(code)});
    let observed = run(
        vec![
            json!("AICOMPOSE_TONE_INVALID"),
            json!(words(&[BOOL_TRUE])),
            json!("AICOMPOSE_TONE_INVALID"),
            json!("AICOMPOSE_STYLE_LANG_INVALID"),
            json!("SOMETHING_ELSE"),
        ],
        vec![
            set("aa"),
            set("bb"),
            set("cc"),
            set("dd"),
            set("ee"),
            json!({"do": "set", "peer": PEER, "style": lang("ff"), "during": lang("gg"), "error": "OTHER"}),
        ],
    );
    let kept = |code: &str| {
        (
            shown(json!(null), json!(code), false, false),
            record(&no_tone_record(), Some(code), false, false),
        )
    };
    let (b, b_record) = kept("bb");
    let (g, g_record) = kept("gg");
    assert_eq!(
        observed["trace"],
        json!([
            ["toneInvalid", null, null],
            ["completed", b, b_record],
            ["toneInvalid", b, b_record],
            ["languageInvalid", b, b_record],
            ["generic", b, b_record],
            ["generic", g, g_record],
        ])
    );
    assert_eq!(observed["requests"].as_array().unwrap().len(), 6);
}
