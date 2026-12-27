use serde_json::{json, Value};

const USER: [i32; 2] = [0, 41];
const FORUM: [i32; 2] = [2, 63];
const DISMISS: &str = "help.dismissSuggestion";

fn run(actions: Value, replies: Value) -> Value {
    super::require_linked_backend();
    let inputs = [json!({"actions":actions,"replies":replies})];
    let mut results = crate::common::batch("linked-interactive_reads", &inputs);
    assert_eq!(results.len(), 1);
    results.pop().unwrap()
}

fn id(n: i32) -> [i32; 4] {
    [0, 41, 0, n]
}
fn row(key: [i32; 4], thread: Option<i32>, flags: u32, attributes: Value) -> Value {
    json!([key, thread, 100 + key[3], flags, "body", attributes])
}
fn incoming(n: i32, attrs: Value) -> Value {
    row(id(n), None, 4, attrs)
}
fn reaction(unseen: bool) -> Value {
    json!(["reaction", "👍", 1, true, unseen, false, 42, 20])
}
fn observed_reaction(unseen: bool) -> Value {
    json!(["reaction", unseen, [1], [[42, true, unseen, false, 20]]])
}
fn forum() -> Value {
    json!(["forum", FORUM, 2063, "Forum", 2048])
}
fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn dismiss_request(prefix: &[u32], s: &str) -> Vec<u8> {
    let mut request = words(prefix);
    assert!(s.len() < 254);
    request.push(s.len() as u8);
    request.extend_from_slice(s.as_bytes());
    request.resize((request.len() + 3) & !3, 0);
    request
}

#[test]
fn thread_hook_skips_unopened_content_pending_mentions_other_threads_peers_and_ephemeral_rows() {
    let fresh = json!(["mention", false, false]);
    let pending = json!(["mention", false, true]);
    let consumed = json!(["mention", true, false]);
    let unopened = json!(["content", false]);
    let opened = json!(["content", true]);
    let keys = [
        id(1),
        id(2),
        id(3),
        id(4),
        id(5),
        id(6),
        [0, 41, 8, 7],
        [0, 42, 0, 8],
        id(9),
    ];
    let insert = |i: usize, attrs: Value| row(keys[i], Some(20), 4, attrs);
    let rows = json!([
        insert(0, json!([fresh])),
        insert(1, json!([fresh, unopened])),
        insert(2, json!([opened, fresh])),
        insert(3, json!([consumed])),
        insert(4, json!([pending])),
        row(keys[5], Some(21), 4, json!([fresh])),
        insert(6, json!([fresh])),
        insert(7, json!([fresh]))
    ]);
    let untouched = json!([[fresh], [], false, false]);
    assert_eq!(
        run(
            json!([
                ["users", [41, 42]],
                ["hook", USER, 20],
                ["flush"],
                ["insert", rows],
                ["dispose"],
                ["flush"],
                ["insert", [insert(8, json!([fresh]))]],
                ["rows", keys]
            ]),
            json!({})
        ),
        json!([[
            [[pending], [], true, false],
            [[fresh, unopened], [], false, false],
            [[opened, pending], [], true, false],
            [[consumed], [], false, false],
            [[pending], [], false, false],
            untouched,
            untouched,
            untouched,
            untouched
        ]])
    );
}

#[test]
fn outgoing_votes_and_reactions_are_read_together_with_mentions_but_seen_reactions_are_skipped() {
    let rows = json!([
        row(
            id(10),
            None,
            0,
            json!([
                reaction(true),
                ["mention", false, false],
                ["poll", 50, 3, true, "Vote", true]
            ])
        ),
        row(
            id(11),
            None,
            0,
            json!([["poll", 51, 3, true, "Vote", true]])
        ),
        row(id(12), None, 0, json!([reaction(false)])),
        row(
            id(13),
            None,
            0,
            json!([["poll", 52, 7, false, "Other", true]])
        )
    ]);
    assert_eq!(
        run(
            json!([
                ["users", [41, 42]],
                ["hook", USER, null],
                ["flush"],
                ["insert", rows],
                ["dispose"],
                ["rows", [id(10), id(11), id(12), id(13)]]
            ]),
            json!({})
        ),
        json!([[
            [
                [observed_reaction(false), ["mention", false, true]],
                [[50, 3, false]],
                true,
                true
            ],
            [[], [[51, 3, false]], false, true],
            [[observed_reaction(false)], [], false, false],
            [[], [[52, 7, false]], false, false]
        ]])
    );
}

#[test]
fn visible_bounds_are_inclusive_and_updates_deliver_original_reaction_peers() {
    let transient = [0, 41, 7, 4];
    let keys = [id(1), id(2), id(3), id(4), id(5), id(6), transient];
    let r = |n| incoming(n, json!([reaction(true)]));
    let rows = json!([
        r(2),
        r(3),
        incoming(4, json!([["poll", 71, 3, true, "Vote", true]])),
        r(5),
        r(6),
        row(transient, None, 4, json!([reaction(true)]))
    ]);
    let changed = incoming(6, json!([reaction(true), ["content", true]]));
    let peers = json!([[42, true, true, false, 20]]);
    let unseen = json!([[observed_reaction(true)], [], false, false]);
    let seen = json!([[observed_reaction(false)], [], false, true]);
    let poll = json!([[], [[71, 3, false]], false, true]);
    assert_eq!(
        run(
            json!([
                ["users", [41, 42]],
                ["visible", USER],
                ["flush"],
                ["insert", [r(1)]],
                ["callbacks", [id(1)]],
                ["range", [0, 41, 0, 3, 103], [0, 41, 0, 5, 105]],
                ["insert", rows],
                ["callbacks", keys],
                ["rows", keys],
                ["range", [0, 41, 0, 5, 105], null],
                ["update", id(6), changed],
                ["callbacks", keys],
                ["dispose"],
                ["rows", keys]
            ]),
            json!({})
        ),
        json!([
            [null],
            [null, null, peers, null, peers, null, null],
            [unseen, unseen, seen, poll, seen, unseen, unseen],
            [null, null, null, null, null, peers, null],
            [
                unseen,
                unseen,
                seen,
                poll,
                seen,
                [
                    [observed_reaction(false), ["content", true]],
                    [],
                    false,
                    true
                ],
                unseen
            ]
        ])
    );
}

#[test]
fn newest_incoming_mark_survives_older_id_and_index_reads() {
    let state = json!([13, 5, 0, false]);
    assert_eq!(
        run(
            json!([
                ["users", [41]],
                ["insert", [incoming(10, json!([]))]],
                ["reset", USER, 0, 10, 5, 10, 0, false],
                ["hook", USER, null],
                ["flush"],
                [
                    "insert",
                    [
                        incoming(13, json!([])),
                        row(id(12), None, 0, json!([])),
                        incoming(11, json!([]))
                    ]
                ],
                ["dispose"],
                ["state", USER, 0],
                ["maxId", id(11)],
                ["state", USER, 0],
                ["maxId", id(9)],
                ["maxIndex", [0, 41, 0, 10, 110]],
                ["state", USER, 0]
            ]),
            json!({})
        ),
        json!([state, true, state, true, true, state])
    );
}

#[test]
fn forum_marks_stay_within_topic_and_duplicate_manual_reads_queue_one_maximum_per_topic() {
    let topic = |n, thread| row([2, 63, 0, n], Some(thread), 4, json!([]));
    let seed = |thread| {
        json!([
            "seedTopic",
            FORUM,
            thread,
            100,
            11,
            "Topic",
            2,
            false,
            80,
            100,
            83
        ])
    };
    let read = json!([100, 0, 100, 83, false]);
    let marked = json!([100, 0, 100, 83, true]);
    let peer = (2i64 << 32) + 63;
    assert_eq!(
        run(
            json!([
                forum(),
                ["insert", [topic(80, 25), topic(81, 26)]],
                seed(25),
                ["fill", FORUM, 25, 1, 120],
                seed(26),
                ["fill", FORUM, 26, 1, 120],
                ["hook", FORUM, 25],
                ["flush"],
                ["insert", [topic(100, 25), topic(90, 25), topic(110, 26)]],
                ["dispose"],
                ["topic", FORUM, 25],
                ["topic", FORUM, 26],
                ["toggle", FORUM, 25, null],
                ["topic", FORUM, 25],
                ["mark", FORUM, 25],
                ["topic", FORUM, 25],
                ["toggle", FORUM, 25, null],
                ["topic", FORUM, 25],
                ["markMany", FORUM, [26, 26, 27]],
                ["topic", FORUM, 26],
                ["topic", FORUM, 27],
                ["pending"]
            ]),
            json!({})
        ),
        json!([
            read,
            [80, 2, 100, 83, false],
            true,
            marked,
            true,
            marked,
            true,
            read,
            true,
            [110, 0, 110, 83, false],
            null,
            [[peer, 25, 100], [peer, 26, 110]]
        ])
    );
}

#[test]
fn consumption_starts_both_timers_once_only_for_incoming_content() {
    let attrs = json!([
        ["content", false],
        ["mention", false, false],
        ["remove", 30, null],
        ["clear", 45, null]
    ]);
    let keys = [id(1), id(2), id(3)];
    let actual = run(
        json!([
            ["users", [41]],
            [
                "insert",
                [
                    incoming(1, attrs.clone()),
                    row(id(2), None, 0, attrs.clone())
                ]
            ],
            ["now"],
            ["consume", id(1)],
            ["consume", id(2)],
            ["consume", id(3)],
            ["now"],
            ["rows", keys],
            ["version", id(1)],
            ["consume", id(1)],
            ["version", id(1)],
            ["rows", keys]
        ]),
        json!({}),
    );
    let before = actual[0].as_i64().unwrap();
    let after = actual[4].as_i64().unwrap();
    let begin = actual[5][0][0][2][2].as_i64().unwrap();
    assert!((before..=after).contains(&begin));
    let version = actual[6].as_u64().unwrap();
    let rows = json!([
        [
            [
                ["content", true],
                ["mention", false, true],
                ["remove", 30, begin, begin + 30],
                ["clear", 45, begin, begin + 45]
            ],
            [],
            true,
            false
        ],
        [
            [
                ["content", false],
                ["mention", false, false],
                ["remove", 30, null, null],
                ["clear", 45, null, null]
            ],
            [],
            false,
            false
        ],
        null
    ]);
    assert_eq!(
        actual,
        json!([before, true, true, true, after, rows, version, true, version, rows])
    );
}

#[test]
fn secret_receipts_ignore_incoming_and_failed_rows_and_never_replace_an_existing_countdown() {
    let keys = [1, 2, 3, 4].map(|n| [3, 73, 1, n]);
    let timer = json!([["remove", 120, null]]);
    let rows = json!([
        row(keys[0], None, 0, timer.clone()),
        row(keys[1], None, 4, timer.clone()),
        row(keys[2], None, 2, timer.clone()),
        row(keys[3], None, 0, json!([["remove", 120, 1999999990]]))
    ]);
    let inactive = json!([[["remove", 120, null, null]], [], false, false]);
    let result = json!([
        [[["remove", 120, 2000000000, 2000000120]], [], false, false],
        inactive,
        inactive,
        [[["remove", 120, 1999999990, 2000000110]], [], false, false]
    ]);
    assert_eq!(
        run(
            json!([
                ["insert", rows],
                ["maxId", keys[1]],
                ["receipt", keys, 2000000000],
                ["rows", keys],
                ["receipt", keys, 2000000001],
                ["rows", keys]
            ]),
            json!({})
        ),
        json!([false, result, result])
    );
}

#[test]
fn legacy_suggestion_ids_round_trip_case_sensitively_and_reject_peer_only_ids() {
    let known = [
        "AUTOARCHIVE_POPULAR",
        "NEWCOMER_TICKS",
        "VALIDATE_PHONE_NUMBER",
        "VALIDATE_PASSWORD",
        "SETUP_PASSWORD",
        "PREMIUM_UPGRADE",
        "PREMIUM_ANNUAL",
        "PREMIUM_RESTORE",
        "PREMIUM_CHRISTMAS",
        "BIRTHDAY_SETUP",
        "BIRTHDAY_CONTACTS_TODAY",
        "PREMIUM_GRACE",
        "STARS_SUBSCRIPTION_LOW_BALANCE",
        "USERPIC_SETUP",
        "SETUP_LOGIN_EMAIL",
        "SETUP_LOGIN_EMAIL_NOSKIP",
        "SETUP_PASSKEY",
        "WALLET_FIRST_INCOMING_TRANSFER",
    ];
    let lower = known.map(str::to_lowercase);
    assert_eq!(
        run(
            json!([
                ["legacy", known],
                ["legacy", lower],
                ["legacy", ["CONVERT_GIGAGROUP", "UNKNOWN", ""]]
            ]),
            json!({})
        ),
        json!([known, vec![Value::Null; known.len()], [null, null, null]])
    );
}

#[test]
fn blocking_email_skips_transport_and_failed_link_dismissal_filters_without_overwriting_preferences(
) {
    let blocking = "SETUP_LOGIN_EMAIL_NOSKIP";
    let items = ["NEWCOMER_TICKS", "UNKNOWN", blocking, "USERPIC_SETUP"];
    let link = json!([
        "PROMO_X",
        "Title",
        "Details",
        "https://example.test",
        [[0, 2]]
    ]);
    let mut trace = run(
        json!([
            ["shown"],
            ["dismissed"],
            ["seedNotices", items, [link], ["legacy"]],
            ["shown"],
            ["dismiss", blocking],
            ["requests", DISMISS],
            ["dismiss", "PROMO_X"],
            ["shown"],
            ["dismiss", "USERPIC_SETUP"],
            ["shown"],
            ["dismissed"],
            ["requests", DISMISS],
            ["saved"]
        ]),
        json!({(DISMISS):["DENIED",words(&[0x997275b5])]}),
    );
    let dismissed = trace[9].as_array_mut().unwrap();
    assert_eq!(dismissed.len(), 4);
    dismissed[1..].sort_by(|a, b| a.as_str().cmp(&b.as_str()));
    let requests =
        ["PROMO_X", "USERPIC_SETUP"].map(|s| dismiss_request(&[0xf50dbaa1, 0x7f3b18ea], s));
    assert_eq!(
        trace,
        json!([
            [],
            [],
            ["NEWCOMER_TICKS", blocking, "USERPIC_SETUP", link],
            true,
            [],
            true,
            ["NEWCOMER_TICKS", "USERPIC_SETUP"],
            true,
            ["NEWCOMER_TICKS"],
            ["legacy", "PROMO_X", blocking, "USERPIC_SETUP"],
            requests,
            [items, [link], ["legacy"]]
        ])
    );
}

#[test]
fn peer_dismissal_removes_duplicate_suggestions_after_failure_and_retains_unknown_raw_ids() {
    let raw = "CONVERT_GIGAGROUP";
    let channel = dismiss_request(&[0xf50dbaa1, 0x27bcbbfc, 63, 0, 2063, 0], raw);
    let user = dismiss_request(&[0xf50dbaa1, 0xdde8a54c, 41, 0, 1041, 0], raw);
    assert_eq!(
        run(
            json!([
                forum(),
                ["users", [41]],
                ["seedPeerNotices", FORUM, [raw, "FUTURE", raw]],
                ["peerShown", FORUM],
                ["peerShown", USER],
                ["peerDismiss", FORUM, raw],
                ["peerDismiss", USER, raw],
                ["peerShown", FORUM],
                ["peerSaved", FORUM],
                ["requests", DISMISS]
            ]),
            json!({(DISMISS):["DENIED",words(&[0x997275b5])]})
        ),
        json!([[raw, raw], [], true, true, [], ["FUTURE"], [channel, user]])
    );
}
