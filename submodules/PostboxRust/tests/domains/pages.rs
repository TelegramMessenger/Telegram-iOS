use super::*;

type Row = [i64; 4];

fn page_case(id: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

fn window(source: &[Row], anchor: Row, count: usize) -> Value {
    let key = |[peer, msg, time, pin]: Row| (pin >= 0, -pin, time, msg, peer);
    let mut rows = source.to_vec();
    rows.sort_by_key(|&r| key(r));
    let cut = rows.partition_point(|&r| key(r) <= key(anchor));
    let lo = cut.saturating_sub(count - 1);
    let hi = (cut + count - 1).min(rows.len());
    let before = lo.checked_sub(1).map(|i| rows[i]);
    json!([[before, &rows[lo..hi], rows.get(hi)]])
}

fn seed_page(source: &[Row]) -> (Value, Value) {
    let mut op = vec![json!("pages"), json!("tx")];
    for [peer, msg, time, _] in source {
        op.push(json!(["seed", peer, msg, time, 0]));
    }
    (Value::Array(op), json!([]))
}

fn linear() -> Vec<Row> {
    (1..=10).map(|p| [p, 1, p * 100, -1]).collect()
}

const LOW: Row = [0, 0, 0, -1];
const HIGH: Row = [0, 0, i64::MAX, 0];

#[test]
fn scroll_both_directions_across_message_and_peer_ties_and_pins() {
    let mut source = vec![
        [50, 4, 100, -1],
        [20, 4, 100, -1],
        [30, 1, 100, -1],
        [70, 3, 100, -1],
        [60, 1, 200, -1],
        [10, 1, 50, 0],
        [80, 1, 500, 1],
        [40, 1, 300, -1],
        [90, 1, 400, -1],
    ];
    let mut steps = vec![
        seed_page(&source),
        (json!(["chats", "tx", ["pin", 0, [10, 80]]]), json!([])),
    ];
    for count in [2, 3, 5, 12] {
        steps.push((
            json!(["pages", "watch", 0, null, count]),
            window(&source, LOW, count),
        ));
        for anchor in source
            .iter()
            .copied()
            .chain([[35, 4, 100, -1], [70, 1, 350, -1]])
        {
            steps.push((
                json!(["pages", "watch", 0, anchor, count]),
                window(&source, anchor, count),
            ));
        }
        steps.push((
            json!(["pages", "watch", 0, "tail", count]),
            window(&source, HIGH, count),
        ));
    }
    steps.push((json!(["pages", "stop"]), json!([])));
    steps.push((json!(["restart"]), json!([])));
    source.reverse();
    steps.push((
        json!(["pages", "watch", 0, [20, 4, 100, -1], 4]),
        window(&source, [20, 4, 100, -1], 4),
    ));
    steps.push((json!(["pages", "stop"]), json!([])));
    page_case("pages-scroll", steps);
}

#[test]
fn middle_window_refills_around_a_fixed_anchor_after_replay() {
    let mut source = linear();
    let anchor = source[4];
    let mut steps = vec![
        seed_page(&source),
        (
            json!(["pages", "watch", 0, anchor, 4]),
            window(&source, anchor, 4),
        ),
    ];
    for (op, peer, replacement) in [
        (json!(["chats", "tx", ["exclude", 5]]), 5, None),
        (
            json!(["pages", "tx", ["seed", 12, 1, 550, 0]]),
            12,
            Some([12, 1, 550, -1]),
        ),
        (
            json!(["chats", "tx", ["message", 3, 2, 680, "new"]]),
            3,
            Some([3, 2, 680, -1]),
        ),
        (
            json!(["chats", "tx", ["delete", 3, 2]]),
            3,
            Some([3, 1, 300, -1]),
        ),
        (
            json!(["chats", "tx", ["pin", 0, [4]]]),
            4,
            Some([4, 1, 400, 0]),
        ),
        (
            json!(["chats", "tx", ["pin", 0, []]]),
            4,
            Some([4, 1, 400, -1]),
        ),
        (
            json!(["chats", "tx", ["include", 5, 0, null]]),
            5,
            Some([5, 1, 500, -1]),
        ),
    ] {
        source.retain(|r| r[0] != peer);
        source.extend(replacement);
        steps.push((op, json!([])));
        steps.push((json!(["pages", "drain"]), window(&source, anchor, 4)));
    }
    steps.push((json!(["pages", "stop"]), json!([])));
    page_case("pages-replay", steps);
}

#[test]
fn filtered_pages_merge_groups_and_replace_group_pins_with_folder_order() {
    let mut source = linear();
    source.retain(|r| ![2, 6].contains(&r[0]));
    for r in &mut source {
        r[3] = match r[0] {
            9 => 0,
            1 => 1,
            _ => -1,
        };
    }
    let mut steps = vec![
        seed_page(&linear()),
        (
            json!([
                "chats",
                "tx",
                ["include", 3, 1, null],
                ["include", 4, 2, null],
                ["include", 9, 1, null]
            ]),
            json!([]),
        ),
        (
            json!([
                "chats",
                "tx",
                ["pin", 0, [7, 8]],
                ["pin", 1, [3]],
                ["pin", 2, [4]]
            ]),
            json!([]),
        ),
    ];
    for anchor in [LOW, [5, 1, 500, -1], [7, 1, 700, -1], [1, 1, 100, 1]] {
        steps.push((
            json!(["pages", "watch", 0, anchor, 4, [1, 2], [2, 6], [9, 1]]),
            window(&source, anchor, 4),
        ));
    }
    steps.push((json!(["pages", "stop"]), json!([])));
    page_case("pages-merge", steps);
}

#[test]
fn independent_hide_tokens_restore_the_pinned_row_only_on_last_release() {
    let mut source = linear();
    source[2][3] = 0;
    let mut hidden = source.clone();
    hidden.remove(2);
    page_case(
        "pages-hide",
        vec![
            seed_page(&source),
            (json!(["chats", "tx", ["pin", 0, [3]]]), json!([])),
            (
                json!(["pages", "watch", 0, "tail", 4]),
                window(&source, HIGH, 4),
            ),
            (json!(["pages", "tx", ["hide", 3, "a"]]), json!([])),
            (json!(["pages", "drain"]), window(&hidden, HIGH, 4)),
            (json!(["pages", "tx", ["hide", 3, "b"]]), json!([])),
            (json!(["pages", "tx", ["show", "a"]]), json!([])),
            (json!(["pages", "drain"]), json!([])),
            (json!(["pages", "tx", ["show", "b"]]), json!([])),
            (json!(["pages", "stop"]), window(&source, HIGH, 4)),
        ],
    );
}

#[test]
fn chat_index_stream_distinguishes_an_empty_inclusion_rule_from_a_visible_row() {
    page_case(
        "pages-index",
        vec![
            (json!(["pages", "index", 51]), json!([[null, null]])),
            (
                json!(["chats", "tx", ["peer", 51, "A"], ["include", 51, 0, null]]),
                json!([]),
            ),
            (json!(["pages", "drain"]), json!([[[0, null, null], null]])),
            (
                json!(["chats", "tx", ["message", 51, 3, 120, "new"]]),
                json!([]),
            ),
            (
                json!(["pages", "drain"]),
                json!([[[0, null, null], [51, 3, 120, -1]]]),
            ),
            (
                json!(["chats", "tx", ["message", 51, 1, 60, "old"]]),
                json!([]),
            ),
            (json!(["pages", "drain"]), json!([])),
            (json!(["chats", "tx", ["pin", 0, [51]]]), json!([])),
            (
                json!(["pages", "drain"]),
                json!([[[0, 0, null], [51, 3, 120, 0]]]),
            ),
            (json!(["chats", "tx", ["include", 51, 1, 250]]), json!([])),
            (
                json!(["pages", "stop"]),
                json!([[[1, null, 250], [51, 0, 250, -1]]]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["pages", "index", 51]),
                json!([[[1, null, 250], [51, 0, 250, -1]]]),
            ),
            (json!(["chats", "tx", ["exclude", 51]]), json!([])),
            (json!(["pages", "stop"]), json!([[null, null]])),
        ],
    );
}

#[test]
fn peer_inclusion_stream_only_emits_membership_transitions() {
    page_case(
        "pages-included",
        vec![
            (
                json!([
                    "chats",
                    "tx",
                    ["peer", 51, "A"],
                    ["message", 51, 1, 100, "one"]
                ]),
                json!([]),
            ),
            (json!(["pages", "included", 51]), json!([false])),
            (json!(["chats", "tx", ["include", 51, 0, null]]), json!([])),
            (json!(["pages", "drain"]), json!([true])),
            (json!(["chats", "tx", ["pin", 0, [51]]]), json!([])),
            (json!(["chats", "tx", ["include", 51, 1, null]]), json!([])),
            (json!(["pages", "drain"]), json!([])),
            (json!(["chats", "tx", ["exclude", 51]]), json!([])),
            (json!(["pages", "stop"]), json!([false])),
        ],
    );
}

#[test]
fn group_previews_use_message_recency_and_hide_text_for_multiple_peers() {
    page_case(
        "pages-groups",
        vec![
            (
                json!([
                    "pages",
                    "tx",
                    ["seed", 11, 2, 100, 1],
                    ["seed", 12, 4, 200, 1],
                    ["seed", 13, 6, 300, 2]
                ]),
                json!([]),
            ),
            (json!(["chats", "tx", ["pin", 1, [11]]]), json!([])),
            (json!(["folders", "tx", ["read", 12, 2, false]]), json!([])),
            (
                json!(["pages", "groups", 0, "tail", 4]),
                json!([[
                    [1, null, [[12, true], [11, false]]],
                    [2, "m6", [[13, false]]]
                ]]),
            ),
            (json!(["pages", "tx", ["hide", 12, "a"]]), json!([])),
            (
                json!(["pages", "drain"]),
                json!([[[1, "m2", [[11, false]]], [2, "m6", [[13, false]]]]]),
            ),
            (json!(["chats", "tx", ["include", 13, 1, null]]), json!([])),
            (
                json!(["pages", "drain"]),
                json!([[[1, null, [[13, false], [11, false]]]]]),
            ),
            (json!(["pages", "tx", ["show", "a"]]), json!([])),
            (
                json!(["pages", "stop"]),
                json!([[[1, null, [[13, false], [12, true], [11, false]]]]]),
            ),
            (json!(["pages", "groups", 1, "tail", 4]), json!([[]])),
            (json!(["pages", "stop"]), json!([])),
        ],
    );
}

#[test]
fn namespace_clear_preserves_the_selected_peer_namespace_and_other_groups() {
    let other = 4294967299_i64;
    page_case(
        "pages-clear",
        vec![
            (
                json!([
                    "pages",
                    "tx",
                    ["seed", 1, 1, 100, 0],
                    ["seed", other, 1, 200, 0],
                    ["seed", 2, 1, 300, 1]
                ]),
                json!([]),
            ),
            (json!(["chats", "tx", ["hole", 0, 1, 3, 150]]), json!([])),
            (
                json!(["pages", "tx", ["namespace", 0, 0], ["namespace", 0, 1]]),
                json!([[[other, 1, 200, -1], ["hole", 150], [1, 1, 100, -1]], []]),
            ),
            (json!(["pages", "tx", ["clear", 0, 1]]), json!([])),
            (json!(["restart"]), json!([])),
            (
                json!(["pages", "tx", ["namespace", 0, 0], ["namespace", 1, 0]]),
                json!([[[other, 1, 200, -1]], [[2, 1, 300, -1]]]),
            ),
        ],
    );
}

#[test]
fn relative_unread_navigation_skips_read_chats_and_respects_pin_order() {
    page_case(
        "pages-unread",
        vec![
            seed_page(&linear()),
            (json!(["chats", "tx", ["pin", 0, [1]]]), json!([])),
            (
                json!([
                    "folders",
                    "tx",
                    ["read", 1, 0, true],
                    ["read", 4, 2, false],
                    ["read", 7, 3, false]
                ]),
                json!([]),
            ),
            (
                json!([
                    "pages",
                    "tx",
                    ["unread", 0, null, false],
                    ["unread", 0, 4, true],
                    ["unread", 0, 5, false],
                    ["unread", 0, 7, true],
                    ["unread", 0, 1, false],
                    ["unread", 1, null, true]
                ]),
                json!([[4, 1], [7, null], [7, 4], [1, 4], [null, 7], [null, null]]),
            ),
        ],
    );
}

#[test]
fn draft_timestamp_reorders_rows_and_supplies_an_empty_chat_index() {
    page_case(
        "pages-draft",
        vec![
            seed_page(&[[1, 1, 100, -1], [2, 1, 200, -1]]),
            (
                json!(["chats", "tx", ["peer", 3, "C"], ["include", 3, 0, null]]),
                json!([]),
            ),
            (
                json!([
                    "pages",
                    "tx",
                    ["draft", 1, 310],
                    ["draft", 2, 150],
                    ["draft", 3, 250]
                ]),
                json!([]),
            ),
            (
                json!(["pages", "tx", ["namespace", 0, 0]]),
                json!([[[1, 1, 310, -1], [3, 1, 250, -1], [2, 1, 200, -1]]]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["pages", "watch", 0, "tail", 5]),
                json!([[
                    null,
                    [[2, 1, 200, -1], [3, 1, 250, -1], [1, 1, 310, -1]],
                    null
                ]]),
            ),
            (
                json!(["pages", "tx", ["draft", 1, null], ["draft", 3, null]]),
                json!([]),
            ),
            (
                json!(["pages", "stop"]),
                json!([[null, [[1, 1, 100, -1], [2, 1, 200, -1]], null]]),
            ),
        ],
    );
}
