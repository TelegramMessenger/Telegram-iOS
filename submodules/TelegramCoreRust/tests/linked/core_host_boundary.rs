use serde_json::{json, Value};

const DIFFERENCE: &str = "updates.getDifference";
const CHANNEL_DIFFERENCE: &str = "updates.getChannelDifference";
const PEER_DIALOGS: &str = "messages.getPeerDialogs";
const VECTOR: u32 = 0x1cb5c415;
const BIG_CHANNEL: u64 = 4294967297;
const PUSHED_UPDATE: &str = "SyncCoreUpdateBox";

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn long(value: u64) -> [u32; 2] {
    [value as u32, (value >> 32) as u32]
}

fn ok(parts: &[u32]) -> Value {
    json!({"ok": words(parts)})
}

fn deleted(pts: i32, count: i32) -> Vec<u8> {
    words(&[0xa20db0e5, VECTOR, 1, 1, pts as u32, count as u32])
}

fn web_page(pts: i32, count: i32) -> Vec<u8> {
    words(&[0x7f891213, 0x211a1788, 0, 5, 0, pts as u32, count as u32])
}

fn message_update(constructor: u32, peer: u32, id: u64, pts: i32, count: i32) -> Vec<u8> {
    let [low, high] = long(id);
    words(&[
        constructor,
        0x90a6ca84,
        1,
        3,
        peer,
        low,
        high,
        pts as u32,
        count as u32,
    ])
}

fn new_channel_message(id: u64, pts: i32, count: i32) -> Vec<u8> {
    message_update(0x62ba04d9, 0xa2a5371e, id, pts, count)
}

fn new_user_chat_message(id: u64, pts: i32, count: i32) -> Vec<u8> {
    message_update(0x62ba04d9, 0x59511722, id, pts, count)
}

fn edited_channel_message(id: u64, pts: i32, count: i32) -> Vec<u8> {
    message_update(0x1b3f4df7, 0xa2a5371e, id, pts, count)
}

fn channel_deleted(id: u64, pts: i32, count: i32) -> Vec<u8> {
    let [low, high] = long(id);
    words(&[
        0xc32d5b12,
        low,
        high,
        VECTOR,
        1,
        1,
        pts as u32,
        count as u32,
    ])
}

fn channel_web_page(id: u64, pts: i32, count: i32) -> Vec<u8> {
    let [low, high] = long(id);
    words(&[
        0x2f2ba99f,
        low,
        high,
        0x211a1788,
        0,
        5,
        0,
        pts as u32,
        count as u32,
    ])
}

fn channel_pinned(id: u64, pts: i32, count: i32) -> Vec<u8> {
    let [low, high] = long(id);
    words(&[
        0x5bb98608,
        0,
        low,
        high,
        VECTOR,
        1,
        1,
        pts as u32,
        count as u32,
    ])
}

fn too_long(id: u64, pts: Option<i32>) -> Vec<u8> {
    let [low, high] = long(id);
    let mut parts = vec![0x54dec275, pts.is_some() as u32, low, high];
    parts.extend(pts.map(|pts| pts as u32));
    words(&parts)
}

fn encrypted(qts: i32) -> Vec<u8> {
    words(&[0x12bcbd9a, 0x23734b06, 1, 0, 2, 3, 0, qts as u32])
}

fn state(pts: i32, qts: i32, date: i32, seq: i32) -> Value {
    json!({
        "pts": pts as u32, "qts": qts as u32, "date": date as u32, "seq": seq as u32
    })
}

fn span(last: u32, count: u32) -> Value {
    json!({"last": last, "count": count})
}

fn record(kind: &str, span: Value) -> Value {
    json!({"content": PUSHED_UPDATE, "kind": kind, "span": span})
}

fn group(name: &str, mut fields: Value) -> Value {
    fields["peers"] = json!("SyncCorePeersBox");
    json!({name: fields})
}

fn pure(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-core_host_boundary", &[input]).remove(0)
}

fn hosts(mut spec: Value, actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    spec["actions"] = Value::Array(actions);
    let inputs = [false, true].map(|single| {
        let mut input = spec.clone();
        input["single"] = json!(single);
        input
    });
    crate::common::batch("linked-core_host_boundary", &inputs)
}

fn check(spec: Value, actions: Vec<Value>, expected: Value) {
    for (single, output) in [false, true].into_iter().zip(hosts(spec, actions)) {
        assert_eq!(output, expected, "single machine {single}");
    }
}

fn op(name: &str) -> Value {
    json!({"op": name})
}

fn requests(method: &str) -> Value {
    json!({"op": "requests", "method": method})
}

fn wait_requests(method: &str, count: u64) -> Value {
    json!({"op": "waitRequests", "method": method, "count": count})
}

fn wait_state(state: [i32; 4]) -> Value {
    json!({"op": "waitState", "state": state})
}

fn sleep(ms: u64) -> Value {
    json!({"op": "sleep", "ms": ms})
}

fn push(groups: Value) -> Value {
    json!({"op": "push", "groups": groups})
}

#[test]
fn a_recorded_value_is_written_by_its_shape() {
    assert_eq!(
        pure(json!({"kind": "values"})),
        json!([
            true,
            18446744073709551615u64,
            7,
            -5,
            "text",
            null,
            "-2147483648",
            [1, 2],
            {".0": 3, "label": "x"},
            {"handle": 9},
            "RecordedProbe",
            "1.5",
            "other",
            {"delete": {"ids": [4]}}
        ])
    );
}

#[test]
fn account_state_fields_cross_to_the_core_as_their_bits_and_come_back() {
    assert_eq!(
        pure(json!({"kind": "states", "states": [
            [0, 0, 0, 0],
            [-1, i32::MIN, i32::MAX, -5]
        ]})),
        json!([
            [state(0, 0, 0, 0), [0, 0, 0, 0]],
            [
                state(-1, i32::MIN, i32::MAX, -5),
                [-1, i32::MIN, i32::MAX, -5]
            ]
        ])
    );
}

#[test]
fn pushed_groups_cross_without_channel_updates_and_with_negative_spans_as_zero() {
    let updates = |updates: &[Vec<u8>]| json!(updates);
    assert_eq!(
        pure(json!({"kind": "groups", "groups": [
            {"kind": "pts", "updates": updates(&[
                deleted(5, 1),
                web_page(i32::MIN, -1),
                too_long(9, None),
                channel_deleted(9, 3, 1),
                new_channel_message(9, 4, 1),
                new_user_chat_message(7, 6, 1)
            ])},
            {"kind": "qts", "updates": updates(&[encrypted(-1), encrypted(i32::MAX)])},
            {
                "kind": "seq", "updates": updates(&[deleted(i32::MAX, i32::MAX)]),
                "end": -1, "count": -1, "date": -1
            },
            {"kind": "seq", "updates": [], "end": i32::MAX, "count": 0, "date": i32::MAX},
            {"kind": "date", "updates": [], "date": i32::MIN},
            {"kind": "reset"},
            {"kind": "updatePts", "pts": i32::MAX, "count": i32::MIN},
            {"kind": "channelPts", "channel": 9, "pts": 1, "count": 1},
            {"kind": "local", "channel": 9}
        ]})),
        json!([
            group(
                "withPts",
                json!({"updates": [
                    record("other", span(5, 1)),
                    record("webPage", span(0, 0)),
                    record("other", Value::Null)
                ]})
            ),
            group(
                "withQts",
                json!({"updates": [
                    record("other", span(0, 1)),
                    record("other", span(0x7fffffff, 1))
                ]})
            ),
            group(
                "withSeq",
                json!({
                    "updates": [record("other", Value::Null)],
                    "span": span(0, 0),
                    "date": u32::MAX
                })
            ),
            group(
                "withSeq",
                json!({"updates": [], "span": span(0x7fffffff, 0), "date": 0x7fffffff})
            ),
            group("withDate", json!({"updates": [], "date": 0x80000000u32})),
            "reset",
            group("updatePts", json!({"span": span(0x7fffffff, 0)}))
        ])
    );
}

#[test]
fn channel_updates_cross_grouped_by_channel_in_push_order_then_each_too_long() {
    let stored = json!({
        "9": [i32::MAX, -1],
        "4294967297": [-3, null]
    });
    let nine = json!({"pts": 0x7fffffff, "invalidated": u32::MAX});
    let big = json!({"pts": -3i32 as u32, "invalidated": null});
    let updates = |records: Vec<Value>, id: u64, stored: &Value, reachable: bool| {
        json!({"updates": {
            "channel": {"id": id}, "stored": stored, "reachable": reachable, "records": records
        }})
    };
    let tracked = |span: Value| record("other", span);
    assert_eq!(
        pure(json!({
            "kind": "channelGroups",
            "stored": stored,
            "reachable": [9],
            "groups": [
                {"kind": "pts", "updates": [
                    too_long(9, None),
                    new_channel_message(9, 4, 1),
                    channel_deleted(BIG_CHANNEL, i32::MIN, 1),
                    deleted(5, 1),
                    new_user_chat_message(7, 6, 1),
                    edited_channel_message(9, 5, 0),
                    channel_web_page(BIG_CHANNEL, i32::MAX, 2),
                    channel_pinned(12, -1, -1),
                    too_long(BIG_CHANNEL, Some(-7))
                ]},
                {"kind": "channelPts", "channel": 12, "pts": 0, "count": 0},
                {"kind": "reset"}
            ]
        })),
        json!({
            "channelIds": ["9", "4294967297", "12", "9", "4294967297"],
            "channels": [
                updates(
                    vec![tracked(span(4, 1)), tracked(span(5, 0))],
                    9,
                    &nine,
                    true
                ),
                updates(
                    vec![tracked(span(0, 1)), tracked(span(0x7fffffff, 2))],
                    BIG_CHANNEL,
                    &big,
                    false
                ),
                updates(
                    vec![tracked(span(0, 0)), tracked(span(0, 0))],
                    12,
                    &Value::Null,
                    false
                ),
                {"tooLong": {
                    "channel": {"id": 9}, "stored": nine, "reachable": true, "pts": null
                }},
                {"tooLong": {
                    "channel": {"id": BIG_CHANNEL}, "stored": big, "reachable": false,
                    "pts": -7i32 as u32
                }}
            ]
        })
    );
}

#[test]
fn a_recording_numbers_each_object_once_and_keeps_every_message_field() {
    let content = json!({"handle": 0});
    let other = json!({"handle": 1});
    let message = json!({
        "key": {"peer": {"channel": {"id": {"id": u64::MAX}}}, "id": u32::MAX},
        "date": 0, "editDate": null, "content": content
    });
    let edited = json!({
        "key": {"peer": {"user": {"id": {"id": 0}}}, "id": 0},
        "date": u32::MAX, "editDate": 0, "content": other
    });
    let state = json!({"pts": 0, "qts": u32::MAX, "date": 0x80000000u32, "seq": 0x7fffffff});
    let entry = |input: Value| json!({"input": input, "effects": []});
    let answered = |token: u64, answer: Value| {
        entry(json!({"answered": {"token": {"n": token}, "answer": answer}}))
    };
    let committed = |token: u64, result: Value| {
        entry(json!({"committed": {"token": {"n": token}, "result": result}}))
    };
    assert_eq!(
        pure(json!({"kind": "messages", "gapWaitMillis": 500})),
        json!({
            "handles": 2,
            "json": {
                "policy": {"gapWaitMillis": 500, "kind": "notificationExtension"},
                "recorded": 6,
                "entries": [
                    answered(0, json!({"difference": {
                        "messages": [message, edited],
                        "updates": [
                            {
                                "span": null,
                                "kind": {"newMessage": {"message": message}},
                                "content": content
                            },
                            {
                                "span": span(0, 0),
                                "kind": {"edit": {"message": edited}},
                                "content": other
                            }
                        ],
                        "state": state,
                        "content": content
                    }})),
                    answered(u64::MAX, json!({"differenceSlice": {
                        "messages": [edited], "updates": [], "state": state, "content": other
                    }})),
                    committed(1, json!({"applied": {"events": content, "forcesPoll": true}})),
                    committed(2, json!({"applied": {"events": null, "forcesPoll": false}})),
                    committed(3, json!({"rejected": {"found": null}})),
                    committed(4, json!("discarded"))
                ]
            }
        })
    );
}

fn token(n: u64) -> Value {
    json!({"n": n})
}

fn step(input: Value, effects: Vec<Value>) -> Value {
    json!({"input": input, "effects": effects})
}

fn read_poll_inputs(n: u64) -> Value {
    json!({"readPollInputs": {"token": token(n)}})
}

fn poll_inputs(n: u64, stored: &Value) -> Value {
    json!({"pollInputs": {
        "token": token(n),
        "inputs": {"stored": stored, "ptsTotalLimit": 10000}
    }})
}

fn send(n: u64, state: &Value) -> Value {
    json!({"send": {
        "token": token(n),
        "request": {"getDifference": {"state": state, "ptsTotalLimit": 10000}}
    }})
}

fn answered(n: u64, answer: Value) -> Value {
    json!({"answered": {"token": token(n), "answer": answer}})
}

fn commit(n: u64, origin: &str, guard: Value, state: Value, source: u64) -> Value {
    json!({"commit": {"token": token(n), "plan": {
        "origin": origin, "guard": guard, "state": state, "sources": [{"handle": source}],
        "merges": [], "messages": [], "updates": [], "updatesDate": null
    }}})
}

fn applied(n: u64, events: Value) -> Value {
    json!({"committed": {"token": token(n), "result": {
        "applied": {"events": events, "forcesPoll": false}
    }}})
}

fn end_chain(n: u64, events: Vec<Value>) -> Value {
    json!({"endChain": {"token": token(n), "events": events}})
}

fn chain_ended(n: u64) -> Value {
    json!({"chainEnded": {"token": token(n), "taken": false}})
}

fn status(name: &str) -> Value {
    json!({"status": {"status": name}})
}

#[test]
fn extreme_state_fields_go_out_on_the_wire_and_come_back_from_the_core_unchanged() {
    let difference_page = |constructor: u32, state: [i32; 4]| {
        ok(&[
            constructor,
            0,
            VECTOR,
            0,
            VECTOR,
            0,
            VECTOR,
            0,
            VECTOR,
            0,
            VECTOR,
            0,
            0xa56c2a3e,
            state[0] as u32,
            state[1] as u32,
            state[2] as u32,
            state[3] as u32,
            0,
        ])
    };
    let outputs = hosts(
        json!({
            "seed": {"state": [i32::MAX, i32::MIN, -1, 0]},
            "replies": {DIFFERENCE: [
                ok(&[0x5d75a138, -7i32 as u32, -2i32 as u32]),
                difference_page(0x07c52f53, [-1, i32::MAX, 0, i32::MIN]),
                difference_page(0xb78fca40, [1, -1, i32::MAX, -1])
            ]}
        }),
        vec![
            op("launch"),
            wait_requests(DIFFERENCE, 1),
            wait_state([i32::MAX, i32::MIN, -7, -2]),
            op("state"),
            push(json!([{"kind": "reset"}])),
            wait_requests(DIFFERENCE, 3),
            wait_state([1, -1, i32::MAX, -1]),
            op("state"),
            sleep(300),
            requests(DIFFERENCE),
            op("recording"),
        ],
    );
    let seeded = state(i32::MAX, i32::MIN, -1, 0);
    let emptied = state(i32::MAX, i32::MIN, -7, -2);
    let sliced = state(-1, i32::MAX, 0, i32::MIN);
    let last = state(1, -1, i32::MAX, -1);
    let poll = |pts: i32, date: i32, qts: i32| {
        words(&[0x19c2f763, 1, pts as u32, 10000, date as u32, qts as u32])
    };
    let guard = |state: &Value| json!({"state": {"s": state}});
    let handle = |id: u64| json!({"handle": id});
    let difference = |kind: &str, state: &Value, content: u64| {
        json!({kind: {
            "messages": [], "updates": [], "state": state, "content": handle(content)
        }})
    };
    let entries = vec![
        step(json!("launched"), vec![read_poll_inputs(0)]),
        step(poll_inputs(0, &seeded), vec![send(1, &seeded)]),
        step(
            answered(
                1,
                json!({"differenceEmpty": {
                    "date": -7i32 as u32, "seq": -2i32 as u32, "content": handle(0)
                }}),
            ),
            vec![commit(2, "difference", guard(&seeded), emptied.clone(), 0)],
        ),
        step(applied(2, Value::Null), vec![end_chain(3, vec![])]),
        step(chain_ended(3), vec![status("idle")]),
        step(
            json!({"pushed": {"groups": ["reset"], "source": handle(1)}}),
            vec![json!({"startTimer": {"token": token(4), "millis": 0}})],
        ),
        step(
            json!({"timerFired": {"token": token(4)}}),
            vec![commit(5, "batch", json!("unguarded"), Value::Null, 1)],
        ),
        step(
            applied(5, Value::Null),
            vec![status("catchingUp"), read_poll_inputs(6)],
        ),
        step(poll_inputs(6, &emptied), vec![send(7, &emptied)]),
        step(
            answered(7, difference("differenceSlice", &sliced, 2)),
            vec![commit(8, "difference", guard(&emptied), sliced.clone(), 2)],
        ),
        step(applied(8, handle(3)), vec![read_poll_inputs(9)]),
        step(poll_inputs(9, &sliced), vec![send(10, &sliced)]),
        step(
            answered(10, difference("difference", &last, 4)),
            vec![commit(11, "difference", guard(&sliced), last.clone(), 4)],
        ),
        step(
            applied(11, handle(5)),
            vec![end_chain(12, vec![handle(3), handle(5)])],
        ),
        step(
            chain_ended(12),
            vec![
                status("idle"),
                json!({"dispatch": {"token": token(13), "events": [handle(3), handle(5)]}}),
            ],
        ),
        step(
            json!({"dispatched": {"token": token(13), "incoming": null}}),
            vec![],
        ),
    ];
    let expected = json!([
        ["state", [i32::MAX, i32::MIN, -7, -2]],
        ["state", [1, -1, i32::MAX, -1]],
        [
            DIFFERENCE,
            [
                poll(i32::MAX, -1, i32::MIN),
                poll(i32::MAX, -7, i32::MIN),
                poll(-1, 0, i32::MAX)
            ]
        ],
        {
            "recorded": 16,
            "kept": 16,
            "replayed": true,
            "json": {
                "policy": {"gapWaitMillis": 50, "kind": "mainApp"},
                "recorded": 16,
                "entries": entries
            }
        }
    ]);
    for (single, mut output) in [false, true].into_iter().zip(outputs) {
        output[3].as_object_mut().unwrap().remove("handles");
        assert_eq!(output, expected, "single machine {single}");
    }
}

#[test]
fn a_negative_channel_pts_is_asked_as_one_and_a_large_channel_id_keeps_both_words() {
    let channel_difference = |id: u64, pts: u32| {
        let [low, high] = long(id);
        let [hash_low, hash_high] = long(id + 1000);
        words(&[
            0x03173d78, 0, 0xf35aec28, low, high, hash_low, hash_high, 0x94d42ee7, pts, 2,
        ])
    };
    let updates = |update: Vec<u8>| json!([{"kind": "date", "updates": [update], "date": 100}]);
    check(
        json!({
            "seed": {"channels": [
                {"id": BIG_CHANNEL, "pts": -3},
                {"id": 9, "pts": i32::MAX - 1, "invalidated": -4}
            ]},
            "replies": {DIFFERENCE: [ok(&[0x5d75a138, 100, 1])]}
        }),
        vec![
            op("launch"),
            wait_requests(DIFFERENCE, 1),
            sleep(300),
            push(updates(too_long(BIG_CHANNEL, None))),
            wait_requests(CHANNEL_DIFFERENCE, 1),
            push(updates(too_long(9, Some(i32::MAX)))),
            wait_requests(CHANNEL_DIFFERENCE, 2),
            sleep(300),
            requests(CHANNEL_DIFFERENCE),
            json!({"op": "channelState", "id": BIG_CHANNEL}),
            json!({"op": "channelState", "id": 9}),
        ],
        json!([
            [
                CHANNEL_DIFFERENCE,
                [
                    channel_difference(BIG_CHANNEL, 1),
                    channel_difference(9, i32::MAX as u32 - 1)
                ]
            ],
            ["channelState", [-3, null]],
            ["channelState", [i32::MAX - 1, -4]]
        ]),
    );
}

#[test]
fn a_recording_keeps_the_last_4096_inputs_and_then_no_longer_replays() {
    let counts = |recorded: u64, kept: u64, handles: u64, replayed: Value| {
        json!({
            "recorded": recorded, "kept": kept, "handles": handles, "replayed": replayed,
            "json": recorded
        })
    };
    let many = |count: u64| json!({"op": "pushMany", "count": count});
    check(
        json!({}),
        vec![
            op("launch"),
            wait_requests(DIFFERENCE, 1),
            sleep(300),
            op("recordingCounts"),
            many(4090),
            op("recordingCounts"),
            many(10),
            op("recordingCounts"),
        ],
        json!([
            counts(2, 2, 0, json!(true)),
            counts(4092, 4092, 4090, json!(true)),
            counts(4102, 4096, 4100, Value::Null)
        ]),
    );
}

#[test]
fn a_reset_named_without_a_top_is_asked_like_any_other() {
    let mut dialogs = vec![0xe470bcfd, VECTOR, 1, 0xfcaafeb7];
    dialogs.extend([0x27bcbbfc, 9, 0, 1009, 0]);
    check(
        json!({"seed": {"channels": [{"id": 9, "pts": 5}]}}),
        vec![
            op("startOthers"),
            json!({"op": "askResets", "ids": [9]}),
            op("firstPage"),
            wait_requests(PEER_DIALOGS, 1),
            requests(PEER_DIALOGS),
        ],
        json!([[PEER_DIALOGS, [words(&dialogs)]]]),
    );
}
