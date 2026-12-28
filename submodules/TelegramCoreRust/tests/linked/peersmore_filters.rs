use serde_json::{json, Value};

type Bytes = Vec<u8>;

const GET: &str = "messages.getDialogFilters";
const UPDATE: &str = "messages.updateDialogFilter";
const ORDER: &str = "messages.updateDialogFiltersOrder";
const TAGS: &str = "messages.toggleDialogFilterTags";
const SUGGESTED: &str = "messages.getSuggestedDialogFilters";
const CHATS: &str = "messages.getChats";
const CHANNELS: &str = "channels.getChannels";
const DIALOGS: &str = "messages.getPeerDialogs";
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;
const GROUP: i64 = 1 << 32;
const CHANNEL: i64 = 2 << 32;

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
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}
fn input_self() -> Bytes {
    words(&[0x7da07ec9])
}
fn input_empty() -> Bytes {
    words(&[0x7f3b18ea])
}
fn input_user(id: i64) -> Bytes {
    join(&[words(&[0xdde8a54c]), long(id), long(id + 1000)])
}
fn input_chat(id: i64) -> Bytes {
    join(&[words(&[0x35a95cb9]), long(id)])
}
fn input_channel(id: i64) -> Bytes {
    join(&[words(&[0x27bcbbfc]), long(id), long(id + 2000)])
}
fn title(value: &str) -> Bytes {
    join(&[words(&[0x751f3146]), text(value), vector(&[])])
}
fn folder(flags: u32, id: u32, name: &str, include: &[Bytes], exclude: &[Bytes]) -> Bytes {
    join(&[
        words(&[0xaa472651, flags, id]),
        title(name),
        vector(&[]),
        vector(include),
        vector(exclude),
    ])
}
fn filters_reply(flags: u32, filters: &[Bytes]) -> Bytes {
    join(&[words(&[0x2ad93719, flags]), vector(filters)])
}
fn api_user(id: i64) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text("User"),
    ])
}
fn order(ids: &[u32]) -> Bytes {
    let mut data = words(&[0xc563c1e4, 0x1cb5c415, ids.len() as u32]);
    data.extend(words(ids));
    data
}
fn get_filters() -> Bytes {
    words(&[0xefd48c89])
}
fn update_folder(filter: Bytes, id: u32) -> Bytes {
    join(&[words(&[0x1ad4a04a, 1, id]), filter])
}
fn delete_folder(id: u32) -> Bytes {
    words(&[0x1ad4a04a, 0, id])
}

fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-peersmore_filters",
        &[json!({"replies": replies, "actions": actions})],
    )
    .remove(0)
}

fn local(id: u32, name: &str) -> Value {
    json!([id, name, 1, [31], []])
}
fn shown(id: u32, name: &str) -> Value {
    json!([id, name, 1, [31], [], []])
}
fn served(id: u32, name: &str) -> Bytes {
    folder(1, id, name, &[input_user(31)], &[])
}

#[test]
fn a_merge_keeps_local_edits_and_takes_server_additions_removals_and_order() {
    let out = run(
        json!({
            (GET): [filters_reply(0, &[
                served(4, "Four server"),
                served(2, "Two"),
                served(5, "Five"),
                served(6, "Six server"),
            ])],
            (UPDATE): [words(&[TRUE])]
        }),
        json!([
            ["seed", [api_user(31)], []],
            ["local", {
                "filters": [local(2, "Mine"), local(3, "Three"), local(4, "Four"), local(6, "Six")],
                "base": [local(2, "Two"), local(3, "Three"), local(4, "Four")]
            }],
            ["sync", "written", "swift"],
            ["state"]
        ]),
    );
    let merged = json!([
        shown(4, "Four server"),
        shown(2, "Mine"),
        shown(5, "Five"),
        shown(6, "Six server")
    ]);
    assert_eq!(
        out["results"],
        json!([true, {"filters": merged, "base": merged, "tags": false, "remoteTags": false}])
    );
    assert_eq!(out["requests"][GET], json!([get_filters()]));
    assert_eq!(
        out["requests"][UPDATE],
        json!([update_folder(served(2, "Mine"), 2)])
    );
}

#[test]
fn failed_deletion_reorder_and_tag_calls_leave_the_stored_base_for_a_retry() {
    let out = run(
        json!({
            (GET): [filters_reply(0, &[served(2, "Two"), served(3, "Three"), served(4, "Four")])],
            (UPDATE): ["FILTER_ID_INVALID"],
            (ORDER): ["ORDER_INVALID"],
            (TAGS): ["TAGS_INVALID"]
        }),
        json!([
            ["seed", [api_user(31)], []],
            ["local", {
                "filters": [local(4, "Four"), local(2, "Two")],
                "base": [local(2, "Two"), local(3, "Three"), local(4, "Four")],
                "tags": true,
                "remoteTags": false
            }],
            ["sync", "written", "swift"],
            ["state"]
        ]),
    );
    assert_eq!(
        out["results"],
        json!([true, {
            "filters": [shown(4, "Four"), shown(2, "Two")],
            "base": [shown(2, "Two"), shown(3, "Three"), shown(4, "Four")],
            "tags": true,
            "remoteTags": false
        }])
    );
    assert_eq!(out["requests"][UPDATE], json!([delete_folder(3)]));
    assert_eq!(out["requests"][ORDER], json!([order(&[4, 2])]));
    assert_eq!(out["requests"][TAGS], json!([words(&[0xfd2dda49, TRUE])]));
}

#[test]
fn answered_deletion_reorder_and_tag_calls_move_the_stored_base() {
    let out = run(
        json!({
            (GET): [filters_reply(1, &[served(2, "Two"), served(3, "Three"), served(4, "Four")])],
            (UPDATE): [words(&[TRUE])],
            (ORDER): [words(&[TRUE])],
            (TAGS): [words(&[TRUE])]
        }),
        json!([
            ["seed", [api_user(31)], []],
            ["local", {
                "filters": [local(4, "Four"), local(2, "Two")],
                "base": [local(2, "Two"), local(3, "Three"), local(4, "Four")],
                "tags": false,
                "remoteTags": true
            }],
            ["sync", "channel", "swift", 5],
            ["state"]
        ]),
    );
    let merged = json!([shown(4, "Four"), shown(2, "Two")]);
    assert_eq!(
        out["results"],
        json!([true, {"filters": merged, "base": merged, "tags": false, "remoteTags": false}])
    );
    assert_eq!(out["requests"][UPDATE], json!([delete_folder(3)]));
    assert_eq!(out["requests"][ORDER], json!([order(&[4, 2])]));
    assert_eq!(out["requests"][TAGS], json!([words(&[0xfd2dda49, FALSE])]));
}

#[test]
fn a_refused_folder_list_writes_nothing_and_a_transient_update_error_is_sent_again() {
    let out = run(
        json!({
            (GET): ["FILTERS_INVALID", filters_reply(0, &[served(2, "Two")])],
            (UPDATE): [{"code": 500, "error": "INTERNAL"}, words(&[TRUE])]
        }),
        json!([
            ["seed", [api_user(31)], []],
            ["local", {"filters": [local(2, "Mine")], "base": [local(2, "Two")]}],
            ["sync", "written", "swift"],
            ["state"],
            ["sync", "written", "swift"],
            ["state"]
        ]),
    );
    assert_eq!(
        out["results"],
        json!([
            true,
            {"filters": [shown(2, "Mine")], "base": [shown(2, "Two")], "tags": false, "remoteTags": null},
            true,
            {"filters": [shown(2, "Mine")], "base": [shown(2, "Mine")], "tags": false, "remoteTags": false}
        ])
    );
    assert_eq!(out["requests"][GET], json!([get_filters(), get_filters()]));
    let update = update_folder(served(2, "Mine"), 2);
    assert_eq!(out["requests"][UPDATE], json!([update, update]));
}

#[test]
fn server_filters_keep_only_addressable_peers_and_every_category_bit() {
    let chatlist = join(&[
        words(&[0x96537bd7, 0, 9]),
        title("Shared"),
        vector(&[
            input_self(),
            input_user(31),
            input_chat(41),
            input_channel(51),
        ]),
        vector(&[
            input_self(),
            input_chat(42),
            input_channel(52),
            input_user(32),
        ]),
    ]);
    let personal = join(&[
        words(&[0xaa472651, 31, 7]),
        title("All kinds"),
        vector(&[input_self(), input_chat(43)]),
        vector(&[
            input_self(),
            input_empty(),
            input_user(31),
            input_chat(41),
            input_channel(51),
        ]),
        vector(&[
            input_user(32),
            input_chat(42),
            input_channel(52),
            input_self(),
        ]),
    ]);
    let out = run(json!({}), json!([["parse", personal], ["parse", chatlist]]));
    assert_eq!(
        out["results"],
        json!([
            [
                [
                    7,
                    "All kinds",
                    31,
                    [GROUP + 43, 31, GROUP + 41, CHANNEL + 51],
                    [GROUP + 43],
                    [32, GROUP + 42, CHANNEL + 52]
                ],
                31
            ],
            [
                [
                    9,
                    "Shared",
                    0,
                    [31, GROUP + 41, CHANNEL + 51, GROUP + 42, CHANNEL + 52, 32],
                    [31, GROUP + 41, CHANNEL + 51],
                    []
                ],
                0
            ]
        ])
    );
}

#[test]
fn enabling_tags_colours_folders_and_queues_one_sync() {
    let out = run(
        json!({}),
        json!([
            ["local", {"filters": [local(2, "Two"), local(3, "Three")], "base": null}],
            ["watchInfo"],
            ["tags", false],
            ["tags", true],
            ["tags", true],
            ["local", {"filters": [local(2, "Two")], "base": null}],
            ["local", {"filters": [local(2, "Two")], "base": [local(2, "Two")]}],
            ["local", {"filters": [local(2, "Two")], "base": [local(2, "Old")]}],
            ["watched"]
        ]),
    );
    assert_eq!(
        out["results"],
        json!([
            [false, [[2, null], [3, null]], 0],
            [true, [[2, true], [3, true]], 1],
            [true, [[2, true], [3, true]], 1],
            [[[2, 3], false], [[2, 3], false], [[2], false], [[2], true]]
        ])
    );
}

#[test]
fn suggested_folders_are_stored_from_a_single_answer_and_kept_on_errors() {
    let suggested = vector(&[join(&[
        words(&[0x77744d4a]),
        served(2, "Unread"),
        text("New messages"),
    ])]);
    let out = run(
        json!({(SUGGESTED): [suggested, "SUGGESTIONS_INVALID"]}),
        json!([["suggested"], ["suggested"]]),
    );
    assert_eq!(out["results"][0][1], json!(["Unread/New messages"]));
    assert_eq!(out["results"][1][1], json!(["Unread/New messages"]));
    assert_eq!(out["results"][0][0], json!("answered(nextMillis: nil)"));
    assert_eq!(
        out["requests"][SUGGESTED],
        json!([words(&[0xa29cd42c]), words(&[0xa29cd42c])])
    );
}

fn api_group(id: i64, flags: u32) -> Bytes {
    join(&[
        words(&[0x41cbf256, flags]),
        long(id),
        text("Group"),
        words(&[0x37c1011c, 2, 1, 2]),
    ])
}
fn api_channel(id: i64, flags: u32) -> Bytes {
    join(&[
        words(&[0x7ad15240, (1 << 13) | flags, 0]),
        long(id),
        long(id + 2000),
        text("Channel"),
        words(&[0x37c1011c, 1]),
    ])
}
fn chats_slice(chats: &[Bytes]) -> Bytes {
    join(&[words(&[0x9cd81144, chats.len() as u32]), vector(chats)])
}
fn peer_chat(id: i64) -> Bytes {
    join(&[words(&[0x36c6019a]), long(id)])
}
fn peer_channel(id: i64) -> Bytes {
    join(&[words(&[0xa2a5371e]), long(id)])
}
fn dialog(peer: Bytes, top: u32, pts: Option<u32>) -> Bytes {
    let mut data = join(&[
        words(&[0xfc89f7f3, u32::from(pts.is_some())]),
        peer,
        words(&[top, top, top, 0, 0, 0, 0]),
        words(&[0x99622c0c, 0]),
    ]);
    if let Some(pts) = pts {
        data.extend(words(&[pts]));
    }
    data
}
fn dialog_replies() -> Value {
    let pinned = join(&[
        words(&[0xaa472651, 1, 2]),
        title("Pinned"),
        vector(&[
            input_self(),
            input_chat(41),
            input_chat(42),
            input_chat(43),
            input_channel(51),
            input_channel(52),
        ]),
        vector(&[]),
        vector(&[]),
    ]);
    let shared = join(&[
        words(&[0x96537bd7, 0, 3]),
        title("Shared"),
        vector(&[input_self(), input_chat(41)]),
        vector(&[]),
    ]);
    let chats = [
        api_group(41, 0),
        api_group(42, 1 << 2),
        api_group(43, 1 << 5),
        api_channel(51, (1 << 8) | (1 << 30)),
        api_channel(52, 1 << 5),
    ];
    let answer = join(&[
        words(&[0xa749f3e5, 0]),
        vector(&[
            dialog(peer_chat(41), 0, None),
            dialog(peer_chat(42), 0, None),
            dialog(peer_chat(43), 0, None),
            dialog(peer_channel(51), 30, Some(100)),
            dialog(peer_channel(52), 0, Some(200)),
        ]),
        vector(&[join(&[
            words(&[0xf901a47e, 0, 0, 30]),
            peer_channel(51),
            words(&[1000]),
            text("post"),
        ])]),
        vector(&chats),
        vector(&[]),
        words(&[0xa56c2a3e, 1, 0, 1, 1, 0]),
    ]);
    json!({
        (GET): [filters_reply(0, &[pinned, shared])],
        (CHATS): [chats_slice(&chats[..3])],
        (CHANNELS): [join(&[words(&[0x64ff9fd5]), vector(&chats[3..])])],
        (DIALOGS): [answer]
    })
}

#[test]
fn pinned_chats_without_a_list_entry_are_fetched_with_their_dialogs() {
    for (channels, writes) in [
        ("written", "swift"),
        ("written", "lean"),
        ("channel", "swift"),
    ] {
        let out = run(
            dialog_replies(),
            json!([
                ["sync", channels, writes],
                [
                    "chats",
                    [
                        GROUP + 41,
                        GROUP + 42,
                        GROUP + 43,
                        CHANNEL + 51,
                        CHANNEL + 52
                    ]
                ],
                ["message", CHANNEL + 51, 30]
            ]),
        );
        let pts = |value: u32| {
            if channels == "channel" {
                Value::Null
            } else {
                json!(value)
            }
        };
        assert_eq!(
            out["results"],
            json!([
                true,
                [
                    ["Group", true, null],
                    ["Group", false, null],
                    ["Group", false, null],
                    ["Channel", true, pts(100)],
                    ["Channel", true, pts(200)]
                ],
                ["post", 1]
            ]),
            "{channels} {writes}"
        );
        assert_eq!(
            out["requests"][CHATS],
            json!([join(&[
                words(&[0x49e9528f, 0x1cb5c415, 3]),
                long(41),
                long(42),
                long(43)
            ])])
        );
        let channel = |id: i64| join(&[words(&[0xf35aec28]), long(id), long(id + 2000)]);
        assert_eq!(
            out["requests"][CHANNELS],
            json!([join(&[
                words(&[0x0a7f6bbb]),
                vector(&[channel(51), channel(52)])
            ])])
        );
        let asked = |peer: Bytes| join(&[words(&[0xfcaafeb7]), peer]);
        assert_eq!(
            out["requests"][DIALOGS],
            json!([join(&[
                words(&[0xe470bcfd]),
                vector(&[
                    asked(input_chat(41)),
                    asked(input_chat(42)),
                    asked(input_chat(43)),
                    asked(input_channel(51)),
                    asked(input_channel(52)),
                ])
            ])])
        );
    }
}

#[test]
fn an_answered_reorder_leaves_the_stored_base_order_until_the_whole_sync_ends() {
    let out = run(
        json!({
            (GET): [filters_reply(0, &[served(2, "Two"), served(4, "Four")])],
            (ORDER): [words(&[TRUE])],
            (TAGS): []
        }),
        json!([
            ["seed", [api_user(31)], []],
            ["local", {
                "filters": [local(4, "Four"), local(2, "Two")],
                "base": [local(2, "Two"), local(4, "Four")],
                "tags": true,
                "remoteTags": false
            }],
            ["start", "written", "swift"],
            ["waitRequests", TAGS, 1],
            ["state"]
        ]),
    );
    assert_eq!(
        out["results"],
        json!([true, {
            "filters": [shown(4, "Four"), shown(2, "Two")],
            "base": [shown(2, "Two"), shown(4, "Four")],
            "tags": true,
            "remoteTags": false
        }])
    );
    assert_eq!(out["requests"][ORDER], json!([order(&[4, 2])]));
}
