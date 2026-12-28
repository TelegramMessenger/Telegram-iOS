use serde_json::{json, Value};

type Bytes = Vec<u8>;

const ME: i64 = 1000;
const CHANNEL: i64 = (2 << 32) + 301;
const SEARCH: &str = "messages.search";
const TRANSLATE: &str = "messages.translateText";
const TRANSLATE_RICH: &str = "messages.translateRichMessage";
const MUSIC: &str = "messages.reportMusicListen";
const MODELS: &str = "messages.getTranscriptionModels";
const RICH: &str = "messages.getRichMessage";
const FILE: u32 = 2;
const MUSIC_TAG: u32 = 4;
const LIVE: u32 = 64;
const PHOTO: u32 = 256;
const VIDEO: u32 = 512;
const PINNED: u32 = 1024;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}

fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}

fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}

fn user_peer(id: i64) -> Bytes {
    join(&[words(&[0xdde8a54c]), long(id), long(id + 1000)])
}

fn channel_peer(id: i64) -> Bytes {
    join(&[words(&[0x27bcbbfc]), long(id), long(id + 2000)])
}

fn search(flags: u32, peer: Bytes, extra: Bytes, filter: u32) -> Bytes {
    join(&[
        words(&[0x29ee847a, flags]),
        peer,
        text(""),
        extra,
        words(&[filter, 0, 0, 0, 0, 1, 0, 0]),
        long(0),
    ])
}

fn api_message(id: u32, channel: i64) -> Bytes {
    join(&[
        words(&[0xf901a47e, 0, 0, id, 0xa2a5371e]),
        long(channel),
        words(&[500]),
        text("m"),
    ])
}

fn slice(count: u32, messages: &[Bytes]) -> Bytes {
    join(&[
        words(&[0x5f206716, 0, count]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}

fn channel_messages(count: u32, messages: &[Bytes]) -> Bytes {
    join(&[
        words(&[0xc776ba4e, 0, 1, count]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}

fn plain_messages(messages: &[Bytes]) -> Bytes {
    join(&[
        words(&[0x1d73e7ea]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}

fn not_modified() -> Bytes {
    words(&[0x74535f21, 3])
}

fn user(id: i64) -> Value {
    json!({"id":id,"kind":"user"})
}

fn channel(id: i64, kind: &str) -> Value {
    json!({"id":id,"kind":kind})
}

fn done() -> Value {
    json!({"values":[],"end":"done"})
}

fn value(value: Value) -> Value {
    json!({"values":[value],"end":"done"})
}

fn failed(error: &str) -> Value {
    json!({"values":[],"end":error})
}

struct Case {
    replies: Value,
    steps: Vec<Value>,
    trace: Vec<Value>,
    payloads: Value,
}

fn run(cases: Vec<Case>) {
    super::require_linked_backend();
    let inputs: Vec<Value> = cases
        .iter()
        .map(|case| {
            json!({"replies":case.replies,"steps":case.steps,
                "methods":case.payloads.as_object().unwrap().keys().collect::<Vec<_>>()})
        })
        .collect();
    let actual = crate::common::batch("linked-msgfacade_content", &inputs);
    for (index, (actual, case)) in actual.into_iter().zip(cases).enumerate() {
        assert_eq!(
            actual,
            json!({"trace":case.trace,"payloads":case.payloads}),
            "case {index}"
        );
    }
}

#[test]
fn tag_stat_refresh_asks_each_filtered_tag_and_stores_the_reported_counts() {
    let id = 301;
    let peer = channel_peer(id);
    let filters = [
        0x9609a51cu32,
        0x9fc00e65,
        0x9eddf188,
        0x3751b49e,
        0x1bb00451,
    ];
    run(vec![Case {
        replies: json!({SEARCH:[
            slice(5, &[api_message(30, id), api_message(29, id)]),
            channel_messages(7, &[api_message(41, id)]),
            plain_messages(&[api_message(12, id), api_message(11, id)]),
            not_modified(),
            "DENIED",
        ]}),
        steps: vec![
            json!(["peers", [channel(CHANNEL, "broadcast")]]),
            json!([
                "tagStats",
                CHANNEL,
                null,
                [PHOTO, VIDEO, FILE, MUSIC_TAG, LIVE, PINNED]
            ]),
            json!([
                "summaries",
                CHANNEL,
                null,
                [PHOTO, VIDEO, FILE, MUSIC_TAG, LIVE, PINNED]
            ]),
            json!(["tagStats", (2i64 << 32) + 999, null, [PHOTO]]),
        ],
        trace: vec![
            done(),
            json!([[5, 30], [7, 41], [2, 12], null, null, null]),
            done(),
        ],
        payloads: json!({SEARCH: filters.map(|filter| search(0, peer.clone(), vec![], filter))}),
    }]);
}

#[test]
fn tag_stat_refresh_scopes_threads_by_forum_monoforum_and_saved_messages() {
    let forum = (2i64 << 32) + 302;
    let mono = (2i64 << 32) + 303;
    let saved = 41i64;
    run(vec![Case {
        replies: json!({SEARCH:[
            slice(2, &[]),
            slice(3, &[]),
            slice(0, &[]),
            slice(4, &[]),
        ]}),
        steps: vec![
            json!([
                "peers",
                [
                    channel(forum, "forum"),
                    channel(mono, "monoforum"),
                    user(saved),
                    user(ME)
                ]
            ]),
            json!(["tagStats", forum, 77, [PHOTO]]),
            json!(["summaries", forum, 77, [PHOTO]]),
            json!(["tagStats", mono, saved, [PHOTO]]),
            json!(["summaries", mono, saved, [PHOTO]]),
            json!(["rows", [
                {"peer":ME,"id":5,"thread":saved,"tags":PHOTO},
                {"peer":ME,"id":9,"thread":saved,"tags":PHOTO},
                {"peer":ME,"id":12,"thread":saved,"tags":VIDEO},
            ]]),
            json!(["tagStats", ME, saved, [PHOTO]]),
            json!(["summaries", ME, saved, [PHOTO]]),
            json!(["tagStats", ME, saved, [VIDEO]]),
            json!(["summaries", ME, saved, [VIDEO]]),
        ],
        trace: vec![
            done(),
            json!([[2, 1]]),
            done(),
            json!([[3, 1]]),
            done(),
            json!([[2, 9]]),
            done(),
            json!([[4, 1]]),
        ],
        payloads: json!({SEARCH: [
            search(2, channel_peer(302), words(&[77]), 0x9609a51c),
            search(4, channel_peer(303), user_peer(saved), 0x9609a51c),
            search(4, user_peer(ME), user_peer(saved), 0x9609a51c),
            search(4, user_peer(ME), user_peer(saved), 0x9fc00e65),
        ]}),
    }]);
}

fn translated(items: &[(&str, &[(u32, u32)])]) -> Bytes {
    let records: Vec<Bytes> = items
        .iter()
        .map(|(value, bold)| {
            let entities: Vec<Bytes> = bold
                .iter()
                .map(|(offset, length)| words(&[0xbd610bc9, *offset, *length]))
                .collect();
            join(&[words(&[0x751f3146]), text(value), vector(&entities)])
        })
        .collect();
    join(&[words(&[0x33db32f8]), vector(&records)])
}

fn plain_request(value: &str, bold: &[(u32, u32)], to: &str, tone: Option<&str>) -> Bytes {
    let entities: Vec<Bytes> = bold
        .iter()
        .map(|(offset, length)| words(&[0xbd610bc9, *offset, *length]))
        .collect();
    let record = join(&[words(&[0x751f3146]), text(value), vector(&entities)]);
    let flags = 2 | if tone.is_some() { 4 } else { 0 };
    join(&[
        words(&[0xf635d2ef, flags]),
        vector(&[record]),
        text(to),
        tone.map(text).unwrap_or_default(),
    ])
}

fn message_request(peer: Bytes, id: u32, to: &str) -> Bytes {
    join(&[
        words(&[0xf635d2ef, 1]),
        peer,
        vector(&[words(&[id])]),
        text(to),
    ])
}

#[test]
fn translating_a_message_sends_its_id_for_a_known_chat_and_its_text_otherwise() {
    run(vec![Case {
        replies: json!({TRANSLATE:[
            translated(&[("Hallo", &[(0, 5)])]),
            translated(&[]),
            translated(&[("Salut", &[])]),
            "FLOOD_WAIT_3",
        ]}),
        steps: vec![
            json!(["peers", [user(41)]]),
            json!(["translate", "Hello", "de", [[0, 5]], "neutral", [41, 8]]),
            json!(["translate", "Hello", "de", [], "neutral", [99, 8]]),
            json!(["translate", "Hi", "fr", [], "formal", null]),
            json!(["translate", "Hi", "fr", [[0, 1]], "neutral", null]),
        ],
        trace: vec![
            value(json!(["Hallo", [[0, 5]]])),
            value(json!(null)),
            value(json!(["Salut", []])),
            failed("limitExceeded"),
        ],
        payloads: json!({TRANSLATE: [
            message_request(user_peer(41), 8, "de"),
            plain_request("Hello", &[], "de", None),
            plain_request("Hi", &[], "fr", Some("formal")),
            plain_request("Hi", &[(0, 1)], "fr", None),
        ]}),
    }]);
}

fn rich(value: &str) -> Bytes {
    let block = join(&[words(&[0x467a0766, 0x744694e0]), text(value)]);
    join(&[
        words(&[0xbaf39d8b, 0]),
        vector(&[block]),
        vector(&[]),
        vector(&[]),
    ])
}

#[test]
fn rich_translation_returns_the_page_and_stores_it_only_when_asked() {
    let response = |value: &str| join(&[words(&[0x4203998f]), vector(&[rich(value)])]);
    let request = |tone: Option<&str>| {
        join(&[
            words(&[0x0fa72139, 1 | if tone.is_some() { 4 } else { 0 }]),
            user_peer(41),
            vector(&[words(&[8])]),
            text("de"),
            tone.map(text).unwrap_or_default(),
        ])
    };
    run(vec![Case {
        replies: json!({TRANSLATE_RICH:[response("Eins"), response("Zwei"), "MSG_ID_INVALID"]}),
        steps: vec![
            json!(["peers", [user(41)]]),
            json!(["rows", [{"peer":41,"id":8}]]),
            json!(["translateRich", 99, 8, "de", "neutral", true]),
            json!(["translateRich", 41, 8, "de", "casual", false]),
            json!(["translation", 41, 8]),
            json!(["translateRich", 41, 8, "de", "neutral", true]),
            json!(["translation", 41, 8]),
            json!(["translateRich", 41, 8, "de", "neutral", true]),
        ],
        trace: vec![
            failed("generic"),
            value(json!([["Eins"], true])),
            json!([]),
            value(json!([["Zwei"], true])),
            json!([["de", "", [["Zwei"], true]]]),
            failed("invalidMessageId"),
        ],
        payloads: json!({TRANSLATE_RICH: [request(Some("casual")), request(None), request(None)]}),
    }]);
}

#[test]
fn music_listen_report_is_never_sent_even_for_a_cloud_document() {
    run(vec![Case {
        replies: json!({}),
        steps: vec![json!(["music", {"kind":"file","id":7}, 30])],
        trace: vec![done()],
        payloads: json!({MUSIC: []}),
    }]);
}

#[test]
fn composer_styles_hide_the_voice_tone_and_keep_stored_order() {
    run(vec![Case {
        replies: json!({}),
        steps: vec![
            json!(["styles"]),
            json!([
                "setStyles",
                [
                    ["standard", "voice", "Voice"],
                    ["standard", "formal", "Formal"],
                    ["custom", 9, "mine"],
                    ["standard", "short", "Short"]
                ]
            ]),
            json!(["styles"]),
        ],
        trace: vec![
            value(json!([])),
            value(json!(["formal", "custom 9", "short"])),
        ],
        payloads: json!({}),
    }]);
}

fn document(id: i64) -> Bytes {
    join(&[
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 1),
        words(&[0]),
        words(&[0]),
        text("application/octet-stream"),
        long(64),
        words(&[2]),
        vector(&[]),
    ])
}

fn model(document: Bytes, language: &str, version: u32) -> Bytes {
    join(&[
        words(&[0x00c16f15]),
        document,
        vector(&[text(language)]),
        words(&[version]),
    ])
}

#[test]
fn transcription_models_drop_empty_documents_and_refresh_only_for_a_configured_client() {
    let listed = || {
        vector(&[
            model(document(51), "en", 4),
            model(join(&[words(&[0x36f8c871]), long(52)]), "de", 5),
        ])
    };
    let request = |version| words(&[0x081f6321, version]);
    run(vec![Case {
        replies: json!({MODELS:[listed(), "DENIED", listed()]}),
        steps: vec![
            json!(["models", 2]),
            json!(["models", 6]),
            json!(["refreshModels", 0]),
            json!(["cachedModels"]),
            json!(["refreshModels", 3]),
            json!(["cachedModels"]),
            json!(["requestRefresh"]),
        ],
        trace: vec![
            value(json!([[51, ["en"], 4]])),
            failed("DENIED"),
            done(),
            json!(null),
            done(),
            json!([[["en"], 4]]),
            json!(2),
        ],
        payloads: json!({MODELS: [request(2), request(6), request(3)]}),
    }]);
}

#[test]
fn unsent_resources_cover_files_previews_image_video_and_rich_page_media() {
    let file = |id: i64, preview: i64| json!({"kind":"file","id":id,"preview":preview});
    run(vec![Case {
        replies: json!({}),
        steps: vec![
            json!(["peers", [user(41)]]),
            json!(["rows", [
                {"peer":41,"id":1,"namespace":1,"flags":1,"media":[file(11, 12)]},
                {"peer":41,"id":2,"namespace":1,"flags":1,
                    "media":[{"kind":"image","id":21,"resource":22,"video":23,"videoPreview":24}]},
                {"peer":41,"id":3,"namespace":1,"flags":1,"media":[{"kind":"contact"}],
                    "rich":{"preview":[file(31, 32)],"full":[file(33, 34)]}},
                {"peer":41,"id":4,"namespace":1,"flags":1,"rich":{"preview":[file(41, 42)]}},
                {"peer":41,"id":5,"media":[file(91, 92)]},
            ]]),
            json!(["resources"]),
        ],
        trace: vec![json!([
            "telegram-cloud-document-2-11",
            "telegram-cloud-document-2-23",
            "telegram-cloud-document-2-31",
            "telegram-cloud-document-2-33",
            "telegram-cloud-document-2-41",
            "telegram-local-file-12",
            "telegram-local-file-22",
            "telegram-local-file-24",
            "telegram-local-file-32",
            "telegram-local-file-34",
            "telegram-local-file-42",
        ])],
        payloads: json!({}),
    }]);
}

#[test]
fn cancelling_a_forwarded_live_location_keeps_its_forward_header() {
    run(vec![Case {
        replies: json!({}),
        steps: vec![
            json!(["peers", [user(41), user(42)]]),
            json!(["rows", [{"peer":41,"id":3,"date":100,"forward":42,"media":[{"kind":"location"}]}]]),
            json!(["cancelLive", 41, 3]),
        ],
        trace: vec![done(), json!([[42, 55, "sig"], [1, 2, 3, true, null]])],
        payloads: json!({}),
    }]);
}

#[test]
fn full_rich_text_in_a_forum_keeps_the_forward_header_of_the_stored_message() {
    let forum = (2i64 << 32) + 304;
    let record = join(&[
        words(&[0xf901a47e, 0, 8192, 18, 0xa2a5371e]),
        long(304),
        words(&[700]),
        text("Remote"),
        rich("Full"),
    ]);
    run(vec![Case {
        replies: json!({RICH:[plain_messages(&[record])]}),
        steps: vec![
            json!(["peers", [channel(forum, "forum"), user(42)]]),
            json!(["rows", [{"peer":forum,"id":18,"date":700,"forward":42,"rich":{"preview":[]}}]]),
            json!(["fullRich", forum, 18]),
        ],
        trace: vec![
            value(json!([[["p"], false], [["Full"], true]])),
            json!([[42, 55, "sig"], "body"]),
        ],
        payloads: json!({RICH: [join(&[words(&[0x501569cf]), channel_peer(304), words(&[18])])]}),
    }]);
}
