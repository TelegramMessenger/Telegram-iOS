mod common;

use common::Store;
use serde_json::{json, Value};

const TOP: i32 = 2_147_483_646;
const FIRST: i64 = 8_500_000_123;
const SECOND: i64 = FIRST + (1_i64 << 32);

fn group(reads: Value, rules: &[&str]) -> Value {
    json!({ "reads": reads, "rules": rules })
}

fn prepare(store: &Store) {
    let response: Value = store.run(json!([[
        ["anchor", 10],
        ["close", null, 0, 1, TOP],
        ["close", FIRST, 0, 1, TOP],
        ["close", FIRST, 2, 1, TOP],
        ["close", FIRST, 4, 1, TOP],
        ["close", SECOND, 0, 1, TOP],
        ["close", SECOND, 2, 1, TOP],
        ["close", SECOND, 4, 1, TOP]
    ]]));
    assert_eq!(
        response,
        json!([group(
            json!([]),
            &[
                "writeAnchor",
                "closeRange",
                "raiseAnchor",
                "closeRange",
                "closeRange",
                "closeRange",
                "closeRange",
                "closeRange",
                "closeRange"
            ]
        )])
    );
}

#[test]
fn random_duplicate_can_move_rows_without_retagging_until_a_same_thread_rewrite() {
    let store = Store::new();
    prepare(&store);

    let response: Value = store.run(json!([
        [
            ["random", [20, 20, 22], FIRST, 2],
            ["detail", [22, 21, 20, 99]],
            ["holes", FIRST, 0, 1, 30],
            ["holes", FIRST, 2, 1, 30],
            ["random", [20, 20], SECOND, 4],
            ["detail", [20, 22, 99]],
            ["holes", SECOND, 0, 1, 30],
            ["holes", SECOND, 4, 1, 30],
            ["holes", null, 4, 1, 30],
            ["random", [20], SECOND, 0],
            ["detail", [20]]
        ],
        [
            ["random", [20], SECOND, 4],
            ["random", [20, 20], SECOND, 4],
            ["detail", [20, 22]],
            ["holes", SECOND, 4, 1, 30],
            ["holes", SECOND, 2, 1, 30],
            ["holes", null, 4, 1, 30]
        ]
    ]));
    assert_eq!(
        response,
        json!([
            group(
                json!([
                    [[22, FIRST, 2, "index"], [20, FIRST, 2, "index"]],
                    [[[11, 21]]],
                    [[[11, 21]]],
                    [[20, SECOND, 4, "index"], [22, FIRST, 2, "index"]],
                    [[]],
                    [[]],
                    [[]],
                    [[20, SECOND, 0, "index"]]
                ]),
                &["random", "random", "random"]
            ),
            group(
                json!([
                    [[20, SECOND, 4, "index"], [22, FIRST, 2, "index"]],
                    [[[11, 19]]],
                    [[]],
                    [[[11, 19]]]
                ]),
                &["random", "raiseAnchor", "retag", "random"]
            )
        ])
    );

    let response: Value = store.run(json!([[
        ["rows", 0, [19, 20, 21, 22]],
        ["detail", [22, 20]],
        ["holes", null, 0, 1, 30],
        ["holes", null, 2, 1, 30],
        ["holes", null, 4, 1, 30],
        ["holes", FIRST, 4, 1, 30],
        ["holes", SECOND, 0, 1, 30],
        ["holes", SECOND, 4, 1, 30]
    ]]));
    assert_eq!(
        response,
        json!([group(
            json!([
                [10, [20, 22]],
                [[22, FIRST, 2, "index"], [20, SECOND, 4, "index"]],
                [[[11, 21]]],
                [[[11, 21]]],
                [[[11, 19]]],
                [[]],
                [[]],
                [[[11, 19]]]
            ]),
            &[]
        )])
    );
}

#[test]
fn upper_then_order_use_duplicate_ids_to_prove_different_ranges() {
    let store = Store::new();
    prepare(&store);

    let response: Value = store.run(json!([
        [
            ["random", [20], FIRST, 0],
            ["add", null, 0, 21, 40],
            ["add", FIRST, 0, 11, 40],
            ["add", SECOND, 0, 11, 40],
            ["upper", [20, 20], SECOND, 2],
            ["rows", 0, [19, 20, 21]],
            ["detail", [20]],
            ["holes", null, 0, 1, 40],
            ["holes", null, 2, 1, 40],
            ["holes", FIRST, 0, 1, 40],
            ["holes", SECOND, 2, 1, 40]
        ],
        [
            ["order", [20, 20], FIRST, 4],
            ["rows", 0, [19, 20, 21]],
            ["detail", [20, 21]],
            ["holes", null, 0, 1, 40],
            ["holes", FIRST, 4, 1, 40],
            ["holes", SECOND, 2, 1, 40],
            ["order", [21], SECOND, 2],
            ["rows", 0, [19, 20, 21, 22]],
            ["holes", SECOND, 0, 1, 40],
            ["holes", FIRST, 0, 1, 40]
        ]
    ]));
    assert_eq!(
        response,
        json!([
            group(
                json!([
                    [10, [20]],
                    [[20, SECOND, 2, "index"]],
                    [[[11, 19]]],
                    [[]],
                    [[[11, 40]]],
                    [[[11, 40]]]
                ]),
                &["random", "addHole", "addHole", "addHole", "upper"]
            ),
            group(
                json!([
                    [20, [20]],
                    [[20, FIRST, 4, "index"]],
                    [[]],
                    [[[21, 40]]],
                    [[[11, 40]]],
                    [21, [20, 21]],
                    [[[11, 20], [22, 40]]],
                    [[[21, 40]]]
                ]),
                &["inOrder", "inOrder"]
            )
        ])
    );

    let response: Value = store.run(json!([[
        ["add", null, 0, 24, 30],
        ["upper", [20], FIRST, 2],
        ["rows", 0, [19, 20, 21, 22]],
        ["detail", [21, 20]],
        ["holes", null, 0, 1, 40],
        ["holes", null, 2, 1, 40],
        ["holes", FIRST, 2, 1, 40],
        ["holes", SECOND, 2, 1, 40]
    ]]));
    assert_eq!(
        response,
        json!([group(
            json!([
                [21, [20, 21]],
                [[21, SECOND, 2, "index"], [20, FIRST, 2, "index"]],
                [[[24, 30]]],
                [[[24, 30]]],
                [[[21, 40]]],
                [[[11, 20], [22, 40]]]
            ]),
            &["addHole", "upper", "raiseAnchor", "retag"]
        )])
    );
}

#[test]
fn thread_fill_uses_its_mark_and_retag_preserves_holes_left_by_the_page() {
    let store = Store::new();
    prepare(&store);

    let response: Value = store.run(json!([
        [
            ["mark", FIRST, 11, 20, 20],
            ["random", [22], SECOND, 0],
            ["fill", [22, 26, 26], FIRST, 4, 24, 27],
            ["detail", [26, 25, 22, 20]],
            ["holes", null, 0, 1, 30],
            ["holes", FIRST, 0, 1, 30],
            ["holes", FIRST, 4, 1, 30],
            ["holes", SECOND, 0, 1, 30],
            ["holes", SECOND, 4, 1, 30],
            ["getmark", FIRST],
            ["getmark", SECOND]
        ],
        [
            ["mark", FIRST, 26, 27, 27],
            ["getmark", FIRST],
            ["mark", FIRST, 24, 27, 27],
            ["getmark", FIRST],
            ["getmark", SECOND],
            ["rows", 0, [22, 25, 26]]
        ]
    ]));
    assert_eq!(
        response,
        json!([
            group(
                json!([
                    [true, 20],
                    [[26, FIRST, 4, "index"], [22, FIRST, 4, "index"]],
                    [[[11, 25]]],
                    [[[21, 23]]],
                    [[[11, 25]]],
                    [[[11, 21]]],
                    [[]],
                    [20],
                    [null]
                ]),
                &["raiseMark", "random", "fill"]
            ),
            group(
                json!([[false, 20], [20], [true, 27], [27], [null], [10, [22, 26]]]),
                &["raiseMark", "raiseMark"]
            )
        ])
    );

    let response: Value = store.run(json!([[
        ["getmark", FIRST],
        ["getmark", SECOND],
        ["fill", [22, 26, 26], FIRST, 2, 24, 27],
        ["detail", [22, 26]],
        ["holes", FIRST, 0, 1, 30],
        ["holes", FIRST, 2, 1, 30],
        ["holes", FIRST, 4, 1, 30],
        ["holes", null, 2, 1, 30],
        ["holes", null, 4, 1, 30],
        ["holes", SECOND, 0, 1, 30],
        ["getmark", FIRST]
    ]]));
    assert_eq!(
        response,
        json!([group(
            json!([
                [27],
                [null],
                [[22, FIRST, 2, "index"], [26, FIRST, 2, "index"]],
                [[[21, 23]]],
                [[[11, 25]]],
                [[[11, 25]]],
                [[[11, 25]]],
                [[[11, 25]]],
                [[[11, 21]]],
                [27]
            ]),
            &["fill", "raiseAnchor", "retag", "raiseAnchor", "retag"]
        )])
    );
}

#[test]
fn explicit_retag_distinguishes_a_missing_row_a_below_anchor_join_and_a_repeat() {
    let store = Store::new();
    prepare(&store);

    let response: Value = store.run(json!([[
        ["random", [8, 19], null, 0],
        ["tag", 18, 2],
        ["tag", 8, 2],
        ["holes", null, 2, 1, 25],
        ["tag", 19, 6],
        ["detail", [18, 19, 8]],
        ["holes", null, 2, 1, 25],
        ["holes", null, 4, 1, 25],
        ["tag", 19, 4],
        ["close", null, 2, 13, 15],
        ["tag", 19, 4],
        ["detail", [19, 18, 8]],
        ["holes", null, 2, 1, 25],
        ["holes", null, 4, 1, 25]
    ]]));
    assert_eq!(
        response,
        json!([group(
            json!([
                [[]],
                [[19, null, 6, "index"], [8, null, 2, "index"]],
                [[[11, 18]]],
                [[[11, 18]]],
                [[19, null, 4, "index"], [8, null, 2, "index"]],
                [[[11, 12], [16, 18]]],
                [[[11, 18]]]
            ]),
            &[
                "random",
                "raiseAnchor",
                "retag",
                "raiseAnchor",
                "retag",
                "closeRange"
            ]
        )])
    );

    let response: Value = store.run(json!([
        [
            ["detail", [19, 18, 8]],
            ["holes", null, 2, 1, 25],
            ["holes", null, 4, 1, 25]
        ],
        [
            ["random", [19, 19], null, 2],
            ["detail", [19, 18, 8]],
            ["rows", 0, [8, 18, 19, 20]],
            ["holes", null, 2, 1, 25],
            ["holes", null, 4, 1, 25],
            ["holes", null, 0, 1, 25]
        ]
    ]));
    assert_eq!(
        response,
        json!([
            group(
                json!([
                    [[19, null, 4, "index"], [8, null, 2, "index"]],
                    [[[11, 12], [16, 18]]],
                    [[[11, 18]]]
                ]),
                &[]
            ),
            group(
                json!([
                    [[19, null, 2, "index"], [8, null, 2, "index"]],
                    [10, [8, 19]],
                    [[[11, 18]]],
                    [[[11, 18]]],
                    [[[11, 18]]]
                ]),
                &["random", "raiseAnchor", "retag"]
            )
        ])
    );
}
