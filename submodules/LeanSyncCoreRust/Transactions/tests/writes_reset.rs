mod common;

use common::Store;
use serde_json::{json, Value};

const TOP: i32 = 2_147_483_646;
const THREAD: i64 = 4_294_967_301;

fn group(reads: Value, rules: &[&str]) -> Value {
    json!({"reads": reads, "rules": rules})
}

fn channel(commands: Value) -> Value {
    json!(commands
        .as_array()
        .unwrap()
        .iter()
        .map(|command| json!(["channel", command]))
        .collect::<Vec<_>>())
}

#[test]
fn confirming_dialog_uses_the_rows_above_its_top_before_the_store() {
    let store = Store::new();
    let response: Value = store.run(json!([
        [["upper", [24], null, 0], ["close", null, 0, 1, TOP]],
        [
            ["dialog", 16, false],
            ["rows", 0, [16, 20, 24]],
            ["holes", null, 0, 1, 30],
            ["holes", null, 2, 1, 30],
            ["dialog", 24, false],
            ["rows", 0, [16, 20, 24]],
            ["holes", null, 0, 1, 30],
            ["holes", null, 2, 1, 30]
        ]
    ]));
    assert_eq!(
        response,
        json!([
            group(
                json!([]),
                &["raiseAnchor", "upper", "closeRange", "raiseAnchor"]
            ),
            group(
                json!([
                    [null, [16, 24]],
                    [[[1, 15], [24, 30]]],
                    [[[24, 30]]],
                    [24, [16, 24]],
                    [[[1, 23]]],
                    [[[1, 23]]]
                ]),
                &[
                    "upper",
                    "addHole",
                    "upper",
                    "addHoleEverywhere",
                    "writeAnchor"
                ]
            )
        ])
    );

    let response: Value = store.run(json!([[
        ["dialog", 20, true],
        ["rows", 0, [16, 20, 24]],
        ["holes", null, 0, 1, 30],
        ["holes", null, 2, 1, 30]
    ]]));
    assert_eq!(
        response,
        json!([group(
            json!([[24, [16, 20, 24]], [[[1, 30]]], [[[1, 30]]]]),
            &["upper", "addHole"]
        )])
    );
}

#[test]
fn channel_dialog_only_installs_a_new_state_anchor_and_raises_it() {
    for new_state in [false, true] {
        let store = Store::new();
        let response: Value = store.run(json!([
            channel(json!([
                ["anchor", 10],
                ["close", null, 0, 1, TOP],
                ["close", THREAD, 0, 1, TOP],
                ["close", THREAD, 2, 1, TOP]
            ])),
            channel(json!([
                ["dialog", 18, new_state],
                ["rows", 0, [18]],
                ["holes", null, 0, 1, 24],
                ["holes", null, 2, 1, 24],
                ["holes", THREAD, 0, 1, 24],
                ["holes", THREAD, 2, 1, 24]
            ]))
        ]));
        let expected = if new_state {
            group(
                json!([
                    [18, [18]],
                    [[[11, 17]]],
                    [[[11, 17]]],
                    [[[11, 17]]],
                    [[[11, 17]]]
                ]),
                &["upper", "addHoleEverywhere", "writeAnchor"],
            )
        } else {
            group(
                json!([[10, [18]], [[[11, 17]]], [[]], [[]], [[]]]),
                &["upper"],
            )
        };
        assert_eq!(
            response,
            json!([
                group(
                    json!([]),
                    &[
                        "writeAnchor",
                        "closeRange",
                        "raiseAnchor",
                        "closeRange",
                        "closeRange"
                    ]
                ),
                expected
            ]),
            "new state {new_state}"
        );

        let response: Value = store.run(json!([channel(json!([
            ["dialog", 18, true],
            ["dialog", 15, true],
            ["rows", 0, [15, 18]],
            ["holes", null, 0, 1, 24],
            ["holes", null, 4, 1, 24],
            ["holes", THREAD, 0, 1, 24]
        ]))]));
        assert_eq!(
            response,
            json!([group(
                json!([[18, [15, 18]], [[[11, 17]]], [[[11, 17]]], [[[11, 17]]]]),
                if new_state {
                    &["upper", "upper"][..]
                } else {
                    &["upper", "addHoleEverywhere", "writeAnchor", "upper"][..]
                }
            )])
        );
    }
}

#[test]
fn confirming_reset_passes_distinguish_past_and_current_replies() {
    for past in [false, true] {
        let store = Store::new();
        let response: Value = store.run(json!([[
            ["anchor", 10],
            ["upper", [25], null, 0],
            ["close", null, 0, 1, TOP],
            ["rows", 0, [20, 25]],
            ["holes", null, 0, 1, 30]
        ]]));
        assert_eq!(
            response,
            json!([group(
                json!([[25, [25]], [[]]]),
                &["writeAnchor", "upper", "closeRange", "raiseAnchor"]
            )])
        );

        let store_top = if past { "random" } else { "upper" };
        let response: Value = store.run(json!([[
            ["resetRead", "chat", 20, [20], [25], past],
            ["pass", "holes"],
            ["rows", 0, [20, 25]],
            ["holes", null, 0, 1, 30],
            ["pass", "tops"],
            ["rows", 0, [20, 25]],
            [store_top, [20], null, 2],
            ["pass", "tail"],
            ["rows", 0, [20, 25]],
            ["holes", null, 0, 1, 30],
            ["holes", null, 2, 1, 30],
            ["pass", "anchor"],
            ["pass", "close"],
            ["rows", 0, [20, 25]]
        ]]));
        let tail = if past {
            json!([[[1, 30]]])
        } else {
            json!([[[1, 19]]])
        };
        let rules: &[&str] = if past {
            &["addHoleEverywhere", "raiseAnchor", "random", "writeAnchor"]
        } else {
            &[
                "addHoleEverywhere",
                "raiseAnchor",
                "upper",
                "closeRange",
                "raiseAnchor",
                "writeAnchor",
            ]
        };
        assert_eq!(
            response,
            json!([group(
                json!([
                    [null, [25]],
                    [[[1, 30]]],
                    [null, [25]],
                    [null, [20, 25]],
                    tail,
                    tail,
                    [25, [20, 25]]
                ]),
                rules
            )]),
            "past reply {past}"
        );

        let response: Value = store.run(json!([
            [
                ["rows", 0, [20, 25]],
                ["holes", null, 0, 1, 30],
                ["resetRead", "unlisted", 0, [], [], false],
                ["pass", "holes"],
                ["pass", "tops"],
                ["pass", "tail"],
                ["pass", "anchor"],
                ["pass", "close"],
                ["rows", 0, [20, 25]],
                ["holes", null, 2, 1, 30]
            ],
            [
                ["resetRead", "chat", 0, [], [], true],
                ["pass", "holes"],
                ["pass", "anchor"],
                ["rows", 0, [20, 25]],
                ["holes", null, 0, 1, 30]
            ]
        ]));
        assert_eq!(
            response,
            json!([
                group(
                    json!([[25, [20, 25]], tail, [null, [20, 25]], [[[1, 30]]]]),
                    &["addHoleEverywhere", "raiseAnchor"]
                ),
                group(
                    json!([[25, [20, 25]], [[[1, 30]]]]),
                    &["addHoleEverywhere", "raiseAnchor", "writeAnchor"]
                )
            ])
        );
    }
}

#[test]
fn channel_at_reset_closes_using_its_captured_view() {
    for newer_before_capture in [false, true] {
        let store = Store::new();
        let setup = store.run(json!([channel(json!([
            ["anchor", 30],
            ["upper", [20], null, 2],
            ["close", null, 0, 1, TOP]
        ]))]));
        assert_eq!(
            setup,
            json!([group(
                json!([]),
                &["writeAnchor", "upper", "closeRange", "raiseAnchor"]
            )])
        );

        if newer_before_capture {
            let committed = store.run(json!([channel(json!([
                ["random", [25], null, 4],
                ["rows", 0, [20, 25]]
            ]))]));
            assert_eq!(
                committed,
                json!([group(json!([[30, [20, 25]]]), &["random"])])
            );
        }
        let mut moves = vec![json!(["resetRead", "channelAt", 20, [20], [], false])];
        if !newer_before_capture {
            moves.push(json!(["random", [25], null, 4]));
        }
        moves.extend([
            json!(["pass", "holes"]),
            json!(["rows", 0, [20, 25]]),
            json!(["holes", null, 0, 1, 30]),
            json!(["pass", "tops"]),
            json!(["pass", "tail"]),
            json!(["pass", "anchor"]),
            json!(["rows", 0, [20, 25]]),
            json!(["pass", "close"]),
            json!(["rows", 0, [20, 25]]),
            json!(["holes", null, 0, 1, 30]),
            json!(["holes", null, 4, 1, 30]),
        ]);
        let response: Value = store.run(json!([channel(json!(moves))]));
        let (anchor, holes, rules): (i32, Value, &[&str]) = if newer_before_capture {
            (30, json!([[[1, 30]]]), &["addHoleEverywhere"])
        } else {
            (
                25,
                json!([[[1, 19]]]),
                &[
                    "random",
                    "addHoleEverywhere",
                    "closeRange",
                    "raiseAnchor",
                    "writeAnchor",
                ],
            )
        };
        assert_eq!(
            response,
            json!([group(
                json!([
                    [30, [20, 25]],
                    [[[1, 30]]],
                    [30, [20, 25]],
                    [anchor, [20, 25]],
                    holes,
                    holes
                ]),
                rules
            )]),
            "newer row committed before the capture {newer_before_capture}"
        );

        let response: Value = store.run(json!([
            channel(json!([
                ["rows", 0, [20, 25]],
                ["holes", null, 0, 1, 30],
                ["resetRead", "channelPast", 20, [20], [], true],
                ["pass", "holes"],
                ["pass", "tops"],
                ["pass", "tail"],
                ["pass", "anchor"],
                ["pass", "close"],
                ["rows", 0, [20, 25]],
                ["holes", null, 0, 1, 30]
            ])),
            channel(json!([
                ["resetRead", "channelNoTop", 0, [], [], false],
                ["pass", "holes"],
                ["pass", "anchor"],
                ["pass", "close"],
                ["rows", 0, [20, 25]],
                ["holes", null, 0, 1, 30]
            ]))
        ]));
        assert_eq!(
            response,
            json!([
                group(
                    json!([[anchor, [20, 25]], holes, [anchor, [20, 25]], [[[1, 30]]]]),
                    &["addHoleEverywhere"]
                ),
                group(
                    json!([[null, [20, 25]], [[[1, 30]]]]),
                    &["addHoleEverywhere", "raiseAnchor"]
                )
            ])
        );
    }
}

#[test]
fn previous_state_reopens_the_saved_interval_across_a_conflicting_close() {
    for close_before_finalize in [false, true] {
        let store = Store::new();
        let response: Value = store.run(json!([channel(json!([
            ["anchor", 12],
            ["close", null, 0, 1, TOP],
            ["close", THREAD, 0, 1, TOP],
            ["close", THREAD, 2, 1, TOP],
            ["mark", THREAD, 13, 14, 14],
            ["upper", [20], null, 0]
        ]))]));
        assert_eq!(
            response,
            json!([group(
                json!([[true, 14]]),
                &[
                    "writeAnchor",
                    "closeRange",
                    "raiseAnchor",
                    "closeRange",
                    "closeRange",
                    "raiseMark",
                    "upper"
                ]
            )])
        );

        let close = channel(json!([
            ["close", null, 0, 13, 14],
            ["rows", 0, [20]],
            ["holes", null, 0, 1, 25]
        ]));
        let finalize = channel(json!([
            ["prev", 13, 20],
            ["rows", 0, [20]],
            ["holes", null, 0, 1, 25],
            ["holes", null, 2, 1, 25],
            ["holes", null, 1024, 1, 25],
            ["holes", THREAD, 0, 1, 25],
            ["holes", THREAD, 2, 1, 25],
            ["getmark", THREAD]
        ]));
        let did_finalize = group(
            json!([
                [20, [20]],
                [[[13, 19]]],
                [[[13, 19]]],
                [[[1, 19]]],
                [[[15, 19]]],
                [[[13, 19]]],
                [14]
            ]),
            &["addHoleEverywhere", "addHole", "writeAnchor"],
        );
        let response: Value = if close_before_finalize {
            let response: Value = store.run(json!([close]));
            assert_eq!(
                response,
                json!([group(
                    json!([[14, [20]], [[[15, 19]]]]),
                    &["closeRange", "raiseAnchor"]
                )])
            );
            store.run(json!([finalize]))
        } else {
            store.run(json!([finalize, close]))
        };
        if close_before_finalize {
            assert_eq!(response, json!([did_finalize]));
        } else {
            assert_eq!(
                response,
                json!([
                    did_finalize,
                    group(
                        json!([[20, [20]], [[[15, 19]]]]),
                        &["closeRange", "raiseAnchor"]
                    )
                ])
            );
        }

        let response: Value = store.run(json!([
            channel(json!([
                ["rows", 0, [20]],
                ["holes", null, 0, 1, 25],
                ["holes", null, 2, 1, 25],
                ["holes", null, 1024, 1, 25],
                ["prev", 20, 20],
                ["prev", 19, 20],
                ["rows", 0, [20]],
                ["holes", null, 0, 1, 25]
            ])),
            channel(json!([
                ["prev", 23, null],
                ["rows", 0, [20]],
                ["holes", null, 0, 1, 25],
                ["holes", null, 1024, 1, 25],
                ["holes", THREAD, 0, 1, 25],
                ["getmark", THREAD]
            ]))
        ]));
        let low = if close_before_finalize { 13 } else { 15 };
        assert_eq!(
            response,
            json!([
                group(
                    json!([
                        [20, [20]],
                        [[[low, 19]]],
                        [[[low, 19]]],
                        [[[1, 19]]],
                        [20, [20]],
                        [[[low, 19]]]
                    ]),
                    &["addHoleEverywhere", "addHole"]
                ),
                group(
                    json!([
                        [20, [20]],
                        [[[low, 19], [23, 25]]],
                        [[[1, 25]]],
                        [[[15, 19], [23, 25]]],
                        [14]
                    ]),
                    &["addHoleEverywhere", "addHole"]
                )
            ])
        );
    }
}

#[test]
fn topic_reset_reopens_only_its_thread_and_preserves_the_fill_mark() {
    const OTHER: i64 = THREAD + 1;
    let store = Store::new();
    let response: Value = store.run(json!([channel(json!([
        ["anchor", 30],
        ["close", null, 0, 1, TOP],
        ["close", THREAD, 0, 1, TOP],
        ["close", THREAD, 2, 1, TOP],
        ["close", OTHER, 0, 1, TOP],
        ["close", OTHER, 2, 1, TOP],
        ["random", [22], THREAD, 2],
        ["random", [23], OTHER, 4],
        ["mark", THREAD, 31, 40, 40]
    ]))]));
    assert_eq!(
        response,
        json!([group(
            json!([[true, 40]]),
            &[
                "writeAnchor",
                "closeRange",
                "raiseAnchor",
                "closeRange",
                "closeRange",
                "closeRange",
                "closeRange",
                "random",
                "random",
                "raiseMark"
            ]
        )])
    );

    let response: Value = store.run(json!([
        channel(json!([
            ["topic", THREAD, 35],
            ["holes", THREAD, 0, 25, 45],
            ["holes", THREAD, 2, 25, 45],
            ["holes", OTHER, 0, 25, 45],
            ["holes", null, 0, 25, 45]
        ])),
        channel(json!([
            ["close", THREAD, 0, 37, 38],
            ["holes", THREAD, 0, 25, 45],
            ["topic", THREAD, 38],
            ["holes", THREAD, 0, 25, 45],
            ["holes", THREAD, 2, 25, 45],
            ["getmark", THREAD]
        ]))
    ]));
    let topic_rules = ["addHole"; 14];
    let close_and_topic: Vec<_> = ["closeRange"].into_iter().chain(topic_rules).collect();
    assert_eq!(
        response,
        json!([
            group(
                json!([[[[35, 45]]], [[[35, 45]]], [[]], [[]]]),
                &topic_rules
            ),
            group(
                json!([
                    [[[35, 36], [39, 45]]],
                    [[[35, 36], [38, 45]]],
                    [[[35, 36], [38, 45]]],
                    [40]
                ]),
                &close_and_topic
            )
        ])
    );

    let response: Value = store.run(json!([channel(json!([
        ["detail", [23, 99, 22]],
        ["holes", THREAD, 0, 25, 45],
        ["holes", OTHER, 2, 25, 45],
        ["topic", THREAD, 0],
        ["holes", THREAD, 0, 1, 45],
        ["holes", THREAD, 2, 1, 45],
        ["holes", OTHER, 0, 1, 45],
        ["rows", 0, [22, 23, 99]],
        ["getmark", THREAD],
        ["getmark", OTHER]
    ]))]));
    assert_eq!(
        response,
        json!([group(
            json!([
                [[23, OTHER, 4, "index"], [22, THREAD, 2, "index"]],
                [[[35, 36], [38, 45]]],
                [[]],
                [[[1, 45]]],
                [[[1, 45]]],
                [[]],
                [30, [22, 23]],
                [40],
                [null]
            ]),
            &topic_rules
        )])
    );
}

#[test]
fn unlisted_reset_keeps_channel_and_user_histories_separate() {
    let store = Store::new();
    let response: Value = store.run(json!([[
        ["none"],
        ["channel", ["none"]],
        ["dialog", 0, false],
        ["channel", ["dialog", 0, true]],
        ["dialog", 1, false],
        ["channel", ["dialog", 1, false]],
        ["rows", 0, [1]],
        ["channel", ["rows", 0, [1]]],
        ["channel", ["dialog", 1, true]],
        ["channel", ["rows", 0, [1]]],
        ["holes", null, 0, 1, 6],
        ["channel", ["holes", null, 0, 1, 6]]
    ]]));
    assert_eq!(
        response,
        json!([group(
            json!([[1, [1]], [null, [1]], [1, [1]], [[]], [[]]]),
            &[
                "raiseAnchor",
                "raiseAnchor",
                "upper",
                "writeAnchor",
                "upper",
                "upper",
                "writeAnchor"
            ]
        )])
    );

    let response: Value = store.run(json!([
        [
            ["channel", ["resetRead", "unlisted", 0, [], [], false]],
            ["channel", ["pass", "holes"]],
            ["channel", ["pass", "anchor"]],
            ["rows", 0, [1]],
            ["holes", null, 0, 1, 6],
            ["channel", ["rows", 0, [1]]],
            ["channel", ["holes", null, 0, 1, 6]]
        ],
        [
            ["resetRead", "unlisted", 0, [], [], false],
            ["pass", "holes"],
            ["pass", "anchor"],
            ["rows", 0, [1]],
            ["holes", null, 0, 1, 6],
            ["channel", ["rows", 0, [1]]],
            ["channel", ["holes", null, 0, 1, 6]]
        ]
    ]));
    assert_eq!(
        response,
        json!([
            group(
                json!([[1, [1]], [[]], [1, [1]], [[[1, 6]]]]),
                &["addHoleEverywhere"]
            ),
            group(
                json!([[null, [1]], [[[1, 6]]], [1, [1]], [[[1, 6]]]]),
                &["addHoleEverywhere", "raiseAnchor"]
            )
        ])
    );

    let response: Value = store.run(json!([[
        ["dialog", 1, false],
        ["rows", 0, [1]],
        ["holes", null, 0, 1, 6],
        ["channel", ["rows", 0, [1]]],
        ["channel", ["holes", null, 0, 1, 6]]
    ]]));
    assert_eq!(
        response,
        json!([group(
            json!([[1, [1]], [[]], [1, [1]], [[[1, 6]]]]),
            &["upper", "writeAnchor"]
        )])
    );
}
