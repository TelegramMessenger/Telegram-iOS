use serde_json::{json, Value};

type Bytes = Vec<u8>;
const GET: &str = "help.getPromoData";
const HIDE: &str = "help.hidePromoData";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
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
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn strings(values: &[&str]) -> Bytes {
    vector(&values.iter().map(|x| text(x)).collect::<Vec<_>>())
}
fn check(mut input: Value, expected: Value) {
    super::require_linked_backend();
    let methods: Vec<String> = expected["requests"]
        .as_object()
        .into_iter()
        .flat_map(|x| x.keys().cloned())
        .collect();
    input["methods"] = json!(methods);
    let actual = crate::common::batch("linked-managed_promo", &[input]);
    assert_eq!(actual, vec![expected]);
}

fn channel(id: i64, title: &str) -> Bytes {
    [
        words(&[0x7ad15240, 0x2020, 0]),
        long(id),
        long(id + 2000),
        text(title),
        words(&[0x37c1011c, 100]),
    ]
    .concat()
}
fn user(id: i64, name: &str) -> Bytes {
    [
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ]
    .concat()
}
fn with_entities(value: &str) -> Bytes {
    [
        words(&[0x751f3146]),
        text(value),
        vector(&[words(&[0xbd610bc9, 0, 2])]),
    ]
    .concat()
}
#[derive(Default)]
struct Promo<'a> {
    proxy: bool,
    peer: Option<i64>,
    psa: Option<&'a str>,
    message: Option<&'a str>,
    pending: Vec<&'a str>,
    dismissed: Vec<&'a str>,
    custom: Option<&'a str>,
    chats: Vec<Bytes>,
    users: Vec<Bytes>,
}
impl Promo<'_> {
    fn build(&self) -> Bytes {
        let flags = u32::from(self.proxy)
            | u32::from(self.psa.is_some()) << 1
            | u32::from(self.message.is_some()) << 2
            | u32::from(self.peer.is_some()) << 3
            | u32::from(self.custom.is_some()) << 4;
        let mut data = words(&[0x08a4d87a, flags, 600]);
        if let Some(id) = self.peer {
            data.extend([words(&[0xa2a5371e]), long(id)].concat());
        }
        for value in [self.psa, self.message].into_iter().flatten() {
            data.extend(text(value));
        }
        data.extend(strings(&self.pending));
        data.extend(strings(&self.dismissed));
        if let Some(id) = self.custom {
            data.extend(
                [
                    words(&[0xe7e82e12]),
                    text(id),
                    with_entities("Title"),
                    with_entities("Body"),
                    text("https://t.me/x"),
                ]
                .concat(),
            );
        }
        data.extend(vector(&self.chats));
        data.extend(vector(&self.users));
        data
    }
}
fn empty_promo() -> Bytes {
    words(&[0x98f6ac75, 600])
}
fn promo_of(id: i64) -> Promo<'static> {
    Promo {
        proxy: true,
        peer: Some(id),
        chats: vec![channel(id, "Promoted")],
        ..Promo::default()
    }
}
fn get_requests(count: usize) -> Value {
    json!({ GET: vec![words(&[0xc0977421]); count] })
}
fn channel_key(id: i64) -> Value {
    json!(["channel", id])
}
fn proxy_item(id: i64) -> Value {
    json!([channel_key(id), "proxy", false])
}
fn seeded_suggestions() -> Value {
    json!([["OLD"], [], ["GONE"]])
}
fn seed() -> Value {
    json!({
        "items": [[["channel", 99], "proxy"]],
        "suggestions": seeded_suggestions()
    })
}
fn state(items: Value, suggestions: Value, peers: Value) -> Value {
    json!({"items": items, "suggestions": suggestions, "peers": peers})
}

fn check_fetch(promo: Bytes, peers: Value, expected: Value) {
    check(
        json!({
            "action": "fetch",
            "seed": seed(),
            "peers": peers,
            "replies": {GET: [promo]}
        }),
        json!({"stored": expected, "requests": get_requests(1)}),
    );
}

#[test]
fn a_proxy_promo_stores_its_channel_suggestions_and_peers() {
    let promo = Promo {
        pending: vec!["SETUP_PASSWORD", "VALIDATE_PHONE"],
        dismissed: vec!["AUTOARCHIVE"],
        custom: Some("custom-1"),
        users: vec![user(42, "Friend")],
        ..promo_of(55)
    };
    check_fetch(
        promo.build(),
        json!([["channel", 55], ["user", 42]]),
        state(
            json!([proxy_item(55)]),
            json!([
                ["SETUP_PASSWORD", "VALIDATE_PHONE"],
                [[
                    "custom-1",
                    ["Title", [[0, 2, "Bold"]]],
                    ["Body", [[0, 2, "Bold"]]],
                    "https://t.me/x"
                ]],
                ["AUTOARCHIVE"]
            ]),
            json!(["Promoted", "Friend"]),
        ),
    );
}

#[test]
fn a_public_announcement_wins_over_the_proxy_flag_and_shows_without_history_only_with_a_message() {
    for (message, include) in [(Some("Read this"), true), (None, false)] {
        let promo = Promo {
            psa: Some("covid"),
            message,
            ..promo_of(55)
        };
        check_fetch(
            promo.build(),
            json!([]),
            state(
                json!([[channel_key(55), ["covid", message], include]]),
                json!([[], [], []]),
                json!([]),
            ),
        );
    }
}

#[test]
fn a_promo_without_a_kind_a_peer_or_a_known_peer_shows_no_chat() {
    let cases = [
        Promo {
            proxy: false,
            ..promo_of(55)
        },
        Promo {
            proxy: true,
            ..Promo::default()
        },
        Promo {
            proxy: true,
            peer: Some(77),
            ..Promo::default()
        },
    ];
    for promo in cases {
        check_fetch(
            promo.build(),
            json!([]),
            state(json!([]), json!([[], [], []]), json!([])),
        );
    }
}

#[test]
fn an_empty_promo_or_a_failed_fetch_clears_the_chat_and_suggestions() {
    for reply in [json!(empty_promo()), json!("PROMO_FAIL")] {
        check(
            json!({"action": "fetch", "seed": seed(), "replies": {GET: [reply]}}),
            json!({
                "stored": state(json!([]), json!([[], [], []]), json!([])),
                "requests": get_requests(1)
            }),
        );
    }
}

#[test]
fn one_promo_refresh_keeps_the_stored_promo_on_an_error() {
    check(
        json!({"action": "once", "seed": seed(), "replies": {GET: ["PROMO_FAIL"]}}),
        json!({
            "outcome": "refused",
            "stored": state(json!([proxy_item(99)]), seeded_suggestions(), json!([])),
            "requests": get_requests(1)
        }),
    );
    check(
        json!({
            "action": "once",
            "seed": seed(),
            "replies": {GET: [promo_of(55).build()]}
        }),
        json!({
            "outcome": "answered",
            "stored": state(json!([proxy_item(55)]), json!([[], [], []]), json!([])),
            "requests": get_requests(1)
        }),
    );
}

#[test]
fn hiding_the_promo_chat_clears_it_whatever_the_server_answers() {
    for reply in [json!(words(&[0x997275b5])), json!("HIDE_FAIL")] {
        check(
            json!({
                "action": "hide",
                "peer": ["channel", 99],
                "seed": {"items": [[["channel", 99], "proxy"]], "channel": 99},
                "replies": {HIDE: [reply]}
            }),
            json!({
                "stored": state(json!([]), Value::Null, json!([])),
                "requests": {HIDE: [([
                    words(&[0x1e251c95, 0x27bcbbfc]),
                    long(99),
                    long(2099),
                ]
                .concat())]}
            }),
        );
    }
}

#[test]
fn hiding_an_unknown_peer_sends_nothing() {
    check(
        json!({
            "action": "hide",
            "peer": ["channel", 98],
            "seed": {"items": [[["channel", 99], "proxy"]]}
        }),
        json!({
            "stored": state(json!([proxy_item(99)]), Value::Null, json!([])),
            "requests": {HIDE: []}
        }),
    );
}

#[test]
fn only_promoted_channels_are_kept_polled_while_listed() {
    let channel = |id: i64| json!([["channel", id], "proxy"]);
    let user = json!([["user", 42], "proxy"]);
    check(
        json!({
            "action": "polling",
            "seed": {"items": [channel(55), user]},
            "steps": [
                [[["channel", 55], ["psa", "message"]], user],
                [channel(66), user],
                [],
                [channel(66)]
            ]
        }),
        json!({
            "events": [
                ["start 55"],
                ["start 55"],
                ["start 55", "stop 55", "start 66"],
                ["start 55", "stop 55", "start 66", "stop 66"],
                ["start 55", "stop 55", "start 66", "stop 66", "start 66"],
                ["start 55", "stop 55", "start 66", "stop 66", "start 66", "stop 66"]
            ],
            "stored": state(json!([proxy_item(66)]), Value::Null, json!([])),
            "requests": {}
        }),
    );
}

#[test]
fn the_promo_loop_fetches_again_only_when_the_secret_proxy_changes() {
    let first = vec!["start 55"];
    let second = vec!["start 55", "stop 55", "start 66"];
    let stopped = vec!["start 55", "stop 55", "start 66", "stop 66"];
    check(
        json!({
            "action": "loop",
            "replies": {GET: [promo_of(55).build(), promo_of(66).build()]},
            "proxies": [
                [[1080, null, null], 1, 1],
                [[1080, null, "secret"], 2, 3],
                [[1080, "user", "secret"], 2, 3]
            ],
            "afterStop": [1081, null, "secret"]
        }),
        json!({
            "steps": [
                [1, [proxy_item(55)], first],
                [1, [proxy_item(55)], first],
                [2, [proxy_item(66)], second],
                [2, [proxy_item(66)], second],
                [2, [proxy_item(66)], stopped]
            ],
            "stored": state(json!([proxy_item(66)]), json!([[], [], []]), json!([])),
            "requests": get_requests(2)
        }),
    );
}

fn record(key: &str, kind: u8, value: &[u8]) -> Bytes {
    let mut data = vec![key.len() as u8];
    data.extend_from_slice(key.as_bytes());
    data.push(kind);
    data.extend_from_slice(value);
    data
}
fn prefixed(value: &str) -> Bytes {
    [words(&[value.len() as u32]), value.as_bytes().to_vec()].concat()
}

#[test]
fn promo_items_and_suggestions_encode_and_compare() {
    let channel_peer = (2_i64 << 32) | 55;
    let base = |kind: u32| {
        [
            record("peerId", 1, &long(channel_peer)),
            record("_kind", 0, &words(&[kind])),
        ]
        .concat()
    };
    let proxy = base(0);
    let with_message = [
        base(1),
        record("psa.type", 4, &prefixed("covid")),
        record("psa.message", 4, &prefixed("hi")),
    ]
    .concat();
    let without_message = [
        base(1),
        record("psa.type", 4, &prefixed("covid")),
        record("psa.message", 11, &[]),
    ]
    .concat();
    let items = json!([
        [["channel", 55], "proxy"],
        [["channel", 55], ["covid", "hi"]],
        [["channel", 55], ["covid", null]]
    ]);
    let item = |id: i64, kind: Value| json!([["channel", id], kind]);
    let suggestion = |legacy: &str, id: &str, title: &str, bold: bool, body: &str, url: &str| {
        json!([
            [legacy],
            [[id, [title, bold], [body, false], url]],
            [legacy]
        ])
    };
    let first = suggestion("a", "1", "T", false, "B", "u");
    let pairs: Vec<Value> = [
        suggestion("b", "1", "T", false, "B", "u"),
        suggestion("a", "2", "T", false, "B", "u"),
        suggestion("a", "1", "X", false, "B", "u"),
        suggestion("a", "1", "T", true, "B", "u"),
        suggestion("a", "1", "T", false, "X", "u"),
        suggestion("a", "1", "T", false, "B", "v"),
    ]
    .into_iter()
    .map(|other| json!([first, other]))
    .collect();
    let stored = |legacy: &str, id: &str, title: &str, bold: bool, body: &str, url: &str| {
        let entities = if bold {
            json!([[0, 1, "Bold"]])
        } else {
            json!([])
        };
        json!([
            [legacy],
            [[id, [title, entities], [body, []], url]],
            [legacy]
        ])
    };
    check(
        json!({
            "action": "codec",
            "items": items,
            "itemPairs": [
                [item(55, json!("proxy")), item(55, json!("proxy"))],
                [item(55, json!("proxy")), item(56, json!("proxy"))],
                [item(55, json!("proxy")), item(55, json!(["covid", null]))],
                [item(55, json!(["covid", "a"])), item(55, json!(["covid", "b"]))]
            ],
            "suggestionPairs": pairs
        }),
        json!({
            "items": [
                [proxy, [channel_key(55), "proxy", false], true],
                [with_message, [channel_key(55), ["covid", "hi"], true], true],
                [without_message, [channel_key(55), ["covid", null], false], true]
            ],
            "itemEquality": [true, false, false, false],
            "foreign": [false, false, false],
            "suggestionEquality": [
                [true, [[true, true, true]]],
                [false, [[false, true, true]]],
                [false, [[false, false, true]]],
                [false, [[false, false, true]]],
                [false, [[false, true, false]]],
                [false, [[false, true, true]]]
            ],
            "decoded": vec![stored("a", "1", "T", false, "B", "u"); 6]
        }),
    );
}
