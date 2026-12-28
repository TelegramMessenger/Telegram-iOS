use serde_json::{json, Value};

type Bytes = Vec<u8>;
const CHECK: &str = "messages.checkChatInvite";
const IMPORT: &str = "messages.importChatInvite";
const CALL: &str = "phone.getGroupCall";

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|n| n.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn text(s: &str) -> Bytes {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}
fn channel(id: u32, title: &str) -> Bytes {
    join(&[
        words(&[0x7ad15240, (1 << 8) | (1 << 13), 0, id, 0, id + 2000, 0]),
        text(title),
        words(&[0x37c1011c, 1]),
    ])
}
fn user(id: i64, name: &str) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ])
}
fn updates(chats: &[Bytes]) -> Bytes {
    join(&[
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(chats),
        words(&[7200, 0]),
    ])
}
fn group_call(call: Bytes) -> Bytes {
    join(&[
        words(&[0x9e727aad]),
        call,
        vector(&[]),
        text(""),
        vector(&[]),
        vector(&[]),
    ])
}
fn live_call(id: i64, members: u32) -> Bytes {
    join(&[
        words(&[0xefb2b617, 0]),
        long(id),
        long(id + 1),
        words(&[members, 5, 1]),
    ])
}
fn discarded_call(id: i64) -> Bytes {
    join(&[words(&[0x7780bcb4]), long(id), long(id + 1), words(&[60])])
}
fn hash_request(constructor: u32, hash: &str) -> Bytes {
    join(&[words(&[constructor]), text(hash)])
}

fn run(replies: Value, actions: Value, trace: Value, requests: Value) {
    super::require_linked_backend();
    let methods: Vec<_> = requests.as_object().unwrap().keys().collect();
    let input = json!({"replies": replies, "actions": actions, "methods": methods});
    assert_eq!(
        crate::common::batch("linked-engine_join_links", &[input])[0],
        json!({"trace": trace, "requests": requests})
    );
}

#[test]
fn invite_previews_decode_every_optional_field() {
    let full_flags = (1 << 0)
        | (1 << 1)
        | (1 << 2)
        | (1 << 3)
        | (1 << 4)
        | (1 << 5)
        | (1 << 6)
        | (1 << 7)
        | (1 << 8)
        | (1 << 9)
        | (1 << 10)
        | (1 << 11)
        | (1 << 12)
        | (1 << 13);
    let photo = join(&[
        words(&[0xfb197a65, 0]),
        long(70),
        long(71),
        text("r"),
        words(&[1000]),
        vector(&[join(&[
            words(&[0x75c78e60]),
            text("s"),
            words(&[90, 80, 1234]),
        ])]),
        words(&[2]),
    ]);
    let full = join(&[
        words(&[0x5c9d3702, full_flags]),
        text("Full"),
        text("About"),
        photo,
        words(&[42]),
        vector(&[user(5, "Ann")]),
        words(&[3]),
        words(&[0x05416d58, 2592000]),
        long(250),
        long(9001),
        words(&[0xf72e0ed9]),
        long(8),
        long(99),
        words(&[0x751f3146]),
        text("checked"),
        vector(&[]),
    ]);
    let minimal = join(&[
        words(&[0x5c9d3702, 0]),
        text("Small"),
        words(&[0x2331b22d]),
        long(0),
        words(&[2, 1]),
    ]);
    run(
        json!({CHECK: [full, minimal]}),
        json!([["info", "full"], ["info", "small"]]),
        json!([
            [[
                "invite",
                [true, true, true, true, true, true, true, true, true],
                "Full",
                "About",
                [90, 80],
                42,
                [[[0, 5], "Ann"]],
                3,
                [2592000, 250],
                9001,
                [[0, 8], 99, "checked"]
            ]],
            [[
                "invite",
                [false, false, false, false, false, false, false, false, false],
                "Small",
                null,
                null,
                2,
                null,
                1,
                null,
                null,
                null
            ]]
        ]),
        json!({CHECK: [hash_request(0x3eadb1bb, "full"), hash_request(0x3eadb1bb, "small")]}),
    );
}

#[test]
fn known_and_peekable_chats_are_stored_and_expired_links_are_invalid() {
    let already = join(&[words(&[0x5a686d7c]), channel(9, "Mine")]);
    let peek = join(&[
        words(&[0x61695cb0]),
        channel(10, "Look"),
        words(&[2000000000]),
    ]);
    let empty_already = join(&[words(&[0x5a686d7c, 0x29562865]), long(11)]);
    let empty_peek = join(&[words(&[0x61695cb0, 0x29562865]), long(11), words(&[5])]);
    run(
        json!({CHECK: [already, peek, empty_already, empty_peek, "INVITE_HASH_EXPIRED", "FLOOD_WAIT_3"]}),
        json!([
            ["info", "a"],
            ["stored", [2, 9]],
            ["info", "b"],
            ["stored", [2, 10]],
            ["info", "c"],
            ["info", "d"],
            ["info", "e"],
            ["info", "f"]
        ]),
        json!([
            [["joined", [[2, 9], "Mine"]]],
            "Mine",
            [["peek", [[2, 10], "Look"], 2000000000]],
            "Look",
            [["joined", [[1, 11], ""]]],
            [["peek", [[1, 11], ""], 5]],
            [["invalid"]],
            [["error", "flood"]]
        ]),
        json!({CHECK: (["a", "b", "c", "d", "e", "f"].map(|hash| hash_request(0x3eadb1bb, hash)))}),
    );
}

#[test]
fn joining_maps_refusals_and_returns_the_joined_chat_or_web_view() {
    let ok = join(&[words(&[0x445663a7]), updates(&[channel(12, "New")])]);
    let no_chat = join(&[words(&[0x445663a7]), updates(&[])]);
    let web = join(&[
        words(&[0x61ca29d3]),
        long(20),
        long(555),
        vector(&[user(20, "Gate")]),
    ]);
    let web_without_bot = join(&[words(&[0x61ca29d3]), long(21), long(556), vector(&[])]);
    let hashes = ["a", "b", "c", "d", "e", "f", "g", "h", "i"];
    run(
        json!({IMPORT: [
            "CHANNELS_TOO_MUCH",
            "USERS_TOO_MUCH",
            "INVITE_REQUEST_SENT",
            "FLOOD_WAIT_9",
            "INVITE_HASH_INVALID",
            ok,
            no_chat,
            web,
            web_without_bot
        ]}),
        json!([
            ["join", "a"],
            ["join", "b"],
            ["join", "c"],
            ["join", "d"],
            ["join", "e"],
            ["channel", [2, 12], "New"],
            ["join", "f"],
            ["join", "g"],
            ["join", "h"],
            ["join", "i"]
        ]),
        json!([
            [["error", "tooMuchJoined"]],
            [["error", "tooMuchUsers"]],
            [["error", "requestSent"]],
            [["error", "flood"]],
            [["error", "generic"]],
            null,
            [["joined", [[2, 12], "New"]]],
            [["joined", null]],
            [["webView", [[0, 20], "Gate"], null, 555, null]],
            [["error", "generic"]]
        ]),
        json!({IMPORT: (hashes.map(|hash| hash_request(0xde91436e, hash)))}),
    );
}

#[test]
fn call_links_and_invitations_report_the_live_call_or_why_not() {
    let by_slug = |slug: &str| join(&[words(&[0x041845db, 0xfe06823f]), text(slug), words(&[4])]);
    let by_message = |id: u32| words(&[0x041845db, 0x8c10603f, id, 4]);
    run(
        json!({CALL: [
            group_call(live_call(30, 7)),
            group_call(discarded_call(31)),
            "GROUPCALL_INVALID",
            group_call(live_call(32, 2)),
            group_call(discarded_call(33)),
            "GROUPCALL_INVALID"
        ]}),
        json!([
            ["call", "live"],
            ["call", "gone"],
            ["call", "bad"],
            ["invitation", [0, 5], 0, 44],
            ["invitation", [0, 5], 0, 45],
            ["invitation", [0, 5], 0, 46],
            ["invitation", [2, 5], 0, 47],
            ["invitation", [0, 5], 1, 48]
        ]),
        json!([
            [[["link", "live"], 30, 31, null, [], 7]],
            [["error", "generic"]],
            [["error", "generic"]],
            [[["message", [0, 5], 44], 32, 33, null, [], 2]],
            [["error", "doesNotExist"]],
            [["error", "generic"]],
            [["error", "generic"]],
            [["error", "generic"]]
        ]),
        json!({CALL: [
            by_slug("live"),
            by_slug("gone"),
            by_slug("bad"),
            by_message(44),
            by_message(45),
            by_message(46)
        ]}),
    );
}
