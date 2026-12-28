use serde_json::{json, Value};
type Bytes = Vec<u8>;

const ME: u32 = 1000;
const GET: &str = "channels.getParticipant";
const EDIT_ADMIN: &str = "channels.editAdmin";
const INVITE: &str = "channels.inviteToChannel";
const TRUE: u32 = 0x997275b5;
const FALSE: u32 = 0xbc799737;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|word| word.to_le_bytes()).collect()
}
fn long(value: u32) -> Bytes {
    words(&[value, 0])
}
fn text(value: &str) -> Bytes {
    let mut data = vec![value.len() as u8];
    data.extend(value.as_bytes());
    data.resize((data.len() + 3) / 4 * 4, 0);
    data
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}
fn updates_with(chats: &[Bytes]) -> Bytes {
    join(&[
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(chats),
        words(&[0, 0]),
    ])
}
fn updates() -> Bytes {
    updates_with(&[])
}
fn channel(id: u32, hash: u32) -> Bytes {
    join(&[
        words(&[0x7ad15240, (1 << 8) | (1 << 13), 0]),
        long(id),
        long(hash),
        text("C"),
        words(&[0x37c1011c, 1]),
    ])
}
fn input_channel(id: u32, hash: u32) -> Bytes {
    join(&[words(&[0xf35aec28]), long(id), long(hash)])
}
fn peer_user(id: u32, hash: u32) -> Bytes {
    join(&[words(&[0xdde8a54c]), long(id), long(hash)])
}
fn input_user(id: u32, hash: u32) -> Bytes {
    join(&[words(&[0xf21158c6]), long(id), long(hash)])
}
fn get_participant(peer: Bytes) -> Bytes {
    join(&[words(&[0xa0ab6cc6]), input_channel(500, 77), peer])
}
fn edit_admin(user: Bytes, rights: u32, rank: Option<&str>) -> Bytes {
    let mut data = join(&[
        words(&[0x9a98ad68, rank.is_some() as u32]),
        input_channel(500, 77),
        user,
        words(&[0x5fb224d5, rights]),
    ]);
    if let Some(rank) = rank {
        data.extend(text(rank));
    }
    data
}
fn wrapped(participant: Bytes) -> Bytes {
    join(&[words(&[0xdfb80317]), participant, vector(&[]), vector(&[])])
}
fn member(user: u32, date: u32) -> Bytes {
    wrapped(join(&[words(&[0x1bd54456, 0]), long(user), words(&[date])]))
}
fn admin(user: u32, by: u32, date: u32, rights: u32) -> Bytes {
    wrapped(join(&[
        words(&[0x34c3bb53, 1]),
        long(user),
        long(by),
        words(&[date, 0x5fb224d5, rights]),
    ]))
}
fn creator(user: u32, rights: u32, rank: &str) -> Bytes {
    wrapped(join(&[
        words(&[0x2fe601d3, 1]),
        long(user),
        words(&[0x5fb224d5, rights]),
        text(rank),
    ]))
}
fn banned(user: u32, by: u32, date: u32, rights: u32, left: bool) -> Bytes {
    wrapped(join(&[
        words(&[0xd5f0ad91, left as u32, 0x59511722]),
        long(user),
        long(by),
        words(&[date, 0x9f120418, rights, 0]),
    ]))
}
fn bytes(value: &Bytes) -> Value {
    json!(value)
}
fn user(id: u32, hash: u32) -> Value {
    json!({"id": [0, id], "name": format!("u{id}"), "hash": hash})
}
fn seed() -> Value {
    json!(["seed", [
        {"id": [0, ME], "name": "me", "hash": 9},
        user(11, 22),
        {"id": [0, 12], "name": "bot", "hash": 23, "bot": true},
        {"id": [0, 13], "name": "nohash"},
        user(14, 24),
        {"id": [2, 500], "name": "C", "hash": 77},
        {"id": [2, 700], "name": "K", "hash": 88, "community": true},
        {"id": [1, 600], "name": "G"},
    ]])
}
fn counts(members: u32, admins: u32, banned: u32, kicked: u32, bots: &[u32]) -> Value {
    let bots: Vec<_> = bots.iter().map(|id| json!([0, id])).collect();
    json!(["cache", [2, 500], "channel",
        {"members": members, "admins": admins, "banned": banned, "kicked": kicked, "bots": bots}])
}
fn cached(members: u32, admins: u32, banned: u32, kicked: u32, bots: &[u32]) -> Value {
    let bots: Vec<_> = bots.iter().map(|id| json!([0, id])).collect();
    json!(["channel", members, admins, banned, kicked, bots, null, null])
}
fn read_cache() -> Value {
    json!(["readCache", [2, 500]])
}
fn rendered(participant: Value, user: u32, peers: &[u32], presences: &[u32]) -> Value {
    let peers: Vec<_> = peers.iter().map(|id| json!([0, id])).collect();
    let presences: Vec<_> = presences.iter().map(|id| json!([0, id])).collect();
    json!([participant, [0, user], peers, presences])
}
fn value_done(value: Value) -> Value {
    json!([value, "done"])
}
fn failed(error: &str) -> Value {
    json!([["error", error]])
}
fn observe(replies: Value, actions: Value, methods: &[&str]) -> Value {
    super::require_linked_backend();
    let input = json!({"replies": replies, "actions": actions, "methods": methods});
    crate::common::batch("linked-engine_channel_admin", &[input])[0].clone()
}
fn run(replies: Value, actions: Value, trace: Value, requests: Value) {
    let methods: Vec<&str> = requests
        .as_object()
        .unwrap()
        .keys()
        .map(String::as_str)
        .collect();
    assert_eq!(
        observe(replies, actions, &methods),
        json!({"trace": trace, "requests": requests})
    );
}
fn group_roster() -> Value {
    json!(["cache", [1, 600], "group", {"roster": [
        ["creator", [0, 1000]],
        ["member", [0, 11], [0, 1000], 5, "r"],
        ["admin", [0, 14], [0, 1000], 6, null],
    ]}])
}
fn roster(first: &str, second: &str) -> Value {
    json!([
        "group",
        [
            7,
            [
                ["creator", [0, ME], null],
                [first, [0, 11], [0, ME], 5, "r"],
                [second, [0, 14], [0, ME], 6, null],
            ]
        ],
        []
    ])
}
fn chat_admin(user: Bytes, value: u32) -> Bytes {
    join(&[words(&[0xa85bd1c2]), long(600), user, words(&[value])])
}

#[test]
fn fetching_a_participant_parses_every_constructor() {
    let ranked = wrapped(join(&[
        words(&[0x1bd54456, 5]),
        long(11),
        words(&[41, 99]),
        text("vip"),
    ]));
    let own = wrapped(join(&[
        words(&[0xa9478a1a, 0]),
        long(11),
        long(14),
        words(&[42]),
    ]));
    let left = wrapped(join(&[words(&[0x1b03f006, 0x59511722]), long(11)]));
    let replies = [
        ranked,
        creator(11, 3, "boss"),
        creator(11, 0, "x"),
        admin(11, 14, 43, 4096 + 8),
        own,
        left,
    ];
    let one = |value: Value| value_done(value);
    run(
        json!({(GET): replies.iter().map(bytes).chain([json!("USER_NOT_PARTICIPANT")]).collect::<Vec<_>>()}),
        json!([
            seed(),
            ["participant", [2, 500], [0, 11]],
            ["participant", [2, 500], [0, 11]],
            ["participant", [2, 500], [0, 11]],
            ["participant", [2, 500], [0, 11]],
            ["participant", [2, 500], [0, 11]],
            ["participant", [2, 500], [0, 11]],
            ["participant", [2, 500], [0, 11]],
            ["participant", [1, 600], [0, 11]],
            ["participant", [2, 500], [0, 13]],
            ["participant", [2, 501], [0, 11]],
        ]),
        json!([
            true,
            one(json!(["member", [0, 11], 41, null, null, "vip", 99])),
            one(json!(["creator", [0, 11], [3, [0, 11], true], "boss"])),
            one(json!(["creator", [0, 11], [0, [0, 11], true], "x"])),
            one(json!([
                "member",
                [0, 11],
                43,
                [8, [0, 14], true],
                null,
                null,
                null
            ])),
            one(json!(["member", [0, 11], 42, null, null, null, null])),
            one(json!(["member", [0, 11], 0, null, null, null, null])),
            one(json!(null)),
            one(json!(null)),
            one(json!(null)),
            one(json!(null)),
        ]),
        json!({(GET): vec![get_participant(peer_user(11, 22)); 7]}),
    );
}

#[test]
fn admin_rights_updates_keep_the_promoter_and_adjust_the_admin_count() {
    let rights = 1 | (1 << 4);
    run(
        json!({
            (GET): [
                json!("USER_NOT_PARTICIPANT"),
                bytes(&admin(11, 14, 70, 1)),
                bytes(&admin(11, 14, 70, 1)),
                bytes(&member(11, 40)),
                bytes(&creator(11, 1, "old")),
                bytes(&creator(11, 1, "old")),
                bytes(&member(11, 40)),
            ],
            (EDIT_ADMIN): vec![bytes(&updates()); 7],
        }),
        json!([
            seed(),
            counts(10, 2, 0, 0, &[]),
            ["admin", [2, 500], [0, 11], rights, "boss"],
            read_cache(),
            ["admin", [2, 500], [0, 11], 8, null],
            read_cache(),
            ["admin", [2, 500], [0, 11], null, null],
            read_cache(),
            ["admin", [2, 500], [0, 11], null, "m"],
            read_cache(),
            ["admin", [2, 500], [0, 11], 2, null],
            read_cache(),
            ["admin", [2, 500], [0, 11], null, null],
            read_cache(),
            ["cache", [2, 500], "channel", {"admins": 1}],
            ["admin", [2, 500], [0, 11], null, null],
            read_cache(),
        ]),
        json!([
            true,
            true,
            value_done(json!([
                null,
                rendered(
                    json!([
                        "member",
                        [0, 11],
                        "now",
                        [rights, [0, ME], true],
                        null,
                        "boss",
                        null
                    ]),
                    11,
                    &[11, ME],
                    &[]
                )
            ])),
            cached(10, 3, 0, 0, &[]),
            value_done(json!([
                ["member", [0, 11], 70, [1, [0, 14], true], null, null, null],
                rendered(
                    json!(["member", [0, 11], 70, [8, [0, 14], true], null, null, null]),
                    11,
                    &[11, 14],
                    &[]
                )
            ])),
            cached(10, 3, 0, 0, &[]),
            value_done(json!([
                ["member", [0, 11], 70, [1, [0, 14], true], null, null, null],
                rendered(
                    json!(["member", [0, 11], 70, null, null, null, null]),
                    11,
                    &[11],
                    &[]
                )
            ])),
            cached(10, 2, 0, 0, &[]),
            value_done(json!([
                ["member", [0, 11], 40, null, null, null, null],
                rendered(
                    json!(["member", [0, 11], 40, null, null, "m", null]),
                    11,
                    &[11],
                    &[]
                )
            ])),
            cached(10, 2, 0, 0, &[]),
            value_done(json!([
                ["creator", [0, 11], [1, [0, 11], true], "old"],
                rendered(
                    json!(["creator", [0, 11], [2, [0, ME], true], null]),
                    11,
                    &[11],
                    &[]
                )
            ])),
            cached(10, 2, 0, 0, &[]),
            value_done(json!([
                ["creator", [0, 11], [1, [0, 11], true], "old"],
                rendered(json!(["creator", [0, 11], null, null]), 11, &[11], &[])
            ])),
            cached(10, 1, 0, 0, &[]),
            true,
            value_done(json!([
                ["member", [0, 11], 40, null, null, null, null],
                rendered(
                    json!(["member", [0, 11], 40, null, null, null, null]),
                    11,
                    &[11],
                    &[]
                )
            ])),
            ["channel", null, 1, null, null, [], null, null],
        ]),
        json!({
            (GET): vec![get_participant(peer_user(11, 22)); 7],
            (EDIT_ADMIN): [
                edit_admin(input_user(11, 22), rights | 4096, Some("boss")),
                edit_admin(input_user(11, 22), 8 | 4096, None),
                edit_admin(input_user(11, 22), 0, None),
                edit_admin(input_user(11, 22), 0, Some("m")),
                edit_admin(input_user(11, 22), 2 | 4096, None),
                edit_admin(input_user(11, 22), 0, None),
                edit_admin(input_user(11, 22), 0, None),
            ],
        }),
    );
}

#[test]
fn admin_rights_refusals_map_to_typed_errors() {
    let cases = [
        (
            "USER_NOT_MUTUAL_CONTACT",
            "addMemberError(AddChannelMemberError.notMutualContact)",
        ),
        (
            "USER_PRIVACY_RESTRICTED",
            "addMemberError(AddChannelMemberError.restricted(nil))",
        ),
        (
            "USER_CHANNELS_TOO_MUCH",
            "addMemberError(AddChannelMemberError.tooMuchJoined)",
        ),
        (
            "USERS_TOO_MUCH",
            "addMemberError(AddChannelMemberError.limitExceeded)",
        ),
        (
            "BOTS_TOO_MUCH",
            "addMemberError(AddChannelMemberError.tooMuchBots)",
        ),
        (
            "BOT_GROUPS_BLOCKED",
            "addMemberError(AddChannelMemberError.botDoesntSupportGroups)",
        ),
        (
            "USER_KICKED",
            "addMemberError(AddChannelMemberError.kicked)",
        ),
        (
            "CHAT_ADMIN_BAN_REQUIRED",
            "addMemberError(AddChannelMemberError.kicked)",
        ),
        ("CHAT_ADMIN_INVITE_REQUIRED", "notMemberCannotInvite"),
        ("USER_BLOCKED", "userBlocked"),
        ("ADMINS_TOO_MUCH", "adminsTooMuch"),
        ("RANK_INVALID", "generic"),
    ];
    let mut actions = vec![seed()];
    let mut trace = vec![json!(true)];
    for (_, error) in cases {
        actions.push(json!(["admin", [2, 500], [0, 11], 1, null]));
        trace.push(failed(error));
    }
    actions.push(json!(["admin", [1, 600], [0, 11], 1, null]));
    actions.push(json!(["admin", [2, 500], [0, 13], 1, null]));
    trace.push(failed("generic"));
    trace.push(failed("generic"));
    run(
        json!({
            (GET): vec![json!("USER_NOT_PARTICIPANT"); cases.len()],
            (EDIT_ADMIN): (cases.map(|case| case.0)),
        }),
        json!(actions),
        json!(trace),
        json!({
            (GET): vec![get_participant(peer_user(11, 22)); cases.len()],
            (EDIT_ADMIN): vec![edit_admin(input_user(11, 22), 1 | 4096, None); cases.len()],
        }),
    );
}

#[test]
fn promoting_a_non_member_invites_first_and_counts_the_admin_twice() {
    let invited = join(&[words(&[0x7f5defa6]), updates(), vector(&[])]);
    let invite = join(&[
        words(&[0xc9e33d54]),
        input_channel(500, 77),
        vector(&[input_user(11, 22)]),
    ]);
    let output = observe(
        json!({
            (GET): ["USER_NOT_PARTICIPANT", "USER_NOT_PARTICIPANT"],
            (EDIT_ADMIN): [json!("USER_NOT_PARTICIPANT"), json!({"delay": 500, "ok": updates()})],
            (INVITE): [bytes(&invited)],
        }),
        json!([
            seed(),
            counts(10, 2, 0, 0, &[]),
            ["admin", [2, 500], [0, 11], 1, null],
            read_cache(),
        ]),
        &[GET, EDIT_ADMIN, INVITE],
    );
    let promoted = json!([
        null,
        rendered(
            json!([
                "member",
                [0, 11],
                "now",
                [1, [0, ME], true],
                null,
                null,
                null
            ]),
            11,
            &[11, ME],
            &[]
        )
    ]);
    assert_eq!(
        output,
        json!({
            "trace": [true, true, [promoted, promoted, "done"], cached(11, 4, 0, 0, &[])],
            "requests": {
                (GET): vec![get_participant(peer_user(11, 22)); 2],
                (EDIT_ADMIN): vec![edit_admin(input_user(11, 22), 1 | 4096, None); 2],
                (INVITE): [invite],
            },
        })
    );
}

#[test]
fn promoting_a_non_member_surfaces_invite_and_second_edit_failures() {
    let invited = join(&[words(&[0x7f5defa6]), updates(), vector(&[])]);
    let invite = join(&[
        words(&[0xc9e33d54]),
        input_channel(500, 77),
        vector(&[input_user(11, 22)]),
    ]);
    let output = observe(
        json!({
            (GET): vec!["USER_NOT_PARTICIPANT"; 4],
            (EDIT_ADMIN): ["USER_NOT_PARTICIPANT", "USER_NOT_PARTICIPANT", "USER_BLOCKED"],
            (INVITE): [json!("USERS_TOO_MUCH"), bytes(&invited)],
        }),
        json!([
            seed(),
            ["admin", [2, 500], [0, 11], 1, null],
            ["admin", [2, 500], [0, 11], 1, null],
        ]),
        &[GET, EDIT_ADMIN, INVITE],
    );
    let promoted = json!([
        null,
        rendered(
            json!([
                "member",
                [0, 11],
                "now",
                [1, [0, ME], true],
                null,
                null,
                null
            ]),
            11,
            &[11, ME],
            &[]
        )
    ]);
    assert_eq!(
        output["trace"][1],
        failed("addMemberError(AddChannelMemberError.limitExceeded)")
    );
    let mut second = output["trace"][2].as_array().unwrap().clone();
    assert_eq!(second.pop(), Some(json!(["error", "userBlocked"])));
    assert!(second.iter().all(|value| *value == promoted));
    assert_eq!(
        output["requests"],
        json!({
            (GET): vec![get_participant(peer_user(11, 22)); 4],
            (EDIT_ADMIN): vec![edit_admin(input_user(11, 22), 1 | 4096, None); 3],
            (INVITE): vec![invite; 2],
        })
    );
}

#[test]
fn community_admins_skip_the_participant_lookup_and_never_invite() {
    let community_edit = join(&[
        words(&[0x9a98ad68, 0]),
        input_channel(700, 88),
        input_user(11, 22),
        words(&[0x5fb224d5, 1 | 4096]),
    ]);
    run(
        json!({(EDIT_ADMIN): [json!("USER_NOT_PARTICIPANT"), bytes(&updates())]}),
        json!([
            seed(),
            ["admin", [2, 700], [0, 11], 1, null],
            ["admin", [2, 700], [0, 11], 1, null],
        ]),
        json!([
            true,
            failed("generic"),
            value_done(json!([
                null,
                rendered(
                    json!([
                        "member",
                        [0, 11],
                        "now",
                        [1, [0, ME], true],
                        null,
                        null,
                        null
                    ]),
                    11,
                    &[11, ME],
                    &[]
                )
            ])),
        ]),
        json!({(GET): [], (EDIT_ADMIN): [community_edit.clone(), community_edit]}),
    );
}

#[test]
fn basic_group_admins_are_promoted_and_demoted_in_the_cached_roster() {
    let method = "messages.editChatAdmin";
    run(
        json!({(method): [
            words(&[FALSE]), words(&[TRUE]), words(&[FALSE]), words(&[TRUE]), words(&[TRUE]),
            words(&[TRUE]),
        ]}),
        json!([
            seed(),
            group_roster(),
            ["addAdmin", [1, 600], [0, 11]],
            ["readCache", [1, 600]],
            ["addAdmin", [1, 600], [0, 11]],
            ["readCache", [1, 600]],
            ["removeAdmin", [1, 600], [0, 14]],
            ["readCache", [1, 600]],
            ["removeAdmin", [1, 600], [0, 14]],
            ["readCache", [1, 600]],
            ["removeAdmin", [1, 600], [0, 14]],
            ["addAdmin", [1, 600], [0, 11]],
            ["readCache", [1, 600]],
        ]),
        json!([
            true,
            true,
            value_done(json!("value")),
            roster("member", "admin"),
            value_done(json!("value")),
            roster("admin", "admin"),
            value_done(json!("value")),
            roster("admin", "admin"),
            value_done(json!("value")),
            roster("admin", "member"),
            value_done(json!("value")),
            value_done(json!("value")),
            roster("admin", "member"),
        ]),
        json!({(method): [
            chat_admin(input_user(11, 22), TRUE),
            chat_admin(input_user(11, 22), TRUE),
            chat_admin(input_user(14, 24), FALSE),
            chat_admin(input_user(14, 24), FALSE),
            chat_admin(input_user(14, 24), FALSE),
            chat_admin(input_user(11, 22), TRUE),
        ]}),
    );
}

#[test]
fn basic_group_admin_errors_and_the_add_then_promote_fallback() {
    let method = "messages.editChatAdmin";
    let add = "messages.addChatUser";
    let invited = join(&[words(&[0x7f5defa6]), updates(), vector(&[])]);
    let add_packet = join(&[
        words(&[0xcbc6d107]),
        long(600),
        input_user(11, 22),
        words(&[100]),
    ]);
    run(
        json!({
            (method): [
                json!("USER_NOT_PARTICIPANT"), bytes(&words(&[TRUE])),
                json!("USER_NOT_PARTICIPANT"), json!("CHAT_ADMIN_REQUIRED"),
                json!("USER_NOT_PARTICIPANT"), json!("USER_PRIVACY_RESTRICTED"),
                json!("ADMINS_TOO_MUCH"), json!("CHAT_ID_INVALID"), json!("CHAT_ID_INVALID"),
            ],
            (add): [bytes(&invited), bytes(&invited), json!("USERS_TOO_MUCH")],
        }),
        json!([
            seed(),
            group_roster(),
            ["addAdmin", [1, 600], [0, 11]],
            ["readCache", [1, 600]],
            ["addAdmin", [1, 600], [0, 11]],
            ["addAdmin", [1, 600], [0, 11]],
            ["addAdmin", [1, 600], [0, 11]],
            ["addAdmin", [1, 600], [0, 11]],
            ["addAdmin", [1, 600], [0, 11]],
            ["removeAdmin", [1, 600], [0, 14]],
            ["addAdmin", [2, 500], [0, 11]],
            ["addAdmin", [1, 600], [0, 13]],
            ["removeAdmin", [2, 500], [0, 11]],
            ["removeAdmin", [1, 600], [0, 13]],
        ]),
        json!([
            true,
            true,
            value_done(json!("value")),
            roster("admin", "admin"),
            failed("generic"),
            failed("addMemberError(AddGroupMemberError.groupFull)"),
            failed("addMemberError(AddGroupMemberError.privacy(nil))"),
            failed("adminsTooMuch"),
            failed("generic"),
            failed("generic"),
            failed("generic"),
            failed("generic"),
            failed("generic"),
            failed("generic"),
        ]),
        json!({
            (method): [
                chat_admin(input_user(11, 22), TRUE),
                chat_admin(input_user(11, 22), TRUE),
                chat_admin(input_user(11, 22), TRUE),
                chat_admin(input_user(11, 22), TRUE),
                chat_admin(input_user(11, 22), TRUE),
                chat_admin(input_user(11, 22), TRUE),
                chat_admin(input_user(11, 22), TRUE),
                chat_admin(input_user(11, 22), TRUE),
                chat_admin(input_user(14, 24), FALSE),
            ],
            (add): vec![add_packet; 3],
        }),
    );
}
