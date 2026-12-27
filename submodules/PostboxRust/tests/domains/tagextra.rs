use super::*;

fn observe(id: &str, op: Value, reads: Value) {
    let mut rows = vec![];
    push(&mut rows, id, op, reads, json!([]));
    check(rows);
}

#[test]
fn page_refills_its_earlier_boundary_with_a_hole() {
    observe(
        "GX01",
        json!([
            "tagextra",
            "view",
            1,
            2,
            [5, 50],
            [
                ["hole", 1, null, [90, 25]],
                ["add", 3, 30, 1, false],
                ["add", 4, 40, 1, false],
                ["add", 5, 50, 1, false],
                ["add", 6, 60, 1, false]
            ],
            [["delete", [3]]],
            [["delete", [4]]]
        ]),
        json!([
            [[[3, 30], [["message", 4, 40], ["message", 5, 50]], [6, 60]]],
            [[[90, 25], [["message", 4, 40], ["message", 5, 50]], [6, 60]]],
            [[null, [["hole", 90, 25], ["message", 5, 50]], [6, 60]]]
        ]),
    );
}

#[test]
fn page_refills_its_later_boundary_and_uses_it_after_losing_all_rows() {
    observe(
        "GX02",
        json!([
            "tagextra",
            "view",
            1,
            2,
            [2, 20],
            [
                ["hole", 1, null, [90, 5]],
                ["add", 1, 10, 1, false],
                ["add", 2, 20, 1, false],
                ["add", 3, 30, 1, false],
                ["add", 4, 40, 1, false],
                ["add", 5, 50, 1, false],
                ["hole", 1, [90, 5], [90, 45]]
            ],
            [["delete", [3, 4]]],
            [["delete", [1, 2]]]
        ]),
        json!([
            [[null, [["message", 1, 10], ["message", 2, 20]], [3, 30]]],
            [[null, [["message", 1, 10], ["message", 2, 20]], [90, 45]]],
            [[null, [["hole", 90, 45]], [5, 50]]]
        ]),
    );
}

#[test]
fn a_pending_global_tag_insert_can_move_before_the_view_renders_it() {
    observe(
        "GX03",
        json!([
            "tagextra",
            "view",
            2,
            4,
            null,
            [["hole", 2, null, null]],
            [["add", 1, 10, 2, true], ["offset", 0, 30]],
            [["hole", 1, null, null], ["add", 3, 15, 1, false]],
            [["offset", 0, 40]]
        ]),
        json!([
            [[null, [], null]],
            [[null, [["message", 1, 30]], null]],
            [],
            [[null, [["message", 1, 40]], null]]
        ]),
    );
}

#[test]
fn page_refill_coalesces_a_hole_and_a_message_with_the_same_id() {
    observe(
        "GX04",
        json!([
            "tagextra",
            "view",
            1,
            2,
            [4, 40],
            [
                ["hole", 1, null, [3, 25]],
                ["add", 3, 30, 1, false],
                ["add", 4, 40, 1, false],
                ["add", 5, 50, 1, false]
            ],
            [["delete", [4]]]
        ]),
        json!([
            [[[3, 25], [["message", 3, 30], ["message", 4, 40]], [5, 50]]],
            [[null, [["hole", 3, 25]], [5, 50]]]
        ]),
    );
}

#[test]
fn global_tag_view_requires_a_fresh_subscription_after_an_external_commit() {
    observe(
        "GX05",
        json!([
            "tagextra",
            "external",
            1,
            5,
            null,
            [["hole", 1, null, null], ["add", 1, 10, 1, false]],
            [["add", 2, 20, 1, false]]
        ]),
        json!([
            [[null, [["message", 1, 10]], null]],
            [],
            true,
            [null, [["message", 1, 10], ["message", 2, 20]], null]
        ]),
    );
}

#[test]
fn global_tags_insert_between_two_unrendered_entries_and_reorder_a_rendered_timestamp_tie() {
    let frame = |n: i32| {
        let item = json!(["message", 2, n]);
        let tail = json!(["message", 4, 40]);
        let (second, third) = if n > 40 { (tail, item) } else { (item, tail) };
        json!([[null, [["message", 1, 10], second, third], null]])
    };
    observe(
        "GX06",
        json!([
            "tagextra",
            "view",
            1,
            12,
            null,
            [["hole", 1, null, null]],
            [
                ["add", 1, 10, 1, false],
                ["add", 4, 40, 1, false],
                ["add", 2, 20, 1, true]
            ],
            [["offset", 0, 25]],
            [["offset", 0, 40]],
            [["offset", 0, 55]]
        ]),
        json!([
            [[null, [], null]],
            frame(20),
            frame(25),
            frame(40),
            frame(55)
        ]),
    );
}
