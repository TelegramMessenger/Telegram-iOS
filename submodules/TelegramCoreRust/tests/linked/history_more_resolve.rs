use serde_json::{json, Value};

type Bytes = Vec<u8>;

const GET: &str = "messages.getMessages";
const CHANNEL_GET: &str = "channels.getMessages";
const EMOJI: &str = "messages.getCustomEmojiDocuments";
const SAVED: &str = "messages.getSavedHistory";
const SEARCH: &str = "messages.search";
const SELF: i64 = 1000;
const GROUP: i64 = (1 << 32) | 72;
const NEWS: i64 = (2 << 32) | 63;
const DIRECT: i64 = (2 << 32) | 65;
const MAX: i32 = i32::MAX;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn ints(values: &[i32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut bytes = vec![u8::try_from(value.len()).unwrap()];
    bytes.extend_from_slice(value.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn vector(entries: &[Bytes]) -> Bytes {
    let mut bytes = words(&[0x1cb5c415, u32::try_from(entries.len()).unwrap()]);
    bytes.extend(entries.iter().flatten().copied());
    bytes
}

fn user(id: i64) -> Bytes {
    [
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text("Remote"),
    ]
    .concat()
}

fn group(id: i64) -> Bytes {
    [
        words(&[0x41cbf256, 0]),
        long(id & 0xffff_ffff),
        text("Group"),
        words(&[0x37c1011c, 2, 1, 1]),
    ]
    .concat()
}

fn channel(id: i64) -> Bytes {
    let raw = id & 0xffff_ffff;
    [
        words(&[0x7ad15240, 1 << 13, 0]),
        long(raw),
        long(raw + 2000),
        text("Channel"),
        words(&[0x37c1011c, 1]),
    ]
    .concat()
}

fn peer(id: i64) -> Bytes {
    let constructor = match id >> 32 {
        0 => 0x59511722,
        1 => 0x36c6019a,
        _ => 0xa2a5371e,
    };
    [words(&[constructor]), long(id & 0xffff_ffff)].concat()
}

fn input(peer: i64) -> Bytes {
    let raw = peer & 0xffff_ffff;
    match peer >> 32 {
        0 => [words(&[0xdde8a54c]), long(raw), long(raw + 1000)].concat(),
        1 => [words(&[0x35a95cb9]), long(raw)].concat(),
        _ => [words(&[0x27bcbbfc]), long(raw), long(raw + 2000)].concat(),
    }
}

fn message(chat: i64, id: u32, body: &str) -> Bytes {
    [
        words(&[0xf901a47e, 0, 0, id]),
        peer(chat),
        words(&[500]),
        text(body),
    ]
    .concat()
}

fn answer(head: Bytes, messages: &[Bytes]) -> Bytes {
    [
        head,
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn by_id(ids: &[u32]) -> Bytes {
    let entries: Vec<Bytes> = ids.iter().map(|id| words(&[0xa676a322, *id])).collect();
    [words(&[0x63c66506]), vector(&entries)].concat()
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-history_more_resolve", &[input])
        .pop()
        .unwrap()
}

#[test]
fn accumulated_peers_list_both_parsed_chats_and_users() {
    let actual = run(json!({
        "kind": "allIds",
        "chats": [channel(NEWS), group(GROUP)],
        "users": [user(42), user(41)],
    }));
    assert_eq!(actual["ids"], json!([41, 42, GROUP, NEWS]));
}

#[test]
fn unknown_custom_reaction_files_are_fetched_once_and_a_refusal_is_logged() {
    let document = [
        words(&[0x8fd4c4d8, 0]),
        long(777),
        long(-7),
        vec![2, 8, 9, 0],
        words(&[500]),
        text("image/webp"),
        long(12),
        words(&[2]),
        vector(&[]),
    ]
    .concat();
    let request = |id: i64| [words(&[0xd9ab0f54]), vector(&[long(id)])].concat();
    let actual = run(json!({
        "kind": "emoji",
        "files": [777, 778, 777],
        "replies": {(EMOJI): [vector(&[document]), "DOCUMENT_INVALID"]},
        "methods": [EMOJI],
        "logged": "custom emoji files",
    }));
    assert_eq!(
        actual["files"],
        json!([
            {"result": 777, "stored": true},
            {"result": 778, "stored": false},
            {"result": 777, "stored": true},
        ])
    );
    assert_eq!(
        actual["requests"],
        json!({(EMOJI): [request(777), request(778)]})
    );
    assert_eq!(
        actual["logged"],
        json!(["1 custom emoji files: 400 DOCUMENT_INVALID, a definite answer; not asked again"])
    );
}

#[test]
fn a_replaced_message_target_is_fetched_and_unsent_messages_are_ignored() {
    let actual = run(json!({
        "kind": "resolve",
        "peers": [41],
        "messages": [
            {"peer": 41, "id": 10, "replacement": [41, 30]},
            {"peer": 41, "id": 11, "replacement": [41, 10]},
            {"peer": 41, "replacement": [41, 31]},
        ],
        "replies": {(GET): [answer(words(&[0x1d73e7ea]), &[message(41, 30, "target")])]},
        "methods": [GET, CHANNEL_GET],
    }));
    assert_eq!(
        actual["requests"],
        json!({(GET): [by_id(&[30])], (CHANNEL_GET): []})
    );
    assert_eq!(actual["additional"], json!([[41, 30, "target"]]));
}

#[test]
fn every_answer_shape_of_a_target_fetch_hands_back_its_messages() {
    let channel_request = [
        words(&[0xad8c9a23, 0xf35aec28]),
        long(63),
        long(2063),
        vector(&[words(&[0xa676a322, 30])]),
    ]
    .concat();
    let cases = [
        (
            NEWS,
            CHANNEL_GET,
            answer(words(&[0xc776ba4e, 0, 5, 1]), &[message(NEWS, 30, "post")]),
            channel_request,
            json!([[NEWS, 30, "post"]]),
        ),
        (
            41,
            GET,
            answer(words(&[0x5f206716, 0, 1]), &[message(41, 30, "slice")]),
            by_id(&[30]),
            json!([[41, 30, "slice"]]),
        ),
        (GROUP, GET, words(&[0x74535f21, 0]), by_id(&[30]), json!([])),
    ];
    for (chat, method, reply, request, additional) in cases {
        let actual = run(json!({
            "kind": "resolve",
            "peers": [chat],
            "messages": [{"peer": chat, "id": 10, "replacement": [chat, 30]}],
            "replies": {(method): [reply]},
            "methods": [method],
        }));
        assert_eq!(actual["requests"], json!({(method): [request]}), "{chat}");
        assert_eq!(actual["additional"], additional, "{chat}");
    }
}

#[test]
fn refused_target_and_reply_fetches_are_logged_and_the_write_proceeds() {
    let reply_to = [words(&[0x63c66506]), vector(&[words(&[0xbad88395, 10])])].concat();
    let actual = run(json!({
        "kind": "resolve",
        "peers": [41],
        "messages": [
            {"peer": 41, "id": 10, "reply": [41, 20]},
            {"peer": 41, "id": 11, "replacement": [41, 30]},
        ],
        "replies": {(GET): ["MESSAGE_IDS_EMPTY", "MESSAGE_IDS_EMPTY"]},
        "methods": [GET],
        "logged": "referenced messages",
    }));
    let line =
        "referenced messages in 0:Id(rawValue: 41): 400 MESSAGE_IDS_EMPTY, a definite answer; not asked again";
    assert_eq!(actual["requests"], json!({(GET): [reply_to, by_id(&[30])]}));
    assert_eq!(actual["additional"], json!([]));
    assert_eq!(actual["logged"], json!([line, line]));
}

struct Saved {
    parent: Option<i64>,
    bounds: [i32; 4],
}

impl Saved {
    fn bytes(&self) -> Bytes {
        let mut bytes = words(&[0x998ab009, u32::from(self.parent.is_some())]);
        if let Some(parent) = self.parent {
            bytes.extend(input(parent));
        }
        let [offset, add, max, min] = self.bounds;
        [
            bytes,
            input(42),
            ints(&[offset, 0, add, 20, max, min, 9, 0]),
        ]
        .concat()
    }
}

fn reaction_search(bounds: [i32; 4]) -> Bytes {
    let [offset, add, max, min] = bounds;
    [
        words(&[0x29ee847a, 1 << 3]),
        input(NEWS),
        words(&[0]),
        vector(&[[words(&[0x1b2286b8]), text("👍")].concat()]),
        words(&[0x57e2f66c, 0, 0]),
        ints(&[offset, add, 20, max, min, 0, 0]),
    ]
    .concat()
}

#[test]
fn core_bounds_replace_the_offsets_of_saved_history_and_reaction_searches() {
    let core = [100, -7, 200, 50];
    let saved = |peer: i64, direction: Value| {
        json!({"peer": peer, "thread": 42, "subPeer": 42, "count": 20, "direction": direction,
            "method": SAVED, "monoforum": peer == DIRECT})
    };
    let reaction = |direction: Value| {
        json!({"peer": NEWS, "count": 20, "direction": direction, "space": ["reaction", "👍", null],
            "method": SEARCH})
    };
    let bounded = |mut case: Value| {
        case["bounds"] = json!(core);
        case
    };
    let upward = json!(["range", 10, 30]);
    let downward = json!(["range", 30, 10]);
    let actual = run(json!({
        "kind": "request",
        "cases": [
            saved(SELF, upward.clone()),
            bounded(saved(SELF, upward.clone())),
            bounded(saved(DIRECT, json!(["around", 15]))),
            reaction(downward.clone()),
            bounded(reaction(downward.clone())),
        ],
    }));
    let built = |range: [i32; 2], sent: Bytes| json!({"built": true, "implicit": false, "range": range, "sent": [sent]});
    let own = |bounds| Saved {
        parent: None,
        bounds,
    };
    assert_eq!(
        actual["cases"],
        json!([
            built([10, 30], own([9, -20, 30, 9]).bytes()),
            built([10, 30], own(core).bytes()),
            built(
                [1, MAX - 1],
                Saved {
                    parent: Some(DIRECT),
                    bounds: core
                }
                .bytes()
            ),
            built([10, 30], reaction_search([31, 0, 31, 10])),
            built([10, 30], reaction_search(core)),
        ])
    );
}

#[test]
fn a_tag_search_of_a_posts_comments_scopes_to_the_post() {
    let search = [
        words(&[0x29ee847a, 1 << 1]),
        input(NEWS),
        words(&[0, 7, 0x56e9f0e4, 0, 0]),
        ints(&[31, 0, 20, 31, 10, 0, 0]),
    ]
    .concat();
    let actual = run(json!({
        "kind": "request",
        "cases": [{"peer": NEWS, "thread": 7, "fromChannel": true, "count": 20,
            "direction": ["range", 30, 10], "space": ["tag", 1], "method": SEARCH}],
    }));
    assert_eq!(
        actual["cases"],
        json!([{"built": true, "implicit": false, "range": [10, 30], "sent": [search]}])
    );
}

const DIALOG_LIST: &str = "messages.getDialogs";
const PINNED: &str = "messages.getPinnedDialogs";

fn list_dialog(peer_id: i64, top: u32) -> Bytes {
    [
        words(&[0xfc89f7f3, 0]),
        peer(peer_id),
        words(&[top, top, 0, 0, 0, 0, 0, 0x99622c0c, 0]),
    ]
    .concat()
}

fn list_folder() -> Bytes {
    [
        words(&[0x71bd134c, 0, 0xff544e65, 0, 1]),
        text("Archive"),
        peer(41),
        words(&[9, 3, 0, 12, 0]),
    ]
    .concat()
}

fn list_body(dialogs: &[Bytes], users: &[i64]) -> Bytes {
    [
        vector(dialogs),
        vector(&[]),
        vector(&[]),
        vector(&users.iter().map(|id| user(*id)).collect::<Vec<_>>()),
    ]
    .concat()
}

fn all_dialogs(dialogs: &[Bytes], users: &[i64]) -> Bytes {
    [
        words(&[0x2dfdd993, 0]),
        vector(dialogs),
        vector(&[]),
        vector(&[]),
        vector(&users.iter().map(|id| user(*id)).collect::<Vec<_>>()),
    ]
    .concat()
}

fn pinned_dialogs(dialogs: &[Bytes], users: &[i64]) -> Bytes {
    [
        words(&[0xa749f3e5, 0]),
        list_body(dialogs, users),
        words(&[0xa56c2a3e, 1, 2, 3, 4, 0]),
    ]
    .concat()
}

fn list_request() -> Bytes {
    words(&[0xa0f4cb4f, 2, 0, 0, 0, 0x7f3b18ea, 100, 0, 0])
}

fn page_case(retries: bool, replies: Value) -> Value {
    run(json!({
        "kind": "page",
        "retries": retries,
        "replies": replies,
        "methods": [PINNED, DIALOG_LIST],
    }))
}

#[test]
fn a_single_attempt_page_treats_a_frozen_pinned_answer_as_missing_and_fails_on_other_errors() {
    let dialogs = all_dialogs(&[list_dialog(41, 9)], &[41]);
    let frozen = page_case(
        false,
        json!({(PINNED): ["FROZEN_METHOD_INVALID"], (DIALOG_LIST): [dialogs]}),
    );
    assert_eq!(
        frozen["page"],
        json!({"chats": [41], "pinned": null, "summaries": [], "groups": []})
    );
    assert_eq!(
        frozen["requests"],
        json!({(PINNED): [words(&[0xd6b94df2, 0])], (DIALOG_LIST): [list_request()]})
    );
    let broken = page_case(
        false,
        json!({(PINNED): ["PINNED_DIALOGS_TOO_MUCH"], (DIALOG_LIST): [dialogs]}),
    );
    assert_eq!(broken["page"], json!({"error": "PINNED_DIALOGS_TOO_MUCH"}));
}

#[test]
fn a_pinned_archive_entry_gives_its_summary_and_the_archive_is_fetched_too() {
    let actual = page_case(
        true,
        json!({
            (PINNED): [pinned_dialogs(&[list_dialog(42, 8), list_folder()], &[42])],
            (DIALOG_LIST): [
                all_dialogs(&[list_dialog(41, 9)], &[41]),
                all_dialogs(&[list_dialog(43, 7)], &[43]),
            ],
        }),
    );
    assert_eq!(
        actual["page"],
        json!({"chats": [41, 42], "pinned": [42], "summaries": [[1, 12, 3]], "groups": [[43, 1]]})
    );
    assert_eq!(
        actual["requests"][DIALOG_LIST],
        json!([
            list_request(),
            words(&[0xa0f4cb4f, 2, 1, 0, 0, 0x7f3b18ea, 32, 0, 0])
        ])
    );
}

#[test]
fn a_page_waits_for_the_authorized_state_before_it_asks() {
    let actual = run(json!({
        "kind": "page",
        "authorizeLater": true,
        "replies": {
            (PINNED): [pinned_dialogs(&[], &[])],
            (DIALOG_LIST): [all_dialogs(&[], &[])],
        },
        "methods": [PINNED, DIALOG_LIST],
    }));
    assert_eq!(actual["before"], json!({"finished": false, "requests": 0}));
    assert_eq!(
        actual["page"],
        json!({"chats": [], "pinned": [], "summaries": [], "groups": []})
    );
}
