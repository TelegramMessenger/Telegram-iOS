use super::*;

pub fn cases() -> Vec<(&'static str, Vec<(Value, Value)>)> {
    vec![
        ("SP-D11-sparse", partial_sparse()),
        ("SP-D11-copy-retry", partial_copy_retry()),
        ("SP-D12-stories", stories()),
        ("SP-D12-state-decode", story_state_decode()),
        ("SP-D13-ordered-cache", ordered_cache()),
        ("SP-D13-stale-difference", stale_list_difference()),
        ("SP-D14-history", history()),
        ("SP-D14-anchor-hole", history_anchor_hole()),
        ("SP-D15-indices", indices()),
        ("SP-D15-dictionary", dictionary()),
    ]
}

fn partial_sparse() -> Vec<(Value, Value)> {
    vec![
        (
            json!(["content", "partial", ["size"], ["ranges"], ["read", 0, 1]]),
            json!([0, [], [null, null, null]]),
        ),
        (
            json!([
                "content",
                "partial",
                ["write", 4, "0405", 0, 2],
                ["write", 0, "0001", 0, 2],
                ["size"],
                ["write", 0, "0001", 0, 2],
                ["size"],
                ["read", 0, 2],
                ["write", 1, "ff", 0, 0],
                ["size"],
                ["read", 0, 2],
                ["write", 1, "ff", 0, 1],
                ["size"],
                ["read", 0, 2],
                ["ranges"]
            ]),
            json!([
                4,
                4,
                ["0001", "0001", "0001"],
                4,
                ["0001", "0001", "0001"],
                4,
                ["00ff", "00ff", "00ff"],
                [[0, 2], [4, 6]]
            ]),
        ),
        (json!(["restart"]), json!([])),
        (
            json!([
                "content",
                "partial",
                ["size"],
                ["ranges"],
                ["read", 0, 2],
                ["read", 4, 6],
                ["read", 1, 5],
                ["read", 6, 7],
                ["read", -1, 1]
            ]),
            json!([
                4,
                [[0, 2], [4, 6]],
                ["00ff", "00ff", "00ff"],
                ["0405", "0405", "0405"],
                [null, null, null],
                [null, null, null],
                [null, null, null]
            ]),
        ),
        (
            json!([
                "content",
                "partial",
                ["truncate", 6],
                ["read", 4, 10],
                ["write", 2, "0203", 0, 2],
                ["size"],
                ["read", 0, 10]
            ]),
            json!([
                ["0405", "0405", "0405"],
                ["complete", 6],
                6,
                ["00ff02030405", "00ff02030405", "00ff02030405"]
            ]),
        ),
        (json!(["restart"]), json!([])),
        (
            json!([
                "content",
                "partial",
                ["size"],
                ["status"],
                ["read", 3, 10],
                ["reset"],
                ["reset"],
                ["size"],
                ["ranges"],
                ["read", 0, 6]
            ]),
            json!([
                6,
                "local",
                "statusDone",
                ["030405", "030405", "030405"],
                ["remote", 0],
                ["remote", 0],
                0,
                [],
                [null, null, null]
            ]),
        ),
        (json!(["restart"]), json!([])),
        (
            json!(["content", "partial", ["size"], ["read", 0, 6]]),
            json!([0, [null, null, null]]),
        ),
    ]
}

fn partial_copy_retry() -> Vec<(Value, Value)> {
    vec![(
        json!([
            "partial",
            "plain",
            ["begin"],
            ["push", 0, "aabb", false],
            ["copy", null],
            ["events"],
            ["data", 0, 2],
            ["read"],
            ["begin"],
            ["copy", "ccddeeff"],
            ["events"],
            ["state"],
            ["read"]
        ]),
        json!([
            ["started", "error"],
            [true, 0, 2, "aabb"],
            null,
            ["started", "done"],
            [false, false, true, false, false],
            "ccddeeff"
        ]),
    )]
}

fn stories() -> Vec<(Value, Value)> {
    let low = json!([1, "01", i32::MIN, true, true]);
    let high = json!([4, "04", i32::MAX, false, false]);
    let zero = json!([7, "07", null, false, false]);
    let latest = json!([9, "d2", null, false, false]);
    let ordered = json!([low, high, zero, latest]);
    vec![
        (
            json!([
                "stories",
                "tx",
                ["items", 7],
                ["stats", 7],
                ["story", 7, 9],
                ["peer", 7],
                ["group", 0],
                ["expired", i32::MAX]
            ]),
            json!([[[], null, null, null, [null, []], []], []]),
        ),
        (
            json!([
                "stories",
                "tx",
                [
                    "replaceItems",
                    7,
                    [
                        [9, "d1", 12, true, false],
                        [7, "07", 0, false, false],
                        high,
                        low,
                        latest
                    ]
                ],
                ["putPeer", 7, "a1", 1],
                ["replaceGroup", 0, "b1", [9, 7, 9, 5]],
                ["items", 7],
                ["story", 7, 9],
                ["stats", 7],
                ["group", 0]
            ]),
            json!([[ordered, "d2", [4, 3, false, true], ["b1", [5, 7, 9]]], []]),
        ),
        (
            json!([
                "stories",
                "tx",
                ["expired", i32::MIN],
                ["expired", i32::MAX - 1],
                ["expired", i32::MAX]
            ]),
            json!([[[[7, 1]], [[7, 1]], [[7, 1], [7, 4]]], []]),
        ),
        (
            json!([
                "stories",
                "tx",
                ["inexact", 7, 8, false],
                ["inexact", 7, 9, false],
                ["stats", 7],
                ["inexact", 7, 10, false],
                ["stats", 7]
            ]),
            json!([[[4, 3, false, true], [1, 1, false, false]], []]),
        ),
        (json!(["restart"]), json!([])),
        (
            json!([
                "stories",
                "tx",
                ["stats", 7],
                ["items", 7],
                ["story", 7, 9],
                ["peer", 7],
                ["group", 0],
                ["expired", i32::MAX]
            ]),
            json!([
                [
                    [1, 1, false, false],
                    ordered,
                    "d2",
                    ["a1", 1],
                    ["b1", [5, 7, 9]],
                    [[7, 1], [7, 4]]
                ],
                []
            ]),
        ),
        (
            json!([
                "stories",
                "tx",
                ["clearInexact", 7],
                ["stats", 7],
                ["items", 7],
                ["replaceItems", 7, []],
                ["replaceGroup", 0, "b2", []],
                ["items", 7],
                ["stats", 7],
                ["expired", i32::MAX],
                ["group", 0],
                ["story", 7, 9]
            ]),
            json!([[null, ordered, [], null, [], ["b2", []], "d2"], []]),
        ),
        (json!(["restart"]), json!([])),
        (
            json!([
                "stories",
                "snapshot",
                ["items", 7],
                ["stats", [7]],
                ["expiration"],
                ["groupState", 0],
                ["group", 0],
                ["story", 7, 9]
            ]),
            json!([[], [], null, "b2", [], "d2"]),
        ),
    ]
}

fn story_state_decode() -> Vec<(Value, Value)> {
    vec![(
        json!([
            "storygaps",
            "tables",
            ["write", "aa", 1],
            ["badVersion"],
            ["badLength"],
            ["negativeLength"],
            ["write", "bb", 2]
        ]),
        json!([
            ["02000000000000004d", "6401000000aa01000000", "aa", 1, 1],
            null,
            null,
            null,
            ["02000000000000004d", "6401000000bb02000000", "bb", 2, 1]
        ]),
    )]
}

fn ordered_cache() -> Vec<(Value, Value)> {
    vec![
        (
            json!([
                "lists",
                "tx",
                ["orderedReplace", 1, []],
                ["orderedItems", 1],
                ["orderedIds", 1],
                ["orderedGet", 1, "ff"],
                ["cacheGet", -128, "ff"]
            ]),
            json!([[], [], null, null]),
        ),
        (
            json!([
                "lists",
                "tx",
                [
                    "orderedReplace",
                    1,
                    [["ff", "aa"], ["0000", "bb"], ["00", "cc"]]
                ],
                ["orderedIds", 1],
                ["orderedFront", 1, ["00", "dd"], 1],
                ["orderedFront", 1, ["00", ""], 1],
                ["orderedItems", 1],
                ["cachePut", -128, "ff", "11"],
                ["cachePut", -128, "ff", ""],
                ["cachePut", -128, "ff00", "22"],
                ["cachePut", 127, "ff", "33"],
                ["cacheGet", -128, "ff"],
                ["cacheGet", -128, "ff00"],
                ["cacheGet", 127, "ff"]
            ]),
            json!([
                ["ff", "0000", "00"],
                [["00", ""], ["ff", "aa"], ["0000", "bb"]],
                "",
                "22",
                "33"
            ]),
        ),
        (
            json!([
                "lists",
                "tx",
                ["orderedFront", 1, ["01", "ee"], 1],
                ["orderedItems", 1],
                ["orderedIds", 1],
                ["orderedGet", 1, "0000"],
                ["cacheClear", 127],
                ["cacheClear", 127],
                ["cacheGet", 127, "ff"],
                ["cacheGet", -128, "ff"],
                ["cacheGet", -128, "ff00"]
            ]),
            json!([
                [["01", "ee"], ["00", ""], ["ff", "aa"]],
                ["01", "00", "ff"],
                null,
                null,
                "",
                "22"
            ]),
        ),
        (
            json!([
                "lists",
                "tx",
                ["orderedUpdate", 1, "0000", "ff"],
                ["orderedRemove", 1, "0000"],
                ["cacheRemove", -128, "fe"],
                ["orderedGet", 1, "0000"],
                ["orderedIds", 1],
                ["cacheGet", -128, "fe"],
                ["cacheGet", -128, "ff00"]
            ]),
            json!([null, ["01", "00", "ff"], null, "22"]),
        ),
        (json!(["restart"]), json!([])),
        (
            json!([
                "lists",
                "tx",
                ["orderedItems", 1],
                ["orderedGet", 1, "0000"],
                ["cacheGet", 127, "ff"],
                ["cacheGet", -128, "ff"],
                ["cacheGet", -128, "ff00"]
            ]),
            json!([
                [["01", "ee"], ["00", ""], ["ff", "aa"]],
                null,
                null,
                "",
                "22"
            ]),
        ),
        (
            json!([
                "lists",
                "tx",
                ["orderedReplace", 1, []],
                ["cacheClear", -128],
                ["orderedItems", 1],
                ["orderedGet", 1, "01"],
                ["cacheGet", -128, "ff"],
                ["cacheGet", -128, "ff00"]
            ]),
            json!([[], null, null, null]),
        ),
    ]
}

fn stale_list_difference() -> Vec<(Value, Value)> {
    vec![
        (
            json!([
                "lists",
                "tx",
                ["unorderedApply", "55", null, "v1", [["00", 1, "old"]], []],
                ["unorderedScan", "55"]
            ]),
            json!([true, [["00", 1, "old"]]]),
        ),
        (json!(["restart"]), json!([])),
        (
            json!([
                "lists",
                "tx",
                [
                    "unorderedApply",
                    "55",
                    "stale",
                    "v2",
                    [["01", 2, "new"]],
                    ["00"]
                ],
                ["unorderedScan", "55"],
                ["unorderedDiff", "55", [["00", 1]]],
                [
                    "unorderedApply",
                    "55",
                    "v1",
                    "v2",
                    [["01", 2, "new"]],
                    ["00"]
                ],
                ["unorderedScan", "55"]
            ]),
            json!([
                false,
                [["00", 1, "old"]],
                ["v1", [], [], []],
                true,
                [["01", 2, "new"]]
            ]),
        ),
    ]
}

fn history() -> Vec<(Value, Value)> {
    let initial = json!([[1, 100], [2, 100], [4, 200], [5, 200], [7, 300]]);
    let moved = json!([[1, 100], [2, 100], [5, 200], [4, 250], [7, 300]]);
    vec![
        (
            json!(["history", 0, "view", "lower", 2, true, [], []]),
            json!(["lower", [], null, null, false, false, false, false, false]),
        ),
        (
            json!([
                "history",
                0,
                "insert",
                [[7, 300], [4, 200], [1, 100], [5, 200], [2, 100]]
            ]),
            json!([]),
        ),
        (
            json!(["history", 0, "view", [4, 200], 2, true, [], []]),
            json!([
                [4, 200],
                [[2, 100], [4, 200], [5, 200], [7, 300]],
                [1, 100],
                null,
                false,
                false,
                false,
                false,
                false
            ]),
        ),
        (json!(["history", 0, "insert", [[4, 200]]]), json!([])),
        (
            json!(["history", 0, "view", "lower", 8, true, [], []]),
            json!(["lower", initial, null, null, false, false, false, false, false]),
        ),
        (json!(["history", 0, "insert", [[4, 250]]]), json!([])),
        (
            json!(["history", 0, "view", "upper", 8, true, [1, 1], [200, 200]]),
            json!([
                "upper",
                [[2, 100], [4, 250], [7, 300]],
                null,
                null,
                false,
                false,
                false,
                false,
                false
            ]),
        ),
        (
            json!(["history", 0, "view", 3, 8, true, [], []]),
            json!([
                [4, 250],
                moved,
                null,
                null,
                false,
                false,
                false,
                false,
                false
            ]),
        ),
        (
            json!(["history", 0, "view", 91, 8, true, [], []]),
            json!(["upper", moved, null, null, false, false, false, false, false]),
        ),
        (json!(["history", 0, "delete", [2, 2, 91]]), json!([])),
        (json!(["history", 0, "insert", []]), json!([])),
        (json!(["history", 0, "delete", []]), json!([])),
        (json!(["restart"]), json!([])),
        (
            json!(["history", 0, "view", 4, 8, true, [], []]),
            json!([
                [4, 250],
                [[1, 100], [5, 200], [4, 250], [7, 300]],
                null,
                null,
                false,
                false,
                false,
                false,
                false
            ]),
        ),
    ]
}

fn history_anchor_hole() -> Vec<(Value, Value)> {
    let rows = json!([[1, 10], [2, 20], [3, 30], [4, 40], [5, 50]]);
    vec![
        (json!(["history", 3, "insert", rows]), json!([])),
        (json!(["history", 3, "close", 1, i32::MAX - 1]), json!([])),
        (json!(["history", 3, "hole", 3, 3]), json!([])),
        (json!(["restart"]), json!([])),
        (
            json!(["history", 3, "view", 3, 8, true, [], []]),
            json!(["upper", [], null, null, true, true, true, true, false]),
        ),
        (json!(["history", 3, "close", 3, 3]), json!([])),
        (
            json!(["history", 3, "view", 3, 8, true, [], []]),
            json!([[3, 30], rows, null, null, false, false, false, false, false]),
        ),
    ]
}

fn indices() -> Vec<(Value, Value)> {
    vec![
        (
            json!(["collections", "indices", [], [i32::MIN, 0, i32::MAX]]),
            json!([
                [null, null, 0, 0, 0],
                [null, null, 0, 0, 0],
                [null, null, 0, 0, 0]
            ]),
        ),
        (
            json!([
                "collections",
                "indices",
                [0, 2, 2, 2, 5, 5, 8],
                [2, 5, 3, -1, 9, 0, 8]
            ]),
            json!([
                [3, 3, 3, 3, 3],
                [5, 5, 5, 5, 1],
                [null, null, 4, 4, 3],
                [null, null, 0, 0, 7],
                [null, null, 7, 7, 0],
                [0, 0, 0, 0, 6],
                [6, 6, 6, 6, 0]
            ]),
        ),
        (
            json!([
                "collections",
                "indices",
                [i64::MIN, i64::MAX],
                [i64::MIN, 0, i64::MAX]
            ]),
            json!([[0, 0, 0, 0, 1], [null, null, 1, 1, 1], [1, 1, 1, 1, 0]]),
        ),
        (json!(["collections", "indices", [0], []]), json!([])),
    ]
}

fn dictionary() -> Vec<(Value, Value)> {
    let saved = json!([false, 2, [[5, 50], [-2, 20]], true]);
    vec![(
        json!([
            "collections",
            "dictionary",
            ["filter", []],
            ["put", 7, null],
            ["put", 5, 50],
            ["put", -2, 20],
            ["save"],
            ["put", 5, 50],
            ["put", 5, 51],
            ["put", 5, 50],
            ["filter", [5, 5]],
            ["filter", [7, 7]],
            ["filter", [-2, 5, -2]],
            ["put", 5, null],
            ["put", 5, 50],
            ["put", -2, null],
            ["put", 5, null]
        ]),
        json!([
            null,
            [true, 0, [], true],
            [true, 0, [], true],
            [false, 1, [[5, 50]], false],
            [false, 2, [[5, 50], [-2, 20]], false],
            saved,
            saved,
            [false, 2, [[5, 51], [-2, 20]], false],
            saved,
            [[-2, 20]],
            saved,
            null,
            saved,
            [],
            saved,
            [false, 1, [[-2, 20]], false],
            [false, 2, [[-2, 20], [5, 50]], false],
            [false, 1, [[5, 50]], false],
            [true, 0, [], false]
        ]),
    )]
}
