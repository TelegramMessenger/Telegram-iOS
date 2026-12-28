use serde_json::{json, Value};

type Bytes = Vec<u8>;

const USER: i64 = 301;
const BOT: i64 = 302;
const UNKNOWN: i64 = 999;
const GROUP: i64 = (2 << 32) + 401;
const CHANNEL: i64 = (2 << 32) + 403;
const BOOL_TRUE: u32 = 0x997275b5;
const BOOL_FALSE: u32 = 0xbc799737;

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
    let raw = id - (2 << 32);
    join(&[words(&[0x27bcbbfc]), long(raw), long(raw + 2000)])
}

fn formatted(value: &str) -> Bytes {
    join(&[words(&[0x751f3146]), text(value), vector(&[])])
}

fn boolean(value: bool) -> Bytes {
    words(&[if value { BOOL_TRUE } else { BOOL_FALSE }])
}

fn peer(id: i64, kind: &str) -> Value {
    json!(["peer", id, kind])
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

fn pending() -> Value {
    json!({"values":[],"end":"pending"})
}

struct Case {
    replies: Value,
    steps: Vec<Value>,
    trace: Vec<Value>,
    payloads: Value,
    random: Vec<(&'static str, usize, usize)>,
}

fn case(replies: Value, steps: Vec<Value>, trace: Vec<Value>, payloads: Value) -> Case {
    Case {
        replies,
        steps,
        trace,
        payloads,
        random: Vec::new(),
    }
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
    let actual = crate::common::batch("linked-msgfacade_text", &inputs);
    for (index, (mut actual, case)) in actual.into_iter().zip(cases).enumerate() {
        for (method, request, offset) in &case.random {
            let bytes = actual["payloads"][*method][*request]
                .as_array_mut()
                .unwrap();
            for byte in &mut bytes[*offset..*offset + 8] {
                *byte = json!(0);
            }
        }
        assert_eq!(
            actual,
            json!({"trace":case.trace,"payloads":case.payloads}),
            "case {index}"
        );
    }
}

#[test]
fn texts_and_message_ids_are_translated_with_tone() {
    let translate = |flags: u32, items: &[&str], tone: Option<&str>| {
        join(&[
            words(&[0xf635d2ef, flags]),
            vector(&items.iter().map(|x| formatted(x)).collect::<Vec<_>>()),
            text("de"),
            tone.map(text).unwrap_or_default(),
        ])
    };
    let single = |tone: &str| translate(6, &["a"], Some(tone));
    run(vec![case(
        json!({"messages.translateText":[
            join(&[words(&[0x33db32f8]), vector(&[formatted("x"), formatted("y")])]),
            "TO_LANG_INVALID", "FLOOD_WAIT_3", "MSG_ID_INVALID", "INPUT_TEXT_EMPTY",
            "INPUT_TEXT_TOO_LONG", "OTHER", "MSG_ID_INVALID"]}),
        vec![
            json!(["translateTexts", ["a", "b"], "de", "neutral"]),
            json!(["translateTexts", ["a"], "de", "formal"]),
            json!(["translateTexts", ["a"], "de", "casual"]),
            json!(["translateTexts", ["a"], "de", "casual"]),
            json!(["translateTexts", ["a"], "de", "casual"]),
            json!(["translateTexts", ["a"], "de", "casual"]),
            json!(["translateTexts", ["a"], "de", "casual"]),
            peer(USER, "user"),
            json!(["translateMessages", USER, 1, "de", 5]),
            json!(["translateMessages", UNKNOWN, 1, "de", 1]),
        ],
        vec![
            value(json!([["x", []], ["y", []]])),
            failed("invalidLanguage"),
            failed("limitExceeded"),
            failed("invalidMessageId"),
            failed("textIsEmpty"),
            failed("textTooLong"),
            failed("generic"),
            failed("invalidMessageId"),
            pending(),
        ],
        json!({"messages.translateText":[
            translate(2, &["a","b"], None),
            single("formal"), single("casual"), single("casual"), single("casual"),
            single("casual"), single("casual"),
            join(&[words(&[0xf635d2ef, 1]), user_peer(USER), vector(&[words(&[1])]), text("de")])]}),
    )]);
}

#[test]
fn hiding_translation_updates_cached_data_of_every_peer_kind() {
    let toggle = |flags: u32, peer: Bytes| join(&[words(&[0xe47cb579, flags]), peer]);
    run(vec![case(
        json!({"messages.togglePeerTranslations":[
            boolean(true), boolean(true), "OTHER", boolean(true), boolean(true), boolean(true),
            boolean(true)]}),
        vec![
            peer(USER, "user"),
            peer(GROUP, "group"),
            peer(CHANNEL, "group"),
            peer(BOT, "bot"),
            json!(["cached", USER, "user"]),
            json!(["cached", GROUP, "group"]),
            json!(["cached", CHANNEL, "channel"]),
            json!(["toggleHidden", USER, true, 5]),
            json!(["toggleHidden", GROUP, true, 5]),
            json!(["toggleHidden", CHANNEL, true, 5]),
            json!(["hidden", USER]),
            json!(["hidden", GROUP]),
            json!(["hidden", CHANNEL]),
            json!(["toggleHidden", USER, false, 5]),
            json!(["toggleHidden", GROUP, false, 5]),
            json!(["toggleHidden", CHANNEL, false, 5]),
            json!(["hidden", USER]),
            json!(["hidden", GROUP]),
            json!(["hidden", CHANNEL]),
            json!(["toggleHidden", BOT, true, 5]),
            json!(["hidden", BOT]),
            json!(["toggleHidden", UNKNOWN, true, 1]),
        ],
        vec![
            done(),
            done(),
            done(),
            json!(true),
            json!(true),
            json!(true),
            done(),
            done(),
            done(),
            json!(false),
            json!(false),
            json!(false),
            done(),
            Value::Null,
            pending(),
        ],
        json!({"messages.togglePeerTranslations":[
            toggle(1, user_peer(USER)), toggle(1, channel_peer(GROUP)), toggle(1, channel_peer(CHANNEL)),
            toggle(0, user_peer(USER)), toggle(0, channel_peer(GROUP)), toggle(0, channel_peer(CHANNEL)),
            toggle(1, user_peer(BOT))]}),
    )]);
}

#[test]
fn summaries_are_stored_per_language_on_the_message() {
    let request = |flags: u32, id: u32, language: Option<&str>| {
        join(&[
            words(&[0xabbbd346, flags]),
            user_peer(USER),
            words(&[id]),
            language.map(text).unwrap_or_default(),
        ])
    };
    let french = request(1, 1, Some("fr"));
    run(vec![case(
        json!({"messages.summarizeText":[
            formatted("s1"), formatted("s-de"), formatted("s2"),
            "FLOOD_WAIT_3", "MSG_ID_INVALID", "TO_LANG_INVALID", "SUMMARY_FLOOD_PREMIUM", "OTHER",
            formatted("gone")]}),
        vec![
            peer(USER, "user"),
            json!(["message", USER, 1, "long text"]),
            json!(["summarize", USER, 1, null, 5]),
            json!(["summary", USER, 1]),
            json!(["summarize", USER, 1, "de", 5]),
            json!(["summary", USER, 1]),
            json!(["summarize", USER, 1, null, 5]),
            json!(["summary", USER, 1]),
            json!(["summarize", USER, 1, "fr", 5]),
            json!(["summarize", USER, 1, "fr", 5]),
            json!(["summarize", USER, 1, "fr", 5]),
            json!(["summarize", USER, 1, "fr", 5]),
            json!(["summarize", USER, 1, "fr", 5]),
            json!(["summarize", USER, 9, null, 5]),
            json!(["summarize", UNKNOWN, 1, null, 1]),
        ],
        vec![
            done(),
            json!(["", "s1", [], "long text"]),
            done(),
            json!(["", "s1", [["de", "s-de"]], "long text"]),
            done(),
            json!(["", "s2", [["de", "s-de"]], "long text"]),
            failed("limitExceeded"),
            failed("invalidMessageId"),
            failed("invalidLanguage"),
            failed("limitExceededPremium"),
            failed("generic"),
            done(),
            pending(),
        ],
        json!({"messages.summarizeText":[
            request(0, 1, None), request(1, 1, Some("de")), request(0, 1, None),
            french, french, french, french, french,
            request(0, 9, None)]}),
    )]);
}

#[test]
fn transcriptions_update_the_message_trial_state_and_rating() {
    let transcribed = |flags: u32, id: i64, value: &str, trial: Option<(u32, u32)>| {
        join(&[
            words(&[0x1f38da69, flags]),
            long(id),
            text(value),
            trial
                .map(|(count, date)| words(&[count, date]))
                .unwrap_or_default(),
        ])
    };
    let transcribe = |id: u32| join(&[words(&[0x269e9a49]), user_peer(USER), words(&[id])]);
    let rate = |id: u32, transcription: i64, good: bool| {
        join(&[
            words(&[0x7f1d072f]),
            user_peer(USER),
            words(&[id]),
            long(transcription),
            boolean(good),
        ])
    };
    run(vec![case(
        json!({
            "messages.transcribeAudio":[
                transcribed(2, 44, "hello", Some((3, 500))),
                transcribed(2, 45, "again", Some((0, 500))),
                transcribed(1, 46, "part", None),
                "MSG_VOICE_TOO_LONG", "FLOOD_WAIT_30", "OTHER", "FLOOD_WAIT_X"],
            "messages.rateTranscribedAudio":[boolean(true), "OTHER"]
        }),
        vec![
            peer(USER, "user"),
            json!(["message", USER, 1, "voice"]),
            json!(["trial"]),
            json!(["transcribe", USER, 1]),
            json!(["transcription", USER, 1]),
            json!(["trial"]),
            json!(["rate", USER, 1, 44, true]),
            json!(["transcription", USER, 1]),
            json!(["rate", USER, 1, 44, false]),
            json!(["transcribe", USER, 1]),
            json!(["transcription", USER, 1]),
            json!(["trial"]),
            json!(["transcribe", USER, 1]),
            json!(["transcription", USER, 1]),
            json!(["trial"]),
            json!(["transcribe", USER, 1]),
            json!(["transcription", USER, 1]),
            json!(["transcribe", USER, 1]),
            json!(["transcription", USER, 1]),
            json!(["trial"]),
            json!(["transcribe", USER, 1]),
            json!(["transcription", USER, 1]),
            json!(["transcribe", USER, 1]),
            json!(["transcribe", UNKNOWN, 1]),
            json!(["rate", UNKNOWN, 1, 44, true]),
        ],
        vec![
            json!([null, 1]),
            value(json!("success")),
            json!([44, "hello", false, false, null]),
            json!([null, 3]),
            done(),
            json!([44, "hello", false, true, null]),
            done(),
            value(json!("success")),
            json!([45, "again", false, true, null]),
            json!([500, 0]),
            value(json!("success")),
            json!([46, "part", true, true, null]),
            json!([null, 1]),
            value(json!("error")),
            json!([0, "", false, true, 1]),
            value(json!("error")),
            json!([0, "", false, true, 1]),
            json!(["wallClock", 0]),
            value(json!("error")),
            json!([0, "", false, true, 0]),
            value(json!("error")),
            value(json!("error")),
            done(),
        ],
        json!({
            "messages.transcribeAudio":[
                transcribe(1), transcribe(1), transcribe(1), transcribe(1), transcribe(1),
                transcribe(1), transcribe(1)],
            "messages.rateTranscribedAudio":[rate(1, 44, true), rate(1, 44, false)]
        }),
    )]);
}
