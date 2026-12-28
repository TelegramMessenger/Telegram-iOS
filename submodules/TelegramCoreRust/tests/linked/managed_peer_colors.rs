use serde_json::{json, Value};

type Bytes = Vec<u8>;
const REPLIES: &str = "help.getPeerColors";
const PROFILE: &str = "help.getPeerProfileColors";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn ints(values: &[u32]) -> Bytes {
    [words(&[0x1cb5c415, values.len() as u32]), words(values)].concat()
}
fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-managed_peer_colors", &[input]).remove(0)
}

fn set(colors: &[u32]) -> Bytes {
    [words(&[0x26219a58]), ints(colors)].concat()
}
fn profile_set(palette: &[u32], background: &[u32], stories: &[u32]) -> Bytes {
    [
        words(&[0x767d61eb]),
        ints(palette),
        ints(background),
        ints(stories),
    ]
    .concat()
}
struct Color {
    id: u32,
    hidden: bool,
    colors: Option<Bytes>,
    dark: Option<Bytes>,
    channel: Option<u32>,
    group: Option<u32>,
}
impl Color {
    fn new(id: u32, colors: Option<Bytes>) -> Color {
        Color {
            id,
            hidden: false,
            colors,
            dark: None,
            channel: None,
            group: None,
        }
    }
    fn build(&self) -> Bytes {
        let flags = u32::from(self.hidden)
            | u32::from(self.colors.is_some()) << 1
            | u32::from(self.dark.is_some()) << 2
            | u32::from(self.channel.is_some()) << 3
            | u32::from(self.group.is_some()) << 4;
        let mut data = words(&[0xadec6ebe, flags, self.id]);
        for set in [&self.colors, &self.dark].into_iter().flatten() {
            data.extend(set.clone());
        }
        for level in [self.channel, self.group].into_iter().flatten() {
            data.extend(words(&[level]));
        }
        data
    }
}
fn colors(hash: u32, options: &[Color]) -> Bytes {
    let items: Vec<u8> = options.iter().flat_map(Color::build).collect();
    [
        words(&[0x00f8ed08, hash, 0x1cb5c415, options.len() as u32]),
        items,
    ]
    .concat()
}
fn not_modified() -> Bytes {
    words(&[0x2ba1f5ce])
}

fn flat(colors: &[u32]) -> Value {
    json!([colors, colors, null])
}
fn entry(id: i32, light: Value) -> Value {
    json!([id, light, null, false, null, null])
}
fn empty() -> Value {
    json!([0, []])
}
fn request(constructor: u32, hash: u32) -> Vec<Bytes> {
    vec![words(&[constructor, hash])]
}

#[test]
fn the_colour_loop_stores_both_scopes_and_keeps_only_drawable_options() {
    let replies = colors(
        11,
        &[
            Color {
                id: 7,
                hidden: true,
                colors: Some(set(&[0xff000000, 2])),
                dark: Some(set(&[3])),
                channel: Some(4),
                group: Some(5),
            },
            Color::new(0, None),
            Color {
                hidden: true,
                channel: Some(9),
                ..Color::new(6, Some(set(&[])))
            },
            Color::new(7, None),
            Color::new(u32::MAX, None),
            Color::new(1, None),
            Color::new(2, None),
            Color::new(3, None),
            Color::new(4, None),
            Color::new(5, None),
        ],
    );
    let profile = colors(
        12,
        &[
            Color {
                dark: Some(profile_set(&[], &[1], &[1])),
                ..Color::new(8, Some(profile_set(&[1, 2], &[3], &[4, 5])))
            },
            Color {
                dark: Some(profile_set(&[1], &[], &[1])),
                ..Color::new(9, Some(profile_set(&[6], &[7], &[])))
            },
            Color::new(10, Some(profile_set(&[], &[1], &[]))),
        ],
    );
    let fallback = |id: i32, color: u32| entry(id, flat(&[color]));
    let expected_replies = json!([
        11,
        [
            [7, flat(&[4278190080, 2]), flat(&[3]), true, 4, 5],
            fallback(0, 0xcc5049),
            [6, flat(&[0xc7508b]), null, true, 9, null],
            fallback(1, 0xd67722),
            fallback(2, 0x955cdb),
            fallback(3, 0x40a920),
            fallback(4, 0x309eba),
            fallback(5, 0x368ad1)
        ]
    ]);
    let expected_profile = json!([
        12,
        [
            entry(8, json!([[1, 2], [3], [4, 5]])),
            entry(9, json!([[6], [7], null]))
        ]
    ]);
    let actual = run(json!({
        "action": "loop",
        "methods": [REPLIES, PROFILE],
        "replies": {REPLIES: [replies], PROFILE: [profile]}
    }));
    assert_eq!(
        actual,
        json!({
            "stored": [expected_replies, expected_profile],
            "cached": [expected_replies, expected_profile],
            "observed": {
                "replies": [empty(), expected_replies],
                "profile": [empty(), expected_profile]
            },
            "requests": {
                REPLIES: request(0xda80f42f, 0),
                PROFILE: request(0xabcfa9fd, 0)
            }
        })
    );
}

fn seeded(hash: i32) -> Value {
    json!([hash, [entry(8, json!([[1], [2], [3]]))]])
}

fn check_once(scope: &str, sends_hash: bool, reply: Value, outcome: &str, after: Value) {
    let profile = scope == "profile";
    let method = if profile { PROFILE } else { REPLIES };
    let constructor = if profile { 0xabcfa9fd } else { 0xda80f42f };
    let actual = run(json!({
        "action": "once",
        "scope": scope,
        "sendsHash": sends_hash,
        "methods": [method],
        "seed": {"replies": seeded(21), "profile": seeded(22)},
        "replies": {method: [reply]}
    }));
    let stored = if profile {
        [seeded(21), after.clone()]
    } else {
        [after.clone(), seeded(22)]
    };
    let changed = after != seeded(if profile { 22 } else { 21 });
    let history = |index: usize, own: bool| {
        let seed = seeded(21 + index as i32);
        if own && changed {
            json!([seed, after])
        } else {
            json!([seed])
        }
    };
    assert_eq!(
        actual,
        json!({
            "outcome": outcome,
            "stored": stored,
            "cached": stored,
            "observed": {
                "replies": history(0, !profile),
                "profile": history(1, profile)
            },
            "requests": {method: request(constructor, 0)}
        })
    );
}

#[test]
fn a_debug_build_asks_for_colours_with_a_zero_hash_and_keeps_them_when_not_modified() {
    check_once(
        "replies",
        true,
        json!(not_modified()),
        "answered",
        seeded(21),
    );
    check_once(
        "profile",
        false,
        json!(not_modified()),
        "answered",
        seeded(22),
    );
}

#[test]
fn a_new_answer_replaces_only_its_own_scope() {
    check_once(
        "profile",
        true,
        json!(colors(31, &[])),
        "answered",
        json!([31, []]),
    );
}

#[test]
fn a_failed_colour_request_keeps_the_stored_options() {
    check_once("replies", true, json!("COLOR_FAIL"), "refused", seeded(21));
    check_once(
        "profile",
        true,
        json!({"code": 500, "error": "INTERNAL"}),
        "failed",
        seeded(22),
    );
}

#[test]
fn colour_options_compare_every_field() {
    let base = json!([1, [[0, [[1], [2], [3]], [[4], [5], null], false, 6, 7]]]);
    let changed = |pointer: &str, value: Value| {
        let mut other = base.clone();
        *other.pointer_mut(pointer).unwrap() = value;
        other
    };
    let cases = [
        (base.clone(), [true, true, true, true]),
        (changed("/0", json!(2)), [true, true, true, true]),
        (changed("/1/0/0", json!(1)), [false, true, true, true]),
        (
            changed("/1/0/1/0", json!([9])),
            [false, false, false, false],
        ),
        (changed("/1/0/1/1", json!([9])), [false, false, false, true]),
        (
            changed("/1/0/1/2", Value::Null),
            [false, false, false, true],
        ),
        (changed("/1/0/2", Value::Null), [false, false, true, true]),
        (changed("/1/0/3", json!(true)), [false, false, true, true]),
        (changed("/1/0/4", Value::Null), [false, false, true, true]),
        (changed("/1/0/5", json!(8)), [false, false, true, true]),
    ];
    let pairs: Vec<Value> = cases.iter().map(|x| json!([base, x.0])).collect();
    let expected: Vec<Value> = cases
        .iter()
        .enumerate()
        .map(|(index, (_, [option, pack, light, palette]))| {
            json!([
                true,
                index == 0,
                [[true, option, true, pack, true, light, true, palette]]
            ])
        })
        .collect();
    assert_eq!(run(json!({ "pairs": pairs })), json!({ "equal": expected }));
}

#[test]
fn colour_option_lists_of_different_length_differ() {
    assert_eq!(
        run(json!({"pairs": [[[1, []], [1, [entry(0, flat(&[1]))]]]]})),
        json!({"equal": [[true, false, []]]})
    );
}
