use serde_json::{json, Value};

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-net_context", &[json!({"actions": actions})]);
    out[0].as_array().unwrap().clone()
}

fn check(steps: Vec<(Value, Value)>) {
    let (actions, expected): (Vec<Value>, Vec<Value>) = steps.into_iter().unzip();
    let trace = run(actions.clone());
    assert_eq!(trace.len(), expected.len());
    for (index, (row, expected)) in trace.iter().zip(&expected).enumerate() {
        assert_eq!(row, expected, "step {index}: {}", actions[index]);
    }
}

fn a() -> Value {
    json!(["1.1.1.1", 443, false, false])
}

fn b() -> Value {
    json!(["2.2.2.2", 443, false, false])
}

fn c() -> Value {
    json!(["3.3.3.3", 80, false, false])
}

fn media() -> Value {
    json!(["4.4.4.4", 443, true, false])
}

fn proxy() -> Value {
    json!(["5.5.5.5", 443, false, true])
}

fn addresses(rows: Value) -> Value {
    json!(["set", "persistent", "datacenterAddressSetById", rows])
}

fn keys(rows: Value) -> Value {
    json!(["set", "persistent", "datacenterAuthInfoById", rows])
}

fn tokens(rows: Value) -> Value {
    json!(["set", "persistent", "authTokenById", rows])
}

fn got(value: Value) -> Value {
    json!([["=", value]])
}

fn quiet(action: Value) -> (Value, Value) {
    (action, json!([]))
}

fn made(index: usize, dc: i32) -> Value {
    json!([
        ["make", index, 0, false, false],
        ["execute", index, dc, false, null]
    ])
}

#[test]
fn saved_addresses_take_precedence_over_seeds_and_overrides_over_both() {
    check(vec![
        quiet(json!(["observe"])),
        (json!(["keychain", {}]), got(json!(true))),
        quiet(json!(["seed", 2, [a()]])),
        (json!(["addresses", 2]), got(json!([a()]))),
        (json!(["known"]), got(json!([2]))),
        (
            json!(["add", 2, b()]),
            json!([addresses(json!([[2, [b(), a()]]])), ["schemes", 2, false]]),
        ),
        quiet(json!(["add", 2, b()])),
        (
            json!(["update", 2, [c()], false]),
            json!([addresses(json!([[2, [c()]]])), ["schemes", 2, false]]),
        ),
        quiet(json!(["update", 2, [c()], false])),
        (
            json!(["update", 2, [c()], true]),
            json!([addresses(json!([[2, [c()]]])), ["schemes", 2, true]]),
        ),
        quiet(json!(["update", 2, [], true])),
        (
            json!(["add", 3, a()]),
            json!([
                addresses(json!([[2, [c()]], [3, [a()]]])),
                ["schemes", 3, false]
            ]),
        ),
        (json!(["known"]), got(json!([2, 3]))),
        (
            json!(["environment", {"code": "de", "override": [2, media()]}]),
            json!([["environment", "de"], ["=", "de"]]),
        ),
        (json!(["addresses", 2]), got(json!([media()]))),
        (
            json!(["add", 2, proxy()]),
            json!([
                addresses(json!([[2, [proxy(), media()]], [3, [a()]]])),
                ["schemes", 2, false]
            ]),
        ),
        (json!(["addresses", 2]), got(json!([media()]))),
        (json!(["environment", null]), got(json!("de"))),
        (json!(["addresses", 9]), got(json!([]))),
        quiet(json!(["unobserve"])),
        (
            json!(["update", 3, [b()], false]),
            json!([addresses(json!([[2, [proxy(), media()]], [3, [b()]]]))]),
        ),
    ]);
}

#[test]
fn transport_schemes_follow_the_media_and_proxy_preferences_and_the_last_success() {
    check(vec![
        quiet(json!(["update", 4, [a(), media(), proxy()], false])),
        (
            json!(["schemes", 4, false, false, false]),
            got(json!([a(), proxy()])),
        ),
        (json!(["choose", 4]), got(a())),
        quiet(json!(["success", 4, 1])),
        (json!(["choose", 4]), got(proxy())),
        quiet(json!(["failure", 4, 0])),
        (json!(["choose", 4]), got(proxy())),
        quiet(json!(["failure", 4, 1])),
        (json!(["choose", 4]), got(a())),
        (json!(["equal", 0, 0]), got(json!(true))),
        (json!(["equal", 0, 1]), got(json!(false))),
        (
            json!(["schemes", 4, false, false, true]),
            got(json!([proxy(), a()])),
        ),
        (
            json!(["schemes", 4, true, false, false]),
            got(json!([media()])),
        ),
        (
            json!(["schemes", 4, true, true, false]),
            got(json!([media()])),
        ),
        quiet(json!(["update", 5, [a()], false])),
        (json!(["schemes", 5, true, false, false]), got(json!([a()]))),
        (json!(["schemes", 5, true, true, false]), got(json!([]))),
        (json!(["choose", 5]), got(json!(null))),
        (json!(["schemes", 6, false, false, false]), got(json!([]))),
    ]);
}

#[test]
fn the_time_difference_is_saved_and_only_finite_values_are_accepted() {
    check(vec![
        (json!(["keychain", {}]), got(json!(true))),
        (
            json!(["difference", 5.5]),
            json!([["set", "temp", "globalTimeDifference", 5.5]]),
        ),
        (json!(["time"]), got(json!([5.5, true]))),
        quiet(json!(["difference", "nan"])),
        quiet(json!(["difference", "infinity"])),
        (json!(["time"]), got(json!([5.5, true]))),
    ]);
}

#[test]
fn a_keychain_restores_the_saved_state_and_drops_expired_temporary_keys() {
    check(vec![
        (
            json!(["keychain", {
                "difference": -2.5,
                "addresses": [[7, [a()]]],
                "tokens": [[4, "tok"]],
                "publicKeys": [[203, ["k1", "k2"]]],
                "auth": [[0, 2, 11, 1000], [1, 3, 12, 1000], [1, 4, 13, 2_000_000_000]]
            }]),
            got(json!(true)),
        ),
        (json!(["time"]), got(json!([-2.5, true]))),
        (json!(["known"]), got(json!([7]))),
        (json!(["addresses", 7]), got(json!([a()]))),
        (json!(["getToken", 4]), got(json!("tok"))),
        (json!(["getToken", 5]), got(json!(null))),
        (json!(["cdnKeys", 203]), got(json!(["k1", "k2"]))),
        (json!(["cdnKeys", 1]), got(json!([]))),
        (json!(["authInfo", 2, 0]), got(json!([11, [1], 1000, []]))),
        (json!(["authInfo", 3, 1]), got(json!(null))),
        (
            json!(["authInfo", 4, 1]),
            got(json!([13, [1], 2_000_000_000, []])),
        ),
        (json!(["noKeychain"]), got(json!(true))),
        (json!(["time"]), got(json!([-2.5, true]))),
        quiet(json!(["token", 4, "other"])),
    ]);
}

#[test]
fn keys_tokens_and_public_keys_are_saved_and_announced() {
    check(vec![
        quiet(json!(["observe"])),
        (json!(["keychain", {}]), got(json!(true))),
        (
            json!(["auth", 2, 7, 0]),
            json!([keys(json!([[2, 7]])), ["auth", 2, 7, 0]]),
        ),
        (
            json!(["auth", 2, 9, 1]),
            json!([keys(json!([[2, 7], [4294967298u64, 9]])), ["auth", 2, 9, 1]]),
        ),
        quiet(json!(["auth", 0, 5, 0])),
        quiet(json!(["auth", 3, null, 0])),
        (
            json!(["auth", 2, null, 0]),
            json!([keys(json!([[4294967298u64, 9]])), ["auth", 2, null, 0]]),
        ),
        (json!(["authInfo", 2, 0]), got(json!(null))),
        (json!(["authInfo", 2, 1]), got(json!([9, [1, 2, 3], 0, []]))),
        (
            json!(["token", 2, "t2"]),
            json!([tokens(json!([[2, "t2"]])), ["token", 2, "t2"]]),
        ),
        (json!(["getToken", 2]), got(json!("t2"))),
        (
            json!(["removeToken", 2]),
            json!([tokens(json!([])), ["token", 2, null]]),
        ),
        (
            json!(["token", 5, "t5"]),
            json!([tokens(json!([[5, "t5"]])), ["token", 5, "t5"]]),
        ),
        (
            json!(["removeAllTokens"]),
            json!([tokens(json!([])), ["token", 5, null]]),
        ),
        (
            json!(["publicKeys", 203, ["k"]]),
            json!([[
                "set",
                "ephemeral",
                "datacenterPublicKeysById",
                [[203, ["k"]]]
            ]]),
        ),
        (json!(["cdnKeys", 203]), got(json!(["k"]))),
    ]);
}

#[test]
fn a_required_key_is_made_once_and_failures_back_off_before_they_are_reported() {
    check(vec![
        quiet(json!(["observe"])),
        quiet(json!(["required", 2, false, 0])),
        quiet(json!(["authFactory"])),
        quiet(json!(["required", 0, false, 0])),
        quiet(json!(["required", 2, false, 1])),
        (json!(["required", 2, false, 0]), made(0, 2)),
        quiet(json!(["required", 2, false, 0])),
        quiet(json!(["finish", 0, true])),
        (json!(["required", 2, false, 0]), made(1, 2)),
        quiet(json!(["finish", 1, false])),
        quiet(json!(["required", 2, false, 0])),
        (json!(["await", 1]), json!([["authFailed", 2, 0]])),
        (json!(["required", 2, false, 0]), made(2, 2)),
        quiet(json!(["finish", 2, false])),
        quiet(json!(["sleep", 1.4])),
        (json!(["await", 1]), json!([["authFailed", 2, 0]])),
        quiet(json!(["finish", 0, false])),
        (json!(["required", 2, false, 0]), made(3, 2)),
        (
            json!(["finishKey", 3, 5, 0, 1000, 77]),
            json!([["auth", 2, 5, 0]]),
        ),
        (
            json!(["authInfo", 2, 0]),
            got(json!([5, [9, 8], 0, [[77, 1000, 7473243095040u64]]])),
        ),
        quiet(json!(["finishKey", 3, 6, 0, 1, 1])),
        (json!(["required", 2, false, 0]), json!([["auth", 2, 5, 0]])),
        (json!(["required", 4, false, 0]), made(4, 4)),
        (json!(["auth", 4, 8, 0]), json!([["auth", 4, 8, 0]])),
        quiet(json!(["finishKey", 4, 9, 0, 1, 1])),
        (json!(["authInfo", 4, 0]), got(json!([8, [1, 2, 3], 0, []]))),
    ]);
}

#[test]
fn an_action_without_an_implementation_fails_and_is_reported_after_a_delay() {
    check(vec![
        quiet(json!(["observe"])),
        quiet(json!(["baseAuthFactory"])),
        (json!(["required", 2, false, 0]), json!([["makeBase", 1]])),
        (json!(["await", 1]), json!([["authFailed", 2, 0]])),
    ]);
}

#[test]
fn a_cdn_key_is_made_after_its_public_keys_are_fetched_once() {
    check(vec![
        quiet(json!(["observe"])),
        quiet(json!(["authFactory"])),
        quiet(json!(["required", 203, true, 0])),
        quiet(json!(["keyRequests"])),
        (
            json!(["required", 203, true, 0]),
            json!([["requestKeys", 203]]),
        ),
        quiet(json!(["required", 203, true, 0])),
        (
            json!(["keys", 203, ["k1"]]),
            json!([
                ["requestKeysDisposed", 203],
                ["make", 0, 0, true, false],
                ["execute", 0, 203, false, null]
            ]),
        ),
        quiet(json!(["required", 203, true, 0])),
        (json!(["cdnKeys", 203]), got(json!(["k1"]))),
        (
            json!(["required", 204, true, 0]),
            json!([["requestKeys", 204]]),
        ),
        (
            json!(["keys", 204, []]),
            json!([["requestKeysDisposed", 204]]),
        ),
        (json!(["await", 1]), json!([["authFailed", 204, 0]])),
    ]);
}

#[test]
fn a_token_is_transferred_once_per_datacenter_and_failures_are_reported_later() {
    check(vec![
        quiet(json!(["observe"])),
        quiet(json!(["tokenRequired", 2, "t", 1])),
        quiet(json!(["transferFactory"])),
        quiet(json!(["tokenRequired", 2, null, 1])),
        quiet(json!(["tokenRequired", 0, "t", 1])),
        quiet(json!(["tokenRequired", 2, "t", 0])),
        (
            json!(["tokenRequired", 2, "t", 1]),
            json!([["transfer", 0, 1, 2, "t"]]),
        ),
        quiet(json!(["tokenRequired", 2, "t", 1])),
        quiet(json!(["transferDone", 0, true])),
        (
            json!(["tokenRequired", 2, "t", 1]),
            json!([["transfer", 1, 1, 2, "t"]]),
        ),
        quiet(json!(["transferDone", 1, false])),
        quiet(json!(["tokenRequired", 2, "t", 1])),
        (json!(["await", 1]), json!([["transferFailed", 2]])),
        (
            json!(["tokenRequired", 2, "u", 1]),
            json!([["transfer", 2, 1, 2, "u"]]),
        ),
        quiet(json!(["transferDone", 0, false])),
        (
            json!(["removeToken", 2]),
            json!([["transferCancel", 2], ["token", 2, null]]),
        ),
        (
            json!(["tokenRequired", 2, "v", 1]),
            json!([["transfer", 3, 1, 2, "v"]]),
        ),
        quiet(json!(["baseTransferFactory"])),
        (
            json!(["tokenRequired", 3, "w", 1]),
            json!([["makeBaseTransfer"]]),
        ),
        (json!(["await", 1]), json!([["transferFailed", 3]])),
    ]);
}

fn probed(index: usize, dc: i32, key: i64) -> Value {
    json!([
        ["make", index, 1, false, false],
        ["execute", index, dc, true, key]
    ])
}

fn stored(dc: i32, key: i64) -> (Value, Value) {
    (json!(["auth", dc, key, 0]), json!([["auth", dc, key, 0]]))
}

#[test]
fn only_an_unknown_permanent_key_reported_by_the_probe_logs_the_account_out() {
    let invalid = json!([400, "ENCRYPTED_MESSAGE_INVALID"]);
    check(vec![
        quiet(json!(["observe"])),
        quiet(json!(["authFactory"])),
        quiet(json!(["check", 2])),
        stored(2, 7),
        (json!(["check", 2]), probed(0, 2, 7)),
        quiet(json!(["check", 2])),
        quiet(json!(["finish", 0, true])),
        stored(3, 8),
        (json!(["check", 3]), probed(1, 3, 8)),
        quiet(json!(["finish", 1, false])),
        stored(4, 9),
        (json!(["check", 4]), probed(2, 4, 9)),
        quiet(json!([
            "finish",
            2,
            false,
            [401, "ENCRYPTED_MESSAGE_INVALID"]
        ])),
        stored(5, 10),
        (json!(["check", 5]), probed(3, 5, 10)),
        quiet(json!(["finish", 3, false, [400, "OTHER"]])),
        stored(6, 11),
        (json!(["check", 6]), probed(4, 6, 11)),
        stored(6, 12),
        quiet(json!(["finish", 4, false, invalid.clone()])),
        stored(7, 13),
        (json!(["check", 7]), probed(5, 7, 13)),
        quiet(json!(["finishKey", 5, 99, 0, 1, 1])),
        (
            json!(["authInfo", 7, 0]),
            got(json!([13, [1, 2, 3], 0, []])),
        ),
        (
            json!(["finish", 5, false, invalid.clone()]),
            json!([["permanentKeyUnknown", 7, 13], ["loggedOut"]]),
        ),
        quiet(json!(["checkTimeout", 0.3])),
        stored(8, 14),
        (json!(["check", 8]), probed(6, 8, 14)),
        (json!(["await", 1]), json!([["cancel", 6]])),
        quiet(json!(["finish", 6, false, invalid])),
    ]);
}

#[test]
fn discovery_is_throttled_and_releasing_the_context_cancels_everything_pending() {
    check(vec![
        quiet(json!(["observe"])),
        quiet(json!(["discover"])),
        quiet(json!(["discoverer"])),
        (json!(["discover"]), json!([["discover"]])),
        quiet(json!(["discover"])),
        quiet(json!(["authFactory"])),
        quiet(json!(["keyRequests"])),
        quiet(json!(["transferFactory"])),
        stored(2, 7),
        (json!(["check", 2]), probed(0, 2, 7)),
        (json!(["required", 3, false, 0]), made(1, 3)),
        (
            json!(["required", 203, true, 0]),
            json!([["requestKeys", 203]]),
        ),
        (
            json!(["tokenRequired", 4, "t", 1]),
            json!([["transfer", 0, 1, 4, "t"]]),
        ),
        (
            json!(["release"]),
            json!([
                ["discoverDisposed"],
                ["requestKeysDisposed", 203],
                ["cancel", 1],
                ["cancel", 0],
                ["transferCancel", 0]
            ]),
        ),
    ]);
}
