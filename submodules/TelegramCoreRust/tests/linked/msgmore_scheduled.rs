use serde_json::{json, Value};

type Bytes = Vec<u8>;
const SEND: &str = "messages.sendScheduledMessages";
const VECTOR: u32 = 0x1cb5c415;
const SCHEDULED: i64 = 3;
const CLOUD: i64 = 0;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn send(peer: Bytes, ids: &[u32]) -> Bytes {
    [
        words(&[0xbd38850a]),
        peer,
        words(&[VECTOR, ids.len() as u32]),
        words(ids),
    ]
    .concat()
}
fn input_user(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn input_channel(id: i64) -> Bytes {
    [words(&[0x27bcbbfc]), long(id), long(id + 2000)].concat()
}
fn input_chat(id: i64) -> Bytes {
    [words(&[0x35a95cb9]), long(id)].concat()
}
fn updates() -> Bytes {
    words(&[0x74ae4240, VECTOR, 0, VECTOR, 0, VECTOR, 0, 7200, 0])
}
fn delivered_updates(scheduled_id: u32, cloud_id: u32) -> Bytes {
    let peer = [words(&[0x59511722]), long(31)].concat();
    let new_message = [
        words(&[0x1f2b0afd, 0xf901a47e, (1 << 1) | (1 << 18), 0, cloud_id]),
        peer.clone(),
        words(&[7201]),
        b"\x05later\x00\x00".to_vec(),
        words(&[11, 1]),
    ];
    let delete_scheduled = [
        words(&[0xf2a71983, 1]),
        peer,
        words(&[VECTOR, 1, scheduled_id, VECTOR, 1, cloud_id]),
    ];
    [
        words(&[0x74ae4240, VECTOR, 2]),
        new_message.concat(),
        delete_scheduled.concat(),
        words(&[VECTOR, 0, VECTOR, 0, 7201, 0]),
    ]
    .concat()
}
fn peers() -> Value {
    json!([
        {"peer": [0, 31], "hash": 1031},
        {"peer": [0, 32], "hash": null},
        {"peer": [1, 41]},
        {"peer": [2, 51], "hash": 2051},
        {"peer": [2, 52], "hash": null},
    ])
}
fn id(namespace: i64, peer: i64, id: i64) -> Value {
    json!([[namespace, peer], SCHEDULED, id])
}
fn user(message: i64) -> Value {
    id(0, 31, message)
}
fn check(replies: Value, actions: Value, trace: Value, requests: Value) {
    super::require_linked_backend();
    let methods: Vec<_> = requests.as_object().unwrap().keys().collect();
    let input =
        json!({"peers": peers(), "replies": replies, "actions": actions, "methods": methods});
    assert_eq!(
        crate::common::batch("linked-msgmore_scheduled", &[input]),
        vec![json!({"trace": trace, "requests": requests})]
    );
}

#[test]
fn send_now_rejects_mixed_unscheduled_duplicate_and_unaddressable_batches_without_requests() {
    check(
        json!({}),
        json!([
            ["sendNow", []],
            ["sendNow", [user(1), id(1, 41, 2)]],
            ["sendNow", [user(1), [[0, 31], 0, 2]]],
            ["sendNow", [user(1), [[0, 31], 4, 2]]],
            ["sendNow", [user(1), user(2), user(1)]],
            ["sendNow", [id(0, 32, 1)]],
            ["sendNow", [id(2, 52, 1)]],
            ["sendNow", [id(0, 99, 1)]],
        ]),
        json!([false, false, false, false, false, false, false, false]),
        json!({ (SEND): [] }),
    );
}

#[test]
fn send_now_keeps_the_given_order_for_each_peer_kind_and_reports_refusals() {
    check(
        json!({ (SEND): [updates(), updates(), updates(), "MESSAGE_ID_INVALID"] }),
        json!([
            ["sendNow", [user(9), user(3), user(5)]],
            ["sendNow", [id(1, 41, 7)]],
            ["sendNow", [id(2, 51, 8)]],
            ["sendNow", [user(4)]],
        ]),
        json!([true, true, true, false]),
        json!({ (SEND): [
            send(input_user(31), &[9, 3, 5]),
            send(input_chat(41), &[7]),
            send(input_channel(51), &[8]),
            send(input_user(31), &[4]),
        ] }),
    );
}

#[test]
fn send_now_replays_the_cloud_row_and_scheduled_delete_mapping() {
    let scheduled = user(7);
    let delivered = json!([[0, 31], CLOUD, 70]);
    let same_peer_scheduled = user(70);
    let other_peer_scheduled = id(1, 41, 7);
    let same_peer_cloud = json!([[0, 31], CLOUD, 7]);
    let ids = json!([
        scheduled,
        delivered,
        same_peer_scheduled,
        other_peer_scheduled,
        same_peer_cloud,
    ]);
    check(
        json!({
            (SEND): [delivered_updates(7, 70)],
            "updates.getDifference": [words(&[0x5d75a138, 7200, 0])],
            "help.test": vec![words(&[0x997275b5]); 4],
        }),
        json!([
            ["startSync", [0, 31], 10, 7200],
            ["message", scheduled, null],
            ["message", same_peer_scheduled, null],
            ["message", other_peer_scheduled, null],
            ["message", same_peer_cloud, null],
            ["rows", ids],
            ["sendNow", [scheduled]],
            ["sentIds"],
            ["rows", ids],
        ]),
        json!([
            [
                ["later", 107, false],
                null,
                ["later", 170, false],
                ["later", 107, false],
                ["later", 107, false],
            ],
            true,
            [[delivered]],
            [
                null,
                ["later", 7201, true],
                ["later", 170, false],
                ["later", 107, false],
                ["later", 107, false],
            ],
        ]),
        json!({ (SEND): [send(input_user(31), &[7])] }),
    );
}

#[test]
fn queued_immediate_sends_go_one_at_a_time_per_peer_and_delete_even_after_refusal() {
    let all = json!([user(1), user(2), id(1, 41, 6), id(0, 99, 8), user(10)]);
    check(
        json!({ (SEND): ["SCHEDULE_FAILED", updates(), updates()] }),
        json!([
            ["message", user(2), null],
            ["message", user(1), 501],
            ["message", id(1, 41, 6), 502],
            ["message", id(0, 99, 8), null],
            ["message", user(10), 503],
            ["queue", user(2)],
            ["queue", user(1)],
            ["queue", id(1, 41, 6)],
            ["queue", id(0, 99, 8)],
            ["state", all],
            ["files", [501, 502, 503]],
            ["run"],
            ["state", all],
            ["files", [501, 502, 503]],
        ]),
        json!([
            true,
            true,
            true,
            true,
            [
                [true, true],
                [true, true],
                [true, true],
                [true, true],
                [true, false]
            ],
            [true, true, true],
            [
                [false, false],
                [false, false],
                [false, false],
                [false, false],
                [true, false]
            ],
            [false, false, true],
        ]),
        json!({ (SEND): [
            send(input_user(31), &[1]),
            send(input_chat(41), &[6]),
            send(input_user(31), &[2]),
        ] }),
    );
}

#[test]
fn stopping_the_sender_while_a_request_is_unanswered_keeps_the_message_queued() {
    check(
        json!({ (SEND): [] }),
        json!([
            ["message", user(1), null],
            ["queue", user(1)],
            ["runThenStop", SEND],
            ["state", [user(1)]],
        ]),
        json!([true, true, [[true, true]]]),
        json!({ (SEND): [send(input_user(31), &[1])] }),
    );
}
