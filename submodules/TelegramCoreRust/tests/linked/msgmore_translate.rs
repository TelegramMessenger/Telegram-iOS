use serde_json::{json, Value};

type Bytes = Vec<u8>;
const TEXT: &str = "messages.translateText";
const RICH: &str = "messages.translateRichMessage";
const HIDE: &str = "messages.togglePeerTranslations";
const TONES: &str = "aicompose.getTones";
const VECTOR: u32 = 0x1cb5c415;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut result = vec![value.len() as u8];
    result.extend_from_slice(value.as_bytes());
    result.resize(result.len().next_multiple_of(4), 0);
    result
}
fn vector(items: &[Bytes]) -> Bytes {
    let mut result = words(&[VECTOR, items.len() as u32]);
    result.extend(items.iter().flatten());
    result
}
fn peer() -> Bytes {
    [words(&[0xdde8a54c]), long(31), long(1031)].concat()
}
fn translated(value: &str) -> Bytes {
    let row = [words(&[0x751f3146]), text(value), vector(&[])].concat();
    [words(&[0x33db32f8]), vector(&[row])].concat()
}
fn rich(count: usize) -> Bytes {
    let page = [
        words(&[0xbaf39d8b, 0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    [words(&[0x4203998f]), vector(&vec![page; count])].concat()
}
fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    let input = json!({"replies": replies, "actions": actions});
    crate::common::batch("linked-msgmore_translate", &[input]).remove(0)
}

#[test]
fn a_local_translation_service_replaces_the_server_and_falls_back_to_original_text() {
    let actual = run(
        json!({(TEXT): [], (RICH): [rich(1)]}),
        json!([
            ["message", 1, "eins", false],
            ["message", 2, "zwei", false],
            ["message", 3, "drei", true],
            ["local", [1, 2], {"1": "one"}, "de"],
            ["translations", [1, 2]],
            ["local", [1, 3], {"1": "uno"}, "de"],
            ["translations", [1, 3]],
            ["local", [2], null, "de"],
            ["translations", [2]],
            ["local", [99], {}, "de"],
        ]),
    );
    let request = [
        words(&[0x0fa72139, 1]),
        peer(),
        vector(&[words(&[3])]),
        text("en"),
    ]
    .concat();
    assert_eq!(
        actual,
        json!({
            "trace": [
                ["done", [[[[1, "eins"], [2, "zwei"]], "de", "en"]]],
                [["one", "en", false], ["zwei", "en", false]],
                ["done", [[[[1, "eins"]], "de", "en"]]],
                [["uno", "en", false], ["", "en", true]],
                ["generic", [[[[2, "zwei"]], "de", "en"]]],
                [["zwei", "en", false]],
                ["done", [[[], "de", "en"]]],
            ],
            "requests": {(TEXT): [], (RICH): [request]},
        })
    );
}

#[test]
fn translation_by_message_id_sends_the_peer_and_id_instead_of_the_text() {
    let actual = run(
        json!({(TEXT): [translated("one"), "MSG_ID_INVALID"], (RICH): [rich(2), "TO_LANG_INVALID"]}),
        json!([
            ["byId", "ignored", 7],
            ["byId", "ignored", 8],
            ["message", 3, "drei", true],
            ["message", 4, "vier", true],
            ["richUnstored", [3, 4]],
            ["translations", [3, 4]],
            ["richUnstored", [3]],
        ]),
    );
    let by_id = |id: u32| {
        [
            words(&[0xf635d2ef, 1]),
            peer(),
            vector(&[words(&[id])]),
            text("en"),
        ]
        .concat()
    };
    let rich_request = |ids: &[u32]| {
        let ids: Vec<_> = ids.iter().map(|x| words(&[*x])).collect();
        [words(&[0x0fa72139, 1]), peer(), vector(&ids), text("en")].concat()
    };
    assert_eq!(
        actual,
        json!({
            "trace": ["one", "invalidMessageId", [3, 4], [null, null], "invalidLanguage"],
            "requests": {
                (TEXT): [by_id(7), by_id(8)],
                (RICH): [rich_request(&[3, 4]), rich_request(&[3])],
            },
        })
    );
}

#[test]
fn hiding_translation_flags_each_cache_kind_and_tells_the_server_even_if_it_refuses() {
    let group = (1_i64 << 32) + 41;
    let channel = (2_i64 << 32) + 51;
    let yes = words(&[0x997275b5]);
    let actual = run(
        json!({(HIDE): [yes, "CHAT_INVALID", yes, yes, yes]}),
        json!([
            ["peers", group, channel],
            ["cached", group, "group", true],
            ["cached", group, "group", false],
            ["cached", channel, "channel", true],
            ["cached", channel, "channel", false],
            ["cached", 31, "secret", true],
        ]),
    );
    let request = |flags: u32, to: Bytes| [words(&[0xe47cb579, flags]), to].concat();
    let group_peer = [words(&[0x35a95cb9]), long(41)].concat();
    let channel_peer = [words(&[0x27bcbbfc]), long(51), long(2051)].concat();
    assert_eq!(
        actual,
        json!({
            "trace": [2, 0, 256, 0, "other"],
            "requests": {(HIDE): [
                request(1, group_peer.clone()),
                request(0, group_peer),
                request(1, channel_peer.clone()),
                request(0, channel_peer),
                request(1, peer()),
            ]},
        })
    );
}

#[test]
fn cloud_styles_expose_ids_and_references_and_compare_every_field() {
    let standard = json!({"standard": ["formal", "Formal", 5]});
    let custom = json!({"custom": [true, 7, 8, "mine", 9, "Mine", "be brief", 3, 31]});
    let mut pairs = vec![json!([standard, standard]), json!([custom, custom])];
    let mut expected = vec![true, true];
    for (index, value) in [json!("casual"), json!("Casual"), json!(null)]
        .into_iter()
        .enumerate()
    {
        let mut changed = standard.clone();
        changed["standard"][index] = value;
        pairs.push(json!([standard, changed]));
        expected.push(false);
    }
    for (index, value) in [
        json!(false),
        json!(70),
        json!(80),
        json!("theirs"),
        json!(null),
        json!("Theirs"),
        json!(null),
        json!(4),
        json!(32),
    ]
    .into_iter()
    .enumerate()
    {
        let mut changed = custom.clone();
        changed["custom"][index] = value;
        pairs.push(json!([custom, changed]));
        expected.push(false);
    }
    pairs.push(json!([standard, custom]));
    expected.push(false);
    let actual = run(
        json!({}),
        json!([
            ["styles", [standard, custom]],
            ["stylesEqual", pairs],
            ["unknownStyle", 2],
        ]),
    );
    assert_eq!(
        actual["trace"],
        json!([
            [
                [
                    ["style", "standard", "formal"],
                    ["standard", "formal"],
                    ["standard", "formal"],
                    ["style", "standard", "formal"],
                    true
                ],
                [
                    ["style", "custom", 7],
                    ["custom", 7, 8],
                    ["custom", 7],
                    ["style", "custom", 7],
                    true
                ],
            ],
            [["neutral"], ["prompt"], ["slug", "s"]],
            expected,
            true,
        ])
    );
}

#[test]
fn the_managed_style_sync_sends_the_stored_hash_and_stores_the_answer() {
    let tone = [
        words(&[0x9bad6414]),
        text("formal"),
        long(5),
        text("Formal"),
    ]
    .concat();
    let answer = [words(&[0x6c9d0efe]), long(78), vector(&[tone]), vector(&[])].concat();
    let actual = run(
        json!({(TONES): [answer]}),
        json!([["seedStyles", 77], ["managed", 78]]),
    );
    assert_eq!(
        actual,
        json!({
            "trace": [[78, [["style", "standard", "formal"]]]],
            "requests": {(TONES): [([words(&[0xabd59201]), long(77)].concat())]},
        })
    );
}
