use serde_json::{json, Value};

type Bytes = Vec<u8>;
const LIST: &str = "account.getAuthorizations";
const RESET: &str = "account.resetAuthorization";
const RESET_ALL: &str = "auth.resetAuthorizations";
const TTL: &str = "account.setAuthorizationTTL";
const CHANGE: &str = "account.changeAuthorizationSettings";
const WEB: &str = "account.getWebAuthorizations";
const WEB_RESET: &str = "account.resetWebAuthorization";
const WEB_RESET_ALL: &str = "account.resetWebAuthorizations";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(items: Vec<Bytes>) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn yes() -> Bytes {
    words(&[0x997275b5])
}
fn no() -> Bytes {
    words(&[0xbc799737])
}
fn authorization(flags: u32, hash: i64, tag: &str) -> Bytes {
    [
        words(&[0xad01d61d, flags]),
        long(hash),
        text(&format!("{tag} device")),
        text(&format!("{tag} platform")),
        text(&format!("{tag} system")),
        words(&[2040]),
        text(&format!("{tag} app")),
        text(&format!("{tag} version")),
        words(&[100, 200]),
        text(&format!("{tag} ip")),
        text(&format!("{tag} country")),
        text(&format!("{tag} region")),
    ]
    .concat()
}
fn authorizations(ttl: u32, items: Vec<Bytes>) -> Bytes {
    [words(&[0x4bff8ea0, ttl]), vector(items)].concat()
}
fn session(hash: i64, tag: &str, flags: i32) -> Value {
    json!([
        hash,
        format!("{tag} device"),
        format!("{tag} platform"),
        format!("{tag} system"),
        2040,
        format!("{tag} app"),
        format!("{tag} version"),
        100,
        200,
        format!("{tag} ip"),
        format!("{tag} country"),
        format!("{tag} region"),
        flags,
        hash == 0
    ])
}
fn added(hash: i64, flags: i32) -> Value {
    json!([
        hash, "added", "added", "added", 1, "added", "added", 1, 2, "added", "added", "added",
        flags, false
    ])
}
fn web(hash: i64, bot: i64, tag: &str) -> Bytes {
    [
        words(&[0xa6f8f452]),
        long(hash),
        long(bot),
        text(&format!("{tag}.example")),
        text("Safari"),
        text("macOS"),
        words(&[300, 400]),
        text("10.0.0.1"),
        text(tag),
    ]
    .concat()
}
fn web_value(hash: i64, bot: i64, tag: &str) -> Value {
    json!([
        hash,
        bot,
        format!("{tag}.example"),
        "Safari",
        "macOS",
        300,
        400,
        "10.0.0.1",
        tag
    ])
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

fn case(replies: Value, actions: Value, trace: Value, requests: Value) -> (Value, Value) {
    (
        json!({"replies":replies,"actions":actions}),
        json!({"trace":trace,"requests":requests}),
    )
}
fn check(cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = crate::common::batch("linked-auth_sessions", &inputs);
    for (index, (actual, expected)) in actual.into_iter().zip(expected).enumerate() {
        assert_eq!(actual, expected, "case {index}");
    }
}

#[test]
fn active_sessions_decode_flags_and_apply_local_edits() {
    let list = authorizations(
        180,
        vec![
            authorization(0b100_0110, 0, "one"),
            authorization((1 << 3) | (1 << 4), 9_000_000_001, "two"),
            authorization(0, -5, "three"),
        ],
    );
    let change = |flags: u32, hash: i64, value: Bytes| {
        [words(&[0x40f48462, flags]), long(hash), value].concat()
    };
    let one = session(0, "one", 2 | 4 | 8 | 16 | 64);
    let two = |flags: i32| session(9_000_000_001, "two", flags);
    let three = |flags: i32| session(-5, "three", flags);
    let actions = json!([
        ["open"],
        ["load"],
        ["state"],
        ["add", 77, 4],
        ["add", -5, 0],
        ["state"],
        ["secret", 9_000_000_001_i64, true],
        ["secret", -5, false],
        ["calls", 9_000_000_001_i64, true],
        ["calls", -5, false],
        ["secret", 404, true],
        ["calls", 404, false],
        ["state"],
        ["ttl", 0],
        ["ttl", 9999],
        ["ttl", 30],
        ["state"]
    ]);
    let after = json!([added(77, 4), one, two(8 | 16), three(0)]);
    let trace = json!([
        [[one, two(0), three(8 | 16)], 180],
        [[added(77, 4), one, two(0), three(8 | 16)], 180],
        "ok",
        "ok",
        "ok",
        "generic",
        "ok",
        "generic",
        [after, 180],
        "ok",
        "ok",
        "generic",
        [after, 30]
    ]);
    let ttl = |days: u32| words(&[0xbf899aa0, days]);
    check(vec![case(
        json!({
            (LIST): [list],
            (CHANGE): [yes(), yes(), yes(), "CHANGE_FIXTURE", yes(), "CHANGE_FIXTURE"],
            (TTL): [yes(), yes(), "TTL_FIXTURE"]
        }),
        actions,
        trace,
        json!({
            (LIST): [words(&[0xe320c158])],
            (CHANGE): [
                change(1, 9_000_000_001, no()),
                change(1, -5, yes()),
                change(2, 9_000_000_001, no()),
                change(2, -5, yes()),
                change(1, 404, no()),
                change(2, 404, yes())
            ],
            (TTL): [ttl(1), ttl(365), ttl(30)]
        }),
    )]);
}

#[test]
fn session_termination_distinguishes_fresh_reset_and_keeps_the_current_session() {
    let list = authorizations(
        7,
        vec![
            authorization(0, 0, "current"),
            authorization(0, 11, "eleven"),
            authorization(0, 12, "twelve"),
            authorization(0, 13, "thirteen"),
        ],
    );
    let current = session(0, "current", 24);
    let other = |hash: i64, tag: &str| session(hash, tag, 24);
    let actions = json!([
        ["open"],
        ["state"],
        ["remove", 11],
        ["remove", 12],
        ["remove", 12],
        ["state"],
        ["remove", 12],
        ["remove", 999],
        ["state"],
        ["removeOther"],
        ["removeOther"],
        ["state"],
        ["removeOther"],
        ["state"],
        ["load"],
        ["current"],
        ["state"]
    ]);
    let full = json!([
        current,
        other(11, "eleven"),
        other(12, "twelve"),
        other(13, "thirteen")
    ]);
    let after_remove = json!([current, other(11, "eleven"), other(13, "thirteen")]);
    let trace = json!([
        [full, 7],
        "freshReset",
        "generic",
        "ok",
        [[current, other(11, "eleven"), other(13, "thirteen")], 7],
        "ok",
        "ok",
        [after_remove, 7],
        "freshReset",
        "generic",
        [after_remove, 7],
        "ok",
        [[current], 7],
        [true, [0], 7],
        [[], 1]
    ]);
    let reset = |hash: i64| [words(&[0xdf77f3bc]), long(hash)].concat();
    let all = words(&[0x9fab0d1a]);
    check(vec![case(
        json!({
            (LIST): [list, [400, "FROZEN_METHOD_INVALID"]],
            (RESET): [[406, "FRESH_RESET_AUTHORISATION_FORBIDDEN"], "HASH_INVALID", yes(), yes(), no()],
            (RESET_ALL): [[406, "FRESH_RESET_AUTHORISATION_FORBIDDEN"], "RESET_FIXTURE", yes()]
        }),
        actions,
        trace,
        json!({
            (LIST): [words(&[0xe320c158]), words(&[0xe320c158])],
            (RESET): [reset(11), reset(12), reset(12), reset(12), reset(999)],
            (RESET_ALL): [all.clone(), all.clone(), all]
        }),
    )]);
}

#[test]
fn web_sessions_load_bots_and_remove_only_confirmed_sessions() {
    let list = [
        words(&[0xed56c9fc]),
        vector(vec![web(1, 21, "alpha"), web(2, 22, "beta")]),
        vector(vec![user(21, "Alpha bot"), user(22, "Beta bot")]),
    ]
    .concat();
    let alpha = web_value(1, 21, "alpha");
    let beta = web_value(2, 22, "beta");
    let bots = json!([[21, "Alpha bot"], [22, "Beta bot"]]);
    let actions = json!([
        ["openWeb"],
        ["loadWeb"],
        ["webState"],
        ["removeWeb", 1],
        ["webState"],
        ["removeWeb", 2],
        ["webState"],
        ["removeAllWeb"],
        ["webState"],
        ["removeAllWeb"],
        ["webState"],
        ["loadWeb"],
        ["webState"]
    ]);
    let trace = json!([
        [[alpha, beta], bots],
        false,
        [[alpha, beta], bots],
        true,
        [[alpha], bots],
        false,
        [[alpha], bots],
        true,
        [[], []],
        [[], []]
    ]);
    let reset = |hash: i64| [words(&[0x2d01b9ef]), long(hash)].concat();
    let request = words(&[0x182e6d6f]);
    check(vec![case(
        json!({
            (WEB): [list, "FROZEN_METHOD_INVALID"],
            (WEB_RESET): [no(), "WEB_FIXTURE", yes()],
            (WEB_RESET_ALL): [no(), "WEB_FIXTURE", yes()]
        }),
        actions,
        trace,
        json!({
            (WEB): [request.clone(), request],
            (WEB_RESET): [reset(1), reset(2), reset(2)],
            (WEB_RESET_ALL): [words(&[0x682d2594]), words(&[0x682d2594]), words(&[0x682d2594])]
        }),
    )]);
}

#[test]
fn session_reviews_expire_by_configured_age_and_are_removed_on_confirm_or_terminate() {
    let week = 7 * 24 * 60 * 60;
    let defaults = case(
        json!({}),
        json!([
            ["review", 1, week + 60],
            ["review", 2, week - 600],
            ["invalidReview", 3],
            ["reviews"],
            ["cleanup"],
            ["reviews"]
        ]),
        json!([[-1, 2, 1], "ok", [2]]),
        json!({}),
    );
    let configured = case(
        json!({}),
        json!([
            ["autoconfirm", 100.4],
            ["review", 1, 160],
            ["review", 2, 10],
            ["cleanup"],
            ["reviews"]
        ]),
        json!(["ok", [2]]),
        json!({}),
    );
    let change = |hash: i64| [words(&[0x40f48462, 8]), long(hash)].concat();
    let reset = |hash: i64| [words(&[0xdf77f3bc]), long(hash)].concat();
    let actions = json!([
        ["review", 21, 5],
        ["review", 22, 5],
        ["review", 23, 5],
        ["confirm", 21],
        ["reviews"],
        ["confirm", 99],
        ["terminate", 22],
        ["reviews"],
        ["terminate", 23],
        ["reviews"]
    ]);
    let acting = case(
        json!({(CHANGE): [yes(), "CONFIRM_FIXTURE"], (RESET): [yes(), [406, "FRESH_RESET_AUTHORISATION_FORBIDDEN"]]}),
        actions,
        json!(["ok", [23, 22], "ok", "ok", [23], "freshReset", []]),
        json!({
            (CHANGE): [change(21), change(99)],
            (RESET): [reset(22), reset(23)]
        }),
    );
    check(vec![defaults, configured, acting]);
}

#[test]
fn a_new_authorization_update_reloads_the_sessions_and_released_terminations_complete() {
    let one = session(0, "current", 24);
    let two = session(11, "eleven", 24);
    let first = authorizations(7, vec![authorization(0, 0, "current")]);
    let second = authorizations(
        7,
        vec![
            authorization(0, 0, "current"),
            authorization(0, 11, "eleven"),
        ],
    );
    let held = |bytes: Bytes| json!({ "held": bytes });
    let reset = [words(&[0xdf77f3bc]), long(11)].concat();
    let change = [words(&[0x40f48462, 1]), long(11), no()].concat();
    check(vec![case(
        json!({
            (LIST): [first.clone(), second, first],
            (RESET): [held(yes())],
            (RESET_ALL): [held(yes())],
            (CHANGE): ["SECRET_FIXTURE"]
        }),
        json!([
            ["open"],
            ["state"],
            ["authorization", 11],
            ["requested", LIST, 2],
            ["state"],
            ["secret", 11, true],
            ["releasedRemove", 11],
            ["open"],
            ["state"],
            ["releasedRemoveOther"]
        ]),
        json!([
            [[one], 7],
            [[one, two], 7],
            "generic",
            "ok",
            [[one], 7],
            "ok"
        ]),
        json!({
            (LIST): vec![words(&[0xe320c158]); 3],
            (RESET): [reset],
            (RESET_ALL): [words(&[0x9fab0d1a])],
            (CHANGE): [change]
        }),
    )]);
}

#[test]
fn web_session_states_compare_sessions_field_by_field_and_bots_by_identity() {
    let listed = |tag: &str| {
        [
            words(&[0xed56c9fc]),
            vector(vec![web(1, 21, tag)]),
            vector(vec![user(21, "Alpha bot")]),
        ]
        .concat()
    };
    let bots_only = [
        words(&[0xed56c9fc]),
        vector(vec![]),
        vector(vec![user(21, "Alpha bot")]),
    ]
    .concat();
    check(vec![case(
        json!({
            (WEB): [listed("alpha"), listed("alpha"), listed("beta"), bots_only],
            (WEB_RESET_ALL): [yes(), yes()]
        }),
        json!([
            ["openWeb"],
            ["rememberWeb"],
            ["loadWeb"],
            ["compareWeb"],
            ["loadWeb"],
            ["compareWeb"],
            ["loadWeb"],
            ["webState"],
            ["removeAllWeb"],
            ["webState"],
            ["removeAllWeb"],
            ["webState"]
        ]),
        json!([
            [true, true],
            [false, false],
            [[], [[21, "Alpha bot"]]],
            true,
            [[], []],
            true,
            [[], []]
        ]),
        json!({
            (WEB): vec![words(&[0x182e6d6f]); 4],
            (WEB_RESET_ALL): vec![words(&[0x682d2594]); 2]
        }),
    )]);
}
