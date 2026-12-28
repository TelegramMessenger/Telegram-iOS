use serde_json::{json, Value};

fn run(kind: &str, steps: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-statemore_outbox",
        &[json!({"kind": kind, "steps": steps})],
    )
    .into_iter()
    .next()
    .expect("no output")
}

fn sent(requests: &[(&str, &[&str])]) -> Value {
    json!(requests)
}

fn reached(requests: &[(&str, &[&str])]) -> Value {
    json!([true, requests])
}

fn head_of_one_list(kind: &str, change: (&str, &str), fetch: (&str, &str), logs: [Value; 4]) {
    let output = run(
        kind,
        json!([
            ["add", 1],
            ["start"],
            ["await", 1],
            ["log"],
            ["add", 2],
            ["log"],
            ["removeFirst"],
            ["await", 2],
            ["log"],
            ["stop"],
            ["add", 3],
            ["settle", 1],
            ["log"]
        ]),
    );
    let both: &[(&str, &[&str])] = &[(change.0, &[change.1]), (fetch.0, &[fetch.1])];
    let [first, second, third, last] = logs;
    assert_eq!(
        output,
        json!([
            reached(&[(change.0, &[change.1])]),
            first,
            second,
            reached(both),
            third,
            sent(both),
            last
        ])
    );
}

fn saved_list_logs() -> [Value; 4] {
    [
        json!(["remove:1", "sync"]),
        json!(["remove:1", "sync", "remove:2", "sync"]),
        json!(["sync", "remove:2", "sync"]),
        json!(["remove:2", "sync", "remove:3", "sync"]),
    ]
}

#[test]
fn saved_media_lists_send_one_change_at_a_time_and_only_collapse_a_leading_sync() {
    head_of_one_list(
        "savedStickers",
        (
            "messages.faveSticker",
            "5bc5ffb975b5bf1a0100000000000000050000000000000000000000b5757299",
        ),
        ("messages.getFavedStickers", "a9aaf1040000000000000000"),
        saved_list_logs(),
    );
    head_of_one_list(
        "savedGifs",
        (
            "messages.saveGif",
            "cb307a3275b5bf1a0100000000000000050000000000000000000000b5757299",
        ),
        ("messages.getSavedGifs", "3596f05c0000000000000000"),
        saved_list_logs(),
    );
    head_of_one_list(
        "recent",
        (
            "messages.saveRecentSticker",
            "f81827390000000075b5bf1a0100000000000000050000000000000000000000b5757299",
        ),
        (
            "messages.getRecentStickers",
            "3b40a99d000000000000000000000000",
        ),
        saved_list_logs(),
    );
}

#[test]
fn consumed_contents_are_reported_in_log_order() {
    let method = "messages.readMessageContents";
    let one = "773fa73615c4b51c0100000001000000";
    let two = "773fa73615c4b51c0100000002000000";
    let output = run(
        "consume",
        json!([
            ["add", 1],
            ["start"],
            ["await", 1],
            ["log"],
            ["add", 2],
            ["log"],
            ["removeFirst"],
            ["await", 2],
            ["log"],
            ["stop"],
            ["add", 3],
            ["settle", 1],
            ["log"]
        ]),
    );
    assert_eq!(
        output,
        json!([
            reached(&[(method, &[one])]),
            ["messages:1"],
            ["messages:1", "messages:2"],
            reached(&[(method, &[one, two])]),
            ["messages:2"],
            sent(&[(method, &[one, two])]),
            ["messages:2", "messages:3"]
        ])
    );
}

fn independent_entries(kind: &str, method: &str, payloads: [&str; 2], logs: [Value; 4]) {
    let output = run(
        kind,
        json!([
            ["add", 1],
            ["start"],
            ["await", 1],
            ["log"],
            ["add", 2],
            ["await", 2],
            ["log"],
            ["removeFirst"],
            ["log"],
            ["stop"],
            ["add", 3],
            ["settle", 1],
            ["log"]
        ]),
    );
    let [first, second, third, last] = logs;
    assert_eq!(
        output,
        json!([
            reached(&[(method, &payloads[..1])]),
            first,
            reached(&[(method, &payloads[..])]),
            second,
            third,
            sent(&[(method, &payloads[..])]),
            last
        ])
    );
}

fn unseen_logs() -> [Value; 4] {
    [
        json!(["peer:7:1"]),
        json!(["peer:7:1", "peer:8:2"]),
        json!(["peer:8:2"]),
        json!(["peer:8:3"]),
    ]
}

#[test]
fn entries_of_different_keys_are_sent_side_by_side() {
    independent_entries(
        "keywords",
        "messages.getEmojiKeywords",
        ["62e0a03502656e00", "62e0a03502727500"],
        [
            json!(["language:en"]),
            json!(["language:en", "language:ru"]),
            json!(["language:ru"]),
            json!(["language:ru"]),
        ],
    );
    independent_entries(
        "peerStories",
        "stories.getPeerStories",
        [
            "50da4a2c4ca5e8dd07000000000000004d00000000000000",
            "50da4a2c4ca5e8dd08000000000000004d00000000000000",
        ],
        [
            json!(["peer:7"]),
            json!(["peer:7", "peer:8"]),
            json!(["peer:8"]),
            json!(["peer:8"]),
        ],
    );
    independent_entries(
        "mentions",
        "messages.readMentions",
        [
            "4dbfe536000000004ca5e8dd07000000000000004d00000000000000",
            "4dbfe536000000004ca5e8dd08000000000000004d00000000000000",
        ],
        unseen_logs(),
    );
    independent_entries(
        "reactions",
        "messages.readReactions",
        [
            "934fc49e000000004ca5e8dd07000000000000004d00000000000000",
            "934fc49e000000004ca5e8dd08000000000000004d00000000000000",
        ],
        unseen_logs(),
    );
    independent_entries(
        "polls",
        "messages.readPollVotes",
        [
            "d8b42017000000004ca5e8dd07000000000000004d00000000000000",
            "d8b42017000000004ca5e8dd08000000000000004d00000000000000",
        ],
        unseen_logs(),
    );
}

#[test]
fn a_newer_entry_replaces_the_one_in_flight() {
    let method = "stories.readStories";
    let stories = [
        "c8da56a54ca5e8dd07000000000000004d0000000000000001000000",
        "c8da56a54ca5e8dd07000000000000004d0000000000000002000000",
        "c8da56a54ca5e8dd07000000000000004d0000000000000003000000",
    ];
    let steps = json!([
        ["add", 1],
        ["start"],
        ["await", 1],
        ["log"],
        ["add", 2],
        ["log"],
        ["await", 2],
        ["removeFirst"],
        ["log"],
        ["stop"],
        ["add", 3],
        ["settle", 1],
        ["log"]
    ]);
    assert_eq!(
        run("viewStories", steps.clone()),
        json!([
            reached(&[(method, &stories[..1])]),
            ["story:7:1"],
            ["story:7:2"],
            reached(&[(method, &stories[..2])]),
            [],
            sent(&[(method, &stories[..])]),
            ["story:7:3"]
        ])
    );

    let method = "messages.readFeaturedStickers";
    let pack = "2681115b15c4b51c010000000100000000000000";
    assert_eq!(
        run(
            "featured",
            json!([
                ["add", 1],
                ["start"],
                ["await", 1],
                ["log"],
                ["add", 1],
                ["log"],
                ["await", 2],
                ["removeFirst"],
                ["log"],
                ["stop"],
                ["add", 3],
                ["settle", 1],
                ["log"]
            ])
        ),
        json!([
            reached(&[(method, &[pack])]),
            ["packs:1"],
            ["packs:1"],
            reached(&[(method, &[pack, pack])]),
            [],
            sent(&[(method, &[pack, pack])]),
            ["packs:3"]
        ])
    );
    assert_eq!(
        run("featured", json!([["add", 1], ["add", 2], ["log"]])),
        json!([["packs:1,2"]])
    );
}

#[test]
fn pinned_chats_are_pulled_two_seconds_late_and_replaced_by_a_newer_entry() {
    let method = "messages.getPinnedDialogs";
    let pull = "f24db9d600000000";
    let output = run(
        "pinned",
        json!([
            ["add", 1],
            ["start"],
            ["await", 1],
            ["log"],
            ["add", 2],
            ["log"],
            ["await", 2],
            ["removeFirst"],
            ["drained", 0],
            ["log"],
            ["stop"],
            ["add", 3],
            ["settle", 3],
            ["log"]
        ]),
    );
    assert_eq!(
        output,
        json!([
            reached(&[(method, &[pull])]),
            ["pinned:0"],
            ["pinned:0"],
            reached(&[(method, &[pull, pull])]),
            true,
            [],
            sent(&[(method, &[pull, pull])]),
            ["pinned:0"]
        ])
    );
}
