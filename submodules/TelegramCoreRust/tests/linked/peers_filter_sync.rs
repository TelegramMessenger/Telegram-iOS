use serde_json::{json, Value};

type Bytes = Vec<u8>;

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
fn input_user_peer(id: i64) -> Bytes {
    join(&[words(&[0xdde8a54c]), long(id), long(id + 1000)])
}
fn input_chat_peer(id: i64) -> Bytes {
    join(&[words(&[0x35a95cb9]), long(id)])
}
fn input_channel_peer(id: i64) -> Bytes {
    join(&[words(&[0x27bcbbfc]), long(id), long(id + 2000)])
}
fn input_channel(id: i64) -> Bytes {
    join(&[words(&[0xf35aec28]), long(id), long(id + 2000)])
}
fn input_user(id: i64) -> Bytes {
    join(&[words(&[0xf21158c6]), long(id), long(id + 1000)])
}
fn title(value: &str) -> Bytes {
    join(&[words(&[0x751f3146]), text(value), vector(&[])])
}
fn api_user(id: i64) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text("User"),
    ])
}
fn api_group(id: i64) -> Bytes {
    join(&[
        words(&[0x41cbf256, 0]),
        long(id),
        text("Group"),
        words(&[0x37c1011c, 2, 1, 2]),
    ])
}
fn api_forbidden_group(id: i64) -> Bytes {
    join(&[words(&[0x6592a1a7]), long(id), text("Gone")])
}
fn api_channel(id: i64) -> Bytes {
    join(&[
        words(&[0x7ad15240, (1 << 13) | (1 << 5), 0]),
        long(id),
        long(id + 2000),
        text("Channel"),
        words(&[0x37c1011c, 1]),
    ])
}
fn api_forbidden_channel(id: i64) -> Bytes {
    join(&[
        words(&[0x17d493d5, 1 << 5]),
        long(id),
        long(id + 2000),
        text("Gone"),
    ])
}
fn peer_user(id: i64) -> Bytes {
    join(&[words(&[0x59511722]), long(id)])
}
fn peer_chat(id: i64) -> Bytes {
    join(&[words(&[0x36c6019a]), long(id)])
}
fn peer_channel(id: i64) -> Bytes {
    join(&[words(&[0xa2a5371e]), long(id)])
}
fn settings(mute: Option<u32>) -> Bytes {
    match mute {
        Some(until) => words(&[0x99622c0c, 4, until]),
        None => words(&[0x99622c0c, 0]),
    }
}
fn dialog(flags: u32, peer: Bytes, counts: [u32; 7], notify: Bytes, tail: &[u32]) -> Bytes {
    join(&[
        words(&[0xfc89f7f3, flags]),
        peer,
        words(&counts),
        notify,
        words(tail),
    ])
}
fn message(id: u32, peer: Bytes, date: u32, value: &str) -> Bytes {
    join(&[
        words(&[0xf901a47e, 0, 0, id]),
        peer,
        words(&[date]),
        text(value),
    ])
}
fn filters_reply(filters: &[Bytes]) -> Bytes {
    join(&[words(&[0x2ad93719, 0]), vector(filters)])
}
fn server_filters() -> Bytes {
    let folder = join(&[
        words(&[
            0xaa472651,
            31 | (1 << 11) | (1 << 12) | (1 << 13) | (1 << 25) | (1 << 27) | (1 << 28),
            2,
        ]),
        title("Work"),
        text("A"),
        words(&[3]),
        vector(&[
            input_user_peer(32),
            input_chat_peer(41),
            input_channel_peer(9),
        ]),
        vector(&[
            input_user_peer(31),
            words(&[0x7f3b18ea]),
            input_user_peer(32),
            input_channel_peer(52),
        ]),
        vector(&[input_channel_peer(51), words(&[0x7da07ec9])]),
    ]);
    let shared = join(&[
        words(&[0x96537bd7, (1 << 25) | (1 << 26) | (1 << 27) | (1 << 28), 3]),
        title("Shared"),
        text("B"),
        words(&[5]),
        vector(&[
            input_user_peer(33),
            input_chat_peer(42),
            input_channel_peer(53),
        ]),
        vector(&[input_user_peer(31), words(&[0x7f3b18ea])]),
    ]);
    filters_reply(&[words(&[0x363293ae]), folder, shared])
}
fn later_filters() -> Bytes {
    let folder = join(&[
        words(&[0xaa472651, 0, 2]),
        title("Three"),
        vector(&[]),
        vector(&[
            input_user_peer(35),
            input_chat_peer(45),
            input_channel_peer(55),
        ]),
        vector(&[]),
    ]);
    filters_reply(&[words(&[0x363293ae]), folder])
}
fn peer_dialogs() -> Bytes {
    join(&[
        words(&[0xa749f3e5, 0]),
        vector(&[
            dialog(
                (1 << 4) | (1 << 5),
                peer_user(32),
                [10, 8, 9, 2, 1, 0, 0],
                settings(Some(2147483647)),
                &[1, 86400],
            ),
            dialog(0, peer_chat(41), [0; 7], settings(None), &[]),
            join(&[words(&[0xf78a0973, 0]), long(9), settings(Some(100))]),
            dialog(0, peer_chat(42), [0; 7], settings(None), &[]),
            dialog(
                1,
                peer_channel(53),
                [20, 20, 20, 0, 0, 0, 0],
                settings(None),
                &[500],
            ),
            dialog(0, peer_channel(54), [0; 7], settings(None), &[]),
        ]),
        vector(&[
            message(10, peer_user(32), 1000, "hi"),
            message(20, peer_channel(53), 2000, "post"),
        ]),
        vector(&[
            api_group(41),
            api_forbidden_group(42),
            api_channel(53),
            api_forbidden_channel(54),
        ]),
        vector(&[api_user(32), api_user(33)]),
        words(&[0xa56c2a3e, 1, 0, 1, 1, 0]),
    ])
}
fn record(
    kind: &str,
    inclusion: Value,
    group: Value,
    mute: Value,
    ttl: Value,
    read: Value,
    mentions: Value,
) -> Value {
    json!({"kind":kind,"inclusion":inclusion,"group":group,"mute":mute,"ttl":ttl,"read":read,"pts":null,"messages":[],"mentions":mentions})
}
fn folder(id: u32, name: &str, fields: Value) -> Value {
    let mut base = json!({"id":id,"title":name,"entities":0,"animations":true,"emoticon":null,"color":null,"shared":false,"links":false,
        "categories":0,"muted":false,"read":false,"archived":false,"include":[],"pinned":[],"exclude":[]});
    for (key, value) in fields.as_object().unwrap() {
        base[key] = value.clone();
    }
    base
}
fn summary(filters: Value) -> Value {
    json!({"filters":filters,"base":true,"tags":false,"remoteTags":false})
}

#[test]
fn folder_sync_resolves_referenced_peers_pushes_local_edits_and_restarts_superseded_runs() {
    super::require_linked_backend();
    let edits = json!({
        "2": {"title":"Work2","animations":true,"emoticon":null,"color":null,"categories":5,
            "include":[[2,9],[2,10],[3,61],[0,31],[0,99]],"pinned":[[2,9],[2,10]],"exclude":[[2,10],[0,98],[2,51]]},
        "3": {"title":"Shared2","include":[[0,33],[1,42],[2,10],[2,9],[0,31]],"pinned":[[0,33]]}
    });
    let actions = json!([
        ["info"],
        ["peers", [
            {"id":[0,31],"kind":"user"},
            {"id":[2,51],"kind":"broadcast"},
            {"id":[2,9],"kind":"community","collapsed":true},
            {"id":[2,10],"kind":"community","collapsed":false},
            {"id":[3,61],"kind":"secret"}
        ]],
        ["start"],
        ["waitRequests", "messages.getPeerDialogs", 1],
        ["waitSynced"],
        ["state"],
        ["peer", [0,31]],
        ["peer", [0,32]],
        ["peer", [1,41]],
        ["peer", [2,9]],
        ["peer", [1,42]],
        ["peer", [2,53]],
        ["peer", [2,54]],
        ["edit", edits],
        ["waitRequests", "messages.updateDialogFilter", 2],
        ["waitSynced"],
        ["state"],
        ["requestSync"],
        ["waitRequests", "messages.getDialogFilters", 3],
        ["waitSynced"],
        ["state"],
        ["peer", [0,35]],
        ["requestSync"],
        ["waitRequests", "messages.getDialogFilters", 4],
        ["requestSync"],
        ["waitRequests", "messages.getDialogFilters", 5],
        ["operations"],
        ["stop"],
        ["operations"],
        ["info"],
        ["generateId"],
        ["firstLaunch", 1, [7]],
        ["exclude", [[0,31],[0,32]], [0,31]]
    ]);
    let empty_users = "TEST_ERROR";
    let replies = json!({
        "messages.getSuggestedDialogFilters": [vector(&[])],
        "messages.getDialogFilters": [server_filters(), server_filters(), later_filters()],
        "users.getUsers": [vector(&[api_user(32), api_user(33)]), empty_users],
        "channels.getChannels": [
            join(&[words(&[0x9cd81144, 2]), vector(&[api_channel(52), api_channel(53)])]),
            "TEST_ERROR"
        ],
        "messages.getChats": [
            join(&[words(&[0x64ff9fd5]), vector(&[api_group(41), api_group(42)])]),
            "TEST_ERROR"
        ],
        "messages.getPeerDialogs": [peer_dialogs(), "TEST_ERROR"],
        "messages.updateDialogFilter": [words(&[0x997275b5]), words(&[0x997275b5])]
    });
    let methods = [
        "messages.getSuggestedDialogFilters",
        "messages.getDialogFilters",
        "users.getUsers",
        "channels.getChannels",
        "messages.getChats",
        "messages.getPeerDialogs",
        "messages.updateDialogFilter",
        "messages.updateDialogFiltersOrder",
        "messages.toggleDialogFilterTags",
    ];
    let output = crate::common::batch(
        "linked-peers_filter_sync",
        &[json!({"replies":replies,"actions":actions,"methods":methods})],
    )
    .remove(0);

    let work = folder(
        2,
        "Work",
        json!({"animations":false,"emoticon":"A","color":3,"categories":31,"muted":true,"read":true,"archived":true,
            "include":[[0,32],[1,41],[2,9],[0,31],[2,52]],"pinned":[[0,32],[1,41],[2,9]],"exclude":[[2,51]]}),
    );
    let shared = folder(
        3,
        "Shared",
        json!({"animations":false,"emoticon":"B","color":5,"shared":true,"links":true,
            "include":[[0,33],[1,42],[2,53],[0,31]],"pinned":[[0,33],[1,42],[2,53]]}),
    );
    let mut user32 = record(
        "user",
        json!([1, null]),
        json!(1),
        json!(["muted", 2147483647]),
        json!(["known", 86400]),
        json!([8, 9, 2]),
        json!(1),
    );
    user32["messages"] = json!([[10, "hi", null]]);
    let mut channel53 = record(
        "channel",
        json!([0, null]),
        json!(0),
        json!("default"),
        json!(["known", null]),
        json!([20, 20, 0]),
        json!(0),
    );
    channel53["pts"] = json!(500);
    channel53["messages"] = json!([[20, "post", 500]]);
    let edited_work = folder(
        2,
        "Work2",
        json!({"categories":5,"muted":true,"read":true,"archived":true,
            "include":[[2,9],[2,10],[3,61],[0,31],[0,99]],"pinned":[[2,9],[2,10]],"exclude":[[2,10],[0,98],[2,51]]}),
    );
    let mut edited_shared = shared.clone();
    edited_shared["title"] = json!("Shared2");
    edited_shared["include"] = json!([[0, 33], [1, 42], [2, 10], [2, 9], [0, 31]]);
    edited_shared["pinned"] = json!([[0, 33]]);
    let later = folder(2, "Three", json!({"include":[[0,35],[1,45],[3,61],[2,55]]}));
    let final_state = summary(json!(["all", later]));
    let expected = [
        json!([[], false, []]),
        json!(1),
        json!(true),
        summary(json!(["all", work, shared])),
        record(
            "user",
            Value::Null,
            Value::Null,
            Value::Null,
            Value::Null,
            Value::Null,
            Value::Null,
        ),
        user32,
        record(
            "group",
            json!([0, null]),
            json!(0),
            json!("default"),
            json!(["known", null]),
            json!([0, 0, 0]),
            json!(0),
        ),
        record(
            "community",
            Value::Null,
            Value::Null,
            json!(["muted", 100]),
            Value::Null,
            Value::Null,
            Value::Null,
        ),
        record(
            "group",
            Value::Null,
            Value::Null,
            json!("default"),
            json!(["known", null]),
            json!([0, 0, 0]),
            json!(0),
        ),
        channel53,
        record(
            "channel",
            Value::Null,
            Value::Null,
            json!("default"),
            json!(["known", null]),
            Value::Null,
            json!(0),
        ),
        json!([0, 2, 3]),
        json!(2),
        json!(true),
        summary(json!(["all", edited_work, edited_shared])),
        json!(3),
        json!(true),
        final_state.clone(),
        json!({"kind":null,"inclusion":null,"group":null,"mute":null,"ttl":null,"read":null,"pts":null,"messages":[],"mentions":null}),
        json!(4),
        json!(5),
        json!(1),
        json!(1),
        json!([[0, 2], true, [0, 2]]),
        json!([true, false]),
        final_state,
        json!([true, false, [[0, 32]], [[0, 31]]]),
    ];
    let trace = output["trace"].as_array().unwrap();
    for (index, value) in expected.iter().enumerate() {
        assert_eq!(&trace[index], value, "trace {index}");
    }
    assert_eq!(trace.len(), expected.len());

    let dialog_peer = |peer: Bytes| join(&[words(&[0xfcaafeb7]), peer]);
    let community_peer = join(&[words(&[0x69ef72c4]), input_channel(9)]);
    let peer_dialogs_request = |peers: &[Bytes]| join(&[words(&[0xe470bcfd]), vector(peers)]);
    let folder_request = join(&[
        words(&[0x1ad4a04a, 1, 2, 0xaa472651, 0x3805, 2]),
        title("Work2"),
        vector(&[input_channel_peer(9)]),
        vector(&[input_user_peer(31)]),
        vector(&[input_channel_peer(10), input_channel_peer(51)]),
    ]);
    let shared_request = join(&[
        words(&[0x1ad4a04a, 1, 3, 0x96537bd7, 0x1a000000, 3]),
        title("Shared2"),
        text("B"),
        words(&[5]),
        vector(&[input_user_peer(33)]),
        vector(&[
            input_chat_peer(42),
            input_channel_peer(9),
            input_user_peer(31),
        ]),
    ]);
    let get_chats = |ids: &[i64]| {
        let mut data = words(&[0x49e9528f, 0x1cb5c415, ids.len() as u32]);
        for id in ids {
            data.extend(long(*id));
        }
        data
    };
    assert_eq!(
        output["requests"],
        json!({
            "messages.getSuggestedDialogFilters": [words(&[0xa29cd42c])],
            "messages.getDialogFilters": vec![words(&[0xefd48c89]); 5],
            "users.getUsers": [
                join(&[words(&[0x0d91a548]), vector(&[input_user(32), input_user(33)])]),
                join(&[words(&[0x0d91a548]), vector(&[input_user(35)])])
            ],
            "channels.getChannels": [
                join(&[words(&[0x0a7f6bbb]), vector(&[input_channel(52), input_channel(53)])]),
                join(&[words(&[0x0a7f6bbb]), vector(&[input_channel(55)])])
            ],
            "messages.getChats": [get_chats(&[41, 42]), get_chats(&[45])],
            "messages.getPeerDialogs": [
                peer_dialogs_request(&[
                    dialog_peer(input_user_peer(32)),
                    dialog_peer(input_chat_peer(41)),
                    community_peer.clone(),
                    dialog_peer(input_user_peer(33)),
                    dialog_peer(input_chat_peer(42)),
                    dialog_peer(input_channel_peer(53)),
                ]),
                peer_dialogs_request(&[
                    community_peer.clone(),
                    dialog_peer(input_user_peer(33)),
                    dialog_peer(input_chat_peer(42)),
                ])
            ],
            "messages.updateDialogFilter": [folder_request, shared_request],
            "messages.updateDialogFiltersOrder": [],
            "messages.toggleDialogFilterTags": []
        })
    );
}
