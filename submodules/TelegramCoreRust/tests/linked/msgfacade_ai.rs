use serde_json::{json, Value};

type Bytes = Vec<u8>;

const USER: i64 = 301;
const UNKNOWN: i64 = 999;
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

fn formatted(value: &str) -> Bytes {
    join(&[words(&[0x751f3146]), text(value), vector(&[])])
}

fn entity(constructor: u32, offset: u32, length: i32) -> Bytes {
    words(&[constructor, offset, length as u32])
}

fn formatted_with(value: &str, entities: &[Bytes]) -> Bytes {
    join(&[words(&[0x751f3146]), text(value), vector(entities)])
}

fn tone_standard(value: &str) -> Bytes {
    join(&[words(&[0x1fe9a9bf]), text(value)])
}

fn tone_id(id: i64, hash: i64) -> Bytes {
    join(&[words(&[0x0773c080]), long(id), long(hash)])
}

fn tone_slug(value: &str) -> Bytes {
    join(&[words(&[0x1fa01357]), text(value)])
}

fn tone_prompt(value: &str) -> Bytes {
    join(&[words(&[0x0e0c35af]), text(value)])
}

fn composed(value: &str) -> Bytes {
    join(&[words(&[0x90d7adfa, 0]), formatted(value)])
}

fn paragraph(value: &str) -> Bytes {
    join(&[words(&[0x467a0766, 0x744694e0]), text(value)])
}

fn input_page(value: &str) -> Bytes {
    join(&[words(&[0xe4c449fc, 0]), vector(&[paragraph(value)])])
}

fn composed_page(value: &str) -> Bytes {
    join(&[
        words(&[0x4c4537c8, 0xbaf39d8b, 0]),
        vector(&[paragraph(value)]),
        vector(&[]),
        vector(&[]),
    ])
}

fn example(from: &str, to: &str) -> Bytes {
    join(&[words(&[0xf1d628ec]), formatted(from), formatted(to)])
}

fn api_user(id: i64, bot: bool) -> Bytes {
    let flags = 3 | if bot { 1 << 14 } else { 0 };
    join(&[
        words(&[0xb1b8cc83, flags, 0]),
        long(id),
        long(id + 1000),
        text("User"),
        if bot { words(&[1]) } else { Vec::new() },
    ])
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
    let actual = crate::common::batch("linked-msgfacade_ai", &inputs);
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

fn compose_request(flags: u32, body: Bytes, language: Option<&str>, tone: Option<Bytes>) -> Bytes {
    join(&[
        words(&[0xdaecc589, flags]),
        body,
        language.map(text).unwrap_or_default(),
        tone.unwrap_or_default(),
    ])
}

fn rich_request(
    flags: u32,
    body: Option<Bytes>,
    language: Option<&str>,
    tone: Option<Bytes>,
) -> Bytes {
    join(&[
        words(&[0x8d7ae6af, flags]),
        body.unwrap_or_default(),
        language.map(text).unwrap_or_default(),
        tone.unwrap_or_default(),
    ])
}

fn custom_tone(flags: u32, id: i64, hash: i64, slug: &str, title: &str, optional: Bytes) -> Bytes {
    join(&[
        words(&[0xcff63ea9, flags]),
        long(id),
        long(hash),
        text(slug),
        text(title),
        optional,
    ])
}

fn custom_value(id: i64, hash: i64, title: &str) -> Value {
    json!(["custom", false, id, hash, "s", null, title, null, null, null])
}

#[test]
fn compose_message_sends_every_option_and_maps_errors() {
    let plain = json!({"text":"a","proofread":false,"emojify":false});
    let request = compose_request(0, formatted("a"), None, None);
    run(vec![case(
        json!({"messages.composeMessageWithAI":[
            join(&[words(&[0x90d7adfa, 0]), formatted_with("Hallo", &[entity(0xbd610bc9, 0, 5)])]),
            "FLOOD_WAIT_3", "INPUT_TEXT_EMPTY", "INPUT_TEXT_TOO_LONG", "AICOMPOSE_FLOOD_PREMIUM", "OTHER"]}),
        vec![
            json!(["compose",{"text":"hi","bold":[0,2],"proofread":true,"to":"de","style":["standard","formal"],"emojify":true}]),
            json!(["compose", plain]),
            json!(["compose", plain]),
            json!(["compose", plain]),
            json!(["compose", plain]),
            json!(["compose", plain]),
        ],
        vec![
            value(json!(["Hallo", [[0, 5, "Bold"]]])),
            failed("limitExceeded"),
            failed("textIsEmpty"),
            failed("textTooLong"),
            failed("limitExceeded"),
            failed("generic"),
        ],
        json!({"messages.composeMessageWithAI":[
            compose_request(15, formatted_with("hi", &[entity(0xbd610bc9, 0, 2)]), Some("de"), Some(tone_standard("formal"))),
            request, request, request, request, request]}),
    )]);
}

#[test]
fn compose_rich_message_prefers_the_custom_prompt_and_maps_errors() {
    let bare = json!({"proofread":false,"emojify":false});
    let empty = rich_request(0, None, None, None);
    run(vec![case(
        json!({"messages.composeRichMessageWithAI":[
            composed_page("y"), "INPUT_TEXT_TOO_LONG", "FLOOD_WAIT_3", "INPUT_TEXT_EMPTY",
            "AICOMPOSE_FLOOD_PREMIUM", "OTHER"]}),
        vec![
            json!(["composeRich",{"page":"x","proofread":false,"style":["custom",5,6],"prompt":"make","emojify":false}]),
            json!(["composeRich",{"proofread":true,"to":"fr","style":["slug","s1"],"emojify":true}]),
            json!(["composeRich", bare]),
            json!(["composeRich", bare]),
            json!(["composeRich", bare]),
            json!(["composeRich", bare]),
        ],
        vec![
            value(json!(["y"])),
            failed("textTooLong"),
            failed("limitExceeded"),
            failed("textIsEmpty"),
            failed("limitExceeded"),
            failed("generic"),
        ],
        json!({"messages.composeRichMessageWithAI":[
            rich_request(20, Some(input_page("x")), None, Some(tone_prompt("make"))),
            rich_request(15, None, Some("fr"), Some(tone_slug("s1"))),
            empty, empty, empty, empty]}),
    )]);
}

#[test]
fn compose_ai_message_picks_the_request_by_mode_and_content() {
    let diff = formatted_with(
        "d",
        &[
            join(&[entity(0xc6c1e5a7, 0, 2), text("x")]),
            entity(0x71777116, 3, 1),
            entity(0x0652c1c5, 5, 1),
            join(&[entity(0xc6c1e5a7, 4, -1), text("")]),
            entity(0x71777116, 6, -2),
        ],
    );
    run(vec![
        case(
            json!({"messages.composeMessageWithAI":[
                join(&[words(&[0x90d7adfa, 1]), formatted("ok"), diff]),
                "AICOMPOSE_FLOOD_PREMIUM", "OTHER", composed("plain")]}),
            vec![
                json!(["composeAI", ["empty"], ["proofread"]]),
                json!([
                    "composeAI",
                    ["plain", "a"],
                    ["translate", "de", true, ["custom", 5, 6]]
                ]),
                json!([
                    "composeAI",
                    ["plain", "a"],
                    ["stylize", true, ["prompt", "p"]]
                ]),
                json!(["composeAI", ["plain", "a"], ["stylize", false, null]]),
            ],
            vec![
                value(json!([["plain", "ok", []], [[0, 2], [3, 4]]])),
                failed("nonPremiumFlood"),
                failed("generic"),
                value(json!([["plain", "plain", []], []])),
            ],
            json!({"messages.composeMessageWithAI":[
                compose_request(1, formatted(""), None, None),
                compose_request(14, formatted("a"), Some("de"), Some(tone_id(5, 6))),
                compose_request(12, formatted("a"), None, Some(tone_prompt("p"))),
                compose_request(0, formatted("a"), None, None)]}),
        ),
        case(
            json!({"messages.composeRichMessageWithAI":[
                "AICOMPOSE_FLOOD_PREMIUM", composed_page("z"), "OTHER", composed_page("gen"),
                "AICOMPOSE_FLOOD_PREMIUM", "OTHER"]}),
            vec![
                json!([
                    "composeAI",
                    ["rich", "r"],
                    ["stylize", false, ["standard", "formal"]]
                ]),
                json!(["composeAI", ["rich", "r"], ["translate", "es", false, null]]),
                json!(["composeAI", ["rich", "r"], ["proofread"]]),
                json!(["composeAI", ["plain", "ignored"], ["generate", "g"]]),
                json!(["composeAI", ["empty"], ["generate", "g"]]),
                json!(["composeAI", ["empty"], ["generate", "g"]]),
            ],
            vec![
                failed("nonPremiumFlood"),
                value(json!([["rich", ["z"]], []])),
                failed("generic"),
                value(json!([["rich", ["gen"]], []])),
                failed("nonPremiumFlood"),
                failed("generic"),
            ],
            json!({"messages.composeRichMessageWithAI":[
                rich_request(20, Some(input_page("r")), None, Some(tone_standard("formal"))),
                rich_request(18, Some(input_page("r")), Some("es"), None),
                rich_request(17, Some(input_page("r")), None, None),
                rich_request(4, None, None, Some(tone_prompt("g"))),
                rich_request(4, None, None, Some(tone_prompt("g"))),
                rich_request(4, None, None, Some(tone_prompt("g")))]}),
        ),
    ]);
}

#[test]
fn text_styles_are_created_edited_and_removed_from_the_cache() {
    let full = custom_tone(
        31,
        8,
        9,
        "new",
        "New",
        join(&[long(77), text("do"), words(&[3]), long(USER)]),
    );
    let edited = custom_tone(0, 5, 6, "e", "Edited", Vec::new());
    let other = custom_tone(0, 99, 1, "o", "Other", Vec::new());
    let created = json!(["custom", true, 8, 9, "new", 77, "New", "do", 3, USER]);
    let replaced = json!(["custom", false, 5, 6, "e", null, "Edited", null, null, null]);
    let standard = json!(["standard", "formal", "Formal", null]);
    let create = |flags: u32| {
        join(&[
            words(&[0x4aa83913, flags]),
            long(77),
            text("New"),
            text("do"),
        ])
    };
    let update = |id: i64, hash: i64, author: bool| {
        join(&[
            words(&[0x903bcf59, 15]),
            tone_id(id, hash),
            boolean(author),
            long(11),
            text("Edited"),
            text("p2"),
        ])
    };
    let delete = |id: i64, hash: i64| join(&[words(&[0xdd39316a]), tone_id(id, hash)]);
    let unsave =
        |id: i64, hash: i64| join(&[words(&[0x1782cbb1]), tone_id(id, hash), boolean(true)]);
    run(vec![case(
        json!({
            "aicompose.createTone":[full, "TONES_SAVED_TOO_MANY", "OTHER"],
            "aicompose.updateTone":[edited, other, "OTHER"],
            "aicompose.deleteTone":[boolean(false), "OTHER"],
            "aicompose.saveTone":[boolean(true), "OTHER"]
        }),
        vec![
            json!(["styles"]),
            json!(["cacheStyles",[{"standard":"formal","title":"Formal"},{"id":5,"hash":6,"title":"Old"}]]),
            json!(["createStyle", true, 77, "New", "do"]),
            json!(["styles"]),
            json!(["createStyle", false, 77, "New", "do"]),
            json!(["createStyle", false, 77, "New", "do"]),
            json!(["editStyle", 5, 6, false, 11, "Edited", "p2"]),
            json!(["editStyle", 99, 1, true, 11, "Edited", "p2"]),
            json!(["editStyle", 5, 6, true, 11, "Edited", "p2"]),
            json!(["styles"]),
            json!(["deleteStyle", 8, 9]),
            json!(["deleteStyle", 5, 6]),
            json!(["styles"]),
            json!(["unsaveStyle", 5, 6]),
            json!(["unsaveStyle", 1, 2]),
            json!(["styles"]),
        ],
        vec![
            json!([null, []]),
            value(created.clone()),
            json!([0, [created, standard, custom_value(5, 6, "Old")]]),
            failed("premiumRequired"),
            failed("generic"),
            value(replaced.clone()),
            value(json!([
                "custom", false, 99, 1, "o", null, "Other", null, null, null
            ])),
            failed("generic"),
            json!([0, [created, standard, replaced]]),
            done(),
            failed("generic"),
            json!([0, [standard, replaced]]),
            done(),
            failed("generic"),
            json!([0, [standard]]),
        ],
        json!({
            "aicompose.createTone":[create(1), create(0), create(0)],
            "aicompose.updateTone":[update(5, 6, false), update(99, 1, true), update(5, 6, true)],
            "aicompose.deleteTone":[delete(8, 9), delete(5, 6)],
            "aicompose.saveTone":[unsave(5, 6), unsave(1, 2)]
        }),
    )]);
}

#[test]
fn shared_styles_are_looked_up_installed_and_previewed() {
    let default_tone = join(&[words(&[0x9bad6414]), text("t"), long(4), text("T")]);
    let tones = |items: &[Bytes], users: &[Bytes]| {
        join(&[words(&[0x6c9d0efe]), long(1), vector(items), vector(users)])
    };
    let lookup = join(&[words(&[0xb2e8ba03]), tone_slug("abc")]);
    let save =
        |id: i64, hash: i64| join(&[words(&[0x1782cbb1]), tone_id(id, hash), boolean(false)]);
    let sample = |tone: Bytes, num: u32| join(&[words(&[0xd1b4ab14]), tone, words(&[num])]);
    let standard = json!(["standard", "formal", "Formal", null]);
    run(vec![case(
        json!({
            "aicompose.getTone":[
                tones(&[default_tone], &[api_user(USER, false)]),
                tones(&[], &[]), words(&[0xc1f46103]), "OTHER"],
            "aicompose.saveTone":[boolean(true), boolean(false), "OTHER"],
            "aicompose.getToneExample":[
                example("a", "b"), "OTHER", example("c", "d"), "OTHER", example("e", "f"), "OTHER"]
        }),
        vec![
            json!(["requestStyle", "abc"]),
            json!(["requestStyle", "abc"]),
            json!(["requestStyle", "abc"]),
            json!(["requestStyle", "abc"]),
            json!(["cacheStyles",[{"standard":"formal","title":"Formal"},{"id":5,"hash":6,"title":"Old"}]]),
            json!(["installStyle",{"id":5,"hash":6,"title":"Installed"}]),
            json!(["styles"]),
            json!(["installStyle",{"id":7,"hash":8,"title":"Seven"}]),
            json!(["installStyle",{"id":9,"hash":1,"title":"Nine"}]),
            json!(["styles"]),
            json!(["preview", ["slug", "s"], 2]),
            json!(["preview", ["slug", "s"], 2]),
            json!(["exampleSlug", "s2", 1]),
            json!(["exampleSlug", "s2", 1]),
            json!(["example", ["custom", 5, 6], 3]),
            json!(["example", ["standard", "formal"], 3]),
        ],
        vec![
            value(json!([["standard", "t", "T", 4], true])),
            value(Value::Null),
            value(Value::Null),
            value(Value::Null),
            done(),
            json!([0, [custom_value(5, 6, "Installed"), standard]]),
            done(),
            failed("generic"),
            json!([
                0,
                [
                    custom_value(7, 8, "Seven"),
                    custom_value(5, 6, "Installed"),
                    standard
                ]
            ]),
            value(json!([2, ["plain", "a", []], ["plain", "b", []]])),
            value(Value::Null),
            value(json!([["c", []], ["d", []]])),
            value(Value::Null),
            value(json!([["e", []], ["f", []]])),
            value(Value::Null),
        ],
        json!({
            "aicompose.getTone":[lookup, lookup, lookup, lookup],
            "aicompose.saveTone":[save(5, 6), save(7, 8), save(9, 1)],
            "aicompose.getToneExample":[
                sample(tone_slug("s"), 2), sample(tone_slug("s"), 2),
                sample(tone_slug("s2"), 1), sample(tone_slug("s2"), 1),
                sample(tone_id(5, 6), 3), sample(tone_standard("formal"), 3)]
        }),
    )]);
}

#[test]
fn chat_compose_style_is_stored_and_rolled_back_on_rejection() {
    let request =
        |flags: u32, style: Bytes| join(&[words(&[0x5d9939c0, flags]), user_peer(USER), style]);
    let formal = join(&[words(&[0xa82101f0, 7]), tone_standard("formal"), text("de")]);
    let french = join(&[words(&[0xa82101f0, 2]), text("fr")]);
    let stored = json!(["standard(\"formal\")", "de", true, false]);
    run(vec![case(
        json!({"aicompose.setChatStyle":[
            boolean(true), "AICOMPOSE_TONE_INVALID", "AICOMPOSE_STYLE_LANG_INVALID", "OTHER",
            boolean(true)]}),
        vec![
            peer(USER, "user"),
            json!(["setChatStyle", USER, {"standard":"formal","to":"de","emojify":true}]),
            json!(["chatStyle", USER]),
            json!(["setChatStyle", USER, {"to":"fr","emojify":false}]),
            json!(["chatStyle", USER]),
            json!(["setChatStyle", USER, {"to":"fr","emojify":false}]),
            json!(["setChatStyle", USER, null]),
            json!(["chatStyle", USER]),
            json!(["setChatStyle", USER, {"emojify":false}]),
            json!(["chatStyle", USER]),
            json!(["setChatStyle", UNKNOWN, null]),
        ],
        vec![
            done(),
            stored.clone(),
            failed("toneInvalid"),
            stored.clone(),
            failed("languageInvalid"),
            failed("generic"),
            stored,
            done(),
            Value::Null,
            failed("generic"),
        ],
        json!({"aicompose.setChatStyle":[
            request(1, formal), request(1, french.clone()), request(1, french),
            request(0, Vec::new()), request(0, Vec::new())]}),
    )]);
}
