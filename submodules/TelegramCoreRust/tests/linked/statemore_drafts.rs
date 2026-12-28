use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;
const SELF: i64 = 1000;
const USER: i64 = 41;
const GROUP: i64 = (1 << 32) + 51;
const CHANNEL: i64 = (2 << 32) + 42;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(records: &[Bytes]) -> Bytes {
    let mut data = words(&[VECTOR, records.len() as u32]);
    data.extend(records.iter().flatten().copied());
    data
}
fn draft(flags: u32, reply: Bytes, message: &str, date: u32, tail: Bytes) -> Bytes {
    [
        words(&[0x9cb1d4fa, flags]),
        reply,
        text(message),
        words(&[date]),
        tail,
    ]
    .concat()
}
fn plain(message: &str, date: u32) -> Bytes {
    draft(0, Vec::new(), message, date, Vec::new())
}
fn reply(flags: u32, id: u32, tail: Bytes) -> Bytes {
    [words(&[0x75c1ad70, flags, id]), tail].concat()
}
fn replying(to: Bytes) -> Bytes {
    draft(1 << 4, to, "r", 5, Vec::new())
}
fn to_peer(peer: Bytes) -> Bytes {
    replying(reply(1 << 1, 7, peer))
}
fn parse(bytes: Bytes) -> Value {
    json!({"op":"parse","peer":USER,"draft":bytes})
}
fn run(steps: Vec<Value>) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-statemore_drafts", &[json!({ "steps": steps })]).remove(0)["trace"]
        .take()
}
fn replied(peer: i64) -> Value {
    json!([[peer, 7, null, null], ["text", "r", []], 5, null, null])
}

#[test]
fn a_reply_target_peer_comes_from_the_input_peer_or_the_chat() {
    let from_message =
        |constructor: u32, id: i64| [words(&[constructor, 0x7da07ec9, 3]), long(id)].concat();
    let out = run(vec![
        parse(to_peer([words(&[0x27bcbbfc]), long(42), long(1)].concat())),
        parse(to_peer(from_message(0xbd2a0840, 42))),
        parse(to_peer([words(&[0x35a95cb9]), long(51)].concat())),
        parse(to_peer(words(&[0x7f3b18ea]))),
        parse(to_peer(words(&[0x7da07ec9]))),
        parse(to_peer([words(&[0xdde8a54c]), long(22), long(1)].concat())),
        parse(to_peer(from_message(0xa87b0a1c, 23))),
        parse(replying(reply(0, 7, Vec::new()))),
        parse(replying([words(&[0x5881323a, 0x7da07ec9, 9])].concat())),
        parse(replying([words(&[0x69d66c45, 0x7da07ec9])].concat())),
        parse(replying(words(&[0x4119b95e, 9]))),
        parse(words(&[0x22c44bc8, 0])),
    ]);
    assert_eq!(
        out,
        json!([
            replied(CHANNEL),
            replied(CHANNEL),
            replied(GROUP),
            replied(USER),
            replied(SELF),
            replied(22),
            replied(23),
            replied(USER),
            [null, ["text", "r", []], 5, null, null],
            [null, ["text", "r", []], 5, null, null],
            [null, ["text", "r", []], 5, null, null],
            null
        ])
    );
}

#[test]
fn quotes_reply_subjects_suggested_posts_and_rich_content_are_kept() {
    let bold = words(&[0xbd610bc9, 0, 2]);
    let quoted = [text("quoted"), vector(&[bold.clone()]), words(&[3])].concat();
    let todo = [quoted.clone(), words(&[4])].concat();
    let entities = [
        words(&[0x9cb1d4fa, 1 << 3 | 1 << 7 | 1 << 8]),
        text("bold"),
        vector(&[bold]),
        words(&[8]),
        long(99),
        words(&[0x0e8e37e5, 1 << 3 | 1, 0xbbb6b4a3]),
        long(25),
        words(&[5, 1700]),
    ]
    .concat();
    let ton = [
        words(&[0x9cb1d4fa, 1 << 8]),
        text("t"),
        words(&[8, 0x0e8e37e5, 1 << 3, 0x74aee3e0]),
        long(7_000),
    ]
    .concat();
    let rich = [
        words(&[0x9cb1d4fa, 1 << 9]),
        text("flat"),
        words(&[9, 0xbaf39d8b, 0]),
        vector(&[[words(&[0x467a0766, 0x744694e0]), text("para")].concat()]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let out = run(vec![
        parse(replying(reply(1 << 2 | 1 << 3 | 1 << 4 | 1 << 6, 7, todo))),
        parse(replying(reply(1 << 7, 7, vec![2, 9, 8, 0]))),
        parse(entities),
        parse(ton),
        parse(rich),
    ]);
    assert_eq!(
        out,
        json!([
            [
                [USER, 7, ["quoted", 3, 1], ["todo", 4]],
                ["text", "r", []],
                5,
                null,
                null
            ],
            [
                [USER, 7, null, ["poll", [9, 8]]],
                ["text", "r", []],
                5,
                null,
                null
            ],
            [
                null,
                ["text", "bold", [[0, 2]]],
                8,
                99,
                [["stars", 25, 5], 1700]
            ],
            [null, ["text", "t", []], 8, null, [["ton", 7000, 0], null]],
            [null, ["page", ["para"]], 9, null, null]
        ])
    );
}

#[test]
fn a_fetched_draft_replaces_a_local_one_only_when_strictly_newer() {
    let apply = |peer: i64, thread: Option<i64>, bytes: Bytes| json!({"op":"apply","peer":peer,"thread":thread,"draft":bytes});
    let state = |peer: i64, thread: Option<i64>| json!({"op":"state","peer":peer,"thread":thread});
    let out = run(vec![
        json!({"op":"local","peer":USER,"thread":null,"text":"mine","timestamp":100}),
        apply(USER, None, plain("older", 99)),
        apply(USER, None, plain("same", 100)),
        state(USER, None),
        apply(USER, None, plain("newer", 101)),
        state(USER, None),
        apply(USER, None, words(&[0x22c44bc8, 1, 500])),
        state(USER, None),
        json!({"op":"local","peer":USER,"thread":null,"text":null,"clearedAt":200}),
        apply(USER, None, plain("before the clear", 200)),
        state(USER, None),
        apply(USER, None, plain("after the clear", 201)),
        state(USER, None),
        apply(CHANNEL, Some(5), plain("topic", 50)),
        state(CHANNEL, Some(5)),
        state(CHANNEL, None),
        json!({"op":"apply","peer":CHANNEL,"thread":6,"draft":null}),
        state(CHANNEL, Some(6)),
    ]);
    let body = |message: &str, date: u32| json!([null, ["text", message, []], date, null, null]);
    assert_eq!(
        out,
        json!([
            [[body("mine", 100), null, 100], null],
            [[body("newer", 101), null, 101], null],
            [[body("newer", 101), null, 101], null],
            [[null, 200, null], null],
            [[body("after the clear", 201), null, 201], null],
            [[body("topic", 50), null, 50], null],
            [null, null],
            [null, null]
        ])
    );
}

fn check_fetched_drafts_after_interface_clear(thread: Option<i64>, sibling: i64) {
    let set_interface = |message: Option<&str>| {
        json!({
            "op": "setInterface", "peer": CHANNEL, "thread": thread,
            "opaque": [0, 255, 72, 128], "scroll": [17, 90], "media": [1, 150],
            "text": message, "timestamp": 100
        })
    };
    let observe = |op: &str| json!({"op":op,"peer":CHANNEL,"thread":thread});
    let sibling_state = || json!({"op":"state","peer":CHANNEL,"thread":sibling});
    let fetch = |message: &str, offset: i32| {
        json!({"op":"apply","peer":CHANNEL,"thread":thread,"text":message,"clearOffset":offset})
    };
    let out = run(vec![
        json!({"op":"seedDraftChannel","peer":CHANNEL,"accessHash":2042}),
        json!({"op":"apply","peer":CHANNEL,"thread":sibling,"draft":plain("sibling", 70)}),
        json!({"op":"apply","peer":CHANNEL,"thread":thread,"draft":plain("local", 100)}),
        set_interface(Some("local")),
        observe("interface"),
        sibling_state(),
        set_interface(None),
        observe("drainClearUpload"),
        observe("captureClear"),
        fetch("equal timestamp", 0),
        observe("interface"),
        sibling_state(),
        fetch("newer timestamp", 1),
        observe("interface"),
        sibling_state(),
        json!({"op":"saveDraftRequests"}),
    ]);
    let cleared_at = out[5]["clearedAt"]
        .as_i64()
        .expect("clearing the local draft must persist a timestamp");
    assert!(cleared_at > 150 && cleared_at < i64::from(i32::MAX));
    let body = |message: &str, date: i64| json!([null, ["text", message, []], date, null, null]);
    let interface = |draft: Value, cleared_at: Option<i64>, override_timestamp: i64| {
        json!({
            "draft": draft,
            "clearedAt": cleared_at,
            "overrideTimestamp": override_timestamp,
            "opaque": [0, 255, 72, 128],
            "scroll": [CHANNEL, 0, 17, 90],
            "storedScroll": [CHANNEL, 0, 17, 90],
            "media": [1, 150],
            "uploads": []
        })
    };
    let sibling = json!([[body("sibling", 70), null, 70], null]);
    let cleared = interface(Value::Null, Some(cleared_at), 150);
    let clear_upload = [
        words(&[0xad0f_a15c, thread.is_some() as u32, 0x27bc_bbfc]),
        long(42),
        long(2042),
        text(""),
    ]
    .concat();
    assert_eq!(
        out,
        json!([
            true,
            interface(body("local", 100), None, 150),
            sibling,
            true,
            true,
            cleared,
            cleared,
            sibling,
            interface(body("newer timestamp", cleared_at + 1), None, cleared_at + 1),
            sibling,
            [clear_upload]
        ])
    );
}

#[test]
fn a_chat_interface_clear_rejects_an_equal_fetched_draft() {
    check_fetched_drafts_after_interface_clear(None, 6);
}

#[test]
fn a_topic_interface_clear_rejects_an_equal_fetched_draft() {
    check_fetched_drafts_after_interface_clear(Some(5), 6);
}

#[test]
fn a_fetched_dialog_list_stores_each_chats_composer_style_even_without_a_draft() {
    let style = |flags: u32, language: &str| [words(&[0xa82101f0, flags]), text(language)].concat();
    let styled = |message: &str| {
        draft(
            1 << 10,
            Vec::new(),
            message,
            30,
            style(1 << 1 | 1 << 2, "de"),
        )
    };
    let empty_styled = [words(&[0x22c44bc8, 1 << 1]), style(1 << 1 | 1 << 3, "fr")].concat();
    let state = |peer: i64| json!({"op":"state","peer":peer,"thread":null});
    let out = run(vec![
        json!({"op":"applyList","entries":[[USER, styled("list")], [CHANNEL, empty_styled]]}),
        state(USER),
        state(CHANNEL),
        json!({"op":"applyList","entries":[[USER, words(&[0x22c44bc8, 0])]]}),
        state(USER),
    ]);
    let body = json!([[null, ["text", "list", []], 30, null, null], null, 30]);
    assert_eq!(
        out,
        json!([
            [body, ["de", true, false]],
            [null, ["fr", false, true]],
            [body, null]
        ])
    );
}
