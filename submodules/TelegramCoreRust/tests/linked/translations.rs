use crate::common::batch;
use serde_json::{json, Value};

const TRANSLATE: &str = "messages.translateText";
const RICH: &str = "messages.translateRichMessage";
const VISIBILITY: &str = "messages.togglePeerTranslations";
const COMPOSE: &str = "messages.composeMessageWithAI";
const COMPOSE_RICH: &str = "messages.composeRichMessageWithAI";
const STYLES: &str = "aicompose.getTones";
const LOOKUP: &str = "aicompose.getTone";
const CREATE: &str = "aicompose.createTone";
const EDIT: &str = "aicompose.updateTone";
const SAVE: &str = "aicompose.saveTone";
const DELETE: &str = "aicompose.deleteTone";
const EXAMPLE: &str = "aicompose.getToneExample";
const TRANSLATE_TAG: u32 = 0xf635d2ef;
const RICH_TAG: u32 = 0x0fa72139;
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;
const BOLD: u32 = 0xbd610bc9;
const ITALIC: u32 = 0x826f8b60;
const TRANSLATION_ERRORS: [(&str, &str); 6] = [
    ("FLOOD_WAIT", "limitExceeded"),
    ("MSG_ID_INVALID", "invalidMessageId"),
    ("INPUT_TEXT_EMPTY", "textIsEmpty"),
    ("INPUT_TEXT_TOO_LONG", "textTooLong"),
    ("TO_LANG_INVALID", "invalidLanguage"),
    ("UNKNOWN", "generic"),
];

type Case = (&'static str, Value, Value);

fn check(cases: Vec<Case>, unordered_methods: &[&str]) {
    super::require_linked_backend();
    let inputs: Vec<_> = cases.iter().map(|(_, input, _)| input.clone()).collect();
    for ((name, _, mut expected), mut actual) in
        cases.into_iter().zip(batch("linked-translations", &inputs))
    {
        for method in unordered_methods {
            for observation in [&mut expected, &mut actual] {
                observation["requests"][*method]
                    .as_array_mut()
                    .unwrap()
                    .sort_by_cached_key(Value::to_string);
            }
        }
        assert_eq!(actual, expected, "{name}");
    }
}

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, u32::try_from(items.len()).unwrap()]);
    bytes.extend(items.iter().flatten().copied());
    bytes
}

fn string_tl(text: &str) -> Vec<u8> {
    assert!(text.len() < 254);
    let mut bytes = vec![u8::try_from(text.len()).unwrap()];
    bytes.extend_from_slice(text.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn text_tl(text: &str, entities: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x751f3146]), string_tl(text), vector(entities)].concat()
}

fn translated_tl(texts: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x33db32f8]), vector(texts)].concat()
}

fn blocks_tl(text: &str) -> Vec<u8> {
    vector(&[[words(&[0x467a0766, 0x744694e0]), string_tl(text)].concat()])
}

fn rich_tl(text: &str) -> Vec<u8> {
    [
        words(&[0xbaf39d8b, 0]),
        blocks_tl(text),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn peer() -> Vec<u8> {
    [words(&[0xdde8a54c]), long(41), long(1041)].concat()
}

fn by_text(texts: &[Vec<u8>], language: &str, tone: Option<&str>) -> Vec<u8> {
    let flags = if tone.is_some() { 6 } else { 2 };
    [
        words(&[TRANSLATE_TAG, flags]),
        vector(texts),
        string_tl(language),
        tone.map(string_tl).unwrap_or_default(),
    ]
    .concat()
}

fn by_id(tag: u32, ids: &[u32], language: &str, tone: Option<&str>) -> Vec<u8> {
    let flags = if tone.is_some() { 5 } else { 1 };
    let ids: Vec<_> = ids.iter().map(|id| words(&[*id])).collect();
    [
        words(&[tag, flags]),
        peer(),
        vector(&ids),
        string_tl(language),
        tone.map(string_tl).unwrap_or_default(),
    ]
    .concat()
}

fn account(users: &[i64], replies: Value, methods: &[&str], actions: Vec<Value>) -> Value {
    json!({"users": users, "replies": replies, "methods": methods, "actions": actions})
}

fn op(name: &str) -> Value {
    json!({"op": name})
}

fn entity(start: u32, end: u32, kind: u32) -> Value {
    json!({"start": start, "end": end, "_rawValue": kind})
}

fn text(text: &str, entities: &[Value]) -> Value {
    json!({"text": text, "entities": entities})
}

fn page(paragraph: &str) -> Value {
    json!({"blocks": [{"paragraph": paragraph}], "complete": true, "rtl": false, "url": "", "views": null})
}

fn result(value: Value) -> Value {
    json!({"value": value})
}

fn error(name: &str) -> Value {
    json!({"error": name})
}

fn completed() -> Value {
    json!({"completed": true, "error": null})
}

fn failed(name: &str) -> Value {
    json!({"completed": false, "error": name})
}

fn ids(numbers: &[u32]) -> Vec<Value> {
    numbers
        .iter()
        .map(|id| json!({"peer": 41, "namespace": 0, "id": id}))
        .collect()
}

fn row(number: u32, additions: Value) -> Value {
    let mut value = json!({"message": ids(&[number])[0], "author": 41, "text": "Original", "timestamp": 1200 + number,
                           "translations": [{"text": "Old", "language": "en", "entities": []}]});
    value
        .as_object_mut()
        .unwrap()
        .extend(additions.as_object().unwrap().clone());
    value
}

fn translated(
    value: Value,
    language: &str,
    rich: Value,
    options: &[Value],
    solution: Value,
) -> Value {
    json!({"text": value["text"], "entities": value["entities"], "language": language, "page": rich, "options": options, "solution": solution})
}

fn stored(id: u32, rich: Value, audio: Value, poll: Value, translation: Value) -> Value {
    json!({"text": "Original", "timestamp": 1200 + id, "author": 41, "rich": rich, "audio": audio, "poll": poll, "translations": [translation]})
}

fn translate_ids(
    numbers: &[u32],
    source: Option<&str>,
    language: &str,
    local: bool,
    tone: &str,
) -> Value {
    json!({"op": "translateMessages", "ids": ids(numbers), "source": source, "language": language, "local": local, "tone": tone})
}

#[test]
fn direct_translation_keeps_utf16_entities_tone_flags_and_distinct_error_modes() {
    let max = i32::MAX as u32;
    let source = text("🦊 Hi", &[entity(3, 5, 6)]);
    let oui = text("Oui", &[entity(0, 3, 7), entity(max - 1, max, 6)]);
    let non = text("Non", &[]);
    let wire_source = text_tl("🦊 Hi", &[words(&[BOLD, 3, 2])]);
    let wire_reply = translated_tl(&[
        text_tl("Oui", &[words(&[ITALIC, 0, 3]), words(&[BOLD, max - 1, 2])]),
        text_tl("Non", &[]),
    ]);
    let mut replies = vec![
        json!(wire_reply),
        json!(translated_tl(&[])),
        json!(wire_reply),
    ];
    let mut actions = vec![
        json!({"op": "translate", "text": source, "language": "fr", "tone": "formal"}),
        json!({"op": "translate", "text": text("x", &[]), "language": "fr", "tone": "neutral"}),
        json!({"op": "translateBatch", "texts": [source, text("No", &[])], "language": "fr", "tone": "casual"}),
    ];
    let mut requests = vec![
        by_text(std::slice::from_ref(&wire_source), "fr", Some("formal")),
        by_text(&[text_tl("x", &[])], "fr", None),
        by_text(&[wire_source, text_tl("No", &[])], "fr", Some("casual")),
    ];
    let mut trace = vec![
        result(oui.clone()),
        result(Value::Null),
        result(json!([oui, non])),
    ];
    for (code, expected) in TRANSLATION_ERRORS
        .into_iter()
        .chain([("TRANSLATIONS_DISABLED_ALT", "tryAlternative")])
    {
        replies.extend([json!(code), json!(code)]);
        actions.extend([
            json!({"op": "translate", "text": text("x", &[]), "language": "es", "tone": "neutral"}),
            json!({"op": "translateBatch", "texts": [text("x", &[])], "language": "es", "tone": "neutral"}),
        ]);
        trace.extend([
            error(expected),
            error(if expected == "tryAlternative" {
                "generic"
            } else {
                expected
            }),
        ]);
        requests.extend(vec![by_text(&[text_tl("x", &[])], "es", None); 2]);
    }
    check(
        vec![(
            "single and batch translation share transport but expose different fallback behavior",
            account(&[], json!({(TRANSLATE): replies}), &[TRANSLATE], actions),
            json!({"trace": trace, "requests": {(TRANSLATE): requests}}),
        )],
        &[],
    );
}

#[test]
fn plain_and_rich_translation_replace_only_the_translation_attribute() {
    let plain_success = translated_tl(&[
        text_tl("Si", &[words(&[BOLD, 0, 2])]),
        text_tl("Extra", &[]),
    ]);
    let rich_success = [
        words(&[0x4203998f]),
        vector(&[rich_tl("Dopo"), rich_tl("Extra")]),
    ]
    .concat();
    let mut plain_replies = vec![json!(plain_success)];
    let mut rich_replies = vec![json!(rich_success)];
    let mut actions = vec![
        json!({"op": "seedMessages", "rows": [row(7, json!({})), row(9, json!({"rich": ["Before"]}))]}),
        translate_ids(&[7, 9], Some("en"), "it", false, "formal"),
        json!({"op": "messages", "ids": ids(&[7, 9])}),
    ];
    let plain = stored(
        7,
        Value::Null,
        Value::Null,
        Value::Null,
        translated(
            text("Si", &[entity(0, 2, 6)]),
            "it",
            Value::Null,
            &[],
            Value::Null,
        ),
    );
    let rich = stored(
        9,
        page("Before"),
        Value::Null,
        Value::Null,
        translated(text("", &[]), "it", page("Dopo"), &[], Value::Null),
    );
    let mut trace = vec![json!(true), completed(), json!([plain, rich])];
    let mut plain_requests = vec![by_id(TRANSLATE_TAG, &[7], "it", Some("formal"))];
    let mut rich_requests = vec![by_id(RICH_TAG, &[9], "it", Some("formal"))];
    for (code, expected) in TRANSLATION_ERRORS {
        plain_replies.push(json!(code));
        rich_replies.push(json!(code));
        actions.extend([
            translate_ids(&[7], None, "fr", true, "neutral"),
            translate_ids(&[9], None, "fr", true, "neutral"),
        ]);
        trace.extend([failed(expected), failed(expected)]);
        plain_requests.push(by_id(TRANSLATE_TAG, &[7], "fr", None));
        rich_requests.push(by_id(RICH_TAG, &[9], "fr", None));
    }
    actions.push(json!({"op": "messages", "ids": ids(&[7, 9])}));
    trace.push(json!([plain, rich]));
    check(
        vec![(
            "rich text uses its own RPC and remote errors preserve both prior results",
            account(
                &[41],
                json!({(TRANSLATE): plain_replies, (RICH): rich_replies}),
                &[TRANSLATE, RICH],
                actions,
            ),
            json!({"trace": trace, "requests": {(TRANSLATE): plain_requests, (RICH): rich_requests}}),
        )],
        &[],
    );
}

#[test]
fn poll_and_audio_results_override_message_translation_and_keep_missing_options() {
    let poll = json!({"namespace": 15, "id": 21, "title": text("Ready?", &[]),
        "options": [{"text": "Yes", "entities": [], "opaque": [0]}, {"text": "No", "entities": [], "opaque": [1]}],
        "solution": text("Why", &[]), "quiz": true, "multiple": false});
    let audio = json!({"id": 4, "text": "Hello", "pending": false, "didRate": false});
    let poll_wire_texts = ["Ready?", "Yes", "No", "Why"].map(|value| text_tl(value, &[]));
    let poll_request = by_text(&poll_wire_texts, "fr", None);
    let transcript_request = by_text(&[text_tl("Hello", &[])], "fr", None);
    let stored_poll = json!({"text": "Ready?", "options": ["Yes", "No"], "solution": "Why"});
    let full = stored(
        11,
        Value::Null,
        Value::Null,
        stored_poll.clone(),
        translated(
            text("Ready?", &[]),
            "fr",
            Value::Null,
            &[text("Oui", &[]), text("No", &[])],
            text("Car", &[]),
        ),
    );
    let transcript = stored(
        12,
        Value::Null,
        audio.clone(),
        Value::Null,
        translated(text("Salut", &[]), "fr", Value::Null, &[], Value::Null),
    );
    let short = stored(
        11,
        Value::Null,
        Value::Null,
        stored_poll,
        translated(
            text("Prêt?", &[]),
            "fr",
            Value::Null,
            &[text("Yes", &[]), text("No", &[])],
            Value::Null,
        ),
    );
    let route = json!({"op": "route", "method": TRANSLATE, "entries": [
        {"request": poll_request, "reply": translated_tl(&[text_tl("", &[]), text_tl("Oui", &[]), text_tl("", &[]), text_tl("Car", &[])])},
        {"request": transcript_request, "reply": translated_tl(&[text_tl("Salut", &[])])}
    ], "fallback": translated_tl(&[text_tl("Generic", &[]), text_tl("Generic", &[])])});
    let short_route = json!({"op": "route", "method": TRANSLATE, "entries": [
        {"request": poll_request, "reply": translated_tl(&[text_tl("Prêt?", &[])])}
    ], "fallback": translated_tl(&[])});
    check(vec![(
        "specialized translations preserve original attachments and fill holes in partial results",
        account(&[41], json!({}), &[TRANSLATE, RICH], vec![
            json!({"op": "seedMessages", "rows": [row(11, json!({"poll": poll})), row(12, json!({"audio": audio}))]}),
            route, translate_ids(&[11, 12], None, "fr", false, "neutral"), json!({"op": "messages", "ids": ids(&[11, 12])}),
            short_route, translate_ids(&[11], None, "fr", false, "neutral"), json!({"op": "messages", "ids": ids(&[11, 12])}),
        ]),
        json!({"trace": [true, null, completed(), [full, transcript], null, completed(), [short, transcript]], "requests": {
            (TRANSLATE): [poll_request, transcript_request, by_id(TRANSLATE_TAG, &[11, 12], "fr", None), poll_request, by_id(TRANSLATE_TAG, &[11], "fr", None)],
            (RICH): []
        }}),
    )], &[TRANSLATE]);
}

#[test]
fn changing_translation_visibility_preserves_other_cached_flags_even_on_failure() {
    let hide = |hidden| json!({"op": "hide", "peer": 41, "hidden": hidden});
    let flags = json!({"op": "visibility", "peer": 41});
    let requests = [1, 0].map(|flag| [words(&[0xe47cb579, flag]), peer()].concat());
    check(
        vec![(
            "a denied request retains the local translation flag without clearing story settings",
            account(
                &[41],
                json!({(VISIBILITY): ["DENIED", words(&[TRUE])]}),
                &[VISIBILITY],
                vec![
                    json!({"op": "seedVisibility", "peer": 41, "flags": 2}),
                    flags.clone(),
                    hide(true),
                    flags.clone(),
                    hide(false),
                    flags,
                ],
            ),
            json!({"trace": [true, 2, true, 3, true, 2], "requests": {(VISIBILITY): requests}}),
        )],
        &[],
    );
}

fn standard_reference(name: &str) -> Value {
    json!({"kind": "standard", "text": name})
}

fn custom_reference() -> Value {
    json!({"kind": "custom", "id": 13, "hash": 71})
}

fn plain(text: Value) -> Value {
    json!({"kind": "plain", "value": text})
}

fn composed(message: Value, diff: Value) -> Value {
    result(json!({"text": message, "diff": diff}))
}

fn wire_standard(name: &str) -> Vec<u8> {
    [words(&[0x1fe9a9bf]), string_tl(name)].concat()
}

fn wire_custom(id: i64, hash: i64) -> Vec<u8> {
    [words(&[0x0773c080]), long(id), long(hash)].concat()
}

fn wire_slug(slug: &str) -> Vec<u8> {
    [words(&[0x1fa01357]), string_tl(slug)].concat()
}

fn wire_prompt(prompt: &str) -> Vec<u8> {
    [words(&[0x0e0c35af]), string_tl(prompt)].concat()
}

#[test]
fn composition_serializes_mode_flags_and_bounds_insert_and_replace_diff_ranges() {
    let max = i32::MAX as u32;
    let min = i32::MIN as u32;
    let diff = text_tl(
        "New word",
        &[
            words(&[0x71777116, 0, 3]),
            words(&[0x0652c1c5, 3, 1]),
            [words(&[0xc6c1e5a7, 4, 4]), string_tl("term")].concat(),
            words(&[0x71777116, 1, u32::MAX]),
            [words(&[0xc6c1e5a7, 2, u32::MAX]), string_tl("invalid")].concat(),
            words(&[0x71777116, 8, 0]),
            words(&[BOLD, 0, 3]),
            words(&[0x71777116, max - 1, 2]),
            [words(&[0xc6c1e5a7, max - 2, max]), string_tl("old")].concat(),
            words(&[0x71777116, min, 3]),
            [words(&[0xc6c1e5a7, min, max]), string_tl("prior")].concat(),
            words(&[0x71777116, max, min]),
            [words(&[0xc6c1e5a7, min, min]), string_tl("invalid")].concat(),
        ],
    );
    let output = text_tl("New word", &[words(&[ITALIC, 4, 4])]);
    let diff_reply = [words(&[0x90d7adfa, 1]), output.clone(), diff].concat();
    let simple = [words(&[0x90d7adfa, 0]), output].concat();
    let input = text("term", &[]);
    let finished = text("New word", &[entity(4, 8, 7)]);
    let wire_input = text_tl("term", &[]);
    let requests = [
        [words(&[0xdaecc589, 1]), wire_input.clone()].concat(),
        [
            words(&[0xdaecc589, 14]),
            wire_input.clone(),
            string_tl("en"),
            wire_standard("formal"),
        ]
        .concat(),
        [
            words(&[0xdaecc589, 4]),
            text_tl("", &[]),
            wire_prompt("Short"),
        ]
        .concat(),
        [
            words(&[0xdaecc589, 15]),
            wire_input,
            string_tl("en"),
            wire_custom(34, 56),
        ]
        .concat(),
    ];
    check(
        vec![(
            "proofread, translate, prompt and explicit style produce distinct requests",
            account(
                &[],
                json!({(COMPOSE): [diff_reply, simple, simple, simple]}),
                &[COMPOSE],
                vec![
                    json!({"op": "compose", "text": input, "mode": {"kind": "proofread"}}),
                    json!({"op": "compose", "text": input, "mode": {"kind": "translate", "language": "en", "emojify": true, "reference": standard_reference("formal")}}),
                    json!({"op": "compose", "mode": {"kind": "stylize", "emojify": false, "prompt": "Short"}}),
                    json!({"op": "composePlain", "text": input, "proofread": true, "language": "en", "reference": {"kind": "custom", "id": 34, "hash": 56}, "emojify": true}),
                ],
            ),
            json!({"trace": [composed(plain(finished.clone()), json!([
                          [0, 3], [4, 8], [8, 8], [max - 1, max], [max - 2, max], [0, 3], [0, max]
                      ])),
                          composed(plain(finished.clone()), json!([])), composed(plain(finished.clone()), json!([])), result(finished)],
               "requests": {(COMPOSE): requests}}),
        )],
        &[],
    );
}

#[test]
fn rich_generation_omits_input_and_an_explicit_prompt_overrides_style() {
    let response = [words(&[0x4c4537c8]), rich_tl("Out")].concat();
    let source = [words(&[0xe4c449fc, 0]), blocks_tl("In")].concat();
    let prompt = wire_prompt("Go");
    let requests = [
        [words(&[0x8d7ae6af, 4]), prompt.clone()].concat(),
        [words(&[0x8d7ae6af, 28]), source.clone(), wire_slug("abc")].concat(),
        [words(&[0x8d7ae6af, 31]), source, string_tl("fr"), prompt].concat(),
    ];
    let page = page("Out");
    let generated = composed(json!({"kind": "rich", "value": page}), json!([]));
    check(
        vec![(
            "generated and styled responses map the same page from different wire shapes",
            account(
                &[],
                json!({(COMPOSE_RICH): vec![response; 3]}),
                &[COMPOSE_RICH, COMPOSE],
                vec![
                    json!({"op": "compose", "page": ["In"], "mode": {"kind": "generate", "prompt": "Go"}}),
                    json!({"op": "compose", "page": ["In"], "mode": {"kind": "stylize", "emojify": true, "reference": {"kind": "slug", "text": "abc"}}}),
                    json!({"op": "composeRich", "page": ["In"], "proofread": true, "language": "fr", "reference": standard_reference("formal"), "prompt": "Go", "emojify": true}),
                ],
            ),
            json!({"trace": [generated, generated, result(page)], "requests": {(COMPOSE_RICH): requests, (COMPOSE): []}}),
        )],
        &[],
    );
}

#[test]
fn direct_and_mode_composition_have_distinct_premium_error_domains() {
    let direct_errors = [
        ("FLOOD_WAIT", "limitExceeded"),
        ("AICOMPOSE_FLOOD_PREMIUM_1", "limitExceeded"),
        ("INPUT_TEXT_EMPTY", "textIsEmpty"),
        ("INPUT_TEXT_TOO_LONG", "textTooLong"),
        ("OTHER", "generic"),
    ];
    let mut plain_replies = Vec::new();
    let mut rich_replies = Vec::new();
    let mut plain_requests = Vec::new();
    let mut rich_requests = Vec::new();
    let mut actions = Vec::new();
    let mut trace = Vec::new();
    for (code, expected) in direct_errors {
        plain_replies.push(json!(code));
        rich_replies.push(json!(code));
        plain_requests.push([words(&[0xdaecc589, 0]), text_tl("x", &[])].concat());
        rich_requests.push([words(&[0x8d7ae6af, 4]), wire_standard("formal")].concat());
        actions.extend([
            json!({"op": "composePlain", "text": text("x", &[]), "proofread": false, "emojify": false}),
            json!({"op": "composeRich", "proofread": false, "reference": standard_reference("formal"), "emojify": false}),
        ]);
        trace.extend([error(expected), error(expected)]);
    }
    let source = [words(&[0xe4c449fc, 0]), blocks_tl("x")].concat();
    for (code, expected) in [
        ("AICOMPOSE_FLOOD_PREMIUM_2", "nonPremiumFlood"),
        ("OTHER", "generic"),
    ] {
        plain_replies.push(json!(code));
        rich_replies.extend([json!(code), json!(code)]);
        plain_requests.push([words(&[0xdaecc589, 1]), text_tl("", &[])].concat());
        rich_requests.extend([
            [words(&[0x8d7ae6af, 17]), source.clone()].concat(),
            [words(&[0x8d7ae6af, 4]), wire_prompt("x")].concat(),
        ]);
        actions.extend([
            json!({"op": "compose", "mode": {"kind": "proofread"}}),
            json!({"op": "compose", "page": ["x"], "mode": {"kind": "proofread"}}),
            json!({"op": "compose", "mode": {"kind": "generate", "prompt": "x"}}),
        ]);
        trace.extend([error(expected), error(expected), error(expected)]);
    }
    check(vec![(
        "direct RPC wrappers map premium flood to the translation error while compose modes expose it separately",
        account(&[], json!({(COMPOSE): plain_replies, (COMPOSE_RICH): rich_replies}), &[COMPOSE, COMPOSE_RICH], actions),
        json!({"trace": trace, "requests": {(COMPOSE): plain_requests, (COMPOSE_RICH): rich_requests}}),
    )], &[]);
}

fn standard_style() -> Value {
    json!({"content": {"d": 0, "v": {"type": "brief", "title": "Brief", "emojiFileId": 90}}})
}

fn custom_style(title: &str) -> Value {
    json!({"content": {"d": 1, "v": {"isCreator": true, "id": 13, "accessHash": 71, "slug": "slug", "emojiFileId": 99,
                                      "title": title, "prompt": "Prompt", "userCount": 7, "authorId": {"iv": 41}}}})
}

fn tone_tl(title: &str) -> Vec<u8> {
    [
        words(&[0xcff63ea9, 31]),
        long(13),
        long(71),
        string_tl("slug"),
        string_tl(title),
        long(99),
        string_tl("Prompt"),
        words(&[7]),
        long(41),
    ]
    .concat()
}

fn tones_tl(hash: i64, rows: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x6c9d0efe]), long(hash), vector(rows), vector(&[])].concat()
}

#[test]
fn tone_refresh_uses_the_cache_hash_and_leaves_saved_styles_on_failure() {
    let standard = [
        words(&[0x9bad6414]),
        string_tl("brief"),
        long(90),
        string_tl("Brief"),
    ]
    .concat();
    let response = tones_tl(789, &[standard, tone_tl("Mine")]);
    let cache = json!({"items": [standard_style(), custom_style("Mine")], "hash": 789});
    let lookup = json!({"op": "lookupStyle", "slug": "brief"});
    let cached = op("styleCache");
    let refreshes = [0, 789, 0].map(|hash| [words(&[0xabd59201]), long(hash)].concat());
    let lookups = vec![[words(&[0xb2e8ba03]), wire_slug("brief")].concat(); 4];
    check(vec![(
        "not modified and server failure preserve the cached styles and lookup empties return nil",
        account(&[], json!({(STYLES): [response, words(&[0xc1f46103]), "OTHER"],
                            (LOOKUP): [response, tones_tl(0, &[]), words(&[0xc1f46103]), "OTHER"]}), &[STYLES, LOOKUP], vec![
            cached.clone(), json!({"op": "refreshStyles", "sendsHash": true}), cached.clone(),
            json!({"op": "refreshStyles", "sendsHash": true}), cached.clone(),
            json!({"op": "refreshStyles", "sendsHash": false}), cached,
            lookup.clone(), lookup.clone(), lookup.clone(), lookup,
        ]),
        json!({"trace": [null, ["answered", null], cache, ["answered", null], cache, ["refused"], cache,
                           {"style": standard_style(), "preview": null}, null, null, null],
               "requests": {(STYLES): refreshes, (LOOKUP): lookups}}),
    )], &[]);
}

#[test]
fn style_mutations_preserve_cache_order_and_failed_requests_do_not_change_it() {
    let standard = standard_style();
    let created = custom_style("Mine");
    let updated = custom_style("New");
    let initial = json!({"items": [standard], "hash": 456});
    let after_create = json!({"items": [created, standard], "hash": 0});
    let after_edit = json!({"items": [updated, standard], "hash": 0});
    let after_remove = json!({"items": [standard], "hash": 0});
    let cache = op("styleCache");
    let create = |display| json!({"op": "createStyle", "displayAuthor": display, "emoji": 99, "title": "Mine", "prompt": "Prompt"});
    let edit = |display| json!({"op": "editStyle", "id": 13, "hash": 71, "displayAuthor": display, "emoji": 99, "title": "New", "prompt": "Prompt"});
    let install = |style: &Value| json!({"op": "installStyle", "style": style["content"]["v"]});
    let unsave = json!({"op": "unsaveStyle", "id": 13, "hash": 71});
    let delete = json!({"op": "deleteStyle", "id": 13, "hash": 71});
    let create_requests = [0, 0, 1].map(|flags| {
        [
            words(&[0x4aa83913, flags]),
            long(99),
            string_tl("Mine"),
            string_tl("Prompt"),
        ]
        .concat()
    });
    let edit_requests = [TRUE, FALSE].map(|display| {
        [
            words(&[0x903bcf59, 15]),
            wire_custom(13, 71),
            words(&[display]),
            long(99),
            string_tl("New"),
            string_tl("Prompt"),
        ]
        .concat()
    });
    let save_requests = [FALSE, FALSE, TRUE, TRUE, FALSE]
        .map(|unsave| [words(&[0x1782cbb1]), wire_custom(13, 71), words(&[unsave])].concat());
    let delete_requests = vec![[words(&[0xdd39316a]), wire_custom(13, 71)].concat(); 2];
    check(
        vec![(
            "create, edit, install, unsave and delete write only on successful requests",
            account(
                &[],
                json!({(CREATE): ["TONES_SAVED_TOO_MANY", "OTHER", tone_tl("Mine")], (EDIT): ["OTHER", tone_tl("New")],
             (SAVE): ["OTHER", words(&[TRUE]), "OTHER", words(&[TRUE]), words(&[TRUE])], (DELETE): ["OTHER", words(&[TRUE])]}),
                &[CREATE, EDIT, SAVE, DELETE],
                vec![
                    json!({"op": "seedStyleCache", "cache": initial}),
                    create(false),
                    cache.clone(),
                    create(false),
                    cache.clone(),
                    create(true),
                    cache.clone(),
                    edit(true),
                    cache.clone(),
                    edit(false),
                    cache.clone(),
                    install(&created),
                    cache.clone(),
                    install(&created),
                    cache.clone(),
                    unsave.clone(),
                    cache.clone(),
                    unsave,
                    cache.clone(),
                    install(&updated),
                    delete.clone(),
                    cache.clone(),
                    delete,
                    cache,
                ],
            ),
            json!({"trace": [true, error("premiumRequired"), initial, error("generic"), initial, result(created), after_create,
                          error("generic"), after_create, result(updated), after_edit,
                          failed("generic"), after_edit, completed(), after_create,
                          failed("generic"), after_create, completed(), after_remove, completed(),
                          failed("generic"), after_edit, completed(), after_remove],
               "requests": {(CREATE): create_requests, (EDIT): edit_requests, (SAVE): save_requests, (DELETE): delete_requests}}),
        )],
        &[],
    );
}

#[test]
fn style_previews_and_tone_examples_keep_both_sides_and_return_nil_on_error() {
    let example = [
        words(&[0xf1d628ec]),
        text_tl("Hi", &[]),
        text_tl("Hey", &[words(&[BOLD, 0, 3])]),
    ]
    .concat();
    let from = text("Hi", &[]);
    let to = text("Hey", &[entity(0, 3, 6)]);
    let preview =
        json!({"op": "previewStyle", "reference": standard_reference("brief"), "index": 3});
    let custom = json!({"op": "toneExample", "reference": custom_reference(), "index": 4});
    let slug = json!({"op": "toneExample", "slug": "abc", "index": 5});
    let actions = vec![
        preview.clone(),
        custom.clone(),
        slug.clone(),
        preview,
        custom,
        slug,
    ];
    let pair = json!({"from": from, "to": to});
    let requests = [
        [words(&[0xd1b4ab14]), wire_standard("brief"), words(&[3])].concat(),
        [words(&[0xd1b4ab14]), wire_custom(13, 71), words(&[4])].concat(),
        [words(&[0xd1b4ab14]), wire_slug("abc"), words(&[5])].concat(),
    ];
    let expected_requests = [&requests[..], &requests[..]].concat();
    check(vec![(
        "reference variants serialize independently and preserve formatting in both example texts",
        account(&[], json!({(EXAMPLE): [example, example, example, "UNKNOWN", "UNKNOWN", "UNKNOWN"]}), &[EXAMPLE], actions),
        json!({"trace": [{"index": 3, "from": plain(from), "to": plain(to)}, pair, pair, null, null, null],
               "requests": {(EXAMPLE): expected_requests}}),
    )], &[]);
}
