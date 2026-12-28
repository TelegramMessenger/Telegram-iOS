mod common;

use common::Store;
use serde_json::{json, Value};

const MAX_HOLE: i32 = i32::MAX - 1;
const FIRST_THREAD: i64 = 8_500_000_123;
const SECOND_THREAD: i64 = 8_500_000_129;

fn group(reads: Value, rules: &[&str]) -> Value {
    json!({"reads": reads, "rules": rules})
}

#[test]
fn overlapping_closes_raise_anchor_through_the_next_main_gap() {
    let store = Store::new();
    let ids = [1, 2, 3, 11, 17, 22];
    assert_eq!(
        store.run(json!([
            [
                ["close", null, 0, 1, MAX_HOLE],
                ["order", [1, 2, 3], null, 2],
                ["random", [22], null, 0],
                ["close", null, 0, 4, 10],
                ["rows", 0, ids],
                ["holes", null, 0, 1, 26],
                ["holes", null, 2, 1, 26]
            ],
            [
                ["add", null, 0, 7, 14],
                ["add", null, 0, 8, 13],
                ["close", null, 0, 12, 16],
                ["close", null, 0, 12, 16],
                ["close", null, 2, 7, 11],
                ["holes", null, 0, 1, 26],
                ["holes", null, 2, 1, 26],
                ["holes", null, 4, 1, 26],
                ["rows", 0, ids]
            ]
        ])),
        json!([
            group(
                json!([[10, [1, 2, 3, 22]], [[[11, 21]]], [[]]]),
                &[
                    "closeRange",
                    "raiseAnchor",
                    "raiseAnchor",
                    "inOrder",
                    "random",
                    "closeRange",
                    "raiseAnchor"
                ]
            ),
            group(
                json!([
                    [[[7, 11], [17, 21]]],
                    [[]],
                    [[[7, 11]]],
                    [10, [1, 2, 3, 22]]
                ]),
                &[
                    "addHole",
                    "addHole",
                    "closeRange",
                    "raiseAnchor",
                    "closeRange",
                    "raiseAnchor",
                    "closeRange"
                ]
            )
        ])
    );

    assert_eq!(
        store.run(json!([
            [
                ["rows", 0, ids],
                ["holes", null, 0, 1, 26],
                ["close", null, 0, 11, 17],
                ["rows", 0, ids],
                ["holes", null, 0, 1, 26]
            ],
            [
                ["close", null, 0, 18, 19],
                ["rows", 0, ids],
                ["close", null, 0, 19, 21],
                ["rows", 0, ids],
                ["holes", null, 0, 1, 26],
                ["holes", null, 4, 1, 26],
                ["detail", ids]
            ]
        ])),
        json!([
            group(
                json!([
                    [10, [1, 2, 3, 22]],
                    [[[7, 11], [17, 21]]],
                    [17, [1, 2, 3, 22]],
                    [[[7, 10], [18, 21]]]
                ]),
                &["closeRange", "raiseAnchor"]
            ),
            group(
                json!([
                    [19, [1, 2, 3, 22]],
                    [22, [1, 2, 3, 22]],
                    [[[7, 10]]],
                    [[[7, 10]]],
                    [
                        [1, null, 2, "index"],
                        [2, null, 2, "index"],
                        [3, null, 2, "index"],
                        [22, null, 0, "index"]
                    ]
                ]),
                &["closeRange", "raiseAnchor", "closeRange", "raiseAnchor"]
            )
        ])
    );

    assert_eq!(
        store.run(json!([[["rows", 0, ids], ["holes", null, 0, 1, 26]]])),
        json!([group(json!([[22, [1, 2, 3, 22]], [[[7, 10]]]]), &[])])
    );
}

#[test]
fn fill_marks_require_the_closed_top_and_clip_only_their_thread_space() {
    let store = Store::new();
    let a = FIRST_THREAD;
    let b = SECOND_THREAD;
    assert_eq!(
        store.run(json!([
            [
                ["close", null, 0, 1, MAX_HOLE],
                ["anchor", 10],
                ["close", a, 0, 1, MAX_HOLE],
                ["close", a, 2, 1, MAX_HOLE],
                ["close", b, 0, 1, MAX_HOLE],
                ["close", b, 2, 1, MAX_HOLE],
                ["getmark", a],
                ["getmark", b]
            ],
            [
                ["fill", [14, 16], a, 2, 14, 16],
                ["close", a, 0, 14, 16],
                ["mark", a, 14, 16, 16],
                ["add", a, 0, 19, 19],
                ["mark", a, 17, 18, 19],
                ["close", a, 0, 19, 19],
                ["mark", b, 13, 14, 14],
                ["holes", a, 0, 1, 24],
                ["holes", a, 2, 1, 24],
                ["holes", b, 0, 1, 24],
                ["rows", 0, [13, 14, 15, 16]]
            ]
        ])),
        json!([
            group(
                json!([[null], [null]]),
                &[
                    "closeRange",
                    "raiseAnchor",
                    "writeAnchor",
                    "closeRange",
                    "closeRange",
                    "closeRange",
                    "closeRange"
                ]
            ),
            group(
                json!([
                    [true, 16],
                    [false, 16],
                    [false, null],
                    [[[11, 13]]],
                    [[[11, 13]]],
                    [[]],
                    [10, [14, 16]]
                ]),
                &[
                    "fill",
                    "closeRange",
                    "raiseMark",
                    "addHole",
                    "raiseMark",
                    "closeRange",
                    "raiseMark"
                ]
            )
        ])
    );
    let reads = json!([
        ["getmark", a],
        ["getmark", b],
        ["holes", null, 0, 1, 24],
        ["holes", null, 2, 1, 24],
        ["holes", a, 0, 1, 24],
        ["holes", a, 2, 1, 24],
        ["holes", b, 0, 1, 24],
        ["holes", b, 2, 1, 24],
        ["detail", [13, 14, 15, 16]]
    ]);
    let projected = json!([
        [16],
        [14],
        [[[11, 20]]],
        [[[11, 20]]],
        [[[11, 13], [17, 20]]],
        [[[11, 20]]],
        [[[11, 12], [15, 20]]],
        [[[11, 20]]],
        [[14, a, 2, "index"], [16, a, 2, "index"]]
    ]);
    assert_eq!(
        store.run(json!([
            [
                ["getmark", a],
                ["getmark", b],
                ["mark", a, 1, 12, 12],
                ["add", b, 0, 11, 12],
                ["mark", b, 13, 14, 14],
                ["all", 12, 20]
            ],
            reads
        ])),
        json!([
            group(
                json!([[16], [null], [true, 16], [true, 14]]),
                &["raiseMark", "addHole", "raiseMark", "addHoleEverywhere"]
            ),
            group(projected.clone(), &[])
        ])
    );
    assert_eq!(store.run(json!([reads])), json!([group(projected, &[])]));
}

#[test]
fn interactive_clear_drops_rows_and_marks_at_zero_and_trims_only_a_positive_prefix() {
    let a = FIRST_THREAD;
    let b = SECOND_THREAD;
    let ids = [8, 12, 18, 22];
    let reads = json!([
        ["rows", 0, ids],
        ["detail", ids],
        ["getmark", a],
        ["getmark", b],
        ["holes", null, 0, 1, 30],
        ["holes", null, 2, 1, 30],
        ["holes", null, 4, 1, 30],
        ["holes", a, 0, 1, 30],
        ["holes", a, 2, 1, 30],
        ["holes", b, 0, 1, 30],
        ["holes", b, 4, 1, 30]
    ]);
    for top in [0, 14] {
        let store = Store::new();
        assert_eq!(
            store.run(json!([
                [
                    ["close", null, 0, 1, MAX_HOLE],
                    ["anchor", 4],
                    ["close", a, 0, 1, MAX_HOLE],
                    ["close", a, 2, 1, MAX_HOLE],
                    ["close", b, 0, 1, MAX_HOLE],
                    ["close", b, 4, 1, MAX_HOLE],
                    ["order", [8], null, 0],
                    ["order", [12], a, 2],
                    ["order", [18], b, 4],
                    ["mark", a, 19, 20, 20],
                    ["mark", b, 19, 21, 21],
                    ["all", 6, 26],
                    ["add", a, 0, 5, 9]
                ],
                reads
            ])),
            json!([
                group(
                    json!([[true, 20], [true, 21]]),
                    &[
                        "closeRange",
                        "raiseAnchor",
                        "writeAnchor",
                        "closeRange",
                        "closeRange",
                        "closeRange",
                        "closeRange",
                        "inOrder",
                        "inOrder",
                        "inOrder",
                        "raiseMark",
                        "raiseMark",
                        "addHoleEverywhere",
                        "addHole"
                    ]
                ),
                group(
                    json!([
                        [18, [8, 12, 18]],
                        [
                            [8, null, 0, "index"],
                            [12, a, 2, "index"],
                            [18, b, 4, "index"]
                        ],
                        [20],
                        [21],
                        [[[6, 26]]],
                        [[[6, 26]]],
                        [[[6, 26]]],
                        [[[5, 9], [21, 26]]],
                        [[[5, 26]]],
                        [[[22, 26]]],
                        [[[6, 26]]]
                    ]),
                    &[]
                )
            ]),
            "clear top {top} setup"
        );

        let cleared = if top == 0 {
            json!([
                [18, []],
                [null],
                [null],
                [[[6, 26]]],
                [[[6, 26]]],
                [[[6, 26]]],
                [[[5, 9], [21, 26]]],
                [[[5, 26]]],
                [[[22, 26]]],
                [[[6, 26]]]
            ])
        } else {
            json!([
                [18, []],
                [null],
                [null],
                [[[15, 26]]],
                [[[15, 26]]],
                [[[15, 26]]],
                [[[21, 26]]],
                [[[15, 26]]],
                [[[22, 26]]],
                [[[15, 26]]]
            ])
        };
        let rules: &[&str] = if top == 0 {
            &["clearTo"]
        } else {
            &["clearTo", "raiseAnchor"]
        };
        assert_eq!(
            store.run(json!([[["clearTo", top]], reads])),
            json!([group(json!([]), rules), group(cleared.clone(), &[])]),
            "clear top {top}"
        );
        assert_eq!(
            store.run(json!([
                reads,
                [
                    ["all", 12, 16],
                    ["holes", a, 0, 1, 30],
                    ["holes", b, 0, 1, 30],
                    ["clearTo", 25]
                ],
                reads
            ])),
            json!([
                group(cleared, &[]),
                group(
                    if top == 0 {
                        json!([[[[5, 9], [12, 16], [21, 26]]], [[[12, 16], [22, 26]]]])
                    } else {
                        json!([[[[12, 16], [21, 26]]], [[[12, 16], [22, 26]]]])
                    },
                    &["addHoleEverywhere", "clearTo", "raiseAnchor"]
                ),
                group(
                    json!([
                        [25, []],
                        [null],
                        [null],
                        [[[26, 26]]],
                        [[[26, 26]]],
                        [[[26, 26]]],
                        [[[26, 26]]],
                        [[[26, 26]]],
                        [[[26, 26]]],
                        [[[26, 26]]]
                    ]),
                    &[]
                )
            ]),
            "clear top {top} reopened"
        );
    }
}

#[test]
fn parent_history_start_and_thread_clear_preserve_their_order_across_commit_boundaries() {
    let a = FIRST_THREAD;
    let b = SECOND_THREAD;
    let ids = [7, 10, 13, 15];
    let reads = json!([
        ["rows", 0, ids],
        ["detail", ids],
        ["getmark", a],
        ["getmark", b],
        ["holes", null, 0, 1, 24],
        ["holes", null, 2, 1, 24],
        ["holes", null, 4, 1, 24],
        ["holes", a, 0, 1, 24],
        ["holes", a, 2, 1, 24],
        ["holes", b, 0, 1, 24],
        ["holes", b, 4, 1, 24]
    ]);
    for clear_first in [false, true] {
        for separate_commits in [false, true] {
            let store = Store::new();
            assert_eq!(
                store.run(json!([
                    [
                        ["close", null, 0, 1, MAX_HOLE],
                        ["anchor", 4],
                        ["close", a, 0, 1, MAX_HOLE],
                        ["close", a, 2, 1, MAX_HOLE],
                        ["close", b, 0, 1, MAX_HOLE],
                        ["close", b, 4, 1, MAX_HOLE],
                        ["order", [7], null, 0],
                        ["order", [10, 13], a, 2],
                        ["order", [15], b, 4],
                        ["mark", a, 16, 18, 18],
                        ["mark", b, 16, 19, 19],
                        ["all", 8, 20],
                        ["add", a, 0, 8, 9],
                        ["start", null, 1],
                        ["start", a, 1]
                    ],
                    reads
                ])),
                json!([
                    group(
                        json!([[true, 18], [true, 19]]),
                        &[
                            "closeRange",
                            "raiseAnchor",
                            "writeAnchor",
                            "closeRange",
                            "closeRange",
                            "closeRange",
                            "closeRange",
                            "inOrder",
                            "inOrder",
                            "inOrder",
                            "raiseMark",
                            "raiseMark",
                            "addHoleEverywhere",
                            "addHole"
                        ]
                    ),
                    group(
                        json!([
                            [15, [7, 10, 13, 15]],
                            [
                                [7, null, 0, "index"],
                                [10, a, 2, "index"],
                                [13, a, 2, "index"],
                                [15, b, 4, "index"]
                            ],
                            [18],
                            [19],
                            [[[8, 20]]],
                            [[[8, 20]]],
                            [[[8, 20]]],
                            [[[8, 9], [19, 20]]],
                            [[[8, 20]]],
                            [[[20, 20]]],
                            [[[8, 20]]]
                        ]),
                        &[]
                    )
                ])
            );

            let clear = json!(["clear", a]);
            let start = json!(["start", null, 14]);
            let clear_rules = ["clear"];
            let start_rules = ["historyStart", "raiseAnchor"];
            let (first, first_rules, second, second_rules): (Value, &[&str], Value, &[&str]) =
                if clear_first {
                    (clear, &clear_rules, start, &start_rules)
                } else {
                    (start, &start_rules, clear, &clear_rules)
                };
            let after_first = if clear_first {
                json!([
                    [15, [7, 15]],
                    [[7, null, 0, "index"], [15, b, 4, "index"]],
                    [null],
                    [19],
                    [[[8, 20]]],
                    [[[8, 20]]],
                    [[[8, 20]]],
                    [[[8, 13], [19, 20]]],
                    [[[8, 20]]],
                    [[[20, 20]]],
                    [[[8, 20]]]
                ])
            } else {
                json!([
                    [15, [7, 10, 13, 15]],
                    [
                        [7, null, 0, "index"],
                        [10, a, 2, "index"],
                        [13, a, 2, "index"],
                        [15, b, 4, "index"]
                    ],
                    [18],
                    [19],
                    [[[14, 20]]],
                    [[[14, 20]]],
                    [[[14, 20]]],
                    [[[19, 20]]],
                    [[[14, 20]]],
                    [[[20, 20]]],
                    [[[14, 20]]]
                ])
            };
            let after_second = if clear_first {
                json!([
                    [15, [7, 15]],
                    [[7, null, 0, "index"], [15, b, 4, "index"]],
                    [null],
                    [19],
                    [[[14, 20]]],
                    [[[14, 20]]],
                    [[[14, 20]]],
                    [[[19, 20]]],
                    [[[14, 20]]],
                    [[[20, 20]]],
                    [[[14, 20]]]
                ])
            } else {
                json!([
                    [15, [7, 15]],
                    [[7, null, 0, "index"], [15, b, 4, "index"]],
                    [null],
                    [19],
                    [[[10, 20]]],
                    [[[10, 20]]],
                    [[[14, 20]]],
                    [[[10, 13], [19, 20]]],
                    [[[10, 20]]],
                    [[[20, 20]]],
                    [[[14, 20]]]
                ])
            };
            let mut observed = reads.as_array().unwrap().clone();
            observed.insert(0, first);
            if separate_commits {
                assert_eq!(
                    store.run(json!([observed])),
                    json!([group(after_first.clone(), first_rules)]),
                    "clear first {clear_first}, after reopening for the first action"
                );
                let mut reopened = reads.as_array().unwrap().clone();
                reopened.push(second);
                reopened.extend(reads.as_array().unwrap().iter().cloned());
                let mut expected = after_first.as_array().unwrap().clone();
                expected.extend(after_second.as_array().unwrap().iter().cloned());
                assert_eq!(
                    store.run(json!([reopened])),
                    json!([group(json!(expected), second_rules)]),
                    "clear first {clear_first}, between conflicting actions"
                );
            } else {
                observed.push(second);
                observed.extend(reads.as_array().unwrap().iter().cloned());
                let mut expected = after_first.as_array().unwrap().clone();
                expected.extend(after_second.as_array().unwrap().iter().cloned());
                let rules = [first_rules, second_rules].concat();
                assert_eq!(
                    store.run(json!([observed])),
                    json!([group(json!(expected), &rules)]),
                    "clear first {clear_first}, within one commit"
                );
            }

            let parent = if clear_first { 14 } else { 10 };
            let thread_a = if clear_first {
                json!([[[19, 20]]])
            } else {
                json!([[[10, 13], [19, 20]]])
            };
            assert_eq!(
                store.run(json!([
                    reads,
                    [
                        ["start", b, 21],
                        ["holes", b, 0, 1, 24],
                        ["holes", b, 4, 1, 24],
                        ["holes", null, 0, 1, 24],
                        ["holes", a, 0, 1, 24],
                        ["getmark", b],
                        ["clear", null]
                    ],
                    reads
                ])),
                json!([
                    group(after_second, &[]),
                    group(
                        json!([[[]], [[]], [[[parent, 20]]], thread_a, [19]]),
                        &["historyStart", "clear"]
                    ),
                    group(
                        json!([
                            [15, []],
                            [null],
                            [null],
                            [[[1, 20]]],
                            [[[1, 20]]],
                            [[[1, 20]]],
                            [[[1, 15], [19, 20]]],
                            [[[1, 20]]],
                            [[[1, 15]]],
                            [[[1, 15]]]
                        ]),
                        &[]
                    )
                ]),
                "clear first {clear_first}, separate commits {separate_commits}"
            );
        }
    }
}
