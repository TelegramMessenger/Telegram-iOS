use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;

const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;
const MAX: i32 = i32::MAX;
const SECRET: &str = "000102030405060708090a0b0c0d0e0f";
const PADDED_SECRET: &str = "dd000102030405060708090a0b0c0d0e0f";
const MARKED_SECRET: &str = "cAABAgMEBQYHCAkKCwwNDg8";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn hex(value: &[u8]) -> String {
    value.iter().map(|x| format!("{x:02x}")).collect()
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn reply(bytes: Bytes) -> String {
    format!("={}", hex(&bytes))
}

fn observe(actions: Vec<Value>, replies: Value) -> Value {
    super::require_linked_backend();
    let methods = [
        "account.getContentSettings",
        "account.setContentSettings",
        "help.getAppConfig",
        "help.getPeerColors",
        "help.getPeerProfileColors",
        "phone.getCallConfig",
    ];
    let inputs = [json!({"actions": actions, "replies": replies, "methods": methods})];
    batch("linked-login_settings", &inputs).pop().unwrap()
}

fn requests(output: &Value, method: &str) -> Vec<Bytes> {
    serde_json::from_value(output["requests"][method].clone()).unwrap()
}

fn preset(flags: u32, photo: u32, video: i64, file: i64, bitrate: u32) -> Bytes {
    [
        words(&[0xbaa57628, flags, photo]),
        long(video),
        long(file),
        words(&[bitrate, 0, 0]),
    ]
    .concat()
}

#[test]
fn autodownload_settings_start_from_defaults_and_follow_the_server_presets() {
    let presets = [
        words(&[0x63cacf26]),
        preset(1, 100, 200, 300, 4),
        preset(2 | 4, 101, 201, 301, 5),
        preset(8, 102, 5_000_000_000, 6_000_000_000, 6),
    ]
    .concat();
    let output = observe(
        vec![
            json!(["autodownload", null]),
            json!(["autodownload", hex(&presets)]),
            json!([
                "autodownloadApi",
                [
                    true,
                    100,
                    5_000_000_000_i64,
                    6_000_000_000_i64,
                    true,
                    true,
                    7
                ]
            ]),
            json!(["autodownloadApi", [false, 1, 2, 3, false, false, 0]]),
        ],
        json!({}),
    );
    let defaults = json!([
        [false, 1048576, 0, 0, false, true, 0],
        [false, 1048576, 2621440, 1048576, false, false, 0],
        [false, 1048576, 10485760, 3145728, false, false, 0]
    ]);
    let server = json!([
        [true, 100, 200, 300, false, false, 4],
        [false, 101, 201, 301, true, false, 5],
        [
            false,
            102,
            5_000_000_000_i64,
            6_000_000_000_i64,
            false,
            true,
            6
        ]
    ]);
    assert_eq!(
        output["trace"],
        json!([
            [defaults, defaults],
            [defaults, server],
            hex(&preset(11, 100, 5_000_000_000, 6_000_000_000, 7)),
            hex(&preset(0, 1, 2, 3, 0)),
        ])
    );
}

#[test]
fn cache_settings_are_updated_from_the_stored_value_or_the_default() {
    let output = observe(
        vec![
            json!(["cacheStorage", 5]),
            json!(["cacheStorage", 8]),
            json!(["accountCache", 1, 10]),
            json!(["accountCache", 2, 20]),
        ],
        json!({}),
    );
    let settings = |limit: i32| {
        json!([
            MAX,
            limit,
            [
                ["channels", 604800],
                ["groups", 2678400],
                ["privateChats", MAX],
                ["stories", 172800]
            ]
        ])
    };
    assert_eq!(
        output["trace"],
        json!([
            [settings(MAX), settings(5)],
            [settings(5), settings(8)],
            [[1, 10]],
            [[1, 10], [2, 20]],
        ])
    );
}

#[test]
fn content_settings_come_from_the_app_configuration_and_the_server() {
    let strings = |key: &str, value: &str| {
        [
            words(&[0xc0de1bd9]),
            text(key),
            words(&[0xf7444763]),
            vector(&[[words(&[0xb71e767a]), text(value)].concat()]),
        ]
        .concat()
    };
    let config = [
        words(&[0xdd18782e, 5, 0x99c1d49d]),
        vector(&[
            strings("ignore_restriction_reasons", "porn"),
            strings("restriction_add_platforms", "ios"),
        ]),
    ]
    .concat();
    let settings = |flags: u32| reply(words(&[0x57e28221, flags]));
    let output = observe(
        vec![
            json!(["watchContent"]),
            json!(["content"]),
            json!(["contentSet", true]),
            json!(["content"]),
            json!(["contentSet", false]),
            json!(["content"]),
            json!(["contentGet"]),
            json!(["contentGet"]),
            json!(["contentGet"]),
            json!(["contentGet"]),
        ],
        json!({
            "account.setContentSettings": [reply(words(&[TRUE])), "OTHER"],
            "help.getAppConfig": [reply(config), reply(words(&[0x7cde641d]))],
            "account.getContentSettings": [settings(3), settings(1), settings(2), "OTHER"],
        }),
    );
    let empty = json!([[], []]);
    let restricted = json!([["porn"], ["ios"]]);
    assert_eq!(
        output["trace"],
        json!([
            true,
            [empty, [empty]],
            true,
            [restricted, [empty, restricted]],
            true,
            [restricted, [empty, restricted]],
            [true, true, false],
            [true, false, false],
            [false, true, false],
            [false, false, true],
        ])
    );
    assert_eq!(
        requests(&output, "account.setContentSettings"),
        vec![words(&[0xb574b16b, 1]), words(&[0xb574b16b, 0])]
    );
    assert_eq!(
        requests(&output, "help.getAppConfig"),
        vec![words(&[0x61e3f854, 0]), words(&[0x61e3f854, 5])]
    );
    assert_eq!(
        requests(&output, "account.getContentSettings")[0],
        words(&[0x8b9b4dae])
    );
}

#[test]
fn server_notification_settings_are_translated_field_by_field() {
    let notify = |flags: u32, fields: Vec<Bytes>| {
        hex(&[words(&[0x99622c0c, flags]), fields.concat()].concat())
    };
    let output = observe(
        vec![
            json!(["notify", notify(0, vec![])]),
            json!([
                "notify",
                notify(
                    1 | 4 | 8 | 32 | 64 | 128 | 1024,
                    vec![
                        words(&[FALSE]),
                        words(&[0]),
                        [words(&[0xff6c8049]), long(9)].concat(),
                        [words(&[0xff6c8049]), long(7)].concat(),
                        words(&[TRUE]),
                        words(&[TRUE]),
                        words(&[0x6f0c34df]),
                    ]
                )
            ]),
            json!([
                "notify",
                notify(
                    1 | 4 | 64 | 128,
                    vec![
                        words(&[TRUE]),
                        words(&[100]),
                        words(&[FALSE]),
                        words(&[FALSE]),
                    ]
                )
            ]),
        ],
        json!({}),
    );
    let sound = if super::reference_platform() == "ios" {
        "cloud(fileId: 9)"
    } else {
        "cloud(fileId: 7)"
    };
    assert_eq!(
        output["trace"],
        json!([
            [false, true, "default", 0, 0, "default"],
            [true, false, sound, 2, 1, sound],
            [false, true, "default", 1, 2, "default"],
        ])
    );
}

#[test]
fn logging_settings_are_stored_and_applied_to_the_shared_logger() {
    let output = observe(
        vec![
            json!(["logging", true, null, false]),
            json!(["logging", null, true, null]),
        ],
        json!({}),
    );
    assert_eq!(
        output["trace"],
        json!([
            [[true, false, false], [true, false, false]],
            [[true, true, false], [true, true, false]],
        ])
    );
}

#[test]
fn network_settings_reach_the_connection_only_when_routing_changes() {
    let change = |via: &str, reduced: bool, host: Value, prefix: Value| {
        json!(["network", via, reduced, host, prefix])
    };
    let output = observe(
        vec![
            change("postbox", false, json!(null), json!("x")),
            change("postbox", true, json!(null), json!(null)),
            change("transaction", false, json!("host"), json!(null)),
            change("postbox", false, json!("other"), json!(null)),
        ],
        json!({}),
    );
    assert_eq!(
        output["trace"],
        json!([
            [[false, null, "x"], null],
            [[true, null, null], true],
            [[false, "host", null], true],
            [[false, "other", null], false],
        ])
    );
}

#[test]
fn a_custom_quick_reaction_needs_premium() {
    let output = observe(
        vec![
            json!(["reaction", "custom", 5]),
            json!(["reaction", "stars", null]),
            json!(["reaction", "builtin", "x"]),
        ],
        json!({}),
    );
    let custom = json!(["custom", 5]);
    let stars = json!(["stars"]);
    let plain = json!(["builtin", "x"]);
    assert_eq!(
        output["trace"],
        json!([
            [true, custom, custom, ["builtin", "👍"]],
            [true, stars, stars, stars],
            [true, plain, plain, plain],
        ])
    );
}

#[test]
fn proxy_servers_are_stored_and_converted_for_the_transport() {
    let socks = json!(["h.example", 1080, "socks5", "u", null]);
    let output = observe(
        vec![
            json!(["proxyUpdate", socks]),
            json!(["proxyUpdate", socks]),
            json!(["proxyServer", ["1.2.3.4", 70000, "socks5", "u", "p"]]),
            json!(["proxyServer", ["h", -1, "mtp", SECRET]]),
            json!(["proxyServer", ["Proxy.Example.COM", 80, "web", SECRET, ""]]),
            json!([
                "proxyServer",
                ["Proxy.Example.COM", 80, "web", SECRET, "base/path"]
            ]),
            json!(["proxyServer", ["localhost", 80, "web", SECRET, ""]]),
        ],
        json!({}),
    );
    let stored = json!([true, [socks], socks, false]);
    let web = |ip: &str| json!([ip, 443, null, null, SECRET, true]);
    assert_eq!(
        output["trace"],
        json!([
            [true, stored],
            [false, stored],
            [false, ["1.2.3.4", 65535, "u", "p", null, false], null, null, null],
            [false, ["h", 0, null, null, SECRET, false], null, null, null],
            [
                true,
                web("proxy.example.com"),
                ["proxy.example.com", "", SECRET],
                "Proxy.Example.COM",
                format!("https://t.me/webproxy?server=proxy.example.com&secret={SECRET}")
            ],
            [
                true,
                web("proxy.example.com"),
                ["proxy.example.com", "base/path", SECRET],
                "Proxy.Example.COM/base/path",
                format!("https://t.me/webproxy?server=proxy.example.com%2Fbase%2Fpath&secret={MARKED_SECRET}")
            ],
            [true, web("localhost"), null, "localhost", null],
        ])
    );
}

#[test]
fn web_proxy_addresses_secrets_and_links_are_canonicalized() {
    let link =
        |base: &str, server: &str, secret: &str| format!("{base}?server={server}&secret={secret}");
    let texts = [
        "  Example.COM/a_1/b-2/ ".to_string(),
        "example.com".to_string(),
        PADDED_SECRET.to_string(),
        MARKED_SECRET.to_string(),
        link("https://t.me/webproxy", "example.com", SECRET),
        format!("tg://webproxy?host=example.com%2Fbase&secret={MARKED_SECRET}"),
        link("tg://webproxy", "example.com%2Fbase", SECRET),
        link("https://t.me:443/webproxy", "example.com", SECRET),
        link("tg://webproxy/", "example.com", SECRET),
        format!("{}#x", link("https://t.me/webproxy", "example.com", SECRET)),
        link("https://u@t.me/webproxy", "example.com", SECRET),
        link("http://t.me/webproxy", "example.com", SECRET),
    ];
    let mut actions: Vec<Value> = texts.iter().map(|x| json!(["proxyText", x])).collect();
    actions.push(json!(["secretString", "00ff10"]));
    actions.push(json!(["proxyMake", "example.com/base", SECRET]));
    actions.push(json!(["proxyMake", "nodot", SECRET]));
    actions.push(json!(["proxyMake", "example.com", "zz"]));
    actions.push(json!([
        "proxyQuery",
        [
            ["server", "example.com"],
            ["secret", SECRET],
            ["x", null],
            ["", null]
        ]
    ]));
    actions.push(json!([
        "proxyQuery",
        [["server", "a.com"], ["host", "b.com"], ["secret", SECRET]]
    ]));
    actions.push(json!(["proxyQuery", [["secret", SECRET]]]));
    actions.push(json!([
        "proxyQuery",
        [["server", null], ["secret", SECRET]]
    ]));
    actions.push(json!([
        "proxyQuery",
        [["server", "a.com"], ["secret", SECRET], ["secret", SECRET]]
    ]));
    let output = observe(actions, json!({}));
    let server = |path: &str| json!(["example.com", 443, "web", SECRET, path]);
    let opened = |path: &str| json!([null, null, null, server(path)]);
    let rejected = json!([null, null, null, null]);
    assert_eq!(
        output["trace"],
        json!([
            [null, ["example.com", "a_1/b-2"], null, null],
            ["example.com", ["example.com", ""], null, null],
            [null, null, PADDED_SECRET, null],
            [null, null, SECRET, null],
            opened(""),
            opened("base"),
            rejected,
            opened(""),
            opened(""),
            rejected,
            rejected,
            rejected,
            "00ff10",
            server("base"),
            null,
            null,
            ["example.com", "", SECRET],
            null,
            null,
            null,
            null,
        ])
    );
}

#[test]
fn privacy_rules_and_peers_compare_by_content() {
    let user = |id: i64, count: Value| json!(["user", id, count]);
    let one = json!([user(1, json!(null))]);
    let two = json!([user(2, json!(null))]);
    let none = json!([]);
    let everyone = |peers: &Value| json!(["everyone", peers]);
    let contacts = |premium: bool| json!(["contacts", one, two, premium, true]);
    let nobody = |close: bool| json!(["nobody", one, close, true, false]);
    let pairs = [
        (everyone(&none), everyone(&none), true),
        (everyone(&one), everyone(&one), true),
        (everyone(&one), everyone(&two), false),
        (everyone(&one), everyone(&json!([user(1, json!(3))])), false),
        (everyone(&one), contacts(false), false),
        (contacts(false), contacts(false), true),
        (contacts(false), contacts(true), false),
        (contacts(false), everyone(&one), false),
        (nobody(false), nobody(false), true),
        (nobody(false), nobody(true), false),
        (nobody(false), contacts(false), false),
        (
            everyone(&json!([["group", 3, null]])),
            everyone(&json!([["userWithGroupId", 3, null]])),
            false,
        ),
    ];
    let mut actions: Vec<Value> = pairs
        .iter()
        .map(|(a, b, _)| json!(["privacy", a, b]))
        .collect();
    let mixed = json!([user(1, json!(null)), ["group", 3, null], ["engine", 4, 7]]);
    actions.push(json!(["privacyPeers", mixed, mixed]));
    let names = [
        "presence",
        "groupInvitations",
        "voiceCalls",
        "voiceCallsP2P",
        "profilePhoto",
        "forwards",
        "phoneNumber",
        "phoneDiscoveryEnabled",
        "voiceMessages",
        "bio",
        "birthday",
        "giftsAutoSave",
        "noPaidMessages",
        "savedMusic",
        "globalSettings",
        "accountRemovalTimeout",
        "messageAutoremoveTimeout",
        "nothing",
    ];
    actions.push(json!(["accountPrivacy", names]));
    let gifts = |flags: u32| json!(["gifts", hex(&words(&[0x71f276c4, flags]))]);
    actions.push(json!(["gifts", null]));
    actions.extend([gifts(0), gifts(5), gifts(16), gifts(31)]);
    let output = observe(actions, json!({}));
    let mut expected: Vec<Value> = pairs.iter().map(|(_, _, x)| json!(x)).collect();
    expected.push(json!([[1, 5, 7], true]));
    let mut fields = vec![false; 17];
    fields.push(true);
    expected.push(json!(fields));
    expected.extend([json!(0), json!(0), json!(5), json!(16), json!(31)]);
    assert_eq!(output["trace"], json!(expected));
}

#[test]
fn unarchiving_moves_the_chat_to_the_main_list_hides_its_report_bar_and_resets_its_mute() {
    let output = observe(
        vec![json!([
            "unarchive",
            [
                ["user", 11, 142],
                ["group", 12, 142],
                ["channel", 13, 142],
                ["none", 14, 142]
            ]
        ])],
        json!({}),
    );
    assert_eq!(
        output["trace"],
        json!([[
            [0, 4, "default"],
            [0, 12, "default"],
            [0, 12, "default"],
            [0, null, "default"]
        ]])
    );
}

#[test]
fn color_options_are_read_from_the_cache_that_the_server_answer_fills() {
    let ints = |values: &[u32]| [words(&[0x1cb5c415, values.len() as u32]), words(values)].concat();
    let plain = |colors: &[u32]| [words(&[0x26219a58]), ints(colors)].concat();
    let profile = |palette: &[u32], background: &[u32], stories: &[u32]| {
        [
            words(&[0x767d61eb]),
            ints(palette),
            ints(background),
            ints(stories),
        ]
        .concat()
    };
    let option =
        |flags: u32, id: u32, rest: Bytes| [words(&[0xadec6ebe, flags, id]), rest].concat();
    let answer = |hash: u32, options: &[Bytes]| {
        reply([words(&[0x00f8ed08, hash]), vector(options)].concat())
    };
    let replies = answer(
        7,
        &[
            option(
                2 | 4 | 8 | 16,
                9,
                [plain(&[1, 2]), plain(&[3]), words(&[4, 5])].concat(),
            ),
            option(1, 6, Bytes::new()),
            option(0, 7, Bytes::new()),
        ],
    );
    let profiles = answer(
        8,
        &[
            option(2, 1, profile(&[10], &[11], &[12])),
            option(
                2 | 4,
                2,
                [profile(&[13], &[14], &[]), profile(&[15], &[], &[])].concat(),
            ),
        ],
    );
    let output = observe(
        vec![json!(["colors", "replies"]), json!(["colors", "profile"])],
        json!({"help.getPeerColors": [replies], "help.getPeerProfileColors": [profiles]}),
    );
    let same = |colors: Value| json!([colors, colors, null]);
    assert_eq!(
        output["trace"],
        json!([
            [
                [0, []],
                [
                    7,
                    [
                        [9, same(json!([1, 2])), same(json!([3])), false, 4, 5],
                        [6, same(json!([0xc7508b])), null, true, null, null]
                    ]
                ]
            ],
            [
                [0, []],
                [
                    8,
                    [
                        [1, [[10], [11], [12]], null, false, null, null],
                        [2, [[13], [14], null], null, false, null, null]
                    ]
                ]
            ],
        ])
    );
    let request = words(&[0xda80f42f, 0]);
    assert_eq!(requests(&output, "help.getPeerColors"), vec![request]);
}

#[test]
fn call_configuration_is_stored_verbatim_and_read_back() {
    let config = "{\"udp\":true}";
    let output = observe(
        vec![json!(["voip"])],
        json!({"phone.getCallConfig": [reply([words(&[0x7d748d04]), text(config)].concat())]}),
    );
    assert_eq!(output["trace"], json!([[null, config]]));
    assert_eq!(
        requests(&output, "phone.getCallConfig"),
        vec![words(&[0x55451fa9])]
    );
}
