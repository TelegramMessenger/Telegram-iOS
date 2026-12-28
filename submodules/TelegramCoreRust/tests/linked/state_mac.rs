use serde_json::{json, Value};

type Bytes = Vec<u8>;
const CONFIG: &str = "help.getAppConfig";
const TAKEOUT: &str = "account.initTakeoutSession";
const FINISH: &str = "account.finishTakeoutSession";
const DIALOGS: &str = "messages.getDialogs";
const PINNED: &str = "messages.getPinnedDialogs";
const HISTORY: &str = "messages.getHistory";
const RESOLVE: &str = "contacts.resolveUsername";
const MESSAGES: &str = "channels.getMessages";
const FILE: &str = "upload.getFile";
const LOCKED: &str = "account.updateDeviceLocked";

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
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn vector(records: &[Bytes]) -> Bytes {
    let mut data = words(&[0x1cb5c415, records.len() as u32]);
    data.extend(records.iter().flatten().copied());
    data
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn run(replies: Value, steps: Value) -> Value {
    super::require_linked_backend();
    let methods: Vec<_> = replies.as_object().unwrap().keys().cloned().collect();
    let input = json!({"replies": replies, "methods": methods, "steps": steps});
    crate::common::batch("linked-state_mac", &[input])
        .pop()
        .unwrap()
}
fn channel_peer(id: i64) -> Bytes {
    join(&[words(&[0xa2a5371e]), long(id)])
}
fn channel(id: i64) -> Bytes {
    join(&[
        words(&[0x7ad15240, (1 << 13) | (1 << 5), 0]),
        long(id),
        long(id + 2000),
        text("Channel"),
        words(&[0x37c1011c, 1]),
    ])
}
fn user(id: i64) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text("User"),
    ])
}
fn resolved(peer: Bytes, chats: &[Bytes], users: &[Bytes]) -> Bytes {
    join(&[words(&[0x7f077ad9]), peer, vector(chats), vector(users)])
}
fn document(id: i64, name: &str, size: i64) -> Bytes {
    join(&[
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 1),
        words(&[0, 100]),
        text("application/zip"),
        long(size),
        words(&[2]),
        vector(&[join(&[words(&[0x15590068]), text(name)])]),
    ])
}
fn plain_message(channel: i64, id: u32) -> Bytes {
    join(&[
        words(&[0xf901a47e, 0, 0, id]),
        channel_peer(channel),
        words(&[100]),
        text("note"),
    ])
}
fn file_message(channel: i64, id: u32, file: Bytes) -> Bytes {
    join(&[
        words(&[0xf901a47e, 1 << 9, 0, id]),
        channel_peer(channel),
        words(&[100]),
        text(""),
        words(&[0x52d8ccd9, 1]),
        file,
    ])
}
fn channel_messages(records: &[Bytes], channel_id: i64) -> Bytes {
    join(&[
        words(&[0xc776ba4e, 0, 1, records.len() as u32]),
        vector(records),
        vector(&[]),
        vector(&[channel(channel_id)]),
        vector(&[user(9)]),
    ])
}
fn empty_messages() -> Bytes {
    join(&[
        words(&[0x1d73e7ea]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}

#[test]
fn configuration_takeout_and_benchmark_requests_return_what_the_server_said() {
    let object = |fields: &[(&str, Bytes)]| {
        let fields: Vec<_> = fields
            .iter()
            .map(|(key, value)| join(&[words(&[0xc0de1bd9]), text(key), value.clone()]))
            .collect();
        join(&[words(&[0x99c1d49d]), vector(&fields)])
    };
    let number = join(&[words(&[0x2be0dfa4]), 1.5f64.to_le_bytes().to_vec()]);
    let list = join(&[
        words(&[0xf7444763]),
        vector(&[
            join(&[words(&[0xb71e767a]), text("x")]),
            words(&[0xc7345e6a, 0x997275b5]),
            words(&[0x3f6d7b68]),
        ]),
    ]);
    let config = |hash: u32, body: Bytes| join(&[words(&[0xdd18782e, hash]), body]);
    let dialog = join(&[
        words(&[0xfc89f7f3, 0]),
        channel_peer(1),
        words(&[5, 0, 0, 0, 0, 0, 0]),
        words(&[0x99622c0c, 0]),
    ]);
    let tail = [vector(&[]), vector(&[]), vector(&[])];
    let dialogs = join(&[
        words(&[0x2dfdd993, 0]),
        vector(&[dialog.clone(), dialog.clone()]),
        join(&tail),
    ]);
    let slice = join(&[
        words(&[0xd1747044, 0, 9]),
        vector(&[dialog.clone()]),
        join(&tail),
    ]);
    let pinned = join(&[
        words(&[0xa749f3e5, 0]),
        vector(&[dialog]),
        join(&tail),
        words(&[0xa56c2a3e, 1, 2, 3, 4, 5]),
    ]);
    let service = join(&[
        words(&[0x7a800e0a, 0, 8]),
        channel_peer(1),
        words(&[100, 0x94bd38ed]),
    ]);
    let empty = words(&[0x90a6ca84, 0, 9]);
    let listed = [
        empty.clone(),
        service,
        file_message(1, 7, document(70, "f", 4096)),
        plain_message(1, 6),
    ];
    let history = |header: &[u32], records: &[Bytes]| {
        join(&[
            words(header),
            vector(records),
            vector(&[]),
            vector(&[]),
            vector(&[]),
        ])
    };
    let dialogs_step = |list: &str| json!(["dialogs", list]);
    let page = |hash: Option<i64>| json!(["history", 70, hash, 10, 3]);
    let result = run(
        json!({
            (CONFIG): [
                config(7, object(&[("a", number), ("b", list)])),
                words(&[0x7cde641d]),
                config(8, join(&[words(&[0xb71e767a]), text("x")]))
            ],
            (TAKEOUT): [join(&[words(&[0x4dba4501]), long(55)]), "TAKEOUT_INIT_DELAY_30"],
            (FINISH): [words(&[0x997275b5]), "TAKEOUT_REQUIRED"],
            (DIALOGS): [dialogs, slice, words(&[0xf0e3e596, 4])],
            (PINNED): [pinned],
            (HISTORY): [
                history(&[0x1d73e7ea], &listed),
                history(&[0x5f206716, 0, 4], &listed[..1]),
                channel_messages(&[empty], 1),
                words(&[0x74535f21, 2])
            ]
        }),
        json!([
            ["appConfig", 0],
            ["appConfig", 7],
            ["appConfig", 7],
            ["takeout", 33, 100],
            ["takeout", 1, 100],
            ["finishTakeout", true],
            ["finishTakeout", false],
            dialogs_step("main"),
            dialogs_step("archive"),
            dialogs_step("main"),
            dialogs_step("pinned"),
            page(Some(5)),
            page(Some(5)),
            page(Some(5)),
            page(Some(5)),
            page(None)
        ]),
    );
    let answered = |rows: Value| json!([true, [rows], null]);
    assert_eq!(
        result["trace"],
        json!([
            [["updated", {"a": 1.5, "b": ["x", true, null]}, 7]],
            ["notModified"],
            ["notModified"],
            [[55], null],
            [[], "TAKEOUT_INIT_DELAY_30"],
            null,
            "TAKEOUT_REQUIRED",
            [2],
            [1],
            [0],
            [1],
            answered(json!([[9, null], [8, null], [7, 4096], [6, null]])),
            answered(json!([[9, null]])),
            answered(json!([[9, null]])),
            answered(json!([])),
            [false, [], [400, "PEER_ID_INVALID"]]
        ])
    );
    let main = join(&[words(&[0xa0f4cb4f, 0, 0, 0, 0x7f3b18ea, 100]), long(0)]);
    let request = join(&[
        words(&[0x4423e6c5, 0xdde8a54c]),
        long(70),
        long(5),
        words(&[10, 0, 0, 3, 0, 0]),
        long(0),
    ]);
    assert_eq!(
        result["payloads"],
        json!({
            (CONFIG): [words(&[0x61e3f854, 0]), words(&[0x61e3f854, 7]), words(&[0x61e3f854, 7])],
            (TAKEOUT): [join(&[words(&[0x8ef3eab0, 33]), long(100)]), words(&[0x8ef3eab0, 1])],
            (FINISH): [words(&[0x1d2652ee, 1]), words(&[0x1d2652ee, 0])],
            (DIALOGS): [
                main,
                join(&[words(&[0xa0f4cb4f, 2, 1, 0, 0, 0x7f3b18ea, 100]), long(0)]),
                main
            ],
            (PINNED): [words(&[0xd6b94df2, 0])],
            (HISTORY): [request, request, request, request]
        })
    );
}

#[test]
fn the_updater_channel_supplies_the_feed_the_archive_and_the_icons() {
    let update = resolved(channel_peer(5), &[channel(5)], &[]);
    let person = resolved(join(&[words(&[0x59511722]), long(40)]), &[], &[user(40)]);
    let icons = resolved(channel_peer(6), &[channel(6)], &[]);
    let feed = file_message(5, 3, document(900, "appcast.xml", 6));
    let builds = [
        plain_message(5, 4),
        file_message(5, 2, document(902, "old.zip", 6)),
        file_message(5, 3, document(901, "new.zip", 6)),
    ];
    let pictures = [
        file_message(6, 12, document(910, "b.tgs", 6)),
        plain_message(6, 11),
        file_message(6, 10, document(911, "a.tgs", 6)),
    ];
    let chunk = join(&[words(&[0x096a18d5, 0x40bc6f52, 0]), text("NEWBIN")]);
    let xml = |source: &str| json!(["xml", source]);
    let download = |source: &str| json!(["download", source, 3, 6]);
    let result = run(
        json!({
            (RESOLVE): [
                update,
                "USERNAME_NOT_OCCUPIED",
                person,
                "USERNAME_NOT_OCCUPIED",
                icons,
                "USERNAME_NOT_OCCUPIED"
            ],
            (HISTORY): [
                channel_messages(&[feed], 5),
                empty_messages(),
                channel_messages(&[plain_message(5, 4)], 5),
                channel_messages(&pictures, 6),
                empty_messages()
            ],
            (MESSAGES): [
                channel_messages(&builds, 5),
                channel_messages(&[plain_message(5, 4)], 5),
                empty_messages()
            ],
            (FILE): [{"held": chunk}]
        }),
        json!([
            ["store", [900, "<rss/>"]],
            xml("updates"),
            xml("updates"),
            xml("updates"),
            xml("nobody"),
            download("updates"),
            download("updates"),
            download("updates"),
            download("person"),
            download("nobody"),
            ["icons", "icons"],
            ["icons", "nobody"],
            ["icons", "icons"]
        ]),
    );
    let failed = json!([[], "xmlLoad"]);
    let refused = json!([true, false, [], "archiveLoad"]);
    let stored = json!([[911, "a.tgs", 10], [910, "b.tgs", 12]]);
    assert_eq!(
        result["trace"],
        json!([
            null,
            [["<rss/>"], null],
            failed,
            failed,
            failed,
            [true, true, [[true, "NEWBIN"]], null],
            refused,
            refused,
            refused,
            refused,
            [1, stored],
            [0, stored],
            [0, stored]
        ])
    );
    let resolve = |name: &str| join(&[words(&[0x725afbbc, 0]), text(name)]);
    assert_eq!(
        result["payloads"][RESOLVE],
        json!([
            resolve("updates"),
            resolve("nobody"),
            resolve("person"),
            resolve("nobody"),
            resolve("icons"),
            resolve("nobody")
        ])
    );
    let history = |id: i64, limit: u32| {
        join(&[
            words(&[0x4423e6c5, 0x27bcbbfc]),
            long(id),
            long(id + 2000),
            words(&[0, 0, 0, limit, i32::MAX as u32, 0]),
            long(0),
        ])
    };
    assert_eq!(
        result["payloads"][HISTORY],
        json!([
            history(5, 1),
            history(5, 1),
            history(5, 1),
            history(6, 100),
            history(6, 100)
        ])
    );
    let request = join(&[
        words(&[0xad8c9a23, 0xf35aec28]),
        long(5),
        long(2005),
        vector(&[words(&[0xa676a322, 3])]),
    ]);
    assert_eq!(
        result["payloads"][MESSAGES],
        json!([request, request, request])
    );
    assert_eq!(result["payloads"][FILE].as_array().unwrap().len(), 1);
}

#[test]
fn the_autolock_deadline_is_reported_as_a_period_measured_against_the_wrong_epoch() {
    let yes = words(&[0x997275b5]);
    let result = run(
        json!({(LOCKED): [yes, yes, "DEVICE_ERROR", yes]}),
        json!([["autolock", [[60], 5, null]]]),
    );
    assert_eq!(
        result["trace"],
        json!([[
            [false, true, false],
            [false, true, false, true, false],
            [false, true, false, true, false, true, false]
        ]])
    );
    let payloads: Vec<Bytes> = serde_json::from_value(result["payloads"][LOCKED].clone()).unwrap();
    assert_eq!(payloads.len(), 4);
    assert_eq!(payloads[0], words(&[0x38df3532, u32::MAX]));
    assert_eq!(payloads[1][..4], words(&[0x38df3532]));
    let period = i32::from_le_bytes(payloads[1][4..].try_into().unwrap());
    let unix_to_reference_date = 978_307_200;
    assert!(
        (31..=61).contains(&(period - unix_to_reference_date)),
        "{period}"
    );
    assert_eq!(payloads[2], words(&[0x38df3532, 0]));
    assert_eq!(payloads[3], words(&[0x38df3532, u32::MAX]));
}
