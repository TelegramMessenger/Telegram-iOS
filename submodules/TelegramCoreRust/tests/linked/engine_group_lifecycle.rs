use serde_json::{json, Value};

type Bytes = Vec<u8>;
const CHAT: &str = "messages.createChat";
const MIGRATE: &str = "messages.migrateChat";
const CREATE: &str = "channels.createChannel";
const FORUM: &str = "channels.toggleForum";
const DELETE: &str = "channels.deleteChannel";
const GIGA: &str = "channels.convertToGigagroup";
const GROUPS: &str = "channels.getGroupsForDiscussion";
const LINK: &str = "channels.setDiscussionGroup";
const FULL: &str = "channels.getFullChannel";
const SELF: &str = "channels.getParticipant";
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;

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
fn updates(list: &[Bytes]) -> Bytes {
    join(&[
        words(&[0x74ae4240]),
        vector(list),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ])
}
fn created(peer: u32, id: i64) -> Bytes {
    join(&[
        words(&[0x1f2b0afd, 0x7a800e0a, 0, 1, peer]),
        long(id),
        words(&[100, 0x95e3fbef, 1, 1]),
    ])
}
fn group_message(id: i64) -> Bytes {
    created(0x36c6019a, id)
}
fn channel_message(id: i64) -> Bytes {
    created(0xa2a5371e, id)
}
fn invited(list: &[Bytes], missing: &[Bytes]) -> Bytes {
    join(&[words(&[0x7f5defa6]), updates(list), vector(missing)])
}
fn missing(flags: u32, id: i64) -> Bytes {
    join(&[words(&[0x628c9224, flags]), long(id)])
}
fn channel(id: u32, title: &str) -> Bytes {
    join(&[
        words(&[0x7ad15240, (1 << 8) | (1 << 13), 0, id, 0, id + 2000, 0]),
        text(title),
        words(&[0x37c1011c, 1]),
    ])
}
fn input_channel(id: i64) -> Bytes {
    join(&[words(&[0xf35aec28]), long(id), long(id + 100)])
}
fn empty_channel() -> Bytes {
    words(&[0xee8c1e86])
}
fn create_chat(users: &[i64], title: &str, ttl: u32) -> Bytes {
    let inputs: Vec<_> = users
        .iter()
        .map(|id| join(&[words(&[0xf21158c6]), long(*id), long(*id + 100)]))
        .collect();
    join(&[
        words(&[0x92ceddd4, 1]),
        vector(&inputs),
        text(title),
        words(&[ttl]),
    ])
}
fn create(flags: u32, title: &str, about: &str, ttl: Option<u32>) -> Bytes {
    let mut data = join(&[words(&[0x91006707, flags]), text(title), text(about)]);
    if let Some(ttl) = ttl {
        data.extend(words(&[ttl]));
    }
    data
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
fn person(id: i64) -> Value {
    json!({"id": u(id), "hash": id + 100, "name": format!("u{id}")})
}
fn chan(id: i64) -> Value {
    json!({"id": c(id), "hash": id + 100, "name": format!("c{id}")})
}
fn done(value: Value) -> Value {
    json!([value, "done"])
}
fn error(kind: &str) -> Value {
    json!([["error", kind]])
}
fn run(replies: Value, actions: Vec<(Value, Value)>, requests: Value) {
    super::require_linked_backend();
    let methods: Vec<_> = requests.as_object().unwrap().keys().collect();
    let (steps, trace): (Vec<_>, Vec<_>) = actions.into_iter().unzip();
    let input = json!({"replies": replies, "actions": steps, "methods": methods});
    assert_eq!(
        crate::common::batch("linked-engine_group_lifecycle", &[input])[0],
        json!({"trace": trace, "requests": requests})
    );
}

#[test]
fn basic_group_creation() {
    let seed = json!(["seed", [
        person(11),
        person(12),
        {"id": u(13)},
        {"id": g(21), "name": "New"}
    ]]);
    let success = invited(&[group_message(21)], &[missing(3, 11), missing(0, 99)]);
    let second = invited(&[group_message(21)], &[missing(2, 12)]);
    let make = |ids: Value, ttl: Value| json!(["createGroup", "New", ids, ttl]);
    run(
        json!({CHAT: [
            failure("USERS_TOO_FEW"),
            failure("CHAT_TITLE_EMPTY"),
            reply(success),
            reply(second),
            reply(invited(&[], &[]))
        ]}),
        vec![
            (seed, json!(true)),
            (make(json!([u(11), u(13)]), json!(null)), done(json!(null))),
            (make(json!([u(11), u(14)]), json!(null)), done(json!(null))),
            (make(json!([u(11)]), json!(null)), error("privacy")),
            (make(json!([u(11)]), json!(null)), error("generic")),
            (
                make(json!([u(11), u(12)]), json!(86400)),
                done(json!([g(21), [[u(11), true, true]]])),
            ),
            (
                make(json!([u(12)]), json!(null)),
                done(json!([g(21), [[u(12), false, true]]])),
            ),
            (make(json!([]), json!(null)), done(json!(null))),
        ],
        json!({CHAT: [
            create_chat(&[11], "New", 0),
            create_chat(&[11], "New", 0),
            create_chat(&[11, 12], "New", 86400),
            create_chat(&[12], "New", 0),
            create_chat(&[], "New", 0)
        ]}),
    );
}

#[test]
fn channel_creation() {
    let make = || json!(["createChannel", "News", "About"]);
    let supergroup = |title: &str, forum: bool, history: bool, ttl: Value| {
        json!(["createSupergroup", title, null, forum, history, ttl])
    };
    let made = || reply(updates(&[channel_message(61)]));
    run(
        json!({
            CREATE: [
                {"error": "FRESH_CHANGE_FORBIDDEN", "code": 406},
                failure("CHANNELS_TOO_MUCH"),
                failure("USER_RESTRICTED"),
                failure("CHAT_TITLE_EMPTY"),
                made(),
                reply(updates(&[])),
                made(),
                made(),
                reply(updates(&[channel_message(99)]))
            ],
            FORUM: [failure("CHAT_NOT_MODIFIED")]
        }),
        vec![
            (json!(["seed", [chan(61)]]), json!(true)),
            (make(), error("serverProvided(\"FRESH_CHANGE_FORBIDDEN\")")),
            (make(), error("tooMuchJoined")),
            (make(), error("restricted")),
            (make(), error("generic")),
            (json!(["putDisplayAs"]), json!(true)),
            (json!(["displayAs"]), json!(true)),
            (make(), done(c(61))),
            (json!(["displayAs"]), json!(false)),
            (make(), error("generic")),
            (supergroup("a *forum", false, true, json!(5)), done(c(61))),
            (supergroup("Talk", true, false, json!(null)), done(c(61))),
            (
                supergroup("Gone", false, false, json!(null)),
                error("generic"),
            ),
        ],
        json!({
            CREATE: [
                create(1, "News", "About", None),
                create(1, "News", "About", None),
                create(1, "News", "About", None),
                create(1, "News", "About", None),
                create(1, "News", "About", None),
                create(1, "News", "About", None),
                create(26, "a *forum", "", Some(5)),
                create(34, "Talk", "", None),
                create(2, "Gone", "", None)
            ],
            FORUM: [join(&[words(&[0xa2952b54]), input_channel(61), words(&[TRUE, TRUE, FALSE])])]
        }),
    );
}

#[test]
fn channel_deletion_and_gigagroup() {
    let seed = json!(["seed", [chan(61), {"id": g(20), "name": "G"}]]);
    let delete = |id: Value| json!(["delete", id]);
    let giga = |id: Value| json!(["gigagroup", id]);
    run(
        json!({
            DELETE: [reply(updates(&[])), failure("CHANNEL_PRIVATE")],
            GIGA: [reply(updates(&[])), failure("PARTICIPANTS_TOO_FEW")]
        }),
        vec![
            (seed, json!(true)),
            (delete(c(61)), json!(["done"])),
            (delete(c(61)), error("generic")),
            (delete(c(62)), error("generic")),
            (giga(c(61)), json!(["done"])),
            (giga(c(61)), error("generic")),
            (giga(g(20)), error("generic")),
            (giga(c(62)), error("generic")),
        ],
        json!({
            DELETE: [
                join(&[words(&[0xc0111fe3]), input_channel(61)]),
                join(&[words(&[0xc0111fe3]), input_channel(61)])
            ],
            GIGA: [
                join(&[words(&[0x0b290c69]), input_channel(61)]),
                join(&[words(&[0x0b290c69]), input_channel(61)])
            ]
        }),
    );
}

#[test]
fn supergroup_migration() {
    let seed = json!(["seed", [{"id": g(20), "name": "G"}, chan(60)]]);
    let convert = || json!(["convert", g(20)]);
    let request = join(&[words(&[0xa2875319]), long(20)]);
    run(
        json!({
            MIGRATE: [
                failure("CHANNELS_TOO_MUCH"),
                failure("CHAT_ID_INVALID"),
                reply(updates(&[group_message(20)])),
                reply(updates(&[group_message(20), channel_message(60)]))
            ],
            FULL: [failure("CHANNEL_PRIVATE")],
            SELF: [failure("USER_NOT_PARTICIPANT")]
        }),
        vec![
            (seed, json!(true)),
            (convert(), json!([[["error", "tooManyChannels"]], []])),
            (convert(), json!([[["error", "generic"]], []])),
            (convert(), json!([[["error", "generic"]], []])),
            (convert(), json!([[c(60), "done"], [c(60)]])),
        ],
        json!({
            MIGRATE: [request.clone(), request.clone(), request.clone(), request],
            FULL: [join(&[words(&[0x08736a09]), input_channel(60)])],
            SELF: [join(&[words(&[0xa0ab6cc6]), input_channel(60), words(&[0x7da07ec9])])]
        }),
    );
}

#[test]
fn discussion_group_candidates() {
    let full = join(&[words(&[0x64ff9fd5]), vector(&[channel(61, "A")])]);
    let slice = join(&[
        words(&[0x9cd81144, 9]),
        vector(&[channel(63, "C"), channel(62, "B")]),
    ]);
    let request = words(&[0xf5dad378]);
    run(
        json!({GROUPS: [reply(full), reply(slice), failure("FLOOD")]}),
        vec![
            (json!(["stored", c(61)]), json!(null)),
            (json!(["groups"]), done(json!([[c(61), "A"]]))),
            (json!(["stored", c(61)]), json!("A")),
            (json!(["groups"]), done(json!([[c(63), "C"], [c(62), "B"]]))),
            (json!(["groups"]), error("generic")),
        ],
        json!({GROUPS: [request.clone(), request.clone(), request]}),
    );
}

#[test]
fn discussion_group_links() {
    let seed = json!(["seed", [chan(70), chan(71)]]);
    let set = |a: Value, b: Value| json!(["discussion", a, b]);
    let linked = |id: i64, value: Value| (json!(["linked", c(id)]), json!(["known", value]));
    let link = |a: Bytes, b: Bytes| join(&[words(&[0x40582bb2]), a, b]);
    let both = || link(input_channel(70), input_channel(71));
    run(
        json!({LINK: [
            reply(words(&[TRUE])),
            failure("LINK_NOT_MODIFIED"),
            failure("MEGAGROUP_PREHISTORY_HIDDEN"),
            failure("CHAT_ADMIN_REQUIRED"),
            failure("CHANNEL_INVALID"),
            reply(words(&[FALSE])),
            reply(words(&[TRUE])),
            reply(words(&[TRUE]))
        ]}),
        vec![
            (seed, json!(true)),
            (json!(["link", c(70), c(72)]), json!(true)),
            (json!(["link", c(71), c(73)]), json!(true)),
            (set(c(70), c(71)), done(json!(true))),
            linked(70, c(71)),
            linked(71, c(70)),
            linked(72, json!(null)),
            linked(73, json!(null)),
            (json!(["link", c(72), c(70)]), json!(true)),
            (set(c(70), c(71)), done(json!(true))),
            linked(72, c(70)),
            (set(c(70), c(71)), error("groupHistoryIsCurrentlyPrivate")),
            (set(c(70), c(71)), error("hasNotPermissions")),
            (set(c(70), c(71)), error("generic")),
            (set(c(70), json!(null)), done(json!(false))),
            linked(70, c(71)),
            (set(c(70), json!(null)), done(json!(true))),
            linked(70, json!(null)),
            linked(71, json!(null)),
            (json!(["link", c(71), c(73)]), json!(true)),
            (json!(["link", c(73), c(71)]), json!(true)),
            (set(json!(null), c(71)), done(json!(true))),
            linked(71, json!(null)),
            linked(73, json!(null)),
        ],
        json!({LINK: [
            both(),
            both(),
            both(),
            both(),
            both(),
            link(input_channel(70), empty_channel()),
            link(input_channel(70), empty_channel()),
            link(empty_channel(), input_channel(71))
        ]}),
    );
}
