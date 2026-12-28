mod common;

use common::Store;
use serde_json::{json, Value};

fn read(commands: Value, channel: bool) -> Value {
    let mut moves = commands.as_array().unwrap().clone();
    moves.extend(
        json!([
            ["rows", 0, [1, 2, 3, 4, 5, 6, 7, 8, 9]],
            ["detail", [1, 2, 3, 4, 5, 6, 7, 8, 9]],
            ["holes", null, 0, 1, 12],
            ["holes", null, 2, 1, 12]
        ])
        .as_array()
        .unwrap()
        .clone(),
    );
    if channel {
        Value::Array(moves.into_iter().map(|m| json!(["channel", m])).collect())
    } else {
        Value::Array(moves)
    }
}

fn receipt(answer: Value, state: &Value, rules: &[&str]) -> Value {
    let mut reads = answer.as_array().unwrap().clone();
    reads.extend(state.as_array().unwrap().clone());
    json!({"reads":reads,"rules":rules})
}

fn persisted(store: &Store, state: &Value, channel: bool) {
    assert_eq!(
        store.run(json!([read(json!([]), channel)])),
        json!([receipt(json!([]), state, &[])])
    );
}

#[test]
fn send_time_partitions_the_newer_store_and_a_repeat_can_close_it() {
    for ids in [json!([2, 3]), json!([3, 2])] {
        for sent in [1, 7, 8, 9] {
            let store = Store::new();
            let initial = json!([[1, [8]], [[8, null, 0, "index"]], [[[1, 12]]], [[[1, 12]]]]);
            let kept = json!([
                [3, [2, 3, 8]],
                [
                    [2, null, 0, "index"],
                    [3, null, 0, "index"],
                    [8, null, 0, "index"]
                ],
                [[[4, 7], [9, 12]]],
                [[[4, 7], [9, 12]]]
            ]);
            let closed = json!([
                [8, [2, 3, 8]],
                [
                    [2, null, 0, "index"],
                    [3, null, 0, "index"],
                    [8, null, 0, "index"]
                ],
                [[[9, 12]]],
                [[[9, 12]]]
            ]);
            let page = |at| {
                read(
                    json!([["page", ids, 1, 8, at, null, 0, false, false, 8, 1, 8]]),
                    true,
                )
            };
            let applied = receipt(
                json!([["applied", [], []]]),
                &closed,
                &["fill", "closeRange", "raiseAnchor"],
            );
            let before = if sent < 8 {
                receipt(
                    json!([["applied", [[4, 7]], []]]),
                    &kept,
                    &[
                        "fill",
                        "closeRange",
                        "raiseAnchor",
                        "closeRange",
                        "raiseAnchor",
                    ],
                )
            } else {
                applied.clone()
            };
            assert_eq!(
                store.run(json!([
                    read(json!([["anchor", 1], ["random", [8], null, 0]]), true),
                    page(sent)
                ])),
                json!([
                    receipt(json!([]), &initial, &["writeAnchor", "random"]),
                    before
                ]),
                "{ids} {sent}"
            );
            persisted(&store, if sent < 8 { &kept } else { &closed }, true);
            assert_eq!(store.run(json!([page(8)])), json!([applied]));
            persisted(&store, &closed, true);
        }
    }
}

#[test]
fn a_gap_requires_invalidation_and_an_inclusive_answer_time_top() {
    for (gap, invalidated, known, lo, outcome) in [
        (false, false, 8, 0, "guarded"),
        (false, false, 8, 3, "guarded"),
        (true, false, 8, 1, "raced"),
        (true, true, 7, 1, "raced"),
        (true, true, 8, 1, "stale"),
        (false, false, 8, 1, "applied"),
    ] {
        let store = Store::new();
        let written = matches!(outcome, "stale" | "applied");
        let state = if written {
            json!([
                [3, [2, 3]],
                [[2, null, 0, "index"], [3, null, 0, "index"]],
                [[[9, 12]]],
                [[[9, 12]]]
            ])
        } else {
            json!([[1, []], [[[1, 12]]], [[[1, 12]]]])
        };
        let expected = if written {
            receipt(
                json!([[outcome, [], []]]),
                &state,
                &["writeAnchor", "fill", "closeRange", "raiseAnchor"],
            )
        } else {
            receipt(json!([[outcome]]), &state, &["writeAnchor"])
        };
        assert_eq!(
            store.run(json!([read(
                json!([
                    ["anchor", 1],
                    [
                        "page",
                        [2, 3],
                        1,
                        8,
                        1,
                        null,
                        0,
                        gap,
                        invalidated,
                        known,
                        lo,
                        8
                    ]
                ]),
                true
            )])),
            json!([expected])
        );
        persisted(&store, &state, true);
    }
}

#[test]
fn disjoint_thread_closes_leave_the_middle_id_open_until_the_next_commit() {
    let store = Store::new();
    let group = |moves: Value| {
        let mut moves = moves.as_array().unwrap().clone();
        moves.extend(
            json!([
                ["rows", 0, [2, 3, 5, 8]],
                ["holes", 9, 0, 1, 12],
                ["holes", 9, 2, 1, 12],
                ["getmark", 9]
            ])
            .as_array()
            .unwrap()
            .clone(),
        );
        Value::Array(moves.into_iter().map(|m| json!(["channel", m])).collect())
    };
    let first = json!([[1, [2, 3]], [[[6, 12]]], [[[1, 12]]], [3]]);
    let second = json!([
        [1, [2, 3]],
        [[[6, 6], [9, 12]]],
        [[[1, 3], [6, 6], [9, 12]]],
        [8]
    ]);
    let last = json!([[1, [2, 3]], [[[9, 12]]], [[[1, 3], [9, 12]]], [8]]);
    assert_eq!(
        store.run(json!([
            group(json!([
                ["anchor", 1],
                ["page", [2, 3], 1, 5, 1, 9, 0, false, false, 8, 1, 5]
            ])),
            group(json!([["threadClose", 9, [[4, 5], [7, 8]], [8]]]))
        ])),
        json!([
            receipt(
                json!([["applied", [], []]]),
                &first,
                &["writeAnchor", "fill", "closeRange", "raiseMark"]
            ),
            receipt(
                json!([]),
                &second,
                &["closeRange", "closeRange", "raiseMark"]
            )
        ])
    );
    assert_eq!(
        store.run(json!([
            group(json!([])),
            group(json!([["threadClose", 9, [[4, 8]], [8]]]))
        ])),
        json!([
            receipt(json!([]), &second, &[]),
            receipt(json!([]), &last, &["closeRange", "raiseMark"])
        ])
    );
    assert_eq!(
        store.run(json!([group(json!([]))])),
        json!([receipt(json!([]), &last, &[])])
    );
}

#[test]
fn same_id_conflicts_inside_one_batch_keep_the_last_copy() {
    for (a, b) in [(9, 10), (10, 9)] {
        let store = Store::new();
        let tags = |tid| if tid == 9 { 2 } else { 4 };
        let state = json!([
            [null, [4]],
            [[4, b, tags(b), "index"]],
            [[[1, 12]]],
            [[[1, 12]]]
        ]);
        let batch = json!([["batch", [[4, a, tags(a)], [4, b, tags(b)]]]]);
        assert_eq!(
            store.run(json!([read(batch, false), read(json!([]), false)])),
            json!([
                receipt(json!([]), &state, &["raiseAnchor", "random"]),
                receipt(json!([]), &state, &[])
            ])
        );
        persisted(&store, &state, false);
    }
}

#[test]
fn confirmation_deletes_unchanged_candidates_and_reopens_post_snapshot_edits() {
    for edited in [false, true] {
        for split in [false, true] {
            let store = Store::new();
            let mut groups = vec![json!([
                ["anchor", 1],
                ["random", [4, 5], null, 0],
                ["snapshot", [4, 5]]
            ])];
            let mut expected = vec![receipt(json!([]), &json!([]), &["writeAnchor", "random"])];
            let mut commands = vec![];
            let mut rules = vec![];
            if edited {
                commands.push(json!(["tag", 5, 2]));
                rules.extend(["raiseAnchor", "retag"]);
            }
            if split && edited {
                groups.push(json!(commands));
                expected.push(receipt(json!([]), &json!([]), &rules));
                commands.clear();
                rules.clear();
            }
            commands.push(json!([
                "confirm",
                [2, 3],
                1,
                8,
                8,
                null,
                0,
                false,
                false,
                8,
                1,
                8,
                [4, 5],
                [4, 5],
                true
            ]));
            groups.push(read(json!(commands), false));
            rules.extend(["fill", "closeRange", "raiseAnchor"]);
            let (answer, state) = if edited {
                rules.push("addHole");
                (
                    json!([["applied", [], [5]]]),
                    json!([
                        [5, [2, 3, 5]],
                        [
                            [2, null, 0, "index"],
                            [3, null, 0, "index"],
                            [5, null, 2, "index"]
                        ],
                        [[[5, 5], [9, 12]]],
                        [[[5, 5], [9, 12]]]
                    ]),
                )
            } else {
                (
                    json!([["applied", [], []]]),
                    json!([
                        [3, [2, 3]],
                        [[2, null, 0, "index"], [3, null, 0, "index"]],
                        [[[9, 12]]],
                        [[[9, 12]]]
                    ]),
                )
            };
            expected.push(receipt(answer, &state, &rules));
            assert_eq!(store.run(json!(groups)), json!(expected));
            persisted(&store, &state, false);
            if !edited {
                break;
            }
        }
    }
}

#[test]
fn partial_confirmation_reholes_both_edges_and_rejects_uncovered_candidates() {
    for (candidates, batch, confirmed, hi, applies) in [
        (json!(null), json!([4]), true, 4, false),
        (json!([4, 5]), json!([4]), false, 4, false),
        (json!([4, 5]), json!([4]), true, 5, false),
        (json!([4, 5]), json!([4]), true, 4, true),
    ] {
        let store = Store::new();
        let state = if applies {
            json!([
                [5, [2, 3, 5]],
                [
                    [2, null, 0, "index"],
                    [3, null, 0, "index"],
                    [5, null, 0, "index"]
                ],
                [[[1, 1], [5, 12]]],
                [[[1, 1], [5, 12]]]
            ])
        } else {
            json!([
                [5, [4, 5]],
                [[4, null, 0, "index"], [5, null, 0, "index"]],
                [[[9, 12]]],
                [[[9, 12]]]
            ])
        };
        let result = if applies {
            receipt(
                json!([["applied", [], []]]),
                &state,
                &["fill", "closeRange", "raiseAnchor", "addHole", "addHole"],
            )
        } else {
            receipt(json!([["guarded"]]), &state, &[])
        };
        let page = json!([[
            "confirm",
            [2, 3],
            1,
            8,
            8,
            null,
            0,
            false,
            false,
            8,
            2,
            hi,
            candidates,
            batch,
            confirmed
        ]]);
        assert_eq!(
            store.run(json!([
                [
                    ["anchor", 1],
                    ["random", [4, 5], null, 0],
                    ["close", null, 0, 1, 8],
                    ["snapshot", [4, 5]]
                ],
                read(page, false)
            ])),
            json!([
                receipt(
                    json!([]),
                    &json!([]),
                    &["writeAnchor", "random", "closeRange", "raiseAnchor"]
                ),
                result
            ])
        );
        persisted(&store, &state, false);
    }
}

#[test]
fn edits_and_deletions_after_answer_capture_survive_confirmation() {
    for deleted in [true, false] {
        let store = Store::new();
        let change = if deleted {
            json!([["received", [3]]])
        } else {
            json!([["tag", 3, 4]])
        };
        let changed = if deleted {
            receipt(json!([[[3]]]), &json!([]), &[])
        } else {
            receipt(json!([]), &json!([]), &["raiseAnchor", "retag"])
        };
        let state = if deleted {
            json!([[2, [2]], [[2, null, 0, "index"]], [[[9, 12]]], [[[9, 12]]]])
        } else {
            json!([
                [3, [2, 3]],
                [[2, null, 0, "index"], [3, null, 4, "index"]],
                [[[9, 12]]],
                [[[9, 12]]]
            ])
        };
        let page = json!([[
            "confirm",
            [2, 3],
            1,
            8,
            8,
            null,
            0,
            false,
            false,
            8,
            1,
            8,
            [4],
            [4],
            true
        ]]);
        assert_eq!(
            store.run(json!([
                [
                    ["anchor", 1],
                    ["random", [3, 4], null, 0],
                    ["snapshot", [3, 4]]
                ],
                change,
                read(page, false)
            ])),
            json!([
                receipt(json!([]), &json!([]), &["writeAnchor", "random"]),
                changed,
                receipt(
                    json!([["applied", [], []]]),
                    &state,
                    &["fill", "closeRange", "raiseAnchor"]
                )
            ])
        );
        persisted(&store, &state, false);
    }
}

#[test]
fn received_tail_deletion_precedes_the_chat_close_while_a_moved_channel_retains_the_post() {
    for (channel, fresh, stored) in [
        (false, false, false),
        (true, false, false),
        (true, true, true),
    ] {
        let store = Store::new();
        let initial = json!([["anchor", 9], ["upper", [8], null, 0]]);
        let initial = if channel {
            Value::Array(
                initial
                    .as_array()
                    .unwrap()
                    .iter()
                    .map(|m| json!(["channel", m]))
                    .collect(),
            )
        } else {
            initial
        };
        let reset = if channel {
            json!(["resetRead", "channelMoved", 5, [5], [], fresh, stored])
        } else {
            json!(["resetRead", "chat", 5, [5], [8], false])
        };
        let mut moves = vec![
            reset,
            json!(["pass", "holes"]),
            json!(["pass", "tops"]),
            json!(["upper", [5], null, 2]),
        ];
        if !channel {
            moves.push(json!(["received", [8]]));
        }
        for pass in ["tail", "anchor", "close"] {
            moves.push(json!(["pass", pass]));
        }
        let state = if channel {
            json!([
                [5, [5, 8]],
                [[5, null, 2, "index"], [8, null, 0, "index"]],
                [[[1, 12]]],
                [[[1, 12]]]
            ])
        } else {
            json!([[5, [5]], [[5, null, 2, "index"]], [[[1, 4]]], [[[1, 4]]]])
        };
        let result = if channel {
            receipt(
                json!([]),
                &state,
                &["addHoleEverywhere", "upper", "writeAnchor"],
            )
        } else {
            receipt(
                json!([[[8]]]),
                &state,
                &[
                    "addHoleEverywhere",
                    "raiseAnchor",
                    "upper",
                    "closeRange",
                    "raiseAnchor",
                    "writeAnchor",
                ],
            )
        };
        assert_eq!(
            store.run(json!([initial, read(json!(moves), channel)])),
            json!([
                receipt(json!([]), &json!([]), &["writeAnchor", "upper"]),
                result
            ])
        );
        persisted(&store, &state, channel);
    }
}
