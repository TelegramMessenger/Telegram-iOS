use serde_json::{json, Value};

#[path = "codec_wire.rs"]
mod codec_wire;
use codec_wire::*;

const SUITE: &str = "linked-codec_downloads";

fn ask(steps: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, json!({ "steps": steps }))
}

fn file(id: i64) -> String {
    format!("telegram-local-file-{id}")
}

fn entry_id(message: i32, resource: &str) -> String {
    let mut out = vec![];
    out.extend_from_slice(&message.to_le_bytes());
    out.extend_from_slice(&0i32.to_le_bytes());
    out.extend_from_slice(&5i64.to_le_bytes());
    out.extend_from_slice(&(resource.len() as i32).to_le_bytes());
    out.extend_from_slice(resource.as_bytes());
    hex_of(&out)
}

fn stored(message: i32, resource: &str, time: i32, seen: bool) -> String {
    let peer = o("PeerId", vec![("iv", l(5))]);
    let id = o(
        "MessageId",
        vec![("peerId", peer), ("namespace", i(0)), ("id", i(message))],
    );
    root(
        "RecentDownloadItem",
        vec![
            ("messageId", id),
            ("resourceId", s(resource)),
            ("timestamp", i(time)),
            ("isSeen", b(seen)),
        ],
    )
}

fn entry(message: i32, resource: &str, time: i32, seen: bool) -> Value {
    json!([
        entry_id(message, resource),
        stored(message, resource, time, seen)
    ])
}

#[test]
fn download_items_are_marked_seen_one_by_one_or_all_at_once() {
    let junk = hex(&vec![("resourceId", i(1))]);
    let out = ask(json!([
        ["add", [[5, 1], "a", 10, false]],
        ["add", [[5, 2], "bb", 11, false]],
        ["add", [[5, 3], "c", 12, true]],
        ["entries"],
        ["seen", [[[5, 3], "c"], [[5, 9], "a"]]],
        ["entries"],
        ["junk", "07", junk],
        ["seen", [[[5, 1], "a"]]],
        ["entries"],
        ["junk", "07", junk],
        ["seenAll"],
        ["entries"],
        ["junk", "07", junk],
        ["seenAll"],
        ["entries"],
        ["clear"],
        ["entries"]
    ]));
    let untouched = json!([
        entry(3, "c", 12, true),
        entry(2, "bb", 11, false),
        entry(1, "a", 10, false)
    ]);
    let all_seen = [
        entry(3, "c", 12, true),
        entry(2, "bb", 11, true),
        entry(1, "a", 10, true),
    ];
    let mut with_junk = vec![json!(["07", junk])];
    with_junk.extend(all_seen.clone());
    assert_eq!(
        out,
        json!([
            true,
            true,
            true,
            untouched,
            true,
            untouched,
            true,
            true,
            [
                entry(3, "c", 12, true),
                entry(2, "bb", 11, false),
                entry(1, "a", 10, true)
            ],
            true,
            true,
            all_seen,
            true,
            true,
            with_junk,
            true,
            []
        ])
    );
}

#[test]
fn rendered_downloads_need_the_message_a_sized_resource_and_local_data() {
    let out = ask(json!([
        ["rendered"],
        ["message", [5, 1], 41, 7],
        ["message", [5, 2], 42, 7],
        ["message", [5, 3], 43, 9],
        ["message", [5, 5], 45],
        ["data", 41],
        ["data", 43],
        ["data", 45],
        ["add", [[5, 1], file(41), 10, false]],
        ["add", [[5, 2], file(42), 11, false]],
        ["add", [[5, 3], file(99), 12, false]],
        ["add", [[5, 4], file(41), 13, false]],
        ["add", [[5, 5], file(45), 15, false]],
        ["junk", "07", hex(&vec![("resourceId", i(1))])],
        ["rendered"],
        ["add", [[5, 3], file(43), 14, true]],
        ["rendered"]
    ]));
    let first = json!([1, 10, false, file(41), 7]);
    assert_eq!(
        out,
        json!([
            [],
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            [first],
            true,
            [[3, 14, true, file(43), 9], first]
        ])
    );
}

#[test]
fn download_items_compare_identity_time_and_state() {
    let base = json!([[5, 1], "a", 10, false, 3]);
    let out = ask(json!([
        ["message", [5, 1], 41],
        ["message", [5, 2], 42],
        [
            "compare",
            [
                base,
                base,
                [[5, 2], "a", 10, false, 3],
                [[5, 1], "b", 10, false, 3],
                [[5, 1], "a", 11, false, 3],
                [[5, 1], "a", 10, true, 3],
                [[5, 1], "a", 10, false, 4]
            ]
        ],
        ["versions", [5, 1]]
    ]));
    assert_eq!(
        out,
        json!([
            true,
            true,
            [
                ["1100001", "1100001", "0010000", "0001000", "0000100", "0000010", "1100001"],
                ["1100000", "1100000", "0010000", "0001000", "0000100", "0000010", "0000001"]
            ],
            [true, false, true]
        ])
    );
}
