use crate::common::batch;
use serde_json::{json, Value};

const STATUS: &str = "premium.getBoostsStatus";
const MINE: &str = "premium.getMyBoosts";
const APPLY: &str = "premium.applyBoost";
const LIST: &str = "premium.getBoostsList";
const VECTOR: u32 = 0x1cb5c415;
type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|n| n.to_le_bytes()).collect()
}

fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    let mut result = vec![u8::try_from(value.len()).unwrap()];
    result.extend_from_slice(value.as_bytes());
    result.resize(result.len().next_multiple_of(4), 0);
    result
}

fn vector(rows: &[Bytes]) -> Bytes {
    let mut result = words(&[VECTOR, rows.len() as u32]);
    result.extend(rows.iter().flatten());
    result
}

fn channel(id: i64) -> Value {
    json!({"id":id,"hash":id+1000,"title":format!("Channel {id}"),"date":50})
}

fn cached(id: i64, count: i32) -> Value {
    let mut value = channel(id);
    value["cache"] = json!({"applied":count});
    value
}

fn channel_id(id: i64) -> i64 {
    (2_i64 << 32) + id
}

fn input_channel(id: i64) -> Bytes {
    [words(&[0x27bcbbfc]), long(id), long(id + 1000)].concat()
}

fn returned_channel(id: i64, title: &str) -> Bytes {
    [
        words(&[0x7ad15240, 0x2100, 0]),
        long(id),
        long(id + 1000),
        text(title),
        words(&[0x37c1011c, 50]),
    ]
    .concat()
}

fn returned_user(id: i64, name: &str) -> Bytes {
    [
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ]
    .concat()
}

fn scenario(
    channels: Value,
    users: Value,
    method: &str,
    replies: Value,
    actions: Value,
    trace: Value,
    requests: Value,
) -> (Value, Value) {
    let mut script = json!({(STATUS):[],(MINE):[],(APPLY):[],(LIST):[]});
    let mut payloads = script.clone();
    script[method] = replies;
    payloads[method] = requests;
    (
        json!({"channels":channels,"users":users,"replies":script,"actions":actions}),
        json!({"trace":trace,"requests":payloads}),
    )
}

fn check(cases: impl IntoIterator<Item = (Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = batch("linked-boosts", &inputs);
    for ((input, result), expected) in inputs.iter().zip(actual).zip(expected) {
        assert_eq!(result, expected, "actions {}", input["actions"]);
    }
}

#[test]
fn status_decodes_both_prizes_and_replacing_counts_keeps_thresholds_audience_and_cache() {
    let premium = [
        words(&[0xb2539d54]),
        long(9007199254740991),
        words(&[6, 5, 150]),
    ]
    .concat();
    let stars = [
        words(&[0x9a9d77e0]),
        long(9007199254740993),
        long(9007199254741009),
        words(&[3, 12, 160]),
    ]
    .concat();
    let url = "https://t.me/boost/fixture";
    let full = [
        words(&[0x4959427a, 31, 2, 11, 19, 7, 25, 0xcbce2fe0]),
        13.5_f64.to_le_bytes().to_vec(),
        90.0_f64.to_le_bytes().to_vec(),
        text(url),
        vector(&[premium, stars]),
        vector(&[words(&[8]), words(&[3])]),
    ]
    .concat();
    let minimal = [words(&[0x4959427a, 0, 5, 61, 72]), text("maximum")].concat();
    let prizes = json!([
        [9007199254740991_i64, ["premium", 6], 5, 150],
        [
            9007199254740993_i64,
            ["stars", 9007199254741009_i64, 12],
            3,
            160
        ]
    ]);
    let detailed = |count: i64| json!([2, 11, count, 7, 25, [13.5, 90], url, prizes, true]);
    let request = [words(&[0x042f1f61]), input_channel(21)].concat();
    let status = json!({"op":"status","id":21});
    let compare = json!({"op":"compare"});
    check([scenario(
        json!([cached(21, 7)]),
        json!([]),
        STATUS,
        json!([full, minimal, "CHANNEL_PRIVATE"]),
        json!([
            {"op":"status","id":999},status,{"op":"save"},{"op":"replace","count":26},compare,
            {"op":"replace","count":0},{"op":"replace","count":19},compare,status,compare,
            {"op":"replace","count":i64::MAX},status,{"op":"peers","ids":[channel_id(21)]}
        ]),
        json!([
            null,
            detailed(19),
            detailed(26),
            false,
            detailed(0),
            detailed(19),
            true,
            [5, 61, 72, null, null, null, "maximum", [], false],
            false,
            [5, 61, i64::MAX, null, null, null, "maximum", [], false],
            null,
            [["Channel 21", null, [7, null, null]]]
        ]),
        json!(vec![request; 3]),
    )]);
}

#[test]
fn status_equality_distinguishes_absence_from_zero_and_ignores_slot_numbers() {
    let base = [
        words(&[0x4959427a, 4, 1, 2, 3]),
        text("url"),
        vector(&[words(&[6])]),
    ]
    .concat();
    let same = [words(&[0x4959427a, 4, 1, 2, 3]), text("url"), vector(&[])].concat();
    let zero = [
        words(&[0x4959427a, 21, 1, 2, 3, 0, 0]),
        text("url"),
        vector(&[]),
    ]
    .concat();
    let no_slots = [words(&[0x4959427a, 0, 1, 2, 3]), text("url")].concat();
    let status = json!({"op":"status","id":22});
    let compare = json!({"op":"compare"});
    let value = json!([1, 2, 3, null, null, null, "url", [], true]);
    let request = [words(&[0x042f1f61]), input_channel(22)].concat();
    check([scenario(
        json!([channel(22)]),
        json!([]),
        STATUS,
        json!([base, same, zero, no_slots]),
        json!([status,{"op":"save"},status,compare,status,compare,status,compare]),
        json!([
            value,
            value,
            true,
            [1, 2, 3, 0, 0, null, "url", [], true],
            false,
            [1, 2, 3, null, null, null, "url", [], false],
            false
        ]),
        json!(vec![request; 4]),
    )]);
}

fn slot(
    id: u32,
    peer: Option<(u32, i64)>,
    date: u32,
    expires: u32,
    cooldown: Option<u32>,
) -> Bytes {
    let flags = u32::from(peer.is_some()) | (u32::from(cooldown.is_some()) << 1);
    let mut bytes = words(&[0xc448415c, flags, id]);
    if let Some((kind, number)) = peer {
        bytes.extend(words(&[kind]));
        bytes.extend(long(number));
    }
    bytes.extend(words(&[date, expires]));
    if let Some(until) = cooldown {
        bytes.extend(words(&[until]));
    }
    bytes
}

fn assignments(rows: &[Bytes], channels: &[Bytes], users: &[Bytes]) -> Bytes {
    [
        words(&[0x9ae228e2]),
        vector(rows),
        vector(channels),
        vector(users),
    ]
    .concat()
}

const CHANNEL: u32 = 0xa2a5371e;
const USER: u32 = 0x59511722;

#[test]
fn my_boosts_resolve_local_and_returned_peers_preserving_slot_order_and_cooldowns() {
    let rows = [
        slot(9, Some((CHANNEL, 31)), 70, 170, Some(120)),
        slot(2, Some((CHANNEL, 32)), 72, 172, None),
        slot(5, Some((USER, 33)), 75, 175, Some(0)),
        slot(7, Some((CHANNEL, 34)), 77, 177, Some(127)),
        slot(4, None, 74, 2147483647, None),
    ];
    let reply = assignments(
        &rows,
        &[returned_channel(32, "Returned channel")],
        &[returned_user(33, "Returned user")],
    );
    let mine = json!({"op":"mine"});
    check([scenario(
        json!([cached(31, 4)]),
        json!([]),
        MINE,
        json!([
            reply,
            "PREMIUM_ACCOUNT_REQUIRED",
            assignments(&[], &[], &[])
        ]),
        json!([mine,{"op":"peers","ids":[channel_id(31),channel_id(32),33,channel_id(34)]},mine,mine]),
        json!([
            [
                [9, channel_id(31), 70, 170, 120],
                [2, channel_id(32), 72, 172, null],
                [5, 33, 75, 175, 0],
                [7, null, 77, 177, 127],
                [4, null, 74, 2147483647, null]
            ],
            [
                ["Channel 31", null, [4, null, null]],
                ["Returned channel", null, null],
                [null, "Returned user", null],
                [null, null, null]
            ],
            null,
            []
        ]),
        json!(vec![words(&[0x0be77b4a]); 3]),
    )]);
}

#[test]
fn applying_verbatim_slots_updates_each_resolved_channel_and_empty_or_failed_calls_leave_counts() {
    let mut target = channel(41);
    target["cache"] = json!({"applied":8,"threshold":5,"about":"Keep this"});
    let reply = assignments(
        &[
            slot(7, Some((CHANNEL, 41)), 71, 85, None),
            slot(1, Some((CHANNEL, 42)), 72, 86, Some(80)),
            slot(2, Some((CHANNEL, 41)), 73, 87, None),
            slot(4, Some((CHANNEL, 99)), 74, 88, None),
            slot(3, None, 75, 89, None),
        ],
        &[returned_channel(42, "Also boosted")],
        &[],
    );
    let inspect =
        json!({"op":"peers","ids":[channel_id(41),channel_id(42),channel_id(43),channel_id(99)]});
    let stored = json!([
        ["Channel 41", null, [2, 5, "Keep this"]],
        ["Also boosted", null, [1, null, null]],
        ["Channel 43", null, [3, null, null]],
        [null, null, null]
    ]);
    let assignments_seen = json!([
        [7, channel_id(41), 71, 85, null],
        [1, channel_id(42), 72, 86, 80],
        [2, channel_id(41), 73, 87, null],
        [4, null, 74, 88, null],
        [3, null, 75, 89, null]
    ]);
    let request = |header: &[u32]| [words(header), input_channel(41)].concat();
    check([scenario(
        json!([target, cached(43, 3)]),
        json!([]),
        APPLY,
        json!([reply, "BOOSTS_EMPTY", assignments(&[], &[], &[])]),
        json!([{"op":"apply","id":41,"slots":[7,2,7]},inspect,{"op":"apply","id":999,"slots":[1]},
               {"op":"apply","id":41,"slots":[1]},inspect,{"op":"apply","id":41,"slots":[]},inspect]),
        json!([
            [true, [assignments_seen]],
            stored,
            [true, []],
            [true, []],
            stored,
            [true, [[]]],
            stored
        ]),
        json!([
            request(&[0x6b7da746, 1, VECTOR, 3, 7, 2, 7]),
            request(&[0x6b7da746, 1, VECTOR, 1, 1]),
            request(&[0x6b7da746, 0])
        ]),
    )]);
}

fn page(count: u32, boosts: &[Bytes], offset: Option<&str>, users: &[Bytes]) -> Bytes {
    [
        words(&[0x86f8613c, u32::from(offset.is_some()), count]),
        vector(boosts),
        offset.map(text).unwrap_or_default(),
        vector(users),
    ]
    .concat()
}

fn list_request(id: i64, gift: bool, offset: &str, limit: u32) -> Bytes {
    [
        words(&[0x60f67660, u32::from(gift)]),
        input_channel(id),
        text(offset),
        words(&[limit]),
    ]
    .concat()
}

fn boost(flags: u32, id: &str, fields: &[u32]) -> Bytes {
    [words(&[0x4b3e14d6, flags]), text(id), words(fields)].concat()
}

fn open(id: i64, gift: bool) -> Value {
    json!({"op":"open","id":id,"gift":gift})
}

fn state(loading: bool) -> Value {
    json!({"op":"state","loading":loading})
}

fn cache(id: i64) -> Value {
    json!({"op":"cache","id":id})
}

#[test]
fn pagination_honors_server_offsets_sums_multipliers_and_retains_first_page_cache_on_error() {
    let stars = 9_007_199_254_740_993_i64;
    let gift = [
        boost(127, "gift-1", &[53, 0, 301, 100, 200]),
        text("premium-gift"),
        words(&[3]),
        long(stars),
    ]
    .concat();
    let first = page(
        10,
        &[gift, boost(8, "anonymous", &[101, 201])],
        Some("second"),
        &[returned_user(53, "New booster")],
    );
    let second = page(
        5,
        &[
            boost(33, "missing-user", &[99, 0, 102, 202, 8]),
            boost(1, "stored-user", &[52, 0, 103, 203]),
        ],
        Some("third"),
        &[],
    );
    let loaded = state(false);
    let more = json!({"op":"more"});
    let a = json!([
        7,
        "gift-1",
        53,
        100,
        200,
        3,
        stars,
        "premium-gift",
        [channel_id(51), 0, 301]
    ]);
    let b = json!([4, "anonymous", null, 101, 201, 1, null, null, null]);
    let c = json!([0, "missing-user", null, 102, 202, 8, null, null, null]);
    let d = json!([0, "stored-user", 52, 103, 203, 1, null, null, null]);
    let stored = json!({"count":10,"boosts":[
        {"flags":7,"id":"gift-1","peerId":53,"date":100,"expires":200,"multiplier":3,"stars":stars,
         "slug":"premium-gift","channelPeerId":channel_id(51),"giveawayMessageId":301},
        {"flags":4,"id":"anonymous","date":101,"expires":201,"multiplier":1,"channelPeerId":channel_id(51)}
    ]});
    let ended = json!([[a, b, c, d], false, true, false, 13]);
    check([scenario(
        json!([channel(51)]),
        json!([52]),
        LIST,
        json!([first, second, "CHANNEL_PRIVATE"]),
        json!([open(51,false),loaded,cache(51),{"op":"peers","ids":[53,99]},more,loaded,more,loaded,more,loaded,cache(51)]),
        json!([
            [[a, b], false, true, true, 10],
            stored,
            [[null, "New booster", null], [null, null, null]],
            [[a, b, c, d], false, true, true, 13],
            ended,
            ended,
            stored
        ]),
        json!([
            list_request(51, false, "", 25),
            list_request(51, false, "second", 50),
            list_request(51, false, "third", 50)
        ]),
    )]);
}

#[test]
fn warm_cache_preserves_unknown_flags_and_gift_queries_skip_cached_rows_while_loading() {
    let stored = json!({"count":15,"boosts":[
        {"flags":0x405,"id":"cached","peerId":62,"date":31,"expires":91,"multiplier":4,"stars":650,
         "slug":"stored-slug","channelPeerId":channel_id(61),"giveawayMessageId":42},
        {"flags":0,"id":"unknown","peerId":999,"date":32,"expires":92,"multiplier":1,"channelPeerId":channel_id(61)}
    ]});
    let warm = json!([
        [
            [
                0x405,
                "cached",
                62,
                31,
                91,
                4,
                650,
                "stored-slug",
                [channel_id(61), 0, 42]
            ],
            [0, "unknown", null, 32, 92, 1, null, null, null]
        ],
        true,
        true,
        true,
        15
    ]);
    let cold = json!([[], true, false, true, 0]);
    let reply = page(17, &[], Some("unused"), &[]);
    check([(false,warm),(true,cold)].into_iter().map(|(gift,pending)| {
        let (mut input, expected) = scenario(
        json!([channel(61)]),json!([62]),LIST,json!([reply]),
        json!([{"op":"seedCache","id":61,"cache":stored},open(61,gift),state(true),{"op":"more"},cache(61),
               {"op":"release","gate":1},state(false),cache(61)]),
        json!([pending,stored,[[],false,true,false,0],{"count":17,"boosts":[]}]),
        json!([list_request(61,gift,"",25)])
        );
        input["holds"] = json!({(LIST):{"0":1}});
        (input, expected)
    }));
}

#[test]
fn gift_reload_uses_current_offset_replaces_cache_and_final_page_uses_loaded_count() {
    let first = page(8, &[boost(34, "before", &[30, 40, 4])], Some("resume"), &[]);
    let replacement = page(
        7,
        &[boost(34, "replacement", &[31, 41, 2])],
        Some("after"),
        &[],
    );
    let last = page(100, &[boost(2, "last", &[32, 42])], None, &[]);
    let old = json!([1, "before", null, 30, 40, 4, null, null, null]);
    let new = json!([1, "replacement", null, 31, 41, 2, null, null, null]);
    let tail = json!([1, "last", null, 32, 42, 1, null, null, null]);
    let old_cache = json!({"count":8,"boosts":[{"flags":1,"id":"before","date":30,"expires":40,"multiplier":4,"channelPeerId":channel_id(71)}]});
    let new_cache = json!({"count":7,"boosts":[{"flags":1,"id":"replacement","date":31,"expires":41,"multiplier":2,"channelPeerId":channel_id(71)}]});
    check([scenario(
        json!([channel(71)]),
        json!([]),
        LIST,
        json!([first, replacement, last]),
        json!([open(71,true),state(false),cache(71),{"op":"reload"},state(false),cache(71),{"op":"more"},state(false),cache(71)]),
        json!([
            [[old], false, true, true, 8],
            old_cache,
            [[new], false, true, true, 7],
            new_cache,
            [[new, tail], false, true, false, 3],
            new_cache
        ]),
        json!([
            list_request(71, true, "", 25),
            list_request(71, true, "resume", 50),
            list_request(71, true, "after", 50)
        ]),
    )]);
}

#[test]
fn missing_channels_and_failed_lists_finish_empty_without_overwriting_storage() {
    let empty = json!([[], false, true, false, 0]);
    let actions = json!([{"op":"loading"},{"op":"empty"},open(91,false),state(false),{"op":"more"},state(false),cache(91)]);
    let trace = json!([[[], false, false, false, 0], empty, empty, empty, null]);
    check([
        scenario(
            json!([]),
            json!([]),
            LIST,
            json!([]),
            actions.clone(),
            trace.clone(),
            json!([]),
        ),
        scenario(
            json!([channel(91)]),
            json!([]),
            LIST,
            json!(["CHANNEL_PRIVATE"]),
            actions,
            trace,
            json!([list_request(91, false, "", 25)]),
        ),
    ]);
}

#[test]
fn empty_string_offset_is_present_and_duplicate_ids_are_appended_in_response_order() {
    let first = page(1, &[boost(32, "same", &[10, 20, 3])], Some(""), &[]);
    let second = page(88, &[boost(8, "same", &[11, 21])], None, &[]);
    let a = json!([0, "same", null, 10, 20, 3, null, null, null]);
    let b = json!([4, "same", null, 11, 21, 1, null, null, null]);
    check([scenario(
        json!([channel(81)]),
        json!([]),
        LIST,
        json!([first, second]),
        json!([open(81,false),state(false),{"op":"more"},state(false)]),
        json!([[[a], false, true, true, 3], [[a, b], false, true, false, 4]]),
        json!([
            list_request(81, false, "", 25),
            list_request(81, false, "", 50)
        ]),
    )]);
}
