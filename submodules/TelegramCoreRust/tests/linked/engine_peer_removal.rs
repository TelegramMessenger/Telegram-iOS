use serde_json::{json, Value};

type Bytes = Vec<u8>;
const DELETE: &str = "messages.deleteChatUser";
const CREATOR: &str = "messages.getFutureChatCreatorAfterLeave";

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
fn user(id: i64, name: &str) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ])
}
fn updates() -> Bytes {
    words(&[
        0x74ae4240, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 7200, 0,
    ])
}
fn delete(chat: i64, id: i64, hash: i64) -> Bytes {
    join(&[
        words(&[0xa2185cab, 0]),
        long(chat),
        words(&[0xf21158c6]),
        long(id),
        long(hash),
    ])
}
fn reply(bytes: Bytes) -> Value {
    json!({"bytes": bytes})
}
fn failure(message: &str) -> Value {
    json!({"error": message})
}
fn u(id: i64) -> Value {
    json!([0, id])
}
fn g(id: i64) -> Value {
    json!([1, id])
}
fn c(id: i64) -> Value {
    json!([2, id])
}
fn s(id: i64) -> Value {
    json!([3, id])
}
fn person(id: i64) -> Value {
    json!({"id": u(id), "hash": id + 100, "name": format!("u{id}")})
}
fn done() -> Value {
    json!(["value", "done"])
}
fn generic() -> Value {
    json!([["error", "generic"]])
}
fn run(replies: Value, actions: Vec<(Value, Value)>, requests: Value) {
    super::require_linked_backend();
    let methods: Vec<_> = requests.as_object().unwrap().keys().collect();
    let (steps, trace): (Vec<_>, Vec<_>) = actions.into_iter().unzip();
    let input = json!({"replies": replies, "actions": steps, "methods": methods});
    assert_eq!(
        crate::common::batch("linked-engine_peer_removal", &[input])[0],
        json!({"trace": trace, "requests": requests})
    );
}

#[test]
fn group_member_removal() {
    let seed = json!(["seed", [
        {"id": g(20), "name": "G"},
        {"id": g(22), "name": "H"},
        person(11),
        {"id": u(12), "hash": 112, "bot": true},
        {"id": u(13)},
        {"id": c(30)}
    ]]);
    run(
        json!({DELETE: [
            reply(updates()),
            failure("USER_NOT_PARTICIPANT"),
            failure("CHAT_ADMIN_REQUIRED"),
            reply(updates())
        ]}),
        vec![
            (seed, json!(true)),
            (
                json!(["cache", g(20), [u(11), u(12), u(13)], [u(12)]]),
                json!(true),
            ),
            (json!(["cache", g(22), null, [u(12)]]), json!(true)),
            (json!(["removeMember", g(20), u(12)]), done()),
            (
                json!(["readCache", g(20)]),
                json!([[7, [u(11), u(13)]], []]),
            ),
            (json!(["removeMember", g(20), u(11)]), done()),
            (json!(["readCache", g(20)]), json!([[7, [u(13)]], []])),
            (json!(["removeMember", g(20), u(13)]), generic()),
            (json!(["readCache", g(20)]), json!([[7, [u(13)]], []])),
            (json!(["removeMember", g(20), u(14)]), generic()),
            (json!(["removeMember", g(20), c(30)]), generic()),
            (json!(["removeMember", g(21), u(11)]), generic()),
            (json!(["removeMember", g(22), u(12)]), done()),
            (json!(["readCache", g(22)]), json!([null, [u(12)]])),
        ],
        json!({DELETE: [
            delete(20, 12, 112),
            delete(20, 11, 111),
            delete(20, 13, 0),
            delete(22, 12, 112)
        ]}),
    );
}

fn cloud_state(inclusion: Value, removals: Value, messages: Value, cached: bool) -> Value {
    json!({
        "inclusion": inclusion,
        "interface": false,
        "messages": messages,
        "removals": removals,
        "recent": false,
        "cached": cached
    })
}

#[test]
fn chat_removal_by_peer_kind() {
    let seed = json!(["seed", [
        person(11),
        person(12),
        {"id": g(20), "name": "G"},
        {"id": c(30), "hash": 130, "name": "C", "news": true},
        {"id": s(40), "user": u(11)},
        {"id": c(31), "hash": 131, "name": "D"}
    ]]);
    let mut plain = cloud_state(
        json!("notIncluded"),
        json!([[c(31), false, false, 2]]),
        json!([1, 2]),
        false,
    );
    plain["news"] = json!(false);
    let mut channel = cloud_state(
        json!(["group", 0]),
        json!([[c(30), false, false, 2]]),
        json!([1, 2]),
        false,
    );
    channel["news"] = json!(false);
    let secret = json!({
        "inclusion": "notIncluded",
        "interface": false,
        "messages": [],
        "removals": [],
        "recent": false,
        "cached": true,
        "secretState": "terminated",
        "secretPeer": "terminated",
        "secretOps": [[true, true]]
    });
    let untouched = json!({
        "inclusion": ["group", 0],
        "interface": true,
        "messages": [1, 2],
        "removals": [],
        "recent": true,
        "cached": true,
        "news": true
    });
    run(
        json!({}),
        vec![
            (seed, json!(true)),
            (
                json!([
                    "filters",
                    [
                        [2, [u(11), c(30), u(12)], [u(11), s(40)], [g(20)]],
                        [3, [g(20)], [g(20)], [u(11), c(30)]]
                    ]
                ]),
                json!(true),
            ),
            (json!(["setup", c(31), 2]), json!(true)),
            (json!(["remove", c(31), false, false]), done()),
            (json!(["state", c(31)]), plain),
            (json!(["setup", u(11), 2]), json!(true)),
            (json!(["setup", g(20), 2]), json!(true)),
            (json!(["setup", c(30), 2]), json!(true)),
            (json!(["setup", s(40), 1]), json!(true)),
            (json!(["remove", u(11), true, false]), done()),
            (
                json!(["state", u(11)]),
                cloud_state(
                    json!("notIncluded"),
                    json!([[u(11), true, false, 2]]),
                    json!([]),
                    true,
                ),
            ),
            (json!(["state", c(30)]), untouched),
            (
                json!(["readFilters"]),
                json!([
                    [2, [c(30), u(12)], [s(40)], [g(20)]],
                    [3, [g(20)], [g(20)], [c(30)]]
                ]),
            ),
            (json!(["remove", g(20), false, true]), done()),
            (
                json!(["state", g(20)]),
                cloud_state(
                    json!("notIncluded"),
                    json!([[g(20), false, true, 2]]),
                    json!([]),
                    true,
                ),
            ),
            (json!(["remove", c(30), false, false]), done()),
            (json!(["state", c(30)]), channel),
            (json!(["setup", s(40), 1]), json!(true)),
            (json!(["remove", s(40), true, true]), done()),
            (json!(["state", s(40)]), secret.clone()),
            (json!(["remove", s(40), false, false]), done()),
            (json!(["state", s(40)]), secret),
            (
                json!(["readFilters"]),
                json!([[2, [u(12)], [s(40)], []], [3, [], [], []]]),
            ),
        ],
        json!({}),
    );
}

#[test]
fn future_creator_after_leave() {
    let seed = json!(["seed", [
        {"id": g(20), "name": "G"},
        {"id": c(30), "hash": 130}
    ]]);
    run(
        json!({CREATOR: [reply(user(51, "Next")), failure("CHAT_INVALID")]}),
        vec![
            (seed, json!(true)),
            (
                json!(["futureCreator", g(20)]),
                json!([[u(51), "Next"], "done"]),
            ),
            (json!(["futureCreator", c(30)]), json!([null, "done"])),
            (json!(["futureCreator", g(21)]), json!([null, "done"])),
        ],
        json!({CREATOR: [
            join(&[words(&[0x3b7d0ea6, 0x35a95cb9]), long(20)]),
            join(&[words(&[0x3b7d0ea6, 0x27bcbbfc]), long(30), long(130)])
        ]}),
    );
}

fn limits() -> Value {
    json!(["config", {
        "dialogs_pinned_limit_default": 2,
        "dialogs_pinned_limit_premium": 3,
        "dialogs_folder_pinned_limit_default": 1,
        "dialog_filters_chats_limit_default": 2
    }])
}
fn pin(group: i32, id: Value, result: Value) -> (Value, Value) {
    (
        json!(["pin", ["group", group], id]),
        json!([result, "done"]),
    )
}
fn limit(count: i32, max: i32) -> Value {
    json!(["limit", count, max])
}

#[test]
fn pinned_chats_in_lists() {
    let seed = json!(["seed", [
        person(11),
        person(12),
        person(13),
        person(14),
        {"id": s(40), "user": u(11)},
        {"id": c(60), "community": true},
        {"id": c(61), "community": true, "collapsed": true}
    ]]);
    let premium = json!(["seed", [{"id": u(1000), "premium": true}]]);
    let pinned =
        |group: i32, ids: Value| (json!(["pinned", ["group", group]]), json!([ids, "done"]));
    let reorder = |group: i32, ids: Value, changed: bool| {
        (
            json!(["reorder", ["group", group], ids]),
            json!([changed, "done"]),
        )
    };
    let ok = || json!("done");
    run(
        json!({}),
        vec![
            (seed, json!(true)),
            (limits(), json!(true)),
            pin(0, u(11), ok()),
            pin(0, u(12), ok()),
            pin(0, u(13), limit(2, 2)),
            pin(0, s(40), ok()),
            pin(0, c(60), ok()),
            pin(0, c(61), limit(2, 2)),
            pin(0, u(11), ok()),
            pin(0, c(61), ok()),
            pinned(0, json!([c(61), s(40), u(12)])),
            (json!(["pinOps", 0]), json!([[]])),
            reorder(0, json!([c(61), s(40), u(12)]), false),
            reorder(0, json!([u(12), c(61), s(40)]), true),
            pinned(0, json!([u(12), c(61), s(40)])),
            (json!(["pinOps", 0]), json!([[]])),
            (json!(["pinOps", 1]), json!([])),
            pin(1, u(11), ok()),
            pin(1, u(12), limit(1, 1)),
            pinned(1, json!([u(11)])),
            (json!(["pinOps", 1]), json!([[]])),
            (premium, json!(true)),
            pin(0, u(13), ok()),
            pin(0, u(14), limit(3, 3)),
            pinned(0, json!([u(13), u(12), c(61), s(40)])),
        ],
        json!({}),
    );
}

#[test]
fn pinned_chats_in_folders() {
    let seed = json!(["seed", [
        person(11),
        person(12),
        person(13),
        {"id": s(40), "user": u(11)}
    ]]);
    let pin = |folder: i32, id: Value, result: Value| {
        (
            json!(["pin", ["filter", folder], id]),
            json!([result, "done"]),
        )
    };
    let pinned =
        |folder: i32, ids: Value| (json!(["pinned", ["filter", folder]]), json!([ids, "done"]));
    let reorder = |folder: i32, ids: Value, changed: bool| {
        (
            json!(["reorder", ["filter", folder], ids]),
            json!([changed, "done"]),
        )
    };
    let filters = |folder: Value| {
        (
            json!(["readFilters"]),
            json!([folder, [3, [u(12)], [u(12)], []]]),
        )
    };
    let ok = || json!("done");
    run(
        json!({}),
        vec![
            (seed, json!(true)),
            (limits(), json!(true)),
            (
                json!(["filters", [[2, [u(11)], [], []], [3, [u(12)], [u(12)], []]]]),
                json!(true),
            ),
            pin(2, u(12), ok()),
            filters(json!([2, [u(12), u(11)], [u(12)], []])),
            pin(2, u(13), limit(3, 2)),
            filters(json!([2, [u(12), u(11)], [u(12)], []])),
            pin(2, s(40), ok()),
            pin(2, u(11), ok()),
            filters(json!([2, [u(12), u(11)], [u(11), s(40), u(12)], []])),
            pin(2, u(12), ok()),
            pin(9, u(13), ok()),
            filters(json!([2, [u(12), u(11)], [u(11), s(40)], []])),
            pinned(2, json!([u(11), s(40)])),
            pinned(9, json!([])),
            reorder(2, json!([u(11), s(40)]), false),
            reorder(2, json!([s(40), u(11)]), true),
            pinned(2, json!([s(40), u(11)])),
            reorder(2, json!([s(40)]), true),
            pinned(2, json!([s(40), u(11)])),
            reorder(9, json!([s(40)]), false),
        ],
        json!({}),
    );
}
