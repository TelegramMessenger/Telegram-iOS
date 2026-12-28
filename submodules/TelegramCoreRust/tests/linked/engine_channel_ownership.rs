use serde_json::{json, Value};

type Bytes = Vec<u8>;

const ME: u32 = 1000;
const GET: &str = "channels.getParticipant";
const PASSWORD: &str = "account.getPassword";
const TRANSFER: &str = "messages.editChatCreator";
const RANK: &str = "messages.editChatParticipantRank";
const PRIME: &str = concat!(
    "c71caeb9c6b1c9048e6c522f70f13f73980d40238e3e21c14934d037563d930f48198a0aa7c14058229493d2",
    "2530f4dbfa336f6e0ac925139543aed44cce7c3720fd51f69458705ac68cd4fe6b6b13abdc97465129693284",
    "54f18faf8c595f642477fe96bb2a941d5bcd1d4ac8cc49880708fa9b378e3c4f3a9060bee67cf9a4a4a69581",
    "1051907e162753b56b0f6b410dba74d8a84b2a14b3144e0ef1284754fd17ed950d5965b4b9dd46582db1178d",
    "169c6bc465b0d6ff9ca3928fef5b9ae4e418fc15e83ebea0f87fa9ff5eed70050ded2849f47bf959d956850c",
    "e929851f0d8115f635b105ee2e4e15d04b2454bf6f4fadf034b10403119cd8e3b92fcc5b"
);

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|word| word.to_le_bytes()).collect()
}
fn long(value: u32) -> Bytes {
    words(&[value, 0])
}
fn blob(value: &[u8]) -> Bytes {
    let mut data = if value.len() < 254 {
        vec![value.len() as u8]
    } else {
        let size = (value.len() as u32).to_le_bytes();
        vec![254, size[0], size[1], size[2]]
    };
    data.extend(value);
    data.resize(data.len().div_ceil(4) * 4, 0);
    data
}
fn text(value: &str) -> Bytes {
    blob(value.as_bytes())
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}
fn updates() -> Bytes {
    join(&[
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[0, 0]),
    ])
}
fn input_channel() -> Bytes {
    join(&[words(&[0xf35aec28]), long(500), long(77)])
}
fn peer_user(id: u32, hash: u32) -> Bytes {
    join(&[words(&[0xdde8a54c]), long(id), long(hash)])
}
fn peer_channel() -> Bytes {
    join(&[words(&[0x27bcbbfc]), long(500), long(77)])
}
fn input_user(id: u32, hash: u32) -> Bytes {
    join(&[words(&[0xf21158c6]), long(id), long(hash)])
}
fn get_participant(peer: Bytes) -> Bytes {
    join(&[words(&[0xa0ab6cc6]), input_channel(), peer])
}
fn wrapped(participant: Bytes) -> Bytes {
    join(&[words(&[0xdfb80317]), participant, vector(&[]), vector(&[])])
}
fn member(user: u32, rank: &str) -> Bytes {
    wrapped(join(&[
        words(&[0x1bd54456, 4]),
        long(user),
        words(&[40]),
        text(rank),
    ]))
}
fn admin(user: u32, by: u32, rights: u32, rank: &str) -> Bytes {
    wrapped(join(&[
        words(&[0x34c3bb53, 5]),
        long(user),
        long(by),
        words(&[70, 0x5fb224d5, rights]),
        text(rank),
    ]))
}
fn creator(user: u32, rank: &str) -> Bytes {
    wrapped(join(&[
        words(&[0x2fe601d3, 1]),
        long(user),
        words(&[0x5fb224d5, 1]),
        text(rank),
    ]))
}
fn bytes(value: &Bytes) -> Value {
    json!(value)
}
fn prime() -> Bytes {
    (0..PRIME.len() / 2)
        .map(|index| u8::from_str_radix(&PRIME[index * 2..index * 2 + 2], 16).unwrap())
        .collect()
}
fn algorithm(g: u32) -> Bytes {
    join(&[
        words(&[0x3a912d4a]),
        blob(&[1; 8]),
        blob(&[2; 8]),
        words(&[g]),
        blob(&prime()),
    ])
}
fn password_state(current: Option<(Bytes, Vec<u8>)>) -> Bytes {
    let mut data = words(&[0x957b50fb, if current.is_some() { 4 } else { 0 }]);
    if let Some((algorithm, public)) = current {
        data.extend(algorithm);
        data.extend(blob(&public));
        data.extend(words(&[5150, 0]));
    }
    data.extend(join(&[
        algorithm(3),
        words(&[0xbbf2dda0]),
        blob(&[3; 8]),
        blob(&[4; 16]),
    ]));
    data
}
fn protected() -> Bytes {
    password_state(Some((algorithm(3), vec![0x55; 256])))
}
fn transfer_packet() -> Bytes {
    join(&[
        words(&[0xf743b857]),
        peer_channel(),
        input_user(11, 22),
        words(&[0xd27ff082, 5150, 0]),
        blob(&[0xaa; 256]),
        blob(&[0xaa; 32]),
    ])
}
fn masked(payload: &Value) -> Bytes {
    let mut data: Bytes = serde_json::from_value(payload.clone()).unwrap();
    let marker = words(&[0xd27ff082, 5150, 0]);
    let start = data
        .windows(marker.len())
        .position(|window| window == marker)
        .unwrap()
        + marker.len();
    assert_eq!(data[start..start + 4], [254, 0, 1, 0]);
    data[start + 4..start + 260].fill(0xaa);
    assert_eq!(data[start + 260], 32);
    data[start + 261..start + 293].fill(0xaa);
    data
}

fn user(id: u32, hash: u32) -> Value {
    json!({"id": [0, id], "name": format!("u{id}"), "hash": hash})
}
fn seed() -> Value {
    json!(["seed", [
        {"id": [0, ME], "name": "me", "hash": 9},
        user(11, 22),
        {"id": [0, 13], "name": "nohash"},
        user(14, 24),
        {"id": [2, 500], "name": "C", "hash": 77},
        {"id": [2, 501], "name": "B", "hash": 78, "broadcast": true},
        {"id": [1, 600], "name": "G"},
    ]])
}
fn admins(count: u32) -> Value {
    json!(["cache", [2, 500], "channel", {"admins": count}])
}
fn cached_admins(count: u32) -> Value {
    json!(["channel", null, count, null, null, [], null, null])
}
fn swapped(participant: Value, user: u32) -> Value {
    json!([participant, [0, user], [[0, 11], [0, ME]], [[0, ME]]])
}
fn rendered(participant: Value, user: u32, peers: &[u32]) -> Value {
    let peers: Vec<_> = peers.iter().map(|id| json!([0, id])).collect();
    json!([participant, [0, user], peers, []])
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
    crate::common::batch("linked-engine_channel_ownership", &[input])[0].clone()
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
fn availability_check_probes_with_an_empty_password_and_maps_every_refusal() {
    let cases = [
        ("PASSWORD_HASH_INVALID", "requestPassword"),
        ("PASSWORD_MISSING", "twoStepAuthMissing"),
        ("PASSWORD_TOO_FRESH_3600", "twoStepAuthTooFresh(3600)"),
        ("PASSWORD_TOO_FRESH_SOON", "generic"),
        ("SESSION_TOO_FRESH_86400", "authSessionTooFresh(86400)"),
        ("SESSION_TOO_FRESH_LATER", "generic"),
        (
            "CHANNELS_ADMIN_PUBLIC_TOO_MUCH",
            "userPublicChannelsTooMuch",
        ),
        (
            "CHANNELS_ADMIN_LOCATED_TOO_MUCH",
            "userLocatedGroupsTooMuch",
        ),
        ("ADMINS_TOO_MUCH", "adminsTooMuch"),
        ("USER_PRIVACY_RESTRICTED", "restricted"),
        ("USER_BLOCKED", "userBlocked"),
        ("CHANNELS_TOO_MUCH", "tooMuchJoined"),
        ("PEER_ID_INVALID", "generic"),
    ];
    let mut replies: Vec<Value> = cases.iter().map(|case| json!(case.0)).collect();
    replies.push(bytes(&updates()));
    let mut actions = vec![seed()];
    let mut trace = vec![json!(true)];
    for (_, error) in cases {
        actions.push(json!(["checkTransfer", [0, 11]]));
        trace.push(failed(error));
    }
    for (action, expected) in [
        (json!(["checkTransfer", [0, 11]]), json!(["done"])),
        (json!(["checkTransfer", [0, 13]]), failed("generic")),
        (json!(["checkTransfer", [0, 99]]), failed("generic")),
    ] {
        actions.push(action);
        trace.push(expected);
    }
    let packet = join(&[
        words(&[0xf743b857, 0x7f3b18ea]),
        input_user(11, 22),
        words(&[0x9880f658]),
    ]);
    run(
        json!({(TRANSFER): replies}),
        json!(actions),
        json!(trace),
        json!({(TRANSFER): vec![packet; cases.len() + 1]}),
    );
}

#[test]
fn transferring_a_supergroup_swaps_the_creator_and_keeps_both_ranks() {
    let output = observe(
        json!({
            (GET): ([creator(ME, "founder"), member(11, "helper")].map(|r| bytes(&r))),
            (PASSWORD): [bytes(&protected())],
            (TRANSFER): [bytes(&updates())],
        }),
        json!([
            seed(),
            admins(2),
            ["transfer", [2, 500], [0, 11], "secret"],
            ["readCache", [2, 500]],
        ]),
        &[GET, PASSWORD, TRANSFER],
    );
    assert_eq!(
        output["trace"],
        json!([
            true,
            true,
            value_done(json!([
                [
                    ["creator", [0, ME], [1, [0, ME], true], "founder"],
                    swapped(
                        json!([
                            "member",
                            [0, ME],
                            "now",
                            [1429177, [0, ME], false],
                            null,
                            "founder",
                            null
                        ]),
                        ME
                    )
                ],
                [
                    ["member", [0, 11], 40, null, null, "helper", null],
                    swapped(json!(["creator", [0, 11], null, "helper"]), 11)
                ],
            ])),
            cached_admins(3),
        ])
    );
    assert_eq!(
        output["requests"][GET],
        json!([
            get_participant(peer_user(ME, 9)),
            get_participant(peer_user(11, 22))
        ])
    );
    assert_eq!(output["requests"][PASSWORD], json!([words(&[0x548a30f5])]));
    let sent = output["requests"][TRANSFER].as_array().unwrap();
    assert_eq!(sent.len(), 1);
    assert_eq!(masked(&sent[0]), transfer_packet());
}

#[test]
fn transferring_to_an_existing_admin_keeps_the_admin_count() {
    let output = observe(
        json!({
            (GET): [bytes(&creator(ME, "founder")), bytes(&admin(11, 14, 1, "mod"))],
            (PASSWORD): [bytes(&protected())],
            (TRANSFER): [bytes(&updates())],
        }),
        json!([
            seed(),
            admins(2),
            ["transfer", [2, 500], [0, 11], "secret"],
            ["readCache", [2, 500]],
        ]),
        &[GET, PASSWORD, TRANSFER],
    );
    assert_eq!(
        output["trace"][2][0][1],
        json!([
            ["member", [0, 11], 70, [1, [0, 14], true], null, "mod", null],
            swapped(json!(["creator", [0, 11], null, "mod"]), 11)
        ])
    );
    assert_eq!(output["trace"][3], cached_admins(2));
}

#[test]
fn transfer_refusals_after_the_password_proof_map_to_typed_errors() {
    let cases = [
        ("FLOOD_WAIT_30", "limitExceeded"),
        ("PASSWORD_HASH_INVALID", "invalidPassword"),
        ("PASSWORD_MISSING", "twoStepAuthMissing"),
        ("PASSWORD_TOO_FRESH_90", "twoStepAuthTooFresh(90)"),
        ("PASSWORD_TOO_FRESH_X", "generic"),
        ("SESSION_TOO_FRESH_91", "authSessionTooFresh(91)"),
        ("SESSION_TOO_FRESH_X", "generic"),
        (
            "CHANNELS_ADMIN_PUBLIC_TOO_MUCH",
            "userPublicChannelsTooMuch",
        ),
        (
            "CHANNELS_ADMIN_LOCATED_TOO_MUCH",
            "userLocatedGroupsTooMuch",
        ),
        ("ADMINS_TOO_MUCH", "adminsTooMuch"),
        ("USER_PRIVACY_RESTRICTED", "restricted"),
        ("USER_BLOCKED", "userBlocked"),
        ("CHANNELS_TOO_MUCH", "generic"),
    ];
    let mut actions = vec![seed()];
    let mut trace = vec![json!(true)];
    for (_, error) in cases {
        actions.push(json!(["transfer", [2, 500], [0, 11], "secret"]));
        trace.push(failed(error));
    }
    let output = observe(
        json!({
            (GET): vec!["USER_NOT_PARTICIPANT"; cases.len() * 2],
            (PASSWORD): vec![bytes(&protected()); cases.len()],
            (TRANSFER): (cases.map(|case| case.0)),
        }),
        json!(actions),
        &[TRANSFER],
    );
    assert_eq!(output["trace"], json!(trace));
    let sent = output["requests"][TRANSFER].as_array().unwrap();
    assert_eq!(sent.len(), cases.len());
    for payload in sent {
        assert_eq!(masked(payload), transfer_packet());
    }
}

#[test]
fn transfer_stops_before_the_request_when_the_password_cannot_be_proved() {
    let unknown = password_state(Some((words(&[0xd45ab096]), vec![0x55; 256])));
    let weak_group = password_state(Some((algorithm(8), vec![0x55; 256])));
    let weak_public = password_state(Some((algorithm(3), vec![0])));
    run(
        json!({
            (GET): vec!["USER_NOT_PARTICIPANT"; 14],
            (PASSWORD): [
                bytes(&password_state(None)),
                bytes(&unknown),
                bytes(&weak_group),
                bytes(&weak_public),
                json!("INTERNAL_FAILURE"),
                json!("FLOOD_WAIT"),
            ],
        }),
        json!([
            seed(),
            ["transfer", [2, 500], [0, 11], ""],
            ["transfer", [2, 500], [0, 11], "secret"],
            ["transfer", [2, 500], [0, 11], "secret"],
            ["transfer", [2, 500], [0, 11], "secret"],
            ["transfer", [2, 500], [0, 11], "secret"],
            ["transfer", [2, 500], [0, 11], "secret"],
            ["transfer", [2, 500], [0, 11], "secret"],
            ["transfer", [2, 502], [0, 11], "secret"],
        ]),
        json!([
            true,
            failed("invalidPassword"),
            failed("twoStepAuthMissing"),
            failed("generic"),
            failed("generic"),
            failed("generic"),
            failed("generic"),
            failed("limitExceeded"),
            failed("generic"),
        ]),
        json!({(PASSWORD): vec![words(&[0x548a30f5]); 6], (TRANSFER): []}),
    );
}

fn rank_packet(rank: &str) -> Bytes {
    join(&[
        words(&[0xa00f32b0]),
        peer_channel(),
        peer_user(11, 22),
        text(rank),
    ])
}
fn message(id: u32, author: u32, rank: Value, forwarded: bool) -> Value {
    json!(["message", [2, 500], id, [0, author], rank, forwarded])
}
fn stored(rank: Option<&str>, signature: Option<&str>) -> Value {
    let ranks: Vec<_> = rank.into_iter().collect();
    json!([ranks, signature, "t"])
}

#[test]
fn channel_rank_changes_restamp_the_members_recent_messages() {
    let changed = |rank: Value| {
        value_done(json!([
            ["member", [0, 11], 70, [1, [0, 14], true], null, "mod", null],
            rendered(
                json!(["member", [0, 11], 70, [1, [0, 14], true], null, rank, null]),
                11,
                &[11, 14]
            )
        ]))
    };
    let reads = [
        json!(["readMessage", [2, 500], 5]),
        json!(["readMessage", [2, 500], 6]),
        json!(["readMessage", [2, 500], 7]),
        json!(["readMessage", [2, 500], 8]),
    ];
    let mut actions = vec![
        seed(),
        message(5, 11, json!("old"), true),
        message(6, 11, json!(null), false),
        message(7, 14, json!(null), false),
        message(8, 14, json!("keep"), false),
        json!(["rank", [2, 500], [0, 11], 7, "new"]),
    ];
    actions.extend(reads.clone());
    actions.push(json!(["rank", [2, 500], [0, 11], null, ""]));
    actions.extend(reads.clone());
    actions.push(json!(["rank", [2, 500], [0, 11], null, null]));
    actions.push(json!(["readMessage", [2, 500], 7]));
    run(
        json!({
            (GET): vec![bytes(&admin(11, 14, 1, "mod")); 3],
            (RANK): vec![bytes(&updates()); 3],
        }),
        json!(actions),
        json!([
            true,
            true,
            true,
            true,
            true,
            changed(json!("new")),
            stored(Some("new"), Some("s")),
            stored(Some("new"), None),
            stored(Some("new"), None),
            stored(Some("keep"), None),
            changed(json!("")),
            stored(None, Some("s")),
            stored(None, None),
            stored(Some("new"), None),
            stored(Some("keep"), None),
            changed(json!(null)),
            stored(Some("new"), None),
        ]),
        json!({
            (GET): vec![get_participant(peer_user(11, 22)); 3],
            (RANK): [rank_packet("new"), rank_packet(""), rank_packet("")],
        }),
    );
}

#[test]
fn ranking_someone_without_a_participant_record_builds_a_plain_member() {
    run(
        json!({
            (GET): ["USER_NOT_PARTICIPANT"],
            (RANK): [bytes(&updates())],
        }),
        json!([
            seed(),
            ["presence", [0, 11]],
            ["rank", [2, 500], [0, 11], null, "vip"],
        ]),
        json!([
            true,
            true,
            value_done(json!([
                null,
                [
                    ["member", [0, 11], 0, null, null, "vip", null],
                    [0, 11],
                    [[0, 11]],
                    [[0, 11]]
                ]
            ])),
        ]),
        json!({
            (GET): [get_participant(peer_user(11, 22))],
            (RANK): [rank_packet("vip")],
        }),
    );
}

#[test]
fn basic_group_rank_changes_update_the_roster_and_advance_its_version_by_two() {
    let packet = join(&[
        words(&[0xa00f32b0, 0x35a95cb9]),
        long(600),
        peer_user(11, 22),
        text("vip"),
    ]);
    run(
        json!({(RANK): vec![bytes(&updates()); 2]}),
        json!([
            seed(),
            ["cache", [1, 600], "group", {"roster": [
                ["creator", [0, ME]],
                ["member", [0, 11], [0, ME], 5, "r"],
            ]}],
            ["rank", [1, 600], [0, 11], null, "vip"],
            ["readCache", [1, 600]],
            ["cache", [1, 600], "user", {}],
            ["rank", [1, 600], [0, 11], null, "vip"],
            ["readCache", [1, 600]],
        ]),
        json!([
            true,
            true,
            value_done(json!(null)),
            [
                "group",
                [
                    9,
                    [
                        ["creator", [0, ME], null],
                        ["member", [0, 11], [0, ME], 5, "vip"],
                    ]
                ],
                []
            ],
            true,
            value_done(json!(null)),
            null,
        ]),
        json!({(GET): [], (RANK): [packet.clone(), packet]}),
    );
}

#[test]
fn rank_refusals_map_to_typed_errors_and_unknown_peers_send_nothing() {
    let cases = [
        ("CHAT_ADMIN_REQUIRED", "chatAdminRequired"),
        ("CHAT_CREATOR_REQUIRED", "chatCreatorRequired"),
        ("USER_NOT_PARTICIPANT", "notParticipant"),
        ("RANK_CHANGE_FORBIDDEN", "changeForbidden"),
        ("RANK_INVALID", "generic"),
    ];
    let mut actions = vec![seed()];
    let mut trace = vec![json!(true)];
    for (_, error) in cases {
        actions.push(json!(["rank", [2, 500], [0, 11], null, "vip"]));
        trace.push(failed(error));
    }
    actions.push(json!(["rank", [2, 500], [0, 13], null, "vip"]));
    actions.push(json!(["rank", [2, 502], [0, 11], null, "vip"]));
    trace.push(failed("generic"));
    trace.push(failed("generic"));
    run(
        json!({
            (GET): vec!["USER_NOT_PARTICIPANT"; cases.len()],
            (RANK): (cases.map(|case| case.0)),
        }),
        json!(actions),
        json!(trace),
        json!({
            (GET): vec![get_participant(peer_user(11, 22)); cases.len()],
            (RANK): vec![rank_packet("vip"); cases.len()],
        }),
    );
}

#[test]
fn transferring_to_a_recorded_creator_keeps_counts_and_reports_presences() {
    let output = observe(
        json!({
            (GET): [
                bytes(&creator(ME, "founder")), bytes(&creator(11, "co")),
                bytes(&creator(ME, "founder")), bytes(&creator(11, "co"))
            ],
            (PASSWORD): [bytes(&protected()), bytes(&protected())],
            (TRANSFER): [bytes(&updates()), bytes(&updates())],
        }),
        json!([
            seed(),
            ["presence", [0, 11]],
            admins(2),
            ["transfer", [2, 500], [0, 11], "secret"],
            ["readCache", [2, 500]],
            ["cache", [2, 500], "channel", {}],
            ["transfer", [2, 500], [0, 11], "secret"],
            ["readCache", [2, 500]],
        ]),
        &[TRANSFER],
    );
    let trace = &output["trace"];
    for index in [3, 6] {
        assert_eq!(trace[index][0][1][1][3], json!([[0, 11], [0, ME]]));
    }
    assert_eq!(trace[4], cached_admins(2));
    assert_eq!(
        trace[7],
        json!(["channel", null, null, null, null, [], null, null])
    );
}
