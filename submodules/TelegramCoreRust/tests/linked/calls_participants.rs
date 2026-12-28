use serde_json::{json, Value};

const CALL: i64 = 900;
const HASH: i64 = 901;
const EDIT: &str = "phone.editGroupCallParticipant";
const GET: &str = "phone.getGroupCall";
const LIST: &str = "phone.getGroupParticipants";

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Vec<u8> {
    assert!(value.len() < 254);
    let mut bytes = vec![value.len() as u8];
    bytes.extend_from_slice(value);
    bytes.resize((bytes.len() + 3) & !3, 0);
    bytes
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, records.len() as u32]);
    records
        .iter()
        .for_each(|record| bytes.extend_from_slice(record));
    bytes
}

fn joined(parts: &[Vec<u8>]) -> Vec<u8> {
    parts.concat()
}

fn call(id: i64) -> Vec<u8> {
    joined(&[words(&[0xd8aa840f]), long(id), long(HASH)])
}

fn updates(records: &[Vec<u8>]) -> Vec<u8> {
    joined(&[
        words(&[0x74ae4240]),
        vector(records),
        vector(&[]),
        vector(&[]),
        words(&[100, 0]),
    ])
}

fn row(flags: u32, id: i64, source: u32) -> Vec<u8> {
    joined(&[
        words(&[0x2a3dc7ac, flags, 0x59511722]),
        long(id),
        words(&[50, source]),
    ])
}

fn participants(target: Vec<u8>, rows: &[Vec<u8>], version: u32) -> Vec<u8> {
    joined(&[
        words(&[0xf2ebdb4e]),
        target,
        vector(rows),
        words(&[version]),
    ])
}

fn chain(blocks: &[&[u8]], next: u32) -> Vec<u8> {
    let blocks: Vec<Vec<u8>> = blocks.iter().map(|block| blob(block)).collect();
    joined(&[
        words(&[0xa477288f]),
        call(CALL),
        words(&[0]),
        vector(&blocks),
        words(&[next]),
    ])
}

fn speaking(user: i64) -> Vec<u8> {
    joined(&[
        words(&[0x8c88c923, 0]),
        long(10),
        words(&[0x59511722]),
        long(user),
        words(&[0xd92c2285]),
    ])
}

fn channel_peer_id() -> i64 {
    (2 << 32) | 10
}

fn fetched_call() -> Vec<u8> {
    joined(&[
        words(&[0x9e727aad, 0xefb2b617, 0]),
        long(CALL),
        long(HASH),
        words(&[2, 3, 1]),
        vector(&[]),
        blob(b""),
        vector(&[]),
        vector(&[]),
    ])
}

fn listed(version: u32) -> Vec<u8> {
    joined(&[
        words(&[0xf47751b6, 0]),
        vector(&[]),
        blob(b""),
        vector(&[]),
        vector(&[]),
        words(&[version]),
    ])
}

fn get_call() -> Vec<u8> {
    joined(&[words(&[0x041845db]), call(CALL), words(&[4])])
}

fn list_call(sources: &[u32]) -> Vec<u8> {
    let mut ssrcs = words(&[0x1cb5c415, sources.len() as u32]);
    ssrcs.extend(words(sources));
    joined(&[
        words(&[0xc558d8ab]),
        call(CALL),
        vector(&[]),
        ssrcs,
        blob(b""),
        words(&[100]),
    ])
}

fn input_user_peer(id: i64) -> Vec<u8> {
    joined(&[words(&[0xdde8a54c]), long(id), long(id + 1000)])
}

fn edit(flags: u32, user: i64, extra: &[u32]) -> Vec<u8> {
    joined(&[
        words(&[0xa5273abf, flags]),
        call(CALL),
        input_user_peer(user),
        words(extra),
    ])
}

fn member(id: i64, fields: Value) -> Value {
    let mut value = json!({"peer":id});
    for (key, field) in fields.as_object().unwrap() {
        value[key] = field.clone();
    }
    value
}

fn shown(id: i64, join: i64, changes: Value) -> Value {
    let mut value = json!([id, join, null, null, false, null, null, null, null]);
    for (index, field) in changes.as_object().unwrap() {
        value[index.parse::<usize>().unwrap()] = field.clone();
    }
    value
}

fn state(members: Vec<Value>, count: i64, version: i64) -> Value {
    json!({"participants":members,"count":count,"version":version,"admins":[],"muted":false,"messages":[true,null]})
}

fn observe(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-calls_participants", inputs)
}

#[test]
fn participants_order_by_mute_activity_hand_join_and_identity() {
    let rows = json!([
        {"chain":"b","join":5},
        member(9, json!({"join":5})),
        member(2, json!({"join":5})),
        {"chain":"a","join":5},
        member(3, json!({"join":1})),
        member(4, json!({"rating":1})),
        member(5, json!({"rating":7})),
        member(6, json!({"activity":100})),
        member(7, json!({"activity":200})),
        member(8, json!({"rank":2})),
        member(10, json!({"rank":1})),
        member(11, json!({"rank":0,"mute":[false,false]})),
        member(12, json!({"mute":[true,false],"join":9}))
    ]);
    let observed = observe(&[json!({"pure":[
        ["sort", rows, true],
        ["sort", rows, false],
        ["order", [member(2, json!({})), member(1, json!({})), {"chain":"b"}, {"chain":"a"}]]
    ]})]);
    assert_eq!(
        observed[0],
        json!([
            [10, 8, 7, 6, 5, 4, 3, 2, 9, "a", "b", 12, 11],
            [10, 8, 7, 6, 5, 4, 12, 2, 9, "a", "b", 3, 11],
            [
                [false, false, true, true],
                [true, false, true, true],
                [false, false, false, false],
                [false, false, true, false]
            ]
        ])
    );
}

#[test]
fn participant_equality_and_descriptions_cover_every_stored_field() {
    let base = member(1, json!({"ssrc":5}));
    let with = |fields: Value| {
        let mut value = base.clone();
        for (key, field) in fields.as_object().unwrap() {
            value[key] = field.clone();
        }
        json!([base, value])
    };
    let observed = observe(&[json!({"pure":[
        ["equal", [
            with(json!({})), with(json!({"peer":2})), with(json!({"anonymous":true})), with(json!({"ssrc":6})),
            with(json!({"video":"v"})), with(json!({"screen":"s"})), with(json!({"join":1})), with(json!({"rating":1})),
            with(json!({"hand":true})), with(json!({"activity":1})), with(json!({"rank":1})),
            with(json!({"mute":[true,true]})), with(json!({"volume":1})), with(json!({"about":"x"})),
            with(json!({"stars":1})), with(json!({"joinedVideo":true}))
        ]],
        ["describe", [base, member(2, json!({"anonymous":true})), {"chain":"local"}]]
    ]})]);
    let one = "0:Id(rawValue: 1)";
    let two = "0:Id(rawValue: 2)";
    let mut equal = vec![false; 16];
    equal[0] = true;
    equal[15] = true;
    assert_eq!(
        observed[0],
        json!([
            equal,
            [
                [
                    one,
                    format!("Participant(peer: {one}: Fixture 1, ssrc: Optional(5)")
                ],
                [
                    two,
                    format!("Participant(peer: {two}: User {two}, ssrc: nil")
                ],
                ["local", "Participant(peer: local: User local, ssrc: nil"]
            ]
        ])
    );
}

#[test]
fn merging_activity_keeps_ranks_and_moves_only_the_own_join_time() {
    let mine = json!({"participants":[
        member(1, json!({"join":10,"activity":5})), member(2, json!({"join":20,"rank":4})),
        member(3, json!({"join":30})), {"chain":"x","join":40}
    ]});
    let other = json!({"participants":[
        member(1, json!({"join":11,"activity":50,"rank":1})), member(2, json!({"join":21,"activity":60})),
        member(3, json!({"join":31,"rank":2}))
    ]});
    let observed = observe(&[json!({"pure":[
        ["merge", mine, other, 1, 3, true],
        ["merge", mine, other, null, null, false]
    ]})]);
    assert_eq!(
        observed[0],
        json!([
            [
                shown(1, 11, json!({"2":50,"3":1})),
                shown(3, 31, json!({"3":2})),
                shown(2, 20, json!({"2":60})),
                ["x", 40, null, null, false, null, null, null, null]
            ],
            [
                shown(1, 10, json!({"2":5,"3":1})),
                shown(3, 30, json!({"3":2})),
                shown(2, 20, json!({})),
                ["x", 40, null, null, false, null, null, null, null]
            ]
        ])
    );
}

#[test]
fn pushed_updates_and_voice_activity_reach_the_participant_list() {
    let observed = observe(&[
        json!({
            "users":[1, 2, 3],
            "peer":channel_peer_id(),
            "state":{"participants":[
                member(1, json!({"join":10,"ssrc":11})),
                member(2, json!({"join":20,"ssrc":22,"activity":1})),
                member(3, json!({"join":30,"ssrc":33}))
            ],"version":1},
            "ops":[
                ["push", [participants(call(5), &[row(0, 1, 11)], 2), participants(call(CALL), &[row(1 << 1, 3, 33)], 2)]],
                ["state"],
                ["pushNow", [speaking(2)]],
                ["state"],
                ["speakers"],
                ["speaking", [[1, 11]]],
                ["state"],
                ["pushNow", [speaking(1)]],
                ["speakers"],
                ["state"]
            ]
        }),
        json!({
            "users":[1, 2],
            "peer":channel_peer_id(),
            "state":{"participants":[
                member(1, json!({"join":10,"ssrc":11})),
                member(2, json!({"join":20,"ssrc":22,"activity":1}))
            ],"version":1},
            "ops":[["pushNow", [speaking(1)]], ["state"]]
        }),
    ]);
    let first = shown(1, 10, json!({"7":11}));
    let second = shown(2, 20, json!({"2":1,"7":22}));
    assert_eq!(observed[0][0], state(vec![second, first.clone()], 2, 2));
    let talking = shown(2, 20, json!({"2":"now","7":22}));
    assert_eq!(observed[0][1], state(vec![talking.clone(), first], 2, 2));
    assert_eq!(observed[0][2], json!([2]));
    let reported = shown(1, 10, json!({"2":"now","3":0,"7":11}));
    assert_eq!(
        observed[0][3],
        state(vec![reported.clone(), talking.clone()], 2, 2)
    );
    assert_eq!(observed[0][4], json!([1, 2]));
    assert_eq!(observed[0][5], state(vec![reported, talking], 2, 2));
    assert_eq!(
        observed[1][0],
        state(
            vec![
                shown(1, 10, json!({"2":"now","7":11})),
                shown(2, 20, json!({"2":1,"7":22}))
            ],
            2,
            1
        )
    );
}

#[test]
fn mute_and_video_edits_apply_only_their_own_call_updates() {
    let mixed = |version: u32, flags: u32| {
        updates(&[
            chain(&[], 0),
            participants(
                joined(&[words(&[0xfe06823f]), blob(b"slug")]),
                &[row(1 << 1, 2, 22)],
                version,
            ),
            participants(call(5), &[row(1 << 1, 2, 22)], version),
            participants(call(CALL), &[row(flags, 1, 11)], version),
        ])
    };
    let members = json!([
        member(1, json!({"ssrc":11,"join":10})),
        member(2, json!({"ssrc":22,"join":20}))
    ]);
    let observed = observe(&[json!({
        "users":[1, 2],
        "state":{"participants":members,"version":1},
        "replies":{(EDIT):[
            {"hold":"first","value":mixed(2, 0)},
            mixed(2, 1),
            mixed(2, 0),
            "CALL_REFUSED"
        ]},
        "ops":[
            ["mute", 77, [false, false], null, null],
            ["video", 77, true, false, null],
            ["mute", 1, [false, false], null, null],
            ["mute", 1, [false, false], null, null],
            ["state"],
            ["mute", 1, [true, false], 7, null],
            ["state"],
            ["video", 1, false, true, true],
            ["video", 1, false, true, true],
            ["video", 1, null, true, false],
            ["state"],
            ["defaultMute", false],
            ["messages", true, null],
            ["requests", EDIT],
            ["requests", "phone.toggleGroupCallSettings"]
        ]
    })]);
    let first = |changes: Value| shown(1, 10, changes);
    let second = shown(2, 20, json!({"7":22}));
    assert_eq!(
        observed[0][0],
        state(
            vec![first(json!({"6":[false,false],"7":11})), second.clone()],
            2,
            1
        )
    );
    assert_eq!(
        observed[0][1],
        state(
            vec![second.clone(), first(json!({"6":[false,false],"7":11}))],
            2,
            2
        )
    );
    assert_eq!(
        observed[0][2],
        state(vec![first(json!({"7":11})), second], 2, 2)
    );
    assert_eq!(
        observed[0][3],
        json!([
            edit(1, 1, &[0x997275b5]),
            edit(2, 1, &[7]),
            edit(8 | 16 | 32, 1, &[0xbc799737, 0x997275b5, 0x997275b5]),
            edit(32, 1, &[0xbc799737])
        ])
    );
    assert_eq!(observed[0][4], json!([]));
}

#[test]
fn stale_and_skipped_versions_drop_the_pending_edit() {
    let members = json!([member(1, json!({"ssrc":11,"join":10}))]);
    let scenario = |version: u32| {
        json!({
            "users":[1],
            "state":{"participants":members,"version":3},
            "replies":{(EDIT):[updates(&[participants(call(CALL), &[row(1, 1, 11)], version)])]},
            "ops":[
                ["mute", 1, [false, false], null, null],
                ["state"],
                ["requests", GET]
            ]
        })
    };
    let observed = observe(&[scenario(2), scenario(5)]);
    let kept = state(vec![shown(1, 10, json!({"7":11}))], 1, 3);
    assert_eq!(observed[0], json!([kept, []]));
    assert_eq!(observed[1], json!([kept, [get_call()]]));
}

#[test]
fn queued_updates_and_source_lookups_run_one_at_a_time() {
    let members = json!([member(1, json!({"ssrc":11,"join":10}))]);
    let observed = observe(&[json!({
        "users":[1],
        "state":{"participants":members,"version":1,"count":4},
        "replies":{
            (GET):[{"hold":"sources","value":fetched_call()}, fetched_call()],
            (LIST):[listed(1), listed(9)]
        },
        "ops":[
            ["add", [
                participants(call(CALL), &[row(1 << 1, 8, 88)], 2),
                participants(call(CALL), &[row(1 << 1, 9, 99)], 3)
            ]],
            ["state"],
            ["ensure", [501]],
            ["ensure", [502]],
            ["add", [participants(call(CALL), &[], 7)]],
            ["release", "sources"],
            ["state"],
            ["requests", GET],
            ["requests", LIST]
        ]
    })]);
    assert_eq!(
        observed[0],
        json!([
            state(vec![shown(1, 10, json!({"7":11}))], 2, 3),
            state(vec![], 0, 9),
            [get_call(), get_call()],
            [list_call(&[501]), list_call(&[])]
        ])
    );
}

#[test]
fn blockchain_members_are_listed_after_their_peers_are_known() {
    let members = json!([
        member(1, json!({"join":10,"rating":3,"hand":true})),
        member(3, json!({"join":30,"mute":[true,false]}))
    ]);
    let observed = observe(&[json!({
        "users":[1, 2, 3],
        "myPeer":3,
        "state":{"participants":members,"version":1},
        "chain":{"participants":[[1, "a"], [2, "b"], [7, "g"]]},
        "ops":[
            ["state"],
            ["mute", 1, [false, false], null, null],
            ["awaitCount", 4],
            ["state"],
            ["participants", [[1, "a"]]],
            ["blocks", [[2]], 2],
            ["state"],
            ["participants", [[1, "c"]]],
            ["blocks", [[3]], 3],
            ["state"],
            ["reject"],
            ["blocks", [[4]], 4],
            ["failed"]
        ]
    })]);
    let hand = shown(1, 10, json!({"4":true,"5":3}));
    let muted = shown(3, 30, json!({"6":[true,false]}));
    assert_eq!(observed[0][0], state(vec![hand, muted.clone()], 2, 1));
    let hand = shown(1, 10, json!({"4":true,"5":3,"6":[false,false]}));
    let known = state(vec![hand.clone(), muted.clone()], 2, 1);
    assert_eq!(
        observed[0][1],
        state(
            vec![hand, muted, shown(2, 0, json!({})), shown(7, 0, json!({}))],
            2,
            1
        )
    );
    assert_eq!(observed[0][2], known);
    assert_eq!(observed[0][3], known);
    assert_eq!(observed[0][4], json!(true));
}

#[test]
fn activity_ranks_expire_after_a_minute_of_silence() {
    let members = json!([
        member(1, json!({"join":10,"rank":0,"activity":1})),
        member(2, json!({"join":20,"rank":1})),
        member(3, json!({"join":30,"rank":2,"activity":"now"})),
        member(4, json!({"join":40}))
    ]);
    let observed = observe(&[json!({
        "users":[1, 2, 3, 4],
        "state":{"participants":members,"version":1},
        "ops":[
            ["state"],
            ["awaitRanked", 1],
            ["state"]
        ]
    })]);
    assert_eq!(
        observed[0][0]["participants"],
        json!([
            shown(1, 10, json!({"2":1,"3":0})),
            shown(2, 20, json!({"3":1})),
            shown(3, 30, json!({"2":"now","3":2})),
            shown(4, 40, json!({}))
        ])
    );
    assert_eq!(
        observed[0][1]["participants"],
        json!([
            shown(3, 30, json!({"2":"now","3":2})),
            shown(1, 10, json!({"2":1})),
            shown(2, 20, json!({})),
            shown(4, 40, json!({}))
        ])
    );
}
