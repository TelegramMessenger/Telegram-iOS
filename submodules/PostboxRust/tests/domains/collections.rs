use super::*;

#[test]
fn sorted_indices_match_linear_scan_on_unique_and_duplicate_keys() {
    let mut rows = vec![];
    let queries: Vec<i32> = (-9..=9).collect();
    for mask in 0..64 {
        let keys: Vec<i32> = (0..6)
            .filter(|i| mask & (1 << i) != 0)
            .map(|i| 3 * i - 8)
            .collect();
        let reads: Vec<_> = queries
            .iter()
            .map(|q| {
                let hit = keys.iter().position(|x| x == q);
                let lower = keys.iter().filter(|x| *x < q).count();
                let reverse = keys.iter().filter(|x| *x > q).count();
                json!([hit, hit, lower, lower, reverse])
            })
            .collect();
        push(
            &mut rows,
            "IDX-LINEAR",
            json!(["collections", "indices", keys, queries]),
            json!(reads),
            json!([]),
        );
    }
    push(
        &mut rows,
        "IDX-LINEAR",
        json!(["collections", "indices", [0, 2, 2, 2, 4], [2]]),
        json!([[2, 2, 2, 2, 2]]),
        json!([]),
    );
    check(rows)
}

#[test]
fn dictionary_keeps_insertion_order_and_filters_without_mutating_the_original() {
    let mut rows = vec![];
    let original = json!([false, 2, [[2, 20], [1, 10]], true]);
    push(
        &mut rows,
        "DICT-ORDER",
        json!([
            "collections",
            "dictionary",
            ["put", 5, null],
            ["put", 2, 20],
            ["put", 1, 10],
            ["save"],
            ["filter", [5]],
            ["filter", [2]],
            ["filter", [1, 2]],
            ["put", 1, 11],
            ["put", 1, 10],
            ["put", 2, null],
            ["put", 2, 20]
        ]),
        json!([
            [true, 0, [], true],
            [false, 1, [[2, 20]], false],
            [false, 2, [[2, 20], [1, 10]], false],
            original,
            null,
            original,
            [[1, 10]],
            original,
            [],
            original,
            [false, 2, [[2, 20], [1, 11]], false],
            original,
            [false, 1, [[1, 10]], false],
            [false, 2, [[1, 10], [2, 20]], false]
        ]),
        json!([]),
    );
    check(rows)
}
