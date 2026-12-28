use serde_json::{json, Value};
type Bytes = Vec<u8>;

const ME: u32 = 1000;
const GET: &str = "channels.getParticipant";
const BAN: &str = "channels.editBanned";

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
fn peer_channel(id: u32, hash: u32) -> Bytes {
    join(&[words(&[0x27bcbbfc]), long(id), long(hash)])
}
fn peer_chat(id: u32) -> Bytes {
    join(&[words(&[0x35a95cb9]), long(id)])
}
fn input_user(id: u32, hash: u32) -> Bytes {
    join(&[words(&[0xf21158c6]), long(id), long(hash)])
}
fn get_participant(peer: Bytes) -> Bytes {
    join(&[words(&[0xa0ab6cc6]), input_channel(500, 77), peer])
}
fn edit_banned(peer: Bytes, flags: u32, until: u32) -> Bytes {
    join(&[
        words(&[0x96e6cd81]),
        input_channel(500, 77),
        peer,
        words(&[0x9f120418, flags, until]),
    ])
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
fn done() -> Value {
    json!(["done"])
}
fn failed(error: &str) -> Value {
    json!([["error", error]])
}
fn observe(replies: Value, actions: Value, methods: &[&str]) -> Value {
    super::require_linked_backend();
    let input = json!({"replies": replies, "actions": actions, "methods": methods});
    crate::common::batch("linked-engine_channel_members", &[input])[0].clone()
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

#[test]
fn restricting_kicking_and_unbanning_a_bot_member_moves_the_cached_counts() {
    let bot = || peer_user(12, 23);
    run(
        json!({
            (GET): ([member(12, 50), banned(12, 11, 60, 8, false), banned(12, 11, 60, 1, true)].map(|r| bytes(&r))),
            (BAN): ([updates(), updates(), updates()].map(|r| bytes(&r))),
        }),
        json!([
            seed(),
            ["presence", [0, 12]],
            counts(10, 2, 3, 1, &[12, 14]),
            ["ban", [2, 500], [0, 12], 12, 100],
            read_cache(),
            ["ban", [2, 500], [0, 12], 1, 0],
            read_cache(),
            ["ban", [2, 500], [0, 12], null, 0],
            read_cache(),
        ]),
        json!([
            true,
            true,
            true,
            value_done(json!([
                ["member", [0, 12], 50, null, null, null, null],
                rendered(
                    json!([
                        "member",
                        [0, 12],
                        50,
                        null,
                        [12, 100, [0, ME], "now", true],
                        null,
                        null
                    ]),
                    12,
                    &[12, ME],
                    &[12]
                ),
                true
            ])),
            cached(10, 2, 4, 1, &[12, 14]),
            value_done(json!([
                [
                    "member",
                    [0, 12],
                    60,
                    null,
                    [8, 0, [0, 11], 60, true],
                    null,
                    null
                ],
                rendered(
                    json!([
                        "member",
                        [0, 12],
                        60,
                        null,
                        [1, 0, [0, 11], 60, true],
                        null,
                        null
                    ]),
                    12,
                    &[11, 12],
                    &[12]
                ),
                false
            ])),
            cached(9, 2, 3, 2, &[14]),
            value_done(json!([
                [
                    "member",
                    [0, 12],
                    60,
                    null,
                    [1, 0, [0, 11], 60, false],
                    null,
                    null
                ],
                rendered(
                    json!(["member", [0, 12], 60, null, null, null, null]),
                    12,
                    &[12],
                    &[12]
                ),
                false
            ])),
            cached(9, 2, 3, 1, &[14]),
        ]),
        json!({
            (GET): [get_participant(bot()), get_participant(bot()), get_participant(bot())],
            (BAN): [edit_banned(bot(), 8, 100), edit_banned(bot(), 1, 0), edit_banned(bot(), 0, 0)],
        }),
    );
}

#[test]
fn banning_admins_and_unknown_members_and_skipping_unresolvable_peers() {
    run(
        json!({
            (GET): [json!("USER_NOT_PARTICIPANT"), bytes(&admin(14, 11, 70, 1)), json!("USER_NOT_PARTICIPANT")],
            (BAN): [bytes(&updates()), bytes(&updates()), bytes(&updates())],
        }),
        json!([
            seed(),
            counts(10, 2, 0, 0, &[]),
            ["ban", [2, 500], [0, 11], 1, 0],
            read_cache(),
            ["ban", [2, 500], [0, 14], 2, 5],
            read_cache(),
            ["cache", [2, 500], "channel", {}],
            ["ban", [2, 500], [0, 11], 8, 0],
            read_cache(),
            ["ban", [2, 500], [0, 13], 1, 0],
            ["ban", [2, 501], [0, 11], 1, 0],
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
                        null,
                        [1, 0, [0, ME], "now", false],
                        null,
                        null
                    ]),
                    11,
                    &[11, ME],
                    &[]
                ),
                false
            ])),
            cached(10, 2, 0, 1, &[]),
            value_done(json!([
                ["member", [0, 14], 70, [1, [0, 11], true], null, null, null],
                rendered(
                    json!([
                        "member",
                        [0, 14],
                        70,
                        null,
                        [2, 5, [0, ME], "now", true],
                        null,
                        null
                    ]),
                    14,
                    &[14, ME],
                    &[]
                ),
                true
            ])),
            cached(10, 1, 1, 1, &[]),
            true,
            value_done(json!([
                null,
                rendered(
                    json!([
                        "member",
                        [0, 11],
                        "now",
                        null,
                        [8, 0, [0, ME], "now", false],
                        null,
                        null
                    ]),
                    11,
                    &[11, ME],
                    &[]
                ),
                true
            ])),
            ["channel", null, null, null, null, [], null, null],
            done(),
            done(),
        ]),
        json!({
            (GET): [
                get_participant(peer_user(11, 22)),
                get_participant(peer_user(14, 24)),
                get_participant(peer_user(11, 22)),
            ],
            (BAN): [
                edit_banned(peer_user(11, 22), 1, 0),
                edit_banned(peer_user(14, 24), 0, 5),
                edit_banned(peer_user(11, 22), 8, 0),
            ],
        }),
    );
}

#[test]
fn removing_a_member_names_missing_access_hashes_with_zero_and_reports_refusals() {
    run(
        json!({
            (GET): [bytes(&member(11, 40))],
            (BAN): [json!("CHAT_ADMIN_REQUIRED"), bytes(&updates())],
        }),
        json!([
            seed(),
            counts(10, 2, 0, 0, &[]),
            ["remove", [2, 500], [0, 13], 1],
            read_cache(),
            ["remove", [2, 500], [0, 11], 1],
            read_cache(),
            ["remove", [2, 501], [0, 13], 1],
        ]),
        json!([
            true,
            true,
            failed("generic"),
            cached(10, 2, 0, 0, &[]),
            value_done(json!([
                ["member", [0, 11], 40, null, null, null, null],
                rendered(
                    json!([
                        "member",
                        [0, 11],
                        40,
                        null,
                        [1, 0, [0, ME], "now", true],
                        null,
                        null
                    ]),
                    11,
                    &[11, ME],
                    &[]
                ),
                false
            ])),
            cached(9, 2, 0, 1, &[]),
            failed("generic"),
        ]),
        json!({
            (GET): [get_participant(peer_user(11, 22))],
            (BAN): [edit_banned(peer_user(13, 0), 1, 0), edit_banned(peer_user(11, 22), 1, 0)],
        }),
    );
}

#[test]
fn removing_a_channel_member_through_the_generic_call_completes_without_a_value() {
    run(
        json!({
            (GET): [bytes(&member(11, 40))],
            (BAN): [bytes(&updates())],
        }),
        json!([
            seed(),
            counts(10, 2, 0, 0, &[]),
            ["removeMember", [2, 500], [0, 11]],
            read_cache(),
        ]),
        json!([true, true, done(), cached(9, 2, 0, 1, &[])]),
        json!({
            (GET): [get_participant(peer_user(11, 22))],
            (BAN): [edit_banned(peer_user(11, 22), 1, 0)],
        }),
    );
}

#[test]
fn community_bans_track_only_the_kicked_count_and_other_cached_data_is_kept() {
    let community = || {
        join(&[
            words(&[0xa0ab6cc6]),
            input_channel(700, 88),
            peer_user(11, 22),
        ])
    };
    let kick = |flags| {
        join(&[
            words(&[0x96e6cd81]),
            input_channel(700, 88),
            peer_user(11, 22),
            words(&[0x9f120418, flags, 0]),
        ])
    };
    run(
        json!({
            (GET): ["USER_NOT_PARTICIPANT", "USER_NOT_PARTICIPANT"],
            (BAN): [bytes(&updates()), bytes(&updates())],
        }),
        json!([
            seed(),
            ["cache", [2, 700], "community", {"kicked": 5}],
            ["ban", [2, 700], [0, 11], 1, 0],
            ["readCache", [2, 700]],
            ["cache", [2, 700], "user", {}],
            ["ban", [2, 700], [0, 11], 1, 0],
            ["readCache", [2, 700]],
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
                        null,
                        [1, 0, [0, ME], "now", false],
                        null,
                        null
                    ]),
                    11,
                    &[11, ME],
                    &[]
                ),
                false
            ])),
            ["community", 6],
            true,
            value_done(json!([
                null,
                rendered(
                    json!([
                        "member",
                        [0, 11],
                        "now",
                        null,
                        [1, 0, [0, ME], "now", false],
                        null,
                        null
                    ]),
                    11,
                    &[11, ME],
                    &[]
                ),
                false
            ])),
            null,
        ]),
        json!({
            (GET): [community(), community()],
            (BAN): [kick(1), kick(1)],
        }),
    );
}

#[test]
fn default_banned_rights_are_stored_on_groups_channels_and_communities() {
    let method = "messages.editChatDefaultBannedRights";
    let packet = |peer: Bytes, flags, until| {
        join(&[
            words(&[0xa5866b41]),
            peer,
            words(&[0x9f120418, flags, until]),
        ])
    };
    run(
        json!({(method): [
            bytes(&updates()), bytes(&updates()), bytes(&updates()), json!("CHAT_NOT_MODIFIED"),
        ]}),
        json!([
            seed(),
            ["defaultRights", [1, 600], 14, 7],
            ["readRights", [1, 600]],
            ["defaultRights", [2, 500], 32, 0],
            ["readRights", [2, 500]],
            ["defaultRights", [2, 700], 1024, 0],
            ["readRights", [2, 700]],
            ["defaultRights", [2, 500], 128, 0],
            ["readRights", [2, 500]],
            ["defaultRights", [2, 501], 128, 0],
        ]),
        json!([
            true,
            done(),
            [14, 7],
            done(),
            [32, 0],
            done(),
            [1024, 0],
            done(),
            [32, 0],
            done(),
        ]),
        json!({(method): [
            packet(peer_chat(600), 8, 7),
            packet(peer_channel(500, 77), 32, 0),
            packet(peer_channel(700, 88), 1024, 0),
            packet(peer_channel(500, 77), 128, 0),
        ]}),
    );
}

#[test]
fn boosts_to_unrestrict_are_cached_only_after_the_server_accepts() {
    let method = "channels.setBoostsToUnblockRestrictions";
    let packet = |boosts| {
        join(&[
            words(&[0xad399cee]),
            input_channel(500, 77),
            words(&[boosts]),
        ])
    };
    run(
        json!({(method): [bytes(&updates()), json!("CHAT_NOT_MODIFIED"), bytes(&updates())]}),
        json!([
            seed(),
            counts(1, 1, 1, 1, &[]),
            ["boosts", [2, 500], 3],
            read_cache(),
            ["boosts", [2, 500], 5],
            read_cache(),
            ["cache", [2, 500], "user", {}],
            ["boosts", [2, 500], 6],
            read_cache(),
            ["boosts", [2, 501], 7],
        ]),
        json!([
            true,
            true,
            done(),
            ["channel", 1, 1, 1, 1, [], null, 3],
            done(),
            ["channel", 1, 1, 1, 1, [], null, 3],
            true,
            done(),
            null,
            done(),
        ]),
        json!({(method): [packet(3), packet(5), packet(6)]}),
    );
}

#[test]
fn join_to_send_toggle_reports_refusals_and_unknown_channels() {
    let method = "channels.toggleJoinToSend";
    let packet = |enabled| {
        join(&[
            words(&[0xe4cb9580]),
            input_channel(500, 77),
            words(&[enabled]),
        ])
    };
    run(
        json!({(method): [bytes(&updates()), json!("CHAT_NOT_MODIFIED")]}),
        json!([
            seed(),
            ["joinToSend", [2, 500], true],
            ["joinToSend", [2, 500], false],
            ["joinToSend", [1, 600], true],
        ]),
        json!([true, done(), failed("generic"), failed("generic")]),
        json!({(method): [packet(0x997275b5), packet(0xbc799737)]}),
    );
}

#[test]
fn join_request_toggle_sends_and_caches_the_guard_bot() {
    let method = "channels.toggleJoinRequest";
    let packet = |flags, enabled, bot: Bytes| {
        join(&[
            words(&[0x0ecc2618, flags]),
            input_channel(500, 77),
            words(&[enabled]),
            bot,
        ])
    };
    run(
        json!({(method): [
            bytes(&updates()), bytes(&updates()), bytes(&updates()), json!("CHAT_NOT_MODIFIED"),
            bytes(&updates()),
        ]}),
        json!([
            seed(),
            counts(1, 1, 1, 1, &[]),
            ["joinRequest", [2, 500], true, [0, 12], true, false],
            read_cache(),
            ["joinRequest", [2, 500], false, null, false, false],
            read_cache(),
            ["joinRequest", [2, 500], true, [0, 12], false, true],
            read_cache(),
            ["joinRequest", [2, 500], true, [0, 12], false, false],
            read_cache(),
            ["joinRequest", [2, 500], true, [0, 13], false, false],
            ["joinRequest", [2, 501], true, null, false, false],
            ["cache", [2, 500], "user", {}],
            ["joinRequest", [2, 500], true, [0, 12], false, false],
            read_cache(),
        ]),
        json!([
            true,
            true,
            done(),
            ["channel", 1, 1, 1, 1, [], [0, 12], null],
            done(),
            ["channel", 1, 1, 1, 1, [], [0, 12], null],
            done(),
            ["channel", 1, 1, 1, 1, [], null, null],
            failed("generic"),
            ["channel", 1, 1, 1, 1, [], null, null],
            failed("generic"),
            failed("generic"),
            true,
            done(),
            null,
        ]),
        json!({(method): [
            packet(3, 0x997275b5, input_user(12, 23)),
            packet(0, 0xbc799737, vec![]),
            packet(1, 0x997275b5, words(&[0xb98886cf])),
            packet(1, 0x997275b5, input_user(12, 23)),
            packet(1, 0x997275b5, input_user(12, 23)),
        ]}),
    );
}

#[test]
fn joining_fetches_the_own_participant_from_the_returned_channel() {
    let method = "channels.joinChannel";
    let joined = || join(&[words(&[0x445663a7]), updates_with(&[channel(500, 77)])]);
    let empty = || join(&[words(&[0x445663a7]), updates()]);
    let packet = || join(&[words(&[0x416cb50c, 0]), input_channel(500, 77)]);
    let own = || get_participant(words(&[0x7da07ec9]));
    run(
        json!({
            (method): [
                bytes(&joined()), bytes(&joined()), bytes(&empty()), json!("CHANNELS_TOO_MUCH"),
                json!("USERS_TOO_MUCH"), json!("INVITE_REQUEST_SENT"), json!("CHANNEL_PRIVATE"),
            ],
            (GET): [bytes(&admin(ME, 11, 80, 1)), json!("USER_NOT_PARTICIPANT")],
        }),
        json!([
            seed(),
            ["presence", [0, ME]],
            ["join", [2, 500], null, false],
            ["join", [2, 500], null, false],
            ["join", [2, 500], null, false],
            ["join", [2, 500], null, false],
            ["join", [2, 500], null, false],
            ["join", [2, 500], null, false],
            ["join", [2, 500], null, false],
            ["join", [1, 600], null, false],
        ]),
        json!([
            true,
            true,
            value_done(json!([
                "joined",
                rendered(
                    json!(["member", [0, ME], 80, [1, [0, 11], true], null, null, null]),
                    ME,
                    &[11, ME],
                    &[ME]
                )
            ])),
            failed("generic"),
            failed("generic"),
            failed("tooMuchJoined"),
            failed("tooMuchUsers"),
            failed("inviteRequestSent"),
            failed("generic"),
            failed("generic"),
        ]),
        json!({
            (method): [packet(), packet(), packet(), packet(), packet(), packet(), packet()],
            (GET): [own(), own()],
        }),
    );
}

#[test]
fn joining_by_invite_hash_handles_the_web_view_challenge_and_news_joins_skip_the_participant() {
    let invite = "messages.importChatInvite";
    let method = "channels.joinChannel";
    let bot = join(&[words(&[0xb1b8cc83, 3, 0]), long(12), long(23), text("bot")]);
    let web_view = |users: &[Bytes]| {
        join(&[
            words(&[0x61ca29d3]),
            long(12),
            words(&[44, 0]),
            vector(users),
        ])
    };
    let unknown = join(&[words(&[0x61ca29d3]), long(99), words(&[45, 0]), vector(&[])]);
    let packet = join(&[words(&[0xde91436e]), text("abc")]);
    run(
        json!({
            (invite): [bytes(&web_view(&[bot])), bytes(&unknown)],
            (method): [bytes(&join(&[words(&[0x445663a7]), updates_with(&[channel(500, 77)])]))],
        }),
        json!([
            seed(),
            ["join", [2, 500], "abc", false],
            ["join", [2, 500], "abc", false],
            ["join", [2, 500], null, true],
        ]),
        json!([
            true,
            value_done(json!(["webView", [0, 12], null, 44, [2, 500]])),
            failed("generic"),
            value_done(json!(["joined", null])),
        ]),
        json!({
            (invite): [packet.clone(), packet],
            (method): [join(&[words(&[0x416cb50c, 1]), input_channel(500, 77)])],
        }),
    );
}
