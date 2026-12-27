use super::*;

fn reference_case(name: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, name, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn references_unembed_preserves_neighbors_and_deletes_only_last_reference() {
    reference_case(
        "references-lifetime",
        vec![
            (
                json!([
                    "references",
                    "tx",
                    [
                        "add",
                        1,
                        "first",
                        [[null, "inline"], [70, "shared"], [71, "private"]]
                    ],
                    ["get", 1],
                    ["media", 70],
                    ["missing", [70, 71, 72]]
                ]),
                json!([
                    [
                        1,
                        "first",
                        [[null, "inline"], [70, "shared"], [71, "private"]]
                    ],
                    [70, "shared"],
                    [72]
                ]),
            ),
            (
                json!([
                    "references",
                    "tx",
                    ["add", 2, "second", [[70, "shared"]]],
                    ["get", 1],
                    ["get", 2],
                    ["update", 71, "only"],
                    ["update", 70, "both"],
                    ["get", 1],
                    ["get", 2]
                ]),
                json!([
                    [
                        1,
                        "first",
                        [[null, "inline"], [71, "private"], [70, "shared"]]
                    ],
                    [2, "second", [[70, "shared"]]],
                    [1],
                    [],
                    [1, "first", [[null, "inline"], [71, "only"], [70, "both"]]],
                    [2, "second", [[70, "both"]]]
                ]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "references",
                    "tx",
                    ["delete", 1],
                    ["get", 1],
                    ["media", 71],
                    ["media", 70],
                    ["get", 2]
                ]),
                json!([
                    [[null, "inline"], [71, "only"], [70, "both"]],
                    null,
                    null,
                    [70, "both"],
                    [2, "second", [[70, "both"]]]
                ]),
            ),
            (
                json!([
                    "references",
                    "tx",
                    ["delete", 2],
                    ["media", 70],
                    ["missing", [70, 71, 72]],
                    ["update", 70, "gone"]
                ]),
                json!([[[70, "both"]], null, [70, 71, 72], []]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "references",
                    "tx",
                    ["get", 1],
                    ["get", 2],
                    ["media", 70],
                    ["media", 71]
                ]),
                json!([null, null, null, null]),
            ),
        ],
    );
}

#[test]
fn references_repeated_edits_preserve_shared_counts_and_replace_attachments() {
    let mut rows = vec![];
    let name = "references-edits";
    push(
        &mut rows,
        name,
        json!([
            "references",
            "tx",
            ["add", 1, "one", [[80, "old"]]],
            ["add", 2, "two", [[80, "old"]]],
            ["add", 3, "three", [[80, "old"]]]
        ]),
        json!([]),
        json!([]),
    );
    for n in 0..12 {
        let label = format!("version-{n}");
        push(
            &mut rows,
            name,
            json!([
                "references",
                "tx",
                ["edit", 2, label, [[80, label]]],
                ["get", 1],
                ["get", 2],
                ["get", 3],
                ["media", 80]
            ]),
            json!([
                [1, "one", [[80, label]]],
                [2, label, [[80, label]]],
                [3, "three", [[80, label]]],
                [80, label]
            ]),
            json!([]),
        );
    }
    push(
        &mut rows,
        name,
        json!([
            "references",
            "tx",
            ["edit", 2, "new", [[81, "other"]]],
            ["get", 2],
            ["delete", 1],
            ["media", 80]
        ]),
        json!([
            [2, "new", [[81, "other"]]],
            [[80, "version-11"]],
            [80, "version-11"]
        ]),
        json!([]),
    );
    push(&mut rows, name, json!(["restart"]), json!([]), json!([]));
    push(
        &mut rows,
        name,
        json!([
            "references",
            "tx",
            ["delete", 3],
            ["media", 80],
            ["edit", 2, "empty", []],
            ["get", 2],
            ["media", 81]
        ]),
        json!([[[80, "version-11"]], null, [2, "empty", []], null]),
        json!([]),
    );
    check(rows);
}

#[test]
fn references_standalone_media_insert_is_idempotent() {
    reference_case(
        "references-store",
        vec![
            (
                json!([
                    "references",
                    "tx",
                    ["store", 9, "first"],
                    ["store", 9, "second"],
                    ["media", 9],
                    ["missing", [9, 10]],
                    ["add", 1, "one", [[9, "first"]]],
                    ["update", 9, "changed"],
                    ["get", 1],
                    ["delete", 1],
                    ["media", 9]
                ]),
                json!([
                    [9, "first"],
                    [10],
                    [],
                    [1, "one", [[9, "changed"]]],
                    [[9, "changed"]],
                    [9, "changed"]
                ]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["references", "tx", ["media", 9], ["get", 1]]),
                json!([[9, "changed"], null]),
            ),
        ],
    );
}

#[test]
fn references_single_view_tracks_confirmation_and_shared_media_updates() {
    reference_case(
        "references-confirm",
        vec![
            (
                json!([
                    "references",
                    "tx",
                    ["add", 1, "a", [[7, "old"]]],
                    ["add", 2, "b", [[7, "old"]]]
                ]),
                json!([]),
            ),
            (
                json!([
                    "references",
                    "single",
                    [1],
                    [["confirm", 1, 101]],
                    [["update", 7, "changed"]],
                    [["delete", 2]],
                    [["delete", 101]]
                ]),
                json!([
                    [[[1, "a", [[7, "old"]]]]],
                    [[[101, "a", [[7, "old"]]]]],
                    [[[101, "a", [[7, "changed"]]]]],
                    [],
                    [[]]
                ]),
            ),
            (
                json!(["references", "tx", ["get", 1], ["get", 101], ["media", 7]]),
                json!([null, null, null]),
            ),
        ],
    );
}

#[test]
fn references_views_coalesce_updates_and_ignore_unrelated_media() {
    for kind in ["single", "multiple", "group"] {
        let snapshot = |label: &str| {
            let mut messages = vec![json!([1, "a", [[7, label]]])];
            if kind != "single" {
                messages.push(json!([2, "b", [[7, label]]]));
            }
            json!([messages])
        };
        reference_case(
            &format!("references-{kind}"),
            vec![
                (
                    json!([
                        "references",
                        "tx",
                        ["add", 1, "a", [[7, "old"]], 99],
                        ["add", 2, "b", [[7, "old"]], 99],
                        ["add", 3, "c", [[8, "unrelated"]]]
                    ]),
                    json!([]),
                ),
                (
                    json!([
                        "references",
                        kind,
                        [1, 2],
                        [["update", 8, "ignored"]],
                        [["update", 7, "old"]],
                        [["update", 7, "intermediate"], ["update", 7, "final"]],
                        [["update", 7, "final"]]
                    ]),
                    json!([snapshot("old"), [], [], snapshot("final"), []]),
                ),
            ],
        );
    }
}

#[test]
fn references_views_observe_embedded_update_removal_and_message_delete() {
    for kind in ["single", "multiple"] {
        reference_case(
            &format!("embedded-{kind}"),
            vec![
                (
                    json!(["references", "tx", ["add", 3, "c", [[8, "photo"]]]]),
                    json!([]),
                ),
                (
                    json!([
                        "references",
                        kind,
                        [3],
                        [["update", 8, "video"]],
                        [["update", 8, null]],
                        [["update", 8, null]],
                        [["delete", 3]]
                    ]),
                    json!([
                        [[[3, "c", [[8, "photo"]]]]],
                        [[[3, "c", [[8, "video"]]]]],
                        [[[3, "c", []]]],
                        [],
                        [[]]
                    ]),
                ),
                (
                    json!(["references", "tx", ["media", 8], ["get", 3]]),
                    json!([null, null]),
                ),
            ],
        );
    }
}
