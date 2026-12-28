use serde_json::{json, Value};

const VECTOR: u32 = 0x1cb5c415;
const PUBLIC: &str = "channels.getAdminedPublicChannels";
const CHECK: &str = "channels.checkUsername";

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn text(s: &str) -> Vec<u8> {
    let mut data = vec![u8::try_from(s.len()).unwrap()];
    data.extend(s.as_bytes());
    while data.len() % 4 != 0 {
        data.push(0);
    }
    data
}

fn boolean(value: bool) -> Vec<u8> {
    words(&[if value { 0x997275b5 } else { 0xbc799737 }])
}

fn channel(id: u32) -> Value {
    json!({"kind":"channel","id":id,"hash":id+2000,"title":format!("Fixture {id}"),"names":[]})
}

fn request(code: u32, id: u32) -> Vec<u8> {
    words(&[code, 0xf35aec28, id, 0, id + 2000, 0])
}

type Case = (Value, Value);

fn case(
    method: &str,
    peers: Value,
    replies: Value,
    actions: Value,
    trace: Value,
    wire: Value,
) -> Case {
    (
        json!({"peers":peers,"replies":{(method):replies},"actions":actions}),
        json!({"trace":trace,"wire":{(method):wire}}),
    )
}

fn check(cases: Vec<Case>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    assert_eq!(
        crate::common::batch("linked-address_names", &inputs),
        expected
    );
}

#[test]
fn format_prioritizes_leading_symbols_and_short_names_before_trailing_underscores() {
    let samples = [
        ("", false, Some("tooShort")),
        ("", true, None),
        ("abc", true, Some("tooShort")),
        ("Ab_9", false, None),
        ("_abc", false, Some("startsWithUnderscore")),
        ("_", false, Some("startsWithUnderscore")),
        ("abc_", false, Some("endsWithUnderscore")),
        ("ab_", false, Some("tooShort")),
        ("9x_y", false, Some("startsWithDigit")),
        ("0", false, Some("startsWithDigit")),
        ("ab-é", false, Some("invalidCharacters")),
        ("abé1", false, Some("invalidCharacters")),
        ("a🙂b1", false, Some("invalidCharacters")),
        ("a b1", false, Some("invalidCharacters")),
        ("A__Z", false, None),
        ("name42", false, None),
    ];
    let actions = samples.map(|(s, allow, _)| json!(["format", s, allow]));
    check(vec![(
        json!({"peers":[],"actions":actions,"replies":{}}),
        json!({"trace":samples.map(|s|s.2),"wire":{}}),
    )]);
}

#[test]
fn availability_distinguishes_taken_invalid_and_purchasable_names_across_domains() {
    let mut cases = vec![];
    let names = ["Free", "False", "Store", "Used", "Bad"];
    for (domain, method, prefix) in [
        (
            json!(["account"]),
            "account.checkUsername",
            words(&[0x2714d86c]),
        ),
        (json!(["channel", 51]), CHECK, request(0x10e6bd2c, 51)),
        (
            json!(["group", 52]),
            CHECK,
            words(&[0x10e6bd2c, 0xee8c1e86]),
        ),
        (
            json!(["bot", 53]),
            "bots.checkUsername",
            words(&[0xe3ac4c61, 0]),
        ),
    ] {
        let actions = names.map(|s| json!(["check", domain, s]));
        let wire = names.map(|s| [prefix.clone(), text(s)].concat());
        cases.push(case(
            method,
            json!([channel(51)]),
            json!([
                boolean(true),
                boolean(false),
                "USERNAME_PURCHASE_AVAILABLE",
                "USERNAME_OCCUPIED",
                "USERNAME_INVALID"
            ]),
            json!(actions),
            json!([
                "available",
                "taken",
                "purchaseAvailable",
                "taken",
                "invalid"
            ]),
            json!(wire),
        ));
    }
    cases.push(case(
        CHECK,
        json!([]),
        json!([]),
        json!([["check", ["channel", 999], "Free"]]),
        json!(["invalid"]),
        json!([]),
    ));
    check(cases);
}

fn theme() -> Value {
    json!(["theme", 91, 92, "fixture", "Fixture", true, false])
}

#[test]
fn theme_checks_only_reject_known_slug_errors() {
    let response = [
        words(&[0xa00e67d6, 0, 91, 0, 92, 0]),
        text("sample-theme"),
        text("Fixture"),
    ]
    .concat();
    let names = ["fresh", "used", "invalid", "undetermined"];
    let actions = names.map(|name| json!(["check", theme(), name]));
    let wire = names.map(|s| [words(&[0x652e4400, 0]), text(s), text("")].concat());
    check(vec![case(
        "account.createTheme",
        json!([]),
        json!([
            response,
            "THEME_SLUG_OCCUPIED",
            "THEME_SLUG_INVALID",
            "UNRELATED"
        ]),
        json!(actions),
        json!(["available", "taken", "invalid", "available"]),
        json!(wire),
    )]);
}

#[test]
fn account_update_uses_server_name_preserves_it_on_failure_and_clears_on_removal() {
    let user = |flags| {
        [
            words(&[0xb1b8cc83, flags, 0, 1000, 0, 2000, 0]),
            text("Fixture"),
        ]
        .concat()
    };
    let named = [user(0x40b), text("server_name")].concat();
    let read = json!(["profile", "user", 1000]);
    let wire = ["requested", "bad", ""].map(|s| [words(&[0x3e0bdd7c]), text(s)].concat());
    check(vec![case(
        "account.updateUsername",
        json!([]),
        json!([named, "USERNAME_INVALID", user(0x403)]),
        json!([
            ["update", ["account"], "requested"],
            read,
            ["update", ["account"], "bad"],
            read,
            ["update", ["account"], null],
            read,
            ["update", ["bot", 12], "blocked"]
        ]),
        json!([
            [true, null],
            ["server_name", null, null],
            [false, "generic"],
            ["server_name", null, null],
            [true, null],
            [null, null, null],
            [false, "generic"]
        ]),
        json!(wire),
    )]);
}

#[test]
fn channel_restrictions_only_expand_after_publication_and_survive_removal() {
    let mut peer = channel(61);
    let send = 1 << 25;
    let public = send | (1 << 17) | (1 << 10);
    peer["rights"] = json!([send, 1800]);
    peer["username"] = json!("old");
    let read = json!(["profile", "channel", 61]);
    let target = json!(["channel", 61]);
    let wire = [
        (61, "false"),
        (61, "invalid"),
        (61, "public_name"),
        (61, ""),
        (62, "unrestricted"),
    ]
    .map(|(id, s)| [request(0x3514b3de, id), text(s)].concat());
    check(vec![case(
        "channels.updateUsername",
        json!([peer, channel(62)]),
        json!([
            boolean(false),
            "USERNAME_INVALID",
            boolean(true),
            boolean(true),
            boolean(true)
        ]),
        json!([
            ["update", target, "false"],
            read,
            ["update", target, "invalid"],
            read,
            ["update", target, "public_name"],
            read,
            ["update", target, null],
            read,
            ["update", ["channel", 62], "unrestricted"],
            ["profile", "channel", 62],
            ["update", ["channel", 999], "missing"]
        ]),
        json!([
            [true, null],
            ["old", send, 1800],
            [false, "generic"],
            ["old", send, 1800],
            [true, null],
            ["public_name", public, i32::MAX],
            [true, null],
            [null, public, i32::MAX],
            [true, null],
            ["unrestricted", null, null],
            [false, "generic"]
        ]),
        json!(wire),
    )]);
}

fn targets(initial: Value, codes: [u32; 3]) -> [(Value, Value, Value, &'static str, Vec<u8>); 3] {
    let mut peer = channel(71);
    peer["names"] = initial.clone();
    [
        (
            json!(["account"]),
            json!({"kind":"user","id":1000,"names":initial}),
            json!(["names", "user", 1000]),
            "account",
            words(&[codes[0]]),
        ),
        (
            json!(["channel", 71]),
            peer,
            json!(["names", "channel", 71]),
            "channels",
            request(codes[1], 71),
        ),
        (
            json!(["bot", 72]),
            json!({"kind":"user","id":72,"names":initial}),
            json!(["names", "user", 72]),
            "bots",
            words(&[codes[2], 0xf21158c6, 72, 0, 1072, 0]),
        ),
    ]
}

#[test]
fn toggles_move_only_changed_names_and_map_limit_errors() {
    let initial = json!([["alpha", 3], ["beta", 2], ["dormant", 1], ["spare", 0]]);
    let active = json!([["alpha", 3], ["beta", 2], ["spare", 2], ["dormant", 1]]);
    let inactive = json!([["beta", 2], ["spare", 2], ["alpha", 1], ["dormant", 1]]);
    let mut cases = vec![];
    for (domain, peer, read, scope, prefix) in
        targets(initial, [0x58d6b376, 0x50f24105, 0x053ca973])
    {
        let mut actions = vec![];
        let mut wire = vec![];
        for (name, on) in [
            ("spare", true),
            ("beta", true),
            ("alpha", false),
            ("dormant", false),
            ("absent", true),
            ("beta", false),
            ("alpha", true),
            ("alpha", true),
        ] {
            actions.extend([json!(["toggle", domain, name, on]), read.clone()]);
            wire.push([prefix.clone(), text(name), boolean(on)].concat());
        }
        let ok = json!([true, null]);
        let yes = boolean(true);
        cases.push(case(
            &format!("{scope}.toggleUsername"),
            json!([peer]),
            json!([
                yes,
                yes,
                yes,
                yes,
                yes,
                boolean(false),
                "USERNAMES_ACTIVE_TOO_MUCH",
                "UNRELATED"
            ]),
            json!(actions),
            json!([
                ok,
                active,
                ok,
                active,
                ok,
                inactive,
                ok,
                inactive,
                ok,
                inactive,
                ok,
                inactive,
                [false, "activeLimitReached"],
                inactive,
                [false, "generic"],
                inactive
            ]),
            json!(wire),
        ));
    }
    check(cases);
}

#[test]
fn reorder_sends_only_active_names_and_bot_storage_keeps_original_order() {
    let initial = json!([["alpha", 3], ["beta", 2], ["dormant", 0]]);
    let order = json!([["beta", 2], ["dormant", 0], ["alpha", 3]]);
    let mut cases = vec![];
    for (domain, peer, read, scope, prefix) in
        targets(initial.clone(), [0xef500eab, 0xb45ced1d, 0x9709b1c2])
    {
        let wire = [prefix, words(&[VECTOR, 2]), text("beta"), text("alpha")].concat();
        let final_names = if scope == "bots" { &initial } else { &order };
        let action = json!(["order", domain, order]);
        cases.push(case(
            &format!("{scope}.reorderUsernames"),
            json!([peer]),
            json!([boolean(false), "REORDER_FAILED", boolean(true)]),
            json!([action, read, action, read, action, read]),
            json!([
                [true, null],
                initial,
                [false, "generic"],
                initial,
                [true, null],
                final_names
            ]),
            json!([wire, wire, wire]),
        ));
    }
    check(cases);
}

#[test]
fn missing_peers_and_themes_reject_toggle_and_reorder_locally() {
    let mut cases = vec![];
    for domain in [json!(["channel", 999]), json!(["bot", 999]), theme()] {
        let methods = json!({"channels.toggleUsername":[],"bots.toggleUsername":[],"channels.reorderUsernames":[],"bots.reorderUsernames":[]});
        cases.push((json!({"peers":[],"actions":[["toggle",domain,"unknown",true],["order",domain,[["alpha",3]]]],"replies":methods}),json!({"trace":[[false,"generic"],[false,"generic"]],"wire":methods})));
    }
    check(cases);
}

#[test]
fn deactivate_preserves_editability_order_and_legacy_username() {
    let mut peer = channel(91);
    let initial = json!([["alpha", 3], ["beta", 2], ["gamma", 0]]);
    peer["names"] = initial.clone();
    peer["username"] = json!("legacy");
    let action = json!(["deactivate", 91]);
    let read = json!(["names", "channel", 91]);
    check(vec![case(
        "channels.deactivateAllUsernames",
        json!([peer]),
        json!([boolean(false), "DEACTIVATION_FAILED", boolean(true)]),
        json!([
            action,
            read,
            action,
            read,
            action,
            read,
            ["profile", "channel", 91]
        ]),
        json!([
            [true, null],
            initial,
            [false, "generic"],
            initial,
            [true, null],
            [["alpha", 1], ["beta", 0], ["gamma", 0]],
            ["legacy", null, null]
        ]),
        json!(vec![request(0x0a245dd3, 91); 3]),
    )]);
}

#[test]
fn assignment_distinguishes_missing_local_peer_from_public_channel_limit() {
    let empty = [words(&[0x10e6bd2c, 0xee8c1e86]), text("username")].concat();
    let known = [request(0x10e6bd2c, 121), text("username")].concat();
    check(vec![case(
        CHECK,
        json!([channel(121)]),
        json!([boolean(false), "CHANNELS_ADMIN_PUBLIC_TOO_MUCH"]),
        json!([["assign", null], ["assign", 121], ["assign", 999]]),
        json!(["available", "addressNameLimitReached", "unknown"]),
        json!([empty, known]),
    )]);
}

fn chat(id: u32, count: u32) -> Vec<u8> {
    [
        words(&[0x7ad15240, 0x22020, 0, id, 0, id + 2000, 0]),
        text(&format!("Channel {id}")),
        words(&[0x37c1011c, 7200, count]),
    ]
    .concat()
}

fn page(chats: Vec<Vec<u8>>, total: Option<u32>) -> Vec<u8> {
    let prefix = match total {
        Some(n) => words(&[0x9cd81144, n]),
        None => words(&[0x64ff9fd5]),
    };
    [prefix, words(&[VECTOR, chats.len() as u32]), chats.concat()].concat()
}

#[test]
fn public_scopes_set_flags_and_only_full_pages_expose_counts() {
    let group = [
        words(&[0x41cbf256, 0, 112, 0]),
        text("Group 112"),
        words(&[0x37c1011c, 11, 7200, 1]),
    ]
    .concat();
    let full = page(vec![chat(111, 37), group], None);
    let slice = page(vec![chat(113, 80)], Some(200));
    let empty = page(vec![], None);
    let wire = [0, 1, 4, 4, 8, 2, 3].map(|flags| words(&[0xf8b036af, flags]));
    check(vec![case(
        PUBLIC,
        json!([]),
        json!([
            full,
            slice,
            empty,
            empty,
            "FROZEN_METHOD_INVALID",
            empty,
            "CHANNELS_ADMIN_PUBLIC_TOO_MUCH"
        ]),
        json!([
            ["public", "all"],
            ["public", "location"],
            ["public", "voice"],
            ["public", "profile"],
            ["public", "community"],
            ["creation", false],
            ["creation", true],
            ["stored", 111]
        ]),
        json!([
            [[111, 37], [112, 11]],
            [[113, null]],
            [],
            [],
            [],
            true,
            false,
            ["Channel 111", null]
        ]),
        json!(wire),
    )]);
}

#[test]
fn story_send_as_emits_cached_then_remote_and_replaces_cached_ids() {
    let first = page(vec![chat(131, 5)], None);
    let next = page(vec![chat(132, 19)], Some(100));
    check(vec![case(
        "stories.getChatsToSend",
        json!([]),
        json!([first, next]),
        json!([
            ["stories"],
            ["storyCache"],
            ["stories"],
            ["storyCache"],
            ["stored", 131],
            ["stored", 132]
        ]),
        json!([
            [true, [[131]]],
            [131],
            [true, [[131], [132]]],
            [132],
            ["Channel 131", 5],
            ["Channel 132", 19]
        ]),
        json!(vec![words(&[0xa56a8b60]); 2]),
    )]);
}

#[test]
fn reaction_send_as_skips_fresh_requests_and_emits_stale_before_refresh_or_error() {
    let first = page(vec![chat(141, 8)], None);
    let next = page(vec![chat(142, 12)], Some(170));
    let local = json!(["reactions", true]);
    let remote = json!(["reactions", false]);
    check(vec![case(
        PUBLIC,
        json!([]),
        json!([first, next, "FROZEN_METHOD_INVALID"]),
        json!([
            local,
            remote,
            remote,
            local,
            ["seedReactions", [141], 0],
            remote,
            ["stored", 141],
            ["stored", 142],
            ["seedReactions", [142], 0],
            remote
        ]),
        json!([
            [true, [[]]],
            [true, [[141]]],
            [true, [[141]]],
            [true, [[141]]],
            [true, [[141], [142]]],
            ["Channel 141", 8],
            ["Channel 142", 12],
            [true, [[142], []]]
        ]),
        json!(vec![words(&[0xf8b036af, 0]); 3]),
    )]);
}

#[test]
fn missing_channel_deactivation_stays_pending_through_the_next_transaction() {
    check(vec![case(
        "channels.deactivateAllUsernames",
        json!([]),
        json!([]),
        json!([["startDeactivate", 999], ["endedAfterTransaction"]]),
        json!([false]),
        json!([]),
    )]);
}

#[test]
fn legacy_send_as_cache_preserves_duplicate_wide_ids_and_defaults_timestamp_to_zero() {
    let ids = [9007199254740993_i64, 17, 9007199254740993_i64];
    let legacy = json!({"l":ids}).to_string();
    check(vec![(
        json!({"peers":[],"replies":{},"actions":[["decodeCache",legacy]]}),
        json!({"wire":{},"trace":[[ids,0,{"l":ids,"ts":0}]]}),
    )]);
}
