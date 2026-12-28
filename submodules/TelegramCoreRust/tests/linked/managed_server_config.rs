use serde_json::{json, Value};

type Bytes = Vec<u8>;
const CONFIG: &str = "help.getConfig";
const TTL: &str = "messages.getDefaultHistoryTTL";
const APP: &str = "help.getAppConfig";
const PROMO: &str = "help.getPremiumPromo";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn raw(data: &[u8]) -> Bytes {
    assert!(data.len() < 254);
    let mut out = vec![data.len() as u8];
    out.extend_from_slice(data);
    out.resize(out.len().next_multiple_of(4), 0);
    out
}
fn text(value: &str) -> Bytes {
    raw(value.as_bytes())
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn check(mut input: Value, expected: Value) {
    super::require_linked_backend();
    let methods: Vec<String> = expected["requests"]
        .as_object()
        .unwrap()
        .keys()
        .cloned()
        .collect();
    input["methods"] = json!(methods);
    let actual = crate::common::batch("linked-managed_server_config", &[input]);
    assert_eq!(actual, vec![expected]);
}

fn dc_option(flags: u32, id: u32, ip: &str, port: u32, secret: Option<&[u8]>) -> Bytes {
    let mut data = [words(&[0x18b7a10d, flags, id]), text(ip), words(&[port])].concat();
    if let Some(secret) = secret {
        data.extend(raw(secret));
    }
    data
}

#[derive(Default)]
struct Config<'a> {
    flags: u32,
    options: Vec<Bytes>,
    limits: [u32; 7],
    autoupdate: Option<&'a str>,
    gif: Option<&'a str>,
    venue: Option<&'a str>,
    img: Option<&'a str>,
    webfile: u32,
    language: Option<(&'a str, u32, u32)>,
    reaction: Option<Bytes>,
    autologin: Option<&'a str>,
}

impl Config<'_> {
    fn build(&self) -> Bytes {
        let [chat, megagroup, forwarded, edit, revoke, revoke_pm, stickers] = self.limits;
        let mut flags = self.flags;
        for (present, bit) in [
            (self.autoupdate.is_some(), 7),
            (self.gif.is_some(), 9),
            (self.venue.is_some(), 10),
            (self.img.is_some(), 11),
            (self.language.is_some(), 2),
            (self.reaction.is_some(), 15),
            (self.autologin.is_some(), 16),
        ] {
            if present {
                flags |= 1 << bit;
            }
        }
        let mut data = [
            words(&[0xcc1a241e, flags, 1000, 2000, 0xbc799737, 2]),
            vector(&self.options),
            text("example.org"),
            words(&[chat, megagroup, forwarded]),
            words(&[1, 2, 3, 4, 5, 6, 7, 8]),
            words(&[edit, revoke, revoke_pm, 9, stickers, 10]),
            words(&[11, 12, 13, 14]),
            text("https://t.me/"),
        ]
        .concat();
        for value in [self.autoupdate, self.gif, self.venue, self.img]
            .into_iter()
            .flatten()
        {
            data.extend(text(value));
        }
        data.extend(words(&[1024, 4096, self.webfile]));
        if let Some((code, version, base)) = self.language {
            data.extend(text(code));
            data.extend(words(&[version, base]));
        }
        if let Some(reaction) = &self.reaction {
            data.extend(reaction.clone());
        }
        if let Some(token) = self.autologin {
            data.extend(text(token));
        }
        data
    }
}

fn history_ttl(period: u32) -> Bytes {
    words(&[0x43b46b20, period])
}
fn config_requests(config: usize, ttl: usize) -> Value {
    json!({
        CONFIG: vec![words(&[0xc4f9186b]); config],
        TTL: vec![words(&[0x658b7188]); ttl]
    })
}
fn untouched() -> Value {
    json!({
        "limits": [200, 200000, 50, 20, 172800, false, 172800, 172800],
        "searchBots": ["bing", "gif", "foursquare"],
        "autologin": null,
        "quickReaction": null,
        "webDocumentsDatacenter": null,
        "suggested": null,
        "network": null,
        "autoremove": null,
        "localizationOperations": 0,
        "appConfig": [0, null],
        "transcriptionCooldown": null,
        "premium": null
    })
}
fn stored(changes: Value) -> Value {
    let mut value = untouched();
    for (key, change) in changes.as_object().unwrap() {
        value[key] = change.clone();
    }
    value
}
fn observed(stored: Value, requests: Value) -> Value {
    json!({"stored": stored, "confirmed": [], "users": [], "requests": requests})
}

#[test]
fn server_config_writes_limits_bots_links_addresses_and_language() {
    let secret: Vec<u8> = (1..=16).collect();
    let config = Config {
        flags: (1 << 6) | (1 << 8),
        options: vec![
            dc_option(0, 4, "10.0.0.1", 443, None),
            dc_option(
                (1 << 1) | (1 << 2) | (1 << 3) | (1 << 4) | (1 << 10),
                4,
                "10.0.0.2",
                80,
                Some(&secret),
            ),
            dc_option(1 << 0, 5, "2001:db8::1", 5222, None),
        ],
        limits: [201, 200001, 51, 3600, 7200, 10800, 21],
        autoupdate: Some("https://update.example/"),
        gif: Some("gifbot"),
        venue: Some("venuebot"),
        img: Some("imgbot"),
        webfile: 3,
        language: Some(("fr", 7, 3)),
        reaction: Some([words(&[0x1b2286b8]), text("🔥")].concat()),
        autologin: Some("token"),
    };
    let mut expected = observed(
        stored(json!({
            "limits": [201, 200001, 51, 21, 3600, true, 7200, 10800],
            "searchBots": ["imgbot", "gifbot", "venuebot"],
            "autologin": "token",
            "quickReaction": ["builtin", "🔥"],
            "webDocumentsDatacenter": 3,
            "suggested": ["fr", false],
            "network": [true, "https://update.example/"],
            "autoremove": [86400]
        })),
        config_requests(2, 2),
    );
    expected["datacenters"] = json!([
        [
            ["10.0.0.1", 443, false, false, false, false, null],
            [
                "10.0.0.2",
                80,
                true,
                true,
                true,
                true,
                "0102030405060708090a0b0c0d0e0f10"
            ]
        ],
        [["2001:db8::1", 5222, false, false, false, false, null]]
    ]);
    expected["reducedBackupDiscovery"] = json!(true);
    check(
        json!({
            "action": "config",
            "seed": {"localization": [7, 3]},
            "datacenters": [4, 5],
            "held": {CONFIG: 1, TTL: 1},
            "replies": {CONFIG: [config.build()], TTL: [history_ttl(86400)]},
            "requests": {CONFIG: 2, TTL: 2}
        }),
        expected,
    );
}

fn minimal(language: Option<(&str, u32, u32)>, reaction: Option<Bytes>) -> Bytes {
    Config {
        limits: [200, 200000, 50, 172800, 172800, 172800, 20],
        webfile: 2,
        language,
        reaction,
        ..Config::default()
    }
    .build()
}
fn minimal_stored(changes: Value) -> Value {
    let mut base = stored(json!({
        "searchBots": [null, null, null],
        "webDocumentsDatacenter": 2,
        "network": [false, null],
        "autoremove": [null]
    }));
    for (key, change) in changes.as_object().unwrap() {
        base[key] = change.clone();
    }
    base
}
fn check_minimal(seed: Value, config: Bytes, ttl: Value, changes: Value) {
    check(
        json!({
            "action": "config",
            "seed": seed,
            "held": {CONFIG: 1, TTL: 1},
            "replies": {CONFIG: [config], TTL: [ttl]},
            "requests": {CONFIG: 2, TTL: 2}
        }),
        observed(minimal_stored(changes), config_requests(2, 2)),
    );
}

#[test]
fn a_config_without_a_language_drops_the_suggestion_and_refreshes_the_language_pack() {
    check_minimal(
        json!({"suggested": ["de", true], "autoremove": 100}),
        minimal(None, None),
        json!(history_ttl(0)),
        json!({"localizationOperations": 1}),
    );
}

#[test]
fn the_same_suggested_language_stays_seen_and_a_stale_base_pack_is_refreshed() {
    check_minimal(
        json!({"suggested": ["fr", true], "localization": [7, 3]}),
        minimal(
            Some(("fr", 7, 4)),
            Some([words(&[0x8935fc73]), long(9001)].concat()),
        ),
        json!(history_ttl(60)),
        json!({
            "suggested": ["fr", true],
            "quickReaction": ["custom", 9001],
            "autoremove": [60],
            "localizationOperations": 1
        }),
    );
}

#[test]
fn a_new_suggested_language_is_unseen_and_current_packs_are_left_alone() {
    check_minimal(
        json!({"suggested": ["de", true], "localization": [7, null]}),
        minimal(Some(("fr", 7, 99)), Some(words(&[0x79f5d419]))),
        json!(history_ttl(60)),
        json!({"suggested": ["fr", false], "autoremove": [60]}),
    );
}

#[test]
fn a_stale_primary_pack_is_refreshed() {
    check_minimal(
        json!({"localization": [6, null]}),
        minimal(Some(("fr", 7, 3)), None),
        json!(history_ttl(0)),
        json!({"suggested": ["fr", false], "localizationOperations": 1}),
    );
}

#[test]
fn a_frozen_account_clears_the_default_auto_delete_timer() {
    check_minimal(
        json!({"autoremove": 100, "localization": [7, 3]}),
        minimal(Some(("fr", 7, 3)), None),
        json!("FROZEN_METHOD_INVALID"),
        json!({"suggested": ["fr", false]}),
    );
}

#[test]
fn a_failed_config_request_is_retried() {
    check(
        json!({
            "action": "config",
            "seed": {"localization": [7, 3]},
            "held": {CONFIG: 1, TTL: 1},
            "replies": {
                CONFIG: ["CONFIG_FAIL", minimal(Some(("fr", 7, 3)), None)],
                TTL: ["TTL_FAIL", history_ttl(5)]
            },
            "requests": {CONFIG: 3, TTL: 3}
        }),
        observed(
            minimal_stored(json!({"suggested": ["fr", false], "autoremove": [5]})),
            config_requests(3, 3),
        ),
    );
}

fn number(value: f64) -> Bytes {
    [words(&[0x2be0dfa4]), value.to_le_bytes().to_vec()].concat()
}
fn string(value: &str) -> Bytes {
    [words(&[0xb71e767a]), text(value)].concat()
}
fn null() -> Bytes {
    words(&[0x3f6d7b68])
}
fn array(items: &[Bytes]) -> Bytes {
    [words(&[0xf7444763]), vector(items)].concat()
}
fn object(fields: &[(&str, Bytes)]) -> Bytes {
    let fields: Vec<Bytes> = fields
        .iter()
        .map(|(key, value)| [words(&[0xc0de1bd9]), text(key), value.clone()].concat())
        .collect();
    [words(&[0x99c1d49d]), vector(&fields)].concat()
}
fn app_config(hash: u32, value: Bytes) -> Bytes {
    [words(&[0xdd18782e, hash]), value].concat()
}
fn not_modified() -> Bytes {
    words(&[0x7cde641d])
}
fn app_requests(hashes: &[u32]) -> Value {
    let sent: Vec<Bytes> = hashes.iter().map(|x| words(&[0x61e3f854, *x])).collect();
    json!({ APP: sent })
}
fn full_app_config() -> Bytes {
    app_config(
        9,
        object(&[
            (
                "transcribe_audio_trial_cooldown_until",
                number(1700000000.0),
            ),
            ("name", string("x")),
            ("flag", [words(&[0xc7345e6a, 0x997275b5])].concat()),
            ("list", array(&[number(1.5), null()])),
            ("nested", object(&[("inner", string("y"))])),
        ]),
    )
}
fn full_app_json() -> Value {
    json!({
        "transcribe_audio_trial_cooldown_until": 1700000000,
        "name": "x",
        "flag": true,
        "list": [1.5, null],
        "nested": {"inner": "y"}
    })
}

#[test]
fn a_new_app_configuration_replaces_the_stored_one_and_is_confirmed() {
    let value = json!([9, full_app_json()]);
    let mut expected = observed(
        stored(json!({"appConfig": value, "transcriptionCooldown": [1700000000]})),
        app_requests(&[5]),
    );
    expected["confirmed"] = json!([value]);
    check(
        json!({
            "action": "appConfig",
            "seed": {"appConfig": [5, "old"]},
            "replies": {APP: [full_app_config()]},
            "requests": {APP: 1}
        }),
        expected,
    );
}

#[test]
fn an_unmodified_app_configuration_confirms_the_stored_one() {
    let value = json!([5, {"seeded": "old"}]);
    let mut expected = observed(stored(json!({"appConfig": value})), app_requests(&[5]));
    expected["confirmed"] = json!([value]);
    check(
        json!({
            "action": "appConfig",
            "seed": {"appConfig": [5, "old"]},
            "replies": {APP: [not_modified()]},
            "requests": {APP: 1},
            "changes": false
        }),
        expected,
    );
}

#[test]
fn an_unmodified_answer_without_a_listener_changes_nothing() {
    check(
        json!({
            "action": "appConfig",
            "confirm": false,
            "seed": {"appConfig": [5, "old"], "cooldown": 50},
            "replies": {APP: [not_modified()]},
            "requests": {APP: 1},
            "changes": false
        }),
        observed(
            stored(json!({"appConfig": [5, {"seeded": "old"}], "transcriptionCooldown": [50]})),
            app_requests(&[5]),
        ),
    );
}

fn check_app_once(
    sends_hash: bool,
    confirm: bool,
    reply: Value,
    hash: u32,
    outcome: Value,
    changes: Value,
    confirmed: Value,
) {
    let mut changes = changes;
    let seeded = json!({"appConfig": [5, {"seeded": "old"}], "transcriptionCooldown": [50]});
    for (key, value) in seeded.as_object().unwrap() {
        if changes.get(key).is_none() {
            changes[key] = value.clone();
        }
    }
    let mut expected = observed(stored(changes), app_requests(&[hash]));
    expected["outcome"] = outcome;
    expected["confirmed"] = confirmed;
    check(
        json!({
            "action": "appConfigOnce",
            "sendsHash": sends_hash,
            "confirm": confirm,
            "seed": {"appConfig": [5, "old"], "cooldown": 50},
            "replies": {APP: [reply]}
        }),
        expected,
    );
}

#[test]
fn a_refused_app_configuration_request_reports_the_refusal() {
    check_app_once(
        true,
        true,
        json!("BAD"),
        5,
        json!("refused"),
        json!({}),
        json!([]),
    );
}

#[test]
fn a_server_failure_reports_a_failed_refresh() {
    check_app_once(
        false,
        true,
        json!({"code": 500, "error": "INTERNAL"}),
        0,
        json!("failed"),
        json!({}),
        json!([]),
    );
}

#[test]
fn a_configuration_that_is_not_an_object_is_ignored() {
    check_app_once(
        false,
        true,
        json!(app_config(9, number(1.0))),
        0,
        json!(["answered", null]),
        json!({}),
        json!([]),
    );
}

#[test]
fn an_empty_configuration_clears_the_transcription_cooldown() {
    check_app_once(
        true,
        false,
        json!(app_config(9, object(&[]))),
        5,
        json!(["answered", null]),
        json!({"appConfig": [9, {}], "transcriptionCooldown": [null]}),
        json!([]),
    );
}

fn document(id: i64, name: &str) -> Bytes {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 1),
        raw(&[7, 8]),
        words(&[100]),
        text("video/mp4"),
        long(2048),
        words(&[2]),
        vector(&[[words(&[0x15590068]), text(name)].concat()]),
    ]
    .concat()
}
fn promo() -> Bytes {
    let bold = words(&[0xbd610bc9, 0, 5]);
    let full = [
        words(&[0x5f2d1df2, 0b1111]),
        text("tx-1"),
        words(&[12]),
        text("USD"),
        long(3999),
        text("https://t.me/bot?start=1"),
        text("store.year"),
    ]
    .concat();
    let plain = [
        words(&[0x5f2d1df2, 0, 1]),
        text("EUR"),
        long(499),
        text("https://t.me/bot?start=2"),
    ]
    .concat();
    let user = [
        words(&[0xb1b8cc83, 3, 0]),
        long(42),
        long(43),
        text("Promo"),
    ]
    .concat();
    [
        words(&[0x5334759c]),
        text("Hello promo"),
        vector(&[bold]),
        vector(&[text("stories"), text("skipped"), text("wallpapers")]),
        vector(&[
            document(501, "one.mp4"),
            [words(&[0x36f8c871]), long(502)].concat(),
            document(503, "three.mp4"),
        ]),
        vector(&[full, plain]),
        vector(&[user]),
    ]
    .concat()
}
fn promo_stored() -> Value {
    json!({
        "status": "Hello promo",
        "entities": [[0, 5, "Bold"]],
        "videos": [["stories", 501, "one.mp4"], ["wallpapers", 503, "three.mp4"]],
        "options": [
            [true, 12, "USD", 3999, "https://t.me/bot?start=1", "tx-1", true, "store.year"],
            [false, 1, "EUR", 499, "https://t.me/bot?start=2", null, false, null]
        ]
    })
}
fn promo_requests() -> Value {
    json!({ PROMO: [words(&[0xb81b93d4])] })
}
fn check_promo(action: &str, reply: Value, mut extra: Value, premium: Value, user: Value) {
    let mut expected = observed(stored(json!({ "premium": premium })), promo_requests());
    expected["users"] = json!([user]);
    for (key, value) in extra.as_object_mut().unwrap() {
        expected[key] = value.take();
    }
    check(
        json!({
            "action": action,
            "users": [42],
            "replies": {PROMO: [reply]},
            "requests": {PROMO: 1}
        }),
        expected,
    );
}

#[test]
fn the_premium_promo_loop_stores_videos_options_and_users() {
    check_promo(
        "premium",
        json!(promo()),
        json!({}),
        promo_stored(),
        json!("Promo"),
    );
}

#[test]
fn one_premium_promo_refresh_reports_the_answer() {
    check_promo(
        "premiumOnce",
        json!(promo()),
        json!({"outcomes": [["answered", null]]}),
        promo_stored(),
        json!("Promo"),
    );
}

#[test]
fn a_refused_premium_promo_stores_nothing() {
    check_promo(
        "premiumOnce",
        json!("PROMO_FAIL"),
        json!({"outcomes": ["refused"]}),
        Value::Null,
        Value::Null,
    );
}

#[test]
fn the_public_premium_promo_refresh_emits_only_after_an_answer() {
    check_promo(
        "premiumPublic",
        json!(promo()),
        json!({"events": ["next", "completed"]}),
        promo_stored(),
        json!("Promo"),
    );
    check_promo(
        "premiumPublic",
        json!("PROMO_FAIL"),
        json!({"events": ["completed"]}),
        Value::Null,
        Value::Null,
    );
}

#[test]
fn a_later_premium_promo_replaces_the_stored_one() {
    let shorter = [
        words(&[0x5334759c]),
        text("Short"),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let mut expected = observed(
        stored(json!({
            "premium": {"status": "Short", "entities": [], "videos": [], "options": []}
        })),
        json!({ PROMO: [words(&[0xb81b93d4]), words(&[0xb81b93d4])] }),
    );
    expected["users"] = json!(["Promo"]);
    expected["outcomes"] = json!([["answered", null], ["answered", null]]);
    check(
        json!({
            "action": "premiumOnce",
            "times": 2,
            "users": [42],
            "replies": {PROMO: [promo(), shorter]}
        }),
        expected,
    );
}
