use super::*;

#[test]
fn external_commit_preserves_held_cache_collection_and_notice_views_on_explicit_refresh() {
    let before = json!([
        "aabb",
        [["10", "a1"], ["20", "b2"]],
        [[9, "Spare", []], [8, "Selected", [701, 702]]],
        "0001"
    ]);
    let after = json!([
        "00",
        [["20", "c3"], ["30", "d4"]],
        [[11, "Added", [703]], [9, "Updated", [801, 802, 803]]],
        null
    ]);
    let original = json!([
        "aabb",
        [["10", "a1"], ["20", "b2"]],
        "Selected",
        [[9, "Spare", 0, null], [8, "Selected", 2, 701]],
        [8, 9],
        "0001"
    ]);
    let fresh = json!([
        "00",
        [["20", "c3"], ["30", "d4"]],
        null,
        [[11, "Added", 1, 703], [9, "Updated", 3, 801]],
        [9, 11],
        "0001"
    ]);
    let mut rows = vec![];
    push(
        &mut rows,
        "VL01",
        json!(["viewlast", "refresh", before, after]),
        json!([
            1,
            original,
            [false, false, false, false, false, false],
            original,
            fresh,
            0
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn distinct_singleton_postbox_view_keys_compare_unequal() {
    let mut rows = vec![];
    push(
        &mut rows,
        "VL02",
        json!(["viewlast", "key-equality"]),
        json!([
            [true, false, false, false],
            [false, true, false, false],
            [false, false, true, false],
            [false, false, false, true]
        ]),
        json!([]),
    );
    check(rows);
}
