use serde_json::{json, Value};

type Bytes = Vec<u8>;

const ANN: i64 = 10;
const BOB: i64 = 20;
const STRANGER: i64 = 90;

const EDIT: &str = "messages.editFactCheck";
const DELETE: &str = "messages.deleteFactCheck";
const GET: &str = "messages.getFactCheck";
const ZONES: &str = "help.getTimezonesList";

const VECTOR: u32 = 0x1cb5c415;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn string(value: &str) -> Bytes {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}

fn peer(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn bold(offset: u32, length: u32) -> Bytes {
    words(&[0xbd610bc9, offset, length])
}

fn text(value: &str, entities: &[Bytes]) -> Bytes {
    [words(&[0x751f3146]), string(value), vector(entities)].concat()
}

fn empty_updates() -> Bytes {
    [
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[1, 0]),
    ]
    .concat()
}

fn loaded_check(country: &str, value: &str, entities: &[Bytes], hash: i64) -> Bytes {
    [
        words(&[0xb89bfccf, 2]),
        string(country),
        text(value, entities),
        long(hash),
    ]
    .concat()
}

fn pending_check(flags: u32, hash: i64) -> Bytes {
    [words(&[0xb89bfccf, flags]), long(hash)].concat()
}

fn get_request(id: i64, ids: &[u32]) -> Bytes {
    let ids: Vec<Bytes> = ids.iter().map(|x| words(&[*x])).collect();
    [words(&[0xb9cdc5ee]), peer(id), vector(&ids)].concat()
}

fn zone(id: &str, name: &str, offset: i32) -> Bytes {
    [
        words(&[0xff9289f5]),
        string(id),
        string(name),
        offset.to_le_bytes().to_vec(),
    ]
    .concat()
}

fn zones(items: &[Bytes], hash: u32) -> Bytes {
    [words(&[0x7b74ed71]), vector(items), words(&[hash])].concat()
}

fn zones_request(hash: u32) -> Bytes {
    words(&[0x49b30240, hash])
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-messages_factcheck", inputs)
}

#[test]
fn fact_check_edits_and_removals_send_the_message_and_swallow_refusals() {
    let out = run(&[json!({
        "peers": [ANN],
        "replies": {
            EDIT: [empty_updates(), "MESSAGE_ID_INVALID"],
            DELETE: [empty_updates(), "MESSAGE_ID_INVALID"]
        },
        "actions": [
            {"do": "edit", "message": [ANN, 0, 5], "text": "wrong claim", "bold": [[0, 5]]},
            {"do": "edit", "message": [ANN, 0, 6], "text": "again"},
            {"do": "edit", "message": [STRANGER, 0, 7], "text": "nobody"},
            {"do": "delete", "message": [ANN, 0, 5]},
            {"do": "delete", "message": [ANN, 0, 6]},
            {"do": "delete", "message": [STRANGER, 0, 7]}
        ]
    })]);
    assert_eq!(out[0]["trace"], json!([true, true, true, true, true, true]));
    let edits = [
        [
            words(&[0x0589ee75]),
            peer(ANN),
            words(&[5]),
            text("wrong claim", &[bold(0, 5)]),
        ]
        .concat(),
        [
            words(&[0x0589ee75]),
            peer(ANN),
            words(&[6]),
            text("again", &[]),
        ]
        .concat(),
    ];
    let deletes = [
        [words(&[0xd1da940c]), peer(ANN), words(&[5])].concat(),
        [words(&[0xd1da940c]), peer(ANN), words(&[6])].concat(),
    ];
    assert_eq!(
        out[0]["requests"],
        json!({
            EDIT: edits,
            DELETE: deletes,
            GET: [],
            ZONES: []
        })
    );
}

#[test]
fn fetched_fact_checks_replace_the_stored_attribute_in_request_order() {
    let ids = json!([[ANN, 0, 5], [ANN, 0, 6], [ANN, 0, 7], [ANN, 0, 8]]);
    let out = run(&[json!({
        "peers": [ANN],
        "messages": [
            {"id": [ANN, 0, 5], "text": "first", "checked": 1, "silent": true},
            {"id": [ANN, 0, 6], "text": "second"},
            {"id": [ANN, 0, 8], "text": "fourth", "checked": 2}
        ],
        "replies": {
            GET: [vector(&[
                loaded_check("NL", "not so", &[bold(0, 3)], 111),
                pending_check(1, 222),
                loaded_check("DE", "absent message", &[], 333)
            ]), "CHAT_INVALID"]
        },
        "actions": [
            {"do": "get", "messages": ids},
            {"do": "stored", "messages": ids},
            {"do": "get", "messages": [[ANN, 0, 8]]},
            {"do": "stored", "messages": [[ANN, 0, 8]]},
            {"do": "get", "messages": []}
        ]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            true,
            [
                ["first", 2, [["loaded", "not so", [[0, 3]], "NL", 111]]],
                ["second", 1, [["pending", 222]]],
                null,
                ["fourth", 1, [["pending", 2]]]
            ],
            true,
            [["fourth", 1, [["pending", 2]]]],
            true
        ])
    );
    assert_eq!(
        out[0]["requests"][GET],
        json!([get_request(ANN, &[5, 6, 7, 8]), get_request(ANN, &[8])])
    );
}

#[test]
fn fact_check_fetch_spans_chats_and_never_finishes_for_an_unknown_one() {
    let out = run(&[json!({
        "peers": [ANN, BOB],
        "replies": {GET: [vector(&[]), vector(&[])]},
        "actions": [
            {"do": "get", "messages": [[ANN, 0, 5], [BOB, 0, 6], [ANN, 0, 7]]},
            {"do": "getAndWait", "messages": [[STRANGER, 0, 9]]}
        ]
    })]);
    assert_eq!(out[0]["trace"], json!([true, false]));
    let mut sent: Vec<Bytes> = serde_json::from_value(out[0]["requests"][GET].clone()).unwrap();
    sent.sort();
    assert_eq!(
        sent,
        vec![get_request(ANN, &[5, 7]), get_request(BOB, &[6])]
    );
}

#[test]
fn time_zone_list_is_cached_by_hash() {
    let out = run(&[json!({
        "replies": {
            ZONES: [
                zones(&[zone("Asia/Dubai", "Dubai", 14400), zone("America/Lima", "Lima", -18000)], 42),
                words(&[0x970708cc]),
                "INTERNAL",
                zones(&[], 43)
            ]
        },
        "actions": [
            {"do": "timeZones"},
            {"do": "refreshTimeZones"},
            {"do": "timeZones"},
            {"do": "refreshTimeZones"},
            {"do": "timeZones"},
            {"do": "refreshTimeZones"},
            {"do": "timeZones"},
            {"do": "refreshTimeZones"},
            {"do": "timeZones"}
        ]
    })]);
    let cached = json!([
        [
            ["Asia/Dubai", "Dubai", 14400],
            ["America/Lima", "Lima", -18000]
        ],
        42
    ]);
    assert_eq!(
        out[0]["trace"],
        json!([
            null,
            true,
            cached,
            true,
            cached,
            true,
            cached,
            true,
            [[], 43]
        ])
    );
    assert_eq!(
        out[0]["requests"][ZONES],
        json!([
            zones_request(0),
            zones_request(42),
            zones_request(42),
            zones_request(42)
        ])
    );
}

#[test]
fn cached_time_zone_lists_compare_by_identifier_title_offset_and_hash() {
    let replies = [
        zones(&[zone("A/One", "One", 60)], 1),
        zones(&[zone("A/One", "One", 60)], 1),
        zones(&[zone("A/One", "One", 60)], 2),
        zones(&[zone("A/Two", "One", 60)], 2),
        zones(&[zone("A/Two", "Two", 60)], 2),
        zones(&[zone("A/Two", "Two", 120)], 2),
    ];
    let actions: Vec<Value> = (0..replies.len())
        .flat_map(|_| {
            [
                json!({"do": "refreshTimeZones"}),
                json!({"do": "compareTimeZones"}),
            ]
        })
        .collect();
    let out = run(&[json!({
        "replies": {ZONES: replies},
        "actions": actions
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            true,
            null,
            true,
            [true, true, [true], [true]],
            true,
            [true, false, [true], [true]],
            true,
            [true, false, [true], [false]],
            true,
            [true, false, [true], [false]],
            true,
            [true, false, [true], [false]]
        ])
    );
}
